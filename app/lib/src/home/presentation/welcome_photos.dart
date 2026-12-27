import 'dart:async';

import 'package:grphoto/src/shared/widgets/sample_photos.dart';
import 'package:material_ui/material_ui.dart';

/// GR Photo's own photos ([samplePhotos]) one after another, each fading in
/// over the one before \[design\]. Where the system asks for less motion
/// the next photo takes its place at once.
class WelcomePhotos extends StatefulWidget {
  const new({super.key});

  @override
  State<WelcomePhotos> createState() => _WelcomePhotosState();
}

class _WelcomePhotosState extends State<WelcomePhotos>
    with SingleTickerProviderStateMixin {
  /// From one photo starting to fade in to the next doing so, and how
  /// long fading in takes.
  static const Duration _perPhoto = Duration(seconds: 6);
  static const Duration _fadeIn = Duration(milliseconds: 1200);

  /// How far the photo shown has faded in. At 1 the photos are rebuilt,
  /// which takes away the one underneath.
  late final AnimationController _arrival =
      AnimationController(vsync: this, duration: _fadeIn, value: 1)
        ..addStatusListener((status) {
          if (status.isCompleted) setState(() {});
        });
  late final CurvedAnimation _opacity = CurvedAnimation(
    parent: _arrival,
    curve: Curves.easeInOut,
  );
  late final Timer _turns;

  /// Which of [samplePhotos] is shown, and which one it is fading in over.
  int _shown = 0;
  int _under = 0;

  bool _decodingAhead = false;

  @override
  void initState() {
    super.initState();
    _turns = Timer.periodic(_perPhoto, (_) => _showNext());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_decodingAhead) return;
    _decodingAhead = true;
    _decodeNext();
  }

  /// Decodes the photo after the one shown before its turn, so it fades in
  /// from its start rather than appearing partway through. One at a time:
  /// each is some 11 MB decoded.
  void _decodeNext() {
    final next = samplePhotos[(_shown + 1) % samplePhotos.length];
    unawaited(precacheImage(AssetImage(next.asset), context));
  }

  @override
  void dispose() {
    _turns.cancel();
    _opacity.dispose();
    _arrival.dispose();
    super.dispose();
  }

  void _showNext() {
    setState(() {
      _under = _shown;
      _shown = (_shown + 1) % samplePhotos.length;
    });
    _decodeNext();
    if (MediaQuery.disableAnimationsOf(context)) {
      _arrival.value = 1;
    } else {
      _arrival.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    key: const Key('cameras-welcome-photos'),
    fit: StackFit.expand,
    children: [
      if (!_arrival.isCompleted)
        KeyedSubtree(key: const ValueKey('under'), child: _photo(_under)),
      FadeTransition(
        key: const ValueKey('shown'),
        opacity: _opacity,
        child: _photo(_shown),
      ),
    ],
  );

  static Widget _photo(int index) => Image.asset(
    samplePhotos[index].asset,
    fit: BoxFit.cover,
    excludeFromSemantics: true,
  );
}
