# PhotoMate build script (Windows)
# Usage: .\scripts\build-all.ps1 [-SkipMobile] [-SkipDesktop] [-Electron]

param(
    [switch]$SkipMobile,
    [switch]$SkipDesktop,
    [switch]$Electron
)

$ErrorActionPreference = "Continue"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  PhotoMate Build (Windows)" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# 0. Protocol tests
Write-Host ""
Write-Host "[0] Protocol tests..." -ForegroundColor Yellow
node scripts/test-protocol.mjs
if ($LASTEXITCODE -ne 0) { exit 1 }

# 1. Desktop
if (-not $SkipDesktop) {
    if ($Electron) {
        Write-Host ""
        Write-Host "[1] Build Electron desktop (legacy)..." -ForegroundColor Yellow
        Set-Location "$Root\desktop"

        if (-not (Test-Path node_modules)) {
            Write-Host "  npm install..."
            npm config set electron_mirror https://npmmirror.com/mirrors/electron/ 2>$null
            $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/"
            npm install
        }

        Write-Host "  TypeScript check..."
        npm run typecheck
        if ($LASTEXITCODE -ne 0) { exit 1 }

        Write-Host "  Vite build..."
        npx vite build
        if ($LASTEXITCODE -ne 0) { exit 1 }

        Write-Host "  Electron package..."
        $env:ELECTRON_MIRROR = "https://npmmirror.com/mirrors/electron/"
        npx electron-builder --win portable --publish never
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  [WARN] electron-builder failed (check network / mirror)." -ForegroundColor DarkYellow
        } else {
            Write-Host "  [OK] Output: desktop\release\" -ForegroundColor Green
        }

        Set-Location $Root
    } else {
        Write-Host ""
        Write-Host "[1] Build Go + Fyne desktop..." -ForegroundColor Yellow
        & "$Root\scripts\build-desktop-go.ps1"
        if ($LASTEXITCODE -ne 0) {
            Write-Host "  [WARN] desktop-go build failed (need Go + gcc for Fyne)." -ForegroundColor DarkYellow
        }
    }
}

# 2. Android APK
if (-not $SkipMobile) {
    Write-Host ""
    Write-Host "[2] Build Android APK..." -ForegroundColor Yellow
    $flutter = Get-Command flutter -ErrorAction SilentlyContinue

    if ($flutter) {
        Set-Location "$Root\mobile"
        flutter pub get
        if (-not (Test-Path android\gradlew.bat)) {
            Write-Host "  flutter create (first time)..."
            flutter create . --org com.photomate --project-name photomate
        }
        flutter build apk --release
        if ($LASTEXITCODE -eq 0) {
            Write-Host "  [OK] mobile\build\app\outputs\flutter-apk\app-release.apk" -ForegroundColor Green
            if (-not $SkipDesktop -and -not $Electron) {
                $apk = "$Root\mobile\build\app\outputs\flutter-apk\app-release.apk"
                $dest = "$Root\desktop-go\photomate.apk"
                if (Test-Path $apk) {
                    Copy-Item $apk $dest -Force
                    Write-Host "  [OK] APK copied to desktop-go\photomate.apk" -ForegroundColor Green
                }
            }
        } else {
            Write-Host "  [FAIL] APK build failed." -ForegroundColor Red
        }
        Set-Location $Root
    } else {
        Write-Host "  [SKIP] Flutter not in PATH." -ForegroundColor DarkYellow
    }
}

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Build finished" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Artifacts:" -ForegroundColor White
if ($Electron) {
    Write-Host "  PC:  desktop\release\*.exe" -ForegroundColor Gray
} else {
    Write-Host "  PC:  desktop-go\PhotoMate.exe" -ForegroundColor Gray
}
Write-Host "  APK: desktop-go\photomate.apk (from flutter app-release.apk)" -ForegroundColor Gray
Write-Host ""
