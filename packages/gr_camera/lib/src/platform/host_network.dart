import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gr_camera/src/platform/tracer.dart';
import 'package:gr_protocol/gr_protocol.dart';

/// The Mac's network connections at one moment.
final class NetworkSnapshot {
  /// A snapshot from what the native code reports.
  new fromNative(Map<Object?, Object?> native)
    : wifi = switch (native['wifi']) {
        {'interface': final String interface, 'on': final bool on} => (
          interface: interface,
          on: on,
        ),
        _ => null,
      },
      onlineWithoutWifi = native['online'] == true,
      _cameraAddresses = {
        for (final entry in native['interfaces'] as List? ?? const [])
          if (entry case {
            'name': final String name,
            'addresses': final List<Object?> addresses,
          })
            name: [
              for (final address in addresses.cast<String>())
                if (_inCameraNetwork(address)) InternetAddress(address),
            ],
      };

  /// The Mac's Wi-Fi interface and whether Wi-Fi is on; null without Wi-Fi
  /// hardware.
  final ({String interface, bool on})? wifi;

  /// A connection other than Wi-Fi and VPN tunnels has a route out of its
  /// own network; not whether the internet is at its end.
  final bool onlineWithoutWifi;

  /// Per interface with an address, those in the camera's network.
  final Map<String, List<InternetAddress>> _cameraAddresses;

  /// The Mac's own address in the camera's network on the Wi-Fi interface;
  /// null while it has none. A home network can use the same addresses.
  InternetAddress? get cameraAddress =>
      _cameraAddresses[wifi?.interface]?.firstOrNull;

  /// The interfaces other than Wi-Fi that are in the camera's network too.
  List<String> get conflicts => [
    for (final MapEntry(key: name, value: addresses)
        in _cameraAddresses.entries)
      if (name != wifi?.interface && addresses.isNotEmpty) name,
  ];

  /// For the trace: nothing about the Mac's addresses outside the camera's
  /// network.
  Map<String, Object?> get fields => {
    'wifi': wifi?.interface,
    'wifiOn': wifi?.on,
    'cameraAddress': cameraAddress?.address,
    'onlineWithoutWifi': onlineWithoutWifi,
    'conflicts': conflicts,
  };

  static final String _cameraNetwork = grCameraHost.substring(
    0,
    grCameraHost.lastIndexOf('.') + 1,
  );

  static bool _inCameraNetwork(String address) =>
      address.startsWith(_cameraNetwork);
}

/// The Mac's network connections, and what GR Photo keeps about the camera
/// networks it joined, over the `io.jeph.grphoto/host-network` method
/// channel. Every call and every report goes to [TraceChannel.wifi].
final class HostNetwork {
  /// The network of this Mac.
  new({
    required TraceSink trace,
    this._channel = const MethodChannel('io.jeph.grphoto/host-network'),
  }) : _trace = WifiTracer(trace) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'changed') return;
      final snapshot = _read(call.arguments);
      _trace.inbound('network.changed', snapshot.fields);
      _changes.add(snapshot);
    });
  }

  final MethodChannel _channel;
  final WifiTracer _trace;
  final _changes = StreamController<NetworkSnapshot>.broadcast();

  /// Emits on every change of an address or of the other connections,
  /// once [read] was called.
  Stream<NetworkSnapshot> get changes => _changes.stream;

  /// The connections now.
  Future<NetworkSnapshot> read() async {
    final snapshot = _read(await _channel.invokeMethod<Object>('read'));
    _trace.inbound('network', snapshot.fields);
    return snapshot;
  }

  static NetworkSnapshot _read(Object? native) =>
      NetworkSnapshot.fromNative(native! as Map<Object?, Object?>);

  /// Whether the app is in use although it is hidden, so that macOS does
  /// not slow it down (App Nap).
  Future<void> setActive({required bool active}) =>
      _channel.invokeMethod('setActive', active);

  /// Keeps [ssid] among the [leftovers] until [settle], also when the app
  /// ends before.
  Future<void> remember(String ssid) => _channel.invokeMethod('remember', ssid);

  /// The camera networks joined and not [settle]d, also by earlier runs.
  Future<List<String>> leftovers() async =>
      await _channel.invokeListMethod<String>('leftovers') ?? const [];

  /// Nothing is left to do about [ssid].
  Future<void> settle(String ssid) => _channel.invokeMethod('settle', ssid);

  /// Deletes the passwords macOS kept for [ssid]. macOS sets no limit to how
  /// long that takes.
  Future<void> deletePasswords(String ssid) async {
    _trace.outbound('deletePasswords', {'ssid': ssid});
    final statuses = await _channel.invokeMapMethod<String, Object?>(
      'deletePasswords',
      ssid,
    );
    _trace.inbound('deletePasswords.done', {'ssid': ssid, ...?statuses});
  }
}
