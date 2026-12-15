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
    $oldRef = $env:GITHUB_REF
    $oldSha = $env:GITHUB_SHA
    try {
        $env:GITHUB_REF = "refs/heads/main"
        $env:GITHUB_SHA = "1" * 40
        $fixture = @{ history = @(); draft = $null; failHistory = $false; secondPage = @() }
        function gh {
            $global:LASTEXITCODE = 0
            $endpoint = @($args | Where-Object { $_ -like "repos/*" })[0]
            switch -Wildcard ($endpoint) {
                "*/commits/main" { $env:GITHUB_SHA }
                "*/git/matching-refs/*" { "[]" }
                "*/releases/tags/*" { $fixture.draft | ConvertTo-Json }
                "*/releases?per_page=100" {
                    if ($fixture.failHistory) { $global:LASTEXITCODE = 1; "[]" }
                    else { ConvertTo-Json -InputObject @(@($fixture.history), @($fixture.secondPage)) -Depth 10 }
                }
                "*/actions/workflows/*" { '{"workflow_runs":[{"conclusion":"success"}]}' }
                default { throw "Unexpected fixture API: $endpoint" }
            }
        }
        & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version 1.0.3
        $fixture.history = @(@{ id = 1; tag_name = "v1.0.2"; draft = $true; prerelease = $false })
        & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version 1.0.3
        foreach ($tag in @("v1.0.3", "v1.0.4")) {
            $fixture.history = @(@{ id = 2; tag_name = $tag; draft = $true; prerelease = $false })
            Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version 1.0.3 } "advance all stable version history"
        }
        $fixture.draft = @{ id = 3; tag_name = "v1.0.3"; draft = $true; prerelease = $false; target_commitish = $env:GITHUB_SHA }
        $fixture.history = @(@{ id = 1; tag_name = "v1.0.2"; draft = $true; prerelease = $false }, $fixture.draft)
        & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version 1.0.3 -DraftAlreadyCreated
        $fixture.secondPage = @(@{ id = 4; tag_name = "v1.0.4"; draft = $true; prerelease = $false })
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version 1.0.3 -DraftAlreadyCreated } "advance all stable version history"
        $fixture.secondPage = @()
        $fixture.history += @{ id = 4; tag_name = "v1.0.3"; draft = $true; prerelease = $false }
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version 1.0.3 -DraftAlreadyCreated } "advance all stable version history"
        $fixture.failHistory = $true
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version 1.0.3 } "Cannot query stable release history"
    } finally {
        Remove-Item Function:\gh
        $env:GITHUB_REF = $oldRef
        $env:GITHUB_SHA = $oldSha
    }
    Write-Host "PASS: release assets, branch/version injection, withdrawn release history, own draft and API-failure gates."
} finally {
    Get-ChildItem $temporary -File | ForEach-Object { Remove-Item -LiteralPath $_.FullName }
    Remove-Item -LiteralPath $temporary
}
