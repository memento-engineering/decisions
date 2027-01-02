import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'clause_map.dart';
import 'committed_text.dart';
import 'entry.dart';
import 'graph.dart';
import 'lint.dart';
import 'pending_force_edge.dart';
import 'register_union.dart';
import 'retired_stub.dart';

/// Cache-writing operations over an existing decision register.
///
/// Every [successor] is a local slug, or `<repo>#<slug>` for a successor that
/// lives in another register of the roster.
///
/// An operation that takes its target out of force, [obsolete] or [vacate],
/// also writes the target's whole `updated-by`, pending amendments included,
/// so that nothing is owed on it afterwards. Each refuses, writing nothing,
/// when the cached list names an entry that authors no `updates` edge to the
/// target.
abstract interface class DecisionMutator {
  /// Marks [target] as entirely replaced by [successor].
  ///
  /// Writes the superseded status and the back-edge, and replaces the title
  /// and body with the stub that names [successor]. Refuses when the text it
  /// would cut is not committed.
  ///
  /// When [successor] holds a `## Clause map` section, also refuses unless the
  /// map accounts for every clause of [target] and of each entry in force that
  /// amends it, naming every problem; see [clauseMapProblems]. An amendment
  /// that cannot be read refuses too. A successor with no map owes none.
  void obsolete({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  });

  /// Records [successor] as an amendment while [target] remains accepted.
  ///
  /// Writes the back-edge only; the title and body stay. A replacement of
  /// [target] that is still pending stays pending, and does not refuse the
  /// write.
  ///
  /// Returns true when it wrote. Returns false, writing nothing, when [target]
  /// is out of force, its `updated-by` already names [successor], and
  /// [successor] authors an `updates` edge to it; [successor] need not be
  /// binding then.
  bool update({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  });

  /// Withdraws [target] after a concrete [successor] entry has been recorded.
  ///
  /// Writes the `deprecated` status, and replaces the title and body with the
  /// stub, which is the one place a vacated entry names [successor]. Refuses
  /// when the text it would cut is not committed.
  ///
  /// Refuses a [target] that any entry authors an `obsoletes` edge to, whichever
  /// [successor] is given: [obsolete] settles that entry.
  void vacate({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  });
}

/// A requested force mutation was invalid and no target file was changed.
final class DecisionMutationException implements Exception {
  /// Creates a mutation failure carrying [message].
  const DecisionMutationException(this.message);

  /// Why the mutation was refused.
  final String message;

  @override
  String toString() => 'DecisionMutationException: $message';
}

/// Transactional writer for the three permitted decision-force operations.
final class DecisionMutationService implements DecisionMutator {
  /// Creates a service resolving `<repo>#<slug>` successors through [_roster].
  ///
  /// The candidate register is checked by [_linter] when one is supplied, and
  /// otherwise by a linter over the same [_roster], so the mutation and the
  /// check never disagree about which registers are visible. The register is
  /// read, and the default linter parses the candidate, under the register's
  /// limit in [_slugLimits]. [_committedText] answers whether the text an
  /// operation would cut is committed.
  const DecisionMutationService({
    this._linter,
    this._roster = const DecisionRegisterRoster.empty(),
    this._slugLimits = const DecisionSlugLimits(),
    this._committedText = const GitCommittedTextReader(),
  });

  final DecisionLinter? _linter;
  final DecisionRoster _roster;
  final DecisionSlugLimits _slugLimits;
  final CommittedTextReader _committedText;

  DecisionLinter get _candidateLinter =>
      _linter ?? DecisionLintService(roster: _roster, slugLimits: _slugLimits);

  @override
  void obsolete({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  }) {
    _requireConcreteSuccessor(successor);
    final read = _readTarget(registerPath, target);
    _requireAccepted(read.target);
    final context = _withSuccessor(read, successor);
    final obsoleting = context.obsoletedBy;
    if (obsoleting.length != 1 ||
        obsoleting.single != context.successorReference) {
      throw DecisionMutationException(
        '"${context.successorReference}" must be the sole entry whose authored '
        'obsoletes edge targets "${context.target.slug}"',
      );
    }

    _requireExplainedUpdatedBy(context, repoRoot);
    _requireCompleteClauseMap(context);

    final status = '$supersededStatusPrefix${context.successorReference}';
    final candidate = _rewriteCache(
      _cutToStub(context.target, status: status, committedText: _committedText),
      [
        (path: <Object>['status'], value: status),
        (
          path: <Object>['register', 'obsoleted-by'],
          value: context.successorReference,
        ),
        ..._settledAmendments(context),
      ],
    );
    _commitCleanCandidate(
      registerPath: registerPath,
      repoRoot: repoRoot,
      context: context,
      candidate: candidate,
    );
  }

