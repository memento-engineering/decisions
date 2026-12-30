import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _sourceRegister =
    'test/fixtures/index_registers/source_repo/docs/decisions';
const _otherRegister =
    'test/fixtures/index_registers/other_repo/docs/decisions';
const _futureRegister =
    'test/fixtures/index_registers/future_repo/docs/decisions';
const _malformedRegister =
    'test/fixtures/index_registers/malformed_repo/docs/decisions';
const _liveSlug =
    'intake-argv-rides-bdcliservice-with-a-per-key-metadata-channel';
const _malformedSlug =
    'intake-argv-rides-bdcliservice-with-a-per-key-metadata-channel-'
    'and-an-overlong-fixture-marker';
const _malformedEntry = '$_malformedRegister/2026-01-03-$_malformedSlug.md';

void main() {
  test('resolves a cross-register legacy reference in the union', () {
    final index = DecisionIndex.fromRegisterPaths([
      _sourceRegister,
      _otherRegister,
    ]);
    final source = _decision(index, 'source_repo', 'watcher-policy');

    expect(index.toJson()['spec'], decisionIndexOutputSpec);
    expect(source.toJson(), {
      'originRegister': 'source_repo',
      'originPath': _sourceRegister,
      'slug': 'watcher-policy',
      'status': 'accepted',
      'surfaces': ['lib/watcher/**'],
      'edges': [
        {
          'kind': 'updates',
          'reference': 'other_repo#A50',
          'resolution': 'resolved',
          'targetRegister': 'other_repo',
          'targetSlug': 'no-file-watching',
        },
      ],
    });
  });

  test('reports an absent cross-register target as dangling', () {
    final index = DecisionIndex.fromRegisterPaths([_sourceRegister]);
    final edge = _decision(index, 'source_repo', 'watcher-policy').edges.single;

    expect(edge.resolution, DecisionIndexEdgeResolution.dangling);
    expect(edge.targetRegister, isNull);
    expect(edge.targetSlug, isNull);
    expect(edge.toJson(), {
      'kind': 'updates',
      'reference': 'other_repo#A50',
      'resolution': 'dangling',
    });
  });

  test('filters by a roster-qualified governed surface path', () {
    final filtered = DecisionIndex.fromRegisterPaths([
      _sourceRegister,
      _otherRegister,
    ]).governing('source_repo/lib/watcher/service.dart');

    expect(
      filtered.decisions.map(
        (decision) => '${decision.originRegister}#${decision.slug}',
      ),
      ['source_repo#watcher-policy'],
    );
  });

  test('shared register union preserves index bytes and surface matching', () {
    final paths = <String>[_sourceRegister, _otherRegister];
    final direct = DecisionIndex.fromRegisterPaths(paths);
    final shared = DecisionIndex.fromUnion(
      DecisionRegisterUnion.fromRegisterPaths(paths),
    );

    expect(shared.toJson(), direct.toJson());
    expect(
      matchesDecisionSurface(
        originRegister: 'source_repo',
        surfaces: const <String>['lib/watcher/**'],
        rosterRelativePath: 'source_repo/lib/watcher/service.dart',
      ),
      isTrue,
    );
  });

  test('does not mutate any register file', () {
    final before = _snapshot([_sourceRegister, _otherRegister]);
    final index = DecisionIndex.fromRegisterPaths([
      _sourceRegister,
      _otherRegister,
    ]);

    index.toJson();
    index.governing('source_repo/lib/watcher/service.dart').toJson();

    expect(_snapshot([_sourceRegister, _otherRegister]), before);
  });

  test('declares schema versions and refuses a future entry spec', () {
    expect(decisionEntrySpecMinimum, 1);
    expect(decisionEntrySpecMaximum, 1);
    expect(decisionIndexOutputSpec, 2);
    expect(
      DecisionIndex.fromRegisterPaths([_sourceRegister]).decisions,
      isNotEmpty,
    );
    expect(
      () => DecisionIndex.fromRegisterPaths([_futureRegister]),
      throwsA(
        isA<DecisionIndexException>().having(
          (error) => error.message,
          'message',
          allOf(contains('spec 2'), contains('supported range is 1 through 1')),
        ),
      ),
    );
  });

  test('keeps a clean roster decision when a sibling entry does not parse', () {
    final union = DecisionIndex.fromRegisterPaths([
      _sourceRegister,
      _malformedRegister,
    ]);

    expect(
      union.decisions.map(
        (decision) => '${decision.originRegister}#${decision.slug}',
      ),
      unorderedEquals([
        'source_repo#watcher-policy',
        'malformed_repo#healthy-rule',
        'malformed_repo#$_liveSlug',
      ]),
    );
    final filtered = union.governing('source_repo/lib/watcher/service.dart');
    expect(
      filtered.decisions.map(
        (decision) => '${decision.originRegister}#${decision.slug}',
      ),
      ['source_repo#watcher-policy'],
    );
    expect(filtered.diagnostics.single.file, _malformedEntry);
  });

  test('index and lint share the malformed-entry reason', () {
    final indexed = DecisionIndex.fromRegisterPaths([_malformedRegister]);
    final linted = const DecisionLintService().lint(
      registerPath: _malformedRegister,
      repoRoot: '.',
    );
    final lintDiagnostic = linted.diagnostics.singleWhere(
      (diagnostic) => diagnostic.file == _malformedEntry,
    );

    expect(indexed.diagnostics.single.toJson(), lintDiagnostic.toJson());
    expect(indexed.diagnostics.single.ruleId, DecisionLintRules.entrySchema);
    expect(
      indexed.diagnostics.single.message,
      'unknown register keys: fixture-fault',
    );
  });

  test('accepts the live 62-character slug and skips a sibling that does not parse', () {
    expect(_liveSlug.length, 62);
    expect(_malformedSlug.length, 93);
    final index = DecisionIndex.fromRegisterPaths([_malformedRegister]);

    expect(index.decisions.map((decision) => decision.slug), [
      'healthy-rule',
      _liveSlug,
    ]);
    expect(index.diagnostics.single.file, _malformedEntry);
  });

  test('three slugs over the limit give one diagnostic that counts them', () {
    final sandbox = Directory.systemTemp.createTempSync('decisions-index-');
    addTearDown(() => sandbox.deleteSync(recursive: true));
    final register = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
    final slugs = [
      for (final (letter, length) in const [
        ('a', 80),
        ('b', 81),
        ('c', 82),
        ('d', 120),
      ])
        letter * length,
    ];
    for (final slug in slugs) {
      _writeSlugEntry(register, slug);
    }

    final index = DecisionIndex.fromRegisterPaths([register]);

    expect(index.decisions.map((decision) => decision.slug), slugs);
    final diagnostic = index.diagnostics.single;
    expect(diagnostic.ruleId, DecisionLintRules.slugOverLimit);
    expect(diagnostic.file, register);
    expect(
      diagnostic.message,
      '3 slug(s) over the limit of 80, read all the same: lint refuses them; '
      "--max-slug-length <n> names a register's own limit",
    );
  });

  test(
    'an over-long entry that does not parse is reported and not counted',
    () {
      final sandbox = Directory.systemTemp.createTempSync('decisions-index-');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      final register = p.join(sandbox.path, 'alpha', 'docs', 'decisions');
      _writeSlugEntry(register, 'a' * 81, unknownKey: 'odd-key');

      final index = DecisionIndex.fromRegisterPaths([register]);

      expect(index.decisions, isEmpty);
      final diagnostic = index.diagnostics.single;
      expect(diagnostic.ruleId, DecisionLintRules.entrySchema);
      expect(diagnostic.message, 'unknown register keys: odd-key');
    },
  );

  test('infers the store from a grid worktree register path', () {
    final sandbox = Directory.systemTemp.createTempSync('decisions-index-');
    try {
      final registerPath = p.join(
        sandbox.path,
        '.grid',
        'worktrees',
        'lenny',
        'lenny-0hgr',
        'docs',
        'decisions',
      );
      _createCiRegister(registerPath);

      final index = DecisionIndex.fromRegisterPaths([registerPath]);
      final decision = index.decisions.single;

      expect(decision.originRegister, 'lenny');
      expect(decision.surfaces, ['.github/workflows/ci.yaml']);
      expect(
        index
            .governing('lenny/.github/workflows/ci.yaml')
            .decisions
            .single
            .slug,
        'ci-policy',
      );
    } finally {
      sandbox.deleteSync(recursive: true);
    }
  });

  test('preserves primary-checkout and bare register names', () {
    final sandbox = Directory.systemTemp.createTempSync('decisions-index-');
    try {
      final primaryRegister = p.join(
        sandbox.path,
        'lenny',
        'docs',
        'decisions',
      );
      final bareRegister = p.join(sandbox.path, 'standalone-register');
      _createCiRegister(primaryRegister);
      _createCiRegister(bareRegister);

      expect(
        DecisionIndex.fromRegisterPaths([primaryRegister])
            .decisions
            .single
            .originRegister,
        'lenny',
      );
      expect(
        DecisionIndex.fromRegisterPaths([bareRegister])
            .decisions
            .single
            .originRegister,
        'standalone-register',
      );
    } finally {
      sandbox.deleteSync(recursive: true);
    }
  });
}

