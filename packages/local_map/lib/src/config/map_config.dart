import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart';
import 'package:latlong2/latlong.dart';

/// Konfiguration fuer die Offline-Karte.
///
/// [MapConfig] ist eine unveraenderliche Instanz und wird an [MapView],
/// [MapDownloader] und die Dialoge uebergeben. Die Standardwerte entsprechen
/// dem urspruenglichen Hessen-Setup, damit bestehende Projekte ohne
/// Anpassung weiterlaufen.

/// Speicherort-Optionen fuer Offline-Karten
enum MapStorageLocation {
  /// Application Support Directory - fuer interne App-Daten
  /// Windows: C:\Users\[user]\AppData\Roaming\[app]
  /// Android: /data/data/[package]/files
  /// iOS/macOS: ~/Library/Application Support/[app]
  applicationSupport,

  /// Documents Directory - fuer benutzergenerierte Daten
  /// Windows: C:\Users\[user]\Documents\[app]
  /// Android: /storage/emulated/0/Documents (Android 10+)
  /// iOS/macOS: ~/Documents
  applicationDocuments,

  /// Downloads Directory - fuer heruntergeladene Dateien
  /// Windows: C:\Users\<user>\Downloads
  /// Android: /storage/emulated/0/Download
  downloads,

  /// External Storage Directory - nur Android
  /// Android: /storage/emulated/0/Android/data/[package]/files
  externalStorage,

  /// Benutzerdefinierter Pfad
  custom,
}

/// Womit [MapView] die Grundkarte zeichnet.
enum MapRenderer {
  /// flutter_map mit vector_map_tiles, in Dart (bisheriger Weg, Standard).
  flutterMap,

  /// MapLibre Native als ivi-homescreen-Platform-View (Plugin
  /// `ihs_maplibre_view`). Geht das hier nicht (keine Shell mit Platform
  /// Views, kein EGL, Plugin fehlt), zeichnet [MapView] mit [flutterMap] und
  /// schreibt den Grund ins Log.
  maplibre,

  /// [maplibre], wenn es hier geht, sonst [flutterMap] - ohne Log-Warnung.
  auto,
}

class MapConfig {
  /// Kartenmittelpunkt beim Start. `null` = Mitte der Kacheln laut
  /// MBTiles-Metadaten (`bounds`).
  final LatLng? center;

  /// Optionale Begrenzung der Kamera. `null` bedeutet: keine Begrenzung.
  final LatLngBounds? cameraBounds;

  final double minZoom;
  final double maxZoom;

  /// Bis zu dieser Zoomstufe darf die Kamera, auch wenn die MBTiles schon
  /// frueher enden (`maxzoom` in den Metadaten); darueber wird die letzte
  /// vorhandene Stufe vergroessert. Fremde Kacheln aus planetiler enden bei
  /// z14, die eigenen bei z17. `0` schaltet das ab: dann gilt allein der
  /// Wert aus den Metadaten.
  final double overzoomUntil;
  final double initialZoom;

  /// Dateiname der MBTiles-Datei im Speicherverzeichnis.
  final String mbtilesFilename;

  /// Weitere Vektor-Quellen in eigenen MBTiles-Dateien, etwa Hoehenlinien.
  ///
  /// Schluessel ist der Quellname im Style (`sources` bzw. `source` einer
  /// Ebene), Wert der Dateiname. Relative Namen liegen neben
  /// [mbtilesFilename], absolute Pfade werden so genommen. Fehlt eine Datei,
  /// bleibt die Quelle an der Hauptdatei haengen; deren Kacheln haben die
  /// gesuchte Ebene nicht, die Style-Ebenen zeichnen dann einfach nichts.
  final Map<String, String> extraVectorSources;

  /// Download-Quelle fuer [MapDownloader.downloadMap].
  final String downloadUrl;

  /// Geschaetzte Dateigroesse fuer die Benutzer-Info (in MB).
  final int estimatedFileSizeMB;

