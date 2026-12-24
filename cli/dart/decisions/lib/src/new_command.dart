import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:args/command_runner.dart';

import 'draft_matches.dart';
import 'index_command.dart';
import 'lint.dart';
import 'record.dart';
import 'register_read.dart';
import 'register_union.dart';
import 'slug_limit_option.dart';

/// Reads the whole of standard input, for `--body -`.
typedef DecisionInputReader = String Function();

/// `decisions new <slug>`: writes one entry with birth values after the
/// mechanical checks [DecisionRecorder] owns, having printed the entries in
/// force that already cover it.
///
/// Exit codes: 0 written, with the result on stdout; 1 refused, with nothing
/// written and the reason on stderr; a missing required flag or slug is a
/// usage error.
final class DecisionNewCommand extends Command<int> {
  /// Creates the command. Without a [_recorder], each run builds a
  /// [DecisionRecordService] over [_linter] and the resolved roster, applying
  /// [_slugLimits] unless `--max-slug-length` names a limit for the run. An
  /// injected [_recorder] keeps the limits it was built with, and
  /// prints no matching entries.
  DecisionNewCommand({
    this._recorder,
    this._linter,
    RegisterPathResolver? registerPaths,
    DecisionInputReader? readInput,
    StringSink? output,
    StringSink? error,
    this._slugLimits = const DecisionSlugLimits(),
  }) : _registerPaths =
           registerPaths ?? (() => const <String>['docs/decisions']),
       _readInput = readInput ?? _readStdin,
       _output = output ?? stdout,
       _error = error ?? stderr {
    argParser
      ..addOption('title', valueHelp: 'text', help: 'The H1. Required.')
      ..addOption(
        'binds',
        valueHelp: 'text',
        help:
            'What a later change would get wrong without this entry. '
            'Required.',
      )
      ..addOption(
        'body',
        valueHelp: 'path',
        help:
            'Markdown after the H1, or - for stdin. Required; needs '
            '"## Context and Problem Statement" and "## Decision Outcome".',
      )
      ..addMultiOption(
        'surface',
        valueHelp: 'glob',
        help: 'Governed path or glob; repeat, at least one.',
      )
      ..addMultiOption(
        'decision-maker',
        valueHelp: 'name',
        help: 'Who made the call; repeat, at least one.',
      )
      ..addMultiOption('consulted', valueHelp: 'name', help: 'Gave input.')
      ..addMultiOption('informed', valueHelp: 'name', help: 'Was notified.')
      ..addMultiOption(
        'obsoletes',
        valueHelp: 'slug',
        help: 'Replaced entirely; slug or <repo>#<slug>.',
      )
      ..addMultiOption(
        'updates',
        valueHelp: 'slug',
        help: 'Amended, stays in force; slug or <repo>#<slug>.',
      )
      ..addOption(
        'bead',
        valueHelp: 'id',
        help: 'Minted decision bead id; omit when trackerless.',
      )
      ..addOption(
        'date',
        valueHelp: 'YYYY-MM-DD',
        help: 'Entry date; defaults to today, local time.',
      )
      ..addOption(
        'register',
        defaultsTo: 'docs/decisions',
        help: 'Register to write into; created when absent.',
      )
      ..addOption(
        'repo-root',
        defaultsTo: '.',
        help: 'Repository root used to resolve surfaces.',
      )
      ..addMultiOption(
        'roster',
        valueHelp: 'register-path',
        help:
            'Sibling register for <repo>#<slug> edges and for the entries '
            'compared; repeatable. Defaults to the composed register '
            'resolver.',
      );
    addMaxSlugLengthOption(argParser);
  }

  final DecisionRecorder? _recorder;
  final DecisionLinter? _linter;
  final DecisionSlugLimits _slugLimits;
  final RegisterPathResolver _registerPaths;
  final DecisionInputReader _readInput;
  final StringSink _output;
  final StringSink _error;

  @override
  String get name => 'new';

  @override
  String get description =>
      'Record a decision: check identity and body, lint, write.\n'
      '\n'
      'Do not record: build plans; instructions from a person to build '
      'something;\n'
      'configuration within rules that already exist; ticket or work-item '
      'contents;\n'
      'routine naming or placement inside the change at hand; instructions '
      'for\n'
      'operating, installing or configuring a tool; descriptions of what code '
      'does\n'
      'today; procedures that code, tests or help text will enforce.\n'
      '"decisions guide decide" has the test for what to record.\n'
      '\n'
      'Exits 0 when written, printing on stdout the entries in force that '
      'cover the same surfaces or have a similar title, then the path, the '
      '<repo>#<slug> handle and one "next:" line per --obsoletes or --updates '
      'edge: the force verb still to run so the target caches this entry. The '
      'matching entries never refuse the new one. Exits 1 when '
      'refused, having written nothing, with the reason on stderr; a '
      'malformed invocation is a usage error.';

  @override
  String get invocation => super.invocation.replaceFirst(
    '[arguments]',
    '<slug> --title <text> --binds <text> --body <path> --surface <glob> '
        '--decision-maker <name> [options]',
  );

  @override
  void printUsage() => _output.writeln(usage);

