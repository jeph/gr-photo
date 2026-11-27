import 'dart:async';
import 'dart:convert';

/// A property of the camera's shared property database, under the
/// firmware's own id and name (name table `0xa0121c6c`, `propnames.json`).
///
/// [tableDefault] is the value in the firmware's definition table
/// (`0xa0122a7c`, 8 bytes per property: default, change message) and
/// [changeMessage] the message that table posts when the value changes.
/// The emulator keeps [changeMessage] only where it acts on the message
/// (`0x201`, `0x208`, `0x20e`) \[design\]; the other entries of the table
/// are left out.
/// Every value is one signed 32-bit slot; text and byte properties take
/// [slots] consecutive ids, four bytes per slot (`FUN_a00e100e`).
enum Gr2Property {
  /// What the camera is doing: [SystemMode].
  systemMode(0x000, 'PROPID_SYSTEM_MODE'),

  /// The exposure mode of the mode dial: [ShootingMode].
  shootingMode(0x005, 'PROPID_SHOOTING_MODE'),

  /// Stored shutter speed in 1/48 EV steps (288 = 1/60 s), or [TvValue].
  /// Evaluated reads apply mode, B/T eligibility and numeric exposure bounds.
  tv(0x016, 'PROPID_TV', tableDefault: 0x120),

  /// Aperture setting in 1/48 EV steps (144 = f/2.8, 16 per 1/3 stop).
  /// Evaluated reads give the setting in AV, TAV and M, clamped to the
  /// aperture table (144 to 384), and `AV_AUTO` 10000101 in every other
  /// mode (`FUN_a00dc908`).
  av(0x017, 'PROPID_AV', tableDefault: 0x90),

  /// Flash mode; 0 and 6 are off. Evaluated reads are 0 while the flash
  /// is down (`FUN_a00db25e`).
  flash(0x019, 'PROPID_FLASH', tableDefault: 2),

  /// Self-timer: 0 off, 1 = 10 s, 2 = 2 s, 3 = custom
  /// (`JOBID_SELF_TIMER_START`, `FUN_a00ea7c6`). Evaluated reads are 0
  /// outside single drive, with B or T eligible and in movie mode
  /// (`FUN_a00dbe5c`).
  selfTimer(0x01a, 'PROPID_SELFTIMER'),

  /// Aspect ratio of stills: [PictAspect].
  pictAspect(
    0x01d,
    'PROPID_PICT_ASPECT',
    tableDefault: 2,
    changeMessage: 0x201,
  ),

  /// Still size and file format: [PictSize].
  pictSize(0x01e, 'PROPID_PICT_SIZE', tableDefault: 2, changeMessage: 0x201),

  /// Movie frame size, `height << 16 | width`.
  movieSize(
    0x022,
    'PROPID_MOVIE_SIZE',
    tableDefault: 0x4380780,
    changeMessage: 0x201,
  ),

  /// Movie frame rate index: 0 = 60p, 1 = 50p, 2 = 30p, 3 = 25p, 4 = 24p.
  frameRate(0x023, 'PROPID_FRAME_RATE', tableDefault: 2, changeMessage: 0x201),

  /// Focus mode: [FocusSetting].
  focus(0x026, 'PROPID_FOCUS', tableDefault: 2),

  /// Metering: 0 multi, 1 centre, 2 spot.
  expMetering(0x02a, 'PROPID_EXP_METERING'),

  /// Effect index written by `PUT /v1/params/camera` `effect`
  /// (`research/protocol/gr2-http-api.md` §7.1).
  effect(0x02b, 'PROPID_EFFECT', changeMessage: 0x201),

  /// Image setting index written by the same `effect` parameter.
  imageSettings(0x02c, 'PROPID_IMAGE_SETTINGS', changeMessage: 0x201),

  /// The value `effect` is read back from, 0 to 20 (`effectList`).
  colorMode(0x02d, 'PROPID_COLOR_MODE'),

  /// Flash compensation in the unit of [expComp].
  flashExpDelta(0x0f3, 'PROPID_FLASH_EXP_DELTA'),

  /// Drive mode: [ContMode].
  contMode(0x0f7, 'PROPID_CONT_MODE', changeMessage: 0x201),

  /// Pictures of the custom self-timer (`FUN_a00ea7c6`).
  selfNumPics(0x0f9, 'PROPID_SELF_NUM_PICS', tableDefault: 2),

