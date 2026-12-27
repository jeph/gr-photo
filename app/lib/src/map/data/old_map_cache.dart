import 'dart:io';

import 'package:flutter/foundation.dart';

/// Deletes the map pieces that the `maplibre_gl` plugin of GR Photo up to
/// 0.0.26 kept in [data], the app's support directory, up to 50 MB: in
/// `mbgl-offline.db` on Android and `<bundle ID>/.mapbox` on iOS. The map
/// keeps them elsewhere now and never reads these.
Future<void> deleteOldMapCache(Directory data) async {
  try {
    await for (final entry in data.list()) {
      if (entry is File && entry.path.contains('/mbgl-offline.db')) {
        await entry.delete();
      }
      final mapbox = Directory('${entry.path}/.mapbox');
      if (entry is Directory && mapbox.existsSync()) {
        await mapbox.delete(recursive: true);
      }
    }
  } on FileSystemException catch (e) {
    debugPrint('Deleting the old map cache failed: $e');
  }
}
