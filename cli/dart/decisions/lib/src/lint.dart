import 'dart:io';

import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';
import 'package:path/path.dart' as p;

import 'entry.dart';
import 'graph.dart';
import 'register_union.dart';
import 'retired_stub.dart';

/// UI-drivable contract for decision-register linting.
abstract interface class DecisionLinter {
  /// Validates one register against [repoRoot].
  DecisionLintResult lint({
    required String registerPath,
    required String repoRoot,
  });
}

/// Stable identifiers emitted by [DecisionLintService].
abstract final class DecisionLintRules {
  static const entrySchema = 'entry.schema';
  static const identityFilename = 'identity.filename';
  static const identityDuplicateSlug = 'identity.duplicate-slug';
  static const identityDuplicateReference = 'identity.duplicate-reference';
  static const statusProposed = 'status.proposed';
  static const edgeInvalidReference = 'edge.invalid-reference';
  static const edgeDanglingLocal = 'edge.dangling-local';
  static const edgeAmbiguousLocal = 'edge.ambiguous-local';
  static const edgeDanglingCrossRegister = 'edge.dangling-cross-register';
  static const edgeObsoletesCycle = 'edge.obsoletes-cycle';
  static const forceObsoletedBy = 'force.obsoleted-by';
  static const forceUpdatedBy = 'force.updated-by';
  static const forceStatus = 'force.status';
  static const retiredBodyPresent = 'retired.body-present';
  static const surfaceUnmatched = 'surface.unmatched';
  static const specUnsupported = 'spec.unsupported';

  /// Slugs over a register's limit that were read all the same.
  ///
  /// Only the register union gives it. Lint reports such a slug as
  /// [entrySchema], so this rule is not in [stopForceCheck].
  static const slugOverLimit = 'slug.over-limit';

  /// The rules whose findings leave the register without a sound graph.
  ///
  /// One such finding stops lint before it derives force or looks for a cycle.
  /// See [DecisionLintResult.forceBlockers].
  static const stopForceCheck = <String>{
    entrySchema,
    identityFilename,
    identityDuplicateSlug,
    identityDuplicateReference,
    edgeInvalidReference,
    edgeDanglingLocal,
    edgeAmbiguousLocal,
  };
}

/// One deterministic lint violation.
final class DecisionLintDiagnostic {
  const DecisionLintDiagnostic({
    required this.ruleId,
    required this.file,
    required this.message,
  });

  /// Creates the same per-entry diagnostic used when parsing fails in lint or
  /// another read-only consumer.
  factory DecisionLintDiagnostic.fromParseException(
    DecisionParseException error, {
    String? file,
  }) => DecisionLintDiagnostic(
    ruleId: switch (error.failure) {
      DecisionParseFailure.schema => DecisionLintRules.entrySchema,
      DecisionParseFailure.filename => DecisionLintRules.identityFilename,
    },
    file: file ?? error.file,
    message: error.message,
  );

  /// Creates the diagnostic for a local [reference], authored by the entry in
  /// [file], that resolves to no entry: the same one in lint and in another
  /// read-only consumer.
  ///
  /// [unparsedFiles] are the paths of the register's files that did not parse,
  /// in sorted path order. When [reference] is a slug and one of them is named
  /// for it, the message names the first such file as the cause. Only file
  /// names are compared, so a legacy id is never matched.
  factory DecisionLintDiagnostic.danglingLocalEdge({
    required String file,
    required String reference,
    required Iterable<String> unparsedFiles,
  }) {
    final holder = isDecisionSlug(reference)
        ? unparsedFiles
              .where((path) => decisionFileSlug(path) == reference)
              .firstOrNull
        : null;
    final cause = holder == null
        ? ''
        : ': ${p.basename(holder)} holds it and does not parse';
    return DecisionLintDiagnostic(
      ruleId: DecisionLintRules.edgeDanglingLocal,
      file: file,
      message: 'authored reference "$reference" does not resolve$cause',
    );
  }

  /// Creates the one diagnostic a read with no slug limit gives for the
  /// register at [registerPath], when [count] of its slugs are over [limit].
  factory DecisionLintDiagnostic.slugsOverLimit({
    required String registerPath,
    required int count,
    required int limit,
  }) => DecisionLintDiagnostic(
    ruleId: DecisionLintRules.slugOverLimit,
    file: registerPath,
    message:
        '$count slug(s) over the limit of $limit, read all the same: lint '
        "refuses them; --max-slug-length <n> names a register's own limit",
  );

