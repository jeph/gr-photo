import 'dart:typed_data';

import 'package:gr_fake_camera/src/fake_camera.dart' show FakeGrCamera;
import 'package:gr_protocol/gr_protocol.dart';

/// Bytes the camera serves for [photo] at [size]: the original file for
/// [GrImageSize.full], a JPEG for every other size.
typedef FakeMediaSource = Future<Uint8List> Function(
  FakePhoto photo,
  GrImageSize size,
);

/// One file on the simulated card. A RAW+JPEG shot is two photos with the
/// same base name (`R0000231.JPG`, `R0000231.DNG`), as the camera lists it.
final class FakePhoto {
  /// A file `file` in folder `dir` (e.g. `100RICOH`) shot at [dateTime].
  new(
    this.dir,
    this.file,
    this.dateTime, {
    this.size,
    this.videoLength,
    this.storage = GrStorageId.sd,
    this.orientation = 1,
    this.av = '2.8',
    this.tv = '1.250',
    this.sv = '200',
    this.xv = '0.0',
    this.imageControl,
    this.location,
  }) : path = GrPhotoPath(dir, file);

  /// Folder on the card, e.g. `100RICOH`.
  final String dir;

  /// File name with extension, e.g. `R0000231.JPG`.
  final String file;

  /// [dir] and [file] as the protocol addresses the photo.
  final GrPhotoPath path;

  /// Capture time; `/info` reports it as camera-local wall time.
  final DateTime dateTime;

  /// Size `/info` reports for the full file. Null reports the length of the
  /// bytes the [FakeMediaSource] serves for [GrImageSize.full], so listings
  /// and downloads agree.
  final int? size;

  /// Movie length (`/info` `duration`); MOV files only.
  final Duration? videoLength;

  /// `in` (internal memory) or `sd1`.
  final String storage;

  /// EXIF orientation (1–8) that `/info` `orientation` reports; null leaves
  /// the field out. A GR stores every frame in sensor (landscape) layout:
  /// the full JPEG carries this value as its EXIF Orientation tag, while
  /// thumbnails and previews are unrotated JPEGs without the tag (as in the
  /// embedded previews of a GR IV HDF file). [FakeMediaSource]s serve them
  /// that way.
  final int? orientation;

  /// Held upright (orientation 5–8): shown taller than wide.
  bool get portrait => switch (orientation) {
    5 || 6 || 7 || 8 => true,
    _ => false,
  };

  /// Aperture as `/info` `av` reports it, e.g. `2.8`.
  final String av;

  /// Shutter speed as `/info` `tv` reports it, in the camera's own notation
  /// (`1.250` = 1/250 s, the form `/v1/props` uses).
  final String tv;

  /// ISO sensitivity as `/info` `sv` reports it, e.g. `200`.
  final String sv;

  /// Exposure compensation in EV as `/info` `xv` reports it, e.g. `-0.3`.
  final String xv;

  /// The Image Control blob `/imgctrl` serves for this photo; null
  /// answers 404, as for a movie \[design\]: what the camera answers for
  /// one is \[unknown\].
  final List<int>? imageControl;

  /// The location the camera saved with the photo, which `/info` `gpsInfo`
  /// reports (http-api.md §2.2); null leaves `gpsInfo` empty.
  final FakePhotoLocation? location;

  /// Upper-case extension: `JPG`, `DNG` or `MOV`.
  String get extension => path.extension;

  /// A movie (`MOV`).
  bool get isVideo => extension == 'MOV';

  /// A RAW file (`DNG`).
  bool get isRaw => extension == 'DNG';

  /// File name without extension; equal for both halves of a RAW+JPEG pair.
  String get baseName {
    final dot = file.lastIndexOf('.');
    return dot < 0 ? file : file.substring(0, dot);
  }

