import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/src/platform/host_network.dart';
import 'package:gr_camera/src/platform/mac_wifi_control.dart';
import 'package:gr_camera/src/platform/networksetup.dart';
import 'package:gr_camera/src/platform/wifi_control.dart';
import 'package:gr_protocol/gr_protocol.dart';

const _ssid = 'GR_1234567';
const _passphrase = 'abcd1234';

/// A Mac: the native side of the `host-network` channel and `networksetup`.
/// Wi-Fi is `en0`, Ethernet `en5`.
final class _Mac {
  new(this._messenger) {
    _messenger.setMockMethodCallHandler(channel, _native);
  }

  static const channel = MethodChannel('io.jeph.grphoto/host-network');

  final TestDefaultBinaryMessenger _messenger;
  final List<TraceEvent> trace = [];

  /// Every `networksetup` that ran, with its input.
  final List<(List<String>, String?)> commands = [];

  /// Commands killed before they ended.
  int killed = 0;

  /// What the next joins print, each after [joinTakes]; then nothing, which
  /// is success.
  final List<String> joinAnswers = [];
  Duration joinTakes = const Duration(seconds: 1);

  /// Runs when a join succeeds.
  late void Function() onAssociated = () => wifiAddress = '192.168.0.10';

  String removal = 'Removed $_ssid from the preferred networks list';
  int removalExit = 0;

  bool hasWifi = true;
  bool wifiOn = true;
  bool online = false;
  bool active = false;
  List<String> leftovers = [];
  final List<String> passwordsDeleted = [];

  /// Deleting a password waits for it.
  Future<void> keychain = Future.value();

  /// The network name `/v1/props` answers with; null when no camera answers.
  String? cameraSsid;
  String? _wifiAddress;
  String? _ethernetAddress;

  String? get wifiAddress => _wifiAddress;
  set wifiAddress(String? address) {
    _wifiAddress = address;
    report();
  }

  String? get ethernetAddress => _ethernetAddress;
  set ethernetAddress(String? address) {
    _ethernetAddress = address;
    report();
  }

  Map<String, Object?> get _snapshot => {
    'wifi': hasWifi ? {'interface': 'en0', 'on': wifiOn} : null,
    'online': online,
    'interfaces': [
      {
        'name': 'lo0',
        'addresses': ['127.0.0.1'],
      },
      if (_wifiAddress case final address?)
        {
          'name': 'en0',
          'addresses': [address],
        },
      if (_ethernetAddress case final address?)
        {
          'name': 'en5',
          'addresses': [address],
        },
    ],
  };

