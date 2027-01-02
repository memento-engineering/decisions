import 'dart:io';

import 'package:path/path.dart' as p;

import 'clause_map.dart';
import 'entry.dart';
import 'graph.dart';
import 'lint.dart';
import 'record.dart';
import 'register_union.dart';
import 'shell_word.dart';

/// What the docket could say about something it measures: the [T] it found, or
/// why it could not look.
///
/// An unavailable answer holds no value, so it can never be printed as zero or
/// as an empty list.
sealed class DecisionDocketAnswer<T extends Object> {
  const DecisionDocketAnswer();
}

/// An answer that was measured.
final class DecisionDocketMeasured<T extends Object>
    extends DecisionDocketAnswer<T> {
  /// Creates an answer holding [value].
  const DecisionDocketMeasured(this.value);

  /// What was measured.
  final T value;
}

/// An answer that could not be measured.
final class DecisionDocketUnavailable<T extends Object>
    extends DecisionDocketAnswer<T> {
  /// Creates an answer that says why there is no value.
  const DecisionDocketUnavailable(this.reason);

  /// Why nothing was measured.
  final String reason;
}

/// One of the four signals that decide whether a docket is due.
final class DecisionDocketSignal {
  /// Creates signal [number], which fires when [reading] reaches [threshold].
  const DecisionDocketSignal({
    required this.number,
    required this.name,
    required this.threshold,
    required this.reading,
  });

  /// The signal's number, 1 to 4.
  final int number;

  /// What the signal counts.
  final String name;

  /// The count at which the signal fires.
  final int threshold;

  /// The count, or why there is none.
  final DecisionDocketAnswer<int> reading;

  /// Whether the signal was measured and reached its [threshold].
  bool get fired => switch (reading) {
    DecisionDocketMeasured(:final value) => value >= threshold,
    DecisionDocketUnavailable() => false,
  };
}

/// The entry that records the last docket, read from its file name.
typedef DecisionDocketMarker = ({String slug, String date});

/// An authored edge whose target's force cache does not name its author.
typedef DecisionForceRequest = ({
  String target,
  String author,
  DecisionEdgeKind kind,
  String command,
});

/// An entry in force with enough amendments in force to be restated.
///
/// `amendments` are `<repo>#<slug>` references. `unresolved` are the
/// amendments that could not be read, as the entry's cache spells them; `count`
/// leaves them out.
typedef DecisionDocketCandidate = ({
  String entry,
  int count,
  List<String> amendments,
  List<String> unresolved,
});

/// A retired entry that still has its text, and the command that cuts it.
typedef DecisionRetiredBody = ({String file, String command});

/// The signals and the rows of a docket for one register.
final class DecisionDocketResult {
  /// Creates a result. [candidates] is null exactly when no signal fired.
  DecisionDocketResult({
    required this.register,
    required this.lastDocket,
    required Iterable<DecisionDocketSignal> signals,
    required this.lensUnavailable,
    required Iterable<DecisionLintDiagnostic> contradictions,
    required this.exemptedSurfaces,
    required this.forceRequests,
    required this.candidates,
    required Iterable<DecisionRetiredBody> retiredBodies,
  }) : signals = List<DecisionDocketSignal>.unmodifiable(signals),
       contradictions = List<DecisionLintDiagnostic>.unmodifiable(
         contradictions,
       ),
       retiredBodies = List<DecisionRetiredBody>.unmodifiable(retiredBodies);

  /// Independent version of the JSON output.
  static const schemaVersion = 2;

  /// The register, as lint displays it.
  final String register;

  /// The last docket held, or null when the register never held one.
  final DecisionDocketMarker? lastDocket;

  /// The four signals, in number order.
  final List<DecisionDocketSignal> signals;

  /// Why the contradictions the `decision-alignment` lens finds, the other
  /// half of signal 1, were not counted.
  final String lensUnavailable;

  /// The findings signal 1 counts, one row each.
  final List<DecisionLintDiagnostic> contradictions;

  /// How many unmatched roster-wide surfaces lint reported. No single checkout
  /// can resolve them, so they fire nothing and take no row.
  final int exemptedSurfaces;

  /// The force requests signal 2 counts, one row each.
  final DecisionDocketAnswer<List<DecisionForceRequest>> forceRequests;

  /// The entries to restate, or null when no docket is due.
  final DecisionDocketAnswer<List<DecisionDocketCandidate>>? candidates;

  /// Retired entries left to prune. They fire nothing and take no row.
  final List<DecisionRetiredBody> retiredBodies;

  /// Whether a docket is due: any measured signal reached its threshold.
  bool get fires => signals.any((signal) => signal.fired);

