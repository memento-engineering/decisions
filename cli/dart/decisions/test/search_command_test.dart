import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:decisions/decisions.dart';
import 'package:decisions/src/register_read.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _orgRegister =
    'test/fixtures/search_registers/memento-engineering/docs/decisions';
const _malformedRegister =
    'test/fixtures/index_registers/malformed_repo/docs/decisions';

void main() {
  test('bare command searches one register without a station', () async {
    final localDocs = Directory('docs');
    try {
      final register = p.join(localDocs.path, 'decisions');
      Directory(register).createSync(recursive: true);
      _writeEntry(register);

      final output = StringBuffer();
      final runner = CommandRunner<int>('decisions', 'fixture')
        ..addCommand(DecisionSearchCommand(output: output));

      expect(await runner.run(<String>['search', 'publish', 'release']), 0);
      expect(output.toString(), contains('decisions#publish-policy'));
      expect(output.toString(), contains('[accepted] 2026-04-01'));
      expect(output.toString(), contains('title: Publish release artifacts'));
    } finally {
      if (localDocs.existsSync()) localDocs.deleteSync(recursive: true);
    }
  });

  test('json lines carry schema-valid bounded hit objects', () async {
    final output = StringBuffer();
    final errors = StringBuffer();
    final runner = CommandRunner<int>('decisions', 'fixture')
      ..addCommand(
        DecisionSearchCommand(
          registerPaths: () => const <String>[_orgRegister],
          output: output,
          error: errors,
        ),
      );

    expect(
      await runner.run(<String>['search', '--json', 'publish', 'prerelease']),
      0,
    );
    final hits = const LineSplitter()
        .convert(output.toString())
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .toList(growable: false);
    final schema = JsonSchema.create(
      jsonDecode(
        File('../../../schema/decision-search-hit.schema.json')
            .readAsStringSync(),
      ) as Map<String, Object?>,
    );

    expect(hits, hasLength(2));
    expect(errors.toString(), isEmpty);
    for (final hit in hits) {
      expect(schema.validate(hit).isValid, isTrue);
      expect(hit.keys, <String>[
        'spec',
        'slug',
        'register',
        'path',
        'status',
        'date',
        'field',
        'snippet',
      ]);
      expect((hit['snippet'] as String).length, lessThanOrEqualTo(160));
      expect(hit['snippet'], isNot(anyOf(contains('\n'), contains('\r'))));
    }
  });

  test('invalid search inputs are refused without output', () async {
    var resolverCalls = 0;

    Future<void> expectRefused(List<String> arguments) async {
      final output = StringBuffer();
      final runner = CommandRunner<int>('decisions', 'fixture')
        ..addCommand(
          DecisionSearchCommand(
            registerPaths: () {
              resolverCalls++;
              return const <String>[_orgRegister];
            },
            output: output,
            error: StringBuffer(),
          ),
        );
      await expectLater(
        runner.run(<String>['search', ...arguments]),
        throwsA(isA<UsageException>()),
      );
      expect(output.toString(), isEmpty);
    }

    await expectRefused(const <String>[]);
    await expectRefused(const <String>['--date-from', '2026-02-30', 'policy']);
    await expectRefused(const <String>[
      '--date-from',
      '2026-04-02',
      '--date-through',
      '2026-04-01',
      'policy',
    ]);
    expect(resolverCalls, 0);

    final output = StringBuffer();
    final emptyRunner = CommandRunner<int>('decisions', 'fixture')
      ..addCommand(
        DecisionSearchCommand(
          registerPaths: () {
            resolverCalls++;
            return const <String>[];
          },
          output: output,
          error: StringBuffer(),
        ),
      );
    await expectLater(
      emptyRunner.run(<String>['search', 'policy']),
      throwsA(
        isA<UsageException>().having(
          (error) => error.message,
          'message',
          contains('at least one register directory is required'),
        ),
      ),
    );
    expect(resolverCalls, 1);
    expect(output.toString(), isEmpty);
  });

  test('a search usage error exits 64 with usage on stderr', () async {
    final result = await _runCli(['search'], const [_orgRegister]);

    expect(result.code, 64);
    expect(result.out, isEmpty);
    expect(result.err, startsWith('a search query is required\n\n'));
    expect(result.err, contains('Usage: decisions search'));
  });

  test(
    'human output distinguishes a clean miss from incomplete coverage',
    () async {
      final cleanOutput = StringBuffer();
      final cleanErrors = StringBuffer();
      final cleanRunner = CommandRunner<int>('decisions', 'fixture')
        ..addCommand(
          DecisionSearchCommand(
            registerPaths: () => const <String>[_orgRegister],
            output: cleanOutput,
            error: cleanErrors,
          ),
        );
      expect(await cleanRunner.run(<String>['search', 'no-such-term']), 0);
      expect(cleanOutput.toString(), contains('0 hit(s) across 1 register(s)'));
      expect(cleanErrors.toString(), isEmpty);

      final incompleteOutput = StringBuffer();
      final incompleteErrors = StringBuffer();
      final incompleteRunner = CommandRunner<int>('decisions', 'fixture')
        ..addCommand(
          DecisionSearchCommand(
            registerPaths: () => const <String>[_malformedRegister],
            output: incompleteOutput,
            error: incompleteErrors,
          ),
        );
      expect(await incompleteRunner.run(<String>['search', 'no-such-term']), 0);
      expect(incompleteOutput.toString(), contains('0 hit(s)'));
      expect(incompleteErrors.toString(), contains('[entry.schema]'));
    },
  );

  group('search over a register with a dangling local edge', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decisions-search-');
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

      final result = await _runCli(['search', 'zebra'], [register]);

      expect(result.code, 0);
      expect(result.out, contains('alpha#amending-rule [accepted]'));
      expect(result.out, contains('1 hit(s) across 1 register(s)'));
      expect(const LineSplitter().convert(result.err), [
        '$source: [edge.dangling-local] authored reference "broken-rule" '
            'does not resolve: 2026-01-01-broken-rule.md holds it and does '
            'not parse',
        '$broken: [entry.schema] unknown register keys: odd-key',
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
        expect(result.err, contains('[${item.ruleId}] ${item.message}\n'));
      }
    });

    test('finds the source entry and names the limit and the unparsed file', () async {
      expect(_overlongSlug, hasLength(81));
      final register = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
      final overlong = _write(register, _overlongSlug);
      final source = _write(
        register,
        'amending-rule',
        title: 'Zebra crossings amend the long rule',
        updates: _overlongSlug,
      );
      _write(register, 'clean-rule');

      final result = await _runCli(['search', 'zebra'], [register]);

      expect(result.code, 0);
      expect(result.out, contains('alpha#amending-rule [accepted]'));
      expect(result.out, contains('1 hit(s) across 1 register(s)'));
      expect(result.out, isNot(contains('[entry.schema]')));
      expect(result.out, isNot(contains('[edge.dangling-local]')));
      expect(const LineSplitter().convert(result.err), [
        '$overlong: [entry.schema] invalid `slug`: '
            '81 characters, over the limit of 80; '
            '--max-slug-length <n> reads a register with longer slugs',
        '$source: [edge.dangling-local] authored reference "$_overlongSlug" '
            'does not resolve: 2026-01-01-$_overlongSlug.md holds it and does '
            'not parse',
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
        expect(result.err, contains('[${item.ruleId}] ${item.message}\n'));
      }
    });
  });

  group('search over a register that cannot be read', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decisions-search-');
    });

    tearDown(() => sandbox.deleteSync(recursive: true));

    for (final MapEntry(key: name, value: arrange) in _unreadable.entries) {
      test('refuses $name', () async {
        final unreadable = arrange(sandbox.path);

        final result = await _runCli(['search', 'rule'], unreadable.registers);

        expect(result.code, 1);
        expect(result.out, isEmpty);
        expect(result.err, _refusalNaming(unreadable.names));
      });
    }
  });

  test('a file-system refusal names what the exception holds', () {
    const denied = OSError('Permission denied', 13);
    for (final (exception, line) in const [
      (
        FileSystemException('Cannot open file', 'a.md', denied),
        'error: a.md: Permission denied\n',
      ),
      (
        FileSystemException('Cannot open file', null, denied),
        'error: Permission denied\n',
      ),
      (
        FileSystemException('Cannot open file', 'a.md'),
        'error: a.md: Cannot open file\n',
      ),
      (FileSystemException('Cannot open file'), 'error: Cannot open file\n'),
    ]) {
      final error = StringBuffer();

      expect(readOrRefuse<Object>(error, () => throw exception), isNull);
      expect(error.toString(), line);
    }
  });

  test('search help states the refusal contract', () async {
    final result = await _runCli(['search', '--help'], const []);

    expect(result.code, 0);
    expect(result.err, isEmpty);
    expect(
      result.out.replaceAll(RegExp(r'\s+'), ' '),
      contains(
        'Exits 1 with "error: <reason>" on stderr and nothing on stdout',
      ),
    );
  });
}

