import 'dart:convert';
import 'dart:ui' show Color;

/// GeoJSON-Quellen, die [buildMaplibreStyle] für die Ebenen über den Kacheln
/// anlegt und die der MapLibre-Zeichner mit Daten füllt.
abstract final class MaplibreOverlay {
  static const String route = 'local_map-route';
  static const String traffic = 'local_map-traffic';
  static const String points = 'local_map-points';
  static const String position = 'local_map-position';

  /// Name des Stilbilds für die eigene Position (Pfeil im Kreis).
  static const String positionImage = 'local_map-position-arrow';

  /// Alle Quellen, in der Reihenfolge, in der sie leer angelegt werden.
  static const List<String> sources = [route, traffic, points, position];
}

/// Farben und Breiten der Ebenen über den Kacheln, als MapLibre-Werte.
class MaplibreOverlayStyle {
  const MaplibreOverlayStyle({
    required this.route,
    required this.routeWidth,
    required this.position,
    required this.onPosition,
    required this.start,
    required this.destination,
    required this.highlight,
  });

  final Color route;
  final double routeWidth;
  final Color position;
  final Color onPosition;
  final Color start;
  final Color destination;
  final Color highlight;
}

/// `#rrggbb` für MapLibre (Deckkraft getrennt über `*-opacity`).
String maplibreColor(Color c) {
  String hex(double v) =>
      (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${hex(c.r)}${hex(c.g)}${hex(c.b)}';
}

/// Macht aus einem local_map-Stil (für vector_map_tiles) einen Stil für
/// MapLibre Native:
///
/// * Die Kachelquelle zeigt per `mbtiles://` auf [mbtilesPath]. Das ist die
///   Quelle mit einem der Namen aus [mainSourceAliases], sonst die erste
///   Vektorquelle.
/// * Quellen aus [extraSources] (Name → MBTiles-Pfad, wie
///   `MapConfig.extraVectorSources`) zeigen auf ihre Datei; alle anderen
///   Quellen fallen samt ihrer Ebenen weg.
/// * Eigene Schlüssel (`local_map:*`) fallen weg.
/// * [glyphs] wird die Glyphen-URL (`{fontstack}`/`{range}`); ohne Angabe
///   bleibt, was der Stil hat.
/// * Für Route, Verkehr, Punkte und die eigene Position kommen leere
///   GeoJSON-Quellen ([MaplibreOverlay]) mit Ebenen dazu: Route und Verkehr
///   unter der ersten Beschriftungsebene, Punkte und Position ganz oben.
Map<String, dynamic> buildMaplibreStyle(
  Map<String, dynamic> style, {
  required String mbtilesPath,
  Map<String, String> extraSources = const {},
  String? glyphs,
  required MaplibreOverlayStyle overlay,
  Set<String> mainSourceAliases = const {
    'openmaptiles',
    'versatiles-shortbread',
    'shortbread',
  },
}) {
  final out = <String, dynamic>{
    for (final e in style.entries)
      if (!e.key.startsWith('local_map:')) e.key: e.value,
  };
  final inSources = (style['sources'] as Map?)?.cast<String, dynamic>() ?? {};

  String? mainId;
  for (final id in inSources.keys) {
    if (mainSourceAliases.contains(id)) {
      mainId = id;
      break;
    }
  }
  mainId ??= inSources.entries
      .where((e) => (e.value as Map?)?['type'] == 'vector')
      .map((e) => e.key)
      .firstOrNull;

  final sources = <String, dynamic>{};
  for (final e in inSources.entries) {
    final path = e.key == mainId ? mbtilesPath : extraSources[e.key];
    if (path == null) continue;
    final src = (e.value as Map).cast<String, dynamic>();
    sources[e.key] = <String, dynamic>{
      for (final s in src.entries)
        if (!s.key.startsWith('local_map:') && s.key != 'tiles') s.key: s.value,
      'url': 'mbtiles://$path',
    };
  }

  final layers = <Map<String, dynamic>>[
    for (final l in (style['layers'] as List? ?? const []))
      if (l is Map && (l['source'] == null || sources.containsKey(l['source'])))
        {
          for (final e in l.cast<String, dynamic>().entries)
            if (!e.key.startsWith('local_map:')) e.key: e.value,
        },
  ];

  for (final id in MaplibreOverlay.sources) {
    sources[id] = {
      'type': 'geojson',
      'data': {'type': 'FeatureCollection', 'features': <Object>[]},
    };
  }
  out['sources'] = sources;
  if (glyphs != null) out['glyphs'] = glyphs;

  final w = overlay.routeWidth;
  final lineLayers = <Map<String, dynamic>>[
    {
      'id': 'local_map-route-casing',
      'type': 'line',
      'source': MaplibreOverlay.route,
      'layout': {'line-join': 'round', 'line-cap': 'round'},
      'paint': {
        'line-color': maplibreColor(overlay.onPosition),
        'line-width': w + 3,
      },
    },
    {
      'id': 'local_map-route',
      'type': 'line',
      'source': MaplibreOverlay.route,
      'layout': {'line-join': 'round', 'line-cap': 'round'},
      'paint': {'line-color': maplibreColor(overlay.route), 'line-width': w},
    },
    {
      'id': 'local_map-traffic',
      'type': 'line',
      'source': MaplibreOverlay.traffic,
      'layout': {'line-join': 'round', 'line-cap': 'round'},
      'paint': {
        'line-color': ['get', 'color'],
        'line-width': w > 3 ? w - 1 : 2,
      },
    },
  ];
  final topLayers = <Map<String, dynamic>>[
    {
      'id': 'local_map-points',
      'type': 'circle',
      'source': MaplibreOverlay.points,
      'paint': {
        'circle-radius': 8,
        'circle-color': [
          'match',
          ['get', 'kind'],
          'start',
          maplibreColor(overlay.start),
          'destination',
          maplibreColor(overlay.destination),
          maplibreColor(overlay.highlight),
        ],
        'circle-stroke-color': '#ffffff',
        'circle-stroke-width': 2,
      },
    },
    // Pfeil im Kreis wie bei flutter_map, ein Bild aus Flutter
    // ([MaplibreOverlay.positionImage]); dreht mit dem Kurs auf der Karte.
    {
      'id': 'local_map-position',
      'type': 'symbol',
      'source': MaplibreOverlay.position,
      'layout': {
        'icon-image': MaplibreOverlay.positionImage,
        'icon-rotate': [
          'coalesce',
          ['get', 'heading'],
          0,
        ],
        'icon-rotation-alignment': 'map',
        'icon-pitch-alignment': 'map',
        'icon-allow-overlap': true,
        'icon-ignore-placement': true,
      },
    },
  ];
  final firstSymbol = layers.indexWhere((l) => l['type'] == 'symbol');
  layers.insertAll(firstSymbol < 0 ? layers.length : firstSymbol, lineLayers);
  layers.addAll(topLayers);
  out['layers'] = layers;
  return out;
}

/// Eine Linie als GeoJSON-FeatureCollection; leer bei weniger als zwei
/// Punkten. [points] sind (Breite, Länge).
String lineGeoJson(List<(double, double)> points) => jsonEncode({
  'type': 'FeatureCollection',
  'features': [
    if (points.length >= 2)
      {
        'type': 'Feature',
        'properties': <String, Object>{},
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            for (final p in points) [p.$2, p.$1],
          ],
        },
      },
  ],
});

/// Mehrere Linien mit je einer Farbe (Verkehr auf der Route).
String coloredLinesGeoJson(List<(List<(double, double)>, Color)> lines) =>
    jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        for (final (points, color) in lines)
          if (points.length >= 2)
            {
              'type': 'Feature',
              'properties': {'color': maplibreColor(color)},
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  for (final p in points) [p.$2, p.$1],
                ],
              },
            },
      ],
    });

/// Punkte mit einer Art (`start`, `destination`, `highlight`, `position`)
/// und optional einem Kurs in Grad.
String pointsGeoJson(List<(double, double, String, double?)> points) =>
    jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        for (final (lat, lon, kind, heading) in points)
          {
            'type': 'Feature',
            'properties': {'kind': kind, 'heading': ?heading},
            'geometry': {
              'type': 'Point',
              'coordinates': [lon, lat],
            },
          },
      ],
    });