  /// The JSON object `schema/docket-result.schema.json` describes.
  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'register': register,
    'lastDocket': switch (lastDocket) {
      null => null,
      (:final slug, :final date) => {'slug': slug, 'date': date},
    },
    'fires': fires,
    'signals': [
      for (final signal in signals)
        {
          'signal': signal.number,
          'name': signal.name,
          'threshold': signal.threshold,
          ...switch (signal.reading) {
            DecisionDocketMeasured(:final value) => {
              'status': 'measured',
              'value': value,
              'fired': signal.fired,
            },
            DecisionDocketUnavailable(:final reason) => _unavailable(reason),
          },
          if (signal.number == 1) 'lens': _unavailable(lensUnavailable),
        },
    ],
    'contradictions': [for (final finding in contradictions) finding.toJson()],
    'exemptedSurfaces': exemptedSurfaces,
    'forceRequests': _rowsJson(
      forceRequests,
      (row) => {
        'target': row.target,
        'author': row.author,
        'kind': row.kind.name,
        'command': row.command,
      },
    ),
    'candidates': switch (candidates) {
      null => {'status': 'not-due'},
      final answer => _rowsJson(
        answer,
        (row) => {
          'entry': row.entry,
          'count': row.count,
          'amendments': row.amendments,
          'unresolved': row.unresolved,
        },
      ),
    },
    'retiredBodies': [
      for (final body in retiredBodies)
        {'file': body.file, 'command': body.command},
    ],
  };

  /// The readable form, with no trailing newline.
  String toText() => [
    'docket $register: ${fires ? 'due' : 'not due'}',
    'last docket: ${lastDocket?.date ?? 'none'}',
    'signals:',
    for (final signal in signals) ...[
      '- ${signal.number} ${signal.name}: ${_readingText(signal)}',
      if (signal.number == 1)
        '- 1 ${signal.name}, decision-alignment lens: '
            'unavailable ($lensUnavailable)',
    ],
    'contradictions: ${contradictions.length}',
    for (final finding in contradictions)
      '- ${finding.file}: [${finding.ruleId}] ${finding.message}',
    if (exemptedSurfaces > 0)
      'roster-wide surfaces exempted (no row): $exemptedSurfaces',
    ..._rowsText(
      'pending force requests',
      forceRequests,
      (row) => '- ${row.command}',
    ),
    ...switch (candidates) {
      null => ['$_candidatesTitle: none listed, because no docket is due'],
      final answer => _rowsText(
        _candidatesTitle,
        answer,
        (row) =>
            '- ${row.entry}: ${row.count} amendments in force: '
            '${row.amendments.join(', ')}'
            '${row.unresolved.isEmpty ? '' : '; unresolved: '
                      '${row.unresolved.join(', ')}'}',
      ),
    },
    if (retiredBodies.isNotEmpty)
      'retired entries that still have their text (no row): '
          '${retiredBodies.length}',
    for (final body in retiredBodies) '- ${body.file}: ${body.command}',
  ].join('\n');

  static const _candidatesTitle = 'consolidation candidates';

  static String _readingText(
    DecisionDocketSignal signal,
  ) => switch (signal.reading) {
    DecisionDocketMeasured(:final value) =>
      '$value (fires at ${signal.threshold})${signal.fired ? ', fired' : ''}',
    DecisionDocketUnavailable(:final reason) => 'unavailable ($reason)',
  };

  static Map<String, Object?> _unavailable(String reason) => {
    'status': 'unavailable',
    'reason': reason,
  };

  static Map<String, Object?> _rowsJson<T extends Object>(
    DecisionDocketAnswer<List<T>> answer,
    Map<String, Object?> Function(T row) row,
  ) => switch (answer) {
    DecisionDocketMeasured(:final value) => {
      'status': 'listed',
      'rows': [for (final item in value) row(item)],
    },
    DecisionDocketUnavailable(:final reason) => _unavailable(reason),
  };

  static List<String> _rowsText<T extends Object>(
    String title,
    DecisionDocketAnswer<List<T>> answer,
    String Function(T row) row,
  ) => switch (answer) {
    DecisionDocketMeasured(:final value) => [
      '$title: ${value.length}',
      for (final item in value) row(item),
    ],
    DecisionDocketUnavailable(:final reason) => [
      '$title: unavailable ($reason)',
    ],
  };
}

/// Computes whether a docket is due for a register, and its rows.
///
/// It writes nothing, proposes no disposition and holds no text of an entry's
/// body.
final class DecisionDocketService {
  /// Creates a service that reads other registers through [_roster] and lints
  /// every register under its limit in [_slugLimits]. The union it reads the
  /// register through leaves no entry out for that limit.
  ///
  /// The register is checked by [_linter] when one is supplied, and otherwise
  /// by a linter over the same roster and limits. A supplied linter must report
  /// on the register it is given: a finding is matched to its entry by file
  /// name.
  const DecisionDocketService({
    this._roster = const DecisionRegisterRoster.empty(),
    this._slugLimits = const DecisionSlugLimits(),
    this._linter,
  });

