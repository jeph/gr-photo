import 'dart:typed_data';

import 'package:gr2_emulator/src/media/media.dart';
import 'package:test/test.dart';

import 'support/baseline_decoder.dart';

void main() {
  Uint8List movie() => generateMovFile(
    fileName: 'R0010004.MOV',
    width: 640,
    height: 360,
    options: const MediaOptions(movieViewLongEdge: 64),
  );
  MediaResult<ByteSpan> locate(List<int> bytes) =>
      locateMovView(MemoryByteSource(Uint8List.fromList(bytes)));

  test('the clip is ftyp, wide, mdat and moov, without user data', () {
    expect(_tree(movieClip).map((atom) => atom.type), [
      'ftyp',
      'wide',
      'mdat',
      'moov',
    ]);
    expect(_paths(movieClip), isNot(contains('moov/udta')));
    expect(_paths(movieClip), contains('moov/trak/mdia/minf/stbl/stco'));
  });

  test('generated movie is a well-formed tree with a named RTHU view', () {
    final bytes = movie();
    expect(_paths(bytes).where((path) => path.startsWith('moov/udta')), [
      'moov/udta',
      'moov/udta/RTHU',
    ]);
    // mdat precedes moov, so the clip's bytes up to moov are unchanged.
    final moov = _tree(bytes).last;
    expect(moov.type, 'moov');
    expect(moov.offset + moov.size, bytes.length);
    expect(bytes.sublist(0, moov.offset), movieClip.sublist(0, moov.offset));
    final span = locate(bytes).valueOrNull!;
    final view = decodeBaselineJpeg(bytes.sublist(span.offset, span.end));
    expect((view.width, view.height), (64, 36));
    expect(view.rgb.toSet().length, greaterThan(1));
    expect(movie(), bytes);
  });

  test('a movie of another shape keeps the clip and its view shape', () {
    final bytes = generateMovFile(
      fileName: 'R0010004.MOV',
      width: 640,
      height: 480,
      options: const MediaOptions(movieViewLongEdge: 64),
    );
    final span = locate(bytes).valueOrNull!;
    final view = decodeBaselineJpeg(bytes.sublist(span.offset, span.end));
    expect((view.width, view.height), (64, 48));
    expect(bytes.length - span.length, movie().length - _viewLength(movie()));
  });

  test('preview failures keep the loader outcomes', () {
    final media = _atom('mdat', [0, 0, 0, 0]);
    List<int> withUserData(List<int> data) => [
      ..._atom('ftyp', 'qt  '.codeUnits),
      ...media,
      ..._atom('moov', [
        ..._atom('mvhd', List.filled(100, 0)),
        ..._atom('udta', data),
      ]),
    ];
    expect(locate(withUserData(_atom('RTHU', [1, 2]))).valueOrNull, isNotNull);
    expect(
      locate([..._atom('ftyp', []), ...media]).failureOrNull,
      MediaFailure.movie,
    );
    expect(
      locate([..._atom('ftyp', []), ..._atom('moov', _atom('free', []))])
          .failureOrNull,
      MediaFailure.noUserData,
    );
    expect(locate(withUserData([])).failureOrNull, MediaFailure.notRthu);
    expect(
      locate(withUserData(_atom('RTHU', []))).failureOrNull,
      MediaFailure.emptyMovieView,
    );
    expect(
      locate(
        withUserData([
          ..._atom('free', []),
          ..._atom('RTHU', [1]),
        ]),
      ).failureOrNull,
      MediaFailure.notRthu,
    );
    expect(
      locate(withUserData(Uint8List(movieUserDataLimit + 1))).failureOrNull,
      MediaFailure.userDataTooLarge,
    );
    // User data of exactly the limit passes the firmware's size guard.
    final atLimit = _atom('RTHU', Uint8List(movieUserDataLimit - 8));
    expect(atLimit.length, movieUserDataLimit);
    expect(
      locate(withUserData(atLimit)).valueOrNull?.length,
      movieUserDataLimit - 8,
    );
    expect(
      locate(withUserData(_sized(_atom('RTHU', [1]), 100))).failureOrNull,
      MediaFailure.movie,
    );
    expect(
      locate(withUserData(_sized(_atom('RTHU', [1]), 7))).failureOrNull,
      MediaFailure.movie,
    );
    expect(locateMovView(_Unreadable()).failureOrNull, MediaFailure.readFailed);
  });

  test('the walk does not require a leading ftyp [design]', () {
    // The firmware refuses these (gr2-http-api.md §6.3); the emulator
    // does not model the demultiplexer's admission.
    final moov = _atom('moov', _atom('udta', _atom('RTHU', [1, 2])));
    for (final bytes in [
      moov,
      [
        ..._atom('wide', []),
        ..._atom('mdat', [0]),
        ...moov,
      ],
      [
        ..._atom('mdat', [0]),
        ..._atom('ftyp', 'qt  '.codeUnits),
        ...moov,
      ],
    ]) {
      final span = locate(bytes).valueOrNull!;
      expect(bytes.sublist(span.offset, span.end), [1, 2]);
    }
  });

  test('the walk ends at an atom it cannot follow', () {
    final bytes = movie();
    // Trailing bytes after moov do not matter: the view is found first.
    // The firmware rejects such a movie instead \[design\].
    expect(locate([...bytes, 0, 0, 0, 4]).valueOrNull, isNotNull);
    expect(locate([...bytes, 1, 2, 3]).valueOrNull, isNotNull);
    // An atom before moov that is too short, too long or 64-bit ends
    // the walk before moov.
    for (final size in [1, 7, bytes.length + 1]) {
      expect(
        locate(_sized(bytes, size, at: 20)).failureOrNull,
        MediaFailure.movie,
      );
    }
    expect(locate(Uint8List(7)).failureOrNull, MediaFailure.movie);
    // A stored size of 0 runs to the end of the file.
    final last = _tree(bytes).last.offset;
    expect(locate(_sized(bytes, 0, at: last)).valueOrNull, isNotNull);
    // A child of moov with a stored size of 0 runs to the end of moov,
    // not of the file \[design\] (research/protocol/gr2-http-api.md §6.3):
    // the bytes after moov would put the user data over its limit.
    final nested = [
      ..._atom('ftyp', 'qt  '.codeUnits),
      ..._atom('moov', _sized(_atom('udta', _atom('RTHU', [1, 2])), 0)),
      ..._atom('free', Uint8List(movieUserDataLimit)),
    ];
    final span = locate(nested).valueOrNull!;
    expect(nested.sublist(span.offset, span.end), [1, 2]);
  });

  test('the walk reads atom headers only', () {
    final source = _Recording(movie());
    final span = locateMovView(source).valueOrNull!;
    expect(span.length, greaterThan(8));
    expect(source.counts, everyElement(lessThanOrEqualTo(8)));
    expect(source.counts.length, lessThan(12));
  });
}

