/// Exact response bodies, independent of HTTP, media storage and camera state.
/// Sources: research/protocol/gr2-http-api.md §3–11; `WebOut.c`,
/// `ControlCamera.c`, `ControlMedia.c`, and retained ARM oracle outputs.
library;

import 'package:gr2_emulator/src/wire/c_text.dart';
import 'package:gr2_emulator/src/wire/exposure_values.dart';
import 'package:gr2_emulator/src/wire/json_writer.dart';
import 'package:gr2_emulator/src/wire/parameters.dart';
import 'package:gr2_emulator/src/wire/routes.dart';
import 'package:gr2_emulator/src/wire/tables.dart';
import 'package:gr2_emulator/src/wire/wire_options.dart';

/// A value snapshot of all inputs used by property and ping writers.
/// Missing numeric properties throw rather than inventing successful state.
final class WireSnapshot {
  /// Copies numeric properties and MAC bytes; strings are Latin-1 byte strings.
  new({
    required Map<int, int> properties,
    required this.model,
    required this.firmwareVersion,
    required List<int> macAddress,
    required this.serialNumber,
    required this.ssid,
    required this.key,
    required this.channel,
    required this.datetime,
    required this.captured,
  }) : properties = Map.unmodifiable(properties),
       macAddress = List.unmodifiable(macAddress);

  /// Firmware property IDs to raw 32-bit property values.
  final Map<int, int> properties;

  /// Model C string, normally `GR II`.
  final String model;

  /// Full APP_VERSION word; its top 16 bits form the web version.
  final int firmwareVersion;

  /// Six MAC bytes.
  final List<int> macAddress;

  /// Packed BCD serial word, not a decimal integer.
  final int serialNumber;

  /// Wi-Fi SSID.
  final String ssid;

  /// Wi-Fi key; the builder reproduces its 63-byte defect.
  final String key;

  /// Wi-Fi channel number.
  final int channel;

  /// Camera RTC text without timezone or normalization.
  final String datetime;

  /// WebAPI captured flag.
  final bool captured;

  /// Requires a numeric property, interpreting it as a signed word.
  int property(int id) {
    final value = properties[id];
    if (value == null) {
      throw StateError('Missing wire property 0x${id.toRadixString(16)}');
    }
    return value.toSigned(32);
  }
}

