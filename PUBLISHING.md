# Publishing TreeDirStats

## Preferred: Windows and Linux gates in GitHub Actions

The `PowerShell checks` workflow tests every push and pull request with read-only repository permissions. It runs the core suite twice in fresh PowerShell processes, export/rendering checks, byte-preserving installation/restore checks, and installer concurrency/rollback checks on **Windows and Ubuntu**. Each platform also builds and verifies the complete ZIP contents.

To publish the checked-out manifest version:

1. Commit reviewed source to `main` and open **Actions → PowerShell checks → Run workflow**.
2. Select `main`, enable **Publish the manifest version after all tests pass**, and run the workflow.
3. Both operating-system jobs must pass. The release job then creates or resumes the version's draft release, uploads the assets, downloads each asset to verify SHA-256, and publishes the final release.

Only that explicitly requested release job has `contents: write`. Pull requests and ordinary pushes cannot publish releases. The workflow uses GitHub's short-lived repository token; no personal access token or repository secret is required. Checkout is pinned to an exact official action commit, and credentials are not persisted in Git configuration.

The tag must point to the tested workflow commit. An existing tag pointing elsewhere, mismatching asset, unexpected asset, or conflicting public release stops publication. Nothing is force-pushed, silently overwritten, or deleted. A failed upload leaves a draft that can be resumed by rerunning the workflow for **the same commit**.

## Build locally

Requires PowerShell 7.4 or later. Run from the repository root:

```powershell
# Small isolated fixtures only; never scans your home or project directories.
pwsh -NoProfile -File ./scripts/Test-Release.ps1

# Build two ZIPs and a checksum file; does not publish or modify a profile.
pwsh -NoProfile -File ./scripts/Build-Release.ps1
```

The explicit public-source inventory is maintained in `scripts/Get-ReleaseFiles.ps1`. Both archives include the module, installer, restore script, documentation, and all tests referenced by the documentation. Arbitrary working-directory files, user settings, installation backups, logs, and Git credentials are excluded.

Artifacts in `dist/`:

| Artifact | Layout |
|---|---|
| `Show-DirTreeStats-3.1.0.zip` | Installer and module directly at the ZIP root |
| `treedirstats-v3.1.0-source.zip` | Same complete public package inside `treedirstats/` |
| `SHA256SUMS.txt` | SHA-256 digests of both ZIPs |

Each ZIP also contains its own file-level `SHA256SUMS.txt` and `RELEASE-METADATA.json`. The latter records the product version, repository, and source commit when supplied by the release workflow. Entry order and timestamps are stable; no build timestamp is injected. Release builds verify every archived file before delivering the ZIP.

## Optional authenticated local publisher

For maintainers with Git and GitHub CLI already authenticated as `lowestprime`:

```powershell
./Publish-Treedirstats.ps1 -WhatIf
./Publish-Treedirstats.ps1
```

The local publisher runs every local release gate, stages only reviewed public files, commits changes, creates the public repository if it is confirmed absent, and pushes without force. It uses the existing authenticated account and a repository-local public noreply identity only if no Git identity is already configured. Matching partial publications can be resumed; unrelated repositories, staged files, tags, and assets are not repurposed.

There is no skip-tests option. Local validation covers the operating system where it runs; use the Actions workflow when releasing with both Windows and Linux validation.

## Authoritative references

- [GitHub CLI: create a repository](https://cli.github.com/manual/gh_repo_create)
- [GitHub CLI: create a release](https://cli.github.com/manual/gh_release_create)
- [GitHub CLI: upload release assets](https://cli.github.com/manual/gh_release_upload)
- [GitHub Actions token permissions](https://docs.github.com/en/actions/security-for-github-actions/security-guides/automatic-token-authentication)
