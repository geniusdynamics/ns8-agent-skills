---
name: ns8-advanced-module
description: Orchestrates enterprise NethServer 8 (NS8) module development beyond kickstart basics - routing to specialized skills for SSO workarounds, OpenBao secrets, clustering/dependencies, dnshelper/multisite, mail providers, observability and ns8-genforge publishing. Use when building, extending, reviewing or publishing an NS8 module that does more than a single container behind Traefik.
---

# NS8 Advanced Module Architect

Entry point for advanced NethServer 8 module work. This skill audits the target
application, scans local NS8 reference modules (their `docs/` and `imageroot/`)
and loads only the domain sub-skills the module needs.

## 1. Prerequisites: the official skills

Always pair this suite with the official NethServer agent skills from
<https://github.com/NethServer/agents>:

- `nethserver-ns8-module` - core actions (`create-module`, `configure-module`,
  `destroy-module`), Redis state, systemd user units, rootless Podman rules,
  backup/restore, events.
- `nethserver-containerfile` - rootless builds, `build-images.sh`, image labels
  (`org.nethserver.images`, `org.nethserver.authorizations`,
  `org.nethserver.tcp-ports-demand`, `org.nethserver.volumes`,
  `org.nethserver.rootfull`).
- `nethserver-admin` - cluster/node administration actions and debugging.
- `frontend-skills` - Vue + Carbon Design System module UI (`@nethserver/ns8-ui-lib`).

Install them next to this suite:

```bash
npx skills add NethServer/agents -g -y
npx skills add geniusdynamics/ns8-agent-skills -g -y
```

This suite does not replace them: it composes on top. If the official skill is
available, follow it for the baseline scaffold, then come back here for the
advanced layers.

## 2. Mandatory pre-flight discovery

Before writing code, run the **reference and docs audit**:

1. **Find the local references.** In a workspace with cloned `ns8-*` repos, list
   which are present and which have a `docs/` folder:

   ```bash
   for d in ns8-*/; do [ -d "$d/docs" ] && echo "$d"; done
   ```

   Read `references/reference-modules.md` for the catalog: what each module
   demonstrates (SSO, secrets, clustering, mail, multi-site, publishing).
2. **Read the `/docs` first.** Production modules document the hard decisions
   there (`ns8-openbao/docs/client-provisioning.md`, `ns8-erpnext/docs/site-states.md`,
   `ns8-goauthentik/docs/ns8-sso.md`...). The skill's patterns are summaries:
   the module docs are the source of truth for contracts.
3. **Inspect `imageroot/`** of the closest reference: `actions/`, `events/`,
   `systemd/user/`, `pypkg/`, `etc/state-include.conf`. Copy the shape, not just
   the idea.
4. **Zero guessing rule.** Never guess upstream CLI flags, env names or API
   endpoints. Discover them (see `references/cli-introspection.md`):
   `podman run --rm <image> <binary> --help`, `podman inspect` for the
   entrypoint/env, the app's OpenAPI page, or the JS bundle for private APIs.
5. **Check the target is actually installable**: verify every image tag exists
   before pinning it.

## 3. Routing matrix

Load only the sub-skills that match the module's architecture:

| Architectural requirement | Sub-skill | Primary references |
| :--- | :--- | :--- |
| Create/scaffold a module from Compose, a repo or a pasted stack | `ns8-generate-module` | `ns8-module-generator`, `ns8-generator-module-template` |
| AD/LDAP binding, OIDC, or OAuth2/trusted-header SSO for non-native apps | `ns8-identity-sso` | `ns8-graylog`, `ns8-goauthentik`, `ns8-zitadel`, `ns8-keycloak`, `ns8-lemonldapng`, `ns8-openbao` |
| Secrets in OpenBao, secret injection, 0600 hygiene | `ns8-secrets-openbao` | `ns8-openbao` |
| Multi-node clustering, shared DB/cache linking, consumer tracking | `ns8-clustering-dependencies` | `ns8-opensearch`, `ns8-postgresql`, `ns8-openbao`, `ns8-mail` |
| Multi-domain routing, per-site states, dnshelper records | `ns8-multisite-dns` | `ns8-erpnext`, `ns8-wikijs`, `ns8-n8n` |
| MTA, DKIM/SPF, announcing as an NS8 mail provider | `ns8-mail-ecosystems` | `ns8-mail`, `ns8-mailcow`, `ns8-postal` |
| Prometheus `/metrics`, Graylog GELF, OpenSearch log shipping | `ns8-observability-logs` | `ns8-graylog`, `ns8-opensearch` |
| CI, QEMU Robot testing, publishing to a Software Center repo | `ns8-repo-publisher` | `ns8-genforge` |
| Updating images, judging a major upgrade, planning a database migration, triaging CVEs | `ns8-module-update` | `ns8-genforge`, `ns8-cveScan` |
| Vue/Carbon Settings and Status pages | `ns8-ui-frontend` | `ns8-ui-lib`, `ns8-new-ui-starter-kit`, `ns8-graylog` |
| Backup, restore, clone, update migrations | `ns8-lifecycle-backup` | `ns8-graylog`, `ns8-opensearch` |
| WebRTC, Matrix, Jitsi, STUN/TURN, UDP media ports | `ns8-rtc-turn` | `ns8-matrix`, `ns8-eturnal`, `ns8-jitsi` |

Two or three sub-skills is normal for a complex module (for example
`ns8-graylog`: identity-sso + clustering-dependencies + observability-logs +
repo-publisher).

## 4. Operating loop

1. **Audit** - what does the upstream app provide natively? Where does it need
   a workaround (no OIDC in the open edition, no clustering, no metrics)?
2. **Scaffold** - baseline module with the official `nethserver-ns8-module`
   skill, then apply the sub-skills' patterns.
3. **Implement** - actions, events, units, env files, UI, tests. Every secret
   goes to a 0600 file; every background step is idempotent.
4. **Verify locally** where possible: real images with podman, the app's API
   against the running container, then the module's own actions in a VM.
5. **Gate** - run the quality gate and fix what it reports:

   ```bash
   node scripts/ns8-gate.mjs --root <module-repo>
   node scripts/ns8-gate.mjs --root <module-repo> --strict   # before a release
   ```

## 5. Definition of done

A module task is not complete until:

- `node scripts/ns8-gate.mjs --root <module-repo> --strict` exits 0;
- the QEMU Robot suite passes (install, configure, the module's own feature,
  remove; backup/restore for stateful modules);
- no secret is in Redis, in an `ExecStart` argument, or in the UI output;
- every consumed/provided service is unlinked on destroy;
- the README documents install, configure, backup, uninstall and debug.

## 6. References in this skill

- `references/reference-modules.md` - the local module catalog and what to
  learn from each.
- `references/cli-introspection.md` - discovering CLIs, env vars and APIs.
- `references/pitfalls.md` - real failure modes with symptoms, causes and
  preventions.
