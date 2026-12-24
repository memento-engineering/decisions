import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('decisionClauses', () {
    /// The clauses of an entry whose decision outcome holds [outcome].
    List<String> clausesOf(String outcome) =>
        decisionClauses(_entry('# A rule\n\n## Decision Outcome\n\n$outcome'));

    for (final line in [
      '**D1 — a rule.** Text.',
      '**D1. A rule.** Text.',
      '**D1** Text.',
      '- **D1 — a rule.**',
      '* **D1. A rule.**',
      '+ **D1**',
      '1. **D1 — a rule.**',
      '1) **D1 — a rule.**',
      '  - **D1 — a rule.**',
    ]) {
      test('reads "$line" as D1', () {
        expect(clausesOf('$line\n'), ['D1']);
      });
    }

    test('a bold word that only starts like D<n> is not a clause', () {
      expect(clausesOf('**D1a** x\n\n**D1_b** x\n\n**Do** x\n\nD2 x\n'), [
        'outcome',
      ]);
    });

    test('D headings win over a numbered list', () {
      expect(clausesOf('**D1 — a.**\n\n1. one\n2. two\n\n**D2 — b.**\n'), [
        'D1',
        'D2',
      ]);
    });

    test('a numbered list names its items by their written numbers', () {
      expect(clausesOf('The rule.\n\n1. one\n2. two\n\n3) three\n'), [
        '1',
        '2',
        '3',
      ]);
    });

    test('a nested numbered item is not a clause', () {
      expect(
        clausesOf(
          '1. one\n   1. nested\n   2. nested\n\n   3. nested\n2. two\n'
          '\n- bullet\n  1. nested\n',
        ),
        ['1', '2'],
      );
    });

    test('an item indented short of the open content is not nested', () {
      expect(clausesOf('1. one\n  2. two\n10. ten\n   11. eleven\n'), [
        '1',
        '2',
        '10',
        '11',
      ]);
    });

    test('a wrapped line that starts with a number is not an item', () {
      expect(
        clausesOf('Ruled at the end of\n2026. It binds in\n2027. too.\n'),
        ['outcome'],
      );
      expect(clausesOf('The rules are:\n1. one\n2. two\n'), ['1', '2']);
      expect(clausesOf('1. one\nruns on\n2. two\n'), ['1', '2']);
    });

    test('an outcome of prose or bullets is one clause', () {
      expect(clausesOf('**The rule.** Text.\n'), ['outcome']);
      expect(clausesOf('- one\n- two\n'), ['outcome']);
      expect(clausesOf(''), ['outcome']);
      expect(decisionClauses(_entry('# A rule\n\n1. one\n')), ['outcome']);
    });

    test('fenced lines are not clauses', () {
      expect(
        clausesOf('1. one\n\n```markdown\n**D1 — a.**\n7. seven\n```\n2. two'),
        ['1', '2'],
      );
      expect(clausesOf('~~~\n**D1**\n1. one\n~~~\n'), ['outcome']);
    });

    test('the section ends at the next heading of level one or two', () {
      expect(
        clausesOf('1. one\n\n### More\n\n2. two\n\n## Notes\n\n3. three\n'),
        ['1', '2'],
      );
    });

    test('a setext or differently capitalised heading opens the section', () {
      expect(
        decisionClauses(
          _entry('# A rule\n\nDecision Outcome\n---\n\n1. one\n2. two\n'),
        ),
        ['1', '2'],
      );
      expect(
        decisionClauses(_entry('# A rule\n\n## Decision outcome\n\n1. one\n')),
        ['1'],
      );
    });

    test('a name that occurs twice is returned twice', () {
      expect(clausesOf('1. a\n2. b\n\nThen:\n\n1. c\n2. d\n'), [
        '1',
        '2',
        '1',
        '2',
      ]);
      expect(clausesOf('**D1** a\n\n**D1** b\n'), ['D1', 'D1']);
    });

    test('sections of one title are read as one outcome', () {
      expect(
        clausesOf(
          '1. one\n\n## Notes\n\n7. seven\n\n'
          '## Decision Outcome\n\n2. two\n',
        ),
        ['1', '2'],
      );
    });

    test('a table directly above a thematic break is no heading', () {
      expect(clausesOf('1. one\n\n| a | b |\n|---|---|\n---\n\n2. two\n'), [
        '1',
        '2',
      ]);
      // One delimiter cell under two header cells makes no table, so the
      // paragraph is a heading and ends the section.
      expect(clausesOf('1. one\n\na | b\n|---|\n---\n\n2. two\n'), ['1']);
    });

    test('a CRLF body reads as its LF form', () {
      expect(clausesOf('1. one\n   1. nested\n2. two\n'), ['1', '2']);
      expect(
        decisionClauses(
          _entry(
            '# A\n\nDecision Outcome\n---\n\n1. one\n   1. nested\n2. two\n'
                .replaceAll('\n', '\r\n'),
          ),
        ),
        ['1', '2'],
      );
    });
  });

  group('clauseMapProblems', () {
    const header =
        '| source | clause | outcome | where or why |\n|---|---|---|---|\n';

    /// The problems of [section] as the map, held by register `Alpha`, of a
    /// target whose decision outcome is [target].
    List<String> problems(
      String section, {
      String target = '1. one\n',
      String outcome = '1. one\n',
    }) => clauseMapProblems(
      successor: DecisionClauseSource(
        register: 'Alpha',
        entry: _entry(
          '# New\n\n## Decision Outcome\n\n$outcome\n$section',
          slug: 'new-rule',
        ),
      ),
      sources: [
        DecisionClauseSource(
          register: 'Alpha',
          entry: _entry(
            '# Old\n\n## Decision Outcome\n\n$target',
            slug: 'old-rule',
          ),
        ),
      ],
    );

    test('an escaped pipe is a literal one', () {
      expect(
        problems(
          '## Clause map\n\n$header'
          r'| old-rule | 1 | dropped | `a \| b` is gone |',
        ),
        isEmpty,
      );
      expect(
        problems(
          '## Clause map\n\n$header'
          r'| old-rule | 1 | carried \| dropped | 1 |',
        ).first,
        contains('outcome "carried | dropped"'),
      );
    });

    test('outer pipes are optional, and extra cells are ignored', () {
      expect(
        problems(
          '## Clause map\n\n'
          'Source | Clause | Outcome | Where or why\n'
          ':-- | --- | --- | --:\n'
          'old-rule | 1 | carried | 1 | extra\n',
        ),
        isEmpty,
      );
    });

    test('the section title matches in any case, as ATX or setext', () {
      for (final title in ['## Clause Map', 'Clause map\n---']) {
        final body = '# New\n\n$title\n\n$header| old-rule | 1 | carried | |';
        expect(hasClauseMap(_entry(body)), isTrue, reason: title);
        expect(
          problems('$title\n\n$header| old-rule | 1 | carried | |').single,
          contains('empty last column'),
          reason: title,
        );
      }
      expect(hasClauseMap(_entry('# New\n\n### Clause map\n')), isFalse);
      expect(
        hasClauseMap(_entry('# New\n\n```\n## Clause map\n```\n')),
        isFalse,
      );
    });

    test('a table inside a fence is no table', () {
      expect(
        problems(
          '## Clause map\n\n```\n$header| old-rule | 1 | carried | 1 |\n```\n',
        ).single,
        contains('"source", "clause", "outcome" and "where or why"'),
      );
    });

    test('the rows end at a blank line, and matching tables are one map', () {
      const row = '| old-rule | 1 | carried | 1 |\n';
      expect(problems('## Clause map\n\n$header\n$row'), [
        'missing clause "1" of Alpha#old-rule',
      ]);
      expect(
        problems(
          '## Clause map\n\n${header}old-rule | 1 | carried | 1\n\n'
          'And:\n\n$header| old-rule | 2 | dropped | Gone. |\n',
          target: '1. one\n2. two\n',
        ),
        isEmpty,
      );
    });

    test('a thematic break directly below the table leaves it a table', () {
      const row = '| old-rule | 1 | carried | 1 |\n';
      for (final lead in ['', 'The map:\n']) {
        expect(
          problems('## Clause map\n\n$lead$header$row---\n\nText.\n'),
          isEmpty,
          reason: lead,
        );
      }
    });

    test('sections of one title are read as one map', () {
      expect(
        problems(
          '## Clause map\n\n$header| old-rule | 1 | carried | 1 |\n\n'
          '## Notes\n\nText.\n\n'
          '## Clause map\n\n$header| old-rule | 2 | dropped | Gone. |\n',
          target: '1. one\n2. two\n',
        ),
        isEmpty,
      );
    });

    test('a clause name that occurs twice needs two rows', () {
      const target = '1. one\n\nThen:\n\n1. other\n';
      const row = '| old-rule | 1 | carried | 1 |\n';
      expect(
        problems('## Clause map\n\n$header$row', target: target).single,
        startsWith('missing clause "1" of Alpha#old-rule'),
      );
      expect(
        problems('## Clause map\n\n$header$row$row', target: target),
        isEmpty,
      );
    });

    test('a register half may hold capitals, and a second # is malformed', () {
      expect(
        problems(
          '## Clause map\n\n$header| Alpha#old-rule | 1 | carried | 1 |',
        ),
        isEmpty,
      );
      expect(
        problems(
          '## Clause map\n\n$header| Alpha#x#old-rule | 1 | carried | 1 |',
        ),
        [
          startsWith('source "Alpha#x#old-rule" is neither'),
          'missing clause "1" of Alpha#old-rule',
        ],
      );
    });

    test('a well-formed source outside the checked set is ignored', () {
      expect(
        problems(
          '## Clause map\n\n$header| old-rule | 1 | carried | 1 |\n'
          '| other-rule | D9 | kept | |\n| bravo#old-rule | 1 | | |\n',
        ),
        isEmpty,
      );
    });
  });

  group('decisions new and the clause reader find the same headings', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decisions-clauses-');
      File(p.join(sandbox.path, 'README.md')).writeAsStringSync('# x\n');
    });

    tearDown(() => sandbox.deleteSync(recursive: true));

    for (final MapEntry(key: name, value: outcome) in {
      'of two lines': '\nDecision\nOutcome\n---\n',
      'directly below an ATX heading': '### Aside\nDecision Outcome\n---\n',
    }.entries) {
      test('a setext heading $name', () {
        final result = DecisionRecordService().record(
          registerPath: p.join(sandbox.path, 'docs', 'decisions'),
          repoRoot: sandbox.path,
          draft: DecisionDraft(
            slug: 'a-rule',
            title: 'A rule',
            binds: 'A later change breaks the rule.',
            surfaces: const ['README.md'],
            decisionMakers: const ['fixture'],
            body:
                '## Context and Problem Statement\n\nWhy.\n\n'
                '$outcome\n1. one\n2. two\n',
          ),
        );

        expect(decisionClauses(parseEntry(result.path)), ['1', '2']);
      });
    }
  });
}

/// An accepted entry `a-rule` holding [body].
DecisionEntry _entry(String body, {String slug = 'a-rule'}) => DecisionEntry(
  file: 'docs/decisions/2026-01-01-$slug.md',
  body: body,
  status: 'accepted',
  date: '2026-01-01',
  spec: 1,
  slug: slug,
  surfaces: const ['lib/**'],
  obsoletes: const [],
  updates: const [],
  cachedObsoletedBy: null,
  cachedUpdatedBy: const [],
  bead: null,
  legacyId: null,
  decisionMakers: const ['fixture'],
);
