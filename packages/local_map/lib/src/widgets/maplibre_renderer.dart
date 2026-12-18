import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ihs_maplibre_view/ihs_maplibre_view.dart';
import 'package:flutter_map/flutter_map.dart' show LatLngBounds;
import 'package:latlong2/latlong.dart' show Distance, LatLng, LengthUnit;

import '../api/position.dart';
import '../services/offline_geocoder.dart' show GeocoderResult;
import '../config/map_config.dart';
import '../controller/local_map_controller.dart';
import '../navigation/heading_filter.dart' show shortestTurn;
import '../navigation/route_traffic.dart' show RouteTraffic;
import '../services/map_camera_bounds.dart';
import '../services/maplibre_style.dart';
import '../services/mbtiles_sources.dart'
    show readMbtilesInfo, resolveExtraSourcePath;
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

  /// So lange wartet die geparkte Karte auf die nächste Ansicht; danach gibt
  /// das Plugin sie frei, und die nächste Ansicht bekommt eine leere Karte.
  static const Duration keepAlive = Duration(minutes: 5);

  static MaplibreNativeApi _api = FfiMaplibreNativeApi();

  /// Monoton, nicht die Wanduhr: Ein Pi ohne RTC stellt die Uhr nach dem
  /// Start per NTP oder GPS, auch rückwärts. Dann hielt Dart die Karte für
  /// noch geparkt, obwohl das Plugin sie freigegeben hatte, und die neue,
  /// leere Karte bekam keinen Stil (#26).
  static final Stopwatch _monotonic = Stopwatch()..start();
  static DateTime _monotonicNow() =>
      DateTime.fromMicrosecondsSinceEpoch(_monotonic.elapsedMicroseconds);
  static DateTime Function() _now = _monotonicNow;

  /// Für Tests: eine eigene native Schnittstelle statt der Bibliothek, und
  /// keine geparkte Karte von vorher.
  @visibleForTesting
  static void debugUseApi(MaplibreNativeApi api) {
    _api = api;
    _now = _monotonicNow;
    _forgetParkedMap();
  }

  /// Für Tests: wie oft die Route als GeoJSON gebaut wurde.
  @visibleForTesting
  static int debugRouteBuilds = 0;

  /// Für Tests: die Uhr, an der die Parkzeit gemessen wird, jetzt.
  @visibleForTesting
  static DateTime debugNow() => _now();

  /// Für Tests: die Uhr, an der die Parkzeit gemessen wird.
  @visibleForTesting
  static set debugClock(DateTime Function() now) => _now = now;

  /// Die geparkte Karte gilt als weg: Stil, Kamera und Overlays gehen bei der
  /// nächsten Ansicht wieder hinaus.
  static void _forgetParkedMap() {
    _appliedStyle = null;
    _cameraPlaced = false;
    _sentData.clear();
    _parkedAt = null;
  }

  /// Ob die native Bibliothek da ist. Ob die Shell Platform Views kann,
  /// zeigt sich erst beim Anlegen ([onFailed]).
  static bool get available => _api.register();

  /// Stil, den die geparkte Karte schon hat - dann wird er nicht neu gesetzt
  /// (sonst lädt MapLibre alle Kacheln neu).
  static String? _appliedStyle;

  /// Kamera schon einmal gesetzt: eine übernommene Karte behält ihre.
  static bool _cameraPlaced = false;

  /// Zuletzt gesendete Overlay-Daten je Quelle. Sie liegen in der geparkten
  /// Karte noch vor; eine übernommene Karte bekommt sie nicht noch einmal
  /// (die Route bei jedem Seitenwechsel neu zu senden, ließ den Speicher auf
  /// dem Test-Pi um ~170 MB je Stunde wachsen).
  static final Map<String, String> _sentData = {};

  /// Wann die letzte Ansicht ging und die Karte geparkt wurde.
  static DateTime? _parkedAt;

  @override
  State<MapLibreRenderer> createState() => _MapLibreRendererState();
}

