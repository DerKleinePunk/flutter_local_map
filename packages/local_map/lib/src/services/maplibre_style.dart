import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart' show visibleForTesting;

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

/// MapLibre zählt Zoomstufen mit 512er Kacheln, flutter_map mit 256er: bei
/// gleicher Zahl zeigt MapLibre die Karte doppelt so groß. Damit der Schalter
/// gleich aussieht, rechnet der MapLibre-Zeichner jede Zoomstufe von local_map
/// um diesen Wert um (Kamera) und verschiebt die Zoomschwellen des Stils.
const double maplibreZoomOffset = -1;

/// Verschiebt alle Zoomangaben in einem Stilwert um [shift]: Stufen in
/// `interpolate`/`step` über `["zoom"]` und alte Funktionen mit `stops`
/// (auch `{"zoom": z, "value": v}`).
@visibleForTesting
Object? shiftZoom(Object? v, double shift) {
  num sh(num z) {
    final r = z + shift;
    return r == r.roundToDouble() ? r.round() : r;
  }

  bool isZoomInput(Object? e) => e is List && e.length == 1 && e[0] == 'zoom';
  if (v is List) {
    final out = [for (final e in v) shiftZoom(e, shift)];
    final head = out.isEmpty ? null : out[0];
    final interpolate =
        (head == 'interpolate' ||
            head == 'interpolate-hcl' ||
            head == 'interpolate-lab') &&
        out.length > 3 &&
        isZoomInput(out[2]);
    final step = head == 'step' && out.length > 2 && isZoomInput(out[1]);
    if (interpolate || step) {
      for (var i = 3; i + 1 < out.length; i += 2) {
        if (out[i] is num) out[i] = sh(out[i] as num);
      }
    }
    return out;
  }
  if (v is Map) {
    final out = <String, dynamic>{
      for (final e in v.entries) e.key as String: shiftZoom(e.value, shift),
    };
    final stops = out['stops'];
    if (stops is List && out['property'] == null) {
      // Zoomfunktion: Stufen [zoom, wert].
      out['stops'] = [
        for (final st in stops)
          if (st is List && st.isNotEmpty && st[0] is num)
            [sh(st[0] as num), ...st.skip(1)]
          else
            st,
      ];
    } else if (stops is List) {
      // Zoom und Eigenschaft: [{"zoom": z, "value": v}, wert].
      out['stops'] = [
        for (final st in stops)
          if (st is List &&
              st.isNotEmpty &&
              st[0] is Map &&
              (st[0] as Map)['zoom'] is num)
            [
              {...(st[0] as Map), 'zoom': sh((st[0] as Map)['zoom'] as num)},
              ...st.skip(1),
            ]
          else
            st,
      ];
    }
    return out;
  }
  return v;
}

/// Schrift für Beschriftungen ohne `text-font`, wenn eigene Glyphen gesetzt
/// sind. Ohne Angabe fragt MapLibre nach dem Stapel
/// `Open Sans Regular,Arial Unicode MS Regular`, also nach einem Ordner mit
/// Komma im Namen. „Open Sans Regular“ aus openmaptiles/fonts (Apache-2.0)
/// deckt Latein, Griechisch und Kyrillisch mit rund 0,4 MB ab.
const maplibreDefaultTextFont = ['Open Sans Regular'];

Map<String, dynamic> _withTextFont(
  Map<String, dynamic> layer,
  List<String> font,
) {
  final layout = (layer['layout'] as Map?)?.cast<String, dynamic>();
  if (font.isEmpty ||
      layer['type'] != 'symbol' ||
      layout == null ||
      !layout.containsKey('text-field') ||
      layout.containsKey('text-font')) {
    return layer;
  }
  return {
    ...layer,
    'layout': {...layout, 'text-font': font},
  };
}

Map<String, dynamic> _shiftLayer(Map<String, dynamic> layer, double shift) {
  if (shift == 0) return layer;
  num sh(num z) {
    final r = z + shift;
    return r == r.roundToDouble() ? r.round() : r;
  }

  return {
    for (final e in layer.entries)
      e.key: (e.key == 'minzoom' || e.key == 'maxzoom') && e.value is num
          ? sh(e.value as num)
          : (e.key == 'paint' || e.key == 'layout' || e.key == 'filter')
          ? shiftZoom(e.value, shift)
          : e.value,
  };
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
///   bleibt, was der Stil hat. Mit Angabe bekommen Beschriftungen ohne
///   `text-font` die Schrift [textFont].
/// * [zoomShift] verschiebt die Zoomschwellen aller Ebenen
///   ([maplibreZoomOffset]).
/// * [fadeMs] wird die Übergangsdauer des Stils (`transition`). MapLibre
///   blendet damit auch neu platzierte Beschriftungen ein (Vorgabe 300 ms);
///   0 zeigt sie sofort, beim Schieben wirkt die Karte so weniger
///   „nachladend“.
/// * Für Route, Verkehr, Punkte und die eigene Position kommen leere
///   GeoJSON-Quellen ([MaplibreOverlay]) mit Ebenen dazu: Route und Verkehr
///   unter der ersten Beschriftungsebene, Punkte und Position ganz oben.
/// Höchste Zoomstufe, für die MapLibre die Quelle des Fahrzeugs zerlegt
/// (darüber vergrößert). 12 hält den Punkt auf ~1 m genau.
const double maplibrePositionMaxZoom = 12;

Map<String, dynamic> buildMaplibreStyle(
  Map<String, dynamic> style, {
  required String mbtilesPath,
  Map<String, String> extraSources = const {},
  String? glyphs,
  List<String> textFont = maplibreDefaultTextFont,
  required MaplibreOverlayStyle overlay,
  double zoomShift = 0,
  int fadeMs = 0,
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
        _shiftLayer(
          _withTextFont({
            for (final e in l.cast<String, dynamic>().entries)
              if (!e.key.startsWith('local_map:')) e.key: e.value,
          }, glyphs == null ? const [] : textFont),
          zoomShift,
        ),
  ];

  for (final id in MaplibreOverlay.sources) {
    sources[id] = {
      'type': 'geojson',
      'data': {'type': 'FeatureCollection', 'features': <Object>[]},
      // Das Fahrzeug ändert sich bis zu 20-mal je Sekunde. MapLibre zerlegt
      // eine GeoJSON-Quelle bei jeder Änderung in alle sichtbaren Kacheln
      // (bei Zoom 16 ~15); bis Zoom 12 und darüber vergrößert sind es ein
      // bis zwei. Auf dem Test-Pi: 300 statt 20 Kachel-Ereignisse je Sekunde,
      // CPU 213 % und Bildlücken über 100 ms beim Wischen.
      if (id == MaplibreOverlay.position) 'maxzoom': maplibrePositionMaxZoom,
    };
  }
  out['sources'] = sources;
  if (glyphs != null) out['glyphs'] = glyphs;
  out['transition'] = {'duration': fadeMs, 'delay': 0};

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