  final DecisionRoster _roster;
  final DecisionSlugLimits _slugLimits;
  final DecisionLinter? _linter;

  /// Lint findings at which signal 1 fires, as `docket-triggers` sets it.
  static const contradictionThreshold = 1;

  /// Pending force requests at which signal 2 fires, as `docket-triggers` sets
  /// it.
  static const forceRequestThreshold = 1;

  /// Citations of one entry at which signal 3 fires, as `docket-triggers` sets
  /// it.
  static const citationThreshold = 5;

  /// New entries at which signal 4 fires, as `docket-triggers` sets it.
  static const growthThreshold = 10;

  /// Amendments in force at which an entry is a consolidation candidate, as
  /// `a-docket-proposes-one-entry-to-restate-an-entry-with-five-amendments`
  /// sets it.
  static const candidateThreshold = 5;

  static const _noLedger =
      'no citation ledger is read, because none has a format yet';
  static final _markerSlug = RegExp(r'^docket-\d{4}-\d{2}-\d{2}$');

  /// Computes the docket of the register at [registerPath].
  ///
  /// [carriedOptions] are the further command-line words each printed force
  /// command needs to run as this one did, such as `--roster` and its path.
  ///
  /// The errors of [DecisionRegisterUnion.fromRegisterPaths] pass through when
  /// the register is ambiguous, unsupported or cannot be read.
  DecisionDocketResult read({
    required String registerPath,
    required String repoRoot,
    Iterable<String> carriedOptions = const [],
  }) {
    final register = DecisionRegisterUnion.fromRegisterPaths([
      registerPath,
    ], slugLimits: _slugLimits).registers.single;
    final linter =
        _linter ??
        DecisionLintService(roster: _roster, slugLimits: _slugLimits);
    final lint = linter.lint(registerPath: registerPath, repoRoot: repoRoot);
    final (:lastDocket, :growth) = _growth(registerPath);

    final blockers = lint.forceBlockers;
    final forceUnchecked = blockers.isEmpty
        ? null
        : 'lint did not check force, because of '
              '${blockers.map((it) => '${it.ruleId} on ${it.file}').join('; ')}';
    final pending = forceUnchecked == null
        ? _pendingEdges(register)
        : const <_PendingEdge>[];

    final entryByFile = {
      for (final entry in register.graph.entries.values)
        p.basename(entry.file): entry,
    };
    final contradictions = <DecisionLintDiagnostic>[];
    final retiredBodies = <DecisionRetiredBody>[];
    var exemptedSurfaces = 0;
    for (final finding in lint.diagnostics) {
      final file = p.basename(finding.file);
      if (finding.ruleId == DecisionLintRules.retiredBodyPresent) {
        retiredBodies.add((
          file: finding.file,
          command: decisionPruneCommand(entryByFile[file]!),
        ));
      } else if (isRosterWideSurfaceUnmatched(finding)) {
        exemptedSurfaces++;
      } else if (!pending.any((edge) => edge.explains(finding.ruleId, file))) {
        contradictions.add(finding);
      }
    }

    final signals = [
      DecisionDocketSignal(
        number: 1,
        name: 'contradiction',
        threshold: contradictionThreshold,
        reading: DecisionDocketMeasured(contradictions.length),
      ),
      DecisionDocketSignal(
        number: 2,
        name: 'pending force request',
        threshold: forceRequestThreshold,
        reading: forceUnchecked == null
            ? DecisionDocketMeasured(pending.length)
            : DecisionDocketUnavailable(forceUnchecked),
      ),
      const DecisionDocketSignal(
        number: 3,
        name: 'citation pressure',
        threshold: citationThreshold,
        reading: DecisionDocketUnavailable(_noLedger),
      ),
      DecisionDocketSignal(
        number: 4,
        name: 'growth',
        threshold: growthThreshold,
        reading: DecisionDocketMeasured(growth),
      ),
    ];

    final options = carriedOptions.map(shellWord).toList(growable: false);
    return DecisionDocketResult(
      register: lint.register,
      lastDocket: lastDocket,
      signals: signals,
      lensUnavailable: _noLedger,
      contradictions: contradictions,
      exemptedSurfaces: exemptedSurfaces,
      forceRequests: forceUnchecked == null
          ? DecisionDocketMeasured([
              for (final edge in pending)
                (
                  target: edge.target.slug,
                  author: edge.author,
                  kind: edge.kind,
                  command: [
                    DecisionNextStep(
                      kind: edge.kind,
                      target: edge.target.slug,
                      successor: edge.author,
                      registerPath: registerPath,
                      repoRoot: repoRoot,
                    ).command,
                    ...options,
                  ].join(' '),
                ),
            ])
          : DecisionDocketUnavailable(forceUnchecked),
      candidates: !signals.any((signal) => signal.fired)
          ? null
          : forceUnchecked == null
          ? DecisionDocketMeasured(_candidates(register))
          : DecisionDocketUnavailable(forceUnchecked),
      retiredBodies: retiredBodies,
    );
  }

