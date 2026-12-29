import 'dart:async';

import 'package:gr_camera/gr_camera.dart';
import 'package:grphoto/src/map/domain/map_network.dart';
import 'package:grphoto/src/map/presentation/map_style.dart';
import 'package:grphoto/src/shared/scope.dart';
import 'package:grphoto/src/shared/theme/tokens.dart';
import 'package:maplibre/maplibre.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// A map with a pin on [place], where a photo was taken.
///
/// The map is a picture to look at \[design\]: it is not dragged, zoomed or
/// turned, so that a drag over it scrolls the screen it is on.
///
/// MapLibre draws it from OpenFreeMap's tiles, fetched over the internet:
/// the only traffic of GR Photo that does not go to a camera
/// ([MapNetwork]). Without a connection a map seen before is drawn from what
/// was kept of it, and any other place's pin stands on the empty ground of
/// the theme until there is one.
class PhotoMap extends StatefulWidget {
  const new({required this.place, required this.zoom, super.key});

  final GrPhotoLocation place;

  /// MapLibre's zoom level: 14 shows the streets around [place], 12 the
  /// part of town.
  final double zoom;

  @override
  State<PhotoMap> createState() => _PhotoMapState();
}

class _PhotoMapState extends State<PhotoMap> {
  /// The style's template, once the map can be drawn: its requests are
  /// routed first.
  late final Future<String> _template = () async {
    await Provided.of<MapNetwork>(context).useInternet();
    return await loadMapStyleTemplate();
  }();

  @override
  Widget build(BuildContext context) {
    final colors = GrColors.of(context);
    return ColoredBox(
      // The map's ground, until its tiles are drawn.
      color: colors.s2,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder(
            future: _template,
            builder: (context, template) {
              final style = template.data;
              return style == null
                  ? const SizedBox.shrink()
                  : _map(colors, style);
            },
          ),
          IgnorePointer(
            child: Center(
              child: FractionalTranslation(
                translation: const Offset(0, -0.5),
                child: CustomPaint(
                  size: const Size(30, 40),
                  painter: _PinPainter(
                    fill: colors.accent,
                    dot: colors.accentInk,
                    outline: colors.brightness == Brightness.dark
                        ? const Color(0x8C000000)
                        : const Color(0xE6FFFFFF),
                  ),
                ),
              ),
            ),
          ),
          const Align(alignment: Alignment.bottomRight, child: _Credits()),
        ],
      ),
    );
  }

  Widget _map(GrColors colors, String style) => MapLibreMap.withCamera(
    camera: CameraPosition(
      center: Geographic(
        lon: widget.place.longitude,
        lat: widget.place.latitude,
      ),
      zoom: widget.zoom,
      bearing: 0,
      pitch: 0,
    ),
    options: MapOptions(
      style: MapStyle.json(mapStyle(style, colors)),
      gestures: const MapGestures.none(),
      loadColor: colors.s2,
    ),
  );
}

/// Whose map it is, which the licenses of the data want read on the map.
class _Credits extends StatelessWidget {
  const new();

  static const _links = [
    ('OpenFreeMap', 'https://openfreemap.org'),
    ('© OpenMapTiles', 'https://www.openmaptiles.org'),
    ('© OpenStreetMap', 'https://www.openstreetmap.org/copyright'),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = GrColors.of(context);
    return ColoredBox(
      color: colors.s1.withValues(alpha: 0.75),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: Wrap(
          spacing: 4,
          children: [
            for (final (name, url) in _links)
              Semantics(
                link: true,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => unawaited(launchUrl(Uri.parse(url))),
                    child: Text(
                      name,
                      style: TextStyle(fontSize: 9, color: colors.t2),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PinPainter extends CustomPainter {
  const new({required this.fill, required this.dot, required this.outline});

  final Color fill;
  final Color dot;

  /// Sets the pin off from a map of its own colour.
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final radius = w / 2 - 1;
    final head = Offset(w / 2, radius + 1);
    // From the tip up one side, around the head and down the other.
    final drop = Path()
      ..moveTo(w / 2, h - 0.5)
      ..cubicTo(w * 0.42, h * 0.82, 1, h * 0.60, 1, head.dy)
      ..arcToPoint(Offset(w - 1, head.dy), radius: Radius.circular(radius))
      ..cubicTo(w - 1, h * 0.60, w * 0.58, h * 0.82, w / 2, h - 0.5)
      ..close();
    canvas
      ..drawPath(drop, Paint()..color = fill)
      ..drawPath(
        drop,
        Paint()
          ..color = outline
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      )
      ..drawCircle(head, w / 6, Paint()..color = dot);
  }

  @override
  bool shouldRepaint(_PinPainter old) =>
      old.fill != fill || old.dot != dot || old.outline != outline;
}
