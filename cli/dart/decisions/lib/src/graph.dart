import 'package:decisions_graph/decisions_graph.dart' as verified;

import 'entry.dart';

/// The two authored relation types in a decision register.
enum DecisionEdgeKind {
  /// The source entirely replaces the target.
  obsoletes,

  /// The source substantively amends a target that remains in force.
  updates,
}

/// Force derived for an entry in a [DecisionGraph].
enum DecisionForce {
  /// The entry remains in force.
  binding,

  /// A resolved authored edge replaces the entry.
  superseded,

  /// The entry has an explicit deprecated status.
  vacated,

  /// The entry has an explicit rejected status.
  rejected,
}

/// One authored edge whose target resolves inside this register.
final class DecisionEdge {
  /// Creates a resolved edge.
  const DecisionEdge({
    required this.source,
    required this.target,
    required this.targetReference,
    required this.kind,
  });

  /// The entry that authored the edge.
  final DecisionEntry source;

  /// The locally resolved target entry.
  final DecisionEntry target;

  /// The target spelling in the source entry, including a legacy id when used.
  final String targetReference;

  /// Whether this edge obsoletes or updates its target.
  final DecisionEdgeKind kind;
}

/// One authored edge whose target this register does not resolve.
///
/// It is a cross-register edge awaiting a roster-aware resolver or, in a graph
/// built by [DecisionGraph.reportingUnresolved], a local edge whose target is
/// absent.
final class PendingDecisionEdge {
  /// Creates a pending edge.
  const PendingDecisionEdge({
    required this.source,
    required this.targetReference,
    required this.kind,
  });

  /// The entry that authored the edge.
  final DecisionEntry source;

  /// The unresolved reference as written: `<repo>#<slug>`, or a local slug or
  /// legacy id in a graph built by [DecisionGraph.reportingUnresolved].
  final String targetReference;

  /// Whether this edge obsoletes or updates its target.
  final DecisionEdgeKind kind;
}

/// Thrown when a local register cannot form an unambiguous graph.
class DecisionGraphException implements Exception {
  /// Creates a graph exception with [message].
  const DecisionGraphException(this.message);

  /// What prevented graph construction or lookup.
  final String message;

  @override
  String toString() => 'DecisionGraphException: $message';
}

/// An immutable navigable graph over one parsed decision register.
final class DecisionGraph {
  /// Resolves [entries] by slug and legacy id and builds typed relations.
  ///
  /// Throws a [DecisionGraphException] on a duplicate slug, on a duplicate
  /// reference and on a local reference that does not resolve.
  factory DecisionGraph(Iterable<DecisionEntry> entries) =>
      DecisionGraph._build(entries, onUnresolved: null);

  /// Builds the graph as the default constructor does, but reports a local
  /// reference that does not resolve instead of throwing.
  ///
  /// [onUnresolved] is called once for each such authored reference, and the
  /// edge is kept in [pendingEdges]. Duplicate slugs and duplicate references
  /// still throw a [DecisionGraphException], before any call. This is for
  /// readers only: force recorded from a graph with a missing edge could be
  /// wrong.
  factory DecisionGraph.reportingUnresolved(
    Iterable<DecisionEntry> entries, {
    required void Function(DecisionEntry source, String reference) onUnresolved,
  }) => DecisionGraph._build(entries, onUnresolved: onUnresolved);

  factory DecisionGraph._build(
    Iterable<DecisionEntry> entries, {
    required void Function(DecisionEntry source, String reference)?
    onUnresolved,
  }) {
    final entryList = List<DecisionEntry>.unmodifiable(entries);
    final graph = _valueOf(
      verified.buildGraph(
        verified.ValueSeq(entryList.map(_verifiedEntry)),
        onUnresolved == null
            ? verified.UnresolvedMode.failOnUnresolved
            : verified.UnresolvedMode.keepUnresolved,
      ),
    );
    // Slugs are unique in a graph that was built, so a slug names one entry.
    final bySlug = <String, DecisionEntry>{
      for (final entry in entryList) entry.slug: entry,
    };
    // Keyed by value, so that a query returns the objects [edges] holds.
    final edges = {
      for (final edge in graph.edges)
        edge: DecisionEdge(
          source: bySlug[edge.source]!,
          target: bySlug[edge.target]!,
          targetReference: edge.reference,
          kind: _kind(edge.kind),
        ),
    };
    final pendingEdges = {
      for (final edge in graph.pendingEdges)
        edge: PendingDecisionEdge(
          source: bySlug[edge.source]!,
          targetReference: edge.reference,
          kind: _kind(edge.kind),
        ),
    };
    for (final edge in graph.pendingEdges) {
      if (edge.reason == verified.PendingReason.unresolved) {
        onUnresolved?.call(bySlug[edge.source]!, edge.reference);
      }
    }

    return DecisionGraph._(
      graph,
      entries: Map<String, DecisionEntry>.unmodifiable(bySlug),
      edgeOf: edges,
      pendingEdgeOf: pendingEdges,
    );
  }

