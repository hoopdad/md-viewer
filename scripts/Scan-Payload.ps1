[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Payload,
    [Parameter(Mandatory)][string] $OutputDirectory
)

$ErrorActionPreference = "Stop"
$null = New-Item -ItemType Directory -Force $OutputDirectory
$Payload = (Resolve-Path $Payload).Path
$OutputDirectory = (Resolve-Path $OutputDirectory).Path
$inventory = @(Get-ChildItem $Payload -Recurse -File | Sort-Object FullName | ForEach-Object {
    @{
        path = [IO.Path]::GetRelativePath($Payload, $_.FullName)
        sha256 = (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        size = $_.Length
        productVersion = $_.VersionInfo.ProductVersion
        fileVersion = $_.VersionInfo.FileVersion
    }
})
$inventory | ConvertTo-Json -Depth 10 | Set-Content "$OutputDirectory\payload-inventory.json"
syft scan "dir:$Payload" -o "syft-json=$OutputDirectory\sbom.syft.json" -o "spdx-json=$OutputDirectory\sbom.spdx.json"
if ($LASTEXITCODE -ne 0) { throw "SBOM generation failed." }
$sbom = Get-Content "$OutputDirectory\sbom.syft.json" -Raw | ConvertFrom-Json
foreach ($required in @("Markdig", "Microsoft.Web.WebView2")) {
    if (@($sbom.artifacts | Where-Object { $_.name -eq $required }).Count -eq 0) { throw "SBOM is missing $required." }
}
foreach ($framework in @("Microsoft.NETCore.App", "Microsoft.WindowsDesktop.App")) {
    if (@($sbom.artifacts | Where-Object { $_.name -like "runtimepack.$framework.Runtime.win-*" }).Count -ne 1) {
        throw "SBOM is missing the actual $framework runtime pack."
    }
}
if (@($inventory | Where-Object { $_.path -eq "coreclr.dll" }).Count -ne 1) { throw "Runtime missing from payload inventory." }
$env:GRYPE_DB_VALIDATE_AGE = "true"
$env:GRYPE_DB_MAX_ALLOWED_BUILT_AGE = "120h"
$env:GRYPE_DB_REQUIRE_UPDATE_CHECK = "true"
grype db update 2>&1 | Tee-Object "$OutputDirectory\grype-db-update.log"
if ($LASTEXITCODE -ne 0) { throw "Grype advisory database update failed." }
grype db status -o json | Set-Content "$OutputDirectory\grype-db-status.json"
if ($LASTEXITCODE -ne 0) { throw "Grype advisory database is unavailable/stale." }
grype "sbom:$OutputDirectory\sbom.syft.json" --add-cpes-if-none --fail-on high -o json --file "$OutputDirectory\vulnerabilities.json"
if ($LASTEXITCODE -ne 0) { throw "Payload scan failed or reported vulnerabilities; see vulnerabilities.json." }
