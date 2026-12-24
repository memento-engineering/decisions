import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Records drafts instead of writing them, or refuses with [refusal].
final class FakeDecisionRecorder implements DecisionRecorder {
  FakeDecisionRecorder({this.refusal});

  final String? refusal;
  final drafts = <DecisionDraft>[];
  String? registerPath;
  String? repoRoot;

  @override
  DecisionRecordResult record({
    required String registerPath,
    required String repoRoot,
    required DecisionDraft draft,
  }) {
    this.registerPath = registerPath;
    this.repoRoot = repoRoot;
    drafts.add(draft);
    if (refusal case final message?) throw DecisionRecordException(message);
    return DecisionRecordResult(
      path: '$registerPath/2026-10-24-${draft.slug}.md',
      citation: 'alpha#${draft.slug}',
      nextSteps: [
        for (final target in draft.updates)
          DecisionNextStep(
            kind: DecisionEdgeKind.updates,
            target: target,
            successor: draft.slug,
          ),
      ],
    );
  }
}

const _binds = 'A later change breaks the rule.';

const _body = '''
## Context and Problem Statement

Why.

## Decision Outcome

What.
''';

void main() {
  late Directory sandbox;
  late StringBuffer output;
  late StringBuffer error;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('decisions-new-command-');
    output = StringBuffer();
    error = StringBuffer();
  });

  tearDown(() {
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  });

  Future<int?> run(
    List<String> args, {
    required DecisionRecorder recorder,
    String stdinText = '',
    DecisionInputReader? readInput,
  }) {
    final runner = CommandRunner<int>('decisions', 'fixture')
      ..addCommand(
        DecisionNewCommand(
          recorder: recorder,
          readInput: readInput ?? () => stdinText,
          output: output,
          error: error,
        ),
      );
    return runner.run(['new', ...args]);
  }

  test('maps every flag onto the draft and prints the next steps', () async {
    final recorder = FakeDecisionRecorder();
    final code = await run(
      [
        'a-rule',
        '--title',
        'A rule',
        '--binds',
        _binds,
        '--body',
        '-',
        '--surface',
        'lib/**',
        '--surface',
        'README.md',
        '--decision-maker',
        'nico',
        '--decision-maker',
        'agent',
        '--consulted',
        'reviewer',
        '--informed',
        'team',
        '--obsoletes',
        'old-rule',
        '--updates',
        'base-rule',
        '--updates',
        'bravo#their-rule',
        '--bead',
        'dec-abc',
        '--date',
        '2026-10-24',
        '--register',
        'reg',
        '--repo-root',
        'root',
      ],
      recorder: recorder,
      stdinText: _body,
    );

    expect(code, 0);
    expect(recorder.registerPath, 'reg');
    expect(recorder.repoRoot, 'root');
    final draft = recorder.drafts.single;
    expect(draft.slug, 'a-rule');
    expect(draft.title, 'A rule');
    expect(draft.binds, _binds);
    expect(draft.body, _body);
    expect(draft.surfaces, ['lib/**', 'README.md']);
    expect(draft.decisionMakers, ['nico', 'agent']);
    expect(draft.consulted, ['reviewer']);
    expect(draft.informed, ['team']);
    expect(draft.obsoletes, ['old-rule']);
    expect(draft.updates, ['base-rule', 'bravo#their-rule']);
    expect(draft.bead, 'dec-abc');
    expect(draft.date, '2026-10-24');
    expect(
      output.toString(),
      'wrote reg/2026-10-24-a-rule.md\n'
      'alpha#a-rule\n'
      'next: decisions update base-rule --by a-rule\n'
      'next: decisions update bravo#their-rule --by a-rule\n',
    );
    expect(error.toString(), isEmpty);
  });

  test('defaults: no bead, no date, docs/decisions in .', () async {
    final recorder = FakeDecisionRecorder();
    final bodyFile = File(p.join(sandbox.path, 'body.md'))
      ..writeAsStringSync(_body);

    final code = await run([
      'a-rule',
      '--title',
      'A rule',
      '--binds',
      _binds,
      '--body',
      bodyFile.path,
      '--surface',
      'lib/**',
      '--decision-maker',
      'nico',
    ], recorder: recorder);

    expect(code, 0);
    expect(recorder.registerPath, 'docs/decisions');
    expect(recorder.repoRoot, '.');
    final draft = recorder.drafts.single;
    expect(draft.body, _body);
    expect(draft.bead, isNull);
    expect(draft.date, isNull);
    expect(draft.consulted, isEmpty);
  });

  test('a refusal exits 1 on the error sink', () async {
    final recorder = FakeDecisionRecorder(refusal: 'slug collision');

    final code = await run([
      'a-rule',
      '--title',
      'A rule',
      '--binds',
      _binds,
      '--body',
      '-',
      '--surface',
      'lib/**',
      '--decision-maker',
      'nico',
    ], recorder: recorder);

    expect(code, 1);
    expect(output.toString(), isEmpty);
    expect(error.toString(), 'error: slug collision\n');
  });

  test('an unreadable body exits 1 before recording', () async {
    final recorder = FakeDecisionRecorder();

    final code = await run([
      'a-rule',
      '--title',
      'A rule',
      '--binds',
      _binds,
      '--body',
      p.join(sandbox.path, 'missing.md'),
      '--surface',
      'lib/**',
      '--decision-maker',
      'nico',
    ], recorder: recorder);

    expect(code, 1);
    expect(recorder.drafts, isEmpty);
    expect(error.toString(), startsWith('error: cannot read body'));
  });

  test('a body on stdin that is not UTF-8 exits 1 before recording', () async {
    final recorder = FakeDecisionRecorder();

    final code = await run(
      [
        'a-rule',
        '--title',
        'A rule',
        '--binds',
        _binds,
        '--body',
        '-',
        '--surface',
        'lib/**',
        '--decision-maker',
        'nico',
      ],
      recorder: recorder,
      readInput: () => utf8.decode([0xff, 0xfe]),
    );

    expect(code, 1);
    expect(recorder.drafts, isEmpty);
    expect(error.toString(), startsWith('error: cannot read body -'));
  });

  group('a missing required input is a usage error', () {
    const complete = [
      'a-rule',
      '--title',
      'A rule',
      '--body',
      '-',
      '--surface',
      'lib/**',
      '--decision-maker',
      'nico',
      '--binds',
      _binds,
    ];
    final cases = <String, List<String>>{
      'slug': complete.sublist(1),
      'title': [...complete]..removeRange(1, 3),
      'body': [...complete]..removeRange(3, 5),
      'surface': [...complete]..removeRange(5, 7),
      'decision-maker': [...complete]..removeRange(7, 9),
      'binds': [...complete]..removeRange(9, 11),
    };
    for (final MapEntry(key: missing, value: args) in cases.entries) {
      test(missing, () async {
        final recorder = FakeDecisionRecorder();

        await expectLater(
          run(args, recorder: recorder),
          throwsA(isA<UsageException>()),
        );
        expect(recorder.drafts, isEmpty);
      });
    }
  });

  group('without an answer is a usage error', () {
    for (final MapEntry(key: name, value: answer) in {
      'missing': const <String>[],
      'empty': const ['--binds', ''],
      'whitespace only': const ['--binds', ' \n\t '],
    }.entries) {
      test(name, () async {
        final repoRoot = p.join(sandbox.path, 'alpha');
        File(p.join(repoRoot, 'README.md'))
          ..createSync(recursive: true)
          ..writeAsStringSync('# fixture\n');
        final bodyFile = File(p.join(sandbox.path, 'body.md'))
          ..writeAsStringSync(_body);
        final register = p.join(repoRoot, 'docs', 'decisions');

        final code =
            await DecisionsCommandRunner(
              output: output,
              error: error,
              registerPaths: () => [register],
            ).run([
              'new',
              'a-rule',
              '--title',
              'A rule',
              ...answer,
              '--body',
              bodyFile.path,
              '--surface',
              'README.md',
              '--decision-maker',
              'nico',
              '--register',
              register,
              '--repo-root',
              repoRoot,
            ]);

        expect(code, DecisionsCommandRunner.usageExitCode);
        expect(error.toString(), contains('--binds is required'));
        expect(output.toString(), isEmpty);
        expect(Directory(register).existsSync(), isFalse);
      });
    }
  });

  test('the standalone runner writes the answer and the entry lints '
      'clean', () async {
    final repoRoot = p.join(sandbox.path, 'alpha');
    File(p.join(repoRoot, 'README.md'))
      ..createSync(recursive: true)
      ..writeAsStringSync('# fixture\n');
    final bodyFile = File(p.join(sandbox.path, 'body.md'))
      ..writeAsStringSync(_body);
    final register = p.join(repoRoot, 'docs', 'decisions');
    DecisionsCommandRunner runner() => DecisionsCommandRunner(
      output: output,
      error: error,
      registerPaths: () => [register],
    );

    final code = await runner().run([
      'new',
      'a-rule',
      '--title',
      'A rule',
      '--binds',
      'A later change\n  breaks the rule.',
      '--body',
      bodyFile.path,
      '--surface',
      'README.md',
      '--decision-maker',
      'nico',
      '--date',
      '2026-10-24',
      '--register',
      register,
      '--repo-root',
      repoRoot,
    ]);

    expect(error.toString(), isEmpty);
    expect(code, 0);
    expect(
      parseEntry(p.join(register, '2026-10-24-a-rule.md')).body,
      startsWith(
        '# A rule\n\n'
        'Without this entry: A later change breaks the rule.\n\n'
        '## Context and Problem Statement\n',
      ),
    );
    expect(await runner().run(['lint', register, '--repo-root', repoRoot]), 0);
    expect(error.toString(), isEmpty);
  });

  test('--help is bounded and names the required inputs', () async {
    final help = StringBuffer();
    final code = await DecisionsCommandRunner(output: help)
        .run(['new', '--help']);

    expect(code, 0);
    final text = help.toString();
    expect(text, contains('Usage: decisions new <slug>'));
    for (final flag in [
      '--title',
      '--binds',
      '--body',
      '--surface',
      '--decision-maker',
    ]) {
      expect(text, contains(flag));
    }
    // The contract: exit codes, streams, refusal semantics, next steps.
    final prose = text.replaceAll('\n', ' ');
    for (final clause in [
      'Exits 0 when written, printing on stdout',
      'Exits 1 when refused, having written nothing, with the reason on '
          'stderr',
      'usage error',
      '"next:" line',
      'the entries in force that cover the same surfaces or have a similar '
          'title, then the path',
      'The matching entries never refuse the new one.',
    ]) {
      expect(prose, contains(clause));
    }
    expect(text.split('\n').length, lessThan(40));
  });

  test('the help and the decide guide name the same kinds not to '
      'record', () async {
    String folded(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final printed = StringBuffer();
    await DecisionsCommandRunner(output: printed).run(['new', '--help']);
    final kinds =
        RegExp(
              r'Do not record: (.+?)\. "decisions guide decide" has the test for what '
              r'to record\.',
            )
            .firstMatch(folded(printed.toString()))![1]!
            .split(';')
            .map(folded)
            .toList();

    const lead = 'Do not record these, which are not decisions:\n\n';
    final guide = bundledGuides
        .singleWhere((guide) => guide.name == 'decide')
        .body;
    final start = guide.indexOf(lead);
    expect(start, isNonNegative);
    final list = guide.substring(start + lead.length).split('\n\n').first;
    final items = list
        .split(RegExp('^- ', multiLine: true))
        .skip(1)
        .map(folded)
        .toList();

    expect(kinds, isNotEmpty);
    expect(items, hasLength(kinds.length));
    for (final (index, kind) in kinds.indexed) {
      expect(items[index], matches('^${RegExp.escape(kind)}[,;.]'));
    }
  });

  test('the standalone runner writes a clean entry end to end', () async {
    final repoRoot = p.join(sandbox.path, 'alpha');
    File(p.join(repoRoot, 'lib', 'fixture.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync('final class Fixture {}\n');
    final bodyFile = File(p.join(sandbox.path, 'body.md'))
      ..writeAsStringSync(_body);
    final register = p.join(repoRoot, 'docs', 'decisions');

    final code =
        await DecisionsCommandRunner(
          output: output,
          error: error,
          registerPaths: () => [register],
        ).run([
          'new',
          'a-rule',
          '--title',
          'A rule',
          '--binds',
          _binds,
          '--body',
          bodyFile.path,
          '--surface',
          'lib/fixture.dart',
          '--decision-maker',
          'nico',
          '--date',
          '2026-10-24',
          '--register',
          register,
          '--repo-root',
          repoRoot,
        ]);

    expect(error.toString(), isEmpty);
    expect(code, 0);
    final path = p.join(register, '2026-10-24-a-rule.md');
    expect(output.toString(), 'wrote $path\nalpha#a-rule\n');
    expect(
      const DecisionLintService()
          .lint(registerPath: register, repoRoot: repoRoot)
          .isClean,
      isTrue,
    );

    final again = StringBuffer();
    final collision =
        await DecisionsCommandRunner(
          output: output,
          error: again,
          registerPaths: () => [register],
        ).run([
          'new',
          'a-rule',
          '--title',
          'A rule',
          '--binds',
          _binds,
          '--body',
          bodyFile.path,
          '--surface',
          'lib/fixture.dart',
          '--decision-maker',
          'nico',
          '--register',
          register,
          '--repo-root',
          repoRoot,
        ]);
    expect(collision, 1);
    expect(again.toString(), contains('already recorded in $path'));
  });

  test('the closing lint names a pending force request on another entry and '
      'nothing on the new one', () async {
    final repoRoot = p.join(sandbox.path, 'alpha');
    File(p.join(repoRoot, 'lib', 'fixture.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync('final class Fixture {}\n');
    final bodyFile = File(p.join(sandbox.path, 'body.md'))
      ..writeAsStringSync(_body);
    final register = p.join(repoRoot, 'docs', 'decisions');

    Future<int> record(
      String slug,
      StringBuffer errors, [
      List<String> edges = const [],
    ]) =>
        DecisionsCommandRunner(
          output: output,
          error: errors,
          registerPaths: () => [register],
        ).run([
          'new',
          slug,
          '--title',
          'The $slug',
          '--binds',
          _binds,
          '--body',
          bodyFile.path,
          '--surface',
          'lib/fixture.dart',
          '--decision-maker',
          'nico',
          '--date',
          '2026-10-24',
          '--register',
          register,
          '--repo-root',
          repoRoot,
          ...edges,
        ]);

    expect(await record('b-rule', error), 0);
    // A's printed next: line is deliberately not run, leaving the
    // force.updated-by back-edge pending on B.
    expect(await record('a-rule', error, ['--updates', 'b-rule']), 0);
    expect(error.toString(), isEmpty);
    final aFile = File(p.join(register, '2026-10-24-a-rule.md'));
    final bFile = File(p.join(register, '2026-10-24-b-rule.md'));
    final aBefore = aFile.readAsStringSync();
    final bBefore = bFile.readAsStringSync();

    final cErrors = StringBuffer();
    expect(await record('c-rule', cErrors), 0);
    expect(cErrors.toString(), isEmpty);
    expect(File(p.join(register, '2026-10-24-c-rule.md')).existsSync(), isTrue);
    expect(aFile.readAsStringSync(), aBefore);
    expect(bFile.readAsStringSync(), bBefore);

    final lintOutput = StringBuffer();
    final lintCode = await DecisionsCommandRunner(
      output: lintOutput,
      error: StringBuffer(),
      registerPaths: () => [register],
    ).run(['lint', register, '--repo-root', repoRoot, '--json']);
    expect(lintCode, 1);
    final result = jsonDecode(lintOutput.toString()) as Map<String, Object?>;
    final diagnostics = (result['diagnostics']! as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(diagnostics, isNotEmpty);
    for (final diagnostic in diagnostics) {
      final file = p.basename(diagnostic['file']! as String);
      expect(file, '2026-10-24-b-rule.md', reason: '$diagnostic');
      expect(
        diagnostic['ruleId'],
        DecisionLintRules.forceUpdatedBy,
        reason: '$diagnostic',
      );
      expect(
        file,
        isNot(anyOf('2026-10-24-a-rule.md', '2026-10-24-c-rule.md')),
      );
    }
  });

  group('--max-slug-length', () {
    final longSlug = '${'a' * 59}-${'b' * 60}';
    late String repoRoot;
    late String register;
    late String bodyPath;

    setUp(() {
      repoRoot = p.join(sandbox.path, 'alpha');
      register = p.join(repoRoot, 'docs', 'decisions');
      File(p.join(repoRoot, 'README.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('# fixture\n');
      bodyPath = (File(
        p.join(sandbox.path, 'body.md'),
      )..writeAsStringSync(_body)).path;
    });

    Future<int> runNew(List<String> extra, {String slug = ''}) =>
        DecisionsCommandRunner(
          output: output,
          error: error,
          registerPaths: () => [register],
        ).run([
          'new',
          slug.isEmpty ? longSlug : slug,
          '--title',
          'A long rule',
          '--binds',
          _binds,
          '--body',
          bodyPath,
          '--surface',
          'README.md',
          '--decision-maker',
          'nico',
          '--date',
          '2026-11-05',
          '--register',
          register,
          '--repo-root',
          repoRoot,
          ...extra,
        ]);

    test('writes a slug longer than the default under the flag', () async {
      expect(await runNew(['--max-slug-length', '160']), 0);
      expect(error.toString(), isEmpty);
      final path = p.join(register, '2026-11-05-$longSlug.md');
      expect(output.toString(), startsWith('wrote $path\n'));
      expect(parseEntry(path, maxSlugLength: 160).slug, longSlug);
    });

    test('refuses it without the flag, naming the default', () async {
      expect(await runNew(const []), 1);
      expect(
        error.toString(),
        'error: invalid slug "$longSlug"; use at most 80 characters of '
        'lowercase kebab-case\n',
      );
      expect(output.toString(), isEmpty);
      expect(Directory(register).existsSync(), isFalse);
    });

    test('refuses it under a smaller flag, naming that limit', () async {
      expect(await runNew(['--max-slug-length', '100']), 1);
      expect(error.toString(), contains('use at most 100 characters'));
      expect(Directory(register).existsSync(), isFalse);
    });

    test('carries the flag into each next: line', () async {
      File(p.join(register, '2026-11-01-base-rule.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
---
status: accepted
date: 2026-11-01
decision-makers: ["nico"]
consulted: []
informed: []
register:
  spec: 1
  slug: "base-rule"
  surfaces:
    - "README.md"
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# Base rule

$_body''');

      expect(
        await runNew(['--updates', 'base-rule', '--max-slug-length', '160']),
        0,
      );
      expect(error.toString(), isEmpty);
      expect(
        output.toString(),
        contains(
          'next: decisions update base-rule --by $longSlug '
          '--register $register --repo-root $repoRoot '
          '--max-slug-length 160\n',
        ),
      );
    });
  });

  group('draft matches', () {
    late String repoRoot;
    late String register;
    late String bravo;
    late String bodyPath;

    setUp(() {
      repoRoot = p.join(sandbox.path, 'alpha');
      register = p.join(repoRoot, 'docs', 'decisions');
      bravo = p.join(sandbox.path, 'bravo', 'docs', 'decisions');
      File(p.join(repoRoot, 'lib', 'src', 'router', 'a.dart'))
          .createSync(recursive: true);
      bodyPath = (File(
        p.join(sandbox.path, 'body.md'),
      )..writeAsStringSync(_body)).path;
    });

    void entry(
      String directory,
      String slug, {
      String title = 'Unrelated',
      List<String> surfaces = const ['*/lib/src/router/**'],
      String date = '2026-01-01',
    }) => File(p.join(directory, '$date-$slug.md'))
      ..createSync(recursive: true)
      ..writeAsStringSync('''
---
status: accepted
date: $date
decision-makers: ["nico"]
register:
  spec: 1
  slug: "$slug"
  surfaces:
${surfaces.map((surface) => '    - "$surface"').join('\n')}
---

# $title

$_body''');

    /// Records `new-rule` on the router file, with [resolved] as the composed
    /// resolver's registers.
    Future<int> record({
      List<String> resolved = const [],
      List<String> roster = const [],
      String title = 'Zebra crossing',
      String surface = 'lib/src/router/a.dart',
      List<String> extra = const [],
    }) =>
        DecisionsCommandRunner(
          output: output,
          error: error,
          registerPaths: () => resolved,
        ).run([
          'new',
          'new-rule',
          '--title',
          title,
          '--binds',
          _binds,
          '--body',
          bodyPath,
          '--surface',
          surface,
          '--decision-maker',
          'nico',
          '--date',
          '2026-10-24',
          '--register',
          register,
          '--repo-root',
          repoRoot,
          for (final path in roster) ...['--roster', path],
          ...extra,
        ]);

    String written() => p.join(register, '2026-10-24-new-rule.md');
    String today() => 'wrote ${written()}\nalpha#new-rule\n';
    const bySurface = 'Entries in force that govern these surfaces:\n';

    void expectWritten(int code) {
      expect(code, 0);
      expect(parseEntry(written()).slug, 'new-rule');
    }

    test('an entry whose glob covers the surface is printed before the '
        'unchanged output', () async {
      entry(register, 'router', surfaces: ['lib/src/router/**']);

      expectWritten(await record(resolved: [register]));

      expect(
        output.toString(),
        '$bySurface  alpha#router — Unrelated\n${today()}',
      );
      expect(error.toString(), isEmpty);
    });

    test('both groups, byte for byte, with the next: line last', () async {
      entry(register, 'router', title: 'Zebra crossing');
      entry(
        register,
        'zebra-stripes',
        title: 'A crossing',
        surfaces: ['README.md'],
      );
      entry(register, 'other', surfaces: ['README.md']);

      expectWritten(
        await record(resolved: [register], extra: ['--updates', 'router']),
      );

      expect(
        output.toString(),
        'Entries in force that govern these surfaces:\n'
        '  alpha#router — Zebra crossing\n'
        'Entries in force with a similar title:\n'
        '  alpha#zebra-stripes — A crossing\n'
        '${today()}'
        'next: decisions update router --by new-rule --register $register '
        '--repo-root $repoRoot\n',
      );
      expect(error.toString(), isEmpty);
    });

    test('with no match the output is what it was', () async {
      entry(register, 'other', surfaces: ['README.md']);

      expectWritten(await record(resolved: [register]));

      expect(output.toString(), today());
      expect(error.toString(), isEmpty);
    });

    test('a sibling register is compared, though --register names the '
        'target', () async {
      entry(register, 'other', surfaces: ['README.md']);
      entry(bravo, 'their-router');

      expectWritten(await record(resolved: [register, bravo]));

      expect(
        output.toString(),
        '$bySurface  bravo#their-router — Unrelated\n${today()}',
      );
    });

    test('roster-wide: a drafted path lists the entry of another register '
        'that governs it', () async {
      File(p.join(repoRoot, 'AGENTS.md')).createSync();
      entry(bravo, 'their-agents', surfaces: ['roster:AGENTS.md']);

      expectWritten(
        await record(resolved: [register, bravo], surface: 'AGENTS.md'),
      );

      expect(
        output.toString(),
        '$bySurface  bravo#their-agents — Unrelated\n${today()}',
      );
      expect(error.toString(), isEmpty);
    });

    test('roster-wide: a drafted roster: surface lists the same surface and '
        'no plain one', () async {
      File(p.join(repoRoot, 'AGENTS.md')).createSync();
      File(p.join(sandbox.path, 'bravo', 'AGENTS.md'))
          .createSync(recursive: true);
      entry(bravo, 'their-agents', surfaces: ['roster:AGENTS.md']);
      entry(bravo, 'their-plain', surfaces: ['AGENTS.md']);

      expectWritten(
        await record(resolved: [register, bravo], surface: 'roster:AGENTS.md'),
      );

      expect(
        output.toString(),
        '$bySurface  bravo#their-agents — Unrelated\n${today()}',
      );
      expect(error.toString(), isEmpty);
    });

    test('--roster replaces the resolver, and the target outside it is '
        'compared as well', () async {
      final charlie = p.join(sandbox.path, 'charlie', 'docs', 'decisions');
      entry(register, 'mine');
      entry(bravo, 'resolved-only');
      entry(charlie, 'named');

      expectWritten(await record(resolved: [bravo], roster: [charlie]));

      expect(
        output.toString(),
        '$bySurface'
        '  alpha#mine — Unrelated\n'
        '  charlie#named — Unrelated\n'
        '${today()}',
      );
      expect(error.toString(), isEmpty);
    });

    for (final explicit in [false, true]) {
      final source = explicit ? '--roster' : 'the resolver';

      test('a target that does not exist yet is no read failure, though '
          '$source lists it', () async {
        entry(bravo, 'their-router');
        final paths = [register, bravo];

        expectWritten(
          await record(
            resolved: explicit ? const [] : paths,
            roster: explicit ? paths : const [],
          ),
        );

        expect(
          output.toString(),
          '$bySurface  bravo#their-router — Unrelated\n${today()}',
        );
        expect(error.toString(), isEmpty);
      });
    }

    group('a roster copy of the target register', () {
      late String copy;

      setUp(() {
        copy = p.join(sandbox.path, 'main', 'alpha', 'docs', 'decisions');
        entry(copy, 'stale');
      });

      test('gives way to a target that exists', () async {
        entry(register, 'fresh');

        expectWritten(await record(resolved: [copy]));

        expect(
          output.toString(),
          '$bySurface  alpha#fresh — Unrelated\n${today()}',
        );
        expect(error.toString(), isEmpty);
      });

      test('is compared when the target does not exist yet', () async {
        expectWritten(await record(resolved: [copy]));

        expect(
          output.toString(),
          '$bySurface  alpha#stale — Unrelated\n${today()}',
        );
        expect(error.toString(), isEmpty);
      });
    });

    group('existing entries that cannot be read cost the matches, not the '
        'write', () {
      Future<void> expectOneWarning(List<String> roster, String reason) async {
        expectWritten(await record(roster: roster));

        expect(output.toString(), today());
        final lines = error.toString().split('\n');
        expect(lines, hasLength(2));
        expect(
          lines.first,
          startsWith(
            'warning: cannot read the existing entries to compare with this '
            'one: ',
          ),
        );
        expect(lines.first, contains(reason));
        expect(lines.last, isEmpty);
      }

      test('an absent sibling', () async {
        entry(register, 'mine');

        await expectOneWarning([bravo], '$bravo: no such register directory');
      });

      test('an absent copy of an absent target', () async {
        final copy = p.join(sandbox.path, 'main', 'alpha', 'docs', 'decisions');

        await expectOneWarning([copy], '$copy: no such register directory');
      });

      test('two siblings of one name', () async {
        final other = p.join(sandbox.path, 'x', 'bravo', 'docs', 'decisions');
        entry(bravo, 'one');
        entry(other, 'two');

        await expectOneWarning([
          bravo,
          other,
        ], 'duplicate origin register "bravo"');
      });

      test('a register with a duplicate slug', () async {
        entry(bravo, 'twice');
        entry(bravo, 'twice', date: '2026-01-02');

        await expectOneWarning([bravo], 'twice');
      });
    });

    test(
      'an absent register the resolver names is skipped in silence',
      () async {
        entry(register, 'mine');

        expectWritten(await record(resolved: [register, bravo]));

        expect(
          output.toString(),
          '$bySurface  alpha#mine — Unrelated\n${today()}',
        );
        expect(error.toString(), isEmpty);
      },
    );

    test('entries that do not parse give one line, and the rest are '
        'compared', () async {
      entry(register, 'mine');
      for (final name in ['2026-01-02-broken.md', '2026-01-03-broken-too.md']) {
        File(p.join(register, name)).writeAsStringSync('no front matter\n');
      }

      expectWritten(await record(resolved: [register]));

      expect(
        output.toString(),
        '$bySurface  alpha#mine — Unrelated\n${today()}',
      );
      expect(
        error.toString(),
        'warning: 2 existing entries that do not parse were not compared; '
        'the first is ${p.join(register, '2026-01-02-broken.md')}: '
        '[entry.schema] no YAML front matter; decisions lint on their '
        'register reports each\n',
      );
    });

    test('a cause that holds a line break is still one line', () async {
      entry(register, 'mine');
      final broken = File(p.join(register, '2026-01-01-mine.md'));
      broken.writeAsStringSync(
        broken.readAsStringSync().replaceFirst(
          '  spec: 1\n',
          '  spec: 1\n  "odd\\n  key": 1\n',
        ),
      );

      expectWritten(await record(resolved: [register]));

      expect(output.toString(), today());
      expect(
        error.toString(),
        'warning: 1 existing entry that does not parse was not compared: '
        '${broken.path}: [entry.schema] unknown register keys: odd key\n',
      );
    });

    test('a slug over the limit is reported with the limit, and compared '
        'under a limit that allows it', () async {
      final slug = 'a' * 81;
      entry(bravo, slug);

      expectWritten(await record(resolved: [bravo]));
      expect(output.toString(), today());
      expect(
        error.toString(),
        'warning: 1 existing entry that does not parse was not compared: '
        '${p.join(bravo, '2026-01-01-$slug.md')}: [entry.schema] invalid '
        '`slug`: 81 characters, over the limit of 80; --max-slug-length <n> '
        'reads a register with longer slugs\n',
      );

      File(written()).deleteSync();
      output.clear();
      error.clear();
      expectWritten(
        await record(resolved: [bravo], extra: ['--max-slug-length', '120']),
      );
      expect(
        output.toString(),
        '$bySurface  bravo#$slug — Unrelated\n${today()}',
      );
      expect(error.toString(), isEmpty);
    });

    test('an existing malformed glob neither fails the run nor hides the '
        "entry's other surfaces", () async {
      entry(register, 'half', surfaces: ['lib/[', 'lib/src/router/a.dart']);

      expectWritten(await record(resolved: [register]));

      expect(
        output.toString(),
        '$bySurface  alpha#half — Unrelated\n${today()}',
      );
      expect(error.toString(), isEmpty);
    });

    test('a refused draft prints no match, though an entry has the same '
        'surface', () async {
      entry(register, 'missing', surfaces: ['lib/missing/**']);

      expect(await record(resolved: [register], surface: 'lib/missing/**'), 1);

      expect(output.toString(), isEmpty);
      expect(
        error.toString(),
        'error: the new entry does not lint clean: [surface.unmatched] '
        'surface "lib/missing/**" matched no filesystem entry\n',
      );
      expect(File(written()).existsSync(), isFalse);
    });

    test('a failed write comes after the matches', () async {
      entry(bravo, 'their-router');
      File(p.join(repoRoot, 'docs')).writeAsStringSync('in the way\n');

      expect(await record(resolved: [bravo]), 1);

      expect(output.toString(), '$bySurface  bravo#their-router — Unrelated\n');
      expect(error.toString(), startsWith('error: cannot write '));
    });

    test('adds no option', () {
      expect(DecisionNewCommand().argParser.options.keys.toSet(), {
        'help',
        'title',
        'binds',
        'body',
        'surface',
        'decision-maker',
        'consulted',
        'informed',
        'obsoletes',
        'updates',
        'bead',
        'date',
        'register',
        'repo-root',
        'roster',
        'max-slug-length',
      });
    });
  });
}
