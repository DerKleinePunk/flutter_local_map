import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:local_map/src/services/maplibre_style.dart';

const _overlay = MaplibreOverlayStyle(
  route: Color(0xFF1565C0),
  routeWidth: 5,
  position: Color(0xFF00E5FF),
  onPosition: Color(0xFFFFFFFF),
  start: Color(0xFF2E7D32),
  destination: Color(0xFFC62828),
  highlight: Color(0xFFFF8F00),
);

Map<String, dynamic> _style() => {
  'version': 8,
  'local_map:note': 'weg',
  'glyphs': 'https://example.org/{fontstack}/{range}.pbf',
  'sources': {
    'openmaptiles': {
      'type': 'vector',
      'tiles': ['x/{z}/{x}/{y}'],
      'local_map:foo': 1,
    },
    'contours': {'type': 'vector'},
    'satellite': {'type': 'raster'},
  },
  'layers': [
    {'id': 'bg', 'type': 'background'},
    {'id': 'road', 'type': 'line', 'source': 'openmaptiles'},
    {'id': 'hl', 'type': 'line', 'source': 'contours'},
    {'id': 'sat', 'type': 'raster', 'source': 'satellite'},
    {'id': 'label', 'type': 'symbol', 'source': 'openmaptiles'},
  ],
};

List<String> _ids(Map<String, dynamic> s) => [
  for (final l in s['layers'] as List) (l as Map)['id'] as String,
];

