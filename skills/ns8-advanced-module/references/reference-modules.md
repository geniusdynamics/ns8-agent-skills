# Reference module catalog

Patterns in this suite come from real NethServer 8 modules. When a module is
cloned in your workspace, read it before inventing something: its `docs/`
explains the contracts, and its `imageroot/` shows the implementation.

Check what you have locally:

```bash
for d in ns8-*/; do [ -d "$d/docs" ] && echo "$d (has docs/)"; done
```

"Local" below means it was present in the reference workspace when this catalog
was written; clone the others from the Genius Dynamics or NethServer GitHub orgs.

## Identity, SSO and directories

| Module | Local | Learn from it |
| :--- | :--- | :--- |
| `ns8-graylog` | yes | Non-native SSO: `oauth2-proxy` in the pod + Graylog trusted header authentication (`X-Forwarded-User`) because Graylog Open has no OIDC. Also LDAP sign-in via the ldapproxy. |
| `ns8-goauthentik` | yes (`docs/ns8-sso.md`, `docs/ns8-directory-login.md`, `docs/upgrades.md`) | What works today vs gaps: NS8 discovers a provider through `module/<id>/srv/http/oidc` and `service-oidc-changed`; consumers append the domain to the issuer prefix and call `register-client` under the provider's `clientadm` ACL. Real-world analysis of issuer mismatch, JIT mapping and mail SSO pitfalls. |
| `ns8-zitadel` | yes (`docs/ns8-sso.md`, `docs/ns8-directory-login.md`) | Same NS8 SSO contract with a different IdP. Compare the two to see what is core contract vs provider-specific. |
| `ns8-keycloak` | yes | The reference IdP implementation (`register-client`, one realm per domain). |
| `ns8-lemonldapng` | yes | Second IdP implementation; also certificate generation (`imageroot/bin/generate-certificate`). |
| `ns8-domainmod` | yes | SSO through the NS8 IdP from a small module. |
| `ns8-openbao` | yes (`docs/directory-login.md`) | LDAP/AD login mapped to policies, group policies, OIDC alongside LDAP, break-glass recovery account. |
| `ns8-warpgate`, `ns8-termix` | yes | Consumers with manual OIDC settings; read their callback paths before writing docs. Warpgate also implements OpenBao provisioning (see below). |

## Secrets and OpenBao

| Module | Local | Learn from it |
| :--- | :--- | :--- |
| `ns8-openbao` | yes (`docs/client-provisioning.md`, `docs/security.md`, `docs/unseal.md`, `docs/high-availability.md`, `docs/networking.md`, `docs/operations.md`) | The real client provisioning contract: `openbao@any:secretsclient`, `request-client-access` / `provision-client` / `get-client-status`, approval bound to `MODULE_UUID`, wrapped tokens (120 s), KV v2 prefix `modules/<module_id>`, daily token renewal, transit engine for KMS, shared groups, and why tokens are used instead of AppRole. |
| `ns8-infisical`, `ns8-vaultwarden`, `ns8-passwordpusher` | yes | Alternative secret managers; compare their consumer flows. |
| `ns8-warpgate` | yes | A complete OpenBao consumer: manual vs provisioned mode, wrapped-token check and unwrap, group tokens, token issue time, re-provision, and mirroring of named secrets (database, keyring, TLS, OIDC, S3) to KV v2. |
| `ns8-seaweedfs` | no - clone | Uses OpenBao's transit engine as its SSE-KMS key source (per `ns8-openbao/docs/client-provisioning.md`): the key is used, never read. |

## Databases, cache and clustering

| Module | Local | Learn from it |
| :--- | :--- | :--- |
| `ns8-opensearch` | yes | The dependency-tracking reference: publishes `srv/tcp/opensearch`, emits `service-opensearch-changed`, and exposes `register-consumer` / `unregister-consumer` with per-consumer credentials and an `index_prefix`. |
| `ns8-postgresql` | yes | Shared database provider; consumer registration and per-consumer databases. |
| `ns8-couchdb`, `ns8-garage` | yes | Other stateful providers; read their service records and volume layout. Garage: S3 API, admin route `<module_id>-admin`, admin token, metrics, and use as an S3 backup destination. |
| `ns8-netbox` | yes | A multi-container pod (PostgreSQL, Redis, Redis cache, worker, app); `METRICS_ENABLED=false` by default; mail through the cluster smarthost. Good example of a standard action set with a heavy backend. |
| `ns8-openbao` | yes | Raft HA, unseal, VPN API binding - clustering of a stateful service. |
| `ns8-mail` | yes | Publishes `srv/tcp/submission` and `srv/tcp/imap` on the VPN IP with `module_uuid`, `user_domain`, `mail_hostname`, then fires `mail-settings-changed`. |

