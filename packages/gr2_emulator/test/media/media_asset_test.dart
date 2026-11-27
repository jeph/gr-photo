import 'dart:typed_data';

import 'package:gr2_emulator/src/media/media.dart';
import 'package:test/test.dart';

void main() {
  final fields = ExifFields(
    width: 96,
    height: 64,
    dateTime: DateTime.utc(2026, 11, 20),
  );
  const options = MediaOptions(
    viewLongEdge: 48,
    thumbnailWidth: 32,
    thumbnailHeight: 24,
  );

  test('JPEG full, view, thumbnail and metadata are lazy and cached', () {
    var generated = 0;
    final source = LazyByteSource(() {
      generated++;
      return generateJpegFile(
        fileName: 'R0010001.JPG',
        fields: fields,
        options: options,
      );
    });
    final asset = MediaAsset(kind: MediaKind.jpeg, source: source);
    expect(source.isMaterialized, isFalse);
    expect(asset.part(MediaPart.full).valueOrNull, same(source));
    expect(generated, 0);
    final view = asset.part(MediaPart.view);
    expect(view.outcome, LoaderOutcome.data);
    expect(view.valueOrNull!.read(0, 2), [255, 216]);
    expect(asset.part(MediaPart.view), same(view));
    final thumb = asset.part(MediaPart.thumb).valueOrNull!;
    expect(thumb.read(0, 2), [255, 216]);
    expect(thumb.read(thumb.length - 2, 50), [255, 217]);
    expect(thumb.read(thumb.length, 50), isEmpty);
    expect(() => thumb.read(-1, 2), throwsA(isA<ByteSourceException>()));
    expect(asset.metadata.outcome, LoaderOutcome.data);
    expect(asset.metadata, same(asset.metadata));
    expect(generated, 1);
  });

  test('missing MPF closes but thumbnail remains available', () {
    final source = MemoryByteSource(
      generateJpegFile(
        fileName: 'R0010001.JPG',
        fields: fields,
        options: options,
        withView: false,
      ),
    );
    expect(locateView(source).failureOrNull, MediaFailure.empty);
    expect(locateThumbnail(source).outcome, LoaderOutcome.data);
  });

  test('wrong format preserves parser failure, never replacement bytes', () {
    for (final kind in MediaKind.values) {
      final asset = MediaAsset(
        kind: kind,
        source: MemoryByteSource(Uint8List.fromList([1, 2, 3, 4])),
      );
      expect(asset.part(MediaPart.view).outcome, LoaderOutcome.notFoundPage);
      expect(asset.part(MediaPart.view).valueOrNull, isNull);
      if (kind != MediaKind.jpeg) {
        expect(
          asset.part(MediaPart.thumb).failureOrNull,
          MediaFailure.unsupportedPart,
        );
      }
    }
  });

  test('an empty file is no header (404); a failed read closes', () {
    final empty = MemoryByteSource(Uint8List(0));
    expect(locateView(empty).failureOrNull, MediaFailure.notExifJpeg);
    expect(locateView(empty).outcome, LoaderOutcome.notFoundPage);
    expect(locateDngPreview(empty).failureOrNull, MediaFailure.notTiff);
    expect(locateView(_BrokenSource()).failureOrNull, MediaFailure.readFailed);
  });

  test('header reads exactly 96 KiB without reading the full file', () {
    final source = _RecordingSource(Uint8List(headerWindowSize + 100));
    final window = HeaderWindow.load(source)!;
    expect(source.requests, [(0, 98304)]);
    expect(window.contains(98303, 1), isTrue);
    expect(window.contains(98304, 1), isFalse);
    expect(window.byteAt(98304), 0);
    expect(window.invalidRead, isTrue);
  });

  test('IFD truncation and unreachable pointers are rejected', () {
    for (final little in [false, true]) {
      final bytes = Uint8List(32);
      final data = ByteData.sublistView(bytes);
      final endian = little ? Endian.little : Endian.big;
      data
        ..setUint16(8, 1, endian)
        ..setUint16(10, Tag.model, endian)
        ..setUint16(12, 2, endian)
        ..setUint32(14, 0xFFFFFFFF, endian)
        ..setUint32(18, 24, endian);
      final window = HeaderWindow(bytes)..littleEndian = little;
      final walk = IfdWalk(window, 0);
      // A declared size past the window is only recorded; reading the
      // value past the window is what flags it.
      expect(walk.read(1, 8, {Tag.model}), 0);
      expect(walk.valueOffset(1, Tag.model), 24);
      expect(window.invalidRead, isFalse);
      walk.u32Of(1, Tag.model, skip: 8);
      expect(window.invalidRead, isTrue);
      expect(walk.read(1, 0x10000, {}), isNull);
      expect(walk.read(1, 31, {}), isNull);
    }
  });

  test('IFD value sizes wrap at 32 bits as in the firmware', () {
    final bytes = Uint8List(32);
    ByteData.sublistView(bytes)
      ..setUint16(8, 1)
      ..setUint16(10, Tag.model)
      ..setUint16(12, 3)
      // Two bytes each: 0x80000002 values wrap to a size of 4.
      ..setUint32(14, 0x80000002)
      ..setUint32(18, 0xFFFFFF00);
    final walk = IfdWalk(HeaderWindow(bytes), 0);
    expect(walk.read(1, 8, {Tag.model}), 0);
    expect(walk.valueOffset(1, Tag.model), 18);
  });

  for (final (name, type) in [
    ('of type 0 counts bytes', 0),
    ('type counts only its low byte', 0x0102),
  ]) {
    test('an IFD value $name, as in the firmware', () {
      final bytes = Uint8List(32);
      ByteData.sublistView(bytes)
        ..setUint16(8, 1)
        ..setUint16(10, Tag.model)
        ..setUint16(12, type)
        // Five bytes do not fit in the entry, so the value lies at 24.
        ..setUint32(14, 5)
        ..setUint32(18, 24);
      final walk = IfdWalk(HeaderWindow(bytes), 0);
      expect(walk.read(1, 8, {Tag.model}), 0);
      expect(walk.valueOffset(1, Tag.model), 24);
    });
  }

  group('generated bytes cache', () {
    LazyByteSource source(
      GeneratedBytesCache cache,
      int fill,
      int length,
      List<int> calls,
    ) => LazyByteSource(() {
      calls.add(fill);
      return Uint8List(length)..fillRange(0, length, fill);
    }, cache: cache);

    test('evicts the least recently used file and regenerates it', () {
      final cache = GeneratedBytesCache(budgetBytes: 100);
      final calls = <int>[];
      final a = source(cache, 1, 40, calls);
      final b = source(cache, 2, 40, calls);
      final c = source(cache, 3, 40, calls);
      final first = a.read(0, 40);
      b.read(0, 1);
      expect(cache.heldBytes, 80);
      a.read(0, 1);
      c.read(0, 1);
      expect(calls, [1, 2, 3]);
      expect(cache.heldBytes, 80);
      expect(a.isMaterialized, isTrue);
      expect(b.isMaterialized, isFalse);
      expect(b.length, 40);
      expect(calls, [1, 2, 3], reason: 'length is known without bytes');
      expect(b.read(38, 10), [2, 2]);
      expect(calls, [1, 2, 3, 2]);
      expect(a.isMaterialized, isFalse);
      expect(a.read(0, 40), first);
      expect(calls, [1, 2, 3, 2, 1]);
    });

    test('a file over the budget is never kept and evicts nothing', () {
      final cache = GeneratedBytesCache(budgetBytes: 100);
      final calls = <int>[];
      final small = source(cache, 1, 40, calls);
      final large = source(cache, 2, 150, calls);
      small.read(0, 1);
      expect(large.read(148, 10), [2, 2]);
      expect(large.read(0, 1), [2]);
      expect(calls, [1, 2, 2]);
      expect(cache.heldBytes, 40);
      expect(cache.heldBytes, lessThanOrEqualTo(cache.budgetBytes));
      expect(large.isMaterialized, isFalse);
      expect(small.isMaterialized, isTrue);
    });

    test('regenerated files are identical', () {
      final cache = GeneratedBytesCache(budgetBytes: 0);
      final jpeg = LazyByteSource(
        () => generateJpegFile(
          fileName: 'R0010001.JPG',
          fields: fields,
          options: options,
        ),
        cache: cache,
      );
      final movie = LazyByteSource(
        () => generateMovFile(
          fileName: 'R0010004.MOV',
          width: 64,
          height: 36,
          options: const MediaOptions(movieViewLongEdge: 32),
        ),
        cache: cache,
      );
      for (final file in [jpeg, movie]) {
        final first = Uint8List.fromList(file.read(0, file.length));
        expect(movie.read(0, 1), isNotEmpty);
        expect(jpeg.read(0, 1), isNotEmpty);
        expect(file.read(0, file.length), first);
      }
    });

    test('a generator that changes length is an error', () {
      final cache = GeneratedBytesCache(budgetBytes: 0);
      var length = 4;
      final file = LazyByteSource(() => Uint8List(length++), cache: cache);
      final other = LazyByteSource(() => Uint8List(1), cache: cache);
      expect(file.read(0, 4), hasLength(4));
      other.read(0, 1);
      expect(() => file.read(0, 4), throwsStateError);
    });
  });

  test('MPF span beyond EOF produces a read failure on asset access', () {
    final bytes = generateJpegFile(
      fileName: 'R0010001.JPG',
      fields: fields,
      options: options,
    );
    final original = MemoryByteSource(bytes);
    final span = locateView(original).valueOrNull!;
    expect(span.end, bytes.length);
    final truncated = MediaAsset(
      kind: MediaKind.jpeg,
      source: MemoryByteSource(Uint8List.sublistView(bytes, 0, span.end - 1)),
    );
    expect(
      truncated.part(MediaPart.view).failureOrNull,
      MediaFailure.readFailed,
    );
  });
}

final class _BrokenSource implements ByteSource {
  @override
  int get length => 100;

  @override
  Uint8List read(int offset, int count) =>
      throw const ByteSourceException('synthetic storage failure');
}

final class _RecordingSource implements ByteSource {
  new(Uint8List bytes) : _source = MemoryByteSource(bytes);

  final MemoryByteSource _source;

  @override
  int get length => _source.length;

  final List<(int, int)> requests = [];

  @override
  Uint8List read(int offset, int count) {
    requests.add((offset, count));
    return _source.read(offset, count);
  }
}
