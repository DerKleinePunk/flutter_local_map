# flutter_local_map – Hinweise für Agenten und Beitragende

`CLAUDE.md` bindet diese Datei ein (`@AGENTS.md`). Sprache in diesem Repository:
Deutsch (Kommentare, Doku, Commit-Texte).

## Worum es geht

Offline-Karte für Flutter auf Linux und Windows: MBTiles (Raster und Vektor),
Suche, Routing, Abbiegeansagen, Verkehr. Gebaut für Fahrzeugrechner mit
eingebettetem Linux (Raspberry Pi 4 unter ivi-homescreen); dort wird sie auch
geprüft.

- **`packages/local_map/`** ist die eigentliche Bibliothek. Andere Projekte
  binden sie per Git mit einer festen Marke `local_map-vX.Y.Z` ein.
- **`lib/`** ist die Demo-App `map_local` (Karte, Suche, GPS-Simulation). Sie
  ist der Prüfstand für die Bibliothek, kein Produkt.
- **`scripts/`** baut Kacheln, Namensdatenbanken und Höhenlinien und startet
  Valhalla lokal.
- **`docs/`** enthält Einrichtungsnotizen und Entscheidungen.

## Vor der Arbeit lesen

- [packages/local_map/README.md](packages/local_map/README.md): Einbinden
  (Pflicht-Overrides!), API, MapConfig, MapLibre-Schalter, Einsatz auf
  eingebettetem Linux.
- [packages/local_map/CHANGELOG.md](packages/local_map/CHANGELOG.md): Was sich
  geändert hat und warum.
- [README.md](README.md): Demo-App, Kacheldaten, Skripte.

## Aufbau von `local_map`

```
packages/local_map/lib/src/
├── api/          Schnittstellen für Gastgeber (Position, Routing, Suche, Verkehr)
├── config/       MapConfig (alle Einstellungen der Karte)
├── controller/   LocalMapController: Zustand und Befehle, Route, Neuberechnung
├── navigation/   Fortschritt auf der Route, Verlassen, Ansagen, Verkehr auf der Route
├── services/     MBTiles, Kamera-Grenzen, Styles, Valhalla, DATEX II, Geocoder
└── widgets/      MapView mit zwei Renderern, Suchfeld, Overlays
```

**Zwei Renderer** hinter `MapView`, gewählt mit `MapConfig.renderer`:

- `flutterMap` (Standard): flutter_map mit vector_map_tiles. Läuft überall.
- `maplibre` / `auto`: MapLibre Native als Platform View über
  [ihs_maplibre_view](https://github.com/DerKleinePunk/ihs_maplibre_view). Geht
  nur unter ivi-homescreen mit Platform Views und den Libs im Bundle.
  Scheitert MapLibre (Bibliothek fehlt, Stil lädt nicht, Datei fehlt oder ist
  Raster), zeichnet `MapView` mit flutter_map weiter.

Beide Renderer setzen `LocalMapViewHandle` um. Ändert man an einem etwas
(Kamera, Folgen, Grenzen, Overlays), muss man den anderen prüfen. Mehrere
Fehler sind genau aus solchem Auseinanderlaufen entstanden.

## Bauen und prüfen

Flutter **3.47.5**; dieselbe Version nimmt die CI.

```bash
flutter pub get && (cd packages/local_map && flutter pub get)
dart format --output=none --set-exit-if-changed lib test packages/local_map/lib packages/local_map/test
flutter analyze && (cd packages/local_map && flutter analyze)
(cd packages/local_map && flutter test)
flutter test        # App-Tests; die mit echten Kacheln unter map/ werden übersprungen
```

Die CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) macht genau das
bei jedem PR.

## Fallen, die schon Zeit gekostet haben

- **pubspec.lock nur mit Flutter 3.47.5 auflösen.** Ein anderes SDK senkt
  SDK-gebundene Pakete (meta, matcher, …) und schreibt andere `sdks`. Solche
  Lockfile-Änderungen nicht committen.