  /// Orders diagnostics deterministically by file, rule id, then message.
  static int compare(
    DecisionLintDiagnostic left,
    DecisionLintDiagnostic right,
  ) {
    final fileOrder = left.file.compareTo(right.file);
    if (fileOrder != 0) return fileOrder;
    final ruleOrder = left.ruleId.compareTo(right.ruleId);
    if (ruleOrder != 0) return ruleOrder;
    return left.message.compareTo(right.message);
  }

  final String ruleId;
  final String file;
  final String message;

  Map<String, Object> toJson() => {
    'ruleId': ruleId,
    'file': file,
    'message': message,
  };
}

/// Whether [diagnostic] is an unmatched roster-wide surface.
///
/// Roster-aware consumers may exempt `roster:<path>` surfaces that are
/// intentionally unresolved in a single checkout while retaining every other
/// lint diagnostic.
bool isRosterWideSurfaceUnmatched(DecisionLintDiagnostic diagnostic) =>
    diagnostic.ruleId == DecisionLintRules.surfaceUnmatched &&
    diagnostic.message.startsWith('surface "roster:');

/// Whether [entry]'s status line says it is in force.
///
/// Only the status line is read, so a grep of the register gives the same
/// answer. An entry whose status is `superseded by <slug>`, `deprecated` or
/// `rejected` is out of force; every other entry, one that another entry only
/// updates included, is in force.
///
/// Lint decides two things by it: the surfaces of an entry in force must
/// resolve (`surface.unmatched`), and the body of an entry out of force must
/// be its stub (`retired.body-present`). Every lint caller (plain lint,
/// `--gate`, and the candidate lint of the verbs that write) reaches it
/// through [DecisionLintService.lint].
///
/// [DecisionGraph.isBinding] derives force from the authored edges instead,
/// and can differ while a force cache is stale.
bool isInForce(DecisionEntry entry) =>
    !(entry.status == 'deprecated' ||
        entry.status == 'rejected' ||
        entry.status.startsWith('superseded by '));

/// The command that cuts [entry], an entry out of force, to its stub.
///
/// A vacated entry names no successor of its own, so the command then ends in
/// a `<slug>` placeholder for the caller to fill in.
String decisionPruneCommand(DecisionEntry entry) {
  final successor = entry.status == 'deprecated' ? ' --successor <slug>' : '';
  return 'decisions prune ${entry.slug}$successor';
}

bool _stopsForceCheck(DecisionLintDiagnostic diagnostic) =>
    DecisionLintRules.stopForceCheck.contains(diagnostic.ruleId);

/// A lint result split for CI by [isRosterWideSurfaceUnmatched].
///
/// `decisions lint --gate` reads [result], which keeps every diagnostic the
/// shared predicate does not exempt, so each one stays fatal. The gate holds
/// no matching logic of its own.
final class DecisionLintGate {
  /// Partitions [lint]'s diagnostics, keeping their original order.
  factory DecisionLintGate(DecisionLintResult lint) {
    final kept = <DecisionLintDiagnostic>[];
    final exempt = <DecisionLintDiagnostic>[];
    for (final diagnostic in lint.diagnostics) {
      (isRosterWideSurfaceUnmatched(diagnostic) ? exempt : kept).add(
        diagnostic,
      );
    }
    return DecisionLintGate._(
      DecisionLintResult(register: lint.register, diagnostics: kept),
      List<DecisionLintDiagnostic>.unmodifiable(exempt),
    );
  }

  DecisionLintGate._(this.result, this.exempt);

  /// The register's result with only the non-exempt diagnostics.
  final DecisionLintResult result;

  /// The unmatched roster-wide surfaces the gate exempted.
  final List<DecisionLintDiagnostic> exempt;
}

/// Complete lint result for one register.
final class DecisionLintResult {
  DecisionLintResult({
    required this.register,
    required Iterable<DecisionLintDiagnostic> diagnostics,
  }) : diagnostics = List<DecisionLintDiagnostic>.unmodifiable(diagnostics);

