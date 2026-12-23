/// Compares the hand-written graph of `reference_graph.dart` with the verified
/// graph of `package:decisions_graph` and with [DecisionGraph], the adapter
/// over it, on one list of entries, and generates such lists.
///
/// The hand-written side and the adapter are used through their public APIs
/// only.
library;

import 'dart:math';

import 'package:decisions/decisions.dart';
import 'package:decisions_graph/decisions_graph.dart' as v;

import 'reference_graph.dart' as ref;

/// The two sides differ.
final class Disagreement implements Exception {
  Disagreement(this.what, this.handWritten, this.verified);

  final String what;
  final Object? handWritten;
  final Object? verified;

  @override
  String toString() =>
      'the sides disagree on $what\n'
      '  hand-written: ${_shown(handWritten)}\n'
      '  verified:     ${_shown(verified)}';

  /// [value] with each entry written as its slug and file.
  static Object? _shown(Object? value) => switch (value) {
    DecisionEntry(:final slug, :final file) => '$slug ($file)',
    final List<Object?> values => [for (final item in values) _shown(item)],
    _ => value,
  };
}

/// What has been compared, and which cases the inputs reached.
final class Tally {
  int graphs = 0;
  int entries = 0;
  int observables = 0;
  final Map<String, int> cases = <String, int>{};

  void saw(String name, [int count = 1]) =>
      cases[name] = (cases[name] ?? 0) + count;
}

/// What one comparison found in its input, for reports.
final class Summary {
  Summary({
    required this.entries,
    required this.edges,
    required this.pendingEdges,
    required this.cycles,
    required this.entriesOnCycles,
    required this.construction,
  });

  final int entries;
  final int edges;
  final int pendingEdges;
  final int cycles;
  final int entriesOnCycles;

  /// `built`, or the message of the default constructor's failure.
  final String construction;
}

/// The verified form of [entry].
v.Entry toVerified(DecisionEntry entry) {
  final legacyId = entry.legacyId;
  return v.Entry(
    entry.slug,
    entry.file,
    legacyId == null ? const v.None<String>() : v.Some<String>(legacyId),
    // As ref.DecisionGraph.forceOf reads the status string.
    switch (entry.status) {
      'accepted' => const v.StatusAccepted(),
      'deprecated' => const v.StatusDeprecated(),
      'rejected' => const v.StatusRejected(),
      final value when value.startsWith('superseded by ') =>
        const v.StatusSuperseded(),
      final value => v.StatusUnsupported(value),
    },
    _references(entry.obsoletes),
    _references(entry.updates),
  );
}

/// As ref.DecisionGraph._addEdges reads a reference.
v.ValueSeq<v.Reference> _references(List<String> references) =>
    v.ValueSeq<v.Reference>([
      for (final text in references)
        text.contains('#')
            ? v.CrossRegisterReference(text)
            : v.LocalReference(text),
    ]);

/// The message the hand-written graph would throw for [error].
String messageOf(v.GraphError error) => switch (error) {
  v.DuplicateSlug(:final slug, :final first, :final second) =>
    'duplicate slug "$slug" in "${first.file}" and "${second.file}"',
  v.DuplicateReference(:final reference, :final first, :final second) =>
    'duplicate reference "$reference" in "${first.file}" and '
        '"${second.file}"',
  v.UnresolvedReference(:final source, :final reference) =>
    '"$source" points at unknown local entry "$reference"',
  v.UnknownReference(:final reference) =>
    'unknown entry reference "$reference"',
  v.UnsupportedStatus(:final status) => 'unsupported status "$status"',
};

/// The outcome of one operation on either side: a value, or the message of the
/// failure.
typedef _Outcome = ({bool failed, Object? value});

_Outcome _hand(Object? Function() run) {
  try {
    return (failed: false, value: run());
  } on ref.DecisionGraphException catch (exception) {
    return (failed: true, value: exception.message);
  }
}

