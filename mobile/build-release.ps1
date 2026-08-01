#Requires -Version 5.1
<#
.SYNOPSIS
  One-click PhotoMate Android release build (signed APK / optional AAB).

.PARAMETER Aab
  Also build Google Play App Bundle (.aab).

.PARAMETER NoObfuscate
  Disable Dart obfuscation (enabled by default).

.PARAMETER OpenOut
  Open output folder when finished.

.EXAMPLE
  .\build-release.ps1
  .\build-release.ps1 -Aab -OpenOut
#>
param(
    [switch]$Aab,
    [switch]$NoObfuscate,
    [switch]$OpenOut
)

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
Set-Location $Root

function Write-Step([string]$Message) {
    Write-Host ""
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Fail([string]$Message) {
    Write-Host ""
    Write-Host "ERROR: $Message" -ForegroundColor Red
    exit 1
}

Write-Step "Check signing and environment"

$KeyProps = Join-Path $Root "android\key.properties"
$Keystore = Join-Path $Root "android\photomate-release.jks"
if (-not (Test-Path $KeyProps)) {
    Fail "Missing android\key.properties. See android\key.properties.example."
}
if (-not (Test-Path $Keystore)) {
    Fail "Missing android\photomate-release.jks"
}

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Fail "flutter not found in PATH."
}

$Pubspec = Join-Path $Root "pubspec.yaml"
$VersionLine = (Select-String -Path $Pubspec -Pattern '^version:\s*(.+)$').Matches.Groups[1].Value.Trim()
if (-not $VersionLine) { Fail "Cannot read version from pubspec.yaml" }
$VersionName = ($VersionLine -split '\+')[0]
$VersionCode = if ($VersionLine -match '\+(\d+)') { $Matches[1] } else { "1" }

Write-Host "Version: $VersionName ($VersionCode)"
Write-Host "Keystore: photomate-release.jks"

Write-Step "flutter pub get"
flutter pub get
if ($LASTEXITCODE -ne 0) { Fail "flutter pub get failed" }

$SymbolDir = Join-Path $Root "build\symbols"
New-Item -ItemType Directory -Force -Path $SymbolDir | Out-Null

$BuildArgs = @("build", "apk", "--release", "--strip")
if (-not $NoObfuscate) {
    $BuildArgs += @("--obfuscate", "--split-debug-info=$SymbolDir")
}

Write-Step "flutter build apk --release"
flutter @BuildArgs
if ($LASTEXITCODE -ne 0) { Fail "APK build failed" }

$SrcApk = Join-Path $Root "build\app\outputs\flutter-apk\app-release.apk"
if (-not (Test-Path $SrcApk)) {
    Fail "APK not found: $SrcApk"
}

$OutDir = Join-Path $Root "dist"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$Stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$NamedApk = Join-Path $OutDir "photomate-$VersionName+$VersionCode-$Stamp.apk"
$DistApk = Join-Path $OutDir "photomate.apk"

Copy-Item -Force $SrcApk $NamedApk
Copy-Item -Force $SrcApk $DistApk

$DesktopCandidates = @(
    (Join-Path $Root "..\desktop-go"),
    (Join-Path $Root "..\desktop-go\dist"),
    (Join-Path $Root "..\desktop-go\build"),
    (Join-Path $Root "..\dist")
)
foreach ($dir in $DesktopCandidates) {
    if (Test-Path $dir) {
        $dest = Join-Path $dir "photomate.apk"
        Copy-Item -Force $SrcApk $dest
        Write-Host "Synced: $dest"
    }
}

$DistAab = $null
if ($Aab) {
    Write-Step "flutter build appbundle --release"
    $AabArgs = @("build", "appbundle", "--release", "--strip")
    if (-not $NoObfuscate) {
        $AabArgs += @("--obfuscate", "--split-debug-info=$SymbolDir")
    }
    flutter @AabArgs
    if ($LASTEXITCODE -ne 0) { Fail "AAB build failed" }

    $SrcAab = Join-Path $Root "build\app\outputs\bundle\release\app-release.aab"
    if (-not (Test-Path $SrcAab)) {
        Fail "AAB not found: $SrcAab"
    }
    $DistAab = Join-Path $OutDir "PhotoMate-$VersionName+$VersionCode-$Stamp.aab"
    Copy-Item -Force $SrcAab $DistAab
    Copy-Item -Force $SrcAab (Join-Path $OutDir "app-release.aab")
}

Write-Step "Verify APK signature"
$ApkSigner = $null
$SdkRoot = $env:ANDROID_HOME
if (-not $SdkRoot) { $SdkRoot = $env:ANDROID_SDK_ROOT }
if ($SdkRoot) {
    $ApkSigner = Get-ChildItem -Path (Join-Path $SdkRoot "build-tools") -Filter "apksigner.bat" -Recurse -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending |
        Select-Object -First 1 -ExpandProperty FullName
}
if ($ApkSigner) {
    & $ApkSigner verify --print-certs $DistApk
    if ($LASTEXITCODE -ne 0) {
        Write-Host "WARN: apksigner verify failed" -ForegroundColor Yellow
    } else {
        Write-Host "Signature OK" -ForegroundColor Green
    }
} else {
    Write-Host "apksigner not found, skip verify" -ForegroundColor Yellow
}

$sizeMb = [math]::Round((Get-Item $DistApk).Length / 1MB, 2)

Write-Host ""
Write-Host "======== RELEASE OUTPUT ========" -ForegroundColor Green
Write-Host "Version:  $VersionName+$VersionCode"
Write-Host "APK:      $DistApk  ($sizeMb MB)"
Write-Host "Named:    $NamedApk"
if ($DistAab) {
    Write-Host "AAB:      $DistAab"
}
if (-not $NoObfuscate) {
    Write-Host "Symbols:  $SymbolDir  (keep for crash symbolication)"
}
Write-Host "================================"
Write-Host ""
Write-Host "Distribute:" -ForegroundColor Cyan
Write-Host "  Sideload / desktop QR install : dist\photomate.apk"
Write-Host "  Google Play                   : .\build-release.ps1 -Aab"
Write-Host "  Bump version                  : edit pubspec.yaml version"

if ($OpenOut) {
    Invoke-Item $OutDir
}

exit 0
