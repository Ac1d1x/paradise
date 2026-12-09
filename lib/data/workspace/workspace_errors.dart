/// Thrown for anything the caller can fix: a missing file, a binary read, an
/// edit that matched nowhere, or a workspace that is not bound.
///
/// The message is written to be shown to the model, so it says what to do next
/// rather than what went wrong.
class HostFileException implements Exception {
  HostFileException(this.message);

  final String message;

  @override
  String toString() => message;
}
