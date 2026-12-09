# NS8 advanced module pitfalls

Real failure modes from NethServer 8 modules (`ns8-openbao`,
`ns8-opensearch`, `ns8-graylog`, `ns8-erpnext`, `ns8-mail`) and their
preventions. Each entry: **symptom**, **root cause**, **prevention**.

---

## 1. Rootless Podman and systemd

### 1.1 `sudo` or `su` inside an action or container
- **Symptom**: `sudo: effective uid is not 0` or `su: Authentication failure`
  during `configure-module` or container startup.
- **Root cause**: NS8 module agents run as unprivileged rootless systemd user
  instances (`module@<id>`); there is no root inside.
- **Prevention**: Never call `sudo`/`su`. If a privileged host operation is
  unavoidable, declare the exact authorization in
  `org.nethserver.authorizations` and call the node/cluster agent action.

### 1.2 Volume ownership mismatch (`--userns=keep-id`)
- **Symptom**: an upstream container running as UID 1000/999 fails with
  `EACCES: permission denied` on its named volume.
- **Root cause**: rootless Podman maps container UID 0 to the module user and
  shifts UID 1000 to a subordinate ID.
- **Prevention**: `--userns=keep-id` (or `keep-id:uid=1000,gid=1000`), or a
  one-shot `podman run --rm --user 0:0 ... chown -R 1000:1000 /data` before the
  real start.

### 1.3 `Type=forking` returns before the app listens
- **Symptom**: `configure-module` returns 0 but the next step (or the QEMU
  test) fails because the app is still migrating its database.
- **Root cause**: `podman run -d` exits when the container process starts, not
  when the service inside is ready.
- **Prevention**: `--sdnotify=conmon` with `Type=notify`, or a bounded
  `ExecStartPost` health loop (TCP port or `/health` endpoint) with a timeout.

### 1.4 `EnvironmentFile` is not the container's environment
- **Symptom**: the container is missing a variable that is clearly set in the
  unit's `EnvironmentFile` (for example the Data Node refuses to start:
  `Missing GRAYLOG_DATANODE_PASSWORD_SECRET`).
- **Root cause**: `EnvironmentFile=%S/state/passwords.env` is read by
  **systemd** to expand `$VARS` in the unit; it does not inject variables into
  the `podman run` process unless you forward them.
- **Prevention**: pass each variable explicitly (`--env=NAME`) or use
  `--env-file=%S/state/app.env`. Do not assume systemd's file reaches the
  container.

### 1.5 `--env-file` on a missing file fails the unit
- **Symptom**: `graylog-app.service` fails when an optional env file does not
  exist yet.
- **Prevention**: always create the file in `configure-module` (write it empty
  when the feature is off); never rely on its absence.

### 1.6 A digit-leading image name changes its environment variable
- **Symptom**: `${2FAUTH_IMAGE}` is empty or the unit fails although the image
  is pulled.
- **Root cause**: NS8 derives one env var per image in
  `org.nethserver.images`; when the image name begins with a digit, an `I` is
  prepended (`docs/modules/images.md`): `docker.io/2fauth/2fauth` ->
  `I2FAUTH_IMAGE` (`ns8-2fauth` uses exactly that in its unit).
- **Prevention**: read the real name from `runagent -m <id> env | grep IMAGE`
  instead of guessing; keep image, env var and unit names consistent.

### 1.7 Giving a container the Podman socket
- **Symptom**: an optional feature (a sandbox, an inspector) needs
  `/run/podman/podman.sock`.
- **Root cause**: in a rootless module that socket belongs to the module user:
  a container with it controls every container and secret of the instance.
- **Prevention**: drop the feature, run it without the socket, or isolate it in
  its own module. Document what does not work (`ns8-copilot` leaves out the
  File Analysis sandbox for this reason).

---

## 2. Secrets, OpenBao and state

### 2.1 Secrets in plain Redis
- **Symptom**: passwords readable by any process with unprivileged Redis read,
  or visible in cluster diagnostics.
- **Root cause**: `rdb.set("module/x/db_password", ...)`.
- **Prevention**: 0600 files under `state/` (`secrets.env`, `openbao.env`) or
  OpenBao; Redis holds only non-secret pointers.