/// Position und Kurs, wie sie das Fahrzeugsymbol gerade zeigt.
@immutable
class _Pose {
  const _Pose(this.position, this.heading);
  final LatLng position;
  final double? heading;

  static _Pose lerp(_Pose a, _Pose b, double t) {
    final ha = a.heading, hb = b.heading;
    return _Pose(
      LatLng(
        a.position.latitude + (b.position.latitude - a.position.latitude) * t,
        a.position.longitude +
            (b.position.longitude - a.position.longitude) * t,
      ),
      ha == null || hb == null ? hb : (ha + shortestTurn(ha, hb) * t) % 360,
    );
  }
}

class _MapLibreRendererState extends State<MapLibreRenderer>
    implements LocalMapViewHandle {
  /// Weiter springt die Position nicht gleitend (Tour von vorn, erster Fix
  /// nach langer Pause) - wie bei flutter_map.
  static const double _maxBlendMeters = 250;

  /// Das gleitende Symbol geht höchstens so oft hinaus: jede GeoJSON-Änderung
  /// lässt MapLibre die Quelle neu aufbereiten.
  /// Beim Folgen weicht es so höchstens um eine Fahrstrecke von 50 ms von der
  /// Kameramitte ab, bei 15 m/s und Zoom 16 etwa ein halbes Pixel.
  static const Duration _symbolInterval = Duration(milliseconds: 50);

  /// Folgt die Kamera nicht (Karte geschoben), reicht das Symbol seltener:
  /// Jede Änderung lässt MapLibre die Beschriftungen neu platzieren, und das
  /// kostet beim Ausgleiten Bilder (Test-Pi: Lücken über 100 ms).
  static const Duration _symbolIntervalFree = Duration(milliseconds: 200);

  MaplibreNativeApi get _api => MapLibreRenderer._api;

  LocalMapController? _ownedController;
  LocalMapController get _controller =>
      widget.controller ?? (_ownedController ??= LocalMapController());
  late MapConfig _config;

  /// Höchste Zoomstufe wie bei flutter_map: aus den Metadaten der Kacheln,
  /// mindestens bis [MapConfig.overzoomUntil] ([effectiveMaxZoom]).
  late double _maxZoom;

  /// Niedrigste Zoomstufe wie bei flutter_map ([effectiveMinZoom]).
  late double _minZoom;

  /// Wohin die Kamera darf: Vorgabe oder Abdeckung der Kacheln. MapLibre
  /// selbst kennt die Grenzen nicht; nach einer Geste holt [_syncCamera]
  /// die Karte zurück.
  LatLngBounds? _cameraBounds;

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

  Map<String, String> get _sent => MapLibreRenderer._sentData;

  /// Gleiten zwischen zwei Fixes: Symbol und Kamera werden Bild für Bild aus
  /// derselben Pose gesetzt, linear wie bei flutter_map. (MapLibres eigene
  /// Kamerafahrt läuft mit Ease-out und ließ das Symbol springen.)
  ///
  /// Ein Timer statt eines Tickers: Die Karte zeichnet MapLibre, Flutter
  /// müsste dafür kein Bild komponieren (Test-Pi: der Ticker kostete ~40 Prozentpunkte CPU).
  Timer? _glide;
  int _glideTicks = 0;
  static const Duration _glideFrame = Duration(microseconds: 16667);
  _Pose? _glideFrom;
  _Pose? _glideTo;
  _Pose? _shown;
  Duration? _symbolSentAt;

  /// Finger auf der Karte: die Kamera gehört der Geste - und danach noch,
  /// bis [_syncCamera] gelesen hat, was MapLibre daraus gemacht hat
  /// (Doppeltipp, Ausgleiten). Sonst setzte die nächste Folge-Kamera den
  /// alten Zoom zurück (#18).
  bool _gesturing = false;

  /// Verschiebung seit Beginn der Geste, als Vektor: Beim Kneifen pendelt
  /// die Mitte je Ereignis hin und her (ein Finger nach dem anderen), das
  /// hebt sich auf. Als Summe der Beträge beendete jedes Kneifen das
  /// Folgen (Test-Pi, 18.12.).
  Offset _gesturePan = Offset.zero;

  /// Ab so viel Weg ist es Wischen, und das Folgen endet. Darunter zittert
  /// nur ein Tipp.
  static const double _panEndsFollowPx = 8;

  /// Zählt Gesten, damit ein spätes Einlesen eine neue Geste nicht beendet.
  int _gestureSerial = 0;

  @override
  void initState() {
    super.initState();
    _config = widget.config ?? MapConfig.defaults;
    _maxZoom = _config.maxZoom;
    _minZoom = math.min(_config.minZoom, _maxZoom);
    _zoom = _config.initialZoom;
    _center = _config.center ?? fallbackCenter;
    _controller.attachView(this);
    _controller.addListener(_pushOverlays);
    _loadStyle();
  }

  /// Farben, mit denen der Stil gebaut ist; ändert sich das Thema, wird er
  /// neu gebaut.
  ColorScheme? _styleScheme;

  /// Wartet, bis das Thema zur Ruhe kommt. MaterialApp blendet ein neues
  /// Thema über mehrere Frames ein; jeder Frame bringt ein Zwischen-Schema.
  /// Bisher entstand für jedes ein neuer Stil, den MapLibre ganz neu lud
  /// (Quellen, Glyphen, Kacheln): ~9-mal je Tag/Nacht-Wechsel (#34).
  Timer? _themeSettle;
  static const _themeSettleDelay = Duration(milliseconds: 250);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scheme = _styleScheme;
    if (scheme != null && scheme != Theme.of(context).colorScheme) {
      _themeSettle?.cancel();
      _themeSettle = Timer(_themeSettleDelay, () {
        if (mounted && _styleScheme != Theme.of(context).colorScheme) {
          _loadStyle();
        }
      });
    }
  }

  /// Wie bei flutter_map: Controller, Konfiguration, Karte und Farben
  /// dürfen sich ändern, ohne dass die Ansicht neu entsteht. Bisher blieb
  /// alles beim Stand von initState - der Folge-Zoom aus den Optionen wirkte
  /// erst nach einem Seitenwechsel (#13).
  @override
  void didUpdateWidget(MapLibreRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      final before = oldWidget.controller ?? _ownedController;
      before?.removeListener(_pushOverlays);
      before?.detachView(this);
      if (widget.controller != null) {
        _ownedController?.dispose();
        _ownedController = null;
      }
      _controller.attachView(this);
      _controller.addListener(_pushOverlays);
      _pushOverlays();
    }
    final before = _config;
    if (!identical(oldWidget.config, widget.config)) {
      _config = widget.config ?? MapConfig.defaults;
    }
    final restyle =
        oldWidget.mbtilesPath != widget.mbtilesPath ||
        !identical(oldWidget.layerStyle, widget.layerStyle) ||
        !listEquals(before.vectorStyleAssets, _config.vectorStyleAssets) ||
        before.initialVectorStyleIndex != _config.initialVectorStyleIndex ||
        !mapEquals(before.extraVectorSources, _config.extraVectorSources) ||
        before.maplibreGlyphs != _config.maplibreGlyphs ||
        before.maxZoom != _config.maxZoom ||
        before.overzoomUntil != _config.overzoomUntil;
    if (restyle) {
      _error = null;
      _loadStyle();
    }
    if (before.followZoom != _config.followZoom) {
      // In den Optionen geändert: gleich zeigen, nicht erst beim nächsten
      // Einschalten des Folgemodus.
      _zoomOnFollow = true;
      final fix = _controller.position;
      if (fix != null && _controller.followPosition) positionChanged(fix);
    }
  }

  @override
  void dispose() {
    if (_viewId != null) MapLibreRenderer._parkedAt = MapLibreRenderer._now();
    _controller.removeListener(_pushOverlays);
    _controller.detachView(this);
    _glide?.cancel();
    _themeSettle?.cancel();
    _ownedController?.dispose();
    super.dispose();
  }

  void _fail(String message) {
    if (_error != null) return;
    _error = message;
    // Nach dem Bild: Eine fehlende Datei fällt schon in initState auf, und
    // der Gastgeber baut als Antwort um (setState mitten im Bauen).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _error == message) widget.onFailed(message);
    });
  }

  Future<void> _loadStyle() async {
    final path = widget.mbtilesPath;
    if (path == null) return _fail('no mbtilesPath');
    final assets = _config.vectorStyleAssets;
    if (assets.isEmpty) return _fail('no vector style');
    // Fehlt die Datei, ist sie kaputt oder Raster, zeigte MapLibre nur eine
    // schwarze Fläche. Dann übernimmt flutter_map: Es meldet den Fehler
    // richtig und kann Raster zeichnen (#15).
    if (!File(path).existsSync()) return _fail('mbtiles missing: $path');
    final info = readMbtilesInfo(path);
    if (info == null) return _fail('mbtiles unreadable: $path');
    final format = info.format;
    if (format != null && format != 'pbf') {
      return _fail('mbtiles format $format, MapLibre needs pbf');
    }
    _maxZoom = effectiveMaxZoom(
      fromMetadata: info.maxZoom,
      configured: _config.maxZoom,
      overzoomUntil: _config.overzoomUntil,
    );
    // Wie bei flutter_map; eine Übersichtskarte mit maxzoom unter minZoom
    // darf die Grenzen nicht umdrehen.
    _minZoom = math.min(
      effectiveMinZoom(
        fromMetadata: info.minZoom ?? _config.minZoom,
        max: _maxZoom,
        tiles: info.bounds,
      ),
      _maxZoom,
    );
    _cameraBounds = effectiveCameraBounds(
      configured: _config.cameraBounds,
      tiles: info.bounds,
    );
    if (!MapLibreRenderer._cameraPlaced) {
      // Ohne Vorgabe die Mitte der Kacheln, nicht 0/0 im Atlantik (#16).
      _center = centerWithinTiles(
        configured: _config.center,
        bounds: info.bounds,
      );
      _zoom = _zoom.clamp(_minZoom, _maxZoom);
    }
    final asset = assets[_config.initialVectorStyleIndex % assets.length];
    try {
      final raw =
          jsonDecode(await rootBundle.loadString(asset))
              as Map<String, dynamic>;
      if (!mounted) return;
      final scheme = Theme.of(context).colorScheme;
      _styleScheme = scheme;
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
        minZoom: _minZoom,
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
    final parked = MapLibreRenderer._parkedAt;
    MapLibreRenderer._parkedAt = null;
    // Länger weg als die Parkzeit (mit Puffer): Das Plugin hat eine neue,
    // leere Karte angelegt.
    if (parked != null &&
        MapLibreRenderer._now().difference(parked) >
            MapLibreRenderer.keepAlive - const Duration(seconds: 15)) {
      MapLibreRenderer._forgetParkedMap();
    }
    if (MapLibreRenderer._cameraPlaced) _adoptCamera(id);
    _apply();
    _sendArrow(id);
  }

  /// Die geparkte Karte behält ihre Kamera. Ohne das stand hier noch der
  /// Startwert aus der Konfiguration: Beim Folgen sprang der Zoom bei jedem
  /// Seitenwechsel auf followZoom, ohne Folgen meldete die Ansicht einen
  /// falschen Zoom, und "Norden oben" drehte zum Startpunkt (#12).
  void _adoptCamera(int id) {
    final cam = _api.getCamera(id);
    if (cam == null) return;
    _zoom = (cam.zoom - maplibreZoomOffset).clamp(_minZoom, _maxZoom);
    _center = LatLng(cam.latitude, cam.longitude);
    // Den Folge-Zoom hatte die Karte schon; was der Nutzer danach gezoomt
    // hat, bleibt.
    _zoomOnFollow = false;
    _controller.reportZoom(_zoom);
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
      // Ein neuer Stil bringt leere Overlay-Quellen mit.
      _sent.clear();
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
    final shown = _shown;
    final fix = _controller.position;
    if (shown != null) {
      _show(shown, force: true);
    } else if (fix != null) {
      positionChanged(fix);
    }
    _controller.viewReady(this);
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

  /// Eingaben, aus denen die Overlays zuletzt gebaut wurden. Der Listener
  /// läuft bei jedem Fix; Route und Verkehr neu zu kodieren kostete bei
  /// einer langen Route jedes Mal eine große Zeichenkette im UI-Thread
  /// (#17). Der Controller ersetzt die Listen, statt sie zu ändern.
  List<LatLng>? _builtRoute;
  RouteTraffic? _builtTraffic;
  MapLayerStyle? _builtTrafficStyle;
  (GeocoderResult?, GeocoderResult?, GeocoderResult?)? _builtPoints;

  void _pushOverlays() {
    if (_viewId == null || _styleJson == null) return;
    final c = _controller;
    final route = c.routePoints;
    // Nach einem neuen Stil (leere Quellen) ist _sent leer: dann neu senden.
    final routeChanged = !identical(route, _builtRoute);
    if (routeChanged || !_sent.containsKey(MaplibreOverlay.route)) {
      _builtRoute = route;
      MapLibreRenderer.debugRouteBuilds++;
      _send(MaplibreOverlay.route, lineGeoJson(_pts(route)));
    }
    final traffic = c.routeTraffic;
    final style = widget.layerStyle;
    if (!identical(traffic, _builtTraffic) ||
        !identical(style, _builtTrafficStyle) ||
        routeChanged ||
        !_sent.containsKey(MaplibreOverlay.traffic)) {
      _builtTraffic = traffic;
      _builtTrafficStyle = style;
      _send(
        MaplibreOverlay.traffic,
        coloredLinesGeoJson([
          if (traffic != null && route.isNotEmpty)
            for (final span in traffic.spans)
              (_pts(span.points), style.trafficColor(span.severity)),
        ]),
      );
    }
    final start = c.start;
    final destination = c.destination;
    final highlight = c.highlightedPlace;
    final points = (start, destination, highlight);
    final built = _builtPoints;
    if (built != null &&
        identical(built.$1, start) &&
        identical(built.$2, destination) &&
        identical(built.$3, highlight) &&
        _sent.containsKey(MaplibreOverlay.points)) {
      return;
    }
    _builtPoints = points;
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
      min: _minZoom,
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
              .clamp(_minZoom, _maxZoom);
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
      min: _minZoom,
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
    if (_viewId == null) return;
    final target = _Pose(
      fix.position,
      _controller.heading ?? fix.headingDegrees,
    );
    if (_controller.followPosition) {
      _zoom = followCameraZoom(
        current: _zoom,
        followZoom: _config.followZoom,
        apply: _zoomOnFollow,
        min: _minZoom,
        max: _maxZoom,
      );
      _zoomOnFollow = false;
      _controller.reportZoom(_zoom);
    }
    final from = _shown;
    final jump =
        from != null &&
        const Distance().as(LengthUnit.Meter, from.position, target.position) >
            _maxBlendMeters;
    if (from == null || jump || widget.followAnimation == Duration.zero) {
      _glide?.cancel();
      _show(target, force: true);
      return;
    }
    _glideFrom = from;
    _glideTo = target;
    _symbolSentAt = null;
    _glideTicks = 0;
    _glide?.cancel();
    // tick zählt verpasste Perioden mit: unter Last springt das Gleiten,
    // statt länger zu dauern.
    _glide = Timer.periodic(_glideFrame, (t) {
      _glideTicks = t.tick;
      _onGlideTick();
    });
  }

  void _onGlideTick() {
    final from = _glideFrom;
    final to = _glideTo;
    if (from == null || to == null) return;
    final t = math.min(
      1.0,
      _glideTicks *
          _glideFrame.inMicroseconds /
          widget.followAnimation.inMicroseconds,
    );
    if (t >= 1) _glide?.cancel();
    _show(_Pose.lerp(from, to, t), force: t >= 1);
  }

  /// Setzt das Symbol auf [pose] und führt die Kamera nach, wenn sie folgt
  /// und keine Geste läuft (jedes Bild). Das Symbol geht nur alle
  /// [_symbolInterval] hinaus (außer [force], z. B. am Ende des Gleitens).
  void _show(_Pose pose, {bool force = false}) {
    _shown = pose;
    final id = _viewId;
    if (id == null) return;
    final follow = _controller.followPosition;
    final now = _glideFrame * _glideTicks;
    final last = _symbolSentAt;
    final interval = follow ? _symbolInterval : _symbolIntervalFree;
    if (force || last == null || now - last >= interval) {
      _symbolSentAt = now;
      _send(
        MaplibreOverlay.position,
        pointsGeoJson([
          (
            pose.position.latitude,
            pose.position.longitude,
            'position',
            pose.heading,
          ),
        ]),
      );
    }
    if (!follow || _gesturing) return;
    _center = pose.position;
    final headingUp = _controller.headingUp;
    _api.cameraPadded(
      id,
      latitude: pose.position.latitude,
      longitude: pose.position.longitude,
      zoom: _mlZoom,
      bearing: headingUp ? (pose.heading ?? 0) : 0,
      padding: headingUp ? _anchorPadding : EdgeInsets.zero,
    );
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
    if (phase == GesturePhase.begin) {
      _gesturing = true;
      _gesturePan = Offset.zero;
      _gestureSerial++;
    }
    if (phase == GesturePhase.end) {
      final serial = _gestureSerial;
      // MapLibre kennt den echten Zoom und die Mitte nach der Geste, und
      // noch einmal, wenn die Karte ausgeglitten ist (Schwung, ~1 s). Bis
      // zum ersten Einlesen bleibt die Kamera beim Finger.
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (serial != _gestureSerial) return;
        _syncCamera();
        _gesturing = false;
        final fix = _controller.position;
        if (fix != null && _controller.followPosition) positionChanged(fix);
      });
      Future<void>.delayed(const Duration(milliseconds: 1500), () {
        if (serial == _gestureSerial && !_gesturing) _syncCamera();
      });
    }
    if (phase == GesturePhase.update) {
      // Wischen beendet das Folgen, Zoomen nicht (wie bei flutter_map).
      // Gezählt wird der Weg über die ganze Geste: langsames Ziehen kommt
      // in vielen kleinen Schritten (#18).
      _gesturePan += pan;
      if (_gesturePan.distance > _panEndsFollowPx &&
          _controller.followPosition) {
        _controller.followPosition = false;
      }
      if (scale != 1 && scale > 0) {
        _zoom = (_zoom + math.log(scale) / math.ln2).clamp(_minZoom, _maxZoom);
        _controller.reportZoom(_zoom);
      }
    }
  }

  void _syncCamera() {
    final id = _viewId;
    if (!mounted || id == null) return;
    final cam = _api.getCamera(id);
    if (cam == null) return;
    final zoom = cam.zoom - maplibreZoomOffset;
    final center = LatLng(cam.latitude, cam.longitude);
    // MapLibre kennt die Grenzen nicht: Was die Geste darüber hinaus
    // geschoben oder gezoomt hat, geht zurück. Sonst stand z. B. 19,3 bei
    // einem Maximum von 17, und "+" zoomte heraus (#16).
    _zoom = zoom.clamp(_minZoom, _maxZoom);
    _center = clampToBounds(center, _cameraBounds);
    if (_zoom != zoom || _center != center) {
      _api.camera(
        id,
        latitude: _center!.latitude,
        longitude: _center!.longitude,
        zoom: _mlZoom,
        durationMs: 300,
      );
    }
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
          keepAlive: MapLibreRenderer.keepAlive,
          api: _api,
          onCreated: _onCreated,
          onError: _fail,
          onGesture: _onGesture,
          // Drag pans, two fingers only zoom, around the screen centre (the
          // vehicle marker sits there when following).
          pinchPan: false,
          zoomAtCenter: true,
          unavailable: ColoredBox(color: background ?? Colors.black),
        );
      },
    );
  }
}
