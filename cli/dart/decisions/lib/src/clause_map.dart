import 'entry.dart';
import 'markdown_lines.dart';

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
