import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gr_protocol/gr_protocol.dart';
import 'package:universal_ble/universal_ble.dart';

/// [BleTransport] over `universal_ble` (BSD-3-Clause; Android, iOS, macOS,
/// Windows, Linux). `universal_ble` is a process-wide singleton, so create
/// one transport per app.
///
/// The phone holds one link per camera, so owners asking for the same
/// camera share it. Each [connect] hands out its own [BleConnection]; only
/// the newest one closes the link, so a run cancelled while connecting
/// cannot drop the link a newer session or pairing run has been given.
/// Connects and disconnects of one device run one after another, so a
/// connect never gets a link that is still being set up or closed.
///
/// Turning Bluetooth off ends the platform scan and every link without a
/// word to their owners (research/protocol/connection-lifecycle.md §9,
/// "When the phone's Bluetooth goes away"), so from the first scan or
/// connect on the transport follows the adapter's state: links end, and
/// scans go on once Bluetooth is back.
final class UniversalBleTransport implements BleTransport {
  /// A transport that reports to the trace what it does by itself: following
  /// the adapter, and starting, stopping and resuming the platform scan.
  new({required this._trace});

  /// GR WORLD requests a 512-byte MTU right after connecting (ble.md
  /// §Connection, pairing and reconnect).
  static const requestedMtu = 512;

  final TraceSink _trace;

  /// Links that are open or being opened.
  final Map<String, _UniversalBleLink> _links = {};

  final _deviceOps = _Serial();

  /// Everyone scanning now; one platform scan serves them all.
  final List<_Scanner> _scanners = [];

  /// What the running platform scan was started for; null while none runs.
  _ScanNeed? _scanning;
  StreamSubscription<BleDevice>? _results;

  /// Starts and stops of the platform scan, one after another: a scan asked
  /// for while the previous one is stopping starts once that has completed.
  Future<void> _scanOp = Future.value();

  /// Bluetooth came back, so the platform scan has to start anew.
  bool _resumeScan = false;

  StreamSubscription<AvailabilityState>? _adapterReports;

  /// The adapter's state as last reported; null before the first report.
  BleAdapterState? _adapter;

  /// The devices heard since CoreBluetooth last reset; null while it has
  /// not. A reset makes it forget every peripheral, and `universal_ble`
  /// holds on to the forgotten one until the device is heard again.
  Set<String>? _heardSinceReset;

  @override
  Future<BleAdapterState> adapterState() async =>
      _adapterState(await _guard(UniversalBle.getBluetoothAvailabilityState));

  /// Follows the adapter from now on. Not before the first scan or connect:
  /// asking for the state makes iOS show its Bluetooth prompt.
  void _followAdapter() => _adapterReports ??= UniversalBle.availabilityStream
      .listen((state) => _onAdapter(_adapterState(state)));

  /// The first report may only tell the state Bluetooth was in all along.
  /// Any later one is a change, even to the state reported before: Android
  /// delivers the changes an app slept through late, each with the state
  /// the adapter is in by then. So there a later report that Bluetooth is on
  /// ends the links too. CoreBluetooth doesn't skip states, but can report
  /// that it is on twice as it starts, with a connect already under way.
  void _onAdapter(BleAdapterState state) {
    final first = _adapter == null;
    _adapter = state;
    _emit('adapter', {'state': state.name});
    if (state == BleAdapterState.poweredOn) {
      if (first) return;
      _resumeScan = true;
      if (!_isApple) _dropLinks('Bluetooth was off');
    } else {
      _resumeScan = false;
      _platformScanEnded();
      _dropLinks('Bluetooth is ${state.name}');
      if (state == BleAdapterState.resetting && _isApple) _heardSinceReset = {};
    }
    // A stop that fails here has no caller; [_stopPlatformScan] traced it.
    _syncScan().ignore();
  }

  /// Ends every link, open or being opened, and has the platform let go of
  /// what it still holds for it before the next connect.
  void _dropLinks(String reason) {
    for (final link in _links.values.toList()) {
      _emit('link.lost', {'deviceId': link.deviceId, 'reason': reason});
      link.bluetoothGone(reason);
      unawaited(_deviceOps.run(link.deviceId, () => _cancel(link.deviceId)));
    }
  }

  /// Asks for the runtime Bluetooth permissions the platform needs before
  /// scanning (Android 12+ nearby-devices); a no-op elsewhere.
  Future<void> requestPermissions() => _guard(UniversalBle.requestPermissions);

