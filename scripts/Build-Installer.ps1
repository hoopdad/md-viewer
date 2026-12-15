[CmdletBinding()]
param(
    [ValidateSet("Release", "Debug")]
    [string] $Configuration = "Release",

    [ValidateSet("All", "x64", "arm64")]
    [string] $Architecture = "All",

    [string] $SigningCertificateThumbprint,

    [switch] $SkipPublish
)

$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$installerProject = Join-Path $repositoryRoot "installer\MdViewer.Installer\MdViewer.Installer.wixproj"
$appProject = Join-Path $repositoryRoot "src\MdViewer.App\MdViewer.App.csproj"
$metadata = Invoke-RestMethod "https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json"
if ($metadata.'support-phase' -eq "eol" -or [DateTime]$metadata.'eol-date' -le [DateTime]::UtcNow) {
    throw ".NET 10 is no longer supported."
}
$runtimeVersion = $metadata.'latest-runtime'
if ($runtimeVersion -notmatch '^10\.0\.\d+$') { throw "Invalid .NET servicing metadata." }
Write-Host "Publishing serviced .NET runtime $runtimeVersion using SDK $(dotnet --version)."

$architectures = if ($Architecture -eq "All") {
    @("x64", "arm64")
} else {
    @($Architecture)
}

foreach ($targetArchitecture in $architectures) {
    $runtimeIdentifier = "win-$targetArchitecture"
    $publishDirectory = Join-Path $repositoryRoot "artifacts\publish\$runtimeIdentifier"

    if (!$SkipPublish) {
        if (Test-Path -LiteralPath $publishDirectory) {
            Remove-Item -LiteralPath $publishDirectory -Recurse -Force
        }
        dotnet publish $appProject `
        --configuration $Configuration `
        --runtime $runtimeIdentifier `
        --self-contained true `
        --output $publishDirectory `
        -p:PublishSingleFile=false `
        -p:PublishReadyToRun=false `
        -p:RuntimeFrameworkVersion=$runtimeVersion `
        -p:RestoreLockedMode=true `
        -p:DebugSymbols=false `
        -p:DebugType=None

        if ($LASTEXITCODE -ne 0) {
            throw "Publishing md-viewer for $targetArchitecture failed."
        }
    } elseif (!(Test-Path (Join-Path $publishDirectory "md-viewer.exe"))) {
        throw "SkipPublish requires an existing verified payload."
    }
    if ($SigningCertificateThumbprint) {
        & (Join-Path $PSScriptRoot "Sign-Release.ps1") -Directory $publishDirectory -Thumbprint $SigningCertificateThumbprint -Payload
    }

    $restoreArguments = if ($SkipPublish) { @("--no-restore") } else { @() }
    dotnet build $installerProject @restoreArguments `
        --configuration $Configuration `
        -p:Platform=$targetArchitecture `
        -p:InstallerPlatform=$targetArchitecture `
        -p:RestoreLockedMode=true `
        -p:PublishDir=$publishDirectory `
        -p:OutputName="md-viewer-setup-$targetArchitecture"

    if ($LASTEXITCODE -ne 0) {
        throw "Building the md-viewer $targetArchitecture installer failed."
    }

    $installer = Join-Path $repositoryRoot "installer\MdViewer.Installer\bin\$targetArchitecture\$Configuration\md-viewer-setup-$targetArchitecture.msi"
    if (!(Test-Path -LiteralPath $installer -PathType Leaf)) {
        throw "The md-viewer $targetArchitecture installer was not created at $installer."
    }
    if ($SigningCertificateThumbprint) {
        & (Join-Path $PSScriptRoot "Sign-Release.ps1") -Directory (Split-Path $installer) -Thumbprint $SigningCertificateThumbprint
    }

    Write-Host "Installer created: $installer"
}
