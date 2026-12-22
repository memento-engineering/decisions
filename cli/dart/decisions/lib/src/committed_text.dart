import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// A file's text as git holds it at `HEAD`.
final class CommittedText {
  /// Creates the committed [text] of the file at [path].
  const CommittedText({required this.text, required this.path});

  /// The file's text at `HEAD`.
  final String text;

  /// The file's `/`-separated path from the root of its work tree.
  final String path;
}

/// Reads what git holds of a file.
abstract interface class CommittedTextReader {
  /// The text of [file] at `HEAD`, or null when `HEAD` does not hold it.
  CommittedText? read(String file);
}

/// Reads committed text with the git command line, writing nothing.
///
/// A missing git binary, work tree or commit, and a file `HEAD` does not hold,
/// all read as null.
final class GitCommittedTextReader implements CommittedTextReader {
  /// Creates a reader that runs [executable].
  const GitCommittedTextReader({this.executable = 'git'});

  /// The git binary to run.
  final String executable;

  @override
  CommittedText? read(String file) {
    final directory = p.dirname(p.absolute(file));
    final name = p.basename(file);
    final prefix = _git(directory, ['rev-parse', '--show-prefix']);
    if (prefix == null) return null;
    final text = _git(directory, ['cat-file', 'blob', 'HEAD:./$name']);
    if (text == null) return null;
    final fromRoot = prefix.replaceFirst(RegExp(r'\r?\n$'), '');
    return CommittedText(text: text, path: '$fromRoot$name');
  }

  /// What git prints for [arguments], or null when it fails or cannot run.
  String? _git(String directory, List<String> arguments) {
    try {
      final result = Process.runSync(
        executable,
        arguments,
        workingDirectory: directory,
        stdoutEncoding: null,
      );
      if (result.exitCode != 0) return null;
      return utf8.decode(result.stdout as List<int>, allowMalformed: true);
    } on ProcessException {
      return null;
    }
  }
}