  DecisionGraph._(
    this._graph, {
    required Map<String, DecisionEntry> entries,
    required Map<verified.Edge, DecisionEdge> edgeOf,
    required Map<verified.PendingEdge, PendingDecisionEdge> pendingEdgeOf,
  }) : _entries = entries,
       _edgeOf = edgeOf,
       _pendingEdgeOf = pendingEdgeOf;

  final verified.Graph _graph;
  final Map<String, DecisionEntry> _entries;
  final Map<verified.Edge, DecisionEdge> _edgeOf;
  final Map<verified.PendingEdge, PendingDecisionEdge> _pendingEdgeOf;
  late final List<DecisionEdge> _edges = _edgesOf(_graph.edges);
  late final List<PendingDecisionEdge> _pendingEdges = _pendingEdgesOf(
    _graph.pendingEdges,
  );

  /// Entries keyed by their authored slug.
  Map<String, DecisionEntry> get entries => _entries;

  /// Every edge resolved inside this register.
  List<DecisionEdge> get edges => _edges;

  /// Cross-register edges awaiting a multi-register resolver and, in a graph
  /// built by [DecisionGraph.reportingUnresolved], local edges that do not
  /// resolve.
  List<PendingDecisionEdge> get pendingEdges => _pendingEdges;

  /// Resolves a local slug or legacy id.
  DecisionEntry entry(String reference) =>
      _entries[_valueOf(verified.entryOf(_graph, reference)).slug]!;

  /// Finds a local slug or legacy id, or returns null when it is absent.
  DecisionEntry? findEntry(String reference) =>
      switch (verified.findEntry(_graph, reference)) {
        verified.Some(:final value) => _entries[value.slug],
        verified.None() => null,
      };

  /// Resolved edges authored by [reference], optionally restricted by [kind].
  List<DecisionEdge> outgoingFrom(String reference, {DecisionEdgeKind? kind}) =>
      _edgesOf(
        _valueOf(
          verified.outgoingFrom(_graph, reference, _verifiedFilter(kind)),
        ),
      );

  /// Resolved edges targeting [reference], optionally restricted by [kind].
  List<DecisionEdge> incomingTo(String reference, {DecisionEdgeKind? kind}) =>
      _edgesOf(
        _valueOf(verified.incomingTo(_graph, reference, _verifiedFilter(kind))),
      );

  /// The [pendingEdges] authored by [reference], optionally restricted by
  /// [kind]: cross-register edges and, in a graph built by
  /// [DecisionGraph.reportingUnresolved], local edges that do not resolve.
  List<PendingDecisionEdge> pendingFrom(
    String reference, {
    DecisionEdgeKind? kind,
  }) => _pendingEdgesOf(
    _valueOf(verified.pendingFrom(_graph, reference, _verifiedFilter(kind))),
  );

  /// Entries that entirely replace [reference].
  List<DecisionEntry> obsoletedBy(String reference) =>
      _entriesOf(_valueOf(verified.obsoletedBy(_graph, reference)));

  /// Entries that substantively amend [reference].
  List<DecisionEntry> updatedBy(String reference) =>
      _entriesOf(_valueOf(verified.updatedBy(_graph, reference)));

  /// Derives the current force of [reference] from authored graph relations.
  ///
  /// Incoming obsoletes edges win over cached status. A cached
  /// `superseded by ...` value without such an edge is stale and therefore
  /// does not remove force. Deprecated and rejected remain explicit
  /// non-binding status states.
  DecisionForce forceOf(String reference) =>
      switch (_valueOf(verified.forceOf(_graph, reference))) {
        verified.Force.binding => DecisionForce.binding,
        verified.Force.superseded => DecisionForce.superseded,
        verified.Force.vacated => DecisionForce.vacated,
        verified.Force.rejected => DecisionForce.rejected,
      };

