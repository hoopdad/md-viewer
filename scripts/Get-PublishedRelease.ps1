[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet("x64", "arm64")][string] $Architecture,
    [Parameter(Mandatory)][string] $OutputDirectory
)

$ErrorActionPreference = "Stop"
$null = New-Item -ItemType Directory -Force $OutputDirectory
$json = gh api repos/hoopdad/md-viewer/releases/latest
if ($LASTEXITCODE -ne 0) { throw "Cannot resolve supported published release." }
$json | Set-Content "$OutputDirectory\release.json"
$release = $json | ConvertFrom-Json
if ($release.draft -or $release.prerelease) { throw "Expected latest stable release." }
$names = @("md-viewer-setup-$Architecture.msi", "SHA256SUMS.txt")
foreach ($name in $names) {
    $assets = @($release.assets | Where-Object { $_.name -ceq $name })
    if ($assets.Count -ne 1 -or $assets[0].digest -notmatch '^sha256:[0-9a-f]{64}$') { throw "Missing asset/digest: $name." }
    Invoke-WebRequest $assets[0].browser_download_url -OutFile (Join-Path $OutputDirectory $name)
    if ("sha256:$((Get-FileHash (Join-Path $OutputDirectory $name)).Hash.ToLowerInvariant())" -cne $assets[0].digest) { throw "GitHub digest mismatch: $name." }
}
$installer = "md-viewer-setup-$Architecture.msi"
$lines = @(Get-Content "$OutputDirectory\SHA256SUMS.txt" | Where-Object { $_ -match "^[0-9a-fA-F]{64}\s+\*?$([regex]::Escape($installer))$" })
if ($lines.Count -ne 1 -or ($lines[0] -split '\s+')[0] -ne (Get-FileHash "$OutputDirectory\$installer").Hash) {
    throw "Release checksum manifest mismatch."
}
Write-Host "Verified GitHub digests and release checksum manifest for $($release.tag_name), $Architecture."
