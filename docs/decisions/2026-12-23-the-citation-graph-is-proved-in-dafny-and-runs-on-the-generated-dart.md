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
  slug: "the-citation-graph-is-proved-in-dafny-and-runs-on-the-generated-dart"
  surfaces:
    - "cli/dart/decisions_graph/**"
    - "cli/dart/decisions/lib/src/graph.dart"
    - "tool/generate_graph.sh"
    - "cli/dart/decisions/test/support/reference_graph.dart"
    - ".fvmrc"
  obsoletes: []
  updates:
    - "decisions-pins-its-sdk-with-fvm-and-ci-runs-the-same-dart"
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# The citation graph is proved in Dafny, and runs on the Dart generated from that spec

## Context and Problem Statement

The citation graph in `lib/src/graph.dart` resolves references, builds edges and computes an
entry's force, and it finds the cycles of `obsoletes` edges that lint reports. It was hand-written
and held by unit tests. `memento-engineering/dafny_dart` is a Dart backend for Dafny: Dafny proves
a spec, and the backend writes plain Dart from it.

## Considered Options

* Keep the hand-written graph.
* Depend on a generated package whose spec lives in the translator's repository.
* Keep the spec in this repository, inside the `decisions` package.
* Keep the spec in this repository, in a package of its own.

## Decision Outcome

**The citation graph is a package of its own, `cli/dart/decisions_graph`: a Dafny spec with the
proofs of its rules, and the Dart generated from it. `DecisionGraph` in the `decisions` package
runs on it, behind an adapter that keeps that package's public API.**

1. **The spec lives in this repository,** because its rules are this repository's. A change to
   how references resolve, how edges are built, what force an entry has or how cycles are found is
   made in `spec/DecisionGraph.dfy` and its proofs, never in the generated file.
2. **`decisions_graph` holds nothing hand-written but its library file, an example and a few
   example tests.** The tests and mutation runs of `decisions` so cover hand-written code only.
   `decisions` depends on the package by path.
3. **The generated Dart is committed** as `lib/src/decision_graph.g.dart`. `tool/generate_graph.sh`
   proves the spec and regenerates it, and CI's `verified_graph` job fails when the committed file
   differs.
4. **One pinned commit of `dafny_dart` gives both the translator and the runtime library.**
   `decisions_graph` depends on `dafny_values` by git reference, and the script takes the
   translator from the same commit.
5. **Both packages require Dart 3.13,** because the generated Dart does.
6. **The SDK pin moves to Flutter 3.50.3, whose Dart is 3.14.3.** The Dart of the earlier pin,
   3.12.2, cannot build the generated code. `.fvmrc`, every workflow and the format move in this
   one change, as `decisions#decisions-pins-its-sdk-with-fvm-and-ci-runs-the-same-dart` requires. 3.50.3 is the Flutter that grid pins.
7. **Parsing stays hand-written** in `decisions`. Reading files, YAML, statuses and the `#`
   reference syntax is Dart; the generated code starts from parsed entries.
8. **The hand-written graph stays as a test-only reference** in `decisions`,
   `test/support/reference_graph.dart`. `test/graph_agreement_test.dart` compares the two on the
   repository's registers and on random graphs.

The second option was rejected because a reviewer here could not see what is proved, and a change
to this repository's rules would have been a commit in another one. The third was rejected because
it puts generated code inside the package whose tests and mutation runs are about hand-written
code.

### Consequences

* Good, because the rules of resolution, edges, force and the cycle search are proved for every
  input, not only for the tested ones.
* Good, because without a cycle of `obsoletes` edges every superseded entry provably leads to one
  that is not superseded.
* Bad, because every user who runs the tool from source needs Dart 3.13 or later, and a station
  host needs Flutter 3.50.3 installed.
* Bad, because a graph change now needs Dafny, and a maintainer who can read and repair a proof.
* Bad, because the gate cannot see a stale generated file: only the CI job has Dafny.
* Bad, because the repository has a third package to resolve and gate.
* Bad, because building a very large register is slower: the generated map copies on each
  addition. Registers of a few hundred entries are unaffected.
* Bad, because the translator and the runtime library are trusted, not proved.

### Confirmation

`tool/gate.sh` passes, with `test/graph_agreement_test.dart` in it, and CI's `verified_graph` job
is green.
