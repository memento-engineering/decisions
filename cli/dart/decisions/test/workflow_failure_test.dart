import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

/// The directory the guard reads, relative to the package root.
const _githubPath = '../../../.github';

/// The line that hid a failure in ci.yaml's `pin` step.
const _oldLine =
    r'echo "ref=$(tool/generate_graph.sh --print-ref)" >>"$GITHUB_OUTPUT"';

/// Every `.yaml` and `.yml` file under the `workflows` and `actions`
/// directories of the `.github` directory at [github].
List<String> _scriptFiles(String github) => [
  for (final directory in ['workflows', 'actions'])
    for (final entity in Directory(
      p.join(github, directory),
    ).listSync(recursive: true))
      if (entity is File &&
          const {'.yaml', '.yml'}.contains(p.extension(entity.path)))
        entity.path,
];

/// A command substitution, not the arithmetic `$((`, after `echo` or `printf`.
final _hiddenFailure = RegExp(r'\b(?:echo|printf)\b.*\$\((?!\()');

/// The lines of [document], the workflow or composite action parsed from
/// [file], that print a command's output from inside `echo` or `printf`.
///
/// `echo "ref=$(cmd)"` exits 0 when `cmd` fails, so the step passes with an
/// empty value. `ref="$(cmd)"` exits as `cmd` does, and `bash -e` stops there.
///
/// The rule is a line pattern, not a shell parser, and has no allowlist: a
/// script it reports is rewritten, even when that line is harmless.
List<String> _hiddenFailureProblems(String file, Object? document) {
  if (document is! Map) return const [];
  final jobs = document['jobs'];
  return [
    if (jobs is Map)
      for (final MapEntry(:key, :value) in jobs.entries)
        ..._stepProblems('$file: job $key', value),
    ..._stepProblems('$file: action ${document['name']}', document['runs']),
  ];
}

/// The problems in the `steps` of [owner], a job or an action's `runs`, each
/// starting with [place].
List<String> _stepProblems(String place, Object? owner) {
  final steps = owner is Map ? owner['steps'] : null;
  if (steps is! List) return const [];
  return [
    for (final step in steps)
      if (step case {'run': final String run})
        for (final line in run.replaceAll('\\\n', '').split('\n'))
          if (_hiddenFailure.hasMatch(line))
            '$place: `${line.trim()}` hides a failed command: '
                'assign the output to a variable on its own line first',
  ];
}

/// A workflow whose one job, `build`, runs [script].
Object? _workflow(String script) => {
  'name': 'example',
  'jobs': {
    'build': {
      'steps': [
        {'uses': 'actions/checkout@v4'},
        {'run': script},
      ],
    },
  },
};

