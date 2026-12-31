import 'dart:async';
import 'dart:io';

import 'package:gr_camera/src/platform/host_network.dart';
import 'package:gr_camera/src/platform/networksetup.dart';
import 'package:gr_camera/src/platform/tracer.dart';
import 'package:gr_camera/src/platform/wifi_control.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// [WifiNetworkControl] on a Mac, which joins with macOS's `networksetup`
/// (research/macos-desktop.md §5).
///
/// `networksetup` looks for the network once and gives up, so a join repeats
/// it until its time is over. It takes the security type from the network it
/// finds, so [WifiSecurity] changes nothing here. A join has succeeded when
/// the Wi-Fi interface has an address in the camera's network; that it is
/// the camera's network and not another with the same addresses is for the
/// session to find out (`/v1/props`).
///
/// macOS adds a network joined this way to its preferred networks and keeps
/// its password. [leave] removes both, so the Mac doesn't join the camera by
/// itself later. It does not end the connection: the session turns the
/// camera's Wi-Fi off next, and macOS then joins its own network again. Until
/// the Mac's address there is gone, [computerNetwork] and the next launch
/// ([forgetLeftovers]) know that it is still on the camera's network.
///
/// \[unknown\]: no join with this code has run against a camera yet.
final class MacWifiControl implements WifiNetworkControl {
  /// A control over [_network] and [_networkSetup].
  new({
    required TraceSink trace,
    HostNetwork? network,
    this._networkSetup = runNetworkSetup,
    Future<String?> Function(InternetAddress from)? cameraSsid,
  }) : _trace = WifiTracer(trace),
       _network = network ?? HostNetwork(trace: trace),
       _cameraSsid = cameraSsid ?? ((from) => _askCamera(from, trace)) {
    _network.changes.listen(_onNetwork);
    unawaited(_readFirst());
  }

  /// Pause between two tries of a join.
  static const retryDelay = Duration(seconds: 1);

  /// How long the camera may take to give the Mac an address once it is
  /// associated \[design\].
  static const addressTimeout = Duration(seconds: 15);

  /// How long an address the Mac had in the camera's network before the join
  /// is distrusted afterwards: it can be left over from a home network that
  /// uses the same addresses \[design\].
  static const addressSettle = Duration(seconds: 2);

  /// How long `networksetup` may take to remove a network.
  static const removalTimeout = Duration(seconds: 2);

  /// How long forgetting may take in all: turning the camera's Wi-Fi off, the
  /// next join, quitting and the launch wait for it.
  static const forgetTimeout = Duration(seconds: 3);

  /// How long after [leave] the Mac may take to be off the camera's network
  /// before [ComputerNetwork.stillOnCamera] says it is not: the camera's Wi-Fi
  /// is turned off next, and macOS is back on its own within seconds
  /// \[design\].
  static const leaveSettle = Duration(seconds: 15);

  final WifiTracer _trace;
  final HostNetwork _network;
  final NetworkSetup _networkSetup;
  final Future<String?> Function(InternetAddress from) _cameraSsid;
  final _lost = StreamController<void>.broadcast();
  final _computer = StreamController<ComputerNetwork>.broadcast();

  NetworkSnapshot? _latest;
  _Attempt? _attempt;

  /// The Mac's address on the camera's network while joined.
  InternetAddress? _joined;

  /// The network of [_joined], kept when that is lost.
  String? _joinedSsid;

  /// The networks joined, or tried, since the last [leave].
  final Set<String> _used = {};
  Future<void> _forgetting = Future.value();

  /// The Mac's address on the network of a camera that was left, for as long
  /// as it has it.
  InternetAddress? _held;
  Timer? _heldTimer;
  bool _stillOnCamera = false;

  /// Networks macOS no longer knows, which stay among the leftovers while the
  /// Mac can still be on them.
  final Set<String> _removed = {};

  @override
  Stream<void> get lost => _lost.stream;

  /// How the Mac is connected apart from its Wi-Fi, and whether it is still
  /// on a camera's: once at the start, then on every change.
  Stream<ComputerNetwork> get computerNetwork => _computer.stream.distinct();

  /// The Mac's own address in the camera's network. Connections to the
  /// camera are made from it: macOS then uses the Wi-Fi interface, also when
  /// another one has addresses in the same network. Null while the Mac has
  /// none.
  InternetAddress? get cameraAddress => _latest?.cameraAddress;

  /// The network this joined. macOS tells any other only to apps that may
  /// locate the Mac, which GR Photo doesn't ask for.
  @override
  Future<String?> currentSsid() async => _joined == null ? null : _joinedSsid;

