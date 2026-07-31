# 下载并安装 platform-tools 到 desktop-go/tools/platform-tools/
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $root "tools\platform-tools"
$zip = Join-Path $env:TEMP "platform-tools-latest-windows.zip"
$url = "https://dl.google.com/android/repository/platform-tools-latest-windows.zip"

Write-Host "下载 Platform-Tools ..."
Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing

Write-Host "解压到 $dest ..."
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Expand-Archive -Path $zip -DestinationPath (Join-Path $env:TEMP "pt-unpack") -Force
Copy-Item -Path (Join-Path $env:TEMP "pt-unpack\platform-tools\*") -Destination $dest -Force

Remove-Item $zip -Force -ErrorAction SilentlyContinue
Write-Host "完成。请重启影伴 desktop-go。"
