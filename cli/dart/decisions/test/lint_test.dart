import 'dart:convert';
import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture_body.dart';

const _repoRoot = '../../..';
const _selfHosted = '../../../docs/decisions';
const _fixtures = 'test/fixtures';

void main() {
  const service = DecisionLintService();

  test('self-hosted register is clean', () {
    final result = service.lint(registerPath: _selfHosted, repoRoot: _repoRoot);
    expect(result.isClean, isTrue, reason: '${result.toJson()}');
    expect(result.diagnostics, isEmpty);
  });

  test('fixture violations have distinct files and rule ids', () {
    final cases = <String, String>{
      'dangling_register': DecisionLintRules.edgeDanglingLocal,
      'duplicate_register': DecisionLintRules.identityDuplicateSlug,
      'graph_register': DecisionLintRules.forceObsoletedBy,
      'proposed_register': DecisionLintRules.statusProposed,
    };
    for (final MapEntry(key: directory, value: ruleId) in cases.entries) {
      final result = service.lint(
        registerPath: '$_fixtures/$directory',
        repoRoot: '.',
      );
      final diagnostic = result.diagnostics.firstWhere(
        (item) => item.ruleId == ruleId,
      );
      expect(diagnostic.file, endsWith('.md'));
      expect(diagnostic.message, isNotEmpty);
    }
  });

  test(
    'schema, cross-register, cache, surface, and spec rules are complete',
    () {
      final stale = service.lint(
        registerPath: '$_fixtures/graph_register',
        repoRoot: '.',
      );
      expect(
        stale.diagnostics.map((item) => item.ruleId),
        containsAll(<String>[
          DecisionLintRules.forceObsoletedBy,
          DecisionLintRules.forceUpdatedBy,
          DecisionLintRules.forceStatus,
        ]),
      );
      expect(
        stale.diagnostics.where(
          (item) => item.message.contains('other_repo#foreign-rule'),
        ),
        isEmpty,
      );

      final expected = <String, String>{
        'schema_register': DecisionLintRules.entrySchema,
        'surface_register': DecisionLintRules.surfaceUnmatched,
        'future_spec_register': DecisionLintRules.specUnsupported,
      };
      for (final MapEntry(key: directory, value: ruleId) in expected.entries) {
        final result = service.lint(
          registerPath: '$_fixtures/$directory',
          repoRoot: '.',
        );
        expect(result.diagnostics.map((item) => item.ruleId), contains(ruleId));
      }
    },
  );

  test('forceBlockers holds the findings that stopped the force check', () {
    DecisionLintResult lint(String register) =>
        service.lint(registerPath: '$_fixtures/$register', repoRoot: '.');
    bool isForce(DecisionLintDiagnostic item) =>
        item.ruleId.startsWith('force.');

    for (final register in [
      'schema_register',
      'dangling_register',
      'duplicate_register',
    ]) {
      final result = lint(register);
      expect(result.forceBlockers, isNotEmpty, reason: register);
      expect(
        DecisionLintRules.stopForceCheck,
        containsAll({for (final item in result.forceBlockers) item.ruleId}),
        reason: register,
      );
      expect(result.diagnostics.where(isForce), isEmpty, reason: register);
    }

    final checked = lint('graph_register');
    expect(checked.forceBlockers, isEmpty);
    expect(checked.diagnostics.where(isForce), isNotEmpty);

    DecisionEntry retired(String status) => DecisionEntry(
      file: '2026-01-01-old-rule.md',
      body: '# Old rule',
      status: status,
      date: '2026-01-01',
      spec: 1,
      slug: 'old-rule',
      surfaces: const ['README.md'],
      obsoletes: const [],
      updates: const [],
      cachedObsoletedBy: null,
      cachedUpdatedBy: const [],
      bead: null,
      legacyId: null,
      decisionMakers: const [],
    );
    expect(
      decisionPruneCommand(retired('superseded by new-rule')),
      'decisions prune old-rule',
    );
    expect(
      decisionPruneCommand(retired('deprecated')),
      'decisions prune old-rule --successor <slug>',
    );
  });

  test('roster-wide exemption matches only marked unmatched surfaces', () {
    const marked = DecisionLintDiagnostic(
      ruleId: DecisionLintRules.surfaceUnmatched,
      file: 'docs/decisions/marked.md',
      message: 'surface "roster:CLAUDE.md" matched no filesystem entry',
    );
    const unmarked = DecisionLintDiagnostic(
      ruleId: DecisionLintRules.surfaceUnmatched,
      file: 'docs/decisions/unmarked.md',
      message: 'surface "CLAUDE.md" matched no filesystem entry',
    );
    const differentRule = DecisionLintDiagnostic(
      ruleId: DecisionLintRules.entrySchema,
      file: 'docs/decisions/schema.md',
      message: 'surface "roster:CLAUDE.md" matched no filesystem entry',
    );

    expect(isRosterWideSurfaceUnmatched(marked), isTrue);
    expect(isRosterWideSurfaceUnmatched(unmarked), isFalse);
    expect(isRosterWideSurfaceUnmatched(differentRule), isFalse);
  });

  test('deprecated updated target is lint-clean', () {
    final sandbox = Directory.systemTemp.createTempSync('decision-lint-force-');
    try {
      final register = Directory(p.join(sandbox.path, 'docs', 'decisions'))
        ..createSync(recursive: true);
      _writeUpdatedEntry(
        register,
        day: 1,
        slug: 'target',
        status: 'deprecated',
        updatedBy: const ['amendment'],
      );
      _writeUpdatedEntry(
        register,
        day: 2,
        slug: 'amendment',
        updates: const ['target'],
      );

      final result = service.lint(registerPath: register.path, repoRoot: '.');

      expect(result.isClean, isTrue, reason: '${result.toJson()}');
      expect(result.diagnostics, isEmpty);
    } finally {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    }
  });

  test('updated target rejects every other non-accepted status', () {
    for (final status in <String>[
      'rejected',
      'proposed',
      'superseded by stale-rule',
    ]) {
      final sandbox = Directory.systemTemp.createTempSync(
        'decision-lint-force-',
      );
      try {
        final register = Directory(p.join(sandbox.path, 'docs', 'decisions'))
          ..createSync(recursive: true);
        _writeUpdatedEntry(
          register,
          day: 1,
          slug: 'target',
          status: status,
          updatedBy: const ['amendment'],
        );
        _writeUpdatedEntry(
          register,
          day: 2,
          slug: 'amendment',
          updates: const ['target'],
        );

        final result = service.lint(registerPath: register.path, repoRoot: '.');
        final targetRules = result.diagnostics
            .where(
              (diagnostic) => diagnostic.file.endsWith('2026-01-01-target.md'),
            )
            .map((diagnostic) => diagnostic.ruleId);

        expect(
          targetRules,
          contains(DecisionLintRules.forceStatus),
          reason: '$status: ${result.toJson()}',
        );
      } finally {
        if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
      }
    }
  });

  group('surface.unmatched applies only to an entry in force', () {
    late Directory sandbox;
    late Directory register;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decision-lint-in-force-');
      register = Directory(p.join(sandbox.path, 'docs', 'decisions'))
        ..createSync(recursive: true);
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    test('an entry out of force may name surfaces that match nothing', () {
      _writeUpdatedEntry(
        register,
        day: 1,
        slug: 'old-rule',
        status: 'superseded by replacement',
        obsoletedBy: 'replacement',
        surfaces: const ['no-such-dir/**'],
      );
      _writeUpdatedEntry(
        register,
        day: 2,
        slug: 'replacement',
        obsoletes: const ['old-rule'],
      );
      _writeUpdatedEntry(
        register,
        day: 3,
        slug: 'vacated-rule',
        status: 'deprecated',
        surfaces: const ['no-such-dir/**'],
      );
      _writeUpdatedEntry(
        register,
        day: 4,
        slug: 'rejected-rule',
        status: 'rejected',
        surfaces: const ['no-such-dir/**'],
      );

      final result = service.lint(registerPath: register.path, repoRoot: '.');

      expect(result.isClean, isTrue, reason: '${result.toJson()}');
      expect(result.diagnostics, isEmpty);
    });

    test('an entry in force must still resolve its surfaces', () {
      _writeUpdatedEntry(
        register,
        day: 1,
        slug: 'base-rule',
        updatedBy: const ['amendment'],
        surfaces: const ['no-such-dir/**'],
      );
      _writeUpdatedEntry(
        register,
        day: 2,
        slug: 'amendment',
        updates: const ['base-rule'],
      );
      _writeUpdatedEntry(
        register,
        day: 3,
        slug: 'plain-rule',
        surfaces: const ['no-such-dir/**'],
      );
      _writeUpdatedEntry(
        register,
        day: 4,
        slug: 'proposed-rule',
        status: 'proposed',
        surfaces: const ['no-such-dir/**'],
      );

      final result = service.lint(registerPath: register.path, repoRoot: '.');
      final unmatched = result.diagnostics
          .where((item) => item.ruleId == DecisionLintRules.surfaceUnmatched)
          .toList();

      expect(
        unmatched.map((item) => p.basename(item.file)),
        unorderedEquals(<String>[
          '2026-01-01-base-rule.md',
          '2026-01-03-plain-rule.md',
          '2026-01-04-proposed-rule.md',
        ]),
        reason: '${result.toJson()}',
      );
      for (final item in unmatched) {
        expect(
          item.message,
          'surface "no-such-dir/**" matched no filesystem entry',
        );
      }
      expect(
        result.diagnostics
            .where((item) => item.ruleId == DecisionLintRules.statusProposed)
            .map((item) => p.basename(item.file)),
        ['2026-01-04-proposed-rule.md'],
      );
    });
  });

  group('retired.body-present', () {
    late Directory sandbox;
    late Directory register;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decision-lint-retired-');
      register = Directory(p.join(sandbox.path, 'docs', 'decisions'))
        ..createSync(recursive: true);
      _writeUpdatedEntry(
        register,
        day: 2,
        slug: 'replacement',
        obsoletes: const ['old-rule'],
      );
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    /// Writes one retired entry per force, each with [body] or its own stub.
    void writeRetired({String? body}) {
      _writeUpdatedEntry(
        register,
        day: 1,
        slug: 'old-rule',
        status: 'superseded by replacement',
        obsoletedBy: 'replacement',
        body: body,
      );
      _writeUpdatedEntry(
        register,
        day: 3,
        slug: 'vacated-rule',
        status: 'deprecated',
        body: body,
      );
      _writeUpdatedEntry(
        register,
        day: 4,
        slug: 'rejected-rule',
        status: 'rejected',
        body: body,
      );
    }

    /// Each diagnostic as its file name, rule id and message.
    List<(String, String, String)> lint() => [
      for (final item
          in service
              .lint(registerPath: register.path, repoRoot: '.')
              .diagnostics)
        (p.basename(item.file), item.ruleId, item.message),
    ];

    const message = 'the retired entry still has its text; cut it with';

    test('reports authored text under every retired status', () {
      writeRetired(body: '# A rule\n\nDo the thing.\n');

      expect(lint(), [
        (
          '2026-01-01-old-rule.md',
          'retired.body-present',
          '$message "decisions prune old-rule"',
        ),
        (
          '2026-01-03-vacated-rule.md',
          'retired.body-present',
          '$message "decisions prune vacated-rule --successor <slug>"',
        ),
        (
          '2026-01-04-rejected-rule.md',
          'retired.body-present',
          '$message "decisions prune rejected-rule"',
        ),
      ]);
    });

    test('reports nothing for each correct stub, nor for an accepted '
        'entry', () {
      writeRetired();

      expect(lint(), isEmpty);
    });

    for (final (name, status, stubStatus, added) in [
      (
        'a stub with text below it',
        'superseded by replacement',
        'superseded by replacement',
        '\nThe old rule still helps.\n',
      ),
      (
        'a stub naming another successor than its status',
        'superseded by replacement',
        'superseded by other-rule',
        '',
      ),
    ]) {
      test('reports $name', () {
        final stub = retiredStub(
          status: stubStatus,
          path: 'docs/decisions/2026-01-01-old-rule.md',
        );
        _writeUpdatedEntry(
          register,
          day: 1,
          slug: 'old-rule',
          status: status,
          obsoletedBy: 'replacement',
          body: '$stub$added',
        );

        expect(lint().map((item) => (item.$1, item.$2)), [
          ('2026-01-01-old-rule.md', DecisionLintRules.retiredBodyPresent),
        ]);
      });
    }
  });

  group('edge.obsoletes-cycle', () {
    late Directory sandbox;
    late Directory register;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decision-lint-cycle-');
      register = Directory(p.join(sandbox.path, 'docs', 'decisions'))
        ..createSync(recursive: true);
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    /// Writes [slug] as the stub [successor] superseded, itself obsoleting
    /// [obsoletes].
    void writeSuperseded(
      String slug, {
      required int day,
      required String successor,
      List<String> obsoletes = const [],
      String? legacyId,
    }) => _writeUpdatedEntry(
      register,
      day: day,
      slug: slug,
      status: 'superseded by $successor',
      obsoletes: obsoletes,
      obsoletedBy: successor,
      legacyId: legacyId,
    );

    /// Each diagnostic as its file name, rule id and message.
    List<(String, String, String)> lint() => [
      for (final item
          in service
              .lint(registerPath: register.path, repoRoot: '.')
              .diagnostics)
        (p.basename(item.file), item.ruleId, item.message),
    ];

    const pairMessage =
        'obsoletes edges form a cycle through "rule-a", "rule-b": no entry on '
        'it is in force';
    const pairFindings = [
      ('2026-01-01-rule-a.md', 'edge.obsoletes-cycle', pairMessage),
      ('2026-01-02-rule-b.md', 'edge.obsoletes-cycle', pairMessage),
    ];

    test('reports both of two entries that obsolete each other', () {
      writeSuperseded(
        'rule-a',
        day: 1,
        successor: 'rule-b',
        obsoletes: ['rule-b'],
      );
      writeSuperseded(
        'rule-b',
        day: 2,
        successor: 'rule-a',
        obsoletes: ['rule-a'],
      );

      expect(lint(), pairFindings);
    });

    test('reports each entry of a cycle of three', () {
      writeSuperseded(
        'rule-a',
        day: 1,
        successor: 'rule-c',
        obsoletes: ['rule-b'],
      );
      writeSuperseded(
        'rule-b',
        day: 2,
        successor: 'rule-a',
        obsoletes: ['rule-c'],
      );
      writeSuperseded(
        'rule-c',
        day: 3,
        successor: 'rule-b',
        obsoletes: ['rule-a'],
      );

      const message =
          'obsoletes edges form a cycle through "rule-a", "rule-b", "rule-c": '
          'no entry on it is in force';
      expect(lint(), [
        ('2026-01-01-rule-a.md', 'edge.obsoletes-cycle', message),
        ('2026-01-02-rule-b.md', 'edge.obsoletes-cycle', message),
        ('2026-01-03-rule-c.md', 'edge.obsoletes-cycle', message),
      ]);
    });

    test('reports an entry that obsoletes itself', () {
      writeSuperseded(
        'rule-a',
        day: 1,
        successor: 'rule-a',
        obsoletes: ['rule-a'],
      );

      expect(lint(), [
        (
          '2026-01-01-rule-a.md',
          'edge.obsoletes-cycle',
          'obsoletes edges form a cycle through "rule-a": no entry on it is in '
              'force',
        ),
      ]);
    });

    test('reports a cycle authored through a legacy id', () {
      writeSuperseded('rule-a', day: 1, successor: 'rule-b', obsoletes: ['A7']);
      writeSuperseded(
        'rule-b',
        day: 2,
        successor: 'rule-a',
        obsoletes: ['rule-a'],
        legacyId: 'A7',
      );

      expect(lint(), pairFindings);
    });

    test('leaves out an entry superseded from the cycle but not on it', () {
      writeSuperseded(
        'rule-a',
        day: 1,
        successor: 'rule-b',
        obsoletes: ['rule-b', 'old-rule'],
      );
      writeSuperseded(
        'rule-b',
        day: 2,
        successor: 'rule-a',
        obsoletes: ['rule-a'],
      );
      writeSuperseded('old-rule', day: 3, successor: 'rule-a');

      expect(lint(), pairFindings);
    });

    test('reports nothing for a chain that ends in force, nor for entries '
        'that update each other', () {
      writeSuperseded('rule-a', day: 1, successor: 'rule-b');
      writeSuperseded(
        'rule-b',
        day: 2,
        successor: 'rule-c',
        obsoletes: ['rule-a'],
      );
      _writeUpdatedEntry(
        register,
        day: 3,
        slug: 'rule-c',
        obsoletes: ['rule-b'],
      );
      _writeUpdatedEntry(
        register,
        day: 4,
        slug: 'rule-d',
        updates: ['rule-e'],
        updatedBy: ['rule-e'],
      );
      _writeUpdatedEntry(
        register,
        day: 5,
        slug: 'rule-e',
        updates: ['rule-d'],
        updatedBy: ['rule-d'],
      );

      expect(lint(), isEmpty);
    });
  });

  group('--max-slug-length', () {
    final longSlug = '${'a' * 59}-${'b' * 60}';
    late Directory sandbox;
    late String root;
    late String reg;
    late StringBuffer output;
    late StringBuffer error;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('decisions-max-slug-');
      root = p.join(sandbox.path, 'long_repo');
      reg = p.join(root, 'docs', 'decisions');
      File(p.join(root, 'README.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('# fixture\n');
      _writeLongEntry(reg, longSlug);
      output = StringBuffer();
      error = StringBuffer();
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    Future<int> run(
      List<String> args, {
      DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
    }) => DecisionsCommandRunner(
      output: output,
      error: error,
      registerPaths: () => [reg],
      slugLimits: slugLimits,
    ).run(args);

    test(
      'lint reads the long slug under the flag, and not without it',
      () async {
        expect(
          await run([
            'lint',
            reg,
            '--repo-root',
            root,
            '--max-slug-length',
            '160',
          ]),
          0,
        );
        expect(output.toString(), contains(': clean'));

        output.clear();
        expect(await run(['lint', reg, '--repo-root', root]), 1);
        expect(output.toString(), contains('[entry.schema] invalid `slug`'));
      },
    );

    test('index lists the long slug under the flag, and counts it without '
        'it', () async {
      expect(
        await run(['index', '--json', '--max-slug-length', '160', reg]),
        0,
      );
      final limited = jsonDecode(output.toString()) as Map<String, Object?>;
      expect((limited['decisions']! as List).map((d) => (d as Map)['slug']), [
        longSlug,
      ]);
      expect(limited['diagnostics'], isEmpty);

      output.clear();
      expect(await run(['index', '--json', reg]), 0);
      final unlimited = jsonDecode(output.toString()) as Map<String, Object?>;
      expect((unlimited['decisions']! as List).map((d) => (d as Map)['slug']), [
        longSlug,
      ]);
      expect(
        ((unlimited['diagnostics']! as List).single as Map)['message'],
        _overLimitMessage(80),
      );
    });

    test('search finds the long slug under the flag, and counts it without '
        'it', () async {
      expect(await run(['search', '--max-slug-length', '160', 'aaaa']), 0);
      expect(output.toString(), contains('long_repo#$longSlug'));
      expect(output.toString(), contains('1 hit(s)'));
      expect(error.toString(), isEmpty);

      output.clear();
      expect(await run(['search', 'aaaa']), 0);
      expect(output.toString(), contains('long_repo#$longSlug'));
      expect(output.toString(), contains('1 hit(s)'));
      expect(
        error.toString(),
        '$reg: [slug.over-limit] ${_overLimitMessage(80)}\n',
      );
    });

    test('a limit that fits every slug yields no diagnostic, explicit or '
        'composed', () async {
      Future<(List<Object?>, String)> read(
        List<String> flag,
        DecisionSlugLimits slugLimits,
      ) async {
        output.clear();
        expect(
          await run(['index', '--json', ...flag, reg], slugLimits: slugLimits),
          0,
        );
        final decoded = jsonDecode(output.toString()) as Map<String, Object?>;
        error.clear();
        expect(
          await run(['search', ...flag, 'aaaa'], slugLimits: slugLimits),
          0,
        );
        return (decoded['diagnostics']! as List<Object?>, error.toString());
      }

      for (final (flag, limits) in const [
        (['--max-slug-length', '120'], DecisionSlugLimits()),
        (<String>[], DecisionSlugLimits(byRegister: {'long_repo': 120})),
      ]) {
        final (diagnostics, printed) = await read(flag, limits);
        expect(diagnostics, isEmpty, reason: '$flag');
        expect(printed, isEmpty, reason: '$flag');
      }
      for (final (flag, limits) in const [
        (['--max-slug-length', '119'], DecisionSlugLimits()),
        (<String>[], DecisionSlugLimits(byRegister: {'long_repo': 119})),
      ]) {
        final (diagnostics, printed) = await read(flag, limits);
        expect(
          (diagnostics.single! as Map)['message'],
          _overLimitMessage(119),
          reason: '$flag',
        );
        expect(printed, contains(_overLimitMessage(119)), reason: '$flag');
      }
    });

    test('a composed limit reaches lint, and an explicit flag wins', () async {
      const composed = DecisionSlugLimits(byRegister: {'long_repo': 160});
      expect(
        await run(['lint', reg, '--repo-root', root], slugLimits: composed),
        0,
      );
      expect(output.toString(), contains(': clean'));

      output.clear();
      expect(
        await run([
          'lint',
          reg,
          '--repo-root',
          root,
          '--max-slug-length',
          '80',
        ], slugLimits: composed),
        1,
      );
      expect(output.toString(), contains('[entry.schema] invalid `slug`'));
    });

    for (final value in ['0', 'abc', '-3']) {
      test('--max-slug-length $value is a usage error', () async {
        expect(
          await run([
            'lint',
            reg,
            '--repo-root',
            root,
            '--max-slug-length',
            value,
          ]),
          DecisionsCommandRunner.usageExitCode,
        );
        expect(
          error.toString(),
          contains('--max-slug-length must be a positive integer'),
        );
        expect(output.toString(), isEmpty);
      });
    }
  });

  group('a slug over the limit', () {
    final longSlug = '${'a' * 40}-${'b' * 40}';
    late Directory sandbox;
    late String root;
    late String reg;
    late StringBuffer output;
    late StringBuffer error;

    setUp(() {
      expect(longSlug, hasLength(81));
      sandbox = Directory.systemTemp.createTempSync('decisions-over-limit-');
      root = p.join(sandbox.path, 'long_repo');
      reg = p.join(root, 'docs', 'decisions');
      Directory(reg).createSync(recursive: true);
      File(p.join(root, 'README.md')).writeAsStringSync('# fixture\n');
      output = StringBuffer();
      error = StringBuffer();
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    Future<int> run(List<String> args) => DecisionsCommandRunner(
      output: output,
      error: error,
      registerPaths: () => [reg],
    ).run(args);

    test('names the length, the limit and the option for a slug over the '
        'limit', () async {
      _writeLongEntry(reg, longSlug);

      expect(await run(['lint', reg, '--repo-root', root]), 1);
      expect(
        output.toString(),
        contains(
          '[entry.schema] invalid `slug`: 81 characters, over the limit of 80; '
          '--max-slug-length <n> reads a register with longer slugs\n',
        ),
      );
      expect(output.toString(), isNot(contains('slug.over-limit')));
      expect(
        DecisionLintRules.stopForceCheck,
        isNot(contains(DecisionLintRules.slugOverLimit)),
      );
    });

    test('reads the same slug under a limit of its own length', () async {
      _writeLongEntry(reg, longSlug);

      expect(
        await run([
          'lint',
          reg,
          '--repo-root',
          root,
          '--max-slug-length',
          '81',
        ]),
        0,
      );
      expect(output.toString(), contains(': clean'));
      expect(output.toString(), isNot(contains('entry.schema')));
    });

    test('a slug that is not kebab-case keeps its message at any length', () {
      for (final slug in ['Not_Kebab', 'A' * 81]) {
        _writeLongEntry(reg, slug);

        final result = const DecisionLintService().lint(
          registerPath: reg,
          repoRoot: root,
        );

        expect(result.diagnostics.map((item) => (item.ruleId, item.message)), [
          (DecisionLintRules.entrySchema, 'invalid `slug`'),
        ], reason: slug);
        File(p.join(reg, '2026-11-05-$slug.md')).deleteSync();
      }
    });

    /// The message of each `edge.dangling-local` finding, keyed by the base
    /// name of the file it is on. Fails when a file has more than one.
    Map<String, String> danglingMessages() {
      final result = const DecisionLintService().lint(
        registerPath: reg,
        repoRoot: root,
      );
      final messages = <String, String>{};
      for (final item in result.diagnostics) {
        if (item.ruleId != DecisionLintRules.edgeDanglingLocal) continue;
        final name = p.basename(item.file);
        expect(messages, isNot(contains(name)));
        messages[name] = item.message;
      }
      return messages;
    }

    void writeUnparsed(String name) =>
        File(p.join(reg, name)).writeAsStringSync('no front matter\n');

    void writeUpdating(String target, {required int day}) => _writeUpdatedEntry(
      Directory(reg),
      day: day,
      slug: 'source-$day',
      updates: [target],
      surfaces: ['README.md'],
    );

    test('names the unparsed file a reference points at', () {
      _writeLongEntry(reg, longSlug);
      writeUnparsed('2026-11-05-broken-rule.md');
      writeUpdating(longSlug, day: 1);
      writeUpdating('broken-rule', day: 2);

      expect(danglingMessages(), {
        '2026-01-01-source-1.md':
            'authored reference "$longSlug" does not resolve: '
            '2026-11-05-$longSlug.md holds it and does not parse',
        '2026-01-02-source-2.md':
            'authored reference "broken-rule" does not resolve: '
            '2026-11-05-broken-rule.md holds it and does not parse',
      });
    });

    test('keeps the message when no unparsed file is named for the '
        'reference', () {
      writeUnparsed('2026-11-05-other-missing-rule.md');
      writeUnparsed('2026-11-05-A7.md');
      writeUpdating('missing-rule', day: 1);
      writeUpdating('A7', day: 2);
      writeUpdating('absent-rule', day: 3);

      expect(danglingMessages(), {
        '2026-01-01-source-1.md':
            'authored reference "missing-rule" does not resolve',
        '2026-01-02-source-2.md': 'authored reference "A7" does not resolve',
        '2026-01-03-source-3.md':
            'authored reference "absent-rule" does not resolve',
      });
    });
  });
}

/// The message that counts one slug over [limit].
String _overLimitMessage(int limit) =>
    '1 slug(s) over the limit of $limit, read all the same: lint refuses them; '
    "--max-slug-length <n> names a register's own limit";

/// Writes an accepted entry dated 2026-11-05 governing `README.md`.
void _writeLongEntry(String register, String slug) {
  File(p.join(register, '2026-11-05-$slug.md'))
    ..createSync(recursive: true)
    ..writeAsStringSync('''
---
status: accepted
date: 2026-11-05
decision-makers: ["nico"]
consulted: []
informed: []
register:
  spec: 1
  slug: "$slug"
  surfaces:
    - "README.md"
  obsoletes: []
  updates: []
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: null
---

# A long rule

## Context and Problem Statement

Fixture.

## Decision Outcome

Fixture.
''');
}

File _writeUpdatedEntry(
  Directory register, {
  required int day,
  required String slug,
  String status = 'accepted',
  List<String> updates = const [],
  List<String> updatedBy = const [],
  List<String> surfaces = const ['test/**'],
  List<String> obsoletes = const [],
  String? obsoletedBy,
  String? legacyId,
  String? body,
}) {
  final date = '2026-01-${day.toString().padLeft(2, '0')}';
  final file = File(p.join(register.path, '$date-$slug.md'));
  file.writeAsStringSync(
    '''
---
status: $status
date: $date
decision-makers: [fixture]
register:
  spec: 1
  slug: $slug
  surfaces: [${surfaces.map((surface) => '"$surface"').join(', ')}]
  obsoletes: [${obsoletes.join(', ')}]
  updates: [${updates.join(', ')}]
  obsoleted-by: ${obsoletedBy ?? 'null'}
  updated-by: [${updatedBy.join(', ')}]
  bead: null
  legacy-id: ${legacyId ?? 'null'}
---

${body ?? fixtureBody(status: status, path: 'docs/decisions/$date-$slug.md', authored: '# $slug\n')}''',
  );
  return file;
}
