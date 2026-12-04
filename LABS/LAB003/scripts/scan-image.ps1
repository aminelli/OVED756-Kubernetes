[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateNotNullOrEmpty()]
    [string]$Image,
    [string]$Severity = 'HIGH,CRITICAL',
    [string]$ReportDirectory = '.trivy-reports'
)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$toolDirectory = Join-Path $env:LOCALAPPDATA 'EcommerceScanTools\bin'
if (Test-Path $toolDirectory) {
    $env:PATH = "$toolDirectory;$env:PATH"
}

$severityLevels = @('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')
$selectedLevels = @($Severity.ToUpper().Split(',') | ForEach-Object { $_.Trim() })
if (@($selectedLevels | Where-Object { $_ -notin $severityLevels }).Count -gt 0) {
    throw 'Severity must contain comma-separated LOW, MEDIUM, HIGH, or CRITICAL values.'
}
$Severity = $selectedLevels -join ','
$grypeThreshold = ($severityLevels | Where-Object { $_ -in $selectedLevels } | Select-Object -First 1).ToLower()

if ([System.IO.Path]::IsPathRooted($ReportDirectory)) {
    $reportPath = [System.IO.Path]::GetFullPath($ReportDirectory)
} else {
    $reportPath = [System.IO.Path]::GetFullPath((Join-Path $projectRoot $ReportDirectory))
}
if ($reportPath.TrimEnd('\') -ieq $projectRoot.TrimEnd('\')) {
    throw 'ReportDirectory cannot be the project root.'
}

foreach ($commandName in @('docker', 'trivy', 'grype', 'dockle', 'syft')) {
    if (-not (Get-Command $commandName -ErrorAction SilentlyContinue)) {
        throw "Required command '$commandName' was not found in PATH."
    }
}

& docker image inspect --format '{{.Id}}' $Image
if ($LASTEXITCODE -ne 0) {
    Write-Error "Local image '$Image' is unavailable or Docker is not running." -ErrorAction Continue
    exit 1
}

New-Item -ItemType Directory -Force -Path $reportPath | Out-Null
$sha256 = [System.Security.Cryptography.SHA256]::Create()
try {
    $hash = [BitConverter]::ToString($sha256.ComputeHash([Text.Encoding]::UTF8.GetBytes($Image))).Replace('-', '').Substring(0, 12).ToLower()
} finally {
    $sha256.Dispose()
}
$safeName = $Image -replace '[^a-zA-Z0-9._-]', '_'
if ($safeName.Length -gt 70) {
    $safeName = $safeName.Substring(0, 70)
}
$reportName = "$safeName-$hash"
$failures = [System.Collections.Generic.List[string]]::new()

function Invoke-Report {
    param([string]$Name, [string]$Report, [string]$Command, [string[]]$Arguments)

    if (Test-Path -LiteralPath $Report) {
        Remove-Item -LiteralPath $Report -Force
    }
    Write-Host "Running $Name..."
    & $Command @Arguments
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        $failures.Add("${Name}: exit code $code")
    }
    if ((Test-Path -LiteralPath $Report) -and (Get-Item -LiteralPath $Report).Length -gt 0) {
        Write-Host "Report: $Report"
    } else {
        $failures.Add("${Name}: report is missing or empty")
    }
}

$report = Join-Path $reportPath "trivy-$reportName.json"
Invoke-Report "Trivy $Image" $report 'trivy' @(
    'image', '--image-src', 'docker', '--scanners', 'vuln', '--severity', $Severity,
    '--format', 'json', '--output', $report, '--exit-code', '1', $Image
)

$report = Join-Path $reportPath "grype-$reportName.json"
Invoke-Report "Grype $Image" $report 'grype' @(
    "docker:$Image", '--output', 'json', '--file', $report, '--fail-on', $grypeThreshold
)

$report = Join-Path $reportPath "syft-$reportName.json"
Invoke-Report "Syft $Image" $report 'syft' @(
    "docker:$Image", '--output', "cyclonedx-json=$report"
)

$report = Join-Path $reportPath "dockle-$reportName.json"
if (Test-Path -LiteralPath $report) {
    Remove-Item -LiteralPath $report -Force
}
$temporaryDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ("image-scan-" + [guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $temporaryDirectory | Out-Null
try {
    Push-Location $temporaryDirectory
    try {
        & docker save --output image.tar $Image
        if ($LASTEXITCODE -ne 0) {
            $failures.Add("Docker save ${Image}: exit code $LASTEXITCODE")
        } else {
            Invoke-Report "Dockle $Image" $report 'dockle' @(
                '--input', 'image.tar', '--format', 'json', '--output', $report,
                '--exit-code', '1', '--exit-level', 'WARN'
            )
        }
    } finally {
        Pop-Location
    }
} finally {
    Remove-Item -LiteralPath $temporaryDirectory -Recurse -Force
}

if ($failures.Count -gt 0) {
    Write-Host "Findings or scan errors for ${Image}:"
    $failures | ForEach-Object { Write-Host "  $_" }
    exit 1
}
Write-Host "All scans for $Image completed without findings at the configured thresholds."
exit 0
