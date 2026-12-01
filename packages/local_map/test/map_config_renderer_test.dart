import 'package:flutter_test/flutter_test.dart';
import 'package:local_map/local_map.dart';

void main() {
  group('MapConfig.renderer', () {
    test('is flutter_map by default, the switch is opt-in (0.24.0)', () {
      expect(MapConfig().renderer, MapRenderer.flutterMap);
      expect(MapConfig.hessen.renderer, MapRenderer.flutterMap);
    });

    test('copyWith sets it and keeps it otherwise', () {
      final libre = MapConfig().copyWith(renderer: MapRenderer.maplibre);

      expect(libre.renderer, MapRenderer.maplibre);
      expect(libre.copyWith(followZoom: 16).renderer, MapRenderer.maplibre);
      expect(
        libre.copyWith(renderer: MapRenderer.auto).renderer,
        MapRenderer.auto,
      );
    });

    test('other options survive a renderer change', () {
      final base = MapConfig(labelRotationStep: 45, followZoom: 16);
      final libre = base.copyWith(renderer: MapRenderer.maplibre);

      expect(libre.labelRotationStep, 45);
      expect(libre.followZoom, 16);
    });
  });
}
