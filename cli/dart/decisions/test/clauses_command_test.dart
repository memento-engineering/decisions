import 'dart:convert';
import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/committed_text.dart';
import 'support/fixture_body.dart';

void main() {
  late Directory sandbox;
  late String alpha;
  late String bravo;
  late StringBuffer output;
  late StringBuffer error;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('decisions-clauses-test-');
    alpha = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
    bravo = p.join(sandbox.path, 'bravo', 'docs', 'decisions');
    for (final repository in ['alpha', 'bravo']) {
      File(p.join(sandbox.path, repository, 'README.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('# fixture\n');
    }
    output = StringBuffer();
    error = StringBuffer();
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  Future<int> run(List<String> args) => DecisionsCommandRunner(
    output: output,
    error: error,
    committedText: const WorkingTreeText(),
  ).run(args);

  Future<int> clauses(List<String> args) =>
      run(['clauses', ...args, '--register', alpha, '--roster', bravo]);

  /// A target with two `D` clauses, a local amendment, one in bravo, and one
  /// retired since.
  void writeRegisters() {
    _writeEntry(
      alpha,
      day: 1,
      slug: 'old-rule',
      updatedBy: ['amendment', 'bravo#far', 'retired'],
      outcome: '**D1 — one.** Text.\n\n**D2 — two.** Text.',
    );
    _writeEntry(
      alpha,
      day: 2,
      slug: 'amendment',
      updates: ['old-rule'],
      outcome: '1. three\n2. four',
    );
    _writeEntry(
      alpha,
      day: 3,
      slug: 'retired',
      status: 'superseded by amendment',
      updates: ['old-rule'],
      outcome: 'Unused.',
    );
    _writeEntry(
      bravo,
      day: 4,
      slug: 'far',
      updates: ['alpha#old-rule'],
      outcome: 'Prose.',
    );
  }

  const expected = [
    ('alpha#old-rule', 'D1'),
    ('alpha#old-rule', 'D2'),
    ('alpha#amendment', '1'),
    ('alpha#amendment', '2'),
    ('bravo#far', 'outcome'),
  ];

  test('prints a row for each clause, the target first', () async {
    writeRegisters();

    expect(await clauses(['old-rule']), 0);

    expect(error.toString(), isEmpty);
    expect(
      output.toString(),
      '| source | clause | outcome | where or why |\n'
      '| --- | --- | --- | --- |\n'
      '| alpha#old-rule | D1 |  |  |\n'
      '| alpha#old-rule | D2 |  |  |\n'
      '| alpha#amendment | 1 |  |  |\n'
      '| alpha#amendment | 2 |  |  |\n'
      '| bravo#far | outcome |  |  |\n',
    );
  });

  test('lists an amendment that updated-by does not name yet', () async {
    writeRegisters();
    _writeEntry(
      alpha,
      day: 1,
      slug: 'old-rule',
      updatedBy: [],
      outcome: '**D1 — one.** Text.\n\n**D2 — two.** Text.',
    );

    expect(await clauses(['old-rule']), 0, reason: '$error');

    expect(
      output.toString().trimRight().split('\n').skip(2),
      unorderedEquals([
        for (final (source, clause) in expected) '| $source | $clause |  |  |',
      ]),
    );
  });

  test('--json gives the same rows and validates against its schema', () async {
    writeRegisters();

    expect(await clauses(['old-rule', '--json']), 0);

    final Object? decoded = jsonDecode(output.toString());
    final schema = JsonSchema.create(
      jsonDecode(
        File('../../../schema/decision-clauses.schema.json').readAsStringSync(),
      ) as Map<String, Object?>,
    );
    final validation = schema.validate(decoded);
    expect(validation.isValid, isTrue, reason: '${validation.errors}');
    expect(decoded, {
      'schemaVersion': 1,
      'target': 'alpha#old-rule',
      'rows': [
        for (final (source, clause) in expected)
          {'source': source, 'clause': clause, 'outcome': '', 'whereOrWhy': ''},
      ],
    });
  });

  test('the printed table, unfilled, is refused by obsolete', () async {
    writeRegisters();
    expect(await clauses(['old-rule']), 0);
    final target = _writeEntry(
      alpha,
      day: 5,
      slug: 'restated',
      obsoletes: ['old-rule'],
      outcome: 'All of it.\n\n## Clause map\n\n$output',
    );
    output.clear();

    expect(
      await run([
        'obsolete',
        'old-rule',
        '--by',
        'restated',
        '--register',
        alpha,
        '--repo-root',
        p.join(sandbox.path, 'alpha'),
        '--roster',
        bravo,
      ]),
      1,
    );

    expect(target.existsSync(), isTrue);
    expect(output.toString(), isEmpty);
    for (final (source, clause) in expected) {
      expect(
        error.toString(),
        contains(
          'outcome "" is not "carried", "dropped" or "stays": '
          '| $source | $clause |  |  |',
        ),
      );
    }
    expect(error.toString(), isNot(contains('missing clause')));
  });

  test('a pipe in a source is escaped', () {
    final list = DecisionClauseList(
      target: 'a|b#x',
      rows: const [(source: 'a|b#x', clause: 'outcome')],
    );
    expect(list.toMarkdown(), endsWith('\n| a\\|b#x | outcome |  |  |'));
  });

  for (final json in [false, true]) {
    for (final MapEntry(key: name, value: amendment) in {
      'whose register the roster lacks': 'charlie#late',
      'its register lacks': 'bravo#gone',
    }.entries) {
      test('an amendment $name prints no rows'
          '${json ? ' with --json' : ''}', () async {
        _writeEntry(bravo, day: 4, slug: 'far', outcome: 'Prose.');
        _writeEntry(
          alpha,
          day: 1,
          slug: 'old-rule',
          updatedBy: [amendment],
          outcome: '1. one',
        );

        expect(await clauses(['old-rule', if (json) '--json']), 1);

        expect(output.toString(), isEmpty);
        expect(error.toString(), startsWith('error: '));
        expect(error.toString(), contains('"$amendment"'));
      });
    }
  }

  test('an unknown, a retired and an unreadable target exit 1 with the '
      'reason', () async {
    writeRegisters();

    expect(await clauses(['nope']), 1);
    expect(error.toString(), 'error: unknown entry slug "nope"\n');

    error.clear();
    expect(await clauses(['retired']), 1);
    expect(
      error.toString(),
      'error: entry "retired" must currently be accepted; its status is '
      '"superseded by amendment"\n',
    );

    error.clear();
    File(p.join(alpha, '2026-01-09-broken.md')).writeAsStringSync('no yaml\n');
    expect(await clauses(['old-rule']), 1);
    expect(error.toString(), contains('no YAML front matter'));
    expect(output.toString(), isEmpty);
  });

  test('any count of slugs but one is a usage error', () async {
    writeRegisters();

    for (final slugs in [
      <String>[],
      ['old-rule', 'amendment'],
    ]) {
      error.clear();
      expect(await clauses(slugs), 64);
      expect(error.toString(), contains('Expected exactly one entry slug.'));
    }
    expect(output.toString(), isEmpty);
  });

  test('--max-slug-length applies to the register it reads', () async {
    final slug = 'a' * 81;
    _writeEntry(alpha, day: 1, slug: slug, outcome: 'Prose.');

    expect(await clauses([slug]), 1);
    expect(error.toString(), contains('invalid `slug`'));
    expect(await clauses([slug, '--max-slug-length', '81']), 0);
    expect(output.toString(), contains('| alpha#$slug | outcome |'));
  });

  test('clauses --json is declared as lint --json', () {
    final commands = DecisionsCommandRunner(output: StringBuffer()).commands;
    final lint = commands['lint']!.argParser.options['json']!;
    final json = commands['clauses']!.argParser.options['json']!;

    expect(json.name, lint.name);
    expect(json.type, lint.type);
    expect(json.negatable, lint.negatable);
    expect(json.abbr, lint.abbr);
    expect(json.defaultsTo, lint.defaultsTo);
    expect(json.help, lint.help);
  });

  test('both hosts carry the clauses verb', () {
    expect(
      DecisionsCommand(output: StringBuffer()).subcommands['clauses']?.name,
      'clauses',
    );
    expect(
      DecisionsCommandRunner(output: StringBuffer()).commands['clauses']?.name,
      'clauses',
    );
  });

  test('--help states what is printed and the exits', () async {
    expect(await run(['clauses', '--help']), 0);
    final help = output.toString().replaceAll('\n', ' ');
    expect(help, contains('Prints one table row for each clause of the entry'));
    expect(help, contains('Exits 1 with no rows and the reason on stderr'));
    expect(help, contains('missing slug is a usage error (exit 64)'));
    expect(help, contains('Usage: decisions clauses <slug>'));
  });

  test('prime says when to reach for clauses', () async {
    expect(await run(['prime', '--register', alpha]), 0);
    expect(
      output.toString(),
      matches(
        RegExp(
          r"\n  clauses +list an entry's clauses before a new entry restates "
          r'it\n',
        ),
      ),
    );
  });
}

File _writeEntry(
  String register, {
  required int day,
  required String slug,
  required String outcome,
  String status = 'accepted',
  List<String> obsoletes = const [],
  List<String> updates = const [],
  List<String> updatedBy = const [],
}) {
  String list(List<String> values) =>
      '[${values.map((value) => '"$value"').join(', ')}]';
  final date = '2026-01-0$day';
  final body = fixtureBody(
    status: status,
    path: 'docs/decisions/$date-$slug.md',
    authored: '# $slug\n\nWhy.\n\n## Decision Outcome\n\n$outcome\n',
  );
  return File(p.join(register, '$date-$slug.md'))
    ..createSync(recursive: true)
    ..writeAsStringSync('''
---
status: $status
date: $date
decision-makers: ["fixture"]
register:
  spec: 1
  slug: "$slug"
  surfaces: ["README.md"]
  obsoletes: ${list(obsoletes)}
  updates: ${list(updates)}
  obsoleted-by: null
  updated-by: ${list(updatedBy)}
  bead: null
  legacy-id: null
---

$body''');
}
