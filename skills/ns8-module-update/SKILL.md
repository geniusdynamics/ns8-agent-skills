---
name: ns8-module-update
description: Assesses an NS8 module before updating it, then carries the update through the dev branch and a pull request. Use when bumping an image tag, reviewing a Renovate PR, deciding whether a MariaDB, PostgreSQL, MongoDB or OpenSearch major upgrade is safe, planning a data migration, triaging CVEs from GenForge or the ns8-cveScan feed, or asking "can I update X to Y" or "is this CVE relevant". Handles modules with and without an SBOM, and never merges to main or releases without the user's explicit go-ahead.
---

# NS8 module update assessment

The goal of an update is not the newest tag. It is the newest tag the module
can actually run with, without losing data or breaking the modules that depend
on it. This skill assesses first, updates second, and treats `main` as the
user's to touch.

## 0. Rules that do not bend

- **Never push to `main`.** Work on `dev`, or on a feature branch merged into
  `dev`. If the repository has no `dev` branch, use a branch and open a pull
  request to `main`; still no direct push.
- **Merging to `main` and releasing are the user's decisions.** Prepare the
  PR, watch CI, report the result, and merge only when the user says so. When
  in doubt, stop and ask.
- **Never publish a production release.** A testing pre-release
  (`X.Y.Z-testing.N` / `-rc.N`) only when the user asks for it.
- **Back up before touching data.** A backup that was never restored is not a
  backup.
- **Cite evidence.** Every "latest is X" claim comes from a tag list, a release
  note or an image label, never from memory.

## 1. Inventory: what is actually in the module

```bash
podman pull ghcr.io/<org>/<app>:<tag>
podman image inspect ghcr.io/<org>/<app>:<tag> --format '{{json .Labels}}' | jq .
```

Read these labels:

| Label | Use |
| :--- | :--- |
| `org.nethserver.images` | The full container inventory, space separated. Everything else starts here. |
| `org.nethserver.min-core` | The NS8 core the module declares. |
| `org.nethserver.volumes` | Persistent data that must survive. |
| `org.nethserver.authorizations` | Services consumed or provided (`opensearch@any:consumer`, `cluster:accountconsumer`, `idp@any:clientadm`, ...). |
| `org.nethserver.rootfull`, `tcp-ports-demand`, `udp-ports-demand` | Runtime shape. |

Then read:

- `build-images.sh` for build-time pins that are not labels (PHP base, app
  zip, nginx, toolchain images),
- `README.md` for the pod layout and configuration,
- `imageroot/actions/` for `update-module` migrations and `state-include.conf`
  for what the backup covers.

Write every image down as `registry/repository:tag` (or `...@sha256:...`) and
keep its digest: a tag can move, a digest cannot.

## 2. The module's own release delta

The images are one axis; the module itself also changed between the version
already published and the one being installed. Read that delta before choosing
anything.

```bash
gh release list -R <org>/<module> --limit 20
gh release view <new> -R <org>/<module> --json body,assets
gh api repos/<org>/<module>/compare/<old>...<new> \
  | jq '{ahead_by, commits: [.commits[].commit.message]}'
# or from a clone:
git log --oneline <old>..<new>
git diff --stat <old>..<new> -- imageroot ui build-images.sh README.md
```

Look for, and write down:

- **Configuration** - new, renamed, removed or retyped fields in
  `imageroot/actions/configure-module/validate-input.json`, and changed
  defaults: `git diff <old>..<new> -- imageroot/actions/configure-module/`.
- **Environment** - new `Environment=` lines or env files in
  `imageroot/systemd/user/*.service` and `imageroot/environment`. Each new
  variable is a new choice for the operator.
- **Actions** - new, renamed or removed actions, and changed outputs of
  `get-configuration`.
- **Dependencies** - new images in `build-images.sh`, new services in
  `org.nethserver.authorizations`, new ports or volumes.
- **Data** - new `update-module` steps, a changed `state-include.conf`, new
  database migrations, a changed backup format.
- **UI** - new pages or settings that expose the new options.
- **Core** - a raised `org.nethserver.min-core`.

