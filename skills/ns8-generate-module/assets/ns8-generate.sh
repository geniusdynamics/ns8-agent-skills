#!/usr/bin/env bash
#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#
# ns8-generate.sh - run ns8-module-generator on a Compose source.
#
# Usage:
#   ns8-generate.sh --source <file|url|dir> --name <app> [options]
#
# Options:
#   --source S     Compose file, Compose URL, or repository directory
#   --name N       Application/module name (required)
#   --output D     Output directory (default: ./output)
#   --compose F    Compose file name to use inside a directory
#   --generator G  ns8-module-generator binary, or its checkout (go run)
#   --git          Initialize Git and push (needs --username/--token)
#   --org O        GitHub organization for --git
#   --username U   GitHub username for --git
#   --token T      GitHub token for --git
#   --auth A       token (default) or ssh
#   -h, --help     This help
#
set -euo pipefail

SOURCE=""
NAME=""
OUTPUT="./output"
COMPOSE=""
GENERATOR="${NS8_GENERATOR:-ns8-module-generator}"
GIT_INIT=false
ORG=""
USERNAME=""
TOKEN=""
AUTH="token"

usage() {
    sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        --source)    SOURCE="${2:?--source needs a value}"; shift 2 ;;
        --name)      NAME="${2:?--name needs a value}"; shift 2 ;;
        --output)    OUTPUT="${2:?--output needs a value}"; shift 2 ;;
        --compose)   COMPOSE="${2:?--compose needs a value}"; shift 2 ;;
        --generator) GENERATOR="${2:?--generator needs a value}"; shift 2 ;;
        --git)       GIT_INIT=true; shift ;;
        --org)       ORG="${2:?}"; shift 2 ;;
        --username)  USERNAME="${2:?}"; shift 2 ;;
        --token)     TOKEN="${2:?}"; shift 2 ;;
        --auth)      AUTH="${2:?}"; shift 2 ;;
        -h|--help)   usage; exit 0 ;;
        *)           echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [ -z "$SOURCE" ] || [ -z "$NAME" ]; then
    echo "--source and --name are required" >&2
    usage >&2
    exit 2
fi

REMOTE=false
COMPOSE_PATH=""

if [[ "$SOURCE" =~ ^https?:// ]]; then
    REMOTE=true
    COMPOSE_PATH="$SOURCE"
elif [ -d "$SOURCE" ]; then
    candidates=()
    if [ -n "$COMPOSE" ]; then
        candidates+=("$COMPOSE")
    fi
    candidates+=("docker-compose.yml" "docker-compose.yaml" "compose.yaml" "compose.yml")
    for candidate in "${candidates[@]}"; do
        if [ -f "$SOURCE/$candidate" ]; then
            COMPOSE_PATH="$SOURCE/$candidate"
            break
        fi
    done
    if [ -z "$COMPOSE_PATH" ]; then
        echo "no Compose file found in $SOURCE (tried: ${candidates[*]})" >&2
        echo "pass --compose <name> or point --source at the file" >&2
        exit 1
    fi
elif [ -f "$SOURCE" ]; then
    COMPOSE_PATH="$SOURCE"
else
    echo "source not found: $SOURCE" >&2
    exit 1
fi

# Absolute paths: the generator runs from the caller's directory.
case "$COMPOSE_PATH" in
    http*) ;;
    *) COMPOSE_PATH="$(cd "$(dirname "$COMPOSE_PATH")" && pwd)/$(basename "$COMPOSE_PATH")" ;;
esac
mkdir -p "$OUTPUT"
OUTPUT="$(cd "$OUTPUT" && pwd)"

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT
CONFIG="$WORKDIR/config.yaml"

cat > "$CONFIG" <<EOF
dockerComposePath: "$COMPOSE_PATH"
isRemoteDockerCompose: $REMOTE
appName: "$NAME"
outputDir: "$OUTPUT"
appGitInit: $GIT_INIT
githubOrganizationName: "$ORG"
githubUsername: "$USERNAME"
githubToken: "$TOKEN"
gitAuthMethod: "$AUTH"
EOF

echo "Generating $NAME from $COMPOSE_PATH"
echo "  output: $OUTPUT"
if [ "$GIT_INIT" = true ]; then
    echo "  git:    push to ${ORG:-$USERNAME}/$NAME (auth: $AUTH)"
fi

if [ -d "$GENERATOR" ] && [ -f "$GENERATOR/main.go" ]; then
    command -v go >/dev/null 2>&1 || { echo "go is not installed" >&2; exit 1; }
    ( cd "$GENERATOR" && go run main.go --config "$CONFIG" )
elif command -v "$GENERATOR" >/dev/null 2>&1; then
    "$GENERATOR" --config "$CONFIG"
else
    echo "ns8-module-generator not found: install it, put it on PATH, or" >&2
    echo "pass --generator /path/to/ns8-module-generator (binary or checkout)" >&2
    exit 1
fi

echo
echo "Generated module: $OUTPUT/$NAME"
echo "Next:"
echo "  1. review build-images.sh (pinned images, ports, authorizations)"
echo "  2. review the systemd units and state-include.conf"
echo "  3. apply the needed skills (ns8-identity-sso, ns8-secrets-openbao, ...)"
echo "  4. node scripts/ns8-gate.mjs --root \"$OUTPUT/$NAME\" --strict"
