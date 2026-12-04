[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Context,
    [ValidateSet('web', 'rbac', 'network')][string[]]$Scenario = @('web', 'rbac', 'network'),
    [ValidateRange(1, 65535)][int]$ProxyPort = 8080,
    [switch]$Execute,
    [string]$Authorization
)

$ErrorActionPreference = 'Stop'
$requiredAuthorization = "SIMULATE ecommerce ON $Context"
Write-Host "Target: context=$Context, namespace=ecommerce, HTTP=127.0.0.1:$ProxyPort"
Write-Host "Scenarios: $($Scenario -join ', ')"
if (-not $Execute) {
    Write-Host "Preview only. To execute, add -Execute -Authorization '$requiredAuthorization'."
    return
}
if ($Authorization -cne $requiredAuthorization) {
    throw "Authorization must be exactly '$requiredAuthorization'. No probes were performed."
}
if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { throw 'kubectl is required.' }
& kubectl --context $Context get namespace ecommerce -o name | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Cannot access namespace ecommerce on the selected context.' }

$findings = 0
$inconclusive = 0

function Write-Result([string]$ScenarioName, [string]$Status, [string]$Detail) {
    Write-Host "${ScenarioName}: $Status - $Detail"
    if ($Status -eq 'FINDING') { $script:findings++ }
    if ($Status -eq 'INCONCLUSIVE') { $script:inconclusive++ }
}

function Get-HttpResponse([string]$Path) {
    $request = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:$ProxyPort$Path")
    $request.Method = 'GET'
    $request.AllowAutoRedirect = $false
    $request.Proxy = $null
    $request.Timeout = 5000
    try {
        $response = $request.GetResponse()
    } catch [System.Net.WebException] {
        if (-not $_.Exception.Response) { throw "HTTP request to $Path failed: $($_.Exception.Message)" }
        $response = $_.Exception.Response
    }
    try {
        return [pscustomobject]@{
            Status = [int]$response.StatusCode
            Location = [string]$response.Headers['Location']
        }
    } finally { $response.Dispose() }
}

if ('web' -in $Scenario) {
    try {
        $baseline = Get-HttpResponse '/api/items'
        if ($baseline.Status -ne 200) {
            Write-Result 'web' 'INCONCLUSIVE' "Public API baseline returned HTTP $($baseline.Status), expected 200."
        } else {
            foreach ($path in @('/api/admin/me', '/api/admin/users', '/api/orders')) {
                $response = Get-HttpResponse $path
                if ($response.Status -in @(401, 403)) {
                    Write-Result "web $path" 'EXPECTED' "Anonymous request denied (HTTP $($response.Status))."
                } elseif ($response.Status -eq 200) {
                    Write-Result "web $path" 'FINDING' 'Anonymous request returned HTTP 200.'
                } else {
                    Write-Result "web $path" 'INCONCLUSIVE' "Unexpected HTTP $($response.Status)."
                }
            }
            $response = Get-HttpResponse '/admin/'
            if ($response.Status -in @(301, 302, 303, 307, 308) -and $response.Location -match '^(/admin/login(?:[?#].*)?|http://127\.0\.0\.1(?::\d+)?/admin/login(?:[?#].*)?)$') {
                Write-Result 'web /admin/' 'EXPECTED' 'Anonymous request redirected to login.'
            } elseif ($response.Status -eq 200) {
                Write-Result 'web /admin/' 'FINDING' 'Anonymous request returned HTTP 200.'
            } else {
                Write-Result 'web /admin/' 'INCONCLUSIVE' "Unexpected HTTP $($response.Status) or redirect."
            }
        }
    } catch [System.Net.WebException] {
        Write-Result 'web' 'INCONCLUSIVE' $_.Exception.Message
    } catch {
        Write-Result 'web' 'INCONCLUSIVE' $_.Exception.Message
    }
}

if ('rbac' -in $Scenario) {
    foreach ($check in @(
        @{ Verb = 'get'; Resource = 'secrets' },
        @{ Verb = 'list'; Resource = 'secrets' },
        @{ Verb = 'create'; Resource = 'pods' },
        @{ Verb = 'create'; Resource = 'pods'; Subresource = 'exec' }
    )) {
        $arguments = @('--context', $Context, '-n', 'ecommerce', 'auth', 'can-i', $check.Verb, $check.Resource)
        if ($check.Subresource) { $arguments += "--subresource=$($check.Subresource)" }
        $arguments += '--as=system:serviceaccount:ecommerce:default'
        $previous = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $result = @(& kubectl @arguments 2>&1)
            $code = $LASTEXITCODE
        } finally { $ErrorActionPreference = $previous }
        $answer = ($result -join "`n").Trim()
        $name = "rbac $($check.Verb) $($check.Resource)"
        if ($check.Subresource) { $name += "/$($check.Subresource)" }
        if ($code -eq 0 -and $answer -ceq 'yes') {
            Write-Result $name 'FINDING' 'Default ServiceAccount is authorized; review necessity and role bindings.'
        } elseif ($code -eq 1 -and $answer -ceq 'no') {
            Write-Result $name 'EXPECTED' 'Default ServiceAccount is not authorized.'
        } else {
            Write-Result $name 'INCONCLUSIVE' "Authorization query failed or returned an unexpected result (exit $code): $answer"
        }
    }
}

if ('network' -in $Scenario) {
    $probe = @'
import socket

try:
    addresses = socket.getaddrinfo("mysql.ecommerce.svc.cluster.local", 3306, type=socket.SOCK_STREAM)
except socket.gaierror:
    print("DNS_ERROR")
else:
    try:
        with socket.create_connection((addresses[0][4][0], 3306), timeout=3):
            print("REACHABLE")
    except socket.timeout:
        print("TIMEOUT")
    except OSError:
        print("NETWORK_ERROR")
'@
    $results = @{}
    foreach ($app in @('backend', 'frontend')) {
        if ($app -eq 'frontend' -and $results['backend'] -ne 'REACHABLE') {
            Write-Result 'network' 'INCONCLUSIVE' 'Backend-to-MySQL baseline failed; frontend test skipped.'
            break
        }
        $previous = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $output = @($probe | & kubectl --context $Context -n ecommerce exec -i "deployment/$app" -- python - 2>&1)
            $code = $LASTEXITCODE
        } finally { $ErrorActionPreference = $previous }
        $result = ($output -join "`n").Trim()
        $results[$app] = if ($code -eq 0) { $result } else { 'EXEC_ERROR' }
        if ($app -eq 'backend' -and $results[$app] -eq 'REACHABLE') {
            Write-Result 'network backend -> MySQL' 'EXPECTED' 'TCP baseline reachable.'
        } elseif ($app -eq 'frontend' -and $results[$app] -eq 'REACHABLE') {
            Write-Result 'network frontend -> MySQL' 'FINDING' 'TCP connection succeeded despite the intended isolation.'
        } elseif ($app -eq 'frontend' -and $results[$app] -eq 'TIMEOUT') {
            Write-Result 'network frontend -> MySQL' 'EXPECTED' 'TCP timed out; consistent with isolation, but not proof of NetworkPolicy enforcement.'
        } elseif ($app -eq 'frontend') {
            Write-Result 'network frontend -> MySQL' 'INCONCLUSIVE' "Probe result: $($results[$app])."
        }
    }
}

Write-Host "Summary: findings=$findings, inconclusive=$inconclusive"
if ($inconclusive -gt 0) { exit 2 }
if ($findings -gt 0) { exit 1 }
