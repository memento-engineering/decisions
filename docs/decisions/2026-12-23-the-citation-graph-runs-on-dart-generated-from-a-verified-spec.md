---
status: accepted
date: 2026-12-23
decision-makers:
  - "Nico Spencer"
  - "agent"
consulted: []
informed: []
register:
  spec: 1
  slug: "the-citation-graph-runs-on-dart-generated-from-a-verified-spec"
  surfaces:
    - "cli/dart/decisions/lib/src/graph.dart"
    - "cli/dart/decisions/pubspec.yaml"
    - "cli/dart/decisions/test/support/reference_graph.dart"
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# The citation graph runs on Dart generated from a verified spec

## Context and Problem Statement

The citation graph in `lib/src/graph.dart` resolves references, builds edges and computes an
entry's force, and it finds the cycles of `obsoletes` edges that lint reports. It was hand-written
and held by unit tests. The `dafny_dart` repository now holds a Dafny spec of the same graph with
proofs of its rules, and Dart generated from that spec.

## Considered Options

* Keep the hand-written graph.
* Run the graph on the generated Dart, behind the existing public API.

## Decision Outcome

**`DecisionGraph` runs on the Dart generated from the verified spec in
`memento-engineering/dafny_dart`, behind an adapter that keeps this package's public API.**

1. **The dependency is a git reference pinned to a commit.** The generated package is not on
   pub.dev.
2. **The package requires Dart 3.13,** because the generated Dart does. The workflows pin Dart
   3.14.5.
3. **Parsing stays here.** Reading files, YAML, statuses and the `#` reference syntax is
   hand-written Dart; the generated code starts from parsed entries.
4. **The hand-written graph stays as a test-only reference,**
   `test/support/reference_graph.dart`. `test/graph_agreement_test.dart` compares the two on the
   repository's registers and on random graphs.
5. **A change to graph behaviour is made in the spec** and regenerated, never in the generated
   file.

### Consequences

* Good, because the rules of resolution, edges, force and the cycle search are proved for every
  input, not only for the tested ones.
* Good, because without a cycle of `obsoletes` edges every superseded entry provably leads to one
  that is not superseded.
* Bad, because every user who runs the tool from source needs Dart 3.13 or later.
* Bad, because a graph change now needs the Dafny toolchain and a second repository.
* Bad, because building a very large register is slower: the generated map copies on each
  addition. Registers of a few hundred entries are unaffected.
* Bad, because the translator and the runtime library are trusted, not proved.

### Confirmation

`tool/gate.sh` passes, with `test/graph_agreement_test.dart` in it.