  /// Scans share the one platform scan `universal_ble` has. Each listener
  /// gets the advertisements its [serviceUuids] ask for; the platform
  /// filters only while every listener has a filter, and listens as much
  /// of the time as the listener that asks for most.
  ///
  /// Without a [rate], a scan without a filter listens all the time,
  /// because Android's low-power mode misses cameras, and a filtered one
  /// is a watch at low power.
  ///
  /// A scan that is running when Bluetooth goes away goes on when it is
  /// back. One asked for while Bluetooth is off fails where the platform
  /// refuses it, and otherwise waits as well.
  @override
  Stream<BleAdvertisement> scan({
    List<String> serviceUuids = const [],
    BleScanRate? rate,
  }) {
    late final _Scanner scanner;
    final controller = StreamController<BleAdvertisement>(
      onListen: () {
        _followAdapter();
        _scanners.add(scanner);
        // A stop of the scan before that failed: the listeners hear of it.
        unawaited(_syncScan().catchError(_fail));
      },
      onCancel: () {
        if (!_scanners.remove(scanner)) return null;
        return _syncScan();
      },
    );
    scanner = _Scanner(controller, {
      for (final uuid in serviceUuids) _canonicalOrSelf(uuid),
    }, rate ?? (serviceUuids.isEmpty ? BleScanRate.full : BleScanRate.low));
    return controller.stream;
  }

  /// Brings the platform scan in line with [_scanners], after every start
  /// and stop asked for before. A start that fails ends every scan
  /// listening then with its error, except that Bluetooth being off ends
  /// only the ones that never ran; a stop that fails is the error of the
  /// call that asked for it.
  Future<void> _syncScan() {
    final op = _scanOp.then((_) async {
      final need = _ScanNeed.of(_scanners);
      final resume = _resumeScan;
      _resumeScan = false;
      if (need != _scanning || resume) {
        // Also before resuming: Android may still hold the scan from before,
        // or one `universal_ble` has put off.
        if (_scanning != null || resume) await _stopPlatformScan();
        if (need != null && _mayStart) await _startPlatformScan(need);
      }
      if (_scanning == null) return;
      for (final scanner in _scanners) {
        scanner.hasRun = true;
      }
    });
    // The next start or stop only waits; the error is this caller's.
    _scanOp = op.catchError((Object _) {});
    return op;
  }

  /// Whether starting the platform scan can lead anywhere. While Bluetooth
  /// restarts every scan waits; while it is off the platform is asked only
  /// for a scan that never ran, which may have to be told.
  bool get _mayStart => switch (_adapter) {
    null || BleAdapterState.poweredOn => true,
    BleAdapterState.unknown || BleAdapterState.resetting => false,
    BleAdapterState.poweredOff ||
    BleAdapterState.unauthorized ||
    BleAdapterState.unsupported => _scanners.any((s) => !s.hasRun),
  };

  Future<void> _startPlatformScan(_ScanNeed need) async {
    _emit('platformScan.start', {
      'serviceUuids': need.services.toList(),
      'rate': need.rate.name,
    });
    _results = UniversalBle.scanStream.listen(_deliver, onError: _fail);
    _scanning = need;
    try {
      await _guard(
        () => UniversalBle.startScan(
          scanFilter: need.services.isEmpty
              ? null
              : ScanFilter(withServices: need.services.toList()),
          platformConfig: PlatformConfig(
            android: AndroidOptions(
              // How much each mode listens, and what Android makes of
              // it with the screen off:
              // research/protocol/power-on-grworld.md §8.1.
              scanMode: switch (need.rate) {
                BleScanRate.full => AndroidScanMode.lowLatency,
                BleScanRate.balanced => AndroidScanMode.balanced,
                BleScanRate.low => AndroidScanMode.lowPower,
              },
            ),
          ),
        ),
      );
    } on Object catch (e, s) {
      _emit('platformScan.start.error', {'error': '$e'});
      _platformScanEnded();
      final off = e is BleException && e.code == BleErrorCode.poweredOff;
      for (final scanner in _scanners.toList()) {
        if (off && scanner.hasRun) continue;
        _scanners.remove(scanner);
        scanner.controller.addError(e, s);
        unawaited(scanner.controller.close());
      }
    }
  }

