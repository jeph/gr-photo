import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/platform/device_services.dart';

import 'saved_files.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  void answer(String channel, Map<String, String> answers) {
    final mocked = MethodChannel(channel);
    messenger.setMockMethodCallHandler(
      mocked,
      (call) async => answers[call.method],
    );
    addTearDown(() => messenger.setMockMethodCallHandler(mocked, null));
  }

  test("on a phone the app's files are in its application support and cache "
      'folders, the debug log in debug-log', () async {
    final files = await SavedFiles.create();
    answer('plugins.flutter.io/path_provider', {
      'getApplicationSupportDirectory': files.data.path,
      'getApplicationCacheDirectory': files.cache.path,
    });
    answer('io.jeph.grphoto/device', {'name': 'Phone', 'version': '1.2.3'});

    final services = await buildDeviceServices(
      directHttpUri: Uri.parse('http://127.0.0.1:1'),
    );
    expect(services.dataDir.path, files.data.path);
    expect(services.cacheDir.path, files.cache.path);
    expect(services.debugLogDir.path, '${files.data.path}/debug-log');
  });

  test('a start changes none of the saved files', () async {
    final files = await SavedFiles.create();
    // Each with something a rewrite would lose or change.
    await files.writeJson('data/cameras.json', {
      'cameras': [
        {
          'paired': {'serialNumber': '1234567'},
          'name': 'Street',
          'pairedAt': '2026-11-07T09:41:00.000Z',
        },
        'GR',
      ],
    });
    await files.writeJson('data/settings.json', {
      'themeMode': 'sepia',
      'debugLogging': false,
    });
    await files.writeJson('data/looks.json', {
      'looks': [
        {'id': 'broken'},
      ],
    });
    await files.writeText('data/looks/broken.jpg', 'photo');
    await files.writeJson('data/downloads.json', {
      'version': 1,
      'jobs': [
        {'id': 'broken'},
      ],
      'downloaded': {
        '1234567': ['sd1|100RICOH/R0000001.JPG'],
      },
    });
    await files.writeText('data/debug-log/trace-000001.jsonl', '{"cut');
    await files.writeJson('cache/1234567/library.json', {
      'version': 1,
      'files': [
        {'s': 'sd1', 'd': '100RICOH', 'f': 'R0000001.JPG'},
      ],
    });
    final before = files.contents();

    final app = await files.start();
    expect(app.models.cameras.current!.name, 'Street');
    expect(app.models.library.model.shots, hasLength(1));
    await app.close();
    expect(files.contents(), before);
  });
}