/// All props/status/constants/params/variables variants, in firmware block
/// order (`FUN_a02be246`). Lens constants intentionally contribute no members.
String propsReply(int mask, WireSnapshot snapshot) {
  if (mask & ~0x8777 != 0) throw ArgumentError.value(mask, 'mask');
  final out = WireJsonObject.ok();
  final p = snapshot.property;
  if (mask & PropsBlock.cameraConstants != 0) {
    for (final entry in <String, List<String>>{
      'resoList': resoTable.names,
      'shootModeList': shootModeTable.names,
      'WBModeList': wbModeTable.names,
      'meteringModeList': meteringModeTable.names,
      'effectList': effectTable.names,
      'exposureModeList': exposureModeTable.names,
      'stillSizeList': stillSizeTable.names,
      'movieSizeList': movieSizeTable.names,
    }.entries) {
      out.addArray(entry.key, WireJsonArray.ofStrings(entry.value));
    }
  }
  if (mask & PropsBlock.deviceConstants != 0) {
    if (snapshot.macAddress.length != 6) {
      throw ArgumentError('MAC must contain six bytes');
    }
    final version = ((snapshot.firmwareVersion >> 16) & 0xffff)
        .toRadixString(16)
        .toUpperCase()
        .padLeft(4, '0');
    out
      ..addString('model', snapshot.model)
      ..addString(
        'firmwareVersion',
        '${version.substring(0, 2)}.${version.substring(2)}',
      )
      ..addString(
        'macAddress',
        snapshot.macAddress
            .map((v) => (v & 255).toRadixString(16).padLeft(2, '0'))
            .join(':'),
      )
      ..addString(
        'serialNo',
        String.fromCharCodes([
          for (var shift = 28; shift >= 0; shift -= 4)
            ((snapshot.serialNumber >> shift) & 15) + 48,
        ]),
      )
      ..addArray('channelList', WireJsonArray.ofInts(channelList));
  }
  if (mask & PropsBlock.cameraStatus != 0) {
    final mode = p(5);
    out
      ..addArray(
        'avList',
        WireJsonArray.ofStrings(avListTexts(shootingMode: mode)),
      )
      ..addArray(
        'tvList',
        WireJsonArray.ofStrings(tvListTexts(shootingMode: mode)),
      )
      ..addArray(
        'svList',
        WireJsonArray.ofStrings(svListTexts(shootingMode: mode)),
      )
      ..addArray('xvList', WireJsonArray.ofStrings(xvListTexts()))
      ..addArray('flashxvList', WireJsonArray.ofStrings(flashxvListTexts()))
      ..addString('state', p(0x2d2) == 0 ? 'idle' : 'busy');
  }
  if (mask & PropsBlock.lensStatus != 0) {
    final locked = p(0x2a7) == 1;
    out
      ..addBool('focused', value: locked && p(0x2a9) == 0)
      ..addBool('focusLocked', value: locked);
  }
  if (mask & PropsBlock.deviceStatus != 0) {
    // The writer tests only the low byte of PROPID_MEDIA.
    final equipped = p(0x2d3) & 0xff == 2;
    final remaining = p(0x2d9);
    final format = storageFormatName(p(0x1e));
    final card = WireJsonObject()
      ..addString('name', 'sd1')
      ..addBool('equipped', value: equipped)
      ..addBool('writable', value: equipped && p(0x2d6) != 1)
      ..addBool('available', value: equipped && p(0x2d5) == 1)
      ..addString('format', format)
      ..addInt('remain', equipped ? remaining : 0);
    final internal = WireJsonObject()
      ..addString('name', 'in')
      ..addBool('equipped', value: true)
      ..addBool('writable', value: true)
      ..addBool('available', value: true)
      ..addString('format', format)
      ..addInt('remain', equipped ? 0 : remaining);
    out
      ..addInt('battery', batteryPercent(p(0x24a)))
      ..addArray(
        'storages',
        WireJsonArray()
          ..addObject(card)
          ..addObject(internal),
      );
  }
  if (mask & PropsBlock.cameraParams != 0) {
    final mode = p(5);
    final locked = p(0x2a7) == 1;
    final shifted = p(0x2b6) != 0;
    out
      ..addString(
        'av',
        avParameterText(
          shootingMode: mode,
          locked: locked,
          programShift: shifted,
          av: p(0x17),
          avEval: p(0x2ad),
        ),
      )
      ..addString(
        'tv',
        tvParameterText(
          shootingMode: mode,
          locked: locked,
          programShift: shifted,
          tv: p(0x16),
          tvEval: p(0x2ac),
        ),
      )
      ..addString('sv', svText(p(0x110)))
      ..addString('xv', xvText(p(0xfd)))
      ..addString('flashxv', xvText(p(0xf3)))
      ..addString(
        'shootMode',
        shootModeName(
          shootingMode: mode,
          contMode: p(0xf7),
          shootingSequence: p(0x2bf),
        ),
      )
      ..addString('WBMode', wbModeTable.nameOf(p(0xfe)))
      ..addString('exposureMode', exposureModeTable.nameOf(mode))
      ..addString('meteringMode', meteringModeTable.nameOf(p(0x2a)))
      ..addString('effect', effectTable.nameOf(p(0x2d)))
      ..addString('stillSize', stillSizeTable.nameOf(p(0x1e), p(0x1d)))
      ..addString('movieSize', movieSizeTable.nameOf(p(0x23), p(0x22)));
  }
  if (mask & PropsBlock.lensParams != 0) {
    out
      ..addString('focusMode', focusModeName(p(0x26)))
      ..addString('AFMode', afModeName(p(0x26)));
  }
  if (mask & PropsBlock.deviceParams != 0) {
    out
      ..addString('ssid', snapshot.ssid)
      ..addString('key', snapshot.key)
      ..addInt('channel', snapshot.channel)
      ..addString('datetime', snapshot.datetime);
  }
  if (mask & PropsBlock.captured != 0) {
    out.addBool('captured', value: snapshot.captured);
  }
  return out.serialize();
}

