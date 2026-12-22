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
