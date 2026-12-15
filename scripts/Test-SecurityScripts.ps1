$ErrorActionPreference = "Stop"
[xml]$props = Get-Content Directory.Build.props
$version = [string]$props.Project.PropertyGroup.Version
$nextVersion = [version]$version
$nextVersion = "$($nextVersion.Major).$($nextVersion.Minor).$($nextVersion.Build + 1)"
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
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version $version -Thumbprint $thumbprint } "exact whitelist"
    foreach ($arch in @("x64", "arm64")) {
        foreach ($name in @("md-viewer-setup-$arch.msi", "sbom-$arch.spdx.json", "inventory-$arch.json", "verification-$arch.json", "runtime-$arch.json", "release-$arch.json")) {
            $null = New-Item (Join-Path $temporary $name) -ItemType File
        }
    }
    $extra = Join-Path $temporary "unchecksummed-candidate.json"
    $null = New-Item $extra -ItemType File
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version $version -Thumbprint $thumbprint } "exact whitelist"
    Remove-Item -LiteralPath $extra
    $nested = Join-Path $temporary "extra"
    $null = New-Item $nested -ItemType Directory
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version $version -Thumbprint $thumbprint } "exact whitelist"
    Remove-Item -LiteralPath $nested
    # Fixture records test mode selection; empty files are never release payloads.
    foreach ($arch in @("x64", "arm64")) {
        @{ version = $version; sourceCommit = $env:GITHUB_SHA; signing = "signed"; signer = $thumbprint } |
            ConvertTo-Json | Set-Content (Join-Path $temporary "release-$arch.json")
    }
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version $version -SignRelease -Thumbprint $thumbprint } "Trusted, timestamped MSI signature required"
    Assert-Rejected { & "$PSScriptRoot\Test-ReleaseAssets.ps1" -Directory $temporary -Version $version } "explicit signing/source intent"
    $oldRef = $env:GITHUB_REF
    try {
        $env:GITHUB_REF = "refs/heads/not-main"
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version } "requires main"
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
            if ($args[0] -eq "release") {
                switch ($args[1]) {
                    "create" { $fixture.history += $fixture.draft }
                    "upload" { $fixture.uploaded = $true }
                    "edit" {
                        if (!$fixture.uploaded) { throw "Publication before fixture upload." }
                        $fixture.draft.draft = $false
                        $fixture.draft.immutable = $true
                    }
                    default { throw "Unexpected fixture release mutation." }
                }
                return
            }
            $endpoint = @($args | Where-Object { $_ -like "repos/*" })[0]
            switch -Wildcard ($endpoint) {
                "*/commits/main" { $env:GITHUB_SHA }
                "*/git/matching-refs/*" { "[]" }
                "*/releases/484041724" { $fixture.draft | ConvertTo-Json }
                "*/releases?per_page=100" {
                    if ($fixture.failHistory) { $global:LASTEXITCODE = 1; "[]" }
                    else { ConvertTo-Json -InputObject @(@($fixture.history), @($fixture.secondPage)) -Depth 10 }
                }
                "*/actions/workflows/*" { '{"workflow_runs":[{"conclusion":"success"}]}' }
                default { throw "Unexpected fixture API: $endpoint" }
            }
        }
        & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version
        $fixture.history = @(@{ id = 1; tag_name = "v1.0.3"; draft = $true; prerelease = $false })
        & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version
        foreach ($tag in @("v$version", "v$nextVersion")) {
            $fixture.history = @(@{ id = 2; tag_name = $tag; draft = $true; prerelease = $false })
            Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version } "advance all stable version history"
        }
        $fixture.draft = @{ id = 484041724; tag_name = "v$version"; draft = $true; prerelease = $false; target_commitish = $env:GITHUB_SHA }
        $fixture.history = @(@{ id = 1; tag_name = "v1.0.3"; draft = $true; prerelease = $false }, $fixture.draft)
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version -DraftAlreadyCreated } "draft release ID required"
        & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version -DraftAlreadyCreated -DraftReleaseId 484041724
        $fixture.draft.target_commitish = "2" * 40
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version -DraftAlreadyCreated -DraftReleaseId 484041724 } "Draft/tag source identity changed"
        $fixture.draft.target_commitish = $env:GITHUB_SHA
        $fixture.draft.tag_name = "v$nextVersion"
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version -DraftAlreadyCreated -DraftReleaseId 484041724 } "Draft/tag source identity changed"
        $fixture.draft.tag_name = "v$version"
        $fixture.secondPage = @(@{ id = 4; tag_name = "v$nextVersion"; draft = $true; prerelease = $false })
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version -DraftAlreadyCreated -DraftReleaseId 484041724 } "advance all stable version history"
        $fixture.secondPage = @()
        $fixture.history += @{ id = 4; tag_name = "v$version"; draft = $true; prerelease = $false }
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version -DraftAlreadyCreated -DraftReleaseId 484041724 } "advance all stable version history"
        $fixture.failHistory = $true
        Assert-Rejected { & "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $version } "Cannot query stable release history"
        $fixture.failHistory = $false
        $fixture.history = @(@{ id = 1; tag_name = "v1.0.3"; draft = $true; prerelease = $false })
        $workspace = Join-Path $temporary "publisher"
        $payload = Join-Path $workspace "release"
        $null = New-Item $payload -ItemType Directory
        Copy-Item Directory.Build.props $workspace
        Get-ChildItem $temporary -File | Copy-Item -Destination $payload
        $null = New-Item (Join-Path $payload "provenance.jsonl") -ItemType File
        $null = New-Item (Join-Path $payload "SHA256SUMS.txt") -ItemType File
        $fixture.draft.assets = @(Get-ChildItem $payload -File | ForEach-Object {
            @{ name = $_.Name; size = $_.Length; digest = "sha256:$((Get-FileHash $_.FullName).Hash.ToLowerInvariant())" }
        })
        Push-Location $workspace
        try {
            & "$PSScriptRoot\Publish-Release.ps1" -Version $version -Directory $payload
            if (!$fixture.draft.immutable -or $fixture.draft.draft) { throw "Fixture draft not published." }
        } finally {
            Pop-Location
            Remove-Item -LiteralPath $workspace -Recurse -Force
        }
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
