[CmdletBinding()]
param(
    [string] $OutputDirectory = "artifacts\audit",
    [string] $ServiceIndex
)

$ErrorActionPreference = "Stop"
$null = New-Item -ItemType Directory -Force $OutputDirectory
# Probe the actual advisory service as well as asking NuGet to audit. An empty
# vulnerability result must not conceal a failed or stale advisory download.
if (!$ServiceIndex) {
    $sources = @(dotnet nuget list source --format short | Where-Object { $_ -match '^E\s+https://' } |
        ForEach-Object { ($_ -split '\s+', 2)[1] })
    if ($LASTEXITCODE -ne 0 -or $sources.Count -ne 1) { throw "Specify one configured HTTPS advisory/package feed via -ServiceIndex." }
    $ServiceIndex = $sources[0]
}
$service = Invoke-RestMethod $ServiceIndex
$resource = @($service.resources | Where-Object { $_.'@type' -eq "VulnerabilityInfo/6.7.0" })
if ($resource.Count -ne 1) { throw "NuGet advisory service is missing." }
$index = Invoke-RestMethod $resource[0].'@id'
$index | ConvertTo-Json -Depth 20 | Set-Content "$OutputDirectory\nuget-advisory-index.json"
if ($index.Count -eq 0) { throw "NuGet advisory index is empty." }
$count = 0
$health = @()
$advisoryData = @()
foreach ($page in $index) {
    $response = Invoke-WebRequest $page.'@id' -Headers @{ "Cache-Control" = "no-cache" }
    $data = $response.Content | ConvertFrom-Json -AsHashtable
    if ($data -isnot [Collections.IDictionary]) { throw "Invalid advisory page." }
    $count += $data.Count
    $advisoryData += $data
    $health += @{ url = $page.'@id'; updated = $page.'@updated'; packages = $data.Count
        httpDate = $response.Headers.Date; etag = $response.Headers.ETag; lastModified = $response.Headers.'Last-Modified' }
}
if ($count -eq 0) { throw "NuGet advisory data is empty." }
@{ fetchedAt = [DateTimeOffset]::UtcNow.ToString("o"); serviceIndex = $ServiceIndex; advisoryPackages = $count; pages = $health } |
    ConvertTo-Json -Depth 10 | Set-Content "$OutputDirectory\nuget-feed-health.json"

dotnet restore MdViewer.slnx --locked-mode --force 2>&1 | Tee-Object "$OutputDirectory\restore.log"
if ($LASTEXITCODE -ne 0) { throw "Locked restore/audit failed; see restore.log." }
$output = & dotnet list MdViewer.slnx package --vulnerable --include-transitive --no-restore --format json --output-version 1 2> "$OutputDirectory\nuget-errors.log"
$code = $LASTEXITCODE
$output | Set-Content "$OutputDirectory\nuget-vulnerabilities.json"
if ($code -ne 0 -or (Get-Item "$OutputDirectory\nuget-errors.log").Length -ne 0) { throw "NuGet advisory query failed." }
$report = ($output -join "`n") | ConvertFrom-Json
if (@($report.projects).Count -lt 4 -or $report.problems -or @($report.logs | Where-Object { $_.level -eq "error" }).Count -ne 0) {
    throw "NuGet returned an incomplete audit."
}
foreach ($project in $report.projects) {
    foreach ($framework in $project.frameworks) {
        foreach ($package in @($framework.topLevelPackages) + @($framework.transitivePackages)) {
            if ($package -and @($package.vulnerabilities | Where-Object { $_.severity -in @("High", "Critical") }).Count -gt 0) {
                throw "High/critical vulnerable NuGet package: $($package.id)."
            }
        }
    }
}
dotnet list MdViewer.slnx package --outdated --include-transitive --no-restore --format json > "$OutputDirectory\available-updates.json"
if ($LASTEXITCODE -ne 0) { throw "Package update discovery failed." }

