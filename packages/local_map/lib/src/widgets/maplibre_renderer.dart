import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ihs_maplibre_view/ihs_maplibre_view.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import '../api/position.dart';
import '../services/offline_geocoder.dart' show GeocoderResult;
import '../config/map_config.dart';
import '../controller/local_map_controller.dart';
import '../services/map_camera_bounds.dart';
import '../services/maplibre_style.dart';
import '../services/mbtiles_sources.dart'
    show readMbtilesMaxZoom, resolveExtraSourcePath;
import 'map_attribution.dart';
import 'map_view.dart' show MapLayerStyle;

/// Zoomstufe, bei der die Hülle [south]/[west]–[north]/[east] in eine Fläche
/// von [width] × [height] logischen Pixeln passt (Web-Mercator, 512er
/// Kacheln wie MapLibre), höchstens [maxZoom].
@visibleForTesting
double fitZoom({
  required double south,
  required double west,
  required double north,
  required double east,
  required double width,
  required double height,
  required double maxZoom,
}) {
  double mercY(double lat) {
    final s = math.sin(lat.clamp(-85.05, 85.05) * math.pi / 180);
    return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
  }

  final dx = ((east - west) / 360).abs();
  final dy = (mercY(south) - mercY(north)).abs();
  if (dx == 0 && dy == 0) return maxZoom;
  final zx = dx == 0 ? maxZoom : math.log(width / 512 / dx) / math.ln2;
  final zy = dy == 0 ? maxZoom : math.log(height / 512 / dy) / math.ln2;
  return math.min(math.min(zx, zy), maxZoom);
}