  static const schemaVersion = 1;
  final String register;
  final List<DecisionLintDiagnostic> diagnostics;
  bool get isClean => diagnostics.isEmpty;

  /// The findings that stopped the force check, in the order of [diagnostics].
  ///
  /// When it is not empty, lint checked no force cache and looked for no cycle
  /// of `obsoletes` edges, so the absence of such a finding says nothing.
  List<DecisionLintDiagnostic> get forceBlockers =>
      List<DecisionLintDiagnostic>.unmodifiable(
        diagnostics.where(_stopsForceCheck),
      );

  Map<String, Object> toJson() => {
    'schemaVersion': schemaVersion,
    'register': register,
    'valid': isClean,
    'diagnostics': [for (final diagnostic in diagnostics) diagnostic.toJson()],
  };
}

/// Graph-aware validation for one decision register.
final class DecisionLintService implements DecisionLinter {
  /// Creates a linter resolving `<repo>#<slug>` citations through [_roster].
  ///
  /// The default roster sees no sibling register, so every cross-register
  /// citation is exempt and single-register linting is unchanged. Each file
  /// is parsed under its register's limit in [_slugLimits].
  const DecisionLintService({
    this._roster = const DecisionRegisterRoster.empty(),
    this._slugLimits = const DecisionSlugLimits(),
  });

  final DecisionRoster _roster;
  final DecisionSlugLimits _slugLimits;

  static const supportedSpec = 1;
  static final _localReference = RegExp(
    r'^(?:[a-z0-9]+(?:-[a-z0-9]+)*|A[1-9][0-9]*)$',
  );
  static final _crossReference = RegExp(
    r'^[a-z0-9_.-]+#[a-z0-9]+(?:-[a-z0-9]+)*$',
  );

