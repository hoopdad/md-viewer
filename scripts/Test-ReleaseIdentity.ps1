[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Version,
    [switch] $DraftAlreadyCreated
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
    $draft = gh api "repos/hoopdad/md-viewer/releases/tags/v$Version" | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or !$draft.draft -or $draft.target_commitish -cne $env:GITHUB_SHA -or
        @($exact | Where-Object { $_.object.sha -cne $env:GITHUB_SHA }).Count) { throw "Draft/tag source identity changed." }
}
$latest = gh api repos/hoopdad/md-viewer/releases/latest | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or [version]$Version -le [version]$latest.tag_name.TrimStart('v')) { throw "Release must advance the latest stable version." }
$runs = gh api "repos/hoopdad/md-viewer/actions/workflows/security.yml/runs?head_sha=$env:GITHUB_SHA&event=push" | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or @($runs.workflow_runs | Where-Object { $_.conclusion -eq 'success' }).Count -eq 0) { throw "Successful main security/candidate run required." }
