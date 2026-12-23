#!/usr/bin/env bash
# The repository's gate: what CI's dart job runs over the three packages. The grid station runs it
# as a bead's validation plan. The Gas City end-to-end job needs its own tools and stays CI's.
set -euo pipefail
cd "$(dirname "$0")/.."

step() { echo; echo "gate: $*"; }

# The analysis server keeps its plugins' state here in place of the home directory, which the
# station's sandbox refuses it.
export ANALYZER_STATE_LOCATION_OVERRIDE="${TMPDIR:-/tmp}/dart-server"

# The station runs a plan offline first: its package cache already holds what a build resolved.
fetch() { dart pub get --offline >/dev/null 2>&1 || dart pub get; }

for d in cli/dart/decisions_graph cli/dart/decisions grid_assets/decisions_grid_assets; do
  step "$d"
  (cd "$d" && fetch && dart analyze && dart format --output=none --set-exit-if-changed . && dart test)
done
