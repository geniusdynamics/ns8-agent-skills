# Contributing to ns8-agent-skills

Thanks for improving the suite. These skills are read by AI agents while they
build NethServer 8 modules, so clarity and accuracy matter more than volume.

## Ground rules

- **Verify before you claim.** Every command, action name or API in a skill
  must come from a real module, the NS8 core docs or a running system. Unknown
  contracts are marked as such ("inspect its validate-input.json first"), not
  invented.
- **Prefer the local corpus.** If a reference module is cloned, read its
  `docs/` first, then its `imageroot/`. Say which revision you checked when a
  contract may change.
- **No secrets, no customer data** in examples. Use `.test` hostnames and
  obviously fake credentials.
- **Keep skills focused.** One concern per skill; cross-reference another skill
  instead of duplicating it.
- **Reference the official skills.** `NethServer/agents` remains the baseline:
  link to it, do not re-teach it.

## Layout

```
skills/<skill-name>/
├── SKILL.md          # frontmatter + the instructions
├── references/       # long-form knowledge loaded on demand
└── assets/           # code templates (valid, runnable when possible)
scripts/
├── ns8-gate.mjs      # audits NS8 module repositories
└── check-skills.sh   # audits THIS repository
```

`SKILL.md` frontmatter:

```yaml
---
name: ns8-my-skill          # must equal the folder name
description: What it does and when to use it (the router matches on this).
---
```

## Workflow

1. Edit or add files.
2. Run the self-check: `bash scripts/check-skills.sh`.
3. If you changed the tree, regenerate the standalone scaffold script:
   `python3 ../ns8-moduleskill-builder/build-init-script.py . ../ns8-moduleskill-builder/init-ns8-skills-repo.sh`
   and re-run the check (it verifies the script reproduces the repo).
4. Update `README.md` (skill table, layout) and the routing matrix in
   `skills/ns8-advanced-module/SKILL.md` when the skill list changes.
5. Commit both the skill change and the regenerated script.

## Adding a new skill

Pick a concern that is not covered yet, for example:

- a specific provider integration (a database, a search engine, an IdP),
- a lifecycle concern (upgrades across major versions, cloning),
- a UI pattern (a site table, a task progress view),
- an operational concern (troubleshooting a class of failures).

Create `skills/ns8-<concern>/SKILL.md`, add `references/` and `assets/` as
needed, register it in the router, and regenerate the scaffold.

## Quality bar for assets

- Python: valid syntax, imports `agent` only when running inside a module,
  `os.chmod(..., 0o600)` for secrets.
- Shell: `bash -n` clean, `set -euo pipefail`.
- YAML: parses, and GitHub Actions keys are correct.
- Robot: dry-run clean; never `%{...}` in a command (escape as `\%{...}`).
- systemd units: complete `[Unit] [Service] [Install]`, no secret in
  `ExecStart` arguments.

## Reporting a mistake

Open an issue with the skill name, the wrong claim, and the evidence (module,
file, version). A correction with a source beats a rewrite.
