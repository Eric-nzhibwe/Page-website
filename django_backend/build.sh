#!/bin/bash
# Build script for Render deployment
set -e  # Exit immediately on any error

echo "==> Installing Python dependencies"
pip install -r requirements.txt

echo "==> Frontend"
# The frontend lives in django_backend/static/frontend (single source of truth,
# committed to the repo).  Nothing is copied — collectstatic below ships it.
# Serving is handled by page_platform.urls.serve_frontend_file.
if [ ! -d static/frontend ]; then
    echo "   ERROR: static/frontend is missing — cannot serve the frontend."
    exit 1
fi

echo "==> Collecting static files"
# Override DATABASE_URL so collectstatic never tries to reach the Postgres host,
# which is only resolvable inside Render's runtime network (not during build).
DATABASE_URL="sqlite:///build-check.sqlite3" python manage.py collectstatic --no-input

# NOTE: migrate, makemigrations, and ensure_superuser are intentionally NOT run
# here. Render's build environment has no outbound network access, so any
# command that connects to the database will fail. These steps are run instead
# via a release/start command that executes at runtime, where the network is
# available. See the Render dashboard Start Command.

echo "==> Verifying Redis / WebSocket configuration"
# Force SQLite for all build-time Django calls — the Postgres host only resolves
# inside Render's runtime network, not during the build phase.
python - <<'PYEOF'
import os, sys
os.environ['DATABASE_URL'] = 'sqlite:///build-check.sqlite3'
os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'page_platform.settings')

import django
django.setup()

from django.conf import settings

# Strip any accidental surrounding quotes or whitespace
redis_url = getattr(settings, 'REDIS_URL', '') or ''
redis_url = redis_url.strip().strip('"').strip("'").strip()

if not redis_url:
    print("   REDIS_URL not set — using InMemoryChannelLayer (polling fallback). OK.")
else:
    # Validate scheme
    if not any(redis_url.startswith(s) for s in ('redis://', 'rediss://', 'unix://')):
        print(f"   WARNING: REDIS_URL has an invalid scheme after stripping quotes.")
        print(f"   Raw value starts with: {redis_url[:30]!r}")
        print("   Skipping Redis check — will fall back to InMemoryChannelLayer at runtime.")
    else:
        masked = redis_url[:20] + '...' + redis_url[-10:]
        print(f"   REDIS_URL = {masked}")
        try:
            import redis as _redis
            r = _redis.from_url(redis_url, socket_connect_timeout=5, ssl_cert_reqs=None)
            r.ping()
            print("   Redis connection: OK ✓")
        except Exception as e:
            print(f"   WARNING: Cannot connect to Redis: {e}")
            print("   App will start but WebSockets will use polling fallback.")
            # Non-fatal — don't sys.exit(1) here, let the app start anyway
PYEOF

echo "==> Verifying email configuration"
python - <<'PYEOF'
import os, sys
os.environ['DATABASE_URL'] = 'sqlite:///build-check.sqlite3'
os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'page_platform.settings')

import django
django.setup()

from django.conf import settings

provider = getattr(settings, 'EMAIL_PROVIDER', 'console')
print(f"   EMAIL_PROVIDER   = {provider}")
print(f"   DEFAULT_FROM     = {settings.DEFAULT_FROM_EMAIL}")
print(f"   FRONTEND_BASE    = {getattr(settings, 'FRONTEND_BASE_URL', '(not set)')}")

if provider == 'resend':
    key = getattr(settings, 'RESEND_API_KEY', '')
    if not key:
        print("   ERROR: EMAIL_PROVIDER=resend but RESEND_API_KEY is not set!")
        print("   -> Set RESEND_API_KEY in the Render dashboard environment variables.")
        sys.exit(1)
    print(f"   RESEND_API_KEY   = re_...{key[-4:]} (set)")
    # Quick HTTPS connectivity test to Resend
    import urllib.request
    try:
        urllib.request.urlopen('https://api.resend.com', timeout=8)
    except Exception as e:
        # A 405/403 response still means the host is reachable
        err = str(e)
        if 'HTTP Error' in err or 'Forbidden' in err or '405' in err or '401' in err:
            print("   Resend HTTPS endpoint reachable -- OK")
        else:
            print(f"   WARNING: Could not reach api.resend.com: {e}")
            print("   Emails may fail at runtime. Check network/firewall.")

elif provider == 'smtp':
    if not settings.EMAIL_HOST_USER:
        print("   WARNING: EMAIL_HOST_USER is empty -- emails will fail!")
    if not settings.EMAIL_HOST_PASSWORD:
        print("   WARNING: EMAIL_HOST_PASSWORD is empty -- emails will fail!")
    import socket
    try:
        s = socket.create_connection((settings.EMAIL_HOST, settings.EMAIL_PORT), timeout=8)
        s.close()
        print(f"   SMTP TCP connect to {settings.EMAIL_HOST}:{settings.EMAIL_PORT} -- OK")
    except OSError as e:
        print(f"   WARNING: Cannot reach SMTP server ({e})")
        print("   On Render free tier, use EMAIL_PROVIDER=resend instead.")

else:
    print("   Console mode -- emails printed to stdout only (dev mode)")

frontend_url = getattr(settings, 'FRONTEND_BASE_URL', '')
if not frontend_url or 'localhost' in frontend_url:
    print("   WARNING: FRONTEND_BASE_URL points to localhost.")
    print("   Password reset links will be broken in production.")
    print("   Set FRONTEND_BASE_URL=https://your-app.onrender.com")

print("   Email config check complete.")
PYEOF

echo "==> Verifying Cloudinary configuration"
python - <<'PYEOF'
import os, sys
os.environ['DATABASE_URL'] = 'sqlite:///build-check.sqlite3'
os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'page_platform.settings')
import django; django.setup()
from django.conf import settings

cloud = settings.CLOUDINARY_STORAGE.get('CLOUD_NAME', '')
key   = settings.CLOUDINARY_STORAGE.get('API_KEY', '')
sec   = settings.CLOUDINARY_STORAGE.get('API_SECRET', '')

if not all([cloud, key, sec]):
    print("   WARNING: Cloudinary not configured — uploads will use local disk (lost on restart).")
    print("   Set CLOUDINARY_CLOUD_NAME, CLOUDINARY_API_KEY, CLOUDINARY_API_SECRET in Render.")
else:
    storage = getattr(settings, 'DEFAULT_FILE_STORAGE', '')
    if 'cloudinary' in storage.lower():
        print(f"   Cloudinary ACTIVE — cloud={cloud}, storage={storage}")
    else:
        print(f"   WARNING: Keys set but DEFAULT_FILE_STORAGE is not Cloudinary: {storage}")
PYEOF
