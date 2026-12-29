import 'dart:convert';
import 'dart:typed_data';

import 'package:gr_fake_camera/src/fake_camera.dart' show FakeWifiException;
import 'package:gr_fake_camera/src/remote/remote_camera.dart';
import 'package:gr_protocol/gr_protocol.dart';

// The link between RemoteFakeCamera and VirtualCameraServer: JSON objects,
// each in one WebSocket text message.
//
// The camera greets with `{"hello":{"version":2,"httpPort":8091}}`. Then the
// phone sends requests, `{"id":7,"op":"read",…}`, and each gets one answer:
// `{"id":7,"result":…}` or `{"id":7,"error":{…}}`. Several can be open at
// once. A `connect` names its connection, a `scan` or `subscribe` its
// stream, and a `setting.turnOn` its hold, by the id of the request. The
// camera sends events by itself:
//
//   {"event":"value","stream":7,"value":…}   an advertisement or notification
//   {"event":"error","stream":7,"error":{…}}
//   {"event":"end","stream":7}
//   {"event":"linkDown","connection":4,"disconnect":{…}}
//   {"event":"wifiLost"}
//   {"event":"settingEnded","hold":9}
//   {"event":"computerNetwork","staysOnline":true,"addressConflict":false,
//    "stillOnCamera":false}

/// Version of the link's messages, which the camera's greeting carries.
const linkVersion = 2;

/// WebSocket close code for a client that another one replaced.
const linkReplacedCode = 4001;

/// How often each end checks that the other still answers. One that has
/// vanished without closing the link is noticed within twice this.
const linkPingInterval = Duration(seconds: 10);

/// A JSON object of the link.
typedef LinkMessage = Map<String, Object?>;

/// The message in [data], as a WebSocket delivers it; throws
/// [FormatException] when it is not a JSON object.
LinkMessage decodeMessage(Object? data) => switch (data) {
  final String text => switch (jsonDecode(text)) {
    final LinkMessage message => message,
    _ => throw FormatException('not a link message', text),
  },
  _ => throw const FormatException('binary link message'),
};

/// Bytes as base64.
String encodeBytes(Uint8List bytes) => base64.encode(bytes);

/// Reads [encodeBytes].
Uint8List decodeBytes(Object? json) => base64.decode(json! as String);

/// A nullable timeout in milliseconds.
int? encodeTimeout(Duration? timeout) => timeout?.inMilliseconds;

/// Reads [encodeTimeout].
Duration? decodeTimeout(Object? json) =>
    json == null ? null : Duration(milliseconds: json as int);

/// A list of UUIDs.
List<String> decodeUuids(Object? json) => (json! as List).cast<String>();

/// A scan result; company ids are decimal text.
LinkMessage encodeAdvertisement(BleAdvertisement ad) => {
  'deviceId': ad.deviceId,
  'name': ad.name,
  'rssi': ad.rssi,
  'connectable': ad.connectable,
  'serviceUuids': ad.serviceUuids,
  'manufacturerData': {
    for (final MapEntry(:key, :value) in ad.manufacturerData.entries)
      '$key': encodeBytes(value),
  },
};

/// Reads [encodeAdvertisement].
BleAdvertisement decodeAdvertisement(Object? json) {
  final ad = json! as LinkMessage;
  return BleAdvertisement(
    deviceId: ad['deviceId']! as String,
    name: ad['name'] as String?,
    rssi: ad['rssi']! as int,
    connectable: ad['connectable'] as bool?,
    serviceUuids: decodeUuids(ad['serviceUuids']),
    manufacturerData: {
      for (final MapEntry(:key, :value)
          in (ad['manufacturerData']! as LinkMessage).entries)
        int.parse(key): decodeBytes(value),
    },
  );
}

/// What discovery found.
List<LinkMessage> encodeServices(List<BleServiceInfo> services) => [
  for (final service in services)
    {
      'uuid': service.uuid,
      'characteristics': [
        for (final c in service.characteristics)
          {
            'uuid': c.uuid,
            'properties': [for (final p in c.properties) p.name],
          },
      ],
    },
];

/// Reads [encodeServices].
List<BleServiceInfo> decodeServices(Object? json) => [
  for (final service in (json! as List).cast<LinkMessage>())
    BleServiceInfo(
      uuid: service['uuid']! as String,
      characteristics: [
        for (final c
            in (service['characteristics']! as List).cast<LinkMessage>())
          BleCharacteristicInfo(
            uuid: c['uuid']! as String,
            properties: {
              for (final name in (c['properties']! as List).cast<String>())
                BleCharacteristicProperty.values.byName(name),
            },
          ),
      ],
    ),
];

/// How a Bluetooth link ended.
LinkMessage encodeDisconnect(BleDisconnect why) => {
  'requested': why.requested,
  'reason': why.reason,
  'bondRejected': why.bondRejected,
};

/// Reads [encodeDisconnect].
BleDisconnect decodeDisconnect(Object? json) {
  final why = json! as LinkMessage;
  return BleDisconnect(
    requested: why['requested']! as bool,
    reason: why['reason'] as String?,
    bondRejected: why['bondRejected']! as bool,
  );
}

/// The app's note about the Mac's pairing setting.
LinkMessage? encodeSettingRecord(PairingSettingRecord? record) =>
    record == null ? null : {'previous': record.previous};

/// Reads [encodeSettingRecord].
PairingSettingRecord? decodeSettingRecord(Object? json) => json == null
    ? null
    : PairingSettingRecord(previous: (json as LinkMessage)['previous'] as int?);

/// A failed operation.
LinkMessage encodeError(Object error) => switch (error) {
  BleException(:final code, :final message, :final attError) => {
    'type': 'ble',
    'code': code.name,
    'message': message,
    'attError': ?attError,
  },
  FakeWifiException(:final message) => {'type': 'wifi', 'message': message},
  PairingSettingException(:final failure, :final message) => {
    'type': 'setting',
    'failure': failure.name,
    'message': message,
  },
  _ => {'type': 'other', 'message': '$error'},
};

/// Reads [encodeError] back into the exception the camera threw, or a
/// [RemoteCameraException] for one of another type.
Exception decodeError(Object? json) => switch (json) {
  {'type': 'ble', 'code': final String code, 'message': final String message} =>
    BleException(
      BleErrorCode.values.byName(code),
      message,
      attError: json['attError'] as int?,
    ),
  {'type': 'wifi', 'message': final String message} => FakeWifiException(
    message,
  ),
  {
    'type': 'setting',
    'failure': final String failure,
    'message': final String message,
  } =>
    PairingSettingException(
      PairingSettingFailure.values.byName(failure),
      message,
    ),
  {'message': final String message} => RemoteCameraException(message),
  _ => RemoteCameraException('unreadable error: $json'),
};
