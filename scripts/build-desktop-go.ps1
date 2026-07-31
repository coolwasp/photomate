# Build Go + Fyne desktop (Windows)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot\..\desktop-go

if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    Write-Error "Go not found. Install from https://go.dev/dl/"
}

if (-not (Get-Command gcc -ErrorAction SilentlyContinue)) {
    $candidates = @(
        "D:\MinGW\mingw64\bin",
        "D:\msys64\mingw64\bin",
        "C:\msys64\mingw64\bin",
        "$env:USERPROFILE\scoop\apps\mingw\current\bin"
    )
    foreach ($dir in $candidates) {
        if (Test-Path "$dir\gcc.exe") {
            $env:Path = "$dir;$env:Path"
            Write-Host "Added MinGW to PATH: $dir"
            break
        }
    }
    if (-not (Get-Command gcc -ErrorAction SilentlyContinue)) {
        Write-Warning "gcc not found. Fyne needs MinGW/MSYS2. See desktop-go/README.md"
    }
}

go mod tidy
go build -ldflags "-H=windowsgui" -o "PhotoMate.exe" ./cmd/photomate
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "Output: desktop-go/PhotoMate.exe"

$apk = Join-Path $PSScriptRoot "..\mobile\build\app\outputs\flutter-apk\app-release.apk"
if (Test-Path $apk) {
    Copy-Item $apk (Join-Path (Get-Location) "app-release.apk") -Force
    Write-Host "Copied APK next to exe: app-release.apk"
}