  Future<void> _stopPlatformScan() async {
    _emit('platformScan.stop');
    _platformScanEnded();
    try {
      await _guard(UniversalBle.stopScan);
    } on BleException catch (e) {
      _emit('platformScan.stop.error', {'error': '$e'});
      // Bluetooth turned off has stopped the scan already.
      if (e.code != BleErrorCode.poweredOff) rethrow;
    }
  }

  void _platformScanEnded() {
    _scanning = null;
    unawaited(_results?.cancel());
    _results = null;
  }

  void _deliver(BleDevice device) {
    _heardSinceReset?.add(device.deviceId);
    final advertisement = _advertisement(device);
    for (final scanner in _scanners.toList()) {
      if (scanner.wants(advertisement)) scanner.controller.add(advertisement);
    }
  }

  void _fail(Object error, [StackTrace? stack]) {
    for (final scanner in _scanners.toList()) {
      scanner.controller.addError(error, stack);
    }
  }

  @override
  Future<BleConnection> connect(String deviceId, {required Duration timeout}) =>
      _deviceOps.run(deviceId, () => _connect(deviceId, timeout));

  Future<BleConnection> _connect(String deviceId, Duration timeout) async {
    final existing = _links[deviceId];
    if (existing != null) return existing.handOut();
    _followAdapter();
    _checkBluetoothOn();
    final elapsed = Stopwatch()..start();
    await _hearAgain(deviceId, timeout);
    _checkBluetoothOn();
    final link = _links[deviceId] = _UniversalBleLink(
      deviceId,
      onClosed: (link) {
        if (identical(_links[deviceId], link)) _links.remove(deviceId);
      },
      serialize: (op) => _deviceOps.run(deviceId, op),
    );
    try {
      await link.open(timeout - elapsed.elapsed);
    } on Object catch (e) {
      final bondRejected = link.bondRejected;
      link.abandon();
      // CoreBluetooth and Android keep a connect request pending after the
      // Dart-side timeout; cancel it so it cannot complete later or block
      // the next attempt.
      await _cancel(deviceId);
      if (bondRejected) {
        throw BleException(BleErrorCode.bondRejected, '$e');
      }
      rethrow;
    }
    return link.handOut();
  }

  /// CoreBluetooth never answers a connect it gets while Bluetooth is not
  /// on.
  void _checkBluetoothOn() {
    final adapter = _adapter;
    if (adapter == null || adapter == BleAdapterState.poweredOn) return;
    throw BleException(BleErrorCode.poweredOff, 'Bluetooth is ${adapter.name}');
  }

  /// Waits, for [timeout] at most, until a device CoreBluetooth forgot in a
  /// reset advertises: only then can it be connected to again. The scan
  /// doesn't pass the environment's tracing transport, so it has its own.
  Future<void> _hearAgain(String deviceId, Duration timeout) async {
    if (_heardSinceReset?.contains(deviceId) ?? true) return;
    _emit('connect.hearAgain', {'deviceId': deviceId});
    final heard = await findGrAdvertisement(
      TracingBleTransport(this, _trace),
      where: (ad) => ad.deviceId == deviceId,
      timeout: timeout,
    );
    if (heard != null) return;
    throw const BleException(
      BleErrorCode.timeout,
      'not advertising since Bluetooth restarted',
    );
  }

  /// Has the platform drop its link, or connect request, to [deviceId].
  Future<void> _cancel(String deviceId) async {
    try {
      await UniversalBle.disconnect(
        deviceId,
        timeout: const Duration(seconds: 2),
      );
    } on Object {
      // Nothing left to drop; what ended the link has been reported.
    }
  }

  @override
  Future<void> close() async {
    // Their streams stay open, as a cancelled scan's would; nothing more
    // is delivered.
    _scanners.clear();
    await _syncScan();
    await _adapterReports?.cancel();
    _adapterReports = null;
    _adapter = null;
    for (final link in _links.values.toList()) {
      await link.disconnect();
    }
  }

  void _emit(String kind, [Map<String, Object?> fields = const {}]) => _trace(
    TraceEvent(
      channel: TraceChannel.ble,
      direction: TraceDirection.internal,
      kind: 'transport.$kind',
      fields: fields,
    ),
  );

  static BleAdvertisement _advertisement(BleDevice d) => BleAdvertisement(
    deviceId: d.deviceId,
    name: d.name,
    rssi: d.rssi ?? 0,
    manufacturerData: {
      for (final m in d.manufacturerDataList) m.companyId: m.payload,
    },
    serviceUuids: [for (final u in d.services) _canonicalOrSelf(u)],
    connectable: d.connectable,
  );
}

