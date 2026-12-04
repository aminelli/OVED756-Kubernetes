param(
    [string]$Scenario,
    [string]$FixtureRoot
)

$ErrorActionPreference = 'Stop'
$audit = Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts\audit-kubernetes.ps1'

if ($Scenario) {
    $env:LOCALAPPDATA = $FixtureRoot
    $toolRoot = Join-Path $FixtureRoot 'EcommerceKubeAudit'
    New-Item -ItemType Directory -Force -Path (Join-Path $toolRoot 'kube-bench\cfg') | Out-Null
    Set-Content -LiteralPath (Join-Path $toolRoot 'kube-bench\kube-bench') -Value 'fixture'
    Set-Content -LiteralPath (Join-Path $toolRoot 'kube-bench\cfg\config.yaml') -Value 'fixture'
    $global:auditCalls = Join-Path $FixtureRoot 'calls.txt'
    $global:auditScenario = $Scenario
    $global:nodesJson = '{"items":[{"metadata":{"name":"test-control-plane","uid":"node-uid"},"spec":{"providerID":"kind://docker/test/test-control-plane"},"status":{"nodeInfo":{"kubeletVersion":"v1.36.1"}}}]}'
    $global:namespaceJson = '{"metadata":{"name":"ecommerce","uid":"namespace-uid"}}'

    function global:Get-Command {
        param($Name, $ErrorAction)
        return [pscustomobject]@{ Name = $Name }
    }

    function global:Start-Process {
        param($FilePath, $ArgumentList, [switch]$NoNewWindow, [switch]$Wait, [switch]$PassThru,
            $RedirectStandardOutput, $RedirectStandardError)
        Add-Content -LiteralPath $global:auditCalls -Value "$FilePath $ArgumentList"
        $code = 0
        $out = '{}'
        $err = ''
        switch ($FilePath) {
            'kubectl.exe' {
                if ($ArgumentList -match '"get" "nodes"') { $out = $global:nodesJson }
                elseif ($ArgumentList -match '"get" "namespace"') { $out = $global:namespaceJson }
                elseif ($ArgumentList -match '"version"') { $out = '{"serverVersion":{"gitVersion":"v1.36.1"}}' }
                else { $code = 9 }
            }
            'docker.exe' {
                if ($ArgumentList -match '"inspect"') { $out = '{"io.x-k8s.kind.cluster":"test","io.x-k8s.kind.role":"control-plane"}' }
                elseif ($ArgumentList -match '"kubectl".*"namespace"') {
                    if ($global:auditScenario -eq 'identity-mismatch') { $out = '{"metadata":{"uid":"other"}}' }
                    else { $out = $global:namespaceJson }
                } elseif ($ArgumentList -match '"kubectl".*"nodes"') { $out = $global:nodesJson }
                elseif ($ArgumentList -match '"cp".*kube-bench') {
                    if ($global:auditScenario -eq 'copy-failure') { $code = 9; $err = 'copy failed' }
                } elseif ($ArgumentList -match '"run".*"--benchmark"') {
                    $out = '{"Controls":[{"node_type":"master","tests":[{"fail":1,"warn":2}]},{"node_type":"node","tests":[{"fail":0,"warn":0}]},{"node_type":"controlplane","tests":[{"fail":0,"warn":0}]},{"node_type":"etcd","tests":[{"fail":0,"warn":0}]}]}'
                }
            }
            'kubescape.exe' {
                if ($ArgumentList -match '"--output" "([^"]+)"') {
                    $json = if ($global:auditScenario -eq 'malformed-report') { 'invalid' } else { '{"results":[]}' }
                    Set-Content -LiteralPath $Matches[1] -Value $json
                } else { $code = 9 }
            }
            'kube-linter.exe' { $out = '{"Summary":{},"Reports":[]}' }
            'polaris.exe' { $out = '{"Results":[],"Score":100}' }
            'kube-score.exe' { $out = '[{"checks":[]}]' }
            'kyverno.exe' { $out = '{"summary":{"pass":1,"fail":0,"warn":0,"error":0}}' }
            'kubeaudit.exe' { $out = '' }
            'rbac-tool.exe' { $out = '{"Findings":[]}' }
            default { $code = 9 }
        }
        Set-Content -LiteralPath $RedirectStandardOutput -Value $out
        Set-Content -LiteralPath $RedirectStandardError -Value $err
        return [pscustomobject]@{ ExitCode = $code }
    }

    & $audit -Context 'test-context'
    exit $LASTEXITCODE
}

