import 'package:path/path.dart' as p;

import 'entry.dart';
import 'graph.dart';
import 'lint.dart';
import 'register_union.dart';

/// An authored edge onto [target] that its force cache does not hold yet.
final class PendingForceEdge {
  /// Creates the pending edge [author] authors onto [target].
  const PendingForceEdge({
    required this.target,
    required this.author,
    required this.kind,
  });

  /// The entry the edge points at.
  final DecisionEntry target;

  /// The entry that authors the edge, as a local slug or `<repo>#<slug>`.
  final String author;

  /// Whether the edge replaces or amends [target].
  final DecisionEdgeKind kind;

  /// Whether the lint finding [ruleId] on [file] reports a cache field that
  /// the force command of this edge rewrites. Only the file's name counts.
  bool explains(String ruleId, String file) =>
      p.basename(target.file) == p.basename(file) &&
      switch (kind) {
        DecisionEdgeKind.obsoletes =>
          ruleId == DecisionLintRules.forceObsoletedBy ||
              ruleId == DecisionLintRules.forceStatus,
        DecisionEdgeKind.updates => ruleId == DecisionLintRules.forceUpdatedBy,
      };
}

/// The authors of an edge of [kind] onto [target], sorted and without repeats.
///
/// They come from the authored edges of [graph], the register named
/// [originRegister], and of the other registers of [roster]. What [target]
/// has cached adds no author.
List<String> forceAuthorsOf({
  required DecisionRoster roster,
  required String originRegister,
  required DecisionGraph graph,
  required DecisionEntry target,
  required DecisionEdgeKind kind,
}) {
  final authors = expectedForceCache(
    roster: roster,
    originRegister: originRegister,
    target: target,
    localSources: switch (kind) {
      DecisionEdgeKind.obsoletes => graph.obsoletedBy(target.slug),
      DecisionEdgeKind.updates => graph.updatedBy(target.slug),
    },
    cached: const [],
    kind: kind,
  );
  return authors.toSet().toList()..sort();
}

/// Every authored edge onto [target] that its cache does not hold,
/// `obsoletes` before `updates`, then by author.
List<PendingForceEdge> pendingForceEdgesOf({
  required DecisionRoster roster,
  required String originRegister,
  required DecisionGraph graph,
  required DecisionEntry target,
}) => [
  for (final kind in const [
    DecisionEdgeKind.obsoletes,
    DecisionEdgeKind.updates,
  ])
    for (final author in forceAuthorsOf(
      roster: roster,
      originRegister: originRegister,
      graph: graph,
      target: target,
      kind: kind,
    ))
      if (!_isCached(target, kind, author))
        PendingForceEdge(target: target, author: author, kind: kind),
];

bool _isCached(DecisionEntry target, DecisionEdgeKind kind, String author) =>
    switch (kind) {
      DecisionEdgeKind.obsoletes =>
        target.cachedObsoletedBy == author &&
            target.status == '$supersededStatusPrefix$author',
      DecisionEdgeKind.updates => target.cachedUpdatedBy.contains(author),
    };