int _viewLength(Uint8List bytes) =>
    locateMovView(MemoryByteSource(bytes)).valueOrNull!.length;

List<int> _atom(String type, List<int> payload) => [
  ...(ByteData(4)..setUint32(0, payload.length + 8)).buffer.asUint8List(),
  ...type.codeUnits,
  ...payload,
];

/// [bytes] with the 32-bit size at [at] set to [size].
List<int> _sized(List<int> bytes, int size, {int at = 0}) {
  final copy = Uint8List.fromList(bytes);
  ByteData.sublistView(copy).setUint32(at, size);
  return copy;
}

typedef _Atom = ({String type, int offset, int size});

/// The atoms from [start] to [end]; fails the test on a malformed size.
List<_Atom> _tree(Uint8List bytes, [int start = 0, int? end]) {
  final stop = end ?? bytes.length;
  final data = ByteData.sublistView(bytes);
  final atoms = <_Atom>[];
  var at = start;
  while (at < stop) {
    expect(stop - at, greaterThanOrEqualTo(8));
    final size = data.getUint32(at);
    expect(size, inInclusiveRange(8, stop - at));
    atoms.add((
      type: String.fromCharCodes(bytes, at + 4, at + 8),
      offset: at,
      size: size,
    ));
    at += size;
  }
  expect(at, stop);
  return atoms;
}

/// Every container path of [bytes], checking each level's sizes.
List<String> _paths(Uint8List bytes) {
  const containers = {
    'moov',
    'trak',
    'mdia',
    'minf',
    'stbl',
    'dinf',
    'edts',
    'udta',
  };
  final paths = <String>[];
  void walk(String parent, int start, int end) {
    for (final atom in _tree(bytes, start, end)) {
      final path = parent.isEmpty ? atom.type : '$parent/${atom.type}';
      paths.add(path);
      if (containers.contains(atom.type)) {
        walk(path, atom.offset + 8, atom.offset + atom.size);
      }
    }
  }

  walk('', 0, bytes.length);
  return paths;
}

final class _Unreadable implements ByteSource {
  @override
  int get length => 4096;

  @override
  Uint8List read(int offset, int count) =>
      throw const ByteSourceException('synthetic storage failure');
}

final class _Recording implements ByteSource {
  new(Uint8List bytes) : _source = MemoryByteSource(bytes);

  final MemoryByteSource _source;

  final List<int> counts = [];

  @override
  int get length => _source.length;

  @override
  Uint8List read(int offset, int count) {
    counts.add(count);
    return _source.read(offset, count);
  }
}
