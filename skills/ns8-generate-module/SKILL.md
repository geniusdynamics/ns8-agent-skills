---
name: ns8-generate-module
description: Generates a first NS8 module from a Docker Compose file, a pasted compose snippet or a GitHub/GitLab repository with ns8-module-generator, then applies the right sub-skills (LDAP, SSO, OpenBao, clustering, multi-site, mail, metrics, backup, UI, publishing). Use when the user asks to create, scaffold or bootstrap a new module.
---

# Generate a new NS8 module

This skill is the entry point for module creation: it gets the source material
cheaply, runs the generator, then routes the result to the other skills.

## 1. Pick the input mode

| The user gives | Mode |
| :--- | :--- |
| A pasted Compose file | save it to `<work>/docker-compose.yml` |
| A Compose URL | remote mode (GitHub blob URLs are converted to raw) |
| A repository (GitHub, GitLab, ...) | clone shallow, find the Compose file and the docs |
| A local directory | search it for the Compose file |

Only read what matters from a repository: `docker-compose*.yml`,
`compose*.y*ml`, `Dockerfile*`, `README*`, `docs/`, `.env.example`,
`config/`. Do not load the whole tree into context.

## 2. Pre-flight from the source

Before generating, collect:

- **Services and images**: every `image:` (verify the tag exists; a bare
  image means `:latest`, which must be pinned), every `build:`.
- **Ports**: which one is the web/API port Traefik should reach.
- **Volumes**: which are persistent state (they go in the backup).
- **Environment**: required variables, secrets, database connection.
- **Databases**: PostgreSQL, MariaDB/MySQL, MongoDB, Redis, OpenSearch.
- **Optional features**: LDAP/OIDC login, SMTP, metrics, multiple domains,
  workers/cron.

If the repository has no Compose file, look for `docker run` instructions in
its README or `docs/` and reconstruct a minimal Compose file from them; say
that you did.

## 3. Run the generator

The generator is [`ns8-module-generator`](https://github.com/geniusdynamics/ns8-module-generator)
(Go). Use the wrapper of this skill:

```bash
ns8-generate.sh --source <compose-file|url|repo-dir> --name <app> --output ./output
```

It writes a `config.yaml` and calls `ns8-module-generator` (or
`go run main.go` when `--generator` points to the generator checkout). The
generator:

1. downloads the template pinned by `TemplateZipURL`
   (`ns8-generator-module-template`),
2. parses the Compose services and writes one systemd unit per service,
3. renames every `kickstart` reference to the app name,
4. fills env handling, volumes, `state-include.conf` and DB backup/restore,
5. optionally initializes Git and pushes to GitHub.

Use a **fresh output directory**: the generator copies the template there.

## 4. Review the generated module

Check, in this order:

- `build-images.sh`: `org.nethserver.images` has every image, all pinned; the
  port demand matches the published ports; authorizations are declared.
- `imageroot/systemd/user/*.service`: pod creation, published ports, volumes,
  `BindsTo`/`After`, no secret in `ExecStart`.
- `imageroot/actions/configure-module/*`: env generation, Traefik route,
  service restart (every unit, not only the pod).
- `imageroot/etc/state-include.conf`: every persistent volume and secret file.
- `imageroot/bin/module-dump-state` + `restore-module/40restore_database`:
  the database hooks match the detected engine.
- `tests/*.robot`: install/configure/read-back/remove.

## 5. Apply the requested features

Route each requirement to its skill - only the ones asked for:

| The prompt says | Apply |
| :--- | :--- |
| "users log in with the NS8 directory" | `ns8-identity-sso` (LDAP/AD section) |
| "SSO", "OIDC", "login with the IdP" | `ns8-identity-sso` (native or proxy workaround) |
| "secrets in OpenBao" | `ns8-secrets-openbao` |
| "link to PostgreSQL/OpenSearch/Valkey", "cluster" | `ns8-clustering-dependencies` |
| "several domains/sites", "DNS records" | `ns8-multisite-dns` |
| "mail relay", "SMTP provider", "DKIM" | `ns8-mail-ecosystems` |
| "metrics", "logs to Graylog/OpenSearch" | `ns8-observability-logs` |
| "backup/restore", "upgrade" | `ns8-lifecycle-backup` |
| "settings page", "wizard" | `ns8-ui-frontend` |
| "publish", "release", "CI" | `ns8-repo-publisher` |

If the user did not say, ask once (or choose the minimal default: no LDAP, no
SSO, no mail provider) and state the choice.

## 6. Verify

```bash
node <skills>/scripts/ns8-gate.mjs --root ./output/<app> --strict
bash -n $(find ./output/<app> -name '*.sh')
python3 -m py_compile $(find ./output/<app>/imageroot -type f -executable)
```

Then the QEMU Robot suite (or at least `configure-module` on a test node)
before declaring it done.

## 7. Prompt template

Use this shape when asking an agent to generate a module:

> Generate an NS8 module **ABC** from **<repo URL | compose file | pasted
> compose>** with `ns8-generate-module`.
> - Directory login: **yes/no** (NS8 domain `<dp.example.org>`)
> - SSO: **yes/no** (provider `<ns8-idp|keycloak|...>`, via OIDC or the
>   proxy workaround)
> - Web port: `<port>`, public host: `abc.example.org`
> - Needs: **metrics / Graylog logs / OpenSearch / mail provider / multi-site
>   / OpenBao**
> - Then run the gate and show me the generated tree.

## Checklist

- [ ] Source read cheaply (compose, Dockerfile, README, docs only).
- [ ] Every image pinned and verified.
- [ ] Fresh output directory, generator ran without error.
- [ ] Generated units, env, backup and tests reviewed.
- [ ] Requested sub-skills applied; unrequested ones skipped.
- [ ] Gate strict passes; the module is tested.
