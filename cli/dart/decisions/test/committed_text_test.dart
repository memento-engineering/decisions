import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/committed_text.dart';

void main() {
  late Directory root;
  const reader = GitCommittedTextReader();

  setUp(() {
    root = Directory.systemTemp.createTempSync('committed-text-test-');
  });

  tearDown(() => root.deleteSync(recursive: true));

  File write(String path, String text) => File(p.join(root.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  test('a committed file reads as its text and its path from the root', () {
    initRepository(root);
    final file = write('docs/decisions/a.md', 'é\r\ntext\n');
    commitAll(root);

    final committed = reader.read(file.path)!;

    expect(committed.text, 'é\r\ntext\n');
    expect(committed.path, 'docs/decisions/a.md');
  });

  test('an edited file reads as it was committed', () {
    initRepository(root);
    final file = write('a.md', 'committed\n');
    commitAll(root);
    file.writeAsStringSync('edited\n');

    final committed = reader.read(file.path)!;

    expect(committed.text, 'committed\n');
    expect(committed.path, 'a.md');
    expect(file.readAsStringSync(), 'edited\n');
  });

  test('a register below the root keeps its path from the root', () {
    initRepository(root);
    final file = write('sub/docs/decisions/a.md', 'text\n');
    commitAll(root);

    expect(reader.read(file.path)!.path, 'sub/docs/decisions/a.md');
  });

  test('an untracked file reads as null', () {
    initRepository(root);
    write('a.md', 'text\n');
    commitAll(root);

    expect(reader.read(write('b.md', 'text\n').path), isNull);
  });

  test('a staged file that was never committed reads as null', () {
    initRepository(root);
    write('a.md', 'text\n');
    commitAll(root);
    final staged = write('b.md', 'text\n');
    runGit(root, ['add', '--all']);

    expect(reader.read(staged.path), isNull);
  });

  test('a repository with no commit reads as null', () {
    initRepository(root);
    final file = write('a.md', 'text\n');
    runGit(root, ['add', '--all']);

    expect(reader.read(file.path), isNull);
  });

  test('a directory with no work tree reads as null', () {
    expect(reader.read(write('a.md', 'text\n').path), isNull);
  });

  test('a missing git binary reads as null', () {
    initRepository(root);
    final file = write('a.md', 'text\n');
    commitAll(root);

    const missing = GitCommittedTextReader(executable: 'no-such-git-binary');
    expect(missing.read(file.path), isNull);
  });
}
