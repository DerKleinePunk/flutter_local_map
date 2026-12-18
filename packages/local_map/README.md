# local_map

Offline-Kartendarstellung als wiederverwendbares Flutter-Package: MBTiles
(Raster **und** Vektor/pbf), Offline-Geocoding über eine SQLite-Namensdatenbank,
Routing gegen einen lokalen Valhalla-Server und ein NMEA-GPS-Simulator.

Das Package ist aus der Desktop-App im Repository-Root (`map_local`)
herausgezogen. Diese App bleibt die Referenz-Implementierung und zeigt, wie das
Package eingebunden wird — siehe [`../../lib/main.dart`](../../lib/main.dart).

## Einbinden

### Variante A: lokale path-Dependency (zum Entwickeln/Testen)

```yaml
# pubspec.yaml des konsumierenden Projekts
dependencies:
  local_map:
    path: ../flutter_local_map/packages/local_map
```

### Variante B: git-Dependency (rechnerübergreifend)

```yaml
dependencies:
  local_map:
    git:
      url: https://github.com/DerKleinePunk/flutter_local_map
      ref: local_map-v0.15.0
      path: packages/local_map
```

Besser eine feste Marke `local_map-vX.Y.Z` als `master`: jede Version hat
einen Eintrag in [CHANGELOG.md](CHANGELOG.md), und ein Wechsel der Marke ist
dann eine bewusste Entscheidung des Gastgebers.

### Pflicht in beiden Varianten: dependency_overrides

`local_map` benötigt vier geforkte Abhängigkeiten. `dependency_overrides`
werden von pub **nur im Root-Package** ausgewertet und **nicht** transitiv
vererbt — ohne die folgenden Zeilen scheitert `flutter pub get` im
konsumierenden Projekt an Versionskonflikten:

```yaml
dependency_overrides:
  vector_map_tiles:
    git:
      url: https://github.com/DerKleinePunk/flutter-vector-map-tiles
      ref: local_map_pi
  flutter_map_mbtiles:
    git:
      url: https://github.com/DerKleinePunk/flutter_map_plugins
      ref: to_flutter_map_8
      path: flutter_map_mbtiles
  vector_map_tiles_mbtiles:
    git:
      url: https://github.com/DerKleinePunk/flutter_map_plugins
      ref: to_flutter_map_8
      path: vector_map_tiles_mbtiles
  vector_tile_renderer:
    git:
      url: https://github.com/DerKleinePunk/dart-vector-tile-renderer
      ref: local_map_pi
```

Die beiden aus `flutter_map_plugins` sind wegen `mbtiles` noetig: die
pub.dev-Versionen haengen an `^0.4.0`, dieses Package nutzt `^0.5.0`.

`vector_map_tiles` kommt aus einem Fork von 9.0.0-beta.13 (Branch
`local_map_pi`), der `panBuffer`, `rasterTileScale` und
`rasterTilesPerFrame` einstellbar macht. `MapView` uebergibt alle drei aus
`MapConfig`; ohne den Fork kompiliert `local_map` nicht. Die Werte sind auf
dem Pi gemessen, siehe `MapConfig.panBuffer`, `MapConfig.rasterTileScale`
und `MapConfig.rasterTilesPerFrame`. Ausserdem legt der Fork Kacheln aus
MBTiles nicht zusaetzlich in seinen Dateicache. Seit 0.6.0 rendert er die
Beschriftung auf Wunsch fuer die Kartendrehung (`MapConfig.labelRotationStep`).

`vector_tile_renderer` kommt aus einem Fork von 6.1.0 (Branch
`local_map_pi`): Strassennamen entlang der Linie stehen auch bei gedrehter
Karte richtig herum. Der Fork von `vector_map_tiles` haengt daran; ohne den
Override scheitert `pub get`, weil `local_map` selbst die pub.dev-Version
verlangt.

## Verwenden

```dart
import 'package:flutter/material.dart';
import 'package:local_map/local_map.dart';

void main() {
  // Bindet sqflite-FFI auf Desktop ein und setzt die Default-Config.
  LocalMap.ensureInitialized(
    config: MapConfig(
      center: const LatLng(52.3759, 9.7320), // Hannover
      minZoom: 8,
      maxZoom: 16,
      initialZoom: 12,
      mbtilesFilename: 'niedersachsen.mbtiles',
      // cameraBounds weglassen => Karte ist nicht auf eine Region begrenzt
    ),
  );

  runApp(const MaterialApp(home: Scaffold(body: MyMapPage())));
}

class MyMapPage extends StatelessWidget {
  const MyMapPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const MapView(mbtilesPath: '/pfad/zu/karte.mbtiles');
  }
}
```

`MapConfig` kann alternativ pro Widget übergeben werden, dann ist
`LocalMap.ensureInitialized()` ohne `config:` ausreichend:

```dart
MapView(mbtilesPath: path, config: myConfig)
```

Ohne `config:` greifen Widgets und Services auf `MapConfig.defaults` zurück.

