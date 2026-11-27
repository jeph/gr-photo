import 'dart:async';
import 'dart:io';

import 'package:gr2_emulator/src/control/configuration.dart';
import 'package:gr2_emulator/src/control/control_server.dart';
import 'package:gr2_emulator/src/emulator.dart';

/// Runs a standalone GR II endpoint; no GR Photo application code is used.
Future<void> main(List<String> arguments) async {
  final parser = gr2ArgumentParser();
  final Gr2CommandConfiguration config;
  try {
    final args = parser.parse(arguments);
    if (args.flag('help')) {
      stdout
        ..writeln('Standalone GR II firmware 3.00 network emulator')
        ..writeln('dart run gr2_emulator [options]')
        ..writeln(parser.usage);
      return;
    }
    config = Gr2CommandConfiguration.fromArguments(args);
  } on Exception catch (error) {
    stderr
      ..writeln(error)
      ..writeln(parser.usage);
    exitCode = 64;
    return;
  }

  final stop = Completer<void>();
  final subscriptions = <StreamSubscription<Object?>>[];
  void requestStop() {
    if (!stop.isCompleted) stop.complete();
  }

  void log(String message) {
    if (!config.quiet) stdout.writeln(message);
  }

  final emulator = Gr2Emulator(
    options: config.emulator,
    trace: (event) => log(event.toString()),
  );
  final control = Gr2ControlServer(emulator, log: stderr.writeln);
  subscriptions
    ..add(ProcessSignal.sigint.watch().listen((_) => requestStop()))
    ..add(
      emulator.camera.power.events.listen(
        (event) => log('camera ${event.runtimeType}'),
      ),
    )
    ..add(
      emulator.failures.listen((failure) {
        stderr.writeln('emulator listener failure: ${failure.$1}');
        exitCode = 1;
        requestStop();
      }),
    );
  if (!Platform.isWindows) {
    subscriptions.add(
      ProcessSignal.sigterm.watch().listen((_) => requestStop()),
    );
  }
  try {
    await control.start(bind: config.controlBind, port: config.controlPort);
    if (stop.isCompleted) return;
    await Future.any([emulator.start(), stop.future]);
    if (stop.isCompleted) return;
    final bind = InternetAddress(config.emulator.bind);
    // With `--port 0` a deferred listener has no port until it binds.
    final portChosen = emulator.port != 0;
    stdout.writeln(
      'GR II emulator ready: '
      'camera-port=${portChosen ? emulator.port : 'pending'} '
      'control-port=${control.port} listening=${emulator.isListening}',
    );
    if (!portChosen) {
      stdout.writeln(
        'Camera: port chosen when the listener starts; see /state',
      );
    } else if (bind.isLoopback || _isAny(bind)) {
      stdout.writeln('Host/iOS simulator: ${_url(bind, emulator.port)}');
      // The Android emulator's 10.0.2.2 reaches the host's 127.0.0.1 only.
      if (bind.type == InternetAddressType.IPv4 &&
          (_isAny(bind) || bind.address == '127.0.0.1')) {
        stdout.writeln('Android emulator: http://10.0.2.2:${emulator.port}');
      }
    } else {
      stdout.writeln('Camera: ${_url(bind, emulator.port)}');
    }
    stdout
      ..writeln(
        'Control: '
        '${_url(InternetAddress(config.controlBind), control.port)}/state',
      )
      ..writeln(
        'No radio, DHCP or real-camera behavior is verified by this tool.',
      );
    await stop.future;
  } on Exception catch (error) {
    stderr.writeln('emulator: $error');
    exitCode = 1;
  } finally {
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    await control.close();
    await emulator.close();
  }
}

bool _isAny(InternetAddress address) =>
    address.rawAddress.every((byte) => byte == 0);

/// A URL for [address], with the matching loopback address in place of a
/// wildcard bind. The host is spelled canonically (`::1`, never
/// `0:0:0:0:0:0:0:1`) so the Host header clients send is accepted.
String _url(InternetAddress address, int port) {
  final ipv6 = address.type == InternetAddressType.IPv6;
  final host = _isAny(address)
      ? (ipv6 ? InternetAddress.loopbackIPv6 : InternetAddress.loopbackIPv4)
      : InternetAddress.fromRawAddress(address.rawAddress);
  return ipv6
      ? 'http://[${host.address}]:$port'
      : 'http://${host.address}:$port';
}
