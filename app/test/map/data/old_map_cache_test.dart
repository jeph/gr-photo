import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/map/data/old_map_cache.dart';

void main() {
  test("only the old plugin's map pieces are deleted", () async {
    final data = await Directory.systemTemp.createTemp('grphoto_map_');
    addTearDown(() => data.delete(recursive: true));
    Future<File> file(String name) async =>
        await (await File('${data.path}/$name').create(recursive: true))
            .writeAsString('x');

    final old = [
      await file('mbgl-offline.db'),
      await file('mbgl-offline.db-journal'),
      await file('io.jeph.grphoto/.mapbox/cache.db'),
    ];
    final kept = [
      await file('cameras.json'),
      await file('maplibre_native.db'),
      await file('looks/1.jpg'),
      await file('io.jeph.grphoto/other'),
    ];

    await deleteOldMapCache(data);
    expect(old.where((file) => file.existsSync()), isEmpty);
    expect(kept.where((file) => !file.existsSync()), isEmpty);
  });
}
