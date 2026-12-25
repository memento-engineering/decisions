import 'package:args/args.dart';

import 'index_command.dart';
import 'register_union.dart';

/// The help of `--roster`, alike on every verb that takes it.
const rosterOptionHelp =
    'Sibling decision register resolved for <repo>#<slug> edges; repeatable. '
    'Defaults to the composed register resolver.';

/// The roster a verb resolves cross-register references against.
///
/// Explicit `--roster` paths win; otherwise the composed resolver is read
/// afresh, so a station sees the registers its roster mounts right now. Each
/// sibling is read under its own limit in [slugLimits].
DecisionRoster resolveRoster(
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