### 2.2 Clobbering generated passwords on reconfigure
- **Symptom**: saving settings in the UI breaks DB auth or logs everyone out.
- **Root cause**: `configure-module` regenerates the secret on every run.
- **Prevention**: load the existing env file (or OpenBao KV) first, generate
  only missing keys.

### 2.3 Missing `state-include.conf` entries
- **Symptom**: a restore on a fresh node succeeds but the module cannot start
  (missing DKIM keys, OpenBao token, custom env files).
- **Root cause**: Restic backs up only what `imageroot/etc/state-include.conf`
  lists.
- **Prevention**: every file written under `state/` (and every volume whose
  data matters) has a line there. Review it when adding a feature.

### 2.4 Secrets in `ExecStart`
- **Symptom**: a password visible in `ps` / `/proc/<pid>/cmdline`.
- **Prevention**: `EnvironmentFile` or `--env-file`; never `--password=...`.

### 2.5 OpenBao token expiry, unseal and approvals
- **Symptom**: the app works for a month, then every OpenBao call returns 403;
  or it fails right after a node reboot with `sealed`.
- **Root cause**: client tokens are periodic (24 h) with a 30-day explicit max
  TTL and must be renewed; a sealed OpenBao answers nothing; an approval is
  bound to the module **UUID**, so a reinstall is not approved.
- **Prevention**: renew at least daily from a timer (`auth/token/renew-self`),
  re-provision before the max TTL, handle `openbao_unavailable` with a clear
  retry, keep a break-glass path, and include the token file in backups only
  when losing it matters (re-provisioning is possible while approved).

---

## 3. Clustering, networking and dependencies

### 3.1 Binding shared backends to `0.0.0.0` or only `127.0.0.1`
- **Symptom**: cross-node consumers get `Connection refused`, or an internal
  database is exposed to the internet.
- **Prevention**: bind internal services to `127.0.0.1` and the WireGuard mesh
  IP (`rdb.hget(f"node/{NODE_ID}/vpn", "ip_address")` or the `VPN_IP` from the
  cluster), never `0.0.0.0` on a public interface.

### 3.2 Orphaned dependency links
- **Symptom**: a provider blocks uninstall, or leaves stale databases/users
  after a consumer is removed.
- **Root cause**: `destroy-module` never called `unregister-consumer`, or
  crashed because the provider was already gone.
- **Prevention**: unlink in `try/except` in `destroy-module`; clear the
  consumer-side dependency key in `finally:`.

### 3.3 Hardcoded single-instance names or keys
- **Symptom**: a second instance (`app1`, `app2`) overwrites the first's Redis
  state or container names.
- **Prevention**: scope every key with `os.environ["MODULE_ID"]`; use `%N` /
  `%t` for unit, PID and container names.

### 3.4 Port demand smaller than what you publish
- **Symptom**: `allocate_ports` returns fewer ports than the module tries to
  bind, or the second publish fails.
- **Root cause**: the node caps allocation at the `tcp-ports-demand` /
  `udp-ports-demand` labels.
- **Prevention**: count every port up front (web, proxy, ingestion...) and set
  the labels once; changing them later needs a module update.

### 3.5 Credential rotation not propagated
- **Symptom**: after rotating a provider password, consumers keep failing.
- **Prevention**: the provider publishes a `service-<name>-changed` event; the
  consumer's event handler refreshes its env file and restarts the app.

### 3.6 Host loopback unreachable from a rootless pod
- **Symptom**: the app cannot connect to a service on the node's `127.0.0.1`.
- **Root cause**: slirp4netns isolates the pod from the host loopback by
  default.
- **Prevention**: `--network=slirp4netns:allow_host_loopback=true` and target
  `10.0.2.2` / `host.containers.internal` (as `ns8-termix` does). Use it only
  when needed: it exposes the pod to the module user's host services.

---

## 4. SSO

### 4.1 Header spoofing on trusted-header SSO
- **Symptom**: anyone who can reach the app port forges `X-Forwarded-User: admin`.
- **Root cause**: the app trusts identity headers from any source.
- **Prevention**: bind the app to `127.0.0.1`, set its trusted proxies to the
  proxy only (`127.0.0.1/32`), expose only the proxy through Traefik, and keep a
  break-glass local admin.

