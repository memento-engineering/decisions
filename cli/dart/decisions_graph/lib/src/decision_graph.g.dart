// GENERATED CODE - DO NOT MODIFY BY HAND
//
// Source: DecisionGraph.dfy
// Translator: dafny_dart 0.1.0
// Dafny: 4.11.0
//
// ignore_for_file: prefer_interpolation_to_compose_strings

/// The citation graph of one decision register.
///
/// Entries cite each other by slug or by legacy id. This module resolves the citations, derives
/// which entries are still in force, and finds the entries that obsolete themselves through a
/// cycle.
///
/// Reading files and parsing text happen outside: a status and every reference arrive here already
/// classified. Failures are values ([Result]), never exceptions.
library;

import 'package:dafny_values/dafny_values.dart';

export 'package:dafny_values/dafny_values.dart' show ValueMap, ValueSeq;

/// A value that may be absent.
sealed class const Option<T>();

/// No value.
final class const None<T>() extends Option<T> {
  @override
  bool operator ==(Object other) => other is None<Object?>;

  @override
  int get hashCode => (None).hashCode;

  @override
  String toString() => 'None()';
}

/// The value [value].
final class const Some<T>(final T value) extends Option<T> {
  @override
  bool operator ==(Object other) =>
      other is Some<Object?> && other.value == value;

  @override
  int get hashCode => Object.hash(Some, value);

  @override
  String toString() => 'Some($value)';
}

/// The outcome of an operation that can fail.
sealed class const Result<T>();

/// The operation succeeded with [value].
final class const Ok<T>(final T value) extends Result<T> {
  @override
  bool operator ==(Object other) =>
      other is Ok<Object?> && other.value == value;

  @override
  int get hashCode => Object.hash(Ok, value);

  @override
  String toString() => 'Ok($value)';
}

/// The operation failed because of [error].
final class const Err<T>(final GraphError error) extends Result<T> {
  @override
  bool operator ==(Object other) =>
      other is Err<Object?> && other.error == error;

  @override
  int get hashCode => Object.hash(Err, error);

  @override
  String toString() => 'Err($error)';
}

/// Why a graph could not be built, or why a query has no answer.
sealed class const GraphError();

/// The entries [first] and [second] both have the slug [slug].
final class const DuplicateSlug(
  final String slug,
  final Entry first,
  final Entry second,
) extends GraphError {
  @override
  bool operator ==(Object other) =>
      other is DuplicateSlug &&
      other.slug == slug &&
      other.first == first &&
      other.second == second;

  @override
  int get hashCode => Object.hash(DuplicateSlug, slug, first, second);

  @override
  String toString() => 'DuplicateSlug($slug, $first, $second)';
}

/// The legacy id [reference] of [second] already names [first]. The two are the same entry
/// when an entry's legacy id repeats its own slug.
final class const DuplicateReference(
  final String reference,
  final Entry first,
  final Entry second,
) extends GraphError {
  @override
  bool operator ==(Object other) =>
      other is DuplicateReference &&
      other.reference == reference &&
      other.first == first &&
      other.second == second;

  @override
  int get hashCode => Object.hash(DuplicateReference, reference, first, second);

  @override
  String toString() => 'DuplicateReference($reference, $first, $second)';
}

/// The entry [source] cites [reference], which names no entry of the register.
final class const UnresolvedReference(
  final String source,
  final String reference,
) extends GraphError {
  @override
  bool operator ==(Object other) =>
      other is UnresolvedReference &&
      other.source == source &&
      other.reference == reference;

  @override
  int get hashCode => Object.hash(UnresolvedReference, source, reference);

  @override
  String toString() => 'UnresolvedReference($source, $reference)';
}

/// A query asked for [reference], which names no entry of the register.
final class const UnknownReference(final String reference) extends GraphError {
  @override
  bool operator ==(Object other) =>
      other is UnknownReference && other.reference == reference;

  @override
  int get hashCode => Object.hash(UnknownReference, reference);

  @override
  String toString() => 'UnknownReference($reference)';
}

/// The status text [status] says nothing about force.
final class const UnsupportedStatus(final String status) extends GraphError {
  @override
  bool operator ==(Object other) =>
      other is UnsupportedStatus && other.status == status;