final class _Scanner {
  new(this.controller, this.services, this.rate);

  final StreamController<BleAdvertisement> controller;

  /// The services it asked for, canonical; empty for every advertisement.
  final Set<String> services;

  final BleScanRate rate;

  /// The platform has scanned for it.
  bool hasRun = false;

  bool wants(BleAdvertisement advertisement) =>
      services.isEmpty || advertisement.serviceUuids.any(services.contains);
}

/// What the platform scan has to deliver for a set of listeners.
@immutable
final class _ScanNeed {
  const new(this.services, this.rate);

  /// Null without listeners. One listener without a filter makes the whole
  /// scan unfiltered.
  static _ScanNeed? of(List<_Scanner> scanners) {
    if (scanners.isEmpty) return null;
    final rate = scanners
        .map((s) => s.rate)
        .reduce((a, b) => a.index < b.index ? a : b);
    final services = scanners.any((s) => s.services.isEmpty)
        ? const <String>{}
        : {for (final s in scanners) ...s.services};
    return _ScanNeed(services, rate);
  }

  /// The services the platform filters to; empty for no filter.
  final Set<String> services;

  final BleScanRate rate;

  @override
  bool operator ==(Object other) =>
      other is _ScanNeed &&
      other.rate == rate &&
      other.services.length == services.length &&
      other.services.containsAll(services);

  @override
  int get hashCode => Object.hash(rate, Object.hashAllUnordered(services));
}

/// One owner's use of a [_UniversalBleLink], handed out by
/// [UniversalBleTransport.connect].
final class _UniversalBleConnection implements BleConnection {
  new(this._link);

  final _UniversalBleLink _link;

  /// Completed when this owner let go of a link a newer connection uses.
  final Completer<BleDisconnect> _released = Completer();

  @override
  String get deviceId => _link.deviceId;

  @override
  int? get maximumWriteLength => _link.maximumWriteLength;

  @override
  late final Future<BleDisconnect> disconnected = Future.any([
    _link.disconnected,
    _released.future,
  ]);

  @override
  Future<List<BleServiceInfo>> discover() async {
    _checkHeld();
    return await _link.discover();
  }

  @override
  Future<Uint8List> read(
    String serviceUuid,
    String characteristicUuid, {
    Duration? timeout,
  }) async {
    _checkHeld();
    return await _link.read(serviceUuid, characteristicUuid, timeout: timeout);
  }

  @override
  Future<void> write(
    String serviceUuid,
    String characteristicUuid,
    Uint8List value, {
    bool withResponse = true,
    Duration? timeout,
  }) async {
    _checkHeld();
    await _link.write(
      serviceUuid,
      characteristicUuid,
      value,
      withResponse: withResponse,
      timeout: timeout,
    );
  }

  @override
  Stream<Uint8List> subscribe(String serviceUuid, String characteristicUuid) {
    if (_released.isCompleted) return Stream.error(_releasedError);
    return _link.subscribe(serviceUuid, characteristicUuid);
  }

  @override
  Future<void> pair({
    required String probeServiceUuid,
    required String probeCharacteristicUuid,
    required Duration timeout,
  }) async {
    _checkHeld();
    await _link.pair(
      probeServiceUuid: probeServiceUuid,
      probeCharacteristicUuid: probeCharacteristicUuid,
      timeout: timeout,
    );
  }

  /// Closes the link, unless a newer connection has been handed it: then
  /// only this one ends, and the link stays up for its new owner.
  @override
  Future<void> disconnect() => _link.release(this);

  void _letGo() {
    if (_released.isCompleted) return;
    _released.complete(
      const BleDisconnect(
        requested: true,
        reason: 'the link stays up for a newer connection',
      ),
    );
  }

  static const _releasedError = BleException(
    BleErrorCode.notConnected,
    'disconnected; a newer connection uses the link',
  );

  void _checkHeld() {
    if (_released.isCompleted) throw _releasedError;
  }
}

/// The phone's link to one peripheral, shared by every connection handed
/// out for it.
final class _UniversalBleLink {
  new(this.deviceId, {required this._onClosed, required this._serialize}) {
    _connectionSub = UniversalBle.connectionChangeStream(deviceId).listen((c) {
      if (c.isConnected) return;
      if (_isBondRejection(c.nativeErrorCode)) bondRejected = true;
      _finish(c.error ?? c.errorCode?.name);
    });
  }

