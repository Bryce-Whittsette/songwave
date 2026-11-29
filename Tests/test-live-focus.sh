#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/songwave-native-focus.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 5 -O -warnings-as-errors "$project/Tests/Support/FocusEvidence.swift" "$project/Tests/LiveFocusHarness.swift" -o "$scratch/check"
if [[ $# -eq 0 ]]; then set -- --self-test "$project/docs/audits/data/native-focus-2026-11-28.jsonl"; fi
"$scratch/check" "$@"
