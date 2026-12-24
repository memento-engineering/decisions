import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:decisions/src/draft_matches.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory sandbox;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('decisions-draft-matches-');
  });

  tearDown(() {
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  });

  String checkout(String repo) => p.join(sandbox.path, repo);
  String register(String repo) => p.join(checkout(repo), 'docs', 'decisions');

  void touch(String repo, String path) =>
      File(p.join(checkout(repo), path)).createSync(recursive: true);

  /// Writes an entry into [directory], or into the register of [repo]. A null
  /// [title] writes an entry with no H1.
  void entry(
    String slug, {
    String repo = 'alpha',
    String? directory,
    String? title = 'Unrelated',
    List<String> surfaces = const ['unrelated.txt'],
    String status = 'accepted',
    String body = 'Prose.',
  }) => File(p.join(directory ?? register(repo), '2026-01-01-$slug.md'))
    ..createSync(recursive: true)
    ..writeAsStringSync('''
---
status: $status
date: 2026-01-01
decision-makers: ["nico"]
register:
  spec: 1
  slug: "$slug"
  surfaces:
${surfaces.map((surface) => '    - "$surface"').join('\n')}
---

${title == null ? '' : '# $title\n\n'}$body
''');

  DecisionDraftMatches match({
    List<String> surfaces = const ['drafted.txt'],
    String title = 'Zebra',
    List<String>? registers,
    DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
  }) => matchDraft(
    draft: DecisionDraft(
      slug: 'new-rule',
      title: title,
      binds: 'A later change breaks the rule.',
      surfaces: surfaces,
      decisionMakers: const ['nico'],
      body: '',
    ),
    originRegister: 'alpha',
    repoRoot: checkout('alpha'),
    registerPaths: registers ?? [register('alpha')],
    slugLimits: slugLimits,
  );

  List<String> handles(List<DecisionDraftMatch> matches) => [
    for (final match in matches) '${match.register}#${match.slug}',
  ];

  List<String> bySurface(List<String> surfaces, {List<String>? registers}) =>
      handles(match(surfaces: surfaces, registers: registers).bySurface);

  List<String> byTitle(String title) => handles(match(title: title).byTitle);

  group('by surface', () {
    test('a plain path under an existing glob', () {
      entry('router', surfaces: ['lib/src/router/**']);
      entry('other', surfaces: ['lib/src/other/**']);

      expect(bySurface(['lib/src/router/a.dart']), ['alpha#router']);
    });

    test('a glob is tested through the files it matches', () {
      touch('alpha', 'lib/src/router/deep/a.dart');
      entry('one-file', surfaces: ['lib/src/router/deep/a.dart']);
      entry('all-dart', surfaces: ['lib/**.dart']);
      entry('absent-file', surfaces: ['lib/src/router/b.dart']);

      expect(
        bySurface(['lib/src/router/**']),
        ['alpha#one-file', 'alpha#all-dart']..sort(),
      );
    });

    for (final glob in ['lib/?.dart', 'lib/[ab].dart', 'lib/{a,b}.dart']) {
      test('$glob is a glob though it holds no star', () {
        touch('alpha', 'lib/a.dart');
        entry('one-file', surfaces: ['lib/a.dart']);

        expect(bySurface([glob]), ['alpha#one-file']);
      });
    }

    test('a symbolic link a glob matches counts as a file', () {
      touch('alpha', 'target.txt');
      Directory(p.join(checkout('alpha'), 'links')).createSync();
      Link(p.join(checkout('alpha'), 'links', 'a')).createSync('../target.txt');
      entry('links', surfaces: ['links/a']);

      expect(bySurface(['links/*']), ['alpha#links']);
    });

    test('two different globs that share no existing file do not overlap', () {
      touch('alpha', 'lib/a.txt');
      entry('dart-only', surfaces: ['lib/*.dart']);

      expect(bySurface(['lib/*']), isEmpty);
    });

    test('the same roster: text', () {
      entry('roster-wide', surfaces: ['roster:CLAUDE.md']);

      expect(bySurface(['roster:CLAUDE.md']), ['alpha#roster-wide']);
      expect(bySurface(['roster:AGENTS.md']), isEmpty);
    });

    test('a roster: surface stands for no path', () {
      entry('everything', surfaces: ['**']);

      expect(bySurface(['roster:CLAUDE.md']), isEmpty);
    });

    group('roster-wide', () {
      List<String> inBoth(List<String> surfaces) => bySurface(
        surfaces,
        registers: [register('alpha'), register('bravo')],
      );

      setUp(() => entry('mine'));

      test('a plain path is governed from another register, by an entry in '
          'force only', () {
        entry('theirs', repo: 'bravo', surfaces: ['roster:AGENTS.md']);
        entry(
          'retired',
          repo: 'bravo',
          surfaces: ['roster:AGENTS.md'],
          status: 'deprecated',
        );

        expect(inBoth(['AGENTS.md']), ['bravo#theirs']);
      });

      test('a drafted glob is governed through a file it matches', () {
        touch('alpha', 'docs/x/y.md');
        entry('theirs', repo: 'bravo', surfaces: ['roster:docs/**/*.md']);

        expect(inBoth(['docs/**']), ['bravo#theirs']);
      });

      test('a drafted roster: surface matches the same text in another '
          'register, and no plain surface', () {
        // The files exist, so only the rule that a drafted roster: surface
        // stands for no path keeps the plain entries out.
        touch('alpha', 'AGENTS.md');
        touch('bravo', 'AGENTS.md');
        entry('plain', surfaces: ['AGENTS.md']);
        entry('their-plain', repo: 'bravo', surfaces: ['AGENTS.md']);
        entry('theirs', repo: 'bravo', surfaces: ['roster:AGENTS.md']);

        expect(inBoth(['roster:AGENTS.md']), ['bravo#theirs']);
      });

      test('roster: and */ are the same text, whichever is drafted', () {
        entry('marker', repo: 'bravo', surfaces: ['roster:AGENTS.md']);
        expect(inBoth(['*/AGENTS.md']), ['bravo#marker']);

        entry('wildcard', repo: 'bravo', surfaces: ['*/AGENTS.md']);
        expect(inBoth(['roster:AGENTS.md']), [
          'bravo#marker',
          'bravo#wildcard',
        ]);
      });
    });

    test('the same glob when it matches only directories', () {
      Directory(p.join(checkout('alpha'), 'packages', 'one'))
          .createSync(recursive: true);
      entry('packages', surfaces: ['packages/*']);
      entry('one-package', surfaces: ['packages/one']);

      expect(bySurface(['packages/*']), ['alpha#packages']);
    });

    test('a first segment that names the checkout directory is no register '
        'prefix', () {
      touch('alpha', 'SPEC.md');
      entry('bare', surfaces: ['SPEC.md']);
      entry('prefixed', surfaces: ['alpha/SPEC.md']);

      // Lint resolves the spelling on disk; the shared matcher does not read
      // it as SPEC.md of the register, in search and index as here.
      expect(
        DecisionLintService.surfaceMatches('alpha/SPEC.md', checkout('alpha')),
        isTrue,
      );
      expect(bySurface(['alpha/SPEC.md']), ['alpha#prefixed']);
    });

    test('a drafted */ glob is expanded in every available checkout', () {
      entry('mine');
      touch('bravo', 'lib/b.dart');
      entry('theirs', repo: 'bravo', surfaces: ['lib/b.dart']);

      expect(
        bySurface(
          ['*/lib/**'],
          registers: [register('alpha'), register('bravo')],
        ),
        ['bravo#theirs'],
      );
    });

    test('a drafted */ glob whose rest cannot be listed is compared by '
        'text', () {
      touch('alpha', 'lib/a.dart');
      entry('by-path', surfaces: ['lib/a.dart']);

      // Lint lists each whole and accepts it. Without `*/`, the first cannot
      // be listed, and the second is an absolute path to the file above.
      final absolute = '${checkout('alpha')}/lib/a.dart';
      touch('alpha', 'nested$absolute');
      for (final (slug, glob) in [
        ('empty-alternative', '*/{,lib/**}'),
        ('absolute-rest', '*/$absolute'),
      ]) {
        entry(slug, surfaces: [glob]);
        expect(
          DecisionLintService.surfaceMatches(glob, checkout('alpha')),
          isTrue,
        );
        expect(bySurface([glob]), ['alpha#$slug']);
      }
    });

    test('a drafted glob without */ is expanded in the target alone', () {
      entry('mine');
      touch('bravo', 'lib/b.dart');
      entry('theirs', repo: 'bravo', surfaces: ['lib/b.dart']);

      expect(
        bySurface(
          ['lib/**'],
          registers: [register('alpha'), register('bravo')],
        ),
        isEmpty,
      );
    });

    test('an existing */ surface governs a plain drafted path', () {
      entry('everywhere', repo: 'bravo', surfaces: ['*/lib/**']);

      expect(bySurface(['lib/a.dart'], registers: [register('bravo')]), [
        'bravo#everywhere',
      ]);
    });

    test('a register not under docs/decisions has no checkout, and is '
        'compared by text', () {
      final loose = p.join(sandbox.path, 'loose', 'rules');
      File(p.join(sandbox.path, 'loose', 'lib', 'b.dart'))
          .createSync(recursive: true);
      File(p.join(loose, 'lib', 'b.dart')).createSync(recursive: true);
      entry('by-text', directory: loose, surfaces: ['*/lib/**']);
      entry('by-path', directory: loose, surfaces: ['lib/b.dart']);

      expect(bySurface(['*/lib/**'], registers: [loose]), ['rules#by-text']);
    });

    test('a malformed existing glob hides neither the entry nor the rest', () {
      entry('half-broken', surfaces: ['lib/[', 'lib/a.dart']);
      entry('sound', surfaces: ['lib/a.dart']);

      expect(bySurface(['lib/a.dart']), ['alpha#half-broken', 'alpha#sound']);
      // Its text is still compared.
      expect(bySurface(['lib/[']), ['alpha#half-broken']);
    });
  });

  group('by title', () {
    test('two shared words that are half of the title', () {
      entry('watching', title: 'Agents never watch files');

      expect(byTitle('Agents watch large folders'), ['alpha#watching']);
    });

    test('two shared words that are less than half do not match', () {
      entry('watching', title: 'Agents never watch files');

      expect(byTitle('Agents watch large folders daily'), isEmpty);
    });

    test('one word of a longer title does not match', () {
      entry('watching', title: 'Agents never watch files');

      expect(byTitle('Agents deploy servers'), isEmpty);
      expect(byTitle('Agents deploy'), isEmpty);
    });

    test('common words do not count', () {
      entry('watching', title: 'This is not for the agents');

      expect(byTitle('This is not for the servers when deployed'), isEmpty);
    });

    test('part of a word does not count', () {
      entry('watching', title: 'Watching fileserver');

      expect(byTitle('Watch file'), isEmpty);
    });

    test('words found only in the body do not count', () {
      entry('unrelated', body: 'Agents never watch files.');

      expect(byTitle('Agents never watch files'), isEmpty);
    });

    test('case, punctuation and repeats do not matter', () {
      entry('watching', title: 'AGENTS: never `watch` files');

      expect(byTitle('watch, watch, watch (agents)'), ['alpha#watching']);
    });

    test('letters outside ASCII are letters', () {
      entry('cafe', title: 'Überprüfung des Café');

      expect(byTitle('überprüfung café'), ['alpha#cafe']);
      expect(byTitle('berpr fung caf'), isEmpty);
    });

    test('the slug counts, together with the title', () {
      entry('watch-files', title: 'Unrelated');
      entry('split-files', title: 'Watch it');

      expect(byTitle('Watch files'), [
        'alpha#split-files',
        'alpha#watch-files',
      ]);
    });

    test('one word left matches on that word', () {
      entry('watching', title: 'Agents never watch files');

      expect(byTitle('The files'), ['alpha#watching']);
      expect(byTitle('The folders'), isEmpty);
    });

    test('no word left matches nothing', () {
      entry('common', title: 'This is not for the');

      expect(byTitle('This is not for the'), isEmpty);
    });

    test('an entry with no title is compared by its slug', () {
      entry('watch-files', title: null);

      final matches = match(title: 'Watch files');
      expect(matches.byTitle.single.title, isNull);
      expect(renderDraftMatches(matches), [
        'Entries in force with a similar title:',
        '  alpha#watch-files',
      ]);
    });
  });

  test('superseded, deprecated and rejected entries are left out', () {
    for (final (slug, status) in [
      ('gone-one', 'superseded by gone-two'),
      ('gone-two', 'deprecated'),
      ('gone-three', 'rejected'),
      ('in-force', 'accepted'),
    ]) {
      entry('$slug-by-surface', status: status, surfaces: ['lib/a.dart']);
      entry('$slug-by-title', status: status, title: 'Watch files');
    }

    final matches = match(surfaces: ['lib/a.dart'], title: 'Watch files');

    expect(handles(matches.bySurface), ['alpha#in-force-by-surface']);
    expect(handles(matches.byTitle), ['alpha#in-force-by-title']);
  });

  test('an entry that matches both ways is in the surface group alone', () {
    entry('both', title: 'Watch files', surfaces: ['lib/a.dart']);

    final matches = match(surfaces: ['lib/a.dart'], title: 'Watch files');

    expect(handles(matches.bySurface), ['alpha#both']);
    expect(matches.byTitle, isEmpty);
  });

  test("every match is kept, in the reader's order", () {
    for (final repo in ['bravo', 'alpha']) {
      for (var index = 9; index >= 1; index--) {
        entry('s$index', repo: repo, surfaces: ['*/lib/a.dart']);
        entry('t$index', repo: repo, title: 'Watch files');
      }
    }
    final registers = [register('bravo'), register('alpha')];

    final matches = match(
      surfaces: ['lib/a.dart'],
      title: 'Watch files',
      registers: registers,
    );

    List<String> inReaderOrder(String prefix) => [
      for (final register in DecisionRegisterUnion.fromRegisterPaths(
        registers,
      ).registers)
        for (final entry in register.graph.entries.values)
          if (entry.slug.startsWith(prefix))
            '${register.originRegister}#${entry.slug}',
    ];
    expect(handles(matches.bySurface), hasLength(18));
    expect(handles(matches.bySurface), inReaderOrder('s'));
    expect(handles(matches.byTitle), hasLength(18));
    expect(handles(matches.byTitle), inReaderOrder('t'));
  });

  test('renders both groups, and nothing for an empty one', () {
    entry('covers', title: 'It covers', surfaces: ['lib/a.dart']);
    entry('similar', title: 'Watch files');

    expect(
      renderDraftMatches(match(surfaces: ['lib/a.dart'], title: 'Watch files')),
      [
        'Entries in force that govern these surfaces:',
        '  alpha#covers — It covers',
        'Entries in force with a similar title:',
        '  alpha#similar — Watch files',
      ],
    );
    expect(renderDraftMatches(match(surfaces: ['lib/a.dart'])), [
      'Entries in force that govern these surfaces:',
      '  alpha#covers — It covers',
    ]);
    expect(renderDraftMatches(match()), isEmpty);
  });

  test('no register to read gives no matches', () {
    final matches = match(registers: const []);

    expect(renderDraftMatches(matches), isEmpty);
    expect(matches.unparsed, isEmpty);
  });

  test('an absent register is a read failure for the caller', () {
    expect(
      () => match(registers: [register('absent')]),
      throwsA(isA<DecisionParseException>()),
    );
  });

  group('entries that do not parse', () {
    test('keep their diagnostics while the others are compared', () {
      File(p.join(register('alpha'), '2026-01-01-broken.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('no front matter\n');
      entry('sound', surfaces: ['lib/a.dart']);
      File(p.join(register('alpha'), '2026-01-01-sound.md'))
          .copySync(p.join(register('alpha'), '2026-01-02-misnamed.md'));

      final matches = match(surfaces: ['lib/a.dart']);

      expect(handles(matches.bySurface), ['alpha#sound']);
      expect(
        [
          for (final diagnostic in matches.unparsed)
            (
              p.basename(diagnostic.file),
              diagnostic.ruleId,
              diagnostic.message,
            ),
        ],
        [
          (
            '2026-01-01-broken.md',
            DecisionLintRules.entrySchema,
            'no YAML front matter',
          ),
          (
            '2026-01-02-misnamed.md',
            DecisionLintRules.identityFilename,
            'expected filename "2026-01-01-sound.md"',
          ),
        ],
      );
    });

    test('a dangling local edge is not one of them', () {
      entry('dangling', surfaces: ['lib/a.dart']);
      final file = File(p.join(register('alpha'), '2026-01-01-dangling.md'));
      file.writeAsStringSync(
        file.readAsStringSync().replaceFirst(
          '  surfaces:',
          '  updates: ["gone"]\n  surfaces:',
        ),
      );

      final matches = match(surfaces: ['lib/a.dart']);

      expect(handles(matches.bySurface), ['alpha#dangling']);
      expect(matches.unparsed, isEmpty);
    });

    test('a slug over the limit says its length, the limit and the option, '
        'and is compared under a limit that allows it', () {
      final slug = 'a' * 81;
      entry(slug, surfaces: ['lib/a.dart']);

      final refused = match(surfaces: ['lib/a.dart']);
      expect(refused.bySurface, isEmpty);
      expect(
        refused.unparsed.single.message,
        'invalid `slug`: 81 characters, over the limit of 80; '
        '--max-slug-length <n> reads a register with longer slugs',
      );

      final allowed = match(
        surfaces: ['lib/a.dart'],
        slugLimits: const DecisionSlugLimits(byRegister: {'alpha': 81}),
      );
      expect(handles(allowed.bySurface), ['alpha#$slug']);
      expect(allowed.unparsed, isEmpty);
    });
  });

  group('the registers compared', () {
    List<String> compared(
      List<String> roster, {
      required bool explicit,
      String? target,
    }) => comparedRegisterPaths(
      rosterPaths: roster,
      rosterIsExplicit: explicit,
      registerPath: target ?? register('alpha'),
      originRegister: 'alpha',
    );

    void create(String path) => Directory(path).createSync(recursive: true);

    /// Another checkout of the register `alpha`.
    String copy() => p.join(sandbox.path, 'copy', 'alpha', 'docs', 'decisions');

    for (final explicit in [true, false]) {
      group(explicit ? 'from --roster' : 'from the resolver', () {
        test('an existing target is read once, in the roster or not', () {
          create(register('alpha'));
          create(register('bravo'));

          expect(compared([register('bravo')], explicit: explicit), [
            register('bravo'),
            register('alpha'),
          ]);
          expect(
            compared([
              p.join(register('alpha'), '..', 'decisions'),
              register('bravo'),
            ], explicit: explicit),
            [register('bravo'), register('alpha')],
          );
        });

        test('an absent target is dropped, listed or not', () {
          create(register('bravo'));

          for (final roster in [
            [register('alpha'), register('bravo')],
            [register('bravo')],
          ]) {
            expect(compared(roster, explicit: explicit), [register('bravo')]);
          }
        });

        test('an existing target replaces a copy of its name', () {
          create(register('alpha'));
          create(copy());

          expect(compared([copy()], explicit: explicit), [register('alpha')]);
        });

        test('an absent target leaves an existing copy of its name', () {
          create(copy());

          expect(compared([copy()], explicit: explicit), [copy()]);
        });

        test('an existing target replaces an absent copy of its name', () {
          create(register('alpha'));

          expect(compared([copy()], explicit: explicit), [register('alpha')]);
        });
      });
    }

    test('an absent path is dropped from the resolver, kept from --roster', () {
      create(register('alpha'));

      expect(compared([register('bravo')], explicit: false), [
        register('alpha'),
      ]);
      expect(compared([register('bravo')], explicit: true), [
        register('bravo'),
        register('alpha'),
      ]);
    });

    test('with the target absent, so is an absent copy of its name', () {
      expect(compared([copy()], explicit: false), isEmpty);
      expect(compared([copy()], explicit: true), [copy()]);
    });

    test('a path whose name cannot be inferred is left to the reader', () {
      create(register('alpha'));

      expect(compared(['/'], explicit: true), ['/', register('alpha')]);
    });
  });
}