/// The four fixed response bodies the emulator sends (`FUN_a02bcaee`),
/// each with final bare LF. The firmware's builder also has 404 and 500
/// bodies, which no route sends (research/protocol/gr2-http-api.md §3.4).
/// Other status codes are API errors, not successful defaults.
String fixedReply(int code) {
  final message = switch (code) {
    200 => 'OK',
    400 => 'Bad Request',
    406 => 'Not Acceptable',
    412 => 'Precondition Failed',
    _ => throw ArgumentError.value(code, 'code'),
  };
  return '{"errCode": $code,"errMsg": "$message"}\n';
}

/// GET ping body (`FUN_a02beefe`) as the emulator sends it for every
/// `info` value: `datetime` only. The firmware adds the last-error text for
/// every `info` of 1 or more and the monitor statistics for 2 or more; GR
/// Photo sends no `info`, so neither is modelled \[design\]
/// (research/protocol/gr2-http-api.md §11.1).
String pingReply(WireSnapshot snapshot) =>
    (WireJsonObject.ok()..addString('datetime', snapshot.datetime)).serialize();

/// Exact change line by firmware code (`FUN_a02bcc08`): 0 storage, 1 battery,
/// 3–6 orientations 1/6/3/8, 7–10 TT/TF/FT/FF focus flags. Code 2, the
/// heartbeat line, is never sent \[design\] (research/protocol/gr2-http-api.md
/// §10).
String changeLine(int code) {
  const head = '{"errCode": 200,"errMsg": "OK"';
  if (code == 0 || code == 1) {
    return '$head,"changed": "${code == 0 ? 'storage' : 'battery'}"}\n';
  }
  if (code >= 3 && code <= 6) {
    final orientation = const [1, 6, 3, 8][code - 3];
    return '$head,"changed": "orientation","ori": $orientation}\n';
  }
  if (code >= 7 && code <= 10) {
    final focused = code == 7 || code == 8;
    final locked = code == 7 || code == 9;
    return '$head,"changed": "camera", "focused": $focused, '
        '"focusLocked": $locked}\n';
  }
  throw ArgumentError.value(code, 'code');
}

/// API discovery deliberately preserves the trailing comma and omits route
/// 51 (`POST /_gr/shell`), as the firmware's list does.
String apisReply() {
  final out = StringBuffer('{\n"errCode": 200,\n"errMsg": "OK",\n"apis":\n[\n');
  for (final route in wireRoutes) {
    if (route.id == 51) continue;
    final names = parameterNames(route);
    final params = names.isEmpty ? '' : ' ${names.join(',')}';
    out.write('"${route.method} ${route.path}$params",\n');
  }
  out.write(']\n}');
  return out.toString();
}

/// One database object, not one file. Images bits 1/4/16 denote JPG/DNG/MOV.
final class WirePhotoRow {
  /// All row values are supplied by the caller; no metadata is fabricated.
  const new({
    required this.directory,
    required this.suffix,
    required this.prefix,
    required this.number,
    required this.images,
  });

  /// Directory number, formatted with at least three digits.
  final int directory;

  /// Directory suffix, such as RICOH.
  final String suffix;

  /// File prefix, such as R001.
  final String prefix;

  /// File number, formatted with at least four digits.
  final int number;

  /// Firmware image-type mask.
  final int images;
}