  @override
  Future<void> join({
    required String ssid,
    required String passphrase,
    required WifiSecurity security,
    required Duration timeout,
    bool approved = false,
  }) async {
    // `networksetup` reads the passphrase as one line.
    if (ssid.isEmpty || passphrase.isEmpty || passphrase.contains('\n')) {
      throw const WifiJoinException('invalid', 'SSID and password required');
    }
    _attempt?.fail(
      WifiJoinException('superseded', 'a newer join replaced "$ssid"'),
    );
    _joined = null;
    // Whatever comes of the join, [leave] looks again.
    _heldTimer?.cancel();
    _setStillOnCamera(false);
    final attempt = _attempt = _Attempt(ssid, passphrase);
    final timer = Timer(
      timeout,
      () => attempt.fail(
        TimeoutException(
          '"$ssid" did not connect within ${timeout.inMilliseconds} ms: '
          '${attempt.lastAnswer ?? 'no answer'}',
          timeout,
        ),
      ),
    );
    unawaited(_pursue(attempt));
    try {
      await attempt.result;
    } finally {
      timer.cancel();
      if (identical(_attempt, attempt)) _attempt = null;
    }
  }

  @override
  Future<void> leave() {
    _attempt?.fail(
      const WifiJoinException('cancelled', 'left during the join'),
    );
    final address = _joined ?? _held;
    _joined = null;
    if (address != null) _hold(address, settle: leaveSettle);
    final ssids = _used.toList();
    _used.clear();
    if (ssids.isEmpty) return _forgetting;
    return _forgetting = _leave(ssids, _forgetting);
  }

  /// Removes what an earlier run, which ended before it could [leave], left
  /// behind, and returns its networks. Whether the Mac is still on one of
  /// them shows afterwards, as [ComputerNetwork.stillOnCamera]: the Mac's
  /// Wi-Fi is the user's, so nothing is done about it here.
  Future<List<String>> forgetLeftovers() async {
    try {
      final ssids = await _network.leftovers().timeout(forgetTimeout);
      if (ssids.isEmpty) return ssids;
      await _forgetAll(ssids, settle: false);
      unawaited(_findHeld(ssids));
      return ssids;
    } on Exception catch (e) {
      _trace.inbound('forgetLeftovers.error', {'error': '$e'});
      return const [];
    }
  }

  /// Finds out whether the Mac is still on one of the cameras [ssids]. Only
  /// the camera can tell: other networks use the same addresses.
  Future<void> _findHeld(List<String> ssids) async {
    try {
      final address = (await _read()).cameraAddress;
      final ssid = address == null ? null : await _cameraSsid(address);
      final joining = _attempt != null || _joined != null;
      if (address != null &&
          ssids.contains(ssid) &&
          !joining &&
          _latest?.cameraAddress == address) {
        return _hold(address, settle: Duration.zero);
      }
      await _settle();
    } on Exception catch (e) {
      _trace.inbound('forgetLeftovers.error', {'error': '$e'});
    }
  }

  /// The network name in the camera's `/v1/props`; null when no camera
  /// answers.
  static Future<String?> _askCamera(
    InternetAddress from,
    TraceSink trace,
  ) async {
    final http = GrHttpClient(
      grCameraHost,
      trace: trace,
      sourceAddress: () => from,
    );
    try {
      return (await http.props(timeout: forgetTimeout)).ssid;
    } on Exception {
      return null;
    } finally {
      http.close(force: true);
    }
  }

  /// The Mac was left on a camera's network with [address], which is reported
  /// if it still has it after [settle].
  void _hold(InternetAddress address, {required Duration settle}) {
    _held = address;
    _heldTimer?.cancel();
    _heldTimer = Timer(settle, () => _setStillOnCamera(true));
  }

  void _release() {
    _held = null;
    _heldTimer?.cancel();
    _setStillOnCamera(false);
  }

  void _setStillOnCamera(bool still) {
    _stillOnCamera = still;
    if (_latest case final latest?) _report(latest);
  }

  void _report(NetworkSnapshot snapshot) => _computer.add(
    ComputerNetwork(
      staysOnline: snapshot.onlineWithoutWifi,
      addressConflict: snapshot.conflicts.isNotEmpty,
      stillOnCamera: _stillOnCamera,
    ),
  );

  Future<void> _readFirst() async {
    try {
      await _read();
    } on Exception catch (e) {
      _trace.inbound('network.error', {'error': '$e'});
    }
  }

  Future<NetworkSnapshot> _read() async {
    final snapshot = await _network.read();
    _onNetwork(snapshot);
    return snapshot;
  }

  void _onNetwork(NetworkSnapshot snapshot) {
    _latest = snapshot;
    if (_held case final held? when snapshot.cameraAddress != held) {
      _release();
      unawaited(_settle());
    }
    _report(snapshot);
    if (_joined == null || snapshot.cameraAddress == _joined) return;
    _joined = null;
    _lost.add(null);
  }

