import 'package:grphoto/src/cameras/domain/saved_camera.dart';

/// Keeps the paired cameras between runs of the app.
abstract interface class CameraRepository {
  /// The cameras last saved, in their order. Never fails: what cannot be
  /// read is left out.
  Future<List<SavedCamera>> load();

  /// Replaces what is kept with [cameras], after the saves already asked
  /// for. The returned future fails with an [Exception] when this save does,
  /// which is also reported in the debug log; later saves still run.
  Future<void> save(List<SavedCamera> cameras);
}
