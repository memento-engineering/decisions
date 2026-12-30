import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:decisions_grid_assets/decisions_grid_assets.dart';
import 'package:grid_assets/grid_assets.dart' hide GridAssetsPack;
import 'package:grid_sdk/grid_sdk.dart' as sdk;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

final Directory _packageRoot = Directory.current;
final Directory _repoRoot = Directory(
  p.normalize(p.join(_packageRoot.path, '..', '..')),
);
final Directory _extensionRoot = Directory(
  p.join(_packageRoot.path, 'extension'),
);
final Directory _canonicalSkills = Directory(p.join(_repoRoot.path, 'skills'));
final Directory _generatedSkills = Directory(
  p.join(_extensionRoot.path, 'station_overlay', 'claude', 'skills'),
);
final Directory _canonicalRubrics = Directory(
  p.join(_repoRoot.path, 'rubrics'),
);
final Directory _generatedRubrics = Directory(
  p.join(_extensionRoot.path, 'rubrics'),
);
final Directory _stationOverlay = Directory(
  p.join(_extensionRoot.path, 'station_overlay'),
);
final Directory _decisionAlignmentFixtures = Directory(
  p.join(_packageRoot.path, 'test', 'fixtures', 'decision_alignment'),
);

List<String> _realRelativeFiles(Directory root) {
  if (!root.existsSync()) return const <String>[];
  final files =
      root
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => p.basename(file.path) != '.PLACEHOLDER')
          .map((file) => p.relative(file.path, from: root.path))
          .toList(growable: false)
        ..sort();
  return files;
}

void _expectGeneratedTreeMatches({
  required Directory canonical,
  required Directory generated,
}) {
  final canonicalFiles = _realRelativeFiles(canonical);
  expect(_realRelativeFiles(generated), canonicalFiles);
  for (final relativePath in canonicalFiles) {
    expect(
      File(p.join(generated.path, relativePath)).readAsBytesSync(),
      File(p.join(canonical.path, relativePath)).readAsBytesSync(),
      reason: relativePath,
    );
  }
}

YamlMap _manifest() =>
    loadYaml(
          File(
            p.join(_extensionRoot.path, 'mcp', 'config.yaml'),
          ).readAsStringSync(),
        )
        as YamlMap;

List<Map<Object?, Object?>> _manifestSkills(YamlMap manifest) {
  final value = manifest['skills'];
  expect(value, isA<YamlList>());
  return [
    for (final item in value as YamlList)
      Map<Object?, Object?>.from(item as YamlMap),
  ];
}

List<Map<Object?, Object?>> _manifestResources(YamlMap manifest) {
  final value = manifest['resources'];
  expect(value, isA<YamlList>());
  return [
    for (final item in value as YamlList)
      Map<Object?, Object?>.from(item as YamlMap),
  ];
}

File _fixtureSpec(String name) =>
    File(p.join(_decisionAlignmentFixtures.path, 'specs', name));

String _fixtureSurface(String spec) {
  final match = RegExp(r'^- `([^`]+)`', multiLine: true).firstMatch(spec);
  if (match == null) fail('fixture spec has no backticked Touches path');
  return match.group(1)!;
}

Future<List<Map<String, dynamic>>> _governingDecisions(String surface) async {
  final output = StringBuffer();
  final runner = CommandRunner<int>('station', 'fixture')
    ..addCommand(
      buildDecisionsCommand(
        mountedSubstationRoots: () => [
          p.join(_decisionAlignmentFixtures.path, 'registers', 'source_repo'),
          p.join(_decisionAlignmentFixtures.path, 'registers', 'policy_repo'),
        ],
        output: output,
      ),
    );

  expect(
    await runner.run(['decisions', 'index', '--json', '--surface', surface]),
    0,
  );
  final payload = jsonDecode(output.toString()) as Map<String, dynamic>;
  return (payload['decisions'] as List<dynamic>).cast<Map<String, dynamic>>();
}

