import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:decisions/decisions.dart';
import 'package:json_schema/json_schema.dart';
import 'package:test/test.dart';

final class FakeDecisionLinter implements DecisionLinter {
  FakeDecisionLinter(this.result);

  final DecisionLintResult result;
  String? registerPath;
  String? repoRoot;

  @override
  DecisionLintResult lint({
    required String registerPath,
    required String repoRoot,
  }) {
    this.registerPath = registerPath;
    this.repoRoot = repoRoot;
    return result;
  }
}

final class FakeDecisionMutator implements DecisionMutator {
  final calls = <String>[];

  /// When set, every operation records its call and then refuses with this.
  String? refusal;

  void _record(String call) {
    calls.add(call);
    if (refusal case final message?) throw DecisionMutationException(message);
  }

  @override
  void obsolete({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  }) {
    _record('obsolete|$registerPath|$repoRoot|$target|$successor');
  }

  @override
  bool update({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  }) {
    _record('update|$registerPath|$repoRoot|$target|$successor');
    return true;
  }

  @override
  void vacate({
    required String registerPath,
    required String repoRoot,
    required String target,
    required String successor,
  }) {
    _record('vacate|$registerPath|$repoRoot|$target|$successor');
  }
}

void main() {
  test('index --json is declared as lint --json', () {
    final commands = DecisionsCommandRunner(
      output: StringBuffer(),
      error: StringBuffer(),
    ).commands;
    final index = commands['index']!.argParser.options;
    final lint = commands['lint']!.argParser.options['json']!;
    final json = index['json']!;

    expect(json.name, lint.name);
    expect(json.negatable, lint.negatable);
    expect(json.negatable, isFalse);
    expect(json.abbr, lint.abbr);
    expect(json.abbr, isNull);
    expect(json.help, lint.help);
    expect(json.help, 'Emit the schema-versioned JSON result.');
    expect(index.containsKey('human'), isFalse);
  });

  test('docket --json is declared as lint --json', () {
    final commands = DecisionsCommandRunner(
      output: StringBuffer(),
      error: StringBuffer(),
    ).commands;
    final lint = commands['lint']!.argParser.options['json']!;
    final json = commands['docket']!.argParser.options['json']!;

    expect(json.name, lint.name);
    expect(json.negatable, lint.negatable);
    expect(json.negatable, isFalse);
    expect(json.abbr, lint.abbr);
    expect(json.abbr, isNull);
    expect(json.help, lint.help);
    expect(json.help, 'Emit the schema-versioned JSON result.');
  });

  test(
    'decisions command installs index and search with one lazy resolver',
    () async {
      var calls = 0;
      final output = StringBuffer();
      final command = DecisionsCommand(
        registerPaths: () {
          calls++;
          return const <String>[
            'test/fixtures/search_registers/memento-engineering/docs/decisions',
          ];
        },
        output: output,
        error: StringBuffer(),
      );
      final runner = CommandRunner<int>('station', 'fixture')
        ..addCommand(command);

      expect(calls, 0);
      expect(
        command.subcommands.keys,
        containsAll(<String>['index', 'search']),
      );
      expect(
        await runner.run(<String>[
          'decisions',
          'search',
          '--json',
          'prerelease',
        ]),
        0,
      );
      expect(calls, 1);
      expect(output.toString(), contains('memento-engineering'));
    },
  );

  test('json output validates against its schema', () async {
    final output = StringBuffer();
    final runner = CommandRunner<int>('station', 'fixture')
      ..addCommand(
        DecisionsCommand(linter: const DecisionLintService(), output: output),
      );

    final code = await runner.run(<String>[
      'decisions',
      'lint',
      'test/fixtures/dangling_register',
      '--repo-root',
      '.',
      '--json',
    ]);
    final Object? decoded = jsonDecode(output.toString());
    final Object? schemaDocument = jsonDecode(
      File('../../../schema/lint-result.schema.json').readAsStringSync(),
    );
    final schema = JsonSchema.create(schemaDocument as Map<String, Object?>);

    expect(code, 1);
    expect(schema.validate(decoded).isValid, isTrue);
    expect(
      (decoded as Map<String, Object?>).keys,
      unorderedEquals(<String>[
        'schemaVersion',
        'register',
        'valid',
        'diagnostics',
      ]),
    );
  });

  test('decisions command composes and returns gating exit codes', () async {
    final cleanRunner = CommandRunner<int>('station', 'fixture')
      ..addCommand(
        DecisionsCommand(
          linter: const DecisionLintService(),
          output: StringBuffer(),
        ),
      );
    expect(
      await cleanRunner.run(<String>[
        'decisions',
        'lint',
        '../../../docs/decisions',
        '--repo-root',
        '../../..',
        '--json',
      ]),
      0,
    );

    final clean = DecisionLintResult(
      register: 'docs/decisions',
      diagnostics: const <DecisionLintDiagnostic>[],
    );
    final fake = FakeDecisionLinter(clean);
    final output = StringBuffer();
    final runner = CommandRunner<int>('station', 'fixture')
      ..addCommand(DecisionsCommand(linter: fake, output: output));

    final cleanCode = await runner.run(<String>[
      'decisions',
      'lint',
      'register-path',
      '--repo-root',
      'repo-path',
      '--json',
    ]);
    expect(cleanCode, 0);
    expect(fake.registerPath, 'register-path');
    expect(fake.repoRoot, 'repo-path');
    expect(output.toString(), startsWith('{'));

    final invalidOutput = StringBuffer();
    final invalidRunner = CommandRunner<int>('station', 'fixture')
      ..addCommand(
        DecisionsCommand(
          linter: FakeDecisionLinter(
            DecisionLintResult(
              register: 'register-path',
              diagnostics: const <DecisionLintDiagnostic>[
                DecisionLintDiagnostic(
                  ruleId: DecisionLintRules.statusProposed,
                  file: 'entry.md',
                  message: 'this profile never uses proposed',
                ),
              ],
            ),
          ),
          output: invalidOutput,
        ),
      );
    expect(
      await invalidRunner.run(<String>['decisions', 'lint', 'register-path']),
      1,
    );
  });

  test('force commands delegate exact arguments and return zero', () async {
    final fake = FakeDecisionMutator();
    final output = StringBuffer();
    final error = StringBuffer();
    final runner = CommandRunner<int>('station', 'fixture')
      ..addCommand(
        DecisionsCommand(mutator: fake, output: output, error: error),
      );

    expect(
      await runner.run(<String>[
        'decisions',
        'obsolete',
        'old-rule',
        '--by',
        'replacement',
        '--register',
        'register-path',
        '--repo-root',
        'repo-path',
      ]),
      0,
    );
    expect(
      await runner.run(<String>[
        'decisions',
        'update',
        'base-rule',
        '--by',
        'amendment',
        '--register',
        'register-path',
        '--repo-root',
        'repo-path',
      ]),
      0,
    );
    expect(
      await runner.run(<String>[
        'decisions',
        'vacate',
        'withdrawn-rule',
        '--successor',
        'no-rule-governs',
        '--register',
        'register-path',
        '--repo-root',
        'repo-path',
      ]),
      0,
    );
    expect(fake.calls, [
      'obsolete|register-path|repo-path|old-rule|replacement',
      'update|register-path|repo-path|base-rule|amendment',
      'vacate|register-path|repo-path|withdrawn-rule|no-rule-governs',
    ]);
    expect(
      output.toString(),
      'obsolete old-rule: clean\n'
      'update base-rule: clean\n'
      'vacate withdrawn-rule: clean\n',
    );
    expect(error.toString(), isEmpty);
  });

  group('force commands report refusals on stderr only', () {
    const successorOption = {
      'obsolete': '--by',
      'update': '--by',
      'vacate': '--successor',
    };

    for (final MapEntry(key: verb, value: option) in successorOption.entries) {
      test(
        '$verb: a refused mutation exits 1 with the reason on stderr',
        () async {
          final fake = FakeDecisionMutator()
            ..refusal = 'successor is not clean';
          final output = StringBuffer();
          final error = StringBuffer();
          final runner = CommandRunner<int>('station', 'fixture')
            ..addCommand(
              DecisionsCommand(mutator: fake, output: output, error: error),
            );

          final code = await runner.run([
            'decisions',
            verb,
            'target',
            option,
            'successor',
          ]);

          expect(code, 1);
          expect(fake.calls, hasLength(1));
          expect(output.toString(), isEmpty);
          expect(error.toString(), 'error: successor is not clean\n');
        },
      );

      test('$verb: a missing target or successor exits 1 on stderr', () async {
        final fake = FakeDecisionMutator();
        final output = StringBuffer();
        final error = StringBuffer();
        final runner = CommandRunner<int>('station', 'fixture')
          ..addCommand(
            DecisionsCommand(mutator: fake, output: output, error: error),
          );

        expect(await runner.run(['decisions', verb, option, 'successor']), 1);
        expect(await runner.run(['decisions', verb, 'target']), 1);

        expect(fake.calls, isEmpty);
        expect(output.toString(), isEmpty);
        expect(
          error.toString(),
          'error: expected exactly one target slug\n'
          'error: $option requires a successor slug\n',
        );
      });
    }
  });

  test('the standalone runner routes force refusals to stderr', () async {
    final fake = FakeDecisionMutator()..refusal = 'no such entry';
    final output = StringBuffer();
    final error = StringBuffer();
    final runner = DecisionsCommandRunner(
      mutator: fake,
      output: output,
      error: error,
    );

    expect(await runner.run(['update', 'target', '--by', 'successor']), 1);
    expect(output.toString(), isEmpty);
    expect(error.toString(), 'error: no such entry\n');
  });

  test('force --help states where results and refusals go', () async {
    final output = StringBuffer();
    final runner = DecisionsCommandRunner(
      output: output,
      error: StringBuffer(),
    );

    for (final verb in ['obsolete', 'update', 'vacate']) {
      output.clear();
      expect(await runner.run([verb, '--help']), 0);
      final help = output.toString().replaceAll('\n', ' ');
      expect(help, contains('"$verb <slug>: clean" on stdout'));
      expect(help, contains('with the reason on stderr'));
      expect(help, contains('a missing target or --'));
      expect(help, contains('is a refusal, not a usage error'));
      final cuts = stringContainsInOrder([
        'title and body are replaced by a stub naming the successor',
        'text must be committed at HEAD first',
      ]);
      expect(help, verb == 'update' ? isNot(cuts) : cuts);
    }
  });

  test('force --help states what becomes of pending edges', () async {
    final output = StringBuffer();
    final runner = DecisionsCommandRunner(
      output: output,
      error: StringBuffer(),
    );
    const paragraphs = {
      'obsolete':
          'Pending amendments of the target are written into its updated-by '
          'too.',
      'update':
          'A pending replacement of the target stays pending. When the target '
          'is out of force and its updated-by already names the successor, '
          'prints that, exits 0 and writes nothing.',
      'vacate':
          'Pending amendments of the target are written into its updated-by '
          'too. An entry that another one obsoletes is refused: "decisions '
          'obsolete" settles it.',
    };

    for (final MapEntry(key: verb, value: paragraph) in paragraphs.entries) {
      output.clear();
      expect(await runner.run([verb, '--help']), 0);
      expect(output.toString().replaceAll('\n', ' '), contains(paragraph));
    }
  });

  test('obsolete --help names the clause map refusal', () async {
    final output = StringBuffer();
    final runner = DecisionsCommandRunner(
      output: output,
      error: StringBuffer(),
    );
    final refusal = stringContainsInOrder([
      'A successor with a "## Clause map" must have a row for every clause',
      'of the target and of its amendments in force',
    ]);

    for (final verb in ['obsolete', 'update', 'vacate']) {
      output.clear();
      expect(await runner.run([verb, '--help']), 0);
      final help = output.toString().replaceAll('\n', ' ');
      expect(help, verb == 'obsolete' ? refusal : isNot(refusal));
    }
  });
}