$temporary = Join-Path ([System.IO.Path]::GetTempPath()) ('audit-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temporary | Out-Null
try {
    foreach ($case in @('normal', 'identity-mismatch', 'copy-failure', 'malformed-report')) {
        $caseDir = Join-Path $temporary $case
        New-Item -ItemType Directory -Path $caseDir | Out-Null
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Scenario $case -FixtureRoot $caseDir
        $code = $LASTEXITCODE
        $expected = if ($case -eq 'normal') { 1 } else { 2 }
        if ($code -ne $expected) { throw "$case returned $code, expected $expected." }
        $summaryFile = Get-ChildItem (Join-Path $caseDir 'EcommerceKubeAudit\reports') -Filter summary.json -Recurse
        $summary = Get-Content -LiteralPath $summaryFile.FullName -Raw | ConvertFrom-Json
        $calls = Get-Content -LiteralPath (Join-Path $caseDir 'calls.txt')
        if (-not $summary.incomplete -or -not ($summary.limitations -match 'v1.36.1')) {
            throw "$case failed to report unsupported benchmark coverage."
        }
        $kubectlCalls = @($calls | Where-Object { $_ -match '^kubectl\.exe ' })
        if (@($kubectlCalls | Where-Object { $_ -notmatch '"--context" "test-context"' }).Count -gt 0 -or
            @($kubectlCalls | Where-Object { $_ -match '"(apply|create|delete|patch|replace|label|annotate)"' }).Count -gt 0) {
            throw "$case used an unscoped or mutating kubectl command."
        }
        if (-not ($calls -match 'polaris\.exe .*"--audit-path"') -or
            ($calls -match 'polaris\.exe .*"--context"') -or
            -not ($calls -match 'rbac-tool\.exe .*"--cluster-context" "test-context"') -or
            -not ($calls -match 'kubescape\.exe .*"--keep-local".*"--host-scan=false"')) {
            throw "$case failed to preserve tool scope or local-only configuration."
        }
        if ($case -eq 'identity-mismatch' -and ($calls -match '"mkdir"')) {
            throw 'Mismatched cluster identity must prevent node file changes.'
        }
        if ($case -in @('normal', 'copy-failure') -and -not ($calls -match '"rm" "-rf" "--" "/var/tmp/ecommerce-kube-audit-[0-9a-f]{32}"')) {
            throw "$case failed to clean up its uniquely named node directory."
        }
        if ($case -eq 'malformed-report' -and -not ($summary.results | Where-Object { $_.tool -eq 'kubescape' -and $_.status -eq 'error' })) {
            throw 'Malformed JSON must be classified as an operational error.'
        }
    }
    $kyverno = Join-Path $env:LOCALAPPDATA 'EcommerceKubeAudit\bin\kyverno.exe'
    if (-not (Test-Path -LiteralPath $kyverno)) { throw "Kyverno is required for policy tests: $kyverno" }
    $policy = Join-Path (Split-Path $PSScriptRoot -Parent) 'policies\audit-workloads.yaml'
    $valid = @'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: fixture
  namespace: ecommerce
spec:
  selector:
    matchLabels: {app: fixture}
  template:
    metadata:
      labels: {app: fixture}
    spec:
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
      initContainers:
        - name: init
          image: example.invalid/init
          securityContext:
            allowPrivilegeEscalation: false
      containers:
        - name: app
          image: example.invalid/app
          securityContext:
            allowPrivilegeEscalation: false
'@
    $valid = $valid.Replace("`r`n", "`n")
    $policyCases = @(
        @{ Name = 'valid'; Text = $valid; Expected = 0 },
        @{ Name = 'token'; Text = $valid.Replace('automountServiceAccountToken: false', 'automountServiceAccountToken: true'); Expected = 1 },
        @{ Name = 'escalation'; Text = $valid.Replace('allowPrivilegeEscalation: false', 'allowPrivilegeEscalation: true'); Expected = 1 },
        @{ Name = 'init-escalation'; Text = $valid.Replace("allowPrivilegeEscalation: false`n      containers:", "allowPrivilegeEscalation: true`n      containers:"); Expected = 1 },
        @{ Name = 'nonroot-override'; Text = $valid.Replace("name: app`n          image: example.invalid/app`n          securityContext:", "name: app`n          image: example.invalid/app`n          securityContext:`n            runAsNonRoot: false"); Expected = 1 }
    )
    foreach ($case in $policyCases) {
        $resource = Join-Path $temporary "$($case.Name).yaml"
        $out = Join-Path $temporary "$($case.Name).json"
        $err = Join-Path $temporary "$($case.Name).stderr"
        Set-Content -LiteralPath $resource -Value $case.Text -Encoding UTF8
        $arguments = "apply `"$policy`" --resource `"$resource`" --policy-report --output-format json --continue-on-error=false --remove-color"
        $process = Start-Process -FilePath $kyverno -ArgumentList $arguments -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput $out -RedirectStandardError $err
        $report = Get-Content -LiteralPath $out -Raw | ConvertFrom-Json
        if ($process.ExitCode -ne $case.Expected -or [int]$report.summary.error -ne 0 -or
            ($case.Expected -eq 0 -and [int]$report.summary.pass -ne 1) -or
            ($case.Expected -eq 1 -and [int]$report.summary.fail -ne 1)) {
            throw "Kyverno policy case $($case.Name) failed; exit $($process.ExitCode)."
        }
    }
    Write-Host 'PASS: context, scope, coverage, identity, cleanup and error handling.'
    Write-Host 'PASS: Kyverno policy accepts a secure workload and rejects token, escalation, init-container and non-root violations.'
} finally {
    Remove-Item -LiteralPath $temporary -Recurse -Force
}