  @override
  bool update({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  }) {
    _requireConcreteSuccessor(successor);
    final read = _readTarget(registerPath, target);
    if (_isAlreadyRecorded(read, successor)) return false;
    _requireAccepted(read.target);
    final context = _withSuccessor(read, successor);
    final updatedBy = context.updatedBy;
    if (!updatedBy.contains(context.successorReference)) {
      throw DecisionMutationException(
        '"${context.successorReference}" must author an updates edge to '
        '"${context.target.slug}"',
      );
    }

    final candidate = _rewriteCache(
      File(context.target.file).readAsStringSync(),
      [
        (path: <Object>['register', 'updated-by'], value: updatedBy),
      ],
    );
    _commitCleanCandidate(
      registerPath: registerPath,
      repoRoot: repoRoot,
      context: context,
      candidate: candidate,
      leftPending: [
        for (final edge in _refusing(
          () => pendingForceEdgesOf(
            roster: _roster,
            originRegister: context.originRegister,
            graph: context.graph,
            target: context.target,
          ),
        ))
          if (edge.kind == DecisionEdgeKind.obsoletes) edge,
      ],
    );
    return true;
  }

  @override
  void vacate({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  }) {
    final read = _readTarget(registerPath, target);
    _requireAccepted(read.target);
    _requireNoReplacement(read);
    _requireConcreteSuccessor(successor);
    final context = _withSuccessor(read, successor);
    _requireExplainedUpdatedBy(context, repoRoot);
    const status = 'deprecated';
    final candidate = _rewriteCache(
      _cutToStub(
        context.target,
        status: status,
        successor: context.successorReference,
        committedText: _committedText,
      ),
      [
        (path: <Object>['status'], value: status),
        ..._settledAmendments(context),
      ],
    );
    _commitCleanCandidate(
      registerPath: registerPath,
      repoRoot: repoRoot,
      context: context,
      candidate: candidate,
    );
  }

  /// The register at [registerPath] and its entry [target].
  _TargetRead _readTarget(String registerPath, String target) => _refusing(() {
    final (:originRegister, :graph) = readDecisionGraph(
      registerPath,
      slugLimits: _slugLimits,
    );
    final targetEntry = graph.entries[target];
    if (targetEntry == null) {
      throw DecisionMutationException('unknown target slug "$target"');
    }
    return (originRegister: originRegister, graph: graph, target: targetEntry);
  });

  static void _requireAccepted(DecisionEntry target) {
    if (target.status != 'accepted') {
      throw DecisionMutationException(
        'target "${target.slug}" must currently be accepted',
      );
    }
  }

  _ForceContext _withSuccessor(_TargetRead read, String successor) => _refusing(
    () => _ForceContext(
      roster: _roster,
      graph: read.graph,
      originRegister: read.originRegister,
      target: read.target,
      successor: _resolveSuccessor(
        roster: _roster,
        graph: read.graph,
        originRegister: read.originRegister,
        target: read.target,
        successor: successor,
      ),
      successorReference: successor,
    ),
  );

  /// The entries that author an edge of [kind] onto the target of [read].
  List<String> _authorsOf(_TargetRead read, DecisionEdgeKind kind) => _refusing(
    () => forceAuthorsOf(
      roster: _roster,
      originRegister: read.originRegister,
      graph: read.graph,
      target: read.target,
      kind: kind,
    ),
  );

  /// Whether an `update` by [successor] has nothing left to write, because the
  /// operation that retired the target recorded it.
  bool _isAlreadyRecorded(_TargetRead read, String successor) =>
      !isInForce(read.target) &&
      read.target.cachedUpdatedBy.contains(successor) &&
      _authorsOf(read, DecisionEdgeKind.updates).contains(successor);

  /// Refuses to withdraw an entry that another one replaces.
  void _requireNoReplacement(_TargetRead read) {
    final authors = _authorsOf(read, DecisionEdgeKind.obsoletes);
    if (authors.isEmpty) return;
    throw DecisionMutationException(
      'target "${read.target.slug}" is obsoleted by '
      '${authors.map((author) => '"$author"').join(', ')}, so it cannot be '
      'vacated; "decisions obsolete" settles it',
    );
  }

  /// Refuses when the target's cached `updated-by` names an entry that authors
  /// no edge, which a retirement would otherwise overwrite.
  void _requireExplainedUpdatedBy(_ForceContext context, String repoRoot) {
    final unexplained = [
      for (final name in context.target.cachedUpdatedBy)
        if (!context.updatedBy.contains(name)) '"$name"',
    ];
    if (unexplained.isEmpty) return;
    final path = p.normalize(
      p.relative(
        p.absolute(context.target.file),
        from: p.normalize(p.absolute(repoRoot)),
      ),
    );
    final unclean = _uncleanCandidate({
      path: [DecisionLintRules.forceUpdatedBy],
    });
    throw DecisionMutationException('$unclean: ${unexplained.join(', ')}');
  }

