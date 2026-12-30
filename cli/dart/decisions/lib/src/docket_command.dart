import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import 'docket.dart';
import 'index_command.dart';
import 'lint.dart';
import 'register_read.dart';
import 'register_union.dart';
import 'roster_option.dart';
import 'slug_limit_option.dart';

/// `decisions docket`: says whether a docket is due for one register, and
/// lists its rows.
final class DocketCommand extends Command<int> {
  /// Creates the command, writing the readable result, or JSON under `--json`,
  /// to [output] or standard output, and a refusal to [error] or standard
  /// error.
  ///
  /// The register is checked by [_linter] when one is supplied. Without
  /// `--roster`, [_registerPaths] is invoked at run time for the sibling
  /// registers. Lint and the roster apply each register's limit in
  /// [_slugLimits], unless `--max-slug-length` names one for the run; the
  /// union the docket reads leaves no entry out for it.
  DocketCommand({
    required this._registerPaths,
    this._linter,
    this._slugLimits = const DecisionSlugLimits(),
    StringSink? output,
    StringSink? error,
  }) : _output = output ?? stdout,
       _error = error ?? stderr {
    argParser
      ..addOption(
        'register',
        defaultsTo: 'docs/decisions',
        help: 'Decision register the docket is for.',
      )
      ..addOption(
        'repo-root',
        defaultsTo: '.',
        help: 'Repository root used to resolve governed surfaces.',
      )
      ..addMultiOption(
        'roster',
        valueHelp: 'register-path',
        help: rosterOptionHelp,
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit the schema-versioned JSON result.',
      );
    addMaxSlugLengthOption(argParser);
  }

  final DecisionLinter? _linter;
  final RegisterPathResolver _registerPaths;
  final DecisionSlugLimits _slugLimits;
  final StringSink _output;
  final StringSink _error;

  @override
  String get name => 'docket';

  @override
  String get description =>
      'Compute whether a docket is due, and its rows; writes nothing.\n'
      '\n'
      'Exits 0 with the signals and the rows on stdout, whether or not a '
      'docket is due.\nAn entry that does not parse and a local edge that '
      'does not resolve are rows, and\nwhat lint then did not check is '
      'unavailable. Exits 1 with "error: <reason>" on\nstderr and nothing on '
      'stdout when the register cannot be read or is ambiguous.\n'
      'A malformed invocation is a usage error (64).';

  @override
  void printUsage() => _output.writeln(usage);

  @override
  int run() {
    final results = argResults!;
    if (results.rest.isNotEmpty) {
      usageException('docket takes no positional arguments.');
    }
    final slugLimits = resolveSlugLimits(this, _slugLimits);
    final service = DecisionDocketService(
      roster: resolveRoster(results, _registerPaths, slugLimits),
      slugLimits: slugLimits,
      linter: _linter,
    );
    final docket = readOrRefuse(
      _error,
      () => service.read(
        registerPath: results.option('register')!,
        repoRoot: results.option('repo-root')!,
        carriedOptions: [
          for (final path in results.multiOption('roster')) ...[
            '--roster',
            path,
          ],
          if (results.wasParsed('max-slug-length')) ...[
            '--max-slug-length',
            '${slugLimits.fallback}',
          ],
        ],
      ),
    );
    if (docket == null) return 1;
    _output.writeln(
      results.flag('json') ? jsonEncode(docket.toJson()) : docket.toText(),
    );
    return 0;
  }
}
