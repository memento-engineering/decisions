import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'clause_map.dart';
import 'committed_text.dart';
import 'doctor_command.dart';
import 'index_command.dart';
import 'instructions_command.dart';
import 'lint.dart';
import 'mutation.dart';
import 'new_command.dart';
import 'register_union.dart';
import 'render_command.dart';
import 'search_command.dart';
import 'slug_limit_option.dart';
import 'version.dart';

/// Composable `decisions` command group.
final class DecisionsCommand extends Command<int> {
  /// Creates the group with injectable services, register resolver, and sinks.
  DecisionsCommand({
    DecisionLinter? linter,
    DecisionMutator? mutator,
    RegisterPathResolver? registerPaths,
    StringSink? output,
    StringSink? error,
    DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
    CommittedTextReader? committedText,
  }) {
    _verbs(
      linter: linter,
      mutator: mutator,
      registerPaths: registerPaths,
      slugLimits: slugLimits,
      committedText: committedText,
      output: output,
      error: error,
    ).forEach(addSubcommand);
  }

  @override
  String get name => 'decisions';

  @override
  String get description => 'Inspect and maintain a decision register.';
}

/// The standalone `decisions` executable: the same verbs as
/// [DecisionsCommand], at top level, plus `--version`.
///
/// [run] never throws a [UsageException]; it reports one on the error sink and
/// returns [usageExitCode].
final class DecisionsCommandRunner extends CommandRunner<int> {
  /// Creates the runner with injectable services, register resolver, and sinks.
  DecisionsCommandRunner({
    DecisionLinter? linter,
    DecisionMutator? mutator,
    RegisterPathResolver? registerPaths,
    StringSink? output,
    StringSink? error,
    DecisionSlugLimits slugLimits = const DecisionSlugLimits(),
    CommittedTextReader? committedText,
  }) : _output = output ?? stdout,
       _error = error ?? stderr,
       super('decisions', 'Inspect and maintain a decision register.') {
    argParser.addFlag(
      'version',
      negatable: false,
      help: 'Print the artifact version and the spec it reads and writes.',
    );
    _verbs(
      linter: linter,
      mutator: mutator,
      registerPaths: registerPaths,
      slugLimits: slugLimits,
      committedText: committedText,
      output: _output,
      error: _error,
    ).forEach(addCommand);
  }

  /// The exit code for a malformed invocation (`EX_USAGE`).
  static const usageExitCode = 64;

  final StringSink _output;
  final StringSink _error;

  /// The `--version` line: the artifact version, then the spec range it
  /// reads and the one spec it writes (`spec-and-artifact-versioning`).
  static String get versionLine =>
      'decisions $decisionsVersion '
      '(reads spec <= ${DecisionLintService.supportedSpec}, '
      'writes spec ${DecisionLintService.supportedSpec})';

  @override
  Future<int> run(Iterable<String> args) async {
    try {
      return await super.run(args) ?? 0;
    } on UsageException catch (error) {
      _error
        ..writeln(error.message)
        ..writeln()
        ..writeln(error.usage);
      return usageExitCode;
    }
  }

  @override
  void printUsage() => _output.writeln(usage);

  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    if (topLevelResults.flag('version')) {
      _output.writeln(versionLine);
      return 0;
    }
    return super.runCommand(topLevelResults);
  }
}

