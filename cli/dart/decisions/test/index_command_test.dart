import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:decisions/decisions.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _sourceRegister =
    'test/fixtures/index_registers/source_repo/docs/decisions';
const _otherRegister =
    'test/fixtures/index_registers/other_repo/docs/decisions';
const _malformedRegister =
    'test/fixtures/index_registers/malformed_repo/docs/decisions';
const _malformedSlug =
    'intake-argv-rides-bdcliservice-with-a-per-key-metadata-channel-'
    'and-an-overlong-fixture-marker';
const _malformedEntry = '$_malformedRegister/2026-01-03-$_malformedSlug.md';

Future<Map<String, dynamic>> _runJson(List<String> arguments) async {
  final output = StringBuffer();
  final runner = CommandRunner<int>('decisions', 'Decision register tools')
    ..addCommand(IndexCommand(output: output));
  expect(await runner.run([...arguments, '--json']), 0);
  return jsonDecode(output.toString()) as Map<String, dynamic>;
}

/// Runs `decisions` through the executable's own runner, which reports a
/// usage error on the error sink with exit 64 instead of rethrowing it.
Future<({int code, String out, String err})> _runCli(
  List<String> arguments,
) async {
  final output = StringBuffer();
  final error = StringBuffer();
  final code = await DecisionsCommandRunner(
    output: output,
    error: error,
  ).run(arguments);
  return (code: code, out: output.toString(), err: error.toString());
}

