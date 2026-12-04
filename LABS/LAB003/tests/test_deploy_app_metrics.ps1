$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot -Parent) 'monitoring\deploy-app-metrics.ps1'

function global:docker { throw 'Docker must not be used by the monitoring deployment.' }

function global:kubectl {
    if ($args[0] -ne '--context' -or $args[1] -ne 'test-context') {
        throw 'Missing Kubernetes context.'
    }
    $call = $args -join ' '
    $global:monitorKubectlCalls.Add($call)
    $global:LASTEXITCODE = 0
    if ($call -match 'get nodes') {
        '{"items":[{"metadata":{"name":"node-without-provider-id"}}]}'
    } elseif ($call -match ' patch ') {
        $index = [array]::IndexOf($args, '--patch-file')
        $global:monitorPatches.Add((Get-Content -LiteralPath $args[$index + 1] -Raw | ConvertFrom-Json))
        if ($global:monitorPatchFailure) { $global:LASTEXITCODE = 1 }
    } elseif ($call -match 'rollout status' -and $global:monitorRolloutFailure) {
        $global:LASTEXITCODE = 1
    }
}

function global:kind { throw 'The kind CLI must not be used.' }

function Reset-MonitorTest {
    $global:monitorKubectlCalls = [System.Collections.Generic.List[string]]::new()
    $global:monitorPatches = [System.Collections.Generic.List[object]]::new()
    $global:monitorPatchFailure = $false
    $global:monitorRolloutFailure = $false
}

try {
    Reset-MonitorTest
    & $script -Context 'test-context'
    if ($global:monitorPatches.Count -ne 3) {
        throw 'Expected three deployment patches.'
    }
    foreach ($app in @('backend', 'frontend', 'backoffice')) {
        $container = @($global:monitorPatches | ForEach-Object { $_.spec.template.spec.containers } |
            Where-Object { $_.name -eq $app })
        if ($container.Count -ne 1 -or $container[0].PSObject.Properties['image'] -or
            $container[0].PSObject.Properties['imagePullPolicy'] -or
            $container[0].env[0].name -ne 'METRICS_ENABLED' -or $container[0].env[0].value -ne 'true') {
            throw "Unexpected patch for $app."
        }
        if (-not ($global:monitorKubectlCalls -match "rollout status deployment/$app")) {
            throw "Missing rollout check for $app."
        }
    }

    Reset-MonitorTest
    $global:monitorPatchFailure = $true
    $failed = $false
    try { & $script -Context 'test-context' } catch { $failed = $_.Exception.Message -match 'Failed to patch deployment' }
    if (-not $failed -or $global:monitorPatches.Count -ne 1 -or ($global:monitorKubectlCalls -match 'rollout status')) {
        throw 'A failed patch must stop before rollout and subsequent deployments.'
    }

    Reset-MonitorTest
    $global:monitorRolloutFailure = $true
    $failed = $false
    try { & $script -Context 'test-context' } catch { $failed = $_.Exception.Message -match 'Rollout failed' }
    if (-not $failed -or $global:monitorPatches.Count -ne 1) {
        throw 'A failed rollout must stop before subsequent deployments.'
    }
    Write-Host 'PASS: metric patches preserve images and report failures without Docker or kind.'
} finally {
    Remove-Item function:\docker, function:\kubectl, function:\kind -ErrorAction SilentlyContinue
}