/// Every verb, built once per host so both hosts share one wiring.
List<Command<int>> _verbs({
  required DecisionLinter? linter,
  required DecisionMutator? mutator,
  required RegisterPathResolver? registerPaths,
  required DecisionSlugLimits slugLimits,
  required CommittedTextReader? committedText,
  required StringSink? output,
  required StringSink? error,
}) {
  final resolvedOutput = output ?? stdout;
  final resolvedError = error ?? stderr;
  final resolvedCommittedText = committedText ?? const GitCommittedTextReader();
  final resolvedRegisterPaths =
      registerPaths ?? () => const <String>['docs/decisions'];
  return [
    IndexCommand(
      output: resolvedOutput,
      error: resolvedError,
      registerPaths: resolvedRegisterPaths,
      slugLimits: slugLimits,
    ),
    DecisionSearchCommand(
      registerPaths: resolvedRegisterPaths,
      output: resolvedOutput,
      error: resolvedError,
      slugLimits: slugLimits,
    ),
    _LintCommand(
      linter: linter,
      registerPaths: resolvedRegisterPaths,
      slugLimits: slugLimits,
      output: resolvedOutput,
    ),
    DoctorCommand(output: resolvedOutput, slugLimits: slugLimits),
    RenderCommand(
      output: resolvedOutput,
      error: resolvedError,
      slugLimits: slugLimits,
    ),
    DecisionNewCommand(
      linter: linter,
      registerPaths: resolvedRegisterPaths,
      output: resolvedOutput,
      error: resolvedError,
      slugLimits: slugLimits,
    ),
    for (final verb in _ForceVerb.values)
      _MutationCommand(
        verb: verb,
        mutator: mutator,
        linter: linter,
        registerPaths: resolvedRegisterPaths,
        slugLimits: slugLimits,
        committedText: resolvedCommittedText,
        output: resolvedOutput,
        error: resolvedError,
      ),
    _ClausesCommand(
      registerPaths: resolvedRegisterPaths,
      slugLimits: slugLimits,
      output: resolvedOutput,
      error: resolvedError,
    ),
    _PruneCommand(
      linter: linter,
      registerPaths: resolvedRegisterPaths,
      slugLimits: slugLimits,
      committedText: resolvedCommittedText,
      output: resolvedOutput,
      error: resolvedError,
    ),
    _ResurfaceCommand(
      linter: linter,
      registerPaths: resolvedRegisterPaths,
      slugLimits: slugLimits,
      output: resolvedOutput,
      error: resolvedError,
    ),
    PrimeCommand(output: resolvedOutput),
    GuideCommand(output: resolvedOutput),
    SkillsCommand(output: resolvedOutput, error: resolvedError),
  ];
}

final class _LintCommand extends Command<int> {
  _LintCommand({
    required DecisionLinter? linter,
    required RegisterPathResolver registerPaths,
    required DecisionSlugLimits slugLimits,
    required StringSink output,
  }) : _linter = linter,
       _registerPaths = registerPaths,
       _slugLimits = slugLimits,
       _output = output {
    argParser
      ..addOption(
        'repo-root',
        defaultsTo: '.',
        help: 'Repository root used to resolve governed surfaces.',
      )
      ..addMultiOption('roster', valueHelp: 'register-path', help: _rosterHelp)
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit the schema-versioned JSON result.',
      )
      ..addFlag(
        'gate',
        negatable: false,
        help:
            'CI mode: exempt unmatched surfaces marked roster: and fail on '
            'every other finding.',
      );
    addMaxSlugLengthOption(argParser);
  }

  final DecisionLinter? _linter;
  final RegisterPathResolver _registerPaths;
  final DecisionSlugLimits _slugLimits;
  final StringSink _output;

  @override
  String get name => 'lint';

  @override
  String get description => 'Validate one decision register and its graph.';

  @override
  int run() {
    final positional = argResults!.rest;
    if (positional.length != 1) {
      usageException('Expected exactly one register path.');
    }
    final slugLimits = resolveSlugLimits(this, _slugLimits);
    final linter =
        _linter ??
        DecisionLintService(
          roster: _resolveRoster(argResults!, _registerPaths, slugLimits),
          slugLimits: slugLimits,
        );
    final linted = linter.lint(
      registerPath: positional.single,
      repoRoot: argResults!.option('repo-root')!,
    );
    final gate = argResults!.flag('gate') ? DecisionLintGate(linted) : null;
    final result = gate?.result ?? linted;
    final exempted = gate?.exempt.length ?? 0;
    if (argResults!.flag('json')) {
      _output.writeln(jsonEncode(result.toJson()));
    } else if (result.isClean) {
      _output.writeln(
        exempted == 0
            ? '${result.register}: clean'
            : '${result.register}: clean '
                  '($exempted roster-wide surface(s) exempted)',
      );
    } else {
      for (final diagnostic in result.diagnostics) {
        _output.writeln(
          '${diagnostic.file}: [${diagnostic.ruleId}] '
          '${diagnostic.message}',
        );
      }
    }
    return result.isClean ? 0 : 1;
  }
}

/// The three permitted decision-force operations, as command verbs.
enum _ForceVerb {
  /// Mark a decision as entirely replaced.
  obsolete(successorOption: 'by'),

  /// Record an amendment to an accepted decision.
  update(successorOption: 'by'),

  /// Withdraw a decision after recording a successor.
  vacate(successorOption: 'successor');

  const _ForceVerb({required this.successorOption});

  /// The option naming this verb's successor on the command line.
  final String successorOption;

  /// The verb's one-line summary, as `decisions help` lists it.
  String get summary => switch (this) {
    _ForceVerb.obsolete => 'Mark a decision as entirely replaced.',
    _ForceVerb.update => 'Record an amendment to an accepted decision.',
    _ForceVerb.vacate => 'Withdraw a decision after recording a successor.',
  };

