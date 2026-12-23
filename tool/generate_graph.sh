#!/usr/bin/env bash
# Regenerates cli/dart/decisions_graph/lib/src/decision_graph.g.dart from spec/DecisionGraph.dfy in
# the same package. Dafny proves the spec first, and a failed proof leaves no generated file.
#
#   tool/generate_graph.sh               prove and regenerate
#   tool/generate_graph.sh --print-ref   print the pinned dafny_dart commit and stop
#   tool/generate_graph.sh --any-commit  use the DAFNY_DART checkout as it is
#
# The translator is https://github.com/memento-engineering/dafny_dart at the commit that
# cli/dart/decisions_graph/pubspec.yaml pins for dafny_values, so the generated code and the library it
# imports come from one commit. Without DAFNY_DART the script fetches that commit into
# .tools/dafny_dart (gitignored) and lets it download its own Dafny, .NET SDK and Dart SDK, some
# hundreds of megabytes, once. With DAFNY_DART it uses that checkout, and refuses one at another
# commit unless --any-commit is given: that is how a translator change is tried before a new pin.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
package="$root/cli/dart/decisions_graph"
repository=https://github.com/memento-engineering/dafny_dart.git

ref="$(sed -n '/^  dafny_values:/,/^  [a-z_]*: /s/^ *ref: *\([0-9a-f]\{40\}\) *$/\1/p' "$package/pubspec.yaml")"
if [ "${#ref}" -ne 40 ]; then
  echo "generate_graph: pubspec.yaml pins no dafny_dart commit for dafny_values" >&2
  exit 1
fi

any_commit=false
case "${1:-}" in
  --print-ref) echo "$ref"; exit 0 ;;
  --any-commit) any_commit=true ;;
  '') ;;
  *) echo "generate_graph: unknown argument '$1'" >&2; exit 2 ;;
esac

if [ -n "${DAFNY_DART:-}" ]; then
  translator="$(cd "$DAFNY_DART" && pwd)"
  at="$(git -C "$translator" rev-parse HEAD)"
  if [ "$at" != "$ref" ] && [ "$any_commit" = false ]; then
    echo "generate_graph: $translator is at $at, and pubspec.yaml pins $ref." >&2
    echo "Check that commit out, or pass --any-commit to try this translator." >&2
    exit 1
  fi
else
  translator="$root/.tools/dafny_dart"
  mkdir -p "$translator"
  [ -d "$translator/.git" ] || git -C "$translator" init --quiet
  if [ "$(git -C "$translator" rev-parse --quiet --verify HEAD || true)" != "$ref" ]; then
    git -C "$translator" fetch --quiet --depth 1 "$repository" "$ref"
    git -C "$translator" checkout --quiet --detach FETCH_HEAD
  fi
fi

"$translator/tool/bootstrap.sh"
"$translator/tool/build.sh"
"$translator/tool/translate.sh" \
  "$package/spec/DecisionGraph.dfy" "$package/lib/src/decision_graph.g"
