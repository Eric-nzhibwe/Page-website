# ─── PAGE local development helper ────────────────────────────────────────────
# Usage:  .\run_dev.ps1
#         .\run_dev.ps1 -Port 8001
#
# Runs the Django dev server on HTTP only.
# Never use this script on a production machine.
# ───────────────────────────────────────────────────────────────────────────────

param(
    [int]$Port = 8001
)

$ErrorActionPreference = "Stop"

# Activate virtual environment if it exists
$venvPaths = @(".venv\Scripts\Activate.ps1", "venv\Scripts\Activate.ps1", ".env\Scripts\Activate.ps1")
foreach ($p in $venvPaths) {
    if (Test-Path $p) {
        Write-Host "Activating virtualenv: $p" -ForegroundColor Cyan
        & $p
        break
    }
}

# Confirm DEBUG=True is set
$envFile = ".env"
if (Test-Path $envFile) {
    $debugLine = Get-Content $envFile | Where-Object { $_ -match "^DEBUG\s*=" }
    if ($debugLine -notmatch "True") {
        Write-Warning ".env has DEBUG != True. Setting it now..."
        (Get-Content $envFile) -replace "^DEBUG\s*=.*", "DEBUG=True" | Set-Content $envFile
    }
}

Write-Host ""
Write-Host "========================================" -ForegroundColor Green
Write-Host "  PAGE Dev Server" -ForegroundColor Green
Write-Host "  http://127.0.0.1:$Port" -ForegroundColor Yellow
Write-Host "  Open the URL above in your browser." -ForegroundColor Yellow
Write-Host "  NEVER open https:// locally." -ForegroundColor Red
Write-Host "========================================" -ForegroundColor Green
Write-Host ""

# Run migrations first
Write-Host "Running migrations..." -ForegroundColor Cyan
python manage.py migrate --run-syncdb 2>&1 | Select-String -NotMatch "^No migrations"

Write-Host ""
Write-Host "Starting server on port $Port..." -ForegroundColor Cyan

# Start on 127.0.0.1 (not localhost) to avoid any hostname-based HSTS entries
python manage.py runserver "127.0.0.1:$Port"
