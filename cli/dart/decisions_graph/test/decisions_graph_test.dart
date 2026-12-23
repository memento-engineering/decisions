import 'package:decisions_graph/decisions_graph.dart';
import 'package:test/test.dart';

/// An accepted entry unless [status] says otherwise. A citation with `#` belongs to another register.
Entry entry(
  String slug, {
  String? legacyId,
  Status status = const StatusAccepted(),
  List<String> obsoletes = const [],
  List<String> updates = const [],
}) => Entry(
  slug: slug,
  file: '$slug.md',
  legacyId: legacyId == null ? const None() : Some(legacyId),
  status: status,
  obsoletes: ValueSeq(obsoletes.map(reference)),
  updates: ValueSeq(updates.map(reference)),
);

Reference reference(String text) =>
    text.contains('#') ? CrossRegisterReference(text) : LocalReference(text);

Result<Graph> build(List<Entry> entries) => buildGraph(ValueSeq(entries));

Graph graphOf(List<Entry> entries) => valueOf(build(entries));

T valueOf<T>(Result<T> result) => switch (result) {
  Ok(:final value) => value,
  Err(:final error) => throw StateError(messageOf(error)),
};

/// The members of each reported cycle.
List<List<String>> cyclesOf(Graph graph) => [
  for (final cycle in obsoletesCycles(graph)) cycle.members.toList(),
];

Matcher failsWith(GraphError error) => isA<Err<Object?>>().having(
  (failure) => failure.error,
  'error',
  equals(error),
);

