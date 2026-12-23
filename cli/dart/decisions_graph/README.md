# decisions_graph

The citation graph of a decision register, as a Dart library: which entries cite which, which
are still in force, and which obsolete each other in a cycle.

The library is written and proved in [Dafny](https://dafny.org), in
[`spec/DecisionGraph.dfy`](spec/DecisionGraph.dfy). The Dart in `lib/` is generated from that
spec. It is plain Dart with no native code, so it runs on the Dart VM and on the web.

## What is proved

Dafny checks these for every register, not for a set of test cases:

- **Resolution.** A citation resolves to the entry with that slug or legacy id, and to no other.
  A graph that builds has no two entries with the same slug or legacy id.
- **Edges.** Every resolved edge joins two entries of the register, and edges come in the order
  the citations were written. A citation of another register is kept as a pending edge and never
  dropped. A citation of a local entry that does not exist fails the build, or is kept as a
  pending edge when the caller asks for that with `mode`.
- **Force.** An entry's force follows from its status and from the `obsoletes` edges that reach
  it.
- **Cycles.** `obsoletesCycles` reports exactly the entries that obsolete themselves through a
  cycle of `obsoletes` edges. When it reports none, every superseded entry leads to one that is
  not superseded.

The proof covers the logic. It does not cover the translator that writes the Dart, the
`dafny_values` library the Dart imports, or the code that parses a register into entries.

## Using it

```dart
import 'package:decisions_graph/decisions_graph.dart';

void main() {
  final entries = ValueSeq([
    Entry(
      slug: 'use-tabs',
      file: 'use-tabs.md',
      status: const StatusAccepted(),
      obsoletes: ValueSeq(const []),
      updates: ValueSeq(const []),
    ),
    Entry(
      slug: 'use-spaces',
      file: 'use-spaces.md',
      status: const StatusAccepted(),
      obsoletes: ValueSeq(const [LocalReference('use-tabs')]),
      updates: ValueSeq(const []),
    ),
  ]);

  switch (buildGraph(entries)) {
    case Ok(value: final graph):
      print(forceOf(graph, 'use-tabs')); // Ok(Force.superseded)
      print(obsoletesCycles(graph).isEmpty); // true
    case Err(:final error):
      print(messageOf(error));
  }
}
```

Start with `buildGraph`. Then ask `forceOf`, `isBinding`, `outgoingFrom`, `incomingTo`,
`pendingFrom`, `obsoletedBy`, `updatedBy` or `obsoletesCycles`. A function that can fail returns
a `Result`: `Ok` with the value, or `Err` with a `GraphError` that `messageOf` puts into words.

Sequences in the API are `ValueSeq` from `dafny_values`: immutable, and equal when their
contents are equal. Build one from any iterable with `ValueSeq(items)`, and read it as an
`Iterable`. The library exports the types it uses, so one import is enough.

[`example/`](example/decisions_graph_example.dart) has a longer program.

## Requirements

Dart 3.13 or later (Flutter 3.47 or later).

## Changing it

Never edit `lib/src/decision_graph.g.dart`. Change the spec and its proofs, then regenerate: the
repository's `AGENTS.md` says how.
