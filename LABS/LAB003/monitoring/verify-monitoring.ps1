[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Context,
    [ValidateRange(1, 65535)][int]$Port = 19090,
    [ValidateRange(30, 600)][int]$TimeoutSeconds = 180
)

$ErrorActionPreference = 'Stop'
if (-not (Get-Command kubectl.exe -ErrorAction SilentlyContinue)) { throw 'kubectl.exe is required.' }
$nodesJson = & kubectl.exe --context $Context get nodes -o json
if ($LASTEXITCODE -ne 0) { throw 'Cannot read Kubernetes nodes for coverage verification.' }
$nodes = ($nodesJson -join "`n") | ConvertFrom-Json
$nodeCount = @($nodes.items).Count
if ($nodeCount -eq 0) { throw 'No Kubernetes nodes returned.' }
$temporary = Join-Path ([System.IO.Path]::GetTempPath()) ('monitor-verify-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temporary | Out-Null
$process = $null
try {
    $escapedContext = $Context -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1'
    $arguments = "--context `"$escapedContext`" -n monitoring port-forward --address 127.0.0.1 service/monitoring-kube-prometheus-prometheus ${Port}:9090"
    $process = Start-Process -FilePath 'kubectl.exe' -ArgumentList $arguments -PassThru -NoNewWindow `
        -RedirectStandardOutput (Join-Path $temporary 'stdout.log') `
        -RedirectStandardError (Join-Path $temporary 'stderr.log')
    $checks = [ordered]@{
        'frontend' = 'up{namespace="ecommerce",service="frontend-metrics"} == 1'
        'backend' = 'up{namespace="ecommerce",service="backend-metrics"} == 1'
        'backoffice' = 'up{namespace="ecommerce",service="backoffice-metrics"} == 1'
        'flask metrics' = 'count(count by (service) (ecommerce_http_requests_total{namespace="ecommerce"})) >= 3'
        'mysql exporter' = 'up{namespace="monitoring",service="ecommerce-mysql-exporter"} == 1'
        'mysql connection' = 'mysql_up == 1'
        'mysql global status' = 'mysql_global_status_threads_connected >= 0'
        'mysql collectors' = 'count(mysql_exporter_collector_success{collector=~"collect.global_status|collect.global_variables"} == 1) >= 2'
        'kubernetes objects' = 'count(kube_pod_info) > 0'
        'nodes' = "count(count by (nodename) (node_uname_info)) >= $nodeCount"
    }
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        if ($process.HasExited) { throw "Prometheus port-forward stopped: $(Get-Content (Join-Path $temporary 'stderr.log') -Raw)" }
        $missing = [System.Collections.Generic.List[string]]::new()
        foreach ($name in $checks.Keys) {
            $query = [uri]::EscapeDataString($checks[$name])
            try {
                $response = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/api/v1/query?query=$query" -TimeoutSec 5
                if ($response.status -ne 'success' -or @($response.data.result).Count -eq 0) { $missing.Add($name) }
            } catch {
                $missing.Add("$name (Prometheus query unavailable: $($_.Exception.Message))")
            }
        }
        if ($missing.Count -eq 0) {
            Write-Host 'PASS: Flask, MySQL, Kubernetes and node metrics are available in Prometheus.'
            return
        }
        Start-Sleep -Seconds 5
    } while ((Get-Date) -lt $deadline)
    throw "Telemetry verification timed out. Missing: $($missing -join ', '). Check targets, logs, NetworkPolicy and collector permissions."
} finally {
    if ($process -and -not $process.HasExited) { Stop-Process -Id $process.Id }
    Remove-Item -LiteralPath $temporary -Recurse -Force
}
