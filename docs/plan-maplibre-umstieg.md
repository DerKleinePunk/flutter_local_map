# Plan: Umstieg der Grundkarte auf MapLibre Native

Stand 01.12.2026, Entwurf von flutter-local-map, **noch nicht gebaut**. Gegenlesen: carnine2
(Frontend, Image, WSL-Bau). Grundlage: [probe-maplibre-2026-12-01.md](probe-maplibre-2026-12-01.md),
Code der Probe unter [maplibre_view/](../maplibre_view/) auf dem Zweig `probe/maplibre`.

## Ziel

`MapView` aus `local_map` zeichnet die Grundkarte künftig mit MapLibre Native, als
ivi-homescreen-Platform-View. Für den Gastgeber (carnine2-Frontend) ändert sich nichts:
`MapView`, `MapConfig`, `LocalMapController` und `MapLayerStyle` bleiben, wie sie sind.
flutter_map (mit vector_map_tiles) bleibt als **Rückfall** hinter demselben Widget.

Warum (gemessen, Navigationsstil, 1024×600 auf jeep-pi):

| | heute (flutter_map) | MapLibre |
|---|---|---|
| Frankfurt z14 laden | ~9 s | 0,6 s |
| Hessen z8 laden | 3,4–3,8 s | 0,35 s |
| Fahrt z14 / z16 / z8 | – | 19–21 / 29–36 / 54–60 Bilder/s |
| Speicher ganze App | ~400 MB | 225–285 MB |

Dazu: vector_map_tiles wird seit 28.10.2026 nur noch minimal gepflegt.

## Ausgabewege (das Plugin wählt selbst)

| Rechner | Weg | Geprüft |
|---|---|---|
| Pi 4 (drm-kms-egl) | dma-buf-Ring von MapLibre, `ihs_pv_submit` (Plane oder Textur) | ja, jeep-pi |
| Pi 4 (drm-kms-egl), alternativ | EGLImage-Layer (geteilter GL-Kontext) | ja, jeep-pi, etwas schneller |
| WSL (wayland-egl, `BUILD_COMPOSITOR=ON`) | EGLImage-Layer | ja, DELEWS004 |
| Linux-Laptop mit GPU | dma-buf oder EGLImage | nein |
| kein EGL, Plugin fehlt oder Shell ohne Platform Views | **flutter_map** | heute schon |

Vorschlag: auf dem Pi zuerst den **EGLImage-Weg** als Standard nehmen (schneller, ein Weg für
alle Rechner), den dma-buf-Weg behalten (KMS-Plane, falls die Shell sie später nutzt).

## Aufbau

### 1. Plugin ins Repo (`packages/local_map_maplibre/`)

- `native/`: heutiges `maplibre_view.cc`, aufgeräumt:
  - Takt der Bilder über `presented` (Vsync) statt fester 15 ms;
  - `resize`-Rückruf (Größe der Ansicht ändert sich, z. B. Seitenleiste);
  - Fehlerzustand je View für Dart (wie `vg_status` bei video_grabber);
  - Abfrage vor dem Anlegen: `mlv_probe()` meldet, ob der View hier überhaupt geht
    (EGL-Backend, `TEXTURE_EGL_IMAGE` oder gbm), damit Dart vorher entscheiden kann;
  - Projektion für Marker (Breite/Länge ↔ Bildpunkt) über MapLibre;
  - **Engine lebt länger als der View** (Hinweis carnine2): Das Frontend baut immer nur eine
    Seite; der Karten-View wird bei jedem Seitenwechsel und jedem Rückwärtsgang (Kamera)
    abgebaut und neu angelegt. Laufzeit, Karte, geladener Stil, Kamera, Route und Kachel-Cache
    bleiben deshalb im Plugin bestehen, nur die Render-Session hängt am View (abbauen beim
    `dispose`, neu anhängen beim nächsten `create`). So ist die Karte nach dem Zurückwechseln
    sofort da;
  - native Tests (Parser, Moduswahl) wie bei video_grabber.
- `lib/`: FFI-Anbindung (`MlvApi`), hinter einer Schnittstelle, damit Tests ohne Bibliothek laufen.
- Bau: Pi mit der emb-Toolchain (cross) oder direkt auf dem Pi, x86 für WSL. MapLibre kommt als
  fertiges Paket von `maplibre-native-ffi` (Version fest pinnen, heute v0.202611.0, BSD-2).

