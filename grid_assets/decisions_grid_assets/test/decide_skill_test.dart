import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:decisions_grid_assets/decisions_grid_assets.dart'
    show GridAssetsPack;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

final Directory _packageRoot = Directory.current;
final Directory _repoRoot = Directory(
  p.normalize(p.join(_packageRoot.path, '..', '..')),
);
final File _canonicalSkill = File(
  p.join(_repoRoot.path, 'skills', 'decide', 'SKILL.md'),
);

final RegExpMatch _parts = RegExp(
  r'^---\n(.*?)\n---\n\n?(.*)$',
  dotAll: true,
).firstMatch(_canonicalSkill.readAsStringSync())!;

String get _description =>
    (loadYaml(_parts.group(1)!) as YamlMap)['description'] as String;

String get _body => _parts.group(2)!;

String _fold(String text) => text.replaceAll(RegExp(r'\s+'), ' ');

/// [_body] with every run of whitespace folded to one space, so a cue does
/// not depend on where the prose wraps.
String get _prose => _fold(_body);

/// The one fenced `sh` block that shows the `decisions new` call.
String get _writeCall => RegExp(
  r'```sh\n(decisions new .*?)```',
  dotAll: true,
).firstMatch(_body)!.group(1)!;

/// The flags `decisions new` actually accepts.
final Set<String> _newFlags = {
  for (final name in DecisionNewCommand().argParser.options.keys) '--$name',
};

/// What each of the three trigger passages says warrants an entry.
const _warranted = [
  'explicitly ruled on something',
  'asked for it to be recorded',
  'lasting rule',
  'later agents must comply with or be graded against',
  'would be wrong to change without a ruling',
];

/// What each of the three trigger passages says an entry is not for.
const _exclusions = [
  'build plans',
  'instructions from a person to build something',
  'configuration within rules that already exist',
  'ticket or work-item contents',
  'routine naming or placement inside the change at hand',
];

/// The whole ruled description. A change to it is a change to when agents
/// record, so it has to be made here as well.
const _ruledDescription =
    'Use when a person has explicitly ruled on something or asked for it to '
    'be recorded, or when a decision sets a lasting rule that later agents '
    'must comply with or be graded against, which would be wrong to change '
    'without a ruling. Records it in the decision register - choose the '
    'narrowest governed surfaces, honest authorship and the right edge, then '
    'write the entry with decisions new. Not for build plans, instructions '
    'from a person to build something, configuration within rules that '
    'already exist, ticket or work-item contents, or routine naming or '
    'placement inside the change at hand, unless a person explicitly asks for '
    "a record. Not for changing an existing decision's force; that is the "
    'ratify skill.';

/// The paragraph right under the guide's title.
String get _firstParagraph => _fold(_body.split('\n\n')[1]);

/// The section that says when an entry is warranted.
String get _warrantedSection => _fold(
  _body
      .split('\n## ')
      .singleWhere((part) => part.startsWith('When an entry is warranted\n')),
);

void _expectTrigger(String passage) {
  for (final cue in [..._warranted, ..._exclusions]) {
    expect(passage, contains(cue), reason: cue);
  }
  expect(passage, isNot(contains('placement, naming, seam')));
}

