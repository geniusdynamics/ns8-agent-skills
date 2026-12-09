---
name: ns8-secrets-openbao
description: Implements secure secret generation, Redis/envfile permission hardening, native OpenBao client provisioning (wrapped tokens, KV v2, groups, transit) and OpenBao secret injection workarounds for apps that cannot read OpenBao themselves. Use when a module stores credentials, offloads them to OpenBao, or must share secrets with another module.
---

# NS8 secrets & OpenBao

## Golden rules

1. **Never store secrets in Redis** (`rdb.set`, `agent.set_env`). Redis holds
   configuration and non-secret pointers (a mount path, a secret name).
2. **Never pass secrets as CLI arguments** in `ExecStart`: they leak through
   `/proc/<pid>/cmdline`.
3. **0600 and 0700**: secret files are `0600` inside `state/`; directories that
   hold them are `0700`.
4. **Idempotent generation**: read what exists, generate only the missing
   keys, so reconfiguring never invalidates an existing database or session.
5. **Back up what matters**: every secret file the module cannot regenerate
   goes in `imageroot/etc/state-include.conf`.

## Pattern A - baseline secret generation

```python
import os
import secrets
import agent

env = agent.read_envfile("secrets.env")
if "APP_SECRET_KEY" not in env:
    env["APP_SECRET_KEY"] = secrets.token_urlsafe(32)
if "DB_PASSWORD" not in env:
    env["DB_PASSWORD"] = secrets.token_urlsafe(24)
agent.write_envfile("secrets.env", env)
os.chmod("secrets.env", 0o600)
```

`agent.write_envfile` writes `KEY=value` lines that systemd can read with
`EnvironmentFile=` and that podman can read with `--env-file`.

## Pattern B - native OpenBao client provisioning

The `ns8-openbao` module exposes a first-class client contract (see its
`docs/client-provisioning.md`). Do not reinvent it with AppRole or a pasted
root token.

1. **Declare the authorization** in `build-images.sh`:

   ```bash
   --label="org.nethserver.authorizations=... openbao@any:secretsclient"
   ```

   The role grants `request-client-access`, `provision-client` and
   `get-client-status` on every OpenBao instance.

2. **Discover** the provider (never hardcode `openbao1`):

   ```python
   rdb = agent.redis_connect(use_replica=True)
   providers = agent.list_service_providers(rdb, "openbao", "http")
   ```

3. **Ask, then provision**:

   ```python
   agent.tasks.run("module/openbao1", "request-client-access",
                   data={"groups": ["my-cluster"], "transit_engine": False})
   ret = agent.tasks.run("module/openbao1", "provision-client", data={})
   out = ret["output"]   # address, wrapped_token, wrap_ttl, kv_mount, kv_prefix...
   ```

   An administrator must **approve** the module (bound to its `MODULE_UUID`)
   before `provision-client` returns more than `client_not_approved`. Handle
   `pending` in the UI: show "waiting for approval", never fail the save.

4. **Unwrap immediately** (the wrapped token is single-use and lives 120 s),
   after checking it:

   ```python
   # POST {address}/v1/sys/wrapping/lookup {"token": wrapped}
   #   -> data.creation_path must equal out["wrap_creation_path"]
   # POST {address}/v1/sys/wrapping/unwrap   X-Vault-Token: wrapped
   #   -> auth.client_token
   ```

   Store the token in `state/secrets/openbao.token` (0600), never in Redis or
   in the action output.

5. **Use KV v2** under the module prefix
   (`{address}/v1/ns8-kv/data/{kv_prefix}/<key>`), with `X-Vault-Token`.
   With a shared group, a group token reaches `ns8-kv/data/groups/<group>/...`.

6. **Renew** at least daily (`POST /v1/auth/token/renew-self`, period 24 h)
   from a timer; a token expires after 24 h without renewal, and the explicit
   maximum is 30 days. Re-provision before that (or on a 403).

