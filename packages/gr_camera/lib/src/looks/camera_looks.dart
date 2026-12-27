import 'package:flutter/foundation.dart';
import 'package:gr_camera/src/camera_features.dart';
import 'package:gr_camera/src/environment.dart';
import 'package:gr_camera/src/looks/look.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// The longest name a look can have, in characters of any language. It is
/// also the camera's own limit for a slot name, in single-byte characters:
/// GR WORLD's name editor stops at 32 (code 0x960724), and the camera leaves
/// a write of more than 32 bytes unanswered
/// (research/protocol/image-control.md §1, §2).
const lookNameMaxLength = 32;

/// The name the camera gets for a look on [base] that is called [name] on
/// the phone: [name] itself when it keeps to what Ricoh documents for a slot
/// name, which is up to [lookNameMaxLength] of GR WORLD's characters
/// (research/protocol/image-control.md §2). What the camera makes of any
/// other name is \[unknown\], so it is never sent one \[design\]:
///
/// - letters lose their accents, and symbols the camera does not take are
///   left out;
/// - a name with a letter or digit that has no plain form, as in Japanese or
///   Russian, becomes the English name of [base], since what is left of such
///   a name says nothing.
String cameraLookName(String name, LookBase base) {
  if (_cameraName.hasMatch(name)) return name;
  final plain = StringBuffer();
  for (final rune in name.runes) {
    final character = String.fromCharCode(rune);
    final form = _plainForm(character);
    if (form == null) return _englishName(base);
    plain.write(form);
  }
  final words = plain.toString().replaceAll(RegExp(' +'), ' ').trim();
  if (words.isEmpty) return _englishName(base);
  return words.length <= lookNameMaxLength
      ? words
      : words.substring(0, lookNameMaxLength).trimRight();
}

/// The ASCII characters GR WORLD lets a slot name have (pool 0x32898).
const _cameraCharacters = r'''[a-zA-Z0-9@#%:.,/+\\"'`~^*=()<>\[\]!?&_ -]''';
final _cameraCharacter = RegExp(_cameraCharacters);
final _cameraName = RegExp('^$_cameraCharacters{0,$lookNameMaxLength}\$');

final _space = RegExp(r'\s');
final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// [character] in characters the camera takes: empty for a symbol or a
/// combining accent to leave out, null for a letter or digit that has no
/// plain form.
String? _plainForm(String character) {
  if (_cameraCharacter.hasMatch(character)) return character;
  if (_space.hasMatch(character)) return ' ';
  final plain = _plainForms[character];
  if (plain != null) return plain;
  return _letterOrDigit.hasMatch(character) ? null : '';
}

/// The plain form of the Latin letters with accents and of the punctuation
/// that phones type in place of ASCII's.
final Map<String, String> _plainForms = {
  for (final MapEntry(key: plain, value: written) in const {
    'A': 'ÀÁÂÃÄÅĀĂĄ',
    'AE': 'Æ',
    'C': 'ÇĆĈĊČ',
    'D': 'ÐĎĐ',
    'E': 'ÈÉÊËĒĔĖĘĚ',
    'G': 'ĜĞĠĢ',
    'H': 'ĤĦ',
    'I': 'ÌÍÎÏĨĪĬĮİ',
    'IJ': 'Ĳ',
    'J': 'Ĵ',
    'K': 'Ķ',
    'L': 'ĹĻĽĿŁ',
    'N': 'ÑŃŅŇŊ',
    'O': 'ÒÓÔÕÖØŌŎŐ',
    'OE': 'Œ',
    'R': 'ŔŖŘ',
    'S': 'ŚŜŞŠȘ',
    'SS': 'ẞ',
    'T': 'ŢŤŦȚ',
    'Th': 'Þ',
    'U': 'ÙÚÛÜŨŪŬŮŰŲ',
    'W': 'Ŵ',
    'Y': 'ÝŶŸ',
    'Z': 'ŹŻŽ',
    'a': 'àáâãäåāăąª',
    'ae': 'æ',
    'c': 'çćĉċč',
    'd': 'ðďđ',
    'e': 'èéêëēĕėęě',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįı',
    'ij': 'ĳ',
    'j': 'ĵ',
    'k': 'ķĸ',
    'l': 'ĺļľŀł',
    'n': 'ñńņňŋ',
    'o': 'òóôõöøōŏőº',
    'oe': 'œ',
    'r': 'ŕŗř',
    's': 'śŝşšșſ',
    'ss': 'ß',
    't': 'ţťŧț',
    'th': 'þ',
    'u': 'ùúûüũūŭůűų',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
    "'": '‘’‚‛',
    '"': '“”„‟«»',
    '-': '‐‑‒–—―−',
    '...': '…',
  }.entries)
    for (final rune in written.runes) String.fromCharCode(rune): plain,
};

