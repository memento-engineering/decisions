import 'dart:io';

import 'package:decisions/decisions.dart';
import 'package:path/path.dart' as p;

/// Answers with each file as it stands, as if it had just been committed
/// under `docs/decisions`.
final class WorkingTreeText implements CommittedTextReader {
  /// Creates the reader.
  const WorkingTreeText();

  @override
  CommittedText? read(String file) => CommittedText(
    text: File(file).readAsStringSync(),
    path: 'docs/decisions/${p.basename(file)}',
  );
}

/// Fails the test that reads committed text through it.
final class NoGitRead implements CommittedTextReader {
  /// Creates the reader.
  const NoGitRead();

  @override
  CommittedText? read(String file) =>
      throw StateError('read the committed text of $file');
}

/// Makes [root] a git repository with no commit.
void initRepository(Directory root) =>
    runGit(root, ['init', '--quiet', '--initial-branch=main']);

/// Commits every file under [root], a repository.
void commitAll(Directory root, {String message = 'fixture'}) {
  runGit(root, ['add', '--all']);
  runGit(root, ['commit', '--quiet', '--message', message]);
}

/// Runs git in [root] and returns what it printed, failing the test when git
/// fails.
///
/// Nothing of the developer's own configuration or environment applies.
String runGit(Directory root, List<String> arguments) {
  final result = Process.runSync(
    'git',
    [
      for (final setting in [
        'user.name=Fixture',
        'user.email=fixture@example.invalid',
        'commit.gpgSign=false',
        'core.autocrlf=false',
        'core.hooksPath=${p.join(root.path, '.git', 'no-hooks')}',
      ]) ...['-c', setting],
      ...arguments,
    ],
    workingDirectory: root.path,
    includeParentEnvironment: false,
    environment: gitFreeEnvironment(),
  );
  if (result.exitCode != 0) {
    throw StateError('git ${arguments.join(' ')}: ${result.stderr}');
  }
  return result.stdout as String;
}

/// This process's environment without any `GIT_` variable, and with git's
/// user and system configuration files turned off.
Map<String, String> gitFreeEnvironment() => {
  for (final MapEntry(:key, :value) in Platform.environment.entries)
    if (!key.startsWith('GIT_')) key: value,
  'GIT_CONFIG_GLOBAL': Platform.isWindows ? 'NUL' : '/dev/null',
  'GIT_CONFIG_NOSYSTEM': '1',
};