  /// The verb's `--help` description: the [summary], then its contract.
  String get description =>
      '$summary\n'
      '\n'
      '$_cut$_clauseMap'
      'Exits 0 when the target\'s cache is written, printing '
      '"$name <slug>: clean"\non stdout. Exits 1 when refused, having '
      'written nothing, with the reason on stderr;\na missing target or '
      '--$successorOption is a refusal, not a usage error.';

  /// What a verb that takes its target out of force does to the text.
  String get _cut => switch (this) {
    _ForceVerb.obsolete || _ForceVerb.vacate =>
      'The target\'s title and body are replaced by a stub naming the '
          'successor, so its\ntext must be committed at HEAD first.\n'
          '\n',
    _ForceVerb.update => '',
  };

  /// What a retirement asks of a successor that restates its target.
  String get _clauseMap => switch (this) {
    _ForceVerb.obsolete =>
      'A successor with a "## Clause map" must have a row for every clause of '
          'the target\nand of its amendments in force, or the retirement is '
          'refused.\n'
          '\n',
    _ForceVerb.update || _ForceVerb.vacate => '',
  };
}

final class _MutationCommand extends Command<int> {
  _MutationCommand({
    required _ForceVerb verb,
    required DecisionMutator? mutator,
    required DecisionLinter? linter,
    required RegisterPathResolver registerPaths,
    required DecisionSlugLimits slugLimits,
    required CommittedTextReader committedText,
    required StringSink output,
    required StringSink error,
  }) : _verb = verb,
       _mutator = mutator,
       _linter = linter,
       _registerPaths = registerPaths,
       _slugLimits = slugLimits,
       _committedText = committedText,
       _output = output,
       _error = error {
    argParser
      ..addOption(
        verb.successorOption,
        valueHelp: 'slug',
        help:
            'The already-recorded successor decision, as a local slug or '
            '<repo>#<slug>.',
      )
      ..addOption(
        'register',
        defaultsTo: 'docs/decisions',
        help: 'Decision register containing the target entry.',
      )
      ..addOption(
        'repo-root',
        defaultsTo: '.',
        help: 'Repository root used for candidate linting.',
      )
      ..addMultiOption('roster', valueHelp: 'register-path', help: _rosterHelp);
    addMaxSlugLengthOption(argParser);
  }

  final _ForceVerb _verb;
  final DecisionMutator? _mutator;
  final DecisionLinter? _linter;
  final RegisterPathResolver _registerPaths;
  final DecisionSlugLimits _slugLimits;
  final CommittedTextReader _committedText;
  final StringSink _output;
  final StringSink _error;

  @override
  String get name => _verb.name;

  @override
  String get description => _verb.description;

  @override
  void printUsage() => _output.writeln(usage);

  @override
  int run() {
    final slugLimits = resolveSlugLimits(this, _slugLimits);
    final positional = argResults!.rest;
    if (positional.length != 1) {
      _error.writeln('error: expected exactly one target slug');
      return 1;
    }
    final successor = argResults!.option(_verb.successorOption);
    if (successor == null || successor.isEmpty) {
      _error.writeln(
        'error: --${_verb.successorOption} requires a successor slug',
      );
      return 1;
    }

    final mutator =
        _mutator ??
        DecisionMutationService(
          linter: _linter,
          roster: _resolveRoster(argResults!, _registerPaths, slugLimits),
          slugLimits: slugLimits,
          committedText: _committedText,
        );
    final run = switch (_verb) {
      _ForceVerb.obsolete => mutator.obsolete,
      _ForceVerb.update => mutator.update,
      _ForceVerb.vacate => mutator.vacate,
    };

    try {
      run(
        registerPath: argResults!.option('register')!,
        repoRoot: argResults!.option('repo-root')!,
        target: positional.single,
        successor: successor,
      );
      _output.writeln('$name ${positional.single}: clean');
      return 0;
    } on DecisionMutationException catch (error) {
      _error.writeln('error: ${error.message}');
      return 1;
    }
  }
}

