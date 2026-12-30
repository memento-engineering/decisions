import 'dart:io';

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import 'entry.dart';
import 'graph.dart';
import 'lint.dart';

/// Lowest decision-entry spec this artifact reads.
const decisionEntrySpecMinimum = 1;

/// Highest decision-entry spec this artifact reads.
const decisionEntrySpecMaximum = 1;

/// The slug limit each register a run reads applies.
///
/// A register's slug limit is a setting its caller supplies: a station that
/// composes the verbs names each register's limit in [byRegister], keyed by
/// origin register (the `<repo>` of `<repo>#<slug>`), and every register it
/// does not name applies [fallback]. Keying by origin register rather than
/// by path means a candidate copy of a register, linted at
/// `<tmp>/<repo>/docs/decisions`, resolves the same limit as the register
/// itself.
final class DecisionSlugLimits {
  /// Creates limits that apply [byRegister] where it names a register and
  /// [fallback] everywhere else.
  const DecisionSlugLimits({
    this.fallback = defaultMaxSlugLength,
    this.byRegister = const <String, int>{},
  }) : assert(fallback > 0, 'a slug limit must be positive');

  /// Creates limits that apply [maxSlugLength] to every register.
  const DecisionSlugLimits.uniform(int maxSlugLength)
    : this(fallback: maxSlugLength);

  /// The limit of every register [byRegister] does not name.
  final int fallback;

  /// Per-register limits, keyed by origin register.
  final Map<String, int> byRegister;

  /// The limit the register named [originRegister] applies; [fallback] when
  /// it is null or unnamed.
  int forRegister(String? originRegister) =>
      byRegister[originRegister] ?? fallback;

  /// The limit the register at [registerPath] applies, by the origin
  /// register its path names; [fallback] when no origin can be inferred.
  int forRegisterPath(String registerPath) {
    final String origin;
    try {
      origin = decisionOriginRegister(p.absolute(p.normalize(registerPath)));
    } on DecisionRegisterUnionException {
      return fallback;
    }
    return forRegister(origin);
  }
}

/// Reads the register at [registerPath] as its origin register and its graph,
/// under the limit [slugLimits] gives it.
///
/// Every error stops the read: [DecisionRegisterUnionException] when no origin
/// register can be inferred, [DecisionParseException] on the first malformed
/// entry, [DecisionGraphException] when the entries form no graph, and
/// [FileSystemException] when a file cannot be read.
({String originRegister, DecisionGraph graph}) readDecisionGraph(
  String registerPath, {
  DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
}) {
  final originRegister = decisionOriginRegister(
    p.absolute(p.normalize(registerPath)),
  );
  return (
    originRegister: originRegister,
    graph: DecisionGraph(
      readRegister(
        registerPath,
        maxSlugLength: slugLimits.forRegister(originRegister),
      ),
    ),
  );
}

/// One parsed register inside a [DecisionRegisterUnion].
final class DecisionRegisterSnapshot {
  /// Creates a snapshot over already-parsed [entries].
  ///
  /// The reading constructors infer [originRegister] from the register
  /// directory; this one takes it from a caller that already holds its
  /// entries, such as a roster assembled in memory.
  factory DecisionRegisterSnapshot({
    required String originRegister,
    required String originPath,
    required Iterable<DecisionEntry> entries,
  }) => DecisionRegisterSnapshot._(
    originRegister: originRegister,
    originPath: originPath,
    graph: DecisionGraph(entries),
  );

  const DecisionRegisterSnapshot._({
    required this.originRegister,
    required this.originPath,
    required this.graph,
  });

  /// Cross-register namespace inferred from the register path.
  final String originRegister;

  /// Alias for [originRegister] when treating the snapshot as a register.
  String get name => originRegister;

  /// Normalized register-directory path supplied by the caller.
  final String originPath;

  /// Alias for [originPath] when treating the snapshot as a register.
  String get path => originPath;

  /// Parsed, immutable graph for this register.
  final DecisionGraph graph;
}

/// A parsed, deterministic union shared by register readers.
final class DecisionRegisterUnion implements DecisionRoster {
  DecisionRegisterUnion._({
    required List<DecisionRegisterSnapshot> registers,
    required List<DecisionLintDiagnostic> diagnostics,
  }) : registers = List<DecisionRegisterSnapshot>.unmodifiable(registers),
       diagnostics = List<DecisionLintDiagnostic>.unmodifiable(diagnostics);

