import 'dart:io';

import 'entry.dart';
import 'graph.dart';
import 'register_union.dart';

/// Returns what [read] returns, or writes `error: <reason>` to [error] and
/// returns null when a register cannot be read or is ambiguous.
///
/// This is for a command that prints its own refusal and then exits 1. The
/// force verbs' library code maps the same errors through `_refusing` in
/// `mutation.dart`, which rethrows a refusal for its caller to print. Any
/// other error passes through.
T? readOrRefuse<T extends Object>(StringSink error, T Function() read) =>
    readOr((reason) => error.writeln('error: $reason'), read);

/// Returns what [read] returns, or hands the reason to [onRefused] and
/// returns null when a register cannot be read or is ambiguous.
///
/// This holds the one wording of those reasons; [readOrRefuse] is the form for
/// a command that refuses on them. Any other error passes through.
T? readOr<T extends Object>(
  void Function(String reason) onRefused,
  T Function() read,
) {
  final String reason;
  try {
    return read();
  } on DecisionParseException catch (exception) {
    reason = '${exception.file}: ${exception.message}';
  } on DecisionGraphException catch (exception) {
    reason = exception.message;
  } on DecisionRegisterUnionException catch (exception) {
    reason = exception.message;
  } on FileSystemException catch (exception) {
    final message = exception.osError?.message ?? exception.message;
    final path = exception.path;
    // An exception made without a path holds the empty string, not null.
    reason = path == null || path.isEmpty ? message : '$path: $message';
  }
  onRefused(reason);
  return null;
}