void main() {
  group('an unknown --surface register', () {
    test(
      'refuses a surface under a register the index does not carry',
      () async {
        final result = await _runCli([
          'index',
          '--surface',
          'nosuch_repo/README.md',
          _sourceRegister,
        ]);

        expect(result.code, 64);
        expect(result.out, isEmpty);
        expect(
          result.err,
          startsWith(
            'unknown register nosuch_repo in --surface nosuch_repo/README.md; '
            'indexed registers: source_repo\n\n',
          ),
        );
        expect(result.err, contains('Usage: decisions index'));
      },
    );

    test('refuses an unqualified surface', () async {
      final result = await _runCli([
        'index',
        '--surface',
        'README.md',
        _sourceRegister,
      ]);

      expect(result.code, 64);
      expect(result.out, isEmpty);
      expect(
        result.err,
        startsWith(
          'unknown register README.md in --surface README.md; '
          'indexed registers: source_repo\n',
        ),
      );
    });

    test('refuses an unknown register with --json', () async {
      final result = await _runCli([
        'index',
        '--json',
        '--surface',
        'nosuch_repo/README.md',
        _sourceRegister,
      ]);

      expect(result.code, 64);
      expect(result.out, isEmpty);
      expect(result.err, contains('unknown register nosuch_repo'));
    });

    test('lists every indexed register, sorted, when refusing', () async {
      final result = await _runCli([
        'index',
        '--surface',
        'nosuch_repo/README.md',
        _sourceRegister,
        _otherRegister,
      ]);

      expect(result.code, 64);
      expect(result.out, isEmpty);
      expect(
        result.err,
        contains('; indexed registers: other_repo, source_repo\n'),
      );
    });

    test('refuses a wildcard or absolute first segment', () async {
      for (final surface in ['*/README.md', '/source_repo/README.md']) {
        final result = await _runCli([
          'index',
          '--surface',
          surface,
          _sourceRegister,
        ]);

        expect(result.code, 64, reason: surface);
        expect(result.out, isEmpty, reason: surface);
        expect(
          result.err,
          contains('in --surface $surface; indexed registers: source_repo'),
          reason: surface,
        );
      }
    });

    test('refuses an unread register though a register read holds a roster: '
        'surface', () async {
      final sandbox = Directory.systemTemp.createTempSync('decisions-index-');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      final org = p.join(sandbox.path, 'org', 'docs', 'decisions');
      final app = p.join(sandbox.path, 'app', 'docs', 'decisions');
      _write(org, 'roster-agents', surfaces: ['roster:AGENTS.md']);
      _write(app, 'unrelated', surfaces: ['unrelated.txt']);

      final result = await _runCli([
        'index',
        '--surface',
        'other/AGENTS.md',
        org,
        app,
      ]);

      expect(result.code, 64);
      expect(result.out, isEmpty);
      expect(
        result.err,
        startsWith(
          'unknown register other in --surface other/AGENTS.md; '
          'indexed registers: app, org',
        ),
      );
    });

    test('accepts a ./ or backslash spelling of a known register', () async {
      for (final surface in [
        './source_repo/README.md',
        'source_repo\\README.md',
      ]) {
        final decoded = await _runJson([
          'index',
          '--surface',
          surface,
          _sourceRegister,
        ]);

        expect(decoded['decisions'], isEmpty, reason: surface);
        expect(decoded['diagnostics'], isEmpty, reason: surface);
      }
    });

    test('help says an unknown register is a usage error', () {
      final usage = IndexCommand(output: StringBuffer()).argParser.usage;

      expect(usage, contains('roster-qualified'));
      expect(usage, contains('usage error'));
      expect(usage, contains('exit 64'));
    });
  });

  test(
    'accepts explicit register paths and emits JSON without a station',
    () async {
      final output = StringBuffer();
      final runner = CommandRunner<int>('decisions', 'Decision register tools')
        ..addCommand(IndexCommand(output: output));

      final exitCode = await runner.run([
        'index',
        '--json',
        _sourceRegister,
        _otherRegister,
      ]);
      final decoded = jsonDecode(output.toString()) as Map<String, dynamic>;
      final decisions = (decoded['decisions'] as List<dynamic>)
          .cast<Map<String, dynamic>>();

      expect(exitCode, 0);
      expect(decoded['spec'], 2);
      expect(decisions, hasLength(2));
      expect(
        decisions.map((decision) => decision['originRegister']),
        containsAll(['source_repo', 'other_repo']),
      );
    },
  );

  test('requires at least one explicit register path', () async {
    final runner = CommandRunner<int>('decisions', 'Decision register tools')
      ..addCommand(IndexCommand(output: StringBuffer()));

    await expectLater(
      runner.run(['index']),
      throwsA(
        isA<UsageException>().having(
          (error) => error.message,
          'message',
          contains('at least one register directory is required'),
        ),
      ),
    );
  });

  test('uses injected register paths lazily when no explicit paths', () async {
    var resolved = const <String>[];
    var calls = 0;
    final output = StringBuffer();
    final runner = CommandRunner<int>('decisions', 'Decision register tools')
      ..addCommand(
        IndexCommand(
          output: output,
          registerPaths: () {
            calls++;
            return resolved;
          },
        ),
      );

    expect(calls, 0);
    resolved = [_sourceRegister, _otherRegister];

    expect(await runner.run(['index', '--json']), 0);
    expect(calls, 1);
    final decoded = jsonDecode(output.toString()) as Map<String, dynamic>;
    expect(decoded['decisions'], hasLength(2));
  });

  test('a bare index writes the readable summary, not JSON', () async {
    final result = await _runCli(['index', _sourceRegister, _otherRegister]);
    final lines = result.out.split('\n');
    final statusLine = RegExp(r'^- \S+#\S+ \[[a-z]+\]$');

    expect(result.code, 0);
    expect(result.err, isEmpty);
    expect(result.out, startsWith('decisions: 2\n'));
    expect(lines.where((line) => line.startsWith('- source_repo#')).toList(), [
      matches(statusLine),
    ]);
    expect(lines.where((line) => line.startsWith('- other_repo#')).toList(), [
      matches(statusLine),
    ]);
    expect(lines, contains('diagnostics: 0'));
    expect(() => jsonDecode(result.out), throwsFormatException);
  });

  test('--json writes the index JSON unchanged', () async {
    final result = await _runCli([
      'index',
      '--json',
      _sourceRegister,
      _otherRegister,
    ]);
    final expected = jsonEncode(
      DecisionIndex.fromUnion(
        DecisionRegisterUnion.fromRegisterPaths([
          _sourceRegister,
          _otherRegister,
        ]),
      ).toJson(),
    );
    final schema = JsonSchema.create(
      jsonDecode(
        File('../../../schema/decision-index.schema.json').readAsStringSync(),
      ) as Map<String, Object?>,
    );

    expect(result.code, 0);
    expect(result.out, '$expected\n');
    expect(schema.validate(jsonDecode(result.out)).isValid, isTrue);
  });

  test('--human is an unknown option', () async {
    final result = await _runCli(['index', '--human', _sourceRegister]);

    expect(result.code, 64);
    expect(result.out, isEmpty);
    expect(result.err, contains('Could not find an option named "--human".'));
    expect(result.err, contains('Usage: decisions index'));
  });

  test('emits schema-valid diagnostics in JSON and human output', () async {
    final decoded = await _runJson(['index', _malformedRegister]);
    final schemaDocument = jsonDecode(
      File('../../../schema/decision-index.schema.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final schema = JsonSchema.create(schemaDocument);

    expect(schema.validate(decoded).isValid, isTrue);
    expect(decoded['spec'], decisionIndexOutputSpec);
    expect(decoded['diagnostics'], [
      {
        'ruleId': DecisionLintRules.entrySchema,
        'file': _malformedEntry,
        'message': 'unknown register keys: fixture-fault',
      },
    ]);

    final output = StringBuffer();
    final runner = CommandRunner<int>('decisions', 'Decision register tools')
      ..addCommand(IndexCommand(output: output));
    expect(await runner.run(['index', _malformedRegister]), 0);
    expect(output.toString(), contains('decisions: 2'));
    expect(output.toString(), contains('diagnostics: 1'));
    expect(
      output.toString(),
      contains(
        '$_malformedEntry: [entry.schema] '
        'unknown register keys: fixture-fault\n',
      ),
    );
  });

  test('distinguishes clean no-match from an incomplete no-match', () async {
    final clean = await _runJson([
      'index',
      '--surface',
      'source_repo/README.md',
      _sourceRegister,
    ]);
    final incomplete = await _runJson([
      'index',
      '--surface',
      'malformed_repo/README.md',
      _malformedRegister,
    ]);

    expect(clean['decisions'], isEmpty);
    expect(clean['diagnostics'], isEmpty);
    expect(incomplete['decisions'], isEmpty);
    expect(incomplete['diagnostics'], hasLength(1));
  });

  test(
    'filters a grid worktree register by the store-qualified surface',
    () async {
      final sandbox = await Directory.systemTemp.createTemp(
        'decisions-index-command-',
      );
      try {
        final registerPath = p.join(
          sandbox.path,
          '.grid',
          'worktrees',
          'lenny',
          'lenny-0hgr',
          'docs',
          'decisions',
        );
        final register = await Directory(registerPath).create(recursive: true);
        await File(p.join(register.path, '2026-09-09-ci-policy.md'))
            .writeAsString('''
---
status: accepted
date: 2026-09-09
decision-makers: [fixture]
register:
  spec: 1
  slug: ci-policy
  surfaces: [".github/workflows/ci.yaml"]
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# CI policy
''');

        final decoded = await _runJson([
          'index',
          registerPath,
          '--surface',
          'lenny/.github/workflows/ci.yaml',
        ]);
        final decisions = (decoded['decisions'] as List<dynamic>)
            .cast<Map<String, dynamic>>();

        expect(decisions, hasLength(1));
        expect(decisions.single['originRegister'], 'lenny');
        expect(decisions.single['slug'], 'ci-policy');
        expect(decisions.single['surfaces'], ['.github/workflows/ci.yaml']);
      } finally {
        await sandbox.delete(recursive: true);
      }
    },
  );

  group('index over roster: surfaces', () {
    late Directory sandbox;
    late String org;
    late String app;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decisions-index-');
      org = p.join(sandbox.path, 'org', 'docs', 'decisions');
      app = p.join(sandbox.path, 'app', 'docs', 'decisions');
      _write(app, 'unrelated', surfaces: ['unrelated.txt']);
    });

    tearDown(() => sandbox.deleteSync(recursive: true));

    Future<List<String>> governing(String path) async {
      final decoded = await _runJson(['index', '--surface', path, org, app]);
      final decisions = (decoded['decisions'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(decoded['diagnostics'], isEmpty);
      return [
        for (final decision in decisions)
          '${decision['originRegister']}#${decision['slug']}',
      ];
    }

    test('a path is governed in every register, the origin included', () async {
      _write(org, 'roster-agents', surfaces: ['roster:AGENTS.md']);

      expect(await governing('app/AGENTS.md'), ['org#roster-agents']);
      expect(await governing('org/AGENTS.md'), ['org#roster-agents']);
      expect(await governing('app/lib/a.dart'), isEmpty);
    });

    test('a glob is read likewise, and a plain surface governs only in its '
        'origin', () async {
      _write(org, 'roster-docs', surfaces: ['roster:docs/**/*.md']);
      _write(org, 'plain-agents', surfaces: ['AGENTS.md']);

      expect(await governing('app/docs/x/y.md'), ['org#roster-docs']);
      expect(await governing('app/AGENTS.md'), isEmpty);
      expect(await governing('org/AGENTS.md'), ['org#plain-agents']);
    });
  });

  group('index over a register with a dangling local edge', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decisions-index-');
    });

    tearDown(() => sandbox.deleteSync(recursive: true));

    test('returns every readable entry and names the file with an unknown '
        'register key', () async {
      final register = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
      final broken = _write(register, 'broken-rule', unknownKey: 'odd-key');
      final source = _write(
        register,
        'amending-rule',
        title: 'Zebra crossings amend the long rule',
        updates: 'broken-rule',
      );
      _write(register, 'clean-rule');
      const keyMessage = 'unknown register keys: odd-key';
      const message =
          'authored reference "broken-rule" does not resolve: '
          '2026-01-01-broken-rule.md holds it and does not parse';

      final bare = await _runCli(['index', register]);

      expect(bare.code, 0);
      expect(bare.err, isEmpty);
      expect(const LineSplitter().convert(bare.out), [
        'decisions: 2',
        '- alpha#amending-rule [accepted]',
        '- alpha#clean-rule [accepted]',
        'diagnostics: 2',
        '- $source: [edge.dangling-local] $message',
        '- $broken: [entry.schema] $keyMessage',
      ]);

      // Lint also reports the fixture's unmatched surfaces, left out here.
      final linted = const DecisionLintService()
          .lint(registerPath: register, repoRoot: p.join(sandbox.path, 'alpha'))
          .diagnostics
          .where(
            (item) => const {
              DecisionLintRules.entrySchema,
              DecisionLintRules.edgeDanglingLocal,
            }.contains(item.ruleId),
          );
      expect(linted, hasLength(2));
      for (final item in linted) {
        expect(bare.out, contains('[${item.ruleId}] ${item.message}\n'));
      }

      final json = await _runCli(['index', '--json', register]);

      expect(json.code, 0);
      expect(json.err, isEmpty);
      final decoded = jsonDecode(json.out) as Map<String, dynamic>;
      final decisions = (decoded['decisions'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(decisions.map((decision) => decision['slug']), [
        'amending-rule',
        'clean-rule',
      ]);
      expect(decisions.first['edges'], [
        {
          'kind': 'updates',
          'reference': 'broken-rule',
          'resolution': 'dangling',
        },
      ]);
      expect(decoded['diagnostics'], [
        {'ruleId': 'edge.dangling-local', 'file': source, 'message': message},
        {'ruleId': 'entry.schema', 'file': broken, 'message': keyMessage},
      ]);
      expect(_indexSchema().validate(decoded).isValid, isTrue);
    });

    test('keeps the kind of a dangling obsoletes edge', () async {
      final register = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
      _write(register, 'source-rule', obsoletes: 'missing-local');

      final decoded = await _runJson(['index', register]);

      final decision = (decoded['decisions'] as List<dynamic>).single as Map;
      expect(decision['edges'], [
        {
          'kind': 'obsoletes',
          'reference': 'missing-local',
          'resolution': 'dangling',
        },
      ]);
    });

    test('reports an empty reference and lists no edge for it', () async {
      final register = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
      final source = _write(register, 'source-rule', updates: '""');

      final result = await _runCli(['index', '--json', register]);

      expect(result.code, 0);
      expect(result.err, isEmpty);
      final decoded = jsonDecode(result.out) as Map<String, dynamic>;
      expect(_indexSchema().validate(decoded).isValid, isTrue);
      final decision = (decoded['decisions'] as List<dynamic>).single as Map;
      expect(decision['slug'], 'source-rule');
      expect(decision['edges'], isEmpty);
      expect(decoded['diagnostics'], [
        {
          'ruleId': 'edge.dangling-local',
          'file': source,
          'message': 'authored reference "" does not resolve',
        },
      ]);
    });
  });

  group('index over a register with a slug over the limit', () {
    late Directory sandbox;
    late String register;
    late String overlong;

    const countMessage =
        '1 slug(s) over the limit of 80, read all the same: lint refuses them; '
        "--max-slug-length <n> names a register's own limit";

    setUp(() {
      expect(_overlongSlug, hasLength(81));
      sandbox = Directory.systemTemp.createTempSync('decisions-index-');
      register = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
      overlong = _write(register, _overlongSlug, surfaces: const ['README.md']);
      _write(
        register,
        'amending-rule',
        title: 'Zebra crossings amend the long rule',
        updates: _overlongSlug,
      );
      _write(register, 'clean-rule');
    });

    tearDown(() => sandbox.deleteSync(recursive: true));

    test(
      'lists the entry, resolves the edge to it and counts the slug once',
      () async {
        final result = await _runCli(['index', register]);

        expect(result.code, 0);
        expect(result.err, isEmpty);
        expect(const LineSplitter().convert(result.out), [
          'decisions: 3',
          '- alpha#$_overlongSlug [accepted]',
          '- alpha#amending-rule [accepted]',
          '- alpha#clean-rule [accepted]',
          'diagnostics: 1',
          '- $register: [slug.over-limit] $countMessage',
        ]);
        expect(result.out, isNot(contains('edge.dangling-local')));
        expect(File(overlong).existsSync(), isTrue);
      },
    );

    test('gives a schema-valid document with --json', () async {
      final result = await _runCli(['index', '--json', register]);

      expect(result.code, 0);
      expect(result.err, isEmpty);
      final decoded = jsonDecode(result.out) as Map<String, dynamic>;
      expect(_indexSchema().validate(decoded).isValid, isTrue);
      final decisions = (decoded['decisions'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(decisions.map((decision) => decision['slug']), [
        _overlongSlug,
        'amending-rule',
        'clean-rule',
      ]);
      expect(decisions[1]['edges'], [
        {
          'kind': 'updates',
          'reference': _overlongSlug,
          'resolution': 'resolved',
          'targetRegister': 'alpha',
          'targetSlug': _overlongSlug,
        },
      ]);
      expect(decoded['diagnostics'], [
        {
          'ruleId': 'slug.over-limit',
          'file': register,
          'message': countMessage,
        },
      ]);
    });

    test('finds the entry by the surface only it governs', () async {
      final decoded = await _runJson([
        'index',
        '--surface',
        'alpha/README.md',
        register,
      ]);

      expect(
        (decoded['decisions'] as List<dynamic>).map(
          (decision) => (decision as Map)['slug'],
        ),
        [_overlongSlug],
      );
    });
  });

  group('index over a register that cannot be read', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decisions-index-');
    });

    tearDown(() => sandbox.deleteSync(recursive: true));

    for (final MapEntry(key: name, value: arrange) in _unreadable.entries) {
      for (final flags in [
        const <String>[],
        const ['--json'],
      ]) {
        test(
          'refuses $name ${flags.isEmpty ? 'bare' : 'with --json'}',
          () async {
            final unreadable = arrange(sandbox.path);

            final result = await _runCli([
              'index',
              ...flags,
              ...unreadable.registers,
            ]);

            expect(result.code, 1);
            expect(result.out, isEmpty);
            expect(result.err, _refusalNaming(unreadable.names));
          },
        );
      }
    }
  });

  test('index help states the refusal contract', () async {
    final result = await _runCli(['index', '--help']);

    expect(result.code, 0);
    expect(result.err, isEmpty);
    expect(
      result.out.replaceAll(RegExp(r'\s+'), ' '),
      contains(
        'An entry whose slug is over the limit is read, and counted in one '
        'diagnostic.',
      ),
    );
    expect(
      result.out.replaceAll(RegExp(r'\s+'), ' '),
      contains(
        'Exits 1 with "error: <reason>" on stderr and nothing on stdout',
      ),
    );
  });
}