  /// Reads [registerPaths], retaining a diagnostic for each malformed entry
  /// and for each local edge that does not resolve, while refusing inputs that
  /// cannot form a supported, unambiguous union.
  ///
  /// No slug limit leaves an entry out: an entry whose slug is over the limit
  /// is read like any other, and held to the same rules of the union.
  ///
  /// An entry that authors an unresolved local edge stays in the union, and
  /// its graph keeps the edge in [DecisionGraph.pendingEdges].
  ///
  /// Each register's own limit in [slugLimits] only decides which slugs are
  /// counted, in one [DecisionLintRules.slugOverLimit] diagnostic for the
  /// register.
  factory DecisionRegisterUnion.fromRegisterPaths(
    Iterable<String> registerPaths, {
    DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
  }) {
    final paths = registerPaths.map(p.normalize).toList(growable: false);
    if (paths.isEmpty) {
      throw const DecisionRegisterUnionException(
        'at least one register directory is required',
      );
    }

    final diagnostics = <DecisionLintDiagnostic>[];
    final registersByName = <String, DecisionRegisterSnapshot>{};
    for (final path in paths) {
      final name = decisionOriginRegister(p.absolute(path));
      final previous = registersByName[name];
      if (previous != null) {
        throw DecisionRegisterUnionException(
          'duplicate origin register "$name" for '
          '"${previous.originPath}" and "$path"',
        );
      }

      final unparsedFiles = <String>[];
      final entries = readRegister(
        path,
        maxSlugLength: null,
        onParseError: (error) {
          unparsedFiles.add(error.file);
          diagnostics.add(DecisionLintDiagnostic.fromParseException(error));
        },
      );
      for (final entry in entries) {
        if (entry.spec < decisionEntrySpecMinimum ||
            entry.spec > decisionEntrySpecMaximum) {
          throw DecisionRegisterUnionException(
            '"${entry.file}" declares unsupported decision spec ${entry.spec}; '
            'supported range is $decisionEntrySpecMinimum through '
            '$decisionEntrySpecMaximum',
          );
        }
      }
      final limit = slugLimits.forRegister(name);
      final overLimit = entries
          .where((entry) => entry.slug.length > limit)
          .length;
      if (overLimit > 0) {
        diagnostics.add(
          DecisionLintDiagnostic.slugsOverLimit(
            registerPath: path,
            count: overLimit,
            limit: limit,
          ),
        );
      }
      registersByName[name] = DecisionRegisterSnapshot._(
        originRegister: name,
        originPath: path,
        graph: DecisionGraph.reportingUnresolved(
          entries,
          onUnresolved: (source, reference) {
            diagnostics.add(
              DecisionLintDiagnostic.danglingLocalEdge(
                file: source.file,
                reference: reference,
                unparsedFiles: unparsedFiles,
              ),
            );
          },
        ),
      );
    }

    final registers = registersByName.values.toList(growable: false)
      ..sort(
        (left, right) => left.originRegister.compareTo(right.originRegister),
      );
    diagnostics.sort(DecisionLintDiagnostic.compare);
    return DecisionRegisterUnion._(
      registers: registers,
      diagnostics: diagnostics,
    );
  }

  /// Parsed registers in deterministic origin-register order.
  @override
  final List<DecisionRegisterSnapshot> registers;

  /// The same parsed registers, named for their snapshot role.
  List<DecisionRegisterSnapshot> get snapshots => registers;

  /// Entries that could not be parsed, local edges that do not resolve and
  /// each register's count of slugs over its limit, in deterministic
  /// file/rule/message order.
  final List<DecisionLintDiagnostic> diagnostics;

  /// Finds the register named [originRegister], or returns null when absent.
  @override
  DecisionRegisterSnapshot? findRegister(String originRegister) {
    for (final register in registers) {
      if (register.originRegister == originRegister) return register;
    }
    return null;
  }
}

/// Sibling registers a verb resolves `<repo>#<slug>` citations against.
///
/// A roster is ADVISORY. A register missing from it means the citation cannot
/// be checked from here, not that it is wrong: a single checkout legitimately
/// sees one register while the graph spans several. Consumers therefore exempt
/// what they cannot see and check only what they can.
abstract interface class DecisionRoster {
  /// Registers in deterministic origin-register order.
  List<DecisionRegisterSnapshot> get registers;

  /// Finds the register named [originRegister], or returns null when absent.
  DecisionRegisterSnapshot? findRegister(String originRegister);
}

/// A roster read from register directories on disk.
final class DecisionRegisterRoster implements DecisionRoster {
  /// Creates the roster of a verb that can see no sibling register.
  const DecisionRegisterRoster.empty() : registers = const [];

