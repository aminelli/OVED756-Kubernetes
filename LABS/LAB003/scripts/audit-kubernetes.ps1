[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Context
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$toolRoot = Join-Path $env:LOCALAPPDATA 'EcommerceKubeAudit'
$bin = Join-Path $toolRoot 'bin'
$benchRoot = Join-Path $toolRoot 'kube-bench'
$namespace = 'ecommerce'
$oldPath = $env:PATH
$oldOtel = $env:OTEL_EXPORTER_OTLP_ENDPOINT
$env:PATH = "$bin;$env:PATH"
$env:OTEL_EXPORTER_OTLP_ENDPOINT = ''
$results = [System.Collections.Generic.List[object]]::new()
$limitations = [System.Collections.Generic.List[string]]::new()

function Quote-Argument([string]$Value) {
    $escaped = $Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Invoke-Captured {
    param([string]$Command, [string[]]$Arguments, [string]$Output, [string]$ErrorFile)
    $argumentLine = (@($Arguments | ForEach-Object { Quote-Argument $_ }) -join ' ')
    $process = Start-Process -FilePath $Command -ArgumentList $argumentLine -NoNewWindow -Wait -PassThru `
        -RedirectStandardOutput $Output -RedirectStandardError $ErrorFile
    return $process.ExitCode
}

function Add-Result([string]$Name, [string]$Status, [string]$Detail, [string]$Report) {
    $results.Add([pscustomobject]@{ tool = $Name; status = $Status; detail = $Detail; report = $Report })
    Write-Host ("{0}: {1} - {2}" -f $Name, $Status, $Detail)
}

function Read-JsonReport([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path) -or (Get-Item -LiteralPath $Path).Length -eq 0) {
        throw "Missing or empty report: $Path"
    }
    return (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json)
}

function Invoke-Audit {
    param(
        [string]$Name, [string]$Command, [string[]]$Arguments,
        [int[]]$FindingCodes, [string]$Format = 'json', [switch]$WritesOwnReport
    )
    $report = Join-Path $reportDir "$Name.json"
    $stdout = if ($WritesOwnReport) { Join-Path $reportDir "$Name.stdout.log" } else { $report }
    $stderr = Join-Path $reportDir "$Name.stderr.log"
    try {
        $code = Invoke-Captured $Command $Arguments $stdout $stderr
        if ($Format -eq 'jsonl') {
            $lines = @(Get-Content -LiteralPath $report | Where-Object { $_.Trim() })
            foreach ($line in $lines) { $null = $line | ConvertFrom-Json }
            if ($code -ne 0 -and $lines.Count -eq 0) { throw 'No findings in a nonzero-exit report.' }
            $data = $null
        } else {
            $data = Read-JsonReport $report
        }
        switch ($Name) {
            'kubescape' {
                if (-not $data.PSObject.Properties['results']) { throw 'Invalid Kubescape report.' }
                if ($code -eq 1) {
                    $thresholdFindings = @($data.results | ForEach-Object { $_.controls } | Where-Object {
                        $_.status.status -eq 'failed' -and $_.severity -notin @('Low', 'Medium')
                    })
                    if ($thresholdFindings.Count -eq 0) { throw 'Nonzero Kubescape exit without a matching severity-threshold finding.' }
                }
            }
            'kube-linter' {
                if (-not $data.PSObject.Properties['Summary']) { throw 'Invalid KubeLinter report.' }
                if ($code -eq 1 -and @($data.Reports | Where-Object { $null -ne $_ }).Count -eq 0) { throw 'No lint findings in a nonzero-exit report.' }
            }
            'polaris' {
                if (-not $data.PSObject.Properties['Results'] -or -not $data.PSObject.Properties['Score']) {
                    throw 'Invalid Polaris report.'
                }
            }
            'kube-score' {
                if (@($data).Count -eq 0 -or -not $data[0].PSObject.Properties['checks']) {
                    throw 'Invalid or empty kube-score report.'
                }
            }
            'kyverno' {
                if (-not $data.summary -or [int]$data.summary.error -gt 0 -or
                    ([int]$data.summary.pass + [int]$data.summary.fail + [int]$data.summary.warn) -eq 0) {
                    throw 'Kyverno evaluation failed or did not evaluate any resources.'
                }
                if ($code -eq 1 -and [int]$data.summary.fail -eq 0) { throw 'No policy failures in a nonzero-exit report.' }
                if ($code -eq 0 -and [int]$data.summary.fail -gt 0) { throw 'Policy failures were returned with a successful exit code.' }
            }
            'rbac-tool' {
                if (-not $data.PSObject.Properties['Findings']) { throw 'Invalid RBAC report.' }
            }
        }
        if ($code -eq 0) {
            if ($Name -eq 'rbac-tool' -and @($data.Findings).Count -gt 0) {
                Add-Result $Name 'findings' ("{0} RBAC findings" -f @($data.Findings).Count) $report
            } elseif ($Name -eq 'kubeaudit' -and $lines.Count -gt 0) {
                Add-Result $Name 'findings' ("{0} audit entries" -f $lines.Count) $report
            } else {
                Add-Result $Name 'ok' 'No findings at the configured exit threshold.' $report
            }
        } elseif ($code -in $FindingCodes) {
            Add-Result $Name 'findings' "Findings reported (exit $code)." $report
        } else {
            Add-Result $Name 'error' "Unexpected exit $code; see $stderr." $report
        }
    } catch {
        Add-Result $Name 'error' ("{0}; see {1}" -f $_.Exception.Message, $stderr) $report
    }
}

function Invoke-DockerStep([string]$Node, [string]$Step, [string[]]$Arguments) {
    $logName = "kube-bench-$Node-$Step"
    $code = Invoke-Captured 'docker.exe' $Arguments (Join-Path $reportDir "$logName.stdout.log") `
        (Join-Path $reportDir "$logName.stderr.log")
    if ($code -ne 0) { throw "Docker $Step failed for $Node (exit $code); see $logName.stderr.log." }
}

function Invoke-BenchNode($Node) {
    $name = [string]$Node.metadata.name
    $report = Join-Path $reportDir "kube-bench-$name.json"
    $temporary = $null
    $created = $false
    try {
        if ($name -notmatch '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$') { throw 'Invalid node name.' }
        $provider = [string]$Node.spec.providerID
        if ($provider -notmatch '^kind://docker/([a-z0-9][a-z0-9-]*)/([a-z0-9][a-z0-9-]*)$' -or
            $Matches[2] -cne $name) {
            throw "Node $name is not identified as a local kind Docker node."
        }
        $cluster = $Matches[1]
        Invoke-DockerStep $name 'inspect' @('inspect', $name, '--format', '{{json .Config.Labels}}')
        $labels = Read-JsonReport (Join-Path $reportDir "kube-bench-$name-inspect.stdout.log")
        $role = $labels.'io.x-k8s.kind.role'
        if ($labels.'io.x-k8s.kind.cluster' -cne $cluster -or $role -notin @('control-plane', 'worker')) {
            throw "Docker container labels do not match the kind node $name."
        }
        if ($cluster -cne $verifiedKindCluster) {
            throw "Node $name does not belong to the verified local kind cluster."
        }
        $localNode = @($localNodes.items | Where-Object { $_.metadata.name -ceq $name })
        if ($localNode.Count -ne 1 -or -not $Node.metadata.uid -or
            $localNode[0].metadata.uid -cne $Node.metadata.uid) {
            throw "Node $name UID does not match the verified local kind API."
        }
        $targets = if ($role -eq 'control-plane') { 'master,node,controlplane,etcd' } else { 'node' }
        $temporary = '/var/tmp/ecommerce-kube-audit-' + [guid]::NewGuid().ToString('N')
        Invoke-DockerStep $name 'mkdir' @('exec', $name, 'mkdir', '-m', '700', $temporary)
        $created = $true
        Invoke-DockerStep $name 'copy-binary' @('cp', (Join-Path $benchRoot 'kube-bench'), "${name}:${temporary}/kube-bench")
        Invoke-DockerStep $name 'copy-config' @('cp', (Join-Path $benchRoot 'cfg'), "${name}:${temporary}/cfg")
        Invoke-DockerStep $name 'chmod' @('exec', $name, 'chmod', '700', "$temporary/kube-bench")
        $stderr = Join-Path $reportDir "kube-bench-$name.stderr.log"
        $code = Invoke-Captured 'docker.exe' @('exec', $name, "$temporary/kube-bench", 'run', '--targets', $targets,
            '--benchmark', 'cis-2.0', '--config-dir', "$temporary/cfg", '--config', "$temporary/cfg/config.yaml",
            '--json') $report $stderr
        $data = Read-JsonReport $report
        if ($code -ne 0 -or @($data.Controls).Count -eq 0) {
            throw "kube-bench failed or returned no controls (exit $code); see $stderr."
        }
        foreach ($target in $targets.Split(',')) {
            if (-not @($data.Controls | Where-Object { $_.node_type -eq $target -and $_.tests }).Count) {
                throw "kube-bench did not return tests for target $target."
            }
        }
        $fail = 0
        $warn = 0
        foreach ($control in $data.Controls) {
            foreach ($test in $control.tests) {
                $fail += [int]$test.fail
                $warn += [int]$test.warn
            }
        }
        if ($fail -gt 0 -or $warn -gt 0) {
            Add-Result "kube-bench-$name" 'findings' "$fail failed and $warn manual/warning checks." $report
        } else {
            Add-Result "kube-bench-$name" 'ok' 'No failures or manual/warning checks.' $report
        }
    } catch {
        Add-Result "kube-bench-$name" 'error' $_.Exception.Message $report
    } finally {
        if ($created) {
            try {
                Invoke-DockerStep $name 'cleanup' @('exec', $name, 'rm', '-rf', '--', $temporary)
            } catch {
                Add-Result "kube-bench-$name-cleanup" 'error' $_.Exception.Message ''
            }
        }
    }
}

try {
    foreach ($command in @('kubectl.exe', 'docker.exe')) {
        if (-not (Get-Command $command -ErrorAction SilentlyContinue)) { throw "$command is required." }
    }
    $missing = @('kubescape', 'kube-linter', 'polaris', 'kube-score', 'kyverno', 'kubeaudit', 'rbac-tool') |
        Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) }
    if ($missing -or -not (Test-Path -LiteralPath (Join-Path $benchRoot 'kube-bench')) -or
        -not (Test-Path -LiteralPath (Join-Path $benchRoot 'cfg\config.yaml'))) {
        & (Join-Path $PSScriptRoot 'install-kubernetes-audit-tools.ps1')
    }

    $parent = Join-Path $toolRoot 'reports'
    $reportDir = Join-Path $parent ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N'))
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($identity)
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        $identity, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
    $acl.AddAccessRule($rule)
    [System.IO.Directory]::CreateDirectory($reportDir, $acl) | Out-Null
    Write-Host "Private reports: $reportDir"

    $limitations.Add('kube-bench uses CIS 2.0 as a reference; only Kubernetes 1.34 and 1.35 are mapped to it by this release. Other versions are indicative, not a compliance attestation.')
    $limitations.Add('kube-bench node checks omit the policies target; run cluster policy checks separately. kind container access may not represent the host.')
    $limitations.Add('rbac-tool analyzes cluster-wide RBAC, including other namespaces.')
    $limitations.Add('Static checks inspect the local k8s manifests, not all live resources; Kyverno is CLI-only and is not installed in the cluster.')
    $limitations.Add('Polaris runs on local manifests: its live namespace filter returned resources from other namespaces in this environment.')
    $limitations.Add('Kubescape image-signature controls are excluded; no image vulnerability scan is performed by this audit.')
    $limitations.Add('kubeaudit is deprecated upstream. Manual/warning checks require human review.')

    $nodesFile = Join-Path $reportDir 'nodes.json'
    $nodeError = Join-Path $reportDir 'kubectl-nodes.stderr.log'
    $code = Invoke-Captured 'kubectl.exe' @('--context', $Context, 'get', 'nodes', '-o', 'json') $nodesFile $nodeError
    if ($code -ne 0) { throw "Cannot read cluster nodes; see $nodeError." }
    $nodes = Read-JsonReport $nodesFile
    if (-not $nodes.items -or @($nodes.items).Count -eq 0) { throw 'No nodes returned by the selected context.' }
    $namespaceFile = Join-Path $reportDir 'namespace.json'
    $code = Invoke-Captured 'kubectl.exe' @('--context', $Context, 'get', 'namespace', $namespace, '-o', 'json') `
        $namespaceFile (Join-Path $reportDir 'kubectl-namespace.stderr.log')
    if ($code -ne 0) { throw 'Cannot read namespace ecommerce; see kubectl-namespace.stderr.log.' }
    $namespaceData = Read-JsonReport $namespaceFile
    if ($namespaceData.metadata.name -cne $namespace -or -not $namespaceData.metadata.uid) {
        throw 'Unexpected namespace or missing namespace UID returned by kubectl.'
    }
    $versionFile = Join-Path $reportDir 'version.json'
    $code = Invoke-Captured 'kubectl.exe' @('--context', $Context, 'version', '-o', 'json') `
        $versionFile (Join-Path $reportDir 'kubectl-version.stderr.log')
    if ($code -ne 0) { throw 'Cannot determine Kubernetes server version; see kubectl-version.stderr.log.' }
    $versionData = Read-JsonReport $versionFile
    $serverVersion = [string]$versionData.serverVersion.gitVersion
    if ($serverVersion -notmatch '^v(\d+)\.(\d+)') { throw "Invalid Kubernetes server version: $serverVersion" }
    $scoreVersion = "v$($Matches[1]).$($Matches[2])"
    foreach ($node in $nodes.items) {
        if ([string]$node.status.nodeInfo.kubeletVersion -notmatch '^v1\.(34|35)(\.|$)') {
            $limitations.Add("Node $($node.metadata.name) uses $($node.status.nodeInfo.kubeletVersion), not mapped to CIS 2.0 in kube-bench 0.17.0; results are indicative.")
        }
    }
    $manifestDir = Join-Path $root 'k8s'
    $workloads = @('04-mysql.yaml', '05-apps.yaml', '09-backoffice.yaml') | ForEach-Object {
        $path = Join-Path $manifestDir $_
        if (-not (Test-Path -LiteralPath $path)) { throw "Missing workload manifest: $path" }
        $path
    }
    $kyvernoPolicy = Join-Path $root 'policies\audit-workloads.yaml'
    if (-not (Test-Path -LiteralPath $kyvernoPolicy)) { throw "Missing Kyverno policy: $kyvernoPolicy" }

    $verifiedKindCluster = $null
    foreach ($node in $nodes.items) {
        $provider = [string]$node.spec.providerID
        if ($provider -notmatch '^kind://docker/([a-z0-9][a-z0-9-]*)/([a-z0-9][a-z0-9-]*)$' -or
            $Matches[2] -cne $node.metadata.name) { continue }
        $cluster = $Matches[1]
        $name = [string]$node.metadata.name
        if ($name -notmatch '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$') { continue }
        try {
            Invoke-DockerStep $name 'identity-inspect' @('inspect', $name, '--format', '{{json .Config.Labels}}')
            $labels = Read-JsonReport (Join-Path $reportDir "kube-bench-$name-identity-inspect.stdout.log")
            if ($labels.'io.x-k8s.kind.cluster' -cne $cluster -or
                $labels.'io.x-k8s.kind.role' -cne 'control-plane') { continue }
            Invoke-DockerStep $name 'identity-api' @('exec', $name, 'kubectl', '--kubeconfig',
                '/etc/kubernetes/admin.conf', 'get', 'namespace', $namespace, '-o', 'json')
            $localNamespace = Read-JsonReport (Join-Path $reportDir "kube-bench-$name-identity-api.stdout.log")
            if ($localNamespace.metadata.uid -ceq $namespaceData.metadata.uid) {
                Invoke-DockerStep $name 'identity-nodes' @('exec', $name, 'kubectl', '--kubeconfig',
                    '/etc/kubernetes/admin.conf', 'get', 'nodes', '-o', 'json')
                $localNodes = Read-JsonReport (Join-Path $reportDir "kube-bench-$name-identity-nodes.stdout.log")
                if (-not $localNodes.items) { throw 'Local kind API returned no nodes.' }
                $verifiedKindCluster = $cluster
                break
            }
        } catch {
            Write-Host "Cannot verify kind control plane ${name}: $($_.Exception.Message)"
        }
    }
    if (-not $verifiedKindCluster) {
        $limitations.Add('No local kind control plane could be matched to the selected context by namespace UID; node checks are skipped.')
    }

    $kubescapeReport = Join-Path $reportDir 'kubescape.json'
    Invoke-Audit 'kubescape' 'kubescape.exe' @('scan', $manifestDir, '--keep-local', '--host-scan=false',
        '--exclude-controls', 'C-0236,C-0237', '--format', 'json', '--output', $kubescapeReport,
        '--severity-threshold', 'high') @(1) -WritesOwnReport
    Invoke-Audit 'kube-linter' 'kube-linter.exe' @('lint', $manifestDir, '--format', 'json', '--fail-if-no-objects-found') @(1)
    Invoke-Audit 'polaris' 'polaris.exe' @('audit', '--audit-path', $manifestDir,
        '--format', 'json', '--set-exit-code-on-danger') @(3)
    Invoke-Audit 'kube-score' 'kube-score.exe' (@('score') + $workloads + @('-o', 'json',
        '--kubernetes-version', $scoreVersion, '--exit-one-on-warning')) @(1)
    $kyvernoArgs = @('apply', $kyvernoPolicy)
    foreach ($manifest in $workloads) { $kyvernoArgs += @('--resource', $manifest) }
    $kyvernoArgs += @('--policy-report', '--output-format', 'json', '--continue-on-error=false', '--remove-color')
    Invoke-Audit 'kyverno' 'kyverno.exe' $kyvernoArgs @(1)
    Invoke-Audit 'kubeaudit' 'kubeaudit.exe' @('all', '--context', $Context, '--namespace', $namespace,
        '--format', 'json', '--no-color') @(2) -Format 'jsonl'
    Invoke-Audit 'rbac-tool' 'rbac-tool.exe' @('analysis', '--cluster-context', $Context, '-o', 'json') @()
    if ($verifiedKindCluster) {
        foreach ($node in $nodes.items) { Invoke-BenchNode $node }
    } else {
        Add-Result 'kube-bench' 'error' 'Local kind cluster identity could not be verified; no node files were modified.' ''
    }
} catch {
    Add-Result 'setup' 'error' $_.Exception.Message ''
} finally {
    $env:PATH = $oldPath
    $env:OTEL_EXPORTER_OTLP_ENDPOINT = $oldOtel
    if ($reportDir -and (Test-Path -LiteralPath $reportDir)) {
        $summary = [pscustomobject]@{
            context = $Context
            namespace = $namespace
            created = (Get-Date).ToString('o')
            results = @($results.ToArray())
            limitations = @($limitations.ToArray())
            incomplete = $true
        }
        $summary | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $reportDir 'summary.json') -Encoding UTF8
        Write-Host "Summary: $(Join-Path $reportDir 'summary.json')"
    }
}
if (@($results | Where-Object { $_.status -eq 'error' }).Count -gt 0) { exit 2 }
if (@($results | Where-Object { $_.status -eq 'findings' }).Count -gt 0 -or $limitations.Count -gt 0) { exit 1 }
exit 0