  @override
  int get hashCode => Object.hash(UnsupportedStatus, status);

  @override
  String toString() => 'UnsupportedStatus($status)';
}

/// The status an entry declares, already parsed.
sealed class const Status();

/// Declared as `accepted`.
final class const StatusAccepted() extends Status {
  @override
  bool operator ==(Object other) => other is StatusAccepted;

  @override
  int get hashCode => (StatusAccepted).hashCode;

  @override
  String toString() => 'StatusAccepted()';
}

/// Declared as `deprecated`.
final class const StatusDeprecated() extends Status {
  @override
  bool operator ==(Object other) => other is StatusDeprecated;

  @override
  int get hashCode => (StatusDeprecated).hashCode;

  @override
  String toString() => 'StatusDeprecated()';
}

/// Declared as `rejected`.
final class const StatusRejected() extends Status {
  @override
  bool operator ==(Object other) => other is StatusRejected;

  @override
  int get hashCode => (StatusRejected).hashCode;

  @override
  String toString() => 'StatusRejected()';
}

/// Declared as `superseded by ...`: a cached value that does not remove force by itself.
final class const StatusSuperseded() extends Status {
  @override
  bool operator ==(Object other) => other is StatusSuperseded;

  @override
  int get hashCode => (StatusSuperseded).hashCode;

  @override
  String toString() => 'StatusSuperseded()';
}

/// Any other text, kept as written in [text].
final class const StatusUnsupported(final String text) extends Status {
  @override
  bool operator ==(Object other) =>
      other is StatusUnsupported && other.text == text;

  @override
  int get hashCode => Object.hash(StatusUnsupported, text);

  @override
  String toString() => 'StatusUnsupported($text)';
}

/// A citation as written in an entry.
sealed class const Reference() {
  String get text;
}

/// A slug or legacy id of this register.
final class const LocalReference(@override final String text)
    extends Reference {
  @override
  bool operator ==(Object other) =>
      other is LocalReference && other.text == text;

  @override
  int get hashCode => Object.hash(LocalReference, text);

  @override
  String toString() => 'LocalReference($text)';
}

/// An entry of another register: the text contains `#`.
final class const CrossRegisterReference(@override final String text)
    extends Reference {
  @override
  bool operator ==(Object other) =>
      other is CrossRegisterReference && other.text == text;

  @override
  int get hashCode => Object.hash(CrossRegisterReference, text);

  @override
  String toString() => 'CrossRegisterReference($text)';
}

/// One entry of the register: the part of it that the graph reads.
final class const Entry({
  /// The entry's identity, unique within its register.
  required final String slug,

  /// The file the entry came from. It identifies the entry in error messages, and no query reads
  /// it.
  required final String file,

  /// An identifier kept from an older register, which also names the entry. Most entries have none.
  final Option<String> legacyId = const None<String>(),

  /// The declared status.
  required final Status status,

  /// The entries this one replaces entirely.
  required final ValueSeq<Reference> obsoletes,

  /// The entries this one amends, which remain in force.
  required final ValueSeq<Reference> updates,
}) {
  @override
  bool operator ==(Object other) =>
      other is Entry &&
      other.slug == slug &&
      other.file == file &&
      other.legacyId == legacyId &&
      other.status == status &&
      other.obsoletes == obsoletes &&
      other.updates == updates;

  @override
  int get hashCode =>
      Object.hash(Entry, slug, file, legacyId, status, obsoletes, updates);

  @override
  String toString() =>
      'Entry($slug, $file, $legacyId, $status, $obsoletes, $updates)';
}

/// The two authored relations between entries.
enum EdgeKind {
  /// The source entirely replaces the target.
  obsoletes,

  /// The source amends a target that remains in force.
  updates,
}

/// An authored citation whose target is an entry of this register.
final class const Edge(
  /// The slug of the entry that authored the edge.
  final String source,

  /// The slug of the entry the edge resolves to.
  final String target,

  /// The target as the source wrote it: a slug or a legacy id.
  final String reference,

  /// Whether the source obsoletes or updates the target.
  final EdgeKind kind,
) {
  @override
  bool operator ==(Object other) =>
      other is Edge &&
      other.source == source &&
      other.target == target &&
      other.reference == reference &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(Edge, source, target, reference, kind);

  @override
  String toString() => 'Edge($source, $target, $reference, $kind)';
}