  /// Seconds the custom self-timer counts before each picture.
  selfIntvl(0x0fa, 'PROPID_SELF_INTVL', tableDefault: 5),

  /// Seconds part of the interval shooting period \[inferred from the
  /// name\].
  intvlShSec(0x0fb, 'PROPID_INTVL_SH_SEC', tableDefault: 1),

  /// Exposure compensation in the firmware's table unit.
  expComp(0x0fd, 'PROPID_EXP_COMP'),

  /// White balance, 0 to 13 in `WBModeList` order.
  wb(0x0fe, 'PROPID_WB', tableDefault: 1),

  /// Sensitivity in 1/48 EV steps (240 = ISO 100), or 10000401 `auto`,
  /// 10000403 `auto_hi`, 720 `off`; not the display ISO number.
  sv(0x110, 'PROPID_SV', tableDefault: 0x989811),

  /// Presence bits of the position sent over the web API: [WebGps].
  webGps(0x156, 'PROPID_WEB_GPS'),

  /// Latitude sent over the web API (`FUN_a02b694c`), packed as
  /// `FUN_a02b68c2` does: the sign in bit 31, whole degrees in bits 23 to
  /// 30, whole minutes in bits 17 to 22, whole seconds in bits 11 to 16,
  /// and the seconds times 1000 cut to ten bits in the low ten bits.
  webGpsLatitude(0x157, 'PROPID_WEB_GPS_LATITUDE'),

  /// Longitude sent over the web API, packed the same way
  /// (`FUN_a02b6954`).
  webGpsLongitude(0x158, 'PROPID_WEB_GPS_LONGITUDE'),

  /// The user's wish for Wi-Fi, 0 or 1
  /// (`research/protocol/gr2-connection.md` §3.1).
  wifi(0x1e8, 'PROPID_WIFI', changeMessage: 0x208),

  /// Network name: 9 four-byte slots; the web API stores up to 32 bytes.
  wifiSsid(0x1e9, 'PROPID_WIFI_SSID', slots: 9, changeMessage: 0x208),

  /// Passphrase: 17 four-byte slots; the web API stores up to 63 bytes.
  wifiPassword(0x1f2, 'PROPID_WIFI_PASSWORD', slots: 17, changeMessage: 0x208),

  /// Channel, 0 (automatic) to 11 through the web API.
  wifiChannel(
    0x203,
    'PROPID_WIFI_CHANNEL',
    tableDefault: 1,
    changeMessage: 0x208,
  ),

  /// Firmware version; the top 16 bits print as `firmwareVersion`.
  appVersion(0x234, 'PROPID_APP_VERSION', tableDefault: -1),

  /// Serial number, eight BCD digits.
  serialNumber(0x244, 'PROPID_SERIAL_NUMBER'),

  /// Battery level: 0, 1, 2, anything else is full
  /// (`research/protocol/gr2-http-api.md` §5.3).
  batteryLevel(0x24a, 'PROPID_BATTERY_LEVEL', tableDefault: 3),

  /// How the body is held: [Orientation].
  orientation(0x24e, 'PROPID_ORIENTATION', tableDefault: 1),

  /// 1 while the flash is up; 0, the table default, makes the evaluated
  /// flash and flash compensation 0 (`FUN_a00db25e`).
  popupStatus(0x250, 'PROPID_POPUP_STATUS'),

  /// The access point's MAC address, 6 bytes.
  wifiMacAddress(0x25e, 'PROPID_WIFI_MAC_ADDRESS', slots: 2),

  /// The origin `Access-Control-Allow-Origin` may name, 256 bytes.
  webAllowOrigin(0x263, 'PROPID_WEB_ALLOW_ORIGIN', slots: 64),

  /// 1 while exposure and focus are locked; `focusLocked` of the web
  /// API (`research/protocol/gr2-http-api.md` §5.3). Its descriptor carries
  /// message `0x20e`; the ordinary setter posts or accumulates it only
  /// when the value changes. The backend maps it to `FUN_a02979da` case
  /// 0x53, which posts `camera`. The complete routing from these writes
  /// to that backend remains untraced; the emulator's trigger is
  /// \[inferred\] (§8, §10).
  threeAStatus(0x2a7, 'PROPID_3A_STATUS', changeMessage: 0x20e),

  /// Result of the last autofocus: 0 in focus; `focused` needs 0.
  afResult(0x2a9, 'PROPID_AF_RESULT'),