  /// The change that writes every amendment of a target being retired, and
  /// none when its cache already holds them all.
  static List<({List<Object> path, Object? value})> _settledAmendments(
    _ForceContext context,
  ) {
    final cached = context.target.cachedUpdatedBy;
    final updatedBy = context.updatedBy;
    if (cached.length == updatedBy.length &&
        cached.toSet().containsAll(updatedBy)) {
      return const [];
    }
    return [
      (path: <Object>['register', 'updated-by'], value: updatedBy),
    ];
  }

  /// Refuses when the successor holds a clause map that does not account for
  /// every clause this retirement would take out of the working tree.
  void _requireCompleteClauseMap(_ForceContext context) {
    final successor = context.successor;
    if (!hasClauseMap(successor.entry)) return;
    final (:sources, :unresolved) = checkedClauseSources(
      roster: _roster,
      graph: context.graph,
      originRegister: context.originRegister,
      target: context.target,
      successor: successor,
      amendments: context.updatedBy,
    );
    final problems = [
      for (final amendment in unresolved) unreadAmendment(amendment),
      ...clauseMapProblems(successor: successor, sources: sources),
    ];
    if (problems.isEmpty) return;
    throw DecisionMutationException(
      'the clause map of "${context.successorReference}" does not account for '
      'every clause "${context.target.slug}" and its amendments hold:\n'
      '${problems.map((problem) => '  $problem').join('\n')}',
    );
  }

  String _rewriteCache(
    String source,
    List<({List<Object> path, Object? value})> changes,
  ) {
    final match = _frontMatter.firstMatch(source);
    if (match == null) {
      throw const DecisionMutationException('entry has no YAML front matter');
    }
    final editor = YamlEditor(match.group(2)!);
    for (final change in changes) {
      editor.update(change.path, change.value);
    }
    final rewrittenFrontMatter =
        '---${match.group(1)}$editor${match.group(3)}---${match.group(4)}';
    return source.replaceRange(match.start, match.end, rewrittenFrontMatter);
  }

  void _commitCleanCandidate({
    required String registerPath,
    required String repoRoot,
    required _ForceContext context,
    required String candidate,
    List<PendingForceEdge> leftPending = const [],
  }) {
    final findings = _candidateFindings(
      linter: _candidateLinter,
      registerPath: registerPath,
      repoRoot: repoRoot,
      originRegister: context.originRegister,
      replacements: {p.normalize(p.absolute(context.target.file)): candidate},
      successorPath: context.localSuccessor?.file,
      leftPending: leftPending,
    );
    if (findings.isNotEmpty) {
      throw DecisionMutationException(_uncleanCandidate(findings));
    }
    _refusing(
      () => File(context.target.file).writeAsStringSync(candidate, flush: true),
    );
  }
}

/// Runs [body], turning each error a register's files can raise into a
/// refusal.
T _refusing<T>(T Function() body) {
  try {
    return body();
  } on DecisionRegisterUnionException catch (error) {
    throw DecisionMutationException(error.message);
  } on DecisionParseException catch (error) {
    throw DecisionMutationException(error.toString());
  } on DecisionGraphException catch (error) {
    throw DecisionMutationException(error.toString());
  } on FileSystemException catch (error) {
    throw DecisionMutationException(error.message);
  }
}

/// Refuses a [successor] that names no entry.
void _requireConcreteSuccessor(String successor) {
  if (successor.isEmpty || successor == 'none') {
    throw const DecisionMutationException(
      'a concrete successor slug is required; publish a no-rule decision '
      'entry and pass its slug instead of "none"',
    );
  }
}

/// Resolves [successor], a slug of [graph] or a `<repo>#<slug>` looked up
/// through [roster], and returns its entry with the register that holds it.
DecisionClauseSource _resolveSuccessor({
  required DecisionRoster roster,
  required DecisionGraph graph,
  required String originRegister,
  required DecisionEntry target,
  required String successor,
}) {
  if (!DecisionReference.isQualified(successor)) {
    final successorEntry = graph.entries[successor];
    if (successorEntry == null) {
      throw DecisionMutationException('unknown successor slug "$successor"');
    }
    if (identical(target, successorEntry)) {
      throw const DecisionMutationException(
        'target and successor must be distinct entries',
      );
    }
    if (!graph.isBinding(successorEntry.slug)) {
      throw DecisionMutationException('successor "$successor" must be binding');
    }
    return DecisionClauseSource(
      register: originRegister,
      entry: successorEntry,
    );
  }

  final reference = DecisionReference.parse(successor);
  if (reference == null) {
    throw DecisionMutationException(
      'malformed successor "$successor"; a cross-register successor is '
      'spelled "<repo>#<slug>"',
    );
  }
  if (reference.register == originRegister) {
    throw DecisionMutationException(
      'successor "$successor" names this register; pass the bare slug '
      '"${reference.reference}"',
    );
  }
  final register = roster.findRegister(reference.register);
  if (register == null) {
    throw DecisionMutationException(
      'unknown successor register "${reference.register}"; it is not in '
      'this roster',
    );
  }
  final successorEntry = register.graph.findEntry(reference.reference);
  if (successorEntry == null) {
    throw DecisionMutationException(
      'unknown successor "$successor" in roster register '
      '"${reference.register}"',
    );
  }
  if (!register.graph.isBinding(successorEntry.slug)) {
    throw DecisionMutationException('successor "$successor" must be binding');
  }
  return DecisionClauseSource(
    register: register.originRegister,
    entry: successorEntry,
  );
}

