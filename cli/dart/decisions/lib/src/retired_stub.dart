import 'entry.dart';
import 'shell_word.dart';

const _notInForce = 'Not in force.';
final _readSentence = RegExp(r'^Not in force\. Read (\S+) instead\.$');
final _originalText = RegExp(r'^Original text: `git log -p -- [^`\n]+`$');

/// The Markdown that replaces a retired entry's title and body.
///
/// [status] is the entry's retired status and [path] its file, from the root
/// of its work tree. A `deprecated` entry has no front matter field for its
/// successor, so [successor] is required for it and refused for every other
/// status. The text has LF line endings and one trailing newline.
///
/// Throws [ArgumentError] for a status that is not a retired one, a missing,
/// malformed or misplaced [successor], and a [path] the form cannot carry.
String retiredStub({
  required String status,
  required String path,
  String? successor,
}) {
  if (path.isEmpty || path.contains('`') || path.contains('\n')) {
    throw ArgumentError.value(path, 'path', 'cannot be named in a stub');
  }
  if (status == 'deprecated') {
    if (successor == null || !decisionReferencePattern.hasMatch(successor)) {
      throw ArgumentError.value(
        successor,
        'successor',
        'a vacated entry needs a slug or <repo>#<slug>',
      );
    }
  } else if (successor != null) {
    throw ArgumentError.value(
      successor,
      'successor',
      'only a vacated entry takes one',
    );
  }
  final head = _stubHead(status, vacatedSuccessor: successor);
  if (head == null) {
    throw ArgumentError.value(status, 'status', 'is not a retired status');
  }
  return '${head.title}\n'
      '\n'
      '${head.sentence}\n'
      'Original text: `git log -p -- ${shellWord(path)}`\n';
}

/// Whether [entry]'s whole body is the stub of its own status.
///
/// The stub's force and successor must agree with the status. Its path is not
/// checked, because a register can move. An entry that is not retired is never
/// a stub.
bool isRetiredStub(DecisionEntry entry) {
  final lines = entry.body.replaceAll('\r\n', '\n').split('\n');
  if (lines.length != 4 || lines[1].isNotEmpty) return false;
  final head = _stubHead(
    entry.status,
    vacatedSuccessor: _successorIn(lines[2]),
  );
  return head != null &&
      lines[0] == head.title &&
      lines[2] == head.sentence &&
      _originalText.hasMatch(lines[3]);
}

/// The H1 and first sentence of the stub for [status], or null when there is
/// none: the status is not retired, or it is vacated with no successor.
({String title, String sentence})? _stubHead(
  String status, {
  required String? vacatedSuccessor,
}) {
  if (status == 'rejected') {
    return (
      title: '# Retired: rejected',
      sentence: '$_notInForce It has no successor.',
    );
  }
  if (status == 'deprecated') {
    if (vacatedSuccessor == null) return null;
    return (
      title: '# Retired: vacated',
      sentence: _readInstead(vacatedSuccessor),
    );
  }
  if (!status.startsWith(supersededStatusPrefix)) return null;
  final successor = status.substring(supersededStatusPrefix.length);
  if (!decisionReferencePattern.hasMatch(successor)) return null;
  return (title: '# Retired: $status', sentence: _readInstead(successor));
}

String _readInstead(String successor) =>
    '$_notInForce Read $successor instead.';

/// The well-formed reference [sentence] names, or null.
String? _successorIn(String sentence) {
  final successor = _readSentence.firstMatch(sentence)?.group(1);
  return successor != null && decisionReferencePattern.hasMatch(successor)
      ? successor
      : null;
}