## Steuern: LocalMapController

`MapView` zeichnet nur die Karte: Kacheln und darüber Route, Start und Ziel,
einen hervorgehobenen Ort und die eigene Position. **Bedienelemente bringt sie
nicht mit** — Suchfelder, Zoomknöpfe und Anzeigen baut die App selbst und legt
sie über die Karte. Gesteuert wird über einen `LocalMapController`:

```dart
final map = LocalMapController(
  routingProvider: ValhallaRoutingService(),   // oder eigene Implementierung
  positionSource: meinePositionsquelle,        // z. B. GpsNmeaSimulatorService
);

// im build():
Stack(children: [
  MapView(mbtilesPath: path, controller: map),
  // eigene Knöpfe darüber, z. B.
  Positioned(bottom: 16, right: 16,
      child: IconButton(icon: const Icon(Icons.add), onPressed: map.zoomIn)),
]);

// Befehle
await map.setStart(ort);          // Route wird neu berechnet,
await map.setDestination(ziel);   // sobald Start und Ziel da sind
map.showPlace(treffer);           // hervorheben und hinspringen
map.followPosition = true;        // Kamera folgt der Position
```

Der Controller ist ein `ChangeNotifier` (Route, `isRouting`, `routingError`,
`position`, `isVectorMode`, `activeStyleName` …); der Zoom kommt getrennt als
`map.zoom` (`ValueListenable<double>`). Wer die Farben der Ebenen anpassen
will, übergibt `MapView(layerStyle: MapLayerStyle(routeColor: …))`.

Eine vollständige Bedienung mit Suche, Routing-Anzeige und GPS-Simulator
zeigt `lib/map_screen.dart` der Demo-App im Repository-Root.

### Eigene Quellen

Routing, Position und Suche sind Schnittstellen. Ein Gastgeber, der sie
selbst liefert (etwa aus einem eigenen Backend), implementiert:

| Schnittstelle | Mitgelieferte Implementierung | Aufgabe |
| --- | --- | --- |
| `RoutingProvider` | `ValhallaRoutingService` (HTTP) | `route(start: …, end: …)` → `RoutingResult` mit Geometrie und Manövern; ohne `start` ab der eigenen Position. `isAvailable()` für die Anzeige |
| `PositionSource` | `GpsNmeaSimulatorService` (NMEA-Aufzeichnung) | `Stream<PositionFix>` mit Position, Kurs, Geschwindigkeit |
| `PlaceSearch` | `OfflineGeocoder` (SQLite/FTS5) | `searchPlaces(query, near: …)` für `PlaceSearchBar`; mit `near` zuerst Treffer in der Nähe |
| `ReverseGeocoder` | `OfflineGeocoder` (SQLite) | `nameAt(position)` → `LocationName` mit Straße, Ort und Ortsteil; füllt `LocalMapController.locationName` |

Eine fertig berechnete Route – etwa vom eigenen Backend oder per
Map-Matching aus einer Aufzeichnung (`ValhallaRoutingService.routeAlongTrace`)
– übernimmt `map.setRoute(route)`, ohne den `RoutingProvider` zu fragen.

Meldungen der Karte lassen sich mit `MapErrorHandler.sink = …` in das eigene
Logging umleiten.

Kann die Karte nichts zeigen (keine oder unlesbare MBTiles, unpassender Stil),
erscheint an ihrer Stelle `MapError.userMessage` — englisch. Übersetzt wird
über `errorBuilder` anhand der Kategorie:

```dart
MapView(
  mbtilesPath: path,
  errorBuilder: (context, error) => Center(
    child: Text(switch (error.category) {
      MapErrorCategory.noMapData => 'Keine Kartendaten vorhanden',
      _ => 'Karte kann nicht angezeigt werden',
    }),
  ),
)
```

### Navigationsmodus

```dart
map.followPosition = true;  // Kamera folgt der Position
map.headingUp = true;       // Karte dreht nach Kurs; false = Norden oben
                            // (die Routen-Übersicht zeigt immer Norden oben)
```

Der Kurs kommt aus `PositionFix`, geglättet und im Stand eingefroren
(`HeadingFilter`). Mit Route und Position liefert `map.progress` ein
`RouteProgress`: Reststrecke, Restzeit, nächstes Manöver und der Abstand
dorthin. **Anzeigen tut das der Gastgeber** – Abbiegekarte und Fahrtleiste
gehören in die App, nicht in die Karte.

### Route verlassen und neu berechnen

`RouteProgress.offRoute` sagt, ob die Route verlassen ist – mit Hysterese,
nicht schon beim ersten Fix daneben: mehr als 50 m an 3 Fixes hintereinander
(bei schlechter gemeldeter Genauigkeit das Doppelte davon) oder gegen die
Fahrtrichtung der Route gewendet; wieder auf der Route unter 25 m an 2 Fixes.
Im Stand (unter 1,5 m/s) bleibt der Zustand, nach der Ankunft am Ziel gilt die
Route nie mehr als verlassen.