/// Lints one candidate register carrying [replacements] and returns the sorted
/// rule ids of the findings that refuse the write, by the repository-relative
/// path of the touched entry each is on.
///
/// [replacements] holds each rewritten entry's text by its normalized absolute
/// path. The touched entries are those, and the successor at [successorPath]
/// when one is given; a finding on any other entry is left out. An unmatched
/// roster-wide surface never refuses, and neither does the successor's own
/// pending `force.updated-by`, nor a finding that an edge of [leftPending]
/// explains, because a later operation settles each.
Map<String, List<String>> _candidateFindings({
  required DecisionLinter linter,
  required String registerPath,
  required String repoRoot,
  required String originRegister,
  required Map<String, String> replacements,
  String? successorPath,
  List<PendingForceEdge> leftPending = const [],
}) => _refusing(() {
  final candidateRoot = Directory.systemTemp.createTempSync(
    'decisions-mutation-',
  );
  try {
    // The candidate keeps the target register's own `<repo>/docs/decisions`
    // shape so it lints under the same origin register, and therefore against
    // the same cross-register edges, as the register it will replace.
    final candidateRegister = Directory(
      p.join(candidateRoot.path, originRegister, 'docs', 'decisions'),
    )..createSync(recursive: true);
    final root = p.normalize(p.absolute(repoRoot));
    final successorSourcePath = successorPath == null
        ? null
        : p.normalize(p.absolute(successorPath));
    final copies = _copyCandidateRegister(
      registerPath: registerPath,
      candidateRegister: candidateRegister,
      replacements: replacements,
    );
    final touched = <String, String>{};
    String? successorCandidatePath;
    for (final sourcePath in {...replacements.keys, ?successorSourcePath}) {
      final candidatePath = p.normalize(
        p.relative(p.absolute(copies[sourcePath]!.path), from: root),
      );
      touched[candidatePath] = p.normalize(p.relative(sourcePath, from: root));
      if (sourcePath == successorSourcePath) {
        successorCandidatePath = candidatePath;
      }
    }

    final result = linter.lint(
      registerPath: candidateRegister.path,
      repoRoot: repoRoot,
    );
    final findings = <String, Set<String>>{};
    for (final diagnostic in result.diagnostics) {
      if (isRosterWideSurfaceUnmatched(diagnostic)) continue;
      final diagnosticPath = p.normalize(diagnostic.file);
      if (diagnosticPath == successorCandidatePath &&
          diagnostic.ruleId == DecisionLintRules.forceUpdatedBy) {
        continue;
      }
      final originalPath = touched[diagnosticPath];
      if (originalPath == null) continue;
      if (leftPending.any(
        (edge) => edge.explains(diagnostic.ruleId, diagnosticPath),
      )) {
        continue;
      }
      findings
          .putIfAbsent(originalPath, () => <String>{})
          .add(diagnostic.ruleId);
    }
    return {
      for (final path in findings.keys.toList()..sort())
        path: findings[path]!.toList()..sort(),
    };
  } finally {
    if (candidateRoot.existsSync()) {
      candidateRoot.deleteSync(recursive: true);
    }
  }
});

/// The refusal that names each touched entry in [findings] and its rules.
String _uncleanCandidate(Map<String, List<String>> findings) {
  final summary = [
    for (final MapEntry(key: path, value: rules) in findings.entries)
      '$path [${rules.join(', ')}]',
  ].join('; ');
  return 'candidate register is not clean: $summary';
}

final _frontMatter = RegExp(r'^---(\r?\n)(.*?)(\r?\n)---(\r?\n)', dotAll: true);