  @override
  DecisionLintResult lint({
    required String registerPath,
    required String repoRoot,
  }) {
    final root = p.normalize(p.absolute(repoRoot));
    final register = p.normalize(p.absolute(registerPath));
    final originRegister = _originRegisterOf(register);
    final diagnostics = <DecisionLintDiagnostic>[];
    final entries = <DecisionEntry>[];
    final unparsedFiles = <String>[];
    final directory = Directory(register);

    if (!directory.existsSync()) {
      diagnostics.add(
        DecisionLintDiagnostic(
          ruleId: DecisionLintRules.entrySchema,
          file: _display(register, root),
          message: 'register directory does not exist',
        ),
      );
      return _result(register, root, diagnostics);
    }

    final files =
        directory
            .listSync()
            .whereType<File>()
            .where((file) => isDecisionEntryFile(file.path))
            .toList()
          ..sort((left, right) => left.path.compareTo(right.path));

    final maxSlugLength = _slugLimits.forRegister(originRegister);
    for (final file in files) {
      try {
        final entry = parseEntry(file.path, maxSlugLength: maxSlugLength);
        entries.add(entry);
        if (entry.status == 'proposed') {
          diagnostics.add(
            _diagnostic(
              entry,
              root,
              DecisionLintRules.statusProposed,
              'this profile never uses proposed',
            ),
          );
        }
        if (entry.spec > supportedSpec) {
          diagnostics.add(
            _diagnostic(
              entry,
              root,
              DecisionLintRules.specUnsupported,
              'spec ${entry.spec} is newer than supported spec 1',
            ),
          );
        }
        if (isInForce(entry)) {
          for (final surface in entry.surfaces) {
            if (!surfaceMatches(surface, root)) {
              diagnostics.add(
                _diagnostic(
                  entry,
                  root,
                  DecisionLintRules.surfaceUnmatched,
                  'surface "$surface" matched no filesystem entry',
                ),
              );
            }
          }
        } else if (!isRetiredStub(entry)) {
          diagnostics.add(
            _diagnostic(
              entry,
              root,
              DecisionLintRules.retiredBodyPresent,
              'the retired entry still has its text; cut it with '
              '"${decisionPruneCommand(entry)}"',
            ),
          );
        }
      } on DecisionParseException catch (error) {
        unparsedFiles.add(error.file);
        diagnostics.add(
          DecisionLintDiagnostic.fromParseException(
            error,
            file: _display(error.file, root),
          ),
        );
      }
    }

    final bySlug = <String, List<DecisionEntry>>{};
    for (final entry in entries) {
      bySlug.putIfAbsent(entry.slug, () => <DecisionEntry>[]).add(entry);
    }
    final duplicateFiles = <String>{};
    for (final group in bySlug.values.where((group) => group.length > 1)) {
      for (final entry in group) {
        duplicateFiles.add(entry.file);
        diagnostics.add(
          _diagnostic(
            entry,
            root,
            DecisionLintRules.identityDuplicateSlug,
            'slug "${entry.slug}" occurs in ${group.length} files',
          ),
        );
      }
    }

    final byReference = <String, List<DecisionEntry>>{};
    for (final entry in entries.where(
      (entry) => !duplicateFiles.contains(entry.file),
    )) {
      for (final reference in [
        entry.slug,
        if (entry.legacyId case final legacyId?) legacyId,
      ]) {
        byReference.putIfAbsent(reference, () => <DecisionEntry>[]).add(entry);
      }
    }
    for (final item in byReference.entries.where(
      (item) => item.value.map((entry) => entry.file).toSet().length > 1,
    )) {
      for (final entry in item.value) {
        diagnostics.add(
          _diagnostic(
            entry,
            root,
            DecisionLintRules.identityDuplicateReference,
            'reference "${item.key}" is ambiguous',
          ),
        );
      }
    }

    for (final entry in entries) {
      for (final reference in [...entry.obsoletes, ...entry.updates]) {
        final crossRegister = _crossReference.hasMatch(reference)
            ? DecisionReference.parse(reference)
            : null;
        if (crossRegister != null) {
          final target = _roster.findRegister(crossRegister.register);
          if (target != null &&
              target.graph.findEntry(crossRegister.reference) == null) {
            diagnostics.add(
              _diagnostic(
                entry,
                root,
                DecisionLintRules.edgeDanglingCrossRegister,
                'authored reference "$reference" does not resolve in roster '
                'register "${crossRegister.register}"',
              ),
            );
          }
          continue;
        }
        if (!_localReference.hasMatch(reference)) {
          diagnostics.add(
            _diagnostic(
              entry,
              root,
              DecisionLintRules.edgeInvalidReference,
              'authored reference "$reference" is malformed',
            ),
          );
          continue;
        }
        final targets = byReference[reference] ?? const <DecisionEntry>[];
        if (targets.isEmpty) {
          diagnostics.add(
            DecisionLintDiagnostic.danglingLocalEdge(
              file: _display(entry.file, root),
              reference: reference,
              unparsedFiles: unparsedFiles,
            ),
          );
        } else if (targets.length > 1) {
          diagnostics.add(
            _diagnostic(
              entry,
              root,
              DecisionLintRules.edgeAmbiguousLocal,
              'authored reference "$reference" is ambiguous',
            ),
          );
        }
      }
    }

    if (!diagnostics.any(_stopsForceCheck)) {
      final graph = DecisionGraph(entries);
      for (final cycle in graph.obsoletesCycles) {
        final slugs = cycle.map((entry) => '"${entry.slug}"').join(', ');
        for (final entry in cycle) {
          diagnostics.add(
            _diagnostic(
              entry,
              root,
              DecisionLintRules.edgeObsoletesCycle,
              'obsoletes edges form a cycle through $slugs: no entry on it is '
              'in force',
            ),
          );
        }
      }
      _lintForceCache(
        graph: graph,
        entries: entries,
        originRegister: originRegister,
        repoRoot: root,
        diagnostics: diagnostics,
      );
    }
    return _result(register, root, diagnostics);
  }