void _createCiRegister(String path) {
  final register = Directory(path)..createSync(recursive: true);
  File(p.join(register.path, '2026-09-09-ci-policy.md')).writeAsStringSync('''
---
status: accepted
date: 2026-09-09
decision-makers: [fixture]
register:
  spec: 1
  slug: ci-policy
  surfaces: [".github/workflows/ci.yaml"]
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# CI policy
''');
}

/// Writes an accepted entry with [slug] into [register].
void _writeSlugEntry(String register, String slug, {String? unknownKey}) {
  File(p.join(register, '2026-01-01-$slug.md'))
    ..createSync(recursive: true)
    ..writeAsStringSync('''
---
status: accepted
date: 2026-01-01
decision-makers: [fixture]
register:
  spec: 1
  slug: $slug
  surfaces: ["lib/**"]${unknownKey == null ? '' : '\n  $unknownKey: true'}
---

# Fixture
''');
}

IndexedDecision _decision(
  DecisionIndex index,
  String originRegister,
  String slug,
) => index.decisions.singleWhere(
  (decision) =>
      decision.originRegister == originRegister && decision.slug == slug,
);

Map<String, String> _snapshot(Iterable<String> directories) {
  final files = [
    for (final directory in directories)
      ...Directory(directory).listSync().whereType<File>(),
  ]..sort((left, right) => left.path.compareTo(right.path));
  return {for (final file in files) file.path: file.readAsStringSync()};
}
