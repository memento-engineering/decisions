/// The decisions register engine — the deterministic half of the pattern.
///
/// A register is a directory of MADR-profile markdown files. This library
/// parses them into [DecisionEntry] values; the graph, lint and render layers
/// build on top. See `SPEC.md` at the repository root.
library;

export 'src/clause_map.dart';
export 'src/command.dart';
export 'src/committed_text.dart';
export 'src/docket.dart';
export 'src/docket_command.dart';
export 'src/doctor.dart';
export 'src/doctor_command.dart';
export 'src/entry.dart';
export 'src/graph.dart';
export 'src/guide.dart';
export 'src/index.dart';
export 'src/index_command.dart';
export 'src/instructions_command.dart';
export 'src/lint.dart';
export 'src/mutation.dart';
export 'src/new_command.dart';
export 'src/record.dart';
export 'src/register_union.dart';
export 'src/render.dart';
export 'src/render_command.dart';
export 'src/retired_stub.dart';
export 'src/search.dart';
export 'src/search_command.dart';
export 'src/version.dart';
