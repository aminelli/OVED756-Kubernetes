[CmdletBinding()]
param(
    [string]$Severity = 'HIGH,CRITICAL',
    [string]$ReportDirectory = '.trivy-reports',
    [switch]$SkipBuild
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

if ([System.IO.Path]::IsPathRooted($ReportDirectory)) {
    $reportPath = [System.IO.Path]::GetFullPath($ReportDirectory)
} else {
    $reportPath = [System.IO.Path]::GetFullPath((Join-Path $projectRoot $ReportDirectory))
}
if ($reportPath.TrimEnd('\') -ieq $projectRoot.TrimEnd('\')) {
    throw 'ReportDirectory cannot be the project root.'
}

foreach ($commandName in @('docker', 'trivy', 'grype', 'hadolint', 'checkov', 'dockle', 'syft')) {
    if (-not (Get-Command $commandName -ErrorAction SilentlyContinue)) {
        throw "Required command '$commandName' was not found in PATH."
    }
}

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

Push-Location $projectRoot
try {
    & docker info --format '{{.ServerVersion}}'
    if ($LASTEXITCODE -ne 0) {
        throw 'Docker is unavailable. Start Docker Desktop and retry.'
    }

    if (-not $SkipBuild) {
        foreach ($app in @('backend', 'frontend', 'backoffice')) {
            & docker build -f "$app/Dockerfile" -t "ecommerce-${app}:dev" .
            if ($LASTEXITCODE -ne 0) {
                throw "Building ecommerce-${app}:dev failed."
            }
        }
    }

    New-Item -ItemType Directory -Force -Path $reportPath | Out-Null
    foreach ($image in @('ecommerce-backend:dev', 'ecommerce-frontend:dev', 'ecommerce-backoffice:dev', 'mysql:8.4.4')) {
        & (Join-Path $PSScriptRoot 'scan-image.ps1') -Image $image -Severity $Severity -ReportDirectory $reportPath
        if ($LASTEXITCODE -ne 0) {
            $failures.Add("Image ${image}: exit code $LASTEXITCODE")
        }
    }

    $report = Join-Path $reportPath 'trivy-filesystem.json'
    Invoke-Report 'Trivy filesystem' $report 'trivy' @(
        'fs', '--scanners', 'vuln,secret,misconfig', '--skip-dirs', '.venv',
        '--skip-dirs', '.trivy-reports', '--skip-dirs', $reportPath, '--severity', $Severity, '--format', 'json',
        '--output', $report, '--exit-code', '1', '.'
    )

    foreach ($app in @('backend', 'frontend', 'backoffice')) {
        $report = Join-Path $reportPath "hadolint-$app.json"
        Invoke-Report "Hadolint $app" $report 'hadolint' @(
            '--format', 'json', '--output', $report, "$app/Dockerfile"
        )
    }

    $report = Join-Path $reportPath 'checkov.json'
    if (Test-Path -LiteralPath $report) {
        Remove-Item -LiteralPath $report -Force
    }
    Write-Host 'Running Checkov on Kubernetes manifests and Dockerfiles...'
    & checkov --directory . --framework kubernetes,dockerfile --skip-path '\.venv' --skip-path '\.trivy-reports' `
        --skip-path ([regex]::Escape($reportPath)) --skip-download --skip-results-upload `
        --output json --quiet | Out-File -LiteralPath $report -Encoding utf8
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        $failures.Add("Checkov: exit code $code")
    }
    if ((Get-Item -LiteralPath $report).Length -gt 0) {
        Write-Host "Report: $report"
    } else {
        $failures.Add('Checkov: report is empty')
    }

    if ($failures.Count -gt 0) {
        Write-Host 'Findings or scan errors:'
        $failures | ForEach-Object { Write-Host "  $_" }
        exit 1
    }
    Write-Host 'All scans completed without findings at the configured thresholds.'
} finally {
    Pop-Location
}
