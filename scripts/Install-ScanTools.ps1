[CmdletBinding()]
param([string] $Destination = "$env:RUNNER_TEMP\md-viewer-tools")

$ErrorActionPreference = "Stop"
$null = New-Item -ItemType Directory -Force $Destination
$architecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
$syftHash = if ($architecture -eq "Arm64") {
    "7f3cace29c2a7d2478de834aaa42663b8dbf82c9e8abc6a0917b437584ea54e1"
} else { "0a10e03ffd124c304fd7e7491262dba2e5f68eb12378b106d7525146675b2e3a" }
$syftArchitecture = if ($architecture -eq "Arm64") { "arm64" } else { "amd64" }
$tools = @(
    @{ Name = "syft"; Version = "1.57.2"; Architecture = $syftArchitecture; Hash = $syftHash },
    @{ Name = "grype"; Version = "0.122.1"; Architecture = "amd64"; Hash = "24e19d6378782d2da343b80c632e342bcdd3bd1bf44e415a0ff81cf85ce1043a" }
)
foreach ($tool in $tools) {
    $asset = "$($tool.Name)_$($tool.Version)_windows_$($tool.Architecture).zip"
    $zip = Join-Path $Destination $asset
    Invoke-WebRequest "https://github.com/anchore/$($tool.Name)/releases/download/v$($tool.Version)/$asset" -OutFile $zip
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $tool.Hash) { throw "$asset failed checksum verification." }
    Expand-Archive $zip (Join-Path $Destination $tool.Name) -Force
    $directory = Join-Path $Destination $tool.Name
    $env:PATH = "$directory;$env:PATH"
    if ($env:GITHUB_PATH) { $directory | Add-Content $env:GITHUB_PATH }
    & (Join-Path $directory "$($tool.Name).exe") version
    if ($LASTEXITCODE -ne 0) { throw "$($tool.Name) cannot execute on $architecture." }
}
Write-Host "OS architecture: $architecture; Syft: $syftArchitecture; Grype: amd64 (emulated on ARM64)."