  /// Wo Offline-Karten abgelegt werden.
  final MapStorageLocation storageLocation;

  /// Unterverzeichnis innerhalb des gewaehlten Speicherorts.
  final String storageSubdirectory;

  /// Absoluter Pfad, nur relevant wenn
  /// [storageLocation] == [MapStorageLocation.custom].
  final String? customStoragePath;

  /// Vektor-Styles, die der Reihe nach probiert werden. Asset-Pfade muessen
  /// vollstaendig qualifiziert sein, also inklusive
  /// `packages/<package_name>/` wenn sie aus einem Package kommen.
  final List<String> vectorStyleAssets;

  /// Index in [vectorStyleAssets], der zuerst geladen wird.
  final int initialVectorStyleIndex;

  /// Endpunkt des lokalen Valhalla-Servers.
  final Uri valhallaBaseUri;

  /// Kandidatenpfade fuer die NMEA-Tourdatei des GPS-Simulators.
  /// Relative Pfade werden gegen das aktuelle Arbeitsverzeichnis aufgeloest.
  final List<String> gpsTourFilePaths;

  /// urlTemplate des Raster-[TileLayer]. Wird von MBTiles nicht wirklich
  /// aufgerufen, muss aber gesetzt sein.
  final String rasterUrlTemplate;

  // ===== VEKTOR-SPEICHERBUDGET =====
  // Zielplattform ist ein Raspberry Pi mit 4 GB RAM, auf dem zusaetzlich die
  // Valhalla-Routing-Engine laeuft. Die Defaults hier entsprechen denen von
  // VectorTileLayer; kleinere Werte senken den Working Set.

  /// Groesse des Caches fuer rohe Kacheldaten in Bytes.
  /// `null` = Default von `VectorTileLayer` (10 MB).
  final int? memoryTileCacheMaxSize;

  /// Anzahl geparster Vektorkacheln im Speicher.
  /// `null` = Default von `VectorTileLayer` (20). Muss < 100 sein.
  final int? memoryTileDataCacheMaxSize;

  /// Groesse des Text-/Label-Caches.
  /// `null` = Default von `VectorTileLayer` (100).
  final int? textCacheMaxSize;

  /// Anzahl der Worker-Isolates fuer das Parsen und Rendern.
  /// `null` = Default von `VectorTileLayer`. Wirkt nur im Release-Build:
  /// im Debug-Modus benutzt executor_lib grundsaetzlich keine Isolates.
  final int? vectorConcurrency;

  /// Renderpfad der Vektorkacheln.
  ///
  /// [VectorTileLayerMode.raster] (Default der Lib) rastert jede Kachel per
  /// `toImageSync()` auf der GPU zwischen. Auf Geraeten mit schwachem oder
  /// defektem GPU-Stack bleibt die Karte dann leer - in dem Fall
  /// [VectorTileLayerMode.vector] verwenden, das direkt auf die Canvas malt.
  /// `null` = Default von `VectorTileLayer`.
  final VectorTileLayerMode? vectorLayerMode;

  /// Zoomstufe nach der Auswahl eines Suchtreffers.
  ///
  /// Default 15: nah genug, um am Ziel Strassen und Hausnummern zu lesen.
  /// `null` = die Zoomstufe, die der Geocoder zum Treffer liefert (Stadt z7,
  /// Dorf z10). Wird auf den Zoombereich der Kacheln begrenzt.
  final double? searchResultZoom;

  /// Zoomstufe, auf die die Kamera geht, sobald sie der Position folgt.
  ///
  /// Nach dem Berechnen einer Route zeigt die Karte die ganze Route
  /// ([LocalMapController.setRoute] und Zielwahl); schaltet der Gastgeber
  /// dann [LocalMapController.followPosition] ein, bliebe sie ohne diesen Wert
  /// auf dem Zoom der Übersicht - bei einer Stadtfahrt ein halber Stadtplan.
  /// Gilt einmal je Einschalten: Wer danach zoomt, behält seinen Zoom, bis
  /// der Folgemodus das nächste Mal angeht. Wird auf den Zoombereich der
  /// Kacheln begrenzt. `null` (Default) = der Zoom bleibt, wie er ist.
  final double? followZoom;