/// Why an authored citation is pending.
enum PendingReason {
  /// It cites another register.
  crossRegister,

  /// It is local, and no entry has that slug or legacy id.
  unresolved,
}

/// An authored citation without a target in this register.
final class const PendingEdge(
  /// The slug of the entry that authored the edge.
  final String source,

  /// The target as the source wrote it.
  final String reference,

  /// Whether the source obsoletes or updates the target.
  final EdgeKind kind,

  /// Why the edge is pending.
  final PendingReason reason,
) {
  @override
  bool operator ==(Object other) =>
      other is PendingEdge &&
      other.source == source &&
      other.reference == reference &&
      other.kind == kind &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(PendingEdge, source, reference, kind, reason);

  @override
  String toString() => 'PendingEdge($source, $reference, $kind, $reason)';
}

/// What [buildGraph] does with a local reference that names no entry.
enum UnresolvedMode {
  /// Fail on the first one.
  failOnUnresolved,

  /// Keep each one as a pending edge with the reason [PendingReason.unresolved].
  keepUnresolved,
}

/// The force of an entry, derived from the graph.
enum Force {
  /// The entry remains in force.
  binding,

  /// A resolved obsoletes edge replaces the entry.
  superseded,

  /// The entry is deprecated.
  vacated,

  /// The entry is rejected.
  rejected,
}

/// A register with its citations resolved. Build one with [buildGraph].
final class const Graph(
  /// The entries, in register order.
  final ValueSeq<Entry> entries,

  /// The entry that each slug and each legacy id names.
  final ValueMap<String, Entry> references,

  /// The resolved edges, in authored order.
  final ValueSeq<Edge> edges,

  /// The pending edges, in authored order.
  final ValueSeq<PendingEdge> pendingEdges,
) {
  @override
  bool operator ==(Object other) =>
      other is Graph &&
      other.entries == entries &&
      other.references == references &&
      other.edges == edges &&
      other.pendingEdges == pendingEdges;

  @override
  int get hashCode =>
      Object.hash(Graph, entries, references, edges, pendingEdges);

  @override
  String toString() => 'Graph($entries, $references, $edges, $pendingEdges)';
}

/// Entries that obsolete each other, or one entry that obsoletes itself.
final class const ObsoletesCycle(
  /// The slugs of all entries of the cycle, in register order.
  final ValueSeq<String> members,
) {
  @override
  bool operator ==(Object other) =>
      other is ObsoletesCycle && other.members == members;

  @override
  int get hashCode => Object.hash(ObsoletesCycle, members);

  @override
  String toString() => 'ObsoletesCycle($members)';
}

/// One citation before resolution.
final class const _AuthoredEdge(
  /// The slug of the entry that authored the edge.
  final String source,

  /// The target as parsed.
  final Reference reference,

  /// Whether the source obsoletes or updates the target.
  final EdgeKind kind,
) {
  @override
  bool operator ==(Object other) =>
      other is _AuthoredEdge &&
      other.source == source &&
      other.reference == reference &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(_AuthoredEdge, source, reference, kind);

  @override
  String toString() => '_AuthoredEdge($source, $reference, $kind)';
}

/// The entries on the way from the entry where a search started to the one it looks at now.
sealed class const _Trail();

/// The search has not started.
final class const _TrailStart() extends _Trail {
  @override
  bool operator ==(Object other) => other is _TrailStart;

  @override
  int get hashCode => (_TrailStart).hashCode;

  @override
  String toString() => '_TrailStart()';
}