/// [entry]'s source with its title and body replaced by the stub for
/// [status], and its front matter bytes kept.
///
/// [successor] is the one a vacated entry's stub names. The stub is written in
/// the line ending the front matter uses. Refuses a text that git does not
/// hold at `HEAD` as it stands: the front matter may differ, and so may line
/// endings, which a checkout can convert.
String _cutToStub(
  DecisionEntry entry, {
  required String status,
  required CommittedTextReader committedText,
  String? successor,
}) {
  final named = status.startsWith(supersededStatusPrefix)
      ? status.substring(supersededStatusPrefix.length)
      : successor;
  if (named != null && !decisionReferencePattern.hasMatch(named)) {
    // A register is named after its directory, which may hold characters a
    // reference cannot. No other spelling of the successor helps then.
    final separator = named.indexOf('#');
    final register = separator < 0 ? null : named.substring(0, separator);
    throw DecisionMutationException(
      register != null && !decisionReferencePattern.hasMatch('$register#x')
          ? 'successor "$named" cannot be named in a stub; the register name '
                '"$register" may hold only lowercase letters, digits, ".", '
                '"_" and "-"'
          : 'successor "$named" cannot be named in a stub; name it by its '
                'slug, or as <repo>#<slug>',
    );
  }
  final source = File(entry.file).readAsStringSync();
  final match = _frontMatter.firstMatch(source);
  if (match == null) {
    throw const DecisionMutationException('entry has no YAML front matter');
  }
  final committed = committedText.read(entry.file);
  final committedMatch = committed == null
      ? null
      : _frontMatter.firstMatch(committed.text);
  if (committed == null ||
      committedMatch == null ||
      _withLf(committed.text.substring(committedMatch.end)) !=
          _withLf(source.substring(match.end))) {
    throw DecisionMutationException(
      'the text of ${entry.slug} is not committed at HEAD as it stands; '
      'commit ${entry.file} first',
    );
  }
  if (committed.path.contains('`') || committed.path.contains('\n')) {
    throw DecisionMutationException(
      'the path of ${entry.slug} holds a backtick or a newline, which its '
      'stub cannot name',
    );
  }
  final stub = retiredStub(
    status: status,
    path: committed.path,
    successor: successor,
  );
  final newline = match.group(1)!;
  return source.substring(0, match.end) + '\n$stub'.replaceAll('\n', newline);
}

String _withLf(String text) => text.replaceAll('\r\n', '\n');

/// Copies every entry file of [registerPath], in file order, into
/// [candidateRegister], writing the text [replacements] holds for a file in
/// place of its bytes.
///
/// [replacements] and the returned map are keyed by each source file's
/// normalized absolute path; the returned map names each source's copy.
Map<String, File> _copyCandidateRegister({
  required String registerPath,
  required Directory candidateRegister,
  required Map<String, String> replacements,
}) {
  final entryFiles =
      Directory(registerPath)
          .listSync()
          .whereType<File>()
          .where((file) => isDecisionEntryFile(file.path))
          .toList()
        ..sort((left, right) => left.path.compareTo(right.path));
  final copies = <String, File>{};
  for (final entryFile in entryFiles) {
    final copy = File(
      p.join(candidateRegister.path, p.basename(entryFile.path)),
    );
    final sourcePath = p.normalize(p.absolute(entryFile.path));
    final replacement = replacements[sourcePath];
    if (replacement != null) {
      copy.writeAsStringSync(replacement, flush: true);
    } else {
      entryFile.copySync(copy.path);
    }
    copies[sourcePath] = copy;
  }
  return copies;
}

/// Re-points one surface glob across a register after a move.
///
/// A move decides nothing, so no entry is recorded and no force changes: the
/// rewrite touches only the `register.surfaces` list of each entry it names.
final class DecisionResurfaceService {
  /// Creates a service whose candidate register is checked by [_linter] when
  /// one is supplied, and otherwise by a linter over [_roster]. The register
  /// is read, and the default linter parses, under its limit in [_slugLimits].
  const DecisionResurfaceService({
    this._linter,
    this._roster = const DecisionRegisterRoster.empty(),
    this._slugLimits = const DecisionSlugLimits(),
  });

  final DecisionLinter? _linter;
  final DecisionRoster _roster;
  final DecisionSlugLimits _slugLimits;

  DecisionLinter get _candidateLinter =>
      _linter ?? DecisionLintService(roster: _roster, slugLimits: _slugLimits);

