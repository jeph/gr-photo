import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:grphoto/src/connection/domain/connection_status.dart';
import 'package:grphoto/src/connection/presentation/desktop_not_connected.dart';
import 'package:grphoto/src/downloads/domain/media_saver.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';
import 'package:grphoto/src/library/presentation/desktop_library_page.dart';
import 'package:grphoto/src/library/presentation/desktop_selection_tray.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_compare.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_grid.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_marks.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_panel.dart';
import 'package:grphoto/src/library/presentation/desktop_shot_viewer.dart';
import 'package:grphoto/src/library/presentation/desktop_whole_photo.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/library/presentation/shot_pages.dart';
import 'package:grphoto/src/map/presentation/photo_map.dart';
import 'package:grphoto/src/navigation/domain/desktop_navigation.dart';
import 'package:grphoto/src/settings/domain/settings.dart';
import 'package:grphoto/src/shared/widgets/desktop_button.dart';
import 'package:grphoto/src/shared/widgets/desktop_scaffold.dart';
import 'package:grphoto/src/shared/widgets/desktop_sheet.dart';
import 'package:grphoto/src/shared/widgets/window_drag_area.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/test_app.dart';

String _name(int n) => 'R${n.toString().padLeft(7, '0')}';

DateTime _taken(int n) => DateTime(2026, 11, 5, 8).add(Duration(minutes: n));

FakePhoto _jpeg(int n) => FakePhoto('100RICOH', '${_name(n)}.JPG', _taken(n));

List<FakePhoto> _pair(int n) => [
  _jpeg(n),
  FakePhoto('100RICOH', '${_name(n)}.DNG', _taken(n)),
];

FakePhoto _movie(int n) => FakePhoto('100RICOH', '${_name(n)}.MOV', _taken(n));

/// The cell of the shot with number [n]; the grid starts with the highest.
Finder _cell(int n) => find.byWidgetPredicate(
  (w) => w is DesktopShotCell && w.shot.base == _name(n),
);

Finder _key(String key) => find.byKey(Key(key));

/// The Library of a camera holding [photos], all their dates known.
Future<TestApp> _open(
  WidgetTester tester,
  List<FakePhoto> photos, {
  Size size = const Size(1280, 800),
  int? downloadBytesPerSecond,
}) async {
  final app = (await tester.runAsync(
    () => createTestApp(
      config: FakeCameraConfig(
        bonded: true,
        httpLatency: Duration.zero,
        photos: photos,
        downloadBytesPerSecond: downloadBytesPerSecond,
      ),
      saveCamera: true,
    ),
  ))!;
  await app.pumpDesktop(tester, size: size);
  final model = app.models.library.model;
  await pumpUntil(tester, () => model.shots != null, reason: 'listing');
  for (final s in model.shots!) {
    unawaited(model.ensureInfo(s.primary));
  }
  await pumpUntil(
    tester,
    () => model.shots!.every((s) => model.info(s.primary) != null),
    reason: 'every date',
  );
  await pumpRounds(tester, 3);
  return app;
}

/// The number of the shot in the grid with the ring; null without one.
int? _active(WidgetTester tester) => [
  for (final cell in tester.widgetList<DesktopShotCell>(
    find.byType(DesktopShotCell),
  ))
    if (cell.active) int.parse(cell.shot.base.substring(1)),
].singleOrNull;

/// The numbers of the shots in the grid with a tick, highest first.
List<int> _chosen(WidgetTester tester) => [
  for (final cell in tester.widgetList<DesktopShotCell>(
    find.byType(DesktopShotCell),
  ))
    if (cell.selected) int.parse(cell.shot.base.substring(1)),
];

Future<void> _click(
  WidgetTester tester,
  Finder finder, {
  LogicalKeyboardKey? holding,
}) async {
  // Longer than a double click.
  await tester.pump(const Duration(milliseconds: 500));
  if (holding != null) await tester.sendKeyDownEvent(holding);
  await tester.tap(finder, kind: PointerDeviceKind.mouse);
  if (holding != null) await tester.sendKeyUpEvent(holding);
  await tester.pump();
}

Future<void> _doubleClick(WidgetTester tester, Finder finder) async {
  await _click(tester, finder);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(finder, kind: PointerDeviceKind.mouse);
  await pumpRounds(tester, 15);
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  LogicalKeyboardKey? holding,
  int times = 1,
}) async {
  if (holding != null) await tester.sendKeyDownEvent(holding);
  for (var i = 0; i < times; i++) {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }
  if (holding != null) await tester.sendKeyUpEvent(holding);
  await pumpRounds(tester, 1);
}

const LogicalKeyboardKey _up = LogicalKeyboardKey.arrowUp;
const LogicalKeyboardKey _down = LogicalKeyboardKey.arrowDown;
const LogicalKeyboardKey _left = LogicalKeyboardKey.arrowLeft;
const LogicalKeyboardKey _right = LogicalKeyboardKey.arrowRight;
const LogicalKeyboardKey _shift = LogicalKeyboardKey.shiftLeft;
const LogicalKeyboardKey _cmd = LogicalKeyboardKey.metaLeft;
const LogicalKeyboardKey _esc = LogicalKeyboardKey.escape;

/// The shot [n] in the tray.
Finder _inTray(int n) => find.descendant(
  of: _tray,
  matching: find.bySemanticsLabel(RegExp(_name(n))),
);

/// The line of the open menu that starts with [label].
Finder _menuItem(String label) => find.widgetWithText(MenuItemButton, label);

Future<void> _openDownloadMenu(WidgetTester tester) async {
  await tester.tap(_key('library-download'));
  await pumpRounds(tester, 10);
}

/// The lines of the open menu, with what is at their end; those that can't be
/// chosen in brackets.
List<String> _menu(WidgetTester tester) => [
  for (final item in find.byType(MenuItemButton).evaluate())
    switch ([
      for (final text
          in find
              .descendant(
                of: find.byElementPredicate((e) => e == item),
                matching: find.byType(Text),
              )
              .evaluate())
        (text.widget as Text).data!,
    ].join(' ')) {
      final line when (item.widget as MenuItemButton).enabled => line,
      final line => '($line)',
    },
];

/// Clicks a button of the tray, once that has slid open.
Future<void> _tapTray(WidgetTester tester, String key) async {
  await pumpRounds(tester, 5);
  await tester.tap(_key(key));
  await tester.pump();
}

Finder get _tray => find.byType(DesktopSelectionTray);

/// The enlarged photo.
Finder get _viewer => find.byType(DesktopWholePhoto);

/// The number of the shot the viewer shows.
int _viewed(WidgetTester tester) {
  final page = tester.widget(
    find.byWidgetPredicate((w) => w is PhotoPage || w is VideoPage),
  );
  final shot = page is PhotoPage ? page.shot : (page as VideoPage).shot;
  return int.parse(shot.base.substring(1));
}

Future<void> _saved(WidgetTester tester, TestApp app, int count) => pumpUntil(
  tester,
  () =>
      app.media.shots.length == count && app.models.library.engine.jobs.isEmpty,
  reason: '$count shots saved',
);

/// Clicks the filter [name], which the toolbar may have to be scrolled to.
Future<void> _filter(WidgetTester tester, String name) async {
  final chip = find.text(name).first;
  await tester.ensureVisible(chip);
  await tester.pump();
  await tester.tap(chip);
}

/// The label of the button with [key].
String _label(WidgetTester tester, String key) => tester
    .widget<DesktopButton>(
      find.descendant(
        of: _key(key),
        matching: find.byType(DesktopButton),
        matchRoot: true,
      ),
    )
    .label;

