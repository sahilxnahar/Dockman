#!/usr/bin/env bash
# Off-screen self-test: renders feature views to PNGs and runs the logic checks without
# showing a window, taking focus, or touching the live Dockman / macOS Dock.
#
# Usage: ./scripts/selftest.sh [outdir]   (default build/selftest)
# Exit status is the self-test's: 0 when every check passes, 1 otherwise.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="${1:-build/selftest}"
BIN="build/Dockman.app/Contents/MacOS/dockman"

# Build only when the app is missing or any source is newer than it.
if [ ! -x "$BIN" ] || [ -n "$(find Sources Package.swift -newer "$BIN" -print -quit)" ]; then
  ./scripts/make-app.sh
fi

rm -rf "$OUT"
status=0
"$BIN" --selftest "$OUT" || status=$?
cat "$OUT/report.txt"
exit "$status"
