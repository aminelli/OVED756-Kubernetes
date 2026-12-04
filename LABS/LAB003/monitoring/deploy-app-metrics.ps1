[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Context,
    [Parameter(Mandatory = $true)][ValidatePattern('^[a-z0-9][a-z0-9-]*$')][string]$KindCluster
)

$ErrorActionPreference = 'Stop'
$toolDirectory = Join-Path $env:LOCALAPPDATA 'EcommerceMonitoring\bin'
if (Test-Path -LiteralPath $toolDirectory) { $env:PATH = "$toolDirectory;$env:PATH" }
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
foreach ($command in @('kubectl', 'docker', 'kind')) {
    if (-not (Get-Command $command -ErrorAction SilentlyContinue)) { throw "$command is required." }
}
$nodeJson = & kubectl --context $Context get nodes -o json
if ($LASTEXITCODE -ne 0) { throw 'Cannot read Kubernetes nodes.' }
$nodes = ($nodeJson -join "`n") | ConvertFrom-Json
if (-not $nodes.items) { throw 'No Kubernetes nodes found.' }
foreach ($node in $nodes.items) {
    $name = [string]$node.metadata.name
    if ($name -notmatch '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$' -or
        $node.spec.providerID -cne "kind://docker/$KindCluster/$name") {
        throw "Node $name does not belong to kind cluster $KindCluster."
    }
    $json = & docker inspect $name --format '{{json .Config.Labels}}'
    if ($LASTEXITCODE -ne 0) { throw "Cannot inspect Docker node $name." }
    $labels = $json | ConvertFrom-Json
    if ($labels.'io.x-k8s.kind.cluster' -cne $KindCluster) { throw "Docker node $name does not match the selected cluster." }
}

$tag = 'monitor-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
foreach ($app in @('backend', 'frontend', 'backoffice')) {
    $image = "ecommerce-${app}:$tag"
    & docker build -f (Join-Path $root "$app\Dockerfile") -t $image $root
    if ($LASTEXITCODE -ne 0) { throw "Image build failed: $image." }
    & kind load docker-image $image --name $KindCluster
    if ($LASTEXITCODE -ne 0) { throw "Failed to load $image into kind cluster $KindCluster." }
}

foreach ($app in @('backend', 'frontend', 'backoffice')) {
    $patch = @{
        spec = @{ template = @{ spec = @{ containers = @(@{
            name = $app
            image = "ecommerce-${app}:$tag"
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
    if ($LASTEXITCODE -ne 0) { throw "Rollout failed for deployment/$app." }
}
Write-Host "Application images deployed with metrics: tag $tag."