/// Zeichnet den Positionspfeil wie bei flutter_map: Kreis in [fill] mit
/// Schatten, darin ein Navigationspfeil in [arrow] nach oben. [size] in
/// logischen Pixeln, gerastert mit [pixelRatio]. Ergebnis: vormultipliziertes
/// RGBA, wie MapLibre es will.
Future<(Uint8List, int)> renderPositionArrow({
  required Color fill,
  required Color arrow,
  double size = 42,
  double pixelRatio = 2,
}) async {
  final px = (size * pixelRatio).round();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(pixelRatio);
  final c = Offset(size / 2, size / 2);
  final r = size / 2 - 4;
  canvas.drawCircle(
    c.translate(0, 2),
    r,
    Paint()
      ..color = const Color(0x44000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
  );
  canvas.drawCircle(c, r, Paint()..color = fill);
  // Icons.navigation nachgebaut: Spitze oben, Kerbe unten.
  final a = r * 0.55;
  final path = Path()
    ..moveTo(c.dx, c.dy - a)
    ..lineTo(c.dx + a * 0.72, c.dy + a)
    ..lineTo(c.dx, c.dy + a * 0.55)
    ..lineTo(c.dx - a * 0.72, c.dy + a)
    ..close();
  canvas.drawPath(path, Paint()..color = arrow);
  final image = await recorder.endRecording().toImage(px, px);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return (data!.buffer.asUint8List(), px);
}

/// Die Karte mit MapLibre Native ([MapRenderer.maplibre]), als Platform View
/// von ivi-homescreen. Zeichnet Kacheln, Höhenlinien, Route, Verkehr, Start,
/// Ziel, Hervorhebung und die eigene Position; die Kamera folgt wie bei
/// flutter_map. Geht etwas schief (keine Platform Views, Stil nicht geladen),
/// meldet [onFailed] - [MapView] zeichnet dann mit flutter_map.
class MapLibreRenderer extends StatefulWidget {
  const MapLibreRenderer({
    super.key,
    required this.mbtilesPath,
    required this.config,
    required this.controller,
    required this.layerStyle,
    required this.navigationAnchor,
    required this.followAnimation,
    required this.onFailed,
  });

  final String? mbtilesPath;
  final MapConfig? config;
  final LocalMapController? controller;
  final MapLayerStyle layerStyle;
  final double navigationAnchor;
  final Duration followAnimation;
  final ValueChanged<String> onFailed;

  /// Schlüssel der nativen Karte: Sie überlebt einen Seitenwechsel, die
  /// nächste [MapLibreRenderer] übernimmt sie mit Kacheln und Kamera.
  static const String mapKey = 'local_map';

  static MaplibreNativeApi _api = FfiMaplibreNativeApi();

  /// Für Tests: eine eigene native Schnittstelle statt der Bibliothek, und
  /// keine geparkte Karte von vorher.
  @visibleForTesting
  static void debugUseApi(MaplibreNativeApi api) {
    _api = api;
    _appliedStyle = null;
    _cameraPlaced = false;
  }

  /// Ob die native Bibliothek da ist. Ob die Shell Platform Views kann,
  /// zeigt sich erst beim Anlegen ([onFailed]).
  static bool get available => _api.register();

  /// Stil, den die geparkte Karte schon hat - dann wird er nicht neu gesetzt
  /// (sonst lädt MapLibre alle Kacheln neu).
  static String? _appliedStyle;

  /// Kamera schon einmal gesetzt: eine übernommene Karte behält ihre.
  static bool _cameraPlaced = false;

  @override
  State<MapLibreRenderer> createState() => _MapLibreRendererState();
}

class _MapLibreRendererState extends State<MapLibreRenderer>
    implements LocalMapViewHandle {
  MaplibreNativeApi get _api => MapLibreRenderer._api;

  LocalMapController? _ownedController;
  LocalMapController get _controller =>
      widget.controller ?? (_ownedController ??= LocalMapController());
  late MapConfig _config;

  /// Höchste Zoomstufe wie bei flutter_map: aus den Metadaten der Kacheln,
  /// mindestens bis [MapConfig.overzoomUntil] ([effectiveMaxZoom]).
  late double _maxZoom;

  int? _viewId;
  String? _styleJson;
  String? _error;
  Size _size = Size.zero;

  /// Zoom, wie ihn die Karte gerade hat (Start, Knöpfe, Gesten, Folgen), in
  /// Stufen von local_map (flutter_map, 256er Kacheln).
  late double _zoom;

  /// [_zoom] in Stufen von MapLibre (512er Kacheln).
  double get _mlZoom => _zoom + maplibreZoomOffset;
  bool _zoomOnFollow = true;
  LatLng? _center;

  // Zuletzt gesendete Overlay-Daten, um Doppeltes zu sparen.
  final Map<String, String> _sent = {};

  @override
  void initState() {
    super.initState();
    _config = widget.config ?? MapConfig.defaults;
    _maxZoom = _config.maxZoom;
    _zoom = _config.initialZoom;
    _center = _config.center ?? fallbackCenter;
    _controller.attachView(this);
    _controller.addListener(_pushOverlays);
    _loadStyle();
  }

  @override
  void dispose() {
    _controller.removeListener(_pushOverlays);
    _controller.detachView(this);
    _ownedController?.dispose();
    super.dispose();
  }

  void _fail(String message) {
    if (_error != null) return;
    _error = message;
    widget.onFailed(message);
  }

  Future<void> _loadStyle() async {
    final path = widget.mbtilesPath;
    if (path == null) return _fail('no mbtilesPath');
    final assets = _config.vectorStyleAssets;
    if (assets.isEmpty) return _fail('no vector style');
    _maxZoom = effectiveMaxZoom(
      fromMetadata: readMbtilesMaxZoom(path),
      configured: _config.maxZoom,
      overzoomUntil: _config.overzoomUntil,
    );
    final asset = assets[_config.initialVectorStyleIndex % assets.length];
    try {
      final raw =
          jsonDecode(await rootBundle.loadString(asset))
              as Map<String, dynamic>;
      if (!mounted) return;
      final scheme = Theme.of(context).colorScheme;
      final s = widget.layerStyle;
      final style = buildMaplibreStyle(
        raw,
        mbtilesPath: path,
        // Relativ zur Karte wie bei flutter_map; fehlende Dateien bleiben
        // weg (MapLibre würde sonst am Stil scheitern).
        extraSources: {
          for (final e in _config.extraVectorSources.entries)
            if (File(resolveExtraSourcePath(path, e.value)).existsSync())
              e.key: resolveExtraSourcePath(path, e.value),
        },
        glyphs: _config.maplibreGlyphs,
        zoomShift: maplibreZoomOffset,
        overlay: MaplibreOverlayStyle(
          route: s.routeColor ?? scheme.primary,
          routeWidth: s.routeWidth,
          position: s.positionColor ?? scheme.primary,
          onPosition: s.onPositionColor ?? scheme.onPrimary,
          start: s.startColor ?? Colors.green.shade700,
          destination: s.destinationColor ?? scheme.error,
          highlight: s.highlightColor ?? scheme.tertiary,
        ),
      );
      setState(() => _styleJson = jsonEncode(style));
      _controller.reportMapState(
        isVectorMode: true,
        activeStyleName: asset.split('/').last,
        minZoom: _config.minZoom,
        maxZoom: _maxZoom,
      );
      _controller.reportZoom(_zoom);
      _apply();
    } on Object catch (e) {
      _fail('style $asset: $e');
    }
  }

  void _onCreated(int id) {
    _viewId = id;
    _sent.clear();
    _apply();
    _sendArrow(id);
  }

  Future<void> _sendArrow(int id) async {
    final scheme = Theme.of(context).colorScheme;
    final ratio = MediaQuery.devicePixelRatioOf(context) * 2;
    final (rgba, px) = await renderPositionArrow(
      fill: widget.layerStyle.positionColor ?? scheme.primary,
      arrow: widget.layerStyle.onPositionColor ?? scheme.onPrimary,
      pixelRatio: ratio,
    );
    if (!mounted || _viewId != id) return;
    _api.setStyleImage(
      id,
      MaplibreOverlay.positionImage,
      rgba,
      px,
      px,
      pixelRatio: ratio,
    );
  }

  /// Stil, Overlays und Kamera, sobald View und Stil beide da sind.
  void _apply() {
    final id = _viewId;
    final style = _styleJson;
    if (id == null || style == null) return;
    if (MapLibreRenderer._appliedStyle != style) {
      _api.setStyleJson(id, style);
      MapLibreRenderer._appliedStyle = style;
    }
    _pushOverlays();
    if (!MapLibreRenderer._cameraPlaced) {
      MapLibreRenderer._cameraPlaced = true;
      final c = _center ?? fallbackCenter;
      _api.camera(
        id,
        latitude: c.latitude,
        longitude: c.longitude,
        zoom: _mlZoom,
      );
    }
    final fix = _controller.position;
    if (fix != null) positionChanged(fix);
  }

  void _send(String source, String data) {
    final id = _viewId;
    if (id == null || _sent[source] == data) return;
    _sent[source] = data;
    _api.setGeoJson(id, source, data);
  }

  List<(double, double)> _pts(List<LatLng> l) => [
    for (final p in l) (p.latitude, p.longitude),
  ];

  void _pushOverlays() {
    if (_viewId == null || _styleJson == null) return;
    final c = _controller;
    _send(MaplibreOverlay.route, lineGeoJson(_pts(c.routePoints)));
    final traffic = c.routeTraffic;
    _send(
      MaplibreOverlay.traffic,
      coloredLinesGeoJson([
        if (traffic != null && c.routePoints.isNotEmpty)
          for (final span in traffic.spans)
            (_pts(span.points), widget.layerStyle.trafficColor(span.severity)),
      ]),
    );
    final start = c.start;
    final destination = c.destination;
    final highlight = c.highlightedPlace;
    _send(
      MaplibreOverlay.points,
      pointsGeoJson([
        if (start != null)
          (start.location.latitude, start.location.longitude, 'start', null),
        if (destination != null)
          (
            destination.location.latitude,
            destination.location.longitude,
            'destination',
            null,
          ),
        if (highlight != null)
          (
            highlight.location.latitude,
            highlight.location.longitude,
            'highlight',
            null,
          ),
      ]),
    );
  }

  /// Rand oben, der die Bildmitte auf [MapView.navigationAnchor] schiebt.
  EdgeInsets get _anchorPadding {
    final h = _size.height;
    if (h <= 0) return EdgeInsets.zero;
    return EdgeInsets.only(top: (2 * widget.navigationAnchor - 1) * h);
  }

  // --- LocalMapViewHandle ----------------------------------------------------

  @override
  void moveToPlace(GeocoderResult place) {
    final id = _viewId;
    if (id == null) return;
    _zoom = searchResultZoom(
      configured: _config.searchResultZoom,
      fromResult: place.zoom,
      min: _config.minZoom,
      max: _maxZoom,
    );
    _center = place.location;
    _api.camera(
      id,
      latitude: place.location.latitude,
      longitude: place.location.longitude,
      zoom: _mlZoom,
      bearing: 0,
    );
    _controller.reportZoom(_zoom);
  }

  @override
  void fitRoute(List<LatLng> points) {
    final id = _viewId;
    if (id == null || points.isEmpty) return;
    var south = points.first.latitude, north = south;
    var west = points.first.longitude, east = west;
    for (final p in points) {
      south = math.min(south, p.latitude);
      north = math.max(north, p.latitude);
      west = math.min(west, p.longitude);
      east = math.max(east, p.longitude);
    }
    final pad = _config.overviewPadding;
    _zoom = points.length == 1
        ? _maxZoom.clamp(14.0, 16.0)
        // fitZoom rechnet in MapLibre-Stufen (512er Kacheln).
        : (fitZoom(
                    south: south,
                    west: west,
                    north: north,
                    east: east,
                    width: math.max(1, _size.width - pad.horizontal),
                    height: math.max(1, _size.height - pad.vertical),
                    maxZoom: _maxZoom + maplibreZoomOffset,
                  ) -
                  maplibreZoomOffset)
              .clamp(_config.minZoom, _maxZoom);
    _center = LatLng((south + north) / 2, (west + east) / 2);
    _api.cameraPadded(
      id,
      latitude: _center!.latitude,
      longitude: _center!.longitude,
      zoom: _mlZoom,
      bearing: 0,
      padding: pad,
    );
    _controller.reportZoom(_zoom);
  }

  @override
  void stepZoom(int direction) {
    final id = _viewId;
    if (id == null) return;
    final target = steppedZoom(
      current: _zoom,
      direction: direction,
      min: _config.minZoom,
      max: _maxZoom,
    );
    if (target == _zoom) return;
    _api.gesture(
      id,
      GesturePhase.none,
      scale: math.pow(2, target - _zoom).toDouble(),
      anchorX: _size.width / 2,
      anchorY: _size.height / 2,
    );
    _zoom = target;
    _controller.reportZoom(target);
  }

  /// Ein Stil bei MapLibre; Wechseln kommt mit dem Optionen-Schalter.
  @override
  Future<void> cycleVectorStyle() async {}

  @override
  void positionChanged(PositionFix fix) {
    final id = _viewId;
    if (id == null) return;
    final heading = _controller.heading ?? fix.headingDegrees;
    _send(
      MaplibreOverlay.position,
      pointsGeoJson([
        (fix.position.latitude, fix.position.longitude, 'position', heading),
      ]),
    );
    if (!_controller.followPosition) return;
    _zoom = followCameraZoom(
      current: _zoom,
      followZoom: _config.followZoom,
      apply: _zoomOnFollow,
      min: _config.minZoom,
      max: _maxZoom,
    );
    _zoomOnFollow = false;
    _center = fix.position;
    _api.cameraPadded(
      id,
      latitude: fix.position.latitude,
      longitude: fix.position.longitude,
      zoom: _mlZoom,
      bearing: _controller.headingUp ? (heading ?? 0) : 0,
      padding: _controller.headingUp ? _anchorPadding : EdgeInsets.zero,
      durationMs: widget.followAnimation.inMilliseconds.toDouble(),
    );
    _controller.reportZoom(_zoom);
  }

  @override
  void followStarted() => _zoomOnFollow = true;

  @override
  void resetRotation() {
    final id = _viewId;
    final c = _center;
    if (id == null || c == null) return;
    _api.camera(id, latitude: c.latitude, longitude: c.longitude, bearing: 0);
  }

  void _onGesture(GesturePhase phase, Offset pan, double scale) {
    if (phase == GesturePhase.end) {
      // MapLibre kennt den echten Zoom und die Mitte nach der Geste.
      Future<void>.delayed(const Duration(milliseconds: 300), _syncCamera);
    }
    if (phase == GesturePhase.update) {
      // Wischen beendet das Folgen, Zoomen nicht (wie bei flutter_map).
      if (pan.distanceSquared > 4 && _controller.followPosition) {
        _controller.followPosition = false;
      }
      if (scale != 1 && scale > 0) {
        _zoom = (_zoom + math.log(scale) / math.ln2).clamp(
          _config.minZoom,
          _maxZoom,
        );
        _controller.reportZoom(_zoom);
      }
    }
  }

  void _syncCamera() {
    final id = _viewId;
    if (!mounted || id == null) return;
    final cam = _api.getCamera(id);
    if (cam == null) return;
    _zoom = cam.zoom - maplibreZoomOffset;
    _center = LatLng(cam.latitude, cam.longitude);
    _controller.reportZoom(_zoom);
  }

  @override
  Widget build(BuildContext context) {
    // Die Quellenangabe ist Pflicht (OSM, OpenMapTiles, Höhendaten) und
    // liegt wie bei flutter_map immer über der Karte.
    return Stack(
      fit: StackFit.expand,
      children: [_buildMap(context), MapAttribution.fromConfig(_config)],
    );
  }

  Widget _buildMap(BuildContext context) {
    final background = widget.layerStyle.backgroundColor;
    return LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        final style = _styleJson;
        if (style == null || _error != null) {
          return ColoredBox(color: background ?? Colors.black);
        }
        final c = _center ?? fallbackCenter;
        return MaplibreView(
          styleUrl: '',
          latitude: c.latitude,
          longitude: c.longitude,
          zoom: _mlZoom,
          mapKey: MapLibreRenderer.mapKey,
          api: _api,
          onCreated: _onCreated,
          onError: _fail,
          onGesture: _onGesture,
          unavailable: ColoredBox(color: background ?? Colors.black),
        );
      },
    );
  }
}