/// One more stop on the trail.
final class const _TrailStop(
  /// The slugs of the stop: one entry, or several that are known to obsolete each other.
  final ValueSet<String> members,

  /// Whether each of [members] is known to obsolete itself, directly or through others.
  final bool cyclic,

  /// The slugs that [members] obsolete and the search has not looked at yet.
  final ValueSeq<String> pending,

  /// The stop before this one, which obsoletes a member of this one.
  final _Trail before,
) extends _Trail {
  @override
  bool operator ==(Object other) =>
      other is _TrailStop &&
      other.members == members &&
      other.cyclic == cyclic &&
      other.pending == pending &&
      other.before == before;

  @override
  int get hashCode => Object.hash(_TrailStop, members, cyclic, pending, before);

  @override
  String toString() => '_TrailStop($members, $cyclic, $pending, $before)';
}

/// Resolves the citations of [entries].
///
/// Duplicate slugs are checked first, then legacy ids that already name an entry, then unresolved
/// local references, which fail unless [mode] is [UnresolvedMode.keepUnresolved]. Each check reports
/// the first offence in register order. An entry's obsoletes references come before its updates
/// references.
Result<Graph> buildGraph(
  ValueSeq<Entry> entries, {
  UnresolvedMode mode = .failOnUnresolved,
}) {
  switch (_indexSlugs(entries, .empty())) {
    case Err(:final error):
      return Err<Graph>(error);
    case Ok(value: final bySlug):
      switch (_indexLegacyIds(entries, bySlug)) {
        case Err(:final error):
          return Err<Graph>(error);
        case Ok(value: final references):
          final ValueSeq<_AuthoredEdge> authored = _authoredEdges(entries);
          return switch (_firstUnresolved(authored, references, mode)) {
            Some(value: final edge) => Err<Graph>(
              UnresolvedReference(edge.source, edge.reference.text),
            ),
            None() => Ok<Graph>(
              Graph(
                entries,
                references,
                _resolvedEdges(authored, references),
                _pendingEdges(authored, references),
              ),
            ),
          };
      }
  }
}

/// Adds the slug of each of [entries] to [index], failing on the first slug already there.
Result<ValueMap<String, Entry>> _indexSlugs(
  ValueSeq<Entry> entries,
  ValueMap<String, Entry> index,
) {
  while (true) {
    if (entries.isEmpty) {
      return Ok<ValueMap<String, Entry>>(index);
    }
    final Entry entry = entries[0];
    if (index.containsKey(entry.slug)) {
      return Err<ValueMap<String, Entry>>(
        DuplicateSlug(entry.slug, index[entry.slug], entry),
      );
    }
    (entries, index) = (entries.sublist(1), index.withEntry(entry.slug, entry));
  }
}

/// Adds the legacy id of each of [entries] to [index], failing on the first one already there.
Result<ValueMap<String, Entry>> _indexLegacyIds(
  ValueSeq<Entry> entries,
  ValueMap<String, Entry> index,
) {
  while (true) {
    if (entries.isEmpty) {
      return Ok<ValueMap<String, Entry>>(index);
    }
    final Entry entry = entries[0];
    switch (entry.legacyId) {
      case None():
        entries = entries.sublist(1);
        continue;
      case Some(value: final id):
        if (index.containsKey(id)) {
          return Err<ValueMap<String, Entry>>(
            DuplicateReference(id, index[id], entry),
          );
        }
        (entries, index) = (entries.sublist(1), index.withEntry(id, entry));
        continue;
    }
  }
}

/// Every citation of [entries], entry by entry, obsoletes before updates.
ValueSeq<_AuthoredEdge> _authoredEdges(ValueSeq<Entry> entries) {
  ValueSeq<_AuthoredEdge> acc = .empty();
  while (true) {
    if (entries.isEmpty) {
      return acc;
    }
    final Entry entry = entries[0];
    acc +=
        _authoredFrom(entry.slug, entry.obsoletes, .obsoletes) +
        _authoredFrom(entry.slug, entry.updates, .updates);
    entries = entries.sublist(1);
  }
}

/// The citations of one entry and one kind, in the order written.
ValueSeq<_AuthoredEdge> _authoredFrom(
  String source,
  ValueSeq<Reference> references,
  EdgeKind kind,
) {
  ValueSeq<_AuthoredEdge> acc = .empty();
  while (true) {
    if (references.isEmpty) {
      return acc;
    }
    acc += ValueSeq<_AuthoredEdge>([
      _AuthoredEdge(source, references[0], kind),
    ]);
    references = references.sublist(1);
  }
}

