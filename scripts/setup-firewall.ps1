# PhotoMate Windows Firewall Setup
# Run in PowerShell as Administrator:
#   Set-ExecutionPolicy -Scope Process Bypass -Force; .\setup-firewall.ps1

$ErrorActionPreference = "Stop"

$rules = @(
    @{ Name = "PhotoMate UDP Discovery"; Proto = "UDP"; Port = "52888" },
    @{ Name = "PhotoMate TCP Signal";  Proto = "TCP"; Port = "52889" },
    @{ Name = "PhotoMate TCP Data";    Proto = "TCP"; Port = "52892" }
)

foreach ($r in $rules) {
    $existing = netsh advfirewall firewall show rule name=$($r.Name) 2>$null
    if ($LASTEXITCODE -eq 0 -and ($existing -match $r.Name)) {
        Write-Host "[skip] $($r.Name)"
        continue
    }
    netsh advfirewall firewall add rule `
        name=$($r.Name) `
        dir=in action=allow `
        protocol=$($r.Proto) `
        localport=$($r.Port) `
        profile=private,public `
        enable=yes | Out-Null
    Write-Host "[ok]   $($r.Name) $($r.Proto) $($r.Port)"
}

Write-Host ""
Write-Host "Done. Restart PhotoMate and retry transfer."
