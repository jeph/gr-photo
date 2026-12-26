import 'dart:typed_data';

import 'package:grphoto/src/looks/domain/look_save_exception.dart';
import 'package:grphoto/src/looks/domain/saved_look.dart';

/// Where the user's looks and their photos are kept. Every change throws a
/// [LookSaveException] when it cannot be stored.
abstract interface class LookRepository {
  /// The stored looks in the order they were saved in, without those this
  /// version cannot read.
  Future<List<SavedLook>> load();

  /// Replaces the stored looks with [looks]; a failure leaves them as they
  /// were.
  Future<void> save(List<SavedLook> looks);

  /// The path of the photo kept for the look with [id]; null when it has
  /// none.
  String? photoPath(String id);

  /// Keeps [photo], a JPEG, for the look with [id].
  Future<void> savePhoto(String id, Uint8List photo);

  /// Deletes the photo kept for the look with [id], if it has one.
  Future<void> deletePhoto(String id);
}