### 2. `MapView` mit zwei Zeichnern

- Neue interne Schnittstelle `_MapRenderer`; der heutige Code wandert unverändert in
  `FlutterMapRenderer`, neu kommt `MapLibreRenderer`. Beide erfüllen `LocalMapViewHandle`
  (moveToPlace, fitRoute, stepZoom, cycleVectorStyle, positionChanged, followStarted,
  resetRotation) – der Controller bleibt, wie er ist.
- Auswahl: `MapConfig.renderer` = `auto` (Standard) | `maplibre` | `flutterMap`.
  `auto`: `mlv_probe()` ok → MapLibre, sonst flutter_map. Scheitert der View später
  (Fehlerzustand), schaltet `MapView` auf flutter_map um und meldet es im Log.

### 3. Was MapLibre zeichnet

| heute (flutter_map-Ebene) | künftig |
|---|---|
| Kacheln (VectorTileLayer) | MapLibre-Stil, `mbtiles://` aus `mbtilesPath` |
| Höhenlinien (`extraVectorSources`) | zweite Quelle im Stil, `mbtiles://` |
| Route (PolylineLayer) | GeoJSON-Quelle + Linien-Ebene unter den Beschriftungen |
| Verkehr (PolylineLayer) | GeoJSON-Quelle + Linien-Ebene, Farben aus `MapLayerStyle` |
| Start/Ziel/Hervorhebung, Verkehrshinweise (MarkerLayer) | Symbol-Ebenen mit Bildern, die Flutter einmal zeichnet (`set_style_image`) |
| Positionspfeil | Symbol-Ebene mit `icon-rotate`; im Folgemodus fest an `navigationAnchor` |
| Namensnennung | bleibt Flutter-Widget |

Begründung: Alles, was mit der Karte mitwandert, zeichnet MapLibre. Flutter-Widgets über einem
Platform View hinken bei Kamerafahrten um ein Bild nach.

### 4. Kamera und Gesten

- Folgen, Kurs oben, `followZoom`, `followAnimation`: MapLibre-Kamera (EASE), `navigationAnchor`
  über Kamera-Padding.
- `fitRoute`/`overviewPadding`: `camera_for_geometry`.
- Gesten erkennt Flutter (GestureDetector über dem View) und gibt sie als Kamera-Delta weiter;
  Wischen beendet das Folgen wie heute.

### 5. Stile und Schriften

- Dieselben Stil-Dateien (local_map und `style_carnine_dark.json` im Frontend); die Lib setzt
  zur Laufzeit `url`, `glyphs` und gegebenenfalls `sprite` ein (wie `make_style.py` der Probe).
- Glyphen (PBF) liegen der Lib als Asset bei; Lizenz der Schrift ins Lizenzpaket.
- Unterschiede vector_map_tiles ↔ MapLibre beim Darstellen der Ausdrücke prüfen
  (Bildvergleich je Stil, z8/z12/z14/z16).

### 6. `MapConfig`

- Ohne Wirkung bei MapLibre (bleiben für den Rückfall): `labelRotationStep`,
  `rasterTilesPerFrame`, `prefetchAheadSeconds`, `panBuffer`, `rasterTileScale`,
  `memoryTileCacheMaxSize`, `memoryTileDataCacheMaxSize`, `textCacheMaxSize`,
  `vectorConcurrency`, `vectorLayerMode`. In der Doku so vermerken.
- Neu: `renderer`.
- Später (eigener Schritt): `MapController`/`LatLngBounds` von flutter_map nicht mehr
  exportieren; heute nutzt das Frontend sie nicht.

## Was carnine2 betrifft (bitte gegenlesen)

1. **Frontend:** keine Code-Änderung nötig; optional `renderer` in `MapConfig` setzen
   (z. B. für einen Schalter in den Optionen).
2. **Bundle/Image:** `libmaplibre_view.so`, `libmaplibre-native-ffi-gobject-0.so.0` (0,8 MB),
   `libmaplibre-native-c.so` (15 MB) nach `lib/` des Frontends; Glyphen als Asset. Laufzeit
   braucht `libEGL`, `libGLESv2`, `libgbm`, `libglib` – auf dem Image vorhanden, bitte prüfen.
3. **Lizenzen:** MapLibre Native und maplibre-native-ffi BSD-2, dazu die Lizenztexte aus dem
   Paket (ICU, libuv, LLVM libc++, FastPFOR, MLT/Apache) ins Lizenzpaket (Karte „Lizenzen“).
