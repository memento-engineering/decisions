import 'dart:convert';
import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/committed_text.dart';
import 'support/fixture_body.dart';

const _noLedger = 'no citation ledger is read, because none has a format yet';

void main() {
  late Directory sandbox;
  late String alpha;
  late String bravo;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('decisions-docket-test-');
    alpha = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
    bravo = p.join(sandbox.path, 'bravo', 'docs', 'decisions');
    for (final register in [alpha, bravo]) {
      Directory(register).createSync(recursive: true);
      File(p.join(register, '..', '..', 'README.md'))
          .writeAsStringSync('# fixture\n');
    }
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  String root() => p.join(sandbox.path, 'alpha');

  DecisionDocketResult read({List<String> roster = const []}) =>
      DecisionDocketService(
        roster: DecisionRegisterRoster.fromRegisterPaths(roster),
      ).read(registerPath: alpha, repoRoot: root());

  int? valueOf(DecisionDocketResult result, int signal) =>
      switch (result.signals[signal - 1].reading) {
        DecisionDocketMeasured(:final value) => value,
        DecisionDocketUnavailable() => null,
      };

  List<T> rowsOf<T extends Object>(DecisionDocketAnswer<List<T>>? answer) =>
      (answer! as DecisionDocketMeasured<List<T>>).value;

  /// The end of a force command printed for alpha.
  String location() => '--register $alpha --repo-root ${root()}';

  /// Writes `rule` in alpha with an `updated-by` cache naming [amendments], and
  /// each of them, in the register its reference names.
  void writeAmended(List<String> amendments, {List<String> absent = const []}) {
    _writeEntry(
      alpha,
      date: '2026-01-01',
      slug: 'rule',
      updatedBy: [...amendments, ...absent],
    );
    for (final amendment in amendments) {
      final foreign = amendment.startsWith('bravo#');
      _writeEntry(
        foreign ? bravo : alpha,
        date: '2026-01-02',
        slug: amendment.replaceFirst('bravo#', ''),
        updates: [foreign ? 'alpha#rule' : 'rule'],
      );
    }
  }

  /// Writes an entry whose surface matches nothing: a contradiction, and so a
  /// docket that fires.
  void writeUnmatched() => _writeEntry(
    alpha,
    date: '2026-01-03',
    slug: 'unmatched',
    surfaces: ['gone/**'],
  );

  group('the marker and growth', () {
    void writeNew(int count, {String month = '03'}) {
      for (var day = 1; day <= count; day++) {
        final date = '2026-$month-${'$day'.padLeft(2, '0')}';
        _writeEntry(alpha, date: date, slug: 'new-$month-$day');
      }
    }

    test('without a docket entry every entry is new', () {
      writeNew(3);

      final result = read();
      expect(result.lastDocket, isNull);
      expect(valueOf(result, 4), 3);
    });

    test('entries are counted from the docket entry, and one of its own day is '
        'not new', () {
      _writeEntry(alpha, date: '2026-02-01', slug: 'docket-2026-02-01');
      _writeEntry(alpha, date: '2026-01-31', slug: 'before');
      _writeEntry(alpha, date: '2026-02-01', slug: 'same-day');
      writeNew(2);

      final result = read();
      expect(result.lastDocket, (
        slug: 'docket-2026-02-01',
        date: '2026-02-01',
      ));
      expect(valueOf(result, 4), 2);
    });

    test('of two docket entries the newer is the marker', () {
      _writeEntry(alpha, date: '2026-02-01', slug: 'docket-2026-02-01');
      _writeEntry(alpha, date: '2026-04-01', slug: 'docket-2026-04-01');
      writeNew(2);
      writeNew(1, month: '05');

      final result = read();
      expect(result.lastDocket?.date, '2026-04-01');
      expect(valueOf(result, 4), 1);
    });

    test('a slug that only starts like a docket is no marker', () {
      _writeEntry(alpha, date: '2026-02-01', slug: 'docket-triggers');
      _writeEntry(alpha, date: '2026-02-02', slug: 'docket-2026-02-02-late');

      final result = read();
      expect(result.lastDocket, isNull);
      expect(valueOf(result, 4), 2);
    });

    test('nine new entries do not fire growth and ten do', () {
      _writeEntry(alpha, date: '2026-02-01', slug: 'docket-2026-02-01');
      writeNew(9);
      final quiet = read();
      expect(valueOf(quiet, 4), 9);
      expect(quiet.signals[3].fired, isFalse);
      expect(quiet.fires, isFalse);

      writeNew(10);
      final due = read();
      expect(valueOf(due, 4), 10);
      expect(due.signals[3].fired, isTrue);
      expect(due.fires, isTrue);
      expect(due.contradictions, isEmpty);
    });
  });

  group('force requests', () {
    for (final (kind, verb) in [
      (DecisionEdgeKind.updates, 'update'),
      (DecisionEdgeKind.obsoletes, 'obsolete'),
    ]) {
      test('a pending ${kind.name} edge fires signal 2 alone, with its '
          'command', () {
        final edge = ['old-rule'];
        _writeEntry(alpha, date: '2026-01-01', slug: 'old-rule');
        _writeEntry(
          alpha,
          date: '2026-01-02',
          slug: 'new-rule',
          updates: kind == DecisionEdgeKind.updates ? edge : const [],
          obsoletes: kind == DecisionEdgeKind.obsoletes ? edge : const [],
        );

        final result = read();
        expect(valueOf(result, 1), 0);
        expect(result.contradictions, isEmpty);
        expect(valueOf(result, 2), 1);
        expect(result.signals[1].fired, isTrue);
        expect(result.fires, isTrue);
        expect(rowsOf(result.forceRequests), [
          (
            target: 'old-rule',
            author: 'new-rule',
            kind: kind,
            command: 'decisions $verb old-rule --by new-rule ${location()}',
          ),
        ]);
      });
    }

    test('an obsoleted-by cache without the status is still pending', () {
      _writeEntry(
        alpha,
        date: '2026-01-01',
        slug: 'old-rule',
        obsoletedBy: 'new-rule',
      );
      _writeEntry(
        alpha,
        date: '2026-01-02',
        slug: 'new-rule',
        obsoletes: ['old-rule'],
      );

      final result = read();
      expect(valueOf(result, 1), 0);
      expect(rowsOf(result.forceRequests).single.author, 'new-rule');
    });

    test('rows go by target file, and a pending replacement leaves the update '
        'rows of its target out', () {
      _writeEntry(alpha, date: '2026-01-01', slug: 'z-first');
      _writeEntry(alpha, date: '2026-01-02', slug: 'a-second');
      _writeEntry(
        alpha,
        date: '2026-01-03',
        slug: 'late',
        updates: ['a-second', 'z-first'],
      );
      _writeEntry(
        alpha,
        date: '2026-01-04',
        slug: 'early',
        updates: ['z-first'],
      );
      _writeEntry(
        alpha,
        date: '2026-01-05',
        slug: 'successor',
        obsoletes: ['z-first'],
      );

      final result = read();
      expect(valueOf(result, 2), 4);
      expect(
        [
          for (final row in rowsOf(result.forceRequests))
            (row.target, row.kind.name, row.author),
        ],
        [
          ('z-first', 'obsoletes', 'successor'),
          ('a-second', 'updates', 'late'),
        ],
      );
    });

    test('update rows go by author, and stay when the replacement is not '
        'binding', () {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      for (final slug in ['late', 'early']) {
        _writeEntry(alpha, date: '2026-01-02', slug: slug, updates: ['rule']);
      }
      _writeEntry(
        alpha,
        date: '2026-01-03',
        slug: 'dead',
        status: 'deprecated',
        obsoletes: ['rule'],
      );

      final result = read();
      expect(valueOf(result, 2), 3);
      expect(
        [
          for (final row in rowsOf(result.forceRequests))
            (row.kind.name, row.author),
        ],
        [('obsoletes', 'dead'), ('updates', 'early'), ('updates', 'late')],
      );
    });

    test('a binding replacement in a sibling register leaves the update rows '
        'out', () {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      _writeEntry(
        alpha,
        date: '2026-01-02',
        slug: 'amendment',
        updates: ['rule'],
      );
      _writeEntry(
        bravo,
        date: '2026-01-03',
        slug: 'far',
        obsoletes: ['alpha#rule'],
      );

      final result = read(roster: [bravo]);
      expect(valueOf(result, 2), 2);
      expect(rowsOf(result.forceRequests).single.author, 'bravo#far');
      expect(result.contradictions, isEmpty);
    });

    test('a replacement whose register name holds a # is not binding, and the '
        'docket still reads', () {
      final sharp = p.join(sandbox.path, 'c#', 'docs', 'decisions');
      Directory(sharp).createSync(recursive: true);
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      _writeEntry(
        alpha,
        date: '2026-01-02',
        slug: 'amendment',
        updates: ['rule'],
      );
      _writeEntry(
        sharp,
        date: '2026-01-03',
        slug: 'far',
        obsoletes: ['alpha#rule'],
      );

      final result = read(roster: [sharp]);
      expect(
        [for (final row in rowsOf(result.forceRequests)) row.author],
        ['c##far', 'amendment'],
      );
    });

    test('a replacement whose status is proposed is not binding, and the '
        'docket still reads', () {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      _writeEntry(
        alpha,
        date: '2026-01-02',
        slug: 'amendment',
        updates: ['rule'],
      );
      _writeEntry(
        alpha,
        date: '2026-01-03',
        slug: 'next',
        status: 'proposed',
        obsoletes: ['rule'],
      );

      final result = read();
      expect(result.fires, isTrue);
      expect([
        for (final finding in result.contradictions) finding.ruleId,
      ], contains('status.proposed'));
      expect(
        [for (final row in rowsOf(result.forceRequests)) row.author],
        ['next', 'amendment'],
      );
    });

    test('a proposed replacement in a sibling register is not binding, and '
        'the docket still reads', () {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      _writeEntry(
        alpha,
        date: '2026-01-02',
        slug: 'amendment',
        updates: ['rule'],
      );
      _writeEntry(
        bravo,
        date: '2026-01-03',
        slug: 'far',
        status: 'proposed',
        obsoletes: ['alpha#rule'],
      );

      final result = read(roster: [bravo]);
      expect(
        [for (final row in rowsOf(result.forceRequests)) row.author],
        ['bravo#far', 'amendment'],
      );
    });

    test('a replacement whose reference reads as an unknown entry of another '
        'register is not binding, and the docket still reads', () {
      final plain = p.join(sandbox.path, 'c', 'docs', 'decisions');
      final sharp = p.join(sandbox.path, 'c#', 'docs', 'decisions');
      for (final register in [plain, sharp]) {
        Directory(register).createSync(recursive: true);
      }
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      _writeEntry(
        alpha,
        date: '2026-01-02',
        slug: 'amendment',
        updates: ['rule'],
      );
      _writeEntry(
        sharp,
        date: '2026-01-03',
        slug: 'far',
        obsoletes: ['alpha#rule'],
      );

      final result = read(roster: [plain, sharp]);
      expect(
        [for (final row in rowsOf(result.forceRequests)) row.author],
        ['c##far', 'amendment'],
      );
    });

    test('an edge authored in a sibling register is a request here', () {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      _writeEntry(
        bravo,
        date: '2026-01-02',
        slug: 'far',
        updates: ['alpha#rule'],
      );

      expect(read().fires, isFalse);
      expect(
        rowsOf(read(roster: [bravo]).forceRequests).single.command,
        'decisions update rule --by bravo#far ${location()}',
      );
    });
  });

  group('contradictions', () {
    test('another lint finding fires signal 1, with its rule, file and '
        'message', () {
      writeUnmatched();

      final result = read();
      expect(valueOf(result, 1), 1);
      expect(result.signals[0].fired, isTrue);
      expect(valueOf(result, 2), 0);
      expect(result.fires, isTrue);
      final row = result.contradictions.single;
      expect(row.ruleId, 'surface.unmatched');
      expect(row.file, 'docs/decisions/2026-01-03-unmatched.md');
      expect(row.message, 'surface "gone/**" matched no filesystem entry');
    });

    test('a stale cache that no edge explains is a contradiction and no force '
        'request', () {
      _writeEntry(
        alpha,
        date: '2026-01-01',
        slug: 'rule',
        updatedBy: ['other'],
      );
      _writeEntry(alpha, date: '2026-01-02', slug: 'other');

      final result = read();
      expect(valueOf(result, 1), 1);
      expect(result.contradictions.single.ruleId, 'force.updated-by');
      expect(valueOf(result, 2), 0);
      expect(rowsOf(result.forceRequests), isEmpty);
    });

    test('a request on one field does not hide a stale cache in another', () {
      _writeEntry(
        alpha,
        date: '2026-01-01',
        slug: 'rule',
        obsoletedBy: 'other',
      );
      _writeEntry(alpha, date: '2026-01-02', slug: 'other', updates: ['rule']);

      final result = read();
      expect(valueOf(result, 2), 1);
      expect(result.contradictions.map((row) => row.ruleId), [
        'force.obsoleted-by',
      ]);
    });
  });

  group('unmatched roster-wide surfaces', () {
    void writeRosterWide() => _writeEntry(
      alpha,
      date: '2026-01-04',
      slug: 'roster-wide',
      surfaces: ['roster:AGENTS.md', 'roster:CLAUDE.md'],
    );

    test('are no contradiction and fire no docket', () {
      writeRosterWide();
      final lint = const DecisionLintService().lint(
        registerPath: alpha,
        repoRoot: root(),
      );
      expect(lint.diagnostics, hasLength(2));
      expect(DecisionLintGate(lint).result.isClean, isTrue);

      final result = read();
      expect(result.contradictions, isEmpty);
      expect(valueOf(result, 1), 0);
      expect(result.signals[0].fired, isFalse);
      expect(result.fires, isFalse);
      expect(result.candidates, isNull);
    });

    test('are counted in the text and in the JSON', () {
      writeRosterWide();

      final result = read();
      expect(result.exemptedSurfaces, 2);
      expect(result.toJson()['exemptedSurfaces'], 2);
      expect(
        result.toText(),
        contains(
          '\ncontradictions: 0\n'
          'roster-wide surfaces exempted (no row): 2\n'
          'pending force requests: 0\n',
        ),
      );
    });

    test('do not hide an unmatched surface without the marker', () {
      writeRosterWide();
      writeUnmatched();

      final result = read();
      expect(valueOf(result, 1), 1);
      expect(result.fires, isTrue);
      expect(
        result.contradictions.single.message,
        'surface "gone/**" matched no filesystem entry',
      );
      expect(result.exemptedSurfaces, 2);
    });

    test('take no line in the text and are zero in the JSON when there are '
        'none', () {
      writeUnmatched();

      final result = read();
      expect(result.toJson()['exemptedSurfaces'], 0);
      expect(result.toText(), isNot(contains('exempted')));
    });
  });

  test('a retired entry that still has its text fires nothing and is listed '
      'with its command', () {
    _writeEntry(
      alpha,
      date: '2026-01-01',
      slug: 'old-rule',
      status: 'superseded by new-rule',
      obsoletedBy: 'new-rule',
      body: '# Old rule\n\nDo the thing.\n',
    );
    _writeEntry(
      alpha,
      date: '2026-01-02',
      slug: 'new-rule',
      obsoletes: ['old-rule'],
    );
    _writeEntry(
      alpha,
      date: '2026-01-03',
      slug: 'vacated',
      status: 'deprecated',
      body: '# Vacated\n\nDo the thing.\n',
    );

    final result = read();
    expect(valueOf(result, 1), 0);
    expect(valueOf(result, 2), 0);
    expect(result.fires, isFalse);
    expect(result.contradictions, isEmpty);
    expect(result.retiredBodies, [
      (
        file: 'docs/decisions/2026-01-01-old-rule.md',
        command: 'decisions prune old-rule',
      ),
      (
        file: 'docs/decisions/2026-01-03-vacated.md',
        command: 'decisions prune vacated --successor <slug>',
      ),
    ]);
    expect(
      result.toText(),
      endsWith(
        '\nretired entries that still have their text (no row): 2\n'
        '- docs/decisions/2026-01-01-old-rule.md: decisions prune old-rule\n'
        '- docs/decisions/2026-01-03-vacated.md: '
        'decisions prune vacated --successor <slug>',
      ),
    );
    expect(result.toText(), isNot(contains('Do the thing.')));
  });

  group('consolidation candidates', () {
    const five = ['a1', 'a2', 'a3', 'a4', 'a5'];

    test('four amendments in force are no candidate in a docket that '
        'fires', () {
      writeAmended(five.sublist(0, 4));
      writeUnmatched();

      final result = read();
      expect(result.fires, isTrue);
      expect(rowsOf(result.candidates), isEmpty);
    });

    test('five amendments in force are a candidate in a docket that '
        'fires', () {
      writeAmended(five);
      writeUnmatched();

      final row = rowsOf(read().candidates).single;
      expect(row.entry, 'rule');
      expect(row.count, 5);
      expect(row.amendments, [for (final slug in five) 'alpha#$slug']);
      expect(row.unresolved, isEmpty);
    });

    test('an amendment out of force is not counted', () {
      writeAmended(five);
      _writeEntry(
        alpha,
        date: '2026-01-02',
        slug: 'a5',
        status: 'rejected',
        updates: ['rule'],
      );
      writeUnmatched();

      expect(rowsOf(read().candidates), isEmpty);
    });

    test('five amendments where no signal fires are no row and no docket', () {
      writeAmended(five);

      final result = read();
      expect(result.fires, isFalse);
      expect(result.candidates, isNull);
      expect(
        result.toText(),
        endsWith(
          '\nconsolidation candidates: none listed, because no docket is due',
        ),
      );
    });

    test('an amendment in a sibling register counts toward the five', () {
      writeAmended([...five.sublist(0, 4), 'bravo#far']);
      writeUnmatched();

      final row = rowsOf(read(roster: [bravo]).candidates).single;
      expect(row.count, 5);
      expect(row.amendments.last, 'bravo#far');
    });

    test('an amendment that cannot be resolved is named and not counted', () {
      writeAmended(five, absent: ['charlie#late']);
      writeUnmatched();

      final result = read();
      final row = rowsOf(result.candidates).single;
      expect(row.count, 5);
      expect(row.amendments, isNot(contains('charlie#late')));
      expect(row.unresolved, ['charlie#late']);
      expect(
        result.toText(),
        contains(
          '\n- rule: 5 amendments in force: alpha#a1, alpha#a2, alpha#a3, '
          'alpha#a4, alpha#a5; unresolved: charlie#late',
        ),
      );
    });

    test('an amendment that cannot be resolved does not make the fifth', () {
      writeAmended(five.sublist(0, 4), absent: ['charlie#late']);
      writeUnmatched();

      expect(rowsOf(read().candidates), isEmpty);
    });
  });

  group('decisions docket', () {
    late StringBuffer output;
    late StringBuffer error;

    setUp(() {
      output = StringBuffer();
      error = StringBuffer();
    });

    Future<int> run(List<String> args) {
      output.clear();
      error.clear();
      return DecisionsCommandRunner(output: output, error: error).run(args);
    }

    Future<int> docket([List<String> args = const []]) =>
        run(['docket', '--register', alpha, '--repo-root', root(), ...args]);

    Future<Map<String, Object?>> docketJson([
      List<String> args = const [],
    ]) async {
      expect(await docket([...args, '--json']), 0);
      return jsonDecode(output.toString()) as Map<String, Object?>;
    }

    /// A pending `updates` edge that owes a force command.
    void writePending() {
      _writeEntry(alpha, date: '2026-01-01', slug: 'old-rule');
      _writeEntry(
        alpha,
        date: '2026-01-02',
        slug: 'new-rule',
        updates: ['old-rule'],
      );
    }

    test('both hosts carry the verb', () {
      expect(
        DecisionsCommand(output: StringBuffer()).subcommands['docket']?.name,
        'docket',
      );
      expect(
        DecisionsCommandRunner(output: StringBuffer()).commands['docket']?.name,
        'docket',
      );
    });

    test('--help states the contract', () async {
      expect(await run(['docket', '--help']), 0);
      final help = output.toString().replaceAll(RegExp(r'\s+'), ' ');
      expect(
        help,
        startsWith(
          'Compute whether a docket is due, and its rows; writes nothing. ',
        ),
      );
      expect(help, contains('whether or not a docket is due'));
      expect(help, contains('what lint then did not check is unavailable'));
      expect(help, contains('Exits 1 with "error: <reason>" on stderr'));
      expect(help, contains('A malformed invocation is a usage error (64)'));
      expect(error.toString(), isEmpty);
    });

    test('a quiet register exits 0 and reads as text', () async {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');

      expect(await docket(), 0);
      expect(error.toString(), isEmpty);
      expect(
        output.toString(),
        'docket docs/decisions: not due\n'
        'last docket: none\n'
        'signals:\n'
        '- 1 contradiction: 0 (fires at 1)\n'
        '- 1 contradiction, decision-alignment lens: '
        'unavailable ($_noLedger)\n'
        '- 2 pending force request: 0 (fires at 1)\n'
        '- 3 citation pressure: unavailable ($_noLedger)\n'
        '- 4 growth: 1 (fires at 10)\n'
        'contradictions: 0\n'
        'pending force requests: 0\n'
        'consolidation candidates: none listed, because no docket is due\n',
      );
    });

    test('a due docket exits 0 and lists its rows as text', () async {
      writePending();
      writeUnmatched();
      _writeEntry(alpha, date: '2026-01-02', slug: 'docket-2026-01-02');

      expect(await docket(), 0);
      expect(error.toString(), isEmpty);
      expect(
        output.toString(),
        'docket docs/decisions: due\n'
        'last docket: 2026-01-02\n'
        'signals:\n'
        '- 1 contradiction: 1 (fires at 1), fired\n'
        '- 1 contradiction, decision-alignment lens: '
        'unavailable ($_noLedger)\n'
        '- 2 pending force request: 1 (fires at 1), fired\n'
        '- 3 citation pressure: unavailable ($_noLedger)\n'
        '- 4 growth: 1 (fires at 10)\n'
        'contradictions: 1\n'
        '- docs/decisions/2026-01-03-unmatched.md: [surface.unmatched] '
        'surface "gone/**" matched no filesystem entry\n'
        'pending force requests: 1\n'
        '- decisions update old-rule --by new-rule ${location()}\n'
        'consolidation candidates: 0\n',
      );
    });

    test('what no ledger measures is unavailable in the JSON', () async {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');

      final signals = (await docketJson())['signals']! as List<Object?>;
      const unavailable = {'status': 'unavailable', 'reason': _noLedger};
      expect((signals[0]! as Map<String, Object?>)['lens'], unavailable);
      expect(signals[2], {
        'signal': 3,
        'name': 'citation pressure',
        'threshold': 5,
        ...unavailable,
      });
    });

    group('answers in part', () {
      final broken = <String, (String, void Function(String register))>{
        'a malformed entry': (
          DecisionLintRules.entrySchema,
          (register) =>
              File(p.join(register, '2026-01-04-broken.md'))
                  .writeAsStringSync('no yaml'),
        ),
        'a dangling local edge': (
          DecisionLintRules.edgeDanglingLocal,
          (register) => _writeEntry(
            register,
            date: '2026-01-04',
            slug: 'broken',
            updates: ['nowhere'],
          ),
        ),
        'a malformed reference': (
          DecisionLintRules.edgeInvalidReference,
          (register) => _writeEntry(
            register,
            date: '2026-01-04',
            slug: 'broken',
            updates: ['Not_A_Slug'],
          ),
        ),
      };
      for (final MapEntry(key: name, value: (rule, write)) in broken.entries) {
        test('a register with $name', () async {
          writePending();
          write(alpha);
          const file = 'docs/decisions/2026-01-04-broken.md';
          final reason = 'lint did not check force, because of $rule on $file';

          expect(await docket(), 0);
          expect(error.toString(), isEmpty);
          final text = output.toString();
          expect(text, startsWith('docket docs/decisions: due\n'));
          expect(
            text,
            contains('\n- 1 contradiction: 1 (fires at 1), fired\n'),
          );
          expect(text, contains('\ncontradictions: 1\n- $file: [$rule] '));
          for (final title in [
            '- 2 pending force request',
            'pending force requests',
            'consolidation candidates',
          ]) {
            expect(text, contains('\n$title: unavailable ($reason)\n'));
          }
          expect(text, isNot(contains('decisions update')));

          final json = await docketJson();
          final unavailable = {'status': 'unavailable', 'reason': reason};
          expect(json['fires'], isTrue);
          expect((json['signals']! as List<Object?>)[1], {
            'signal': 2,
            'name': 'pending force request',
            'threshold': 1,
            ...unavailable,
          });
          expect(json['forceRequests'], unavailable);
          expect(json['candidates'], unavailable);
          expect(
            (json['contradictions']! as List<Object?>).single,
            allOf(containsPair('ruleId', rule), containsPair('file', file)),
          );
        });
      }

      test('every finding that stopped lint is in the reason', () async {
        broken['a malformed entry']!.$2(alpha);
        _writeEntry(
          alpha,
          date: '2026-01-05',
          slug: 'dangling',
          updates: ['nowhere'],
        );

        expect(await docket(), 0);
        expect(
          output.toString(),
          contains(
            'because of entry.schema on docs/decisions/2026-01-04-broken.md; '
            'edge.dangling-local on docs/decisions/2026-01-05-dangling.md)',
          ),
        );
      });
    });

    test('a malformed entry dated after the marker is counted', () async {
      _writeEntry(alpha, date: '2026-01-02', slug: 'docket-2026-01-02');
      File(p.join(alpha, '2026-01-03-broken.md')).writeAsStringSync('no yaml');
      File(p.join(alpha, 'no-date.md')).writeAsStringSync('no yaml');

      expect(await docket(), 0);
      expect(output.toString(), contains('\n- 4 growth: 1 (fires at 10)\n'));
    });

    test('a docket entry that does not parse is still the marker', () async {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      File(p.join(alpha, '2026-01-02-docket-2026-01-02.md'))
          .writeAsStringSync('no yaml');

      expect(await docket(), 0);
      expect(output.toString(), contains('\nlast docket: 2026-01-02\n'));
      expect(output.toString(), contains('\n- 4 growth: 0 (fires at 10)\n'));
    });

    group('refuses', () {
      final refused = <String, (String, void Function(String register))>{
        'a missing register directory': (
          'no such register directory',
          (register) => Directory(register).deleteSync(recursive: true),
        ),
        'a duplicate slug': (
          'twin',
          (register) {
            _writeEntry(register, date: '2026-01-01', slug: 'twin');
            _writeEntry(register, date: '2026-01-02', slug: 'twin');
          },
        ),
        'a slug over the limit in two files': (
          'duplicate slug "${'a' * 81}"',
          (register) {
            _writeEntry(register, date: '2026-01-01', slug: 'a' * 81);
            _writeEntry(register, date: '2026-01-02', slug: 'a' * 81);
          },
        ),
        'a duplicate reference': (
          'A1',
          (register) {
            _writeEntry(
              register,
              date: '2026-01-01',
              slug: 'one',
              legacyId: 'A1',
            );
            _writeEntry(
              register,
              date: '2026-01-02',
              slug: 'two',
              legacyId: 'A1',
            );
          },
        ),
        'an unsupported spec': (
          'unsupported decision spec 2',
          (register) => _writeEntry(
            register,
            date: '2026-01-01',
            slug: 'future',
            spec: 2,
          ),
        ),
      };
      for (final MapEntry(key: name, value: (reason, write))
          in refused.entries) {
        for (final args in [
          <String>[],
          ['--json'],
        ]) {
          test([name, ...args].join(' '), () async {
            write(alpha);

            expect(await docket(args), 1);
            expect(output.toString(), isEmpty);
            expect(error.toString(), startsWith('error: '));
            expect(error.toString(), contains(reason));
          });
        }
      }
    });

    test('a roster sibling that cannot be read does not refuse the '
        'run', () async {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');
      _writeEntry(bravo, date: '2026-01-01', slug: 'twin');
      _writeEntry(bravo, date: '2026-01-02', slug: 'twin');

      expect(
        await docket([
          '--roster',
          bravo,
          '--roster',
          p.join(sandbox.path, 'charlie', 'docs', 'decisions'),
        ]),
        0,
      );
      expect(error.toString(), isEmpty);
      expect(output.toString(), startsWith('docket docs/decisions: not due\n'));
    });

    test('a force command carries an explicit roster and limit, and settles '
        'its request', () async {
      writePending();
      final roster = p.join(sandbox.path, 'my bravo', 'docs', 'decisions');

      final json = await docketJson([
        '--roster',
        roster,
        '--max-slug-length',
        ' 90',
      ]);
      final rows = (json['forceRequests']! as Map<String, Object?>)['rows']!;
      expect(
        ((rows as List<Object?>).single! as Map<String, Object?>)['command'],
        'decisions update old-rule --by new-rule ${location()} '
        "--roster '$roster' --max-slug-length 90",
      );

      expect(
        await run([
          'update',
          'old-rule',
          '--by',
          'new-rule',
          ...location().split(' '),
        ]),
        0,
      );
      expect(await docket(), 0);
      expect(output.toString(), startsWith('docket docs/decisions: not due\n'));
    });

    group('with an amendment and a replacement pending on one entry', () {
      Future<int> force(List<String> args) {
        output.clear();
        error.clear();
        return DecisionsCommandRunner(
          output: output,
          error: error,
          committedText: const WorkingTreeText(),
        ).run(args);
      }

      /// Writes `old-rule`, its amendment, and a replacement that also
      /// obsoletes the entries [alsoObsoletes].
      void writePendingPair({List<String> alsoObsoletes = const []}) {
        _writeEntry(alpha, date: '2026-01-01', slug: 'old-rule');
        _writeEntry(
          alpha,
          date: '2026-01-02',
          slug: 'amendment',
          updates: ['old-rule'],
        );
        _writeEntry(
          alpha,
          date: '2026-01-03',
          slug: 'replacement',
          obsoletes: ['old-rule', ...alsoObsoletes],
        );
      }

      /// Runs each printed command in the order printed, expects them to be
      /// [expected], and expects lint clean and no command left.
      Future<void> runPrinted(List<String> expected) async {
        final json = await docketJson();
        final rows = (json['forceRequests']! as Map<String, Object?>)['rows']!;
        final commands = [
          for (final row in rows as List<Object?>)
            (row! as Map<String, Object?>)['command']! as String,
        ];
        expect(commands, [
          for (final command in expected) 'decisions $command ${location()}',
        ]);
        for (final command in commands) {
          expect(
            await force(command.split(' ').skip(1).toList()),
            0,
            reason: '$error',
          );
        }
        final lint = const DecisionLintService().lint(
          registerPath: alpha,
          repoRoot: root(),
        );
        expect(lint.isClean, isTrue, reason: '${lint.toJson()}');
        expect(rowsOf(read().forceRequests), isEmpty);
      }

      test('prints the obsolete command alone, and it settles both', () async {
        writePendingPair();

        await runPrinted(['obsolete old-rule --by replacement']);
      });

      test('prints one obsolete for each when the replacement obsoletes the '
          'amendment too, and a later update has nothing to write', () async {
        writePendingPair(alsoObsoletes: ['amendment']);

        await runPrinted([
          'obsolete old-rule --by replacement',
          'obsolete amendment --by replacement',
        ]);

        final target = File(p.join(alpha, '2026-01-01-old-rule.md'));
        final before = target.readAsBytesSync();
        expect(
          await force([
            'update',
            'old-rule',
            '--by',
            'amendment',
            ...location().split(' '),
          ]),
          0,
          reason: '$error',
        );
        expect(
          output.toString(),
          'update old-rule: updated-by already names amendment\n',
        );
        expect(target.readAsBytesSync(), orderedEquals(before));
      });
    });

    test('--max-slug-length reads a register with a longer slug', () async {
      _writeEntry(alpha, date: '2026-01-01', slug: 'a' * 81);

      expect(await docket(), 0);
      expect(output.toString(), contains('[entry.schema] invalid `slug`'));
      expect(output.toString(), contains('candidates: unavailable ('));
      expect(
        output.toString(),
        contains('\n- 1 contradiction: 1 (fires at 1), fired\n'),
      );
      for (final title in [
        '- 2 pending force request',
        'pending force requests',
      ]) {
        expect(output.toString(), contains('\n$title: unavailable ('));
      }
      expect(output.toString(), isNot(contains('slug.over-limit')));
      output.clear();

      expect(await docket(['--max-slug-length', '81']), 0);
      expect(output.toString(), startsWith('docket docs/decisions: not due\n'));
      expect(output.toString(), contains('\npending force requests: 0\n'));
    });

    test('a malformed invocation is a usage error', () async {
      for (final args in [
        ['--ledger'],
        ['docs/decisions'],
        ['--max-slug-length', '0'],
      ]) {
        expect(await docket(args), 64, reason: '$args');
        expect(output.toString(), isEmpty, reason: '$args');
        expect(error.toString(), isNotEmpty, reason: '$args');
      }
    });

    test('a run changes no file of the register', () async {
      writePending();
      writeUnmatched();
      Map<String, String> snapshot() => {
        for (final file in Directory(
          sandbox.path,
        ).listSync(recursive: true).whereType<File>())
          file.path: file.readAsStringSync(),
      };

      final before = snapshot();
      expect(await docket(), 0);
      expect(await docket(['--json']), 0);
      expect(snapshot(), before);
    });
  });

  group('the JSON matches its schema', () {
    void expectValid(DecisionDocketResult result) {
      final schema = JsonSchema.create(
        jsonDecode(
          File('../../../schema/docket-result.schema.json').readAsStringSync(),
        ) as Map<String, Object?>,
      );
      final Object? decoded = jsonDecode(jsonEncode(result.toJson()));
      final validation = schema.validate(decoded);
      expect(validation.isValid, isTrue, reason: '${validation.errors}');
    }

    test('for a fully read register with rows', () {
      writeAmended(['a1', 'a2', 'a3', 'a4', 'a5']);
      _writeEntry(alpha, date: '2026-01-03', slug: 'pending', updates: ['a1']);
      _writeEntry(alpha, date: '2026-02-01', slug: 'docket-2026-02-01');

      final result = read();
      expectValid(result);
      expect(result.toJson(), {
        'schemaVersion': 2,
        'register': 'docs/decisions',
        'lastDocket': {'slug': 'docket-2026-02-01', 'date': '2026-02-01'},
        'fires': true,
        'signals': [
          {
            'signal': 1,
            'name': 'contradiction',
            'threshold': 1,
            'status': 'measured',
            'value': 0,
            'fired': false,
            'lens': {'status': 'unavailable', 'reason': _noLedger},
          },
          {
            'signal': 2,
            'name': 'pending force request',
            'threshold': 1,
            'status': 'measured',
            'value': 1,
            'fired': true,
          },
          {
            'signal': 3,
            'name': 'citation pressure',
            'threshold': 5,
            'status': 'unavailable',
            'reason': _noLedger,
          },
          {
            'signal': 4,
            'name': 'growth',
            'threshold': 10,
            'status': 'measured',
            'value': 0,
            'fired': false,
          },
        ],
        'contradictions': <Object?>[],
        'exemptedSurfaces': 0,
        'forceRequests': {
          'status': 'listed',
          'rows': [
            {
              'target': 'a1',
              'author': 'pending',
              'kind': 'updates',
              'command': 'decisions update a1 --by pending ${location()}',
            },
          ],
        },
        'candidates': {
          'status': 'listed',
          'rows': [
            {
              'entry': 'rule',
              'count': 5,
              'amendments': [
                'alpha#a1',
                'alpha#a2',
                'alpha#a3',
                'alpha#a4',
                'alpha#a5',
              ],
              'unresolved': <String>[],
            },
          ],
        },
        'retiredBodies': <Object?>[],
      });
    });

    test('for a quiet register', () {
      _writeEntry(alpha, date: '2026-01-01', slug: 'rule');

      final result = read();
      expectValid(result);
      expect(result.fires, isFalse);
      expect(result.toJson()['candidates'], {'status': 'not-due'});
    });

    test('for a register with an unmatched roster-wide surface', () {
      _writeEntry(
        alpha,
        date: '2026-01-01',
        slug: 'rule',
        surfaces: ['roster:AGENTS.md'],
      );

      final result = read();
      expectValid(result);
      expect(result.toJson()['exemptedSurfaces'], 1);
      final schema = jsonDecode(
        File('../../../schema/docket-result.schema.json').readAsStringSync(),
      ) as Map<String, Object?>;
      expect(schema['required'], contains('exemptedSurfaces'));
    });

    test('for a register answered in part', () {
      File(p.join(alpha, '2026-01-01-broken.md')).writeAsStringSync('no yaml');

      final result = read();
      expectValid(result);
      expect(result.toJson()['forceRequests'], {
        'status': 'unavailable',
        'reason':
            'lint did not check force, because of entry.schema on '
            'docs/decisions/2026-01-01-broken.md',
      });
    });
  });
}

File _writeEntry(
  String register, {
  required String date,
  required String slug,
  String status = 'accepted',
  int spec = 1,
  List<String> surfaces = const ['README.md'],
  List<String> obsoletes = const [],
  List<String> updates = const [],
  String? obsoletedBy,
  List<String> updatedBy = const [],
  String? legacyId,
  String? body,
}) => File(p.join(register, '$date-$slug.md'))
  ..createSync(recursive: true)
  ..writeAsStringSync(
    '''
---
status: $status
date: $date
decision-makers: ["fixture"]
register:
  spec: $spec
  slug: "$slug"
  surfaces: ${jsonEncode(surfaces)}
  obsoletes: ${jsonEncode(obsoletes)}
  updates: ${jsonEncode(updates)}
  obsoleted-by: ${jsonEncode(obsoletedBy)}
  updated-by: ${jsonEncode(updatedBy)}
  bead: null
  legacy-id: ${jsonEncode(legacyId)}
---

${body ?? fixtureBody(status: status, path: 'docs/decisions/$date-$slug.md', authored: '# $slug\n\nWhy.\n')}''',
  );
