[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Context,
    [ValidateRange(1, 65535)][int]$Port = 3000
)

$ErrorActionPreference = 'Stop'
if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { throw 'kubectl is required.' }
Write-Host "Grafana: http://127.0.0.1:$Port (Ctrl+C to stop the tunnel)."
& kubectl --context $Context -n monitoring port-forward --address 127.0.0.1 service/monitoring-grafana "${Port}:80"
if ($LASTEXITCODE -ne 0) { throw "Grafana port-forward failed with exit code $LASTEXITCODE." }
