import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

final Directory _packageRoot = Directory.current;
final Directory _repoRoot = Directory(
  p.normalize(p.join(_packageRoot.path, '..', '..')),
);
final File _canonicalSkill = File(
  p.join(_repoRoot.path, 'skills', 'ratify', 'SKILL.md'),
);

String get _skill => _canonicalSkill.readAsStringSync();

/// Expects each of [markers] in [within], the whole skill by default, each
/// after the one before.
void _expectInOrder(List<String> markers, {String? within}) {
  final text = within ?? _skill;
  var cursor = 0;
  for (final marker in markers) {
    final index = text.indexOf(marker, cursor);
    expect(index, isNot(-1), reason: 'missing or out of order: $marker');
    cursor = index + marker.length;
  }
}

/// The skill's text from the line [start] up to the line [end], unfolded.
String _between(String start, String end) {
  final from = _skill.indexOf('\n$start\n');
  expect(from, isNot(-1), reason: 'no "$start" heading');
  final to = _skill.indexOf('\n$end\n', from + 1);
  expect(to, isNot(-1), reason: 'no "$end" heading after "$start"');
  return _skill.substring(from, to);
}

/// [text] with every run of whitespace folded to one space.
String _folded(String text) => text.replaceAll(RegExp(r'\s+'), ' ');

const _computeHeading = '### 1. Compute the docket';
const _firesHeading =
    '### 2. Add the citation ledger, then decide whether the docket fires';
const _worksheetHeading = '### 3. Build the worksheet';
const _consolidationHeading = '#### Consolidation rows';
const _presentHeading = '#### Present the worksheet';
const _applyHeading = '### 4. Apply the accepted rows in this order';
const _orderHeading = '#### The consolidation order';
const _recordHeading =
    "### 5. Record the docket's own entry, last, and validate";