## Mail

| Module | Local | Learn from it |
| :--- | :--- | :--- |
| `ns8-mail` | yes | The NS8 mail provider: domains, addresses, mailboxes, relay rules, DKIM (`get-domain-dkim` / `set-domain-dkim`), queue status, master users, service publication. |
| `ns8-mailcow` | yes | A full mail stack in one module (Postfix, Dovecot, rspamd, clamav, SOGo...). |
| `ns8-postal` | yes | Postal mail server module. |
| `ns8-kumomta` | no - clone | High-throughput MTA, IP warmup, shaping, OpenBao integration. |
| `ns8-carbonio-ce` | no - clone | Multi-instance separation of concerns (DB, MTA, web, proxy). |

## Multi-site, multi-domain and DNS

| Module | Local | Learn from it |
| :--- | :--- | :--- |
| `ns8-erpnext` | yes (`docs/site-states.md`, `docs/repair.md`, `docs/phpmyadmin.md`) | The site-state model: `active` / `suspended` / `stopped`, route kept for suspended (TLS kept) and removed for stopped, 503 nginx pages, scheduler flags saved and restored, `sites.json`, per-site IP allowlists through Traefik. |
| `ns8-wikijs`, `ns8-n8n` | no / yes | Multi-site and dynamic configuration patterns; `ns8-n8n` is local. |
| `typo3` | no - clone | Multi-site inside one instance: one site configuration per domain (`config/sites/<id>/config.yaml` with `base` and languages), trusted hosts pattern. See `ns8-multisite-dns`. |
| `ns8-matrix` | no - https://github.com/nethserver/ns8-matrix (the local copy is only a kickstart template) | The real Matrix module is the reference for `.well-known` delegation and bundled Jitsi/Element Call; see `ns8-rtc-turn`.
| `ns8-dnshelper` | no - clone | DNS record automation. Discover it at runtime; never hardcode its action names: inspect its `imageroot/actions` first. |

## Observability and logs

| Module | Local | Learn from it |
| :--- | :--- | :--- |
| `ns8-graylog` | yes | The log collector and GELF/syslog ingestion endpoints; the module we built for this suite. |
| `ns8-opensearch` | yes | Bulk ingestion and index-prefix isolation for log storage. |
| `ns8-ntfy` | yes (`docs/administration.md`) | A smaller module with an admin doc worth copying as a docs model. |
| `parsedmarc` | no - clone | Exposes Prometheus metrics: the "own exporter" path of `ns8-observability-logs` (register a target), not `export-metrics`. |
| `ns8-metrics` | no - clone | Prometheus/Grafana stack; read how targets and alert rules are registered before writing the metrics action. |

## Multi-instance and separation of concerns

| Module | Local | Learn from it |
| :--- | :--- | :--- |
| `ns8-carbonio-ce` | no - clone | Splitting a mail/collaboration suite into coordinated modules. |
| `ns8-nethvoice` / `nethvoice-proxy` | no - clone | Edge proxy vs stateful backend, multi-node placement. |
| `ns8-rocketchat` | yes | Multi-service pods and instance-scoped state. |
| `ns8-copilot`, `ns8-tacticalrmm`, `ns8-netbox` | yes | Complex multi-service pods: MySQL/MinIO/backend/Nuclei/frontend (copilot), PostgreSQL/Redis/NATS/MeshCentral/nginx/workers (tacticalrmm), PostgreSQL/Redis/worker/app (netbox), with ordered startup, one-shot init units and database dumps in the backup. |

## Publishing and UI

| Module | Local | Learn from it |
| :--- | :--- | :--- |
| `ns8-genforge` | yes | The Software Center index: `<module>/metadata.json` + `logo.png` + `screenshots/`, `pins.yml` for staged upgrades, `repomd.yml` on `25 0,6,12,18 * * *`, `pipeline.yml` hourly at `:47`, `buildpipeline.py` / `buildsite.py`. |
| `ns8-nethforge` | no - clone | The official upstream forge (PR-based publishing). |
| `ns8-ui-lib`, `ns8-new-ui-starter-kit` | yes | The shared UI library and the current UI starter. |

## Discoverable services observed in the local corpus

Providers publish Redis service records (`<agent_id>/srv/<transport>/<name>`)
and fire a change event. Observed locally:

| Service record | Published by | Consumer example |
| :--- | :--- | :--- |
| `srv/tcp/submission`, `srv/tcp/imap` | `ns8-mail` | webmail, mail clients |
| `srv/http/oidc` | IdP modules (`ns8-keycloak`, `ns8-lemonldapng`, `ns8-goauthentik`) | SSO consumers |
| `srv/tcp/opensearch` | `ns8-opensearch` | `register-consumer` |
| `srv/http/openbao` | `ns8-openbao` | `openbao@any:secretsclient` |
| `srv/tcp/openbao-cluster` | `ns8-openbao` | HA peers |

