import 'dart:convert';
import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/committed_text.dart';

/// The one sentence every fixture's authored text holds.
const _authoredText = 'Do the thing the old way.';

void main() {
  late Directory root;
  late Directory register;
  late StringBuffer output;
  late StringBuffer error;

  setUp(() {
    root = Directory(
      p.join(
        Directory.systemTemp.createTempSync('decisions-prune-').path,
        'alpha',
      ),
    );
    register = Directory(p.join(root.path, 'docs', 'decisions'))
      ..createSync(recursive: true);
    File(p.join(root.path, 'lib', 'fixture.dart'))
      ..createSync(recursive: true)
      ..writeAsStringSync('final class Fixture {}\n');
    initRepository(root);
    output = StringBuffer();
    error = StringBuffer();
  });

  tearDown(() => root.parent.deleteSync(recursive: true));

  /// Runs `decisions prune` with [args] over the fixture register.
  Future<int> prune(List<String> args) {
    output.clear();
    error.clear();
    return DecisionsCommandRunner(output: output, error: error).run([
      'prune',
      ...args,
      '--register',
      register.path,
      '--repo-root',
      root.path,
    ]);
  }

  File write(
    String slug, {
    required int day,
    String status = 'accepted',
    List<String> obsoletes = const [],
    String? obsoletedBy,
    String surface = 'lib/**',
  }) => _writeEntry(
    register,
    slug,
    day: day,
    status: status,
    obsoletes: obsoletes,
    obsoletedBy: obsoletedBy,
    surface: surface,
  );

  /// `old-rule`, superseded by the accepted `new-rule`.
  File writeSuperseded() {
    write('new-rule', day: 2, obsoletes: const ['old-rule']);
    return write(
      'old-rule',
      day: 1,
      status: 'superseded by new-rule',
      obsoletedBy: 'new-rule',
    );
  }

  File writeRejected() => write('rejected-rule', day: 3, status: 'rejected');

  File writeVacated() => write('vacated-rule', day: 4, status: 'deprecated');

  /// The lint findings of the fixture register, as file name and rule id.
  List<(String, String)> lint() => [
    for (final item
        in const DecisionLintService()
            .lint(registerPath: register.path, repoRoot: root.path)
            .diagnostics)
      (p.basename(item.file), item.ruleId),
  ];

  /// Expects `prune` with [args] to refuse with [reason], changing nothing.
  Future<void> expectRefused(List<String> args, Object reason) async {
    final before = _bytes(register);

    expect(await prune(args), 1);

    expect(output.toString(), isEmpty);
    expect(error.toString(), startsWith('error: '));
    expect(error.toString(), reason is String ? contains(reason) : reason);
    expect(_bytes(register), before);
  }

  /// Expects [file] to hold [frontMatter] and the stub of its own status.
  void expectCut(File file, {required String frontMatter}) {
    final entry = parseEntry(file.path);
    expect(isRetiredStub(entry), isTrue, reason: entry.body);
    expect(file.readAsStringSync(), startsWith('$frontMatter\n# Retired: '));
    expect(file.readAsStringSync(), isNot(contains(_authoredText)));
  }

  group('prune <slug>', () {
    test('cuts a superseded entry', () async {
      final target = writeSuperseded();
      commitAll(root);
      final frontMatter = _frontMatter(target);

      expect(await prune(['old-rule']), 0, reason: error.toString());

      expect(output.toString(), 'prune old-rule: cut\n');
      expect(error.toString(), isEmpty);
      expectCut(target, frontMatter: frontMatter);
      expect(lint(), isEmpty);
    });

    test('cuts a rejected entry', () async {
      final target = writeRejected();
      commitAll(root);
      final frontMatter = _frontMatter(target);

      expect(await prune(['rejected-rule']), 0, reason: error.toString());

      expect(output.toString(), 'prune rejected-rule: cut\n');
      expectCut(target, frontMatter: frontMatter);
      expect(lint(), isEmpty);
    });

    test('refuses an entry in force', () async {
      writeSuperseded();
      commitAll(root);

      await expectRefused(['new-rule'], 'target "new-rule" is in force');
    });

    test('refuses an unknown slug', () async {
      writeSuperseded();
      commitAll(root);

      await expectRefused(['nope'], 'unknown target slug "nope"');
    });

    test('reports an entry already cut and leaves it alone', () async {
      writeSuperseded();
      commitAll(root);
      expect(await prune(['old-rule']), 0);
      // The stub is not committed, and need not be.
      final before = _bytes(register);

      expect(await prune(['old-rule']), 0);

      expect(output.toString(), 'prune old-rule: already cut\n');
      expect(error.toString(), isEmpty);
      expect(_bytes(register), before);
    });

    test('honours --max-slug-length', () async {
      final slug = '${'a' * 59}-${'b' * 60}';
      final target = write(slug, day: 1, status: 'rejected');
      commitAll(root);

      await expectRefused([slug], 'invalid `slug`');
      expect(
        await prune([slug, '--max-slug-length', '160']),
        0,
        reason: error.toString(),
      );

      expect(output.toString(), 'prune $slug: cut\n');
      expect(isRetiredStub(parseEntry(target.path, maxSlugLength: 160)), true);
    });
  });

  group('--successor', () {
    test('is required for a vacated entry', () async {
      writeVacated();
      commitAll(root);

      await expectRefused([
        'vacated-rule',
      ], 'decisions prune vacated-rule --successor <slug>');
    });

    test('names a local successor in the stub', () async {
      final target = writeVacated();
      write('no-rule-governs', day: 5);
      commitAll(root);
      final frontMatter = _frontMatter(target);

      expect(
        await prune(['vacated-rule', '--successor', 'no-rule-governs']),
        0,
        reason: error.toString(),
      );

      expect(output.toString(), 'prune vacated-rule: cut\n');
      expectCut(target, frontMatter: frontMatter);
      expect(
        target.readAsStringSync(),
        contains('Not in force. Read no-rule-governs instead.\n'),
      );
      expect(lint(), isEmpty);
    });

    test('names a successor in another register in the stub', () async {
      final target = writeVacated();
      commitAll(root);
      final bravo = Directory(
        p.join(root.parent.path, 'bravo', 'docs', 'decisions'),
      )..createSync(recursive: true);
      _writeEntry(bravo, 'their-rule', day: 1);

      await expectRefused([
        'vacated-rule',
        '--successor',
        'bravo#their-rule',
      ], 'unknown successor register "bravo"');
      expect(
        await prune([
          'vacated-rule',
          '--successor',
          'bravo#their-rule',
          '--roster',
          bravo.path,
        ]),
        0,
        reason: error.toString(),
      );

      expect(isRetiredStub(parseEntry(target.path)), isTrue);
      expect(
        target.readAsStringSync(),
        contains('Not in force. Read bravo#their-rule instead.\n'),
      );
    });

    test('must be a concrete entry in force', () async {
      writeSuperseded();
      writeVacated();
      commitAll(root);

      for (final (successor, reason) in [
        ('old-rule', 'successor "old-rule" must be binding'),
        ('nope', 'unknown successor slug "nope"'),
        ('none', 'a concrete successor slug is required'),
        ('', 'a concrete successor slug is required'),
      ]) {
        await expectRefused(['vacated-rule', '--successor', successor], reason);
      }
    });

    test('is refused for an entry that is not vacated', () async {
      writeSuperseded();
      writeRejected();
      commitAll(root);

      for (final slug in ['old-rule', 'rejected-rule']) {
        await expectRefused([
          slug,
          '--successor',
          'new-rule',
        ], 'target "$slug" is not vacated');
      }
    });

    test('is refused with --all', () async {
      writeSuperseded();
      commitAll(root);

      await expectRefused([
        '--all',
        '--successor',
        'new-rule',
      ], '--successor names one vacated entry\'s successor');
    });
  });

  test('takes exactly one slug, or --all', () async {
    writeSuperseded();
    writeRejected();
    commitAll(root);

    for (final args in [
      <String>[],
      ['old-rule', '--all'],
      ['old-rule', 'rejected-rule'],
    ]) {
      await expectRefused(args, 'expected exactly one target slug, or --all');
    }
  });

  test('--help states the exit codes and streams on the output sink', () async {
    expect(await prune(['--help']), 0);

    final help = output.toString().replaceAll('\n', ' ');
    expect(help, contains('must be committed at HEAD first'));
    expect(help, contains('one line for each on stdout'));
    expect(help, contains('with the reason on stderr'));
    expect(help, contains('is a refusal, not a usage error'));
    expect(error.toString(), isEmpty);
  });

  group('prune --all', () {
    test('cuts every superseded and rejected entry and no other', () async {
      final superseded = writeSuperseded();
      final rejected = writeRejected();
      final vacated = writeVacated();
      write('plain-rule', day: 5);
      for (final name in ['README.md', 'STYLE.md']) {
        File(
          p.join(register.path, name),
        ).writeAsStringSync('# $name\n\n$_authoredText\n');
      }
      commitAll(root);
      expect(
        await prune(['vacated-rule', '--successor', 'plain-rule']),
        0,
        reason: error.toString(),
      );
      final before = _bytes(register);

      expect(await prune(['--all']), 0, reason: error.toString());

      expect(
        output.toString(),
        'prune old-rule: cut\nprune rejected-rule: cut\n',
      );
      expect(error.toString(), isEmpty);
      final after = _bytes(register);
      expect(
        after.keys.where((name) => after[name] != before[name]),
        unorderedEquals([
          p.basename(superseded.path),
          p.basename(rejected.path),
        ]),
      );
      for (final file in [superseded, rejected, vacated]) {
        expect(isRetiredStub(parseEntry(file.path)), isTrue);
      }
      expect(lint(), isEmpty);

      expect(await prune(['--all']), 0);
      expect(output.toString(), 'prune --all: nothing to cut\n');
      expect(_bytes(register), after);
    });

    test('writes nothing and names every entry it cannot cut', () async {
      writeSuperseded();
      writeVacated();
      commitAll(root);
      writeRejected();

      await expectRefused(
        ['--all'],
        allOf(
          contains('decisions prune vacated-rule --successor <slug>'),
          contains('the text of rejected-rule is not committed at HEAD'),
          isNot(contains('old-rule')),
        ),
      );
    });

    test('names the file it cannot write, and a rerun finishes', () async {
      final first = writeSuperseded();
      final second = writeRejected();
      commitAll(root);
      final before = second.readAsBytesSync();
      Process.runSync('chmod', ['a-w', second.path]);

      expect(await prune(['--all']), 1);

      expect(output.toString(), isEmpty);
      expect(
        error.toString(),
        allOf(
          startsWith('error: cannot write ${second.path}: '),
          endsWith(
            '; entries before it may be cut, and a rerun finishes the rest\n',
          ),
        ),
      );
      expect(isRetiredStub(parseEntry(first.path)), isTrue);
      expect(second.readAsBytesSync(), orderedEquals(before));

      Process.runSync('chmod', ['u+w', second.path]);
      expect(await prune(['--all']), 0, reason: error.toString());

      expect(output.toString(), 'prune rejected-rule: cut\n');
      expect(isRetiredStub(parseEntry(second.path)), isTrue);
      expect(lint(), isEmpty);
    }, testOn: '!windows');

    test('names an entry with a finding beside one it cannot read', () async {
      writeSuperseded();
      write('odd-rule', day: 6, status: 'rejected', obsoletedBy: 'new-rule');
      writeVacated();
      commitAll(root);

      await expectRefused(
        ['--all'],
        allOf(
          contains(
            'docs/decisions/2026-01-06-odd-rule.md [force.obsoleted-by]',
          ),
          contains('vacated-rule is vacated'),
        ),
      );
    });
  });

  group('the text must be committed as it stands', () {
    for (final args in [
      ['old-rule'],
      ['--all'],
    ]) {
      final call = 'prune ${args.single}';

      test('$call refuses an edited body', () async {
        final target = writeSuperseded();
        commitAll(root);
        target.writeAsStringSync(
          '${target.readAsStringSync()}\nA later thought.\n',
        );

        await expectRefused(
          args,
          'the text of old-rule is not committed at HEAD as it stands; '
          'commit ${target.path} first',
        );
      });

      test('$call refuses an untracked entry', () async {
        final target = writeSuperseded();
        final text = target.readAsStringSync();
        target.deleteSync();
        commitAll(root);
        target.writeAsStringSync(text);

        await expectRefused(args, 'the text of old-rule is not committed');
      });

      test('$call refuses outside a work tree', () async {
        writeSuperseded();
        commitAll(root);
        Directory(p.join(root.path, '.git')).deleteSync(recursive: true);

        await expectRefused(args, 'the text of old-rule is not committed');
      });

      test('$call accepts line endings a checkout converted', () async {
        final target = writeSuperseded();
        commitAll(root);
        target.writeAsStringSync(
          target.readAsStringSync().replaceAll('\n', '\r\n'),
        );

        expect(await prune(args), 0, reason: error.toString());

        expect(isRetiredStub(parseEntry(target.path)), isTrue);
      });

      test('$call accepts uncommitted front matter', () async {
        final target = writeSuperseded();
        target.writeAsStringSync(
          target.readAsStringSync().replaceFirst(
            'status: superseded by new-rule',
            'status: accepted',
          ),
        );
        commitAll(root);
        target.writeAsStringSync(
          target.readAsStringSync().replaceFirst(
            'status: accepted',
            'status: superseded by new-rule',
          ),
        );
        final frontMatter = _frontMatter(target);

        expect(await prune(args), 0, reason: error.toString());

        expectCut(target, frontMatter: frontMatter);
      });
    }
  });

  group('only findings on the entries it cuts refuse', () {
    /// `rule-a`, superseded by `rule-b`, itself superseded by `rule-c`.
    ({File a, File b}) writeChain() {
      final a = write(
        'rule-a',
        day: 1,
        status: 'superseded by rule-b',
        obsoletedBy: 'rule-b',
      );
      final b = write(
        'rule-b',
        day: 2,
        status: 'superseded by rule-c',
        obsoletes: const ['rule-a'],
        obsoletedBy: 'rule-c',
      );
      write('rule-c', day: 3, obsoletes: const ['rule-b']);
      commitAll(root);
      return (a: a, b: b);
    }

    test('the oldest entry of a retired chain is cut first', () async {
      final (:a, :b) = writeChain();
      final before = b.readAsBytesSync();

      expect(await prune(['rule-a']), 0, reason: error.toString());

      expect(isRetiredStub(parseEntry(a.path)), isTrue);
      expect(b.readAsBytesSync(), orderedEquals(before));
      expect(lint(), [
        ('2026-01-02-rule-b.md', DecisionLintRules.retiredBodyPresent),
      ]);
    });

    test('the newest retired entry of a chain is cut first', () async {
      final (:a, :b) = writeChain();
      final before = a.readAsBytesSync();

      expect(await prune(['rule-b']), 0, reason: error.toString());

      expect(isRetiredStub(parseEntry(b.path)), isTrue);
      expect(a.readAsBytesSync(), orderedEquals(before));
      expect(lint(), [
        ('2026-01-01-rule-a.md', DecisionLintRules.retiredBodyPresent),
      ]);
    });

    for (final args in [
      ['old-rule'],
      ['--all'],
    ]) {
      test('an unmatched surface on the successor does not block '
          'prune ${args.single}', () async {
        final target = writeSuperseded();
        write(
          'new-rule',
          day: 2,
          obsoletes: const ['old-rule'],
          surface: 'gone/**',
        );
        commitAll(root);

        expect(await prune(args), 0, reason: error.toString());

        expect(isRetiredStub(parseEntry(target.path)), isTrue);
        expect(lint(), [
          ('2026-01-02-new-rule.md', DecisionLintRules.surfaceUnmatched),
        ]);
      });
    }

    test('a wrong force cache on the entry refuses', () async {
      writeSuperseded();
      write('old-rule', day: 1, status: 'superseded by new-rule');
      commitAll(root);

      await expectRefused(
        ['old-rule'],
        'candidate register is not clean: '
        'docs/decisions/2026-01-01-old-rule.md [force.obsoleted-by]',
      );
    });

    test('a register whose edges do not resolve is refused whole', () async {
      writeSuperseded();
      write('dangling', day: 7, obsoletes: const ['no-such-rule']);
      commitAll(root);

      for (final args in [
        ['old-rule'],
        ['--all'],
      ]) {
        await expectRefused(args, 'unknown local entry "no-such-rule"');
      }
    });

    test('a register that does not parse is refused whole', () async {
      writeSuperseded();
      File(p.join(register.path, 'notes.md')).writeAsStringSync('# Notes\n');
      commitAll(root);

      for (final args in [
        ['old-rule'],
        ['--all'],
      ]) {
        await expectRefused(args, 'no YAML front matter');
      }
    });
  });

  test('the command the stub prints shows the original text', () async {
    final target = writeSuperseded();
    commitAll(root, message: 'record');
    expect(await prune(['old-rule']), 0, reason: error.toString());
    commitAll(root, message: 'prune');

    final last = target.readAsLinesSync().last;
    final command = RegExp(
      r'^Original text: `(.+)`$',
    ).firstMatch(last)!.group(1)!;
    expect(command, 'git log -p -- docs/decisions/2026-01-01-old-rule.md');
    final shown = Process.runSync(
      'sh',
      ['-c', command],
      workingDirectory: root.path,
      includeParentEnvironment: false,
      environment: gitFreeEnvironment(),
    );

    expect(shown.exitCode, 0, reason: '${shown.stderr}');
    expect(shown.stdout, contains('-# old-rule\n'));
    expect(shown.stdout, contains('-$_authoredText\n'));
  }, testOn: '!windows');
}

/// Writes an entry with authored text, whatever its [status].
File _writeEntry(
  Directory register,
  String slug, {
  required int day,
  String status = 'accepted',
  List<String> obsoletes = const [],
  String? obsoletedBy,
  String surface = 'lib/**',
}) {
  final date = '2026-01-${day.toString().padLeft(2, '0')}';
  return File(p.join(register.path, '$date-$slug.md'))..writeAsStringSync('''
---
status: $status
date: $date
decision-makers: [fixture]
register:
  spec: 1
  slug: $slug
  surfaces: ["$surface"]
  obsoletes: [${obsoletes.join(', ')}]
  updates: []
  obsoleted-by: ${obsoletedBy ?? 'null'}
  updated-by: []
  bead: null
  legacy-id: null
---

# $slug

$_authoredText
''');
}

String _frontMatter(File file) => RegExp(
  r'^---\n.*?\n---\n',
  dotAll: true,
).stringMatch(file.readAsStringSync())!;

/// Every file in [register], by name, with its bytes.
Map<String, String> _bytes(Directory register) => {
  for (final file in register.listSync().whereType<File>())
    p.basename(file.path): base64.encode(file.readAsBytesSync()),
};