  /// Whether [reference] remains in force according to the graph.
  bool isBinding(String reference) =>
      _valueOf(verified.isBinding(_graph, reference));

  /// The groups of entries on a cycle of local obsoletes edges.
  ///
  /// Each group holds the entries that replace one another, directly or through
  /// others of the group; an entry that obsoletes itself is a group of one.
  /// Every entry in a group is superseded, so none is in force. An entry that
  /// a member of a group replaces, but that is not on the cycle, is left out.
  /// Entries are sorted by slug, and groups by their first slug.
  List<List<DecisionEntry>> get obsoletesCycles {
    // The verified check gives one record per entry on a cycle, in register
    // order. The records of one cycle carry equal members.
    final groups = {
      for (final cycle in verified.obsoletesCycles(_graph)) cycle.members,
    };
    final sorted = [for (final group in groups) group.toList()..sort()]
      ..sort((a, b) => a.first.compareTo(b.first));
    return List<List<DecisionEntry>>.unmodifiable(sorted.map(_entriesOf));
  }

  List<DecisionEntry> _entriesOf(Iterable<String> slugs) =>
      List<DecisionEntry>.unmodifiable(slugs.map((slug) => _entries[slug]!));

  List<DecisionEdge> _edgesOf(Iterable<verified.Edge> edges) =>
      List<DecisionEdge>.unmodifiable(edges.map((edge) => _edgeOf[edge]!));

  List<PendingDecisionEdge> _pendingEdgesOf(
    Iterable<verified.PendingEdge> edges,
  ) => List<PendingDecisionEdge>.unmodifiable(
    edges.map((edge) => _pendingEdgeOf[edge]!),
  );
}

verified.Entry _verifiedEntry(DecisionEntry entry) {
  final legacyId = entry.legacyId;
  return verified.Entry(
    entry.slug,
    entry.file,
    legacyId == null ? const verified.None() : verified.Some(legacyId),
    _verifiedStatus(entry.status),
    verified.ValueSeq(entry.obsoletes.map(_verifiedReference)),
    verified.ValueSeq(entry.updates.map(_verifiedReference)),
  );
}

verified.Status _verifiedStatus(String status) => switch (status) {
  'accepted' => const verified.StatusAccepted(),
  'deprecated' => const verified.StatusDeprecated(),
  'rejected' => const verified.StatusRejected(),
  final value when value.startsWith('superseded by ') =>
    const verified.StatusSuperseded(),
  _ => verified.StatusUnsupported(status),
};

/// A reference with a `#` names an entry of another register.
verified.Reference _verifiedReference(String text) => text.contains('#')
    ? verified.CrossRegisterReference(text)
    : verified.LocalReference(text);

verified.Option<verified.EdgeKind> _verifiedFilter(DecisionEdgeKind? kind) =>
    switch (kind) {
      null => const verified.None(),
      DecisionEdgeKind.obsoletes => const verified.Some(
        verified.EdgeKind.obsoletes,
      ),
      DecisionEdgeKind.updates => const verified.Some(
        verified.EdgeKind.updates,
      ),
    };

DecisionEdgeKind _kind(verified.EdgeKind kind) => switch (kind) {
  verified.EdgeKind.obsoletes => DecisionEdgeKind.obsoletes,
  verified.EdgeKind.updates => DecisionEdgeKind.updates,
};

/// The value of [result], or its error thrown as a [DecisionGraphException].
T _valueOf<T>(verified.Result<T> result) => switch (result) {
  verified.Ok(:final value) => value,
  verified.Err(:final error) => throw DecisionGraphException(switch (error) {
    verified.DuplicateSlug(:final slug, :final first, :final second) =>
      'duplicate slug "$slug" in "${first.file}" and "${second.file}"',
    verified.DuplicateReference(
      :final reference,
      :final first,
      :final second,
    ) =>
      'duplicate reference "$reference" in '
          '"${first.file}" and "${second.file}"',
    verified.UnresolvedReference(:final source, :final reference) =>
      '"$source" points at unknown local entry "$reference"',
    verified.UnknownReference(:final reference) =>
      'unknown entry reference "$reference"',
    verified.UnsupportedStatus(:final status) => 'unsupported status "$status"',
  }),
};