  /// A realistic GR card: 40 shots over six days ending on [lastDay] in
  /// `100RICOH` and `101RICOH`, mixing JPEG-only, DNG-only and RAW+JPEG
  /// shots (58 files), three movies (lengths from [videoLengths]) and a few
  /// portrait frames, held both ways (orientations 6 and 8). Deterministic
  /// for a given [lastDay].
  static List<FakePhoto> defaultCard({
    DateTime? lastDay,
    List<Duration> videoLengths = const [
      Duration(seconds: 12),
      Duration(seconds: 31),
      Duration(seconds: 64),
    ],
    String storage = GrStorageId.sd,
  }) {
    final end = lastDay ?? DateTime(2026, 11, 5);
    final firstDay = DateTime(end.year, end.month, end.day - 5);
    // P = RAW+JPEG, J = JPEG only, D = DNG only, M = movie.
    const kinds = 'PPJPJDPPMJPPJDJPPJMPJPPDJPJPPJMDPJPPJPDJ';
    const perDay = [7, 6, 8, 5, 7, 7];
    const startHour = [9, 17, 12, 8, 15, 18];
    const avs = ['2.8', '4.0', '5.6', '8.0', '3.5'];
    const tvs = ['1.60', '1.125', '1.250', '1.500', '1.1000', '1.30'];
    const svs = ['200', '400', '800', '1600', '3200', '100'];
    const xvs = ['0.0', '-0.3', '-0.7', '+0.3', '0.0', '-1.0'];

    final photos = <FakePhoto>[];
    var shot = 0;
    var movie = 0;
    for (var day = 0; day < perDay.length; day++) {
      var at = DateTime(
        firstDay.year,
        firstDay.month,
        firstDay.day + day,
        startHour[day],
        4 + day * 3,
        11,
      );
      for (var i = 0; i < perDay[day]; i++) {
        final number = 231 + shot;
        final dir = shot < 20 ? '100RICOH' : '101RICOH';
        final base = 'R${number.toString().padLeft(7, '0')}';
        final kind = kinds[shot];
        // A few steps on from the day's place with every shot.
        final place = _places[day];
        final location = place == null
            ? null
            : FakePhotoLocation(
                place.$1 + i * 0.0007,
                place.$2 - i * 0.0011,
                altitude: 12.0 + i,
              );
        FakePhoto make(String ext, {Duration? length}) => FakePhoto(
          dir,
          '$base.$ext',
          at,
          videoLength: length,
          storage: storage,
          orientation: kind == 'M' || shot % 5 != 3
              ? 1
              : shot % 10 == 3
              ? 6
              : 8,
          av: avs[shot % avs.length],
          tv: tvs[shot % tvs.length],
          sv: svs[shot % svs.length],
          xv: xvs[shot % xvs.length],
          imageControl: kind == 'M'
              ? null
              : FakeLook.presets[shot % FakeLook.presets.length].data,
          // \[design\] A movie gets none: whether the camera saves a
          // location with one is \[unknown\].
          location: kind == 'M' ? null : location,
        );
        switch (kind) {
          case 'P':
            photos
              ..add(make('JPG'))
              ..add(make('DNG'));
          case 'J':
            photos.add(make('JPG'));
          case 'D':
            photos.add(make('DNG'));
          default:
            photos.add(
              make('MOV', length: videoLengths[movie % videoLengths.length]),
            );
            movie++;
        }
        shot++;
        at = at.add(Duration(minutes: 3 + (shot * 7) % 23, seconds: shot * 13));
      }
    }
    return photos;
  }

  /// Where the shots of each day of [defaultCard] were taken: well-known
  /// public places, and none on the third day, when the camera had no
  /// location.
  static const _places = <(double, double)?>[
    (38.707500, -9.136400),
    (38.691600, -9.216000),
    null,
    (38.797900, -9.390600),
    (40.208900, -8.426500),
    (41.140700, -8.613000),
  ];

  @override
  String toString() => '$storage:$dir/$file';
}

/// The location a camera saved with a photo: what a phone had sent it when
/// the photo was taken (research/protocol/geotagging.md §1).
final class FakePhotoLocation {
  /// The place at [latitude], [longitude] and [altitude], which the phone
  /// took at [time].
  const new(this.latitude, this.longitude, {this.altitude = 0, this.time});

  /// Degrees north of the equator.
  final double latitude;

  /// Degrees east of Greenwich.
  final double longitude;

  /// Metres.
  final double altitude;

  /// The position's own time, UTC; null reports the photo's capture time.
  final DateTime? time;
}

typedef _P = BleImageControlParameter;

/// A look on the simulated camera: a Custom slot's name and Image Control
/// blob (ble.md § Image Control blob), also what `/imgctrl` serves.
final class FakeLook {
  /// A look named [name] holding [look].
  const new(this.name, this.look);

  /// A look named [name] on [base] with [values] in that order, in format
  /// version 1.
  new _preset(
    String name,
    BleImageControlBase base,
    Map<BleImageControlParameter, int> values,
  ) : this(
        name,
        BleImageControlBlob(
          version: 1,
          reserved: 0,
          base: BleEnumValue.of(base),
          parameters: [
            for (final MapEntry(:key, :value) in values.entries)
              BleImageControlEntry(BleEnumValue.of(key), value),
          ],
        ),
      );

