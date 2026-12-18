import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_map/local_map.dart';
import 'package:local_map/src/services/map_camera_bounds.dart';

void main() {
  group('parseMbtilesBounds', () {
    test('liest west,sued,ost,nord in WGS84', () {
      final bounds = parseMbtilesBounds('10.28,52.12,10.78,52.42');

      expect(bounds, isNotNull);
      expect(bounds!.west, closeTo(10.28, 1e-9));
      expect(bounds.south, closeTo(52.12, 1e-9));
      expect(bounds.east, closeTo(10.78, 1e-9));
      expect(bounds.north, closeTo(52.42, 1e-9));
    });

    test('toleriert Leerzeichen zwischen den Werten', () {
      expect(parseMbtilesBounds(' 5.86 , 47.26 , 15.05 , 55.14 '), isNotNull);
    });

    test('verwirft unvollstaendige, unlesbare und unplausible Angaben', () {
      expect(parseMbtilesBounds('10.28,52.12,10.78'), isNull);
      expect(parseMbtilesBounds('west,52.12,10.78,52.42'), isNull);
      expect(parseMbtilesBounds(''), isNull);
      // Ost links von West bzw. Nord unter Sued
      expect(parseMbtilesBounds('10.78,52.12,10.28,52.42'), isNull);
      expect(parseMbtilesBounds('10.28,52.42,10.78,52.12'), isNull);
      // ausserhalb des Gradnetzes
      expect(parseMbtilesBounds('-190,52.12,10.78,52.42'), isNull);
      expect(parseMbtilesBounds('10.28,52.12,10.78,95'), isNull);
    });
  });

  group('centerWithinTiles', () {
    final braunschweig = LatLngBounds(
      const LatLng(52.12, 10.28),
      const LatLng(52.42, 10.78),
    );

    test('laesst eine Position innerhalb der Abdeckung unveraendert', () {
      const inside = LatLng(52.27, 10.53);

      expect(
        centerWithinTiles(configured: inside, bounds: braunschweig),
        equals(inside),
      );
    });

    test('rueckt eine Position ausserhalb in die Mitte der Kacheln', () {
      // Der Standardstart der App liegt in Hessen, die Kacheln decken
      // Braunschweig ab - genau der Fall, der auf dem Pi eine leere Karte
      // ergeben hat.
      const alsfeld = LatLng(50.6521, 9.1624);

      final result = centerWithinTiles(
        configured: alsfeld,
        bounds: braunschweig,
      );

      expect(result, isNot(equals(alsfeld)));
      expect(braunschweig.contains(result), isTrue);
      // LatLngBounds.center rechnet ueber Mercator, liegt also leicht
      // noerdlich der arithmetischen Mitte - daher die grobe Toleranz.
      expect(result.latitude, closeTo(52.27, 0.01));
      expect(result.longitude, closeTo(10.53, 0.01));
    });

    test('ohne bounds bleibt die konfigurierte Position stehen', () {
      const alsfeld = LatLng(50.6521, 9.1624);

      expect(
        centerWithinTiles(configured: alsfeld, bounds: null),
        equals(alsfeld),
      );
    });

    test('ohne konfigurierte Position startet die Karte in der Mitte', () {
      final result = centerWithinTiles(configured: null, bounds: braunschweig);

      expect(result.latitude, closeTo(52.27, 0.01));
      expect(result.longitude, closeTo(10.53, 0.01));
    });

    test('ohne Position und ohne bounds bleibt nur der Rueckfall', () {
      expect(
        centerWithinTiles(configured: null, bounds: null),
        equals(fallbackCenter),
      );
    });
  });

  group('effectiveCameraBounds', () {
    final braunschweig = LatLngBounds(
      const LatLng(52.12, 10.28),
      const LatLng(52.42, 10.78),
    );
    final hessen = LatLngBounds(
      const LatLng(49.3963, 7.7726),
      const LatLng(51.6569, 10.2358),
    );

    test('eine ausdrueckliche Vorgabe hat Vorrang', () {
      expect(
        effectiveCameraBounds(configured: hessen, tiles: braunschweig),
        equals(hessen),
      );
    });

    test('ohne Vorgabe halten die Kachelgrenzen die Kamera fest', () {
      expect(
        effectiveCameraBounds(configured: null, tiles: braunschweig),
        equals(braunschweig),
      );
    });

    test('ohne beides bleibt die Kamera frei', () {
      expect(effectiveCameraBounds(configured: null, tiles: null), isNull);
    });
  });

  group('effectiveMinZoom', () {
    final braunschweig = LatLngBounds(
      const LatLng(52.12, 10.28),
      const LatLng(52.42, 10.78),
    );
    final deutschland = LatLngBounds(
      const LatLng(47.265430, 5.864417),
      const LatLng(55.147770, 15.050780),
    );

    test('kleiner Ausschnitt hebt die Untergrenze an', () {
      // 0,5 Grad Breite -> 360/0,5 = 720 -> log2(720) ~ 9,49
      final result = effectiveMinZoom(
        fromMetadata: 4,
        max: 17,
        tiles: braunschweig,
      );

      expect(result, closeTo(9.49, 0.01));
    });

    test('grosser Ausschnitt hebt sie kaum an', () {
      // rund 9,19 Grad Breite -> log2(360/9,19) ~ 5,29
      final result = effectiveMinZoom(
        fromMetadata: 4,
        max: 17,
        tiles: deutschland,
      );

      expect(result, closeTo(5.29, 0.01));
    });

    test('eine bereits hoehere Vorgabe bleibt stehen', () {
      expect(
        effectiveMinZoom(fromMetadata: 12, max: 17, tiles: braunschweig),
        equals(12),
      );
    });

    test('auch eine Vorgabe ueber dem Maximum nicht (#26)', () {
      // Uebersichtskarte bis z8, minZoom 10 aus der Konfiguration: sonst
      // warf clamp(min, max) beim Start.
      expect(effectiveMinZoom(fromMetadata: 10, max: 8, tiles: null), 8);
      expect(effectiveMinZoom(fromMetadata: 10, max: 8, tiles: deutschland), 8);
    });

    test('die Untergrenze uebersteigt nie den Maximalzoom', () {
      expect(
        effectiveMinZoom(fromMetadata: 4, max: 8, tiles: braunschweig),
        equals(8),
      );
    });

    test('ohne Kachelgrenzen bleibt es bei den Metadaten', () {
      expect(
        effectiveMinZoom(fromMetadata: 4, max: 17, tiles: null),
        equals(4),
      );
    });
  });

  group('followCameraZoom', () {
    test('beim Einschalten des Folgemodus auf followZoom', () {
      // Uebersicht ueber eine Stadtfahrt: Zoom 12,4.
      expect(
        followCameraZoom(
          current: 12.4,
          followZoom: 16,
          apply: true,
          min: 10,
          max: 17,
        ),
        16,
      );
    });

    test('danach bleibt der Zoom, den der Fahrer gewaehlt hat', () {
      expect(
        followCameraZoom(
          current: 14,
          followZoom: 16,
          apply: false,
          min: 10,
          max: 17,
        ),
        14,
      );
    });

    test('ohne followZoom wie bisher (Gegenprobe)', () {
      expect(
        followCameraZoom(
          current: 12.4,
          followZoom: null,
          apply: true,
          min: 10,
          max: 17,
        ),
        12.4,
      );
    });

    test('begrenzt auf den Zoombereich der Kacheln', () {
      expect(
        followCameraZoom(
          current: 12,
          followZoom: 16,
          apply: true,
          min: 10,
          max: 14,
        ),
        14,
      );
    });
  });

  group('steppedZoom', () {
    test('eine Stufe hinein und heraus', () {
      expect(steppedZoom(current: 11, direction: 1, min: 9, max: 17), 12);
      expect(steppedZoom(current: 11, direction: -1, min: 9, max: 17), 10);
    });

    test('bleibt an den Anschlaegen stehen', () {
      expect(steppedZoom(current: 17, direction: 1, min: 9, max: 17), 17);
      expect(steppedZoom(current: 9, direction: -1, min: 9, max: 17), 9);
    });

    test('rueckt von einem Zwischenwert auf eine runde Stufe zu', () {
      // Nach einer Kneifgeste steht der Zoom selten auf einer ganzen Stufe.
      expect(
        steppedZoom(current: 10.02, direction: 1, min: 9.49, max: 17),
        closeTo(11.02, 1e-9),
      );
    });

    test('haelt die Untergrenze aus den Kachelgrenzen ein', () {
      expect(
        steppedZoom(current: 9.8, direction: -1, min: 9.49, max: 17),
        closeTo(9.49, 1e-9),
      );
    });
  });

  group('searchResultZoom', () {
    test('fester Wert schlaegt den Zoom des Treffers', () {
      expect(
        searchResultZoom(configured: 15, fromResult: 7, min: 4, max: 17),
        15,
      );
    });

    test('ohne festen Wert gilt der Zoom des Treffers', () {
      expect(
        searchResultZoom(configured: null, fromResult: 10, min: 4, max: 17),
        10,
      );
    });

    test('bleibt im Zoombereich der Kacheln', () {
      expect(
        searchResultZoom(configured: 15, fromResult: 7, min: 4, max: 14),
        14,
      );
      expect(
        searchResultZoom(configured: null, fromResult: 3, min: 4, max: 17),
        4,
      );
    });
  });

  group('overviewCameraFit (Routen-Übersicht)', () {
    // Route Radmühl -> Alsfeld, hochkant wie beim Befund am 14.10.
    const route = [LatLng(50.4102, 9.3649), LatLng(50.7519, 9.2692)];
    final camera = MapCamera(
      crs: const Epsg3857(),
      center: const LatLng(50.5, 9.3),
      zoom: 12,
      rotation: 0,
      nonRotatedSize: const Size(1024, 600),
    );

    /// Bildschirmlage (y) von Start und Ziel nach der Einpassung.
    (double, double) screenY(EdgeInsets padding) {
      final fitted = overviewCameraFit(
        points: route,
        padding: padding,
        maxZoom: 18,
      ).fit(camera);
      final moved = camera.withPosition(
        center: fitted.center,
        zoom: fitted.zoom,
      );
      return (
        moved.latLngToScreenOffset(route.first).dy,
        moved.latLngToScreenOffset(route.last).dy,
      );
    }

    test('Default 44 rundum: Start und Ziel 44 px vom Rand', () {
      final (start, ziel) = screenY(MapConfig().overviewPadding);
      expect(ziel, closeTo(44, 1));
      expect(start, closeTo(600 - 44, 1));
    });

    test('Rand oben/unten hält Start und Ziel aus Suchfeld und Panel', () {
      const padding = EdgeInsets.fromLTRB(44, 120, 44, 130);
      final (start, ziel) = screenY(padding);
      expect(ziel, greaterThanOrEqualTo(120 - 1));
      expect(start, lessThanOrEqualTo(600 - 130 + 1));
    });
  });
}