Find them all with:

```bash
grep -rhoE '"/srv/(tcp|udp|http)/[a-z0-9_-]+"' ns8-*/imageroot | sort -u
```

Some modules build the key from variables (`agent_id + "/srv/..."`), so also
grep for `/srv/` in the actions, and read the module's `configure-module` for
the fields it publishes.

## Audit notes (the requested modules)

- **2fauth** - digit-leading image name: `docker.io/2fauth/2fauth` becomes
  `I2FAUTH_IMAGE` (core rule in `docs/modules/images.md`); its units are
  `2fauth.service` / `2fauth-app.service` and its module ID `2fauth1`. Keep the
  image name, env var and unit names consistent when cloning it.
- **netbox** - standard lifecycle actions; a heavy backend in one pod
  (PostgreSQL, Redis, Redis cache, worker, app); metrics off by default; mail
  through the cluster smarthost. No SSO/dependency hooks: adding them is new
  work, not a pattern to copy.
- **erpnext** - the richest lifecycle in the corpus: per-site actions
  (add/remove, state, route, apps, maintenance), marketplace apps, image build,
  plus `docs/site-states.md`. The multi-site + lifecycle reference.
- **warpgate** - the reference OpenBao consumer (manual/provisioned, group
  tokens, issue time, re-provision, named-secret mirroring) and a manual OIDC
  consumer.
- **garage** - S3 provider with an admin UI route, admin token, metrics and a
  backup-destination role; a good storage-provider example.
- **seaweedfs** - not cloned here; per the OpenBao docs it consumes the
  transit engine for SSE-KMS. Clone it to audit the client side.
- **termix** - connects inward: `--network=slirp4netns:allow_host_loopback=true`
  lets the container reach the host loopback (10.0.2.2); see the clustering
  skill for the caveat.
- **matrix + eturnal** - `.well-known` delegation, bundled conference
  sub-apps, HMAC TURN credentials, host networking for media: documented in
  `ns8-rtc-turn`.
- **typo3** - not cloned here; the multi-site model is one instance with
  per-domain site configurations, covered in `ns8-multisite-dns`.
- **parsedmarc** - not cloned here; its Prometheus exporter is the "own
  exporter" example in `ns8-observability-logs`.
- **carbonio-ce** - not cloned here; its role/profile model is the reference
  for selective services in `ns8-lifecycle-backup`.
- **openbao** - its `ui/src/components/SetupWizard.vue` is the reference
  conditional wizard (step lists per mode, steps derived from init state, HA
  candidates, unseal mode and a saved config), and its Plugins page is a
  catalogue (`list-plugins` / `configure-plugins`) whose plugin images are
  pinned by digest.
- **erpnext** - its `list-marketplace-apps` action is the reference catalogue
  backend: read-only, validates the untrusted Frappe registry (regex, byte cap,
  timeout, thread pool), filters by Frappe version and returns exactly the
  `apps` shape of `configure-module`; `erpSelectedModules` must be a subset of
  `apps`.
- **mail** - `FirstConfigurationModal.vue` is a second conditional wizard
  example, opened on the first configuration.
- **dnshelper** - not cloned here; the DNS lifecycle is documented in
  `ns8-multisite-dns` (record table, ownership file, pending records fallback).
- **copilot** - audited: images pinned by digest because upstream publishes only
  `latest`; hand-set overrides in a 0600 `custom.env`; its Robot suite asserts
  that no secret is in `get-configuration`, no credential is in `environment`,
  and every env file is 0600. It deliberately does not give a container the
  podman socket (a rootless module's socket controls every container and
  secret of the instance).
- **netbox** - audited: PostgreSQL dump + media/report/script volumes in
  `state-include.conf`; a heavy but standard pod; its Robot suite takes UI
  screenshots and distinguishes 000/404/502/200 while waiting.
- **tacticalrmm** - audited: three hostnames (app, API, MeshCentral) all routed
  to one nginx that dispatches by `Host`; `tactical-init.service` is a one-shot
  (migrations, first user, ready file) that stays `active (exited)`; MeshCentral
  certificates are in the backed-up volume; MeshCentral fetches its own public
  certificate hash, a self-referential TLS dependency documented as an open
  item.

## How to use this catalog

1. Pick the row matching the feature you are building.
2. If the module is local: open `docs/` first, then the action or unit it names.
3. If it is not local: clone it next to the workspace and say so in the PR,
   because the pattern was verified against a checked-out revision.
4. Record what you verified (module, branch/commit, date) in your module's
   `docs/` so the next agent knows the contract's vintage.
