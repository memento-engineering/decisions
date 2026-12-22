import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _selfHostedRegister = '../../../docs/decisions';
const _fixtureRegister = 'test/fixtures/graph_register';
const _danglingRegister = 'test/fixtures/dangling_register';
const _duplicateRegister = 'test/fixtures/duplicate_register';

void main() {
  group('DecisionGraph over a fixture register', () {
    late DecisionGraph graph;

    setUpAll(() {
      graph = DecisionGraph(readRegister(_fixtureRegister));
    });

    test('keeps updates and obsoletes distinct', () {
      final update = graph
          .outgoingFrom('amendment', kind: DecisionEdgeKind.updates)
          .single;
      final obsolete = graph
          .outgoingFrom('replacement', kind: DecisionEdgeKind.obsoletes)
          .single;

      expect(update.target.slug, 'original');
      expect(update.targetReference, 'A1');
      expect(obsolete.target.slug, 'amendment');
      expect(graph.updatedBy('original').map((entry) => entry.slug), [
        'amendment',
      ]);
      expect(graph.obsoletedBy('amendment').map((entry) => entry.slug), [
        'replacement',
      ]);
      expect(graph.forceOf('original'), DecisionForce.binding);
      expect(graph.isBinding('original'), isTrue);
      expect(graph.forceOf('amendment'), DecisionForce.superseded);
      expect(graph.isBinding('amendment'), isFalse);
      expect(graph.edges, hasLength(2));
    });

    test('retains cross-register references as pending edges', () {
      final pending = graph.pendingEdges.single;

      expect(pending.source.slug, 'amendment');
      expect(pending.targetReference, 'other_repo#foreign-rule');
      expect(pending.kind, DecisionEdgeKind.updates);
      expect(graph.pendingFrom('amendment'), contains(same(pending)));
    });

    test('resolves slug and legacy id to the same entry', () {
      expect(graph.entry('A1'), same(graph.entry('original')));
      expect(graph.entry('A1').bead, 'dec-original');
      expect(graph.entry('original').legacyId, 'A1');
      expect(graph.findEntry('A1'), same(graph.entry('original')));
      expect(graph.findEntry('missing'), isNull);
    });

    test('rejects unresolved local references loudly', () {
      expect(
        () => DecisionGraph(readRegister(_danglingRegister)),
        throwsA(
          isA<DecisionGraphException>().having(
            (error) => error.message,
            'message',
            allOf(contains('dangling-source'), contains('missing-local')),
          ),
        ),
      );
    });

    test('does not mutate entries or fixture files', () {
      final files =
          Directory(_fixtureRegister).listSync().whereType<File>().toList()
            ..sort((left, right) => left.path.compareTo(right.path));
      final before = {
        for (final file in files) file.path: file.readAsStringSync(),
      };
      final entries = readRegister(_fixtureRegister);
      final amendment = entries.singleWhere(
        (entry) => entry.slug == 'amendment',
      );
      final authoredUpdates = List<String>.of(amendment.updates);
      final localGraph = DecisionGraph(entries);

      expect(localGraph.forceOf('amendment'), DecisionForce.superseded);
      expect(amendment.status, 'accepted');
      expect(amendment.updates, authoredUpdates);
      expect({
        for (final file in files) file.path: file.readAsStringSync(),
      }, equals(before));
    });
  });

  group('DecisionGraph.reportingUnresolved', () {
    test('reports an unresolved local reference and keeps it pending', () {
      final reported = <(String, String)>[];
      final graph = DecisionGraph.reportingUnresolved(
        readRegister(_danglingRegister),
        onUnresolved: (source, reference) =>
            reported.add((source.slug, reference)),
      );

      expect(reported, [('dangling-source', 'missing-local')]);
      expect(graph.edges, isEmpty);
      final pending = graph.pendingFrom('dangling-source').single;
      expect(pending.kind, DecisionEdgeKind.updates);
      expect(pending.targetReference, 'missing-local');
      expect(pending.source, same(graph.entry('dangling-source')));
      expect(graph.pendingEdges, [same(pending)]);
    });

    test('keeps the kind of each unresolved reference', () {
      final register = Directory.systemTemp.createTempSync('decisions-graph-');
      addTearDown(() => register.deleteSync(recursive: true));
      _writeLegacyEntry(
        register,
        'source-rule',
        obsoletes: 'missing-old',
        updates: 'missing-base',
      );
      final reported = <String>[];

      final graph = DecisionGraph.reportingUnresolved(
        readRegister(register.path),
        onUnresolved: (_, reference) => reported.add(reference),
      );

      expect(reported, unorderedEquals(['missing-old', 'missing-base']));
      expect(
        graph
            .pendingFrom('source-rule')
            .map((edge) => (edge.kind, edge.targetReference)),
        unorderedEquals([
          (DecisionEdgeKind.obsoletes, 'missing-old'),
          (DecisionEdgeKind.updates, 'missing-base'),
        ]),
      );
    });

    test('matches the default constructor when every local edge resolves', () {
      final entries = readRegister(_fixtureRegister);
      final expected = DecisionGraph(entries);
      final graph = DecisionGraph.reportingUnresolved(
        entries,
        onUnresolved: _failOnUnresolved,
      );

      expect(
        graph.edges.map(
          (edge) => (edge.source, edge.target, edge.targetReference, edge.kind),
        ),
        expected.edges.map(
          (edge) => (edge.source, edge.target, edge.targetReference, edge.kind),
        ),
      );
      expect(
        graph.pendingEdges.map(
          (edge) => (edge.source, edge.targetReference, edge.kind),
        ),
        expected.pendingEdges.map(
          (edge) => (edge.source, edge.targetReference, edge.kind),
        ),
      );
    });

    test('throws on a duplicate slug without calling the callback', () {
      expect(
        () => DecisionGraph.reportingUnresolved(
          readRegister(_duplicateRegister),
          onUnresolved: _failOnUnresolved,
        ),
        _throwsGraphError('duplicate slug "repeat"'),
      );
    });

    test('throws on a duplicate reference without calling the callback', () {
      final register = Directory.systemTemp.createTempSync('decisions-graph-');
      addTearDown(() => register.deleteSync(recursive: true));
      // The first entry also dangles, so a callback made before the duplicate
      // check would be seen.
      _writeLegacyEntry(register, 'first-rule', updates: 'missing-local');
      _writeLegacyEntry(register, 'second-rule');

      expect(
        () => DecisionGraph.reportingUnresolved(
          readRegister(register.path),
          onUnresolved: _failOnUnresolved,
        ),
        _throwsGraphError('duplicate reference "A1"'),
      );
    });
  });

  group('DecisionGraph obsoletes cycles', () {
    late Directory register;

    setUp(() {
      register = Directory.systemTemp.createTempSync('decisions-graph-');
      addTearDown(() => register.deleteSync(recursive: true));
    });

    void write(String slug, {String? obsoletes, String? updates}) =>
        _writeLegacyEntry(
          register,
          slug,
          obsoletes: obsoletes,
          updates: updates,
          legacyId: null,
        );

    test('a graph over a cycle builds and leaves each entry superseded', () {
      write('rule-a', obsoletes: 'rule-b');
      write('rule-b', obsoletes: 'rule-a');
      write('rule-self', obsoletes: 'rule-self');
      final entries = readRegister(register.path);

      for (final build in <DecisionGraph Function()>[
        () => DecisionGraph(entries),
        () => DecisionGraph.reportingUnresolved(
          entries,
          onUnresolved: _failOnUnresolved,
        ),
      ]) {
        expect(build, returnsNormally);
        final graph = build();
        for (final slug in ['rule-a', 'rule-b', 'rule-self']) {
          expect(graph.forceOf(slug), DecisionForce.superseded, reason: slug);
        }
      }
    });

    test('groups each cycle, sorted, and leaves out what is not on it', () {
      write('rule-d', obsoletes: 'rule-c');
      write('rule-c', obsoletes: 'rule-d');
      write('rule-b', obsoletes: 'rule-a');
      write('rule-a', obsoletes: 'rule-b, rule-c, old-rule');
      write('old-rule');
      write('rule-e', updates: 'rule-f');
      write('rule-f', updates: 'rule-e');

      final cycles = DecisionGraph(readRegister(register.path)).obsoletesCycles;

      expect(
        [
          for (final cycle in cycles) [for (final entry in cycle) entry.slug],
        ],
        [
          ['rule-a', 'rule-b'],
          ['rule-c', 'rule-d'],
        ],
      );
    });

    test('an acyclic register has none', () {
      expect(
        DecisionGraph(readRegister(_fixtureRegister)).obsoletesCycles,
        isEmpty,
      );
    });
  });

  test('self-hosted register reports seven updates and binding force', () {
    final graph = DecisionGraph(readRegister(_selfHostedRegister));
    final updatedBy = graph
        .updatedBy('the-decision-register')
        .map((entry) => entry.slug)
        .toList();

    expect(updatedBy, hasLength(7));
    expect(
      updatedBy,
      unorderedEquals([
        'madr-profile',
        'entry-identity',
        'spec-and-artifact-versioning',
        'docket-triggers',
        'lexical-precedent-search',
        'force-mutations-scope-cleanliness-to-touched-entries',
        'decisions-new-owns-the-write-mechanics',
      ]),
    );
    expect(graph.forceOf('the-decision-register'), DecisionForce.binding);
    expect(graph.isBinding('the-decision-register'), isTrue);
  });
}

void _failOnUnresolved(DecisionEntry source, String reference) =>
    fail('${source.slug} reported "$reference"');

Matcher _throwsGraphError(String message) => throwsA(
  isA<DecisionGraphException>().having(
    (error) => error.message,
    'message',
    contains(message),
  ),
);

/// Writes an accepted entry [slug] whose `legacy-id` is [legacyId], or null.
///
/// [obsoletes] and [updates] each hold one reference or a comma-separated list.
void _writeLegacyEntry(
  Directory register,
  String slug, {
  String? obsoletes,
  String? updates,
  String? legacyId = 'A1',
}) {
  File(p.join(register.path, '2026-01-01-$slug.md')).writeAsStringSync('''
---
status: accepted
date: 2026-01-01
decision-makers: [fixture]
register:
  spec: 1
  slug: $slug
  surfaces: ["lib/**"]
  obsoletes: [${obsoletes ?? ''}]
  updates: [${updates ?? ''}]
  obsoleted-by: null
  updated-by: []
  bead: null
  legacy-id: ${legacyId ?? 'null'}
---

# $slug
''');
}
