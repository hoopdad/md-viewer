$ErrorActionPreference = "Stop"
$temporary = Join-Path ([IO.Path]::GetTempPath()) "md-viewer-security-$([guid]::NewGuid())"
$null = New-Item $temporary -ItemType Directory

function Assert-Rejected([scriptblock] $Operation, [string] $Message) {
    try { & $Operation } catch {
        if ($_.Exception.Message -like "*$Message*") { return }
        throw
    }
    throw "Expected rejection: $Message."
}

try {
    $thumbprint = "0" * 40
    # No fake certificates: invalid custody must be rejected before crypto work.
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version 1.0.3 -Thumbprint $thumbprint } "exact whitelist"
    foreach ($arch in @("x64", "arm64")) {
        foreach ($name in @("md-viewer-setup-$arch.msi", "sbom-$arch.spdx.json", "inventory-$arch.json", "verification-$arch.json", "runtime-$arch.json", "release-$arch.json")) {
            $null = New-Item (Join-Path $temporary $name) -ItemType File
        }
    }
    $extra = Join-Path $temporary "unchecksummed-candidate.json"
    $null = New-Item $extra -ItemType File
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version 1.0.3 -Thumbprint $thumbprint } "exact whitelist"
    Remove-Item -LiteralPath $extra
    $nested = Join-Path $temporary "extra"
    $null = New-Item $nested -ItemType Directory
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version 1.0.3 -Thumbprint $thumbprint } "exact whitelist"
    Remove-Item -LiteralPath $nested
    # Fixture records test mode selection; empty files are never release payloads.
    foreach ($arch in @("x64", "arm64")) {
        @{ version = "1.0.3"; sourceCommit = $env:GITHUB_SHA; signing = "signed"; signer = $thumbprint } |
            ConvertTo-Json | Set-Content (Join-Path $temporary "release-$arch.json")
    }
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version 1.0.3 -SignRelease -Thumbprint $thumbprint } "Trusted, timestamped MSI signature required"
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version 1.0.3 } "explicit signing/source intent"
    $oldRef = $env:GITHUB_REF
    try {
        $env:GITHUB_REF = "refs/heads/not-main"
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version 1.0.3 } "requires main"
        $env:GITHUB_REF = "refs/heads/main"
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version '1.0.3;command' } "Invalid version"
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version '01.0.3' } "Invalid version"
    } finally { $env:GITHUB_REF = $oldRef }
    Write-Host "PASS: missing/extra/nested release assets, branch and version-injection gates."
} finally {
    Get-ChildItem $temporary -File | ForEach-Object { Remove-Item -LiteralPath $_.FullName }
    Remove-Item -LiteralPath $temporary
}