/// Writes selected rows in caller order, grouping consecutive directory
/// numbers (`FUN_a02bd1d2`, `FUN_a02be0c0`). Every row on a medium has at
/// least one file, so a row that is neither JPEG nor DNG is a movie.
String photosReply(Iterable<WirePhotoRow> rows) {
  final out = StringBuffer('{\n"errCode": 200,\n"errMsg": "OK",\n"dirs":\n[\n');
  int? previous;
  for (final row in rows) {
    if (previous != row.directory) {
      if (previous != null) out.write(']\n},\n');
      out.write(
        '{\n"name":"${cZeroPadded(row.directory, 3)}${cString(row.suffix)}",\n'
        '"files":[',
      );
    } else {
      out.write(',');
    }
    final extensions = row.images & 5 == 5
        ? const ['JPG', 'DNG']
        : row.images & 1 != 0
        ? const ['JPG']
        : row.images & 4 != 0
        ? const ['DNG']
        : const ['MOV'];
    for (var i = 0; i < extensions.length; i++) {
      if (i != 0) out.write(',');
      final number = cZeroPadded(row.number & 0xffff, 4);
      final name = '${cString(row.prefix)}$number.${extensions[i]}';
      out.write('"$name"');
    }
    previous = row.directory;
  }
  if (previous != null) out.write(']\n}\n');
  out.write(']\n}');
  return out.toString();
}

/// Fully interpreted photo metadata values. Movies emit only identity fields.
final class WirePhotoInfo {
  /// Values come from the file loader, not current camera properties.
  const new({
    required this.directory,
    required this.file,
    required this.movie,
    required this.av,
    required this.sv,
    required this.shutterNumber,
    required this.xv,
    required this.orientation,
    required this.aspectRatio,
    required this.cameraModel,
    required this.latlng,
    required this.datetime,
  });

  /// Eight-character directory name.
  final String directory;

  /// Twelve-character file name.
  final String file;

  /// Whether the selected file is a movie.
  final bool movie;

  /// Aperture with one decimal (even F16.0).
  final String av;

  /// Numeric ISO text.
  final String sv;

  /// Positive ten-times denominator or negative ten-times seconds.
  final int shutterNumber;

  /// Compensation text without a plus sign.
  final String xv;

  /// EXIF orientation number.
  final int orientation;

  /// Aspect ratio name or empty for a zero dimension.
  final String aspectRatio;

  /// Model string read from the file.
  final String cameraModel;

  /// Six-decimal coordinate pair or empty for absent GPS.
  final String latlng;

  /// File capture timestamp.
  final String datetime;
}

/// Photo info with builder formatting and no final LF (`FUN_a02bd418`).
String infoReply(
  WirePhotoInfo info, {
  WireOptions options = const WireOptions(),
}) {
  final out = WireJsonObject.ok()
    ..addBool('captured', value: true)
    ..addString('dir', info.directory)
    ..addString('file', info.file);
  if (!info.movie) {
    out
      ..addString('av', info.av)
      ..addString('sv', info.sv)
      ..addString('tv', infoTvText(info.shutterNumber, options: options))
      ..addString('xv', info.xv)
      ..addInt('orientation', info.orientation)
      ..addString('aspectRatio', info.aspectRatio)
      ..addString('cameraModel', info.cameraModel)
      ..addString('latlng', info.latlng)
      ..addString('datetime', info.datetime);
  }
  return out.serialize();
}

/// `/info`'s distinct signed shutter fraction (`FUN_a02bd418`).
String infoTvText(int number, {WireOptions options = const WireOptions()}) {
  final n = number.toSigned(32);
  if (n > 0) return n % 10 == 0 ? '1.${n ~/ 10}' : '10.$n';
  final signed = options.infoTvKeepsMinusSign ? n : -n;
  return signed % 10 == 0 ? '${signed ~/ 10}.1' : '$signed.10';
}