- **`dependency_overrides` wirken nicht transitiv.** Die Forks
  (vector_map_tiles, vector_tile_renderer, flutter_map_plugins) muss jeder
  Gastgeber selbst eintragen, siehe README des Packages. Ändert sich ein
  Override, die README mitziehen.
- **Abhängigkeiten auf feste Commits oder Marken, nicht auf Zweige.** Ein
  Gastgeber mit eigenem Lockfile bekommt sonst beim nächsten `pub get` einen
  anderen Stand.
- **Zielgeräte haben oft keine Echtzeituhr.** Die Uhr springt nach dem Start
  (NTP, GPS), auch rückwärts. Zeitspannen mit `Stopwatch` messen, nicht mit
  `DateTime.now()`. Uhrzeiten von außen (Feeds, Gültigkeiten) bei jedem Lesen
  neu prüfen.
- **MBTiles nach den Metadaten beurteilen, nie nach dem Dateinamen.** Es gibt
  `format=png` und `format=pbf`. Eine leere Karte war bisher fast immer eine
  Startposition außerhalb der Kacheln, nicht der Renderer; dafür gibt es die
  Logzeile `[MapError] ERROR [Camera bounds]`.
- **Messen nur im Release-Build.** Im Debug-Build zerlegt und zeichnet
  vector_map_tiles die Kacheln nacheinander im Haupt-Isolate (`executor_lib`
  nimmt dort einen `QueueExecutor`), im Release parallel in
  Hintergrund-Isolates. Ruckeln und Ladezeiten aus dem Debug-Build sagen
  deshalb nichts.
- **MapLibre kennt keine Zoom- und Kartengrenzen.** `local_map` holt die
  Kamera nach einer Geste zurück (`_syncCamera`). Gesten meldet das Plugin als
  Schritte; den Weg einer Geste als Vektor summieren, sonst sieht Kneifen wie
  Wischen aus.
- **Eingebettetes Linux** braucht eine installierte Schrift (sonst keine
  Beschriftung, ohne Fehler) und für Mauszeiger ein XCursor-Theme. Siehe
  README des Packages.
- **Lokal rote Widget-Tests mit
  `Exception: Asset 'shaders/ink_sparkle.frag' manifest could not be decoded`**
  kommen von Flutter-Builds, deren Shader nicht passen, nicht vom Code.
  Maßgeblich ist die CI.

## Tests

- Jede Korrektur bekommt einen Test, der **ohne** die Korrektur rot ist. Das
  vor dem Commit prüfen (Änderung kurz zurücknehmen, Test laufen lassen).
- MapLibre wird mit einer Fake-API getestet
  (`packages/local_map/test/maplibre_camera_test.dart`,
  `MapLibreRenderer.debugUseApi`). MBTiles für Tests als kleine SQLite-Datei
  im Temp-Ordner anlegen, nicht `/nonexistent.mbtiles`.
- Was nur am Gerät sichtbar ist (Gesten, Bildrate, Speicher), wird dort
  geprüft und im PR genannt. Steht im PR nichts dazu, gilt es als nicht am
  Gerät getestet.

## Beiträge

- Commit-Texte: `fix(local_map): …`, `feat(local_map): …`, `docs: …`,
  `deps: …`, Begründung im Text, `Fixes #n` bzw. `Refs #n` bei Sammeltickets.
- Jede Änderung an `local_map` bekommt einen Eintrag im CHANGELOG unter
  „Unveröffentlicht“.
- Arbeit auf Zweigen, Merge per PR nach `master`. Marken und Releases setzt
  nur der Maintainer.
- Formatierung: das ganze Repository ist `dart format`-sauber; die CI prüft
  das.
- Lizenz: BSD-3-Clause ([LICENSE](LICENSE)). Keinen Code aus GPL-Projekten
  übernehmen.
