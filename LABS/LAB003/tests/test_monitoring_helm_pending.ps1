$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot -Parent) 'monitoring\deploy-monitoring.ps1'

function global:kubectl {
    if ($args[0] -ne '--context' -or $args[1] -ne 'test-context') {
        throw 'Missing Kubernetes context.'
    }
    $call = $args -join ' '
    $global:monitorKubectlCalls.Add($call)
    $global:LASTEXITCODE = 0
    if ($call -match 'get nodes') {
        '{"items":[{"metadata":{"name":"node"}}]}'
    } elseif ($call -match 'get namespace monitoring') {
        'namespace/monitoring'
    } elseif ($call -match 'get secret monitoring-grafana-admin') {
        $global:LASTEXITCODE = 1
    }
}

function global:helm {
    $global:monitorHelmCalls.Add(($args -join ' '))
    $global:LASTEXITCODE = $global:monitorHelmExit
    if ($global:monitorHelmExit -eq 0) { $global:monitorHelmResponse }
}

function Reset-MonitorTest {
    $global:monitorKubectlCalls = [System.Collections.Generic.List[string]]::new()
    $global:monitorHelmCalls = [System.Collections.Generic.List[string]]::new()
    $global:monitorHelmExit = 0
    $global:monitorHelmResponse = '[]'
}

try {
    foreach ($status in @('pending-install', 'pending-upgrade', 'pending-rollback')) {
        Reset-MonitorTest
        $global:monitorHelmResponse = "[{`"name`":`"monitoring`",`"status`":`"$status`"}]"
        $failed = $false
        try { & $script -Context 'test-context' } catch {
            $failed = $_.Exception.Message -match 'pending operation'
        }
        if (-not $failed -or ($global:monitorKubectlCalls -match 'get secret|create -f -')) {
            throw "A $status release must block changes to monitoring credentials."
        }
        $expected = "--kube-context test-context --namespace monitoring list --pending --filter ^monitoring`$ -o json"
        if ($global:monitorHelmCalls.Count -ne 1 -or $global:monitorHelmCalls[0] -cne $expected) {
            throw 'Unexpected Helm pending-release query.'
        }
    }

    Reset-MonitorTest
    $failed = $false
    try { & $script -Context 'test-context' } catch {
        $failed = $_.Exception.Message -match 'kubectl failed'
    }
    if (-not $failed -or -not ($global:monitorKubectlCalls -match 'get secret monitoring-grafana-admin')) {
        throw 'An empty pending-release result must allow credential inspection.'
    }

    Reset-MonitorTest
    $global:monitorHelmExit = 1
    $failed = $false
    try { & $script -Context 'test-context' } catch {
        $failed = $_.Exception.Message -match 'Cannot inspect the existing Helm release'
    }
    if (-not $failed -or ($global:monitorKubectlCalls -match 'get secret|create -f -')) {
        throw 'A Helm inspection failure must block changes to monitoring credentials.'
    }
    Write-Host 'PASS: pending releases and Helm errors block monitoring deployment.'
} finally {
    Remove-Item function:\kubectl, function:\helm -ErrorAction SilentlyContinue
}