  /// Shutter speed the meter chose, in the unit of [tv].
  tvEval(0x2ac, 'PROPID_TV_EVAL'),

  /// Aperture the meter chose, in the unit of [av].
  avEval(0x2ad, 'PROPID_AV_EVAL'),

  /// Program shift; non-zero shows `av` and `tv` in mode P.
  pShift(0x2b6, 'PROPID_P_SHIFT'),

  /// Touch focus point, `x | y << 16` in percent, −1 when none
  /// (`FUN_a015e9ec`).
  afTouchPos(0x2b9, 'PROPID_AF_TOUCH_POS', tableDefault: -1),

  /// Running sequence: [ShootingSequence].
  shootingSequence(0x2bf, 'PROPID_SHOOTING_SEQUENCE'),

  /// 0 idle, 1 capturing; `state` of the web API (`FUN_a00e4a8e`).
  captureStatus(0x2d2, 'PROPID_CAPTURE_STATUS'),

  /// The medium in use: [Media] (`FUN_a029b128`).
  media(0x2d3, 'PROPID_MEDIA'),

  /// 1 when the medium is usable.
  mediaValid(0x2d5, 'PROPID_MEDIA_VALID', tableDefault: 1),

  /// 1 when the card's write-protect switch is on.
  mediaProtect(0x2d6, 'PROPID_MEDIA_PROTECT'),

  /// Pictures that still fit on the medium in use.
  remainingFrame(0x2d9, 'PROPID_REMAINING_FRAME', tableDefault: -1),

  /// 1 once the DCF database of the medium is built; 0 makes the photo
  /// routes answer 406 (`research/protocol/gr2-http-api.md` §6.1;
  /// `FUN_a02979da` case 3).
  dcfReady(0x2ea, 'PROPID_DCF_READY');

  new(
    this.id,
    this.firmwareName, {
    this.tableDefault = 0,
    this.changeMessage,
    this.slots = 1,
  });

  /// The firmware's property id.
  final int id;

  /// The firmware's name, `PROPID_…`.
  final String firmwareName;

  /// Value of the first slot in the definition table.
  final int tableDefault;

  /// Message the property layer posts on a change, if any.
  final int? changeMessage;

  /// Consecutive ids the property takes.
  final int slots;

  /// The property that owns [id], counting the slots of byte
  /// properties.
  static Gr2Property? ofId(int id) {
    for (final property in values) {
      if (id >= property.id && id < property.id + property.slots) {
        return property;
      }
    }
    return null;
  }
}

/// Values of `PROPID_SYSTEM_MODE` (`SYSTEM_MODE_*` names at payload
/// `0x593992`, in order).
abstract final class SystemMode {
  /// Off, or switching off.
  static const powerOff = 2;

  /// Shooting screen.
  static const shooting = 6;

  /// Playback screen.
  static const playback = 7;

  /// `SYSTEM_MODE_MOVIE`. The capture status is 1 for as long as this
  /// mode lasts (`FUN_a00e4a8e`), so it is taken as "a movie is being
  /// recorded" \[inferred\].
  static const movie = 9;
}

/// Values of `PROPID_SHOOTING_MODE` (`SHOOTING_MODE_*` names).
abstract final class ShootingMode {
  /// Auto.
  static const auto = 1;

  /// Program.
  static const p = 2;

  /// Aperture priority.
  static const av = 3;

  /// Shutter priority.
  static const tv = 4;

  /// Shutter and aperture priority.
  static const tav = 5;

  /// Manual.
  static const m = 6;

  /// Movie.
  static const movie = 7;
}

/// Named values of `PROPID_TV` (`research/protocol/gr2-http-api.md`
/// §5.4).
abstract final class TvValue {
  /// `auto`.
  static const auto = 10000001;

  /// `B`, bulb.
  static const bulb = 10000003;

  /// `T`, time.
  static const time = 10000005;
}

/// Values of `PROPID_CONT_MODE` (`research/protocol/gr2-http-api.md`
/// §5.4).
abstract final class ContMode {
  /// One picture per release.
  static const single = 0;

  /// Continuous.
  static const continuous = 1;

  /// Interval shooting.
  static const interval = 0x10;

  /// Whether [value] is one of the `CONT_MODE_BKT_*` bracket drives
  /// (enum group 12 at `0xa05b8910`): 9 to 15 and 17 to 20.
  static bool isBracket(int value) =>
      (value >= 9 && value <= 15) || (value >= 17 && value <= 20);
}