Hat die Route ein Ziel aus `setDestination`, berechnet der Controller dann
selbst neu: über den `routingProvider` von der aktuellen Position zum selben
Ziel. Die alte Route bleibt bis zur neuen stehen, Kamera und Folgemodus
bleiben. Eine Route aus `setRoute` (z. B. ein Replay) wird nie neu berechnet.
Zwischen zwei Neuberechnungen liegen 15 s, nach Fehlschlägen 30 s, dann 60 s;
im Stand wird nicht gerechnet, ein Fehler steht nur einmal im Log.
Der Kurs des Fahrzeugs geht als `startHeadingDegrees` an den
`RoutingProvider`, damit die neue Route in Fahrtrichtung beginnt und nicht
mit Wenden; ein eigener Anbieter sollte ihn an seinen Router weitergeben
(Valhalla: `heading` mit `heading_tolerance`).

```dart
map.offRoute;        // Route verlassen?
map.isRerouting;     // gerade wird neu berechnet
map.rerouteCount;    // erfolgreiche Neuberechnungen seit der letzten Route
map.rerouteError;    // letzter Fehler, null nach Erfolg
map.offRouteChanges; // Stream<bool>, nur die Wechsel
```

Schwellen und Abstände stellt `OffRoutePolicy` ein, die der Controller im
Konstruktor bekommt; `OffRoutePolicy(reroute: false)` schaltet das
Neuberechnen ab, die Erkennung bleibt.

### Abbiegeansagen

```dart
map.announcements.listen((e) => switch (e) {
  AnnouncementPrepare(:final texts) => tts.prepare(texts), // vorab rechnen
  Announcement(:final text, :final priority) => tts.say(text, priority),
});
```

Die Sätze kommen vom Router (`RoutingManeuver.verbalAlert`/`verbalPre`,
bei Valhalla in der Sprache der Anfrage), davor ein fester Vorsatz aus
`AnnouncementTexts` („In 300 Metern“). Ansagen kommen nur zu festen Stufen –
ab 80 km/h 1 km und 400 m, sonst 300 m, dazu „jetzt“ kurz vor dem Manöver –,
nie im Stand und nie neben der Route. Jede `Announcement` stand vorher
wörtlich in einem `AnnouncementPrepare`, so trifft eine vorab gerechnete
Sprachausgabe immer. Das Prepare nennt zuerst die Sätze des nächsten
Manövers, dahinter die der Manöver, die höchstens 500 m danach folgen (bis
zu 2, `lookaheadMeters`/`lookaheadManeuvers`), damit bei dichten Manövern
schon vorgerechnet ist. Abschalten: `AnnouncementPolicy(enabled: false)`.

### Spurempfehlung

Vor Ausfahrten und Gabelungen trägt das Manöver die Spuren aus `turn:lanes`
in OSM: `RoutingManeuver.lanes`, von links nach rechts, leer, wenn es keine
Angabe gibt. `ValhallaRoutingService` fordert sie mit `turn_lanes: true` an
(`fetchLanes`, Vorgabe an). Ein eigener `RoutingProvider`, der Valhallas
Masken roh weiterreicht, baut die Spuren mit `RoutingLane.fromMasks`.

```dart
final p = map.progress;
final next = p?.nextManeuver;
final meters = p?.distanceToNextManeuverMeters;
if (next != null && meters != null && meters <= 2000) {
  LaneGuidance(lanes: next.lanes); // nimmt ohne passende Spur keinen Platz ein
}
```

Hell sind nur die `active` Spuren – wer dort fährt, kommt ohne weiteren
Wechsel durch. Gibt es keine, die `valid`. Wann die Leiste zu sehen ist,
entscheidet der Gastgeber.

### Verkehr (Staus, Sperrungen, Baustellen)

Mit einem `TrafficProvider` holt der Controller zu jeder Route die
Meldungen entlang der Strecke, gleich nach dem Berechnen und dann alle
`TrafficPolicy.refreshInterval` (5 min). `AutobahnTrafficService` fragt
dafür die offene Schnittstelle der Autobahn GmbH
(`verkehr.autobahn.de`, ohne Schlüssel). Sie braucht Netz und kennt nur
deutsche Autobahnen.

```dart
final traffic = AutobahnTrafficService();
final map = LocalMapController(
  routingProvider: routing,
  trafficProvider: traffic,
);

// Ankunft mit Stau: gemeldeter Verlust vor der eigenen Position.
final eta = map.progress!.remainingSeconds + map.trafficDelaySeconds;
final next = map.routeTraffic?.nextSpan(map.progress!.traveledMeters);
```

Ein eigener `TrafficProvider` bekommt die Route (`incidentsAlong`) und
entscheidet selbst, ob er nach Straßen oder nach Gebiet fragt.
`CombinedTrafficProvider` fragt mehrere gleichzeitig. Meldet mehr als eine
Quelle denselben Stau, zählt er einmal: Decken sich zwei Abschnitte zu
mehr als der Hälfte, bleibt der schwerere.