  /// Tries until [attempt] is over.
  Future<void> _pursue(_Attempt attempt) async {
    try {
      await _forgetting;
      while (!attempt.isOver) {
        final before = await _read();
        if (attempt.isOver) return;
        final wifi = before.wifi;
        if (wifi == null) return attempt.fail(WifiUnavailable.missing);
        if (!wifi.on) return attempt.fail(WifiUnavailable.off);
        if (_used.add(attempt.ssid)) await _network.remember(attempt.ssid);
        if (attempt.isOver) return;
        final result = await _run(
          ['-setairportnetwork', wifi.interface, attempt.ssid, '-'],
          abort: attempt.over,
          input: attempt.passphrase,
        );
        if (attempt.isOver) return;
        attempt.lastAnswer = result.output;
        switch (JoinAnswer.read(result)) {
          case JoinAnswer.associated:
            attempt.lastAnswer = 'joined, but no address from the camera';
            if (before.cameraAddress != null) {
              await attempt.pause(addressSettle);
            }
            final address = await _waitForAddress(attempt);
            if (attempt.isOver) return;
            if (address == null) continue;
            _joined = address;
            _joinedSsid = attempt.ssid;
            await _network.setActive(active: true);
            return attempt.succeed();
          case JoinAnswer.wifiOff:
            return attempt.fail(WifiUnavailable.off);
          case JoinAnswer.noWifi:
            return attempt.fail(WifiUnavailable.missing);
          case JoinAnswer.notFound || JoinAnswer.refused:
            await attempt.pause(retryDelay);
        }
      }
    } on Exception catch (e) {
      attempt.fail(WifiJoinException('failed', '$e'));
    }
  }

  /// The Mac's address from the camera; null when none came in
  /// [addressTimeout] or before [attempt] was over.
  Future<InternetAddress?> _waitForAddress(_Attempt attempt) async {
    final got = Completer<InternetAddress?>();
    void look(NetworkSnapshot snapshot) {
      final address = snapshot.cameraAddress;
      if (address != null && !got.isCompleted) got.complete(address);
    }

    final changes = _network.changes.listen(look);
    look(await _read());
    await Future.any([got.future, attempt.pause(addressTimeout)]);
    unawaited(changes.cancel());
    if (!got.isCompleted) got.complete(null);
    return await got.future;
  }

  Future<void> _leave(List<String> ssids, Future<void> before) async {
    await before;
    try {
      await _network.setActive(active: false);
      await _forgetAll(ssids, settle: true);
    } on Exception catch (e) {
      // The next launch tries again ([forgetLeftovers]).
      _trace.inbound('forget.error', {'error': '$e'});
    }
  }

  /// Forgets [ssids], waiting [forgetTimeout] at most; what macOS has not
  /// answered by then goes on by itself.
  Future<void> _forgetAll(List<String> ssids, {required bool settle}) {
    Future<void> forget() async {
      for (final ssid in ssids) {
        await _forget(ssid);
      }
      if (settle) await _settle();
    }

    return forget().timeout(
      forgetTimeout,
      onTimeout: () => _trace.inbound('forget.timeout', {'ssids': ssids}),
    );
  }

  /// Takes [ssid] from the preferred networks and deletes its password. A
  /// Mac that lets only administrators change its network refuses the first,
  /// without asking.
  Future<void> _forget(String ssid) async {
    final wifi = (await _read()).wifi;
    if (wifi == null) return;
    final (:exitCode, :output) = await _remove(wifi.interface, ssid);
    await _network.deletePasswords(ssid);
    final removed =
        exitCode == 0 &&
        (output.startsWith('Removed') || output.contains('was not found'));
    if (removed) _removed.add(ssid);
  }

  /// Takes the removed networks from the leftovers, unless the Mac can still
  /// be on them or they are in use again.
  Future<void> _settle() async {
    if (_held != null) return;
    final settled = _removed.difference(_used);
    _removed.clear();
    for (final ssid in settled) {
      await _network.settle(ssid);
    }
  }

  Future<CommandResult> _remove(String interface, String ssid) async {
    final over = Completer<void>();
    final timer = Timer(removalTimeout, over.complete);
    try {
      return await _run([
        '-removepreferredwirelessnetwork',
        interface,
        ssid,
      ], abort: over.future);
    } finally {
      timer.cancel();
    }
  }

  Future<CommandResult> _run(
    List<String> arguments, {
    required Future<void> abort,
    String? input,
  }) async {
    _trace.outbound('networksetup', {'arguments': arguments, 'input': ?input});
    final watch = Stopwatch()..start();
    final result = await _networkSetup(arguments, abort: abort, input: input);
    _trace.inbound('networksetup.done', {
      'command': arguments.first,
      'exitCode': result.exitCode,
      'output': result.output,
      'ms': watch.elapsedMilliseconds,
    });
    return result;
  }
}

/// One call of [MacWifiControl.join].
final class _Attempt {
  new(this.ssid, this.passphrase);

  final String ssid;
  final String passphrase;
  final _result = Completer<void>();
  final _over = Completer<void>();

  /// What the last try came to, for the failure that ends the attempt.
  String? lastAnswer;

  Future<void> get result => _result.future;

  /// Completes, without an error, when the attempt has a result.
  Future<void> get over => _over.future;
  bool get isOver => _over.isCompleted;

  void succeed() {
    if (isOver) return;
    _over.complete();
    _result.complete();
  }

  void fail(Exception why) {
    if (isOver) return;
    _over.complete();
    _result.completeError(why);
  }

  /// Waits [duration], or until the attempt is over.
  Future<void> pause(Duration duration) async {
    final timer = Completer<void>();
    final running = Timer(duration, timer.complete);
    await Future.any([timer.future, over]);
    running.cancel();
  }
}