/// Values of `PROPID_SHOOTING_SEQUENCE` (`SHOOTING_SEQ_*` names at
/// payload `0x593f02`).
abstract final class ShootingSequence {
  /// Nothing special runs.
  static const normal = 0;

  /// A self-timer counts.
  static const selfTimer = 1;

  /// Interval composite.
  static const intervalComposite = 2;

  /// Interval shooting runs.
  static const intervalShot = 3;
}

/// Values of `PROPID_PICT_SIZE` (`research/protocol/gr2-http-api.md`
/// §5.1).
abstract final class PictSize {
  /// RAW only (`D`).
  static const raw = 0;

  /// RAW and JPEG (`DJ`).
  static const rawJpeg = 1;

  /// JPEG L.
  static const large = 2;

  /// JPEG M.
  static const medium = 3;

  /// JPEG S.
  static const small = 4;

  /// JPEG XS.
  static const extraSmall = 5;
}

/// Values of `PROPID_PICT_ASPECT` (`research/protocol/gr2-http-api.md`
/// §5.1).
abstract final class PictAspect {
  /// 4:3.
  static const fourThree = 1;

  /// 3:2.
  static const threeTwo = 2;

  /// 1:1.
  static const square = 3;
}

/// Values of `PROPID_FOCUS`; `AFMode` names them
/// (`research/protocol/gr2-http-api.md` §5.5).
abstract final class FocusSetting {
  /// Manual focus.
  static const manual = 1;

  /// Multi AF.
  static const multiAuto = 2;

  /// Spot AF.
  static const spot = 3;

  /// Snap.
  static const snap = 4;

  /// Infinity.
  static const infinity = 5;

  /// Target.
  static const target = 6;

  /// Face detection; what auto exposure mode makes of every setting.
  static const faceDetect = 7;

  /// Subject tracking; refuses touch focus and zoom.
  static const tracking = 8;

  /// Pinpoint AF.
  static const pinpoint = 9;

  /// Movie AF; what movie mode makes of the automatic settings.
  static const movie = 10;
}

/// Values of `PROPID_ORIENTATION` and the EXIF number the web API shows
/// for each (`FUN_a02b5738`, `FUN_a02aa994`).
abstract final class Orientation {
  /// Level.
  static const level = 1;

  /// Shown as EXIF 6.
  static const rotated6 = 2;

  /// Shown as EXIF 3.
  static const rotated3 = 3;

  /// Shown as EXIF 8.
  static const rotated8 = 4;

  /// The EXIF orientation number of a property [value]: 2 → 6, 3 → 3,
  /// 4 → 8, anything else 1.
  static int exifOf(int value) => switch (value) {
    rotated6 => 6,
    rotated3 => 3,
    rotated8 => 8,
    _ => 1,
  };
}

/// Values of `PROPID_MEDIA` (`FUN_a029b128`: 2 when a card is detected,
/// else 1; `FUN_a029aeb0` picks drive `H:` for 2, `I:` otherwise).
abstract final class Media {
  /// Internal memory.
  static const internal = 1;

  /// SD card.
  static const card = 2;
}

/// Presence bits of `PROPID_WEB_GPS` (`research/protocol/gr2-http-api.md`
/// §7.2).
abstract final class WebGps {
  /// Latitude and longitude are set.
  static const position = 1;

  /// Degrees of a packed coordinate as the firmware's readers take it
  /// apart (`FUN_a02b699e` degrees, `FUN_a02b69a4` minutes,
  /// `FUN_a02b69aa` seconds × 1000 + the low ten bits, `FUN_a02b69bc`
  /// the sign); south and west are negative.
  static double degreesOf(int packed) {
    final value = packed & 0xffffffff;
    final degrees = (value & 0x7fffffff) >> 23;
    final minutes = (value & 0x7fffff) >> 17;
    final milliseconds = ((value & 0x1ffff) >> 11) * 1000 + (value & 0x3ff);
    final magnitude = degrees + minutes / 60 + milliseconds / 3600000;
    return value & 0x80000000 != 0 ? -magnitude : magnitude;
  }
}

/// One slot of the property database that took a new value.
final class PropertyChange {
  /// A change of slot [id] to [newValue].
  const new(this.id, this.newValue);

  /// The slot's id.
  final int id;

  /// Value now.
  final int newValue;

