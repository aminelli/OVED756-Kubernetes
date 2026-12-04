[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Context
)

$ErrorActionPreference = 'Stop'
if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
    throw 'kubectl was not found in PATH.'
}

function Invoke-Kubectl {
    param([string[]]$Arguments)

    & kubectl --context $Context @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "kubectl failed with exit code $LASTEXITCODE."
    }
}

Write-Host "Removing ecommerce workloads from Kubernetes context: $Context"
Invoke-Kubectl @(
    '-n', 'ecommerce', 'delete',
    'ingress/ecommerce', 'horizontalpodautoscaler/frontend',
    'horizontalpodautoscaler/backend', 'horizontalpodautoscaler/backoffice',
    '--ignore-not-found', '--wait=true', '--timeout=180s'
)
Invoke-Kubectl @(
    '-n', 'ecommerce', 'delete',
    'deployment/frontend', 'deployment/backend', 'deployment/backoffice', 'statefulset/mysql',
    '--ignore-not-found', '--cascade=foreground', '--wait=true', '--timeout=180s'
)
Invoke-Kubectl @(
    '-n', 'ecommerce', 'delete',
    'service/frontend', 'service/backend', 'service/backoffice', 'service/mysql',
    'networkpolicy/default-deny', 'networkpolicy/frontend-traffic', 'networkpolicy/backoffice-traffic',
    'networkpolicy/backend-traffic', 'networkpolicy/mysql-traffic',
    'networkpolicy/ecommerce-traffic', 'networkpolicy/backend-db-egress',
    'networkpolicy/backoffice-ingress', 'networkpolicy/backend-proxy-ingress',
    '--ignore-not-found', '--wait=true', '--timeout=180s'
)
Write-Host 'Workloads and named networking resources removed. Namespace, PVC, Secrets, ConfigMaps and quota are preserved.'