/// One sandbox repository: a register plus the surfaces its entries govern.
final class _Docket {
  _Docket()
    : root = Directory(
        p.join(
          Directory.systemTemp.createTempSync('ratify-skill-').path,
          'sandbox_repo',
        ),
      ) {
    register = Directory(p.join(root.path, 'docs', 'decisions'))
      ..createSync(recursive: true);
    File(p.join(root.path, 'lib', 'watcher.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync('final class Watcher {}\n');
  }

  final Directory root;
  late final Directory register;

  File entry(
    String slug, {
    required int day,
    List<String> obsoletes = const [],
    List<String> updates = const [],
    List<String> updatedBy = const [],
    List<String> decisionMakers = const ['agent'],
    List<String> surfaces = const ['lib/**'],
    String body = '''
## Decision Outcome

A fixture decision governing the sandbox surfaces.
''',
  }) {
    final date = '2026-01-${day.toString().padLeft(2, '0')}';
    final quotedSurfaces = surfaces.map((surface) => '"$surface"').join(', ');
    final file = File(p.join(register.path, '$date-$slug.md'));
    file.writeAsStringSync('''
---
status: accepted
date: $date
decision-makers: [${decisionMakers.join(', ')}]
consulted: []
informed: []
register:
  spec: 1
  slug: $slug
  surfaces: [$quotedSurfaces]
  obsoletes: [${obsoletes.join(', ')}]
  updates: [${updates.join(', ')}]
  obsoleted-by: null
  updated-by: [${updatedBy.join(', ')}]
  bead: null
  legacy-id: null
---

# $slug

$body''');
    return file;
  }

  DecisionLintResult get lint => const DecisionLintService().lint(
    registerPath: register.path,
    repoRoot: root.path,
  );

  static const _service = DecisionMutationService(
    committedText: _WorkingTreeText(),
  );

  void obsolete(String target, {required String by}) => _service.obsolete(
    registerPath: register.path,
    repoRoot: root.path,
    target: target,
    successor: by,
  );

  void update(String target, {required String by}) => _service.update(
    registerPath: register.path,
    repoRoot: root.path,
    target: target,
    successor: by,
  );

  void dispose() {
    final temp = root.parent;
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  }
}

/// A candidate `rule` that updates `base`, with four amendments to retire and
/// a shared one, `amend-five`, that also updates `other`.
final class _ConsolidationGroup {
  _ConsolidationGroup(this._docket)
    : base = _docket.entry('base', day: 1, updatedBy: const ['rule']),
      rule = _docket.entry(
        'rule',
        day: 3,
        updates: const ['base'],
        updatedBy: amendments,
      ),
      retiringFiles = [
        for (final (index, slug) in retiring.indexed)
          _docket.entry(slug, day: 4 + index, updates: const ['rule']),
      ],
      shared = _docket.entry(
        'amend-five',
        day: 8,
        updates: const ['rule', 'other'],
      ) {
    _docket.entry('other', day: 2, updatedBy: const ['amend-five']);
  }

  static const retiring = [
    'amend-one',
    'amend-two',
    'amend-three',
    'amend-four',
  ];
  static const amendments = [...retiring, 'amend-five'];

  final _Docket _docket;
  final File base;
  final File rule;
  final List<File> retiringFiles;
  final File shared;

  /// Records `rule-restated`, whose clause map leaves out [unmapped].
  void restate({String? unmapped}) {
    final carried = [
      for (final slug in ['rule', ...retiring])
        if (slug != unmapped) '| $slug | outcome | carried | outcome |',
    ];
    _docket.entry(
      'rule-restated',
      day: 10,
      obsoletes: const ['rule', ...retiring],
      updates: const ['amend-five', 'base'],
      decisionMakers: const ['nico', 'ratify'],
      body:
          '''
## Decision Outcome

The current rule, restated whole.

## Clause map

| source | clause | outcome | where or why |
| --- | --- | --- | --- |
${carried.join('\n')}
| amend-five | outcome | stays | outcome |
''',
    );
  }
}

/// A refused mutation whose message holds [text].
Matcher _refusalNaming(String text) => isA<DecisionMutationException>().having(
  (refusal) => refusal.message,
  'message',
  contains(text),
);

void main() {
  test('binds the worksheet to the four ratified docket signals', () {
    for (final clause in [
      'decisions#docket-triggers',
      'It does NOT fire on the calendar, on bead closes, on landings, or on '
          'register size alone below the growth threshold.',
      'Hold a docket for ONE register',
    ]) {
      expect(_folded(_skill), contains(clause), reason: clause);
    }
    _expectInOrder([
      '| pending force request | 2 |',
      '| contradiction | 1 |',
      '| citation pressure | 3 |',
      '| growth | 4 |',
    ], within: _between(_worksheetHeading, _consolidationHeading));
  });

  test('computes signals and rows with decisions docket and no shell', () {
    _expectInOrder([
      r'decisions docket --json --register "$docket_register" --repo-root .',
      'The verb computes the signals and the rows. Parse its JSON, never its '
          'readable form.',
      'When it refuses, no signal can be trusted: report the refusal and hold '
          'no docket.',
    ], within: _folded(_between(_computeHeading, _firesHeading)));
    for (final word in [
      'grep',
      'awk',
      'docket_since',
      'docket_new',
      'lint.json',
      'index.json',
    ]) {
      expect(_skill, isNot(contains(word)), reason: word);
    }
  });

  test('adds the citation ledger before deciding whether the docket fires', () {
    _expectInOrder([
      'When the caller supplies one, add it before you decide whether the '
          'docket fires.',
      'five citations of one decision by `decision-alignment` since the last '
          'docket (signal 3)',
      'one decision the lens graded F for a structural contradiction (the '
          'lens half of signal 1)',
      'The last docket is `lastDocket.date`; when `lastDocket` is null, every '
          'citation counts.',
      'The docket fires when `fires` is true or when either ledger signal '
          'reaches its threshold.',
      "Never stop on the verb's answer alone while a ledger is still to be "
          'read.',
      'When neither holds, say so, hold no docket and write nothing.',
    ], within: _folded(_between(_firesHeading, _worksheetHeading)));
  });

  test('finds candidates by the short route only when the ledger alone '
      'fires', () {
    _expectInOrder([
      'When the verb fires, they are the rows it lists in `candidates`',
      'When only the ledger fires, the verb lists none, so find them by this '
          'route.',
      'From `decisions index --json`, take each `accepted` decision of this '
          'register that five or more `accepted` decisions name in a resolved '
          '`updates` edge, and confirm each one:',
      r'decisions clauses <slug> --register "$docket_register" --json',
      'Only then count by hand',
    ], within: _folded(_between(_consolidationHeading, _presentHeading)));
  });

  test('names the source of the new entries and of the amendment edges', () {
    expect(
      _folded(_between(_worksheetHeading, _consolidationHeading)),
      contains(
        'The verb counts growth and does not name the new entries: they are '
        'the files of the register whose names carry a date after '
        '`lastDocket.date`, or every entry when `lastDocket` is null. The '
        'index carries no date.',
      ),
    );
    _expectInOrder([
      'Which entries an amendment updates, and which entries amend it, are in '
          'the `edges[]` of `decisions index --json`.',
      'Under a station, run it with no positional register, so that it returns '
          'the whole roster.',
      'Without one, name the register folders you have: '
          '`decisions index --json docs/decisions <register-path>`',
      'Read the edges of the amendment for what it updates, and the edges of '
          'the other entries for what amends it.',
    ], within: _folded(_between(_consolidationHeading, _presentHeading)));
  });

  test('names the members of the verb that the worksheet is built from', () {
    _expectInOrder([
      '* `lastDocket`: the `slug` and `date` of the last docket, or null.',
      '* `fires`: whether a signal the verb measured reached its threshold.',
      "* `signals[]`: each signal's value and threshold, or `unavailable` and "
          'why.',
      '* `contradictions[]`: each with `ruleId`, `file` and `message`.',
      '* `forceRequests` and `candidates`: each with a `status`, and `rows` '
          'when `listed`.',
      '* `retiredBodies[]`: each with `file` and `command`.',
    ], within: _folded(_between(_computeHeading, _firesHeading)));
    expect(
      _folded(_between(_worksheetHeading, _consolidationHeading)),
      contains(
        'Contradiction rows come from `contradictions` and from the lens '
        'grades in the ledger, force-request rows from `forceRequests`, and '
        'citation rows from the ledger.',
      ),
    );
    expect(
      _folded(_between(_presentHeading, _applyHeading)),
      contains(
        '`evidence` is literal and never a paraphrase: the `ruleId` and `file` '
        'of a contradiction, the `command` of a force request, the count or '
        'grade the ledger gives, or the growth count.',
      ),
    );
  });

  test('reports an unavailable signal as unavailable and never as zero', () {
    _expectInOrder([
      'Report a signal the verb gives as `unavailable` as `unavailable` on the '
          'worksheet, with its reason, and never as zero.',
      'With no ledger, that holds for signal 3 and for the lens half of '
          'signal 1.',
      'With one, report those two with the values the ledger gives.',
      'A list the verb gives as `unavailable` has no rows: report it so, and '
          'do not derive it another way.',
    ], within: _folded(_between(_firesHeading, _worksheetHeading)));
  });

  test('writes nothing before the human rules and takes no batch accept', () {
    expect(
      _folded(_skill),
      contains(
        'Write no entry and run no force command before the human has ruled '
        'on its row.',
      ),
    );
    expect(
      _folded(_between(_presentHeading, _applyHeading)),
      contains('There is no default and no batch accept.'),
    );
  });

  test('keeps the rules of a docket that are not computing', () {
    expect(_folded(_skill), contains('Hold a docket for ONE register'));
    _expectInOrder([
      'Only entries of the register under docket are ruled on.',
      '`retiredBodies` lists each entry with a `retired.body-present` finding.',
      'it fires no docket and takes no row',
      "The docket's own entry, whose slug is `docket-<YYYY-MM-DD>`, is the "
          'only marker of the last docket. No other state exists, and none may '
          'be introduced.',
      'Hold at most one docket per register per day.',
      'When `lastDocket.date` is today, carry the signals to the next docket.',
    ], within: _folded(_between(_computeHeading, _firesHeading)));
    expect(
      _folded(_between(_worksheetHeading, _consolidationHeading)),
      contains(
        'A docket NEVER edits an authored field. `obsoletes`, `updates`, '
        '`spec`, `slug`, `bead` and `legacy-id` are written by their author '
        'once, and `surfaces` changes only through `decisions resurface` after '
        'a move, never at a docket',
      ),
    );
  });

  test('uses the docket entry as the only per-register marker', () {
    expect(_skill, contains('slug: docket-{YYYY-MM-DD}'));
    _expectInOrder([
      _applyHeading,
      _recordHeading,
      'write it even when every row was rejected',
      'decisions lint docs/decisions --repo-root .',
    ]);
  });

  test('a stale force cache and a contradiction produce distinct rows', () {
    final docket = _Docket();
    addTearDown(docket.dispose);
    docket.entry('poll-only', day: 1);
    docket.entry('watch-allowed', day: 2);
    docket.entry('stale-target', day: 3);
    docket.entry('force-request', day: 4, obsoletes: const ['stale-target']);

    final result = docket.lint;
    expect(result.isClean, isFalse);
    expect(
      result.diagnostics
          .where((d) => d.file.endsWith('2026-01-03-stale-target.md'))
          .map((d) => d.ruleId)
          .toSet(),
      {DecisionLintRules.forceObsoletedBy, DecisionLintRules.forceStatus},
    );

    expect(
      DecisionIndex.fromRegisterPaths([docket.register.path])
          .governing('sandbox_repo/lib/watcher.dart')
          .decisions
          .map((decision) => decision.slug)
          .toSet(),
      containsAll(['poll-only', 'watch-allowed']),
    );

    expect(
      _skill,
      contains(
        '| pending force request | 2 | the force operation the request '
        'already authored |',
      ),
    );
    expect(
      _skill,
      contains(
        '| contradiction | 1 | a new disposition entry authoring the '
        'resolving edge, then its force operation |',
      ),
    );
  });

  test('accepting each row emits its force operation and lints clean', () {
    final docket = _Docket();
    addTearDown(docket.dispose);
    final pollOnly = docket.entry('poll-only', day: 1);
    final watchAllowed = docket.entry('watch-allowed', day: 2);
    final staleTarget = docket.entry('stale-target', day: 3);
    docket.entry('force-request', day: 4, obsoletes: const ['stale-target']);
    const service = DecisionMutationService(committedText: _WorkingTreeText());

    service.obsolete(
      registerPath: docket.register.path,
      repoRoot: docket.root.path,
      target: 'stale-target',
      successor: 'force-request',
    );
    expect(parseEntry(staleTarget.path).status, 'superseded by force-request');
    expect(parseEntry(staleTarget.path).cachedObsoletedBy, 'force-request');

    docket.entry(
      'poll-only-governs-watching',
      day: 5,
      obsoletes: const ['watch-allowed'],
      decisionMakers: const ['nico', 'ratify'],
    );
    service.obsolete(
      registerPath: docket.register.path,
      repoRoot: docket.root.path,
      target: 'watch-allowed',
      successor: 'poll-only-governs-watching',
    );
    expect(
      parseEntry(watchAllowed.path).status,
      'superseded by poll-only-governs-watching',
    );
    expect(parseEntry(pollOnly.path).status, 'accepted');

    final marker = docket.entry(
      'docket-2026-01-06',
      day: 6,
      decisionMakers: const ['nico', 'ratify'],
      surfaces: const ['docs/decisions/**'],
    );
    expect(parseEntry(marker.path).decisionMakers, contains('nico'));

    final after = docket.lint;
    expect(after.isClean, isTrue, reason: '${after.toJson()}');

    final markerPattern = RegExp(
      r'^\s*slug:\s*docket-\d{4}-\d{2}-\d{2}\s*$',
      multiLine: true,
    );
    expect(
      docket.register
          .listSync()
          .whereType<File>()
          .where((file) => markerPattern.hasMatch(file.readAsStringSync()))
          .map((file) => p.basename(file.path))
          .toList(),
      ['2026-01-06-docket-2026-01-06.md'],
    );
  });

  test('two unsettled force requests settle sequentially', () {
    final docket = _Docket();
    addTearDown(docket.dispose);
    final targetOne = docket.entry('target-one', day: 1);
    final requestOne = docket.entry(
      'request-one',
      day: 2,
      obsoletes: const ['target-one'],
    );
    final targetTwo = docket.entry('target-two', day: 3);
    final requestTwo = docket.entry(
      'request-two',
      day: 4,
      obsoletes: const ['target-two'],
    );
    final targetOneAuthoredBefore = _authored(parseEntry(targetOne.path));
    final requestOneBefore = requestOne.readAsBytesSync();
    final targetTwoAuthoredBefore = _authored(parseEntry(targetTwo.path));
    final requestTwoBefore = requestTwo.readAsBytesSync();
    const service = DecisionMutationService(committedText: _WorkingTreeText());

    service.obsolete(
      registerPath: docket.register.path,
      repoRoot: docket.root.path,
      target: 'target-one',
      successor: 'request-one',
    );
    service.obsolete(
      registerPath: docket.register.path,
      repoRoot: docket.root.path,
      target: 'target-two',
      successor: 'request-two',
    );

    final settledOne = parseEntry(targetOne.path);
    expect(settledOne.status, 'superseded by request-one');
    expect(settledOne.cachedObsoletedBy, 'request-one');
    expect(isRetiredStub(settledOne), isTrue);
    expect(_authored(settledOne), targetOneAuthoredBefore);
    expect(requestOne.readAsBytesSync(), orderedEquals(requestOneBefore));

    final settledTwo = parseEntry(targetTwo.path);
    expect(settledTwo.status, 'superseded by request-two');
    expect(settledTwo.cachedObsoletedBy, 'request-two');
    expect(isRetiredStub(settledTwo), isTrue);
    expect(_authored(settledTwo), targetTwoAuthoredBefore);
    expect(requestTwo.readAsBytesSync(), orderedEquals(requestTwoBefore));

    final result = docket.lint;
    expect(result.isClean, isTrue, reason: '${result.toJson()}');
  });

  test('settles authored rows one at a time', () {
    _expectInOrder([
      'apply them one row at a time in the order above',
      'lint after the final row',
      'Never hand-edit a force cache to settle a row.',
    ], within: _folded(_between(_applyHeading, _orderHeading)));
  });

  test('reads the refusal of a force command and never works around it', () {
    final apply = _folded(_between(_applyHeading, _recordHeading));
    expect(
      apply,
      contains(
        'A force command that refuses writes nothing and says why. Read the '
        'refusal and never work around it.',
      ),
    );
    for (final removed in [
      'candidate register is not clean',
      'Honour what the force commands enforce',
    ]) {
      expect(apply, isNot(contains(removed)), reason: removed);
    }
  });

  test('an uncut retired entry fires no docket and is pruned', () {
    final prose = _skill.replaceAll(RegExp(r'\s+'), ' ');
    for (final clause in [
      "That entry's force is already ruled",
      'it fires no docket and takes no row: cut it with the `decisions prune`',
      'A `retired.body-present` finding is settled the same way, with the '
          '`decisions prune` command it names',
    ]) {
      expect(prose, contains(clause), reason: clause);
    }
  });

  test('lists consolidation candidates without a fifth signal', () {
    expect(
      _folded(_between(_worksheetHeading, _consolidationHeading)),
      contains('one per consolidation candidate, and nothing else'),
    );
    expect(
      _folded(_between(_firesHeading, _worksheetHeading)),
      contains(
        'A candidate is not a signal: it fires no docket, and no docket is '
        'held for one alone',
      ),
    );

    expect(
      _between(_worksheetHeading, _consolidationHeading).split('\n'),
      contains(
        '| consolidation | none (listed at 5 amendments) | '
        '`consolidate into <slug>`: one new entry that restates the current '
        'rule and retires what it absorbs | `decide`, a commit, then the '
        'force commands in the consolidation order of step 4 |',
      ),
    );

    final section = _folded(_between(_consolidationHeading, _presentHeading));
    _expectInOrder([
      'an entry in force of the register under docket that five or more '
          'entries in force amend',
      'An amendment in another register counts toward the five',
      'One the roster cannot resolve is not counted, because its force cannot '
          'be read',
      r'decisions clauses <slug> --register "$docket_register" --json',
      'The distinct `source` values of its `rows`, less its `target`, are the '
          'amendments in force, those whose force request is still pending '
          'included.',
      'Count only those that `updated-by` in the entry\'s front matter names, '
          'where an amendment of this register stands without its `<repo>#`: '
          'they give the count and the amending slugs.',
      'Only then count by hand',
      'An authored edge that `updated-by` does not name yet is a pending force '
          'request, which is signal 2, and is not counted',
    ], within: section);
    expect(
      _between(
        _recordHeading,
        'The docket entry authors no edges; the disposition entries carry '
        'them.',
      ),
      contains('| {1-4, or none (listed at 5 amendments)} |'),
    );

    final present = _folded(_between(_presentHeading, _applyHeading));
    for (final clause in [
      '`vacate with <slug>`, `consolidate into <slug>`, `reject` or `affirm`',
      'For a consolidation row, `signal` is `none (listed at 5 amendments)` '
          'and `evidence` is the count and the amending slugs, nothing else',
    ]) {
      expect(present, contains(clause));
    }
  });

  test('a pending amendment is in the group of a consolidation and not in its '
      'count', () {
    final docket = _Docket();
    addTearDown(docket.dispose);
    final group = _ConsolidationGroup(docket);
    docket.entry('amend-six', day: 9, updates: const ['rule']);

    final candidates = const DecisionDocketService()
        .read(registerPath: docket.register.path, repoRoot: docket.root.path)
        .candidates;
    final candidate =
        (candidates! as DecisionDocketMeasured<List<DecisionDocketCandidate>>)
            .value
            .singleWhere((row) => row.entry == 'rule');
    expect(candidate.count, 5);
    expect(candidate.amendments, isNot(contains('sandbox_repo#amend-six')));
    final clauses = const DecisionClauseService().list(
      registerPath: docket.register.path,
      target: 'rule',
    );
    expect(
      clauses.rows.map((row) => row.source),
      contains('sandbox_repo#amend-six'),
    );

    docket.update('rule', by: 'amend-six');
    group.restate();
    expect(
      () => docket.obsolete('rule', by: 'rule-restated'),
      throwsA(_refusalNaming('sandbox_repo#amend-six')),
    );

    _expectInOrder([
      '**The group** is the original and every amendment in force that '
          '`decisions clauses` lists for it.',
      'A pending amendment is not counted, but it is in force and in the '
          'group: it takes a fate, and its clauses go into the clause map, '
          'like any other.',
    ], within: _folded(_between(_consolidationHeading, _presentHeading)));
    _expectInOrder([
      'leave it to the next docket.',
      'A pending amendment that the draft covers needs its own ruling first.',
      'An accepted `decisions update` row that settles it leaves the group as '
          'drafted, so the consolidation goes on.',
      'When it has no accepted row, defer the consolidation in the same way, '
          'because `decisions obsolete` on the original would settle the '
          'amendment without a ruling. Otherwise:',
    ], within: _folded(_between(_orderHeading, _recordHeading)));
  });

  test('adds no row for an amendment the obsolete command settles', () {
    expect(
      _folded(_between(_worksheetHeading, _consolidationHeading)),
      contains(
        'Signal 2 can count more requests than `forceRequests` has rows. '
        'While a binding replacement of an entry is pending, the verb lists '
        'its `obsolete` command and no `update` command for it, because that '
        "`obsolete` settles the entry's pending amendments too. Add no row "
        'for them.',
      ),
    );
  });

  test('says which amendments a consolidation retires and which stay', () {
    final section = _folded(_between(_consolidationHeading, _presentHeading));
    _expectInOrder([
      '**Shared: stays in force.** It also updates another entry in force, '
          'inside the group or outside it, or an entry in force outside the '
          'group amends it.',
      '**In another register: stays in force.**',
      'This docket never retires it and runs no force command on it',
      '**Every other amendment: retired with the original.**',
      'When you decide what is shared, an edge end the roster cannot resolve '
          'counts as in force',
      'one `obsoletes` edge to each entry it retires',
      'one `updates` edge to each amendment that stays in force',
      'one `updates` edge to each entry in force that the original itself '
          'updates',
      'Leave one out only when the clause map drops every clause of the '
          'original that amends that entry',
      'An edge to an entry of another register is written `<repo>#<slug>`. It '
          "is a pending force request there, and that register's own docket "
          'rules on it',
    ], within: section);
  });

  test('a clause of an amendment that stays in force takes stays', () {
    expect(
      _folded(_between(_consolidationHeading, _presentHeading)),
      contains(
        '* Every clause of an amendment that stays in force takes `stays`, '
        'whether or not the new entry restates it, because its own entry goes '
        'on binding. When the new entry restates it, `where or why` names the '
        'restating clause; otherwise the cell is empty.',
      ),
    );
  });

  test('a consolidation needs a clause map, a second reading and the '
      'owner', () {
    final section = _folded(_between(_consolidationHeading, _presentHeading));
    final draft = section.indexOf('**The draft.**');
    expect(draft, isNot(-1));
    _expectInOrder([
      r'decisions clauses <slug> --register "$docket_register"',
      r'The draft is a file in `$docket_scratch`, never in the register, '
          'until its row is accepted',
      'the filled table under `## Clause map`',
      'A clause of an entry being retired is `carried`, naming the clause of '
          'the new entry that restates it, or `dropped`, with the reason',
      "Give a second agent the originals and the draft, and not the drafter's "
          'reasoning',
      'each `carried` clause still means the same',
      'each `stays` clause whose row names a restating clause is restated '
          'with the same meaning',
      'each `dropped` clause has a true reason',
      "Its findings go in the row's `argument` column",
      'Nothing is retired before the owner accepts the row',
      r'the draft goes with `$docket_scratch`, and a later docket drafts '
          'afresh',
    ], within: section.substring(draft));
  });

  test('states three exceptions for a consolidation row only', () {
    const only = 'For a consolidation row only';
    _expectInOrder([
      'never open an entry no signal named.',
      '$only, this reading bound does not hold for the drafter and the second '
          'agent',
      'The worksheet still quotes no entry body.',
      '| row class |',
    ], within: _folded(_between(_worksheetHeading, _consolidationHeading)));
    _expectInOrder([
      '`argument` is one sentence',
      '$only, `argument` holds more than its one sentence: after it come the '
          "path of the draft and the second agent's findings, or "
          '`no findings`',
    ], within: _folded(_between(_presentHeading, _applyHeading)));
    _expectInOrder([
      'exactly one authored edge to the target',
      '$only, the new entry authors more than one edge: one `obsoletes` edge '
          'to each entry it retires and one `updates` edge to each entry that '
          'step 3 names',
    ], within: _folded(_between(_applyHeading, _orderHeading)));
    expect(only.allMatches(_folded(_skill)), hasLength(3));
  });

  test('orders the force commands of a consolidation', () {
    _expectInOrder([
      'Apply pending-force-request rows first',
      'then contradiction and new-decision rows',
      'then consolidation rows, after every other accepted row',
    ], within: _folded(_between(_applyHeading, _orderHeading)));
    _expectInOrder([
      'If an earlier row retired or amended the original or one of its '
          'amendments, or added an amendment to the original',
      'mark the row `deferred`',
      'Record the draft with the `decide` skill, with the owner in '
          '`decision-makers`, and commit it',
      'Run its `next:` lines in the order below, not as printed, and leave out '
          'each one for another register',
      "Run `decisions obsolete` on the original first, while its amendments' "
          'texts can still be read',
      'Run `decisions obsolete` on each amendment to be retired',
      'Run `decisions update` on each shared amendment of this register',
      'Run `decisions update` on each other entry of this register that the '
          'new entry updates because the original did',
      'Run no force command on an entry of another register',
      'Without a station, give each of these commands the '
          '`--roster <register-path>` options that `decisions clauses` took',
    ], within: _folded(_between(_orderHeading, _recordHeading)));
  });

  test('an unresolved amendment leaves a consolidation row with no draft', () {
    expect(
      _folded(_between(_consolidationHeading, _presentHeading)),
      contains(
        '**An amendment that cannot be resolved.** The verb names it in the '
        "row's `unresolved`, and `decisions clauses` refuses. When only the "
        'ledger fires, the verb gives no such row, and that refusal names the '
        'amendment. When the count without it still reaches five, the entry '
        "keeps its row. Make no draft. The row's `argument` names the "
        'unresolved amendment, its disposition carries the slug a later draft '
        'would take, and the row is `deferred` without a ruling.',
      ),
    );
  });

  test('the consolidation order ends with a clean register', () {
    final docket = _Docket();
    addTearDown(docket.dispose);
    final group = _ConsolidationGroup(docket)..restate();

    final clauses = const DecisionClauseService().list(
      registerPath: docket.register.path,
      target: 'rule',
    );
    expect(
      clauses.rows.map((row) => row.source).toSet()..remove(clauses.target),
      {for (final slug in _ConsolidationGroup.amendments) 'sandbox_repo#$slug'},
    );

    for (final target in ['rule', ..._ConsolidationGroup.retiring]) {
      docket.obsolete(target, by: 'rule-restated');
    }
    for (final target in ['amend-five', 'base']) {
      docket.update(target, by: 'rule-restated');
    }

    for (final file in [group.rule, ...group.retiringFiles]) {
      final entry = parseEntry(file.path);
      expect(entry.status, 'superseded by rule-restated', reason: entry.slug);
      expect(isRetiredStub(entry), isTrue, reason: entry.slug);
    }
    for (final file in [group.shared, group.base]) {
      final entry = parseEntry(file.path);
      expect(entry.status, 'accepted', reason: entry.slug);
      expect(
        entry.cachedUpdatedBy,
        contains('rule-restated'),
        reason: entry.slug,
      );
    }
    final result = docket.lint;
    expect(result.isClean, isTrue, reason: '${result.toJson()}');
  });

  test('retiring the original first refuses a bad map before any cut', () {
    // The map misses the clause of the last amendment to be retired.
    final originalFirst = _Docket();
    addTearDown(originalFirst.dispose);
    final whole = _ConsolidationGroup(originalFirst)
      ..restate(unmapped: 'amend-four');
    expect(
      () => originalFirst.obsolete('rule', by: 'rule-restated'),
      throwsA(_refusalNaming('sandbox_repo#amend-four')),
    );
    for (final file in [whole.rule, ...whole.retiringFiles]) {
      expect(parseEntry(file.path).status, 'accepted', reason: file.path);
    }

    final amendmentsFirst = _Docket();
    addTearDown(amendmentsFirst.dispose);
    final partial = _ConsolidationGroup(amendmentsFirst)
      ..restate(unmapped: 'amend-four');
    for (final target in ['amend-one', 'amend-two', 'amend-three']) {
      amendmentsFirst.obsolete(target, by: 'rule-restated');
    }
    expect(
      () => amendmentsFirst.obsolete('amend-four', by: 'rule-restated'),
      throwsA(_refusalNaming('sandbox_repo#amend-four')),
    );
    expect(isRetiredStub(parseEntry(partial.retiringFiles.first.path)), isTrue);
  });

  test('a draft that updates an entry retired earlier cannot be settled', () {
    final docket = _Docket();
    addTearDown(docket.dispose);
    final group = _ConsolidationGroup(docket);
    docket.entry('base-replaced', day: 9, obsoletes: const ['base']);
    docket.obsolete('base', by: 'base-replaced');

    group.restate();
    for (final target in ['rule', ..._ConsolidationGroup.retiring]) {
      docket.obsolete(target, by: 'rule-restated');
    }
    docket.update('amend-five', by: 'rule-restated');
    expect(
      () => docket.update('base', by: 'rule-restated'),
      throwsA(_refusalNaming('target "base" must currently be accepted')),
    );
    expect(docket.lint.diagnostics.map((d) => (p.basename(d.file), d.ruleId)), [
      ('2026-01-01-base.md', DecisionLintRules.forceUpdatedBy),
    ]);

    expect(
      _folded(_between(_orderHeading, _recordHeading)),
      contains(
        'If an earlier row retired any other entry the draft updates, the '
        'draft amends an entry that is out of force, and `decisions update` '
        'refuses it after the group is already cut. In either case mark the '
        'row `deferred`, record nothing for it and leave it to the next '
        'docket.',
      ),
    );
  });

  test('the pack declares ratify as the operator-facing docket skill', () {
    final manifest =
        loadYaml(
              File(
                p.join(_packageRoot.path, 'extension', 'mcp', 'config.yaml'),
              ).readAsStringSync(),
            )
            as YamlMap;
    final ratify = (manifest['skills'] as YamlList).cast<YamlMap>().singleWhere(
      (skill) => skill['id'] == 'ratify',
    );
    expect(ratify['audience'], 'operator');
    expect(ratify['path'], 'station_overlay/claude/skills/ratify/SKILL.md');
    expect(
      File(
        p.join(
          _packageRoot.path,
          'extension',
          'station_overlay',
          'claude',
          'skills',
          'ratify',
          'SKILL.md',
        ),
      ).readAsBytesSync(),
      _canonicalSkill.readAsBytesSync(),
    );
  });
}

/// Answers with each file as it stands, as if it had just been committed.
final class _WorkingTreeText implements CommittedTextReader {
  const _WorkingTreeText();

  @override
  CommittedText? read(String file) => CommittedText(
    text: File(file).readAsStringSync(),
    path: 'docs/decisions/${p.basename(file)}',
  );
}

Map<String, Object?> _authored(DecisionEntry entry) => {
  'date': entry.date,
  'spec': entry.spec,
  'slug': entry.slug,
  'surfaces': entry.surfaces,
  'obsoletes': entry.obsoletes,
  'updates': entry.updates,
  'bead': entry.bead,
  'legacyId': entry.legacyId,
  'decisionMakers': entry.decisionMakers,
};