  /// The property the slot belongs to, when the emulator names it.
  Gr2Property? get property => Gr2Property.ofId(id);
}

/// A change message of the property layer (`FUN_a0037f10`).
final class PropertyMessage {
  /// Message [id] about slot [propertyId].
  const new(this.id, this.propertyId);

  /// The message id of the definition table, for example `0x208`
  /// (`MSGID_PROP_UI_WIFI`).
  final int id;

  /// The slot that changed, or 0 when the message was held back by a
  /// property lock and sent once at its end (`FUN_a00376be`).
  final int propertyId;
}

/// The camera's property database (`Property.c`, `SharedProperty.c`).
///
/// Values are signed 32-bit integers under the firmware's ids. A write
/// that changes a value reports it on [changes] and, when the property
/// carries one of the messages the emulator keeps (`0x201`, `0x208`,
/// `0x20e`; see [Gr2Property]) \[design\], on [messages]; inside
/// [locked] each message id is sent once, at the end, as the firmware's
/// property lock does (`FUN_a00e127a`, `FUN_a00e1286`).
class PropertyStore {
  /// A store holding the firmware table's defaults, then [initial].
  new({Map<Gr2Property, int> initial = const {}}) {
    for (final entry in initial.entries) {
      _values[entry.key.id] = entry.value.toSigned(32);
    }
  }

  final _values = <int, int>{};
  final _changes = StreamController<PropertyChange>.broadcast(sync: true);
  final _messages = StreamController<PropertyMessage>.broadcast(sync: true);
  int _lockDepth = 0;
  final _held = <int>[];

  /// Every change of a slot, delivered inside the write.
  Stream<PropertyChange> get changes => _changes.stream;

  /// The change messages the emulator keeps (`0x201`, `0x208`, `0x20e`)
  /// \[design\]; the firmware's table names more (see [Gr2Property]).
  Stream<PropertyMessage> get messages => _messages.stream;

  /// The evaluated value of [property] (its first slot).
  int get(Gr2Property property) => getEvaluated(property.id);

  /// The value the firmware's getter callback (table `0xa0124694`, row
  /// +4) makes of slot [id], for every id `/v1/props`, the change poller
  /// or the capture engine reads and the ids those getters read
  /// evaluated. Where a getter reads a dependency raw (`FUN_a00e0da6`)
  /// this reads it raw too, so no getter recurses into itself. Raw
  /// settings are unchanged; ids without a modelled getter return their
  /// stored value.
  ///
  /// Inputs that no `/v1` request and no named property can set read 0
  /// here, so their branches are left out \[design\]: the shooting
  /// context (`0x2be`), external flash (`0x2a6`), AF-C status and policy
  /// (`0x2b5`, `0x1cb`), macro (`0x18`), crop (`0x21`), auto bracket
  /// (`0xf8`), dynamic range (`0x130`), ISO step (`0x20e`) and the focus
  /// assist zoom ratio (`0x150`) (`research/protocol/gr2-http-api.md`
  /// §5).
  int getEvaluated(int id) {
    if (id == 0x02d) return _colorMode();
    final value = getRaw(id);
    return switch (id) {
      0x016 => _tv(value),
      0x017 => _av(value),
      0x019 => _flash(value),
      0x01a => _selfTimer(value),
      0x01d => _aspect(value),
      0x023 => _frameRate(value),
      0x026 => _focus(value),
      0x02a => _metering(value),
      0x02b => _effect(value),
      0x0f3 => _flashDelta(value),
      0x0f7 => _drive(value),
      0x0fd => _expComp(value),
      0x0fe => _whiteBalance(value),
      0x110 => _sensitivity(value),
      _ => value,
    };
  }

  // FUN_a00dc908. The bounds FUN_a00dc8b4 / FUN_a00dc8d0 index the AV
  // table at 0xa0114cc4 by the zoom row's first and last entry; all 17
  // rows at 0xa0115104 are (28, 0, 15), so the bounds are 144 and 384.
  int _av(int value) {
    final mode = get(Gr2Property.shootingMode);
    if (mode != ShootingMode.av &&
        mode != ShootingMode.tav &&
        mode != ShootingMode.m) {
      return 10000101; // DAT_a00dc9c8: AV_AUTO.
    }
    return value < 144 ? 144 : (value > 384 ? 384 : value);
  }

