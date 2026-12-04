[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    throw 'docker was not found in PATH.'
}

foreach ($app in @('backend', 'frontend', 'backoffice')) {
    $image = "ecommerce-${app}:dev"
    Write-Host "Building $image..."
    & docker build -f (Join-Path $projectRoot "$app\Dockerfile") -t $image $projectRoot
    if ($LASTEXITCODE -ne 0) {
        throw "Building $image failed with exit code $LASTEXITCODE."
    }
}

Write-Host 'Application images built locally. Load them into kind separately before deployment.'
