import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';

/// A look in the user's library: an Image Control under a name the user chose.
@immutable
final class SavedLook {
  const new({
    required this.id,
    required this.name,
    required this.data,
    required this.created,
    this.source,
    this.photoData,
    this.photoOrientation,
  });

  final String id;
  final String name;

  /// The Image Control blob, as the camera's slots and `/imgctrl` carry it.
  final Uint8List data;
  final DateTime created;

  /// Where the look came from, as the list shows it ("From …"): the file
  /// name of the camera photo it was saved from, or the slot (`C1`) it was
  /// read from; null for a look made in the app.
  final String? source;

  /// The Image Control blob the look's photo was developed with, which stays
  /// as it was when the look is edited; null for a look without a photo or
  /// saved before GR Photo kept this.
  final Uint8List? photoData;

  /// The EXIF orientation (1–8) that shows the look's photo upright: a
  /// camera stores its previews in the sensor's layout however it was
  /// held (`orientationToApply`). Null shows the photo as stored: a look
  /// without a photo, or one saved before GR Photo kept this.
  final int? photoOrientation;

  /// [data] read as a look; null when it is not one.
  Look? get look => Look.fromBytes(data);

  /// [photoData] read as a look; null when it is not known.
  Look? get photoLook => switch (photoData) {
    final data? => Look.fromBytes(data),
    null => null,
  };

  /// For telling whether two looks are the same; null when [data] is not a
  /// look.
  LookSettings? get settings => look?.settings;

  SavedLook copyWith({String? name, Uint8List? data}) => SavedLook(
    id: id,
    name: name ?? this.name,
    data: data ?? this.data,
    created: created,
    source: source,
    photoData: photoData,
    photoOrientation: photoOrientation,
  );
}
