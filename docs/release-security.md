# Release security operations

## Design and automatic maintenance

GitHub Actions is the only scheduler. No workstation task or self-hosted runner
is required. Workflows use read-only repository tokens by default, full commit
action pins, bounded jobs, locked restores, and no credentials in PR builds.

| Workflow | Trigger | Contract |
| --- | --- | --- |
| Security and candidates | PR, main push, manual | Source audit/tests, C# CodeQL, native x64 and ARM64 unsigned MSI candidates |
| Daily component monitoring | Daily 09:23 UTC, manual | Current source and latest stable published MSI audits; one bot-owned maintenance issue on default-branch/manual failures |
| Verified release | Manual on reviewed main only | Existing new product version, successful main security run, protected `release-signing` approval, explicit signing mode, rescanned payloads, attestation, new immutable release |
| Dependabot | Weekly | NuGet and Actions update PRs; lockfile changes reviewed with normal checks |

Required PR check names: `Source audit and tests`, `CodeQL C#`, `Candidate x64`,
and `Candidate arm64`. The daily published checks intentionally fail for an
unsupported or vulnerable shipped release and are not merge requirements for
repairing source. Repository rules/security settings are managed separately by
the owner; this change does not weaken or modify them.

`global.json` selects .NET 10 or a compatible later stable SDK. Installing an SDK
does not determine the bundled servicing version. `Build-Installer.ps1` resolves
the current .NET 10 runtime from Microsoft's official release metadata and passes
`RuntimeFrameworkVersion` explicitly. Both the NETCore and WindowsDesktop packs,
their physical library versions, MSI ProductVersion/template, native PE machine
types, and every extracted file hash are checked. WiX remains 5.0.2; a new major
or license change needs explicit review.

## Evidence and advisory coverage

The source gate probes the **configured HTTPS NuGet feed**, fetches its complete
advisory pages, retains HTTP/ETag/update metadata, rejects all-empty data, and
checks locked direct/transitive NuGet dependencies. Empty incremental pages are
valid. It also checks package-update availability and physical WiX tool
dependencies from `.deps.json`; metadata-only framework declarations are not
mistaken for shipped tool libraries. Restore/feed/query errors fail closed.

Syft 1.57.2 builds real Syft and SPDX component SBOMs from extracted installed
files, including Markdig, WebView2 SDK/loader and runtime packs. A separate complete
file inventory records SHA-256, size and native/managed file/product versions.
Checksum-pinned Grype 0.122.1 scans the SBOM, including inferred CPE matches,
and blocks high/critical severity, retaining lower-severity findings without
an ignore/unfixed-only bypass. NuGet uses the same blocking threshold.
Database update failures and databases older than Grype's documented 120-hour
default fail. These tools
have finite advisory/catalog coverage: zero findings is not a proof of safety.
Unknown native components still require vendor review; Evergreen WebView2 on an
end-user machine is outside the MSI and cannot be certified by the SDK scan.

The published audit downloads the latest stable release and verifies both
GitHub's asset SHA-256 digest and its published checksum manifest. It retains the
release JSON, SBOM, findings, runtime/support metadata and extraction log as
downloadable JSON/JSONL/log/checksum evidence. Installers and extracted executable
payloads remain temporary runner inputs, not public monitoring artifacts that
could redistribute withdrawn releases. Never replace this check with a source-only scan or
an allowlist for .NET 8. Actions artifacts retain candidates/evidence for 30 days;
download important incident evidence before expiration. Full candidate payloads
are uploaded only after the native, CVE and runtime gates succeed; failed jobs
retain binary-free JSON/JSONL/log/checksum/test-result diagnostics.
Candidate checksums cover
retained files. Release checksums cover every published asset except the checksum
file itself, including the provenance bundle.

## Review and release

1. Review dependency/security PRs, runtime metadata and scan findings. Re-run
   failed advisory fetches after the upstream outage; do not turn outages into
   clean results or suppress new findings without an owner-reviewed decision.
2. Before release, commit a new `major.minor.patch` version in
   `Directory.Build.props` through review on main and await its full successful
   security/candidate run. The version must advance all stable release history,
   including withdrawn drafts; no published latest release is a legitimate state.
   Only the current source-verified draft is excluded during publication rechecks.
3. Default mode is **UNSIGNED**, explicitly labeled in the release title, notes
   and per-architecture release records. All build, CVE/support, checksum and
   provenance gates still apply. Merely configuring secrets does not enable
   signing. To request signing, configure **real** material in `release-signing`:
   secrets `RELEASE_SIGNING_PFX_BASE64`, `RELEASE_SIGNING_PFX_PASSWORD`, and
   variable `RELEASE_SIGNER_THUMBPRINT`. A hardware/service signer requires an
   owner-reviewed integration instead of exporting a non-exportable key.
   Missing/invalid credentials block an explicitly signed request; never create
   a test certificate or silently downgrade that request.
4. Dispatch Verified release against main with its reviewed version and explicit
   `sign` boolean (default false). When requested, it signs
   owned app assemblies and EXE **before** MSI packaging, then signs the MSI.
   SignTool and Authenticode must validate a trusted, SHA-256, RFC3161-timestamped
   signature from the configured signer. Build/tests/native smoke run before
   key import; the existing verified publish tree is signed and repackaged
   without rebuilding app code or restoring packages. All imported certificates
   and private keys are removed in `finally`, including on a signer mismatch.
   Only after removal do native smoke and CVE/support checks run again on the
   signed extracted payload.
5. Publication accepts exactly two MSIs and per-architecture SBOM, inventory,
   runtime and verification JSONs from the current workflow; no arbitrary
   candidate files. GitHub provenance binds these subjects to the source/workflow.
   Each release record binds source, version and the explicit signed/unsigned mode.
   The workflow creates a draft for a new version, uploads without replacement, reads back
   the complete remote asset whitelist and every digest/size, rechecks main/source
   identity, then publishes and confirms immutability. If a mutation's result is
   uncertain, inspect GitHub before retrying; retain the draft/evidence.
   Locate the unique newly created draft through paginated release history and
   bind read-back/rechecks to its numeric release ID. A draft can have no public
   tag yet, so the REST tag endpoint is not a valid draft-custody lookup.
   Failed run 49674516473 left draft 484041724 (1.0.3) unchanged; the fresh
   replacement version is 1.0.4, not a retry or overwrite of that draft.

## Qualification limits

Public runners are `windows-2025` (x64) and `windows-11-arm` (ARM64). Runner labels
are not evidence by themselves: retain actual runner logs, OS architecture,
SDK/tool versions and native PE checks. Syft is native on both; Grype's Windows
binary is amd64 and runs under Windows x64 emulation on ARM64. MSI administrative
extraction is not an install/upgrade/uninstall test.

Run the multi-window test in native PowerShell 7, not a redirected legacy
Windows PowerShell process. The test launches the extracted app and checks document
titles, duplicate windows, forwarding, independent close and process exit with
WebView2. Hosted desktop/session restrictions or a missing Evergreen runtime
must remain explicit failing gates, not silently skipped tests. Passing hosted
smoke is not full accessibility, visual/DPI/GPU, SmartScreen, shell association,
per-user upgrade/uninstall, or physical x64/ARM64 device qualification. Complete
those interactive checks before authorizing a public release.