void main() {
  test('points the main source at the MBTiles file and drops the rest', () {
    final s = buildMaplibreStyle(
      _style(),
      mbtilesPath: '/data/hessen.mbtiles',
      overlay: _overlay,
    );
    final sources = s['sources'] as Map;
    expect(sources['openmaptiles'], {
      'type': 'vector',
      'url': 'mbtiles:///data/hessen.mbtiles',
    });
    expect(sources.containsKey('contours'), isFalse);
    expect(sources.containsKey('satellite'), isFalse);
    expect(_ids(s), isNot(contains('hl')));
    expect(_ids(s), isNot(contains('sat')));
    expect(s.containsKey('local_map:note'), isFalse);
    expect(s['glyphs'], 'https://example.org/{fontstack}/{range}.pbf');
  });

  test('the position source is cut only up to zoom 12', () {
    final s = buildMaplibreStyle(
      _style(),
      mbtilesPath: '/x.mbtiles',
      overlay: _overlay,
    );
    final sources = s['sources'] as Map;
    expect(
      (sources[MaplibreOverlay.position] as Map)['maxzoom'],
      maplibrePositionMaxZoom,
    );
    expect(
      (sources[MaplibreOverlay.route] as Map).containsKey('maxzoom'),
      isFalse,
    );
  });

  test('labels show at once: transition 0 unless asked otherwise', () {
    final s = buildMaplibreStyle(
      {
        ..._style(),
        'transition': {'duration': 300},
      },
      mbtilesPath: '/x.mbtiles',
      overlay: _overlay,
    );
    expect(s['transition'], {'duration': 0, 'delay': 0});
    final slow = buildMaplibreStyle(
      _style(),
      mbtilesPath: '/x.mbtiles',
      overlay: _overlay,
      fadeMs: 150,
    );
    expect(slow['transition'], {'duration': 150, 'delay': 0});
  });

  test('keeps extra sources with their files and sets glyphs', () {
    final s = buildMaplibreStyle(
      _style(),
      mbtilesPath: '/m.mbtiles',
      extraSources: {'contours': '/c.mbtiles'},
      glyphs: 'file:///g/{fontstack}/{range}.pbf',
      overlay: _overlay,
    );
    expect((s['sources'] as Map)['contours'], {
      'type': 'vector',
      'url': 'mbtiles:///c.mbtiles',
    });
    expect(_ids(s), contains('hl'));
    expect(s['glyphs'], 'file:///g/{fontstack}/{range}.pbf');
  });

  group('text-font', () {
    Map<String, dynamic> styleWithLabels() => {
      'version': 8,
      'sources': {
        'openmaptiles': {'type': 'vector'},
      },
      'layers': [
        {
          'id': 'plain',
          'type': 'symbol',
          'source': 'openmaptiles',
          'layout': {'text-field': '{name}'},
        },
        {
          'id': 'own',
          'type': 'symbol',
          'source': 'openmaptiles',
          'layout': {
            'text-field': '{name}',
            'text-font': ['Noto Sans Bold'],
          },
        },
        {
          'id': 'icon',
          'type': 'symbol',
          'source': 'openmaptiles',
          'layout': {'icon-image': 'x'},
        },
      ],
    };
    Map<String, Map> byId(Map<String, dynamic> s) => {
      for (final l in s['layers'] as List)
        (l as Map)['id'] as String: l['layout'] as Map? ?? const {},
    };

    test('gets the default font with own glyphs, keeps an explicit one', () {
      final l = byId(
        buildMaplibreStyle(
          styleWithLabels(),
          mbtilesPath: '/m',
          glyphs: 'file:///g/{fontstack}/{range}.pbf',
          overlay: _overlay,
        ),
      );
      expect(l['plain']!['text-font'], maplibreDefaultTextFont);
      expect(l['own']!['text-font'], ['Noto Sans Bold']);
      expect(l['icon']!.containsKey('text-font'), isFalse);
      expect(l['local_map-position']!.containsKey('text-font'), isFalse);
    });

    test('takes a given font', () {
      final l = byId(
        buildMaplibreStyle(
          styleWithLabels(),
          mbtilesPath: '/m',
          glyphs: 'file:///g/{fontstack}/{range}.pbf',
          textFont: const ['Roboto Regular'],
          overlay: _overlay,
        ),
      );
      expect(l['plain']!['text-font'], ['Roboto Regular']);
    });

    test('stays untouched without own glyphs', () {
      final l = byId(
        buildMaplibreStyle(
          styleWithLabels(),
          mbtilesPath: '/m',
          overlay: _overlay,
        ),
      );
      expect(l['plain']!.containsKey('text-font'), isFalse);
    });
  });

  test(
    'puts route and traffic under the labels, points and position on top',
    () {
      final ids = _ids(
        buildMaplibreStyle(_style(), mbtilesPath: '/m', overlay: _overlay),
      );
      expect(ids, [
        'bg',
        'road',
        'local_map-route-casing',
        'local_map-route',
        'local_map-traffic',
        'label',
        'local_map-points',
        'local_map-position',
      ]);
    },
  );

  test('takes the first vector source when no alias matches', () {
    final s = buildMaplibreStyle(
      {
        'version': 8,
        'sources': {
          'r': {'type': 'raster'},
          'mine': {'type': 'vector'},
        },
        'layers': <Object>[],
      },
      mbtilesPath: '/m',
      overlay: _overlay,
    );
    expect((s['sources'] as Map)['mine'], {
      'type': 'vector',
      'url': 'mbtiles:///m',
    });
    for (final id in MaplibreOverlay.sources) {
      expect((s['sources'] as Map)[id]['type'], 'geojson');
    }
  });

  test('colors are #rrggbb', () {
    expect(maplibreColor(const Color(0x801565C0)), '#1565c0');
  });

  test('GeoJSON helpers write lon/lat order', () {
    final line = jsonDecode(lineGeoJson([(50, 8), (51, 9)])) as Map;
    expect((line['features'] as List).single['geometry']['coordinates'], [
      [8, 50],
      [9, 51],
    ]);
    expect((jsonDecode(lineGeoJson([(50, 8)])) as Map)['features'], isEmpty);
    final pts = jsonDecode(pointsGeoJson([(50, 8, 'start', null)])) as Map;
    final f = (pts['features'] as List).single as Map;
    expect(f['properties'], {'kind': 'start'});
    expect(f['geometry']['coordinates'], [8, 50]);
    final traffic =
        jsonDecode(
              coloredLinesGeoJson([
                ([(50.0, 8.0), (50.1, 8.1)], const Color(0xFFD32F2F)),
              ]),
            )
            as Map;
    expect(
      (traffic['features'] as List).single['properties']['color'],
      '#d32f2f',
    );
  });

  group('zoom shift', () {
    test('moves minzoom/maxzoom and zoom stops, leaves other numbers', () {
      final s = buildMaplibreStyle(
        {
          'version': 8,
          'sources': {
            'openmaptiles': {'type': 'vector'},
          },
          'layers': [
            {
              'id': 'a',
              'type': 'line',
              'source': 'openmaptiles',
              'minzoom': 11,
              'maxzoom': 15.5,
              'filter': [
                '>=',
                ['zoom'],
                12,
              ],
              'paint': {
                'line-width': [
                  'interpolate',
                  ['linear'],
                  ['zoom'],
                  10,
                  1,
                  16,
                  4,
                ],
                'line-opacity': [
                  'step',
                  ['zoom'],
                  0.2,
                  13,
                  1,
                ],
                'line-color': [
                  'interpolate',
                  ['linear'],
                  ['get', 'x'],
                  10,
                  1,
                  20,
                  2,
                ],
                'line-gap-width': {
                  'stops': [
                    [12, 0],
                    [14, 2],
                  ],
                },
                'line-blur': {
                  'property': 'rank',
                  'stops': [
                    [
                      {'zoom': 12, 'value': 1},
                      0,
                    ],
                  ],
                },
              },
            },
          ],
        },
        mbtilesPath: '/m',
        overlay: _overlay,
        zoomShift: maplibreZoomOffset,
      );
      final a = (s['layers'] as List).first as Map;
      expect(a['minzoom'], 10);
      expect(a['maxzoom'], 14.5);
      final paint = a['paint'] as Map;
      expect(paint['line-width'], [
        'interpolate',
        ['linear'],
        ['zoom'],
        9,
        1,
        15,
        4,
      ]);
      expect(paint['line-opacity'], [
        'step',
        ['zoom'],
        0.2,
        12,
        1,
      ]);
      expect(paint['line-color'], [
        'interpolate',
        ['linear'],
        ['get', 'x'],
        10,
        1,
        20,
        2,
      ]);
      expect(paint['line-gap-width'], {
        'stops': [
          [11, 0],
          [13, 2],
        ],
      });
      expect(((paint['line-blur'] as Map)['stops'] as List).first, [
        {'zoom': 11, 'value': 1},
        0,
      ]);
      // A comparison with ['zoom'] in a filter is no stop list.
      expect(a['filter'], [
        '>=',
        ['zoom'],
        12,
      ]);
    });

    test('no shift leaves the layer as it is', () {
      final l = {'id': 'x', 'type': 'background', 'minzoom': 3};
      final s = buildMaplibreStyle(
        {
          'version': 8,
          'sources': <String, Object>{},
          'layers': [l],
        },
        mbtilesPath: '/m',
        overlay: _overlay,
      );
      expect((s['layers'] as List).first, l);
    });
  });
}
