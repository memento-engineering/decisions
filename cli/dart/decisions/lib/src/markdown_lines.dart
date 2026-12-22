import 'dart:convert';

/// What a line of a Markdown body is, as far as finding its headings needs.
enum MarkdownLineKind {
  /// Whitespace only.
  blank,

  /// Inside a fenced code block, or one of its fences.
  fenced,

  /// Part of an ATX or setext heading, a setext underline included.
  heading,

  /// A thematic break.
  thematicBreak,

  /// The first line of a list item or block quote, or a line that runs on
  /// from one with no blank line between.
  container,

  /// Paragraph text outside a list or block quote.
  paragraph,

  /// Indented code outside a list or block quote.
  indentedCode,
}

/// One line of a Markdown body.
final class MarkdownLine {
  /// Creates a line holding [text], without its line ending.
  const MarkdownLine(this.text, this.kind);

  /// The line as written, without its line ending.
  final String text;

  /// What the line is.
  final MarkdownLineKind kind;
}

/// One ATX or setext heading of a Markdown body.
final class MarkdownHeading {
  /// Creates a heading over the lines from [first] through [last].
  const MarkdownHeading({
    required this.level,
    required this.title,
    required this.first,
    required this.last,
  });

  /// The heading level, 1 through 6.
  final int level;

  /// The heading text; the lines of a setext heading joined with a space.
  final String title;

  /// The index of the heading's first line.
  final int first;

  /// The index of the heading's last line, a setext underline included.
  final int last;
}

/// A Markdown body split into lines, with the headings among them.
///
/// Headings follow CommonMark closely enough for the sections of a decision
/// entry: a fenced code block closes only on a fence of its own character at
/// least as long as the opening one, and lines inside it are not headings; a
/// setext underline counts under a paragraph outside a list or block quote.
/// Beyond CommonMark, a line of hyphens under a table is not an underline, as
/// where tables are rendered it does not make the table a heading.
final class MarkdownLines {
  const MarkdownLines._(this.lines, this.headings);

  /// Scans [body], whose lines may end in LF or CRLF.
  factory MarkdownLines.scan(String body) {
    final lines = <MarkdownLine>[];
    final headings = <MarkdownHeading>[];
    void add(String text, MarkdownLineKind kind) =>
        lines.add(MarkdownLine(text, kind));

    String? fence;
    var paragraph = <String>[];
    var inContainer = false;
    for (final line in const LineSplitter().convert(body)) {
      if (fence != null) {
        final close = _fenceClose.firstMatch(line)?.group(1);
        if (close != null &&
            close[0] == fence[0] &&
            close.length >= fence.length) {
          fence = null;
        }
        add(line, MarkdownLineKind.fenced);
        continue;
      }
      if (line.trim().isEmpty) {
        paragraph = <String>[];
        inContainer = false;
        add(line, MarkdownLineKind.blank);
        continue;
      }
      if (paragraph.isNotEmpty && !inContainer) {
        if (_setextUnderline.firstMatch(line)?.group(1) case final underline?
            when !(underline.startsWith('-') && _holdsTable(paragraph))) {
          final first = lines.length - paragraph.length;
          for (var i = first; i < lines.length; i++) {
            lines[i] = MarkdownLine(lines[i].text, MarkdownLineKind.heading);
          }
          headings.add(
            MarkdownHeading(
              level: underline.startsWith('=') ? 1 : 2,
              title: paragraph.map((text) => text.trim()).join(' '),
              first: first,
              last: lines.length,
            ),
          );
          paragraph = <String>[];
          add(line, MarkdownLineKind.heading);
          continue;
        }
      }
      if (_fenceOpen.firstMatch(line) case final open?
          when !(open.group(1)!.startsWith('`') &&
              open.group(2)!.contains('`'))) {
        fence = open.group(1);
        paragraph = <String>[];
        add(line, MarkdownLineKind.fenced);
        continue;
      }
      if (_atx.firstMatch(line) case final atx?) {
        headings.add(
          MarkdownHeading(
            level: atx.group(1)!.length,
            title: atx.group(2) ?? '',
            first: lines.length,
            last: lines.length,
          ),
        );
        paragraph = <String>[];
        add(line, MarkdownLineKind.heading);
        continue;
      }
      if (_thematicBreak.hasMatch(line)) {
        paragraph = <String>[];
        add(line, MarkdownLineKind.thematicBreak);
        continue;
      }
      if (_containerStart.hasMatch(line)) {
        paragraph = <String>[];
        inContainer = true;
        add(line, MarkdownLineKind.container);
        continue;
      }
      if (inContainer) {
        add(line, MarkdownLineKind.container);
        continue;
      }
      if (paragraph.isEmpty && _indentedCode.hasMatch(line)) {
        add(line, MarkdownLineKind.indentedCode);
        continue;
      }
      paragraph.add(line);
      add(line, MarkdownLineKind.paragraph);
    }
    return MarkdownLines._(
      List<MarkdownLine>.unmodifiable(lines),
      List<MarkdownHeading>.unmodifiable(headings),
    );
  }

  /// Every line, in order.
  final List<MarkdownLine> lines;

  /// Every heading, in order.
  final List<MarkdownHeading> headings;

  /// Whether a table starts in [paragraph]; it then runs to its last line.
  static bool _holdsTable(List<String> paragraph) {
    for (var i = 1; i < paragraph.length; i++) {
      if (isTableDelimiter(
        tableCells(paragraph[i]),
        header: tableCells(paragraph[i - 1]),
      )) {
        return true;
      }
    }
    return false;
  }

  static final _fenceOpen = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
  static final _fenceClose = RegExp(r'^ {0,3}(`{3,}|~{3,})[ \t]*$');
  static final _atx = RegExp(
    r'^ {0,3}(#{1,6})(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$',
    dotAll: true,
  );
  static final _setextUnderline = RegExp(r'^ {0,3}(=+|-+)[ \t]*$');
  static final _thematicBreak = RegExp(
    r'^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$',
  );
  static final _containerStart = RegExp(
    r'^ {0,3}(?:>|[-+*](?:[ \t]|$)|\d{1,9}[.)](?:[ \t]|$))',
  );
  static final _indentedCode = RegExp(r'^(?: {4}|\t)');
}

final _unescapedPipe = RegExp(r'(?<!\\)\|');
final _delimiterCell = RegExp(r'^:?-+:?$');

/// The trimmed cells of a table row, its outer pipes optional and an escaped
/// pipe read as a literal one.
List<String> tableCells(String text) {
  final cells = text.trim().split(_unescapedPipe);
  if (cells.length > 1 && cells.first.isEmpty) cells.removeAt(0);
  if (cells.length > 1 && cells.last.isEmpty) cells.removeLast();
  return [for (final cell in cells) cell.replaceAll(r'\|', '|').trim()];
}

/// Whether [cells] are the delimiter row that makes the row above it, with the
/// cells [header], the header of a table.
bool isTableDelimiter(List<String> cells, {required List<String> header}) =>
    cells.length == header.length && cells.every(_delimiterCell.hasMatch);
