import 'dart:io';

import 'entry.dart';
import 'graph.dart';
import 'lint.dart';
import 'markdown_lines.dart';
import 'register_union.dart';

/// The names of the clauses of [entry], in order, repeats kept.
///
/// They are read from the `Decision Outcome` section. Each line that opens
/// with a bold `D<n>`, alone or as a list item, is the clause `D<n>`. With no
/// such line, each top-level item of a numbered list is a clause named by its
/// written number. With neither, or with no such section, the whole outcome is
/// the single clause `outcome`.
///
/// Fenced lines and nested list items are not clauses. A name written twice is
/// returned twice, because each occurrence is a clause of its own.
List<String> decisionClauses(DecisionEntry entry) {
  final sections = _sections(entry.body, 'decision outcome');
  final headed = [
    for (final section in sections)
      for (final line in section)
        if (line.kind != MarkdownLineKind.fenced)
          if (_boldClause.firstMatch(line.text)?.group(1) case final name?)
            name,
  ];
  if (headed.isNotEmpty) return headed;
  final numbered = [
    for (final section in sections) ..._topLevelNumbers(section),
  ];
  return numbered.isNotEmpty ? numbered : const ['outcome'];
}

/// An entry whose clauses a clause map has to account for, or the entry that
/// holds the map, with the register it is in.
final class DecisionClauseSource {
  /// Creates a source for [entry] of the register named [register].
  const DecisionClauseSource({required this.register, required this.entry});

  /// The origin register that holds [entry].
  final String register;

  /// The entry itself.
  final DecisionEntry entry;

  /// The entry's `<repo>#<slug>` handle.
  String get reference => '$register#${entry.slug}';
}

/// The entries a clause map for [target] has to cover, and the amendments of
/// it that could not be read.
///
/// `sources` holds [target], then each entry its cached `updated-by` names
/// whose status is in force, in that order and without repeats. [successor]
/// is left out when given. A reference with no register, or with
/// [originRegister], is looked up in [graph], and any other through [roster].
/// `unresolved` holds each cached reference that names no entry there, as the
/// cache spells it.
///
/// Force is read from the status, not the authored edges: a successor that
/// already authors an `obsoletes` edge to an amendment has not retired it.
({List<DecisionClauseSource> sources, List<String> unresolved})
checkedClauseSources({
  required DecisionRoster roster,
  required DecisionGraph graph,
  required String originRegister,
  required DecisionEntry target,
  DecisionClauseSource? successor,
}) {
  final targetSource = DecisionClauseSource(
    register: originRegister,
    entry: target,
  );
  final sources = [targetSource];
  final unresolved = <String>[];
  final seen = {targetSource.reference, ?successor?.reference};
  for (final cached in target.cachedUpdatedBy) {
    final reference = DecisionReference.isQualified(cached)
        ? DecisionReference.parse(cached)
        : DecisionReference(register: originRegister, reference: cached);
    final entry = switch (reference) {
      null => null,
      final local when local.register == originRegister => graph.findEntry(
        local.reference,
      ),
      final foreign => roster.resolveReference(foreign),
    };
    if (reference == null || entry == null) {
      unresolved.add(cached);
      continue;
    }
    final source = DecisionClauseSource(
      register: reference.register,
      entry: entry,
    );
    if (isInForce(entry) && seen.add(source.reference)) sources.add(source);
  }
  return (sources: sources, unresolved: unresolved);
}

/// Whether [entry] holds a level-two `Clause map` section.
bool hasClauseMap(DecisionEntry entry) =>
    _sections(entry.body, _mapSection).isNotEmpty;