/// Whether [reference] is local and absent from [index].
bool _isUnresolved(Reference reference, ValueMap<String, Entry> index) =>
    switch (reference) {
      CrossRegisterReference() => false,
      LocalReference(:final text) => !index.containsKey(text),
    };

/// The first unresolved citation when [mode] forbids them, and none otherwise.
Option<_AuthoredEdge> _firstUnresolved(
  ValueSeq<_AuthoredEdge> authored,
  ValueMap<String, Entry> index,
  UnresolvedMode mode,
) {
  while (true) {
    if (mode == .keepUnresolved || authored.isEmpty) {
      return const None<_AuthoredEdge>();
    }
    if (_isUnresolved(authored[0].reference, index)) {
      return Some<_AuthoredEdge>(authored[0]);
    }
    authored = authored.sublist(1);
  }
}

/// The citations that resolve through [index], in order.
ValueSeq<Edge> _resolvedEdges(
  ValueSeq<_AuthoredEdge> authored,
  ValueMap<String, Entry> index,
) {
  ValueSeq<Edge> acc = .empty();
  while (true) {
    if (authored.isEmpty) {
      return acc;
    }
    acc += _resolvedEdge(authored[0], index);
    authored = authored.sublist(1);
  }
}

/// The edge that [authored] resolves to, or nothing.
ValueSeq<Edge> _resolvedEdge(
  _AuthoredEdge authored,
  ValueMap<String, Entry> index,
) => switch (authored.reference) {
  CrossRegisterReference() => .empty(),
  LocalReference(:final text) =>
    index.containsKey(text)
        ? ValueSeq<Edge>([
            Edge(authored.source, index[text].slug, text, authored.kind),
          ])
        : .empty(),
};

/// The citations that do not resolve through [index], in order.
ValueSeq<PendingEdge> _pendingEdges(
  ValueSeq<_AuthoredEdge> authored,
  ValueMap<String, Entry> index,
) {
  ValueSeq<PendingEdge> acc = .empty();
  while (true) {
    if (authored.isEmpty) {
      return acc;
    }
    acc += _pendingFor(authored[0], index);
    authored = authored.sublist(1);
  }
}

/// The pending edge that [authored] leaves, or nothing.
ValueSeq<PendingEdge> _pendingFor(
  _AuthoredEdge authored,
  ValueMap<String, Entry> index,
) => switch (authored.reference) {
  CrossRegisterReference(:final text) => ValueSeq<PendingEdge>([
    PendingEdge(authored.source, text, authored.kind, .crossRegister),
  ]),
  LocalReference(:final text) =>
    index.containsKey(text)
        ? .empty()
        : ValueSeq<PendingEdge>([
            PendingEdge(authored.source, text, authored.kind, .unresolved),
          ]),
};

/// The entry that the slug or legacy id [reference] names, if there is one.
Option<Entry> findEntry(Graph graph, String reference) =>
    graph.references.containsKey(reference)
    ? Some<Entry>(graph.references[reference])
    : const None<Entry>();

/// The entry that [reference] names, or [UnknownReference].
Result<Entry> entryOf(Graph graph, String reference) =>
    switch (findEntry(graph, reference)) {
      Some(value: final entry) => Ok<Entry>(entry),
      None() => Err<Entry>(UnknownReference(reference)),
    };

/// The resolved edges that [reference] authored: those of [kind], or all of them without one.
Result<ValueSeq<Edge>> outgoingFrom(
  Graph graph,
  String reference, {
  Option<EdgeKind> kind = const None<EdgeKind>(),
}) => switch (entryOf(graph, reference)) {
  Err(:final error) => Err<ValueSeq<Edge>>(error),
  Ok(value: final entry) => Ok<ValueSeq<Edge>>(
    _edgesFrom(graph.edges, entry.slug, kind),
  ),
};

/// The resolved edges that target [reference]: those of [kind], or all of them without one.
Result<ValueSeq<Edge>> incomingTo(
  Graph graph,
  String reference, {
  Option<EdgeKind> kind = const None<EdgeKind>(),
}) => switch (entryOf(graph, reference)) {
  Err(:final error) => Err<ValueSeq<Edge>>(error),
  Ok(value: final entry) => Ok<ValueSeq<Edge>>(
    _edgesTo(graph.edges, entry.slug, kind),
  ),
};