  /// The last docket and the count of entries dated after it, from file names
  /// alone, so that a file that does not parse still counts.
  static ({DecisionDocketMarker? lastDocket, int growth}) _growth(
    String registerPath,
  ) {
    final names = [
      for (final file in Directory(registerPath).listSync().whereType<File>())
        if (isDecisionEntryFile(file.path) &&
            decisionFileSlug(file.path) != null)
          p.basename(file.path),
    ]..sort();
    final marker = names
        .where((name) => _markerSlug.hasMatch(decisionFileSlug(name)!))
        .lastOrNull;
    if (marker == null) return (lastDocket: null, growth: names.length);
    final date = _dateOf(marker);
    return (
      lastDocket: (slug: decisionFileSlug(marker)!, date: date),
      growth: names.where((name) => _dateOf(name).compareTo(date) > 0).length,
    );
  }

  /// The date a `<YYYY-MM-DD>-<slug>.md` file [name] starts with.
  static String _dateOf(String name) => name.substring(0, 10);

  /// Every authored edge whose target's cache does not name its author, by
  /// target file, then kind, then author.
  List<_PendingEdge> _pendingEdges(DecisionRegisterSnapshot register) => [
    for (final target in _byFile(register))
      for (final kind in const [
        DecisionEdgeKind.obsoletes,
        DecisionEdgeKind.updates,
      ])
        for (final author in _authorsOf(register, target, kind))
          if (!_isCached(target, kind, author))
            _PendingEdge(target: target, author: author, kind: kind),
  ];

  Set<String> _authorsOf(
    DecisionRegisterSnapshot register,
    DecisionEntry target,
    DecisionEdgeKind kind,
  ) => expectedForceCache(
    roster: _roster,
    originRegister: register.originRegister,
    target: target,
    localSources: switch (kind) {
      DecisionEdgeKind.obsoletes => register.graph.obsoletedBy(target.slug),
      DecisionEdgeKind.updates => register.graph.updatedBy(target.slug),
    },
    cached: const [],
    kind: kind,
  ).toSet();

  static bool _isCached(
    DecisionEntry target,
    DecisionEdgeKind kind,
    String author,
  ) => switch (kind) {
    DecisionEdgeKind.obsoletes =>
      target.cachedObsoletedBy == author &&
          target.status == '$supersededStatusPrefix$author',
    DecisionEdgeKind.updates => target.cachedUpdatedBy.contains(author),
  };

  List<DecisionDocketCandidate> _candidates(DecisionRegisterSnapshot register) {
    final candidates = <DecisionDocketCandidate>[];
    for (final entry in _byFile(register).where(isInForce)) {
      final (:sources, :unresolved) = checkedClauseSources(
        roster: _roster,
        graph: register.graph,
        originRegister: register.originRegister,
        target: entry,
      );
      // The first source is the entry itself.
      final amendments = [
        for (final source in sources.skip(1)) source.reference,
      ];
      if (amendments.length < candidateThreshold) continue;
      candidates.add((
        entry: entry.slug,
        count: amendments.length,
        amendments: amendments,
        unresolved: unresolved,
      ));
    }
    return candidates;
  }

  static List<DecisionEntry> _byFile(DecisionRegisterSnapshot register) =>
      register.graph.entries.values.toList()
        ..sort((left, right) => left.file.compareTo(right.file));
}

final class _PendingEdge {
  const _PendingEdge({
    required this.target,
    required this.author,
    required this.kind,
  });

  final DecisionEntry target;
  final String author;
  final DecisionEdgeKind kind;

  /// Whether the lint finding [ruleId] on the file named [file] reports a cache
  /// field that the force command of this edge rewrites.
  bool explains(String ruleId, String file) =>
      p.basename(target.file) == file &&
      switch (kind) {
        DecisionEdgeKind.obsoletes =>
          ruleId == DecisionLintRules.forceObsoletedBy ||
              ruleId == DecisionLintRules.forceStatus,
        DecisionEdgeKind.updates => ruleId == DecisionLintRules.forceUpdatedBy,
      };
}