  /// Native disconnect codes meaning the peer refused our stored keys:
  /// CoreBluetooth `CBError.peerRemovedPairingInformation` (14, observed
  /// on the GR IV after its entry was deleted); Android reports the HCI
  /// disconnect reason, where 0x06 is "PIN or Key Missing" (Bluetooth Core
  /// spec Vol 1 Part F).
  static bool _isBondRejection(int? code) {
    if (code == null) return false;
    if (Platform.isMacOS || Platform.isIOS) return code == 14;
    if (Platform.isAndroid) return code == 0x06;
    return false;
  }

  bool bondRejected = false;

  final String deviceId;
  final void Function(_UniversalBleLink link) _onClosed;

  /// Runs an operation in turn with the transport's connects and
  /// disconnects of this device.
  final Future<void> Function(Future<void> Function() op) _serialize;
  late final StreamSubscription<BleConnectionChange> _connectionSub;
  final Completer<BleDisconnect> _disconnected = Completer();
  final Completer<BleException> _bluetoothGone = Completer();
  final Map<String, Set<BleCharacteristicProperty>> _properties = {};
  bool _requested = false;
  int? _maximumWriteLength;

  /// The connection handed out last; only it closes the link.
  _UniversalBleConnection? _newest;

  /// Listened [subscribe] streams per characteristic. The platform enables
  /// notifications per characteristic, not per listener.
  final Map<String, int> _subscribers = {};

  final _notifyOps = _Serial();

  bool get isClosed => _disconnected.isCompleted;

  int? get maximumWriteLength => _maximumWriteLength;

  Future<BleDisconnect> get disconnected => _disconnected.future;

  /// Older connections can no longer close the link.
  _UniversalBleConnection handOut() => _newest = _UniversalBleConnection(this);

  /// [connection]'s owner is done with the link: the newest connection
  /// closes it, an older one only lets go. Decided in turn with connects,
  /// so a connect that has just handed the link to someone else counts.
  Future<void> release(_UniversalBleConnection connection) async {
    if (isClosed) return;
    await _serialize(() async {
      if (isClosed) return;
      if (!identical(connection, _newest)) return connection._letGo();
      await disconnect();
    });
  }

  /// Connects and sets the link up, within [timeout] for each; fails at once
  /// when Bluetooth goes away meanwhile ([bluetoothGone]).
  Future<void> open(Duration timeout) => Future.any([
    _open(timeout),
    _bluetoothGone.future.then((gone) => throw gone),
  ]);

  Future<void> _open(Duration timeout) async {
    await _guard(() => UniversalBle.connect(deviceId, timeout: timeout));
    if (isClosed) return;
    await negotiateMtu(timeout);
  }

  /// Bluetooth itself went away, and the link with it. The platform may
  /// never say so for a single link.
  void bluetoothGone(String reason) {
    if (isClosed) return;
    _bluetoothGone.complete(BleException(BleErrorCode.poweredOff, reason));
    _finish(reason);
  }

  /// Best effort: CoreBluetooth negotiates the MTU itself and Windows may
  /// refuse; the camera works at the default MTU for every documented
  /// characteristic except long Image Control blobs.
  Future<void> negotiateMtu(Duration timeout) async {
    try {
      final mtu = await UniversalBle.requestMtu(
        deviceId,
        UniversalBleTransport.requestedMtu,
        timeout: timeout,
      );
      _maximumWriteLength = mtu - 3;
    } on Object {
      _maximumWriteLength = null;
    }
  }

  Future<List<BleServiceInfo>> discover() async {
    final services = await _guard(
      () => UniversalBle.discoverServices(deviceId),
    );
    return [
      for (final s in services)
        BleServiceInfo(
          uuid: _canonicalOrSelf(s.uuid),
          characteristics: [
            for (final c in s.characteristics)
              BleCharacteristicInfo(
                uuid: _canonicalOrSelf(c.uuid),
                properties: _properties[_canonicalOrSelf(c.uuid)] = {
                  for (final p in c.properties) ?_property(p),
                },
              ),
          ],
        ),
    ];
  }