  const DecisionRegisterRoster._(this.registers);

  /// Reads every directory in [registerPaths] that exists and parses.
  ///
  /// A path that is absent, malformed, or cannot form an unambiguous graph is
  /// skipped, and a name claimed by two paths resolves to neither: a roster
  /// never fails the verb that asked for it, and never resolves a citation it
  /// cannot resolve unambiguously. Each register is read under its own limit
  /// in [slugLimits].
  factory DecisionRegisterRoster.fromRegisterPaths(
    Iterable<String> registerPaths, {
    DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
  }) {
    final byName = <String, DecisionRegisterSnapshot>{};
    final ambiguous = <String>{};
    for (final path in registerPaths) {
      final normalized = p.normalize(path);
      if (!Directory(normalized).existsSync()) continue;
      final String name;
      try {
        name = decisionOriginRegister(p.absolute(normalized));
      } on DecisionRegisterUnionException {
        continue;
      }
      if (byName.containsKey(name)) {
        ambiguous.add(name);
        continue;
      }
      try {
        byName[name] = DecisionRegisterSnapshot(
          originRegister: name,
          originPath: normalized,
          entries: readRegister(
            normalized,
            maxSlugLength: slugLimits.forRegister(name),
            onParseError: (_) {},
          ),
        );
      } on DecisionParseException {
        continue;
      } on DecisionGraphException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
    byName.removeWhere((name, _) => ambiguous.contains(name));
    final registers = byName.values.toList()
      ..sort(
        (left, right) => left.originRegister.compareTo(right.originRegister),
      );
    return DecisionRegisterRoster._(
      List<DecisionRegisterSnapshot>.unmodifiable(registers),
    );
  }

  @override
  final List<DecisionRegisterSnapshot> registers;

  @override
  DecisionRegisterSnapshot? findRegister(String originRegister) {
    for (final register in registers) {
      if (register.originRegister == originRegister) return register;
    }
    return null;
  }
}

/// A `<register>#<reference>` citation, split into its two halves.
final class DecisionReference {
  /// Creates a qualified citation.
  const DecisionReference({required this.register, required this.reference});

  /// Splits [value] at its first `#`.
  ///
  /// Returns null when [value] carries no `#` at all, and also when either
  /// half is empty — an unusable qualified citation resolves to nothing.
  static DecisionReference? parse(String value) {
    final separator = value.indexOf('#');
    if (separator <= 0 || separator == value.length - 1) return null;
    return DecisionReference(
      register: value.substring(0, separator),
      reference: value.substring(separator + 1),
    );
  }

  /// Whether [value] is qualified at all, well-formed or not.
  static bool isQualified(String value) => value.contains('#');

  /// The origin register named before the `#`.
  final String register;

  /// The slug or legacy id named after the `#`.
  final String reference;

  @override
  String toString() => '$register#$reference';
}

/// Cross-register edge resolution over any [DecisionRoster].
extension DecisionRosterEdges on DecisionRoster {
  /// Resolves [reference] to its entry, or null when the named register is
  /// absent from this roster or holds no such slug or legacy id.
  DecisionEntry? resolveReference(DecisionReference reference) =>
      findRegister(reference.register)?.graph.findEntry(reference.reference);

  /// Qualified references to entries elsewhere in the roster whose authored
  /// [kind] edge targets [target] in [originRegister], sorted.
  ///
  /// Registers named [originRegister] are skipped: that register's own edges
  /// resolve locally, and the roster may hold a staler copy of it.
  List<String> crossRegisterSourcesOf({
    required String originRegister,
    required DecisionEntry target,
    required DecisionEdgeKind kind,
  }) {
    final handles = <String>{
      '$originRegister#${target.slug}',
      if (target.legacyId case final legacyId?) '$originRegister#$legacyId',
    };
    final sources = <String>[];
    for (final register in registers) {
      if (register.originRegister == originRegister) continue;
      for (final entry in register.graph.entries.values) {
        final authored = switch (kind) {
          DecisionEdgeKind.obsoletes => entry.obsoletes,
          DecisionEdgeKind.updates => entry.updates,
        };
        if (authored.any(handles.contains)) {
          sources.add('${register.originRegister}#${entry.slug}');
        }
      }
    }
    return sources..sort();
  }