  /// Rand, mit dem die Routen-Übersicht die ganze Route einpasst
  /// ([LocalMapController.setRoute] und Zielwahl), in logischen Pixeln vom
  /// Kartenrand. Liegen eigene Bedienelemente des Gastgebers über der Karte
  /// (Suchfeld oben, Fahrtpanel unten), hier ihre Höhe plus etwas Luft
  /// angeben, sonst verschwinden Start oder Ziel darunter.
  /// Default: 44 rundum (wie bisher).
  final EdgeInsets overviewPadding;

  /// Zahl der Kachelreihen, die ausserhalb des sichtbaren Bereichs
  /// mitgeladen werden (nur Raster-Modus).
  ///
  /// Default 0, gemessen auf dem Pi 4 bei 1920x1080: der Pufferring von
  /// flutter_map (dort Default 1) verdoppelt fast die Kachelzahl, und weil
  /// executor_lib Auftraege in umgekehrter Reihenfolge abarbeitet, kommt er
  /// sogar vor der Bildmitte dran. Mit 0 ist die Karte etwa doppelt so
  /// schnell vollstaendig. Preis: beim Verschieben erscheinen die
  /// Randkacheln erst, wenn sie ins Bild kommen - fuer fluessigeres Ziehen
  /// auf schneller Hardware 1 setzen.
  final int panBuffer;

  /// Aufloesungsfaktor beim Rastern der Kacheln (nur Raster-Modus).
  ///
  /// `null` = Pixelverhaeltnis des Bildschirms. vector_map_tiles rastert
  /// sonst fest mit 2.0; auf dem Pi (Pixelverhaeltnis 1) ist das die
  /// vierfache Pixelmenge und der vierfache Speicher je Kachelbild, bei z8
  /// ~200 statt ~45 ms Raster-Zeit pro Frame.
  final double? rasterTileScale;

  /// Wie viele neue Kacheln pro Frame gerastert werden (nur Raster-Modus),
  /// `0` = unbegrenzt (Default, wie bisher).
  ///
  /// Kommen beim Schieben oder Zoomen viele Kacheln auf einmal, rastert die
  /// Engine sonst alle vor dem naechsten Frame, und der dauert so lange wie
  /// alle zusammen. Mit einer Grenze verteilen sie sich auf mehrere Frames:
  /// die Karte fuellt sich etwas spaeter, ruckelt aber weniger.
  final int rasterTilesPerFrame;

  /// Beschriftung der Raster-Kacheln mitdrehen: Die Kacheln werden für die
  /// auf Stufen von so vielen Grad gerundete Kartendrehung gerastert (nur
  /// Raster-Modus), `0` = aus (Default, wie bisher).
  ///
  /// Raster-Kacheln drehen sich mit der Karte; ohne diese Option steht bei
  /// Fahrt nach Süden mit Karte in Fahrtrichtung jede Beschriftung auf dem
  /// Kopf (#1). Mit 45 steht keine mehr als etwa 32° schief (halbe Stufe
  /// plus 10° Hysterese). Geradeaus und im Stand kostet das nichts; beim
  /// Stufenwechsel werden die sichtbaren Kacheln einmal neu gerastert und
  /// zeigen bis dahin das alte Bild.
  final double labelRotationStep;

  /// Vorab-Laden in Fahrtrichtung: so viele Sekunden voraus werden Kacheln
  /// schon einmal gerastert (nur Raster-Modus), `0` = aus (Default).
  ///
  /// Lädt nur bei einem GPS-Fix mit gültigem Kurs und über 3 m/s - im Stand
  /// ist der Kurs Rauschen, und ohne Fix wird keine Richtung geraten. Die
  /// Kacheln laufen nachrangig durch das Frame-Budget
  /// ([rasterTilesPerFrame]) und nehmen sichtbaren Kacheln nichts weg;
  /// je Fix höchstens 12 Stück in die vorhandenen Caches.
  final int prefetchAheadSeconds;

