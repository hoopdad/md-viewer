[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Directory,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string] $Version,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string] $Thumbprint
)

$ErrorActionPreference = "Stop"
$expected = @("x64", "arm64") | ForEach-Object {
    "md-viewer-setup-$_.msi"
    "sbom-$_.spdx.json"
    "inventory-$_.json"
    "verification-$_.json"
    "runtime-$_.json"
}
$items = @(Get-ChildItem $Directory -Recurse)
if (@($items | Where-Object { $_.PSIsContainer }).Count -or (Compare-Object @($expected | Sort-Object) @($items.Name | Sort-Object))) {
    throw "Release assets differ from exact whitelist."
}
foreach ($arch in @("x64", "arm64")) {
    $installer = Join-Path $Directory "md-viewer-setup-$arch.msi"
    $signature = Get-AuthenticodeSignature $installer
    if ($signature.Status -ne "Valid" -or !$signature.TimeStamperCertificate -or $signature.SignerCertificate.Thumbprint -ne $Thumbprint) {
        throw "Trusted, timestamped MSI signature required."
    }
    $verification = Get-Content (Join-Path $Directory "verification-$arch.json") -Raw | ConvertFrom-Json
    if ($verification.architecture -cne $arch -or $verification.appVersion -notmatch "^$([regex]::Escape($Version))(\+|$)" -or
        $verification.sha256 -ne (Get-FileHash $installer).Hash) { throw "Signed MSI does not match verified version/digest." }
    $runtime = Get-Content (Join-Path $Directory "runtime-$arch.json") -Raw | ConvertFrom-Json
    if ([version]$runtime.bundledRuntime -ne [version]$runtime.latestRuntime -or $runtime.supportPhase -eq "eol") { throw "Unserviced release runtime." }
}
