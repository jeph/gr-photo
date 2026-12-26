import 'dart:async';

import 'package:gr_camera/gr_camera.dart';

/// A short technical code to show after a message: the camera's `errCode`,
/// an HTTP status or a Bluetooth error category. Null when [error] has none.
String? cameraErrorCode(Object error) => switch (error) {
  GrApiException(:final errCode) => '$errCode',
  GrHttpException(httpStatus: final status?) => 'HTTP $status',
  BleException(:final code) => code.name,
  GrSessionException(cause: final cause?) => cameraErrorCode(cause),
  TimeoutException() => 'timeout',
  _ => null,
};
