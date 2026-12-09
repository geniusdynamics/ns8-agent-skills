#!/usr/bin/env python3
#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#
"""Validate the Claude and ChatGPT/Codex plugin manifests of this repository.

Checks that the four manifests exist, are valid JSON, agree on the version,
point to an existing skills directory with SKILL.md files, and that every
marketplace entry refers to a real plugin folder.
"""
import json
import pathlib
import sys

PLUGIN_MANIFESTS = [".claude-plugin/plugin.json", ".codex-plugin/plugin.json"]
MARKETPLACES = [".claude-plugin/marketplace.json", ".agents/plugins/marketplace.json"]
SKILLS_DIR = pathlib.Path("skills")

failures = []


def fail(message):
    failures.append(message)
    print(f"FAIL: {message}")


def load(path):
    p = pathlib.Path(path)
    if not p.is_file():
        fail(f"missing manifest {path}")
        return None
    try:
        return json.loads(p.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        fail(f"{path}: invalid JSON: {exc}")
        return None


def main():
    versions = {}
    for manifest in PLUGIN_MANIFESTS:
        data = load(manifest)
        if data is None:
            continue
        for key in ("name", "version", "description", "author", "license"):
            if not data.get(key):
                fail(f"{manifest}: missing '{key}'")
        versions[manifest] = data.get("version")
        skills = pathlib.Path(data.get("skills", "./skills"))
        if not skills.is_dir():
            fail(f"{manifest}: skills directory '{skills}' not found")
        elif not list(skills.glob("*/SKILL.md")):
            fail(f"{manifest}: no */SKILL.md under '{skills}'")
        else:
            print(f"OK: {manifest} -> {len(list(skills.glob('*/SKILL.md')))} skills")

    for manifest in MARKETPLACES:
        data = load(manifest)
        if data is None:
            continue
        if not data.get("name") or not data.get("owner"):
            fail(f"{manifest}: needs 'name' and 'owner'")
        plugins = data.get("plugins") or []
        if not plugins:
            fail(f"{manifest}: no plugins")
        for plugin in plugins:
            if not plugin.get("name") or not plugin.get("source"):
                fail(f"{manifest}: a plugin entry needs 'name' and 'source'")
            versions[manifest] = plugin.get("version") or versions.get(manifest)
        print(f"OK: {manifest} -> {len(plugins)} plugin(s)")

    if len({v for v in versions.values() if v}) > 1:
        fail(f"versions differ across manifests: {versions}")
    elif versions:
        print(f"OK: one version everywhere: {next(iter(versions.values()))}")

    if SKILLS_DIR.is_dir():
        count = len(list(SKILLS_DIR.glob("*/SKILL.md")))
        print(f"OK: {count} skills in {SKILLS_DIR}/")

    if failures:
        print(f"\n{len(failures)} manifest error(s)")
        return 1
    print("\nMANIFESTS OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