Then turn the delta into a plan:

- **Document it** in the report as Added / Changed / Deprecated / Removed /
  Migration required, each with the release or commit that introduced it.
- **Work out the path.** Read `imageroot/actions/update-module/`: NS8 runs it
  from the installed version to the new one. If the migrations are chained per
  version, verify they run in order when versions are skipped; if the action
  only accepts specific versions, install an intermediate release first, or
  restore a backup into the target.
- **Offer new settings as choices, never silently.** Table each one: name,
  default, what it changes, adopt or keep, and where the UI exposes it. The
  same goes for new env files: show the file, its variables and their defaults,
  and let the user decide.
- **Sync the forge listing** if the module metadata changed (description,
  categories, docs) - see `ns8-repo-publisher`.

## 3. Research each image

```bash
skopeo list-tags docker://<repo> | jq -r '.Tags[]'
# when skopeo is not installed:
podman run --rm quay.io/skopeo/stable list-tags docker://<repo>
```

- Drop floating tags (`latest`, `main`, `edge`) and date-only tags unless the
  project only uses those.
- Sort the remaining versions and classify each image: current, latest patch,
  latest minor, latest major.
- Read the release notes for every step between current and candidate:
  `gh api repos/<owner>/<repo>/releases --paginate | jq -r '.[] | .tag_name + " " + (.body // "")'`.
  Look for breaking changes, renamed settings, removed environment variables,
  new requirements (PHP, glibc, libicu, database client) and architecture
  changes.
- Confirm the tag exists for the architectures the module supports:
  `skopeo inspect --raw docker://<repo>:<tag> | jq .manifests`
- Note whether upstream is maintained: a newer tag of a dead project is not
  automatically an improvement.

## 4. Compatibility: the module, the core, the neighbours

Build the dependency picture from `org.nethserver.authorizations`, the images
in `org.nethserver.images`, the module README/actions (events it emits,
credentials it accepts) and `min-core`.

Answer these before choosing a version:

1. **Does the app still fit the core?** A newer app may need a newer kernel,
   container runtime or system library than `min-core` guarantees.
2. **Does it fit its neighbours?** If the module consumes a service, is the
   provider's version compatible? If it provides one, list the consumers
   first and check their clients.
3. **Is the internal set consistent?** App, database, dashboard and sidecars
   often share a version (OpenSearch with Dashboards, Graylog with Data Node).
   Move them together or not at all.
4. **Is there an upstream upgrade path?** In-place, dump/restore, or stepping
   through intermediate majors.

| Delta | Default | Move only if |
| :--- | :--- | :--- |
| patch | update and test | release notes mention a regression |
| minor, same major | update and test | config or data format changed |
| major | hold and plan | upstream path is documented and a restore test passed |
| two or more majors | never in one step | you walk every intermediate major |

For databases, read `references/database-upgrades.md` before deciding.

## 5. CVE context

Two sources answer different questions:

- **GenForge** (`upstream_check` in `catalog.json`, rows in `pipeline.json`)
  says whether a module's images are behind their upstream.
- **ns8-cveScan** (`https://bls-isp.github.io/ns8-cveScan/`) scans the images
  themselves and reports CVEs, fixable counts and CISA KEV.

```bash
curl -s https://bls-isp.github.io/ns8-cveScan/cve-report.json -o cve-report.json
jq '.apps[] | select(.module_id == "graylog" and .developer == "geniusdynamics")
    | {stable, testing, scanned_version, counts, max_severity, kev_cve_ids}' cve-report.json
jq '.images["docker.io/graylog/graylog:6.1.16"] | {os, counts, packages}' cve-report.json
jq '.cves["CVE-2024-0000"]' cve-report.json
```

Read `references/cve-and-sbom.md` for the feed schema, the SBOM-present and
SBOM-absent paths, and how not to over-read a scanner result.

## 6. The verdict

Report per image and for the module as a whole, with
`assets/assessment-report.md`. A verdict is one of:

- **safe to update** - same major, no breaking note, no new CVEs.
- **update, test first** - same major with a config or data change.
- **major migration** - a documented path, a dump and a restore test are
  needed.