/// The pending edges that [reference] authored: those of [kind], or all of them without one.
Result<ValueSeq<PendingEdge>> pendingFrom(
  Graph graph,
  String reference, {
  Option<EdgeKind> kind = const None<EdgeKind>(),
}) => switch (entryOf(graph, reference)) {
  Err(:final error) => Err<ValueSeq<PendingEdge>>(error),
  Ok(value: final entry) => Ok<ValueSeq<PendingEdge>>(
    _pendingEdgesFrom(graph.pendingEdges, entry.slug, kind),
  ),
};

/// The slugs of the entries that entirely replace [reference], one for each edge.
Result<ValueSeq<String>> obsoletedBy(Graph graph, String reference) =>
    switch (incomingTo(
      graph,
      reference,
      kind: Some<EdgeKind>(EdgeKind.obsoletes),
    )) {
      Err(:final error) => Err<ValueSeq<String>>(error),
      Ok(value: final edges) => Ok<ValueSeq<String>>(_sources(edges)),
    };

/// The slugs of the entries that amend [reference], one for each edge.
Result<ValueSeq<String>> updatedBy(Graph graph, String reference) =>
    switch (incomingTo(
      graph,
      reference,
      kind: Some<EdgeKind>(EdgeKind.updates),
    )) {
      Err(:final error) => Err<ValueSeq<String>>(error),
      Ok(value: final edges) => Ok<ValueSeq<String>>(_sources(edges)),
    };

/// The force of [reference].
///
/// A resolved obsoletes edge wins over the declared status. A `superseded by ...` status without
/// such an edge is stale, so the entry still binds.
Result<Force> forceOf(Graph graph, String reference) {
  switch (entryOf(graph, reference)) {
    case Err(:final error):
      return Err<Force>(error);
    case Ok(value: final entry):
      if (_isObsoleted(graph.edges, entry.slug)) {
        return Ok<Force>(Force.superseded);
      }
      return switch (entry.status) {
        StatusAccepted() || StatusSuperseded() => Ok<Force>(Force.binding),
        StatusDeprecated() => Ok<Force>(Force.vacated),
        StatusRejected() => Ok<Force>(Force.rejected),
        StatusUnsupported(:final text) => Err<Force>(UnsupportedStatus(text)),
      };
  }
}

/// Whether [reference] remains in force. It fails when [forceOf] fails.
Result<bool> isBinding(Graph graph, String reference) =>
    switch (forceOf(graph, reference)) {
      Err(:final error) => Err<bool>(error),
      Ok(value: final force) => Ok<bool>(force == .binding),
    };

/// What went wrong, in words for a person: it names the files or the reference at fault.
String messageOf(GraphError error) => switch (error) {
  DuplicateSlug(:final slug, :final first, :final second) =>
    'duplicate slug "' +
        slug +
        '" in "' +
        first.file +
        '" and "' +
        second.file +
        '"',
  DuplicateReference(:final reference, :final first, :final second) =>
    'duplicate reference "' +
        reference +
        '" in "' +
        first.file +
        '" and "' +
        second.file +
        '"',
  UnresolvedReference(:final source, :final reference) =>
    '"' + source + '" points at unknown local entry "' + reference + '"',
  UnknownReference(:final reference) =>
    'unknown entry reference "' + reference + '"',
  UnsupportedStatus(:final status) => 'unsupported status "' + status + '"',
};

/// Whether one of [edges] obsoletes the entry [slug].
bool _isObsoleted(ValueSeq<Edge> edges, String slug) =>
    edges.any((edge) => edge.kind == .obsoletes && edge.target == slug);

/// Whether the filter [wanted] admits [kind]. No filter admits both kinds.
bool _admits(Option<EdgeKind> wanted, EdgeKind kind) => switch (wanted) {
  None() => true,
  Some(value: final only) => only == kind,
};