  /// Slot name, as the camera keeps it.
  final String name;

  /// Base image and parameters.
  final BleImageControlBlob look;

  /// [look] as the camera stores and serves it.
  Uint8List get data => GrBleCatalog.imageControl1Data.codec.encode(look);

  /// Looks for the demo and tests. Each carries every parameter its base
  /// has in the GR IV firmware's settings (research/protocol/image-control.md
  /// §3), with values in GR Photo's ranges, in format version 1 as a GR IV
  /// HDF on firmware 1.20 stores its looks (observed 2026-11-09). The first
  /// three fill C1–C3 by default.
  static final presets = List<FakeLook>.unmodifiable([
    // Positive Film: saturation +1, key −1, grain on, medium, high.
    FakeLook._preset('Tokyo Night', BleImageControlBase.positiveFilm, {
      _P.saturation: 1,
      _P.hue: 0,
      _P.key: -1,
      _P.contrast: 0,
      _P.contrastHigh: 0,
      _P.contrastLow: 0,
      _P.sharpness: 0,
      _P.shading: 0,
      _P.clarity: 0,
      _P.grain: 1,
      _P.grainSize: 1,
      _P.grainStrength: 2,
    }),
    // Hi-Contrast B&W: shading −2, grain on, large, high.
    FakeLook._preset('Daido', BleImageControlBase.highContrast, {
      _P.key: 0,
      _P.contrast: 0,
      _P.contrastHigh: 0,
      _P.contrastLow: 0,
      _P.sharpness: 0,
      _P.toningMonotone: 0,
      _P.filterEffect: 0,
      _P.filterEffectRedHigh: 0,
      _P.filterEffectRedLow: 0,
      _P.filterEffectGreenHigh: 0,
      _P.filterEffectGreenLow: 0,
      _P.filterEffectBlueHigh: 0,
      _P.filterEffectBlueLow: 0,
      _P.shading: -2,
      _P.clarity: 0,
      _P.grain: 1,
      _P.grainSize: 2,
      _P.grainStrength: 2,
    }),
    // Negative Film: saturation −1, hue +1, key +1.
    FakeLook._preset('Soft Summer', BleImageControlBase.negativeFilm, {
      _P.saturation: -1,
      _P.hue: 1,
      _P.key: 1,
      _P.contrast: 0,
      _P.contrastHigh: 0,
      _P.contrastLow: 0,
      _P.sharpness: 0,
      _P.shading: 0,
      _P.clarity: 0,
      _P.grain: 0,
      _P.grainSize: 0,
      _P.grainStrength: 0,
    }),
    // Cinema (Green): cinema toning high, clarity +1.
    FakeLook._preset('Cine Teal', BleImageControlBase.cineGreen, {
      _P.saturation: 0,
      _P.hue: 0,
      _P.key: 0,
      _P.contrast: 0,
      _P.contrastHigh: 0,
      _P.contrastLow: 0,
      _P.sharpness: 0,
      _P.toningCinema: 2,
      _P.shading: 0,
      _P.clarity: 1,
      _P.grain: 0,
      _P.grainSize: 0,
      _P.grainStrength: 0,
    }),
    // Standard, unchanged.
    FakeLook._preset('Standard', BleImageControlBase.standard, {
      _P.saturation: 0,
      _P.hue: 0,
      _P.key: 0,
      _P.contrast: 0,
      _P.contrastHigh: 0,
      _P.contrastLow: 0,
      _P.sharpness: 0,
      _P.shading: 0,
      _P.clarity: 0,
    }),
  ]);
}

