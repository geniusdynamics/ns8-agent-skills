# ns8-agent-skills

A modular suite of Agent Skills and a deterministic quality gate for building
**production-grade NethServer 8 (NS8) modules** that go beyond a single
container behind Traefik.

Published by **Martin (MrGenius)**.

It complements the official [`NethServer/agents`](https://github.com/NethServer/agents)
skills (`nethserver-ns8-module`, `nethserver-containerfile`, `nethserver-admin`,
`frontend-skills`) and encodes patterns verified against real Genius Dynamics
and NethServer modules: `ns8-graylog`, `ns8-opensearch`, `ns8-openbao`,
`ns8-postgresql`, `ns8-mail`, `ns8-mailcow`, `ns8-postal`, `ns8-erpnext`,
`ns8-goauthentik`, `ns8-zitadel`, `ns8-keycloak`, `ns8-lemonldapng`,
`ns8-genforge`, `ns8-domainmod`, `ns8-warpgate`, `ns8-termix` and others.

## Install

Pick the platform you use.

### Claude Code / Claude Cowork

```bash
/plugin marketplace add geniusdynamics/ns8-agent-skills
/plugin install ns8-agent-skills@geniusdynamics-ns8
```

In Claude Desktop / Cowork, add `https://github.com/geniusdynamics/ns8-agent-skills`
under *Customize > Plugins > Add marketplace* instead.

### ChatGPT / Codex

The repository ships `.codex-plugin/plugin.json` and
`.agents/plugins/marketplace.json` (version 1.0.0):

- **Codex CLI**: `/plugins`, add the `geniusdynamics/ns8-agent-skills`
  GitHub marketplace, install `ns8-agent-skills`.
- **ChatGPT workspaces**: *Admin console > Plugins > Marketplaces > Import
  from GitHub*, enter `geniusdynamics/ns8-agent-skills`, optionally enable
  the daily sync.

> The ChatGPT/Codex manifest layout follows the distribution brief for this
> repository. If OpenAI changes its plugin packaging, compare it with their
> current plugin guide; the `skills/` folder itself follows the open SKILL.md
> standard and keeps working through the CLI below.

### Cross-agent CLI (works everywhere, including Cursor, Gemini CLI, OpenCode)

```bash
npx skills add geniusdynamics/ns8-agent-skills -g -y
```

Pair it with the official NethServer baseline skills:

```bash
npx skills add NethServer/agents -g -y
```

### Release archives

Each GitHub Release attaches `.zip` bundles built by
`.github/workflows/release-plugin.yml`:

- `ns8-agent-skills-claude-plugin.zip` (Claude manifest + skills),
- `ns8-agent-skills-codex-plugin.zip` (ChatGPT/Codex manifests + skills),
- `ns8-agent-skills-universal-plugin.zip` (both),
for manual upload where the platform accepts a file.

### Manual installation

Copy (or link) the `skills/*` folders into your agent's skills directory:

| Agent | User-level skills directory |
| :--- | :--- |
| Claude Code | `~/.claude/skills/` |
| Cursor | `~/.cursor/skills/` |
| Codex | `~/.codex/skills/` |
| Gemini CLI | `~/.gemini/skills/` |
| OpenCode | `~/.config/opencode/skills/` |
| Universal / shared | `~/.agents/skills/` |

## Generate a new module

The `ns8-generate-module` skill drives
[`ns8-module-generator`](https://github.com/geniusdynamics/ns8-module-generator):
it takes a Compose file (pasted or URL) or a repository, scaffolds the module,
then applies the sub-skills you asked for.

Example prompt:

> Generate an NS8 module for **ABC** from **https://github.com/example/abc**
> with `ns8-generate-module`.
> - Web port `8080`, public host `abc.example.org`
> - Directory login: **yes**, NS8 domain `dp.example.org`
> - SSO: **no**
> - Needs: metrics and Graylog log shipping
> - Then run the quality gate and show me the generated tree.

Variants:

> ... LDAP: no, SSO: yes through `ns8-idp` with OIDC ...
>
> ... It is a mail relay: announce it as an NS8 mail provider ...
>
> ... Multi-site: three domains, manage their DNS with `dnshelper` ...
>
> ... Here is the `docker-compose.yml`: <paste>. No LDAP, no SSO.

If a flag is left out, the agent asks once - or defaults to no LDAP, no SSO
and no mail provider, and says so.

## Skill architecture (progressive disclosure)

`ns8-advanced-module` is the router: it audits the target app, scans the local
NS8 reference modules (`docs/` and `imageroot/`) and loads only the domain
sub-skills the module needs.

| Skill | Scope | Primary references |
| :--- | :--- | :--- |
| **`ns8-advanced-module`** | Router: discovery protocol, zero-guessing introspection, routing matrix, definition of done | all modules |
| **`ns8-generate-module`** | Scaffold a first module from a Compose file, URL or repository with `ns8-module-generator`, then route the requested features | `ns8-module-generator`, `ns8-generator-module-template` |
| **`ns8-identity-sso`** | AD/LDAP domain binding, native OIDC through an NS8 IdP, `oauth2-proxy` + trusted-header SSO for non-native apps | `ns8-graylog`, `ns8-goauthentik`, `ns8-zitadel`, `ns8-openbao` |
| **`ns8-secrets-openbao`** | 0600 secret hygiene, OpenBao client provisioning (wrapped tokens, KV v2, groups, transit), runtime injection for apps that cannot read OpenBao | `ns8-openbao` |
| **`ns8-clustering-dependencies`** | WireGuard mesh binding, service records and events, consumer/provider linking, multi-instance separation of concerns | `ns8-opensearch`, `ns8-postgresql`, `ns8-openbao`, `ns8-mail` |
| **`ns8-multisite-dns`** | Deterministic per-domain Traefik routes, site states (active/suspended/stopped), IP allowlists, `dnshelper` records | `ns8-erpnext`, `ns8-wikijs`, `ns8-dnshelper` |
| **`ns8-mail-ecosystems`** | Mail provider announcement (`srv/tcp/submission` + `imap`), per-consumer credentials, MTA queue/DKIM/port rules | `ns8-mail`, `ns8-kumomta`, `ns8-carbonio-ce`, `ns8-postal`, `ns8-mailcow` |
| **`ns8-observability-logs`** | Prometheus `/metrics` registration with `ns8-metrics`, GELF/syslog shipping to `ns8-graylog`, bulk logs to `ns8-opensearch` | `ns8-metrics`, `ns8-graylog`, `ns8-opensearch` |
| **`ns8-repo-publisher`** | QEMU Robot E2E testing and monitoring, Weblate i18n, publishing to `ns8-genforge`, `ns8-nethforge` or a custom `ns8-repomd` repo | `ns8-genforge`, `ns8-nethforge` |
| **`ns8-module-update`** | Inventory a module's images, compare pinned tags with upstream releases, judge NS8 core and cross-module compatibility, plan database migrations, triage CVEs from GenForge and ns8-cveScan with or without an SBOM; update on `dev` and promote by PR | `ns8-genforge`, `ns8-cveScan` |
| **`ns8-ui-frontend`** | Vue + Carbon Settings/Status pages, `ns8-ui-lib` API layer, validation error mapping, i18n | `ns8-ui-lib`, `ns8-new-ui-starter-kit`, `ns8-graylog` |
| **`ns8-lifecycle-backup`** | Action lifecycle, `state-include.conf`, database dumps, restore/clone hooks, update migrations | `ns8-graylog`, `ns8-opensearch` |
| **`ns8-rtc-turn`** | WebRTC/Matrix/Jitsi pods, STUN/TURN linking with HMAC credentials, `fwadm` UDP ranges, `.well-known` delegation | `ns8-matrix`, `ns8-eturnal`, `ns8-jitsi` |

Each skill is a folder with `SKILL.md` and, where useful, `references/` and
`assets/` (systemd units, Python helpers, Vector config, Robot suites, CI
workflows).

## Quality gate

`scripts/ns8-gate.mjs` is a zero-dependency Node.js (>= 18) auditor for any NS8
module repository:

```bash
# Standard: blocks on errors, reports warnings
node scripts/ns8-gate.mjs --root /path/to/ns8-module

# Strict release check: every warning is an error
node scripts/ns8-gate.mjs --root /path/to/ns8-module --strict
```

It checks:

1. **Lifecycle and structure**: `build-images.sh`,
   `imageroot/etc/state-include.conf`, restore/destroy hooks, `docs/`,
   `README.md`.
2. **Images and labels**: no `:latest`, `org.nethserver.images`,
   `org.nethserver.authorizations`, `org.nethserver.rootfull`.
3. **Software Center metadata**: `metadata.json` (root or `ui/public/`),
   required fields, `description.en`, authors, docs URLs, and the optional
   logo/screenshots when they are present.
4. **QEMU test coverage**: `tests/*.robot` exercises `add-module`,
   `configure-module`, removal and backup/restore.
5. **Security**: no secret in Redis (`rdb.set`, `agent.set_env`), no secret in
   `ExecStart` arguments, no `sudo` in rootless actions.

Use it locally and in CI; see `skills/ns8-repo-publisher/assets/publish-module.yml`.

## QEMU CI conventions

- The NS8 CI runs the Robot suite inside a QEMU VM on rocky9 and debian13.
- For a brand-new module, `workflow_run` uses the workflow file of the
  **default branch**: dispatch the test on your branch
  (`gh workflow run "Test module on QEMU" --ref <branch>`).
- Watch with `gh run watch <id> --exit-status`; a GitHub API hiccup can
  interrupt the watch, so re-read the run instead of assuming a failure.
- Always upload `journalctl`, `podman ps -a`, `podman logs` and the Robot
  report as artifacts on failure (the template does it for you).

## Updating this skill repository

The files under `skills/` and `scripts/` are the source of truth. The standalone
scaffold script `init-ns8-skills-repo.sh` (kept next to the builder workspace,
in `ns8-moduleskill-builder/`) embeds a copy of every file, so it must be
regenerated after any change or it goes stale.

```bash
# 1. edit the skill files here, then run the repository self-check
bash scripts/check-skills.sh

# 2. regenerate the standalone scaffold script from this repo
python3 ../ns8-moduleskill-builder/build-init-script.py . ../ns8-moduleskill-builder/init-ns8-skills-repo.sh

# 3. prove the script reproduces this repo exactly (also done by check-skills.sh)
INIT_SCRIPT=../ns8-moduleskill-builder/init-ns8-skills-repo.sh bash scripts/check-skills.sh
```

`scripts/check-skills.sh` validates the `SKILL.md` frontmatter (name = folder),
the JS gate, every Python/Shell/YAML asset, the Robot suites (dry run) and, when
the scaffold script is available, that it reproduces the repository.

### Adding a skill

1. `mkdir -p skills/ns8-<name>/{references,assets}`.
2. Write `skills/ns8-<name>/SKILL.md` with the frontmatter:

   ```yaml
   ---
   name: ns8-<name>
   description: One or two sentences: what it does and when to use it.
   ---
   ```

3. Add the supporting `references/` and `assets/` files.
4. Add a row to the skill table above and to the routing matrix in
   `skills/ns8-advanced-module/SKILL.md`.
5. Regenerate the scaffold script (step 2 above).

### Validating a module

```bash
node scripts/ns8-gate.mjs --root ../ns8-myapp          # errors block, warnings reported
node scripts/ns8-gate.mjs --root ../ns8-myapp --strict # release: warnings block too
```

### What CI runs

`.github/workflows/check-skills.yml` runs `scripts/check-skills.sh` on every
push and pull request (it installs PyYAML, Robot Framework and SSHLibrary).

## Repository layout

```text
ns8-agent-skills/
├── README.md
├── LICENSE
├── .claude-plugin/        # Claude plugin + marketplace manifests
├── .codex-plugin/         # ChatGPT / Codex plugin manifest
├── .agents/plugins/       # ChatGPT / Codex marketplace catalog
├── scripts/
│   ├── ns8-gate.mjs
│   └── check-skills.sh
└── skills/
    ├── ns8-advanced-module/
    │   ├── SKILL.md
    │   └── references/
    │       ├── cli-introspection.md
    │       ├── reference-modules.md
    │       └── pitfalls.md
    ├── ns8-generate-module/
    │   ├── SKILL.md
    │   └── assets/ns8-generate.sh
    ├── ns8-identity-sso/
    │   ├── SKILL.md
    │   └── assets/oauth2-proxy-sidecar.service
    ├── ns8-secrets-openbao/
    │   ├── SKILL.md
    │   └── assets/fetch-bao-secrets.py
    ├── ns8-clustering-dependencies/
    │   ├── SKILL.md
    │   └── assets/register-dependency.py
    ├── ns8-multisite-dns/
    │   ├── SKILL.md
    │   └── assets/
    │       ├── sync_routes.py
    │       └── suspend_site.py
    ├── ns8-mail-ecosystems/
    │   └── SKILL.md
    ├── ns8-observability-logs/
    │   ├── SKILL.md
    │   └── assets/vector-forwarder.toml
    ├── ns8-repo-publisher/
    │   ├── SKILL.md
    │   ├── references/
    │   │   └── robot-patterns.md
    │   └── assets/
    │       ├── publish-module.yml
    │       ├── sbom-trivy.yml
    │       ├── test-module.robot
    │       └── test-module.sh
    ├── ns8-ui-frontend/
    │   └── SKILL.md
    ├── ns8-module-update/
    │   ├── SKILL.md
    │   ├── references/
    │   │   ├── cve-and-sbom.md
    │   │   └── database-upgrades.md
    │   └── assets/
    │       ├── assessment-report.md
    │       └── check-image-refs.py
    ├── ns8-lifecycle-backup/
    │   └── SKILL.md
    └── ns8-rtc-turn/
        ├── SKILL.md
        └── assets/
            └── register-turn-consumer.py
```

## Community and discussions

Questions, feedback and pattern contributions are welcome in the NethServer
community thread:

- [Advanced Modules Skills and plugins for NethServer 8 Module development](https://community.nethserver.org/t/advanced-modules-skills-and-plugins-for-nethserver-8-module-development/29874)

Open a [GitHub issue](https://github.com/geniusdynamics/ns8-agent-skills/issues)
for a bug or a concrete correction (with the module and file you verified it
against).

## License

MIT - see [LICENSE](LICENSE).
