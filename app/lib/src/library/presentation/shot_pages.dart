import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/l10n/l10n.dart';
import 'package:grphoto/src/connection/domain/idle_disconnect.dart';
import 'package:grphoto/src/library/domain/shot.dart';
import 'package:grphoto/src/library/presentation/library_context.dart';
import 'package:grphoto/src/library/presentation/movie_scrubber.dart';
import 'package:grphoto/src/library/presentation/shot_cell.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// A photo to look at up close: a pinch zooms, and a drag then moves it.
class PhotoPage extends StatefulWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.immersed,
    required this.headerVisibility,
    required this.onHold,
    required this.onTap,
    super.key,
    this.doubleClickZooms = false,
    this.transform,
  });

  final String serial;
  final Shot shot;

  /// A double click zooms in on where it is, and out again. With it a tap
  /// that is part of one is told late, so it isn't for a page with [onTap].
  final bool doubleClickZooms;

  /// How far the photo is zoomed in and moved, for pages that share it; null
  /// keeps it to this page.
  final TransformationController? transform;

  /// 0 with the photo below the header or in a place of its own, 1 with the
  /// whole screen, where it reaches under the header.
  final Animation<double> immersed;

  /// How much of the header is there, from 0 to 1.
  final Animation<double> headerVisibility;

  /// Whether the photo keeps drags to itself: it is zoomed in, where a
  /// drag moves it, or two fingers are on it for a pinch.
  final ValueChanged<bool> onHold;

  /// Null where a tap does nothing.
  final VoidCallback? onTap;

  @override
  State<PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<PhotoPage> {
  late final TransformationController _transform =
      widget.transform ?? TransformationController();
  bool _zoomed = false;

  final _fingers = <int>{};

  /// The finger that may be tapping, as it went down; null once it moved
  /// away or another finger joined it.
  PointerDownEvent? _tapping;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransform);
  }

  @override
  void dispose() {
    _transform.removeListener(_onTransform);
    if (widget.transform == null) _transform.dispose();
    super.dispose();
  }

  void _onTransform() {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
    _reportHold();
  }

  /// About the scale at which a photo in a window shows its own pixels
  /// \[design\].
  static const _doubleClickScale = 3.0;

  void _zoomAt(Offset point) => _transform.value = _zoomed
      ? Matrix4.identity()
      : (Matrix4.identity()
          ..translateByDouble(
            point.dx * (1 - _doubleClickScale),
            point.dy * (1 - _doubleClickScale),
            0,
            1,
          )
          ..scaleByDouble(_doubleClickScale, _doubleClickScale, 1, 1));

  void _reportHold() => widget.onHold(_zoomed || _fingers.length > 1);

  void _onFingerDown(PointerDownEvent event) {
    _fingers.add(event.pointer);
    _tapping = _fingers.length == 1 ? event : null;
    _reportHold();
  }

  void _onFingerMove(PointerMoveEvent event) {
    final down = _tapping;
    if (down == null) return;
    if ((event.position - down.position).distance > kTouchSlop) {
      _tapping = null;
    }
  }

  void _onFingerUp(PointerUpEvent event) {
    final down = _tapping;
    _onFingerGone(event);
    if (down != null && event.timeStamp - down.timeStamp < kLongPressTimeout) {
      widget.onTap?.call();
    }
  }

  void _onFingerGone(PointerEvent event) {
    _fingers.remove(event.pointer);
    _tapping = null;
    _reportHold();
  }

  @override
  Widget build(BuildContext context) {
    final shot = widget.shot;
    return Semantics(
      onTap: widget.onTap,
      // Taps are told from pinches and drags here, not by a tap
      // recogniser: that one would contend with every pinch and drag for
      // its first movements, which the photo would then not follow.
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onFingerDown,
        onPointerMove: _onFingerMove,
        onPointerUp: _onFingerUp,
        onPointerCancel: _onFingerGone,
        child: CameraImage(
          serial: widget.serial,
          file: shot.primary,
          size: GrImageSize.view,
          fit: BoxFit.contain,
          // Only a JPEG's full file decodes; a DNG stays at its preview.
          sharper: shot.jpeg != null ? GrImageSize.full : null,
          wantSharper: _zoomed,
          // For the whole screen, which the photo gets in full screen,
          // rather than once more for each size on the way there.
          decodeSize: MediaQuery.sizeOf(context),
          // Detail for zooming in, without decoding all 26 megapixels.
          zoomHeadroom: 3,
          // The grid already loaded this `view`; no smaller stand-in that
          // would be swapped out.
          showProgress: true,
          // The mark is outside the zoomed picture, so it keeps its corner.
          builder:
              (context, image, {required aspectRatio, required sharpening}) =>
                  Stack(
                    fit: StackFit.expand,
                    children: [
                      GestureDetector(
                        excludeFromSemantics: true,
                        onDoubleTapDown: widget.doubleClickZooms
                            ? (d) => _zoomAt(d.localPosition)
                            : null,
                        child: InteractiveViewer(
                          transformationController: _transform,
                          minScale: 1,
                          maxScale: 6,
                          child: SizedBox.expand(child: image),
                        ),
                      ),
                      if (sharpening)
                        _Sharpening(
                          aspectRatio: aspectRatio,
                          immersed: widget.immersed,
                          headerVisibility: widget.headerVisibility,
                        ),
                    ],
                  ),
        ),
      ),
    );
  }
}