  /// Qualified values in [cached] this roster cannot resolve, sorted.
  ///
  /// A cached back-edge into a register the roster does not carry is exempt
  /// rather than stale: the checkout simply cannot see the other side.
  List<String> unresolvableCached(Iterable<String> cached) {
    final unresolvable = <String>[];
    for (final value in cached) {
      if (!DecisionReference.isQualified(value)) continue;
      final reference = DecisionReference.parse(value);
      if (reference == null) continue;
      if (findRegister(reference.register) != null) continue;
      unresolvable.add(value);
    }
    return unresolvable..sort();
  }
}

/// The force-cache references [target] must carry for one edge [kind].
///
/// A local source contributes its slug. A roster source in another register
/// contributes `<repo>#<slug>`. A qualified value already in [cached] whose
/// register is absent from [roster] is carried through unchanged: this
/// checkout cannot see the other side, so the value is exempt rather than
/// stale. The result is sorted, and is what `decisions lint` checks the
/// cache against and what a force mutation writes.
List<String> expectedForceCache({
  required DecisionRoster roster,
  required String? originRegister,
  required DecisionEntry target,
  required Iterable<DecisionEntry> localSources,
  required Iterable<String> cached,
  required DecisionEdgeKind kind,
}) => <String>[
  for (final source in localSources) source.slug,
  if (originRegister != null)
    ...roster.crossRegisterSourcesOf(
      originRegister: originRegister,
      target: target,
      kind: kind,
    ),
  ...roster.unresolvableCached(cached),
]..sort();

/// What a roster-wide surface begins with.
const _rosterMarker = 'roster:';

/// Whether [surface], as authored, is roster-wide: it names a path of the
/// whole roster and may match nothing in a single checkout.
///
/// This is the one test of an authored surface for the `roster:` marker.
/// [isRosterWideSurfaceUnmatched] is the only other place that spells the
/// marker, because it reads the text of a lint diagnostic and not a surface.
bool isRosterWideSurface(String surface) => surface.startsWith(_rosterMarker);

/// [normalized] with a leading `roster:` read as `*/`, and any other surface
/// unchanged.
String _readRosterMarker(String normalized) => isRosterWideSurface(normalized)
    ? '*/${normalized.substring(_rosterMarker.length)}'
    : normalized;

/// One authored surface, read in the namespace of the register that holds it.
///
/// This is the one reading of a surface: [matchesDecisionSurface] and every
/// other consumer that asks what a surface governs go through it.
final class DecisionSurface {
  /// Creates the reading of [surface] as [originRegister] authors it.
  DecisionSurface({required String originRegister, required String surface})
    : this._(originRegister, _readRosterMarker(surface.replaceAll('\\', '/')));

  DecisionSurface._(String originRegister, String normalized)
    : namesEveryRegister = normalized.startsWith('*/'),
      qualified = normalized.startsWith('*/')
          ? normalized
          : '$originRegister/$normalized';

  /// The surface with the register it names in front, `/` separated.
  ///
  /// A surface beginning with `*/` is already qualified as a wildcard, and a
  /// `roster:<path>` surface is read as `*/<path>`. Every other one gets its
  /// origin register.
  final String qualified;

  /// Whether the surface begins with `*/` or `roster:` and so names every
  /// register.
  final bool namesEveryRegister;

  late final Glob _glob = Glob(qualified, context: p.posix);

  /// Whether this surface governs [rosterRelativePath], a concrete path
  /// qualified with its register.
  ///
  /// Throws a [FormatException] when the surface is a malformed glob.
  bool matches(String rosterRelativePath) =>
      _glob.matches(_normalizeSurfaceQuery(rosterRelativePath));
}

/// Whether [surfaces] govern [rosterRelativePath] for [originRegister].
///
/// Each surface is read as [DecisionSurface] reads it, in order, stopping at
/// the first that matches.
bool matchesDecisionSurface({
  required String originRegister,
  required Iterable<String> surfaces,
  required String rosterRelativePath,
}) => surfaces.any(
  (surface) => DecisionSurface(
    originRegister: originRegister,
    surface: surface,
  ).matches(rosterRelativePath),
);

/// The register a roster-qualified surface query names: the first path
/// segment of [rosterRelativePath] once normalised as [matchesDecisionSurface]
/// normalises it.
///
/// The segment is taken literally. A query with no `/` is its own segment
/// (`README.md`), an absolute query gives the empty segment, and a wildcard
/// segment (`*`) is returned as written: a query names a concrete path, so
/// none of these names a register.
String decisionSurfaceRegister(String rosterRelativePath) {
  final normalized = _normalizeSurfaceQuery(rosterRelativePath);
  final separator = normalized.indexOf('/');
  return separator < 0 ? normalized : normalized.substring(0, separator);
}

/// Normalises a surface query: backslashes become `/`, then posix
/// normalisation. Shared by the matcher and the register reader so the two
/// can never read a query differently.
String _normalizeSurfaceQuery(String rosterRelativePath) =>
    p.posix.normalize(rosterRelativePath.replaceAll('\\', '/'));

/// Thrown when register inputs cannot form a deterministic shared union.
class DecisionRegisterUnionException implements Exception {
  /// Creates a union exception with [message].
  const DecisionRegisterUnionException(this.message);

