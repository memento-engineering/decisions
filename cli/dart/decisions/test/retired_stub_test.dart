import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _path = 'docs/decisions/2026-01-01-old-rule.md';
const _original = 'Original text: `git log -p -- $_path`';

void main() {
  late Directory sandbox;

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('retired-stub-test-');
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  /// The entry parsed from a file with [status] and [body].
  DecisionEntry entry(String status, String body, {String newline = '\n'}) {
    final file = File(p.join(sandbox.path, '2026-01-01-old-rule.md'));
    final text =
        '''
---
status: "$status"
date: 2026-01-01
decision-makers: [fixture]
register:
  spec: 1
  slug: old-rule
  surfaces: ["lib/**"]
---

$body''';
    file.writeAsStringSync(text.replaceAll('\n', newline));
    return parseEntry(file.path);
  }

  final forms = <String, ({String status, String? successor, String text})>{
    'superseded by a local slug': (
      status: 'superseded by new-rule',
      successor: null,
      text:
          '# Retired: superseded by new-rule\n'
          '\n'
          'Not in force. Read new-rule instead.\n'
          '$_original\n',
    ),
    'superseded by a qualified slug': (
      status: 'superseded by the_grid#new-rule',
      successor: null,
      text:
          '# Retired: superseded by the_grid#new-rule\n'
          '\n'
          'Not in force. Read the_grid#new-rule instead.\n'
          '$_original\n',
    ),
    'vacated for a local slug': (
      status: 'deprecated',
      successor: 'new-rule',
      text:
          '# Retired: vacated\n'
          '\n'
          'Not in force. Read new-rule instead.\n'
          '$_original\n',
    ),
    'vacated for a qualified slug': (
      status: 'deprecated',
      successor: 'the_grid#new-rule',
      text:
          '# Retired: vacated\n'
          '\n'
          'Not in force. Read the_grid#new-rule instead.\n'
          '$_original\n',
    ),
    'rejected': (
      status: 'rejected',
      successor: null,
      text:
          '# Retired: rejected\n'
          '\n'
          'Not in force. It has no successor.\n'
          '$_original\n',
    ),
  };

  for (final MapEntry(key: name, value: form) in forms.entries) {
    group(name, () {
      test('is written in its one form', () {
        expect(
          retiredStub(
            status: form.status,
            path: _path,
            successor: form.successor,
          ),
          form.text,
        );
      });

      test('is recognized with LF and with CRLF line endings', () {
        expect(isRetiredStub(entry(form.status, form.text)), isTrue);
        expect(
          isRetiredStub(entry(form.status, form.text, newline: '\r\n')),
          isTrue,
        );
      });

      test('is recognized at any path', () {
        for (final path in ['elsewhere/old-rule.md', "a dir/it's.md", 'é.md']) {
          final stub = retiredStub(
            status: form.status,
            path: path,
            successor: form.successor,
          );
          expect(isRetiredStub(entry(form.status, stub)), isTrue, reason: path);
        }
      });

      test('is not recognized with any text added or changed', () {
        final bodies = {
          'text above': 'A note.\n\n${form.text}',
          'text below': '${form.text}\nThe old rule still helps.\n',
          'a line below': '${form.text}The old rule still helps.\n',
          'no blank line': form.text.replaceFirst('\n\n', '\n'),
          'an empty path': form.text.replaceFirst(_path, ''),
          'a backtick in the path': form.text.replaceFirst(_path, 'a`b.md'),
          'trailing text': '${form.text.trimRight()} and more\n',
          'authored text': '# A rule\n\nThe rule.\n',
        };
        for (final MapEntry(key: what, value: body) in bodies.entries) {
          expect(
            isRetiredStub(entry(form.status, body)),
            isFalse,
            reason: what,
          );
        }
      });

      test('is not a stub under another status', () {
        for (final status in [
          'accepted',
          'proposed',
          'rejected',
          'deprecated',
          'superseded by other-rule',
        ]) {
          if (status == form.status) continue;
          expect(
            isRetiredStub(entry(status, form.text)),
            isFalse,
            reason: status,
          );
        }
      });
    });
  }

  test('a superseded stub must name the successor its status names', () {
    final stub = forms['superseded by a local slug']!.text;
    for (final body in [
      stub.replaceAll('new-rule', 'other-rule'),
      stub.replaceFirst('Read new-rule', 'Read other-rule'),
      stub.replaceFirst('superseded by new-rule', 'superseded by other-rule'),
    ]) {
      expect(isRetiredStub(entry('superseded by new-rule', body)), isFalse);
    }
  });

  test('a vacated stub must name a well-formed successor', () {
    final stub = forms['vacated for a local slug']!.text;
    for (final successor in ['New-Rule', '<successor>', 'new rule', 'a#b#c']) {
      expect(
        isRetiredStub(
          entry('deprecated', stub.replaceFirst('new-rule', successor)),
        ),
        isFalse,
        reason: successor,
      );
    }
  });

  test('a path a shell would split is quoted', () {
    expect(
      retiredStub(status: 'rejected', path: 'my docs/a.md'),
      endsWith("`git log -p -- 'my docs/a.md'`\n"),
    );
  });

  test('refuses what has no form', () {
    final calls = <String, String Function()>{
      'accepted': () => retiredStub(status: 'accepted', path: _path),
      'a malformed superseded status': () =>
          retiredStub(status: 'superseded by New', path: _path),
      'vacated with no successor': () =>
          retiredStub(status: 'deprecated', path: _path),
      'vacated with a malformed successor': () =>
          retiredStub(status: 'deprecated', path: _path, successor: 'New'),
      'a successor for a superseded entry': () => retiredStub(
        status: 'superseded by new-rule',
        path: _path,
        successor: 'new-rule',
      ),
      'a successor for a rejected entry': () =>
          retiredStub(status: 'rejected', path: _path, successor: 'new-rule'),
      'an empty path': () => retiredStub(status: 'rejected', path: ''),
      'a backtick in the path': () =>
          retiredStub(status: 'rejected', path: 'a`b.md'),
      'a newline in the path': () =>
          retiredStub(status: 'rejected', path: 'a\nb.md'),
    };
    for (final MapEntry(key: what, value: call) in calls.entries) {
      expect(call, throwsArgumentError, reason: what);
    }
  });
}
