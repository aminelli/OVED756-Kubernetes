[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Context,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ConfirmDeletion
)

$ErrorActionPreference = 'Stop'
$requiredConfirmation = "DELETE ecommerce ON $Context"
if ($ConfirmDeletion -cne $requiredConfirmation) {
    throw "Confirmation does not match '$requiredConfirmation'; nothing was deleted."
}
if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
    throw 'kubectl was not found in PATH.'
}

Write-Warning "Deleting the entire ecommerce namespace in context '$Context', including all workloads, Secrets and PVCs. Persistent data may be permanently deleted."
& kubectl --context $Context delete namespace ecommerce --ignore-not-found --wait=true --timeout=180s
if ($LASTEXITCODE -ne 0) {
    throw "Deleting namespace ecommerce failed with exit code $LASTEXITCODE; check the namespace and storage status."
}
Write-Host 'Namespace ecommerce is absent. Check the persistent volume reclaim status separately.'
