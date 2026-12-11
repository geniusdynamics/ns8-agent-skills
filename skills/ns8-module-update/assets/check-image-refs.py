#!/usr/bin/env python3
#
# Copyright (C) 2026 Genius Dynamics
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""Flag image references without a registry prefix in build-images.sh.

Podman applies short-name resolution to names like library/postgres, and in
the non-interactive module environment it refuses to pull them:

    short-name resolution enforced but cannot prompt without a TTY

so every reference in org.nethserver.images must keep its registry
(docker.io, ghcr.io, quay.io, ...). The usual cause is writing a catalog
repository name (library/postgres) instead of replacing only the tag of the
existing reference (docker.io/postgres:17.12-alpine).

usage: check-image-refs.py <module-repo>...
Exit code 1 when a short name is found.
"""

import re
import sys
from pathlib import Path

LABEL = re.compile(r'org\.nethserver\.images=([^"\\]+)')


def image_refs(text):
    found = LABEL.search(text)
    return found.group(1).split() if found else []


def is_short(ref):
    if "$" in ref or "@" in ref:
        return False
    first = ref.split("/")[0]
    return "." not in first and first != "localhost"


def main():
    bad = False
    for arg in sys.argv[1:]:
        path = Path(arg) / "build-images.sh"
        if not path.is_file():
            print(f"{arg}: no build-images.sh")
            bad = True
            continue
        for ref in image_refs(path.read_text(encoding="utf-8")):
            if is_short(ref):
                print(f"{path}: short image name, add the registry: {ref}")
                bad = True
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
