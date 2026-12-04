[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Context
)

$ErrorActionPreference = 'Stop'
if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { throw 'kubectl is required.' }
$nodeJson = & kubectl --context $Context get nodes -o json
if ($LASTEXITCODE -ne 0) { throw 'Cannot read Kubernetes nodes.' }
$nodes = ($nodeJson -join "`n") | ConvertFrom-Json
if (-not $nodes.items) { throw 'No Kubernetes nodes found.' }
foreach ($app in @('backend', 'frontend', 'backoffice')) {
    $patch = @{
        spec = @{ template = @{ spec = @{ containers = @(@{
            name = $app
            env = @(@{ name = 'METRICS_ENABLED'; value = 'true' })
        }) } } }
    } | ConvertTo-Json -Depth 10 -Compress
    $patchFile = Join-Path ([System.IO.Path]::GetTempPath()) ("monitor-patch-" + [guid]::NewGuid().ToString('N') + '.json')
    try {
        [System.IO.File]::WriteAllText($patchFile, $patch, (New-Object System.Text.UTF8Encoding($false)))
        & kubectl --context $Context -n ecommerce patch "deployment/$app" --type strategic --patch-file $patchFile
        if ($LASTEXITCODE -ne 0) { throw "Failed to patch deployment/$app." }
    } finally {
        if (Test-Path -LiteralPath $patchFile) { Remove-Item -LiteralPath $patchFile -Force }
    }
    & kubectl --context $Context -n ecommerce rollout status "deployment/$app" --timeout=240s
    if ($LASTEXITCODE -ne 0) {
        throw "Rollout failed for deployment/$app. Inspect the deployment and pod events."
    }
}
Write-Host 'Metrics enabled on the existing application deployments.'
