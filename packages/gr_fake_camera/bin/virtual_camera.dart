import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:args/args.dart';
import 'package:gr_fake_camera/gr_fake_camera.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// Runs a simulated GR that the app on an emulator, a simulator or another
/// machine uses through a `RemoteFakeCamera`.
void main(List<String> arguments) {
  // A client that resets its connection while the server accepts it fails
  // in the server's zone; that must not end the program.
  unawaited(
    runZonedGuarded(() => _run(arguments), (error, stack) {
      stderr.writeln('virtual camera: $error');
      if (error is! IOException) stderr.writeln(stack);
    }),
  );
}

Future<void> _run(List<String> arguments) async {
  final parser = _parser();
  final _Options options;
  try {
    final args = parser.parse(arguments);
    if (args.flag('help')) {
      stdout.writeln('$_usage\n${parser.usage}');
      return;
    }
    options = _Options(args, await _demoPictures());
  } on FormatException catch (error) {
    stderr.writeln('${error.message}\n\n$_usage\n${parser.usage}');
    exitCode = 64;
    return;
  }

  void log(String line) {
    if (!options.quiet) stdout.writeln(line);
  }

  final stop = Completer<void>();
  final signals = [
    for (final signal in [
      ProcessSignal.sigint,
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ])
      signal.watch().listen((_) {
        if (!stop.isCompleted) stop.complete();
      }),
  ];
  final camera = FakeGrCamera(config: options.camera, media: options.media);
  final link = VirtualCameraServer(camera, log: log);
  final control = VirtualCameraControl(link, log: log);
  try {
    final http = await camera.startHttp(
      address: options.bind,
      port: options.httpPort,
    );
    final linkPort = await link.start(
      address: options.bind,
      port: options.linkPort,
    );
    final controlPort = await control.start(
      address: options.controlBind,
      port: options.controlPort,
    );
    stdout
      ..writeln(
        'virtual camera ready: link=$linkPort http=$http control=$controlPort',
      )
      ..writeln(_howToConnect(options, linkPort, controlPort));
    await stop.future;
  } on SocketException catch (error) {
    stderr.writeln('virtual camera: $error');
    exitCode = 1;
  } finally {
    for (final signal in signals) {
      await signal.cancel();
    }
    await control.close();
    await link.close();
    await camera.close();
  }
}

const _usage =
    'A simulated Ricoh GR for GR Photo on an emulator or simulator.\n'
    'dart run gr_fake_camera:virtual_camera [options]\n';

/// The cameras this can be.
final String _models = GrModel.values
    .where((model) => model != GrModel.gr2)
    .map((model) => model.modelString)
    .join(', ');

ArgParser _parser() {
  const camera = FakeCameraConfig();
  return ArgParser()
    ..addOption('port', defaultsTo: '8090', help: 'Port the app links to.')
    ..addOption(
      'http-port',
      defaultsTo: '8091',
      help: "Port of the camera's Wi-Fi HTTP API.",
    )
    ..addOption(
      'control-port',
      defaultsTo: '8092',
      help: 'Port of the control API. 0 picks a free port, as for the others.',
    )
    ..addOption(
      'bind',
      defaultsTo: '127.0.0.1',
      help: 'Address of the link and the HTTP API; 0.0.0.0 for a phone or VM.',
    )
    ..addOption(
      'control-bind',
      defaultsTo: '127.0.0.1',
      help: 'Address of the control API, which anyone who reaches it can use.',
    )
    ..addOption('model', defaultsTo: camera.model, help: '$_models.')
    ..addOption('firmware', defaultsTo: camera.firmware)
    ..addOption(
      'serial',
      defaultsTo: camera.serial,
      help: 'Another one is another camera, with its own addresses and names.',
    )
    ..addFlag('off', negatable: false, help: 'Start switched off.')
    ..addFlag(
      'bonded',
      negatable: false,
      help: 'The phone is already paired with the camera.',
    )
    ..addFlag(
      'setting-left-on',
      negatable: false,
      help:
          'On a Mac: the Bluetooth setting for pairing is still on, as after '
          'an app that was killed.',
    )
    ..addFlag(
      'auto-pair',
      negatable: false,
      help: 'Open Execute Pairing when the app scans, and confirm by itself.',
    )
    ..addFlag('fast', negatable: false, help: 'No simulated delays.')
    ..addOption(
      'media',
      help:
          "Directory with the demo's picture files.\n"
          '(defaults to app/assets/demo, or synthetic pictures without it)',
    )
    ..addFlag('quiet', negatable: false, help: 'No log.')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this.');
}

/// `app/assets/demo` next to this package; null when it isn't there.
Future<Directory?> _demoPictures() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:gr_fake_camera/'),
  );
  if (library == null) return null;
  final pictures = Directory.fromUri(
    library.resolve('../../../app/assets/demo/'),
  );
  return pictures.existsSync() ? pictures : null;
}

