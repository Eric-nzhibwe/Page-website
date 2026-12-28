"""
Netlify Serverless Function — Django WSGI entry point.

serverless-wsgi translates the Netlify/Lambda event dict into a WSGI
environ and calls Django's WSGI application.
"""
import os
import sys

# ---------------------------------------------------------------------------
# Path setup
# Netlify bundles the repo at /var/task.  Our layout is:
#   /var/task/
#     django_backend/
#       netlify/functions/server.py   ← __file__
#       manage.py
#       page_platform/wsgi.py
#       ...
# We need django_backend/ on sys.path so `import page_platform` works.
# ---------------------------------------------------------------------------
_HERE        = os.path.dirname(os.path.abspath(__file__))          # .../netlify/functions/
_NETLIFY_DIR = os.path.dirname(_HERE)                              # .../netlify/
_DJANGO_ROOT = os.path.dirname(_NETLIFY_DIR)                       # .../django_backend/
_REPO_ROOT   = os.path.dirname(_DJANGO_ROOT)                       # .../  (repo root)

for _p in (_DJANGO_ROOT, _REPO_ROOT):
    if _p not in sys.path:
        sys.path.insert(0, _p)

# ---------------------------------------------------------------------------
# Django bootstrap
# ---------------------------------------------------------------------------
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "page_platform.settings")

import django
django.setup()

from page_platform.wsgi import application
import serverless_wsgi


def handler(event, context):
    return serverless_wsgi.handle_request(application, event, context)
