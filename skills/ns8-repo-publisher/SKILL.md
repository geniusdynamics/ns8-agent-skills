---
name: ns8-repo-publisher
description: Automates container builds, QEMU VM end-to-end Robot Framework testing and monitoring, Weblate i18n, and publishing NS8 modules to geniusdynamics/ns8-genforge, NethServer/ns8-nethforge or any custom/self-hosted NS8 Software Center repository. Use when preparing a release, wiring CI, debugging a QEMU run, or adding a module to the GenForge index.
---

# NS8 multi-target repository publisher

## 1. Publishing targets

NS8 Software Center repositories share the `ns8-repomd` index structure
(`repodata.json` plus each module's `metadata.json`, `logo.png`,
`screenshots/`).

| Target | Repository | Mechanism | Image registry |
| :--- | :--- | :--- | :--- |
| GeniusDynamics GenForge | `geniusdynamics/ns8-genforge`, served at `https://forge.genius.ke/ns8/updates/` | pull request or direct push with a scoped token | `ghcr.io/geniusdynamics/<app>` |
| Official NethForge | `NethServer/ns8-nethforge` | fork + pull request, reviewed upstream | `ghcr.io/nethserver/<app>` or your org |
| Custom / private | any `ns8-repomd` compatible host (GitHub Pages, S3/MinIO, nginx) | direct commit or PR + index rebuild | your registry |

A user adds a repository with:

```bash
api-cli run cluster/add-repository --data '{"name":"genforge","url":"https://forge.genius.ke/ns8/updates/","status":true}'
```

(`testing: true` enables the pre-release channel; the action schema is
`cluster/add-repository`.)

## 2. Metadata: where it lives

- In the module repository: `ui/public/metadata.json` (plus `logo.png`,
  `screenshots/` next to it).
- In the forge repository: `<module-name>/metadata.json`, `logo.png`,
  `screenshots/` (that is the GenForge layout).
- Fields: `name`, `description` (object with `en`), `categories`, `authors`,
  `docs` (`documentation_url`, `code_url`), `source`, `logo`, `screenshots`.
- Validate it with the gate before publishing.

## 3. Release checklist

1. `node scripts/ns8-gate.mjs --root . --strict` passes.
2. Images are pinned and built for the release tag
   (`ghcr.io/geniusdynamics/<app>:<semver>`). Never publish `:latest`.
   When upstream publishes only `:latest`, pin the **digest**
   (`image@sha256:...`) in `org.nethserver.images`: a module update is then the
   only thing that changes the app, and Renovate opens the PR for a new digest
   (`ns8-copilot` does this).
3. The QEMU end-to-end suite passed on the release commit (below).
4. Tag `vX.Y.Z`; pre-releases use `X.Y.Z-dev.N` / `-rc.N` and land in testing.
5. Sync metadata and assets to the forge and let `ns8-repomd` regenerate the
   index (GenForge: `repomd.yml` at `25 0,6,12,18 * * *`; the pipeline also
   runs hourly at `:47` and on every push to `main`).
6. Read the GenForge `README.md` for `pins.yml` (staged upgrades, hiding a
   broken tag, `min_from` floors) and the quality-score table before releasing.
7. Announce the repository URL in the module README.

## 4. SBOM and vulnerability scanning

The NS8 build system
(<https://nethserver.github.io/ns8-core/build_system/>) generates a
CycloneDX SBOM and a Trivy scan for stable/latest releases through the shared
action `NethServer/ns8-github-actions/.github/workflows/scan-with-trivy.yml@v1`.

Recommended: add it to the `Publish images` workflow, after the module job.

```yaml
name: "Publish images"

on:
  push:
  workflow_dispatch:

permissions:
  packages: write
  actions: read
  contents: write
  security-events: write

jobs:
  publish-images:
    if: github.run_number > 1
    uses: NethServer/ns8-github-actions/.github/workflows/publish-branch.yml@v1
  module:
    needs: publish-images
    uses: NethServer/ns8-github-actions/.github/workflows/module-info.yml@v1
  trivy:
    needs: module
    if: ${{ needs.module.outputs.release == 'stable' || needs.module.outputs.release == 'latest' || github.event_name == 'workflow_dispatch' }}
    uses: NethServer/ns8-github-actions/.github/workflows/scan-with-trivy.yml@v1
    with:
      images: ${{ needs.module.outputs.images }}
```

Inputs: `images`, `scan_module_ui` (true), `scan_module_imageroot` (true),
`generate_sbom` (true), `update_dependencies_graph` (true),
`vulnerability_scan` (true), `severity`. Outputs:

- SARIF results in the repository's Security tab;
- `module.cdx.json` (CycloneDX) as an artifact, attached to the release
  when a tag triggers the run;
- the GitHub Dependency Graph updated.

The alternative is a dedicated `analyze-module.yml` triggered on
`workflow_run` (asset `assets/sbom-trivy.yml`); its downside is that it shows
in the run list even when it is skipped. Run it only after the images are
published (the scan reads them), and never on a `:latest`-only tag.

## 5. QEMU end-to-end testing and monitoring

The NS8 CI runs the module inside a QEMU VM on two distros (rocky9,
debian13) with Robot Framework (`tests/*.robot`). Conventions that saved real
runs:

- **Dispatch for new modules**: `workflow_run` executes the workflow file from
  the **default branch**, so a brand-new module tests `main`'s stale file.
  Dispatch on the branch instead:
  `gh workflow run "Test module on QEMU" --ref <branch>`.
- **Watch a run**: `gh run watch <id> --exit-status --interval 30`. A GitHub
  API hiccup (`502`) can interrupt the watch - re-read the run with
  `gh run view <id> --json status,conclusion` instead of assuming failure.
- **Bounded waits in Robot**: `Wait Until Keyword Succeeds 2 min 5 sec ...`,
  never an unbounded HTTP wait.
- **Diagnostics on failure**: the Robot teardown dumps `systemctl --user`,
  `journalctl`, `podman ps -a` and `podman logs`; download the artifact with
  `gh api repos/<org>/<repo>/actions/artifacts/<id>/zip`.
- **Read the journal, not just the exit code**: CI failures we hit were a
  missing `sys` import, a `%{http_code}` Robot variable, and an env file that
  systemd read but the container never received.
- Everything in `tests/` must be portable: no interactive prompts, no fixed
  ports that the module also uses.
- Model the suite on the strongest ones in the corpus: `ns8-kumomta`
  (helper keywords, negative and security tests, fakes, a cluster suite),
  `ns8-netbox` / `ns8-tacticalrmm` (HTTP status semantics, UI screenshots),
  `ns8-copilot` (no secret in `get-configuration`, 0600 checks). The full
  catalog is in `references/robot-patterns.md`.

Assets in this skill: `assets/test-module.robot` (full lifecycle incl.
backup -> destroy -> restore), `assets/test-module.sh` (runner),
`assets/publish-module.yml` (parameterized GitHub Actions workflow).

## 6. Weblate i18n

GenForge modules are localized on `hosted.weblate.org`. Keep
`ui/public/i18n/<lang>/translation.json` flat, with stable English keys; do
not rename keys casually - Weblate loses the translation memory. Every new
key ships with an English value.

## Checklist

- [ ] Gate strict passes.
- [ ] Semver tag, pinned images, multi-arch if needed.
- [ ] QEMU suite green on both distros; artifacts on failure.
- [ ] Metadata + logo + screenshots synced to the forge.
- [ ] `pins.yml` checked for the module.
- [ ] README documents repository registration.