  @override
  int run() {
    final results = argResults!;
    if (results.rest.length != 1) {
      usageException('Expected exactly one slug.');
    }
    final slugLimits = resolveSlugLimits(this, _slugLimits);
    final title = results.option('title');
    if (title == null || title.trim().isEmpty) {
      usageException('--title is required.');
    }
    final binds = results.option('binds');
    if (binds == null || binds.trim().isEmpty) {
      usageException(
        '--binds is required: say what a later change would get wrong without '
        'this entry.',
      );
    }
    final bodySource = results.option('body');
    if (bodySource == null || bodySource.isEmpty) {
      usageException('--body is required; pass a path, or - for stdin.');
    }
    final surfaces = results.multiOption('surface');
    if (surfaces.isEmpty) usageException('At least one --surface is required.');
    final decisionMakers = results.multiOption('decision-maker');
    if (decisionMakers.isEmpty) {
      usageException('At least one --decision-maker is required.');
    }

    final String body;
    try {
      body = bodySource == '-'
          ? _readInput()
          : File(bodySource).readAsStringSync();
    } on FileSystemException catch (error) {
      _error.writeln('error: cannot read body $bodySource: ${error.message}');
      return 1;
    } on FormatException catch (error) {
      _error.writeln('error: cannot read body $bodySource: ${error.message}');
      return 1;
    }

    final registerPath = results.option('register')!;
    final repoRoot = results.option('repo-root')!;
    final recorder =
        _recorder ??
        _recordService(
          registerPath: registerPath,
          repoRoot: repoRoot,
          slugLimits: slugLimits,
        );
    try {
      final result = recorder.record(
        registerPath: registerPath,
        repoRoot: repoRoot,
        draft: DecisionDraft(
          slug: results.rest.single,
          title: title,
          binds: binds,
          surfaces: surfaces,
          decisionMakers: decisionMakers,
          consulted: results.multiOption('consulted'),
          informed: results.multiOption('informed'),
          obsoletes: results.multiOption('obsoletes'),
          updates: results.multiOption('updates'),
          bead: results.option('bead'),
          date: results.option('date'),
          body: body,
        ),
      );
      _output
        ..writeln('wrote ${result.path}')
        ..writeln(result.citation);
      // An explicit limit is carried, so each step runs as printed.
      final limit = results.option('max-slug-length');
      for (final step in result.nextSteps) {
        final command = step.command;
        _output.writeln(
          'next: ${limit == null ? command : _withLimit(command, limit)}',
        );
      }
      return 0;
    } on DecisionRecordException catch (error) {
      _error.writeln('error: ${error.message}');
      return 1;
    }
  }

  /// The service for this run: it resolves edges through, and compares the
  /// draft with, the registers `--roster` names or else the composed resolver.
  DecisionRecordService _recordService({
    required String registerPath,
    required String repoRoot,
    required DecisionSlugLimits slugLimits,
  }) {
    final explicit = argResults!.multiOption('roster');
    final rosterPaths = (explicit.isNotEmpty ? explicit : _registerPaths())
        .toList(growable: false);
    return DecisionRecordService(
      linter: _linter,
      roster: DecisionRegisterRoster.fromRegisterPaths(
        rosterPaths,
        slugLimits: slugLimits,
      ),
      slugLimits: slugLimits,
      onAccepted: ({required draft, required originRegister}) {
        final matches = readOr(
          (reason) => _error.writeln(
            'warning: cannot read the existing entries to compare with this '
            'one: ${_oneLine(reason)}',
          ),
          () => matchDraft(
            draft: draft,
            originRegister: originRegister,
            repoRoot: repoRoot,
            registerPaths: comparedRegisterPaths(
              rosterPaths: rosterPaths,
              rosterIsExplicit: explicit.isNotEmpty,
              registerPath: registerPath,
              originRegister: originRegister,
            ),
            slugLimits: slugLimits,
          ),
        );
        if (matches == null) return;
        _warnUnparsed(matches.unparsed);
        renderDraftMatches(matches).forEach(_output.writeln);
      },
    );
  }

  /// Writes one line for all the entries that were not compared because they
  /// do not parse, giving the cause of the first in lint's own words.
  void _warnUnparsed(List<DecisionLintDiagnostic> unparsed) {
    if (unparsed.isEmpty) return;
    final DecisionLintDiagnostic(:file, :ruleId, :message) = unparsed.first;
    final cause = '$file: [$ruleId] ${_oneLine(message)}';
    _error.writeln(
      unparsed.length == 1
          ? 'warning: 1 existing entry that does not parse was not compared: '
                '$cause'
          : 'warning: ${unparsed.length} existing entries that do not parse '
                'were not compared; the first is $cause; decisions lint on '
                'their register reports each',
    );
  }

  static String _oneLine(String text) => text.replaceAll(RegExp(r'\s+'), ' ');

  /// [command] with `--max-slug-length [limit]` added to its invocation,
  /// ahead of any `(run in register …)` note.
  static String _withLimit(String command, String limit) {
    final flag = '--max-slug-length ${int.parse(limit.trim())}';
    final note = command.indexOf(' (run in register ');
    return note < 0
        ? '$command $flag'
        : '${command.substring(0, note)} $flag${command.substring(note)}';
  }

  /// Reads standard input as UTF-8; invalid bytes throw a [FormatException],
  /// which [run] reports as a refusal.
  static String _readStdin() {
    // Latin-1 maps every byte to one code unit, so it carries the raw bytes
    // through line reading for a strict UTF-8 decode of the whole input.
    final bytes = BytesBuilder(copy: false);
    String? line;
    while ((line = stdin.readLineSync(
          encoding: latin1,
          retainNewlines: true,
        )) !=
        null) {
      bytes.add(latin1.encode(line!));
    }
    return utf8.decode(bytes.takeBytes());
  }
}
