[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    throw 'The pinned audit tool releases currently support Windows AMD64 only.'
}
foreach ($command in @('curl.exe', 'tar.exe')) {
    if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
        throw "Required command '$command' was not found."
    }
}

$toolRoot = Join-Path $env:LOCALAPPDATA 'EcommerceKubeAudit'
$bin = Join-Path $toolRoot 'bin'
New-Item -ItemType Directory -Force -Path $bin | Out-Null
$env:PATH = "$bin;$env:PATH"
$tools = @(
    @{ Name = 'kubescape'; Asset = 'kubescape_4.0.21_windows_amd64.tar.gz'; Url = 'https://github.com/kubescape/kubescape/releases/download/v4.0.21/kubescape_4.0.21_windows_amd64.tar.gz'; Sha256 = 'eb69559b8557effe6d339c99d32fbef26f5dbc32835c7a000ec60ad16ebb4130'; Executable = 'kubescape.exe' },
    @{ Name = 'kube-linter'; Asset = 'kube-linter.exe'; Url = 'https://github.com/stackrox/kube-linter/releases/download/v0.8.3/kube-linter.exe'; Sha256 = '8b0ccf51f18ab786fdcdede55046afc701a75c75122e046a2f0d3244bc91274a'; Executable = 'kube-linter.exe' },
    @{ Name = 'polaris'; Asset = 'polaris_10.2.7_windows_amd64.tar.gz'; Url = 'https://github.com/FairwindsOps/polaris/releases/download/v10.2.7/polaris_10.2.7_windows_amd64.tar.gz'; Sha256 = '61b05d1c5c3be48f9e73fda52f7beaddb4d23f9f9aa11e877d6ffd281d95700c'; Executable = 'polaris.exe' },
    @{ Name = 'kube-score'; Asset = 'kube-score_1.20.0_windows_amd64.exe'; Url = 'https://github.com/zegl/kube-score/releases/download/v1.20.0/kube-score_1.20.0_windows_amd64.exe'; Sha256 = 'bc5407f30e80534e746c6188409d07a2336c99227daac453d091f25f74f969f0'; Executable = 'kube-score.exe' },
    @{ Name = 'kyverno'; Asset = 'kyverno-cli_v1.20.0_windows_x86_64.zip'; Url = 'https://github.com/kyverno/kyverno/releases/download/v1.20.0/kyverno-cli_v1.20.0_windows_x86_64.zip'; Sha256 = '8f90ecd540b87252eb6d43702bdf2543f7fd026043b4b28de4540338cf247725'; Executable = 'kyverno.exe' },
    @{ Name = 'kubeaudit'; Asset = 'kubeaudit_0.22.2_windows_amd64.tar.gz'; Url = 'https://github.com/Shopify/kubeaudit/releases/download/v0.22.2/kubeaudit_0.22.2_windows_amd64.tar.gz'; Sha256 = 'e70c5314e2bf2b88605c8470c37843459798f80cc1df22ea0255b91778534924'; Executable = 'kubeaudit.exe' },
    @{ Name = 'rbac-tool'; Asset = 'rbac-tool_v1.20.0_windows_amd64.tar.gz'; Url = 'https://github.com/alcideio/rbac-tool/releases/download/v1.20.0/rbac-tool_v1.20.0_windows_amd64.tar.gz'; Sha256 = '869a6b6cbea6b0a401eda9891695c7dbc4dc44344629ab67fc81037d2d14c656'; Executable = 'rbac-tool.exe' },
    @{ Name = 'kube-bench'; Asset = 'kube-bench_0.17.0_linux_amd64.tar.gz'; Url = 'https://github.com/aquasecurity/kube-bench/releases/download/v0.17.0/kube-bench_0.17.0_linux_amd64.tar.gz'; Sha256 = '6cdba6e4a191beca209270b4ff8d4f49405a865532b648f29c3b97ab110567ff'; Executable = 'kube-bench' }
)

foreach ($tool in $tools) {
    $benchPath = Join-Path $toolRoot 'kube-bench'
    if ($tool.Name -eq 'kube-bench') {
        if ((Test-Path -LiteralPath (Join-Path $benchPath 'kube-bench')) -and
            (Test-Path -LiteralPath (Join-Path $benchPath 'cfg\config.yaml'))) {
            Write-Host 'Using the existing local kube-bench Linux distribution.'
            continue
        }
        if (Test-Path -LiteralPath $benchPath) {
            throw "Incomplete kube-bench installation at '$benchPath'; resolve it before retrying."
        }
    } elseif (Get-Command $tool.Name -ErrorAction SilentlyContinue) {
        Write-Host "Using existing $($tool.Name)."
        continue
    }

    $temporary = Join-Path ([System.IO.Path]::GetTempPath()) ("kube-audit-install-" + [guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $temporary | Out-Null
    try {
        $archive = Join-Path $temporary $tool.Asset
        Write-Host "Downloading $($tool.Name)..."
        & curl.exe -fLsS --output $archive $tool.Url
        if ($LASTEXITCODE -ne 0) {
            throw "Downloading $($tool.Name) failed with exit code $LASTEXITCODE."
        }
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ine $tool.Sha256) {
            throw "Checksum mismatch for $($tool.Name); refusing installation."
        }
        if ($tool.Asset -like '*.exe') {
            Copy-Item -LiteralPath $archive -Destination (Join-Path $bin $tool.Executable)
        } else {
            $extracted = Join-Path $temporary 'extracted'
            New-Item -ItemType Directory -Path $extracted | Out-Null
            & tar.exe -xf $archive -C $extracted
            if ($LASTEXITCODE -ne 0) {
                throw "Extracting $($tool.Name) failed with exit code $LASTEXITCODE."
            }
            if ($tool.Name -eq 'kube-bench') {
                if (-not (Test-Path -LiteralPath (Join-Path $extracted 'kube-bench')) -or
                    -not (Test-Path -LiteralPath (Join-Path $extracted 'cfg\config.yaml'))) {
                    throw 'The kube-bench distribution lacks its binary or configuration.'
                }
                Move-Item -LiteralPath $extracted -Destination $benchPath
            } else {
                $executables = @(Get-ChildItem -LiteralPath $extracted -Recurse -File -Filter $tool.Executable)
                if ($executables.Count -ne 1) {
                    throw "Expected one $($tool.Executable) in the release archive, found $($executables.Count)."
                }
                Copy-Item -LiteralPath $executables[0].FullName -Destination (Join-Path $bin $tool.Executable)
            }
        }
        Write-Host "Installed $($tool.Name)."
    } finally {
        Remove-Item -LiteralPath $temporary -Recurse -Force
    }
}
