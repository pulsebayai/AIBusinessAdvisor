#!/usr/bin/env bash
# PreToolUse production gate: logic lives in production-gate.mjs (no jq dependency). No node → block (fail closed).
command -v node >/dev/null 2>&1 || { echo "Production gate: node not found on PATH; failing closed." >&2; exit 2; }
exec node "$(dirname "$0")/production-gate.mjs"