/// `decisions clauses`: prints the clause map an author fills in.
final class _ClausesCommand extends Command<int> {
  _ClausesCommand({
    required RegisterPathResolver registerPaths,
    required DecisionSlugLimits slugLimits,
    required StringSink output,
    required StringSink error,
  }) : _registerPaths = registerPaths,
       _slugLimits = slugLimits,
       _output = output,
       _error = error {
    argParser
      ..addOption(
        'register',
        defaultsTo: 'docs/decisions',
        help: 'Decision register containing the entry.',
      )
      ..addMultiOption('roster', valueHelp: 'register-path', help: _rosterHelp)
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit the schema-versioned JSON result.',
      );
    addMaxSlugLengthOption(argParser);
  }

  final RegisterPathResolver _registerPaths;
  final DecisionSlugLimits _slugLimits;
  final StringSink _output;
  final StringSink _error;

  @override
  String get name => 'clauses';

  @override
  String get description =>
      'Print the clause map to fill in before an entry is restated.\n'
      '\n'
      'Prints one table row for each clause of the entry, then of each entry '
      'in force\nthat amends it, with the outcome and the last column empty. '
      'Paste it under a\n"## Clause map" heading in the entry that restates '
      'them.\n'
      '\n'
      'Exits 0 with the rows on stdout. Exits 1 with no rows and the reason '
      'on stderr\nwhen the entry is unknown or not in force, or an amendment '
      'cannot be read. A\nmissing slug is a usage error (exit 64).';

  @override
  String get invocation => '${commandInvocation(this)} clauses <slug>';

  @override
  void printUsage() => _output.writeln(usage);

  @override
  int run() {
    final results = argResults!;
    if (results.rest.length != 1) {
      usageException('Expected exactly one entry slug.');
    }
    final slugLimits = resolveSlugLimits(this, _slugLimits);
    try {
      final clauses =
          DecisionClauseService(
            roster: _resolveRoster(results, _registerPaths, slugLimits),
            slugLimits: slugLimits,
          ).list(
            registerPath: results.option('register')!,
            target: results.rest.single,
          );
      _output.writeln(
        results.flag('json')
            ? jsonEncode(clauses.toJson())
            : clauses.toMarkdown(),
      );
      return 0;
    } on DecisionClauseException catch (error) {
      _error.writeln('error: ${error.message}');
      return 1;
    }
  }
}

/// `decisions prune`: cuts entries retired earlier to their stubs.
final class _PruneCommand extends Command<int> {
  _PruneCommand({
    required DecisionLinter? linter,
    required RegisterPathResolver registerPaths,
    required DecisionSlugLimits slugLimits,
    required CommittedTextReader committedText,
    required StringSink output,
    required StringSink error,
  }) : _linter = linter,
       _registerPaths = registerPaths,
       _slugLimits = slugLimits,
       _committedText = committedText,
       _output = output,
       _error = error {
    argParser
      ..addFlag(
        'all',
        negatable: false,
        help: 'Cut every superseded and rejected entry that is not yet a stub.',
      )
      ..addOption(
        'successor',
        valueHelp: 'slug',
        help:
            'For a vacated entry only: the decision to read instead, as a '
            'local slug or <repo>#<slug>.',
      )
      ..addOption(
        'register',
        defaultsTo: 'docs/decisions',
        help: 'Decision register whose retired entries are cut.',
      )
      ..addOption(
        'repo-root',
        defaultsTo: '.',
        help: 'Repository root used for candidate linting.',
      )
      ..addMultiOption('roster', valueHelp: 'register-path', help: _rosterHelp);
    addMaxSlugLengthOption(argParser);
  }

  final DecisionLinter? _linter;
  final RegisterPathResolver _registerPaths;
  final DecisionSlugLimits _slugLimits;
  final CommittedTextReader _committedText;
  final StringSink _output;
  final StringSink _error;

  @override
  String get name => 'prune';

  @override
  String get description =>
      'Cut an entry retired earlier to its stub; git keeps the text.\n'
      '\n'
      'Takes one slug or --all. The title and body are replaced by a stub, so '
      'the text\nmust be committed at HEAD first. A vacated entry needs '
      '--successor, and stops\n--all until it is cut by itself.\n'
      '\n'
      'Exits 0 when the entries are cut, or already were, printing one line '
      'for each on\nstdout. Exits 1 when refused, having written nothing, '
      'with the reason on stderr;\na missing slug is a refusal, not a usage '
      'error.';

  @override
  String get invocation => '${commandInvocation(this)} prune <slug> | --all';

  @override
  void printUsage() => _output.writeln(usage);