void main() {
  test('the description leads with when to use it, and when not', () {
    expect(
      _description,
      startsWith(
        'Use when a person has explicitly ruled on something or asked for it '
        'to be recorded,',
      ),
    );
    expect(_description, contains('decisions new'));
    expect(
      _description,
      endsWith(
        "Not for changing an existing decision's force; "
        'that is the ratify skill.',
      ),
    );
  });

  test('trigger: the description names both cases and every exclusion', () {
    _expectTrigger(_description);
    expect(_description.length, lessThanOrEqualTo(1024));
  });

  test('the description is the ruled text, word for word', () {
    expect(_description, _ruledDescription);
  });

  test('trigger: the packaged description is the canonical one', () {
    expect(GridAssetsPack.skillDecide.description, _description);
  });

  test('trigger: the first paragraph names both cases and every exclusion', () {
    _expectTrigger(_firstParagraph);
    expect(_firstParagraph, startsWith('Record a decision promptly once'));
    expect(_body, isNot(contains('the moment it is made')));
  });

  test('trigger: the warranted section tells a ruling from an instruction', () {
    _expectTrigger(_warrantedSection);
    for (final cue in [
      'A ruling settles a question that later work is held to.',
      'An instruction to build says what to make now, and is not a ruling '
          'merely because a person gave it.',
      'record that rule alone, not the instruction',
      'When a person explicitly asks for something to be recorded, the first '
          'case applies and the exclusions do not override it.',
      "An agent may record one without a person's ruling.",
    ]) {
      expect(_warrantedSection, contains(cue), reason: cue);
    }
  });

  test('the body is judgement only, short enough to read whole', () {
    final lines = _body.split('\n').where((line) => line.trim().isNotEmpty);
    expect(lines.length, lessThanOrEqualTo(112));
    // The mechanics `decisions new` owns are no longer transcribed as shell.
    for (final mechanic in [
      'rg -n',
      'awk ',
      r'^[a-z0-9]+(-[a-z0-9]+)*$',
      'legacy-id:',
      'spec: 1',
    ]) {
      expect(_body, isNot(contains(mechanic)), reason: mechanic);
    }
  });

  test('gates an entry behind three questions, answered in order', () {
    final section = _warrantedSection;
    var from = 0;
    for (final cue in [
      'Run `decisions search <terms>` first.',
      'already holds as `repo#slug`; never record it twice.',
      'Otherwise answer in order before writing:',
      '1. Does an existing entry already permit this? Unless a person '
          'explicitly asked for the record, a yes means stop: it is '
          'configuration or work items.',
      'Cite that entry where useful; write no new one.',
      '2. Is it a lasting rule that later agents must comply with or be graded '
          'against, and that would be wrong to change without a ruling?',
      '3. Has a person explicitly ruled on something or asked for it to be '
          'recorded?',
      'Write an entry in two cases only: a person explicitly asked for one, or '
          '1 is no and 2 or 3 is yes.',
      'Do not record these, which are not decisions:',
      'build plans, such as the plan of an epic or a set of work items;',
      'instructions from a person to build something, which are work, not '
          'rulings;',
      'configuration within rules that already exist, such as choosing a value '
          'inside a range an existing decision allows;',
      'procedures that code, tests or help text will enforce. Prefer '
          'codifying one to writing prose about it',
    ]) {
      final at = section.indexOf(cue, from);
      expect(at, isNonNegative, reason: cue);
      from = at + cue.length;
    }
    expect(_prose, isNot(contains('binds nothing beyond the change in hand')));
  });

  test('the list names tool instructions and descriptions of code', () {
    var from = _warrantedSection.indexOf(
      'Do not record these, which are not decisions:',
    );
    expect(from, isNonNegative);
    for (final item in [
      '- instructions for operating, installing or configuring a tool. They '
          'belong in the tool: its help, its output, its `doctor`, its manual;',
      '- descriptions of what code does today, such as which verbs call a '
          'class. One stops being true at the next change, and binds nobody;',
      '- procedures that code, tests or help text will enforce. Prefer '
          'codifying one to writing prose about it: a decision holds the '
          'judgement, code the procedure.',
    ]) {
      final at = _warrantedSection.indexOf(item, from);
      expect(at, isNonNegative, reason: item);
      from = at + item.length;
    }
  });

  test('the write call answers --binds, honestly or not at all', () {
    expect(_writeCall, contains('--binds'));
    expect(
      _prose,
      contains(
        'Answer `--binds` honestly, as what a later change would get wrong '
        'without this entry: when no answer comes, do not record.',
      ),
    );
  });

  test('prose lines stay within 80 columns', () {
    for (final line in _body.split('\n')) {
      // A table row and the evidence command cannot wrap.
      if (line.startsWith('|') || line.startsWith('`{ git diff')) continue;
      expect(line.length, lessThanOrEqualTo(80), reason: line);
    }
  });

  test('defers the write to decisions new, then its next: lines', () {
    expect(_prose, contains('`decisions new` owns the mechanics'));
    expect(_prose, contains('Run every command here from the repository root'));
    expect(_writeCall, startsWith('decisions new <slug> --title'));
    for (final flag in RegExp(r'--[a-z-]+').allMatches(_writeCall)) {
      expect(_newFlags, contains(flag[0]), reason: 'unknown flag ${flag[0]}');
    }
    for (final flag in [
      '--decision-maker',
      '--consulted',
      '--informed',
      '--obsoletes',
      '--updates',
      '--bead',
      '--body -',
    ]) {
      expect(_prose, contains('`$flag'), reason: flag);
      expect(_newFlags, contains(flag.split(' ').first), reason: flag);
    }
    expect(
      _prose,
      contains('run every printed `next:` line exactly as printed'),
    );
    expect(_prose, contains('Never hand-write `status`'));
    expect(_prose, contains('run no other force verb unless'));
    expect(_prose, contains('decisions lint docs/decisions --repo-root .'));
  });

  test('reads the entries decisions new shows and reconsiders', () {
    var from = 0;
    for (final cue in [
      'prints the entries in force',
      'Read each one.',
      'reconsider yours',
      'already binds, so do not delete it',
      'report both handles for a docket to rule on',
      'run every printed `next:` line exactly as printed',
    ]) {
      final at = _prose.indexOf(cue, from);
      expect(at, isNonNegative, reason: cue);
      from = at + cue.length;
    }
  });

  test('the closing lint is read by touched entry', () {
    for (final cue in [
      'decisions lint docs/decisions --repo-root . --json',
      'Once every `next:` line has run',
      'decisions#force-mutations-scope-cleanliness-to-touched-entries',
      "no diagnostic's `file` is the new entry or the target of an edge it "
          'authored',
      'non-zero exit caused only by those is expected',
      'never edit an unrelated entry, or change a surface or an authored '
          'fact, to silence one',
      'never weaken surfaces or authored facts to silence it',
      'count by `ruleId`',
      'pending force request',
      'signal 2',
    ]) {
      expect(_prose, contains(cue), reason: cue);
    }
  });

  test('keeps the judgement a program cannot check', () {
    for (final cue in [
      '## When an entry is warranted',
      '`decisions search <terms>`',
      '## Surfaces: the narrowest that govern',
      'git ls-files --others --exclude-standard',
      'never a catch-all',
      '## Authorship, honestly',
      'a human ruling names the human, an autonomous call the agent seat, '
          'a joint call both',
      '## Edges',
      'The new entry replaces the named decision entirely. Its Context states '
          'what that decision ruled and why it is replaced, because the old '
          'text leaves the working tree.',
      'The new entry amends the named decision, which stays in force.',
      'Do not add an edge to make the graph look complete.',
      'The title is declarative',
      '`## Considered Options` only when options were genuinely weighed',
      'omit a section rather than invent content for it',
    ]) {
      expect(_prose, contains(cue), reason: cue);
    }
  });

  test('a decision that governs work not yet done names its surfaces from its '
      'outcome', () {
    for (final cue in [
      'When that evidence lists nothing, or only the new entry',
      'the decision governs work not yet done',
      'empty evidence is not an empty answer',
      '`## Decision Outcome` will govern, by the same rules, each resolving '
          'in this checkout',
      'named by its nearest existing parent, as a deleted path is',
      'Never fall back to the entry itself unless the decision is about the '
          'register.',
    ]) {
      expect(_prose, contains(cue), reason: cue);
    }
    expect(
      _prose.indexOf('Every surface must resolve in this checkout.'),
      lessThan(_prose.indexOf('When that evidence lists nothing')),
    );
  });

  test("honours the register's STYLE.md", () {
    expect(_prose, contains('When the register has a `STYLE.md`, follow it'));
    expect(_prose, contains('`decisions guide decide` prints it'));
  });

  test('mints a decision bead only where beads resolves', () {
    expect(_prose, contains('`command -v bd && bd where --json` succeeds'));
    expect(_prose, contains('--type decision'));
    expect(_prose, contains('Otherwise omit `--bead`'));
    expect(_prose, contains('Never install beads or guess an id.'));
  });

  test('falls back to the template and spec without the binary', () {
    expect(_prose, contains('## Without the decisions binary'));
    expect(_prose, contains('brew install memento-engineering/tap/decisions'));
    expect(_prose, contains('pinned release download'));
    expect(_prose, contains('`templates/decision.md`'));
    expect(_prose, contains('`SPEC.md`'));
    expect(_prose, contains('never `proposed`'));
  });

  test(
    'the prescribed sections pass decisions new, and an edge prints next:',
    () {
      final temp = Directory.systemTemp.createTempSync('decide-skill-');
      addTearDown(() => temp.deleteSync(recursive: true));
      File(p.join(temp.path, 'lib', 'src', 'router.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('final class Router {}\n');
      final register = p.join(temp.path, 'docs', 'decisions');
      const body =
          '## Context and Problem Statement\n'
          '\n'
          'One routing owner was required.\n'
          '\n'
          '## Decision Outcome\n'
          '\n'
          'The package seam owns routing.\n'
          '\n'
          '### Consequences\n'
          '\n'
          '* Good, because ownership is explicit.\n'
          '* Bad, because callers depend on the seam.\n';
      final recorder = DecisionRecordService();
      DecisionRecordResult record(
        String slug, {
        List<String> updates = const [],
      }) => recorder.record(
        registerPath: register,
        repoRoot: temp.path,
        draft: DecisionDraft(
          slug: slug,
          title: 'The package seam owns routing',
          binds: 'A later change breaks the rule.',
          surfaces: const ['lib/src/router.dart'],
          decisionMakers: const ['agent'],
          updates: updates,
          date: '2026-10-25',
          body: body,
        ),
      );

      expect(record('place-router-seam').nextSteps, isEmpty);
      final amended = record(
        'the-router-seam-also-owns-deep-links',
        updates: ['place-router-seam'],
      );

      expect(
        amended.nextSteps.single.command,
        startsWith(
          'decisions update place-router-seam '
          '--by the-router-seam-also-owns-deep-links',
        ),
      );
    },
  );
}
