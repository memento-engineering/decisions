/// The citation graph of a decision register: which entries are in force, and which obsolete each
/// other in a cycle.
///
/// Everything here is generated from `spec/DecisionGraph.dfy`, where it is proved. Start with
/// [buildGraph], then ask [forceOf], [outgoingFrom], [incomingTo] or [obsoletesCycles], which
/// reports each cycle once. Each of them but the last can fail, and [messageOf] puts the error into
/// words.
///
/// The collections in the signatures are immutable values from `package:dafny_values`. This library
/// exports the ones it uses, so no second import is needed.
library;

import 'src/decision_graph.g.dart';

export 'src/decision_graph.g.dart';
