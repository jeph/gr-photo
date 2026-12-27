import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/domain/shot_selection.dart';

Shot _shot(int number) => Shot(
  jpeg: CameraFile('sd1', GrPhotoPath.parse('100RICOH/R000000$number.JPG')),
);

String _key(int number) => _shot(number).key;

List<Shot> _shots(List<int> numbers) => [for (final n in numbers) _shot(n)];

/// Newest first, as the grid has them.
final List<Shot> _nine = _shots([9, 8, 7, 6, 5, 4, 3, 2, 1]);

/// The numbers of the shots chosen among all nine, newest first.
List<int> _chosen(ShotSelection selection) => [
  for (final s in selection.chosenOf(_nine)) _number(s),
];

int _number(Shot shot) => int.parse(shot.base.substring(1));

int? _current(ShotSelection selection) => switch (selection.current) {
  final shot? => _number(shot),
  null => null,
};

void main() {
  late ShotSelection selection;
  setUp(() => selection = ShotSelection());
  tearDown(() => selection.dispose());

  group('on a phone', () {
    test('leaving out the last chosen shot stops choosing', () {
      selection
        ..start(_key(5))
        ..toggle(_key(3));
      expect(_chosen(selection), [5, 3]);

      selection.toggle(_key(5));
      expect(selection.selecting, isTrue);
      expect(_chosen(selection), [3]);

      selection.toggle(_key(3));
      expect(selection.selecting, isFalse);
      expect(_chosen(selection), isEmpty);
    });

    test('a drag chooses the shots up to the finger and gives back those it '
        'withdraws from', () {
      selection
        ..start(_key(3))
        ..startDrag(_nine, _key(7))
        ..updateDrag(_key(2));
      expect(_chosen(selection), [7, 6, 5, 4, 3, 2]);

      selection.updateDrag(_key(6));
      expect(_chosen(selection), [7, 6, 3]);

      selection.updateDrag(_key(9));
      expect(_chosen(selection), [9, 8, 7, 3]);
    });

    test('a drag from a chosen shot leaves shots out, and choosing ends with '
        'the drag once none is left', () {
      selection
        ..start(_key(7))
        ..toggle(_key(6))
        ..startDrag(_nine, _key(7))
        ..updateDrag(_key(6));
      expect(selection.selecting, isTrue);
      expect(_chosen(selection), isEmpty);

      selection.endDrag();
      expect(selection.selecting, isFalse);
    });

    test('a finger still down after choosing was closed chooses nothing', () {
      selection
        ..startDrag(_nine, _key(7))
        ..clear()
        ..updateDrag(_key(5))
        ..endDrag();
      expect(selection.selecting, isFalse);
      expect(_chosen(selection), isEmpty);
    });

    test('the bulk button goes from not downloaded to all to none, and none '
        'keeps choosing', () {
      final shown = _shots([9, 8, 7]);
      bool isDownloaded(Shot s) => _number(s) == 8;
      BulkSelect press() {
        final step = selection.nextBulkSelect(
          shown,
          isDownloaded: isDownloaded,
        );
        selection.bulkSelect(step, shown, isDownloaded: isDownloaded);
        return step;
      }

      // Chosen under another filter: it stays chosen while hidden.
      selection.start(_key(1));
      expect(press(), BulkSelect.notDownloaded);
      expect(_chosen(selection), [9, 7, 1]);
      expect(press(), BulkSelect.all);
      expect(_chosen(selection), [9, 8, 7, 1]);
      expect(press(), BulkSelect.none);
      expect(_chosen(selection), isEmpty);
      expect(selection.selecting, isTrue);
    });

    test('the bulk button skips not downloaded when that is every shot', () {
      expect(
        selection.nextBulkSelect(_nine, isDownloaded: (_) => false),
        BulkSelect.all,
      );
      expect(
        selection.nextBulkSelect(_nine, isDownloaded: (_) => true),
        BulkSelect.all,
      );
    });
  });

  group('with a mouse', () {
    setUp(() => selection.follow(_nine));

    test('a click chooses one shot and Cmd-click adds or leaves out', () {
      selection
        ..select(_key(9))
        ..select(_key(7));
      expect(_chosen(selection), [7]);

      selection
        ..toggle(_key(4))
        ..toggle(_key(2))
        ..toggle(_key(7));
      expect(_chosen(selection), [4, 2]);
      expect(_current(selection), 7);
    });

    test('Shift-click replaces the last range from the shot last clicked, in '
        'either direction', () {
      selection
        ..select(_key(5))
        ..extendTo(_key(2));
      expect(_chosen(selection), [5, 4, 3, 2]);

      selection.extendTo(_key(4));
      expect(_chosen(selection), [5, 4]);

      selection.extendTo(_key(7));
      expect(_chosen(selection), [7, 6, 5]);
      expect(_current(selection), 7);
    });

    test('Shift-click keeps the shots added with Cmd-click', () {
      selection
        ..select(_key(9))
        ..toggle(_key(5))
        ..extendTo(_key(3));
      expect(_chosen(selection), [9, 5, 4, 3]);
    });

    test('Shift-click with nothing chosen chooses that shot only', () {
      selection.extendTo(_key(6));
      expect(_chosen(selection), [6]);

      selection
        ..clear()
        ..extendTo(_key(3));
      expect(_chosen(selection), [3]);
    });

    test('select all takes every shot shown, and a click ends it', () {
      selection
        ..follow(_shots([8, 6, 4]))
        ..selectAll();
      expect(_chosen(selection), [8, 6, 4]);

      selection.select(_key(6));
      expect(_chosen(selection), [6]);
    });

    test('a shot the grid no longer shows cannot be clicked', () {
      selection
        ..select(_key(8))
        ..follow(_shots([8, 6, 4]))
        ..select(_key(7))
        ..extendTo(_key(1));
      expect(_chosen(selection), [8]);
    });
  });

  group('with the arrow keys', () {
    setUp(() => selection.follow(_nine));

    test('moves a shot at a time and stops at both ends', () {
      selection
        ..select(_key(8))
        ..moveBy(-1);
      expect(_chosen(selection), [9]);
      selection.moveBy(-1);
      expect(_chosen(selection), [9]);

      selection
        ..select(_key(2))
        ..moveBy(1)
        ..moveBy(1);
      expect(_chosen(selection), [1]);
    });

    test('Shift grows the range and shrinks it again', () {
      selection
        ..select(_key(5))
        ..moveBy(1, extend: true)
        ..moveBy(1, extend: true);
      expect(_chosen(selection), [5, 4, 3]);

      selection.moveBy(-1, extend: true);
      expect(_chosen(selection), [5, 4]);

      selection.moveBy(1);
      expect(_chosen(selection), [3]);
    });

    test('with nothing chosen begins at the first shot, or where it was', () {
      selection.moveBy(1);
      expect(_chosen(selection), [9]);

      selection
        ..select(_key(4))
        ..clear()
        ..moveBy(1);
      expect(_chosen(selection), [4]);
    });

    test('up and down keep the column across days, and the last shot of a '
        'shorter line', () {
      // 9 8 7
      // 6 5
      // 4 3 2
      // 1
      final lines = gridLines([
        DaySection(DateTime(2026, 6, 2), _shots([9, 8, 7, 6, 5])),
        DaySection(DateTime(2026, 6), _shots([4, 3, 2, 1])),
      ], 3);
      void down({bool extend = false}) =>
          selection.moveLine(lines, down: true, extend: extend);

      selection.select(_key(8));
      down();
      expect(_chosen(selection), [5]);
      down();
      expect(_chosen(selection), [3]);
      down();
      expect(_chosen(selection), [1]);
      down();
      expect(_chosen(selection), [1]);

      selection
        ..select(_key(7))
        ..moveLine(lines, down: false);
      expect(_chosen(selection), [7]);
      down(extend: true);
      expect(_chosen(selection), [7, 6, 5]);
      selection
        ..select(_key(3))
        ..moveLine(lines, down: false);
      expect(_chosen(selection), [5]);
    });

    test('does nothing without shots', () {
      selection
        ..follow(const [])
        ..moveBy(1)
        ..moveLine(const [], down: true)
        ..selectAll();
      expect(selection.current, isNull);
      expect(_chosen(selection), isEmpty);
    });
  });

  group('looking at one shot', () {
    setUp(() => selection.follow(_nine));

    test('chooses the one shown, until shots are picked', () {
      selection.showBy(0);
      expect(_current(selection), 9);
      selection.showBy(2);
      expect(_chosen(selection), [7]);
      expect(selection.picked, isFalse);

      selection.pick();
      expect(selection.picked, isTrue);
      expect(_chosen(selection), [7]);
      selection.showBy(1);
      expect(_current(selection), 6);
      expect(_chosen(selection), [7]);
      selection
        ..showBy(1)
        ..pick();
      expect(_chosen(selection), [7, 5]);
      selection.showBy(-99);
      expect(_current(selection), 9);
    });

    test('ends picking with the last pick, or when told to', () {
      selection
        ..show(_key(4))
        ..pick()
        ..pick();
      expect(selection.picked, isFalse);
      expect(_chosen(selection), [4]);

      selection
        ..toggle(_key(8))
        ..show(_key(2))
        ..dropPicks();
      expect(selection.picked, isFalse);
      expect(_chosen(selection), [2]);
    });

    test('knows shots chosen in the grid as picked, but not a plain click', () {
      selection
        ..select(_key(8))
        ..toggle(_key(6));
      expect(selection.picked, isTrue);
      selection.select(_key(5));
      expect(selection.picked, isFalse);
      selection.selectAll();
      expect(selection.picked, isTrue);
      selection.clear();
      expect(selection.picked, isFalse);
      selection
        ..toggle(_key(8))
        ..follow(_shots([7, 6]));
      expect(selection.picked, isFalse);
    });
  });

  group('when the shots shown change', () {
    setUp(() => selection.follow(_nine));

    test('hidden shots are no longer chosen, also once they are back', () {
      selection
        ..select(_key(9))
        ..extendTo(_key(6))
        ..follow(_shots([8, 6, 4]));
      expect(_chosen(selection), [8, 6]);

      selection.follow(_nine);
      expect(_chosen(selection), [8, 6]);
    });

    test('nothing is chosen in place of a shot that left, and an arrow key '
        'goes on from there', () {
      selection
        ..select(_key(5))
        ..follow(_shots([9, 8, 7, 6, 4, 3, 2, 1]));
      expect(_chosen(selection), isEmpty);
      expect(_current(selection), 4);

      selection.moveBy(1);
      expect(_chosen(selection), [4]);
    });

    test('a new shot at the top moves neither the current shot nor the start '
        'of a range', () {
      selection
        ..follow(_shots([7, 6, 5, 4, 3]))
        ..select(_key(6))
        ..follow(_shots([9, 8, 7, 6, 5, 4, 3]))
        ..extendTo(_key(4));
      expect(_chosen(selection), [6, 5, 4]);
    });

    test('a shot added with Cmd-click that left does not come back with the '
        'next range', () {
      selection
        ..select(_key(9))
        ..toggle(_key(5))
        ..follow(_shots([8, 7, 6, 5, 4, 3]))
        ..follow(_nine)
        ..extendTo(_key(4));
      expect(_chosen(selection), [5, 4]);
    });

    test('another camera, whose shots are not read yet, starts afresh', () {
      selection
        ..select(_key(5))
        ..follow(const [])
        ..follow(_nine);
      expect(selection.current, isNull);
      expect(_chosen(selection), isEmpty);
    });
  });
}
