import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';

import 'index.dart';
import 'register_read.dart';
import 'register_union.dart';
import 'slug_limit_option.dart';

/// Resolves decision-register directories at command run time.
typedef RegisterPathResolver = Iterable<String> Function();

/// Emits a structured decision index over explicit or resolved registers.
final class IndexCommand extends Command<int> {
  /// Creates the command, writing the readable summary, or JSON under
  /// `--json`, to [output] or standard output, and a refusal to [error] or
  /// standard error.
  ///
  /// Explicit positional paths win. When argv carries none, [registerPaths]
  /// is invoked at run time; omitting it preserves the tier-1 zero-path
  /// refusal. Every register is read under its limit in [slugLimits] unless
  /// `--max-slug-length` names one for the run.
  IndexCommand({
    StringSink? output,
    StringSink? error,
    RegisterPathResolver? registerPaths,
    DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
  }) : _output = output ?? stdout,
       _error = error ?? stderr,
       _registerPaths = registerPaths,
       _slugLimits = slugLimits {
    argParser
      ..addOption(
        'surface',
        abbr: 's',
        valueHelp: 'register/path',
        help:
            'Keep only decisions governing this roster-qualified path '
            '(register/path). A register the index does not carry is a '
            'usage error (exit 64).',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit the schema-versioned JSON result.',
      );
    addMaxSlugLengthOption(argParser);
  }

  final StringSink _output;
  final StringSink _error;
  final RegisterPathResolver? _registerPaths;
  final DecisionSlugLimits _slugLimits;

  @override
  String get name => 'index';

  @override
  String get description =>
      'Index one or more decision-register directories: a readable summary, '
      'or JSON under --json.\n'
      '\n'
      'Exits 0 with the index on stdout; an entry that does not parse and a '
      'local\nedge that does not resolve are reported in the result\'s '
      'diagnostics.\nExits 1 with "error: <reason>" on stderr and nothing on '
      'stdout when a\nregister cannot be read or is ambiguous.\n'
      'A malformed invocation is a usage error (64).';

  @override
  void printUsage() => _output.writeln(usage);

  @override
  FutureOr<int> run() {
    final results = argResults!;
    final slugLimits = resolveSlugLimits(this, _slugLimits);
    final explicitPaths = results.rest;
    final registerPaths = explicitPaths.isNotEmpty
        ? explicitPaths
        : _registerPaths?.call().toList(growable: false) ?? const <String>[];
    if (registerPaths.isEmpty) {
      usageException('at least one register directory is required');
    }

    final surface = results.option('surface');
    final union = readOrRefuse(
      _error,
      () => DecisionRegisterUnion.fromRegisterPaths(
        registerPaths,
        slugLimits: slugLimits,
      ),
    );
    if (union == null) return 1;
    if (surface != null) {
      final register = decisionSurfaceRegister(surface);
      if (union.findRegister(register) == null) {
        final indexed =
            union.registers
                .map((snapshot) => snapshot.originRegister)
                .toList(growable: false)
              ..sort();
        usageException(
          'unknown register $register in --surface $surface; '
          'indexed registers: ${indexed.join(', ')}',
        );
      }
    }
    final all = DecisionIndex.fromUnion(union);
    final index = surface == null ? all : all.governing(surface);
    if (results.flag('json')) {
      _output.writeln(jsonEncode(index.toJson()));
    } else {
      _writeSummary(index);
    }
    return 0;
  }

  void _writeSummary(DecisionIndex index) {
    _output.writeln('decisions: ${index.decisions.length}');
    for (final decision in index.decisions) {
      _output.writeln(
        '- ${decision.originRegister}#${decision.slug} [${decision.status}]',
      );
    }
    _output.writeln('diagnostics: ${index.diagnostics.length}');
    for (final diagnostic in index.diagnostics) {
      _output.writeln(
        '- ${diagnostic.file}: [${diagnostic.ruleId}] ${diagnostic.message}',
      );
    }
  }
}
