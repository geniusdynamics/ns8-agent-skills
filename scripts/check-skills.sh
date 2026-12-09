#!/usr/bin/env bash
#
# Self-check of the ns8-agent-skills repository.
#
# Validates the skill frontmatter and the syntax of every embedded asset, and
# (when INIT_SCRIPT is available) that the standalone scaffold script still
# reproduces this repository exactly.
#
# Usage:
#   bash scripts/check-skills.sh
#   INIT_SCRIPT=../ns8-moduleskill-builder/init-ns8-skills-repo.sh bash scripts/check-skills.sh
#
set -euo pipefail

cd "$(dirname "$0")/.."
fail=0
note() { printf '%s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; fail=1; }

# 1. Frontmatter of every skill
for f in skills/*/SKILL.md; do
    dir=$(basename "$(dirname "$f")")
    name=$(sed -n 's/^name: //p' "$f" | head -1)
    desc=$(grep -c '^description: ' "$f" || true)
    [ "$(head -1 "$f")" = "---" ] || bad "$f: no frontmatter"
    [ "$name" = "$dir" ] || bad "$f: name '$name' != folder '$dir'"
    [ "$desc" = "1" ] || bad "$f: description count $desc"
    note "ok: $f"
done

# 1a. The frontmatter must be valid YAML, not just look right: an unquoted
# ':' inside the description breaks the parser of the agents that load it.
if python3 -c 'import yaml' 2>/dev/null; then
    python3 - <<'PY' || fail=1
import pathlib, sys, yaml
failed = False
for p in sorted(pathlib.Path("skills").glob("*/SKILL.md")):
    text = p.read_text(encoding="utf-8")
    parts = text.split("---", 2)
    if len(parts) < 3 or parts[0].strip():
        print(f"FAIL: {p}: frontmatter is not delimited by ---")
        failed = True
        continue
    try:
        data = yaml.safe_load(parts[1])
    except yaml.YAMLError as exc:
        print(f"FAIL: {p}: invalid YAML frontmatter: {str(exc).splitlines()[0]}")
        failed = True
        continue
    if not isinstance(data, dict) or not data.get("name") or not data.get("description"):
        print(f"FAIL: {p}: frontmatter needs a name and a description")
        failed = True
    else:
        print(f"ok: {p} frontmatter is valid YAML")
if failed:
    sys.exit(1)
PY
else
    note "skip: PyYAML not found, frontmatter only checked textually"
fi

# 1b. Plugin manifests (Claude, ChatGPT/Codex)
if command -v python3 >/dev/null 2>&1; then
    python3 scripts/check-manifests.py
fi

# 2. JavaScript
if command -v node >/dev/null 2>&1; then
    node --check scripts/ns8-gate.mjs && note "ok: scripts/ns8-gate.mjs"
else
    note "skip: node not found"
fi

# 3. Python assets (compiled in memory, no __pycache__)
if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY' || fail=1
import pathlib
for p in sorted(pathlib.Path("skills").rglob("*.py")):
    compile(p.read_text(encoding="utf-8"), str(p), "exec")
    print(f"ok: {p}")
PY
else
    note "skip: python3 not found"
fi

# 4. Shell assets
while IFS= read -r f; do
    bash -n "$f" && note "ok: $f"
done < <(find skills -name '*.sh' -type f)

# 5. YAML assets
if python3 -c 'import yaml' 2>/dev/null; then
    python3 - <<'PY' || fail=1
import pathlib, yaml
paths = sorted(pathlib.Path("skills").rglob("*.yml")) + sorted(pathlib.Path(".github/workflows").glob("*.yml"))
for p in paths:
    yaml.safe_load(p.read_text(encoding="utf-8"))
    print(f"ok: {p}")
PY
elif command -v ruby >/dev/null 2>&1; then
    while IFS= read -r f; do
        ruby -ryaml -e 'YAML.load_file(ARGV[0])' "$f" && note "ok: $f"
    done < <(find skills -name '*.yml' -type f)
else
    note "skip: no YAML parser (install PyYAML)"
fi

# 6. Robot suites (dry run needs robotframework + SSHLibrary)
if command -v robot >/dev/null 2>&1; then
    while IFS= read -r f; do
        if robot --dryrun --output NONE --report NONE --log NONE "$f" >/dev/null 2>&1; then
            note "ok: $f"
        else
            bad "$f: robot dry run"
        fi
    done < <(find skills -name '*.robot' -type f)
else
    note "skip: robot not found"
fi

# 7. Is the standalone scaffold script still in sync?
INIT_SCRIPT="${INIT_SCRIPT:-}"
if [ -z "$INIT_SCRIPT" ] && [ -x ../ns8-moduleskill-builder/init-ns8-skills-repo.sh ]; then
    INIT_SCRIPT=../ns8-moduleskill-builder/init-ns8-skills-repo.sh
fi
if [ -n "$INIT_SCRIPT" ] && [ -x "$INIT_SCRIPT" ]; then
    case "$INIT_SCRIPT" in
        /*) init_cmd="$INIT_SCRIPT" ;;
        *) init_cmd="$PWD/$INIT_SCRIPT" ;;
    esac
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    ( cd "$tmp" && "$init_cmd" ns8-agent-skills >/dev/null 2>&1 )
    find "$tmp/ns8-agent-skills" -name __pycache__ -type d -exec rm -rf {} + 2>/dev/null || true
    if diff -r --exclude=.git --exclude=LICENSE . "$tmp/ns8-agent-skills" >/dev/null; then
        note "ok: $INIT_SCRIPT reproduces this repository"
    else
        bad "$INIT_SCRIPT is out of date: regenerate it (see README)"
    fi
else
    note "skip: init script not found (set INIT_SCRIPT=...)"
fi

[ "$fail" = 0 ] && note "ALL CHECKS PASSED" || { note "CHECKS FAILED"; exit 1; }