7. **Handle unavailability**: `openbao_unavailable` (`sealed`, `down`,
   `uninitialized`) means retry later; keep the manual-token fallback working.

### Groups and transit

- **Groups** share a KV prefix between modules that belong together (cluster
  peers, DKIM keys, replication secrets). Membership is decided by the OpenBao
  administrator; a client only asks.
- **Transit** gives the module a key it can use but never read
  (`encrypt/<key>`, `decrypt/<key>`) - for example S3 server-side encryption
  (ns8-seaweedfs). The key is never deleted automatically.

### Pattern B in practice: `ns8-warpgate`

Warpgate is a complete consumer implementation worth copying
(`imageroot/pypkg/warpgate_cluster.py`, `actions/configure-module/10openbao`):

- Two modes: `manual` (the administrator pastes address/token/mount/path) and
  `provisioned` (`ns8-openbao`, role `secretsclient`, `vault_openbao` selected).
- `state/openbao.env` (0600) holds `VAULT_ADDR`, `VAULT_TOKEN` and
  `VAULT_TOKEN_ISSUED`; group tokens live in `state/openbao-groups.json`
  (0600), one per approved group, with its `kv_prefix`.
- The wrapped token is checked (`sys/wrapping/lookup`, creation path) then
  unwrapped once; a failure is reported as `openbao_unwrap_failed`, never
  logged with the token.
- Reconfiguration reuses the token while the provider is unchanged and only
  re-provisions on request (`vault_reprovision`) or provider change.
- Only named secrets are mirrored to KV (`database`, `encryption` keyring,
  `tls`, `oidc`, `s3`), each as JSON under the module prefix.
- The token's explicit max TTL is kept in the environment so a timer can
  re-provision in time.
- Nothing secret reaches the module environment, argv, logs or the task
  output; only the address/mount/path are in Redis.

## Pattern C - injecting secrets into an app that cannot read OpenBao

For upstream apps that only read env vars or `.env` files:

1. During `configure-module`, write the app's secrets to OpenBao KV (or read
   them if already there).
2. At service start, a helper fetches them into a **tmpfs** env file:

   ```ini
   ExecStartPre=+/usr/bin/python3 %S/state/fetch-bao-secrets.py
   EnvironmentFile=%t/app-secrets.env
   ```

   `%t` is `/run/user/<uid>`: in memory, wiped on stop, never in a backup.
3. The helper exits non-zero with a clear message if OpenBao is unreachable and
   no cached copy exists - the unit fails visibly instead of starting with an
   empty password.
4. Add the OpenBao token file (and the app's own `secrets.env`) to
   `state-include.conf` only when losing them matters.

Asset: `assets/fetch-bao-secrets.py` does the unwrap-free read + tmpfs env
write; adapt the path and key names.

## Cross-module secret sharing

When module A consumes module B's database/cache:

- Do not share B's root/admin password.
- B's linking action (`register-consumer`) creates a per-consumer user and
  returns a scoped credential - or an OpenBao path the consumer can read with
  its own token.
- Store the scoped credential in A's 0600 env file, not in Redis.

## Backup, restore, clone

- Back up the token file only if losing it matters; re-provisioning is always
  possible while the module is approved.
- After a restore under a new module ID the approval does not apply: the
  administrator approves the reinstalled module (the UI shows _Reinstalled:
  approve again_).
- A transit key is never deleted, not even on module removal: data encrypted
  with it stays decryptable only while OpenBao's data exists.

## Checklist

- [ ] No secret in Redis, argv, logs, UI output or the journal.
- [ ] 0600 files, idempotent generation, every persisted secret in
      `state-include.conf`.
- [ ] OpenBao: authorization declared, provider discovered, approval pending
      state handled, wrapped token unwrapped once, token renewed.
- [ ] Fallback to a manual token (or cached secret) when OpenBao is sealed.
- [ ] Unlink / revoke on destroy (`try/except`).
