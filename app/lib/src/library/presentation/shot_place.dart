import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/geotag/domain/geotag_controller.dart';
import 'package:grphoto/src/library/domain/library_model.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/shared/scope.dart';

/// Where a shot was taken, and the `PhotoMap.zoom` for a map of it.
typedef PlaceOfShot = ({GrPhotoLocation location, double zoom});

/// Tells its [builder] where the shot was taken: the location the camera saved
/// with it, or else the place background geotagging gives the photo when it is
/// downloaded ([GeotagController.backgroundPlace]), while that is on for the
/// camera. Null for a shot with neither.
class ShotPlace extends StatefulWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.model,
    required this.builder,
    super.key,
  });

  /// The camera of [shot]; null without one, which has no history to ask.
  final String? serial;
  final Shot shot;
  final LibraryModel model;
  final Widget Function(BuildContext context, PlaceOfShot? place) builder;

  @override
  State<ShotPlace> createState() => _ShotPlaceState();
}

class _ShotPlaceState extends State<ShotPlace> {
  late GeotagController _geotag;

  /// The camera, shot and capture time [_fromHistory] was asked for; null
  /// when the history is not asked.
  (String, String, DateTime)? _asked;

  GrPhotoLocation? _fromHistory;

  /// The location the camera saved with the shot: with the file shown, or
  /// with the other half of a pair.
  GrPhotoLocation? get _saved {
    final shot = widget.shot;
    for (final file in [shot.primary, ...shot.files]) {
      final location = widget.model.info(file)?.location;
      if (location != null) return location;
    }
    return null;
  }

  /// \[design\] The streets around a location the camera saved; the part of
  /// town around one from the history, which records a place only now and then.
  PlaceOfShot? get _place => switch ((_saved, _fromHistory)) {
    (final saved?, _) => (location: saved, zoom: 14),
    (_, final recorded?) => (location: recorded, zoom: 12),
    _ => null,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _geotag = Provided.of(context);
    _askHistory();
  }

  @override
  void didUpdateWidget(ShotPlace old) {
    super.didUpdateWidget(old);
    // Also when the camera's answer about the shot arrives: what this is in
    // builds again then.
    _askHistory();
  }

  /// Asks the location history where the shot was taken, once. Skips a shot
  /// the camera saved a location with, a movie (which gets none at download)
  /// and a shot whose capture time is not known yet.
  void _askHistory() {
    final shot = widget.shot;
    final serial = widget.serial;
    final taken = widget.model.info(shot.primary)?.taken;
    final asking =
        serial == null || taken == null || shot.isVideo || _saved != null
        ? null
        : (serial, shot.key, taken);
    if (asking == _asked) return;
    _asked = asking;
    _fromHistory = null;
    if (asking == null) return;
    unawaited(_lookUp(asking));
  }

  Future<void> _lookUp((String, String, DateTime) asking) async {
    final (serial, _, taken) = asking;
    final fix = await _geotag.backgroundPlace(serial, taken);
    if (!mounted || asking != _asked || fix == null) return;
    setState(() => _fromHistory = GrPhotoLocation(fix.latitude, fix.longitude));
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _place);
}
