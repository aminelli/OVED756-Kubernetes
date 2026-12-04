[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Context
)

$ErrorActionPreference = 'Stop'
$toolDirectory = Join-Path $env:LOCALAPPDATA 'EcommerceMonitoring\bin'
if (Test-Path -LiteralPath $toolDirectory) { $env:PATH = "$toolDirectory;$env:PATH" }
foreach ($command in @('kubectl', 'helm')) {
    if (-not (Get-Command $command -ErrorAction SilentlyContinue)) { throw "$command is required in PATH." }
}

function Invoke-Kubectl([string[]]$Arguments) {
    $output = & kubectl --context $Context @Arguments
    if ($LASTEXITCODE -ne 0) { throw "kubectl failed (exit $LASTEXITCODE): $($Arguments -join ' ')" }
    return $output
}

function Get-Secret([string]$Name) {
    $json = Invoke-Kubectl @('-n', 'monitoring', 'get', 'secret', $Name, '--ignore-not-found', '-o', 'json')
    if ($json) { return (($json -join "`n") | ConvertFrom-Json) }
    return $null
}

function New-Password {
    $bytes = New-Object byte[] 32
    $random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($bytes) } finally { $random.Dispose() }
    return ([BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
}

function New-Secret([string]$Name, [hashtable]$Data) {
    $object = @{
        apiVersion = 'v1'; kind = 'Secret'; type = 'Opaque'
        metadata = @{ name = $Name; namespace = 'monitoring' }
        stringData = $Data
    } | ConvertTo-Json -Depth 5 -Compress
    $object | & kubectl --context $Context create -f -
    if ($LASTEXITCODE -ne 0) { throw "Failed to create monitoring Secret $Name." }
}

function Invoke-Mysql([string]$Sql) {
    $result = $Sql | & kubectl --context $Context -n ecommerce exec -i statefulset/mysql -- `
        sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot --protocol=socket --batch --skip-column-names'
    if ($LASTEXITCODE -ne 0) { throw 'MySQL provisioning failed; inspect the MySQL logs and preserve existing credentials.' }
    return ($result -join "`n").Trim()
}

$null = Invoke-Kubectl @('get', 'namespace', 'ecommerce')
$null = Invoke-Kubectl @('get', 'storageclass', 'standard')
$null = Invoke-Kubectl @('-n', 'ecommerce', 'rollout', 'status', 'statefulset/mysql', '--timeout=120s')
foreach ($app in @('backend', 'frontend', 'backoffice')) {
    $null = Invoke-Kubectl @('-n', 'ecommerce', 'get', "deployment/$app")
}
$nodes = (Invoke-Kubectl @('get', 'nodes', '-o', 'json') | Out-String) | ConvertFrom-Json
if (-not $nodes.items) { throw 'The cluster has no nodes.' }
$namespace = Invoke-Kubectl @('get', 'namespace', 'monitoring', '--ignore-not-found', '-o', 'name')
if (-not $namespace) { $null = Invoke-Kubectl @('create', 'namespace', 'monitoring') }
$releaseJson = & helm --kube-context $Context --namespace monitoring list --pending --filter '^monitoring$' -o json
if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect the existing Helm release.' }
$releases = @($releaseJson | ConvertFrom-Json)
if (@($releases | Where-Object { $_.status -like 'pending-*' }).Count -gt 0) {
    throw 'The monitoring Helm release has a pending operation. Restore API health and inspect Helm history before retrying; do not delete PVCs or release metadata blindly.'
}

$grafana = Get-Secret 'monitoring-grafana-admin'
if (-not $grafana) {
    $releaseSecrets = Invoke-Kubectl @('-n', 'monitoring', 'get', 'secret', '-l', 'owner=helm,name=monitoring', '-o', 'name')
    $grafanaPvc = Invoke-Kubectl @('-n', 'monitoring', 'get', 'pvc', 'monitoring-grafana', '--ignore-not-found', '-o', 'name')
    if ($releaseSecrets -or $grafanaPvc) { throw 'Grafana Secret missing but a release or Grafana PVC exists; restore credentials instead of replacing them.' }
    New-Secret 'monitoring-grafana-admin' @{ 'admin-user' = 'admin'; 'admin-password' = (New-Password) }
} elseif (-not $grafana.data.'admin-user' -or -not $grafana.data.'admin-password') {
    throw 'Existing Grafana Secret lacks required keys; it was not modified.'
}

$exporter = Get-Secret 'ecommerce-mysql-exporter'
$accountCount = Invoke-Mysql "SELECT COUNT(*) FROM mysql.user WHERE user='ecommerce_metrics' AND host='%';"
if ($accountCount -notin @('0', '1')) { throw 'Unexpected result while checking the MySQL exporter account.' }
if (-not $exporter) {
    if ($accountCount -ne '0') { throw 'MySQL exporter account already exists but its Secret is missing; restore credentials before retrying.' }
    $password = New-Password
    $config = "[client]`nuser=ecommerce_metrics`npassword=$password`n"
    New-Secret 'ecommerce-mysql-exporter' @{ 'my.cnf' = $config }
} else {
    if (-not $exporter.data.'my.cnf') { throw 'Existing MySQL exporter Secret lacks my.cnf; it was not modified.' }
    $config = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($exporter.data.'my.cnf'))
    if ($config -notmatch '(?m)^user=ecommerce_metrics\r?$' -or $config -notmatch '(?m)^password=([a-f0-9]{64})\r?$') {
        throw 'Existing exporter Secret is not in the expected format; it was not modified.'
    }
    $password = $Matches[1]
}
if ($accountCount -eq '0') {
    $null = Invoke-Mysql "CREATE USER 'ecommerce_metrics'@'%' IDENTIFIED BY '$password' WITH MAX_USER_CONNECTIONS 3;"
}
$loginScript = 'IFS= read -r password; password=$(printf %s "$password" | tr -d ''\r''); export MYSQL_PWD="$password"; exec mysql --protocol=tcp --get-server-public-key -h 127.0.0.1 -u ecommerce_metrics --batch --skip-column-names'
$loginResult = @($password, 'SELECT 1;') | & kubectl --context $Context -n ecommerce exec -i statefulset/mysql -- sh -c $loginScript
if ($LASTEXITCODE -ne 0 -or ($loginResult -join '').Trim() -ne '1') {
    throw 'MySQL exporter credentials do not authenticate; neither account nor Secret was reset.'
}