  // FUN_a00db25e reads POPUP_STATUS raw.
  int _flash(int value) {
    if (getRaw(Gr2Property.popupStatus.id) == 0) return 0;
    final mode = get(Gr2Property.shootingMode);
    if (mode == ShootingMode.movie ||
        get(Gr2Property.contMode) != 0 ||
        get(Gr2Property.focus) == FocusSetting.target) {
      return 0;
    }
    return mode == ShootingMode.auto ? 2 : value;
  }

  // FUN_a00dbe5c, through the B/T helper FUN_a00daa88.
  int _selfTimer(int value) {
    final single = get(Gr2Property.contMode) == 0 && !_bulbTimeEligible();
    if (get(Gr2Property.shootingMode) == ShootingMode.movie || !single) {
      return 0;
    }
    if (value == 3 && get(Gr2Property.focus) == FocusSetting.tracking) {
      return 0;
    }
    return value;
  }

  // FUN_a00dcd12: the effect efc_shiftCrop (colour mode 15) is 3:2.
  int _aspect(int value) =>
      get(Gr2Property.colorMode) == 15 ? PictAspect.threeTwo : value;

  // FUN_a00dc972: 60p and 50p (indexes 0 and 1) become 30p at the movie
  // sizes 640x480 (0x1e00280) and 1920x1080 (0x4380780).
  int _frameRate(int value) {
    final size = get(Gr2Property.movieSize);
    final rate = value & 0xff;
    return (size == 0x1e00280 || size == 0x4380780) && (rate == 0 || rate == 1)
        ? 2
        : value;
  }

  // FUN_a00db464 with AF-C status 0 and PROPID_AEAF_TARGET_MODE 0: the AF
  // target is never being moved here \[design\]. COLOR_MODE is evaluated
  // (research/protocol/gr2-http-api.md §5.5).
  int _focus(int value) {
    final mode = get(Gr2Property.shootingMode);
    if (mode == ShootingMode.auto) return FocusSetting.faceDetect;
    return mode == ShootingMode.movie ? _movieFocus(value) : _stillFocus(value);
  }

  // The movie branch of FUN_a00db464.
  int _movieFocus(int value) {
    if (value == FocusSetting.manual) return value;
    if (value != FocusSetting.snap && value != FocusSetting.infinity) {
      return FocusSetting.movie;
    }
    return value;
  }

  // The still branch of FUN_a00db464 (jump tables at 0xa00db4a6 and
  // 0xa00db55a), then its colour mode 20 (efc_portrait) rule.
  int _stillFocus(int value) {
    var result = value;
    final color = get(Gr2Property.colorMode);
    switch (value) {
      case FocusSetting.multiAuto:
        if (color == 15) result = FocusSetting.spot;
      case FocusSetting.tracking:
        if (color >= 7 && color <= 14 && color != 13) {
          result = FocusSetting.multiAuto;
        } else if (color == 15) {
          result = FocusSetting.spot;
        }
      case FocusSetting.movie:
        result = FocusSetting.multiAuto;
    }
    return color == 20 ? FocusSetting.faceDetect : result;
  }

  // FUN_a00db05a: multi (0) in auto and movie and with face detection or
  // tracking. Its spot rule for a moved AF target never applies here.
  int _metering(int value) {
    final mode = get(Gr2Property.shootingMode);
    final focus = get(Gr2Property.focus);
    if (mode == ShootingMode.auto ||
        mode == ShootingMode.movie ||
        focus == FocusSetting.faceDetect ||
        focus == FocusSetting.tracking) {
      return 0;
    }
    return value;
  }

  // FUN_a00db30e reads FLASH evaluated.
  int _flashDelta(int value) {
    if (get(Gr2Property.shootingMode) == ShootingMode.movie) return 0;
    final flash = get(Gr2Property.flash);
    return flash != 0 && flash != 6 ? value : 0;
  }

  // FUN_a00dafdc: 0 in M; otherwise clamped to the bounds FUN_a00da960 /
  // FUN_a00da978, ±192 (±4 EV), ±96 (±2 EV) in movie mode.
  int _expComp(int value) {
    final mode = get(Gr2Property.shootingMode);
    if (mode == ShootingMode.m) return 0;
    final limit = mode == ShootingMode.movie ? 96 : 192;
    return value > limit ? limit : (value < -limit ? -limit : value);
  }