4. **WSL:** `run_wsl.sh` mit `BUILD_COMPOSITOR=ON` bauen, sonst gibt es dort keine Platform Views
   (dann greift der Rückfall flutter_map).
5. **Kamera und Karte:** nie gleichzeitig (das Dashboard baut immer nur eine Seite), aber
   häufiger Wechsel – siehe „Engine lebt länger als der View“ und Wechseltest.
6. carnine2 übernimmt Bundle, SBOM, Abhängigkeiten im Paket und `run_wsl.sh` (zugesagt 01.12.).
7. Vulkan in der WSL: Mit `wayland-vulkan` nimmt die Shell keine EGLImage-Layer an; VkImage-Layer
   gibt es nur in neuerem ivi-homescreen (nicht 92c2353a). Nicht verfolgen, solange OpenGL auf
   der GPU läuft.

## Schritte und Aufwand (flutter-local-map)

| | Schritt | Aufwand |
|---|---|---|
| 1 | Plugin ins Repo, aufräumen (Takt, Resize, Probe, Fehlerzustand, Projektion), native Tests | 1–1,5 Tage |
| 2 | `_MapRenderer` einziehen, flutter_map unverändert dahinter, alle Tests grün | 1 Tag |
| 3 | `MapLibreRenderer`: Stil, Kacheln, Höhenlinien, Kamera, Gesten, Folgen | 2 Tage |
| 4 | Route, Verkehr, Marker, Positionspfeil als MapLibre-Ebenen | 2 Tage |
| 5 | Auswahl `auto`, Rückfall, Fehlerfälle, WSL | 1 Tag |
| 6 | Messung jeep-pi (Bench, Speicher, Dauertest 5 h), Bildvergleich, Doku, `local_map` 0.13.0 | 1–2 Tage |
| | **zusammen** | **etwa 8–10 Tage** |

Dazu carnine2: Bundle, Image, Lizenzen, `run_wsl.sh`, Gerätetest.

**Termin:** nicht in 0.24.0 (Freeze 17.12.). Vorschlag: in 0.24.0 höchstens als Schalter
(`renderer: maplibre`, Standard bleibt flutter_map), Umstellung des Standards mit 0.25.0 (Januar),
wenn Dauertest und Bildvergleich bestanden sind.

## Tests

- Widget-Tests mit einem Fake-Zeichner (wie die Fake-Quelle bei video_grabber); bestehende
  Tests laufen weiter gegen `FlutterMapRenderer`.
- Unit-Tests für Moduswahl, Stil-Umschreiben, GeoJSON der Route und des Verkehrs.
- Native Tests im Plugin.
- Gerät: jeep-pi (beide Ausgabewege), WSL, Bench wie `lib/map_bench.dart`, Dauertest.
- **Wechseltest:** Karte ↔ Kamera bzw. andere Seite und Rückwärtsgang viele Male hintereinander
  (z. B. 500×): keine Lecks (RSS, Dateideskriptoren), Karte nach dem Zurückwechseln sofort da,
  keine Abstürze beim Abbau mitten in einem Bild.

## Risiken

- `maplibre-native-ffi` ist jung (Versionen `0.YYYYMM`), Schnittstelle kann sich ändern → Version
  pinnen, Update bewusst.
- Toyota Connected hat ein nicht öffentliches `maplibre_view`; erscheint es, prüfen wir es
  gegen unseres (Michael hat dort angefragt).
- Darstellungsunterschiede im Stil (Ausdrücke, Beschriftung) → Bildvergleich in Schritt 6.
- Beschriftung beim Drehen: MapLibre dreht Beschriftungen selbst mit; `labelRotationStep`
  entfällt, das Verhalten ist anders als heute (vermutlich besser) → bei der Messfahrt ansehen.
- Ohne Explicit Sync wartet das Plugin vor jeder Übergabe auf fertige Bilder (CPU) – auf dem Pi
  gemessen unkritisch.

## Offene Fragen an Michael

1. Standard auf dem Pi: EGLImage oder dma-buf? (Vorschlag: EGLImage.)
2. Termin: Schalter in 0.24.0, Standard ab 0.25.0 – einverstanden?
3. Soll das Plugin ein eigenes Paket im Repo `flutter_local_map` werden (Vorschlag) oder ein
   eigenes Repo wie video_grabber?