- **Welche Autobahnen:** aus den Straßennamen der Manöver (`A 3` in OSM),
  `autobahnsOnRoute`. Höchstens 8 je Abruf, nacheinander gefragt.
- **Staus und Vollsperrungen** (`RouteTraffic.spans`) zählen nur in
  Fahrtrichtung: ihre Linie muss entlang der Route vorwärts laufen. Die
  Gegenfahrbahn liegt keine 30 m daneben, ihre Staus laufen rückwärts.
  `MapView` färbt das Stück der Route nach `TrafficSeverity`: gelb
  zähfließend, orange ab 5 min oder Stau, rot ab 15 min oder Stillstand,
  dunkelrot gesperrt (Farben in `MapLayerStyle`).
- **Zeitverlust** nur, wo die Quelle einen meldet (`delayTimeValue`);
  geschätzt wird nicht. Fährt die Route nur einen Teil des Staus, zählt
  der Teil, mittendrin der Rest.
- **Baustellen, Warnungen, gesperrte Ausfahrten** (`RouteTraffic.notices`)
  haben keine verlässliche Richtung. Sie erscheinen als Symbol an der
  Route und können auch die Gegenfahrbahn meinen
  (`MapLayerStyle.showTrafficNotices`).
- **Ausfälle:** `RouteTraffic.report.sources` sagt je Autobahn `fresh`,
  `cached` (Abruf gescheitert, älterer Stand bis 6 h) oder `failed` –
  eine leere Liste heißt dann nicht „frei“.

Der Verkehr geht nicht in Valhalla ein: Die Route bleibt dieselbe, nur
Anzeige und Ankunftszeit berücksichtigen ihn.

**Ein- und ausschalten:** Ohne `trafficProvider` oder mit
`TrafficPolicy(enabled: false)` geht keine Anfrage ins Netz. Zur Laufzeit
schaltet `map.setTrafficEnabled(bool)` (Zustand in `map.trafficEnabled`):
aus leert die Lage sofort und stoppt den Takt, ein holt mit Route sofort.

#### DATEX II (Länder, Mobilithek)

`Datex2TrafficService` liest Verkehrsmeldungen im Format DATEX II (v2 und
v3) aus einer Quelle, die der Gastgeber einstellt. Er holt jeweils den
ganzen Stand eines Gebiets und behält die Meldungen in `corridorMeters`
(2 km) um die Route. Zusammen mit der Autobahn GmbH:

```dart
final traffic = CombinedTrafficProvider([
  AutobahnTrafficService(),
  Datex2TrafficService(
    name: 'MobiData BW',
    uri: Uri.parse(
      'https://api.mobidata-bw.de/datasets/traffic/incidents/incidents_lmsbw.datex2.xml',
    ),
  ),
]);
```

Ein Abo der Mobilithek braucht ihr Maschinenzertifikat (`.p12`):

```dart
Datex2TrafficService.withClientCertificate(
  name: 'Hessen Mobil',
  uri: Datex2TrafficService.mobilithekV3('<Abo-ID>'), // v2: mobilithekV2
  pkcs12: File('/etc/carnine/mobilithek.p12').readAsBytesSync(),
  password: kennwort,
);
```

- **Gelesen** werden Staus (`AbnormalTraffic` mit Art), Sperrungen
  (`roadClosed`/`carriagewayClosures` sperren ganz, Fahrstreifen und
  Rampen nicht), Baustellen und Warnungen (Unfall, Hindernis, Wetter).
  Umleitungen und Hinweise der Leitzentrale allein ergeben keine Meldung.
- **Ort** aus `locationForDisplay`/`coordinatesForDisplay` und der Linie
  (`gmlLineString`, `linearByCoordinates`, TPEG-Endpunkte). Meldungen, die
  ihren Ort nur als ALERT-C-Code nennen, fallen weg.
- **Richtung:** Eine Situation in beiden Richtungen kommt als zwei Records
  mit gegenläufiger Linie und wird zu zwei Meldungen. Staus und
  Vollsperrungen sind gerichtet, außer die Quelle sagt `bothDirections`.
- **Straße** aus `roadNumber` (v3), sonst aus dem Text (`A5 Karlsruhe
  Richtung Basel` → `A5`, Richtung `Basel`).
- **Abruf** mit `Accept-Encoding: gzip` und `If-Modified-Since`; 204/304
  behalten den alten Stand, ein Fehler gibt ihn bis `keepFor` als
  `cached` weiter. Ein Land sind 1–2 MB XML; gelesen wird in einem
  eigenen Isolate.

Die Demo-App nimmt eine DATEX-II-Quelle aus der Umgebung:
`LOCAL_MAP_DATEX2_URL`, `LOCAL_MAP_DATEX2_NAME`, `LOCAL_MAP_DATEX2_P12`,
`LOCAL_MAP_DATEX2_P12_PASSWORD`.

### Texte

