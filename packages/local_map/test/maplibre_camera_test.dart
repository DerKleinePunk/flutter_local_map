import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ihs_maplibre_view/ihs_maplibre_view.dart';
import 'package:local_map/local_map.dart';
import 'package:local_map/src/services/maplibre_style.dart'
    show MaplibreOverlay, maplibreZoomOffset;
import 'package:local_map/src/widgets/maplibre_renderer.dart';
import 'package:sqlite3/sqlite3.dart';

/// One camera command as the renderer sent it.
class _Cam {
  _Cam(
    this.zoom,
    this.bearing,
    this.padding, {
    this.lat = 0,
    this.lon = 0,
    this.ms = 0,
  });
  final double zoom;
  final double bearing;
  final EdgeInsets padding;
  final double lat;
  final double lon;
  final double ms;
}

/// A vector MBTiles with only the metadata [rows] (no tiles), in a fresh
/// temporary directory.
String _mbtiles(Map<String, String> rows) {
  final dir = Directory.systemTemp.createTempSync('maplibre_cam');
  addTearDown(() => dir.deleteSync(recursive: true));
  final path = '${dir.path}/t.mbtiles';
  final db = sqlite3.open(path)
    ..execute('CREATE TABLE metadata (name TEXT, value TEXT)');
  for (final e in rows.entries) {
    db.execute('INSERT INTO metadata VALUES (?, ?)', [e.key, e.value]);
  }
  db.close();
  return path;
}

/// Native side without a library: accepts everything, records the camera.
class _FakeApi implements MaplibreNativeApi {
  final cams = <_Cam>[];
  final gestures = <double>[];

  /// Latitudes of the position symbol, in the order they were sent.
  final symbol = <double>[];

  @override
  bool register() => true;

  @override
  bool camera(
    int viewId, {
    required double latitude,
    required double longitude,
    double zoom = -1,
    double bearing = double.nan,
    double pitch = double.nan,
    double durationMs = 0,
  }) {
    cams.add(
      _Cam(
        zoom,
        bearing,
        EdgeInsets.zero,
        lat: latitude,
        lon: longitude,
        ms: durationMs,
      ),
    );
    return true;
  }

  @override
  bool cameraPadded(
    int viewId, {
    required double latitude,
    required double longitude,
    required EdgeInsets padding,
    double zoom = -1,
    double bearing = double.nan,
    double pitch = double.nan,
    double durationMs = 0,
  }) {
    cams.add(_Cam(zoom, bearing, padding, lat: latitude, ms: durationMs));
    return true;
  }

  @override
  bool gesture(
    int viewId,
    GesturePhase phase, {
    double dx = 0,
    double dy = 0,
    double scale = 1,
    double anchorX = 0,
    double anchorY = 0,
    double velocityX = 0,
    double velocityY = 0,
  }) {
    gestures.add(scale);
    return true;
  }

  /// How often the style and each GeoJSON source were sent.
  int styles = 0;
  final geoJson = <String, int>{};

  @override
  bool setStyleJson(int viewId, String json) {
    styles++;
    return true;
  }

  @override
  bool setGeoJson(int viewId, String sourceId, String geoJson) {
    this.geoJson[sourceId] = (this.geoJson[sourceId] ?? 0) + 1;
    if (sourceId == MaplibreOverlay.position) {
      final f = (jsonDecode(geoJson)['features'] as List).single as Map;
      symbol.add((f['geometry']['coordinates'] as List)[1] as double);
    }
    return true;
  }

  @override
  bool setStyleImage(
    int viewId,
    String name,
    Uint8List rgba,
    int width,
    int height, {
    double pixelRatio = 1,
  }) => true;
  @override
  ViewStats? stats(int viewId) => null;
  @override
  ViewStatus? status(int viewId) => null;

  /// What the native map reports after a gesture; `null` = unknown.
  MapCamera? native;
  @override
  MapCamera? getCamera(int viewId) => native;
  @override
  bool get pointerInput => false;
  @override
  bool pointer(
    int viewId,
    PointerPhase phase,
    int pointer,
    double x,
    double y, {
    bool touch = true,
  }) => false;
}

class _Positions implements PositionSource {
  final _c = StreamController<PositionFix>.broadcast();
  @override
  Stream<PositionFix> get positions => _c.stream;
  void add(PositionFix f) => _c.add(f);
  Future<void> close() => _c.close();
}