void main() {
  group('the workflows and actions of this repository', () {
    test('hide no failed command inside echo or printf', () {
      final files = _scriptFiles(_githubPath);
      expect(files, isNotEmpty);
      expect([
        for (final file in files)
          ..._hiddenFailureProblems(
            file,
            loadYaml(File(file).readAsStringSync()),
          ),
      ], isEmpty);
    });

    test('are found by listing the two directories', () async {
      final temp = await Directory.systemTemp.createTemp('workflow-failure');
      addTearDown(() => temp.delete(recursive: true));
      final scripts = [
        p.join(temp.path, 'actions', 'one', 'action.yml'),
        p.join(temp.path, 'actions', 'two', 'action.yaml'),
        p.join(temp.path, 'workflows', 'a.yaml'),
        p.join(temp.path, 'workflows', 'b.yml'),
      ];
      for (final path in [
        ...scripts,
        p.join(temp.path, 'actions', 'one', 'README.md'),
        p.join(temp.path, 'dependabot.yml'),
      ]) {
        File(path).createSync(recursive: true);
      }
      expect(_scriptFiles(temp.path), unorderedEquals(scripts));
    });
  });

  group('the check reports', () {
    test('a workflow line that echoes a command substitution', () {
      final problems = _hiddenFailureProblems(
        'workflows/ci.yaml',
        _workflow('set -u\n$_oldLine\n'),
      );
      expect(problems, hasLength(1));
      expect(
        problems.single,
        allOf(
          contains('workflows/ci.yaml'),
          contains('job build'),
          contains(_oldLine),
          contains('assign the output to a variable on its own line first'),
        ),
      );
    });

    test('the same line in a composite action, by the name of the action', () {
      final problems = _hiddenFailureProblems('actions/pin/action.yml', {
        'name': 'read the pin',
        'runs': {
          'using': 'composite',
          'steps': [
            {'shell': 'bash', 'run': _oldLine},
          ],
        },
      });
      expect(problems, hasLength(1));
      expect(
        problems.single,
        allOf(
          contains('actions/pin/action.yml'),
          contains('action read the pin'),
          contains(_oldLine),
        ),
      );
    });

    test('every such line of every step and job of a parsed file', () {
      final document = loadYaml(r'''
jobs:
  first:
    steps:
      - run: |
          echo "a=$(one)"
          echo safe
          echo "b=$(two)"
      - run: echo "c=$(three)"
  second:
    steps:
      - run: echo "d=$(four)"
''');
      expect(_hiddenFailureProblems('ci.yaml', document), [
        contains(r'job first: `echo "a=$(one)"`'),
        contains(r'job first: `echo "b=$(two)"`'),
        contains(r'job first: `echo "c=$(three)"`'),
        contains(r'job second: `echo "d=$(four)"`'),
      ]);
    });

    for (final (name, script) in [
      ('the same line with printf', _oldLine.replaceFirst('echo', 'printf')),
      ('an echo continued onto the substitution', 'echo a \\\n  "\$(cmd)"\n'),
    ]) {
      test(name, () {
        expect(
          _hiddenFailureProblems('ci.yaml', _workflow(script)),
          hasLength(1),
        );
      });
    }
  });

  group('the check passes', () {
    for (final (name, script) in [
      (
        'an assignment that a later line echoes',
        'ref="\$(cmd)"\necho "ref=\$ref"\n',
      ),
      ('an echo of a parameter expansion', r'echo "version=${VERSION}"'),
      ('an echo of arithmetic', r'echo "$((1 + 1))"'),
      (
        'a single-quoted printf of Markdown backticks',
        r"""printf 'set `version = "%s"`\n' "$VERSION" """,
      ),
    ]) {
      test(name, () {
        expect(_hiddenFailureProblems('ci.yaml', _workflow(script)), isEmpty);
      });
    }

    test('documents, jobs and actions that hold no script', () {
      for (final document in [
        null,
        'text',
        {
          'jobs': {
            'reused': {'uses': './.github/workflows/other.yaml'},
          },
        },
        {
          'name': 'a node action',
          'runs': {'using': 'node20', 'main': 'index.js'},
        },
      ]) {
        expect(_hiddenFailureProblems('ci.yaml', document), isEmpty);
      }
    });
  });

  group("ci.yaml's pin step", () {
    /// Runs the step's script beside a tool/generate_graph.sh that holds
    /// [standIn]; returns its exit code and what it wrote to GITHUB_OUTPUT.
    Future<(int, String)> runPin(String standIn) async {
      final path = p.join(_githubPath, 'workflows', 'ci.yaml');
      final ci = loadYaml(File(path).readAsStringSync()) as Map;
      final job = (ci['jobs'] as Map)['verified_graph'] as Map;
      final pin = (job['steps'] as List)
          .cast<Map<Object?, Object?>>()
          .singleWhere((step) => step['id'] == 'pin');

      final temp = await Directory.systemTemp.createTemp('pin-step');
      addTearDown(() => temp.delete(recursive: true));
      final tool = File(p.join(temp.path, 'tool', 'generate_graph.sh'))
        ..createSync(recursive: true)
        ..writeAsStringSync('#!/bin/sh\n$standIn\n');
      await Process.run('chmod', ['+x', tool.path]);
      final output = File(p.join(temp.path, 'github_output'))..createSync();

      final result = await Process.run(
        'bash',
        ['-e', '-c', pin['run'] as String],
        workingDirectory: temp.path,
        environment: {'GITHUB_OUTPUT': output.path},
      );
      return (result.exitCode, output.readAsStringSync());
    }

    test('fails and writes no ref when the ref cannot be read', () async {
      final (exitCode, output) = await runPin('exit 1');
      expect(exitCode, isNot(0));
      expect(output, isEmpty);
    });

    test('writes the commit that --print-ref prints', () async {
      final commit = '0123456789' * 4;
      final (exitCode, output) = await runPin(
        '[ "\$*" = --print-ref ] || exit 2\necho $commit',
      );
      expect(exitCode, 0);
      expect(output, 'ref=$commit\n');
    });
  });
}
