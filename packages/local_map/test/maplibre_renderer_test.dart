import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_map/local_map.dart';
import 'package:local_map/src/widgets/maplibre_renderer.dart';

void main() {
  group('fitZoom', () {
    test('a box a quarter of the world wide fills 512 px at zoom 2', () {
      // 90° of 360° → 1/4 of the world = 512 * 2^z / 4 px wide.
      final z = fitZoom(
        south: -1,
        west: 0,
        north: 1,
        east: 90,
        width: 512,
        height: 10000,
        maxZoom: 22,
      );
      expect(z, closeTo(2, 1e-9));
    });

    test('never goes above maxZoom, also for a single point', () {
      expect(
        fitZoom(
          south: 50,
          west: 8,
          north: 50,
          east: 8,
          width: 800,
          height: 600,
          maxZoom: 17,
        ),
        17,
      );
      expect(
        fitZoom(
          south: 50.1,
          west: 8.68,
          north: 50.1001,
          east: 8.6801,
          width: 800,
          height: 600,
          maxZoom: 16,
        ),
        16,
      );
    });

    test('the narrower side decides', () {
      final wide = fitZoom(
        south: 50,
        west: 8,
        north: 50.01,
        east: 9,
        width: 1000,
        height: 1000,
        maxZoom: 22,
      );
      final tall = fitZoom(
        south: 50,
        west: 8,
        north: 51,
        east: 8.01,
        width: 1000,
        height: 1000,
        maxZoom: 22,
      );
      expect(wide, lessThan(12));
      expect(tall, lessThan(12));
    });
  });

  testWidgets('MapView falls back to flutter_map without the native library', (
    tester,
  ) async {
    // In tests there is no libmaplibre_view.so: renderer maplibre must not
    // leave the host with an empty map.
    expect(MapLibreRenderer.available, isFalse);
    MapView.debugResetMissingLibraryLog();
    final logged = <String>[];
    final saved = debugPrint;
    debugPrint = (m, {wrapWidth}) => logged.add(m ?? '');
    await tester.pumpWidget(
      MaterialApp(
        home: MapView(config: MapConfig(renderer: MapRenderer.maplibre)),
      ),
    );
    await tester.pump();
    expect(find.byType(MapLibreRenderer), findsNothing);
    // The host can see why in its log, once.
    await tester.pumpWidget(
      MaterialApp(
        home: MapView(
          key: UniqueKey(),
          config: MapConfig(renderer: MapRenderer.maplibre),
        ),
      ),
    );
    debugPrint = saved;
    expect(
      logged.where((m) => m.startsWith('[local_map] MapLibre requested')),
      hasLength(1),
    );
  });

  testWidgets('the position arrow is premultiplied RGBA, arrow in the middle', (
    tester,
  ) async {
    final (rgba, px) = (await tester.runAsync(
      () => renderPositionArrow(
        fill: const Color(0xFF0000FF),
        arrow: const Color(0xFFFFFFFF),
        size: 42,
        pixelRatio: 2,
      ),
    ))!;
    expect(px, 84);
    expect(rgba.length, 84 * 84 * 4);
    int alpha(int x, int y) => rgba[(y * px + x) * 4 + 3];
    // Corner transparent, a point on the ring opaque blue, the middle white.
    expect(alpha(0, 0), 0);
    final ring = (42 * px + 12) * 4;
    expect(rgba.sublist(ring, ring + 4), [0, 0, 255, 255]);
    final mid = (42 * px + 42) * 4;
    expect(rgba.sublist(mid, mid + 4), [255, 255, 255, 255]);
  });

  testWidgets('MapLibreRenderer shows the attribution from the config', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MapLibreRenderer(
          mbtilesPath: '/nonexistent.mbtiles',
          config: MapConfig(attributionText: '© Test OSM'),
          controller: null,
          layerStyle: const MapLayerStyle(),
          navigationAnchor: 0.72,
          followAnimation: Duration.zero,
          onFailed: (_) {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('© Test OSM'), findsOneWidget);
  });
}
