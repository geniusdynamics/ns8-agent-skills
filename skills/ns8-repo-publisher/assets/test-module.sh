#!/usr/bin/env bash
#
# Run the Robot Framework E2E suite against an NS8 node.
#
# Usage: ./test-module.sh <ghcr.io/org/module:tag> [robot-file]
#
set -euo pipefail

IMAGE_URL="${1:?Usage: $0 <ghcr.io/org/module:tag> [robot-file]}"
ROBOT_FILE="${2:-tests/test-module.robot}"
SSH_HOST="${SSH_HOST:-127.0.0.1}"
SSH_PORT="${SSH_PORT:-2222}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_rsa}"
OUTPUT_DIR="${OUTPUT_DIR:-tests/output}"

mkdir -p "${OUTPUT_DIR}"

echo "Running ${ROBOT_FILE} against ${IMAGE_URL} (${SSH_HOST}:${SSH_PORT})..."

robot \
  --outputdir "${OUTPUT_DIR}" \
  --loglevel INFO \
  --variable "IMAGE_URL:${IMAGE_URL}" \
  --variable "SSH_HOST:${SSH_HOST}" \
  --variable "SSH_PORT:${SSH_PORT}" \
  --variable "SSH_KEY:${SSH_KEY}" \
  "${ROBOT_FILE}"