void main() {
  group('building', () {
    test('takes an entry with only the fields it has', () {
      final entry = Entry(
        slug: 'a',
        file: 'a.md',
        status: const StatusAccepted(),
        obsoletes: ValueSeq(const []),
        updates: ValueSeq(const []),
      );
      expect(entry.legacyId, const None<String>());
      expect(valueOf(buildGraph(ValueSeq([entry]))).entries.toList(), [entry]);
    });

    test('resolves slugs and legacy ids, in authored order', () {
      final graph = graphOf([
        entry('new', obsoletes: ['D-1'], updates: ['other']),
        entry('old', legacyId: 'D-1'),
        entry('other', obsoletes: ['old']),
      ]);
      expect(graph.edges.toList(), const [
        Edge('new', 'old', 'D-1', EdgeKind.obsoletes),
        Edge('new', 'other', 'other', EdgeKind.updates),
        Edge('other', 'old', 'old', EdgeKind.obsoletes),
      ]);
      expect(graph.pendingEdges.toList(), isEmpty);
      expect(findEntry(graph, 'D-1'), Some<Entry>(graph.entries[1]));
      expect(findEntry(graph, 'D-2'), const None<Entry>());
    });

    test('fails on a slug or a legacy id that is taken', () {
      final first = entry('a');
      final second = entry('a', status: const StatusRejected());
      final legacy = entry('b', legacyId: 'a');
      expect(
        build([first, second]),
        failsWith(DuplicateSlug('a', first, second)),
      );
      expect(
        build([first, legacy]),
        failsWith(DuplicateReference('a', first, legacy)),
      );
    });

    test('fails on an unresolved reference or keeps it, as asked', () {
      final entries = [
        entry('a', obsoletes: ['gone']),
      ];
      expect(build(entries), failsWith(const UnresolvedReference('a', 'gone')));
      final kept = valueOf(
        buildGraph(ValueSeq(entries), mode: UnresolvedMode.keepUnresolved),
      );
      expect(kept.edges.toList(), isEmpty);
      expect(kept.pendingEdges.toList(), const [
        PendingEdge('a', 'gone', EdgeKind.obsoletes, PendingReason.unresolved),
      ]);
    });
  });

  group('queries', () {
    final graph = graphOf([
      entry('new', obsoletes: ['old'], updates: ['base', 'far#one']),
      entry('old'),
      entry('base'),
    ]);

    const toOld = Edge('new', 'old', 'old', EdgeKind.obsoletes);
    const toBase = Edge('new', 'base', 'base', EdgeKind.updates);

    test('list the edges of both kinds without a filter', () {
      expect(valueOf(outgoingFrom(graph, 'new')).toList(), [toOld, toBase]);
      expect(valueOf(incomingTo(graph, 'old')).toList(), [toOld]);
      expect(valueOf(pendingFrom(graph, 'new')).toList(), const [
        PendingEdge(
          'new',
          'far#one',
          EdgeKind.updates,
          PendingReason.crossRegister,
        ),
      ]);
    });

    test('list the edges of one kind when asked', () {
      const obsoletes = Some(EdgeKind.obsoletes);
      const updates = Some(EdgeKind.updates);
      expect(valueOf(outgoingFrom(graph, 'new', kind: updates)).toList(), [
        toBase,
      ]);
      expect(valueOf(incomingTo(graph, 'old', kind: updates)), isEmpty);
      expect(valueOf(pendingFrom(graph, 'new', kind: updates)).length, 1);
      expect(valueOf(pendingFrom(graph, 'new', kind: obsoletes)), isEmpty);
    });

    test('name the entries that replace or amend an entry', () {
      expect(valueOf(obsoletedBy(graph, 'old')).toList(), ['new']);
      expect(valueOf(updatedBy(graph, 'base')).toList(), ['new']);
    });

    test('fail on a reference that names no entry', () {
      const unknown = UnknownReference('nobody');
      expect(entryOf(graph, 'nobody'), failsWith(unknown));
      expect(forceOf(graph, 'nobody'), failsWith(unknown));
      expect(isBinding(graph, 'nobody'), failsWith(unknown));
    });
  });

  test('an error has a message that names what is at fault', () {
    final first = entry('a');
    final second = entry('b', legacyId: 'a');
    expect(
      messageOf(DuplicateSlug('a', first, second)),
      'duplicate slug "a" in "a.md" and "b.md"',
    );
    expect(
      messageOf(DuplicateReference('a', first, second)),
      'duplicate reference "a" in "a.md" and "b.md"',
    );
    expect(
      messageOf(const UnresolvedReference('a', 'gone')),
      '"a" points at unknown local entry "gone"',
    );
    expect(
      messageOf(const UnknownReference('gone')),
      'unknown entry reference "gone"',
    );
    expect(
      messageOf(const UnsupportedStatus('proposed')),
      'unsupported status "proposed"',
    );
  });

  group('force', () {
    test('follows the declared status when nothing obsoletes the entry', () {
      final graph = graphOf([
        entry('accepted'),
        entry('stale', status: const StatusSuperseded()),
        entry('deprecated', status: const StatusDeprecated()),
        entry('rejected', status: const StatusRejected()),
        entry('odd', status: const StatusUnsupported('proposed')),
      ]);
      expect(forceOf(graph, 'accepted'), const Ok<Force>(Force.binding));
      expect(forceOf(graph, 'stale'), const Ok<Force>(Force.binding));
      expect(forceOf(graph, 'deprecated'), const Ok<Force>(Force.vacated));
      expect(forceOf(graph, 'rejected'), const Ok<Force>(Force.rejected));
      expect(
        forceOf(graph, 'odd'),
        failsWith(const UnsupportedStatus('proposed')),
      );
      expect(isBinding(graph, 'accepted'), const Ok<bool>(true));
      expect(isBinding(graph, 'rejected'), const Ok<bool>(false));
    });

    test('is superseded by an obsoletes edge, whatever the status', () {
      final graph = graphOf([
        entry('new', obsoletes: ['old', 'odd'], updates: ['base']),
        entry('old'),
        entry('odd', status: const StatusUnsupported('proposed')),
        entry('base'),
      ]);
      expect(forceOf(graph, 'old'), const Ok<Force>(Force.superseded));
      expect(forceOf(graph, 'odd'), const Ok<Force>(Force.superseded));
      expect(forceOf(graph, 'base'), const Ok<Force>(Force.binding));
      expect(forceOf(graph, 'new'), const Ok<Force>(Force.binding));
    });
  });

  group('the cycle check', () {
    test('reports two entries that obsolete each other as one cycle', () {
      final graph = graphOf([
        entry('a', obsoletes: ['b']),
        entry('b', obsoletes: ['a']),
      ]);
      expect(cyclesOf(graph), [
        ['a', 'b'],
      ]);
    });

    test('lists the members of a cycle in register order', () {
      final graph = graphOf([
        entry('a', obsoletes: ['c']),
        entry('b', obsoletes: ['a']),
        entry('c', obsoletes: ['b']),
      ]);
      expect(cyclesOf(graph), [
        ['a', 'b', 'c'],
      ]);
    });

    test('reports an entry that obsoletes itself', () {
      final graph = graphOf([
        entry('a', obsoletes: ['a']),
      ]);
      expect(cyclesOf(graph), [
        ['a'],
      ]);
    });

    test('reports a cycle authored through a legacy id', () {
      final graph = graphOf([
        entry('a', legacyId: 'D-1', obsoletes: ['b']),
        entry('b', obsoletes: ['D-1']),
      ]);
      expect(cyclesOf(graph), [
        ['a', 'b'],
      ]);
    });

    test('leaves out an entry that a cycle supersedes from outside', () {
      final graph = graphOf([
        entry('a', obsoletes: ['b', 'outside']),
        entry('b', obsoletes: ['a']),
        entry('outside'),
      ]);
      expect(cyclesOf(graph), [
        ['a', 'b'],
      ]);
      expect(forceOf(graph, 'outside'), const Ok<Force>(Force.superseded));
    });

    test('keeps two separate cycles apart', () {
      final graph = graphOf([
        entry('a', obsoletes: ['b']),
        entry('b', obsoletes: ['a', 'c']),
        entry('c', obsoletes: ['d']),
        entry('d', obsoletes: ['c']),
      ]);
      expect(cyclesOf(graph), [
        ['a', 'b'],
        ['c', 'd'],
      ]);
    });

    test('reports two rings that share an entry as one cycle', () {
      final graph = graphOf([
        entry('a', obsoletes: ['b']),
        entry('b', obsoletes: ['a', 'c']),
        entry('c', obsoletes: ['b']),
      ]);
      expect(obsoletesCycles(graph).toList(), [
        ObsoletesCycle(ValueSeq(['a', 'b', 'c'])),
      ]);
    });

    test('accepts a chain that ends at an entry in force', () {
      final graph = graphOf([
        entry('a'),
        entry('b', obsoletes: ['a']),
        entry('c', obsoletes: ['b']),
      ]);
      expect(cyclesOf(graph), isEmpty);
      expect(forceOf(graph, 'c'), const Ok<Force>(Force.binding));
    });

    test('ignores updates edges', () {
      final graph = graphOf([
        entry('a', updates: ['b']),
        entry('b', updates: ['a']),
        entry('c', obsoletes: ['d']),
        entry('d', updates: ['c']),
      ]);
      expect(cyclesOf(graph), isEmpty);
    });

    test('does not stop the graph from being built or queried', () {
      final entries = [
        entry('a', obsoletes: ['b']),
        entry('b', obsoletes: ['a']),
        entry('c', obsoletes: ['c']),
      ];
      expect(build(entries), isA<Ok<Graph>>());
      for (final slug in ['a', 'b', 'c']) {
        expect(
          forceOf(graphOf(entries), slug),
          const Ok<Force>(Force.superseded),
        );
      }
    });

    test('never passes through a cross-register reference', () {
      final graph = graphOf([
        entry('a', obsoletes: ['far#b']),
        entry('b', legacyId: 'far#b', obsoletes: ['a']),
      ]);
      expect(cyclesOf(graph), isEmpty);
      expect(graph.pendingEdges.toList(), const [
        PendingEdge(
          'a',
          'far#b',
          EdgeKind.obsoletes,
          PendingReason.crossRegister,
        ),
      ]);
    });
  });
}