  /// Quellenangabe der Kartendaten, immer ausgeschrieben auf der Karte
  /// ([MapAttribution]). OpenStreetMap und OpenMapTiles verlangen sie
  /// sichtbar, ohne dass man erst etwas antippt. Deutsch:
  /// [defaultAttributionGerman].
  final String attributionText;

  /// Womit die Grundkarte gezeichnet wird (Default [MapRenderer.flutterMap]).
  ///
  /// Bei [MapRenderer.maplibre] haben die Optionen, die nur vector_map_tiles
  /// kennt, keine Wirkung: [labelRotationStep], [rasterTilesPerFrame],
  /// [prefetchAheadSeconds], [panBuffer], [rasterTileScale],
  /// [memoryTileCacheMaxSize], [memoryTileDataCacheMaxSize],
  /// [textCacheMaxSize], [vectorConcurrency], [vectorLayerMode]. Sie gelten
  /// weiter für den Rückfall auf flutter_map.
  final MapRenderer renderer;

  /// Glyphen (Schriften als PBF) für die Beschriftung bei
  /// [MapRenderer.maplibre], als URL mit `{fontstack}` und `{range}`, z. B.
  /// `file:///opt/carnine/glyphs/{fontstack}/{range}.pbf`. `null` behält,
  /// was im Stil steht. flutter_map braucht keine.
  final String? maplibreGlyphs;

  /// Ecke der Quellenangabe (Default rechts unten).
  final Alignment attributionAlignment;

  /// Abstand der Quellenangabe zum Kartenrand. Der Gastgeber legt sie damit
  /// neben seine eigenen Bedienelemente, die sie sonst verdecken.
  final EdgeInsets attributionPadding;

  /// Quellenangabe für Kacheln nach dem OpenMapTiles-Schema aus
  /// OpenStreetMap-Daten, englisch (Default). So bauen die tilemaker-Skripte
  /// dieses Repos die Kacheln; das Schema steht unter CC-BY 4.0 und verlangt
  /// „© OpenMapTiles“ in der Ecke der Karte, OpenStreetMap (ODbL) den
  /// eigenen Hinweis.
  static const String defaultAttribution =
      '© OpenMapTiles © OpenStreetMap contributors';

  /// [defaultAttribution] deutsch.
  static const String defaultAttributionGerman =
      '© OpenMapTiles © OpenStreetMap-Mitwirkende';

  /// Kurzer Hinweis auf die Höhendaten der Höhenlinien
  /// (`scripts/build_contours.sh`, Terrain Tiles „elevation-tiles-prod“),
  /// zum Anhängen an [attributionText], wenn Höhenlinien geladen sind.
  /// Der volle Wortlaut der Quellen steht in [elevationAttributionFull];
  /// der gehört auf eine Seite mit Quellen und Lizenzen.
  static const String elevationAttributionShort =
      'Höhen: EU-DEM (Copernicus), DGM Österreich, USGS';

  /// Vorgeschriebener Wortlaut der Höhendaten für den DACH-Raum, aus der
  /// Attributionsliste der Terrain Tiles (tilezen/joerd, docs/attribution.md).
  /// Für andere Regionen kommen dort weitere Quellen hinzu.
  static const String elevationAttributionFull =
      'Europe terrain data produced using Copernicus data and information '
      'funded by the European Union - EU-DEM layers; '
      'Austria terrain data © offene Daten Österreichs – Digitales '
      'Geländemodell (DGM) Österreich; '
      'United States 3DEP (formerly NED) and global GMTED2010 and SRTM '
      'terrain data courtesy of the U.S. Geological Survey.';

