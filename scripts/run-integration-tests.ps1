# PhotoMate integration tests (Windows PowerShell)
# Usage: .\scripts\run-integration-tests.ps1 [-SkipTransfer]

param(
    [switch]$SkipTransfer
)

$ErrorActionPreference = "Continue"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  PhotoMate Integration Tests" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

# 1. Protocol tests
Write-Host "[1/4] Protocol tests..." -ForegroundColor Yellow
node scripts/test-protocol.mjs
if ($LASTEXITCODE -ne 0) {
    Write-Host "[FAIL] Protocol tests failed." -ForegroundColor Red
    exit 1
}
Write-Host "[OK] Protocol tests passed." -ForegroundColor Green

# 2. UDP discovery test
Write-Host ""
Write-Host "[2/4] UDP discovery test..." -ForegroundColor Yellow

$discLog = Join-Path $env:TEMP "photomate_disc.log"
$discErr = Join-Path $env:TEMP "photomate_disc_err.log"
if (Test-Path $discLog) { Remove-Item $discLog -Force -ErrorAction SilentlyContinue }
if (Test-Path $discErr) { Remove-Item $discErr -Force -ErrorAction SilentlyContinue }

$listener = Start-Process -FilePath "node" `
    -ArgumentList "scripts/test-discovery.mjs" `
    -PassThru -NoNewWindow `
    -RedirectStandardOutput $discLog `
    -RedirectStandardError $discErr

Start-Sleep -Seconds 2

$broadcast = Start-Process -FilePath "node" `
    -ArgumentList "scripts/test-discovery.mjs", "--broadcast" `
    -PassThru -NoNewWindow

Start-Sleep -Seconds 5

if ($broadcast -and -not $broadcast.HasExited) {
    Stop-Process -Id $broadcast.Id -Force -ErrorAction SilentlyContinue
}
if ($listener -and -not $listener.HasExited) {
    Stop-Process -Id $listener.Id -Force -ErrorAction SilentlyContinue
}

Start-Sleep -Milliseconds 500

$discContent = ""
if (Test-Path $discLog) {
    $discContent = Get-Content $discLog -Raw -ErrorAction SilentlyContinue
}

if ($discContent -match "DISCOVERY_OK") {
    Write-Host "[OK] UDP discovery works." -ForegroundColor Green
} else {
    Write-Host "[WARN] UDP discovery: no packet received (firewall may block port 52888)." -ForegroundColor DarkYellow
    if ($discContent) {
        Write-Host $discContent
    }
}

# 3. v2 批量传图全生命周期（Go 模拟手机端）
Write-Host ""
Write-Host "[3/4] v2 batch transfer lifecycle (Go)..." -ForegroundColor Yellow
Push-Location "$Root\desktop-go"
go test -count=1 ./internal/transfer/ -run TestV2BatchTransferLifecycle
$v2Exit = $LASTEXITCODE
Pop-Location
if ($v2Exit -ne 0) {
    Write-Host "[FAIL] v2 lifecycle test failed." -ForegroundColor Red
    exit 1
}
Write-Host "[OK] v2 lifecycle test passed." -ForegroundColor Green

# 4. TCP transfer simulation (legacy v1)
if (-not $SkipTransfer) {
    Write-Host ""
    Write-Host "[4/4] TCP transfer simulation (legacy v1)..." -ForegroundColor Yellow

    $srvLog = Join-Path $env:TEMP "photomate_srv.log"
    $srvErr = Join-Path $env:TEMP "photomate_srv_err.log"
    if (Test-Path $srvLog) { Remove-Item $srvLog -Force -ErrorAction SilentlyContinue }
    if (Test-Path $srvErr) { Remove-Item $srvErr -Force -ErrorAction SilentlyContinue }

    $server = Start-Process -FilePath "node" `
        -ArgumentList "scripts/test-transfer.mjs", "--server" `
        -PassThru -NoNewWindow `
        -RedirectStandardOutput $srvLog `
        -RedirectStandardError $srvErr

    Start-Sleep -Seconds 2

    node scripts/test-transfer.mjs --client
    $clientExit = $LASTEXITCODE

    if ($server -and -not $server.HasExited) {
        Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue
    }

    if ($clientExit -ne 0) {
        Write-Host "[FAIL] TCP transfer test failed." -ForegroundColor Red
        if (Test-Path $srvErr) {
            Get-Content $srvErr -ErrorAction SilentlyContinue
        }
        exit 1
    }
    Write-Host "[OK] TCP transfer simulation passed." -ForegroundColor Green
}

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  All tests finished" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Manual E2E steps:" -ForegroundColor White
Write-Host "  1. cd desktop; npm run dev" -ForegroundColor Gray
Write-Host "  2. cd mobile; flutter run" -ForegroundColor Gray
Write-Host "  3. See docs/INTEGRATION.md" -ForegroundColor Gray
Write-Host ""

exit 0
