---
status: accepted
date: 2026-12-23
decision-makers:
  - "Nico Spencer"
consulted: []
informed: []
register:
  spec: 1
  slug: "decisions-pins-its-sdk-with-fvm-and-ci-runs-the-same-dart"
  surfaces:
    - ".fvmrc"
    - ".github/workflows/ci.yaml"
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by:
    - the-citation-graph-is-proved-in-dafny-and-runs-on-the-generated-dart
  bead: "dec-p6v"
  legacy-id: null
---

# decisions pins its SDK with fvm, and CI runs the same Dart

## Context and Problem Statement

Nothing in this repository named the SDK a host builds it with. A grid station built and validated
it on whatever Dart and Flutter came first on that host's `PATH`. The `dart` job of
`.github/workflows/ci.yaml`, which judges every pull request, ran on the stable Dart of the day,
while every other job that sets up a Dart already named 3.12.2. A host could therefore judge the
tree by one SDK and CI by another, and a new stable Dart could fail a pull request on its own.

A host whose first `dart` and `flutter` belong to two Flutters fails outright: on 2026-12-23
butane_flutter's gate failed in package resolution that way. A station runs a repository's builds
and validation plans on the Dart SDK of the Flutter its `.fvmrc` names, per
`grid#a-substations-build-and-validation-plans-run-on-the-dart-sdk-its-fvmrc-pins`, so a pin at the
root closes the gap here. On 2026-12-21 Nico Spencer ruled that the repositories pin their SDK with
fvm (`grid#grid-pins-its-sdk-with-fvm-and-ci-runs-the-same-dart`). On 2026-12-23 the ruling for this
repository followed: it pins the version it runs on today, before any upgrade.

## Decision Outcome

**decisions pins its SDK with fvm at Flutter 3.44.8, and CI runs the Dart that Flutter carries,
3.12.2** (Nico Spencer's ruling, 2026-12-23).

1. **The pin is one file at the repository root.** `.fvmrc` names the Flutter that every build and
   validation of this repository runs on. A station and fvm both read that file, so no script is
   added to read it.
2. **CI names the same Dart.** Every workflow job that sets up a Dart names the version the pinned
   Flutter carries, and none follows a moving channel. The version is written in the workflow, as
   grid's is, and is not read from the pin.
3. **A change that moves the pin moves CI and the format with it, in the same commit.** The commit
   that names a new Flutter also names its Dart in CI and formats the tree with its formatter,
   because a tree formatted by one Dart can fail another's format check. grid holds itself to the
   same rule.
4. **A package's SDK constraint is not the pin.** The constraint says what the package needs, and
   the pin says what it is built with. Moving the pin is no reason to raise a constraint.

This decision is wrong if a station or fvm stops reading the pin from that file, or if a host that
honours the pin and CI still disagree about the same tree.

### Consequences

* Good, because a host with two Flutters on its `PATH` builds this repository on one of them, the
  pinned one.
* Good, because a new stable Dart changes no verdict here until someone moves the pin.
* Bad, because a station refuses to build this repository on a host where the pinned Flutter is not
  installed, until its operator installs it.
* Bad, because the version is written in the pin and again in each workflow job, and nothing checks
  that they agree.
* Bad, because CI no longer shows what a newer Dart would break; that is found when the pin moves.