$wixProject = [xml](Get-Content installer\MdViewer.Installer\MdViewer.Installer.wixproj -Raw)
if ($wixProject.Project.Sdk -notmatch '^WixToolset\.Sdk/(\d+\.\d+\.\d+)$') { throw "Explicit WiX SDK version required." }
$wixVersion = $Matches[1]
$packages = @($service.resources | Where-Object { $_.'@type' -eq "PackageBaseAddress/3.0.0" })
if ($packages.Count -ne 1) { throw "NuGet package version discovery is missing." }
$versions = Invoke-RestMethod "$($packages[0].'@id'.TrimEnd('/'))/wixtoolset.sdk/index.json"
if (!$versions.versions -or $wixVersion -notin $versions.versions) { throw "Configured feed cannot resolve pinned WiX." }
$versions | ConvertTo-Json -Depth 10 | Set-Content "$OutputDirectory\wix-available-versions.json"
$newestWix = $versions.versions | Where-Object { $_ -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_ } -Descending | Select-Object -First 1
Write-Host "WiX pinned $wixVersion; newest stable on configured feed: $newestWix. Major/license changes require review."
dotnet restore installer\MdViewer.Installer\MdViewer.Installer.wixproj --locked-mode > "$OutputDirectory\wix-restore.log"
if ($LASTEXITCODE -ne 0) { throw "WiX restore failed." }
$cache = dotnet nuget locals global-packages --list
if ($LASTEXITCODE -ne 0) { throw "Cannot find build tool cache." }
$wix = Join-Path (($cache -split ': ', 2)[1].Trim()) "wixtoolset.sdk\$wixVersion"
$deps = @(Get-ChildItem "$wix\tools" -Filter "*.deps.json" -Recurse)
if ($deps.Count -eq 0) { throw "WiX tool dependency manifests missing." }
$bin = dotnet msbuild src\MdViewer.Core\MdViewer.Core.csproj -getProperty:MSBuildBinPath -nologo
if ($LASTEXITCODE -ne 0) { throw "Cannot locate SDK NuGet version parser." }
Add-Type -Path (Join-Path $bin "NuGet.Versioning.dll")
$components = @()
$toolFindings = @()
foreach ($file in $deps) {
    $manifest = Get-Content $file.FullName -Raw | ConvertFrom-Json -AsHashtable
    foreach ($target in $manifest.targets.Values) {
        foreach ($entry in $target.GetEnumerator()) {
            # Framework declarations without physical assets are not bundled
            # packages. Audit only tool assemblies actually shipped by WiX.
            $physical = @()
            foreach ($kind in @("runtime", "native", "runtimeTargets")) {
                if ($entry.Value[$kind]) {
                    $physical += @($entry.Value[$kind].Keys | Where-Object {
                        Test-Path (Join-Path $file.Directory.FullName $_) -PathType Leaf
                    })
                }
            }
            if ($physical.Count -eq 0) { continue }
            $id, $version = $entry.Key -split '/', 2
            $components += @{ name = $id; version = $version; manifest = $file.FullName; assets = $physical }
            foreach ($page in $advisoryData) {
                foreach ($advisory in @($page[$id.ToLowerInvariant()])) {
                    if ($advisory -and [NuGet.Versioning.VersionRange]::Parse($advisory.versions).Satisfies([NuGet.Versioning.NuGetVersion]::Parse($version))) {
                        $toolFindings += @{ name = $id; version = $version; severity = $advisory.severity; url = $advisory.url }
                    }
                }
            }
        }
    }
}
if ($components.Count -eq 0) { throw "No physical WiX tool components audited." }
$components | ConvertTo-Json -Depth 20 | Set-Content "$OutputDirectory\wix-tool-components.json"
ConvertTo-Json -InputObject @($toolFindings) -Depth 10 | Set-Content "$OutputDirectory\wix-tool-findings.json"
if (@($toolFindings | Where-Object { $_.severity -ge 2 }).Count) { throw "High/critical advisory in physical WiX tool assets; see wix-tool-findings.json." }
Write-Host "PASS: direct/transitive NuGet audit and fresh advisory service."
