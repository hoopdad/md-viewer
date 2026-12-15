[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Installer,
    [Parameter(Mandatory)][ValidateSet("x64", "arm64")][string] $Architecture,
    [Parameter(Mandatory)][string] $OutputDirectory,
    [string] $ComparePayload
)

$ErrorActionPreference = "Stop"
$Installer = (Resolve-Path $Installer).Path
$api = New-Object -ComObject WindowsInstaller.Installer
$database = $api.OpenDatabase($Installer, 0)
$view = $database.OpenView("SELECT ``Value`` FROM ``Property`` WHERE ``Property`` = 'ProductVersion'")
$view.Execute()
$msiVersion = $view.Fetch().StringData(1)
$summary = $database.SummaryInformation(0)
$template = $summary.Property(7)
if ($template -notmatch "^$Architecture;") { throw "MSI template $template does not match $Architecture." }
$null = New-Item -ItemType Directory -Force $OutputDirectory
$OutputDirectory = (Resolve-Path $OutputDirectory).Path
$extract = Join-Path $OutputDirectory "extracted"
if (Test-Path $extract) { throw "Extraction directory must be new: $extract." }
$process = Start-Process msiexec.exe -ArgumentList @("/a", "`"$Installer`"", "/qn", "TARGETDIR=`"$extract`"", "/l*v", "`"$OutputDirectory\extract.log`"") -PassThru -Wait
if ($process.ExitCode -ne 0) { throw "MSI extraction failed: $($process.ExitCode)." }
$apps = @(Get-ChildItem $extract -Filter md-viewer.exe -Recurse -File)
if ($apps.Count -ne 1) { throw "Expected exactly one app in MSI." }
$payload = $apps[0].Directory.FullName
$appVersion = ($apps[0].VersionInfo.ProductVersion -split '\+')[0]
if ([version]$msiVersion -ne [version]$appVersion) { throw "MSI and app versions differ." }
$expectedMachine = if ($Architecture -eq "arm64") { 0xAA64 } else { 0x8664 }
foreach ($name in @("md-viewer.exe", "coreclr.dll", "WebView2Loader.dll")) {
    $file = [IO.File]::OpenRead((Join-Path $payload $name))
    $reader = [IO.BinaryReader]::new($file)
    try {
        $file.Position = 0x3c
        $offset = $reader.ReadInt32()
        $file.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $expectedMachine) { throw "$name is not native $Architecture." }
    } finally { $reader.Dispose() }
}
$configuration = Get-Content (Join-Path $payload "md-viewer.runtimeconfig.json") -Raw | ConvertFrom-Json
$frameworks = @($configuration.runtimeOptions.includedFrameworks)
foreach ($name in @("Microsoft.NETCore.App", "Microsoft.WindowsDesktop.App")) {
    if (@($frameworks | Where-Object { $_.name -eq $name }).Count -ne 1) { throw "$name not bundled." }
}
if ($ComparePayload) {
    $source = (Resolve-Path $ComparePayload).Path
    $expected = @(Get-ChildItem $source -Recurse -File | ForEach-Object { [IO.Path]::GetRelativePath($source, $_.FullName) } | Sort-Object)
    $actual = @(Get-ChildItem $payload -Recurse -File | ForEach-Object { [IO.Path]::GetRelativePath($payload, $_.FullName) } | Sort-Object)
    if (Compare-Object $expected $actual) { throw "MSI file list differs from published payload." }
    foreach ($path in $expected) {
        if ((Get-FileHash (Join-Path $source $path)).Hash -ne (Get-FileHash (Join-Path $payload $path)).Hash) { throw "MSI payload changed: $path." }
    }
}
@{
    installer = [IO.Path]::GetFileName($Installer)
    sha256 = (Get-FileHash $Installer).Hash.ToLowerInvariant()
    architecture = $Architecture
    frameworks = $frameworks
    appVersion = $apps[0].VersionInfo.ProductVersion
    msiVersion = $msiVersion
    msiTemplate = $template
    runnerArchitecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
    verifierCommit = $env:GITHUB_SHA
} | ConvertTo-Json -Depth 10 | Set-Content "$OutputDirectory\installer-verification.json"
$payload | Set-Content "$OutputDirectory\payload-path.txt"
Write-Host "PASS: $Architecture MSI extracted; native apphost/coreclr/WebView2Loader; both runtime packs; exact payload."