- **hold** - unknown compatibility, unmaintained upstream, or a consumer that
  would break.

List what you did not verify. An honest "unknown" is worth more than a guess.

## 7. Apply the update (only after the verdict)

The build, QEMU and publish mechanics live in the `ns8-repo-publisher` skill;
this is the update-specific path.

```bash
git switch dev && git pull --ff-only
git switch -c update/<image>-<version>
# edit build-images.sh (or the Renovate pin), metadata, docs
```

- Run the module gate: `node scripts/ns8-gate.mjs --root . --strict` (from a
  checkout of this skills repository).
- Build the images, then dispatch the QEMU suite on the branch:
  `gh workflow run "Test module on QEMU" --ref <branch>` - a `workflow_run`
  executes the workflow file of the default branch, so dispatching on the
  branch is what actually tests the change.
- Open the PR to `dev`, wait for checks, merge into `dev`.
- Open the PR `dev` → `main`, watch CI (`gh pr checks <n> --watch`), and
  **stop**: report the result and merge only when the user allows it.
- Release: never on your own. A testing pre-release only when asked; a
  production release is the user's alone.

## 8. Quick reference

```bash
# tags and digest of one image
skopeo list-tags docker://<repo> | jq -r '.Tags[]' | sort -V | tail -20
skopeo inspect docker://<repo>:<tag> | jq '{Digest, Labels, Created}'

# module labels, without pulling the whole image
skopeo inspect docker://ghcr.io/<org>/<app>:<tag> | jq .Labels

# what is behind a tag
docker manifest inspect <repo>:<tag> >/dev/null && echo multi-arch OK

# short names that podman refuses without a TTY
python3 assets/check-image-refs.py <module-repo>
```

The dangerous update is the one nobody assessed, not the one that failed a
test.

## 9. Field notes from real update sweeps

- **Never rebuild a reference from a catalog name.** Replace only the tag of
  the existing reference: `old_ref.rsplit(":", 1)[0] + ":" + new_tag`. A catalog
  `repository` can be short (`library/postgres`), and podman refuses short
  names without a TTY:

      short-name resolution enforced but cannot prompt without a TTY

  then `add-module` fails with exit 125/2. Keep `docker.io/`, `ghcr.io/`,
  `quay.io/` exactly as the module had them. `assets/check-image-refs.py
  <module-repo>` flags leftovers.
- **A failing install is not always the app.** Before blaming a version, read
  the VM journal in the test artifact (`diag/vm-journal.log`) for pull errors,
  missing images and service exits.
- **A passing QEMU belongs to a commit, not a branch.** Any new push
  invalidates it. When promoting, match the run to the latest commit by
  creation time, never just by branch name.
- **Match runs by name, not branch.** `workflow_run` runs on the default
  branch, so `gh run list --branch <feature>` finds nothing: the tested branch
  is only in the run name (`Test <branch> on QEMU`).
- **Split before guessing.** Full set fails → dependency-only → app-only →
  one image at a time. If dependency-only also fails, the app was not the only
  problem. If the app was the only change there is nothing to salvage: hold it.
- **Retry only what can be flaky.** A timeout or a slow pod start deserves one
  re-run; a deterministic error (install exit code, missing binary, short
  name) does not.
- **A cached image can hide a bad reference.** If the image was already local,
  QEMU may pass without pulling it. Check the references in the built image
  labels, not only the test result.
- **Pre-existing gate errors are not yours.** A gate can be red before the
  update (a secret in Redis, a `:latest`). Fix it in its own commit with the
  same care, or hold the module; never bury it silently in an image bump.
- **Same tag does not mean no change.** `postgres:18.7` to `postgres:18.7` is a
  digest move: low priority, not a version bump.
- **Cap the wave.** Dozens of parallel QEMU runs make failures
  indistinguishable from flakiness. Push a wave, read it, push the next.
- **No `dev` branch.** Open the PR to `main` and never merge it yourself.
- **The forge version is the release tag.** Merging to `dev` changes nothing
  in the Software Center until the user releases.