  // FUN_a00dab40 uses evaluated dependencies, then returns a byte.
  int _colorMode() {
    final effect = get(Gr2Property.effect);
    return (effect != 0 ? effect : get(Gr2Property.imageSettings)) & 0xff;
  }

  // FUN_a00dab64: Auto suppresses effect 15, not all other effects.
  int _effect(int value) {
    final mode = get(Gr2Property.shootingMode);
    if (mode == ShootingMode.auto && value == 15) return 0;
    if (mode == ShootingMode.movie &&
        (value == 7 ||
            value == 12 ||
            value == 13 ||
            value == 15 ||
            value == 16 ||
            value == 17 ||
            value == 19)) {
      return 0;
    }
    return value;
  }

  // FUN_a00daef6 uses evaluated COLOR_MODE.
  int _drive(int value) {
    final color = get(Gr2Property.colorMode);
    if (get(Gr2Property.shootingMode) == ShootingMode.movie ||
        color == 7 ||
        color == 12 ||
        color == 16 ||
        color == 17 ||
        color == 19) {
      return 0;
    }
    return value;
  }

  // FUN_a00daa88 deliberately reads raw TV: evaluated TV depends on this.
  bool _bulbTimeEligible() {
    final tv = getRaw(Gr2Property.tv.id);
    return get(Gr2Property.shootingMode) == ShootingMode.m &&
        (tv == TvValue.bulb || tv == TvValue.time) &&
        get(Gr2Property.contMode) == 0;
  }

  // FUN_a00dc826. In non-manual-TV modes the getter returns AUTO, not raw TV.
  int _tv(int value) {
    if (_bulbTimeEligible()) return value;
    final mode = get(Gr2Property.shootingMode);
    if (mode != ShootingMode.tv &&
        mode != ShootingMode.tav &&
        mode != ShootingMode.m) {
      return TvValue.auto;
    }
    final lower = _tvLowerBound(mode);
    final raw = getRaw(Gr2Property.tv.id);
    if (raw == TvValue.bulb || raw == TvValue.time || value < lower) {
      return lower;
    }
    final upper = _tvUpperBound(mode);
    return value > upper ? upper : value;
  }

  // FUN_a00dc7c6 / FUN_a00df1e0 / FUN_a00df036 / FUN_a00f1cae.
  // The descending TV table at 0xa011516c contains both exact endpoints:
  // -144 for mode byte 2..5, otherwise -400 (literal at 0xa00f1ce0).
  // SV is evaluated, so M/AUTO is ISO 100 (240), not the AUTO sentinel.
  int _tvLowerBound(int mode) {
    final modeByte = mode & 0xff;
    final bound = modeByte >= 2 && modeByte <= 5 ? -144 : -400;
    if (get(Gr2Property.sv) >= 481) {
      return bound < -239 ? -240 : bound;
    }
    return bound;
  }

  // FUN_a00dc7aa / FUN_a00df036. All 17 zoom rows at 0xa0115104
  // are (28, 0, 15), and all AV rows at 0xa0114cc4 are 144..384 by 16.
  // The search visits indices 0..14; unmatched raw AV uses index 15.
  // 0xa011524c maps indices 0..3 to 544, 4..5 to 560, 6..15 to 576;
  // each is an exact entry in the descending TV table at 0xa011516c.
  int _tvUpperBound(int mode) {
    final av =
        mode == ShootingMode.av ||
            mode == ShootingMode.tav ||
            mode == ShootingMode.m
        ? getRaw(Gr2Property.av.id)
        : 10000101; // DAT_a00df2a4: AV_AUTO.
    if (av < 144 || av > 368 || (av - 144) % 16 != 0) return 576;
    final index = (av - 144) ~/ 16;
    return index < 4 ? 544 : (index < 6 ? 560 : 576);
  }

  // FUN_a00dc1bc with whole-stop ISO steps, no dynamic range and no ISO
  // bracket. The TV lower bound reads it, not just the ISO display.
  int _sensitivity(int raw) {
    var value = raw;
    const auto = 10000401;
    const autoHi = 10000403;
    final mode = get(Gr2Property.shootingMode) & 0xff;
    if (mode == ShootingMode.auto) return autoHi;
    if (mode == ShootingMode.movie) return auto;
    if (mode == ShootingMode.tav) {
      value = value == autoHi ? autoHi : auto;
    } else if (mode == ShootingMode.m && (value == auto || value == autoHi)) {
      value = 240;
    }
    if ((value & 15) == 0 && value >= 240 && value < 624) {
      value = 240 + (value - 240) ~/ 48 * 48;
    }
    return value;
  }

