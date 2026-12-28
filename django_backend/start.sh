#!/usr/bin/env bash
# ── PAGE start script (Railway / Render) ──────────────────────────────────────
set -e

MAX_RETRIES=3
RETRY_DELAY=10

echo "==> Running database migrations..."
for i in $(seq 1 $MAX_RETRIES); do
    if python3 manage.py migrate --no-input; then
        echo "==> Migrations complete."
        break
    fi
    if [ "$i" = "$MAX_RETRIES" ]; then
        echo "   FATAL: Migrations failed after $MAX_RETRIES attempts."
        exit 1
    fi
    echo "   Attempt $i/$MAX_RETRIES failed. Retrying in ${RETRY_DELAY}s..."
    sleep $RETRY_DELAY
done

echo "==> Ensuring superuser exists..."
python3 manage.py ensure_superuser || echo "   WARNING: ensure_superuser failed (env vars may not be set)."

echo "==> Restoring users from Firebase Auth + Firestore..."
python3 manage.py restore_users_from_firebase || echo "   WARNING: restore_users_from_firebase failed."

echo "==> Hydrating Postgres from Firestore (challenges, alliances, social)..."
python3 manage.py hydrate_postgres_from_firestore --only challenges || echo "   WARNING: challenge hydration failed."
python3 manage.py hydrate_postgres_from_firestore --only alliances  || echo "   WARNING: alliance hydration failed."
python3 manage.py hydrate_postgres_from_firestore --only social     || echo "   WARNING: social hydration failed."

echo "==> Syncing users to Firestore backup..."
python3 manage.py sync_users_to_firestore || echo "   WARNING: Firestore sync failed."

echo "==> Starting uvicorn..."
python3 -c "
import os, django
os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'page_platform.settings')
django.setup()
from django.conf import settings
backend = settings.CHANNEL_LAYERS.get('default', {}).get('BACKEND', 'unknown')
ws_mode = 'Redis (real-time WebSockets enabled)' if 'redis' in backend.lower() else 'InMemoryChannelLayer (polling fallback)'
print(f'==> Channel layer: {ws_mode}')
" 2>/dev/null || true

exec uvicorn page_platform.asgi:application \
    --host 0.0.0.0 \
    --port "${PORT:-8000}" \
    --workers 1 \
    --lifespan on