/// What is wrong with the clause map [successor] holds for [sources], one
/// line for each problem, and empty when the map is complete.
///
/// [sources] are those [checkedClauseSources] returned, the entry being
/// retired first. The map is complete when it has one row for each clause of
/// each source, and none of those rows is malformed. A row whose source is
/// well formed and not in [sources] is ignored, because one map serves several
/// retirements.
List<String> clauseMapProblems({
  required DecisionClauseSource successor,
  required List<DecisionClauseSource> sources,
}) {
  final rows = _mapRows(successor.entry);
  if (rows == null) {
    return const [
      'the "## Clause map" section holds no table with the columns '
          '"source", "clause", "outcome" and "where or why"',
    ];
  }
  final problems = <String>[];
  final successorClauses = decisionClauses(successor.entry).toSet();
  final clausesOf = {
    for (final source in sources)
      source.reference: decisionClauses(source.entry),
  };
  final rowCounts = <(String, String), int>{};
  for (final row in rows) {
    void report(String problem) => problems.add('$problem: ${row.text}');

    final reference = _sourceReference(row.source, successor.register);
    if (reference == null) {
      report('source "${row.source}" is neither a slug nor <repo>#<slug>');
      continue;
    }
    final clauses = clausesOf[reference];
    if (clauses == null) continue;
    if (clauses.contains(row.clause)) {
      rowCounts.update(
        (reference, row.clause),
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    } else {
      report('unknown clause "${row.clause}" of $reference');
    }
    switch (row.outcome) {
      case 'carried' || 'dropped' when row.whereOrWhy.isEmpty:
        report('"${row.outcome}" with an empty last column');
      case 'carried' when !successorClauses.contains(row.whereOrWhy):
        report(
          'carried to "${row.whereOrWhy}", which is no clause of '
          '${successor.reference}',
        );
      case 'stays' when reference == sources.first.reference:
        report(
          'clause "${row.clause}" of $reference cannot stay, because '
          '$reference is being retired',
        );
      case 'carried' || 'dropped' || 'stays':
        break;
      default:
        report(
          'outcome "${row.outcome}" is not "carried", "dropped" or "stays"',
        );
    }
  }
  for (final MapEntry(key: reference, value: clauses) in clausesOf.entries) {
    for (final clause in clauses.toSet()) {
      final owed = clauses.where((name) => name == clause).length;
      final given = rowCounts[(reference, clause)] ?? 0;
      if (given == owed) continue;
      problems.add(
        '${given < owed ? 'missing' : 'repeated'} clause "$clause" of '
        '$reference${owed == 1 && given == 0 ? '' : ': $given rows for '
                  '$owed'}',
      );
    }
  }
  return problems;
}

/// One clause a clause map has to account for.
typedef DecisionClauseRow = ({String source, String clause});

/// The clauses a map has to account for when [target] is retired, printed as
/// the table an author fills in.
final class DecisionClauseList {
  /// Creates the list of [rows] for the entry [target] names.
  DecisionClauseList({
    required this.target,
    required Iterable<DecisionClauseRow> rows,
  }) : rows = List<DecisionClauseRow>.unmodifiable(rows);

  /// Independent version of the JSON output.
  static const schemaVersion = 1;

  /// The entry to be retired, as `<repo>#<slug>`.
  final String target;

  /// One row for each clause, those of [target] first. Each `source` is
  /// `<repo>#<slug>`, so the rows can go into an entry of any register.
  final List<DecisionClauseRow> rows;

  /// The clause map table with its last two columns empty, and no trailing
  /// newline.
  String toMarkdown() => [
    '| ${_mapColumns.join(' | ')} |',
    '|${' --- |' * _mapColumns.length}',
    for (final row in rows)
      '| ${row.source.replaceAll('|', r'\|')} | ${row.clause} |  |  |',
  ].join('\n');

  /// The JSON object `schema/decision-clauses.schema.json` describes.
  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'target': target,
    'rows': [
      for (final row in rows)
        {
          'source': row.source,
          'clause': row.clause,
          'outcome': '',
          'whereOrWhy': '',
        },
    ],
  };
}

/// The clauses of an entry could not be listed.
final class DecisionClauseException implements Exception {
  /// Creates a refusal carrying [message].
  const DecisionClauseException(this.message);

  /// Why there is no list.
  final String message;

  @override
  String toString() => 'DecisionClauseException: $message';
}

/// Lists the clauses a clause map has to account for.
final class DecisionClauseService {
  /// Creates a service that reads `<repo>#<slug>` amendments through [roster]
  /// and the register under its limit in [slugLimits].
  const DecisionClauseService({
    DecisionRoster roster = const DecisionRegisterRoster.empty(),
    DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
  }) : _roster = roster,
       _slugLimits = slugLimits;

  final DecisionRoster _roster;
  final DecisionSlugLimits _slugLimits;