/// Identity, timing and failure injection for a [FakeGrCamera].
///
/// Delays default to small values so UIs show their loading states without
/// slowing tests; tests that need speed pass [Duration.zero].
final class FakeCameraConfig {
  /// A GR IV with the defaults below; override what a test or demo needs.
  const new({
    this.model = 'RICOH GR IV',
    this.serial = '1234567',
    this.firmware = '1.20',
    this.wifiAddress = '00:00:5E:00:53:A8',
    this.ssid = 'GR_H0053A8',
    this.passphrase = 'abcd1234',
    this.bluetoothName = 'GR_H0053A9',
    this.deviceId = '00:00:5E:00:53:A9',
    this.poweredOn = true,
    this.executePairingOpen = false,
    this.bonded = false,
    this.openExecutePairingOnScan = false,
    this.autoConfirmPairing,
    this.pairingSettingLeftOn = false,
    this.approvalDelay = const Duration(milliseconds: 100),
    this.bluetoothRestart = const Duration(milliseconds: 500),
    this.battery = 82,
    this.sdCard = true,
    this.photos,
    this.pageSize = grWorldPhotoPageSize,
    this.advertisingInterval = const Duration(milliseconds: 100),
    this.connectDelay = const Duration(milliseconds: 100),
    this.bleLatency = const Duration(milliseconds: 10),
    this.wakeDelay = const Duration(seconds: 1),
    this.wakeKeepsLink = false,
    this.firstOffLinkDrop,
    this.wlanOnDelay = const Duration(milliseconds: 500),
    this.joinDelay = const Duration(milliseconds: 500),
    this.httpLatency = const Duration(milliseconds: 30),
    this.downloadBytesPerSecond,
    this.refusePairing = false,
    this.unreadable = const {},
    this.absent = const {},
    this.dropWifiAfter,
    this.unreachable = false,
    this.httpNeedsWifi = false,
    this.reportsWifiLoss = true,
    this.cutDownloadsAfterBytes,
    this.previewFailures = 0,
    this.brokenPreviews = 0,
    this.remainingPictures = 1234,
    this.exposureMode = BleExposureMode.av,
    this.captureDelay = const Duration(milliseconds: 300),
    this.focusTime = const Duration(milliseconds: 300),
    this.lensBeforeFocusAnswer = false,
    this.announcesDialChanges = true,
    this.selfTimerScale = 1.0,
    this.lookSlots,
    this.storeLocationInfo = false,
    this.clockOffset = Duration.zero,
  });

  /// `/v1/props` `model` and the Camera Information model name; must be a
  /// [GrModel] string (it selects the advertised model code and GATT set).
  final String model;

  /// `/v1/props` `serialNo` and the Camera Information serial number.
  final String serial;

  /// `/v1/props` `firmwareVersion` and the Camera Information firmware
  /// revision.
  final String firmware;

  /// `/v1/props` `macAddress`.
  final String wifiAddress;

  /// SSID of the camera's Wi-Fi access point, which a camera builds from
  /// the end of [wifiAddress].
  final String ssid;

  /// WPA2 passphrase of the camera's access point.
  final String passphrase;

  /// Advertised name and Bluetooth Device Name characteristic (`bdName`).
  final String bluetoothName;

  /// Platform peripheral id the camera advertises under (an Android-style
  /// MAC from the documentation range), and its Bluetooth address.
  final String deviceId;

  /// Initial power state; off is the BT-only state that advertises power
  /// `00` and reads Operation Mode `02` (bleStartup).
  final bool poweredOn;

  /// Initial state of the camera's Execute Pairing screen.
  final bool executePairingOpen;

  /// The phone already holds a bond with this camera (a pairing from an
  /// earlier run).
  final bool bonded;

  /// Demo: the simulated user turns the camera on and opens Execute
  /// Pairing as soon as the app starts scanning, as the pairing screen asks.
  final bool openExecutePairingOnScan;

  /// When set, the simulated user completes the pairing this long after
  /// the phone starts bonding: OK on the camera, or its code typed on the
  /// phone when the camera pairs that way. Null leaves it to
  /// [FakeGrCamera.confirmPairing], [FakeGrCamera.enterPairingCode] and
  /// [FakeGrCamera.rejectPairing].
  final Duration? autoConfirmPairing;

  /// The app was ended while it paired on a Mac, and the Bluetooth setting
  /// it had turned on is still on ([FakeGrCamera.pairingSetting]).
  final bool pairingSettingLeftOn;

  /// How long the simulated Mac's user takes for an administrator prompt.
  final Duration approvalDelay;

  /// How long the simulated Mac's Bluetooth takes to restart.
  final Duration bluetoothRestart;

  /// Battery percentage (`/v1/props` `battery`, BLE Battery Level).
  final int battery;

  /// An SD card is inserted: `/v1/props` lists `sd1` next to `in`, and
  /// listings without `storage` read it.
  final bool sdCard;

  /// Card contents; null means [FakePhoto.defaultCard].
  final List<FakePhoto>? photos;

  /// Files per `/v1/photos` page when the request has no `limit`.
  final int pageSize;

  /// Time between advertisements while the camera advertises.
  final Duration advertisingInterval;

  /// From a connect request until the link is up.
  final Duration connectDelay;

  /// Added to every GATT operation.
  final Duration bleLatency;

  /// After the power-on write the camera restarts into its main firmware
  /// after this delay. Unless [wakeKeepsLink], the link stops answering
  /// meanwhile and then drops (the first-link drop, GR IV: ~5.5 s).
  final Duration wakeDelay;