/// The base image's name in the camera's English menu
/// (research/protocol/image-control.md §5).
String _englishName(LookBase base) => switch (base) {
  LookBase.standard || LookBase.standardMono => 'Standard',
  LookBase.vivid => 'Vivid',
  LookBase.monotone => 'Monotone',
  LookBase.softMonotone => 'Soft Monotone',
  LookBase.hardMonotone => 'Hard Monotone',
  LookBase.highContrast => 'Hi-Contrast B&W',
  LookBase.positiveFilm => 'Positive Film',
  LookBase.bleachBypass => 'Bleach Bypass',
  LookBase.retro => 'Retro',
  LookBase.hdrTone || LookBase.hdrMono => 'HDR Tone',
  LookBase.negativeFilm => 'Negative Film',
  LookBase.cineYellow => 'Cinema (Yellow)',
  LookBase.cineGreen => 'Cinema (Green)',
  LookBase.crossProcess => 'Cross Processing',
  LookBase.softMono => 'Soft',
  LookBase.highContrastMono => 'High Contrast',
  LookBase.grainy => 'Grainy',
  LookBase.solid => 'Solid',
  LookBase.palette => 'Palette',
  LookBase.solarization => 'Solarized Effect',
  LookBase.pictorialist => 'Pictorialist Effect',
};

/// [CameraLooks.load] refused a look the connected camera does not offer
/// ([Look.offeredBy]). Nothing was written.
final class LookNotOffered implements Exception {
  /// A look on [base] refused by a camera of [model].
  const new({required this.base, required this.model});

  /// The look's base image; null when GR Photo does not know it.
  final LookBase? base;

  /// The connected camera's model; null when GR Photo does not know it.
  final GrModel? model;

  @override
  String toString() =>
      'LookNotOffered(base: ${base?.name}, model: ${model?.name})';
}

/// One Image Control Custom slot (C1–C3) as the camera reported it.
@immutable
final class LookSlot {
  /// Slot [number] (1–3) holding [data], decoded as [look], under [name].
  const new({
    required this.number,
    required this.name,
    required this.data,
    required this.look,
  });

  /// 1 for C1, 2 for C2, 3 for C3.
  final int number;

  /// The name the camera keeps for the slot \[inferred\]: UTF-8 with any
  /// NUL padding removed, as GR WORLD reads it (CamSvcChars.md §2).
  final String name;

  /// The slot's Image Control blob as read.
  final Uint8List data;

  /// [data] read as a look; null when it is not one.
  final Look? look;
}

/// The camera's Image Control Custom slots C1–C3 over Bluetooth, for one
/// session: reading what each holds and loading a look into one. Only
/// models with `CameraFeature.lookSlots` serve them (the slots are
/// `GrBleCatalog.imageControlSlots`). GR WORLD loads a look by writing the
/// data, then the name, then reading every slot back
/// (`/imageControlWrite`, CamSvcChars.md §7 item 4); this does the same for
/// the one slot it writes.
final class CameraLooks extends ChangeNotifier {
  new _(this._session, this._camera, this._body);

  final GrSession _session;
  final GrCameraEnvironment _camera;

  final CameraBody Function() _body;
  List<LookSlot>? _slots;
  bool _closed = false;

  /// What C1–C3 hold, in slot order; null until [readSlots] has read them
  /// on this session.
  List<LookSlot>? get slots => _slots;

  /// The Bluetooth link is up.
  bool get linked => _session.ble != null;