  /// Replaces each surface exactly equal to [from] with [to], in [entries]
  /// when any are named and otherwise in every entry carrying [from], and
  /// returns the rewritten slugs in register file order.
  ///
  /// An entry already carrying [to] keeps it once. Throws
  /// [DecisionMutationException], having written nothing, on every refusal.
  List<String> resurface({
    required String registerPath,
    required String repoRoot,
    required String from,
    required String to,
    Iterable<String> entries = const [],
  }) {
    if (from.isEmpty || to.isEmpty) {
      throw const DecisionMutationException(
        '--from and --to must each be a non-empty glob',
      );
    }
    if (from == to) {
      throw DecisionMutationException(
        '--from and --to are the same glob "$from"',
      );
    }

    final String originRegister;
    final List<DecisionEntry> register;
    try {
      originRegister = decisionOriginRegister(
        p.absolute(p.normalize(registerPath)),
      );
      register = readRegister(
        registerPath,
        maxSlugLength: _slugLimits.forRegister(originRegister),
      );
    } on DecisionRegisterUnionException catch (error) {
      throw DecisionMutationException(error.message);
    } on DecisionParseException catch (error) {
      throw DecisionMutationException(error.toString());
    } on FileSystemException catch (error) {
      throw DecisionMutationException(error.message);
    }

    final bySlug = {for (final entry in register) entry.slug: entry};
    final named = <String>{};
    for (final slug in entries) {
      if (!named.add(slug)) continue;
      final entry = bySlug[slug];
      if (entry == null) {
        throw DecisionMutationException('unknown entry slug "$slug"');
      }
      if (!entry.surfaces.contains(from)) {
        throw DecisionMutationException(
          'entry "$slug" carries no surface "$from"',
        );
      }
    }
    final targets = [
      for (final entry in register)
        if (named.isEmpty
            ? entry.surfaces.contains(from)
            : named.contains(entry.slug))
          entry,
    ];
    if (targets.isEmpty) {
      throw DecisionMutationException('no entry carries surface "$from"');
    }

    final root = p.normalize(p.absolute(repoRoot));
    if (!isRosterWideSurface(to) &&
        !DecisionLintService.surfaceMatches(to, root)) {
      throw DecisionMutationException(
        'surface "$to" matched no filesystem entry under $repoRoot',
      );
    }

    final candidates = <String, String>{
      for (final entry in targets)
        p.normalize(p.absolute(entry.file)): _resurfaced(
          File(entry.file).readAsStringSync(),
          from: from,
          to: to,
        ),
    };
    _checkCandidate(
      registerPath: registerPath,
      repoRoot: repoRoot,
      originRegister: originRegister,
      candidates: candidates,
    );
    for (final MapEntry(key: path, value: text) in candidates.entries) {
      File(path).writeAsStringSync(text, flush: true);
    }
    return [for (final entry in targets) entry.slug];
  }

  /// [source] with its surface [from] re-pointed at [to], every other byte
  /// outside the surfaces list kept.
  static String _resurfaced(
    String source, {
    required String from,
    required String to,
  }) {
    final match = _frontMatter.firstMatch(source);
    if (match == null) {
      throw const DecisionMutationException('entry has no YAML front matter');
    }
    var frontMatter = match.group(2)!;
    final surfaces = _surfaceNodes(frontMatter);
    final values = [for (final node in surfaces) node.value];
    final fromIndices = [
      for (var i = 0; i < values.length; i++)
        if (values[i] == from) i,
    ];
    final removed = values.contains(to) ? fromIndices : fromIndices.skip(1);
    if (!values.contains(to)) {
      final span = surfaces[fromIndices.first].span;
      frontMatter = frontMatter.replaceRange(
        span.start.offset,
        span.end.offset,
        jsonEncode(to),
      );
    }
    final indices = removed.toList().reversed;
    if (indices.isNotEmpty) {
      final editor = YamlEditor(frontMatter);
      for (final index in indices) {
        editor.remove(['register', 'surfaces', index]);
      }
      frontMatter = editor.toString();
    }
    final rewritten =
        '---${match.group(1)}$frontMatter${match.group(3)}---${match.group(4)}';
    return source.replaceRange(match.start, match.end, rewritten);
  }

  static List<YamlNode> _surfaceNodes(String frontMatter) {
    final document = loadYamlNode(frontMatter);
    final registerBlock = document is YamlMap
        ? document.nodes['register']
        : null;
    final surfaces = registerBlock is YamlMap
        ? registerBlock.nodes['surfaces']
        : null;
    if (surfaces is! YamlList) {
      throw const DecisionMutationException(
        'entry has no register.surfaces list',
      );
    }
    return surfaces.nodes;
  }

