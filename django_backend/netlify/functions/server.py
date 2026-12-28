"""
Netlify Serverless Function — Django WSGI entry point.

Every HTTP request to the Netlify site is routed here via the catch-all
redirect in netlify.toml.  serverless-wsgi translates the Netlify/Lambda
event dict into a PEP-3333 WSGI environ and calls Django's WSGI app.
"""
import os
import sys

# ---------------------------------------------------------------------------
# Path setup — make Django importable from the function's working directory.
# Netlify bundles the repo relative to the functions directory, so we climb
# up to django_backend/ and add it to sys.path.
# ---------------------------------------------------------------------------
_HERE = os.path.dirname(os.path.abspath(__file__))                 # netlify/functions/
_DJANGO_ROOT = os.path.abspath(os.path.join(_HERE, "..", ".."))    # django_backend/
_REPO_ROOT   = os.path.abspath(os.path.join(_DJANGO_ROOT, ".."))  # repo root

for _p in (_DJANGO_ROOT, _REPO_ROOT):
    if _p not in sys.path:
        sys.path.insert(0, _p)

# ---------------------------------------------------------------------------
# Django bootstrap
# ---------------------------------------------------------------------------
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "page_platform.settings")

import django          # noqa: E402  (must come after sys.path setup)
django.setup()

from page_platform.wsgi import application  # noqa: E402
import serverless_wsgi                       # noqa: E402


def handler(event, context):
    """AWS Lambda / Netlify Functions compatible handler."""
    return serverless_wsgi.handle_request(application, event, context)