/// Marks the picture shown as a stand-in for the sharper copy on its way, in
/// the corner of the photo as fitted to its page. [aspectRatio] is its width
/// over its height; null takes the page's corner.
class _Sharpening extends StatelessWidget {
  const new({
    required this.aspectRatio,
    required this.immersed,
    required this.headerVisibility,
  });

  final double? aspectRatio;

  final Animation<double> immersed;

  final Animation<double> headerVisibility;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final page = constraints.biggest;
      final ratio = aspectRatio;
      final photo = ratio == null
          ? page
          : applyBoxFit(BoxFit.contain, Size(ratio, 1), page).destination;
      final safe = MediaQuery.paddingOf(context);
      return AnimatedBuilder(
        animation: Listenable.merge([immersed, headerVisibility]),
        builder: (context, mark) => Stack(
          children: [
            PositionedDirectional(
              // With the whole screen the page reaches under the status bar,
              // the camera cut-out and the header.
              top:
                  max(
                    (page.height - photo.height) / 2,
                    (safe.top + kToolbarHeight * headerVisibility.value) *
                        immersed.value,
                  ) +
                  12,
              end:
                  max(
                    (page.width - photo.width) / 2,
                    max(safe.left, safe.right),
                  ) +
                  12,
              child: mark!,
            ),
          ],
        ),
        child: IgnorePointer(
          child: Semantics(
            label: context.l10n.viewerSharpening,
            child: Container(
              key: const Key('viewer-sharpening'),
              width: 30,
              height: 30,
              padding: const EdgeInsets.all(8),
              decoration: const BoxDecoration(
                color: GrColors.photoBadgeScrim,
                shape: BoxShape.circle,
              ),
              child: const CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// A movie, copied from the camera when Play is first pressed.
class VideoPage extends StatefulWidget {
  const new({
    required this.serial,
    required this.shot,
    required this.active,
    required this.immersed,
    super.key,
    this.playKey,
    this.compact = false,
  });

  final String serial;
  final Shot shot;

  /// Tells of each press of a key that plays and pauses the movie.
  final Listenable? playKey;

  /// Only the page on screen plays.
  final bool active;

  /// 0 on the app's background, 1 with the whole screen, on black.
  final Animation<double> immersed;

  /// Smaller controls, for a movie no larger than a card.
  final bool compact;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  late final LibraryContext _library = Provided.of(context);
  late final IdleDisconnect _idle;
  VideoPlayerController? _video;
  MovieDownload? _download;
  _MovieProblem? _problem;

  /// Set while Play waits for the camera to confirm the movie, so a
  /// second tap can't start a second copy or player.
  bool _checking = false;

  /// Keeps the movie's copy on disk while the page shows: the player
  /// reads the file without asking the cache again.
  CacheHold? _movieHold;

  @override
  void initState() {
    super.initState();
    _idle = Provided.of(context);
    widget.playKey?.addListener(_playOrPause);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _movieHold ??= _library.movies.hold(widget.serial, widget.shot.primary);
  }

  /// Set while a movie copy or playback keeps the camera's Wi-Fi up.
  VoidCallback? _release;

  void _holdWhileBusy() {
    final busy = _download != null || (_video?.value.isPlaying ?? false);
    if (busy && _release == null) {
      _release = _idle.hold();
    } else if (!busy && _release != null) {
      _release!();
      _release = null;
    }
  }

  /// Every change of [_download] or [_video] goes through here.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _holdWhileBusy();
  }

  @override
  void didUpdateWidget(VideoPage old) {
    super.didUpdateWidget(old);
    if (!widget.active) unawaited(_video?.pause());
    if (old.playKey == widget.playKey) return;
    old.playKey?.removeListener(_playOrPause);
    widget.playKey?.addListener(_playOrPause);
  }

  @override
  void dispose() {
    widget.playKey?.removeListener(_playOrPause);
    _movieHold?.release();
    _release?.call();
    _download?.cancel();
    final video = _video;
    if (video != null) {
      video.removeListener(_holdWhileBusy);
      unawaited(_disposePlayer(video));
    }
    super.dispose();
  }

  /// Plays the cached copy, copying the movie from the camera first. While
  /// connected, the camera first confirms the cached copy is of the movie
  /// now at its path (the library drops it otherwise).
  Future<void> _play() async {
    if (_checking || _download != null || _video != null) return;
    final file = widget.shot.primary;
    setState(() {
      _checking = true;
      _problem = null;
    });
    await _library.model.ensureInfo(file);
    if (!mounted) return;
    setState(() => _checking = false);
    var local = _library.movies.cached(widget.serial, file);
    if (local == null) {
      final link = _library.link.value;
      if (link == null || link.serial != widget.serial) return;
      final download = _library.movies.download(link, file);
      setState(() {
        _download = download;
        _problem = null;
      });
      // Only the attempt still on screen may change the page: a cancelled
      // one settles later, possibly after Play started a new attempt.
      bool current() => mounted && identical(_download, download);
      try {
        local = await download.done;
      } on MovieDownloadCancelled {
        if (current()) setState(() => _download = null);
        return;
      } on Object {
        if (!current()) return;
        setState(() {
          _download = null;
          _problem = _MovieProblem.copyFailed;
        });
        return;
      }
      if (!current()) return;
    }
    final controller = VideoPlayerController.file(local)
      ..addListener(_holdWhileBusy);
    setState(() {
      _download = null;
      _video = controller;
      _problem = null;
    });
    try {
      await controller.initialize();
      if (!mounted || !widget.active) return;
      await controller.play();
      if (mounted) setState(() {});
    } on Object {
      unawaited(_disposePlayer(controller));
      if (!mounted) return;
      setState(() {
        _video = null;
        _problem = _MovieProblem.unplayable;
      });
    }
  }

  /// A player that failed to initialise may fail to dispose too; there is
  /// nothing left to release then.
  Future<void> _disposePlayer(VideoPlayerController controller) async {
    try {
      await controller.dispose();
    } on Object {
      return;
    }
  }

  void _playOrPause() {
    final video = _video;
    if (video == null) {
      unawaited(_play());
    } else if (video.value.isInitialized) {
      unawaited(video.value.isPlaying ? video.pause() : video.play());
    }
  }

  void _cancel() {
    _download?.cancel();
    setState(() => _download = null);
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    if (video != null && video.value.isInitialized) {
      return GestureDetector(
        onTap: _playOrPause,
        child: Center(
          child: AspectRatio(
            aspectRatio: video.value.aspectRatio,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [VideoPlayer(video), MovieScrubber(video)],
            ),
          ),
        ),
      );
    }
    final download = _download;
    return Stack(
      fit: StackFit.expand,
      children: [
        CameraImage(
          serial: widget.serial,
          file: widget.shot.primary,
          size: GrImageSize.thumb,
          fit: BoxFit.contain,
        ),
        Center(
          child: Padding(
            padding: EdgeInsets.all(widget.compact ? 8 : 24),
            child: download != null
                ? _Copying(
                    download: download,
                    compact: widget.compact,
                    onCancel: _cancel,
                  )
                : video != null || _checking
                ? _OverPhoto(
                    compact: widget.compact,
                    child: const CircularProgressIndicator(color: Colors.white),
                  )
                : ValueListenableBuilder(
                    valueListenable: _library.link,
                    builder: (context, link, _) => _PlayPrompt(
                      immersed: widget.immersed,
                      compact: widget.compact,
                      canPlay:
                          link?.serial == widget.serial ||
                          _library.movies.cached(
                                widget.serial,
                                widget.shot.primary,
                              ) !=
                              null,
                      problem: _problem,
                      onPlay: () => unawaited(_play()),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

enum _MovieProblem { copyFailed, unplayable }

/// Play, over the movie's still, and why it can't play. The reason turns
/// white as the movie takes the whole screen ([immersed] at 1), where black
/// surrounds it in every theme.
class _PlayPrompt extends StatelessWidget {
  const new({
    required this.canPlay,
    required this.problem,
    required this.immersed,
    required this.compact,
    required this.onPlay,
  });

  final bool canPlay;
  final _MovieProblem? problem;
  final Animation<double> immersed;
  final bool compact;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final c = GrColors.of(context);
    final l10n = context.l10n;
    final note = switch (problem) {
      _MovieProblem.copyFailed => l10n.viewerMovieCopyFailed,
      _MovieProblem.unplayable => l10n.viewerMovieUnplayable,
      null when !canPlay => l10n.viewerConnectToPlay,
      null => null,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filled(
          key: const ValueKey('viewer-play'),
          iconSize: compact ? 24 : 36,
          tooltip: l10n.viewerPlay,
          onPressed: canPlay ? onPlay : null,
          icon: const Icon(Icons.play_arrow_rounded),
        ),
        if (note != null) ...[
          const SizedBox(height: 10),
          AnimatedBuilder(
            animation: immersed,
            builder: (context, _) => Text(
              note,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color.lerp(c.t2, Colors.white70, immersed.value),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A panel over the movie's still, on a scrim that lets its white content
/// read on a bright frame and a dark one.
class _OverPhoto extends StatelessWidget {
  const new({required this.compact, required this.child});

  final bool compact;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: GrColors.photoBadgeScrim,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(padding: EdgeInsets.all(compact ? 12 : 20), child: child),
  );
}

/// Progress while the movie is copied from the camera, with Cancel.
class _Copying extends StatelessWidget {
  const new({
    required this.download,
    required this.compact,
    required this.onCancel,
  });

  final MovieDownload download;
  final bool compact;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => _OverPhoto(
    compact: compact,
    child: ValueListenableBuilder(
      valueListenable: download.progress,
      builder: (context, fraction, _) => Column(
        key: const ValueKey('viewer-movie-copy'),
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: compact ? 28 : 48,
            child: CircularProgressIndicator(
              value: fraction,
              color: Colors.white,
              backgroundColor: Colors.white24,
            ),
          ),
          SizedBox(height: compact ? 6 : 12),
          Text(
            fraction == null
                ? context.l10n.viewerCopying
                : context.l10n.viewerCopyingProgress(fraction),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white),
          ),
          SizedBox(height: compact ? 0 : 4),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              visualDensity: compact ? VisualDensity.compact : null,
              minimumSize: compact ? const Size(0, 28) : null,
              tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
            ),
            onPressed: onCancel,
            child: Text(context.l10n.viewerCancel),
          ),
        ],
      ),
    ),
  );
}