  /// The clauses of [target], an entry in force of the register at
  /// [registerPath], and of each entry in force that amends it.
  ///
  /// Throws [DecisionClauseException] when the register cannot be read, when
  /// [target] is unknown or no longer accepted, and when any amendment cannot
  /// be read, because a partial list would pass for a complete one.
  DecisionClauseList list({
    required String registerPath,
    required String target,
  }) {
    final (:originRegister, :graph) = _read(registerPath);
    final entry = graph.entries[target];
    if (entry == null) {
      throw DecisionClauseException('unknown entry slug "$target"');
    }
    if (entry.status != 'accepted') {
      throw DecisionClauseException(
        'entry "$target" must currently be accepted; its status is '
        '"${entry.status}"',
      );
    }
    final (:sources, :unresolved) = checkedClauseSources(
      roster: _roster,
      graph: graph,
      originRegister: originRegister,
      target: entry,
    );
    if (unresolved.isNotEmpty) {
      throw DecisionClauseException(
        'the clauses of "$target" cannot all be listed:\n'
        '${unresolved.map((name) => '  ${unreadAmendment(name)}').join('\n')}',
      );
    }
    return DecisionClauseList(
      target: sources.first.reference,
      rows: [
        for (final source in sources)
          for (final clause in decisionClauses(source.entry))
            (source: source.reference, clause: clause),
      ],
    );
  }

  ({String originRegister, DecisionGraph graph}) _read(String registerPath) {
    try {
      return readDecisionGraph(registerPath, slugLimits: _slugLimits);
    } on DecisionRegisterUnionException catch (error) {
      throw DecisionClauseException(error.message);
    } on DecisionParseException catch (error) {
      throw DecisionClauseException(error.toString());
    } on DecisionGraphException catch (error) {
      throw DecisionClauseException(error.toString());
    } on FileSystemException catch (error) {
      throw DecisionClauseException(error.message);
    }
  }
}

/// The problem line for an [amendment] that [checkedClauseSources] could not
/// resolve.
String unreadAmendment(String amendment) =>
    'cannot read the amendment "$amendment"; the roster lacks its register, '
    'or that register lacks the entry';

const _mapSection = 'clause map';
const _mapColumns = ['source', 'clause', 'outcome', 'where or why'];

typedef _MapRow = ({
  String text,
  String source,
  String clause,
  String outcome,
  String whereOrWhy,
});

/// [source] as `<repo>#<slug>`, a bare slug taken as an entry of
/// [holdingRegister], or null when it is neither form.
///
/// The register half may be any text, because it is a directory's name.
String? _sourceReference(String source, String holdingRegister) {
  final reference = DecisionReference.isQualified(source)
      ? DecisionReference.parse(source)
      : DecisionReference(register: holdingRegister, reference: source);
  return reference != null && isDecisionSlug(reference.reference)
      ? '$reference'
      : null;
}

/// The rows of every clause map table of [entry], or null when it holds none.
List<_MapRow>? _mapRows(DecisionEntry entry) {
  List<_MapRow>? rows;
  for (final section in _sections(entry.body, _mapSection)) {
    // The cells of the line before, while a delimiter row could follow it.
    List<String>? header;
    var inTable = false;
    for (final line in section) {
      if (line.kind == MarkdownLineKind.fenced ||
          line.kind == MarkdownLineKind.indentedCode ||
          !line.text.contains('|')) {
        header = null;
        inTable = false;
        continue;
      }
      final cells = _cells(line.text);
      if (inTable) {
        String cell(int index) => index < cells.length ? cells[index] : '';
        rows!.add((
          text: line.text.trim(),
          source: cell(0),
          clause: cell(1),
          outcome: cell(2),
          whereOrWhy: cell(3),
        ));
      } else if (header != null && _isMapHeader(header, cells)) {
        rows ??= [];
        inTable = true;
      } else {
        header = cells;
      }
    }
  }
  return rows;
}

final _delimiterCell = RegExp(r'^:?-+:?$');

bool _isMapHeader(List<String> header, List<String> delimiter) =>
    header.length == _mapColumns.length &&
    delimiter.length == _mapColumns.length &&
    delimiter.every(_delimiterCell.hasMatch) &&
    header.indexed.every(
      (cell) => cell.$2.toLowerCase() == _mapColumns[cell.$1],
    );

final _unescapedPipe = RegExp(r'(?<!\\)\|');

