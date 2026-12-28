"""
page_platform/firebase_utils.py
─────────────────────────────────
Reusable Firebase Auth verification and Firestore client.

Usage — DRF authentication class (preferred):
    # In any DRF view or globally in settings.py:
    REST_FRAMEWORK = {
        'DEFAULT_AUTHENTICATION_CLASSES': [
            'page_platform.firebase_utils.FirebaseAuthentication',
            ...
        ]
    }

    # In a view the decoded token is on request.firebase_user:
    uid   = request.firebase_user['uid']
    email = request.firebase_user.get('email', '')

Usage — Firestore:
    from page_platform.firebase_utils import db
    doc = db.collection('users').document(uid).get()
"""

import logging

from firebase_admin import auth as firebase_auth
from firebase_admin import firestore
from rest_framework.authentication import BaseAuthentication
from rest_framework.exceptions import AuthenticationFailed

logger = logging.getLogger(__name__)

# ── Firestore client ──────────────────────────────────────────────────────────
# Lazy singleton — created on first import after Firebase Admin is initialised
# in settings.py.  Using module-level assignment keeps it cheap on warm Lambda
# invocations (the same container reuses the existing client).
try:
    db = firestore.client()
except Exception as _e:
    logger.warning(f'Firestore client not initialised: {_e}')
    db = None  # views that need Firestore should guard: `if db is None: ...`


# ── DRF Authentication class ──────────────────────────────────────────────────
class FirebaseAuthentication(BaseAuthentication):
    """
    Verifies a Firebase ID token supplied in the Authorization header.

    Header format:
        Authorization: Bearer <firebase-id-token>

    On success:
        - request.user          → AnonymousUser (no Django User lookup)
        - request.firebase_user → decoded token dict
          Keys include: uid, email, email_verified, name, picture, ...

    Raises AuthenticationFailed on an invalid / expired token.
    Returns None when no Authorization header is present (allows other
    authenticators in the chain to run).
    """

    def authenticate(self, request):
        auth_header = request.headers.get('Authorization', '')
        if not auth_header.startswith('Bearer '):
            return None  # let the next authenticator try

        id_token = auth_header.split('Bearer ', 1)[1].strip()
        if not id_token:
            return None

        try:
            decoded = firebase_auth.verify_id_token(id_token)
        except firebase_auth.ExpiredIdTokenError:
            raise AuthenticationFailed('Firebase token has expired.')
        except firebase_auth.InvalidIdTokenError as exc:
            raise AuthenticationFailed(f'Invalid Firebase token: {exc}')
        except Exception as exc:
            logger.warning(f'Firebase token verification error: {exc}')
            raise AuthenticationFailed('Firebase token verification failed.')

        # Attach decoded payload so views can read uid / email directly
        request.firebase_user = decoded

        # Return (user, auth) — AnonymousUser keeps Django's permission
        # framework happy without requiring a database User row.
        from django.contrib.auth.models import AnonymousUser
        return (AnonymousUser(), decoded)

    def authenticate_header(self, request):
        return 'Bearer realm="Firebase"'


# ── Convenience decorator (non-DRF views) ─────────────────────────────────────
from functools import wraps
from django.http import JsonResponse


def firebase_login_required(view_func):
    """
    Decorator for plain Django views (non-DRF).

    Sets request.firebase_user on success; returns 401 JSON on failure.
    """
    @wraps(view_func)
    def wrapper(request, *args, **kwargs):
        auth_header = request.headers.get('Authorization', '')
        if not auth_header.startswith('Bearer '):
            return JsonResponse({'error': 'Authorization header missing.'}, status=401)

        id_token = auth_header.split('Bearer ', 1)[1].strip()
        try:
            request.firebase_user = firebase_auth.verify_id_token(id_token)
        except Exception as exc:
            return JsonResponse({'error': f'Invalid token: {exc}'}, status=401)

        return view_func(request, *args, **kwargs)

    return wrapper
