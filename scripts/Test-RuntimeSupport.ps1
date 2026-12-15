[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Payload,
    [Parameter(Mandatory)][string] $OutputDirectory
)

$ErrorActionPreference = "Stop"
$null = New-Item -ItemType Directory -Force $OutputDirectory
$runtime = Get-Item (Join-Path $Payload "System.Private.CoreLib.dll")
$version = [version](($runtime.VersionInfo.ProductVersion -split '[- +]')[0])
$desktop = Get-Item (Join-Path $Payload "PresentationFramework.dll")
$desktopVersion = [version](($desktop.VersionInfo.ProductVersion -split '[- +]')[0])
$config = Get-Content (Join-Path $Payload "md-viewer.runtimeconfig.json") -Raw | ConvertFrom-Json
foreach ($framework in @($config.runtimeOptions.includedFrameworks)) {
    if ([version]$framework.version -ne $version) { throw "Runtime metadata differs from actual bundled runtime." }
}
$channel = "$($version.Major).$($version.Minor)"
$metadata = Invoke-RestMethod "https://builds.dotnet.microsoft.com/dotnet/release-metadata/$channel/releases.json"
$metadata | ConvertTo-Json -Depth 100 | Set-Content "$OutputDirectory\dotnet-release-metadata.json"
$latest = [version]$metadata.'latest-runtime'
@{
    observedAt = [DateTimeOffset]::UtcNow.ToString("o")
    channel = $channel
    bundledRuntime = $version.ToString()
    bundledDesktopRuntime = $desktopVersion.ToString()
    coreLibraryProductVersion = $runtime.VersionInfo.ProductVersion
    desktopProductVersion = $desktop.VersionInfo.ProductVersion
    latestRuntime = $latest.ToString()
    supportPhase = $metadata.'support-phase'
    endOfLife = $metadata.'eol-date'
    metadataLastUpdated = $metadata.'last-updated'
    webView2 = "Evergreen browser runtime is external; SDK/loader inventory is not proof of installed runtime patching."
} | ConvertTo-Json | Set-Content "$OutputDirectory\runtime-support.json"
if ($metadata.'support-phase' -eq "eol" -or [DateTime]$metadata.'eol-date' -le [DateTime]::UtcNow) { throw "Bundled .NET $version is out of support." }
if ($version -lt $latest -or $desktopVersion -lt $latest) { throw "Bundled .NET $version / Desktop $desktopVersion is behind serviced runtime $latest; rebuild and release." }
Write-Host "PASS: bundled .NET $version is current and supported."