  // FUN_a00dc374 with no auto bracket and AF-C status 0.
  int _whiteBalance(int value) {
    final mode = get(Gr2Property.shootingMode);
    final intelligent =
        get(Gr2Property.contMode) == 0 && mode != ShootingMode.movie;
    if (!intelligent) {
      return mode == ShootingMode.auto || value == 1 ? 0 : value;
    }
    return mode == ShootingMode.auto ? 1 : value;
  }

  /// The value of slot [id]; a slot never written reads its table
  /// default, 0 for ids the emulator does not name.
  int getRaw(int id) {
    final value = _values[id];
    if (value != null) return value;
    final property = Gr2Property.ofId(id);
    return property != null && property.id == id ? property.tableDefault : 0;
  }

  /// Writes [property]; reports only a value that differs
  /// (`FUN_a00e0c94` → `FUN_a003759e`).
  void set(Gr2Property property, int value) => setRaw(property.id, value);

  /// Writes slot [id] as [set] does.
  void setRaw(int id, int value) {
    final next = value.toSigned(32);
    final previous = getRaw(id);
    _values[id] = next;
    if (previous == next) return;
    _emit(PropertyChange(id, next));
    final message = Gr2Property.ofId(id)?.changeMessage;
    if (message == null) return;
    if (_lockDepth == 0) {
      _emit(PropertyMessage(message, id));
    } else if (!_held.contains(message)) {
      _held.add(message);
    }
  }

  /// The bytes of a multi-slot [property]: four per slot, first byte in
  /// the top bits (the CPU is big-endian; `FUN_a00e100e`).
  List<int> getBytes(Gr2Property property) => [
    for (var slot = 0; slot < property.slots; slot++)
      for (var shift = 24; shift >= 0; shift -= 8)
        (getRaw(property.id + slot) >> shift) & 0xff,
  ];

  /// Writes [bytes] into the slots of [property], zero-filled, each slot
  /// through the ordinary setter as `FUN_a00e100e` does.
  void setBytes(Gr2Property property, List<int> bytes) {
    final capacity = property.slots * 4;
    if (bytes.length > capacity) {
      throw ArgumentError.value(bytes.length, 'bytes', 'over $capacity');
    }
    locked(() {
      for (var slot = 0; slot < property.slots; slot++) {
        var word = 0;
        for (var index = 0; index < 4; index++) {
          final offset = slot * 4 + index;
          word = word << 8 | (offset < bytes.length ? bytes[offset] : 0);
        }
        setRaw(property.id + slot, word);
      }
    });
  }

  /// The text of a multi-slot [property] up to its first NUL.
  String getString(Gr2Property property) {
    final bytes = getBytes(property);
    final end = bytes.indexOf(0);
    return latin1.decode(end < 0 ? bytes : bytes.sublist(0, end));
  }

  /// Writes [text] with a closing NUL into [property].
  void setString(Gr2Property property, String text) {
    final bytes = latin1.encode(text);
    if (bytes.length >= property.slots * 4) {
      throw ArgumentError.value(text, 'text', 'too long');
    }
    setBytes(property, bytes);
  }

  /// Runs [body] under the property lock: change messages are held and
  /// each id is sent once when the outermost lock ends.
  T locked<T>(T Function() body) {
    _lockDepth++;
    try {
      return body();
    } finally {
      _lockDepth--;
      if (_lockDepth == 0 && _held.isNotEmpty) {
        final held = List.of(_held);
        _held.clear();
        for (final id in held) {
          _emit(PropertyMessage(id, 0));
        }
      }
    }
  }

  /// Closes the streams.
  Future<void> dispose() async {
    await _changes.close();
    await _messages.close();
  }

  // Task handlers may write derived properties. Drain those notifications
  // after the current delivery rather than reentering a sync controller.
  final _pending = <Object>[];
  bool _delivering = false;

  void _emit(Object event) {
    _pending.add(event);
    if (_delivering) return;
    _delivering = true;
    try {
      for (var index = 0; index < _pending.length; index++) {
        final next = _pending[index];
        if (next is PropertyChange) {
          _changes.add(next);
        } else if (next is PropertyMessage) {
          _messages.add(next);
        }
      }
    } finally {
      _pending.clear();
      _delivering = false;
    }
  }
}
