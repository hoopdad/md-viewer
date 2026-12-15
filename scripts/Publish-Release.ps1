[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Version,
    [Parameter(Mandatory)][string] $Directory,
    [switch] $SignRelease
)

$ErrorActionPreference = "Stop"
& "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $Version
$assets = @(Get-ChildItem $Directory -File | Sort-Object Name)
$expected = @("provenance.jsonl", "SHA256SUMS.txt")
foreach ($arch in @("x64", "arm64")) {
    $expected += @("md-viewer-setup-$arch.msi", "sbom-$arch.spdx.json", "inventory-$arch.json", "verification-$arch.json", "runtime-$arch.json", "release-$arch.json")
}
if (Compare-Object @($expected | Sort-Object) @($assets.Name | Sort-Object)) { throw "Unexpected final release assets." }
$tag = "v$Version"
$label = if ($SignRelease) { "SIGNED" } else { "UNSIGNED" }
$notes = if ($SignRelease) { "Trusted timestamped signatures verified. See release records, checksums, SBOMs and provenance." } else {
    "UNSIGNED release: installers are not code-signed. Windows may show unknown-publisher or SmartScreen warnings. Verify SHA-256 checksums and provenance and follow your organization's software policy."
}
gh release create $tag --repo hoopdad/md-viewer --target $env:GITHUB_SHA --title "md-viewer $Version ($label)" --notes $notes --generate-notes --draft
if ($LASTEXITCODE -ne 0) { throw "Draft creation uncertain/failed; inspect GitHub before retrying." }
$history = gh api --paginate --slurp "repos/hoopdad/md-viewer/releases?per_page=100" | ConvertFrom-Json -NoEnumerate
if ($LASTEXITCODE -ne 0 -or $null -eq $history -or $history -isnot [array]) { throw "Cannot locate created draft; inspect GitHub before retrying." }
$created = @(foreach ($page in $history) { $page | Where-Object { $_.tag_name -ceq $tag } })
$null = New-Item artifacts -ItemType Directory -Force
$created | ConvertTo-Json -Depth 50 | Set-Content artifacts\release-draft-created.json
if ($created.Count -ne 1 -or $created[0].id -le 0 -or !$created[0].draft -or $created[0].target_commitish -cne $env:GITHUB_SHA) {
    throw "Created draft identity mismatch; preserve for owner inspection."
}
$created = $created[0]
gh release upload $tag --repo hoopdad/md-viewer @($assets.FullName)
if ($LASTEXITCODE -ne 0) { throw "Draft upload uncertain/failed; preserve draft for inspection. Never clobber." }
$remote = gh api "repos/hoopdad/md-viewer/releases/$($created.id)" | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw "Cannot verify draft read-back." }
$remote | ConvertTo-Json -Depth 50 | Set-Content artifacts\release-draft-readback.json
if ($remote.id -ne $created.id -or !$remote.draft -or $remote.tag_name -cne $tag -or $remote.target_commitish -cne $env:GITHUB_SHA -or
    (Compare-Object @($expected | Sort-Object) @($remote.assets.name | Sort-Object))) { throw "Draft identity/whitelist mismatch." }
foreach ($asset in $assets) {
    $stored = @($remote.assets | Where-Object { $_.name -ceq $asset.Name })
    if ($stored.Count -ne 1 -or $stored[0].digest -cne "sha256:$((Get-FileHash $asset.FullName).Hash.ToLowerInvariant())" -or $stored[0].size -ne $asset.Length) {
        throw "Uploaded digest/size mismatch: $($asset.Name)."
    }
}
# Recheck after upload: approval/signing may have taken hours.
& "$PSScriptRoot\Test-ReleaseIdentity.ps1" -Version $Version -DraftAlreadyCreated -DraftReleaseId $created.id
gh release edit $tag --repo hoopdad/md-viewer --draft=false --latest
if ($LASTEXITCODE -ne 0) { throw "Publication uncertain; inspect remote release before any retry." }
$published = gh api "repos/hoopdad/md-viewer/releases/$($created.id)" | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw "Cannot confirm publication." }
$published | ConvertTo-Json -Depth 50 | Set-Content artifacts\release-published-readback.json
if ($published.id -ne $created.id -or $published.tag_name -cne $tag -or
    $published.target_commitish -cne $env:GITHUB_SHA -or $published.draft -or !$published.immutable) {
    throw "Publication is not confirmed immutable with the expected identity; owner intervention required."
}
