---
name: ns8-rtc-turn
description: Patterns for building WebRTC, video-conferencing, Matrix homeserver and STUN/TURN signaling modules (modeled on ns8-matrix, ns8-eturnal and ns8-jitsi) - fwadm UDP port ranges, host networking for media, HMAC TURN credential linking, .well-known delegation and one-shot schema upgrades. Use when a module relays real-time media or links to a TURN provider.
---

# NS8 real-time communications (WebRTC, Matrix, Jitsi, TURN)

Read `nethserver-ns8-module` first for the pod basics. The reference modules
are https://github.com/nethserver/ns8-matrix and `ns8-eturnal` (clone them and
read their actions before implementing - the action names below must be
verified against the versions you run, zero-guessing rule). The checkouts
present in a workspace may only be kickstart templates.

## 1. STUN/TURN provider and consumer linking

When building a TURN provider (`ns8-eturnal`) or a consumer (`ns8-matrix`,
Jitsi, Nextcloud Talk, NethVoice):

### Provider side
- Generate a high-entropy `TURN_SHARED_SECRET` in a 0600 file (or OpenBao)
  for eturnal's REST credential API (`secret` option / `eturnalctl
  credentials`), so consumers mint **ephemeral** credentials instead of
  sharing a static password.
- Expose a cluster action `register-turn-consumer` returning:

  ```json
  {
    "turn_uris": ["turn:<host>:3478?transport=udp", "turn:<host>:3478?transport=tcp", "turns:<host>:5349?transport=tcp"],
    "stun_uris": ["stun:<host>:3478"],
    "turn_shared_secret": "<scoped or shared secret>",
    "ttl": 86400
  }
  ```

- Track consumers and refuse removal while linked (or revoke on unlink).

### Consumer side
- **Discover, never hardcode**: read `cluster/module_node` (a hash) for
  `eturnal*` instances, or a service record if eturnal publishes one:

  ```python
  rdb = agent.redis_connect(use_replica=True)
  for module_id, node_id in (rdb.hgetall("cluster/module_node") or {}).items():
      if module_id.startswith("eturnal"):
          ...
  ```

- Offer the installed providers in the UI (`get-configuration`), with a
  manual override for an external TURN server.
- Persist `TURN_URIS`, `STUN_URIS`, `TURN_SHARED_SECRET`, `TURN_TTL` in
  `state/turn.env` (0600, in `state-include.conf`) so a reconfiguration does
  not wipe them. Write them into the app's managed config (Synapse
  `turn_uris` / `turn_shared_secret` / `turn_user_lifetime`, Jitsi
  `TURN_HOST` / `TURN_CREDENTIALS` / `JVB_STUN_SERVERS`).
- Mint short-lived credentials (RFC draft-uberti-behave-turn-rest):

  ```python
  username = f"{int(time.time()) + ttl}:{prefix}"
  password = base64.b64encode(hmac.new(secret.encode(), username.encode(), hashlib.sha1).digest()).decode()
  ```

- `destroy-module`: unlink in `try/except`, remove `turn.env`.

Asset: `assets/register-turn-consumer.py`.

## 2. Host networking and firewall (fwadm)

- Declare the authorization: `--label="org.nethserver.authorizations=... node:fwadm"`.
- Open the needed ports in `configure-module` with
  `agent.add_public_service(MODULE_ID, [...], replace_ports=True)`:
  STUN/TURN `3478/tcp`, `3478/udp`, `5349/tcp`, `5349/udp`, the relay range
  (`49152-65535/udp` or a smaller configured range), JVB `10000/udp`.
  Verify that the firewall accepts the range syntax on your target distros.
- **Media does not go through Traefik.** TURN and the SFU should use
  `--network=host` (with listeners bound to specific addresses) or direct
  published ports: rootless slirp4netns/pasta adds NAT overhead and does not
  preserve source IPs well across large UDP ranges.
- Keep the signaling/web ports on the normal Traefik route.

## 3. Multi-component pods and `.well-known` delegation (Matrix)

- **Split the identity domain from the hostname**: `server_name`
  (`example.com`, the MXID domain) can differ from the homeserver
  (`matrix.example.com`) and the web client (`element.example.com`).
- Serve on the apex domain, with `Access-Control-Allow-Origin: *`:
  - `/.well-known/matrix/server` -> `{"m.server": "<homeserver>:443"}`
  - `/.well-known/matrix/client` -> `{"m.homeserver": {"base_url": "<homeserver>"}}`
  Route `/_matrix` and `/_synapse` on the homeserver hostname to Synapse.
  Optionally publish `_matrix._tcp` with dnshelper (see `ns8-multisite-dns`).
- Bundled sub-apps (Element/Cinny, Jitsi Meet / Element Call, the SFU) are
  dependent units (`BindsTo=matrix.service`) sharing one `configure-module`
  source of truth for JWT/OIDC secrets and TURN credentials. Do not let each
  sub-app regenerate its own secrets.
- Each component gets its own port, volume and state file; scope everything
  by `MODULE_ID`.

## 4. Database/schema upgrades

Synapse (and other stateful homeservers) run schema migrations after a
version bump. Sequence the startup so federation/workers do not race the
migration:

- run the migration in a one-shot unit (`ExecStartPre` or
  `update-module.d/`), bounded and logged;
- start the workers only after it succeeds (`After=`/`Requires=`);
- expose the public Traefik route only after the migration completes;
- keep a pre-migration backup path in the docs.

## 5. TLS for TURN (5349 / TURNS)

Mobile WebRTC clients have historically rejected some Let's Encrypt chains on
`turns:`. Provide a setting to choose between the Traefik-synced ACME
certificate and a custom certificate (for example ZeroSSL) for the TURN TLS
listener, and document how to renew it.

## Checklist

- [ ] TURN provider discovered, never hardcoded; manual override offered.
- [ ] `turn.env` 0600 and backed up; credentials ephemeral (HMAC).
- [ ] `node:fwadm` declared, ports opened, ranges verified.
- [ ] Media on host networking; signaling through Traefik.
- [ ] `.well-known` with CORS on the apex domain.
- [ ] Bundled sub-apps share one configuration source.
- [ ] Migration runs once, before workers and routes.
- [ ] Custom certificate option for `turns:`.
