[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Version,
    [switch] $DraftAlreadyCreated,
    [long] $DraftReleaseId
)

$ErrorActionPreference = "Stop"
if ($env:GITHUB_REF -cne "refs/heads/main") { throw "Release requires main." }
if ($Version -notmatch '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$') { throw "Invalid version." }
[xml]$props = Get-Content Directory.Build.props
if ($props.Project.PropertyGroup.Version -cne $Version) { throw "Version must already be reviewed on main." }
$main = gh api repos/hoopdad/md-viewer/commits/main --jq .sha
if ($LASTEXITCODE -ne 0 -or $main -cne $env:GITHUB_SHA) { throw "Main moved; dispatch again." }
$refs = gh api "repos/hoopdad/md-viewer/git/matching-refs/tags/v$Version" | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw "Cannot check version tag." }
$exact = @($refs | Where-Object { $_.ref -ceq "refs/tags/v$Version" })
if (!$DraftAlreadyCreated -and $exact.Count) { throw "Version tag already exists." }
if ($DraftAlreadyCreated) {
    if ($DraftReleaseId -le 0) { throw "Verified draft release ID required." }
    $draft = gh api "repos/hoopdad/md-viewer/releases/$DraftReleaseId" | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or $draft.id -ne $DraftReleaseId -or !$draft.draft -or
        $draft.tag_name -cne "v$Version" -or $draft.target_commitish -cne $env:GITHUB_SHA -or
        @($exact | Where-Object { $_.object.sha -cne $env:GITHUB_SHA }).Count) { throw "Draft/tag source identity changed." }
}
$history = gh api --paginate --slurp "repos/hoopdad/md-viewer/releases?per_page=100" | ConvertFrom-Json -NoEnumerate
if ($LASTEXITCODE -ne 0 -or $null -eq $history -or $history -isnot [array]) { throw "Cannot query stable release history." }
foreach ($page in $history) {
    foreach ($release in $page) {
        if ($DraftAlreadyCreated -and $release.id -eq $draft.id) {
            if (!$release.draft -or $release.tag_name -cne "v$Version" -or $release.target_commitish -cne $env:GITHUB_SHA) {
                throw "Draft/tag source identity changed."
            }
            continue
        }
        if ($release.prerelease) { continue }
        if ($release.tag_name -notmatch '^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$') { throw "Invalid stable release history version." }
        if ([version]$Version -le [version]$release.tag_name.Substring(1)) { throw "Release must advance all stable version history, including withdrawn drafts." }
    }
}
$runs = gh api "repos/hoopdad/md-viewer/actions/workflows/security.yml/runs?head_sha=$env:GITHUB_SHA&event=push" | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or @($runs.workflow_runs | Where-Object { $_.conclusion -eq 'success' }).Count -eq 0) { throw "Successful main security/candidate run required." }
