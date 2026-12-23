// An example prints its results.
// ignore_for_file: avoid_print

import 'package:decisions_graph/decisions_graph.dart';

/// Builds the graph of a small register and asks it what is in force.
void main() {
  final register = ValueSeq([
    _entry('use-tabs'),
    _entry('use-spaces', obsoletes: ['use-tabs']),
    _entry('indent-by-two', updates: ['use-spaces', 'style#line-length']),
  ]);

  final Graph graph;
  switch (buildGraph(register)) {
    case Ok(:final value):
      graph = value;
    case Err(:final error):
      print('The register does not build: ${messageOf(error)}');
      return;
  }

  for (final entry in graph.entries) {
    print('${entry.slug}: ${_force(graph, entry.slug)}');
  }
  // use-tabs: superseded
  // use-spaces: binding
  // indent-by-two: binding

  for (final edge in graph.edges) {
    print('${edge.source} ${edge.kind.name} ${edge.target}');
  }
  // use-spaces obsoletes use-tabs
  // indent-by-two updates use-spaces

  // A citation of another register is kept, not resolved.
  print(graph.pendingEdges.length); // 1

  // Two entries that obsolete each other would be reported here.
  print(obsoletesCycles(graph).isEmpty); // true

  // A register with a citation that leads nowhere does not build.
  final broken = ValueSeq([
    _entry('use-spaces', obsoletes: ['use-tabz']),
  ]);
  if (buildGraph(broken) case Err(:final error)) {
    print(messageOf(error));
  }
}

Entry _entry(
  String slug, {
  List<String> obsoletes = const [],
  List<String> updates = const [],
}) => Entry(
  slug: slug,
  file: '$slug.md',
  status: const StatusAccepted(),
  obsoletes: ValueSeq(obsoletes.map(_reference)),
  updates: ValueSeq(updates.map(_reference)),
);

/// A citation with `#` names an entry of another register.
Reference _reference(String text) =>
    text.contains('#') ? CrossRegisterReference(text) : LocalReference(text);

String _force(Graph graph, String slug) => switch (forceOf(graph, slug)) {
  Ok(:final value) => value.name,
  Err(:final error) => messageOf(error),
};