void main() {
  late _FakeApi api;
  late _Positions gps;
  late LocalMapController map;
  late String tiles;
  final channelCalls = <String>[];

  setUp(() {
    api = _FakeApi();
    tiles = _mbtiles({'format': 'pbf'});
    // Each test loads the style anew (the cache keeps the previous test's
    // future, which never completes in this test's fake time).
    rootBundle.clear();
    channelCalls.clear();
    MapLibreRenderer.debugUseApi(api);
    gps = _Positions();
    map = LocalMapController(positionSource: gps);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, (c) async {
          channelCalls.add(c.method);
          return null;
        });
  });

  tearDown(() async {
    map.dispose();
    await gps.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, null);
  });

  Future<void> pumpMap(
    WidgetTester tester, {
    required MapConfig config,
    String? mbtiles,
    Duration followAnimation = Duration.zero,
    ThemeData? theme,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: SizedBox(
          width: 800,
          height: 600,
          child: MapLibreRenderer(
            mbtilesPath: mbtiles ?? tiles,
            config: config,
            controller: map,
            layerStyle: const MapLayerStyle(),
            navigationAnchor: 0.75,
            followAnimation: followAnimation,
            onFailed: (e) => fail('renderer failed: $e'),
          ),
        ),
      ),
    );
    // Style from the assets, then the platform view and its creation.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Future<void> drive(WidgetTester tester, double heading) async {
    // Two fixes, so a heading filter has something to go on.
    for (var i = 0; i < 2; i++) {
      gps.add(
        PositionFix(
          position: LatLng(50.36 + i * 0.001, 9.42),
          headingDegrees: heading,
          speedMps: 15,
        ),
      );
      await tester.pump();
    }
  }

  testWidgets('heading up: bearing is the course, car low on the screen', (
    tester,
  ) async {
    await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
    expect(channelCalls, contains('create'));
    expect(api.cams, isNotEmpty, reason: 'start camera');
    map.followPosition = true;
    map.headingUp = true;
    await drive(tester, 90);
    final last = api.cams.last;
    expect(last.bearing, closeTo(90, 1));
    // followZoom 16 in local_map steps is 15 in MapLibre steps.
    expect(last.zoom, 16 + maplibreZoomOffset);
    expect(last.padding.top, greaterThan(0));
  });

  testWidgets('north up: bearing 0, no padding', (tester) async {
    await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
    map.followPosition = true;
    map.headingUp = false;
    await drive(tester, 90);
    final last = api.cams.last;
    expect(last.bearing, 0);
    expect(last.padding, EdgeInsets.zero);
  });

  testWidgets('a new followZoom from the options applies at once (#13)', (
    tester,
  ) async {
    await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
    map.followPosition = true;
    await drive(tester, 0);
    expect(api.cams.last.zoom, 16 + maplibreZoomOffset);
    final styles = api.styles;

    // The host rebuilds with a new config (copyWith), the state stays.
    await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 14));
    expect(api.cams.last.zoom, 14 + maplibreZoomOffset);
    expect(map.zoom.value, 14);
    expect(api.styles, styles, reason: 'only the zoom changed, not the style');
  });

  testWidgets('a new controller gets the view and its commands (#13)', (
    tester,
  ) async {
    await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
    final old = map;
    final fresh = LocalMapController();
    addTearDown(fresh.dispose);
    map = fresh;
    await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
    map = old;

    final before = api.cams.length;
    fresh.zoomIn();
    await tester.pump();
    expect(api.gestures, isNotEmpty, reason: 'zoom goes to the new view');
    old.zoomIn();
    await tester.pump();
    expect(api.cams.length, before, reason: 'the old one has no view');
    expect(api.gestures, hasLength(1));
  });

  testWidgets(
    'MapView: no path yet is not a failure, a new path retries (#14)',
    (tester) async {
      Future<void> show(String? path) async {
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 800,
              height: 600,
              child: MapView(
                mbtilesPath: path,
                config: MapConfig(renderer: MapRenderer.maplibre),
                controller: map,
              ),
            ),
          ),
        );
        for (var i = 0; i < 3; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      }

      final libre = find.byType(MapLibreRenderer);
      await show(null);
      expect(libre, findsNothing, reason: 'flutter_map waits for the path');
      await show(tiles);
      expect(libre, findsOneWidget, reason: 'the path came: MapLibre');
      await show('/nonexistent.mbtiles');
      expect(libre, findsNothing, reason: 'failed: flutter_map');
      await show(tiles);
      expect(libre, findsOneWidget, reason: 'another map: MapLibre again');
    },
  );

  test('the parked time is not the wall clock (#26)', () {
    // A Pi without RTC sets its clock after the start, also backwards; the
    // keep-alive must be measured on a monotonic clock.
    final a = MapLibreRenderer.debugNow();
    final wall = DateTime.now();
    expect(wall.difference(a).inDays, greaterThan(365));
    expect(MapLibreRenderer.debugNow().isBefore(a), isFalse);
  });

  testWidgets('without a centre it starts in the middle of the tiles (#16)', (
    tester,
  ) async {
    await pumpMap(
      tester,
      mbtiles: _mbtiles({'format': 'pbf', 'bounds': '8,50,10,52'}),
      config: MapConfig(maxZoom: 17),
    );
    // The same centre as flutter_map (LatLngBounds.center), near 51/9.
    expect(api.cams.first.lat, closeTo(51, 0.05));
    expect(api.cams.first.lon, closeTo(9, 0.05));
  });

  testWidgets('after a gesture zoom and centre go back into the limits (#16)', (
    tester,
  ) async {
    await pumpMap(
      tester,
      mbtiles: _mbtiles({'format': 'pbf', 'bounds': '8,50,10,52'}),
      config: MapConfig(maxZoom: 17, overzoomUntil: 17),
    );
    final view = tester.widget<MaplibreView>(find.byType(MaplibreView));
    view.onGesture!(GesturePhase.begin, Offset.zero, 1);
    view.onGesture!(GesturePhase.update, Offset.zero, 2);
    // MapLibre went past both: zoom 19.3 (local_map), centre outside.
    api.native = const MapCamera(
      latitude: 53,
      longitude: 9,
      zoom: 19.3 + maplibreZoomOffset,
      bearing: 0,
      pitch: 0,
    );
    view.onGesture!(GesturePhase.end, Offset.zero, 1);
    await tester.pump(const Duration(milliseconds: 400));
    final back = api.cams.last;
    expect(back.zoom, 17 + maplibreZoomOffset);
    expect(back.lat, 52);
    expect(map.zoom.value, 17);

    // "+" at the limit does nothing, it does not zoom out.
    final gestures = api.gestures.length;
    map.zoomIn();
    expect(api.gestures, hasLength(gestures));
    await tester.pump(const Duration(seconds: 2));
  });

  group('falls back to flutter_map instead of a black map (#15)', () {
    Future<String?> failure(WidgetTester tester, String path) async {
      String? failed;
      await tester.pumpWidget(
        MaterialApp(
          home: MapLibreRenderer(
            mbtilesPath: path,
            config: MapConfig(),
            controller: map,
            layerStyle: const MapLayerStyle(),
            navigationAnchor: 0.75,
            followAnimation: Duration.zero,
            onFailed: (e) => failed = e,
          ),
        ),
      );
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      return failed;
    }

    testWidgets('missing file', (tester) async {
      expect(
        await failure(tester, '/nonexistent.mbtiles'),
        contains('missing'),
      );
    });

    testWidgets('raster tiles', (tester) async {
      expect(
        await failure(tester, _mbtiles({'format': 'png'})),
        contains('png'),
      );
    });

    testWidgets('not an SQLite file', (tester) async {
      final dir = Directory.systemTemp.createTempSync('maplibre_cam');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/half.mbtiles';
      File(path).writeAsStringSync('half a download');
      expect(await failure(tester, path), contains('unreadable'));
    });
  });

  testWidgets('zooms past maxZoom up to overzoomUntil, like flutter_map', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('maplibre_cam');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/t.mbtiles';
    final db = sqlite3.open(path)
      ..execute('CREATE TABLE metadata (name TEXT, value TEXT)')
      ..execute("INSERT INTO metadata VALUES ('maxzoom', '14')");
    db.close();

    await pumpMap(
      tester,
      mbtiles: path,
      config: MapConfig(maxZoom: 14, overzoomUntil: 17, followZoom: 18),
    );
    map.followPosition = true;
    await drive(tester, 0);
    // 18 is above the limit: 17 (local_map) = 16 (MapLibre), not 14.
    expect(api.cams.last.zoom, 17 + maplibreZoomOffset);
    expect(map.zoom.value, 17);
  });

  group('gliding between fixes (0.13.1)', () {
    const glide = Duration(milliseconds: 900);
    // About 111 m apart: glides (more than 250 m would jump).
    const a = LatLng(50.36, 9.42);
    const b = LatLng(50.361, 9.42);

    // The glide runs on a timer: the controller (and its GPS subscription)
    // must live in the test's fake-async zone, not in setUp's.
    void freshController() {
      map.dispose();
      map = LocalMapController(positionSource: gps);
    }

    Future<void> fix(WidgetTester tester, LatLng p) async {
      gps.add(PositionFix(position: p, headingDegrees: 0, speedMps: 15));
      await tester.pump();
    }

    testWidgets('following: car and camera glide together, frame by frame', (
      tester,
    ) async {
      freshController();
      await pumpMap(
        tester,
        config: MapConfig(maxZoom: 17, followZoom: 16),
        followAnimation: glide,
      );
      map.followPosition = true;
      map.headingUp = false;
      await fix(tester, a);
      expect(api.symbol.last, a.latitude, reason: 'first fix: no glide');
      expect(api.cams.last.lat, a.latitude);

      await fix(tester, b);
      await tester.pump(const Duration(milliseconds: 450));
      final mid = api.symbol.last;
      expect(mid, greaterThan(a.latitude + 0.0003));
      expect(mid, lessThan(b.latitude - 0.0003));
      // The camera sits on the car (the symbol lags at most 50 ms of the
      // glide), without an animation of its own.
      expect(api.cams.last.lat, closeTo(mid, 0.001 * 50 / 900 + 1e-9));
      expect(api.cams.last.ms, 0);

      // Camera at 60 Hz (18 in 300 ms), the symbol at most every 50 ms.
      final cams = api.cams.length;
      final sends = api.symbol.length;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(api.cams.length - cams, inInclusiveRange(17, 19));
      expect(api.symbol.length - sends, inInclusiveRange(5, 7));

      await tester.pump(const Duration(milliseconds: 300));
      expect(api.symbol.last, b.latitude);
      expect(api.cams.last.lat, b.latitude);
    });

    testWidgets('not following: the car glides, sent at most every 200 ms', (
      tester,
    ) async {
      freshController();
      await pumpMap(
        tester,
        config: MapConfig(maxZoom: 17, followZoom: 16),
        followAnimation: glide,
      );
      map.followPosition = false;
      await fix(tester, a);
      final cams = api.cams.length;
      final sends = api.symbol.length;
      await fix(tester, b);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final glided = api.symbol.sublist(sends);
      // ~960 ms of frames at 60 Hz, but only about 5 symbol updates: each
      // one makes MapLibre place all labels again.
      expect(glided.length, inInclusiveRange(4, 7));
      expect(glided.last, b.latitude);
      for (var i = 1; i < glided.length; i++) {
        expect(glided[i], greaterThanOrEqualTo(glided[i - 1]));
      }
      expect(api.cams.length, cams, reason: 'camera stays where it is');
    });

    testWidgets('during a gesture the camera is left alone', (tester) async {
      freshController();
      await pumpMap(
        tester,
        config: MapConfig(maxZoom: 17, followZoom: 16),
        followAnimation: glide,
      );
      map.followPosition = true;
      await fix(tester, a);
      final view = tester.widget<MaplibreView>(find.byType(MaplibreView));
      view.onGesture!(GesturePhase.begin, Offset.zero, 1);
      // A pinch does not end following (like flutter_map) ...
      view.onGesture!(GesturePhase.update, Offset.zero, 1.2);
      expect(map.followPosition, isTrue);
      final cams = api.cams.length;
      final sends = api.symbol.length;
      await fix(tester, b);
      await tester.pump(const Duration(milliseconds: 300));
      // ... but the camera belongs to the fingers; the car keeps moving.
      expect(api.cams.length, cams);
      expect(api.symbol.length, greaterThan(sends));

      view.onGesture!(GesturePhase.end, Offset.zero, 1);
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        api.cams.length,
        cams,
        reason: 'until the camera is read back it still belongs to the user',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      expect(api.cams.length, greaterThan(cams), reason: 'follows again');
      // ... and once more after the glide.
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a slow drag in small steps ends following (#18)', (
      tester,
    ) async {
      freshController();
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      map.followPosition = true;
      final view = tester.widget<MaplibreView>(find.byType(MaplibreView));
      view.onGesture!(GesturePhase.begin, Offset.zero, 1);
      for (var i = 0; i < 6; i++) {
        view.onGesture!(GesturePhase.update, const Offset(1.5, 0), 1);
      }
      expect(map.followPosition, isFalse);
      view.onGesture!(GesturePhase.end, Offset.zero, 1);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a pinch does not end following, its focal swing cancels', (
      tester,
    ) async {
      freshController();
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      map.followPosition = true;
      final view = tester.widget<MaplibreView>(find.byType(MaplibreView));
      view.onGesture!(GesturePhase.begin, Offset.zero, 1);
      // Two fingers spread one event at a time: the focal point swings.
      for (var i = 0; i < 20; i++) {
        view.onGesture!(GesturePhase.update, const Offset(-5, 0), 1.02);
        view.onGesture!(GesturePhase.update, const Offset(5, 0), 1.02);
      }
      view.onGesture!(GesturePhase.end, Offset.zero, 1);
      expect(map.followPosition, isTrue);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a tap with jitter does not end following', (tester) async {
      freshController();
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      map.followPosition = true;
      final view = tester.widget<MaplibreView>(find.byType(MaplibreView));
      view.onGesture!(GesturePhase.begin, Offset.zero, 1);
      view.onGesture!(GesturePhase.update, const Offset(1, 1), 1);
      view.onGesture!(GesturePhase.end, Offset.zero, 1);
      expect(map.followPosition, isTrue);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a double tap zoom is kept while following (#18)', (
      tester,
    ) async {
      freshController();
      await pumpMap(
        tester,
        config: MapConfig(maxZoom: 17, followZoom: 14),
        followAnimation: glide,
      );
      map.followPosition = true;
      await fix(tester, a);
      await tester.pump(const Duration(seconds: 1));
      final view = tester.widget<MaplibreView>(find.byType(MaplibreView));
      // Two taps: begin and end each, no scale reported. MapLibre zoomed
      // to 15 (local_map) by itself.
      final before = api.cams.length;
      for (var i = 0; i < 2; i++) {
        view.onGesture!(GesturePhase.begin, Offset.zero, 1);
        view.onGesture!(GesturePhase.end, Offset.zero, 1);
      }
      api.native = const MapCamera(
        latitude: 50.36,
        longitude: 9.42,
        zoom: 15 + maplibreZoomOffset,
        bearing: 0,
        pitch: 0,
      );
      await fix(tester, b);
      await tester.pump(const Duration(seconds: 2));
      // No follow camera with the old zoom in between: it would have undone
      // the double tap.
      final after = api.cams.sublist(before);
      expect(after, isNotEmpty);
      expect(after.where((c) => c.zoom == 14 + maplibreZoomOffset), isEmpty);
      expect(api.cams.last.zoom, 15 + maplibreZoomOffset);
      expect(map.zoom.value, 15);
    });

    testWidgets('a far jump is not glided', (tester) async {
      freshController();
      await pumpMap(
        tester,
        config: MapConfig(maxZoom: 17, followZoom: 16),
        followAnimation: glide,
      );
      map.followPosition = true;
      await fix(tester, a);
      const far = LatLng(50.40, 9.42); // ~4.4 km
      await fix(tester, far);
      expect(api.symbol.last, far.latitude);
      expect(api.cams.last.lat, far.latitude);
    });
  });

  group('taking over the parked map (0.14.1)', () {
    const route = RoutingResult(
      geometry: [
        RoutingPoint(lat: 50.36, lon: 9.42),
        RoutingPoint(lat: 50.37, lon: 9.43),
      ],
      distanceMeters: 1500,
      durationSeconds: 120,
      maneuvers: [],
    );

    Future<void> leave(WidgetTester tester) async {
      // Another page: the renderer goes, the native map is parked.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
    }

    testWidgets('the parked map keeps its zoom and centre (#12)', (
      tester,
    ) async {
      var now = DateTime(2026, 12, 3, 13);
      MapLibreRenderer.debugClock = () => now;
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      map.followPosition = true;
      await drive(tester, 0);
      expect(api.cams.last.zoom, 16 + maplibreZoomOffset);

      // The user zoomed to 13 (local_map) before leaving.
      api.native = const MapCamera(
        latitude: 50.5,
        longitude: 9.5,
        zoom: 13 + maplibreZoomOffset,
        bearing: 0,
        pitch: 0,
      );
      await leave(tester);
      now = now.add(const Duration(seconds: 8));
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      expect(map.zoom.value, 13);
      await drive(tester, 0);
      expect(
        api.cams.last.zoom,
        13 + maplibreZoomOffset,
        reason: 'following keeps the zoom, it does not jump to followZoom',
      );
    });

    testWidgets('a route set before the map exists is shown on open (#20)', (
      tester,
    ) async {
      map.setRoute(route);
      expect(map.followPosition, isFalse);
      const pad = EdgeInsets.fromLTRB(40, 120, 40, 90);
      await pumpMap(
        tester,
        config: MapConfig(maxZoom: 17, overviewPadding: pad),
      );
      expect(
        api.cams.where((c) => c.padding == pad && c.bearing == 0),
        hasLength(1),
        reason: 'the overview reaches the map once it is ready',
      );
    });

    testWidgets('fixes do not rebuild the route GeoJSON (#17)', (tester) async {
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      map.setRoute(route);
      await tester.pump();
      final builds = MapLibreRenderer.debugRouteBuilds;
      map.followPosition = true;
      for (var i = 0; i < 5; i++) {
        await drive(tester, 0);
      }
      expect(MapLibreRenderer.debugRouteBuilds, builds);

      map.setRoute(null);
      await tester.pump();
      expect(MapLibreRenderer.debugRouteBuilds, builds + 1);
    });

    testWidgets('a page change sends neither style nor route again', (
      tester,
    ) async {
      var now = DateTime(2026, 12, 3, 13);
      MapLibreRenderer.debugClock = () => now;
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      map.setRoute(route);
      await tester.pump();
      expect(api.styles, 1);
      final routes = api.geoJson[MaplibreOverlay.route]!;

      for (var i = 0; i < 3; i++) {
        await leave(tester);
        now = now.add(const Duration(seconds: 8));
        await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      }
      expect(api.styles, 1, reason: 'the parked map keeps its style');
      expect(
        api.geoJson[MaplibreOverlay.route],
        routes,
        reason: 'and its route data',
      );

      // A new route still goes out.
      map.setRoute(null);
      await tester.pump();
      expect(api.geoJson[MaplibreOverlay.route], routes + 1);
    });

    testWidgets('a theme change builds the style once, not per frame (#34)', (
      tester,
    ) async {
      ThemeData theme(Brightness b) => ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: b,
        ),
      );
      final config = MapConfig(maxZoom: 17, followZoom: 16);
      await pumpMap(tester, config: config, theme: theme(Brightness.light));
      expect(api.styles, 1);

      // MaterialApp animates the theme: every frame brings an in-between
      // colour scheme.
      await pumpMap(tester, config: config, theme: theme(Brightness.dark));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await tester.pump(const Duration(milliseconds: 500));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(api.styles, 2, reason: 'one new style for the new theme');
    });

    testWidgets('after the keep-alive the new map gets everything again', (
      tester,
    ) async {
      var now = DateTime(2026, 12, 3, 13);
      MapLibreRenderer.debugClock = () => now;
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));
      map.setRoute(route);
      await tester.pump();
      final cams = api.cams.length;
      final routes = api.geoJson[MaplibreOverlay.route]!;

      await leave(tester);
      now = now.add(MapLibreRenderer.keepAlive + const Duration(seconds: 1));
      await pumpMap(tester, config: MapConfig(maxZoom: 17, followZoom: 16));

      expect(api.styles, 2, reason: 'fresh map: style again');
      expect(
        api.geoJson[MaplibreOverlay.route],
        routes + 1,
        reason: 'route again',
      );
      expect(api.cams.length, greaterThan(cams), reason: 'camera again');
    });
  });
}