_Outcome _adapted(Object? Function() run) {
  try {
    return (failed: false, value: run());
  } on DecisionGraphException catch (exception) {
    return (failed: true, value: exception.message);
  }
}

_Outcome _proved<T>(v.Result<T> result, Object? Function(T value) view) =>
    switch (result) {
      v.Ok<T>(:final value) => (failed: false, value: view(value)),
      v.Err<T>(:final error) => (failed: true, value: messageOf(error)),
    };

/// Equality of nested lists, records of strings and enums, and identity of
/// entries (DecisionEntry does not override `==`).
bool _equal(Object? a, Object? b) {
  if (a is List<Object?> && b is List<Object?>) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_equal(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// Compares every observable of the two graphs over [input].
///
/// Throws a [Disagreement] on the first difference.
Summary compareGraphs(List<DecisionEntry> input, Tally tally) =>
    _Comparison(input, tally).run();

final class _Comparison {
  _Comparison(this.input, this.tally) {
    for (final entry in input) {
      final converted = toVerified(entry);
      verifiedInput.add(converted);
      original[converted] = entry;
    }
  }

  final List<DecisionEntry> input;
  final Tally tally;
  final List<v.Entry> verifiedInput = <v.Entry>[];

  /// Each verified entry back to the entry it was made from.
  final Map<v.Entry, DecisionEntry> original =
      Map<v.Entry, DecisionEntry>.identity();

  void same(String what, Object? handWritten, Object? verified) {
    tally.observables++;
    if (!_equal(handWritten, verified)) {
      throw Disagreement(what, handWritten, verified);
    }
  }

  void sameOutcome(String what, _Outcome handWritten, _Outcome verified) {
    same('$what: success or failure', handWritten.failed, verified.failed);
    same(what, handWritten.value, verified.value);
  }

  Summary run() {
    tally.graphs++;
    tally.entries += input.length;

    final entries = v.ValueSeq<v.Entry>(verifiedInput);
    final strict = v.buildGraph(entries, v.UnresolvedMode.failOnUnresolved);
    final lenient = v.buildGraph(entries, v.UnresolvedMode.keepUnresolved);

    // The default constructor.
    ref.DecisionGraph? strictGraph;
    final strictOutcome = _hand(() {
      strictGraph = ref.DecisionGraph(input);
      return 'built';
    });
    sameOutcome(
      'construction (default)',
      strictOutcome,
      _proved(strict, (_) => 'built'),
    );
    if (strict case v.Err(:final error)) {
      tally.saw(error.runtimeType.toString());
    } else {
      tally.saw('built');
    }

    // reportingUnresolved, with the calls it makes.
    final calls = <List<Object?>>[];
    ref.DecisionGraph? lenientGraph;
    final lenientOutcome = _hand(() {
      lenientGraph = ref.DecisionGraph.reportingUnresolved(
        input,
        onUnresolved: (source, reference) => calls.add([source, reference]),
      );
      return 'built';
    });
    sameOutcome(
      'construction (reportingUnresolved)',
      lenientOutcome,
      _proved(lenient, (_) => 'built'),
    );
    // The verified graph has no callback. Its pending edges with the reason
    // `unresolved` are, in order, the references the callback reports. A failed
    // build must have made no call.
    same('onUnresolved calls', calls, switch (lenient) {
      v.Err() => <List<Object?>>[],
      v.Ok(:final value) => [
        for (final edge in value.pendingEdges)
          if (edge.reason == v.PendingReason.unresolved)
            [_entryWithSlug(value, edge.source), edge.reference],
      ],
    });
    if (calls.isNotEmpty) tally.saw('onUnresolved called');

    // The adapter, built both ways.
    DecisionGraph? strictAdapter;
    sameOutcome(
      'construction (default), adapter',
      strictOutcome,
      _adapted(() {
        strictAdapter = DecisionGraph(input);
        return 'built';
      }),
    );
    final adapterCalls = <List<Object?>>[];
    DecisionGraph? lenientAdapter;
    sameOutcome(
      'construction (reportingUnresolved), adapter',
      lenientOutcome,
      _adapted(() {
        lenientAdapter = DecisionGraph.reportingUnresolved(
          input,
          onUnresolved: (source, reference) =>
              adapterCalls.add([source, reference]),
        );
        return 'built';
      }),
    );
    same('onUnresolved calls, adapter', calls, adapterCalls);

    if (strict case v.Ok(value: final graph)) {
      compareBuilt('default', strictGraph!, graph);
      compareAdapter(
        'default',
        strictGraph!,
        strictAdapter!,
        _referencesOf(input),
      );
    }
    var edges = 0;
    var pending = 0;
    var cycles = 0;
    var onCycles = 0;
    if (lenient case v.Ok(value: final graph)) {
      final sizes = compareBuilt('reportingUnresolved', lenientGraph!, graph);
      compareAdapter(
        'reportingUnresolved',
        lenientGraph!,
        lenientAdapter!,
        _referencesOf(input),
      );
      edges = graph.edges.length;
      pending = graph.pendingEdges.length;
      cycles = sizes.length;
      onCycles = sizes.fold(0, (sum, size) => sum + size);
      for (final size in sizes) {
        tally.saw('cycle of ${size >= 4 ? '4 or more' : '$size'}');
      }
    }

    return Summary(
      entries: input.length,
      edges: edges,
      pendingEdges: pending,
      cycles: cycles,
      entriesOnCycles: onCycles,
      construction: strictOutcome.failed
          ? strictOutcome.value! as String
          : 'built',
    );
  }

  /// Every reference [input] holds, and some that may name nothing.
  static Set<String> _referencesOf(List<DecisionEntry> input) => {
    for (final entry in input) entry.slug,
    for (final entry in input) ?entry.legacyId,
    for (final entry in input) ...entry.obsoletes,
    for (final entry in input) ...entry.updates,
    'no-such-entry',
    'elsewhere#no-such-entry',
    '',
  };

  /// The input entry that [slug] names in a built [graph].
  DecisionEntry _entryWithSlug(v.Graph graph, String slug) =>
      original[graph.references[slug]]!;

  /// Compares two built graphs and returns the size of each obsoletes cycle.
  List<int> compareBuilt(String mode, ref.DecisionGraph hand, v.Graph graph) {
    DecisionEntry named(String slug) => _entryWithSlug(graph, slug);
    List<Object?> edgeViews(Iterable<ref.DecisionEdge> edges) => [
      for (final edge in edges)
        [edge.source, edge.target, edge.targetReference, edge.kind.name],
    ];
    List<Object?> provedEdgeViews(Iterable<v.Edge> edges) => [
      for (final edge in edges)
        [
          named(edge.source),
          named(edge.target),
          edge.reference,
          edge.kind.name,
        ],
    ];
    List<Object?> pendingViews(Iterable<ref.PendingDecisionEdge> edges) => [
      for (final edge in edges)
        [edge.source, edge.targetReference, edge.kind.name],
    ];
    List<Object?> provedPendingViews(Iterable<v.PendingEdge> edges) => [
      for (final edge in edges)
        [named(edge.source), edge.reference, edge.kind.name],
    ];

    same('$mode: entries, keys', hand.entries.keys.toList(), [
      for (final entry in graph.entries) entry.slug,
    ]);
    same('$mode: entries, values', hand.entries.values.toList(), [
      for (final entry in graph.entries) original[entry],
    ]);
    same('$mode: edges', edgeViews(hand.edges), provedEdgeViews(graph.edges));
    same(
      '$mode: pendingEdges',
      pendingViews(hand.pendingEdges),
      provedPendingViews(graph.pendingEdges),
    );
    for (final edge in graph.pendingEdges) {
      // The hand-written edge carries no reason; it follows from the text.
      same(
        '$mode: reason of pending edge "${edge.reference}"',
        edge.reference.contains('#')
            ? v.PendingReason.crossRegister
            : v.PendingReason.unresolved,
        edge.reason,
      );
      tally.saw('pending ${edge.reason.name}');
    }

    final references = _referencesOf(input);
    for (final reference in references) {
      compareReference(
        mode,
        reference,
        hand,
        graph,
        edgeViews: edgeViews,
        provedEdgeViews: provedEdgeViews,
        pendingViews: pendingViews,
        provedPendingViews: provedPendingViews,
        named: named,
      );
    }

    return compareCycles(mode, hand, graph, named);
  }

  void compareReference(
    String mode,
    String reference,
    ref.DecisionGraph hand,
    v.Graph graph, {
    required List<Object?> Function(Iterable<ref.DecisionEdge>) edgeViews,
    required List<Object?> Function(Iterable<v.Edge>) provedEdgeViews,
    required List<Object?> Function(Iterable<ref.PendingDecisionEdge>)
    pendingViews,
    required List<Object?> Function(Iterable<v.PendingEdge>) provedPendingViews,
    required DecisionEntry Function(String) named,
  }) {
    final at = '$mode, "$reference"';
    same('$at: findEntry', hand.findEntry(reference), switch (v.findEntry(
      graph,
      reference,
    )) {
      v.Some(:final value) => original[value],
      v.None() => null,
    });
    sameOutcome(
      '$at: entry',
      _hand(() => hand.entry(reference)),
      _proved(v.entryOf(graph, reference), (entry) => original[entry]),
    );

    for (final kind in <ref.DecisionEdgeKind?>[
      null,
      ...ref.DecisionEdgeKind.values,
    ]) {
      final v.Option<v.EdgeKind> filter = kind == null
          ? const v.None<v.EdgeKind>()
          : v.Some<v.EdgeKind>(v.EdgeKind.values.byName(kind.name));
      final label = kind?.name ?? 'any';
      sameOutcome(
        '$at: outgoingFrom $label',
        _hand(() => edgeViews(hand.outgoingFrom(reference, kind: kind))),
        _proved(v.outgoingFrom(graph, reference, filter), provedEdgeViews),
      );
      sameOutcome(
        '$at: incomingTo $label',
        _hand(() => edgeViews(hand.incomingTo(reference, kind: kind))),
        _proved(v.incomingTo(graph, reference, filter), provedEdgeViews),
      );
      sameOutcome(
        '$at: pendingFrom $label',
        _hand(() => pendingViews(hand.pendingFrom(reference, kind: kind))),
        _proved(v.pendingFrom(graph, reference, filter), provedPendingViews),
      );
    }

    List<Object?> sources(v.ValueSeq<String> slugs) => [
      for (final slug in slugs) named(slug),
    ];
    sameOutcome(
      '$at: obsoletedBy',
      _hand(() => hand.obsoletedBy(reference)),
      _proved(v.obsoletedBy(graph, reference), sources),
    );
    sameOutcome(
      '$at: updatedBy',
      _hand(() => hand.updatedBy(reference)),
      _proved(v.updatedBy(graph, reference), sources),
    );

    final force = _hand(() => hand.forceOf(reference).name);
    sameOutcome(
      '$at: forceOf',
      force,
      _proved(v.forceOf(graph, reference), (value) => value.name),
    );
    sameOutcome(
      '$at: isBinding',
      _hand(() => hand.isBinding(reference)),
      _proved(v.isBinding(graph, reference), (value) => value),
    );
    if (hand.findEntry(reference) != null) {
      tally.saw(
        force.failed ? 'force: unsupported status' : 'force: ${force.value}',
      );
    }
  }

  /// The hand-written getter returns each cycle once, as a group of entries,
  /// with members sorted by slug and groups by their first slug. The verified
  /// function also returns each cycle once, holding its members in register
  /// order, and orders the cycles by their first member in the register. So
  /// sorting its result as the getter does must give the getter's result
  /// exactly.
  List<int> compareCycles(
    String mode,
    ref.DecisionGraph hand,
    v.Graph graph,
    DecisionEntry Function(String) named,
  ) {
    final records = [
      for (final record in v.obsoletesCycles(graph)) record.members.toList(),
    ];
    final registerOrder = [for (final entry in graph.entries) entry.slug];

    // The shape the verified records promise.
    for (final members in records) {
      same(
        '$mode: cycle members in register order',
        registerOrder.where(members.toSet().contains).toList(),
        members,
      );
    }
    final firsts = [for (final members in records) members.first];
    same(
      '$mode: cycles ordered by first member, each once',
      registerOrder.where(firsts.toSet().contains).toList(),
      firsts,
    );
    same(
      '$mode: no entry is on two cycles',
      records.expand((members) => members).toSet().length,
      records.fold<int>(0, (sum, members) => sum + members.length),
    );

    final groups = [
      for (final members in records) [...members]..sort(),
    ]..sort((a, b) => a.first.compareTo(b.first));
    final regrouped = [
      for (final group in groups) [for (final slug in group) named(slug)],
    ];
    same('$mode: obsoletesCycles', [
      for (final group in hand.obsoletesCycles) [...group],
    ], regrouped);
    return [for (final group in regrouped) group.length];
  }

  /// Compares every observable of the adapter with the hand-written graph,
  /// reference by reference over [references].
  void compareAdapter(
    String mode,
    ref.DecisionGraph hand,
    DecisionGraph adapter,
    Set<String> references,
  ) {
    List<Object?> handEdges(Iterable<ref.DecisionEdge> edges) => [
      for (final edge in edges)
        [edge.source, edge.target, edge.targetReference, edge.kind.name],
    ];
    List<Object?> edges(Iterable<DecisionEdge> edges) => [
      for (final edge in edges)
        [edge.source, edge.target, edge.targetReference, edge.kind.name],
    ];
    List<Object?> handPending(Iterable<ref.PendingDecisionEdge> edges) => [
      for (final edge in edges)
        [edge.source, edge.targetReference, edge.kind.name],
    ];
    List<Object?> pending(Iterable<PendingDecisionEdge> edges) => [
      for (final edge in edges)
        [edge.source, edge.targetReference, edge.kind.name],
    ];
    List<Object?> groups(List<List<DecisionEntry>> cycles) => [
      for (final group in cycles) [...group],
    ];

    final at = '$mode, adapter';
    same(
      '$at: entries, keys',
      hand.entries.keys.toList(),
      adapter.entries.keys.toList(),
    );
    same(
      '$at: entries, values',
      hand.entries.values.toList(),
      adapter.entries.values.toList(),
    );
    same('$at: edges', handEdges(hand.edges), edges(adapter.edges));
    same(
      '$at: pendingEdges',
      handPending(hand.pendingEdges),
      pending(adapter.pendingEdges),
    );
    same(
      '$at: obsoletesCycles',
      groups(hand.obsoletesCycles),
      groups(adapter.obsoletesCycles),
    );

    for (final reference in references) {
      void outcome(
        String what,
        Object? Function() handWritten,
        Object? Function() adapted,
      ) => sameOutcome(
        '$at, "$reference": $what',
        _hand(handWritten),
        _adapted(adapted),
      );

      outcome(
        'findEntry',
        () => hand.findEntry(reference),
        () => adapter.findEntry(reference),
      );
      outcome(
        'entry',
        () => hand.entry(reference),
        () => adapter.entry(reference),
      );
      for (final kind in <DecisionEdgeKind?>[
        null,
        ...DecisionEdgeKind.values,
      ]) {
        final handKind = kind == null
            ? null
            : ref.DecisionEdgeKind.values.byName(kind.name);
        final label = kind?.name ?? 'any';
        outcome(
          'outgoingFrom $label',
          () => handEdges(hand.outgoingFrom(reference, kind: handKind)),
          () => edges(adapter.outgoingFrom(reference, kind: kind)),
        );
        outcome(
          'incomingTo $label',
          () => handEdges(hand.incomingTo(reference, kind: handKind)),
          () => edges(adapter.incomingTo(reference, kind: kind)),
        );
        outcome(
          'pendingFrom $label',
          () => handPending(hand.pendingFrom(reference, kind: handKind)),
          () => pending(adapter.pendingFrom(reference, kind: kind)),
        );
      }
      outcome(
        'obsoletedBy',
        () => hand.obsoletedBy(reference),
        () => adapter.obsoletedBy(reference),
      );
      outcome(
        'updatedBy',
        () => hand.updatedBy(reference),
        () => adapter.updatedBy(reference),
      );
      outcome(
        'forceOf',
        () => hand.forceOf(reference).name,
        () => adapter.forceOf(reference).name,
      );
      outcome(
        'isBinding',
        () => hand.isBinding(reference),
        () => adapter.isBinding(reference),
      );
    }
  }
}

/// Compares over [input] and, on a difference, returns a description of a
/// reduced input that still differs; returns null when the sides agree.
///
/// Any error either side raises, a stack overflow included, counts as a
/// difference.
String? findDisagreement(List<DecisionEntry> input, Tally tally) {
  Object? failureOf(List<DecisionEntry> entries, Tally into) {
    try {
      compareGraphs(entries, into);
      return null;
    } catch (error) {
      return error;
    }
  }

  var failure = failureOf(input, tally);
  if (failure == null) return null;

  var smallest = input;
  var reduced = true;
  while (reduced) {
    reduced = false;
    for (final candidate in _reductions(smallest)) {
      final found = failureOf(candidate, Tally());
      if (found == null) continue;
      smallest = candidate;
      failure = found;
      reduced = true;
      break;
    }
  }
  return '$failure\nreduced input, ${smallest.length} entries in order:\n'
      '${smallest.map(describe).join('\n')}';
}

/// [entry] on one line.
String describe(DecisionEntry entry) =>
    '  ${entry.slug} legacy=${entry.legacyId} status="${entry.status}" '
    'obsoletes=${entry.obsoletes} updates=${entry.updates} '
    'file=${entry.file}';

/// The inputs one step smaller than [entries].
Iterable<List<DecisionEntry>> _reductions(List<DecisionEntry> entries) sync* {
  for (var i = 0; i < entries.length; i++) {
    yield [...entries]..removeAt(i);
  }
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    List<DecisionEntry> replaced(DecisionEntry other) =>
        [...entries]..[i] = other;
    DecisionEntry copy({
      String? status,
      List<String>? obsoletes,
      List<String>? updates,
      bool dropLegacyId = false,
    }) => syntheticEntry(
      entry.slug,
      file: entry.file,
      status: status ?? entry.status,
      obsoletes: obsoletes ?? entry.obsoletes,
      updates: updates ?? entry.updates,
      legacyId: dropLegacyId ? null : entry.legacyId,
    );
    for (var j = 0; j < entry.obsoletes.length; j++) {
      yield replaced(copy(obsoletes: [...entry.obsoletes]..removeAt(j)));
    }
    for (var j = 0; j < entry.updates.length; j++) {
      yield replaced(copy(updates: [...entry.updates]..removeAt(j)));
    }
    if (entry.legacyId != null) yield replaced(copy(dropLegacyId: true));
    if (entry.status != 'accepted') yield replaced(copy(status: 'accepted'));
  }
}

/// An entry holding what the graph reads, with inert other fields.
DecisionEntry syntheticEntry(
  String slug, {
  required String file,
  String status = 'accepted',
  String? legacyId,
  List<String> obsoletes = const <String>[],
  List<String> updates = const <String>[],
}) => DecisionEntry(
  file: file,
  body: 'body',
  status: status,
  date: '2026-01-01',
  spec: 1,
  slug: slug,
  surfaces: const ['lib/**'],
  obsoletes: obsoletes,
  updates: updates,
  cachedObsoletedBy: null,
  cachedUpdatedBy: const [],
  bead: null,
  legacyId: legacyId,
  decisionMakers: const ['fixture'],
);

const _supportedStatuses = <String>[
  'accepted',
  'accepted',
  'accepted',
  'deprecated',
  'rejected',
  'superseded by s1',
  'superseded by elsewhere#gone',
  // The graph takes any tail after the prefix, an empty one included.
  'superseded by ',
];

const _unsupportedStatuses = <String>[
  'proposed',
  '',
  'Accepted',
  'accepted ',
  'superseded',
  'superseded byx',
  'not yet decided',
];

/// A random register of [size] entries, the same for the same [random] state.
///
/// Each register draws its own rates, so that some build in both modes and
/// others fail in each of the ways a graph can.
List<DecisionEntry> randomRegister(Random random, int size) {
  T pick<T>(List<T> values) => values[random.nextInt(values.length)];
  bool chance(double probability) => random.nextDouble() < probability;

  // A large register that fails to build compares almost nothing, so duplicate
  // slugs and legacy-id clashes are drawn for small registers only.
  final mayClash = size <= 40;

  // Slugs: distinct and shuffled, so register order is not slug order, or drawn
  // with repeats from a small alphabet.
  final repeats = mayClash && chance(0.12);
  final alphabet = [for (var i = 0; i < size + 2; i++) 's$i']..shuffle(random);
  final slugs = [
    for (var i = 0; i < size; i++) repeats ? pick(alphabet) : alphabet[i],
  ];

  final legacyRate = pick([0.0, 0.3, 0.8]);
  final clashes = mayClash && chance(0.12);
  final legacyIds = <String?>[
    for (var i = 0; i < size; i++)
      !chance(legacyRate)
          ? null
          : !clashes
          ? 'A$i'
          // A clash with another legacy id, with a slug (the entry's own
          // included), or a legacy id no local reference can reach.
          : pick(['A1', 'A2', 'A$i', slugs[i], pick(slugs), 'x#A$i']),
  ];

  final unresolvedRate = size > 40
      ? pick([0.0, 0.0, 0.001])
      : pick([0.0, 0.0, 0.0, 0.03, 0.3]);
  final crossRate = pick([0.0, 0.1, 0.3]);
  final unsupportedRate = pick([0.0, 0.0, 0.2]);
  final maxReferences = pick([0, 1, 1, 2, 4]);

  String reference() {
    if (chance(crossRate)) {
      return pick(['other#s1', 'other#A1', '#', 'other#${pick(slugs)}']);
    }
    if (chance(unresolvedRate)) return pick(['missing', 'A99', 's999', '']);
    final target = random.nextInt(size);
    final legacyId = legacyIds[target];
    return legacyId != null && !legacyId.contains('#') && chance(0.5)
        ? legacyId
        : slugs[target];
  }

  List<String> references() => [
    if (maxReferences > 0 && chance(0.5))
      for (var n = 1 + random.nextInt(maxReferences); n > 0; n--) reference(),
  ];

  final obsoletes = [for (var i = 0; i < size; i++) references()];
  final updates = [for (var i = 0; i < size; i++) references()];

  // Rings, so that cycles of several lengths occur often, in either relation;
  // and chains, which are rings left open.
  if (size > 0) {
    for (var ring = pick([0, 0, 1, 2, 3]); ring > 0; ring--) {
      // A large register also gets rings as long as itself allows.
      final longest = pick([1, 2, 3, 8, size > 40 ? size : 8]);
      final length = 1 + random.nextInt(min(size, longest));
      final members = [for (var i = 0; i < size; i++) i]..shuffle(random);
      final relation = chance(0.75) ? obsoletes : updates;
      final open = chance(0.2);
      for (var i = 0; i < length - (open ? 1 : 0); i++) {
        relation[members[i]].add(slugs[members[(i + 1) % length]]);
      }
    }
  }

  return [
    for (var i = 0; i < size; i++)
      syntheticEntry(
        slugs[i],
        file: 'entry-$i.md',
        status: chance(unsupportedRate)
            ? pick(_unsupportedStatuses)
            : pick(_supportedStatuses),
        legacyId: legacyIds[i],
        obsoletes: obsoletes[i],
        updates: updates[i],
      ),
  ];
}
