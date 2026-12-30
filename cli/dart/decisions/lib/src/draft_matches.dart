import 'dart:io';

import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';
import 'package:path/path.dart' as p;

import 'entry.dart';
import 'lint.dart';
import 'record.dart';
import 'register_union.dart';
import 'search.dart';

/// The words a title comparison drops, because they say nothing about what a
/// decision rules.
///
/// `SPEC.md` § Recording lists the same words in the same order, so another
/// implementation can be built from the spec.
const Set<String> draftTitleCommonWords = {
  'a',
  'an',
  'and',
  'are',
  'as',
  'at',
  'be',
  'by',
  'for',
  'from',
  'in',
  'into',
  'is',
  'it',
  'its',
  'no',
  'not',
  'of',
  'on',
  'or',
  'that',
  'the',
  'their',
  'this',
  'to',
  'when',
  'with',
};

/// One entry in force that already covers a draft.
final class DecisionDraftMatch {
  /// Creates a match on the entry [register]#[slug].
  const DecisionDraftMatch({
    required this.register,
    required this.slug,
    required this.title,
  });

  /// The origin register of the entry.
  final String register;

  /// The slug of the entry.
  final String slug;

  /// The entry's level-one title, or null when it has none.
  final String? title;
}

/// What [matchDraft] found, each group in the order the union returns it.
final class DecisionDraftMatches {
  /// Creates the result of one comparison.
  DecisionDraftMatches({
    required Iterable<DecisionDraftMatch> bySurface,
    required Iterable<DecisionDraftMatch> byTitle,
    required Iterable<DecisionLintDiagnostic> unparsed,
  }) : bySurface = List<DecisionDraftMatch>.unmodifiable(bySurface),
       byTitle = List<DecisionDraftMatch>.unmodifiable(byTitle),
       unparsed = List<DecisionLintDiagnostic>.unmodifiable(unparsed);

  /// Entries that govern a drafted surface.
  final List<DecisionDraftMatch> bySurface;

  /// Entries with a similar title that are not in [bySurface].
  final List<DecisionDraftMatch> byTitle;

  /// The union's diagnostics for the entries that did not parse, and so were
  /// not compared.
  final List<DecisionLintDiagnostic> unparsed;
}

/// The register directories a draft for [originRegister] at [registerPath] is
/// compared with, out of [rosterPaths].
///
/// The register being written stands for its own name: when its directory
/// exists it replaces every roster path of that name, so a staler copy is
/// neither compared nor a conflict. When it does not exist it has no entries,
/// so its own path is dropped, and a roster copy of its name is still read.
///
/// Any other absent path is dropped too, unless [rosterIsExplicit]: a composed
/// resolver says where a register would live, while a caller that names an
/// absent register is told so by the reader.
List<String> comparedRegisterPaths({
  required Iterable<String> rosterPaths,
  required bool rosterIsExplicit,
  required String registerPath,
  required String originRegister,
}) {
  final target = p.normalize(p.absolute(registerPath));
  final targetExists = Directory(target).existsSync();
  return [
    for (final path in rosterPaths)
      if (p.normalize(p.absolute(path)) != target &&
          !(targetExists && _originRegisterOrNull(path) == originRegister) &&
          (rosterIsExplicit || Directory(path).existsSync()))
        path,
    if (targetExists) registerPath,
  ];
}

/// The register name of [path], or null when none can be inferred.
String? _originRegisterOrNull(String path) {
  try {
    return decisionOriginRegister(p.absolute(p.normalize(path)));
  } on DecisionRegisterUnionException {
    return null;
  }
}

/// Finds the entries in force at [registerPaths] that already cover [draft],
/// which is to be written into [originRegister] from the checkout [repoRoot].
///
/// An entry covers the draft by surface when one of its surfaces, once
/// qualified, is the same text as a drafted one, or governs a concrete path a
/// drafted one stands for. Otherwise it covers the draft by title when the
/// two share enough words. The registers are read as `decisions search` reads
/// them, so no slug limit leaves an entry out: each register's limit in
/// [slugLimits] only decides which slugs the union counts. The reader's
/// exceptions pass to the caller.
DecisionDraftMatches matchDraft({
  required DecisionDraft draft,
  required String originRegister,
  required String repoRoot,
  required List<String> registerPaths,
  DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
}) {
  if (registerPaths.isEmpty) {
    return DecisionDraftMatches(
      bySurface: const [],
      byTitle: const [],
      unparsed: const [],
    );
  }
  final union = DecisionRegisterUnion.fromRegisterPaths(
    registerPaths,
    slugLimits: slugLimits,
  );
  final drafted = [
    for (final surface in draft.surfaces)
      (
        authored: surface,
        reading: DecisionSurface(
          originRegister: originRegister,
          surface: surface,
        ),
      ),
  ];
  final texts = {for (final surface in drafted) surface.reading.qualified};
  final checkouts = _checkouts(union, originRegister, repoRoot);
  final paths = {
    for (final (:authored, :reading) in drafted)
      if (!isRosterWideSurface(authored))
        ..._concretePaths(reading, originRegister, checkouts),
  };
  final titleWords = _words(draft.title);

  final bySurface = <DecisionDraftMatch>[];
  final byTitle = <DecisionDraftMatch>[];
  for (final register in union.registers) {
    for (final entry in register.graph.entries.values) {
      if (!isInForce(entry)) continue;
      final title = decisionTitle(entry.body);
      final match = DecisionDraftMatch(
        register: register.originRegister,
        slug: entry.slug,
        title: title,
      );
      if (_governs(register.originRegister, entry, texts, paths)) {
        bySurface.add(match);
      } else if (_isSimilar(
        titleWords,
        _words('${title ?? ''} ${entry.slug}'),
      )) {
        byTitle.add(match);
      }
    }
  }
  return DecisionDraftMatches(
    bySurface: bySurface,
    byTitle: byTitle,
    unparsed: union.diagnostics.where(
      (diagnostic) =>
          diagnostic.ruleId == DecisionLintRules.entrySchema ||
          diagnostic.ruleId == DecisionLintRules.identityFilename,
    ),
  );
}