  /// Quellenangabe nur für OpenStreetMap, englisch. Reicht nur für Kacheln,
  /// die nicht nach dem OpenMapTiles-Schema gebaut sind.
  static const String osmAttribution = '© OpenStreetMap contributors';

  /// [osmAttribution] deutsch.
  static const String osmAttributionGerman = '© OpenStreetMap-Mitwirkende';

  /// Standard-Vektorstyles, die dieses Package mitliefert.
  static const List<String> packageVectorStyleAssets = [
    'packages/local_map/assets/maps/style.json',
    'packages/local_map/assets/maps/style_second.json',
    'packages/local_map/assets/maps/style_navigation.json',
  ];

  static const List<String> _demoGpsTourFilePaths = [
    'scripts/gpstest/GPS-Adnan-Tour.txt',
    'scripts/GpsTest/GPS-Adnan-Tour.txt',
  ];

  MapConfig({
    this.center,
    this.cameraBounds,
    this.minZoom = 10,
    this.maxZoom = 14,
    this.overzoomUntil = 17,
    this.initialZoom = 11,
    this.mbtilesFilename = 'germany.mbtiles',
    this.extraVectorSources = const {},
    this.downloadUrl = 'https://example.com/artifacts/hessen.mbtiles',
    this.estimatedFileSizeMB = 250,
    this.storageLocation = MapStorageLocation.applicationSupport,
    this.storageSubdirectory = 'offline_maps',
    this.customStoragePath,
    this.vectorStyleAssets = packageVectorStyleAssets,
    this.initialVectorStyleIndex = 2,
    Uri? valhallaBaseUri,
    this.gpsTourFilePaths = const [],
    this.rasterUrlTemplate = 'mbtiles://local',
    this.memoryTileCacheMaxSize,
    this.memoryTileDataCacheMaxSize,
    this.textCacheMaxSize,
    this.vectorConcurrency,
    this.vectorLayerMode,
    this.panBuffer = 0,
    this.rasterTileScale,
    this.rasterTilesPerFrame = 0,
    this.labelRotationStep = 0,
    this.prefetchAheadSeconds = 0,
    this.searchResultZoom = 15,
    this.followZoom,
    this.overviewPadding = const EdgeInsets.all(44),
    this.attributionText = defaultAttribution,
    this.attributionAlignment = Alignment.bottomRight,
    this.attributionPadding = const EdgeInsets.all(4),
    this.renderer = MapRenderer.flutterMap,
    this.maplibreGlyphs,
  }) : assert(panBuffer >= 0),
       assert(rasterTilesPerFrame >= 0),
       assert(labelRotationStep >= 0 && labelRotationStep <= 180),
       assert(prefetchAheadSeconds >= 0),
       assert(rasterTileScale == null || rasterTileScale > 0),
       valhallaBaseUri = valhallaBaseUri ?? Uri.parse('http://127.0.0.1:8002');

  /// Bounding Box von Hessen.
  static LatLngBounds get hessenBounds => LatLngBounds(
    const LatLng(49.3963, 7.7726), // Sued-West
    const LatLng(51.6569, 10.2358), // Nord-Ost
  );

  /// Das urspruengliche Setup der Demo-App: Hessen inkl. Kamera-Begrenzung
  /// und der mitgelieferten GPS-Tour.
  static MapConfig get hessen => MapConfig(
    center: const LatLng(50.6521, 9.1624),
    cameraBounds: hessenBounds,
    gpsTourFilePaths: _demoGpsTourFilePaths,
  );

  /// Wird verwendet, wenn einem Widget oder Service keine Config uebergeben
  /// wird. Einmalig beim App-Start setzen, z.B. in `main()`.
  static MapConfig defaults = MapConfig();