  Future<Uint8List> read(
    String serviceUuid,
    String characteristicUuid, {
    Duration? timeout,
  }) => _guard(
    () => UniversalBle.read(
      deviceId,
      serviceUuid,
      characteristicUuid,
      timeout: timeout,
    ),
  );

  Future<void> write(
    String serviceUuid,
    String characteristicUuid,
    Uint8List value, {
    bool withResponse = true,
    Duration? timeout,
  }) => _guard(
    () => UniversalBle.write(
      deviceId,
      serviceUuid,
      characteristicUuid,
      value,
      withoutResponse: !withResponse,
      timeout: timeout,
    ),
  );

  /// Notifications (or indications) of one characteristic, enabled while at
  /// least one returned stream is listened to. The platform switches them
  /// per characteristic, so enables and disables run in turn and go by the
  /// listeners left when they run: a stream cancelled as its replacement
  /// starts cannot switch the replacement's notifications off.
  Stream<Uint8List> subscribe(String serviceUuid, String characteristicUuid) {
    final key = _canonicalOrSelf(characteristicUuid);
    late final StreamController<Uint8List> controller;
    StreamSubscription<Uint8List>? values;
    var counted = false;
    // True when this stream was still counted as a listener.
    bool stopCounting() {
      if (!counted) return false;
      counted = false;
      final left = _subscribers[key]! - 1;
      if (left == 0) {
        _subscribers.remove(key);
      } else {
        _subscribers[key] = left;
      }
      return true;
    }

    controller = StreamController<Uint8List>(
      onListen: () async {
        counted = true;
        _subscribers.update(key, (n) => n + 1, ifAbsent: () => 1);
        values = UniversalBle.characteristicValueStream(
          deviceId,
          characteristicUuid,
        ).listen(controller.add, onError: controller.addError);
        try {
          await _notifyOps.run(key, () async {
            // Cancelled before its turn, and nobody else listens.
            if (!_subscribers.containsKey(key)) return;
            await _guard(() => _enable(serviceUuid, characteristicUuid));
          });
        } on Object catch (e, s) {
          stopCounting();
          controller.addError(e, s);
          await values?.cancel();
          await controller.close();
        }
      },
      onCancel: () async {
        final wasCounted = stopCounting();
        await values?.cancel();
        if (!wasCounted || isClosed) return;
        await _notifyOps.run(key, () async {
          // A newer listener (a watcher's replacement) still needs them.
          if (_subscribers.containsKey(key) || isClosed) return;
          try {
            await UniversalBle.unsubscribe(
              deviceId,
              serviceUuid,
              characteristicUuid,
            );
          } on Object {
            // The link may have dropped meanwhile; nothing left to disable.
          }
        });
      },
    );
    return controller.stream;
  }

  Future<void> _enable(String serviceUuid, String characteristicUuid) {
    final props = _properties[_canonicalOrSelf(characteristicUuid)];
    final indicateOnly =
        props != null &&
        props.contains(BleCharacteristicProperty.indicate) &&
        !props.contains(BleCharacteristicProperty.notify);
    return indicateOnly
        ? UniversalBle.subscribeIndications(
            deviceId,
            serviceUuid,
            characteristicUuid,
          )
        : UniversalBle.subscribeNotifications(
            deviceId,
            serviceUuid,
            characteristicUuid,
          );
  }

  /// Closes the link for every connection handed out for it.
  Future<void> disconnect() async {
    if (isClosed) return;
    _requested = true;
    try {
      await _guard(() => UniversalBle.disconnect(deviceId));
    } finally {
      _finish(null);
    }
  }

  Future<void> pair({
    required String probeServiceUuid,
    required String probeCharacteristicUuid,
    required Duration timeout,
  }) => _guard(
    () => UniversalBle.pair(
      deviceId,
      pairingCommand: BleCommand(
        service: probeServiceUuid,
        characteristic: probeCharacteristicUuid,
      ),
      timeout: timeout,
    ),
  );

  /// The link never opened.
  void abandon() {
    unawaited(_connectionSub.cancel());
    _onClosed(this);
  }

  void _finish(String? reason) {
    if (_disconnected.isCompleted) return;
    _disconnected.complete(
      BleDisconnect(
        requested: _requested,
        reason: reason,
        bondRejected: bondRejected,
      ),
    );
    unawaited(_connectionSub.cancel());
    _onClosed(this);
  }

