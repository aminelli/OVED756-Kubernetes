$ErrorActionPreference = 'Stop'
$deployScript = Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts\deploy-kubernetes.ps1'

function global:kubectl {
    process {
        $arguments = @($args)
        $global:deployTestCalls.Add(($arguments -join ' '))
        $global:LASTEXITCODE = 0

        if ($arguments[0] -ne '--context' -or $arguments[1] -ne 'test-context') {
            throw 'kubectl was called without the selected context.'
        }
        $command = $arguments -join ' '
        if ($command -match 'get secret ecommerce-secrets') {
            if ($global:deployTestSecretError) {
                $global:LASTEXITCODE = 1
            } elseif ($global:deployTestSecretIncomplete) {
                '{"data":{"MYSQL_ROOT_PASSWORD":"eA==","MYSQL_PASSWORD":"eA==","JWT_SECRET_KEY":"eA=="}}'
            } elseif ($global:deployTestSecretExists) {
                '{"data":{"MYSQL_ROOT_PASSWORD":"eA==","MYSQL_PASSWORD":"eA==","JWT_SECRET_KEY":"eA==","FLASK_SECRET_KEY":"eA=="}}'
            }
        } elseif ($command -match 'get secret backoffice-secrets') {
            if ($global:deployTestBackofficeSecretExists) {
                '{"data":{"BACKOFFICE_SECRET_KEY":"eA=="}}'
            }
        } elseif ($command -match 'get pvc mysql-data') {
            if ($global:deployTestPvcExists) {
                'persistentvolumeclaim/mysql-data'
            }
        } elseif ($command -match 'create configmap mysql-init') {
            '{"apiVersion":"v1","kind":"ConfigMap","metadata":{"name":"mysql-init"}}'
        } elseif ($command -match 'apply -f k8s/07-network-policy.yaml' -and $global:deployTestPolicyApplyError) {
            $global:LASTEXITCODE = 1
        } elseif ($command -match 'create -f -') {
            $global:deployTestCreatedSecrets.Add($_)
            'secret/ecommerce-secrets created'
        } else {
            'ok'
        }
    }
}

function Reset-DeployTest {
    $global:deployTestCalls = [System.Collections.Generic.List[string]]::new()
    $global:deployTestSecretExists = $false
    $global:deployTestSecretIncomplete = $false
    $global:deployTestPvcExists = $false
    $global:deployTestBackofficeSecretExists = $false
    $global:deployTestSecretError = $false
    $global:deployTestPolicyApplyError = $false
    $global:deployTestCreatedSecrets = [System.Collections.Generic.List[string]]::new()
}

try {
    Reset-DeployTest
    $global:deployTestSecretExists = $true
    $global:deployTestPvcExists = $true
    $global:deployTestBackofficeSecretExists = $true
    $null = & $deployScript -Context 'test-context'
    if ($global:deployTestCalls -match 'create -f -') {
        throw 'An existing Secret must not be recreated.'
    }
    if (-not ($global:deployTestCalls -match 'rollout status statefulset/mysql') -or
        -not ($global:deployTestCalls -match 'rollout status deployment/backend') -or
        -not ($global:deployTestCalls -match 'rollout status deployment/frontend') -or
        -not ($global:deployTestCalls -match 'rollout status deployment/backoffice')) {
        throw 'The script did not wait for all expected workloads.'
    }
    $applyIndex = $global:deployTestCalls.FindIndex([Predicate[string]] { param($call) $call -match 'apply -f k8s/07-network-policy.yaml' })
    $deleteIndex = $global:deployTestCalls.FindIndex([Predicate[string]] { param($call) $call -match 'delete networkpolicy ecommerce-traffic backend-db-egress backoffice-ingress backend-proxy-ingress --ignore-not-found' })
    if ($applyIndex -lt 0 -or $deleteIndex -le $applyIndex) {
        throw 'Legacy NetworkPolicies must be removed only after the new policies are applied.'
    }

    Reset-DeployTest
    $global:deployTestSecretExists = $true
    $global:deployTestBackofficeSecretExists = $true
    $global:deployTestPolicyApplyError = $true
    $failed = $false
    try {
        $null = & $deployScript -Context 'test-context'
    } catch {
        $failed = $_.Exception.Message -match 'kubectl failed'
    }
    if (-not $failed -or ($global:deployTestCalls -match 'delete networkpolicy')) {
        throw 'A failed policy apply must not remove the legacy policies.'
    }

    Reset-DeployTest
    $null = & $deployScript -Context 'test-context'
    if ($global:deployTestCreatedSecrets.Count -ne 2) {
        throw 'Both Secrets must be created for a fresh deployment.'
    }
    $created = $global:deployTestCreatedSecrets[0] | ConvertFrom-Json
    $values = @($created.stringData.MYSQL_ROOT_PASSWORD, $created.stringData.MYSQL_PASSWORD,
        $created.stringData.JWT_SECRET_KEY, $created.stringData.FLASK_SECRET_KEY)
    if (@($values | Where-Object { -not $_ }).Count -gt 0 -or @($values | Select-Object -Unique).Count -ne 4) {
        throw 'A new Secret must have four distinct, nonempty values.'
    }
    foreach ($value in $values) {
        if (($global:deployTestCalls -join "`n").Contains($value)) {
            throw 'A generated secret was passed as a command argument.'
        }
        $backofficeSecret = $global:deployTestCreatedSecrets[1] | ConvertFrom-Json
        $backofficeKey = $backofficeSecret.stringData.BACKOFFICE_SECRET_KEY
        if (-not $backofficeKey -or $backofficeKey -in $values -or ($global:deployTestCalls -join "`n").Contains($backofficeKey)) {
            throw 'The backoffice Secret must be distinct and absent from command arguments.'
        }
    }

    Reset-DeployTest
    $global:deployTestPvcExists = $true
    $failed = $false
    try {
        $null = & $deployScript -Context 'test-context'
    } catch {
        $failed = $_.Exception.Message -match 'PVC exists but ecommerce-secrets is missing'
    }
    if (-not $failed -or ($global:deployTestCalls -match 'create -f -')) {
        throw 'An existing PVC without its Secret must block deployment.'
    }

    Reset-DeployTest
    $global:deployTestSecretIncomplete = $true
    $failed = $false
    try {
        $null = & $deployScript -Context 'test-context'
    } catch {
        $failed = $_.Exception.Message -match "missing required key 'FLASK_SECRET_KEY'"
    }
    if (-not $failed -or ($global:deployTestCalls -match 'create -f -')) {
        throw 'An incomplete existing Secret must block deployment without replacing it.'
    }

    Reset-DeployTest
    $global:deployTestSecretError = $true
    $failed = $false
    try {
        $null = & $deployScript -Context 'test-context'
    } catch {
        $failed = $_.Exception.Message -match 'kubectl failed'
    }
    if (-not $failed -or ($global:deployTestCalls -match 'create -f -')) {
        throw 'A failed Secret lookup must block deployment.'
    }
    Write-Host 'PASS: deployment context, Secret preservation, creation and error handling.'
} finally {
    Remove-Item function:\kubectl -ErrorAction SilentlyContinue
}
