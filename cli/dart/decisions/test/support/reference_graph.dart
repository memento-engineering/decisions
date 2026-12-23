// The DecisionGraph written by hand, as lib/src/graph.dart on main had it
// before that file became an adapter over package:decisions_graph. It is the
// independent side of the agreement test. Only this header and the import
// differ from that file; do not change the rest.

import 'package:decisions/decisions.dart' show DecisionEntry;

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
    final bySlug = <String, DecisionEntry>{};

    for (final entry in entryList) {
      final previous = bySlug[entry.slug];
      if (previous != null) {
        throw DecisionGraphException(
          'duplicate slug "${entry.slug}" in '
          '"${previous.file}" and "${entry.file}"',
        );
      }
      bySlug[entry.slug] = entry;
    }

    final byReference = <String, DecisionEntry>{...bySlug};
    for (final entry in entryList) {
      final legacyId = entry.legacyId;
      if (legacyId == null) continue;
      final previous = byReference[legacyId];
      if (previous != null) {
        throw DecisionGraphException(
          'duplicate reference "$legacyId" in '
          '"${previous.file}" and "${entry.file}"',
        );
      }
      byReference[legacyId] = entry;
    }

    final edges = <DecisionEdge>[];
    final pendingEdges = <PendingDecisionEdge>[];
    for (final source in entryList) {
      _addEdges(
        source: source,
        references: source.obsoletes,
        kind: DecisionEdgeKind.obsoletes,
        byReference: byReference,
        edges: edges,
        pendingEdges: pendingEdges,
        onUnresolved: onUnresolved,
      );
      _addEdges(
        source: source,
        references: source.updates,
        kind: DecisionEdgeKind.updates,
        byReference: byReference,
        edges: edges,
        pendingEdges: pendingEdges,
        onUnresolved: onUnresolved,
      );
    }

    return DecisionGraph._(
      entries: Map<String, DecisionEntry>.unmodifiable(bySlug),
      references: Map<String, DecisionEntry>.unmodifiable(byReference),
      edges: List<DecisionEdge>.unmodifiable(edges),
      pendingEdges: List<PendingDecisionEdge>.unmodifiable(pendingEdges),
    );
  }

  DecisionGraph._({
    required Map<String, DecisionEntry> entries,
    required Map<String, DecisionEntry> references,
    required List<DecisionEdge> edges,
    required List<PendingDecisionEdge> pendingEdges,
  }) : _entries = entries,
       _references = references,
       _edges = edges,
       _pendingEdges = pendingEdges;

  final Map<String, DecisionEntry> _entries;
  final Map<String, DecisionEntry> _references;
  final List<DecisionEdge> _edges;
  final List<PendingDecisionEdge> _pendingEdges;

  /// Entries keyed by their authored slug.
  Map<String, DecisionEntry> get entries => _entries;

  /// Every edge resolved inside this register.
  List<DecisionEdge> get edges => _edges;

  /// Cross-register edges awaiting a multi-register resolver and, in a graph
  /// built by [DecisionGraph.reportingUnresolved], local edges that do not
  /// resolve.
  List<PendingDecisionEdge> get pendingEdges => _pendingEdges;

  /// Resolves a local slug or legacy id.
  DecisionEntry entry(String reference) {
    final result = _references[reference];
    if (result == null) {
      throw DecisionGraphException('unknown entry reference "$reference"');
    }
    return result;
  }

  /// Finds a local slug or legacy id, or returns null when it is absent.
  DecisionEntry? findEntry(String reference) => _references[reference];

  /// Resolved edges authored by [reference], optionally restricted by [kind].
  List<DecisionEdge> outgoingFrom(String reference, {DecisionEdgeKind? kind}) {
    final source = entry(reference);
    return List<DecisionEdge>.unmodifiable(
      _edges.where(
        (edge) =>
            identical(edge.source, source) &&
            (kind == null || edge.kind == kind),
      ),
    );
  }

  /// Resolved edges targeting [reference], optionally restricted by [kind].
  List<DecisionEdge> incomingTo(String reference, {DecisionEdgeKind? kind}) {
    final target = entry(reference);
    return List<DecisionEdge>.unmodifiable(
      _edges.where(
        (edge) =>
            identical(edge.target, target) &&
            (kind == null || edge.kind == kind),
      ),
    );
  }

  /// The [pendingEdges] authored by [reference], optionally restricted by
  /// [kind]: cross-register edges and, in a graph built by
  /// [DecisionGraph.reportingUnresolved], local edges that do not resolve.
  List<PendingDecisionEdge> pendingFrom(
    String reference, {
    DecisionEdgeKind? kind,
  }) {
    final source = entry(reference);
    return List<PendingDecisionEdge>.unmodifiable(
      _pendingEdges.where(
        (edge) =>
            identical(edge.source, source) &&
            (kind == null || edge.kind == kind),
      ),
    );
  }

  /// Entries that entirely replace [reference].
  List<DecisionEntry> obsoletedBy(String reference) =>
      List<DecisionEntry>.unmodifiable(
        incomingTo(
          reference,
          kind: DecisionEdgeKind.obsoletes,
        ).map((edge) => edge.source),
      );

  /// Entries that substantively amend [reference].
  List<DecisionEntry> updatedBy(String reference) =>
      List<DecisionEntry>.unmodifiable(
        incomingTo(
          reference,
          kind: DecisionEdgeKind.updates,
        ).map((edge) => edge.source),
      );

  /// Derives the current force of [reference] from authored graph relations.
  ///
  /// Incoming obsoletes edges win over cached status. A cached
  /// `superseded by ...` value without such an edge is stale and therefore
  /// does not remove force. Deprecated and rejected remain explicit
  /// non-binding status states.
  DecisionForce forceOf(String reference) {
    if (incomingTo(reference, kind: DecisionEdgeKind.obsoletes).isNotEmpty) {
      return DecisionForce.superseded;
    }

    final status = entry(reference).status;
    return switch (status) {
      'accepted' => DecisionForce.binding,
      'deprecated' => DecisionForce.vacated,
      'rejected' => DecisionForce.rejected,
      final value when value.startsWith('superseded by ') =>
        DecisionForce.binding,
      _ => throw DecisionGraphException('unsupported status "$status"'),
    };
  }

  /// Whether [reference] remains in force according to the graph.
  bool isBinding(String reference) =>
      forceOf(reference) == DecisionForce.binding;

  /// The groups of entries on a cycle of local obsoletes edges.
  ///
  /// Each group holds the entries that replace one another, directly or through
  /// others of the group; an entry that obsoletes itself is a group of one.
  /// Every entry in a group is superseded, so none is in force. An entry that
  /// a member of a group replaces, but that is not on the cycle, is left out.
  /// Entries are sorted by slug, and groups by their first slug.
  List<List<DecisionEntry>> get obsoletesCycles {
    final targets = <String, Set<String>>{};
    for (final edge in _edges) {
      if (edge.kind != DecisionEdgeKind.obsoletes) continue;
      (targets[edge.source.slug] ??= <String>{}).add(edge.target.slug);
    }
    final reached = {
      for (final slug in targets.keys) slug: _reachableFrom(slug, targets),
    };
    final grouped = <String>{};
    final cycles = <List<DecisionEntry>>[];
    for (final slug in reached.keys.toList()..sort()) {
      if (grouped.contains(slug) || !reached[slug]!.contains(slug)) continue;
      final group = [
        for (final other in reached[slug]!)
          if (reached[other]?.contains(slug) ?? false) other,
      ]..sort();
      grouped.addAll(group);
      cycles.add(
        List<DecisionEntry>.unmodifiable(
          group.map((member) => _entries[member]!),
        ),
      );
    }
    return List<List<DecisionEntry>>.unmodifiable(cycles);
  }

  /// The slugs reached from [start] over one or more edges of [targets].
  static Set<String> _reachableFrom(
    String start,
    Map<String, Set<String>> targets,
  ) {
    final reached = <String>{};
    final pending = <String>[start];
    while (pending.isNotEmpty) {
      for (final target in targets[pending.removeLast()] ?? const <String>{}) {
        if (reached.add(target)) pending.add(target);
      }
    }
    return reached;
  }

  static void _addEdges({
    required DecisionEntry source,
    required Iterable<String> references,
    required DecisionEdgeKind kind,
    required Map<String, DecisionEntry> byReference,
    required List<DecisionEdge> edges,
    required List<PendingDecisionEdge> pendingEdges,
    required void Function(DecisionEntry source, String reference)?
    onUnresolved,
  }) {
    for (final reference in references) {
      if (reference.contains('#')) {
        pendingEdges.add(
          PendingDecisionEdge(
            source: source,
            targetReference: reference,
            kind: kind,
          ),
        );
        continue;
      }

      final target = byReference[reference];
      if (target == null) {
        if (onUnresolved == null) {
          throw DecisionGraphException(
            '"${source.slug}" points at unknown local entry "$reference"',
          );
        }
        onUnresolved(source, reference);
        pendingEdges.add(
          PendingDecisionEdge(
            source: source,
            targetReference: reference,
            kind: kind,
          ),
        );
        continue;
      }
      edges.add(
        DecisionEdge(
          source: source,
          target: target,
          targetReference: reference,
          kind: kind,
        ),
      );
    }
  }
}