/// The trimmed cells of a table row, its outer pipes optional and an escaped
/// pipe read as a literal one.
List<String> _cells(String text) {
  final cells = text.trim().split(_unescapedPipe);
  if (cells.length > 1 && cells.first.isEmpty) cells.removeAt(0);
  if (cells.length > 1 && cells.last.isEmpty) cells.removeLast();
  return [for (final cell in cells) cell.replaceAll(r'\|', '|').trim()];
}

final _boldClause = RegExp(
  r'^[ \t]*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)?\*\*(D\d+)(?![\p{L}\p{N}_])',
  unicode: true,
);

/// The lines under each level-two heading of [body] titled [title], without
/// regard to case, up to the next heading of level one or two.
List<List<MarkdownLine>> _sections(String body, String title) {
  final scan = MarkdownLines.scan(body);
  final bounds = [
    for (final heading in scan.headings)
      if (heading.level <= 2) heading,
  ];
  return [
    for (final (index, heading) in bounds.indexed)
      if (heading.level == 2 && heading.title.trim().toLowerCase() == title)
        scan.lines.sublist(
          heading.last + 1,
          index + 1 < bounds.length
              ? bounds[index + 1].first
              : scan.lines.length,
        ),
  ];
}

final _listMarker = RegExp(r'^( {0,3})([-*+]|(\d{1,9})[.)])([ \t]+|$)(.*)$');

/// The written number of each numbered item of [section] that is not nested in
/// another list item.
List<String> _topLevelNumbers(List<MarkdownLine> section) {
  final numbers = <String>[];
  // The column the open list item's content starts at, or null outside a list.
  int? contentColumn;
  // Whether the line before is paragraph text outside a list or block quote.
  var inParagraph = false;
  var inQuote = false;
  var previous = MarkdownLineKind.blank;
  for (final line in section) {
    final kind = line.kind;
    final opensFence =
        kind == MarkdownLineKind.fenced && previous != MarkdownLineKind.fenced;
    final before = previous;
    previous = kind;
    if (kind == MarkdownLineKind.fenced && !opensFence) continue;
    if (kind == MarkdownLineKind.blank) {
      inParagraph = false;
      inQuote = false;
      continue;
    }
    final open = contentColumn;
    if (open != null && _indentOf(line.text) >= open) continue;
    if (opensFence ||
        kind == MarkdownLineKind.heading ||
        kind == MarkdownLineKind.thematicBreak) {
      contentColumn = null;
      inParagraph = false;
      inQuote = false;
      continue;
    }
    final marker = _listMarker.firstMatch(line.text);
    // In a paragraph, only an item with text that is a bullet or starts at 1
    // opens a list; any other is the paragraph's next line.
    if (marker != null &&
        !(inParagraph &&
            (marker.group(5)!.trim().isEmpty ||
                (marker.group(3) != null &&
                    int.parse(marker.group(3)!) != 1)))) {
      if (marker.group(3) case final number?) numbers.add(number);
      contentColumn = _contentColumn(marker);
      inParagraph = false;
      inQuote = false;
      continue;
    }
    if (open != null) {
      // Without a blank line between, the line runs on from the open item.
      if (before != MarkdownLineKind.blank) continue;
      contentColumn = null;
    }
    if (line.text.trimLeft().startsWith('>')) inQuote = true;
    inParagraph = !inQuote && kind != MarkdownLineKind.indentedCode;
  }
  return numbers;
}

/// The column the content of the list item [marker] opens starts at.
int _contentColumn(RegExpMatch marker) {
  final afterMarker = marker.group(1)!.length + marker.group(2)!.length;
  if (marker.group(5)!.trim().isEmpty) return afterMarker + 1;
  final content = _columnAfter(marker.group(4)!, from: afterMarker);
  // Five or more columns open indented code one column after the marker.
  return content - afterMarker > 4 ? afterMarker + 1 : content;
}

int _indentOf(String text) =>
    _columnAfter(RegExp(r'^[ \t]*').stringMatch(text)!);

/// The column reached after [whitespace] that starts at column [from], with
/// tab stops every four columns.
int _columnAfter(String whitespace, {int from = 0}) {
  var column = from;
  for (final unit in whitespace.codeUnits) {
    column += unit == 0x09 ? 4 - column % 4 : 1;
  }
  return column;
}