/// The command line; throws [FormatException] for a value it doesn't take.
final class _Options {
  factory(ArgResults args, Directory? demoPictures) {
    if (args.rest.isNotEmpty) {
      throw FormatException('unexpected argument ${args.rest.first}');
    }
    final media = args.option('media');
    if (media != null && !Directory(media).existsSync()) {
      throw FormatException('--media: no directory $media');
    }
    final pictures = media == null ? demoPictures : Directory(media);
    return _Options._(
      linkPort: _port(args, 'port'),
      httpPort: _port(args, 'http-port'),
      controlPort: _port(args, 'control-port'),
      bind: _address(args, 'bind'),
      controlBind: _address(args, 'control-bind'),
      quiet: args.flag('quiet'),
      camera: _camera(args, clips: pictures != null),
      media: pictures == null
          ? syntheticMedia()
          : demoMedia((name) => File('${pictures.path}/$name').readAsBytes()),
    );
  }

  const new _({
    required this.linkPort,
    required this.httpPort,
    required this.controlPort,
    required this.bind,
    required this.controlBind,
    required this.quiet,
    required this.camera,
    required this.media,
  });

  final int linkPort;
  final int httpPort;
  final int controlPort;
  final InternetAddress bind;
  final InternetAddress controlBind;
  final bool quiet;
  final FakeCameraConfig camera;
  final FakeMediaSource media;

  static int _port(ArgResults args, String name) {
    final port = int.tryParse(args.option(name)!);
    if (port != null && port >= 0 && port <= 65535) return port;
    throw FormatException('--$name must be 0 to 65535');
  }

  static InternetAddress _address(ArgResults args, String name) =>
      InternetAddress.tryParse(args.option(name)!) ??
      (throw FormatException('--$name must be an IP address'));

  /// [clips]: every movie is the demo's.
  static FakeCameraConfig _camera(ArgResults args, {required bool clips}) {
    final model = GrModel.fromModelString(args.option('model')!);
    if (model == GrModel.gr2) {
      throw const FormatException(
        '--model: a GR II has no Bluetooth; run packages/gr2_emulator for one',
      );
    }
    if (model == null) {
      throw FormatException('--model must be one of $_models');
    }
    final serial = args.option('serial')!;
    // Advertised as 32 bits.
    if (!RegExp(r'^\d+$').hasMatch(serial) || int.parse(serial) > 0xffffffff) {
      throw const FormatException('--serial must be a number of 32 bits');
    }
    // The app knows a camera by its Bluetooth address, so another serial
    // number has another one, next to its Wi-Fi address as on a camera.
    final wifiByte = int.parse(serial) % 128 * 2;
    String hex(int byte) =>
        byte.toRadixString(16).padLeft(2, '0').toUpperCase();

    const normal = FakeCameraConfig();
    final fast = args.flag('fast');
    Duration delay(Duration usual) => fast ? Duration.zero : usual;
    final autoPair = args.flag('auto-pair');
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    return FakeCameraConfig(
      model: model.modelString,
      firmware: args.option('firmware')!,
      serial: serial,
      deviceId: '00:00:5E:00:53:${hex(wifiByte + 1)}',
      bluetoothName: 'GR_H0053${hex(wifiByte + 1)}',
      wifiAddress: '00:00:5E:00:53:${hex(wifiByte)}',
      ssid: 'GR_H0053${hex(wifiByte)}',
      poweredOn: !args.flag('off'),
      bonded: args.flag('bonded'),
      pairingSettingLeftOn: args.flag('setting-left-on'),
      openExecutePairingOnScan: autoPair,
      autoConfirmPairing: autoPair ? delay(const Duration(seconds: 2)) : null,
      httpNeedsWifi: true,
      photos: clips
          ? FakePhoto.defaultCard(
              lastDay: yesterday,
              videoLengths: const [demoClipLength],
            )
          : FakePhoto.defaultCard(lastDay: yesterday),
      approvalDelay: delay(const Duration(seconds: 2)),
      bluetoothRestart: delay(const Duration(seconds: 2)),
      connectDelay: delay(normal.connectDelay),
      bleLatency: delay(normal.bleLatency),
      wakeDelay: delay(normal.wakeDelay),
      wlanOnDelay: delay(normal.wlanOnDelay),
      joinDelay: delay(normal.joinDelay),
      httpLatency: delay(normal.httpLatency),
      captureDelay: delay(normal.captureDelay),
      focusTime: delay(normal.focusTime),
      selfTimerScale: fast ? 0 : 1,
    );
  }
}

String _howToConnect(_Options options, int linkPort, int controlPort) {
  final bind = options.bind;
  final everywhere = bind.rawAddress.every((byte) => byte == 0);
  String host(InternetAddress address) =>
      address.type == InternetAddressType.IPv6
      ? '[${address.address}]'
      : address.address;
  String run(String host) =>
      'cd app && flutter run -d <device> '
      '--dart-define=GR_VIRTUAL_CAMERA=ws://$host:$linkPort';
  final controlHost = options.controlBind.rawAddress.every((byte) => byte == 0)
      ? InternetAddress.loopbackIPv4
      : options.controlBind;
  return [
    if (everywhere || bind.isLoopback) ...[
      'Android emulator:  ${run('10.0.2.2')}',
      'iOS simulator:     ${run('127.0.0.1')}',
    ] else
      'Other machines:    ${run(host(bind))}',
    if (everywhere)
      "Other machines:    ${run("<this computer's address>")}"
    else if (bind.isLoopback)
      'Other machines need --bind 0.0.0.0, and the address of this computer.',
    'Control:           curl http://${host(controlHost)}:$controlPort/state',
  ].join('\n');
}