  /// Refuses when a rewritten entry would carry more diagnostics of any rule
  /// in the candidate register than it carries in the live one.
  void _checkCandidate({
    required String registerPath,
    required String repoRoot,
    required String originRegister,
    required Map<String, String> candidates,
  }) {
    final root = p.normalize(p.absolute(repoRoot));
    final candidateRoot = Directory.systemTemp.createTempSync(
      'decisions-resurface-',
    );
    final candidateRegister = Directory(
      p.join(candidateRoot.path, originRegister, 'docs', 'decisions'),
    )..createSync(recursive: true);
    try {
      final copies = _copyCandidateRegister(
        registerPath: registerPath,
        candidateRegister: candidateRegister,
        replacements: candidates,
      );
      // Each rewritten entry's repository-relative path, live and candidate.
      final livePaths = <String>{};
      final originalOf = <String, String>{};
      for (final sourcePath in candidates.keys) {
        final original = p.normalize(p.relative(sourcePath, from: root));
        livePaths.add(original);
        originalOf[p.normalize(
              p.relative(p.absolute(copies[sourcePath]!.path), from: root),
            )] =
            original;
      }

      Map<String, Map<String, int>> counts(
        DecisionLintResult result,
        String? Function(String file) pathOf,
      ) {
        final counted = <String, Map<String, int>>{};
        for (final diagnostic in result.diagnostics) {
          if (isRosterWideSurfaceUnmatched(diagnostic)) continue;
          final path = pathOf(p.normalize(diagnostic.file));
          if (path == null) continue;
          final rules = counted.putIfAbsent(path, () => <String, int>{});
          rules[diagnostic.ruleId] = (rules[diagnostic.ruleId] ?? 0) + 1;
        }
        return counted;
      }

      final linter = _candidateLinter;
      final before = counts(
        linter.lint(registerPath: registerPath, repoRoot: repoRoot),
        (file) => livePaths.contains(file) ? file : null,
      );
      final after = counts(
        linter.lint(registerPath: candidateRegister.path, repoRoot: repoRoot),
        (file) => originalOf[file],
      );
      final violations = <String, Set<String>>{};
      for (final MapEntry(key: path, value: rules) in after.entries) {
        for (final MapEntry(key: rule, value: count) in rules.entries) {
          if (count > (before[path]?[rule] ?? 0)) {
            violations.putIfAbsent(path, () => <String>{}).add(rule);
          }
        }
      }
      if (violations.isNotEmpty) {
        final paths = violations.keys.toList()..sort();
        final summary = paths
            .map((path) {
              final rules = violations[path]!.toList()..sort();
              return '$path [${rules.join(', ')}]';
            })
            .join('; ');
        throw DecisionMutationException(
          'candidate register is not clean: $summary',
        );
      }
    } on FileSystemException catch (error) {
      throw DecisionMutationException(error.message);
    } finally {
      if (candidateRoot.existsSync()) {
        candidateRoot.deleteSync(recursive: true);
      }
    }
  }
}

/// Cuts entries retired earlier to their stubs.
///
/// Pruning changes no force: each entry it cuts is already superseded,
/// vacated or rejected, and its front matter is kept byte for byte. Only a
/// finding on an entry it cuts refuses the write; the successor may itself be
/// retired and not yet cut.
final class DecisionPruneService {
  /// Creates a service whose candidate register is checked by [_linter] when
  /// one is supplied, and otherwise by a linter over [_roster], which also
  /// resolves `<repo>#<slug>` successors. The register is read, and the
  /// default linter parses, under its limit in [_slugLimits]. [_committedText]
  /// answers whether the text a cut would remove is committed.
  const DecisionPruneService({
    this._linter,
    this._roster = const DecisionRegisterRoster.empty(),
    this._slugLimits = const DecisionSlugLimits(),
    this._committedText = const GitCommittedTextReader(),
  });

  final DecisionLinter? _linter;
  final DecisionRoster _roster;
  final DecisionSlugLimits _slugLimits;
  final CommittedTextReader _committedText;

  DecisionLinter get _candidateLinter =>
      _linter ?? DecisionLintService(roster: _roster, slugLimits: _slugLimits);

  /// Cuts [target] to its stub and returns true, or returns false when it is
  /// already its stub.
  ///
  /// [successor] is required for a vacated entry, whose front matter names
  /// none, and refused for any other. Throws [DecisionMutationException],
  /// having written nothing, on every refusal.
  bool prune({
    required String registerPath,
    required String repoRoot,
    required String target,
    String? successor,
  }) {
    final (:originRegister, :graph) = _read(registerPath);
    final entry = graph.entries[target];
    if (entry == null) {
      throw DecisionMutationException('unknown target slug "$target"');
    }
    if (isInForce(entry)) {
      throw DecisionMutationException(
        'target "$target" is in force; only a retired entry is cut',
      );
    }
    final vacated = entry.status == 'deprecated';
    if (successor != null && !vacated) {
      throw DecisionMutationException(
        'target "$target" is not vacated, so it takes no --successor',
      );
    }
    if (isRetiredStub(entry)) return false;
    if (vacated) {
      if (successor == null) {
        throw DecisionMutationException(_needsSuccessor(entry));
      }
      _requireConcreteSuccessor(successor);
      _refusing(
        () => _resolveSuccessor(
          roster: _roster,
          graph: graph,
          originRegister: originRegister,
          target: entry,
          successor: successor,
        ),
      );
    }

    final cuts = {
      p.normalize(p.absolute(entry.file)): _cut(entry, successor: successor),
    };
    final findings = _findings(
      registerPath: registerPath,
      repoRoot: repoRoot,
      originRegister: originRegister,
      cuts: cuts,
    );
    if (findings.isNotEmpty) {
      throw DecisionMutationException(_uncleanCandidate(findings));
    }
    _write(cuts);
    return true;
  }

