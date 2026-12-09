---
name: ns8-identity-sso
description: Implements NS8 AD/LDAP user domain bindings, native OIDC/OAuth2 integrations (ns8-idp, Keycloak, LemonLDAP::NG, Casdoor, Authentik, Zitadel) and OAuth2-Proxy / trusted-header SSO workarounds for apps that lack native SSO (modeled on ns8-graylog). Use when a module needs directory sign-in, single sign-on, or a proxy in front of a non-native app.
---

# NS8 identity, AD/LDAP and SSO

Three layers. Use as few as the app needs:

1. **Directory sign-in** - the app speaks LDAP/AD: bind an NS8 user domain.
2. **Native OIDC** - the app speaks OIDC: register a client on an NS8 identity provider.
3. **Non-native SSO** - the app has neither (or gates it behind an enterprise
   edition): put `oauth2-proxy` in front and feed the app a trusted header.

## 1. Directory sign-in (AD / LDAP user domain)

The NS8 ldapproxy exposes every user domain on loopback:

```python
from agent.ldapproxy import Ldapproxy
odom = Ldapproxy().get_domain("dp.example.org")
# {'host': '127.0.0.1', 'port': ..., 'schema': 'ad'|'rfc2307',
#  'base_dn': ..., 'bind_dn': ..., 'bind_password': ...,
#  'hidden_users': [...], 'hidden_groups': [...]}
```

Rules:

- **Bind the domain first** in `configure-module`:
  `agent.bind_user_domains([domain])` (authorization
  `cluster:accountconsumer` in `build-images.sh`). Unbind on destroy.
- Never hardcode the bind DN or password: read them from the ldapproxy at
  configure time.
- Attribute mapping:
  - **Active Directory** (`schema == "ad"`): user `sAMAccountName`,
    full name `cn`, mail `mail`, groups `memberOf` (or `member`),
    unique ID `objectGUID`.
  - **OpenLDAP RFC2307** (`schema == "rfc2307"`): user `uid`, full name `cn`,
    mail `mail`, groups `posixGroup` + `memberUid`, unique ID `entryUUID`.
- Apply the app's LDAP settings through its API or config file. If the app
  supports "automatic user creation", set the lowest useful default role.

## 2. Native OIDC / OAuth2 through an NS8 identity provider

Providers advertise their service in Redis; consumers must not hardcode hosts:

```python
rdb = agent.redis_connect(use_replica=True)
providers = agent.list_service_providers(rdb, "oidc", "http")
# each record: module_id, module_uuid, host, issuer_url_prefix, ...
```

The issuer for a realm-based provider is `<issuer_url_prefix><user_domain>`.
Register the client with the provider's standard action:

```python
agent.tasks.run(
    agent_id=f"module/{provider_id}",
    action="register-client",
    data={"domain": domain,
          "redirect_uris": [f"https://{host}/oauth2/callback"],
          "post_logout_redirect_uris": []},
)
```

- Register only against a provider that actually serves the chosen domain, and
  only over HTTPS.
- Store `client_id` / `client_secret` / issuer in a 0600 env file
  (`state/oidc.env`), never in Redis or in the UI output.
- Subscribe to the provider's `service-oidc-changed` event and re-register when
  the issuer or domain changes.
- Use the **exact** issuer returned by the provider: an issuer mismatch is the
  most common OIDC failure.

See `ns8-goauthentik/docs/ns8-sso.md` and `ns8-openbao/docs/directory-login.md`
for the current NS8 contract and its known gaps.

## 3. Non-native SSO: oauth2-proxy + trusted header (`ns8-graylog` pattern)

For apps without OIDC in the open edition (Graylog Open is the reference):

```
Traefik :443 -> 127.0.0.1:<proxy_port> (oauth2-proxy) -> 127.0.0.1:<app_port>
```

1. Run `quay.io/oauth2-proxy/oauth2-proxy` as a systemd user unit in the same
   pod (asset: `assets/oauth2-proxy-sidecar.service`), with
   `--provider=oidc`, the NS8 issuer, `--pass-user-headers=true`,
   `--set-xauthrequest=true`, `--skip-provider-button=true`, and
   `--upstream=http://127.0.0.1:<app_port>`.
2. Traefik routes to the proxy only while SSO is enabled; otherwise directly
   to the app.
3. Configure the app's trusted-header authentication (Graylog:
   `/api/system/authentication/http-header-auth-config`) with the header
   `X-Forwarded-User`, and set the app's trusted proxies to the proxy address
   (`127.0.0.1/32`) so the header cannot be spoofed from elsewhere.
4. Keep an explicit break-glass path: a local admin account, and/or a bypass
   route for `/api/` with token auth. Document it.
5. JIT creation: the app must create or match the user on first header login.
   Graylog matches the header user against its own accounts, so pair SSO with
   directory sign-in (section 1) or document that users must exist first.
6. Logout: the proxy's sign-out and the app's session are separate. Wire both
   and test it; a signed-out IdP user with a live app session is a common bug.

## 4. UI and configuration contract

`get-configuration` returns, at least:

```json
{
  "user_domain": "dp.example.org",
  "user_domains": ["dp.example.org"],
  "sso": {"enabled": true, "provider": "<uuid>", "domain": "dp.example.org"},
  "sso_providers": [{"id": "<uuid>", "module": "idp1", "label": "NS8 IdP", "prefix": "https://...", "domains": ["..."]}]
}
```

Never return client secrets. `configure-module` validates: HTTPS required for
SSO, provider serves the domain, domain exists.

## 5. Checklist

- [ ] Domain bound (and unbound on destroy).
- [ ] LDAP settings applied idempotently, low default role.
- [ ] OIDC client registered once, secret in a 0600 file, event handler present.
- [ ] Proxy only reachable from Traefik; app only reachable from the proxy.
- [ ] Trusted proxies configured; header spoofing test fails.
- [ ] Break-glass admin documented.
- [ ] `get-configuration` returns no secret.