/// The [edges] with the source [slug] that [kind] admits, in order.
ValueSeq<Edge> _edgesFrom(
  ValueSeq<Edge> edges,
  String slug,
  Option<EdgeKind> kind,
) {
  ValueSeq<Edge> acc = .empty();
  while (true) {
    if (edges.isEmpty) {
      return acc;
    }
    if (edges[0].source == slug && _admits(kind, edges[0].kind)) {
      acc += ValueSeq<Edge>([edges[0]]);
      edges = edges.sublist(1);
      continue;
    }
    edges = edges.sublist(1);
  }
}

/// The [edges] with the target [slug] that [kind] admits, in order.
ValueSeq<Edge> _edgesTo(
  ValueSeq<Edge> edges,
  String slug,
  Option<EdgeKind> kind,
) {
  ValueSeq<Edge> acc = .empty();
  while (true) {
    if (edges.isEmpty) {
      return acc;
    }
    if (edges[0].target == slug && _admits(kind, edges[0].kind)) {
      acc += ValueSeq<Edge>([edges[0]]);
      edges = edges.sublist(1);
      continue;
    }
    edges = edges.sublist(1);
  }
}

/// The pending [edges] with the source [slug] that [kind] admits, in order.
ValueSeq<PendingEdge> _pendingEdgesFrom(
  ValueSeq<PendingEdge> edges,
  String slug,
  Option<EdgeKind> kind,
) {
  ValueSeq<PendingEdge> acc = .empty();
  while (true) {
    if (edges.isEmpty) {
      return acc;
    }
    if (edges[0].source == slug && _admits(kind, edges[0].kind)) {
      acc += ValueSeq<PendingEdge>([edges[0]]);
      edges = edges.sublist(1);
      continue;
    }
    edges = edges.sublist(1);
  }
}

/// The source of each of [edges], in order.
ValueSeq<String> _sources(ValueSeq<Edge> edges) {
  ValueSeq<String> acc = .empty();
  while (true) {
    if (edges.isEmpty) {
      return acc;
    }
    acc += ValueSeq<String>([edges[0].source]);
    edges = edges.sublist(1);
  }
}

/// The cycles of resolved obsoletes edges, in the register order of their first members.
///
/// Entries belong to one cycle when each leads to the other by following obsoletes edges, so two
/// rings that share an entry are one cycle, and no entry is in two. An entry that is superseded by
/// a member of a cycle, but does not lie on one, is not listed. Updates edges and pending edges
/// never form a cycle.
ValueSeq<ObsoletesCycle> obsoletesCycles(Graph graph) => _cyclesInOrder(
  graph.entries,
  _cyclesFrom(
    graph.edges,
    graph.entries,
    const _TrailStart(),
    .empty(),
    .empty(),
  ),
  .empty(),
);

/// [found] and the cycles that a depth-first search still finds.
///
/// The search follows obsoletes edges from each of [starts]. When it comes back to a stop of
/// [trail], everything from that stop on is one cycle and becomes one stop. When the last stop has
/// nothing pending, it can grow no more, and its members are [done].
ValueSeq<ValueSet<String>> _cyclesFrom(
  ValueSeq<Edge> edges,
  ValueSeq<Entry> starts,
  _Trail trail,
  ValueSet<String> done,
  ValueSeq<ValueSet<String>> found,
) {
  while (true) {
    switch (trail) {
      case _TrailStart():
        if (starts.isEmpty) {
          return found;
        }
        if (done.contains(starts[0].slug)) {
          (starts, trail) = (starts.sublist(1), const _TrailStart());
          continue;
        }
        (starts, trail) = (
          starts.sublist(1),
          _stopAt(edges, starts[0].slug, const _TrailStart()),
        );
        continue;
      case _TrailStop(
        :final members,
        :final cyclic,
        :final pending,
        :final before,
      ):
        if (pending.isEmpty) {
          (trail, done, found) = (
            before,
            done.union(members),
            cyclic ? found + ValueSeq<ValueSet<String>>([members]) : found,
          );
          continue;
        }
        final _Trail rest = _TrailStop(
          members,
          cyclic,
          pending.sublist(1),
          before,
        );
        if (done.contains(pending[0])) {
          trail = rest;
          continue;
        }
        if (_isOnTrail(rest, pending[0])) {
          trail = _closedAt(rest, pending[0]);
          continue;
        }
        trail = _stopAt(edges, pending[0], rest);
        continue;
    }
  }
}

