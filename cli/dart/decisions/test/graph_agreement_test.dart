/// The DecisionGraph once written by hand (`support/reference_graph.dart`), the
/// graph generated from its Dafny spec (`lib/src/decision_graph.g.dart`) and the
/// DecisionGraph now over that code give the same answers.
///
/// Environment:
///
/// - `DECISIONS_AGREEMENT_REGISTERS`: colon-separated register directories to
///   compare over as well.
/// - `DECISIONS_AGREEMENT_GRAPHS`: how many random graphs of 0 to 30 entries
///   (default 300).
/// - `DECISIONS_AGREEMENT_LARGE`: how many random graphs of 200 to 300 entries
///   (default none, because the verified cycle check takes seconds on each).
library;

import 'dart:io';
import 'dart:math';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/graph_agreement.dart';

const _selfHostedRegister = '../../../docs/decisions';
const _fixtures = 'test/fixtures';
const _defaultGraphs = 300;
const _anySlugLength = 1000;

/// The seed of random graph `i` is this plus `i`, so one graph can be made
/// again from its seed alone.
const _smallSeed = 1000000;
const _largeSeed = 2000000;

void main() {
  final environment = Platform.environment;

  group('agreement over the repository registers', () {
    final directories = [
      _selfHostedRegister,
      for (final directory in [
        Directory(_fixtures),
        ...Directory(_fixtures)
            .listSync(recursive: true)
            .whereType<Directory>(),
      ])
        if (directory.listSync().whereType<File>().any(
          (file) => isDecisionEntryFile(file.path),
        ))
          directory.path,
    ]..sort();

    final tally = Tally();
    for (final directory in directories) {
      test(directory, () => _compareRegister(directory, tally));
    }
    tearDownAll(() => _report('repository registers', tally));
  });

  final named = environment['DECISIONS_AGREEMENT_REGISTERS'] ?? '';
  group(
    'agreement over real registers',
    () {
      final tally = Tally();
      for (final directory in named.split(':').where((d) => d.isNotEmpty)) {
        test(directory, () => _compareRegister(directory, tally));
      }
      tearDownAll(() => _report('real registers', tally));
    },
    skip: named.isEmpty
        ? 'set DECISIONS_AGREEMENT_REGISTERS to colon-separated register '
              'directories'
        : null,
  );

  group('agreement over random graphs', () {
    final count = int.parse(
      environment['DECISIONS_AGREEMENT_GRAPHS'] ?? '$_defaultGraphs',
    );
    final large = int.parse(environment['DECISIONS_AGREEMENT_LARGE'] ?? '0');

    test('$count graphs of 0 to 30 entries', () {
      final tally = Tally();
      final clock = Stopwatch()..start();
      for (var i = 0; i < count; i++) {
        _compareRandom(_smallSeed + i, tally, (random) => random.nextInt(31));
      }
      _report('random graphs in ${clock.elapsed}', tally);

      // The generator must keep reaching every case, or agreement says little.
      if (count >= _defaultGraphs) {
        expect(
          tally.cases.keys,
          containsAll(<String>[
            'built',
            'DuplicateSlug',
            'DuplicateReference',
            'UnresolvedReference',
            'onUnresolved called',
            'pending crossRegister',
            'pending unresolved',
            'cycle of 1',
            'cycle of 2',
            'cycle of 3',
            'cycle of 4 or more',
            'force: binding',
            'force: superseded',
            'force: vacated',
            'force: rejected',
            'force: unsupported status',
          ]),
        );
      }
    }, timeout: Timeout.none);

    test(
      '$large graphs of 200 to 300 entries',
      () {
        final tally = Tally();
        final clock = Stopwatch()..start();
        for (var i = 0; i < large; i++) {
          _compareRandom(
            _largeSeed + i,
            tally,
            (random) => 200 + random.nextInt(101),
          );
        }
        _report('large random graphs in ${clock.elapsed}', tally);
      },
      skip: large == 0 ? 'set DECISIONS_AGREEMENT_LARGE to run these' : null,
      timeout: Timeout.none,
    );
  });
}

void _compareRandom(int seed, Tally tally, int Function(Random) size) {
  final random = Random(seed);
  final difference = findDisagreement(
    randomRegister(random, size(random)),
    tally,
  );
  if (difference != null) fail('seed $seed: $difference');
}

/// Compares over the register at [directory], reading it as far as it parses:
/// an entry that does not parse reaches neither graph.
void _compareRegister(String directory, Tally tally) {
  final unparsed = <DecisionParseException>[];
  // The slug limit is a register's own setting and the graph does not read it,
  // so the longest of slugs is let through to be compared.
  final entries = readRegister(
    directory,
    maxSlugLength: _anySlugLength,
    onParseError: unparsed.add,
  );
  final difference = findDisagreement(entries, Tally());
  if (difference != null) fail('$directory: $difference');
  final summary = compareGraphs(entries, tally);
  _write(
    '${p.normalize(directory)}: entries ${summary.entries}, '
    'unparsed files ${unparsed.length}, edges ${summary.edges}, '
    'pending edges ${summary.pendingEdges}, cycles ${summary.cycles} '
    '(${summary.entriesOnCycles} entries), '
    'default construction: ${summary.construction}, agreed',
  );
}

void _report(String title, Tally tally) {
  final cases = [
    for (final name in tally.cases.keys.toList()..sort())
      '$name ${tally.cases[name]}',
  ];
  _write(
    '$title: ${tally.graphs} graphs, ${tally.entries} entries, '
    '${tally.observables} observables compared; ${cases.join(', ')}',
  );
}

void _write(String line) => stdout.writeln(line);