  void _lintForceCache({
    required DecisionGraph graph,
    required List<DecisionEntry> entries,
    required String? originRegister,
    required String repoRoot,
    required List<DecisionLintDiagnostic> diagnostics,
  }) {
    for (final entry in entries) {
      final obsoleting = expectedForceCache(
        roster: _roster,
        originRegister: originRegister,
        localSources: graph.obsoletedBy(entry.slug),
        target: entry,
        cached: entry.cachedObsoletedBy == null
            ? const <String>[]
            : <String>[entry.cachedObsoletedBy!],
        kind: DecisionEdgeKind.obsoletes,
      );
      final updating = expectedForceCache(
        roster: _roster,
        originRegister: originRegister,
        localSources: graph.updatedBy(entry.slug),
        target: entry,
        cached: entry.cachedUpdatedBy,
        kind: DecisionEdgeKind.updates,
      );

      final expectedObsoletedBy = obsoleting.length == 1
          ? obsoleting.single
          : null;
      if (obsoleting.length > 1 ||
          entry.cachedObsoletedBy != expectedObsoletedBy) {
        diagnostics.add(
          _diagnostic(
            entry,
            repoRoot,
            DecisionLintRules.forceObsoletedBy,
            'cached obsoleted-by does not match ${obsoleting.join(', ')}',
          ),
        );
      }
      if (!_sameReferences(entry.cachedUpdatedBy, updating)) {
        diagnostics.add(
          _diagnostic(
            entry,
            repoRoot,
            DecisionLintRules.forceUpdatedBy,
            'cached updated-by does not match ${updating.join(', ')}',
          ),
        );
      }

      if (obsoleting.length == 1) {
        final expectedStatus = 'superseded by ${obsoleting.single}';
        if (entry.status != expectedStatus) {
          diagnostics.add(
            _diagnostic(
              entry,
              repoRoot,
              DecisionLintRules.forceStatus,
              'cached status must be "$expectedStatus"',
            ),
          );
        }
      } else if (obsoleting.isEmpty &&
          entry.status.startsWith('superseded by ')) {
        diagnostics.add(
          _diagnostic(
            entry,
            repoRoot,
            DecisionLintRules.forceStatus,
            'cached superseded status has no incoming obsoletes edge',
          ),
        );
      } else if (obsoleting.isEmpty &&
          updating.isNotEmpty &&
          entry.status != 'accepted' &&
          entry.status != 'deprecated') {
        diagnostics.add(
          _diagnostic(
            entry,
            repoRoot,
            DecisionLintRules.forceStatus,
            'an updated target must remain accepted unless explicitly vacated',
          ),
        );
      }
    }
  }

  static String? _originRegisterOf(String registerPath) {
    try {
      return decisionOriginRegister(registerPath);
    } on DecisionRegisterUnionException {
      return null;
    }
  }

  static bool _sameReferences(List<String> cached, List<String> derived) =>
      cached.length == derived.length && cached.toSet().containsAll(derived);

  /// Whether surface glob [pattern] matches a filesystem entry under
  /// [repoRoot], or under an ancestor whose name is the pattern's first
  /// segment — the one test lint's `surface.unmatched` rule and
  /// `decisions resurface` both apply. The lint rule applies it only to an
  /// entry in force ([isInForce]).
  static bool surfaceMatches(String pattern, String repoRoot) {
    for (final root in _surfaceRoots(pattern, repoRoot)) {
      try {
        if (Glob(pattern).listSync(root: root, followLinks: false).isNotEmpty) {
          return true;
        }
      } on FormatException {
        return false;
      }
    }
    return false;
  }

  static Iterable<String> _surfaceRoots(String pattern, String repoRoot) sync* {
    yield repoRoot;
    final segments = p.split(pattern);
    if (segments.isEmpty) return;
    final qualifier = segments.first;
    var ancestor = Directory(repoRoot).absolute;
    while (ancestor.parent.path != ancestor.path) {
      if (p.basename(ancestor.path) == qualifier) {
        yield ancestor.parent.path;
      }
      ancestor = ancestor.parent;
    }
  }

  static DecisionLintDiagnostic _diagnostic(
    DecisionEntry entry,
    String repoRoot,
    String ruleId,
    String message,
  ) => DecisionLintDiagnostic(
    ruleId: ruleId,
    file: _display(entry.file, repoRoot),
    message: message,
  );

  static DecisionLintResult _result(
    String register,
    String repoRoot,
    List<DecisionLintDiagnostic> diagnostics,
  ) {
    diagnostics.sort(DecisionLintDiagnostic.compare);
    return DecisionLintResult(
      register: _display(register, repoRoot),
      diagnostics: diagnostics,
    );
  }

  static String _display(String path, String repoRoot) =>
      p.normalize(p.relative(p.absolute(path), from: repoRoot));
}