  /// Turns on a camera that is off, into playback so that its lens stays
  /// in; a camera that is on is left in the mode it is in, shooting or
  /// playback, because which one is the user's choice on the camera
  /// \[design\]. The slots are served by the camera's main firmware, not by
  /// the Bluetooth-only state of a camera that is off \[inferred\]
  /// (firmware-bonding.md §6), and no check of the camera's mode was found
  /// in the firmware's slot handlers (image-control.md §1); a camera in
  /// playback serving them has not been seen on hardware \[inferred\].
  /// Throws [GrSessionException].
  Future<void> wake() =>
      _session.wake(BleOperationMode.playback, keepMode: true);

  /// Reads the name and data of C1–C3 into [slots]. Throws when a read
  /// fails; does nothing without a link.
  Future<void> readSlots() async {
    final ble = _session.ble;
    if (ble == null) return;
    _camera.event('looks.read');
    final slots = [for (var n = 1; n <= 3; n++) await _read(ble, n)];
    if (_closed) return;
    _slots = slots;
    _camera.event('looks.slots', {
      for (final s in slots)
        'c${s.number}': {
          'name': s.name,
          'hex': BleBytes.toHex(s.data),
          'decoded': s.look != null,
        },
    });
    notifyListeners();
  }

  /// Loads [look] into slot [number] (1–3) under [name], or under what the
  /// camera gets for it ([cameraLookName]), then reads the slot back into
  /// [slots] and returns it. The camera may keep the look in a form of its
  /// own, so the slot read back can differ from [look].
  /// Throws [LookNotOffered], before writing anything, when the camera's
  /// model does not offer [look]'s base image; throws when a write or the
  /// read fails, or without a link ([BleException] `notConnected`).
  Future<LookSlot> load(
    int number, {
    required String name,
    required Look look,
  }) async {
    RangeError.checkValueInInterval(number, 1, 3, 'number');
    final ble = _session.ble;
    if (ble == null) {
      throw const BleException(BleErrorCode.notConnected, 'no link');
    }
    final bytes = look.toBytes();
    final camera = _body();
    final base = look.base;
    if (base == null || !look.offeredBy(camera)) {
      _camera.event('looks.refused', {
        'slot': number,
        'name': name,
        'hex': BleBytes.toHex(bytes),
        'model': camera.model?.name,
        'firmware': camera.firmware,
        'reason': base == null
            ? 'base ${look.unknownBaseNumber} unknown'
            : '${base.name} not offered by this camera',
      });
      throw LookNotOffered(base: base, model: camera.model);
    }
    final cameraName = cameraLookName(name, base);
    _camera.event('looks.load', {
      'slot': number,
      'name': cameraName,
      if (cameraName != name) 'nameOnPhone': name,
      'hex': BleBytes.toHex(bytes),
    });
    await ble.writeImageControlData(number, look.blob);
    await ble.writeImageControlName(number, cameraName);
    final slot = await _read(ble, number);
    _camera.event('looks.loaded', {
      'slot': number,
      'sameData': listEquals(slot.data, bytes),
      'sameName': slot.name == cameraName,
    });
    final slots = _slots;
    if (!_closed && slots != null) {
      _slots = [
        for (final s in slots)
          if (s.number == number) slot else s,
      ];
      notifyListeners();
    }
    return slot;
  }

  static Future<LookSlot> _read(GrBleClient ble, int number) async {
    final read = await ble.readImageControl(number);
    final data = read.data.raw;
    return LookSlot(
      number: number,
      name: (read.name.value ?? '').replaceAll('\u0000', ''),
      data: Uint8List.fromList(data),
      look: switch (read.data.value) {
        final blob? => lookOf(blob),
        null => null,
      },
    );
  }

  void _close() => _closed = true;
}

/// Creates the looks of [session], judging what the camera offers by
/// [body]. Used by `CameraSession` only.
CameraLooks createCameraLooks(
  GrSession session,
  GrCameraEnvironment camera, {
  required CameraBody Function() body,
}) => CameraLooks._(session, camera, body);

/// What `CameraSession` does to its looks. Not exported.
extension CameraLooksInternals on CameraLooks {
  /// The session ended: stops notifying.
  void close() => _close();
}
