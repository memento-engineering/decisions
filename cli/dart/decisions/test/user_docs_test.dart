import 'dart:convert';
import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:decisions/src/draft_matches.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The repository root, relative to the package root.
const _repoRoot = '../../..';

/// The section of [markdown] under the level-two [heading].
String _section(String markdown, String heading) {
  final start = markdown.indexOf('\n## $heading\n');
  expect(start, isNot(-1), reason: 'no "$heading" section');
  final end = markdown.indexOf('\n## ', start + 1);
  return markdown.substring(start, end == -1 ? markdown.length : end);
}

/// [text] with every run of whitespace folded to one space.
String _folded(String text) => text.replaceAll(RegExp(r'\s+'), ' ');

/// The user docs the tier-1 adopter reads: the README's verb inventory,
/// `SPEC.md`'s deferral to it, and the two style guides, the starter in
/// `templates/` and this register's own.
void main() {
  group('the README names every tier-1 verb', () {
    late String readme;
    late List<String> verbs;

    setUpAll(() {
      readme = File(p.join(_repoRoot, 'README.md')).readAsStringSync();
      verbs = DecisionsCommandRunner(output: StringBuffer()).commands.keys
          .where((verb) => verb != 'help')
          .toList();
    });

    test('in the tier table', () {
      final row = readme
          .split('\n')
          .singleWhere((line) => line.startsWith('| 1 — CLI |'));
      for (final verb in verbs) {
        expect(row, matches(RegExp('[ `/]$verb[ `/]')), reason: verb);
      }
    });

    test('and the tier table names no verb the binary lacks', () {
      final whatYouGet = readme
          .split('\n')
          .singleWhere((line) => line.startsWith('| 1 — CLI |'))
          .split('|')[2];
      final named = RegExp('`([^`]+)`')
          .allMatches(whatYouGet)
          .expand((span) => span[1]!.split(' / '))
          .map((verb) => verb.replaceFirst('decisions ', '').trim());
      expect(named, isNotEmpty);
      for (final verb in named) {
        expect(verbs, contains(verb), reason: verb);
      }
    });

    test('in the Status section', () {
      final status = readme.substring(readme.indexOf('\n## Status\n'));
      for (final verb in verbs) {
        expect(status, contains('`$verb`'), reason: verb);
      }
    });
  });

  group('SPEC.md leaves the verb list to the README', () {
    late String spec;
    late List<String> verbs;

    setUpAll(() {
      spec = File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync();
      verbs = DecisionsCommandRunner(output: StringBuffer()).commands.keys
          .where((verb) => verb != 'help')
          .toList();
    });

    test('its tier table names capabilities, not verbs', () {
      final row = spec
          .split('\n')
          .singleWhere((line) => line.startsWith('| 1 — CLI |'));
      expect(row, isNot(contains('`')));
      expect(spec, contains('[README](README.md#tiers)'));
      expect(spec, contains('`decisions --help`'));
    });

    test('and every verb it does name is one the binary has', () {
      // A `decisions <verb>` span, and the bare spans listed after it, as in
      // "`decisions obsolete`, `update` and `vacate`".
      final named = <String>{};
      for (final match in RegExp(
        r'`decisions ([a-z][a-z-]*)[^`]*`'
        r'((?:,\s+`[a-z][a-z-]*`)*(?:,?\s+and\s+`[a-z][a-z-]*`)?)',
      ).allMatches(spec)) {
        named
          ..add(match[1]!)
          ..addAll(
            RegExp('`([a-z][a-z-]*)`').allMatches(match[2]!).map((m) => m[1]!),
          );
      }
      expect(named, containsAll(['lint', 'update', 'vacate']));
      for (final verb in named) {
        expect(verbs, contains(verb), reason: verb);
      }
    });

    test('SPEC.md names decisions resurface as the one later writer of '
        'surfaces', () {
      final lines = spec.split('\n');
      final surfaces = lines.singleWhere(
        (line) => line.startsWith('| `surfaces` |'),
      );
      expect(surfaces, contains('`decisions resurface`'));
      final authored = lines.singleWhere(
        (line) => line.startsWith('| `obsoletes`'),
      );
      expect(authored, isNot(contains('`surfaces`')));
    });
  });

  for (final path in ['templates/STYLE.md', 'docs/decisions/STYLE.md']) {
    group(path, () {
      late File file;

      setUp(() => file = File(p.join(_repoRoot, path)));

      test('is a register document, never an entry', () {
        expect(file.existsSync(), isTrue);
        expect(isDecisionEntryFile(file.path), isFalse);
      });

      test('is prose, with no front matter for the CLI to parse', () {
        expect(file.readAsStringSync(), startsWith('# Style guide\n'));
        expect(
          () => parseEntry(file.path),
          throwsA(isA<DecisionParseException>()),
        );
      });
    });
  }

  test('the self-hosted register reads its STYLE.md as no entry', () {
    final register = p.join(_repoRoot, 'docs', 'decisions');
    final reported = <DecisionParseException>[];

    final entries = readRegister(register, onParseError: reported.add);

    final files = Directory(register).listSync().whereType<File>();
    expect(files.map((file) => p.basename(file.path)), contains('STYLE.md'));
    expect(reported, isEmpty);
    expect(
      entries,
      hasLength(files.where((file) => isDecisionEntryFile(file.path)).length),
    );
  });

  test('guide decide hands the self-hosted style guide to a writer', () async {
    final register = p.join(_repoRoot, 'docs', 'decisions');
    final style = p.join(register, 'STYLE.md');
    final output = StringBuffer();

    final code = await DecisionsCommandRunner(output: output)
        .run(['guide', 'decide', '--register', register]);

    expect(code, 0);
    expect(output.toString(), contains('# Register style guide: $style\n'));
    expect(output.toString(), endsWith(File(style).readAsStringSync()));
  });

  test('SPEC.md states the slug limit and its default', () {
    final spec = File(p.join(_repoRoot, 'SPEC.md'))
        .readAsStringSync()
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(spec, contains('slug limit, 80 characters'));
    expect(spec, contains('unless the register sets another'));
  });

  test('SPEC.md and the register name the four reads that apply no slug '
      'limit', () {
    const slug =
        'index-and-search-never-leave-an-entry-out-for-the-length-of-its-slug';
    const amended = [
      'an-over-long-slug-is-reported-with-the-limit-that-refused-it',
      'a-registers-slug-limit-is-a-caller-setting-80-by-default',
    ];
    final spec = File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync();
    final identity = _folded(_section(spec, 'Location and identity'));
    for (final sentence in [
      'Four reads apply no limit: `decisions index`, `decisions search`, the '
          'comparison `decisions new` prints, and the register union '
          '`decisions docket` reads.',
      'Where the limit applies, an entry whose slug exceeds it is malformed.',
      'Where it does not, the entry is read like any other, and `decisions '
          'index` and `decisions search` count such entries in one diagnostic '
          'a register.',
      'No slug is ever truncated.',
    ]) {
      expect(identity, contains(sentence));
    }

    final entries = {
      for (final entry in readRegister(p.join(_repoRoot, 'docs', 'decisions')))
        entry.slug: entry,
    };
    final ruling = entries[slug]!;
    expect(p.basename(ruling.file), '2026-12-29-$slug.md');
    expect(ruling.status, 'accepted');
    expect(ruling.updates, unorderedEquals(amended));
    for (final target in amended) {
      expect(entries[target]!.status, 'accepted', reason: target);
      expect(entries[target]!.cachedUpdatedBy, contains(slug), reason: target);
    }
    final body = _folded(ruling.body);
    expect(
      body,
      contains(
        '**`decisions index`, `decisions search`, the comparison `decisions '
        'new` prints and the register union `decisions docket` reads never '
        'leave an entry out for the length of its slug.**',
      ),
    );
    expect(
      body,
      contains(
        '`decisions clauses` and `decisions render` still refuse a register '
        'with an over-long slug.',
      ),
    );
    for (final text in [_folded(spec), body]) {
      expect(text, isNot(contains('every verb that looks entries up')));
    }
  });

  test('SPEC.md requires surfaces to resolve only on an entry in force, '
      'at spec 1', () {
    final spec = File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync();
    final start = spec.indexOf('\n## Linting\n');
    expect(start, isNot(-1));
    final end = spec.indexOf('\n## ', start + 1);
    final linting = spec
        .substring(start, end == -1 ? spec.length : end)
        .replaceAll(RegExp(r'\s+'), ' ');

    expect(
      linting,
      contains('Surfaces must resolve only on an entry in force'),
    );
    expect(linting, contains('superseded by'));
    expect(linting, contains('`deprecated`'));
    expect(linting, contains('`rejected`'));
    expect(linting, contains('obsoletes that entry rather than updating it'));
    expect(spec.split('\n').first, '# The `decisions` format — spec 1');

    final entries = readRegister(p.join(_repoRoot, 'docs', 'decisions'));
    expect(entries, isNotEmpty);
    for (final entry in entries) {
      expect(entry.spec, 1, reason: entry.file);
    }
  });

  test('SPEC.md names the obsoletes cycle rule and that it is fatal', () {
    final spec = File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync();
    final linting = _folded(_section(spec, 'Linting'));

    expect(linting, contains('that no local `obsoletes` edges form a cycle'));
    expect(
      linting,
      contains(
        '`${DecisionLintRules.edgeObsoletesCycle}` reports every entry on a '
        'cycle of local `obsoletes` edges',
      ),
    );
    expect(
      linting,
      contains(
        'so none of them is in force. It is fatal in plain lint and under '
        '`--gate`',
      ),
    );
  });

  group('the docs state what retiring an entry does', () {
    late String spec;
    late String template;

    setUpAll(() {
      spec = File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync();
      template = File(p.join(_repoRoot, 'templates', 'retired.md'))
          .readAsStringSync();
    });

    test('SPEC.md limits body immutability to an entry in force', () {
      expect(
        _folded(_section(spec, 'Entry format')),
        contains(
          '**The body is immutable while the entry is in force; the force '
          'block is a mechanically-maintained cache.**',
        ),
      );
    });

    test('SPEC.md says a vacated entry\'s stub names the successor', () {
      expect(
        _folded(_section(spec, 'Vacating')),
        contains(
          'The stub that replaces a vacated entry\'s text names the successor',
        ),
      );
    });

    test('SPEC.md names the verbs that cut and the text they refuse', () {
      final pruning = _folded(_section(spec, 'Pruning'));
      for (final clause in [
        '`decisions obsolete` and `decisions vacate` write the stub in the '
            'same write as the force cache',
        '`decisions prune` cuts entries retired earlier',
        '`obsolete`, `vacate` and `prune` all refuse, exiting `1` and writing '
            'nothing, unless the entry\'s body is committed at `HEAD` as it '
            'stands in the working tree',
        'refuses on a finding of an entry it cuts. A finding on any other '
            'entry, the successor included, does not refuse',
        '`templates/retired.md`',
      ]) {
        expect(pruning, contains(clause));
      }
    });

    test('SPEC.md lists the lint rule and that it is fatal', () {
      final linting = _folded(_section(spec, 'Linting'));
      expect(linting, contains('`${DecisionLintRules.retiredBodyPresent}`'));
      expect(linting, contains('fatal in plain lint and under `--gate`'));
    });

    test('AGENTS.md limits the convention to an entry in force', () {
      expect(
        _folded(File(p.join(_repoRoot, 'AGENTS.md')).readAsStringSync()),
        contains(
          '**The body is immutable while the entry is in force; the force '
          'block is a cache.**',
        ),
      );
    });

    test('SPEC.md and templates/retired.md hold the forms lint accepts', () {
      final sandbox = Directory.systemTemp.createTempSync('retired-forms-');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      const statuses = ['superseded by new-rule', 'deprecated', 'rejected'];
      final sources = {
        'SPEC.md': _section(spec, 'Pruning'),
        'templates/retired.md': template,
      };
      for (final MapEntry(key: name, value: source) in sources.entries) {
        final forms = [
          for (final fence in RegExp(
            r'^```markdown\n(.*?)^```$',
            multiLine: true,
            dotAll: true,
          ).allMatches(source))
            fence[1]!
                .replaceAll(RegExp('[<{]successor[>}]'), 'new-rule')
                .replaceAll(RegExp('[<{]path[>}]'), 'docs/decisions/old.md'),
        ];
        expect(forms, hasLength(statuses.length), reason: name);
        for (final (index, status) in statuses.indexed) {
          final file = File(p.join(sandbox.path, '2026-01-01-old-rule.md'))
            ..writeAsStringSync('''
---
status: $status
date: 2026-01-01
register:
  spec: 1
  slug: old-rule
  surfaces: ["lib/**"]
---

${forms[index]}''');
          expect(
            isRetiredStub(parseEntry(file.path)),
            isTrue,
            reason: '$name: $status',
          );
        }
      }
    });

    test('the register holds the ruling on what prune refuses', () {
      const slug =
          'decisions-prune-refuses-only-on-findings-of-the-entries-it-cuts';
      final entry = readRegister(p.join(_repoRoot, 'docs', 'decisions'))
          .singleWhere((entry) => entry.slug == slug);
      expect(p.basename(entry.file), '2026-12-21-$slug.md');
      expect(entry.status, 'accepted');
    });
  });

  group('the clause map', () {
    test('SPEC.md states the section, the check and the verb', () {
      final spec = File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync();
      // The example table holds a "## " line of its own, so the section ends
      // at the heading that follows it and not at the next such line.
      final start = spec.indexOf('\n## The clause map\n');
      final end = spec.indexOf('\n## The docket\n');
      expect(start, greaterThan(spec.indexOf('\n## Pruning\n')));
      expect(end, greaterThan(start));
      final section = _folded(spec.substring(start, end));

      for (final clause in [
        '| source | clause | outcome | where or why |',
        '`outcome` is `carried`, `dropped` or `stays`',
        'A slug names an entry of the register that holds the map',
        'An entry of any other register is written `<repo>#<slug>`',
        'both spellings of a local entry are the same source',
        'The verb refuses, exiting `1` and having written nothing, unless the '
            'map has exactly one row for every clause of every entry in that '
            'set',
        'A row whose source is outside the checked set is ignored',
        'an amendment that cannot be resolved',
        'A successor with no `## Clause map` owes none',
        '`decisions clauses <slug>` prints that table',
        'fills the map in from `decisions clauses` before recording the entry',
        'Once the entry is recorded, a refused map is not edited',
        'not that a clause was restated faithfully',
      ]) {
        expect(section, contains(clause));
      }
      expect(section, isNot(contains('An entry not yet committed')));
      expect(section, isNot(contains('Once the entry is committed')));
      expect(
        _folded(_section(spec, 'Pruning')),
        contains('[clause map](#the-clause-map)'),
      );
    });

    test('the register holds the ruling and its backlink', () {
      const slug =
          'decisions-obsolete-refuses-a-clause-map-that-misses-a-clause';
      const amended =
          'retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text';
      final entries = {
        for (final entry in readRegister(
          p.join(_repoRoot, 'docs', 'decisions'),
        ))
          entry.slug: entry,
      };

      final ruling = entries[slug]!;
      expect(p.basename(ruling.file), '2026-12-22-$slug.md');
      expect(ruling.status, 'accepted');
      expect(ruling.decisionMakers, ['Nico Spencer', 'governor']);
      expect(ruling.updates, [amended]);
      expect(entries[amended]!.status, 'accepted');
      expect(entries[amended]!.cachedUpdatedBy, contains(slug));
    });
  });

  group('the consolidation row', () {
    const slug =
        'a-docket-proposes-one-entry-to-restate-an-entry-with-five-amendments';

    test('the register holds the consolidation ruling and both backlinks', () {
      const amended = [
        'docket-triggers',
        'retiring-an-entry-cuts-it-to-a-stub-and-git-keeps-its-text',
      ];
      final entries = {
        for (final entry in readRegister(
          p.join(_repoRoot, 'docs', 'decisions'),
        ))
          entry.slug: entry,
      };

      final ruling = entries[slug]!;
      expect(p.basename(ruling.file), '2026-12-22-$slug.md');
      expect(ruling.status, 'accepted');
      expect(ruling.decisionMakers, contains('Nico Spencer'));
      expect(ruling.updates, unorderedEquals(amended));
      for (final target in amended) {
        expect(entries[target]!.status, 'accepted', reason: target);
        expect(
          entries[target]!.cachedUpdatedBy,
          contains(slug),
          reason: target,
        );
      }
    });

    test('SPEC.md names the consolidation row and that it fires no docket', () {
      final docket = _folded(
        _section(
          File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync(),
          'The docket',
        ),
      );
      const path = 'docs/decisions/2026-12-22-$slug.md';
      for (final clause in [
        '**A docket that fires also carries consolidation rows.**',
        'five or more entries in force amend',
        'it fires no docket',
        'An amendment in another register counts toward the five, and this '
            'docket never retires it',
        'Nothing is retired before the owner accepts the row',
        '[$slug]($path)',
      ]) {
        expect(docket, contains(clause));
      }
      expect(File(p.join(_repoRoot, path)).existsSync(), isTrue);
    });
  });

  group('the roster-wide exemption of a docket', () {
    const slug =
        'an-unmatched-roster-wide-surface-is-no-contradiction-and-fires-no-'
        'docket';
    const path = 'docs/decisions/2027-01-01-$slug.md';

    test('the register holds the ruling and its backlink', () {
      final entries = {
        for (final entry in readRegister(
          p.join(_repoRoot, 'docs', 'decisions'),
        ))
          entry.slug: entry,
      };

      final ruling = entries[slug]!;
      expect(p.basename(ruling.file), p.basename(path));
      expect(ruling.status, 'accepted');
      expect(ruling.updates, ['docket-triggers']);
      expect(entries['docket-triggers']!.status, 'accepted');
      expect(entries['docket-triggers']!.cachedUpdatedBy, contains(slug));
    });

    test('SPEC.md states it under The docket', () {
      final docket = _folded(
        _section(
          File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync(),
          'The docket',
        ),
      );
      for (final clause in [
        '**An unmatched `roster:` surface is no contradiction.**',
        'it fires no docket and takes no row',
        'the docket says how many it left out',
        'An unmatched surface without the marker is still a contradiction',
        '[$slug]($path)',
      ]) {
        expect(docket, contains(clause));
      }
    });
  });

  group('the draft matches', () {
    test('SPEC.md states the rules, the common words and that they never '
        'refuse', () {
      final recording = _folded(
        _section(
          File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync(),
          'Recording',
        ),
      );
      for (final clause in [
        'The matches inform the author: they never refuse the draft, ask a '
            'question or change the exit code.',
        draftTitleCommonWords.join(', '),
        'takes the place of a roster register of the same name',
        'While it does not exist yet it has no entries, which is no failure, '
            'and a roster register of its name is compared like any other.',
        'After any matches, it prints the written path',
      ]) {
        expect(recording, contains(clause));
      }
    });

    test('SPEC.md names the surfaces that name every register', () {
      final recording = _folded(
        _section(
          File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync(),
          'Recording',
        ),
      );
      expect(
        recording,
        contains(
          '(one that begins with `*/` or `roster:` names every register, and '
          'both are read as `*/`)',
        ),
      );
    });

    test('README.md tells the author to read them', () {
      final record = _folded(
        _section(
          File(p.join(_repoRoot, 'README.md')).readAsStringSync(),
          'Record a decision',
        ),
      );
      expect(record, contains('Read them before you go on.'));
      expect(record, contains('The matches never stop the write'));
    });

    test('the register holds the ruling and its backlink', () {
      const slug = 'decisions-new-shows-the-entries-that-already-cover-a-draft';
      const amended = 'decisions-new-owns-the-write-mechanics';
      final entries = {
        for (final entry in readRegister(
          p.join(_repoRoot, 'docs', 'decisions'),
        ))
          entry.slug: entry,
      };

      final ruling = entries[slug]!;
      expect(p.basename(ruling.file), '2026-12-24-$slug.md');
      expect(ruling.status, 'accepted');
      expect(ruling.updates, [amended]);
      expect(entries[amended]!.status, 'accepted');
      expect(entries[amended]!.cachedUpdatedBy, contains(slug));
    });
  });

  group('the docs state the answer', () {
    String read(String path) =>
        File(p.join(_repoRoot, path)).readAsStringSync();

    test('SPEC.md: the input, the refusal and the paragraph', () {
      final recording = _folded(_section(read('SPEC.md'), 'Recording'));
      for (final sentence in [
        'The answer to what a later change would get wrong without the entry '
            'is required, as `--binds <text>`.',
        'A missing answer, or one that is empty or only whitespace, is a '
            'usage error, as a missing title is, and nothing is written.',
        'The verb checks that an answer exists, never whether it is good.',
        'It is written as the first paragraph after the H1, `Without this '
            'entry: <text>`, with its whitespace collapsed to single spaces '
            'so that it is one line.',
        'It is body text: it adds no front matter key, no heading and no lint '
            'rule, and a hand-written entry without it stays valid.',
      ]) {
        expect(recording, contains(sentence));
      }
      final supplied = recording.substring(
        recording.indexOf('The author supplies the judgement'),
        recording.indexOf('and the verb does the mechanics'),
      );
      expect(
        supplied,
        contains(
          'a title, what a later change would get wrong without the entry,',
        ),
      );
    });

    test('README.md: the option in the prose and in the example', () {
      final section = _section(read('README.md'), 'Record a decision');
      for (final sentence in [
        '`--binds` says what a later change would get wrong without this '
            'entry.',
        'It is required, and a blank value is a usage error.',
        'The answer becomes the first paragraph after the H1, as `Without '
            'this entry: <text>`, so a reviewer sees it in the diff.',
      ]) {
        expect(_folded(section), contains(sentence));
      }
      final example = RegExp(
        r'^```sh\n(.*?)^```$',
        multiLine: true,
        dotAll: true,
      ).firstMatch(section)![1]!;
      expect(
        example,
        contains(
          "  --binds 'A later change adds a watcher back, and two owners react "
          "to one edit' \\\n",
        ),
      );
    });

    test('templates/decision.md: the line, marked optional', () {
      final template = read('templates/decision.md');
      final h1 = template.indexOf('\n# ');
      final answer = template.indexOf(
        '\n<!-- Optional. One line, for the reviewer. Omit rather than '
        'invent. -->\n'
        'Without this entry: {what a later change would get wrong}\n',
      );
      expect(h1, isNonNegative);
      expect(answer, greaterThan(h1));
      expect(
        template.indexOf('\n## Context and Problem Statement\n'),
        greaterThan(answer),
      );
      expect(template.indexOf('\n## '), greaterThan(answer));
    });
  });

  test('the register holds the ruling on the required answer and its '
      'backlink', () {
    const slug =
        'decisions-new-asks-what-a-later-change-would-get-wrong-without-the-'
        'entry';
    const amended = 'decisions-new-owns-the-write-mechanics';
    final entries = {
      for (final entry in readRegister(p.join(_repoRoot, 'docs', 'decisions')))
        entry.slug: entry,
    };

    final ruling = entries[slug]!;
    expect(p.basename(ruling.file), '2026-12-24-$slug.md');
    expect(ruling.status, 'accepted');
    expect(ruling.decisionMakers, ['Nico Spencer']);
    expect(ruling.updates, [amended]);
    final paragraphs = ruling.body.trim().split('\n\n');
    expect(paragraphs.first, startsWith('# '));
    expect(paragraphs[1], startsWith('Without this entry: '));
    expect(entries[amended]!.cachedUpdatedBy, contains(slug));
  });

  test('the register holds the ruling on decisions docket', () {
    const slug =
        'decisions-docket-names-what-it-could-not-measure-and-exits-0-when-'
        'one-is-due';
    final ruling = readRegister(p.join(_repoRoot, 'docs', 'decisions'))
        .singleWhere((entry) => entry.slug == slug);

    expect(p.basename(ruling.file), '2026-12-25-$slug.md');
    expect(ruling.status, 'accepted');
    expect(ruling.obsoletes, isEmpty);
    expect(ruling.updates, isEmpty);
    expect(ruling.surfaces, [
      'schema/docket-result.schema.json',
      'cli/dart/decisions/lib/src/docket.dart',
      'cli/dart/decisions/lib/src/docket_command.dart',
    ]);
    // The work bead closes when the change lands; a ruling cites its own.
    expect(ruling.bead, isNot('dec-p7f.6'));
  });

  group('what a force verb writes', () {
    test('SPEC.md states the writes, the clause check and the docket', () {
      final spec = _folded(
        File(p.join(_repoRoot, 'SPEC.md')).readAsStringSync(),
      );
      for (final clause in [
        '### What a force verb writes',
        '| `obsolete` | `status`, `obsoleted-by`, `updated-by` |',
        '| `vacate` | `status`, `updated-by` |',
        '`vacate` also refuses while any entry authors an `obsoletes` edge to '
            'the target',
        '`update` leaves a pending replacement of the target pending',
        "whether or not the target's `updated-by` names the amendment yet",
        'prints no `update` command for them',
      ]) {
        expect(spec, contains(clause), reason: clause);
      }
    });

    test('the register holds the ruling and both backlinks', () {
      const slug = 'an-entry-leaves-force-with-nothing-owed-on-it';
      const amended = [
        'force-mutations-scope-cleanliness-to-touched-entries',
        'successor-updated-by-dirt-does-not-block-force-mutation',
      ];
      final entries = {
        for (final entry in readRegister(
          p.join(_repoRoot, 'docs', 'decisions'),
        ))
          entry.slug: entry,
      };

      final ruling = entries[slug]!;
      expect(p.basename(ruling.file), '2027-01-01-$slug.md');
      expect(ruling.status, 'accepted');
      expect(ruling.updates, amended);
      for (final target in amended) {
        expect(entries[target]!.status, 'accepted', reason: target);
        expect(entries[target]!.cachedUpdatedBy, contains(slug));
      }
    });
  });

  test('the entry schema leaves the slug length to the slug limit', () {
    final schema = jsonDecode(
      File(p.join(_repoRoot, 'schema', 'decision.schema.json'))
          .readAsStringSync(),
    ) as Map<String, Object?>;
    final slug =
        (((schema['properties']! as Map)['register']! as Map)['properties']!
                as Map)['slug']!
            as Map;
    expect(slug.containsKey('maxLength'), isFalse);
    expect(slug['description'], contains('slug limit'));
  });
}