void main() {
  testWidgets('a click or an arrow key looks at a shot; Cmd, Shift and S '
      'choose shots, which stay chosen', (tester) async {
    // Four in a line: 12 11 10 9 / 8 7 6 5 / 4 3 2 1.
    final app = await _open(tester, [for (var n = 1; n <= 12; n++) _jpeg(n)]);
    app.models.settings.shotDetailsWidth = 296;
    await pumpRounds(tester, 2);
    expect(_active(tester), isNull);
    expect(_label(tester, 'library-download'), 'Download');
    expect(find.bySemanticsLabel(RegExp('Download 999')), findsNothing);

    await _click(tester, _cell(10));
    expect(_active(tester), 10);
    expect(_chosen(tester), isEmpty);
    expect(_tray, findsNothing);
    await _click(tester, _cell(7), holding: _cmd);
    await _click(tester, _cell(10), holding: _cmd);
    expect(_active(tester), 10);
    expect(_chosen(tester), [10, 7]);
    expect(_label(tester, 'library-download'), 'Download 2');
    expect(find.text('2 selected'), findsWidgets);
    await _click(tester, _cell(5));
    await _press(tester, _right);
    expect(_active(tester), 4);
    await _press(tester, _down);
    expect(_active(tester), 4, reason: 'the last line');
    await _press(tester, _up, times: 2);
    expect(_active(tester), 12);
    expect(_chosen(tester), [10, 7]);

    await _click(tester, _cell(6), holding: _shift);
    expect(_chosen(tester), [12, 11, 10, 9, 8, 7, 6]);
    await _click(tester, _cell(2));
    await _press(tester, _left, holding: _shift);
    expect(_chosen(tester), [12, 11, 10, 9, 8, 7, 6, 3, 2]);
    await _press(tester, _esc);
    expect(_chosen(tester), isEmpty);
    expect(_active(tester), 3);
    await _press(tester, LogicalKeyboardKey.keyS);
    expect(_chosen(tester), [3]);
    await _press(tester, LogicalKeyboardKey.keyS);
    expect(_chosen(tester), isEmpty);

    // Also after another page was shown.
    await tester.tap(_key('sidebar-looks'));
    await pumpRounds(tester, 2);
    await tester.tap(_key('sidebar-library'));
    await pumpRounds(tester, 2);
    await chooseMenuItem(tester, 'Select All');
    expect(_chosen(tester), hasLength(12));
    // Beside the shots.
    await tester.tapAt(const Offset(600, 650));
    await tester.pump();
    expect(_chosen(tester), hasLength(12));
    await _tapTray(tester, 'tray-clear');
    expect(_chosen(tester), isEmpty);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the grid scrolls to the shot the keys choose, and not under '
      'the mouse', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 80; n++) _jpeg(n)]);
    app.models.settings.shotDetailsWidth = 296;
    await pumpRounds(tester, 2);
    final list = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(DesktopShotGrid),
        matching: find.byType(Scrollable),
      ),
    );
    await _press(tester, _down, times: 13);
    expect(_active(tester), 32);
    final view = tester.getRect(find.byType(DesktopShotGrid));
    Rect cell(int n) => tester.getRect(_cell(n));
    expect(cell(32).bottom, lessThanOrEqualTo(view.bottom));
    await _press(tester, _up, times: 8);
    expect(_active(tester), 64);
    // Clear of the day's label, which stays at the top.
    expect(cell(64).top, greaterThan(view.top + 30));
    expect(_cell(64).hitTestable(), findsOneWidget);

    list.position.jumpTo(list.position.pixels + 60);
    await tester.pump();
    final before = list.position.pixels;
    final cut = cell(64);
    expect(cut.top, lessThan(view.top + 43));
    await tester.tapAt(cut.bottomCenter - const Offset(0, 20));
    await pumpRounds(tester, 3);
    expect(list.position.pixels, before);

    // Bigger thumbnails keep the photos there are to see.
    app.models.settings.thumbnailSize = 300;
    await pumpRounds(tester, 3);
    expect(_cell(64), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('from right to left the left arrow goes on to the next shot', (
    tester,
  ) async {
    final app = (await tester.runAsync(
      () => createTestApp(
        config: FakeCameraConfig(
          bonded: true,
          photos: [_jpeg(1), _jpeg(2), _jpeg(3)],
        ),
        saveCamera: true,
      ),
    ))!;
    setWindowSize(tester, const Size(1056, 748));
    await app.pumpWithin(
      tester,
      const Directionality(
        textDirection: TextDirection.rtl,
        child: DesktopLibraryPage(),
      ),
    );
    unawaited(app.models.connection.connectTo('1234567'));
    await pumpUntilFound(tester, _cell(3));
    await _click(tester, _cell(3));
    await _press(tester, _left);
    expect(_active(tester), 2);
    expect(
      tester.getCenter(_cell(2)).dx,
      lessThan(tester.getCenter(_cell(3)).dx),
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets(
    'a shot is enlarged with a double click, Return or Space; the viewer '
    'moves with keys, buttons and the strip, and gives back the shot it '
    'showed',
    (tester) async {
      final app = await _open(tester, [for (var n = 1; n <= 60; n++) _jpeg(n)]);
      await _doubleClick(tester, _cell(59));
      expect(_viewer, findsOneWidget);
      expect(_viewed(tester), 59);
      await _press(tester, _right);
      expect(_viewed(tester), 58);
      await _press(tester, _left, times: 3);
      expect(_viewed(tester), 60, reason: 'stops at the first shot');
      expect(_key('desktop-viewer-previous').hitTestable(), findsNothing);
      await tester.tap(_key('desktop-viewer-next'));
      await tester.pump();
      expect(_viewed(tester), 59);
      await tester.tap(
        find.descendant(
          of: _viewer,
          matching: find.bySemanticsLabel('JPEG ${_name(57)}.JPG'),
        ),
      );
      await tester.pump();
      expect(_viewed(tester), 57);

      await _press(tester, _right, times: 30);
      await _press(tester, _esc);
      await pumpRounds(tester, 15);
      expect(_viewer, findsNothing);
      expect(_active(tester), 27);
      expect(_cell(27).hitTestable(), findsOneWidget);

      for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
        await _press(tester, key);
        await pumpRounds(tester, 15);
        expect(_viewed(tester), 27);
        await _press(tester, key);
        await pumpRounds(tester, 15);
        expect(_viewer, findsNothing);
      }
      await app.dispose();
    },
    variant: onMac,
  );

  testWidgets('a double click in the viewer zooms in where it is, and out '
      'again', (tester) async {
    final app = await _open(tester, [_jpeg(1)]);
    await _doubleClick(tester, _cell(1));
    final photo = find.byType(InteractiveViewer);
    double scale() => tester
        .widget<InteractiveViewer>(photo)
        .transformationController!
        .value
        .getMaxScaleOnAxis();
    expect(scale(), 1);
    await _doubleClick(tester, photo);
    expect(scale(), greaterThan(1));
    await _doubleClick(tester, photo);
    expect(scale(), 1);
    await app.dispose();
  }, variant: onMac);

  testWidgets('Space plays a movie in the viewer instead of closing it', (
    tester,
  ) async {
    final app = await _open(
      tester,
      [_movie(1)],
      // Slow enough to see that it is being copied.
      downloadBytesPerSecond: 100000,
    );
    await _doubleClick(tester, _cell(1));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await _press(tester, LogicalKeyboardKey.space);
    expect(_viewer, findsOneWidget);
    await pumpUntilFound(
      tester,
      find.descendant(of: _viewer, matching: find.text('Cancel')),
    );
    await _press(tester, _esc);
    await pumpRounds(tester, 15);
    expect(_viewer, findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a shot deleted on the camera gives way to the next, until none '
      'is left', (tester) async {
    final app = await _open(tester, [_jpeg(1), _jpeg(2), _jpeg(3)]);
    await _click(tester, _cell(2));
    await _press(tester, LogicalKeyboardKey.enter);
    await pumpRounds(tester, 15);
    void delete(int n) =>
        app.camera.removePhoto(GrPhotoPath('100RICOH', '${_name(n)}.JPG'));
    delete(2);
    await pumpUntil(tester, () => _viewed(tester) == 1, reason: 'the next');
    await _press(tester, _left);
    expect(_viewed(tester), 3);
    delete(3);
    await pumpUntil(tester, () => _viewed(tester) == 1, reason: 'the last');
    delete(1);
    await pumpUntilFound(tester, _key('library-empty'));
    await pumpRounds(tester, 15);
    expect(_viewer, findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('in the viewer a downloaded shot stays although the filter '
      'leaves it out; the grid then has its neighbour', (tester) async {
    final app = await _open(tester, [_jpeg(1), _jpeg(2), _jpeg(3)]);
    await _filter(tester, 'Not downloaded');
    await _doubleClick(tester, _cell(2));
    await tester.tap(_key('library-download'));
    await _saved(tester, app, 1);
    await pumpRounds(tester, 5);
    expect(_viewed(tester), 2);
    await _press(tester, _esc);
    await pumpRounds(tester, 15);
    expect(_cell(2), findsNothing);
    expect(_cell(3), findsOneWidget);
    expect(_active(tester), 1);
    await app.dispose();
  }, variant: onMac);

  testWidgets('filters hide shots chosen, which the tray keeps and shows', (
    tester,
  ) async {
    final app = await _open(tester, [_movie(3), ..._pair(2), _jpeg(1)]);
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    expect(_chosen(tester), [3, 2, 1]);
    await _filter(tester, 'Video');
    await tester.pump();
    expect(_chosen(tester), [3]);
    expect(_cell(1), findsNothing);
    expect(_label(tester, 'library-download'), 'Download 3');
    await pumpRounds(tester, 5);
    await tester.tap(_inTray(1));
    await tester.pump();
    expect(_active(tester), 1);
    expect(_chosen(tester), [3, 2, 1]);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a narrow window has the filters in a menu', (tester) async {
    final app = await _open(tester, [
      _movie(2),
      _jpeg(1),
    ], size: const Size(960, 640));
    expect(find.text('Video'), findsNothing);
    await tester.tap(_key('library-filter'));
    await pumpRounds(tester, 10);
    await tester.tap(find.textContaining('Video'));
    await pumpRounds(tester, 10);
    expect(_cell(1), findsNothing);
    expect(_cell(2), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a pair asks which of its files to download; the shot is then '
      'marked', (tester) async {
    final app = await _open(tester, [..._pair(2), _jpeg(1)]);
    await _click(tester, _cell(2));
    await tester.tap(_key('library-download'));
    await pumpRounds(tester, 10);
    expect(app.media.shots, isEmpty);
    await tester.tap(
      find.descendant(
        of: find.byType(MenuItemButton),
        matching: find.textContaining(RegExp(r'^RAW($| ·)')),
      ),
    );
    await _saved(tester, app, 1);
    expect(app.media.shots.single.names, ['${_name(2)}.DNG']);

    await _click(tester, _cell(1));
    await tester.tap(_key('library-download'));
    await _saved(tester, app, 2);
    await pumpRounds(tester, 2);
    expect(tester.widget<DesktopShotCell>(_cell(1)).mark, CellMark.downloaded);
    expect(_label(tester, 'library-download'), 'Download again');
    await app.dispose();
  }, variant: onMac);

  testWidgets('several shots with files of more than one kind ask which to '
      'download, and say how many of each', (tester) async {
    final app = await _open(tester, [_movie(3), ..._pair(2), _jpeg(1)]);
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    await pumpUntilFound(tester, find.textContaining('4 files · '));
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && w.message == 'Saves to Pictures/GR Photo Dev',
      ),
      findsOneWidget,
    );
    await _openDownloadMenu(tester);
    expect(app.media.shots, isEmpty);
    expect(_menu(tester), [
      startsWith('JPEG 2 files · '),
      startsWith('RAW 1 file · '),
      startsWith('Video 1 file · '),
      startsWith('All 4 files · '),
    ]);
    await tester.tap(_menuItem('RAW'));
    await _saved(tester, app, 1);
    expect(app.media.shots.single.names, ['${_name(2)}.DNG']);
    expect(_chosen(tester), [3, 2, 1]);

    await _press(tester, LogicalKeyboardKey.keyG);
    await _openDownloadMenu(tester);
    await tester.tap(_menuItem('All'));
    await _saved(tester, app, 4);
    expect(
      {for (final s in app.media.shots.skip(1)) ...s.names},
      {
        '${_name(3)}.MOV',
        '${_name(2)}.JPG',
        '${_name(2)}.DNG',
        '${_name(1)}.JPG',
      },
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('what the shots chosen have none of, or is queued, can not be '
      'chosen', (tester) async {
    final app = await _open(tester, [_movie(2), _jpeg(1)]);
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    await pumpUntilFound(tester, find.textContaining('2 files · '));
    final saving = Completer<void>();
    app.media.gate = saving;
    await _openDownloadMenu(tester);
    expect(_menu(tester)[1], '(RAW None selected)');
    await tester.tap(_menuItem('JPEG'));
    await pumpRounds(tester, 10);

    await _openDownloadMenu(tester);
    expect(_menu(tester), [
      '(JPEG Queued)',
      '(RAW None selected)',
      startsWith('Video 1 file · '),
      startsWith('All 1 file · '),
    ]);
    await tester.tap(_menuItem('All'));
    await pumpRounds(tester, 10);
    expect(
      tester
          .widget<DesktopButton>(
            find.descendant(
              of: _key('library-download'),
              matching: find.byType(DesktopButton),
            ),
          )
          .onPressed,
      isNull,
    );
    saving.complete();
    await _saved(tester, app, 2);
    await app.dispose();
  }, variant: onMac);

  testWidgets('Enlarge shows the shot clicked, whichever are chosen', (
    tester,
  ) async {
    final app = await _open(tester, [for (var n = 1; n <= 6; n++) _jpeg(n)]);
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    await tester.tap(_cell(3), buttons: kSecondaryButton);
    await pumpRounds(tester, 10);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Enlarge'));
    await pumpRounds(tester, 15);
    expect(_viewed(tester), 3);
    await _press(tester, _esc);
    await pumpRounds(tester, 15);

    await _click(tester, _cell(4), holding: _cmd);
    expect(_chosen(tester), [6, 5, 3, 2, 1]);
    await tester.tap(_key('panel-enlarge'));
    await pumpRounds(tester, 15);
    expect(_viewed(tester), 4);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the shot the viewer showed is on the screen afterwards, also '
      'when shots arrived or the window got smaller', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 40; n++) _jpeg(n)]);
    // In the last line that is all there.
    await _click(tester, _cell(24));
    await _press(tester, LogicalKeyboardKey.enter);
    await pumpRounds(tester, 15);
    for (var n = 41; n <= 48; n++) {
      app.camera.addPhoto(_jpeg(n));
    }
    await pumpUntil(
      tester,
      () => app.models.library.model.shots!.length == 48,
      reason: 'the new shots',
    );
    await _press(tester, _esc);
    await pumpRounds(tester, 15);
    expect(_active(tester), 24);
    expect(_cell(24).hitTestable(), findsOneWidget);

    await _press(tester, LogicalKeyboardKey.enter);
    await pumpRounds(tester, 15);
    tester.view.physicalSize = const Size(1060, 640);
    await pumpRounds(tester, 2);
    await _press(tester, _esc);
    await pumpRounds(tester, 15);
    expect(_cell(24).hitTestable(), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('shots of a new day push the others down without loading them '
      'again, and nor does a wider window', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 8; n++) _jpeg(n)]);
    State cell(int n) => tester.state(_cell(n));
    final before = [for (var n = 1; n <= 8; n++) cell(n)];
    for (var n = 9; n <= 12; n++) {
      app.camera.addPhoto(
        FakePhoto('100RICOH', '${_name(n)}.JPG', DateTime(2026, 11, 7, 8, n)),
      );
    }
    final model = app.models.library.model;
    await pumpUntil(
      tester,
      () =>
          model.shots!.length == 12 &&
          model.shots!.every((s) => model.info(s.primary) != null),
      reason: 'the new day',
    );
    await pumpRounds(tester, 3);
    expect([for (var n = 1; n <= 8; n++) cell(n)], before);

    Size decoded() => tester.widget<DesktopShotCell>(_cell(12)).decodeSize;
    final size = decoded();
    final width = tester.getSize(_cell(12)).width;
    tester.view.physicalSize = const Size(1300, 800);
    await tester.pump();
    expect(tester.getSize(_cell(12)).width, greaterThan(width));
    expect(decoded(), size);
    expect(size.width, greaterThanOrEqualTo(width));
    await app.dispose();
  }, variant: onMac);

  testWidgets('a right click offers what can be done with the shot under it, '
      'or with all chosen when it is one of them', (tester) async {
    final app = await _open(tester, [_jpeg(3), ..._pair(2), _jpeg(1)]);
    await _click(tester, _cell(1), holding: _cmd);
    await tester.tap(_cell(2), buttons: kSecondaryButton);
    await pumpRounds(tester, 10);
    expect(_active(tester), 2);
    expect(_chosen(tester), [1]);
    expect(find.text('Download JPEG and RAW'), findsOneWidget);
    await tester.tap(find.text('Download JPEG'));
    await _saved(tester, app, 1);
    expect(app.media.shots.single.names, ['${_name(2)}.JPG']);

    await tester.tap(_cell(2), buttons: kSecondaryButton);
    await pumpRounds(tester, 10);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Select'));
    await pumpRounds(tester, 10);
    expect(_chosen(tester), [2, 1]);
    await tester.tap(_cell(1), buttons: kSecondaryButton);
    await pumpRounds(tester, 10);
    await tester.tap(find.text('Download RAW'));
    await _saved(tester, app, 2);
    expect(
      [for (final s in app.media.shots.skip(1)) ...s.names],
      ['${_name(2)}.DNG'],
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('a click elsewhere only closes the menu of a right click, whose '
      'commands stay as they were', (tester) async {
    final app = await _open(tester, [
      for (var n = 1; n <= 40; n++) ..._pair(n),
    ]);
    Future<void> openMenu() async {
      await tester.tap(_cell(38), buttons: kSecondaryButton);
      await pumpRounds(tester, 10);
      expect(find.byType(MenuItemButton), findsNWidgets(5));
    }

    await openMenu();
    await _click(tester, _cell(36));
    await pumpRounds(tester, 10);
    expect(find.byType(MenuItemButton), findsNothing);
    expect(_active(tester), 38);

    // Where a click alone would enlarge the shot.
    await openMenu();
    await tester.tapAt(
      tester.getTopRight(_cell(36)) + const Offset(-16, 16),
      kind: PointerDeviceKind.mouse,
    );
    await pumpRounds(tester, 15);
    expect(find.byType(MenuItemButton), findsNothing);
    expect(_viewer, findsNothing);

    // Beside the shots, which alone would do nothing.
    await openMenu();
    await tester.tapAt(tester.getTopLeft(find.byType(DesktopShotGrid)));
    await pumpRounds(tester, 10);
    expect(find.byType(MenuItemButton), findsNothing);
    expect(_active(tester), 38);

    await _click(tester, _cell(36));
    expect(_active(tester), 36);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the photos do not scroll away from an open menu', (
    tester,
  ) async {
    final app = await _open(tester, [for (var n = 1; n <= 60; n++) _jpeg(n)]);
    Future<double> scrolled() async {
      final before = tester.getTopLeft(_cell(58)).dy;
      final wheel = TestPointer(9, PointerDeviceKind.mouse)
        ..hover(tester.getCenter(_cell(58)));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 40)));
      await pumpRounds(tester, 5);
      return before - tester.getTopLeft(_cell(58)).dy;
    }

    await tester.tap(_cell(59), buttons: kSecondaryButton);
    await pumpRounds(tester, 10);
    expect(await scrolled(), 0);
    expect(find.byType(MenuItemButton), findsWidgets);
    await _press(tester, _esc);
    await pumpRounds(tester, 5);
    expect(find.byType(MenuItemButton), findsNothing);
    expect(await scrolled(), greaterThan(0));
    await app.dispose();
  }, variant: onMac);

  testWidgets('the line beside the panel is dragged between what each side '
      'needs, and is where it was left the next time', (tester) async {
    final app = await _open(tester, [_jpeg(1), _jpeg(2)]);
    await _click(tester, _cell(1));
    final settings = app.models.settings;
    final panel = find.byType(DesktopSidePanel);
    final picture = _key('panel-enlarge');
    double width() => tester.getSize(panel).width;
    expect(width(), closeTo(461, 1));
    final before = width();
    final photo = tester.getTopRight(picture).dy;

    final drag = await tester.startGesture(
      tester.getCenter(_key('desktop-panel-resize')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(-60, 0));
    await tester.pump();
    expect(width(), before + 60);
    expect(tester.getTopRight(picture).dy, photo);
    // Past what the photos need, and back: the line waits for the pointer.
    await drag.moveBy(const Offset(-900, 0));
    await tester.pump();
    final widest = width();
    final photos = tester.getSize(find.byType(DesktopShotGrid)).width;
    expect(photos, 270);
    expect(widest, greaterThan(2 * photos));
    await drag.moveBy(const Offset(900, 0));
    await tester.pump();
    expect(width(), before + 60);
    await drag.up();
    await tester.pump();
    expect(settings.shotDetailsWidth, before + 60);

    await tester.drag(_key('desktop-panel-resize'), const Offset(500, 0));
    await tester.pump();
    expect(width(), 264);

    // A smaller window has less room for a panel left wide.
    settings.shotDetailsWidth = widest;
    tester.view.physicalSize = const Size(960, 640);
    await pumpRounds(tester, 2);
    expect(
      tester.getSize(find.byType(DesktopShotGrid)).width,
      greaterThanOrEqualTo(270),
    );
    expect(tester.takeException(), isNull);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a movie plays in the panel, until the viewer or another page '
      'is opened', (tester) async {
    final app = await _open(
      tester,
      [_movie(2), _jpeg(1)],
      // Slow enough to see that it is being copied.
      downloadBytesPerSecond: 100000,
    );
    app.models.settings.shotDetailsWidth = 264;
    await _click(tester, _cell(2));
    final panel = find.byType(DesktopSidePanel);
    await tapWhenReady(
      tester,
      find.descendant(
        of: panel,
        matching: find.byKey(const ValueKey('viewer-play')),
      ),
    );
    await pumpUntilFound(
      tester,
      find.descendant(
        of: panel,
        matching: find.byKey(const ValueKey('viewer-movie-copy')),
      ),
    );
    expect(tester.takeException(), isNull);
    VideoPage page() => tester.widget(
      find.descendant(of: panel, matching: find.byType(VideoPage)),
    );
    expect(page().active, isTrue);
    app.models.desktopNavigation.show(DesktopPage.settings);
    await pumpRounds(tester, 2);
    expect(
      tester
          .widget<VideoPage>(find.byType(VideoPage, skipOffstage: false))
          .active,
      isFalse,
    );
    app.models.desktopNavigation.show(DesktopPage.library);
    await pumpRounds(tester, 2);
    await tester.tap(_key('panel-enlarge'));
    await pumpRounds(tester, 15);
    expect(_viewed(tester), 2);
    expect(
      tester
          .widget<VideoPage>(find.byType(VideoPage, skipOffstage: false))
          .compact,
      isFalse,
      reason: 'only the large one is left',
    );
    await _press(tester, _esc);
    await pumpRounds(tester, 15);
    expect(page().active, isTrue);

    // The copy stops with the movie's place in the panel.
    await _click(tester, _cell(1));
    await pumpRounds(tester, 5);
    expect(find.byType(VideoPage), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the panel shows where a shot was taken on a map, or tells that '
      'the camera saved no location', (tester) async {
    final app = await _open(tester, [
      FakePhoto(
        '100RICOH',
        '${_name(2)}.JPG',
        _taken(2),
        location: const FakePhotoLocation(38.7075, -9.1364, altitude: 12),
      ),
      _jpeg(1),
    ]);
    await _click(tester, _cell(2));
    await pumpUntilFound(tester, find.text('38.70750, -9.13640'));
    await pumpUntilFound(tester, _key('panel-map'));
    final map = tester.widget<PhotoMap>(
      find.descendant(of: _key('panel-map'), matching: find.byType(PhotoMap)),
    );
    expect(map.place, const GrPhotoLocation(38.7075, -9.1364));
    expect(map.zoom, 14);

    await _click(tester, _cell(1));
    await pumpUntilFound(tester, find.text('None'));
    expect(find.text('38.70750, -9.13640'), findsNothing);
    expect(_key('panel-map'), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a camera that refuses its Wi-Fi says why on a card over the '
      'photos, which stay in place; Try again is seen to try, and the card '
      'can be closed', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 6; n++) _jpeg(n)]);
    final connection = app.models.connection;
    app.camera.refusesWifi = true;
    unawaited(connection.disconnectWifi());
    await pumpUntil(tester, () => !app.camera.wlanOn, reason: 'Wi-Fi off');
    await pumpRounds(tester, 3);
    // The user's own doing: nothing over the photos.
    expect(find.byType(DesktopNotConnected), findsNothing);
    await pumpRounds(tester, 5);
    final before = tester.getRect(_cell(6));

    await tapWhenReady(tester, _key('banner-connect'));
    final refused = _key('connect-failed-wifiRefused');
    await pumpUntilFound(tester, refused);
    expect(find.textContaining('turn the camera off and on'), findsOneWidget);
    expect(tester.getRect(_cell(6)), before);

    app.camera.movieMode = true;
    await tapWhenReady(tester, _key('connect-retry'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(connection.status, ConnectionStatus.connecting);
    expect(_key('library-joining'), findsOneWidget);
    expect(tester.getRect(_cell(6)), before);
    await pumpUntilFound(tester, _key('connect-failed-wifiMovieMode'));

    await tapWhenReady(tester, _key('library-card-close'));
    await pumpRounds(tester, 3);
    expect(find.byType(DesktopNotConnected), findsNothing);
    await _click(tester, _cell(5));
    expect(_active(tester), 5);

    app.camera
      ..movieMode = false
      ..refusesWifi = false;
    await tapWhenReady(tester, _key('banner-connect'));
    await pumpUntil(
      tester,
      () => connection.status == ConnectionStatus.connected,
      reason: 'joined',
    );
    await pumpRounds(tester, 2);
    expect(_key('banner-connect'), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the panel tells a shot’s facts and saves its look', (
    tester,
  ) async {
    final app = await _open(tester, [
      for (final p in _pair(1))
        FakePhoto(
          p.dir,
          p.file,
          p.dateTime,
          imageControl: FakeLook.presets.first.data,
        ),
    ]);
    expect(
      find.text('Click a photo or video to see its details.'),
      findsOneWidget,
    );
    await _click(tester, _cell(1));
    expect(find.text(_name(1)), findsOneWidget);
    expect(find.text('RAW+JPEG'), findsNWidgets(2));
    // Both files' together, though the grid needs only the JPEG's.
    await pumpUntil(
      tester,
      () => find.text('…').evaluate().isEmpty,
      reason: 'the size',
    );
    await tapWhenReady(tester, _key('desktop-save-look'));
    await pumpUntilFound(tester, find.byType(TextField));
    await tester.tap(find.text('Save').last);
    await pumpUntil(
      tester,
      () => app.models.looks.looks.isNotEmpty,
      reason: 'the look saved',
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('the photos stay where they are scrolled to when the panel is '
      'hidden and shown', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 90; n++) _jpeg(n)]);
    final grid = find
        .descendant(
          of: find.byType(DesktopShotGrid),
          matching: find.byType(Scrollable),
        )
        .first;
    ScrollPosition position() => tester.state<ScrollableState>(grid).position;
    position().jumpTo(300);
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      await _press(tester, LogicalKeyboardKey.keyI, holding: _cmd);
      await tester.pump();
      expect(position().pixels, greaterThan(0));
    }
    await app.dispose();
  }, variant: onMac);

  testWidgets('the thumbnail size and the details are remembered', (
    tester,
  ) async {
    final app = await _open(tester, [_jpeg(1), _jpeg(2)]);
    final settings = app.models.settings;
    await _click(tester, _cell(1));
    final small = tester.getSize(_cell(1)).width;
    await tester.drag(_key('library-thumbnail-size'), const Offset(60, 0));
    await tester.pump();
    expect(tester.getSize(_cell(1)).width, greaterThan(small));
    expect(settings.thumbnailSize, greaterThan(164));

    expect(find.byType(DesktopShotDetails), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.keyI, holding: _cmd);
    expect(settings.shotDetailsShown, isFalse);
    expect(find.byType(DesktopShotDetails), findsNothing);
    expect(_key('panel-enlarge'), findsOneWidget, reason: 'the photo stays');
    await app.dispose();
  }, variant: onMac);

  testWidgets('Refresh in the menu bar reads the listing again, and connects '
      'when there is no camera', (tester) async {
    final app = await _open(tester, [_jpeg(1)]);
    final model = app.models.library.model;
    VoidCallback? refresh() => menuItem(tester, 'Refresh').onSelected;

    refresh()!();
    expect(model.refreshing, isTrue);
    await pumpUntil(tester, () => !model.refreshing, reason: 'the listing');

    unawaited(app.models.connection.disconnect());
    await pumpUntilFound(tester, _key('banner-connect'));
    // The photos read before stay.
    expect(_cell(1), findsOneWidget);
    refresh()!();
    await pumpUntil(tester, () => model.connected, reason: 'connected');
    expect(_key('banner-connect'), findsNothing);

    await tester.tap(_key('sidebar-looks'));
    await pumpRounds(tester, 2);
    expect(refresh(), isNull);
    await app.dispose();
  }, variant: onMac);

  testWidgets('without photos yet, joining shows its steps and can be '
      'cancelled', (tester) async {
    final app = (await tester.runAsync(
      () => createTestApp(
        config: const FakeCameraConfig(
          bonded: true,
          joinDelay: Duration(seconds: 20),
        ),
        saveCamera: true,
      ),
    ))!;
    await app.pumpDesktop(tester);
    await pumpUntilFound(tester, _key('library-joining'));
    await pumpUntilFound(tester, find.text('Connected via Bluetooth'));
    await tester.tap(_key('library-joining-cancel'));
    await pumpUntilFound(tester, find.byType(DesktopNotConnected));
    expect(_key('library-joining'), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a listing that fails can be tried again, and one that fails '
      'later leaves the photos shown', (tester) async {
    final app = (await tester.runAsync(
      () => createTestApp(
        config: FakeCameraConfig(bonded: true, photos: [_jpeg(1)]),
        saveCamera: true,
      ),
    ))!;
    app.camera.listingFails = true;
    await app.pumpDesktop(tester);
    await pumpUntilFound(tester, _key('library-failed'));
    await tester.tap(find.text('Try again'));
    await pumpUntilFound(tester, _key('library-failed'));

    app.camera.listingFails = false;
    await tester.tap(find.text('Try again'));
    await pumpUntilFound(tester, find.byType(DesktopShotCell));
    expect(_key('library-failed'), findsNothing);

    app.camera.listingFails = true;
    menuItem(tester, 'Refresh').onSelected!();
    await pumpUntilFound(tester, find.text("Couldn't update the list"));
    expect(find.byType(DesktopShotCell), findsOneWidget);

    app.camera.listingFails = false;
    await tester.tap(find.text('Retry'));
    await pumpUntil(
      tester,
      () => find.text("Couldn't update the list").evaluate().isEmpty,
      reason: 'the list updated',
    );
    await app.dispose();
  }, variant: onMac);

  testWidgets('an empty card and an empty filter say so', (tester) async {
    final app = await _open(tester, [_jpeg(1)]);
    await tester.tap(find.text('RAW'));
    await tester.pump();
    expect(_key('library-empty'), findsOneWidget);
    await _filter(tester, 'Not downloaded');
    await tester.pump();
    await _click(tester, _cell(1));
    await tester.tap(_key('library-download'));
    await _saved(tester, app, 1);
    await pumpUntilFound(tester, find.text('Every photo is on your Mac.'));
    await app.dispose();
  }, variant: onMac);

  testWidgets('the sidebar’s download box opens the queue, to pause, go on '
      'and cancel', (tester) async {
    final app = await _open(tester, [
      for (var n = 1; n <= 4; n++) _jpeg(n),
    ], downloadBytesPerSecond: 40000);
    final engine = app.models.library.engine;
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    await tester.tap(_key('library-download'));
    await tapWhenReady(tester, _key('sidebar-downloads'));
    final sheet = find.byType(DesktopSheet);
    Finder inSheet(Finder f) => find.descendant(of: sheet, matching: f);
    await pumpUntilFound(tester, inSheet(find.text('${_name(4)}.JPG')));

    await tester.tap(inSheet(find.text('Pause')));
    await tester.pump();
    expect(engine.paused, isTrue);
    await tester.tap(inSheet(find.text('Resume')));
    await tester.pump();
    expect(engine.paused, isFalse);

    final row = inSheet(find.text('${_name(1)}.JPG'));
    await tester.tap(inSheet(find.byIcon(Icons.close_rounded)).last);
    await pumpUntil(tester, () => row.evaluate().isEmpty, reason: 'cancelled');
    expect(engine.jobs, hasLength(3));
    await tester.tap(inSheet(find.text('Cancel all')));
    await pumpUntil(tester, () => engine.jobs.isEmpty, reason: 'none left');
    expect(inSheet(find.text('Pause')), findsNothing);
    await tester.tap(inSheet(find.text('Close')));
    await pumpRounds(tester, 15);
    expect(sheet, findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a folder downloads can no longer be saved to is told of on '
      'any page', (tester) async {
    final app = await _open(tester, [_jpeg(1)]);
    app.media.failWith = const MediaSaveException(
      MediaSaveFailure.folderUnavailable,
    );
    await _click(tester, _cell(1));
    await tester.tap(_key('library-download'));
    await tester.tap(_key('sidebar-looks'));
    await pumpUntil(
      tester,
      () => find.byType(Dialog).evaluate().isNotEmpty,
      reason: 'the dialog',
    );
    expect(find.text("Can't save to the folder"), findsOneWidget);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the viewer keeps clear of the window’s buttons, which a full '
      'screen does not have', (tester) async {
    final app = await _open(tester, [_jpeg(1)]);
    final selection = ShotSelection()
      ..follow(app.models.library.model.shots!)
      ..moveBy(0);
    addTearDown(selection.dispose);
    unawaited(
      DesktopShotViewer.open(
        tester.element(find.byType(DesktopLibraryPage)),
        selection,
      ),
    );
    await pumpRounds(tester, 15);
    double left() => tester.getRect(_key('desktop-viewer-back')).left;
    expect(left(), greaterThanOrEqualTo(84));
    app.desktopWindow!.fullScreen.value = true;
    await tester.pump();
    expect(left(), lessThan(84));
    await app.dispose();
  }, variant: onMac);

  testWidgets('the filters and the buttons stay where they are from view to '
      'view, and the view is remembered', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 9; n++) _jpeg(n)]);
    await _click(tester, _cell(5));
    List<Rect> places() => [
      for (final text in ['All', 'JPEG', 'RAW', 'Video', 'Not downloaded'])
        tester.getRect(find.text(text).first),
      for (final key in ['library-view', 'library-info', 'library-download'])
        tester.getRect(_key(key)),
    ];
    final before = places();
    for (final (key, view) in [
      (LogicalKeyboardKey.keyA, LibraryView.gallery),
      (LogicalKeyboardKey.keyG, LibraryView.grid),
      (LogicalKeyboardKey.keyL, LibraryView.split),
    ]) {
      await _press(tester, key);
      await pumpRounds(tester, 3);
      expect(places(), before);
      expect(
        _key('panel-enlarge'),
        view == LibraryView.split ? findsOneWidget : findsNothing,
      );
      expect(app.models.settings.libraryView, view);
    }
    await app.dispose();
  }, variant: onMac);

  testWidgets('the enlarged photo goes through what the filter shows, and '
      'gives way to the grid once that is gone', (tester) async {
    final app = await _open(tester, [
      _movie(5),
      _jpeg(4),
      ..._pair(3),
      _jpeg(2),
      _movie(1),
    ]);
    await _filter(tester, 'JPEG');
    await _doubleClick(tester, _cell(4));
    await _press(tester, _right, times: 9);
    expect(_viewed(tester), 2);

    // A new photo joins those shown.
    app.camera.addPhoto(_jpeg(6));
    await pumpUntil(
      tester,
      () => app.models.library.model.shots!.length == 6,
      reason: 'the new photo',
    );
    await _press(tester, _left, times: 9);
    expect(_viewed(tester), 6);

    for (final n in [2, 3, 4, 6]) {
      app.camera.removePhoto(GrPhotoPath('100RICOH', '${_name(n)}.JPG'));
    }
    app.camera.removePhoto(GrPhotoPath('100RICOH', '${_name(3)}.DNG'));
    await pumpUntilFound(tester, _key('library-empty'));
    await pumpRounds(tester, 15);
    expect(_viewer, findsNothing);
    await _filter(tester, 'All');
    await tester.pump();
    expect(find.byType(DesktopShotCell), findsNWidgets(2));
    await app.dispose();
  }, variant: onMac);

  testWidgets('shots chosen in the grid stay chosen while others are looked '
      'at, where more are chosen or left out', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 9; n++) _jpeg(n)]);
    Future<void> enlargeOrBack(LogicalKeyboardKey key) async {
      await _press(tester, key);
      await pumpRounds(tester, 15);
    }

    await _click(tester, _cell(9), holding: _cmd);
    await _click(tester, _cell(7), holding: _cmd);
    await enlargeOrBack(LogicalKeyboardKey.space);
    expect(_viewed(tester), 7);
    await _press(tester, _right);
    expect(_viewed(tester), 6);
    expect(_label(tester, 'library-download'), 'Download 2');
    await _press(tester, LogicalKeyboardKey.keyS);
    expect(_label(tester, 'library-download'), 'Download 3');
    await enlargeOrBack(_esc);
    expect(_chosen(tester), [9, 7, 6]);
    expect(_active(tester), 6);

    // Without any the shot looked at is the one to download.
    await _tapTray(tester, 'tray-clear');
    await enlargeOrBack(LogicalKeyboardKey.space);
    expect(_label(tester, 'library-download'), 'Download');
    // One chosen is not taken for the one shown.
    await tester.tap(_key('photo-pick'));
    await _press(tester, _right);
    expect(_viewed(tester), 5);
    expect(_label(tester, 'library-download'), 'Download 1');
    await tester.tap(_key('library-download'));
    await _saved(tester, app, 1);
    expect(app.media.shots.single.names, ['${_name(6)}.JPG']);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the circle in a corner of a shot adds it or leaves it out', (
    tester,
  ) async {
    final app = await _open(tester, [for (var n = 1; n <= 6; n++) _jpeg(n)]);
    Future<void> circle(int n) async {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tapAt(
        tester.getTopLeft(_cell(n)) + const Offset(16, 16),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
    }

    await circle(5);
    await circle(3);
    expect(_chosen(tester), [5, 3]);
    await circle(5);
    expect(_chosen(tester), [3]);
    await _press(tester, LogicalKeyboardKey.keyA);
    await circle(6);
    expect(_chosen(tester), [6, 3]);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the gallery shows whole photos in full lines, upright ones '
      'narrower, and moves with the arrow keys', (tester) async {
    final app = await _open(tester, [
      for (var n = 1; n <= 20; n++)
        FakePhoto(
          '100RICOH',
          '${_name(n)}.JPG',
          _taken(n),
          orientation: n.isEven ? 6 : 1,
        ),
    ]);
    await _press(tester, LogicalKeyboardKey.keyA);
    await pumpRounds(tester, 3);
    Rect cell(int n) => tester.getRect(_cell(n));
    expect(cell(20).size.aspectRatio, closeTo(2 / 3, .01));
    expect(cell(19).size.aspectRatio, closeTo(3 / 2, .01));
    expect(cell(20).height, cell(19).height);
    final grid = tester.getRect(find.byType(DesktopShotGrid));
    final line = [
      for (var n = 20; n > 0; n--)
        if (_cell(n).evaluate().isNotEmpty && cell(n).top == cell(20).top) n,
    ];
    expect(cell(20).left, grid.left + 18);
    expect(cell(line.last).right, closeTo(grid.right - 18, .1));

    await _click(tester, _cell(20));
    await _press(tester, _down);
    expect(_active(tester), line.last - 1);
    await app.dispose();
  }, variant: onMac);

  testWidgets('every view enlarges a photo to the whole window, whichever way '
      'it is asked, and is back afterwards', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 9; n++) _jpeg(n)]);
    Future<void> corner() async {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tapAt(
        tester.getTopRight(_cell(4)) + const Offset(-16, 16),
        kind: PointerDeviceKind.mouse,
      );
    }

    for (final (view, key) in [
      (LibraryView.split, LogicalKeyboardKey.keyL),
      (LibraryView.grid, LogicalKeyboardKey.keyG),
      (LibraryView.gallery, LogicalKeyboardKey.keyA),
    ]) {
      await _press(tester, key);
      await pumpRounds(tester, 3);
      await _click(tester, _cell(4));
      for (final (way, enlarge) in [
        ('corner', corner),
        ('double click', () => _doubleClick(tester, _cell(4))),
        ('Space', () => _press(tester, LogicalKeyboardKey.space)),
        ('Return', () => _press(tester, LogicalKeyboardKey.enter)),
        ('F', () => _press(tester, LogicalKeyboardKey.keyF)),
        if (view == LibraryView.split)
          ('panel', () => tester.tap(_key('panel-enlarge'))),
      ]) {
        final reason = '$way in $view';
        await enlarge();
        await pumpRounds(tester, 15);
        expect(tester.getSize(_viewer), const Size(1280, 800), reason: reason);
        expect(_viewed(tester), 4, reason: reason);
        await tester.tap(
          _key('whole-photo-close'),
          kind: PointerDeviceKind.mouse,
        );
        await pumpRounds(tester, 15);
        expect(_viewer, findsNothing, reason: reason);
        expect(app.models.settings.libraryView, view, reason: reason);
        expect(_active(tester), 4, reason: reason);
      }
    }
    expect(_chosen(tester), isEmpty);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the mouse over a shot shows where a click enlarges it', (
    tester,
  ) async {
    final app = await _open(tester, [_jpeg(2), _jpeg(1)]);
    final mark = find.descendant(
      of: _cell(1),
      matching: find.byType(EnlargeMark),
    );
    expect(mark, findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(_cell(1)));
    await tester.pump();
    expect(mark, findsOneWidget);
    await mouse.down(tester.getCenter(mark));
    await mouse.up();
    await pumpRounds(tester, 15);
    expect(_viewed(tester), 1);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the button back does not hide that a photo is being loaded', (
    tester,
  ) async {
    final app = await _open(
      tester,
      [_jpeg(1)],
      // About the shape of the photo with the bar below it.
      size: const Size(1100, 800),
      downloadBytesPerSecond: 1000,
    );
    await _press(tester, LogicalKeyboardKey.keyG);
    await _doubleClick(tester, _cell(1));
    await pumpUntilFound(tester, _key('viewer-sharpening'));
    final back = tester.getRect(_key('whole-photo-close'));
    expect(tester.getRect(_key('viewer-sharpening')).overlaps(back), isFalse);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the enlarged photo has its details beside it when asked', (
    tester,
  ) async {
    final app = await _open(tester, [_jpeg(2), _jpeg(1)]);
    await _doubleClick(tester, _cell(2));
    final details = find.descendant(
      of: _viewer,
      matching: find.byType(DesktopShotDetails),
    );
    expect(details, findsNothing);
    final back = tester.getRect(_key('whole-photo-close'));
    expect(back.right, closeTo(1280 - 15, 1));
    expect(back.top, closeTo(11, 1));
    await tester.tap(_key('whole-photo-info'));
    await _press(tester, _right);
    expect(tester.widget<DesktopShotDetails>(details).shot.base, _name(1));
    expect(
      tester.getRect(_key('whole-photo-close')),
      back,
      reason: 'it stays in its place beside the details',
    );
    expect(tester.getRect(details).top, greaterThan(back.bottom));
    for (final x in [700.0, 1200.0]) {
      final top = tester.hitTestOnBinding(Offset(x, 10)).path;
      expect(
        find
            .byType(WindowDragArea)
            .evaluate()
            .any((e) => top.any((t) => t.target == e.renderObject)),
        isTrue,
        reason: 'the window is dragged at $x',
      );
    }
    await _press(tester, LogicalKeyboardKey.keyI, holding: _cmd);
    expect(details, findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('photos are compared at the same zoom, until fewer than two '
      'are left', (tester) async {
    final app = await _open(tester, [_movie(4), _jpeg(3), _jpeg(2), _jpeg(1)]);
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    await pumpRounds(tester, 2);
    expect(_key('tray-compare'), findsNothing, reason: 'one is a movie');
    await _click(tester, _cell(4), holding: _cmd);
    await tapWhenReady(tester, _key('tray-compare'));
    await pumpRounds(tester, 15);
    final compare = find.byType(DesktopShotCompare);
    expect(find.text('Not downloaded'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.keyL);
    expect(compare, findsNothing);
    await _press(tester, LogicalKeyboardKey.keyC);
    final photos = find.descendant(
      of: compare,
      matching: find.byType(InteractiveViewer),
    );
    expect(photos, findsNWidgets(3));
    await _doubleClick(tester, photos.first);
    for (final photo in tester.widgetList<InteractiveViewer>(photos)) {
      expect(
        photo.transformationController!.value.getMaxScaleOnAxis(),
        greaterThan(1),
      );
    }

    await tester.tap(find.text('Remove from selection').first);
    await pumpRounds(tester, 2);
    expect(photos, findsNWidgets(2));
    await tester.tap(find.text('Remove from selection').last);
    await pumpRounds(tester, 15);
    expect(compare, findsNothing);
    expect(_chosen(tester), [2]);
    expect(tester.takeException(), isNull);
    await app.dispose();
  }, variant: onMac);

  testWidgets('a banner tells in every view that the photos are saved ones, '
      'and connecting from it can be cancelled', (tester) async {
    final app = await _open(tester, [_jpeg(1), _jpeg(2)]);
    final connection = app.models.connection;
    final banner = find.textContaining('Showing saved previews');
    expect(banner, findsNothing);
    unawaited(connection.disconnect());
    await pumpUntilFound(tester, _key('banner-connect'));
    for (final key in [LogicalKeyboardKey.keyG, LogicalKeyboardKey.keyA]) {
      await _press(tester, key);
      expect(
        find.textContaining("Not connected to the camera's Wi-Fi"),
        findsOneWidget,
      );
      expect(banner, findsOneWidget);
    }

    await tapWhenReady(tester, _key('banner-connect'));
    await pumpUntilFound(tester, _key('banner-cancel'));
    expect(find.textContaining('Connecting'), findsWidgets);
    expect(banner, findsOneWidget);
    await tapWhenReady(tester, _key('banner-cancel'));
    await tapWhenReady(tester, _key('banner-connect'));
    await pumpUntil(
      tester,
      () => connection.status == ConnectionStatus.connected,
      reason: 'connected',
    );
    await pumpRounds(tester, 5);
    expect(banner, findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('chosen photos are compared also when the filter has none, and '
      'a filter ends comparing', (tester) async {
    final app = await _open(tester, [_jpeg(2), _jpeg(1)]);
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    await _filter(tester, 'Video');
    await tester.pump();
    expect(_key('library-empty'), findsOneWidget);
    await _tapTray(tester, 'tray-compare');
    expect(find.byType(DesktopShotCompare), findsOneWidget);
    expect(_key('library-empty'), findsNothing);
    await _filter(tester, 'JPEG');
    await tester.pump();
    expect(find.byType(DesktopShotCompare), findsNothing);
    expect(_chosen(tester), [2, 1]);
    await app.dispose();
  }, variant: onMac);

  testWidgets('with only the chosen photos shown, others follow when those '
      'leave the camera', (tester) async {
    final app = await _open(tester, [_jpeg(3), _jpeg(2), _jpeg(1)]);
    await _click(tester, _cell(2), holding: _cmd);
    await _tapTray(tester, 'tray-only');
    await _press(tester, LogicalKeyboardKey.space);
    expect(_viewed(tester), 2);
    app.camera.removePhoto(_jpeg(2).path);
    await pumpUntil(
      tester,
      () => app.models.library.model.shots?.length == 2,
      reason: 'the deleted shot gone',
    );
    await pumpRounds(tester, 3);
    expect(_tray.hitTestable(), findsNothing);
    expect(_key('library-empty'), findsNothing);
    await _press(tester, _esc);
    await pumpRounds(tester, 3);
    expect(find.byType(DesktopShotCell), findsNWidgets(2));
    await app.dispose();
  }, variant: onMac);

  testWidgets('the circle beside a day chooses all of it, or leaves it out, '
      'also from the label that stays at the top', (tester) async {
    final app = await _open(tester, [
      for (var n = 1; n <= 40; n++) _jpeg(n),
      for (var n = 41; n <= 43; n++)
        FakePhoto('100RICOH', '${_name(n)}.JPG', DateTime(2026, 11, 7, 8, n)),
    ]);
    final circle = _key('day-pick').hitTestable();
    await _click(tester, _cell(42), holding: _cmd);
    await tester.tap(circle.first);
    await tester.pump();
    expect(_chosen(tester), [43, 42, 41]);
    await tester.tap(circle.first);
    await tester.pump();
    expect(_chosen(tester), isEmpty);

    tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(DesktopShotGrid),
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .jumpTo(500);
    await pumpRounds(tester, 2);
    await tester.tap(circle.first);
    await tester.pump();
    expect(_label(tester, 'library-download'), 'Download 40');
    await app.dispose();
  }, variant: onMac);

  testWidgets('the tray keeps its buttons in view with many shots, and '
      'scrolls with arrows and the wheel', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 60; n++) _jpeg(n)]);
    await _click(tester, _cell(60), holding: _cmd);
    await pumpRounds(tester, 5);
    expect(_key('tray-on'), findsNothing, reason: 'nothing more');
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    await pumpRounds(tester, 5);
    final window = tester.getRect(find.byType(DesktopLibraryPage));
    for (final key in ['tray-clear', 'tray-only', 'library-download']) {
      expect(_key(key).hitTestable(), findsOneWidget);
      expect(tester.getRect(_key(key)).right, lessThan(window.right));
    }
    expect(_key('tray-back'), findsNothing);
    expect(_inTray(60), findsOneWidget);

    await tester.tap(_key('tray-on'));
    await pumpRounds(tester, 15);
    expect(_inTray(60).hitTestable(), findsNothing);
    expect(_key('tray-back'), findsOneWidget);
    await tester.tap(_key('tray-back'));
    await pumpRounds(tester, 15);
    expect(_inTray(60).hitTestable(), findsOneWidget);

    final wheel = TestPointer(9, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(_inTray(57)));
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, 9999)));
    await pumpRounds(tester, 5);
    expect(_inTray(1).hitTestable(), findsOneWidget);
    expect(_key('tray-on'), findsNothing);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the tray shows a shot just chosen, and leaves one out', (
    tester,
  ) async {
    final app = await _open(tester, [for (var n = 1; n <= 60; n++) _jpeg(n)]);
    await _press(tester, LogicalKeyboardKey.keyA, holding: _cmd);
    await _click(tester, _cell(52));
    expect(_active(tester), 52);
    await _press(tester, LogicalKeyboardKey.keyS);
    await tester.tap(_key('tray-on'));
    await pumpRounds(tester, 15);
    await tester.tap(_key('tray-on'));
    await pumpRounds(tester, 15);
    expect(_inTray(60).hitTestable(), findsNothing);
    await _press(tester, LogicalKeyboardKey.keyS);
    await pumpRounds(tester, 15);
    expect(_inTray(52).hitTestable(), findsOneWidget);
    expect(find.text('60 selected'), findsWidgets);

    final mouse = TestPointer(9, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(tester.getCenter(_inTray(52))));
    await tester.pump();
    await tester.tap(_key('tray-remove'));
    await pumpRounds(tester, 2);
    expect(_inTray(52), findsNothing);
    expect(find.text('59 selected'), findsWidgets);
    expect(_active(tester), 52);
    await app.dispose();
  }, variant: onMac);

  testWidgets('the count shows only the shots chosen, where they can be left '
      'out, and then all again', (tester) async {
    final app = await _open(tester, [for (var n = 1; n <= 60; n++) _jpeg(n)]);
    await _click(tester, _cell(58), holding: _cmd);
    await _click(tester, _cell(55), holding: _cmd);
    await _click(tester, _cell(50), holding: _cmd);
    await _tapTray(tester, 'tray-only');
    await pumpRounds(tester, 3);
    expect(find.byType(DesktopShotCell), findsNWidgets(3));
    await _click(tester, _cell(55), holding: _cmd);
    await pumpRounds(tester, 3);
    expect(_chosen(tester), [58, 50]);
    expect(_cell(55), findsNothing);
    expect(_active(tester), 50);

    // Shown large, one left out stays until the grid is back.
    await _press(tester, LogicalKeyboardKey.space);
    expect(_viewed(tester), 50);
    await _press(tester, LogicalKeyboardKey.keyS);
    expect(_viewed(tester), 50);
    await _press(tester, _esc);
    await pumpRounds(tester, 3);
    expect(_chosen(tester), [58]);
    expect(find.byType(DesktopShotCell), findsOneWidget);

    await _press(tester, _esc);
    await pumpRounds(tester, 3);
    expect(_cell(50), findsOneWidget);
    expect(_chosen(tester), [58]);
    await _tapTray(tester, 'tray-only');
    await pumpRounds(tester, 3);
    await _tapTray(tester, 'tray-clear');
    await pumpRounds(tester, 3);
    expect(_cell(50), findsOneWidget, reason: 'all when none is chosen');
    await app.dispose();
  }, variant: onMac);

  for (final language in ['de', 'el', 'ru']) {
    testWidgets('every view fits the smallest window in $language', (
      tester,
    ) async {
      final app = await _open(tester, [
        for (var n = 1; n <= 8; n++) _jpeg(n),
      ], size: const Size(960, 640));
      app.models.settings.languageTag = language;
      await pumpRounds(tester, 3);
      unawaited(app.models.connection.disconnect());
      await pumpUntilFound(tester, _key('banner-connect'));
      await _click(tester, _cell(8));
      await _click(tester, _cell(6), holding: _shift);
      await _press(tester, LogicalKeyboardKey.keyA);
      await pumpRounds(tester, 5);
      expect(_key('tray-compare').hitTestable(), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.keyI, holding: _cmd);
      await _press(tester, LogicalKeyboardKey.keyC);
      await pumpRounds(tester, 15);
      await _press(tester, _esc);
      await _press(tester, LogicalKeyboardKey.keyF);
      await pumpRounds(tester, 15);
      expect(_viewer, findsOneWidget);
      await _press(tester, LogicalKeyboardKey.keyI, holding: _cmd);
      expect(tester.takeException(), isNull);
      await app.dispose();
    }, variant: onMac);
  }
}
