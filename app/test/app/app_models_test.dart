import 'package:flutter_test/flutter_test.dart';
import 'package:grphoto/src/downloads/domain/download_engine.dart';
import 'package:grphoto/src/home/presentation/cameras_screen.dart';

import '../support/test_app.dart';

void main() {
  test('the dev and unflavored builds save to their own album, prod to '
      'GR Photo', () {
    expect(DownloadEngine.albumFor('dev'), 'GR Photo Dev');
    expect(DownloadEngine.albumFor(null), 'GR Photo Dev');
    expect(DownloadEngine.albumFor('prod'), 'GR Photo');
    expect(DownloadEngine.albumFor('standalone'), 'GR Photo');
  });

  testWidgets('the app starts when the debug log folder cannot be opened', (
    tester,
  ) async {
    final app = (await tester.runAsync(
      () => createTestApp(debugLogBlocked: true),
    ))!;
    expect(app.models.debugLog.available, isFalse);
    await app.pumpApp(tester);
    await pumpUntilFound(tester, find.byType(CamerasScreen));

    await app.dispose();
  });
}
