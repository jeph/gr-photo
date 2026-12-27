import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/connection_controller.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/looks/domain/look_save_exception.dart';
import 'package:grphoto/src/looks/domain/looks_store.dart';
import 'package:grphoto/src/looks/presentation/look_photo.dart';
import 'package:grphoto/src/looks/presentation/look_spec.dart';
import 'package:grphoto/src/looks/presentation/look_widgets.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/widgets/image_orientation.dart';
import 'package:grphoto/src/shared/widgets/toast.dart';
import 'package:grphoto/src/shared/window/desktop_layout.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the connected or saved camera can say which Image Control [shot]
/// was taken with.
bool canReadImageControl(BuildContext context, Shot shot) =>
    !shot.isVideo &&
    Provided.of<ConnectionController>(context).body
        .supports(CameraFeature.imageControlRead);

/// The Image Control the photo was shot with, read from the camera once, and
/// Save look (GR WORLD's "save image control from images"). Hidden while the
/// camera is not connected or has none for the photo. Another photo needs
/// another key.
class ShotImageControl extends StatefulWidget {
  const new({
    required this.shot,
    required this.loading,
    required this.builder,
    super.key,
  });

  final Shot shot;

  /// Shows while the camera is asked.
  final Widget loading;

  /// Shows the [Look] read. Save look is null while one is being saved.
  final Widget Function(BuildContext, Look, VoidCallback? onSaveLook) builder;

  @override
  State<ShotImageControl> createState() => _ShotImageControlState();
}

class _ShotImageControlState extends State<ShotImageControl> {
  late final LibraryContext _library = Provided.of(context);
  Look? _look;

  bool _reading = false;
  bool _saving = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final link = _library.link.value;
    if (link == null) return;
    _reading = true;
    unawaited(_read(link));
  }

  Future<void> _read(CameraLibrary link) async {
    Look? look;
    try {
      look = await link.imageControl(widget.shot.primary);
    } on Object {
      // No Image Control for this file, or the camera did not answer: the
      // row hides; the camera layer traced the exchange.
    }
    if (!mounted) return;
    setState(() {
      _look = look;
      _reading = false;
    });
  }

  /// The picture to keep with a look saved from the shot, and the layout of
  /// the JPEG it shows as: the full JPEG reduced to [longSide] pixels on its
  /// long side, or else the camera's own preview, which is small and in the
  /// sensor's layout. Nulls when the camera sends neither.
  Future<(Uint8List?, JpegLayout?)> _photoToKeep(int longSide) async {
    final serial = _library.model.serial;
    if (serial == null) return (null, null);
    Future<Uint8List?> load(CameraFile file, GrImageSize size) => _library
        .images
        .load(serial, file, size)
        .future
        .then<Uint8List?>((b) => b, onError: (Object _) => null);

    final jpeg = widget.shot.jpeg;
    final full = jpeg == null ? null : await load(jpeg, GrImageSize.full);
    final smaller = full == null
        ? null
        : await lookPhotoOf(full, longSide: longSide);
    if (smaller != null) return (smaller, readJpegLayout(full!));
    final view = await load(widget.shot.primary, GrImageSize.view);
    return (view, view == null ? null : readJpegLayout(view));
  }

  Future<void> _save(Look look) async {
    final l10n = context.l10n;
    final store = Provided.of<LooksStore>(context);
    final connection = Provided.of<ConnectionController>(context);
    final toasts = Toasts.of(context);
    final name = await askLookName(context, initial: lookBaseLabel(l10n, look));
    if (name == null || !mounted) return;
    setState(() => _saving = true);
    final file = widget.shot.primary;
    final (photo, layout) = await _photoToKeep(
      lookRendererFor(connection.body).pictureLongSide,
    );
    // How the camera was held is in the shot's info.
    final info = photo == null
        ? null
        : _library.model.info(file) ?? await _library.model.ensureInfo(file);
    try {
      await store.add(
        name: name,
        data: look.toBytes(),
        source: file.name,
        photo: photo,
        photoOrientation: photo == null
            ? null
            : orientationToApply(layout, info?.orientation),
      );
      toasts.done(l10n.looksSaved(name));
    } on LookConflict catch (conflict) {
      if (mounted) unawaited(showLookConflict(context, conflict));
    } on LookSaveException {
      toasts.failed(l10n.looksSaveFailed(name, thisDevice));
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final look = _look;
    if (look == null) {
      return _reading ? widget.loading : const SizedBox.shrink();
    }
    return widget.builder(
      context,
      look,
      _saving ? null : () => unawaited(_save(look)),
    );
  }
}
