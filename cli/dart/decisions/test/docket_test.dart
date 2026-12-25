import 'dart:convert';
import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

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

    test('rows go by target file, then obsoletes before updates, then '
        'author', () {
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
          ('z-first', 'updates', 'early'),
          ('z-first', 'updates', 'late'),
          ('a-second', 'updates', 'late'),
        ],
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
        'schemaVersion': 1,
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