/// The trail [before] with one more stop, the entry [slug].
_Trail _stopAt(ValueSeq<Edge> edges, String slug, _Trail before) => _TrailStop(
  ValueSet<String>([slug]),
  false,
  _obsoletedFrom(edges, slug),
  before,
);

/// The slugs that the entry [slug] obsoletes, in the order of [edges].
ValueSeq<String> _obsoletedFrom(ValueSeq<Edge> edges, String slug) {
  ValueSeq<String> acc = .empty();
  while (true) {
    if (edges.isEmpty) {
      return acc;
    }
    if (edges[0].kind == .obsoletes && edges[0].source == slug) {
      acc += ValueSeq<String>([edges[0].target]);
      edges = edges.sublist(1);
      continue;
    }
    edges = edges.sublist(1);
  }
}

/// Whether [slug] is a member of one of the stops of [trail].
bool _isOnTrail(_Trail trail, String slug) {
  while (true) {
    switch (trail) {
      case _TrailStart():
        return false;
      case _TrailStop(:final members, :final before):
        if (members.contains(slug)) {
          return true;
        }
        trail = before;
        continue;
    }
  }
}

/// [trail] with every stop from the one that has [slug] on joined into one cycle.
_Trail _closedAt(_Trail trail, String slug) {
  while (true) {
    switch (trail) {
      case _TrailStart():
        return const _TrailStart();
      case _TrailStop(:final members, :final pending, :final before):
        if (members.contains(slug)) {
          return _TrailStop(members, true, pending, before);
        }
        trail = _joined(members, pending, before);
        continue;
    }
  }
}

/// The trail [before] with [members] and [pending] added to its last stop.
_Trail _joined(
  ValueSet<String> members,
  ValueSeq<String> pending,
  _Trail before,
) => switch (before) {
  _TrailStart() => const _TrailStart(),
  _TrailStop(
    members: final others,
    :final cyclic,
    pending: final more,
    before: final start,
  ) =>
    _TrailStop(others.union(members), cyclic, pending + more, start),
};

/// The cycles among [cycles] that have one of [entries] and none of [reported], each with its
/// members in the order of [entries].
ValueSeq<ObsoletesCycle> _cyclesInOrder(
  ValueSeq<Entry> entries,
  ValueSeq<ValueSet<String>> cycles,
  ValueSet<String> reported,
) {
  ValueSeq<ObsoletesCycle> acc = .empty();
  while (true) {
    if (entries.isEmpty) {
      return acc;
    }
    if (reported.contains(entries[0].slug)) {
      entries = entries.sublist(1);
      continue;
    }
    switch (_cycleWith(cycles, entries[0].slug)) {
      case None():
        entries = entries.sublist(1);
        continue;
      case Some(value: final cycle):
        acc += ValueSeq<ObsoletesCycle>([
          ObsoletesCycle(_slugsIn(entries, cycle)),
        ]);
        (entries, reported) = (entries.sublist(1), reported.union(cycle));
        continue;
    }
  }
}

/// The first of [cycles] that has the member [slug], if there is one.
Option<ValueSet<String>> _cycleWith(
  ValueSeq<ValueSet<String>> cycles,
  String slug,
) {
  while (true) {
    if (cycles.isEmpty) {
      return const None<ValueSet<String>>();
    }
    if (cycles[0].contains(slug)) {
      return Some<ValueSet<String>>(cycles[0]);
    }
    cycles = cycles.sublist(1);
  }
}

/// The slugs of those [entries] whose slug is in [slugs], in register order.
ValueSeq<String> _slugsIn(ValueSeq<Entry> entries, ValueSet<String> slugs) {
  ValueSeq<String> acc = .empty();
  while (true) {
    if (entries.isEmpty) {
      return acc;
    }
    if (slugs.contains(entries[0].slug)) {
      acc += ValueSeq<String>([entries[0].slug]);
      entries = entries.sublist(1);
      continue;
    }
    entries = entries.sublist(1);
  }
}