  /// Cuts every retired entry that is not yet its stub, and returns the slugs
  /// it cut, in register file order.
  ///
  /// Every cut is checked before the first is written. When any of them is
  /// refused, a vacated entry included because its successor has to be named,
  /// throws one [DecisionMutationException] naming each, having written
  /// nothing.
  List<String> pruneAll({
    required String registerPath,
    required String repoRoot,
  }) {
    final (:originRegister, :graph) = _read(registerPath);
    final uncut = [
      for (final entry in graph.entries.values)
        if (!isInForce(entry) && !isRetiredStub(entry)) entry,
    ]..sort((left, right) => left.file.compareTo(right.file));
    if (uncut.isEmpty) return const [];

    final reasons = <String>[];
    final cuts = <String, String>{};
    for (final entry in uncut) {
      if (entry.status == 'deprecated') {
        reasons.add(_needsSuccessor(entry));
        continue;
      }
      try {
        cuts[p.normalize(p.absolute(entry.file))] = _cut(entry);
      } on DecisionMutationException catch (refusal) {
        reasons.add(refusal.message);
      }
    }
    if (cuts.isNotEmpty) {
      final findings = _findings(
        registerPath: registerPath,
        repoRoot: repoRoot,
        originRegister: originRegister,
        cuts: cuts,
      );
      if (findings.isNotEmpty) reasons.add(_uncleanCandidate(findings));
    }
    if (reasons.isNotEmpty) {
      throw DecisionMutationException(
        'no entry was cut:\n${reasons.map((reason) => '  $reason').join('\n')}',
      );
    }
    _write(cuts);
    return [for (final entry in uncut) entry.slug];
  }

  ({String originRegister, DecisionGraph graph}) _read(String registerPath) =>
      _refusing(() => readDecisionGraph(registerPath, slugLimits: _slugLimits));

  String _cut(DecisionEntry entry, {String? successor}) => _refusing(
    () => _cutToStub(
      entry,
      status: entry.status,
      successor: successor,
      committedText: _committedText,
    ),
  );

  /// The findings on the entries in [cuts] alone: no successor is passed, so
  /// none on a successor counts.
  Map<String, List<String>> _findings({
    required String registerPath,
    required String repoRoot,
    required String originRegister,
    required Map<String, String> cuts,
  }) => _candidateFindings(
    linter: _candidateLinter,
    registerPath: registerPath,
    repoRoot: repoRoot,
    originRegister: originRegister,
    replacements: cuts,
  );

  static String _needsSuccessor(DecisionEntry entry) =>
      '${entry.slug} is vacated, and its front matter names no successor; run '
      '"decisions prune ${entry.slug} --successor <slug>"';

  static void _write(Map<String, String> cuts) {
    for (final MapEntry(key: path, value: text) in cuts.entries) {
      try {
        File(path).writeAsStringSync(text, flush: true);
      } on FileSystemException catch (error) {
        throw DecisionMutationException(
          'cannot write $path: ${error.osError?.message ?? error.message}; '
          'entries before it may be cut, and a rerun finishes the rest',
        );
      }
    }
  }
}

/// A target entry, with the register it was read from.
typedef _TargetRead = ({
  String originRegister,
  DecisionGraph graph,
  DecisionEntry target,
});

/// One resolved force operation: its target, its successor, and the caches the
/// register must carry once the operation lands.
final class _ForceContext {
  _ForceContext({
    required DecisionRoster roster,
    required this.graph,
    required this.originRegister,
    required this.target,
    required this.successor,
    required this.successorReference,
  }) : obsoletedBy = expectedForceCache(
         roster: roster,
         originRegister: originRegister,
         target: target,
         localSources: graph.obsoletedBy(target.slug),
         cached: target.cachedObsoletedBy == null
             ? const <String>[]
             : <String>[target.cachedObsoletedBy!],
         kind: DecisionEdgeKind.obsoletes,
       ),
       updatedBy = expectedForceCache(
         roster: roster,
         originRegister: originRegister,
         target: target,
         localSources: graph.updatedBy(target.slug),
         cached: target.cachedUpdatedBy,
         kind: DecisionEdgeKind.updates,
       );

  /// The target register's graph.
  final DecisionGraph graph;

  /// The namespace the target register publishes under.
  final String originRegister;

  /// The entry whose cache this operation writes.
  final DecisionEntry target;

  /// The successor entry, with the register that holds it.
  final DecisionClauseSource successor;

  /// The successor entry when it lives in the target's own register, and null
  /// when it was resolved through the roster.
  DecisionEntry? get localSuccessor =>
      successor.register == originRegister ? successor.entry : null;

  /// The successor as the operator spelled it: a slug, or `<repo>#<slug>`.
  final String successorReference;

  /// References that obsolete [target] once this operation lands.
  final List<String> obsoletedBy;

  /// References that update [target] once this operation lands.
  final List<String> updatedBy;
}