### 4.2 Issuer and callback mismatches
- **Symptom**: the IdP login loops, or the callback returns `redirect_uri_mismatch`.
- **Prevention**: use the exact issuer from the discovery document (trailing
  slash included), register the exact callback (scheme, host, port, path), and
  never accept an issuer with credentials, query or fragment.

### 4.3 Duplicate or mislinked accounts after a provider change
- **Symptom**: a user logs in but sees an empty account or wrong permissions.
- **Prevention**: choose the account-mapping key (`preferred_username`, `sub`,
  LDAP UUID) before enabling SSO, test with one privileged and one ordinary
  user, and treat an issuer change as an explicit migration.

### 4.4 Logout is not session termination
- **Symptom**: signing out of the IdP leaves the app session alive.
- **Prevention**: document per-app logout behavior; wire the app's logout
  endpoint and the proxy's `--skip-provider-button` / sign-out flow explicitly.

---

## 5. Multi-site and multi-domain

### 5.1 Traefik route collisions
- **Symptom**: adding a second domain breaks TLS or routes to the wrong site.
- **Prevention**: deterministic route keys (`<module_id>-site-<sha1[:8]>`),
  diff the desired list against the existing routes, delete removed ones.

### 5.2 Suspending by deleting the route
- **Symptom**: after a suspension the site shows a certificate error or 404,
  and renewals stop.
- **Prevention**: keep the route and point it at a 503 maintenance upstream
  (the `ns8-erpnext` model: `active` / `suspended` / `stopped`, with the route
  removed only for `stopped`). Track the state in `state/sites.json`, and save
  and restore the app's own flags (`maintenance_mode`, `pause_scheduler`).

### 5.2b Losing the original Host header
- **Symptom**: a multi-tenant app serves the default site for every domain.
- **Prevention**: keep `passHostHeader` (default), and add every FQDN to the
  app's allowed-hosts/site map.

---

## 6. Mail

### 6.1 Port 25 collisions
- **Symptom**: `address already in use` when a second MTA is scheduled on the
  same node.
- **Prevention**: one MTA per node on port 25; for an internal relay bind a
  non-conflicting submission port on the VPN IP; check availability in
  `configure-module`.

### 6.2 Queue data in every backup
- **Symptom**: backups grow without bound and restore takes forever.
- **Prevention**: keep transient queues out of `state-include.conf`, but keep
  DKIM keys, suppression lists and routing policies in it.

### 6.3 DKIM keys lost on restore
- **Symptom**: outgoing mail is unsigned or fails DMARC after a restore.
- **Prevention**: DKIM private keys live under `state/` and are backed up;
  publish the public key (and rotate deliberately, both ends).

---

## 7. CI, QEMU and Robot Framework

### 7.1 `%{...}` in a Robot command is an environment variable
- **Symptom**: `Environment variable '%{http_code}' not found.` in the Robot
  log.
- **Root cause**: Robot Framework expands `%{VAR}` in command strings, so a
  shell format like `curl -w '%{http_code}'` is consumed by Robot first.
- **Prevention**: never put `%{...}` in a Robot keyword argument; check curl's
  exit code, or compute the value inside a bash `-c` script with escaped
  braces.

### 7.2 `return_rc=True` changes the return type
- **Symptom**: `Should Contain ${output} :8080` fails although `ss` printed
  the port.
- **Root cause**: with `return_rc=True`, `Execute Command` returns
  `[stdout, rc]`; `Should Contain` then matches whole list items, not a
  substring.
- **Prevention**: capture stdout only when you need substring matching
  (`${out} = Execute Command ...`), or unpack `${out} ${rc} = ...`.

### 7.3 `workflow_run` uses the default branch's workflow file
- **Symptom**: a brand-new module's QEMU run fails resolving
  `ghcr.io/org/kickstart:...` or the wrong image name, even though the branch
  has the fixed workflow.
- **Root cause**: `workflow_run` executes the workflow file from the default
  branch, not from the branch that triggered it.
- **Prevention**: for the first PR of a new module, dispatch the test on the
  branch: `gh workflow run "Test module on QEMU" --ref <branch>`; after the
  PR is merged, `workflow_run` uses the fixed file.

### 7.4 Unbounded startup waits
- **Symptom**: the QEMU job times out after 30-60 minutes with no clue which
  service failed.