/// The lines that show [matches]: the surface group, then the title group,
/// each under its heading. A group with no entries gives no line.
List<String> renderDraftMatches(DecisionDraftMatches matches) => [
  for (final (heading, group) in [
    ('Entries in force that govern these surfaces:', matches.bySurface),
    ('Entries in force with a similar title:', matches.byTitle),
  ])
    if (group.isNotEmpty) ...[
      heading,
      for (final DecisionDraftMatch(:register, :slug, :title) in group)
        title == null ? '  $register#$slug' : '  $register#$slug — $title',
    ],
];

/// The checkout of each register that has one here, by register name.
///
/// The register being written resolves its surfaces in [repoRoot]. Any other
/// register has a checkout only when it lies at `<checkout>/docs/decisions`.
Map<String, String> _checkouts(
  DecisionRegisterUnion union,
  String originRegister,
  String repoRoot,
) {
  final checkouts = {originRegister: p.normalize(p.absolute(repoRoot))};
  for (final register in union.registers) {
    final path = p.normalize(p.absolute(register.originPath));
    final docs = p.dirname(path);
    if (p.basename(path) == 'decisions' && p.basename(docs) == 'docs') {
      checkouts.putIfAbsent(register.originRegister, () => p.dirname(docs));
    }
  }
  return checkouts;
}

/// The register-qualified paths a drafted [surface] stands for: itself when it
/// is a plain path, and the files it matches when it is a glob.
Iterable<String> _concretePaths(
  DecisionSurface surface,
  String originRegister,
  Map<String, String> checkouts,
) sync* {
  // What follows the register the surface names.
  final local = surface.qualified.substring(
    surface.namesEveryRegister ? 2 : originRegister.length + 1,
  );
  if (!surface.namesEveryRegister && !local.contains(RegExp(r'[*?\[{]'))) {
    yield surface.qualified;
    return;
  }
  for (final MapEntry(key: register, value: checkout) in checkouts.entries) {
    if (!surface.namesEveryRegister && register != originRegister) continue;
    for (final file in _filesMatching(local, checkout)) {
      final relative = p.split(p.relative(file, from: checkout));
      yield '$register/${p.posix.joinAll(relative)}';
    }
  }
}

/// The files [pattern] matches under [checkout], listed as lint lists them.
/// A malformed glob and a checkout that cannot be listed give none, and so does
/// an absolute pattern, which is what `*//a` leaves once `*/` is removed.
List<String> _filesMatching(String pattern, String checkout) {
  if (p.isAbsolute(pattern)) return const [];
  try {
    return [
      for (final entity in Glob(
        pattern,
      ).listSync(root: checkout, followLinks: false))
        if (entity is! Directory) entity.path,
    ];
  } on FormatException {
    return const [];
  } on FileSystemException {
    return const [];
  } on StateError {
    // package:glob matches a pattern with an empty alternative, such as
    // `{,lib/**}`, but throws this when it lists one. Lint lists a `*/` glob
    // whole, so it accepts `*/{,lib/**}` and does not find this out.
    return const [];
  }
}

bool _governs(
  String originRegister,
  DecisionEntry entry,
  Set<String> texts,
  Set<String> paths,
) => entry.surfaces.any((authored) {
  final surface = DecisionSurface(
    originRegister: originRegister,
    surface: authored,
  );
  if (texts.contains(surface.qualified)) return true;
  try {
    return paths.any(surface.matches);
  } on FormatException {
    return false;
  }
});

final _notWord = RegExp(r'[^\p{L}\p{Nd}]+', unicode: true);

/// The distinct words of [text] that a title comparison counts.
Set<String> _words(String text) => text
    .toLowerCase()
    .split(_notWord)
    .where((word) => word.isNotEmpty)
    .toSet()
    .difference(draftTitleCommonWords);

/// Whether an entry with the words [existing] shares enough of [drafted]: at
/// least two and at least half, or the only one.
bool _isSimilar(Set<String> drafted, Set<String> existing) {
  final shared = drafted.intersection(existing).length;
  return drafted.length == 1
      ? shared == 1
      : shared >= 2 && 2 * shared >= drafted.length;
}
