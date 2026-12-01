# Probe MapLibre Native auf dem Pi 4 (Stufe 1, 01.12.2026)

Frage: Lohnt sich ein Umstieg der Grundkarte von flutter_map + vector_map_tiles
auf MapLibre Native (später als ivi-homescreen-Platform-View, wie die Kamera)?
Stufe 1 misst nur die Bibliothek allein, offscreen, ohne Flutter und ohne Umbau.

## Aufbau

- Gerät: jeep-pi (Raspberry Pi 4, Debian 13, Mesa 26.2.2). Gerendert wurde auf
  **v3d** (`/dev/dri/renderD128`) per EGL/GLES, nicht auf llvmpipe. Frontend und
  Backend liefen nebenher weiter.
- Bibliothek: `maplibre-native-ffi` v0.202611.0, fertige Pakete
  `maplibre-native-c-linux-gnu-arm64-egl` und `maplibre-native-ffi-gobject-linux-gnu-arm64`,
  angesprochen aus Python (PyGObject 3.50). Nichts selbst gebaut.
- Daten: `hessen.mbtiles` (OpenMapTiles), Höhenlinien `dach_contours-261120.mbtiles`.
  Stile `style.json` (einfach) und `style_navigation.json` (mit Höhenlinien) aus
  `packages/local_map/assets/maps/`, umgeschrieben mit
  [make_style.py](../scripts/maplibre_probe/make_style.py) (`mbtiles://`-Quellen,
  lokale Glyphen „Open Sans Regular,Arial Unicode MS Regular“ aus maplibre/demotiles).
- Messprogramm: [probe.py](../scripts/maplibre_probe/probe.py). Ansichten wie in
  [lib/map_bench.dart](../lib/map_bench.dart), 1920×1080, Pixelverhältnis 1.
  Gemessen wird `request_still_image` = Zeit, bis alle Kacheln geladen und das Bild
  vollständig gezeichnet ist.

## Ergebnisse

Zeit bis zum fertigen Bild, in Sekunden:

| Ansicht | flutter_map heute (09/2026, nach Optimierung) | MapLibre einfach | MapLibre Navigation, kalt¹ |
|---|---|---|---|
| Start / erstes Bild | 1,9 | 0,17 (Karte offen) | – |
| Frankfurt z14 | ~9 | 0,10–0,57 | 1,16–1,32 |
| Alsfeld z12 | – | 0,10 | 0,12–0,26 |
| Kassel z11 | 2,5 | 0,13 | 0,20–0,21 |
| Mittelhessen z9 | – | 0,23 | 0,23–0,28 |
| Hessen z8 | 3,4–3,8 | 0,39–0,43 | 0,41–0,47 |
| zurück Frankfurt z14 | 0,6 (PNG-Cache) | 0,03–0,04 | 0,08–0,09 |

¹ kalt = je Ansicht neue Laufzeit und neue Karte (Dateicache des Betriebssystems warm).

Verschieben (60 Schritte je 30 px nach Osten, je Schritt ein vollständiges Bild):

| | einfach: Median / p95 / max | Navigation: Median / p95 / max |
|---|---|---|
| Frankfurt z14 | 39 / 110 / 154 ms | 148 / 228 / 418 ms |
| Hessen z8 | 14 / 27 / 219 ms | 15 / 29 / 225 ms |

Speicher des Prozesses (Python + MapLibre): 92 MB nach dem Öffnen, Spitze
230–400 MB nach allen Ansichten und der Bildfolge (VmHWM). Zum Vergleich: die
ganze Flutter-App mit Vektorkarte ~400 MB (09/2026).

Bilder und Rohdaten: Share `anhaenge/maplibre-probe-2026-12-01/`.

## Einordnung

- **Ladezeit: 10- bis 90-mal schneller.** Frankfurt z14 von ~9 s auf 0,1–1,3 s,
  z8 von 3,5 s auf 0,4 s. Das ist der Engpass, den wir im September im
  Dart-UI-Thread gefunden haben; MapLibre zerlegt die Kacheln nativ und zeichnet auf v3d.