  /// What prevented union construction.
  final String message;

  @override
  String toString() => 'DecisionRegisterUnionException: $message';
}

/// Infers the cross-register namespace a register directory publishes under.
///
/// A provisioned grid worktree under
/// `<repo>/.grid/worktrees/<substation>/<bead>/docs/decisions` names the
/// substation rather than the bead or the checkout holding it: the grid
/// provisions a store's lanes in a checkout whose directory need not carry
/// the store's name (`genesis-grid/.grid/worktrees/genesis/<bead>` is the
/// `genesis` register).
///
/// Otherwise `<repo>/docs/decisions` names `<repo>`. When `<repo>` is a
/// linked git worktree, its `.git` a file reading
/// `gitdir: <main>/.git/worktrees/<id>`, the register names the main checkout
/// the worktree belongs to, so a worktree such as
/// `<main>/.claude/worktrees/<id>` publishes under the same name as the
/// checkout it was made from. The main checkout is found by reading the
/// worktree's `commondir` file or, without one, by walking up from
/// `<main>/.git/worktrees/<id>`; nothing is spawned and nothing leaves the
/// disk. A `.git` file this cannot follow (a submodule, a separate git
/// directory, a broken pointer) falls back to the directory-name rule.
///
/// Both rules read the path's segments, so pass an absolute path: a relative
/// `docs/decisions` has no `<repo>` segment and names `decisions`.
String decisionOriginRegister(String registerPath) {
  final parts = p.split(p.normalize(registerPath));
  if (parts.length >= 3 &&
      parts.last == 'decisions' &&
      parts[parts.length - 2] == 'docs') {
    if (parts.length >= 6 &&
        parts[parts.length - 6] == '.grid' &&
        parts[parts.length - 5] == 'worktrees') {
      return parts[parts.length - 4];
    }
    return _linkedWorktreeRepository(p.joinAll(parts.take(parts.length - 2))) ??
        parts[parts.length - 3];
  }
  final name = p.basename(p.normalize(registerPath));
  if (name.isEmpty || name == p.separator) {
    throw DecisionRegisterUnionException(
      'cannot infer an origin register from "$registerPath"',
    );
  }
  return name;
}

/// Names the main checkout of the linked git worktree rooted at
/// [checkoutRoot], or returns null when [checkoutRoot] is not one this can
/// follow.
///
/// Only the small pointer files git itself writes are read: the worktree's
/// `.git` file and its git directory's `commondir`. Every failure to read or
/// follow them is a null rather than an exception, so the caller keeps its
/// directory-name rule.
String? _linkedWorktreeRepository(String checkoutRoot) {
  try {
    final root = p.absolute(checkoutRoot);
    // A main checkout's `.git` is a directory, for which File.existsSync is
    // false: only a linked checkout's pointer file is followed.
    final dotGit = File(p.join(root, '.git'));
    if (!dotGit.existsSync()) return null;
    final pointer = dotGit
        .readAsLinesSync()
        .map((line) => line.trim())
        .where((line) => line.startsWith('gitdir:'))
        .firstOrNull;
    if (pointer == null) return null;
    final target = pointer.substring('gitdir:'.length).trim();
    if (target.isEmpty) return null;
    final gitDir = p.normalize(p.join(root, target));

    final String commonDir;
    final commonDirFile = File(p.join(gitDir, 'commondir'));
    if (commonDirFile.existsSync()) {
      final recorded = commonDirFile.readAsStringSync().trim();
      if (recorded.isEmpty) return null;
      commonDir = p.normalize(p.join(gitDir, recorded));
    } else if (p.basename(p.dirname(gitDir)) == 'worktrees') {
      commonDir = p.dirname(p.dirname(gitDir));
    } else {
      return null;
    }

    final base = p.basename(commonDir);
    final name = base == '.git'
        ? p.basename(p.dirname(commonDir))
        // A bare repository's directory is conventionally `<name>.git`.
        : base.endsWith('.git')
        ? base.substring(0, base.length - '.git'.length)
        : base;
    if (name.isEmpty || name == p.separator || name == '.' || name == '..') {
      return null;
    }
    return name;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}
