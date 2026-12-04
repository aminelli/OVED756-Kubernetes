$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot -Parent) 'monitoring\deploy-monitoring.ps1'

function global:kubectl {
    begin {
        $arguments = @($args)
        $inputLines = [System.Collections.Generic.List[string]]::new()
    }
    process {
        if ($null -ne $_) { $inputLines.Add([string]$_) }
    }
    end {
        if ($arguments[0] -ne '--context' -or $arguments[1] -ne 'test-context') {
            throw 'Missing Kubernetes context.'
        }
        $call = $arguments -join ' '
        $global:grafanaKubectlCalls.Add($call)
        $global:LASTEXITCODE = 0
        if ($call -match 'get nodes') {
            '{"items":[{"metadata":{"name":"node"}}]}'
        } elseif ($call -match 'get namespace monitoring') {
            'namespace/monitoring'
        } elseif ($call -match 'get secret monitoring-grafana-admin') {
            if ($global:grafanaSecretState -eq 'present') {
                '{"data":{"admin-user":"YWRtaW4=","admin-password":"dGVzdA=="}}'
            } elseif ($global:grafanaSecretState -eq 'incomplete') {
                '{"data":{"admin-user":"YWRtaW4="}}'
            }
        } elseif ($call -match 'get secret -l owner=helm,name=monitoring') {
            if ($global:grafanaReleaseExists) { 'secret/helm-release' }
        } elseif ($call -match 'get pvc monitoring-grafana') {
            if ($global:grafanaPvcExists) { 'persistentvolumeclaim/monitoring-grafana' }
        } elseif ($call -match 'create -f -') {
            $global:grafanaCreated.Add((($inputLines -join "`n") | ConvertFrom-Json))
            'secret created'
        } elseif ($call -match 'get secret ecommerce-mysql-exporter') {
            $config = "[client]`nuser=ecommerce_metrics`npassword=$('a' * 64)`n"
            $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($config))
            "{`"data`":{`"my.cnf`":`"$encoded`"}}"
        } elseif ($call -match 'exec -i statefulset/mysql') {
            '1'
        }
    }
}

function global:helm {
    $call = $args -join ' '
    $global:grafanaHelmCalls.Add($call)
    if ($call -match ' list ') {
        $global:LASTEXITCODE = 0
        '[]'
    } else {
        $global:LASTEXITCODE = 1
    }
}

function Reset-GrafanaTest {
    $global:grafanaKubectlCalls = [System.Collections.Generic.List[string]]::new()
    $global:grafanaHelmCalls = [System.Collections.Generic.List[string]]::new()
    $global:grafanaCreated = [System.Collections.Generic.List[object]]::new()
    $global:grafanaSecretState = 'missing'
    $global:grafanaPvcExists = $false
    $global:grafanaReleaseExists = $false
}

try {
    Reset-GrafanaTest
    $failed = $false
    try { & $script -Context 'test-context' } catch {
        $failed = $_.Exception.Message -match 'Helm deployment failed'
    }
    if (-not $failed -or $global:grafanaCreated.Count -ne 1) {
        throw 'A fresh installation must create the Grafana Secret before Helm.'
    }
    $created = $global:grafanaCreated[0]
    if ($created.metadata.name -ne 'monitoring-grafana-admin' -or
        $created.metadata.namespace -ne 'monitoring' -or $created.stringData.'admin-user' -ne 'admin' -or
        $created.stringData.'admin-password' -notmatch '^[a-f0-9]{64}$') {
        throw 'The generated Grafana Secret has an unexpected shape.'
    }
    if (-not ($global:grafanaHelmCalls -match '^upgrade .*--hide-notes')) {
        throw 'Helm chart notes must be hidden.'
    }
    if (($global:grafanaKubectlCalls -join "`n").Contains($created.stringData.'admin-password')) {
        throw 'The generated password must not be passed in command arguments.'
    }

    Reset-GrafanaTest
    $global:grafanaSecretState = 'present'
    $failed = $false
    try { & $script -Context 'test-context' } catch {
        $failed = $_.Exception.Message -match 'Helm deployment failed'
    }
    if (-not $failed -or $global:grafanaCreated.Count -ne 0) {
        throw 'An existing Grafana Secret must be reused.'
    }

    foreach ($existing in @('pvc', 'release')) {
        Reset-GrafanaTest
        if ($existing -eq 'pvc') { $global:grafanaPvcExists = $true }
        else { $global:grafanaReleaseExists = $true }
        $failed = $false
        try { & $script -Context 'test-context' } catch {
            $failed = $_.Exception.Message -match 'Grafana Secret missing'
        }
        if (-not $failed -or $global:grafanaCreated.Count -ne 0 -or $global:grafanaHelmCalls.Count -ne 1) {
            throw "A missing Secret with an existing $existing must block deployment."
        }
    }

    Reset-GrafanaTest
    $global:grafanaSecretState = 'incomplete'
    $failed = $false
    try { & $script -Context 'test-context' } catch {
        $failed = $_.Exception.Message -match 'lacks required keys'
    }
    if (-not $failed -or $global:grafanaCreated.Count -ne 0) {
        throw 'An incomplete existing Grafana Secret must not be replaced.'
    }
    Write-Host 'PASS: Grafana Secret creation, reuse, preservation and Helm notes.'
} finally {
    Remove-Item function:\kubectl, function:\helm -ErrorAction SilentlyContinue
}