- **Verschieben** ist mit Vorsicht zu lesen: Der Still-Modus setzt bei jedem Bild
  alle Beschriftungen neu und wartet auf neue Randkacheln. Im Live-Betrieb
  (Modus CONTINUOUS) verteilt MapLibre das über mehrere Bilder. Die 148 ms beim
  Navigationsstil in Frankfurt sind deshalb eine Obergrenze; die echte Bildrate
  zeigt erst Stufe 2.
- **Speicher:** nicht kleiner, eher in derselben Größenordnung. In einem
  Platform View käme MapLibre zum Frontend dazu, dafür fielen die Caches von
  vector_map_tiles weg. Mit 4 GB (inkl. Valhalla) unkritisch, genau messen in Stufe 2.
- Darstellung: gleicher Stil, Beschriftung, Höhenlinien und Gewässer sind da.
  Schriften brauchen einen Glyphen-Ordner (1,4 MB für Latein).

## Dauerbetrieb mit dma-buf-Ring (Stufe 2, Vorlauf)

[probe_ring.py](../scripts/maplibre_probe/probe_ring.py): Karte im Modus CONTINUOUS,
MapLibre rendert in einen eigenen Ring aus drei dma-bufs (**ARGB8888, linear**, eine
Ebene; genau das, was `ihs_pv_submit` später bekommt). Bilder werden angefordert,
sobald MapLibre „neues zu zeichnen“ meldet (`redraw_wake`), und abgeholt, sobald
eines fertig ist (`frame_wake`). Gemessen während einer 6-s-Kamerafahrt (EASE).
Frankfurt z14: 0,08° nach Osten = ~1860 px, deutlich schneller als jede Fahrt im Auto.

**jeep-pi hat 1024×600** (Waveshare-Display), nicht 1920×1080. Bei 1024×600:

| Fahrt | Navigation: Bilder/s, Abstand Median/p95 | einfach: Bilder/s, Abstand Median/p95 |
|---|---|---|
| Frankfurt z14 Ost | 20,8 / 47 / 83 ms | 63,3 / 15 / 22 ms |
| Frankfurt z16 Nord | 37,7 / 26 / 42 ms | 107 / 9 / 11 ms |
| Hessen z8 Ost | 64,8 / 16 / 18 ms | 59,3 / 16 / 20 ms |

Laden kalt bei 1024×600 (Navigation): Frankfurt z14 0,57 s, Kassel 0,14 s, Hessen z8 0,35 s.
Speicher 130–235 MB.

Die Bildrate hängt an der Pixelzahl (Navigation, Frankfurt z14: 9 Bilder/s bei
1920×1080, 15 bei 1280×720, 22 bei 960×540): Der Engpass ist die Füllrate von v3d,
nicht die CPU. Der Navigationsstil (24 Ebenen, Höhenlinien) kostet in der Stadt
bei z14 etwa das Dreifache des einfachen Stils.

## Platform View im echten Embedder (Stufe 2)

- Plugin [maplibre_view/native](../maplibre_view/native/src/maplibre_view.cc) (`libmaplibre_view.so`,
  Bauart wie video_grabber): je View ein Thread mit eigener GLib-Schleife, MapLibre
  (GObject-Bindung) rendert im Modus CONTINUOUS in einen Ring aus 4 ARGB8888-dma-bufs,
  jedes fertige Bild geht per `ihs_pv_submit` an die Shell (`buffer_id` = Slot,
  höchstens 2 Bilder gehalten). Bilder angefordert bei `redraw_wake`, höchstens ~60/s.
  Ohne gbm-Gerät (WSL) steigt der Factory mit `IHS_PV_ERR_UNSUPPORTED` aus.
- Test-App [maplibre_view/app](../maplibre_view/app/lib/main.dart): Karte im Vollbild,
  Gesten in Flutter erkannt und per FFI als Kamera-Delta an MapLibre, Knöpfe darüber,
  Zeile mit Bildern/s und RSS. `MLV_AUTODRIVE=1` fährt die Fahrten aus probe_ring.py.
- Gebaut: Plugin direkt auf jeep-pi (cmake/ninja, siehe CMakeLists.txt), App mit
  `emb cross … --backend drm-kms-egl` (emb-Workspace, Flutter 3.47.5).
- Shell bewilligt `TEXTURE_DMABUF_IMPORT` (kind 1) mit AR24 linear; die Shell setzt
  Karte und Flutter-Widgets zusammen (Bild: Share `anhaenge/maplibre-probe-2026-12-01/platform-view/shot1.png`).