& helm upgrade --install monitoring kube-prometheus-stack --repo https://prometheus-community.github.io/helm-charts `
    --version 69.8.2 --kube-context $Context --namespace monitoring `
    --values (Join-Path $PSScriptRoot 'values.yaml') --wait --timeout 10m --hide-notes
if ($LASTEXITCODE -ne 0) { throw 'Helm deployment failed; inspect the release before retrying.' }
foreach ($manifest in @('dashboard.yaml', 'mysql-exporter.yaml', 'app-metrics.yaml')) {
    $null = Invoke-Kubectl @('apply', '-f', (Join-Path $PSScriptRoot $manifest))
}
$null = Invoke-Kubectl @('-n', 'monitoring', 'rollout', 'status', 'deployment/ecommerce-mysql-exporter', '--timeout=240s')
& (Join-Path $PSScriptRoot 'deploy-app-metrics.ps1') -Context $Context
& (Join-Path $PSScriptRoot 'verify-monitoring.ps1') -Context $Context
Write-Host 'Monitoring resources installed and telemetry verified.'
Write-Host "Open Grafana with: .\monitoring\open-grafana.ps1 -Context $Context"
Write-Host 'To read the initial Grafana password in PowerShell (do not share it):'
Write-Host ('$encoded = kubectl --context ''{0}'' -n monitoring get secret monitoring-grafana-admin -o jsonpath=''{{.data.admin-password}}''' -f $Context.Replace("'", "''"))
Write-Host '[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded))'