/// A kebab-case slug of 81 characters, one over the default limit.
final _overlongSlug = '${'a' * 40}-${'b' * 40}';

/// The published schema of the index's JSON document.
JsonSchema _indexSchema() => JsonSchema.create(
  jsonDecode(
    File('../../../schema/decision-index.schema.json').readAsStringSync(),
  ) as Map<String, Object?>,
);

/// Writes an accepted entry and returns its path.
String _write(
  String register,
  String slug, {
  String? title,
  int spec = 1,
  String? obsoletes,
  String? updates,
  String? legacyId,
  String? unknownKey,
  String date = '2026-01-01',
  List<String> surfaces = const ['lib/**'],
}) {
  final file = File(p.join(register, '$date-$slug.md'))
    ..createSync(recursive: true)
    ..writeAsStringSync('''
---
status: accepted
date: $date
decision-makers: [fixture]
register:
  spec: $spec
  slug: $slug
  surfaces: [${surfaces.map((surface) => '"$surface"').join(', ')}]
  obsoletes: [${obsoletes ?? ''}]
  updates: [${updates ?? ''}]
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: ${legacyId ?? 'null'}${unknownKey == null ? '' : '\n  $unknownKey: true'}
---

# ${title ?? slug}
''');
  return file.path;
}

/// A register no verb can read: its paths, and what the refusal must name.
typedef _Unreadable = ({List<String> registers, List<String> names});

