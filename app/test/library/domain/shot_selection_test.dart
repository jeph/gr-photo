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

    test('looking at shots leaves those chosen as they are', () {
      selection
        ..show(_key(9))
        ..toggle(_key(4))
        ..toggle(_key(2));
      expect(_current(selection), 9);
      expect(_chosen(selection), [4, 2]);

      selection
        ..show(_key(4))
        ..show(_key(7));
      expect(_current(selection), 7);
      expect(_chosen(selection), [4, 2]);

      selection.toggle(_key(4));
      expect(_chosen(selection), [2]);
      selection.clear();
      expect(_chosen(selection), isEmpty);
      expect(_current(selection), 7);
    });

    test('Shift-click chooses the range from the shot last clicked, and '
        'replaces the last one, in either direction', () {
      selection
        ..show(_key(5))
        ..extendTo(_key(2));
      expect(_chosen(selection), [5, 4, 3, 2]);

      selection.extendTo(_key(4));
      expect(_chosen(selection), [5, 4]);

      selection.extendTo(_key(7));
      expect(_chosen(selection), [7, 6, 5]);
      expect(_current(selection), 7);
    });

    test('Shift-click begins at a shot last chosen by its circle, and keeps '
        'the others', () {
      selection
        ..toggle(_key(9))
        ..toggle(_key(5))
        ..extendTo(_key(3));
      expect(_chosen(selection), [9, 5, 4, 3]);

      selection
        ..show(_key(7))
        ..extendTo(_key(8));
      expect(_chosen(selection), [9, 8, 7, 5, 4, 3]);
    });

    test('Shift-click before any other chooses that shot only', () {
      selection.extendTo(_key(6));
      expect(_chosen(selection), [6]);
    });

    test('a day is chosen as a whole, and left out once all of it is', () {
      final day = _shots([6, 5, 4]);
      selection
        ..toggle(_key(9))
        ..toggle(_key(5))
        ..toggleAll(day);
      expect(_chosen(selection), [9, 6, 5, 4]);
      selection.toggleAll(day);
      expect(_chosen(selection), [9]);
    });

    test('select all adds every shot shown', () {
      selection
        ..toggle(_key(9))
        ..follow(_shots([8, 6, 4]), listing: _nine)
        ..selectAll();
      expect(_chosen(selection), [9, 8, 6, 4]);
      expect(selection.count, 4);
    });

    test('a shot the grid no longer shows cannot be clicked', () {
      selection
        ..show(_key(8))
        ..follow(_shots([8, 6, 4]), listing: _nine)
        ..show(_key(7))
        ..extendTo(_key(1));
      expect(_current(selection), 8);
      expect(_chosen(selection), isEmpty);
    });
  });

  group('with the arrow keys', () {
    setUp(() => selection.follow(_nine));

    test('moves a shot at a time and stops at both ends', () {
      selection
        ..toggle(_key(5))
        ..moveBy(1);
      expect(_current(selection), 9, reason: 'begins at the first');
      selection.moveBy(-1);
      expect(_current(selection), 9);
      selection
        ..show(_key(2))
        ..moveBy(1)
        ..moveBy(1);
      expect(_current(selection), 1);
      expect(_chosen(selection), [5]);
    });

    test('Shift grows the range and shrinks it again; it begins at the shot '
        'looked at, not at one chosen elsewhere', () {
      selection
        ..show(_key(5))
        ..toggle(_key(9))
        ..moveBy(1, extend: true)
        ..moveBy(1, extend: true);
      expect(_chosen(selection), [9, 5, 4, 3]);

      selection.moveBy(-1, extend: true);
      expect(_chosen(selection), [9, 5, 4]);

      selection.moveBy(1);
      expect(_chosen(selection), [9, 5, 4]);
      expect(_current(selection), 3);
    });

    test('Shift begins a new range after none is chosen any more, or a day '
        'was left out', () {
      selection
        ..show(_key(9))
        ..extendTo(_key(5))
        ..clear()
        ..moveBy(1, extend: true);
      expect(_chosen(selection), [5, 4]);

      selection
        ..clear()
        ..show(_key(9))
        ..extendTo(_key(5))
        ..toggleAll(_shots([8, 7]))
        ..moveBy(1, extend: true);
      expect(_chosen(selection), [9, 6, 5, 4]);
    });

    group('up and down', () {
      late List<GridLine> lines;
      late Map<int, ShotSpan> spans;
      void move({required bool down, bool extend = false}) =>
          selection.moveLine(
            lines,
            spanOf: (place) => spans[_number(_nine[place])]!,
            down: down,
            extend: extend,
          );

      test('keep the column across days, and take the last shot of a shorter '
          'line', () {
        // 9 8 7
        // 6 5
        // 4 3 2
        // 1
        lines = gridLines([
          DaySection(DateTime(2026, 6, 2), _shots([9, 8, 7, 6, 5])),
          DaySection(DateTime(2026, 6), _shots([4, 3, 2, 1])),
        ], 3);
        const left = (start: 0.0, end: .3);
        const middle = (start: .35, end: .65);
        const right = (start: .7, end: 1.0);
        spans = {
          for (final n in [9, 6, 4, 1]) n: left,
          for (final n in [8, 5, 3]) n: middle,
          for (final n in [7, 2]) n: right,
        };
        selection.show(_key(7));
        final passed = [
          for (final down in [true, true, true, true, false, false, false])
            () {
              move(down: down);
              return _current(selection);
            }(),
        ];
        expect(passed, [5, 2, 1, 1, 2, 5, 7]);

        // Another move starts another column.
        move(down: true);
        selection.moveBy(-1);
        expect(_current(selection), 6);
        move(down: true);
        expect(_current(selection), 4);
        move(down: false, extend: true);
        expect(_chosen(selection), [6, 5, 4]);
      });

      test('go to what lies above or below where shots are of different '
          'widths', () {
        // 9999 8 7
        // 6 5 4444
        // 3 2222 1
        lines = [
          GridShotsLine(0, _shots([9, 8, 7]), endsDay: false),
          GridShotsLine(3, _shots([6, 5, 4]), endsDay: false),
          GridShotsLine(6, _shots([3, 2, 1]), endsDay: false),
        ];
        const narrow = (start: 0.0, end: .24);
        const last = (start: .76, end: 1.0);
        spans = {
          9: (start: 0, end: .5),
          8: (start: .51, end: .75),
          7: last,
          6: narrow,
          5: (start: .25, end: .49),
          4: (start: .5, end: 1),
          3: narrow,
          2: (start: .25, end: .75),
          1: last,
        };
        void expectDown(int from, List<int> passed) {
          selection.show(_key(from));
          for (final n in passed) {
            move(down: true);
            expect(_current(selection), n, reason: 'below $from');
          }
          move(down: false);
          expect(_current(selection), passed.first);
          move(down: false);
          expect(_current(selection), from);
        }

        expectDown(8, [4, 2]);
        expectDown(7, [4, 1]);
        expectDown(9, [5, 2]);
      });
    });

    test('does nothing without shots', () {
      selection
        ..follow(const [])
        ..moveBy(1)
        ..moveLine(const [], spanOf: (_) => (start: 0, end: 1), down: true)
        ..selectAll();
      expect(selection.current, isNull);
      expect(_chosen(selection), isEmpty);
    });
  });

  group('when the shots shown change', () {
    setUp(() => selection.follow(_nine));

    test('hidden shots stay chosen, and those that left the camera do not, '
        'also once they are back', () {
      selection
        ..toggle(_key(9))
        ..toggle(_key(8))
        ..follow(_shots([6, 4]), listing: _nine);
      expect(_chosen(selection), [9, 8]);

      selection.follow(_shots([6, 4]), listing: _shots([8, 7, 6, 5, 4]));
      expect(_chosen(selection), [8]);

      selection.follow(_nine);
      expect(_chosen(selection), [8]);
    });

    test('a range that goes on leaves out none that a filter hides', () {
      selection
        ..show(_key(9))
        ..extendTo(_key(6))
        ..follow(_shots([8, 6, 4]), listing: _nine)
        ..extendTo(_key(4));
      expect(_chosen(selection), [9, 8, 7, 6, 4]);
    });

    test('the next shot takes the place of one that left', () {
      selection
        ..show(_key(5))
        ..toggle(_key(5))
        ..follow(_shots([9, 8, 7, 6, 4, 3, 2, 1]));
      expect(_chosen(selection), isEmpty);
      expect(_current(selection), 4);
    });

    test('a new shot at the top moves neither the current shot nor the start '
        'of a range', () {
      selection
        ..follow(_shots([7, 6, 5, 4, 3]))
        ..show(_key(6))
        ..follow(_shots([9, 8, 7, 6, 5, 4, 3]))
        ..extendTo(_key(4));
      expect(_chosen(selection), [6, 5, 4]);
    });

    test('a chosen shot that left does not come back with the next range', () {
      selection
        ..toggle(_key(9))
        ..show(_key(5))
        ..follow(_shots([8, 7, 6, 5, 4, 3]))
        ..follow(_nine)
        ..extendTo(_key(4));
      expect(_chosen(selection), [5, 4]);
    });

    test('another camera, whose shots are not read yet, starts afresh', () {
      selection
        ..show(_key(5))
        ..toggle(_key(5))
        ..follow(const [])
        ..follow(_nine);
      expect(selection.current, isNull);
      expect(_chosen(selection), isEmpty);
    });
  });
}
