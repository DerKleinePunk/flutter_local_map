import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_map/local_map.dart';
import 'package:sqlite3/sqlite3.dart';

/// A raster MBTiles without tiles: enough for flutter_map to start.
String _rasterMbtiles() {
  final dir = Directory.systemTemp.createTempSync('swap');
  addTearDown(() => dir.deleteSync(recursive: true));
  final path = '${dir.path}/r.mbtiles';
  sqlite3.open(path)
    ..execute('CREATE TABLE metadata (name TEXT, value TEXT)')
    ..execute(
      'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, '
      'tile_row INTEGER, tile_data BLOB)',
    )
    ..execute(
      "INSERT INTO metadata VALUES ('format', 'png'), ('minzoom', '8'), "
      "('maxzoom', '16'), ('bounds', '8,50,10,52')",
    )
    ..dispose();
  return path;
}

void main() {
  testWidgets('flutter_map: a new controller can move the camera (#19)', (
    tester,
  ) async {
    final path = _rasterMbtiles();
    final first = LocalMapController();
    final second = LocalMapController();
    addTearDown(first.dispose);
    addTearDown(second.dispose);

    Future<void> show(LocalMapController c) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: MapView(
              mbtilesPath: path,
              config: MapConfig(
                renderer: MapRenderer.flutterMap,
                initialZoom: 12,
              ),
              controller: c,
            ),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    await show(first);
    first.zoomIn();
    await tester.pump();
    expect(first.zoom.value, 13, reason: 'the first controller works');

    await show(second);
    final before = second.zoom.value;
    second.zoomIn();
    await tester.pump();
    expect(second.zoom.value, before + 1);
  });
}
