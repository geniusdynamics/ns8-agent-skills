# Module update assessment - <module> <version>

## Module

| | |
| :--- | :--- |
| Repository | `<org>/<module>` |
| Release under assessment | `<tag>` (`stable` / `testing`) |
| Module image | `ghcr.io/<org>/<app>:<tag>` |
| min-core | `<version>` |
| Data kept | `<volumes>`, `<database>`, `<uploads>` |

## Images

| Image | Current | Latest patch | Latest minor | Latest major | Verdict | Why |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `docker.io/...` | `x.y.z` | | | | keep / patch / minor / major / hold | |

Verdicts: **keep** (no change worth it), **patch** / **minor** (same major),
**major** (needs a migration plan), **hold** (unknown or unsafe).

## Compatibility

- **NS8 core (`min-core`)**: does the new version need more than the declared core?
- **Consumers / providers** (`org.nethserver.authorizations`): who talks to this module, and does the change break them?
- **Internal set**: are app, database, dashboard and sidecars still consistent?
- **Upstream upgrade path**: in-place, dump/restore, intermediate majors?
- **Architectures**: does the tag exist for every supported one?

## CVEs

- **Source**: ns8-cveScan feed / module SBOM / local scan - `generated_at` `<date>`
- **KEV**: `<CVE list or none>`
- **Fixable per image**: `<image>: N critical, M high`

| CVE | Severity | KEV | Image / package | Fixed in |
| :--- | :--- | :--- | :--- | :--- |

## Verdict

**Overall**: safe to update / update and test / major migration / hold.

Reasons:

- ...

Not verified:

- ...

## Next actions

- [ ] ...