- **Prevention**: `Wait Until Keyword Succeeds 2 min 5 sec` around bounded
  checks; collect `systemctl --user status`, `journalctl`, `podman ps -a` and
  `podman logs` on failure (see the Robot template in `ns8-repo-publisher`).

### 7.5 Rolling `:latest` tags
- **Symptom**: an update pulls breaking changes, or restore cannot match the
  version.
- **Prevention**: pin every image tag (verify it exists), and let Renovate open
  the update PRs.

### 7.6 No SBOM or vulnerability scan on release
- **Symptom**: a release ships without a software bill of materials or a
  security report.
- **Prevention**: add the `scan-with-trivy.yml` job from
  `NethServer/ns8-github-actions` to the publish workflow (CycloneDX SBOM,
  SARIF to the Security tab, dependency graph); see `ns8-repo-publisher`.

---

## 8. Resources and limits

### 8.1 `vm.max_map_count` below 262144
- **Symptom**: OpenSearch (inside `graylog-datanode` or `ns8-opensearch`)
  never starts; the Data Node stays `UNCONFIGURED`.
- **Root cause**: OpenSearch needs `vm.max_map_count >= 262144`; a rootless
  module cannot raise it.
- **Prevention**: check `/proc/sys/vm/max_map_count` in `configure-module`,
  warn, and set `node.store.allow_mmap=false` where the app allows it (as
  `ns8-opensearch` does). Document the node sysctl for administrators.

### 8.2 Heap larger than the node
- **Symptom**: OOM kill / `CrashLoopBackOff` after configuring a big heap.
- **Prevention**: cap the heap input (schema maximum), set `-Xms`/`-Xmx`
  explicitly, and check available memory before starting.

### 8.3 Logs filling the disk
- **Symptom**: `/var/lib/containers` or the journal fills up.
- **Prevention**: journald rate limits, app log rotation, and any forwarding
  sidecar buffer capped and excluded from backups.

### 8.4 An app that fetches its own public certificate
- **Symptom**: first boot hangs or fails until DNS and TLS for the app's own hostname work.
- **Root cause**: a component (for example MeshCentral) fetches
  `https://<host>/` to compute the certificate hash it gives its agents.
- **Prevention**: bootstrap with a local certificate or a file-based hash,
  document the circular dependency, and retry with a bounded wait instead of
  blocking the whole startup.

---

## 9. UI wizards and catalogues

### 9.1 The step order duplicated between the template and the logic
- **Symptom**: a new step shows the wrong progress, or one mode skips a step.
- **Root cause**: the order is written both in the template and in the
  `nextStep` if/else chain.
- **Prevention**: one `STEPS` constant per mode, a computed `steps`, and a
  template that renders by `step === '...'` (`ns8-openbao/SetupWizard.vue`).

### 9.2 Installing from the UI imperatively
- **Symptom**: the UI state and the module state diverge; an uninstall leaves
  orphans.
- **Root cause**: an "install" button calls an install action directly.
- **Prevention**: the catalogue page is read-only; the selection goes through
  `configure-module` (or `configure-plugins`), which reconciles the complete
  desired list.

### 9.3 Trusting the external registry
- **Symptom**: a malformed or hostile entry breaks the page or injects HTML.
- **Prevention**: validate every field server-side (regex, length), cap the
  response size and timeout, escape everything rendered, and return a graceful
  `marketplace_unreachable` error.

### 9.4 Selecting an item that is not in the catalogue
- **Symptom**: configure fails with a cryptic error, or installs something
  unexpected.
- **Prevention**: validate the selection against the catalogue on both sides
  and include required dependencies (`erpSelectedModules` must be a subset of
  `apps`).

### 9.5 Removing a plugin that is still in use
- **Symptom**: an auth method or secrets engine stops working after a plugin
  is disabled.
- **Prevention**: warn in the UI and require the mount to be disabled first
  (as `ns8-openbao/docs/plugins.md` documents), or block the removal.

### 9.6 A wizard that loses the user's input or applies twice
- **Symptom**: going back clears fields; a double click runs configure twice.
- **Prevention**: keep the form state in the component while navigating,
  disable next/cancel while the task runs, and move to `done` only on the
  `-completed-` event.
