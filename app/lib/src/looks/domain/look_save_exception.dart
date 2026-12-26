/// The phone could not store a change to the saved looks.
final class LookSaveException implements Exception {
  const new([this.cause]);

  /// What the storage reported, for the debug log.
  final Object? cause;

  @override
  String toString() => 'LookSaveException: $cause';
}