`PlaceSearchBar`, `DownloadOverlay` und `StorageSettingsDialog` nehmen ihre
Texte aus `PlaceSearchTexts`, `DownloadOverlayTexts` und
`StorageSettingsTexts`. Die Vorgabe ist englisch, `.german` liefert die
deutschen Texte; für weitere Sprachen eigene Instanzen übergeben.

## MapConfig

| Feld | Default | Bedeutung |
| --- | --- | --- |
| `center` | `null` | Kartenmittelpunkt beim Start; `null` = Mitte der Kacheln laut MBTiles-Metadaten |
| `cameraBounds` | `null` | Kamera-Begrenzung; `null` = unbegrenzt |
| `minZoom` / `maxZoom` / `initialZoom` | `10` / `14` / `11` | Zoom-Grenzen. MBTiles-Metadaten haben für min/max Vorrang |
| `overzoomUntil` | `17` | Bis hier darf die Kamera, auch wenn die Kacheln früher enden (planetiler: z14); darüber wird die letzte Stufe vergrößert. `0` = aus |
| `mbtilesFilename` | `germany.mbtiles` | Dateiname, den `MapDownloader` erwartet |
| `extraVectorSources` | leer | Weitere Vektor-Quellen in eigenen MBTiles-Dateien, Quellname im Style → Datei (relativ neben der Karte oder absolut), z. B. `{'contours': 'contours.mbtiles'}` für Höhenlinien; siehe [Zusatzquellen](#zusatzquellen-höhenlinien) |
| `downloadUrl` | Platzhalter | Quelle für `MapDownloader.downloadMap()` |
| `estimatedFileSizeMB` | `250` | Anzeige im `DownloadOverlay` |
| `storageLocation` / `storageSubdirectory` / `customStoragePath` | `applicationSupport` / `offline_maps` / `null` | Ablageort der MBTiles |
| `vectorStyleAssets` | 3 Package-Styles | Vektorstyles, der Reihe nach probiert |
| `initialVectorStyleIndex` | `2` | Welcher Style zuerst geladen wird |
| `valhallaBaseUri` | `http://127.0.0.1:8002` | Endpunkt des lokalen Routers |
| `gpsTourFilePaths` | leer | NMEA-Tourdatei für den GPS-Simulator |
| `rasterUrlTemplate` | `mbtiles://local` | Pflichtfeld des Raster-`TileLayer` |
| `searchResultZoom` | `15` | Zoom beim Anspringen eines Suchtreffers; `null` = Zoom des Geocoder-Treffers |
| `followZoom` | `null` | Zoom, auf den die Kamera geht, sobald sie der Position folgt (z. B. `16` nach der Routen-Übersicht); danach bleibt ein Zoom von Hand bis zum nächsten Einschalten; `null` = Zoom bleibt |
| `overviewPadding` | `EdgeInsets.all(44)` | Rand der Routen-Übersicht vom Kartenrand; oben/unten die Höhe eigener Bedienelemente (Suchfeld, Fahrtpanel) angeben, damit Start und Ziel frei bleiben |
| `panBuffer` | `0` | Kachelreihen außerhalb des Bildes (Vektor im Raster-Modus); `0` halbiert auf dem Pi die Ladezeit |
| `rasterTileScale` | `null` | Auflösungsfaktor beim Rastern der Vektorkacheln; `null` = Pixelverhältnis des Bildschirms statt fest 2,0 |
| `labelRotationStep` | `0` | Beschriftung der Raster-Kacheln für die auf so viele Grad gerundete Kartendrehung rendern, damit sie bei Karte in Fahrtrichtung nicht auf dem Kopf steht; `0` = aus, `45` auf dem Pi gemessen |
| `attributionText` / `attributionAlignment` / `attributionPadding` | `© OpenMapTiles © OpenStreetMap contributors` / rechts unten / `4` | Quellenangabe, immer ausgeschrieben auf der Karte (`MapAttribution`); deutsch `MapConfig.defaultAttributionGerman`. Ecke und Abstand so wählen, dass keine eigenen Bedienelemente darüber liegen – OpenStreetMap und OpenMapTiles (CC-BY 4.0, gilt für Kacheln nach dem OpenMapTiles-Schema) verlangen den Hinweis sichtbar. Nur-OSM-Text: `MapConfig.osmAttribution(German)` |
| `memoryTileCacheMaxSize` / `memoryTileDataCacheMaxSize` / `textCacheMaxSize` / `vectorConcurrency` / `vectorLayerMode` | `null` | Speicher- und Thread-Budget von `vector_map_tiles`; `null` = dessen Vorgabe |
| `renderer` | `MapRenderer.flutterMap` | Womit die Grundkarte gezeichnet wird: `flutterMap`, `maplibre` oder `auto`; siehe [MapLibre](#maplibre-schalter) |
| `maplibreGlyphs` | `null` | Glyphen-URL für die Beschriftung bei MapLibre (`file:///…/{fontstack}/{range}.pbf`); `null` = was im Stil steht |

`MapConfig.defaults` ist ein `MapConfig()` ohne Ortsbezug. `MapConfig.hessen`
liefert das Setup der Demo-App: Start bei Alsfeld, Kamera-Begrenzung auf
Hessen und die mitgelieferte GPS-Tour.

## Eigene Vektorstyles

`vectorStyleAssets` erwartet vollständig qualifizierte Asset-Pfade. Styles aus
dem eigenen Projekt werden direkt angegeben, Styles aus einem Package mit dem
`packages/<name>/`-Präfix:

```dart
MapConfig(
  vectorStyleAssets: const [
    'assets/my_style.json',                          // eigenes Projekt
    ...MapConfig.packageVectorStyleAssets,           // Styles dieses Packages
  ],
)
```

Zwei Fallen bei eigenen Styles für Kacheln aus `scripts/tilemaker.sh`:

- **Namen stehen nur in `name:latin`**, ein Feld `name` gibt es nicht. Ein
  `"text-field": "{name}"` zeichnet deshalb nichts. Stattdessen
  `["coalesce", ["get", "name:latin"], ["get", "name"]]`.
- **`vector_map_tiles` cacht unter `/tmp/.vector_map`** vorgefilterte
  Kacheldaten unter der Style-`id` und gerenderte Kacheln unter `id` und
  `metadata.version`. Nach einer Änderung am Style `metadata.version`
  erhöhen, bei geänderten Ebenen, Filtern oder abgefragten Feldern auch die
  `id` - sonst zeigt die Karte den alten Stand.

Die mitgelieferten Styles liegen unter
`packages/local_map/assets/maps/` und werden automatisch mitgebundelt.

## Zusatzquellen (Höhenlinien)

Eine Quelle im Style kann aus einer eigenen MBTiles-Datei kommen statt aus
der Karte. So liegen Höhenlinien als eigene Datei neben der Karte und
passen zu jeder Karte im OpenMapTiles-Schema, auch zu fremden (planetiler).

```dart
MapConfig(
  extraVectorSources: const {'contours': 'contours.mbtiles'},
  attributionText:
      '${MapConfig.defaultAttributionGerman} · ${MapConfig.elevationAttributionShort}',
)
```

Im Style wird die Quelle markiert, damit sie nie aus der Hauptkarte kommt:

```json
"sources": {
  "openmaptiles": { "type": "vector", "tiles": ["mbtiles://{z}/{x}/{y}.pbf"] },
  "contours": { "type": "vector", "local_map:extra": true,
                "tiles": ["mbtiles://{z}/{x}/{y}.pbf"], "minzoom": 11, "maxzoom": 14 }
}
```

- **Fehlt die Datei**, bleiben die Ebenen dieser Quelle leer, und es kostet
  nichts. Ohne die Markierung hinge die Quelle an der Hauptkarte, und
  `vector_map_tiles` würde jede Kachel ein zweites Mal laden und dekodieren
  (es speichert je Quelle zwischen).
- **Die Kacheln müssen gzip-gepackt sein**, wie die der Karte.
- `style_navigation.json` bringt die Ebenen mit: Linien alle 50 m ab z11,
  alle 10 m ab z13, Höhenzahlen ab z14 (Quelle `contours`, Ebene `contour`,
  Felder `ele` und `major`).
- **Bauen:** `scripts/build_contours.sh` (DEM → `gdal_contour` → tippecanoe).
  Die Datei beginnt bei z11 und enthält unter z13 nur die Hauptlinien.
- **Quellenangabe:** Die Höhendaten (Terrain Tiles) verlangen einen Hinweis.
  `MapConfig.elevationAttributionShort` ist die Kurzform für die Kartenecke,
  `MapConfig.elevationAttributionFull` der vorgeschriebene Wortlaut für den
  DACH-Raum, für eine Seite mit Quellen und Lizenzen.
- **Gemessen auf dem Pi 4** (Vogelsberg, Fahrt bei z14 mit allen Linien):
  kein messbarer Unterschied beim Ruckeln, etwa +30 MB Speicher.

## MapLibre (Schalter)

Statt mit flutter_map kann `MapView` die Grundkarte mit
[MapLibre Native](https://github.com/maplibre/maplibre-native) zeichnen, als
Platform View von ivi-homescreen ([ihs_maplibre_view](https://github.com/DerKleinePunk/ihs_maplibre_view)).
Auf dem Pi 4 lädt Frankfurt z14 damit in 0,6 s statt rund 9 s, die Fahrt läuft
mit 17–20 (z14) bis 60 (z8) Bildern/s, die ganze App braucht 200–290 MB.

```dart
MapConfig(
  renderer: MapRenderer.maplibre,   // oder auto; Standard bleibt flutterMap
  maplibreGlyphs: 'file:///opt/carnine/glyphs/{fontstack}/{range}.pbf',
)
```

- **Voraussetzungen:** ivi-homescreen 3.0 mit Platform Views (drm-kms-egl,
  oder wayland-egl mit `BUILD_COMPOSITOR=ON`), im `lib/` des Bundles
  `libmaplibre_view.so`, `libmaplibre-native-ffi-gobject-0.so.0` und
  `libmaplibre-native-c.so` (siehe README des Plugins), dazu Glyphen.
  Die Stile nennen keine Schrift; mit `maplibreGlyphs` bekommen
  Beschriftungen ohne `text-font` die Schrift `Open Sans Regular`
  (`maplibreDefaultTextFont`). Im Glyphen-Ordner reicht dann
  `Open Sans Regular/` aus [openmaptiles/fonts](https://github.com/openmaptiles/fonts)
  (Apache-2.0, rund 0,4 MB, Latein, Griechisch, Kyrillisch).
- **Rückfall:** Fehlt die Bibliothek, lehnt die Shell den View ab oder lädt
  der Stil nicht, zeichnet `MapView` mit flutter_map weiter (Log:
  `MapLibre failed, falling back to flutter_map`). `auto` verhält sich so wie
  `maplibre`; der Unterschied kommt mit der Auswahl in den Optionen.
- **Gleich wie bei flutter_map:** Stil aus `vectorStyleAssets`
  (`initialVectorStyleIndex`), Kacheln aus `mbtilesPath`, Zusatzquellen
  (`extraVectorSources`, fehlende Dateien bleiben weg), Route, Verkehr, Start,
  Ziel, Hervorhebung, Positionspfeil, Folgen mit `followZoom`, Kurs oben mit
  `navigationAnchor`, Routenübersicht mit `overviewPadding`, Suchtreffer,
  Zoomknöpfe; Wischen beendet das Folgen.
- **Anders:** Der Stilwechsel (`cycleVectorStyle`) tut bei MapLibre noch
  nichts. Beschriftungen dreht MapLibre selbst richtig herum. Ohne Wirkung sind
  die Felder nur für vector_map_tiles: `labelRotationStep`,
  `rasterTilesPerFrame`, `prefetchAheadSeconds`, `panBuffer`,
  `rasterTileScale`, die Cache-Größen, `vectorConcurrency`, `vectorLayerMode`.
- **Maßstab:** MapLibre zählt Zoomstufen mit 512er Kacheln. Der Zeichner
  rechnet alle Zoomwerte von `local_map` um (`maplibreZoomOffset`) und
  verschiebt die Zoomschwellen des Stils mit; Ausschnitt und Zoomanzeige sind
  wie bei flutter_map. Kacheldaten holt MapLibre dabei eine Stufe gröber: eine
  Zusatzquelle, die erst bei z11 beginnt (Höhenlinien), erscheint erst ab
  Zoom 12.
- **Seitenwechsel:** Die native Karte bleibt beim Abbau des Widgets 5 min
  geparkt und wird vom nächsten `MapView` übernommen, mit Kacheln und Kamera;
  auf dem Test-Pi 500 Wechsel ohne Zuwachs bei Speicher und Dateien.
- **Demo-App:** `LOCAL_MAP_RENDERER=maplibre`, `LOCAL_MAP_GLYPHS=<URL>`.

## Geocoding

`OfflineGeocoder` sucht in einer Namensdatenbank, die mit
`scripts/extract_names_to_sqlite.py` im Repository-Root erzeugt wird. Die
Demo-App legt sie neben die MBTiles-Datei (aus `karte.mbtiles` wird
`karte_names.db`); `MapView` selbst braucht sie nicht.

Jeder Name steht darin einmal je Ort, nicht einmal im ganzen Land, und
trägt den Ort als `GeocoderResult.area` mit. Mit `near` kommen zuerst die
Treffer im Umkreis. `PlaceSearchBar` nimmt dafür `nearPosition`, ohne diese
Angabe die Kartenmitte, und zeigt Typ, Ort und Entfernung an („Straße ·
Alsfeld · 3,2 km“). Name und Ort lassen sich zusammen eingeben:
„Hauptstraße Alsfeld“.

Dieselbe Datenbank beantwortet auch „wo bin ich?“. Wer dem
`LocalMapController` einen `reverseGeocoder` mitgibt, findet in
`locationName` die Straße, den Ort und den Ortsteil zur eigenen Position.
Nachgeführt wird der Wert nur ohne Route, also außerhalb der Zielführung, und
erst nach 25 m Bewegung. Dafür braucht die Datenbank die Tabellen `reverse_*`,
die das Skript seit September 2026 anlegt. Mit einer älteren Datenbank bleibt
`locationName` leer, die Suche funktioniert weiter.

## Öffentliche API

`package:local_map/local_map.dart` exportiert:

- **Setup:** `LocalMap`, `MapConfig`, `MapStorageLocation`
- **Steuerung:** `LocalMapController`, `MapLayerStyle`
- **Navigation:** `RouteTracker`, `RouteProgress`, `HeadingFilter`,
  `OffRoutePolicy`, `OffRouteDetector`, `ManeuverAnnouncer`,
  `AnnouncementPolicy`, `AnnouncementTexts`, `AnnouncementEvent`,
  `RouteTraffic`, `RouteTrafficSpan`, `RouteTrafficNotice`,
  `TrafficPolicy`, `TrafficSeverity`, `autobahnsOnRoute`
- **Schnittstellen:** `RoutingProvider`, `PositionSource`, `PlaceSearch`,
  `ReverseGeocoder` mit `LocationName`, `TrafficProvider` mit
  `TrafficReport`, `TrafficSourceStatus`, `TrafficIncident`,
  `CombinedTrafficProvider`
- **Widgets:** `MapView`, `DownloadOverlay`, `PlaceSearchBar`,
  `StorageSettingsDialog`, `LaneGuidance`, dazu ihre Texte
  `DownloadOverlayTexts`, `PlaceSearchTexts`, `StorageSettingsTexts` und
  `DownloadStatus`
- **Services:** `MapDownloader`, `StoragePreferences`, `OfflineGeocoder`,
  `ValhallaRoutingService`, `AutobahnTrafficService`,
  `Datex2TrafficService`,
  `GpsNmeaSimulatorService`, `MapErrorHandler`
- **Modelle:** `GeocoderResult`, `RoutingResult`, `RoutingManeuver`,
  `RoutingLane` (mit `valhallaLaneBits`, `laneIndications`), `RoutingPoint`,
  `PositionFix`, `SimulatedGpsFix`, `MapError`, `MapErrorCategory`,
  `MapLogLevel`, `MbTilesException`, `RoutingException`
- **Durchgereicht:** `LatLng`, `LatLngBounds`, `MapController`

## Einsatz auf eingebettetem Linux (emb_cli / ivi-homescreen)

Wer das Package auf einem schlanken Linux-Image betreibt — Raspberry Pi mit
`emb_cli`-Cross-Build unter ivi-homescreen, Yocto, Buildroot —, muss zwei
Dinge auf dem Zielgerät bereitstellen, die eine Desktop-Distribution
mitbringt und die das Flutter-Bundle **nicht** enthält:

1. **Eine Schriftart.** Ohne installierte Schrift zeichnet Skia keinen
   einzigen Buchstaben. Die Karte erscheint dann mit Geometrie, aber ohne
   jede Beschriftung — ohne Fehlermeldung und ohne Logzeile. RaspiOS Lite hat
   kein `/usr/share/fonts`; `sudo apt install fonts-dejavu-core` genügt für
   deutsche Karten. Prüfen mit
   `find /usr/share/fonts -type f -name '*.ttf' | wc -l`. Für ein Kiosk-Image
   ist es robuster, eine Schrift als Flutter-Asset ins Bundle zu legen, statt
   sich auf das System zu verlassen.
2. **Ein XCursor-Theme**, falls mit Maus oder Touchpad bedient wird
   (`sudo apt install adwaita-icon-theme`, Start mit `-t Adwaita`). Sonst ist
   der Mauszeiger unsichtbar, was wie tote Eingabe aussieht.

**Gestenbedienung:** Ein Finger verschiebt, zwei Finger zoomen. Zwei Finger
verschieben und drehen bewusst **nicht**: `flutter_map` verankert den Zoom sonst
am Brennpunkt zwischen den Fingern, was auf einem kleinen Kartenausschnitt die
Kacheln aus dem Bild schiebt (bei Zoom 11 verschiebt ein Griff 320 px neben der
Bildmitte das Zentrum um über 10 km). Gemessen in
[test/pinch_gesture_test.dart](test/pinch_gesture_test.dart).

**Zoomknöpfe** bringt `MapView` nicht mit. `map.zoomIn()` und `map.zoomOut()`
schalten eine ganze Zoomstufe weiter und behalten die Bildmitte; die Knöpfe
dazu legt der Gastgeber über die Karte (Beispiel: `lib/map_screen.dart` der
Demo-App, 56 px, am Anschlag abgeschaltet). Auf einem kleinen
Fahrzeugdisplay ist das die verlässliche Bedienung — die Kneifgeste braucht
zwei Finger und eine ruhige Hand.

**Tastaturbedienung:** Pfeiltasten schieben die Karte, **R** zoomt hinein, **F**
heraus. Auf einem Ziel ohne angeschlossenes Zeigergerät — etwa bei der
Inbetriebnahme, solange der Touchscreen fehlt — ist das die einzige
Möglichkeit, die Karte zu bewegen.

Eine Startposition aus [`MapConfig.center`](lib/src/config/map_config.dart) muss
in den `bounds` der verwendeten MBTiles liegen. Tut sie das nicht, rückt das
Package die Kamera in die Mitte der vorhandenen Kacheln und protokolliert das
mit `[MapError] ERROR [Camera bounds]: ...` — diese Zeile erscheint auch im
Release-Build.

## Tests

```bash
cd packages/local_map
flutter test
```

Die Tests, die echte MBTiles-Dateien unter `map/` brauchen, liegen weiterhin im
Repository-Root (`../../test/`), weil sie relativ zum Repo-Wurzelverzeichnis
auflösen.
