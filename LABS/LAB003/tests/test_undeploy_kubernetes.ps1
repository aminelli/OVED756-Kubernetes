$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$undeployScript = Join-Path $root 'scripts\undeploy-kubernetes.ps1'
$destroyScript = Join-Path $root 'scripts\destroy-kubernetes.ps1'

function global:kubectl {
    $arguments = @($args)
    $global:cleanupCalls.Add(($arguments -join ' '))
    $global:LASTEXITCODE = 0
    if ($arguments[0] -ne '--context' -or $arguments[1] -ne 'test-context') {
        throw 'kubectl was called without the selected context.'
    }
    if ($global:cleanupFailCall -eq $global:cleanupCalls.Count) {
        $global:LASTEXITCODE = 1
    }
}

function Reset-CleanupTest {
    $global:cleanupCalls = [System.Collections.Generic.List[string]]::new()
    $global:cleanupFailCall = 0
}

try {
    Reset-CleanupTest
    & $undeployScript -Context 'test-context'
    if ($global:cleanupCalls.Count -ne 3) {
        throw 'The non-destructive cleanup must perform the three scoped deletion steps.'
    }
    $allCalls = $global:cleanupCalls -join "`n"
    foreach ($resource in @(
        'deployment/frontend', 'deployment/backend', 'deployment/backoffice', 'statefulset/mysql',
        'service/frontend', 'service/backend', 'service/backoffice', 'service/mysql',
        'ingress/ecommerce', 'horizontalpodautoscaler/backoffice', 'networkpolicy/default-deny'
    )) {
        if (-not $allCalls.Contains($resource)) {
            throw "Missing cleanup target: $resource"
        }
    }
    if ($allCalls -match '(?i)(namespace|persistentvolume|pvc|secret|configmap|resourcequota|limitrange)') {
        throw 'Non-destructive cleanup must not delete preserved resources.'
    }
    if ($global:cleanupCalls[1] -notmatch '--cascade=foreground') {
        throw 'Workload deletion must wait for dependent Pods.'
    }

    Reset-CleanupTest
    $global:cleanupFailCall = 2
    $failed = $false
    try {
        & $undeployScript -Context 'test-context'
    } catch {
        $failed = $_.Exception.Message -match 'kubectl failed'
    }
    if (-not $failed -or $global:cleanupCalls.Count -ne 2) {
        throw 'A failed deletion must stop the non-destructive cleanup.'
    }

    Reset-CleanupTest
    $failed = $false
    try {
        & $destroyScript -Context 'test-context' -ConfirmDeletion 'DELETE ecommerce ON other-context'
    } catch {
        $failed = $_.Exception.Message -match 'Confirmation does not match'
    }
    if (-not $failed -or $global:cleanupCalls.Count -ne 0) {
        throw 'Incorrect confirmation must prevent all kubectl calls.'
    }

    Reset-CleanupTest
    & $destroyScript -Context 'test-context' -ConfirmDeletion 'DELETE ecommerce ON test-context'
    if ($global:cleanupCalls.Count -ne 1 -or
        $global:cleanupCalls[0] -ne '--context test-context delete namespace ecommerce --ignore-not-found --wait=true --timeout=180s') {
        throw 'Full destruction must delete only the intended namespace in the selected context.'
    }

    Reset-CleanupTest
    $global:cleanupFailCall = 1
    $failed = $false
    try {
        & $destroyScript -Context 'test-context' -ConfirmDeletion 'DELETE ecommerce ON test-context'
    } catch {
        $failed = $_.Exception.Message -match 'Deleting namespace ecommerce failed'
    }
    if (-not $failed) {
        throw 'A namespace deletion failure must be surfaced.'
    }
    Write-Host 'PASS: scoped cleanup, preserved resources, confirmation and error handling.'
} finally {
    Remove-Item function:\kubectl -ErrorAction SilentlyContinue
}