void _writeEntry(String register) {
  File(p.join(register, '2026-04-01-publish-policy.md')).writeAsStringSync('''
---
status: accepted
date: 2026-04-01
decision-makers: [fixture]
register:
  spec: 1
  slug: publish-policy
  surfaces: ["lib/**"]
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# Publish release artifacts
''');
}

/// Runs `decisions` over [registers] through the executable's own runner,
/// capturing both sinks.
Future<({int code, String out, String err})> _runCli(
  List<String> arguments,
  List<String> registers,
) async {
  final output = StringBuffer();
  final error = StringBuffer();
  final code = await DecisionsCommandRunner(
    registerPaths: () => registers,
    output: output,
    error: error,
  ).run(arguments);
  return (code: code, out: output.toString(), err: error.toString());
}

/// A kebab-case slug of 81 characters, one over the default limit.
final _overlongSlug = '${'a' * 40}-${'b' * 40}';

/// Writes an accepted entry and returns its path.
String _write(
  String register,
  String slug, {
  String? title,
  int spec = 1,
  String? updates,
  String? legacyId,
  String? unknownKey,
}) {
  final file = File(p.join(register, '2026-01-01-$slug.md'))
    ..createSync(recursive: true)
    ..writeAsStringSync('''
---
status: accepted
date: 2026-01-01
decision-makers: [fixture]
register:
  spec: $spec
  slug: $slug
  surfaces: ["lib/**"]
  obsoletes: []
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