  @override
  int run() {
    final slugLimits = resolveSlugLimits(this, _slugLimits);
    final results = argResults!;
    final all = results.flag('all');
    final successor = results.option('successor');
    if (results.rest.length != (all ? 0 : 1)) {
      _error.writeln('error: expected exactly one target slug, or --all');
      return 1;
    }
    if (all && successor != null) {
      _error.writeln(
        'error: --successor names one vacated entry\'s successor; it does '
        'not go with --all',
      );
      return 1;
    }

    final service = DecisionPruneService(
      linter: _linter,
      roster: _resolveRoster(results, _registerPaths, slugLimits),
      slugLimits: slugLimits,
      committedText: _committedText,
    );
    final registerPath = results.option('register')!;
    final repoRoot = results.option('repo-root')!;
    try {
      if (all) {
        final cut = service.pruneAll(
          registerPath: registerPath,
          repoRoot: repoRoot,
        );
        if (cut.isEmpty) _output.writeln('prune --all: nothing to cut');
        for (final slug in cut) {
          _output.writeln('prune $slug: cut');
        }
        return 0;
      }
      final target = results.rest.single;
      final cut = service.prune(
        registerPath: registerPath,
        repoRoot: repoRoot,
        target: target,
        successor: successor,
      );
      _output.writeln('prune $target: ${cut ? 'cut' : 'already cut'}');
      return 0;
    } on DecisionMutationException catch (error) {
      _error.writeln('error: ${error.message}');
      return 1;
    }
  }
}

/// `decisions resurface`: re-points one surface glob after a move.
final class _ResurfaceCommand extends Command<int> {
  _ResurfaceCommand({
    required DecisionLinter? linter,
    required RegisterPathResolver registerPaths,
    required DecisionSlugLimits slugLimits,
    required StringSink output,
    required StringSink error,
  }) : _linter = linter,
       _registerPaths = registerPaths,
       _slugLimits = slugLimits,
       _output = output,
       _error = error {
    argParser
      ..addOption(
        'from',
        valueHelp: 'glob',
        help: 'The surface glob to replace, exactly as entries carry it.',
      )
      ..addOption(
        'to',
        valueHelp: 'glob',
        help: 'The surface glob that replaces it.',
      )
      ..addMultiOption(
        'entry',
        valueHelp: 'slug',
        help:
            'Rewrite only this entry; repeatable. Defaults to every entry '
            'carrying --from.',
      )
      ..addOption(
        'register',
        defaultsTo: 'docs/decisions',
        help: 'Decision register whose entries are rewritten.',
      )
      ..addOption(
        'repo-root',
        defaultsTo: '.',
        help: 'Repository root used to resolve --to and for candidate linting.',
      )
      ..addMultiOption('roster', valueHelp: 'register-path', help: _rosterHelp);
    addMaxSlugLengthOption(argParser);
  }

  final DecisionLinter? _linter;
  final RegisterPathResolver _registerPaths;
  final DecisionSlugLimits _slugLimits;
  final StringSink _output;
  final StringSink _error;

  @override
  String get name => 'resurface';

  @override
  String get description =>
      'Re-point a surface glob after a move; records no entry.\n'
      '\n'
      'Exits 0 when the entries carrying --from are rewritten, printing each '
      'rewritten\nslug on stdout. Exits 1 when refused, having written '
      'nothing, with the reason on\nstderr; a missing --from or --to is a '
      'refusal, not a usage error.';

  @override
  void printUsage() => _output.writeln(usage);

  @override
  int run() {
    final slugLimits = resolveSlugLimits(this, _slugLimits);
    final results = argResults!;
    if (results.rest.isNotEmpty) {
      _error.writeln('error: resurface takes no positional arguments');
      return 1;
    }
    final from = results.option('from');
    if (from == null || from.isEmpty) {
      _error.writeln('error: --from requires a glob');
      return 1;
    }
    final to = results.option('to');
    if (to == null || to.isEmpty) {
      _error.writeln('error: --to requires a glob');
      return 1;
    }

    final service = DecisionResurfaceService(
      linter: _linter,
      roster: _resolveRoster(results, _registerPaths, slugLimits),
      slugLimits: slugLimits,
    );
    try {
      final rewritten = service.resurface(
        registerPath: results.option('register')!,
        repoRoot: results.option('repo-root')!,
        from: from,
        to: to,
        entries: results.multiOption('entry'),
      );
      for (final slug in rewritten) {
        _output.writeln(slug);
      }
      return 0;
    } on DecisionMutationException catch (error) {
      _error.writeln('error: ${error.message}');
      return 1;
    }
  }
}

const _rosterHelp =
    'Sibling decision register resolved for <repo>#<slug> edges; repeatable. '
    'Defaults to the composed register resolver.';

/// The roster a verb resolves cross-register references against.
///
/// Explicit `--roster` paths win; otherwise the composed resolver is read
/// afresh, so a station sees the registers its roster mounts right now. Each
/// sibling is read under its own limit in [slugLimits].
DecisionRoster _resolveRoster(
  ArgResults results,
  RegisterPathResolver registerPaths,
  DecisionSlugLimits slugLimits,
) {
  final explicit = results.multiOption('roster');
  return DecisionRegisterRoster.fromRegisterPaths(
    explicit.isNotEmpty ? explicit : registerPaths(),
    slugLimits: slugLimits,
  );
}
