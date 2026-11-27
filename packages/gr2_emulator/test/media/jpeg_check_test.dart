import 'dart:typed_data';

import 'package:gr2_emulator/src/media/media.dart';
import 'package:test/test.dart';

import 'support/jpeg_fixture.dart';

const _three = [(1, 0x11, 0), (2, 0x11, 0), (3, 0x11, 0)];

void main() {
  test('the minimal grayscale control is decodable', () {
    expect(isDecodableJpeg(grayJpeg()), isTrue);
  });

  test('fill bytes before start-of-image are refused', () {
    expect(
      isDecodableJpeg(
        jpeg([
          [0xff],
          grayJpeg(),
        ]),
      ),
      isFalse,
    );
    expect(
      isDecodableJpeg(
        jpeg([
          [0x00],
          grayJpeg(),
        ]),
      ),
      isFalse,
    );
    expect(
      isDecodableJpeg(
        jpeg([
          [0xff, 0xff],
        ]),
      ),
      isFalse,
    );
  });

  group('Huffman tables', () {
    bool withDc(List<int> counts, List<int> values) => isDecodableJpeg(
      jpeg([
        soi,
        dqt(),
        sof(),
        dht(0, 0, counts, values),
        dht(1, 0, [1], [0x00]),
        sos(),
        entropy('00'),
        eoi,
      ]),
    );

    test('an incomplete tree is accepted', () {
      expect(withDc([1], [0]), isTrue);
      expect(withDc([1, 1], [0, 1]), isTrue);
    });

    test('an unused DC symbol above 15 is refused', () {
      expect(withDc([1, 1], [0, 11]), isTrue);
      expect(withDc([1, 1], [0, 12]), isTrue);
      expect(withDc([1, 1], [0, 16]), isFalse);
    });

    test('a code of all ones is refused', () {
      expect(withDc([2], [0, 1]), isFalse);
      expect(withDc([1, 2], [0, 1, 2]), isFalse);
    });

    test('a code of all ones in an AC table is refused', () {
      final bytes = jpeg([
        soi,
        dqt(),
        sof(),
        dht(0, 0, [1], [0]),
        dht(1, 0, [2], [0x00, 0x01]),
        sos(),
        entropy('00'),
        eoi,
      ]);
      expect(isDecodableJpeg(bytes), isFalse);
    });
  });

  group('restart markers', () {
    test('in order', () {
      expect(isDecodableJpeg(restartJpeg([0xff, 0xd0])), isTrue);
    });

    test('after fill bytes', () {
      expect(isDecodableJpeg(restartJpeg([0xff, 0xff, 0xd0])), isTrue);
      expect(isDecodableJpeg(restartJpeg([0xff, 0xff, 0xff, 0xd0])), isTrue);
    });

    test('with the wrong number', () {
      expect(isDecodableJpeg(restartJpeg([0xff, 0xd1])), isFalse);
      expect(isDecodableJpeg(restartJpeg([0xff, 0xff, 0xd1])), isFalse);
    });

    test('missing or cut', () {
      expect(isDecodableJpeg(restartJpeg([])), isFalse);
      final whole = restartJpeg([0xff, 0xff, 0xd0]);
      final cut = whole.lastIndexOf(0xd0);
      expect(isDecodableJpeg(whole.sublist(0, cut - 1)), isFalse);
      expect(isDecodableJpeg(whole.sublist(0, cut)), isFalse);
    });
  });

  group('sample and table precision', () {
    Uint8List picture({
      int marker = 0xc0,
      int precision = 8,
      int tablePrecision = 0,
    }) => jpeg([
      soi,
      dqt(precision: tablePrecision),
      sof(marker: marker, precision: precision),
      tables(),
      sos(),
      entropy('00'),
      eoi,
    ]);

    // libjpeg-turbo's 8-bit API refuses 12-bit samples (JERR_BAD_PRECISION
    // in jpeg_read_scanlines), so they are refused for either process.
    test('samples are 8-bit only', () {
      expect(isDecodableJpeg(picture(marker: 0xc1)), isTrue);
      expect(isDecodableJpeg(picture(precision: 12)), isFalse);
      expect(isDecodableJpeg(picture(marker: 0xc1, precision: 12)), isFalse);
    });

    test('16-bit quantization tables are extended only', () {
      expect(isDecodableJpeg(picture(tablePrecision: 1)), isFalse);
      expect(isDecodableJpeg(picture(marker: 0xc1, tablePrecision: 1)), isTrue);
      expect(
        isDecodableJpeg(
          picture(marker: 0xc1, precision: 12, tablePrecision: 1),
        ),
        isFalse,
      );
    });

    Uint8List coefficient({
      required int dcSize,
      required int acMagnitude,
      int marker = 0xc0,
      int precision = 8,
    }) => jpeg([
      soi,
      dqt(),
      sof(marker: marker, precision: precision),
      dht(0, 0, [1], [dcSize]),
      dht(1, 0, [1, 1], [0x00, acMagnitude]),
      sos(),
      entropy('0${'1' * dcSize}10${'1' * acMagnitude}0'),
      eoi,
    ]);

    test('8-bit magnitude categories', () {
      expect(isDecodableJpeg(coefficient(dcSize: 11, acMagnitude: 10)), isTrue);
      expect(
        isDecodableJpeg(coefficient(dcSize: 12, acMagnitude: 10)),
        isFalse,
      );
      expect(
        isDecodableJpeg(coefficient(dcSize: 11, acMagnitude: 11)),
        isFalse,
      );
    });

    test('a 12-bit picture within the 8-bit magnitude limits', () {
      expect(
        isDecodableJpeg(
          coefficient(marker: 0xc1, precision: 12, dcSize: 11, acMagnitude: 10),
        ),
        isFalse,
      );
    });
  });

  test('a zero-magnitude AC symbol other than EOB and ZRL', () {
    Uint8List block(int symbol, String bits) => jpeg([
      soi,
      dqt(),
      sof(),
      dht(0, 0, [1], [0]),
      dht(1, 0, [1, 1], [0x00, symbol]),
      sos(),
      entropy(bits),
      eoi,
    ]);
    expect(
      isDecodableJpeg(
        block(
          0x11,
          '0'
          '10'
          '1'
          '0',
        ),
      ),
      isTrue,
    );
    expect(
      isDecodableJpeg(
        block(
          0x10,
          '0'
          '10'
          '0',
        ),
      ),
      isFalse,
    );
  });

  test('baseline scans select tables 0 and 1 only', () {
    Uint8List picture(int marker) => jpeg([
      soi,
      dqt(),
      sof(marker: marker),
      tables(id: 2),
      sos([(1, 0x22)]),
      entropy('00'),
      eoi,
    ]);
    expect(isDecodableJpeg(picture(0xc0)), isFalse);
    expect(isDecodableJpeg(picture(0xc1)), isTrue);
  });

  group('frame components', () {
    // Only grayscale and YCbCr/RGB frames are accepted: libjpeg-turbo
    // 3.2.1 gives two components no colour space (JCS_UNKNOWN) and decodes
    // four (CMYK or YCCK) only to CMYK or their own colour space, never
    // to grayscale or RGB.
    Uint8List separate(int count) => jpeg([
      soi,
      dqt(),
      sof(components: [for (var id = 1; id <= count; id++) (id, 0x11, 0)]),
      tables(),
      for (var id = 1; id <= count; id++) ...[
        sos([(id, 0)]),
        entropy('00'),
      ],
      eoi,
    ]);

    test('one or three, in separate scans', () {
      expect(isDecodableJpeg(separate(1)), isTrue);
      expect(isDecodableJpeg(separate(3)), isTrue);
    });

    test('two, four, five or more are refused', () {
      expect(isDecodableJpeg(separate(2)), isFalse);
      expect(isDecodableJpeg(separate(4)), isFalse);
      expect(isDecodableJpeg(separate(5)), isFalse);
      expect(isDecodableJpeg(separate(11)), isFalse);
    });

    test('sampling factors that libjpeg-turbo cannot upsample', () {
      Uint8List picture(List<int> sampling) {
        final components = [
          for (var i = 0; i < sampling.length; i++) (i + 1, sampling[i], 0),
        ];
        final blocks = sampling.fold(0, (n, s) => n + (s >> 4) * (s & 15));
        return jpeg([
          soi,
          dqt(),
          sof(components: components),
          tables(),
          sos([for (final (id, _, _) in components) (id, 0)]),
          entropy('00' * blocks),
          eoi,
        ]);
      }

      // Integer ratios between each factor and the largest are upsampled.
      expect(isDecodableJpeg(picture([0x11, 0x11, 0x11])), isTrue);
      expect(isDecodableJpeg(picture([0x31, 0x11, 0x11])), isTrue);
      expect(isDecodableJpeg(picture([0x22, 0x21, 0x12])), isTrue);
      expect(isDecodableJpeg(picture([0x13, 0x11, 0x11])), isTrue);
      // Fractional ratios fail with "Fractional sampling not implemented".
      expect(isDecodableJpeg(picture([0x31, 0x21, 0x11])), isFalse);
      expect(isDecodableJpeg(picture([0x41, 0x31, 0x11])), isFalse);
      expect(isDecodableJpeg(picture([0x13, 0x12, 0x11])), isFalse);
      expect(isDecodableJpeg(picture([0x14, 0x13, 0x11])), isFalse);
    });

    test('dimensions above 65500 are refused', () {
      Uint8List picture({int width = 1, int height = 1}) {
        final blocks = ((width + 7) ~/ 8) * ((height + 7) ~/ 8);
        return jpeg([
          soi,
          dqt(),
          sof(width: width, height: height),
          tables(),
          sos(),
          entropy('00' * blocks),
          eoi,
        ]);
      }

      expect(isDecodableJpeg(picture(width: 65500)), isTrue);
      expect(isDecodableJpeg(picture(height: 65500)), isTrue);
      expect(isDecodableJpeg(picture(width: 65501)), isFalse);
      expect(isDecodableJpeg(picture(height: 65501)), isFalse);
      expect(isDecodableJpeg(picture(width: 65535)), isFalse);
    });

    test('a repeated identifier leaves a component no scan can code', () {
      // A scan selects a component by identifier, which always finds the
      // first of two equal ones, and each component is coded only once.
      Uint8List picture(List<int> scanIds) => jpeg([
        soi,
        dqt(),
        sof(components: [(1, 0x11, 0), (1, 0x11, 0), (2, 0x11, 0)]),
        tables(),
        for (final id in scanIds) ...[
          sos([(id, 0)]),
          entropy('00'),
        ],
        eoi,
      ]);
      expect(isDecodableJpeg(picture([1, 2])), isFalse);
      expect(isDecodableJpeg(picture([1, 1, 2])), isFalse);
    });

    Uint8List scans(List<List<(int, int)>> scans, {String bits = '00'}) =>
        jpeg([
          soi,
          dqt(),
          sof(components: _three),
          tables(),
          for (final scan in scans) ...[sos(scan), entropy(bits)],
          eoi,
        ]);

    test('interleaved in frame order', () {
      expect(
        isDecodableJpeg(
          scans([
            [(1, 0), (2, 0), (3, 0)],
          ], bits: '000000'),
        ),
        isTrue,
      );
      expect(
        isDecodableJpeg(
          scans([
            [(1, 0), (3, 0), (2, 0)],
          ], bits: '000000'),
        ),
        isFalse,
      );
    });

    test('each coded in exactly one scan', () {
      expect(
        isDecodableJpeg(
          scans([
            [(1, 0)],
            [(2, 0)],
            [(3, 0)],
          ]),
        ),
        isTrue,
      );
      expect(
        isDecodableJpeg(
          scans([
            [(1, 0)],
            [(2, 0)],
          ]),
        ),
        isFalse,
      );
      expect(
        isDecodableJpeg(
          scans([
            [(1, 0)],
            [(2, 0)],
            [(3, 0)],
            [(1, 0)],
          ]),
        ),
        isFalse,
      );
    });

    test('at most ten blocks in an interleaved MCU', () {
      Uint8List picture(int chroma) => jpeg([
        soi,
        dqt(),
        sof(
          width: 16,
          height: 16,
          components: [(1, 0x22, 0), (2, chroma, 0), (3, chroma, 0)],
        ),
        tables(),
        sos([(1, 0), (2, 0), (3, 0)]),
        entropy('00' * (4 + 2 * (chroma >> 4) * (chroma & 15))),
        eoi,
      ]);
      expect(isDecodableJpeg(picture(0x11)), isTrue);
      expect(isDecodableJpeg(picture(0x22)), isFalse);
    });
  });

  group('markers between segments, as libjpeg-turbo reads them', () {
    Uint8List between(List<int> extra) =>
        jpeg([soi, dqt(), sof(), extra, tables(), sos(), entropy('00'), eoi]);

    test('stray bytes before a marker are skipped, as next_marker does', () {
      expect(isDecodableJpeg(between([0x12, 0x34])), isTrue);
      expect(isDecodableJpeg(between([0xff, 0x00, 0x56])), isTrue);
      final afterScan = jpeg([
        soi,
        dqt(),
        sof(),
        tables(),
        sos(),
        entropy('00'),
        [0x55, 0x00],
        eoi,
      ]);
      expect(isDecodableJpeg(afterScan), isTrue);
      expect(
        isDecodableJpeg(
          jpeg([
            soi,
            dqt(),
            sof(),
            tables(),
            [0x12],
          ]),
        ),
        isFalse,
      );
      expect(isDecodableJpeg(restartJpeg([0x12, 0xff, 0xd0])), isFalse);
    });

    test('TEM and stray restart markers are ignored', () {
      expect(isDecodableJpeg(between([0xff, 0x01])), isTrue);
      expect(isDecodableJpeg(between([0xff, 0xd0])), isTrue);
      expect(isDecodableJpeg(between([0xff, 0xff, 0xd7])), isTrue);
    });

    test('APPn and COM segments are skipped', () {
      for (final marker in [0xe0, 0xe5, 0xef, 0xfe]) {
        expect(
          isDecodableJpeg(between(segment(marker, [1, 2, 3]))),
          isTrue,
          reason: '0x${marker.toRadixString(16)}',
        );
      }
    });

    test('DNL segments are ignored', () {
      expect(isDecodableJpeg(between(segment(0xdc, [0, 8]))), isTrue);
      final afterScan = jpeg([
        soi,
        dqt(),
        sof(),
        tables(),
        sos(),
        entropy('00'),
        segment(0xdc, [0, 16]),
        eoi,
      ]);
      expect(isDecodableJpeg(afterScan), isTrue);
    });

    test('DAC segments are checked and ignored', () {
      expect(isDecodableJpeg(between(segment(0xcc, [0, 0x10]))), isTrue);
      expect(isDecodableJpeg(between(segment(0xcc, [16, 5]))), isTrue);
      expect(isDecodableJpeg(between(segment(0xcc, [32, 5]))), isFalse);
      expect(isDecodableJpeg(between(segment(0xcc, [0, 0x01]))), isFalse);
      expect(isDecodableJpeg(between(segment(0xcc, [0]))), isFalse);
    });

    test('other markers are refused', () {
      for (final marker in [0x02, 0x80, 0xbf, 0xc8, 0xde, 0xdf, 0xf0, 0xfd]) {
        expect(
          isDecodableJpeg(between(segment(marker, [0, 8]))),
          isFalse,
          reason: '0x${marker.toRadixString(16)}',
        );
      }
    });

    test('a second start-of-image is refused', () {
      expect(isDecodableJpeg(between(soi)), isFalse);
    });
  });

  test('a frame of height zero is refused, even with DNL', () {
    Uint8List picture(List<int> after) => jpeg([
      soi,
      dqt(),
      sof(height: 0),
      tables(),
      sos(),
      entropy('00'),
      after,
      eoi,
    ]);
    expect(isDecodableJpeg(picture(segment(0xdc, [0, 8]))), isFalse);
    expect(isDecodableJpeg(picture([])), isFalse);
    final empty = jpeg([soi, dqt(), sof(height: 0), tables(), sos(), eoi]);
    expect(isDecodableJpeg(empty), isFalse);
  });

  // Each case is fatal in libjpeg-turbo 3.2.1 (error code in the name)
  // and is paired with the nearest accepted file.
  group('segment refusals libjpeg-turbo makes fatal', () {
    List<int> scanToEnd([List<(int, int)> components = const [(1, 0)]]) => [
      ...sos(components),
      ...entropy('00'),
      ...eoi,
    ];

    for (final (name, refused, accepted) in [
      (
        'a scan using an undefined table (JERR_NO_QUANT_TABLE)',
        jpeg([soi, sof(), tables(), scanToEnd()]),
        jpeg([soi, dqt(), sof(), tables(), scanToEnd()]),
      ),
      (
        'a scan using table 1 with only table 0 (JERR_NO_QUANT_TABLE)',
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x11, 1)]),
          tables(),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(id: 1),
          sof(components: const [(1, 0x11, 1)]),
          tables(),
          scanToEnd(),
        ]),
      ),
      (
        'a quantization selector above 3',
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x11, 4)]),
          tables(),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(id: 3),
          sof(components: const [(1, 0x11, 3)]),
          tables(),
          scanToEnd(),
        ]),
      ),
      (
        'a horizontal sampling factor of 0 (JERR_BAD_SAMPLING)',
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x01, 0)]),
          tables(),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x41, 0)]),
          tables(),
          scanToEnd(),
        ]),
      ),
      (
        'a vertical sampling factor of 0 (JERR_BAD_SAMPLING)',
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x10, 0)]),
          tables(),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x14, 0)]),
          tables(),
          scanToEnd(),
        ]),
      ),
      (
        'a horizontal sampling factor of 5 (JERR_BAD_SAMPLING)',
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x51, 0)]),
          tables(),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x41, 0)]),
          tables(),
          scanToEnd(),
        ]),
      ),
      (
        'a vertical sampling factor of 5 (JERR_BAD_SAMPLING)',
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x15, 0)]),
          tables(),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(components: const [(1, 0x14, 0)]),
          tables(),
          scanToEnd(),
        ]),
      ),
      (
        'a DQT identifier above 3 (JERR_DQT_INDEX)',
        jpeg([soi, dqt(), dqt(id: 4), sof(), tables(), scanToEnd()]),
        jpeg([soi, dqt(), dqt(id: 3), sof(), tables(), scanToEnd()]),
      ),
      (
        'a DHT class above 1 (JERR_DHT_INDEX)',
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          dht(2, 0, [1], [0]),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          dht(1, 0, [1], [0]),
          scanToEnd(),
        ]),
      ),
      (
        'a DHT identifier above 3 (JERR_DHT_INDEX)',
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          dht(0, 4, [1], [0]),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          dht(0, 3, [1], [0]),
          scanToEnd(),
        ]),
      ),
      (
        'a DHT table of 257 codes (JERR_BAD_HUFF_TABLE)',
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          dht(1, 1, [0, 0, 0, 0, 0, 0, 0, 0, 255, 2], List.filled(257, 1)),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          dht(1, 1, [0, 0, 0, 0, 0, 0, 0, 0, 255, 1], List.filled(256, 1)),
          scanToEnd(),
        ]),
      ),
      (
        'a second frame header (JERR_SOF_DUPLICATE)',
        jpeg([soi, dqt(), sof(), sof(), tables(), scanToEnd()]),
        jpeg([soi, dqt(), sof(), tables(), scanToEnd()]),
      ),
      (
        'a frame longer than its components (JERR_BAD_LENGTH)',
        jpeg([
          soi,
          dqt(),
          segment(0xc0, [...sof().sublist(4), 0]),
          tables(),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          segment(0xc0, sof().sublist(4)),
          tables(),
          scanToEnd(),
        ]),
      ),
      (
        'a scan before the frame (JERR_SOS_NO_SOF)',
        jpeg([soi, dqt(), tables(), scanToEnd(), sof()]),
        jpeg([soi, dqt(), sof(), tables(), scanToEnd()]),
      ),
      (
        'a scan of no components (JERR_BAD_LENGTH)',
        jpeg([soi, dqt(), sof(), tables(), sos(const []), scanToEnd()]),
        jpeg([soi, dqt(), sof(), tables(), scanToEnd()]),
      ),
      (
        'a scan of five components (JERR_BAD_LENGTH)',
        jpeg([
          soi,
          dqt(),
          sof(components: _three),
          tables(),
          scanToEnd(const [(1, 0), (2, 0), (3, 0), (4, 0), (5, 0)]),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(components: _three),
          tables(),
          ...[
            for (final id in [1, 2, 3])
              [
                ...sos([(id, 0)]),
                ...entropy('00'),
              ],
          ],
          eoi,
        ]),
      ),
      (
        'a scan naming a component the frame lacks '
            '(JERR_BAD_COMPONENT_ID)',
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          scanToEnd(const [(2, 0)]),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(components: const [(2, 0x11, 0)]),
          tables(),
          scanToEnd(const [(2, 0)]),
        ]),
      ),
      (
        'a DRI segment of length 5 (JERR_BAD_LENGTH)',
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          segment(0xdd, [0, 0, 0]),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          segment(0xdd, [0, 0]),
          scanToEnd(),
        ]),
      ),
      (
        'a DRI segment of length 3 (JERR_BAD_LENGTH)',
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          segment(0xdd, [0]),
          scanToEnd(),
        ]),
        jpeg([
          soi,
          dqt(),
          sof(),
          tables(),
          segment(0xdd, [0, 0]),
          scanToEnd(),
        ]),
      ),
    ]) {
      test(name, () {
        expect(isDecodableJpeg(accepted), isTrue);
        expect(isDecodableJpeg(refused), isFalse);
      });
    }
  });
}