  MapConfig copyWith({
    LatLng? center,
    LatLngBounds? cameraBounds,
    bool clearCameraBounds = false,
    double? minZoom,
    double? maxZoom,
    double? overzoomUntil,
    double? initialZoom,
    String? mbtilesFilename,
    Map<String, String>? extraVectorSources,
    String? downloadUrl,
    int? estimatedFileSizeMB,
    MapStorageLocation? storageLocation,
    String? storageSubdirectory,
    String? customStoragePath,
    List<String>? vectorStyleAssets,
    int? initialVectorStyleIndex,
    Uri? valhallaBaseUri,
    List<String>? gpsTourFilePaths,
    String? rasterUrlTemplate,
    int? memoryTileCacheMaxSize,
    int? memoryTileDataCacheMaxSize,
    int? textCacheMaxSize,
    int? vectorConcurrency,
    VectorTileLayerMode? vectorLayerMode,
    int? panBuffer,
    double? rasterTileScale,
    int? rasterTilesPerFrame,
    double? labelRotationStep,
    int? prefetchAheadSeconds,
    double? searchResultZoom,
    double? followZoom,
    EdgeInsets? overviewPadding,
    String? attributionText,
    Alignment? attributionAlignment,
    EdgeInsets? attributionPadding,
    MapRenderer? renderer,
    String? maplibreGlyphs,
  }) {
    return MapConfig(
      center: center ?? this.center,
      cameraBounds: clearCameraBounds
          ? null
          : (cameraBounds ?? this.cameraBounds),
      minZoom: minZoom ?? this.minZoom,
      maxZoom: maxZoom ?? this.maxZoom,
      overzoomUntil: overzoomUntil ?? this.overzoomUntil,
      initialZoom: initialZoom ?? this.initialZoom,
      mbtilesFilename: mbtilesFilename ?? this.mbtilesFilename,
      extraVectorSources: extraVectorSources ?? this.extraVectorSources,
      downloadUrl: downloadUrl ?? this.downloadUrl,
      estimatedFileSizeMB: estimatedFileSizeMB ?? this.estimatedFileSizeMB,
      storageLocation: storageLocation ?? this.storageLocation,
      storageSubdirectory: storageSubdirectory ?? this.storageSubdirectory,
      customStoragePath: customStoragePath ?? this.customStoragePath,
      vectorStyleAssets: vectorStyleAssets ?? this.vectorStyleAssets,
      initialVectorStyleIndex:
          initialVectorStyleIndex ?? this.initialVectorStyleIndex,
      valhallaBaseUri: valhallaBaseUri ?? this.valhallaBaseUri,
      gpsTourFilePaths: gpsTourFilePaths ?? this.gpsTourFilePaths,
      rasterUrlTemplate: rasterUrlTemplate ?? this.rasterUrlTemplate,
      memoryTileCacheMaxSize:
          memoryTileCacheMaxSize ?? this.memoryTileCacheMaxSize,
      memoryTileDataCacheMaxSize:
          memoryTileDataCacheMaxSize ?? this.memoryTileDataCacheMaxSize,
      textCacheMaxSize: textCacheMaxSize ?? this.textCacheMaxSize,
      vectorConcurrency: vectorConcurrency ?? this.vectorConcurrency,
      vectorLayerMode: vectorLayerMode ?? this.vectorLayerMode,
      panBuffer: panBuffer ?? this.panBuffer,
      rasterTileScale: rasterTileScale ?? this.rasterTileScale,
      rasterTilesPerFrame: rasterTilesPerFrame ?? this.rasterTilesPerFrame,
      labelRotationStep: labelRotationStep ?? this.labelRotationStep,
      prefetchAheadSeconds: prefetchAheadSeconds ?? this.prefetchAheadSeconds,
      searchResultZoom: searchResultZoom ?? this.searchResultZoom,
      followZoom: followZoom ?? this.followZoom,
      overviewPadding: overviewPadding ?? this.overviewPadding,
      attributionText: attributionText ?? this.attributionText,
      attributionAlignment: attributionAlignment ?? this.attributionAlignment,
      attributionPadding: attributionPadding ?? this.attributionPadding,
      renderer: renderer ?? this.renderer,
      maplibreGlyphs: maplibreGlyphs ?? this.maplibreGlyphs,
    );
  }
}
