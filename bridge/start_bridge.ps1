param(
    [int]$Port = 8787
)

$ErrorActionPreference = "Stop"
$bridgeScript = Join-Path $PSScriptRoot "t3pad_bridge.py"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) {
    $existingRule = Get-NetFirewallRule -DisplayName "T3Pad Host Bridge" -ErrorAction SilentlyContinue
    if (-not $existingRule) {
        New-NetFirewallRule -DisplayName "T3Pad Host Bridge" -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow | Out-Null
        Write-Output "Opened Windows Firewall TCP port $Port for T3Pad Host Bridge."
    }
}

$lanIPs = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notmatch "^127\.|^169\.254\." }).IPAddress
Write-Output "Host LAN/Tailscale IPs: $($lanIPs -join ', ')"
python $bridgeScript --host 0.0.0.0 --port $Port