  void report() => unawaited(
    _messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('changed', _snapshot)),
      (_) {},
    ),
  );

  Future<Object?> _native(MethodCall call) async {
    switch (call.method) {
      case 'read':
        return _snapshot;
      case 'setActive':
        active = call.arguments as bool;
      case 'remember':
        final ssid = call.arguments as String;
        if (!leftovers.contains(ssid)) leftovers.add(ssid);
      case 'leftovers':
        return leftovers;
      case 'settle':
        leftovers.remove(call.arguments);
      case 'deletePasswords':
        await keychain;
        passwordsDeleted.add(call.arguments as String);
        return {'user': 0, 'system': 0};
    }
    return null;
  }

  Future<CommandResult> networksetup(
    List<String> arguments, {
    required Future<void> abort,
    String? input,
  }) async {
    commands.add((arguments, input));
    switch (arguments.first) {
      case '-setairportnetwork':
        var gone = false;
        unawaited(abort.then((_) => gone = true));
        final answer = joinAnswers.isEmpty ? '' : joinAnswers.removeAt(0);
        await Future.any([Future<void>.delayed(joinTakes), abort]);
        if (gone) {
          killed++;
          return (exitCode: -15, output: '');
        }
        if (answer.isEmpty) onAssociated();
        return (exitCode: 0, output: answer);
      case '-removepreferredwirelessnetwork':
        return (exitCode: removalExit, output: removal);
      default:
        return (exitCode: 0, output: '');
    }
  }

  List<String> get commandNames => [
    for (final (arguments, _) in commands) arguments.first,
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Mac mac;
  late MacWifiControl wifi;

  /// Runs [body] in fake time on a fresh Mac with [wifi] over it.
  void onMac(String description, void Function(FakeAsync async) body) => test(
    description,
    () => fakeAsync((async) {
      mac = _Mac(messenger);
      wifi = MacWifiControl(
        trace: mac.trace.add,
        network: HostNetwork(trace: mac.trace.add),
        networkSetup: mac.networksetup,
        cameraSsid: (from) async => mac.cameraSsid,
      );
      async.flushMicrotasks();
      body(async);
      messenger.setMockMethodCallHandler(_Mac.channel, null);
    }),
  );

  /// Starts a join; the outcome is null while it runs, else true or the
  /// error.
  Object? Function() join({
    String ssid = _ssid,
    Duration timeout = const Duration(seconds: 60),
  }) {
    Object? outcome;
    unawaited(
      wifi
          .join(
            ssid: ssid,
            passphrase: _passphrase,
            security: WifiSecurity.wpa3,
            timeout: timeout,
          )
          .then<void>(
            (_) => outcome = true,
            onError: (Object e) => outcome = e,
          ),
    );
    return () => outcome;
  }

  Matcher failsWith(String code) =>
      isA<WifiJoinException>().having((e) => e.code, 'code', code);

  group('a join', () {
    onMac('gives networksetup the network, and the passphrase as input '
        'so that no process list shows it', (async) {
      final outcome = join();
      async.elapse(const Duration(seconds: 2));
      expect(outcome(), true);
      final (arguments, input) = mac.commands.single;
      expect(arguments, ['-setairportnetwork', 'en0', _ssid, '-']);
      expect(input, _passphrase);
      expect(wifi.cameraAddress?.address, '192.168.0.10');
    });

    onMac('says which network it is on, until that is lost or left', (async) {
      String? current() {
        String? ssid;
        unawaited(wifi.currentSsid().then((value) => ssid = value));
        async.flushMicrotasks();
        return ssid;
      }

      expect(current(), isNull);
      join();
      async.elapse(const Duration(seconds: 2));
      expect(current(), _ssid);
      mac.wifiAddress = null;
      async.flushMicrotasks();
      expect(current(), isNull);
      join();
      async.elapse(const Duration(seconds: 2));
      expect(current(), _ssid);
      unawaited(wifi.leave());
      expect(current(), isNull);
      async.elapse(const Duration(seconds: 5));
    });

    onMac('is tried again while the network is not there or refuses', (async) {
      mac.joinAnswers.addAll([
        'Could not find network $_ssid.',
        'Failed to join network $_ssid.\nError: -3900  no',
      ]);
      final outcome = join();
      async.elapse(const Duration(seconds: 10));
      expect(outcome(), true);
      expect(mac.commands, hasLength(3));
    });

    onMac('has not succeeded before the camera gave the Mac an address', (
      async,
    ) {
      mac.onAssociated = () {};
      final outcome = join();
      async.elapse(const Duration(seconds: 10));
      expect(outcome(), isNull);
      mac.wifiAddress = '169.254.7.7';
      async.elapse(const Duration(seconds: 1));
      expect(outcome(), isNull);
      mac.wifiAddress = '192.168.0.10';
      async.elapse(const Duration(seconds: 1));
      expect(outcome(), true);
      expect(mac.commands, hasLength(1));
    });

    onMac('is tried again when no address comes', (async) {
      mac.onAssociated = () {};
      join();
      async.elapse(const Duration(seconds: 20));
      expect(mac.commands, hasLength(2));
    });

    onMac('does not take the address of a home network with the same '
        "addresses for the camera's", (async) {
      mac
        ..wifiAddress = '192.168.0.77'
        ..onAssociated = () {};
      final outcome = join();
      async.elapse(const Duration(milliseconds: 1500));
      mac.wifiAddress = null;
      async.elapse(const Duration(seconds: 3));
      expect(outcome(), isNull);
      mac.wifiAddress = '192.168.0.10';
      async.elapse(const Duration(seconds: 1));
      expect(outcome(), true);
      expect(wifi.cameraAddress?.address, '192.168.0.10');
    });

    onMac("takes no address of another connection for the camera's", (async) {
      mac
        ..ethernetAddress = '192.168.0.55'
        ..onAssociated = () {};
      final outcome = join();
      async.elapse(const Duration(seconds: 10));
      expect(outcome(), isNull);
      expect(wifi.cameraAddress, isNull);
    });

    onMac('ends with its time, says what was wrong last and stops', (async) {
      mac.joinAnswers.addAll(
        List.filled(100, 'Could not find network $_ssid.'),
      );
      final outcome = join(timeout: const Duration(milliseconds: 6500));
      async.elapse(const Duration(seconds: 6));
      expect(outcome(), isNull);
      async.elapse(const Duration(seconds: 1));
      expect(
        outcome(),
        isA<TimeoutException>().having(
          (e) => e.message,
          'message',
          contains('Could not find network'),
        ),
      );
      final tries = mac.commands.length;
      expect(mac.killed, 1);
      async.elapse(const Duration(minutes: 1));
      expect(mac.commands, hasLength(tries));
    });

    onMac('tells Wi-Fi that is off from a Mac without Wi-Fi, at once', (async) {
      mac.wifiOn = false;
      final off = join();
      async.elapse(Duration.zero);
      expect(off(), WifiUnavailable.off);

      mac.hasWifi = false;
      final missing = join();
      async.elapse(Duration.zero);
      expect(missing(), WifiUnavailable.missing);
      expect(mac.commands, isEmpty);
    });

    onMac('fails at once when its Wi-Fi service is turned off', (async) {
      mac.joinAnswers.add('All Wi-Fi network services are disabled.');
      final outcome = join();
      async.elapse(const Duration(seconds: 2));
      expect(outcome(), WifiUnavailable.off);
    });

    onMac('replaced by a newer one is superseded, and its command killed', (
      async,
    ) {
      final first = join();
      async.elapse(const Duration(milliseconds: 500));
      final second = join(ssid: 'GR_7654321');
      async.elapse(const Duration(seconds: 2));
      expect(first(), failsWith('superseded'));
      expect(second(), true);
      expect(mac.killed, 1);
      expect(mac.commands.last.$1[2], 'GR_7654321');
    });

    onMac('ended by leaving is cancelled, its command killed and the '
        'network forgotten', (async) {
      final outcome = join();
      async.elapse(const Duration(milliseconds: 500));
      unawaited(wifi.leave());
      async.elapse(const Duration(seconds: 5));
      expect(outcome(), failsWith('cancelled'));
      expect(mac.killed, 1);
      expect(mac.commandNames, [
        '-setairportnetwork',
        '-removepreferredwirelessnetwork',
      ]);
    });

    test('with a passphrase networksetup would not read whole is '
        'refused', () async {
      mac = _Mac(messenger);
      wifi = MacWifiControl(
        trace: mac.trace.add,
        networkSetup: mac.networksetup,
      );
      await expectLater(
        wifi.join(
          ssid: _ssid,
          passphrase: 'abcd\n1234',
          security: WifiSecurity.wpa2,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(failsWith('invalid')),
      );
      expect(mac.commands, isEmpty);
    });
  });

  group('once joined', () {
    onMac('a lost address is reported once', (async) {
      var losses = 0;
      wifi.lost.listen((_) => losses++);
      join();
      async.elapse(const Duration(seconds: 2));
      mac.report();
      async.flushMicrotasks();
      expect(losses, 0);

      mac.wifiAddress = null;
      async.flushMicrotasks();
      mac.wifiAddress = '192.168.1.20';
      async.flushMicrotasks();
      expect(losses, 1);
    });

    onMac('leaving is no loss, lets macOS slow the app down again and '
        'forgets the network with its passwords', (async) {
      var losses = 0;
      wifi.lost.listen((_) => losses++);
      join();
      async.elapse(const Duration(seconds: 2));
      expect(mac.active, isTrue);
      expect(mac.leftovers, [_ssid]);

      unawaited(wifi.leave());
      mac.wifiAddress = null;
      async.elapse(const Duration(seconds: 1));
      expect(losses, 0);
      expect(mac.active, isFalse);
      expect(mac.commands.last.$1, [
        '-removepreferredwirelessnetwork',
        'en0',
        _ssid,
      ]);
      expect(mac.passwordsDeleted, [_ssid]);
      expect(mac.leftovers, isEmpty);
    });

    onMac('a network only an administrator may remove stays a leftover', (
      async,
    ) {
      mac
        ..removalExit = 14
        ..removal = '** Error: Command requires admin privileges.';
      join();
      async.elapse(const Duration(seconds: 2));
      unawaited(wifi.leave());
      async.elapse(const Duration(seconds: 1));
      mac.wifiAddress = null;
      async.elapse(const Duration(seconds: 1));
      expect(mac.passwordsDeleted, [_ssid]);
      expect(mac.leftovers, [_ssid]);
    });

    onMac('a network that was left stays a leftover, for the next launch, '
        'until the Mac is off it', (async) {
      join();
      async.elapse(const Duration(seconds: 2));
      unawaited(wifi.leave());
      async.elapse(const Duration(seconds: 2));
      expect(mac.commandNames, contains('-removepreferredwirelessnetwork'));
      expect(mac.leftovers, [_ssid]);

      mac.wifiAddress = '192.168.1.20';
      async.elapse(const Duration(seconds: 1));
      expect(mac.leftovers, isEmpty);
    });

    onMac("a Mac that doesn't get off a camera it left says so until it "
        'does', (async) {
      final still = <bool>[];
      wifi.computerNetwork.listen((n) => still.add(n.stillOnCamera));
      join();
      async.elapse(const Duration(seconds: 2));
      unawaited(wifi.leave());
      async.elapse(const Duration(seconds: 14));
      expect(still, [false]);
      async.elapse(const Duration(seconds: 2));
      expect(still, [false, true]);
      mac.wifiAddress = null;
      async.elapse(const Duration(seconds: 1));
      expect(still, [false, true, false]);
    });

    onMac('a camera joined again soon after it was left is not one the Mac '
        "didn't get off, nor a leftover less", (async) {
      final still = <bool>[];
      wifi.computerNetwork.listen((n) => still.add(n.stillOnCamera));
      join();
      async.elapse(const Duration(seconds: 2));
      unawaited(wifi.leave());
      async.elapse(const Duration(seconds: 2));
      mac.joinAnswers.addAll(List.filled(10, 'Could not find network $_ssid.'));
      final again = join();
      async.elapse(const Duration(seconds: 15));
      mac.wifiAddress = null;
      async.elapse(const Duration(minutes: 1));
      expect(again(), true);
      expect(still, [false]);
      expect(mac.leftovers, contains(_ssid));
    });

    onMac('a keychain that never answers holds up neither leaving nor the '
        'next join', (async) {
      mac.keychain = Completer<void>().future;
      join();
      async.elapse(const Duration(seconds: 2));
      var left = false;
      unawaited(wifi.leave().then((_) => left = true));
      final again = join();
      async.elapse(const Duration(seconds: 4));
      expect(left, isTrue);
      async.elapse(const Duration(seconds: 4));
      expect(again(), true);
    });
  });

  group('leftovers of an earlier run', () {
    List<String> forgetLeftovers(FakeAsync async) {
      List<String>? forgotten;
      unawaited(wifi.forgetLeftovers().then((ssids) => forgotten = ssids));
      async.elapse(const Duration(seconds: 1));
      return forgotten!;
    }

    onMac('are none of its business when there are none', (async) {
      expect(forgetLeftovers(async), isEmpty);
      expect(mac.commands, isEmpty);
    });

    /// What the Mac said of being still on a camera, last.
    bool? Function() stillOnCamera() {
      bool? still;
      wifi.computerNetwork.listen((n) => still = n.stillOnCamera);
      return () => still;
    }

    onMac('are forgotten, and a Mac still on the camera says so until it is '
        "off it; the Mac's Wi-Fi is left alone", (async) {
      mac
        ..leftovers = [_ssid]
        ..wifiAddress = '192.168.0.10'
        ..cameraSsid = _ssid;
      final still = stillOnCamera();
      expect(forgetLeftovers(async), [_ssid]);
      expect(mac.commandNames, ['-removepreferredwirelessnetwork']);
      expect(mac.passwordsDeleted, [_ssid]);
      expect(still(), isTrue);
      expect(mac.leftovers, [_ssid]);

      mac.wifiAddress = '192.168.1.20';
      async.elapse(const Duration(seconds: 1));
      expect(still(), isFalse);
      expect(mac.leftovers, isEmpty);
    });

    for (final (what, answer) in [
      ('a home network', null),
      ("somebody else's camera", 'GR_7654321'),
    ]) {
      onMac('do not take $what with the same addresses for the camera', (
        async,
      ) {
        mac
          ..leftovers = [_ssid]
          ..wifiAddress = '192.168.0.77'
          ..cameraSsid = answer;
        final still = stillOnCamera();
        forgetLeftovers(async);
        expect(still(), isFalse);
        expect(mac.leftovers, isEmpty);
      });
    }

    onMac('do not hold up the launch when the keychain never answers', (async) {
      mac
        ..leftovers = [_ssid]
        ..keychain = Completer<void>().future;
      List<String>? forgotten;
      unawaited(wifi.forgetLeftovers().then((ssids) => forgotten = ssids));
      async.elapse(MacWifiControl.forgetTimeout);
      expect(forgotten, [_ssid]);
      expect(mac.leftovers, [_ssid]);
    });
  });

  onMac('whether the Mac stays online follows its other connections', (async) {
    final states = <ComputerNetwork>[];
    wifi.computerNetwork.listen(states.add);
    mac.report();
    async.flushMicrotasks();
    // Home Wi-Fi in the camera's range is left by joining the camera.
    mac.wifiAddress = '192.168.0.77';
    async.flushMicrotasks();
    mac
      ..online = true
      ..ethernetAddress = '10.0.0.5';
    async.flushMicrotasks();
    mac.ethernetAddress = '192.168.0.55';
    async.flushMicrotasks();
    mac
      ..online = false
      ..ethernetAddress = null;
    async.flushMicrotasks();
    expect(states, const [
      ComputerNetwork(staysOnline: false),
      ComputerNetwork(staysOnline: true),
      ComputerNetwork(staysOnline: true, addressConflict: true),
      ComputerNetwork(staysOnline: false),
    ]);
  });

  onMac('the trace holds each command with its answer, and no address '
      "outside the camera's network", (async) {
    mac.ethernetAddress = '10.0.0.5';
    mac.joinAnswers.add('Could not find network $_ssid.');
    join();
    async.elapse(const Duration(seconds: 5));
    final done = mac.trace.firstWhere((e) => e.kind == 'networksetup.done');
    expect(done.fields['output'], 'Could not find network $_ssid.');
    expect(
      '${[for (final e in mac.trace) e.fields]}',
      isNot(contains('10.0.0.5')),
    );
  });
}
