import 'package:decisions/decisions.dart';

/// The Markdown a fixture entry at [path] holds under [status]: its stub when
/// the status takes it out of force, and [authored] otherwise.
///
/// A vacated entry's stub names [vacatedSuccessor].
String fixtureBody({
  required String status,
  required String path,
  required String authored,
  String vacatedSuccessor = 'replacement',
}) => switch (status) {
  'accepted' || 'proposed' => authored,
  'deprecated' => retiredStub(
    status: status,
    path: path,
    successor: vacatedSuccessor,
  ),
  _ => retiredStub(status: status, path: path),
};