/// Builds each unreadable register under a sandbox directory.
final _unreadable = <String, _Unreadable Function(String sandbox)>{
  'a duplicate reference': (sandbox) {
    final register = p.join(sandbox, 'alpha', 'docs', 'decisions');
    _write(register, 'first-rule', legacyId: 'A1');
    _write(register, 'second-rule', legacyId: 'A1');
    return (registers: [register], names: ['duplicate reference "A1"']);
  },
  'an unsupported spec': (sandbox) {
    final register = p.join(sandbox, 'alpha', 'docs', 'decisions');
    final file = _write(register, 'future-rule', spec: 2);
    return (
      registers: [register],
      names: [file, 'unsupported decision spec 2'],
    );
  },
  'a slug over the limit in two files': (sandbox) {
    final register = p.join(sandbox, 'alpha', 'docs', 'decisions');
    _write(register, _overlongSlug);
    _write(register, _overlongSlug, date: '2026-01-02');
    return (registers: [register], names: ['duplicate slug "$_overlongSlug"']);
  },
  'a slug over the limit under an unsupported spec': (sandbox) {
    final register = p.join(sandbox, 'alpha', 'docs', 'decisions');
    final file = _write(register, _overlongSlug, spec: 2);
    return (
      registers: [register],
      names: [file, 'unsupported decision spec 2'],
    );
  },
  'a missing directory': (sandbox) {
    final register = p.join(sandbox, 'alpha', 'docs', 'decisions');
    return (
      registers: [register],
      names: ['$register: no such register directory'],
    );
  },
  'a duplicate slug': (_) => (
    registers: ['test/fixtures/duplicate_register'],
    names: ['duplicate slug "repeat"'],
  ),
  'two registers of one origin name': (sandbox) {
    final registers = [
      for (final parent in ['one', 'two'])
        p.join(sandbox, parent, 'alpha', 'docs', 'decisions'),
    ];
    for (final register in registers) {
      _write(register, 'some-rule');
    }
    return (registers: registers, names: ['duplicate origin register "alpha"']);
  },
  'no inferable origin': (_) {
    final root = p.rootPrefix(p.current);
    return (
      registers: [root],
      names: ['cannot infer an origin register from "$root"'],
    );
  },
  'an entry that is not UTF-8': (sandbox) {
    final register = p.join(sandbox, 'alpha', 'docs', 'decisions');
    final file = _write(register, 'some-rule');
    File(file).writeAsBytesSync([0x2d, 0xff, 0xfe, 0xc3, 0x28]);
    return (registers: [register], names: ['$file: ', 'decode']);
  },
  'an entry without read permission': (sandbox) {
    final register = p.join(sandbox, 'alpha', 'docs', 'decisions');
    final file = _write(register, 'some-rule');
    expect(Process.runSync('chmod', ['000', file]).exitCode, 0);
    return (registers: [register], names: ['$file: Permission denied']);
  },
};

/// Matches one `error: ` line that holds every string of [names] and no
/// exception class name.
Matcher _refusalNaming(List<String> names) => allOf([
  startsWith('error: '),
  endsWith('\n'),
  predicate<String>((text) => '\n'.allMatches(text).length == 1, 'is one line'),
  isNot(contains('Exception')),
  for (final name in names) contains(name),
]);
