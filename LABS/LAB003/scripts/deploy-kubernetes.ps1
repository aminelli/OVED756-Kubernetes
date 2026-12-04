[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Context
)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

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

function New-RandomSecret {
    $bytes = New-Object byte[] 32
    $generator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
        return [Convert]::ToBase64String($bytes)
    } finally {
        $generator.Dispose()
    }
}

Push-Location $projectRoot
try {
    Write-Host "Deploying to Kubernetes context: $Context"
    Invoke-Kubectl @('get', 'nodes')
    Invoke-Kubectl @('get', 'storageclass', 'standard')
    Invoke-Kubectl @('apply', '-f', 'k8s/00-namespace.yaml')

    $secretJson = Invoke-Kubectl @(
        'get', 'secret', 'ecommerce-secrets', '-n', 'ecommerce', '--ignore-not-found', '-o', 'json'
    )
    if ($secretJson) {
        $secret = ($secretJson -join "`n") | ConvertFrom-Json
        foreach ($key in @('MYSQL_ROOT_PASSWORD', 'MYSQL_PASSWORD', 'JWT_SECRET_KEY', 'FLASK_SECRET_KEY')) {
            if (-not $secret.data -or -not $secret.data.$key) {
                throw "Existing ecommerce-secrets is missing required key '$key'; it was not modified."
            }
        }
        Write-Host 'Using the existing ecommerce-secrets Secret.'
    } else {
        $pvc = Invoke-Kubectl @(
            'get', 'pvc', 'mysql-data', '-n', 'ecommerce', '--ignore-not-found', '-o', 'name'
        )
        if ($pvc) {
            throw 'mysql-data PVC exists but ecommerce-secrets is missing. Restore the original Secret before deploying.'
        }

        $newSecret = @{
            apiVersion = 'v1'
            kind = 'Secret'
            metadata = @{ name = 'ecommerce-secrets'; namespace = 'ecommerce' }
            type = 'Opaque'
            stringData = @{
                MYSQL_ROOT_PASSWORD = New-RandomSecret
                MYSQL_PASSWORD = New-RandomSecret
                JWT_SECRET_KEY = New-RandomSecret
                FLASK_SECRET_KEY = New-RandomSecret
            }
        } | ConvertTo-Json -Depth 5 -Compress
        $newSecret | & kubectl --context $Context create -f -
        if ($LASTEXITCODE -ne 0) {
            throw "Creating ecommerce-secrets failed with exit code $LASTEXITCODE."
        }
        Write-Host 'Created ecommerce-secrets with randomly generated credentials.'
    }

    $backofficeSecretJson = Invoke-Kubectl @(
        'get', 'secret', 'backoffice-secrets', '-n', 'ecommerce', '--ignore-not-found', '-o', 'json'
    )
    if ($backofficeSecretJson) {
        $backofficeSecret = ($backofficeSecretJson -join "`n") | ConvertFrom-Json
        if (-not $backofficeSecret.data -or -not $backofficeSecret.data.BACKOFFICE_SECRET_KEY) {
            throw 'Existing backoffice-secrets is missing BACKOFFICE_SECRET_KEY; it was not modified.'
        }
        Write-Host 'Using the existing backoffice-secrets Secret.'
    } else {
        $newBackofficeSecret = @{
            apiVersion = 'v1'
            kind = 'Secret'
            metadata = @{ name = 'backoffice-secrets'; namespace = 'ecommerce' }
            type = 'Opaque'
            stringData = @{ BACKOFFICE_SECRET_KEY = New-RandomSecret }
        } | ConvertTo-Json -Depth 5 -Compress
        $newBackofficeSecret | & kubectl --context $Context create -f -
        if ($LASTEXITCODE -ne 0) {
            throw "Creating backoffice-secrets failed with exit code $LASTEXITCODE."
        }
        Write-Host 'Created backoffice-secrets with a random signing key.'
    }

    $initConfig = Invoke-Kubectl @(
        'create', 'configmap', 'mysql-init', '-n', 'ecommerce',
        '--from-file=database/init/001_schema.sql', '--from-file=database/init/002_demo_items.sql',
        '--dry-run=client', '-o', 'json'
    )
    if (-not $initConfig) {
        throw 'kubectl did not generate the mysql-init ConfigMap.'
    }
    ($initConfig -join "`n") | & kubectl --context $Context apply -f -
    if ($LASTEXITCODE -ne 0) {
        throw "Applying mysql-init failed with exit code $LASTEXITCODE."
    }

    foreach ($manifest in @('01-config.yaml', '03-storage.yaml', '04-mysql.yaml')) {
        Invoke-Kubectl @('apply', '-f', "k8s/$manifest")
    }
    Invoke-Kubectl @('-n', 'ecommerce', 'rollout', 'status', 'statefulset/mysql', '--timeout=360s')

    Invoke-Kubectl @('apply', '-f', 'k8s/05-apps.yaml')
    Invoke-Kubectl @('apply', '-f', 'k8s/09-backoffice.yaml')
    Invoke-Kubectl @('apply', '-f', 'k8s/07-network-policy.yaml')
    Invoke-Kubectl @(
        '-n', 'ecommerce', 'delete', 'networkpolicy',
        'ecommerce-traffic', 'backend-db-egress', 'backoffice-ingress', 'backend-proxy-ingress',
        '--ignore-not-found'
    )
    Invoke-Kubectl @('-n', 'ecommerce', 'rollout', 'status', 'deployment/backend', '--timeout=180s')
    Invoke-Kubectl @('-n', 'ecommerce', 'rollout', 'status', 'deployment/frontend', '--timeout=180s')
    Invoke-Kubectl @('-n', 'ecommerce', 'rollout', 'status', 'deployment/backoffice', '--timeout=180s')

    Write-Host 'Kubernetes deployment is ready.'
} finally {
    Pop-Location
}
