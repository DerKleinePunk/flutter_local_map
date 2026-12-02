import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ihs_maplibre_view/ihs_maplibre_view.dart';
import 'package:local_map/local_map.dart';
import 'package:local_map/src/services/maplibre_style.dart'
    show maplibreZoomOffset;
import 'package:local_map/src/widgets/maplibre_renderer.dart';
import 'package:sqlite3/sqlite3.dart';

/// One camera command as the renderer sent it.
class _Cam {
  _Cam(this.zoom, this.bearing, this.padding);
  final double zoom;
  final double bearing;
  final EdgeInsets padding;
}

/// Native side without a library: accepts everything, records the camera.
class _FakeApi implements MaplibreNativeApi {
  final cams = <_Cam>[];
  final gestures = <double>[];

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
    cams.add(_Cam(zoom, bearing, EdgeInsets.zero));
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
    cams.add(_Cam(zoom, bearing, padding));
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
  }) {
    gestures.add(scale);
    return true;
  }

  @override
  bool setStyleJson(int viewId, String json) => true;
  @override
  bool setGeoJson(int viewId, String sourceId, String geoJson) => true;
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
  @override
  MapCamera? getCamera(int viewId) => null;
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
  final channelCalls = <String>[];

  setUp(() {
    api = _FakeApi();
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
    String mbtiles = '/nonexistent.mbtiles',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: MapLibreRenderer(
            mbtilesPath: mbtiles,
            config: config,
            controller: map,
            layerStyle: const MapLayerStyle(),
            navigationAnchor: 0.75,
            followAnimation: Duration.zero,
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
}
