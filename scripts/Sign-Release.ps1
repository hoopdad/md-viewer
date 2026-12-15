[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Directory,
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{40}$')][string] $Thumbprint,
    [switch] $Payload
)

$ErrorActionPreference = "Stop"
$certificate = Get-Item "Cert:\CurrentUser\My\$Thumbprint"
if (!$certificate.HasPrivateKey -or $certificate.NotAfter -le (Get-Date)) { throw "Valid signing key required." }
$architecture = if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq "Arm64") { "arm64" } else { "x64" }
$signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\$architecture\signtool.exe" |
    Sort-Object FullName -Descending | Select-Object -First 1
if (!$signtool) { throw "Windows SDK SignTool required." }
$files = if ($Payload) {
    @("md-viewer.exe", "md-viewer.dll", "MdViewer.Core.dll") | ForEach-Object { Get-Item (Join-Path $Directory $_) }
} else { @(Get-ChildItem $Directory -Filter "*.msi" -File) }
if (@($files).Count -eq 0) { throw "No release files to sign." }
foreach ($file in $files) {
    & $signtool.FullName sign /sha1 $Thumbprint /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 $file.FullName
    if ($LASTEXITCODE -ne 0) { throw "Signing failed: $($file.Name)." }
    & $signtool.FullName verify /pa /all /tw $file.FullName
    if ($LASTEXITCODE -ne 0) { throw "Signature verification failed: $($file.Name)." }
    $signature = Get-AuthenticodeSignature $file.FullName
    if ($signature.Status -ne "Valid" -or !$signature.TimeStamperCertificate -or $signature.SignerCertificate.Thumbprint -ne $Thumbprint) {
        throw "Trusted, timestamped signature from the configured signer required: $($file.Name)."
    }
}
