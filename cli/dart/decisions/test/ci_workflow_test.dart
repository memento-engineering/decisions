import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

/// The CI workflow, relative to the package root.
const _ciPath = '../../../.github/workflows/ci.yaml';

/// Runs [step]'s own script as GitHub runs a step that names no shell, with
/// a stand-in for `tool/generate_graph.sh` whose `--print-ref` runs
/// [standIn]. Returns the exit code and what the step wrote to
/// `$GITHUB_OUTPUT`.
Future<({int exitCode, String output})> _runPinStep(
  YamlMap step,
  String standIn,
) async {
  final temp = await Directory.systemTemp.createTemp('ci-workflow');
  addTearDown(() => temp.delete(recursive: true));
  final tool = File(p.join(temp.path, 'tool', 'generate_graph.sh'))
    ..createSync(recursive: true)
    ..writeAsStringSync(
      '#!/usr/bin/env bash\n'
      '[ "\${1:-}" = --print-ref ] || exit 2\n'
      '$standIn\n',
    );
  final chmod = await Process.run('chmod', ['+x', tool.path]);
  expect(chmod.exitCode, 0, reason: '${chmod.stderr}');
  final script = File(p.join(temp.path, 'step.sh'))
    ..writeAsStringSync(step['run'] as String);
  final output = File(p.join(temp.path, 'github_output'))..createSync();

  final result = await Process.run(
    'bash',
    ['-e', script.path],
    workingDirectory: temp.path,
    environment: {'GITHUB_OUTPUT': output.path},
  );
  return (exitCode: result.exitCode, output: output.readAsStringSync());
}

void main() {
  group('the verified_graph job reads the pinned dafny_dart commit', () {
    late List<YamlMap> steps;
    late YamlMap pin;

    setUp(() {
      final ci = loadYaml(File(_ciPath).readAsStringSync()) as YamlMap;
      final job = (ci['jobs'] as YamlMap)['verified_graph'] as YamlMap;
      steps = (job['steps'] as YamlList).cast<YamlMap>();
      pin = steps.singleWhere((step) => step['id'] == 'pin');
    });

    test('and fails with no ref written when the pin cannot be read', () async {
      // The helper models the default shell; either key could change what a
      // failure does.
      expect(pin.containsKey('shell'), isFalse);
      expect(pin.containsKey('continue-on-error'), isFalse);

      final result = await _runPinStep(pin, 'echo partial\nexit 7');
      expect(result.exitCode, isNot(0));
      expect(result.output, isEmpty);
    });

    test('and hands it to the toolchain cache key', () async {
      final commit = 'a' * 40;
      final result = await _runPinStep(pin, 'echo $commit\nexit 0');
      expect(result.exitCode, 0);
      expect(result.output, 'ref=$commit\n');

      final cache = steps.singleWhere(
        (step) => step['uses'] == 'actions/cache@v4',
      );
      expect(
        (cache['with'] as YamlMap)['key'],
        r'dafny-dart-toolchain-${{ runner.os }}-${{ runner.arch }}-${{ steps.pin.outputs.ref }}',
      );
    });
  });
}