  static BleCharacteristicProperty? _property(CharacteristicProperty p) =>
      switch (p) {
        CharacteristicProperty.read => BleCharacteristicProperty.read,
        CharacteristicProperty.write => BleCharacteristicProperty.write,
        CharacteristicProperty.writeWithoutResponse =>
          BleCharacteristicProperty.writeWithoutResponse,
        CharacteristicProperty.notify => BleCharacteristicProperty.notify,
        CharacteristicProperty.indicate => BleCharacteristicProperty.indicate,
        _ => null,
      };
}

/// Runs operations that share a key one after another, in call order.
/// Keys are device ids and characteristic UUIDs, so the map stays small.
final class _Serial {
  final Map<String, Future<void>> _tails = {};

  Future<T> run<T>(String key, Future<T> Function() op) {
    final result = (_tails[key] ?? Future<void>.value()).then((_) => op());
    _tails[key] = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

bool get _isApple =>
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.macOS;

BleAdapterState _adapterState(AvailabilityState state) => switch (state) {
  AvailabilityState.unknown => BleAdapterState.unknown,
  AvailabilityState.resetting => BleAdapterState.resetting,
  AvailabilityState.unsupported => BleAdapterState.unsupported,
  AvailabilityState.unauthorized => BleAdapterState.unauthorized,
  AvailabilityState.poweredOff => BleAdapterState.poweredOff,
  AvailabilityState.poweredOn => BleAdapterState.poweredOn,
};

String _canonicalOrSelf(String uuid) {
  try {
    return canonicalUuid(uuid);
  } on FormatException {
    return uuid;
  }
}

/// Translates `universal_ble` errors into [BleException].
Future<T> _guard<T>(Future<T> Function() op) async {
  try {
    return await op();
  } on UniversalBleException catch (e) {
    // For an operation the camera refused, its ATT error code.
    final native = e.details;
    throw BleException(
      bleErrorCodeFor(e.code),
      native is String ? '${e.message} ($native)' : e.message,
      attError: _attError(native),
    );
  } on TimeoutException catch (e) {
    throw BleException(BleErrorCode.timeout, e.message ?? 'timed out');
  }
}

/// [BleException.attError] of a failure with this [native] code. Android's
/// Bluetooth stack reports failures of its own with the same numbers, such
/// as 133 when a write never reached the camera. There only 0x80 is taken
/// for the camera's answer: the stack has it too, for a lack of resources,
/// but it is the one a camera was seen to send.
int? _attError(Object? native) {
  final code = native is String ? int.tryParse(native) : null;
  final last = defaultTargetPlatform == TargetPlatform.android ? 0x80 : 0x9F;
  return code != null && code >= 0x80 && code <= last ? code : null;
}

/// Maps `universal_ble` error codes onto the protocol's coarser set.
BleErrorCode bleErrorCodeFor(UniversalBleErrorCode code) => switch (code) {
  UniversalBleErrorCode.connectionTimeout ||
  UniversalBleErrorCode.operationTimeout ||
  UniversalBleErrorCode.pairingTimeout => BleErrorCode.timeout,
  UniversalBleErrorCode.deviceDisconnected ||
  UniversalBleErrorCode.connectionTerminated => BleErrorCode.notConnected,
  UniversalBleErrorCode.deviceNotFound ||
  UniversalBleErrorCode.serviceNotFound ||
  UniversalBleErrorCode.characteristicNotFound => BleErrorCode.notFound,
  UniversalBleErrorCode.bluetoothNotAllowed ||
  UniversalBleErrorCode.bluetoothUnauthorized ||
  UniversalBleErrorCode.insufficientAuthentication ||
  UniversalBleErrorCode.insufficientAuthorization ||
  UniversalBleErrorCode.insufficientEncryption ||
  UniversalBleErrorCode.authenticationFailure ||
  UniversalBleErrorCode.accessDenied => BleErrorCode.unauthorized,
  UniversalBleErrorCode.bluetoothNotEnabled => BleErrorCode.poweredOff,
  UniversalBleErrorCode.readFailed ||
  UniversalBleErrorCode.readNotPermitted ||
  UniversalBleErrorCode.writeFailed ||
  UniversalBleErrorCode.writeNotPermitted ||
  UniversalBleErrorCode.invalidAttributeLength ||
  UniversalBleErrorCode.invalidHandle ||
  UniversalBleErrorCode.invalidOffset ||
  UniversalBleErrorCode.invalidPdu => BleErrorCode.gatt,
  _ => BleErrorCode.transport,
};
