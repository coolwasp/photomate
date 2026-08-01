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

# 将应用图标嵌入 exe（资源管理器 / 任务栏固定图标）
$cmdDir = Join-Path (Get-Location) "cmd\photomate"
$icoSrc = Join-Path (Get-Location) "internal\app\assets\app_icon.ico"
$icoDst = Join-Path $cmdDir "app_icon.ico"
if (Test-Path $icoSrc) {
    Copy-Item $icoSrc $icoDst -Force
}
$goBin = Join-Path (go env GOPATH) "bin"
if (Test-Path $goBin) { $env:Path = "$goBin;$env:Path" }
if (-not (Get-Command go-winres -ErrorAction SilentlyContinue)) {
    Write-Host "Installing go-winres for exe icon embedding..."
    go install github.com/tc-hib/go-winres@latest
}
if (Get-Command go-winres -ErrorAction SilentlyContinue) {
    Push-Location $cmdDir
    try {
        Get-ChildItem -Filter "rsrc_windows_*.syso" -ErrorAction SilentlyContinue | Remove-Item -Force
        go-winres simply --icon app_icon.ico --manifest gui --product-version "1.0.1.0" --file-version "1.0.1.0"
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "go-winres failed; continuing without embedded exe icon"
        } else {
            Write-Host "Embedded Windows icon via go-winres"
        }
    } finally {
        Pop-Location
    }
} else {
    Write-Warning "go-winres not available; exe file icon may stay default"
}

go build -ldflags "-H=windowsgui" -o "PhotoMate.exe" ./cmd/photomate
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "Output: desktop-go/PhotoMate.exe"

$apkCandidates = @(
    (Join-Path $PSScriptRoot "..\mobile\dist\photomate.apk"),
    (Join-Path $PSScriptRoot "..\mobile\dist\app-release.apk"),
    (Join-Path $PSScriptRoot "..\mobile\build\app\outputs\flutter-apk\app-release.apk")
)
foreach ($apk in $apkCandidates) {
    if (Test-Path $apk) {
        Copy-Item $apk (Join-Path (Get-Location) "photomate.apk") -Force
        Write-Host "Copied APK next to exe: photomate.apk"
        break
    }
}