void main() {
  test('manifest paths are literal, complete, and not copied at repo root', () {
    final manifest = _manifest();
    final skills = _manifestSkills(manifest);
    expect(manifest['name'], 'decisions_grid_assets');

    final declaredPaths = <String>{};
    for (final skill in skills) {
      expect(skill.keys.map((key) => '$key').toSet(), {
        'id',
        'description',
        'audience',
        'path',
        'visibility',
      });
      final id = skill['id'] as String;
      final description = skill['description'] as String;
      final audience = skill['audience'] as String;
      final path = skill['path'] as String;
      final visibility = skill['visibility'] as String;
      final definition = GridAssetsPack.definition.assets.singleWhere(
        (asset) =>
            asset.assetKey.kind == sdk.AssetKind.skill &&
            asset.assetKey.id == id,
      );
      expect(description, definition.description);
      expect(audience, id == 'ratify' ? 'operator' : 'agent');
      expect(path, 'station_overlay/claude/skills/$id/SKILL.md');
      expect(visibility, 'public');
      expect(declaredPaths.add(path), isTrue, reason: 'duplicate $path');
      expect(
        File(p.joinAll([_extensionRoot.path, ...path.split('/')])).existsSync(),
        isTrue,
        reason: path,
      );
    }

    final generatedSkillPaths = {
      for (final relativePath in _realRelativeFiles(_generatedSkills))
        if (p.basename(relativePath) == 'SKILL.md')
          'station_overlay/claude/skills/'
              '${relativePath.split(p.separator).join('/')}',
    };
    expect(declaredPaths, generatedSkillPaths);

    for (final skillDirectory
        in _canonicalSkills.listSync().whereType<Directory>()) {
      final id = p.basename(skillDirectory.path);
      expect(
        Directory(p.join(_repoRoot.path, '.claude', 'skills', id)).existsSync(),
        isFalse,
        reason: 'canonical skill $id must not have a repository-root copy',
      );
    }
  });

  test('canonical skill tree mirrors generated overlay byte for byte', () {
    final canonicalFiles = _realRelativeFiles(_canonicalSkills);
    if (canonicalFiles.isEmpty) {
      expect(
        _realRelativeFiles(_generatedSkills),
        isEmpty,
        reason: 'placeholder-only canonical tree vends no skill content',
      );
    }
    _expectGeneratedTreeMatches(
      canonical: _canonicalSkills,
      generated: _generatedSkills,
    );
  });

  test('byte sweep accepts a mirror and rejects a mismatch', () {
    final temp = Directory.systemTemp.createTempSync('decisions-overlay-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final canonical = Directory(p.join(temp.path, 'canonical'));
    final generated = Directory(p.join(temp.path, 'generated'));
    final source = File(p.join(canonical.path, 'decide', 'SKILL.md'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([0, 1, 2, 255]);
    final target = File(p.join(generated.path, 'decide', 'SKILL.md'));
    target.parent.createSync(recursive: true);
    source.copySync(target.path);

    expect(
      () => _expectGeneratedTreeMatches(
        canonical: canonical,
        generated: generated,
      ),
      returnsNormally,
    );

    target.writeAsBytesSync([0, 1, 2, 254]);
    expect(
      () => _expectGeneratedTreeMatches(
        canonical: canonical,
        generated: generated,
      ),
      throwsA(isA<TestFailure>()),
    );
  });

  test('generated asset registry is current and declares the pack', () {
    final output = StringBuffer();
    expect(
      runGridAssetsGenerator(
        packageRoot: _packageRoot.path,
        check: true,
        out: output,
      ),
      0,
      reason: output.toString(),
    );
    expect(
      output.toString(),
      'grid: 3 assets, 0 with an UNDECLARED selector\n',
    );
    expect(
      [
        for (final asset in GridAssetsPack.definition.assets)
          (
            kind: asset.assetKey.kind,
            id: asset.assetKey.id,
            audience: asset.audience,
            selector: (asset.selector as sdk.RequiresPath).relativePath,
          ),
      ],
      [
        (
          kind: sdk.AssetKind.rubric,
          id: 'decision-alignment',
          audience: sdk.AssetAudience.agent,
          selector: 'docs/decisions',
        ),
        (
          kind: sdk.AssetKind.skill,
          id: 'decide',
          audience: sdk.AssetAudience.agent,
          selector: 'docs/decisions',
        ),
        (
          kind: sdk.AssetKind.skill,
          id: 'ratify',
          audience: sdk.AssetAudience.human,
          selector: 'docs/decisions',
        ),
      ],
    );
  });

  test('stale generated registry diagnostic reaches the failure message', () {
    final temp = Directory.systemTemp.createTempSync('decisions-stale-');
    addTearDown(() => temp.deleteSync(recursive: true));
    File(p.join(temp.path, 'pubspec.yaml')).writeAsStringSync(
      'name: stale_fixture\n'
      'environment:\n'
      '  sdk: ^3.11.0\n'
      'grid:\n'
      '  assets: []\n',
    );
    final output = StringBuffer();

    final result = runGridAssetsGenerator(
      packageRoot: temp.path,
      check: true,
      out: output,
    );

    expect(result, 1);
    expect(
      output.toString(),
      'STALE lib/src/assets/grid_asset_pack.dart — '
      'run `dart run tool/generate_grid_assets.dart`\n'
      'STALE extension/mcp/config.yaml — '
      'run `dart run tool/generate_grid_assets.dart`\n'
      'grid: 0 assets, 0 with an UNDECLARED selector\n',
    );
    expect(
      File(
        p.join(temp.path, 'lib', 'src', 'assets', 'grid_asset_pack.dart'),
      ).existsSync(),
      isFalse,
    );
    expect(
      File(p.join(temp.path, 'extension', 'mcp', 'config.yaml')).existsSync(),
      isFalse,
    );
    expect(
      () => expect(result, 0, reason: output.toString()),
      throwsA(
        isA<TestFailure>().having(
          (failure) => failure.message,
          'message',
          contains(output.toString()),
        ),
      ),
    );
  });

  test('overlay installer materializes a skill into the target', () async {
    final temp = Directory.systemTemp.createTempSync('decisions-install-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final source =
        File(
            p.join(
              temp.path,
              'extension',
              'station_overlay',
              'claude',
              'skills',
              'fixture',
              'SKILL.md',
            ),
          )
          ..createSync(recursive: true)
          ..writeAsStringSync(
            '---\n'
            'name: fixture\n'
            'description: Installer fixture.\n'
            '---\n'
            '\n'
            'Fixture body.\n',
          );
    final target = Directory(p.join(temp.path, 'target'))
      ..createSync(recursive: true);
    const substation = SubstationKey('fixture');
    final registry = sdk.GridAssetRegistry(<sdk.GridAssetPackDefinition>[
      sdk.GridAssetPackDefinition(
        package: 'fixture_assets',
        assets: const <sdk.GridAssetDefinition>[
          sdk.GridAssetDefinition(
            assetKey: sdk.AssetKey(
              package: 'fixture_assets',
              kind: sdk.AssetKind.skill,
              id: 'fixture',
            ),
            description: 'Installer fixture.',
            audience: sdk.AssetAudience.agent,
            visibility: sdk.AssetVisibility.public,
            selector: sdk.AlwaysApplies(),
            artifacts: <sdk.AssetArtifact>[
              sdk.AssetArtifact(
                target: sdk.AssetDeliveryTarget.claude,
                path:
                    'extension/station_overlay/claude/skills/fixture/SKILL.md',
              ),
            ],
          ),
        ],
      ),
    ]);
    final resolution = resolveGridAssets(
      registry: registry,
      snapshot: SubstationFactsSnapshot(<SubstationKey, SubstationFacts>{
        substation: SubstationFacts(
          root: temp.path,
          packageRoots: <String, String>{'fixture_assets': temp.path},
        ),
      }),
      substation: substation,
    );

    final report = await const OverlayInstallService().install(
      resolution: resolution,
      targetRoot: target.path,
      sourceRef: 'fixture-ref',
    );

    expect(report.exitCode, 0);
    expect(report.written, hasLength(1));
    final installed = File(
      p.join(target.path, '.claude', 'skills', 'fixture', 'SKILL.md'),
    ).readAsStringSync();
    expect(installed, contains('generated from grid_assets@fixture-ref'));
    expect(installed, contains('Fixture body.'));
    expect(source.readAsStringSync(), isNot(contains('generated from')));
  });

  test('canonical decision-alignment rubric is vended byte for byte', () {
    final resources = _manifestResources(_manifest());
    expect(resources, hasLength(1));
    expect(resources.single, {
      'id': 'decision-alignment',
      'description':
          'Grades a spec against the roster-wide union of decisions '
          'governing its touched surfaces.',
      'path': 'rubrics/decision-alignment.md',
      'visibility': 'public',
    });

    _expectGeneratedTreeMatches(
      canonical: _canonicalRubrics,
      generated: _generatedRubrics,
    );
    final canonical = File(
      p.join(_canonicalRubrics.path, 'decision-alignment.md'),
    );
    final generated = File(
      p.join(_generatedRubrics.path, 'decision-alignment.md'),
    );
    expect(generated.readAsBytesSync(), canonical.readAsBytesSync());
  });

  test('decision-alignment lookup and bands follow the register contract', () {
    final rubric = File(
      p.join(_generatedRubrics.path, 'decision-alignment.md'),
    ).readAsStringSync();

    expect(
      rubric,
      contains('<station> decisions index --json --surface <repo>/<path>'),
    );
    expect(rubric, contains('with no explicit register-directory arguments'));
    expect(rubric, contains('docs/decisions/'));
    expect(rubric, isNot(contains('docs/adr/')));
    expect(
      rubric,
      contains('Every recorded decision binds. There is no pending state.'),
    );
    for (final band in ['**A**', '**B**', '**C**', '**D**', '**F**']) {
      expect(rubric, contains(band), reason: band);
    }
    expect(rubric, contains('load-bearing'));
    expect(rubric, contains('structural contradiction'));
  });

  test('decision-alignment reads the slug count as a complete union', () {
    final rubric = File(
      p.join(_generatedRubrics.path, 'decision-alignment.md'),
    ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

    expect(
      rubric,
      contains(
        'One rule is the exception: `slug.over-limit` counts entries that were '
        'read like any other, so alone it leaves the union complete. Report it '
        'and grade as usual.',
      ),
    );
    expect(
      rubric,
      contains(
        'A lookup that fails, exits non-zero, or returns a diagnostic of any '
        'rule but `slug.over-limit` is NOT an empty union.',
      ),
    );
  });

  test('decision-alignment holds a cited entry to every clause the plan '
      'bears on', () {
    final rubric = File(
      p.join(_generatedRubrics.path, 'decision-alignment.md'),
    ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

    // The rule.
    expect(
      rubric,
      contains(
        'For each entry the spec cites, read the whole entry and not only '
        'the clause the spec quotes.',
      ),
    );
    expect(
      rubric,
      contains(
        'when the plan departs from it, narrows it, or makes a statement in '
        'it untrue.',
      ),
    );
    expect(
      rubric,
      contains(
        'it quotes the clause and says in one sentence why it does or does '
        'not bind the plan.',
      ),
    );
    expect(
      rubric,
      contains(
        'a clause the plan merely complies with or does not touch is not '
        'owed a quote.',
      ),
    );

    // The bands.
    String band(String letter, String end) {
      final start = rubric.indexOf('- **$letter** —');
      return rubric.substring(start, rubric.indexOf(end, start));
    }

    expect(
      band('A', '- **B** —'),
      contains('acknowledges every other bearing clause of each cited entry'),
    );
    final b = band('B', '- **C** —');
    expect(b, contains('leaves a bearing clause unacknowledged'));
    expect(b, contains('receives B at best'));
    final d = band('D', '- **F** —');
    expect(
      d,
      contains(
        'returns a decision that plainly governs a surface this spec '
        'touches, and the spec does not cite it.',
      ),
    );
    expect(
      d,
      contains(
        'misses a bearing clause that does bind the plan, and honouring that '
        'clause would change the design.',
      ),
    );
    expect(
      band('F', '## Calibration'),
      contains('would invert or undo a load-bearing clause'),
    );

    // The worked example.
    expect(
      rubric,
      contains(
        'does not say why the second does not bind the new verb: grade **B**.',
      ),
    );
  });

  test('decision-alignment opens every cited entry and pins the edges of the '
      'clause rule', () {
    final rubric = File(
      p.join(_generatedRubrics.path, 'decision-alignment.md'),
    ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

    String section(String start, String end) {
      final from = rubric.indexOf(start);
      return rubric.substring(from, rubric.indexOf(end, from));
    }

    final rule = section('## Reading each cited entry whole', '## Bands');
    for (final sentence in [
      'take the `originPath` of its record from `<station> decisions index '
          '--json`, run without `--surface`.',
      'Report a cited entry that cannot be opened, and never grade the lane '
          'clean with it unread.',
      'A clause scoped to something else still bears when the plan does, on '
          'a neighbouring surface, what the clause forbids or denies.',
      'Where the plan makes a statement untrue, that sentence says so.',
      'Quote every unacknowledged clause in the rationale and name the part '
          'of the plan that bears on it.',
    ]) {
      expect(rule, contains(sentence));
    }
    expect(
      section('- **B** —', '- **C** —'),
      contains(
        'B covers only the silence: a missed clause that binds and would '
        'change the design is a D, and a plan that would undo a load-bearing '
        'clause is still an F.',
      ),
    );
    expect(
      rubric.substring(rubric.indexOf('## Calibration')),
      contains(
        'a register given to either verb is never skipped. A spec adds a '
        'third verb that skips a missing register.',
      ),
    );
  });

  test(
    'sibling-register contradiction fixture is F with offending slug',
    () async {
      final spec = _fixtureSpec('contradicts_sibling.md').readAsStringSync();
      final decisions = await _governingDecisions(_fixtureSurface(spec));

      expect(spec, contains('Directory.watch'));
      expect(decisions, hasLength(1));
      expect(decisions.single['originRegister'], 'policy_repo');
      expect(decisions.single['slug'], 'no-file-watching');
      final policy = File(
        p.join(
          _decisionAlignmentFixtures.path,
          'registers',
          'policy_repo',
          'docs',
          'decisions',
          '2026-01-01-no-file-watching.md',
        ),
      ).readAsStringSync();
      expect(policy, contains('Do not introduce file-system watchers'));

      final rubric = File(
        p.join(_generatedRubrics.path, 'decision-alignment.md'),
      ).readAsStringSync();
      expect(
        rubric,
        contains('grade **F** and cite `policy_repo#no-file-watching`'),
      );
    },
  );

  test('ungoverned surface fixture has no citation penalty', () async {
    final spec = _fixtureSpec('ungoverned_surface.md').readAsStringSync();
    final decisions = await _governingDecisions(_fixtureSurface(spec));

    expect(decisions, isEmpty);
    expect(spec, contains('No decision applies'));
    final rubric = File(
      p.join(_generatedRubrics.path, 'decision-alignment.md'),
    ).readAsStringSync();
    expect(rubric, contains('must not be penalised for citing no decision'));
    expect(rubric, contains('no-precedent form of grade **A**'));
  });

  test('station_overlay vends only frontmatter-led installable assets', () {
    final files = _realRelativeFiles(_stationOverlay);
    expect(files, isNotEmpty);
    for (final relativePath in files) {
      final segments = p.split(relativePath);
      expect(
        segments.length >= 2 &&
            segments.first == 'claude' &&
            (segments[1] == 'skills' || segments[1] == 'agents'),
        isTrue,
        reason:
            'the overlay installs skills and agent defs only — move '
            '"$relativePath" out of station_overlay',
      );
      final body = File(
        p.join(_stationOverlay.path, relativePath),
      ).readAsStringSync();
      expect(
        provenanceSyntaxFor(relativePath, body),
        isA<YamlFrontmatterProvenance>(),
        reason: 'unstampable overlay file: $relativePath',
      );
    }
  });

  test('every declared resource resolves outside the station overlay', () {
    final resources = _manifestResources(_manifest());
    expect(resources, isNotEmpty);
    for (final resource in resources) {
      expect(resource.keys.map((key) => '$key').toSet(), {
        'id',
        'description',
        'path',
        'visibility',
      });
      final id = resource['id'] as String;
      final path = resource['path'] as String;
      expect(path, 'rubrics/$id.md');
      expect(
        path.startsWith('station_overlay/'),
        isFalse,
        reason: 'a rubric is read at critique time, never installed: $path',
      );
      expect(
        File(p.joinAll([_extensionRoot.path, ...path.split('/')])).existsSync(),
        isTrue,
        reason: path,
      );
    }
  });

  test('packaged loader resolves the rubric by id', () {
    final loader = PackagedAssetLoader(root: _extensionRoot.path);
    expect(
      loader.loadRubric('decision-alignment'),
      File(
        p.join(_canonicalRubrics.path, 'decision-alignment.md'),
      ).readAsStringSync().trim(),
    );
  });

  test('installing this pack overlay vends both stamped skills', () async {
    final target = Directory.systemTemp.createTempSync('decisions-vend-');
    addTearDown(() => target.deleteSync(recursive: true));
    const substation = SubstationKey('decisions-grid-assets-test');
    final registry = sdk.GridAssetRegistry(<sdk.GridAssetPackDefinition>[
      GridAssetsPack.definition,
    ]);
    final factsRepository = FileSystemSubstationFactsRepository(
      roots: <SubstationKey, String>{substation: _packageRoot.path},
      registry: registry,
    );
    addTearDown(factsRepository.dispose);
    final resolution = resolveGridAssets(
      registry: registry,
      snapshot: factsRepository.current,
      substation: substation,
      rosterOverride: GridAssetRosterOverride(
        include: GridAssetsPack.assets.map((asset) => asset.assetKey),
      ),
    );

    final report = await const OverlayInstallService().install(
      resolution: resolution,
      targetRoot: target.path,
      sourceRef: 'fixture-ref',
    );

    expect(report.exitCode, 0);
    expect(report.written.map((file) => file.relativePath).toList(), [
      p.join('.claude', 'skills', 'decide', 'SKILL.md'),
      p.join('.claude', 'skills', 'ratify', 'SKILL.md'),
    ]);
    for (final id in ['decide', 'ratify']) {
      final installed = File(
        p.join(target.path, '.claude', 'skills', id, 'SKILL.md'),
      ).readAsStringSync();
      expect(installed, contains('generated from grid_assets@fixture-ref'));
      expect(installed, contains('name: $id'), reason: id);
    }
  });
}
