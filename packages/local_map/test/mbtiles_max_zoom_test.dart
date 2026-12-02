import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_map/src/services/mbtiles_sources.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('maxzoom_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  String mbtiles(Map<String, String> metadata) {
    final path = '${dir.path}/t.mbtiles';
    final db = sqlite3.open(path);
    db.execute('CREATE TABLE metadata (name TEXT, value TEXT)');
    for (final e in metadata.entries) {
      db.execute('INSERT INTO metadata VALUES (?, ?)', [e.key, e.value]);
    }
    db.close();
    return path;
  }

  test('reads maxzoom from the metadata', () {
    expect(readMbtilesMaxZoom(mbtiles({'maxzoom': '14', 'minzoom': '0'})), 14);
  });

  test('is null without the entry, with junk, or without the file', () {
    expect(readMbtilesMaxZoom(mbtiles({'minzoom': '0'})), isNull);
    File('${dir.path}/t.mbtiles').deleteSync();
    expect(readMbtilesMaxZoom(mbtiles({'maxzoom': 'x'})), isNull);
    expect(readMbtilesMaxZoom('${dir.path}/fehlt.mbtiles'), isNull);
  });

  test('is null for a file that is no database', () {
    final path = '${dir.path}/kaputt.mbtiles';
    File(path).writeAsStringSync('keine Datenbank');
    expect(readMbtilesMaxZoom(path), isNull);
  });
}
