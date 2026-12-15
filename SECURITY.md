# Security

Report vulnerabilities privately through
[GitHub private vulnerability reporting](https://github.com/hoopdad/md-viewer/security/advisories/new).
Do not post sensitive Markdown, local paths, or exploit details in public issues.

## Supported versions

The latest stable release is monitored daily, including its **actual MSI payload**,
not just the current source dependencies. Version 1.0.2 bundles .NET 8, which
reached end of support on November 10, 2026. It is not a supported-runtime release.
Releases 1.0.0 through 1.0.2 have been withdrawn from public downloads.
Publication of the prepared 1.0.4 replacement is pending owner authorization;
1.0.3 remains an unpublished draft after a fail-closed publication attempt.
Migrating source to .NET 10 does not patch existing installations.

New source targets .NET 10 LTS. Candidates are CI artifacts, not supported public
releases. Publication requires a reviewed main commit, successful main security
checks, owner approval, exact checksums and provenance. The default release mode
is explicitly **UNSIGNED**, with unknown-publisher/SmartScreen warnings in its
release notes and records. An explicit signing request additionally requires
genuine trusted, timestamped code signing and never silently falls back to
unsigned. Historical releases are not retroactively made safe by these controls.

## Boundaries

Preserve the read-only, deny-by-default, no-network Markdown renderer and WebView2
boundary described in [the threat model](docs/ARCHITECTURE.md).
The Microsoft.Web.WebView2 NuGet package supplies SDK/loader components; it does
**not** update the separately installed Evergreen browser runtime. Keep that
runtime and Windows serviced through Microsoft's supported update mechanisms.
The app must not load document-selected scripts, plugins, or remote resources.

See [release security operations](docs/release-security.md) for gates, evidence,
advisory outages, signing prerequisites, and remaining native qualification.