  /// The power-on write turns the camera on and the link stays up and
  /// answering (GR IV HDF, 2026-11-08, write on a 3 s old link).
  final bool wakeKeepsLink;

  /// The first link opened to the camera after it went into its BT-only
  /// state goes silent and drops this long after it opened, before any
  /// GATT traffic, while the camera's host wakes; links opened after that
  /// work (GR IV HDF, firmware 1.20, 2026-11-07: ~5.5 s, and the link made
  /// 0.1 s later held; research/protocol/power-on-grworld.md §3). Null:
  /// every link to an off camera works.
  final Duration? firstOffLinkDrop;

  /// From the WLAN-on write until the access point can be joined.
  final Duration wlanOnDelay;

  /// Association time once the access point is up (GR IV on a Mac: 16 s).
  final Duration joinDelay;

  /// Added before every HTTP response.
  final Duration httpLatency;

  /// Throttles image and movie bodies; null sends them at loopback speed.
  final int? downloadBytesPerSecond;

  /// The camera rejects the pairing request even on Execute Pairing.
  final bool refusePairing;

  /// Catalog keys (`GrBleCatalog`, such as `model-name`) whose reads fail
  /// with a GATT error, as a read the phone's stack drops or times out does.
  final Set<String> unreadable;

  /// Catalog keys (`GrBleCatalog`, such as `gps`) of characteristics this
  /// camera does not have: discovery leaves them out and reads and writes
  /// of them fail as not found.
  final Set<String> absent;

  /// The camera's access point goes down this long after the first
  /// successful join (once). A WLAN-on write brings it back.
  final Duration? dropWifiAfter;

  /// The camera starts out of range ([FakeGrCamera.inRange]).
  final bool unreachable;

  /// The HTTP API answers only while the phone has joined the access point
  /// through [FakeGrCamera.wifi]. False lets tests use HTTP without Wi-Fi.
  final bool httpNeedsWifi;

  /// The phone side reports a joined access point going down at once
  /// ([WifiNetworkControl.lost]), as Android does; false leaves the loss
  /// to liveness polling, as on iOS.
  final bool reportsWifiLoss;

  /// Full-size downloads stop after this many body bytes and the socket is
  /// closed, as when Wi-Fi drops mid-transfer.
  final int? cutDownloadsAfterBytes;

  /// The first this many thumbnail, preview and `xs` requests for each
  /// file and size answer HTTP 503, as a busy camera may; later ones
  /// succeed.
  final int previewFailures;

  /// After [previewFailures], this many more of those requests answer 200
  /// with a JPEG start and nothing else, which no decoder can show.
  final int brokenPreviews;

  /// Pictures the storage this camera saves to still has room for (the SD
  /// card when [sdCard], else internal memory): that storage's `/v1/props`
  /// `storages[].remain` and BLE Storage Information remainingPictures.
  /// Each capture takes one; at 0 releases are refused.
  final int remainingPictures;

  /// Initial position of the mode dial (BLE Shooting Mode, `/v1/props`
  /// `exposureMode`); [FakeGrCamera.setExposureMode] turns it.
  final BleExposureMode exposureMode;

  /// From the release (or the end of a self-timer countdown) until the
  /// picture is on the card.
  final Duration captureDelay;

  /// From a `POST /v1/lens/focus` answer until its `lens` change. On a GR
  /// IV HDF (2026-11-08) live view stalled 0.9-2 s per focus.
  final Duration focusTime;

  /// The `lens` change of a focus is sent before the answer to its
  /// `POST /v1/lens/focus` (50 ms before). They travel on different
  /// connections, so a client cannot rely on their order.
  final bool lensBeforeFocusAnswer;

  /// Turning the mode dial pushes a `camera` change over the WebSocket as
  /// well as the BLE Shooting Mode notification. Whether the GR IV pushes
  /// it is \[unknown\]; false leaves the BLE notification alone.
  final bool announcesDialChanges;

  /// Scales the 2 s and 10 s self-timer countdowns; tests pass small
  /// values.
  final double selfTimerScale;

  /// What Custom slots C1–C3 hold (GR IV family); null means the first
  /// three [FakeLook.presets].
  final List<FakeLook>? lookSlots;

  /// Initial value of the camera's Store Location Info setting (BLE GEO
  /// Tag). Off as the camera ships (GR IV manual p.128,
  /// research/protocol/geotagging.md §1.6).
  final bool storeLocationInfo;

  /// How far the camera's clock runs ahead of the phone's when the camera
  /// is created (negative: behind); [FakeGrCamera.clockOffset] changes it.
  final Duration clockOffset;
}
