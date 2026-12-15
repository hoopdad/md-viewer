[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Version,
    [Parameter(Mandatory)][string] $Directory
)

$ErrorActionPreference = "Stop"
& "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $Version
$assets = @(Get-ChildItem $Directory -File | Sort-Object Name)
$expected = @("provenance.jsonl", "SHA256SUMS.txt")
foreach ($arch in @("x64", "arm64")) {
    $expected += @("md-viewer-setup-$arch.msi", "sbom-$arch.spdx.json", "inventory-$arch.json", "verification-$arch.json", "runtime-$arch.json")
}
if (Compare-Object @($expected | Sort-Object) @($assets.Name | Sort-Object)) { throw "Unexpected final release assets." }
$tag = "v$Version"
gh release create $tag --repo hoopdad/md-viewer --target $env:GITHUB_SHA --title "md-viewer $Version" --generate-notes --draft
if ($LASTEXITCODE -ne 0) { throw "Draft creation uncertain/failed; inspect GitHub before retrying." }
gh release upload $tag --repo hoopdad/md-viewer @($assets.FullName)
if ($LASTEXITCODE -ne 0) { throw "Draft upload uncertain/failed; preserve draft for inspection. Never clobber." }
$remote = gh api "repos/hoopdad/md-viewer/releases/tags/$tag" | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw "Cannot verify draft read-back." }
$null = New-Item artifacts -ItemType Directory -Force
$remote | ConvertTo-Json -Depth 50 | Set-Content artifacts\release-draft-readback.json
if (!$remote.draft -or $remote.tag_name -cne $tag -or $remote.target_commitish -cne $env:GITHUB_SHA -or
    (Compare-Object @($expected | Sort-Object) @($remote.assets.name | Sort-Object))) { throw "Draft identity/whitelist mismatch." }
foreach ($asset in $assets) {
    $stored = @($remote.assets | Where-Object { $_.name -ceq $asset.Name })
    if ($stored.Count -ne 1 -or $stored[0].digest -cne "sha256:$((Get-FileHash $asset.FullName).Hash.ToLowerInvariant())" -or $stored[0].size -ne $asset.Length) {
        throw "Uploaded digest/size mismatch: $($asset.Name)."
    }
}
# Recheck after upload: approval/signing may have taken hours.
& "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $Version -DraftAlreadyCreated
gh release edit $tag --repo hoopdad/md-viewer --draft=false --latest
if ($LASTEXITCODE -ne 0) { throw "Publication uncertain; inspect remote release before any retry." }
$published = gh api "repos/hoopdad/md-viewer/releases/tags/$tag" | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw "Cannot confirm publication." }
$published | ConvertTo-Json -Depth 50 | Set-Content artifacts\release-published-readback.json
if ($published.draft -or !$published.immutable) { throw "Publication is not confirmed immutable; owner intervention required." }