Gemessen auf jeep-pi, 1024×600, Navigationsstil, Frontend-Dienst dafür gestoppt
(Backend lief weiter), zwei Runden:

| Fahrt | angezeigt Bilder/s | an die Shell übergeben |
|---|---|---|
| Frankfurt z14 Ost (schnell) | 17–19 | 17–20 |
| Frankfurt z16 Nord | 27–31 | 26–30 |
| Hessen z8 Ost | 40–53 | 48–60 |

**Speicher der ganzen App mit Karte: 224–285 MB RSS** (heute ~400 MB mit flutter_map).
Keine Übergabefehler. Bei stehender Karte werden keine Bilder erzeugt.

## WSL: EGLImage-Layer statt dma-buf (Weg A, 01.12. abends)

In der WSL gibt es keine dma-bufs für die GPU (`/dev/dri` ist `faux_driver`, die GPU hängt an
`/dev/dxg`); MapLibres dma-buf-Ring scheitert dort mit jedem Mesa-Treiber. Plugin und Shell
laufen aber im selben Prozess, und ivi-homescreen nimmt dafür **EGLImage-Layer** an
(`IHS_PV_KIND_TEXTURE_EGL_IMAGE`, ab ABI 1.16, unter wayland-egl mit `BUILD_COMPOSITOR=ON`:
`kinds` 0xd/0xf).

- Das Plugin wählt den Weg selbst: kein gbm-Gerät, aber `TEXTURE_EGL_IMAGE` und
  `ihs_pv_submit_layers` vorhanden → eigener EGL-Kontext in der Share-Group der Shell, Ring
  aus 4 GL-Texturen mit je einem EGLImage, MapLibre rendert per
  `attach_open_gl_borrowed_texture` (geteilter Kontext, `CALLER_GRAPHICS_THREAD`,
  `service_driver_work` auf `driver_work_wake`) hinein, jedes Bild geht als Bild-Layer an
  die Shell. `MLV_MODE=egl` erzwingt den Weg auch mit gbm.
- GL-Texturen stehen auf dem Kopf (Ursprung unten links): Der Layer bekommt
  `IHS_TRANSFORM_FLIPPED_180`, `MLV_TRANSFORM` überschreibt das.
- Shell und App für x86: `emb cross . --build --backend wayland-egl --app <app> --mode release
  -D BUILD_COMPOSITOR=ON -D DISABLE_PLUGINS=ON` (ohne `--target` = Host), Start
  `LD_LIBRARY_PATH=$PWD/lib ./homescreen -b $PWD -w 1024 --height 600`.
  `ihs_export.h` liegt im Bauordner unter `build-wayland-egl/shared/include/ihs/`.

Gemessen unter WSLg (DELEWS004, Shell rendert mit llvmpipe, einfacher Stil, 1024×600):

| Fahrt | angezeigt Bilder/s |
|---|---|
| Frankfurt z14 Ost | 13–19 |
| Frankfurt z16 Nord | 26–31 |
| Hessen z8 Ost | 22–23 |

RSS 256–310 MB, keine Übergabefehler. Bild: Share
`anhaenge/maplibre-probe-2026-12-01/wsl-eglimage/wsl-karte.png`.

Gegenprobe auf jeep-pi mit `MLV_MODE=egl` (drm-kms-egl, Shell meldet `kinds 0xf`, Navigationsstil,
1024×600): **z14 19–21, z16 29–36, z8 54–60 Bilder/s angezeigt**, RSS 194–286 MB, keine Fehler,
Bild richtig herum (`platform-view/shot-egl.png`). Etwas schneller als der dma-buf-Weg
(17–19 / 27–31 / 40–53): Die Bilder werden im Compositor gezeichnet statt importiert.

## Nicht geprüft (Stufe 2)

- Anzeige im echten Frontend als `ihs_pv`-Platform-View (dma-buf, Vorlage video_grabber),
  Touch, Bildrate im Dauerbetrieb, Routenlinie und Position als GeoJSON-Ebenen.
- Toyota Connected hat ein nicht öffentliches `maplibre_view`
  (siehe NOTICE von toyota-connected/ihs_shadertoy_view).
