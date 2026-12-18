# Changelog

## Unveröffentlicht

## 0.15.0

- **flutter_map 8.4.0** (vorher 8.3.2), ohne das neue Hintergrundraster
  (`backgroundGridOptions: null`): Unter fehlenden Kacheln bleibt die Fläche
  einfarbig wie bisher. Gerätetest auf dem Test-Pi (20 min Fahrt, Zoom 16):
  Speicher und Bildrate gleich wie mit 8.3.2.
- **MapLibre: ein Stil je Themawechsel.** MaterialApp blendet ein neues
  Thema über mehrere Frames ein; für jedes Zwischen-Schema entstand ein
  neuer Stil, den MapLibre ganz neu lud (am Pi ~9-mal je Tag/Nacht-Wechsel).
  Der Stil wird jetzt erst gebaut, wenn das Thema 250 ms ruht (#34).
- **DATEX II: Gültigkeit bei jedem Lesen.** Eine Sperrung, deren Ende
  vorbei ist, fällt weg, und eine geplante Baustelle kommt dazu, auch wenn
  der Feed mit 304/204 unverändert bleibt (#27).
- **MapLibre: Parkzeit auf monotoner Uhr.** Stellt ein Pi ohne RTC die Uhr
  nach dem Start, bleibt die neue Karte nicht mehr ohne Stil (#26).
- **Zoom-Untergrenze nie über dem Maximum** (Übersichtskarte bis z8 mit
  minZoom 10 warf beim Start) (#26).
- **MapLibre über mln-rs.** `ihs_maplibre_view` auf main 639cf51: MapLibre
  Native über maplibre-native-ffi (mln-rs) statt des eigenen Forks, Gesten
  über MapLibres eigenen Erkenner. Gerätetests auf dem Test-Pi am 17. und
  18.12. (kein Leck im Langlauf, Gesten). Ein Gastgeber legt die Libs aus
  dem README des Plugins dazu.
- **MapLibre: Folgemodus sieht alle Gesten.** Wischen beendet das Folgen nach
  8 px Weg über die Geste, Kneifen und Doppeltipp nicht; nach der Geste
  bleibt die Kamera beim Finger, bis der echte Zoom gelesen ist (#18).
- **Ansagen: kein doppeltes „In 300 Metern“ nach „In 400 Metern“** beim
  Bremsen unter die Temposchwelle (#23).
- **Keine endlose Neuberechnung neben dem Straßennetz** (Parkplatz, Straße
  fehlt im Graphen). Gelungene Neuberechnungen ohne Rückkehr auf die Route
  verlängern die Wartezeit wie Fehlschläge (15 → 30 → 60 s), „Die Route
  wird neu berechnet.“ kommt einmal je Verlassen (#22).
- **Ein verrauschter Fix schaltet keine Manöver mehr stumm.** Beim Einrasten
  zählt während der Fahrt der Kurs mit (Gegenfahrbahn hinter einer
  Wendeschleife), und springt der Index nur einen Fix lang nach vorn, geht
  der Announcer zum vorigen Manöver zurück (#21).
- **Übersicht und `showPlace` ohne fertige Karte gehen nicht mehr verloren.**
  Der Controller holt sie nach, sobald die Ansicht bereit ist (neu:
  `LocalMapController.viewReady`, nur für die Ansichten) (#20).
- **MapLibre: Optionen wirken sofort.** Der Renderer übernimmt eine neue
  Konfiguration (Folge-Zoom aus den Optionen), einen neuen Controller und
  neue Karte, Farben oder ein neues Thema, ohne neu zu entstehen (#13).
- **MapLibre: Start in den Kacheln statt bei 0/0.** Ohne `MapConfig.center`
  startet die Kamera in der Mitte der Kacheln. Zoomgrenzen und
  Kachelabdeckung gelten wie bei flutter_map; was eine Geste darüber hinaus
  schiebt, geht danach zurück (#16).
- **MapLibre: keine schwarze Karte bei fehlender, kaputter oder
  Raster-Datei.** Der Renderer meldet den Fehler, flutter_map übernimmt
  (#15).
- **MapLibre: Seitenwechsel behält Zoom und Mitte.** Die übernommene,
  geparkte Karte gibt ihre Kamera an den neuen Renderer weiter (#12).
- **MapLibre: ein Fehler ist nicht endgültig.** Ohne `mbtilesPath` zeichnet
  erst flutter_map, MapLibre übernimmt, sobald der Pfad da ist; nach einem
  Fehlschlag versucht `MapView` es mit einer anderen Karte oder einem
  anderen Renderer wieder (#14).
- **flutter_map: Controller-Tausch.** Ein neuer `LocalMapController` kann die
  Kamera wieder bewegen (#19).
- **MapLibre: weniger Arbeit je Fix.** Route, Verkehr und Punkte werden nur
  neu gebaut und kodiert, wenn sie sich geändert haben (#17).

## 0.14.2

- **MapLibre: Speicherleck behoben.** `ihs_maplibre_view` v0.2.1 holt
  MapLibre Native aus dem eigenen Fork (maplibre-native-ffi
  v0.202611.0-carnine.1). Darin ist ein Fehler im Puffer-Pool für
  Uniform-Blöcke korrigiert, der auf dem Raspberry Pi 4 je Stunde rund
  300 MB Speicher belegte (54-min-Tour auf dem Test-Pi: 173 → 217 MB statt
  167 → 485 MB).
- **MapLibre: weniger CPU mit fahrendem Fahrzeug.** Die Fahrzeugquelle wird
  nur bis Zoom 12 in Kacheln zerlegt (bisher in jede sichtbare Kachel, bis
  20-mal je Sekunde), und ohne Folgen geht die Position nur alle 200 ms
  hinaus. Das soll das Hängen beim Schwung nach dem Wischen beheben
  (im echten Frontend noch nicht bestätigt).

## 0.14.1

- **MapLibre: Seitenwechsel ohne doppelte Daten.** Übernimmt eine neue
  Ansicht die geparkte Karte, gehen Route, Verkehr und Punkte nicht noch
  einmal hinaus (sie liegen in der Karte noch vor). Bisher wurde bei jedem
  Wechsel die ganze Route neu gesendet; mit Route und Seitenwechseln wuchs
  der Speicher auf dem Test-Pi um ~170 MB je Stunde.
- **MapLibre: nach langer Pause wieder vollständig.** War die Karte länger
  als die Parkzeit (`MapLibreRenderer.keepAlive`, 5 min) nicht zu sehen, legt
  das Plugin eine neue an; dann gehen Stil, Kamera und Overlays wieder hinaus
  (bisher blieb der Stil aus).

## 0.14.0

- **MapLibre: Schwung nach dem Wischen.** Mit `ihs_maplibre_view` v0.2.0
  gleitet die Karte nach dem Loslassen aus wie bei flutter_map (MapLibres
  Reibung); ein neuer Finger stoppt sie. Der Kamera-Abgleich läuft auch nach
  dem Ausgleiten.
- **MapLibre: Beschriftungen ohne Einblenden.** `buildMaplibreStyle` setzt
  `transition.duration` (`fadeMs`, Vorgabe 0 statt MapLibres 300 ms); beim
  Schieben wirkt die Karte so weniger „nachladend“.

## 0.13.1

- **MapLibre: Fahrzeug gleitet.** Symbol und Kamera folgen einem neuen Fix
  jetzt gemeinsam und linear über `followAnimation`, wie bei flutter_map.
  Bisher sprang das Symbol sofort, und MapLibre zog die Kamera mit eigener
  Ease-out-Fahrt nach; bei Fahrt sah das wie Hüpfen aus. Die Kamera wird
  60-mal je Sekunde per Timer gesetzt (kein Ticker, Flutter zeichnet dafür
  kein Bild; CPU auf dem Test-Pi wie 0.13.0), das Symbol höchstens alle 50 ms.
  Sprünge über 250 m werden nicht übergeblendet.
- **MapLibre: Gesten haben Vorrang.** Solange ein Finger auf der Karte
  liegt, bewegt das Folgen die Kamera nicht; danach folgt sie wieder (wenn
  die Geste das Folgen nicht beendet hat).
- **Logzeile beim Rückfall:** Ist `maplibre`/`auto` gewünscht, die
  Bibliothek aber nicht zu laden, schreibt `MapView` einmal
  `[local_map] MapLibre requested … using flutter_map` ins Log.

## 0.13.0

- **MapLibre Native als Zeichner (Schalter):** neues `MapConfig.renderer`
  (`MapRenderer.flutterMap` | `maplibre` | `auto`, Standard bleibt
  `flutterMap`). Bei `maplibre` zeichnet `MapView` die Grundkarte als
  ivi-homescreen-Platform-View über das Plugin `ihs_maplibre_view` (v0.1.0);
  geht das nicht (Bibliothek fehlt, Shell lehnt ab, Stil lädt nicht),
  zeichnet es mit flutter_map weiter und schreibt den Grund ins Log.
- Stil, Kacheln, Zusatzquellen, Route, Verkehr, Start/Ziel, Positionspfeil,
  Folgen, Kurs oben, Routenübersicht und Suchtreffer wirken wie bei
  flutter_map; Maßstab und Zoomschwellen werden auf MapLibres 512er Kacheln
  umgerechnet. Die Quellenangabe liegt wie gewohnt über der Karte.
- **Glyphen:** `MapConfig.maplibreGlyphs` (URL mit `{fontstack}`/`{range}`).
  Beschriftungen ohne `text-font` bekommen dann `Open Sans Regular`
  (`maplibreDefaultTextFont`), der Glyphen-Ordner braucht nur diese Schrift.
- Höchste Zoomstufe bei MapLibre wie bei flutter_map: aus den Metadaten der
  Kacheln, mindestens bis `overzoomUntil` (vorher fest `maxZoom`, also 14).
- Der Stilwechsel (`cycleVectorStyle`) wirkt bei MapLibre noch nicht.
- Demo-App: `LOCAL_MAP_RENDERER`, `LOCAL_MAP_GLYPHS`.

## 0.12.0

- **Zusatzquellen für Vektorkarten**, etwa Höhenlinien: neues
  `MapConfig.extraVectorSources` ordnet einer Quelle im Style eine eigene
  MBTiles-Datei zu (relativ neben der Karte oder absolut). Style-Quellen mit
  `"local_map:extra": true` kommen nie aus der Hauptkarte; fehlt ihre Datei,
  bleiben sie leer, statt jede Kachel doppelt zu laden und zu dekodieren.
- **Höhenlinien in `style_navigation.json`** (Quelle `contours`): Linien
  alle 50 m ab z11, alle 10 m ab z13, Höhenzahlen ab z14. Ohne Datei
  ändert sich nichts. Style-`id` und `metadata.version` erhöht.
- **Quellenangabe der Höhendaten:** `MapConfig.elevationAttributionShort`
  (Kartenecke) und `MapConfig.elevationAttributionFull` (voller Wortlaut).

## 0.11.2

- **Kacheln aus planetiler** (z. B. von fremden Kartenservern) öffnen jetzt.
  planetiler schreibt in die Metadaten `version = 3.16.0`. Das Paket
  `mbtiles` (0.5.1) liest das Feld als Zahl und brach den Kartenstart ab
  (`FormatException: Invalid double`). local_map übergibt gzip und die
  Zoomgrenzen jetzt aus den eigenen, toleranten Metadaten, damit
  `mbtiles` die Metadaten gar nicht selbst liest.
- **Zoom über das Ende der Kacheln hinaus:** Neues
  `MapConfig.overzoomUntil` (Standard `17`). Enden die Kacheln früher
  (planetiler: z14), darf die Kamera trotzdem bis zu dieser Stufe, und die
  letzte vorhandene Stufe wird vergrößert. Bisher blieb die Kamera bei
  `maxzoom` aus den Metadaten stehen. Mit eigenen Kacheln bis z17 ändert
  sich nichts; `0` schaltet die Regel ab.

## 0.11.1

- **`LocalMapController.setTrafficEnabled(bool)`** schaltet die
  Verkehrsmeldungen zur Laufzeit, ohne den Controller neu anzulegen (für
  einen Schalter "Verkehrsdaten aus dem Internet"). Aus: kein Abruf und
  kein Takt mehr, `routeTraffic` und `trafficDelaySeconds` sofort leer,
  ein laufender Abruf wird verworfen. Ein: mit Route sofort ein Abruf,
  dann der Takt. Zustand in `trafficEnabled`, Änderungen über
  `notifyListeners`. `TrafficPolicy.enabled` ist nur noch der Startwert.

## 0.11.0

- **`Datex2TrafficService`**: Verkehrsmeldungen im europäischen Format
  DATEX II (v2 und v3, `SituationPublication`, auch im `messageContainer`
  oder SOAP-Umschlag) aus einer einstellbaren Quelle – Länderdaten wie
  MobiData BW oder ein Abo der Mobilithek. Staus (mit Stufe und Verlust),
  Sperrungen, Baustellen, Unfälle und andere Warnungen, je Situation und
  Fahrtrichtung eine Meldung. Nur Meldungen mit Koordinaten; reine
  ALERT-C-Ortsangaben fallen weg.
- Einstellbar: Adresse, Kopfzeilen, Abrufabstand (`freshFor`, 2 min),
  Ersatzdauer (`keepFor`, 6 h), Korridor um die Route (`corridorMeters`,
  2 km), angekündigte Meldungen (`includePlanned`).
  `Datex2TrafficService.withClientCertificate` nimmt ein `.p12`
  (Maschinenzertifikat der Mobilithek) für gegenseitiges TLS;
  `mobilithekV2`/`mobilithekV3` bauen die Abruf-Adresse eines Abos.
- Abruf mit `Accept-Encoding: gzip` und `If-Modified-Since`; 204/304
  behalten den alten Stand. Gelesen wird in einem eigenen Isolate.
- Neue Abhängigkeit: `xml` (>=6.5 <8).

## 0.10.0

- **Verkehr auf der Route.** `LocalMapController(trafficProvider: ...)`
  holt zu jeder Route Staus, Sperrungen und Baustellen ihrer Autobahnen,
  danach alle 5 min (`TrafficPolicy`). Ergebnis in `routeTraffic`; der
  gemeldete Zeitverlust vor der eigenen Position in `trafficDelaySeconds`
  – zu `RouteProgress.remainingSeconds` addiert die Ankunft mit Stau.
  Ohne `trafficProvider` ändert sich nichts.
- **`AutobahnTrafficService`** fragt die offene Schnittstelle der Autobahn
  GmbH (`verkehr.autobahn.de`, ohne Schlüssel): je Autobahn `warning`,
  `closure`, `roadworks`, nacheinander, 6 s Zeitgrenze. Zwischenspeicher
  5 min frisch, bei Ausfall bis 6 h als Ersatz; je Straße steht im
  `TrafficReport`, ob die Daten frisch, alt oder fehlend sind.
  Angekündigte Meldungen (`future`) nur mit `includePlanned`.
- **`RouteTraffic.match`** ordnet Staus und Vollsperrungen der Route nur in
  Fahrtrichtung zu, Staus der Gegenfahrbahn fallen weg. Fährt die Route nur
  einen Teil eines Staus, zählt der Teil. Baustellen und Warnungen ohne
  Richtung werden zu `notices`.
- **`MapView`** färbt Staus auf der Route (gelb/orange/rot, gesperrt
  dunkelrot; Farben in `MapLayerStyle`) und zeigt Baustellen und
  Warnungen als Symbole (`showTrafficNotices`).
- **`CombinedTrafficProvider`** fragt mehrere Quellen gleichzeitig;
  `RouteTraffic.match` zählt denselben Stau aus zwei Quellen nur einmal
  (der schwerere bleibt).
- `TrafficProvider.incidentsAlong(route)` bekommt die Route; der Anbieter
  entscheidet, ob er nach Straßen oder Gebiet fragt.
  `TrafficReport.sources` (`TrafficSourceStatus`) nennt den Stand je
  Autobahn oder Zelle.
- Der Verkehr geht nicht in Valhalla ein; die Route selbst bleibt gleich.

## 0.9.0

- **Spurempfehlung.** Jedes `RoutingManeuver` trägt `lanes`: die Spuren vor
  dem Manöver von links nach rechts, als `RoutingLane` mit den Pfeilen der
  Fahrbahn (`indications`), `valid` (von hier geht es, unter Umständen mit
  einem weiteren Wechsel) und `active` (die richtige Spur). Leer, wenn die
  Kreuzung keine Spurangabe hat oder der Anbieter keine liefert – für
  bestehende Gastgeber ändert sich also nichts.
- **`ValhallaRoutingService(fetchLanes: true)`** (Vorgabe) schickt
  `turn_lanes: true` an `/route` und `/trace_route`. Valhalla liefert die
  Spuren aus `turn:lanes` in OSM nur auf diese Anforderung; es bleibt eine
  Anfrage, die Antwort wird etwas größer.
- **`RoutingLane.fromMasks(directions:, valid:, active:)`** baut eine Spur
  aus Valhallas rohen Bitmasken (`valhallaLaneBits`, `laneIndications`),
  etwa für einen `RoutingProvider`, der die Route über ein eigenes Backend
  holt. `0` heißt „nicht gesetzt“.
- **Widget `LaneGuidance`.** Zeigt die Spuren als Pfeile: hell nur die
  `active` Spuren (gibt es keine, die `valid`), auf einer Spur mit mehreren
  Pfeilen nur der Pfeil, dem die Route folgt. Ohne Spuren oder ohne eine
  helle Spur nimmt es keinen Platz ein. Ab welchem Abstand es zu sehen ist,
  entscheidet der Gastgeber (Demo-App: 2 km vor dem Manöver).

## 0.8.10

- **`MapConfig.overviewPadding`.** Rand, mit dem die Routen-Übersicht die
  Route einpasst (Default 44 rundum, wie bisher). Der Gastgeber gibt oben
  und unten die Höhe seiner Bedienelemente an (Suchfeld, Fahrtpanel), damit
  Start und Ziel nicht darunter verschwinden. Fiel mit 0.8.9 auf: Liegt eine
  Route seit „Norden oben“ hochkant, stieß das Ziel ans Suchfeld und der
  Start lag unter dem Fahrtpanel.

## 0.8.9

- **Routen-Übersicht immer mit Norden oben.** Nach `setDestination` und
  `setRoute` setzt der Controller die Drehung der Karte auf 0, bevor er die
  Route einpasst. War „Fahrtrichtung oben“ (`headingUp`) an, lag die Route
  bisher quer in der Übersicht. Schaltet der Gastgeber den Folgemodus wieder
  ein, dreht die Karte wie gewohnt mit.

## 0.8.8

- **`MapConfig.followZoom`.** Schaltet der Gastgeber den Folgemodus ein,
  geht die Kamera auf diese Zoomstufe statt auf dem Zoom der
  Routen-Übersicht zu bleiben (bei einer Stadtfahrt ein halber Stadtplan).
  Gilt einmal je Einschalten und sofort, wenn sich der Wert zur Laufzeit
  ändert (Optionen der App). Vorgabe `null` = wie bisher.
- **Ansagen in jeder Runde eines Replays.** Springt die Position nach
  „Ziel erreicht“ an den Anfang der Route (unter 300 m gefahren), beginnt
  eine neue Fahrt, und alles wird wieder angesagt. Bisher blieb ab der
  zweiten Runde alles stumm. Ein Rücksprung mitten in der Route sagt
  weiterhin nichts doppelt.

## 0.8.7

- **LICENSE im Paketordner.** Die BSD-3-Lizenz liegt jetzt auch in
  `packages/local_map/`. Flutter sammelt Lizenzen für `showLicensePage()`
  aus dem Paketordner, nicht aus der Wurzel des Repos.

## 0.8.6

- **Kein zweites „Ziel erreicht“ nach einem Neustart.** Steht das Fahrzeug
  beim ersten Fix einer Route schon im „Jetzt“-Bereich des Ziels (Frontend
  neu gestartet, Route noch geladen), gilt das Ziel als angesagt. Andere
  Manöver und eine Route, die kurz vor dem Ziel beginnt, sind nicht
  betroffen.

## 0.8.5

- **Quellenangabe mit OpenMapTiles.** Die Vorgabe von
  `MapConfig.attributionText` ist jetzt `MapConfig.defaultAttribution`
  („© OpenMapTiles © OpenStreetMap contributors“), deutsch
  `MapConfig.defaultAttributionGerman` („© OpenMapTiles ©
  OpenStreetMap-Mitwirkende“). Die Kacheln aus den tilemaker-Skripten
  folgen dem OpenMapTiles-Schema; dessen Lizenz (CC-BY 4.0) verlangt
  „© OpenMapTiles“ sichtbar in der Ecke der Karte. Wer bisher
  `MapConfig.osmAttribution(German)` übergibt, stellt auf die neuen
  Konstanten um; die alten bleiben für Kacheln ohne dieses Schema.

## 0.8.4

- **Quellenangabe immer ausgeschrieben.** `MapView` zeigt „© OpenStreetMap
  contributors“ als kleine, hinterlegte Textzeile (`MapAttribution`) statt
  des `RichAttributionWidget` von flutter_map, das nur ein (i) zeigte und
  den Text erst nach einem Tipp. OpenStreetMap verlangt den Hinweis
  sichtbar. Text, Ecke und Abstand stehen in `MapConfig`
  (`attributionText`, `attributionAlignment`, `attributionPadding`;
  Vorgabe rechts unten, 4 px), deutsch `MapConfig.osmAttributionGerman`
  („© OpenStreetMap-Mitwirkende“). Bisher lag das (i) links unten und war
  in CarNine unter dem Fahrtpanel halb verdeckt.

## 0.8.3

- `AnnouncementPrepare` nennt für das nächste Manöver keine Stufe mehr, an
  der das Fahrzeug schon vorbei ist: Eine Stufe kommt nur, solange das
  Manöver weiter als 60 % von ihr entfernt ist, dieselbe Regel, nach der
  die Ansage auslöst. Bisher stand z. B. „In 300 Metern“ für das
  Start-Manöver (0 m) im Prepare. Auf einem Pi 4 rechnete die Stimme am
  Start so zwei Sätze, die nie kamen, zusammen 9,1 s.
  `ManeuverAnnouncer.textsFor` hat dafür `distanceMeters`.

## 0.8.2

- **Vorausschau im `AnnouncementPrepare`.** Hinter den Sätzen des nächsten
  Manövers stehen die der Manöver, die höchstens 500 m danach beginnen (bis
  zu 2; `AnnouncementPolicy.lookaheadMeters`, `lookaheadManeuvers`, 0 =
  aus). Eine Vorwarnstufe steht nur dabei, wenn das Manöver weiter als 60 %
  der Stufe hinter dem vorigen liegt, sonst kommt sie nie. Die Liste beginnt
  weiter mit dem, was als Nächstes gesprochen wird. Auf einem Pi 4 kamen die
  Ansagen kurz nach dem Losfahren 3,5–7,3 s zu spät: Das Prepare für ein
  dichtes Manöver kam erst beim Vorbeifahren am vorigen, im selben
  Augenblick wie seine Ansage.

## 0.8.1

- `AnnouncementPrepare` meldet nur noch die Stufen, die beim jetzigen Tempo
  kommen können, in Sprechreihenfolge (Vorwarnungen absteigend, dann
  „jetzt“). Wechselt die Tempoklasse, kommt ein neues `AnnouncementPrepare`
  mit den noch offenen Sätzen. Der Wechsel hat 10 km/h Hysterese
  (`AnnouncementPolicy.fastHysteresisMps`). Auf einem Pi 4 rechnete die
  Stimme bei Landstraßentempo sonst zuerst die 1-km- und 400-m-Sätze (je
  3–7 s), und die 300-m-Ansage kam zu spät.

## 0.8.0

- **Abbiegeansagen.** `LocalMapController.announcements` liefert
  `AnnouncementPrepare` (alle Sätze, die für das nächste Manöver noch kommen
  können, zum Vorab-Rechnen) und `Announcement` (Text + Priorität
  `maneuver`/`info`), wenn gesprochen werden soll. Jede Ansage ist wörtlich
  ein vorher gemeldeter Satz. Die Karte spricht nicht selbst.
- Wann: Vorwarnung bei festen Stufen (ab 80 km/h 1 km und 400 m, sonst
  300 m), „jetzt“ bei max(40 m, 3 s Fahrt), je Manöver jede Stufe höchstens
  einmal, keine Stufe, die nicht mehr stimmt, nichts im Stand, nichts neben
  der Route, kein schon passiertes Manöver noch einmal (auch nicht, wenn die
  Aufzeichnung von vorn beginnt). „Die Route wird neu berechnet.“ (info) kommt,
  wenn die Neuberechnung tatsächlich startet, nicht bei Wiederholungen nach
  einem Fehler. Vor dem Ziel ein eigener Satz („In 300 Metern erreichen Sie
  Ihr Ziel.“). Satz nach dem Manöver (`verbalPost`) schaltbar, Vorgabe
  aus. Einstellbar über `AnnouncementPolicy`, Vorsätze über
  `AnnouncementTexts` (Deutsch, Englisch).
- `RoutingManeuver` hat die Sprechtexte `verbalAlert`, `verbalPre`,
  `verbalPost`; `ValhallaRoutingService` liest sie (auch in
  `routeAlongTrace`). Ohne sie gilt `instruction`.
- Log: `[route] Ansage (maneuver|info): …`.

## 0.7.0

- **Route verlassen erkennen und neu berechnen.** `RouteProgress.offRoute`
  mit Hysterese (> 50 m an 3 Fixes oder gewendet; zurück < 25 m an 2 Fixes;
  im Stand unverändert; nach der Ankunft nie mehr). `LocalMapController`
  berechnet für Routen aus `setDestination` dann über den `routingProvider`
  von der Position zum selben Ziel neu: alle 15 s höchstens, nach Fehlern
  30 s, dann 60 s, nicht im Stand, die alte Route bleibt bis zur neuen.
  Routen aus `setRoute` (Replay) werden nicht neu berechnet.
- Neu im Controller: `offRoute`, `isRerouting`, `rerouteCount`,
  `rerouteError`, `offRouteChanges` (Stream), Konstruktor-Parameter
  `offRoutePolicy` und `clock` (für Tests).
- Neu: `OffRoutePolicy`, `OffRouteDetector`. `RouteTracker.update` nimmt
  optional Kurs, Geschwindigkeit und Genauigkeit des Fixes.
- Log: `[route] Route verlassen`, `[route] Route neu berechnet (#n), x km`,
  ein Fehler nur einmal je Grund.
- **API-Änderung:** `RoutingProvider.route` hat den neuen optionalen
  Parameter `startHeadingDegrees`. Eigene Implementierungen müssen ihn
  annehmen (dürfen ihn übergehen). Der Controller übergibt den GPS-Kurs,
  wenn die Route an der eigenen Position beginnt und das Fahrzeug fährt;
  `ValhallaRoutingService` schickt ihn als `heading` (±45°). Ohne ihn
  schickte Valhalla nach dem Verlassen der Route zum Wenden (Gerätetest auf
  dem Pi: zehn Neuberechnungen hintereinander, Restweg 3,9 → 7,8 km).

## 0.6.0

- Neue Option `MapConfig.labelRotationStep` (Vorgabe `0` = aus, wie
  bisher): Die Raster-Kacheln werden für die auf Stufen gerundete
  Kartendrehung gerendert. Bei Karte in Fahrtrichtung steht die Beschriftung
  dann nicht mehr auf dem Kopf (#1), mit `45` höchstens etwa 37° schief.
  Punkt-Namen und Straßennamen (Renderer-Fork) drehen mit.
- Eine neue Stufe gilt erst nach 15° Hysterese und 2 s Haltezeit, beim Wenden
  sofort. Beim Wechsel bleibt das alte Bild stehen, bis das neue fertig ist;
  die angezeigten Kacheln werden nachrangig neu gerendert, eine je Frame.
  Auf dem Pi (Demo-Fahrt, Karte in Fahrtrichtung, 15-fach, je 3 Läufe):
  Frames über 100 ms 0–5 (ohne Mitdrehen 0–1), schlechtester 98–123 ms
  (67–115 ms), über 33 ms 256–266 (138–146), RSS +30 MB.
- **Neuer Pflicht-Override** `vector_tile_renderer` (Fork `local_map_pi`),
  siehe README. Braucht vector_map_tiles aus dem Fork `local_map_pi` mit
  `rasterLabelRotationStep`.
- Vorab-Laden (`prefetchAheadSeconds`) bekommt höchstens einen Platz je
  Frame im Frame-Budget.

## 0.5.5

- Auch die übrigen Stellen, an denen ein abgebrochener Kachel-Auftrag als
  `Unhandled Exception: Cancelled` im Log landete, sind still: das Laden der
  Kacheldaten und das Zerlegen je Quelle. 0.5.4 hatte nur die erste Stelle
  erfasst. Auf dem Pi (DACH, Zoom 16, GPS-Route mit Vorab-Laden, je 180 s)
  kamen je Start vorher 4 Meldungen, mit 0.5.4 meist noch 4, jetzt 0
  (4 Läufe). Alle kamen in der ersten halben Sekunde nach dem Start, während
  der Fahrt keine.
- Braucht vector_map_tiles aus dem Fork `local_map_pi` ab f7f18a4.

## 0.5.4

- Abgebrochene Kacheln melden sich nicht mehr als
  `Unhandled Exception: Cancelled` (ohne Stacktrace) im Log. Die Vektorkachel
  wurde angefordert, bevor auf die Rasterquellen gewartet wurde; wurde sie in
  dieser Zeit verworfen (Schieben, Zoomen, Vorab-Laden), hing an ihrem Fehler
  noch niemand. Harmlos, füllte aber das Journal (143× im Dauertest auf dem
  Pi). Raster- und Vektormodus.
- Braucht vector_map_tiles aus dem Fork `local_map_pi` ab 1fd104a.

## 0.5.3

- `MapConfig.prefetchAheadSeconds`: Vorab-Laden in Fahrtrichtung (nur
  Raster-Modus), `0` = aus (Default). Nur bei einem GPS-Fix mit Kurs und
  über 3 m/s; Kacheln der nächsten Sekunden geradeaus, je Fix höchstens 12,
  die sichtbaren ausgenommen. Sie laufen nachrangig durch das Frame-Budget
  und nehmen sichtbaren Kacheln nichts weg. Wirkt erst ab etwa Zoom 14,
  darunter liegt der Korridor im Sichtbaren.
- Auf einem Pi 4 gemessen (Zoom 16, drei Paare): kein Frame mehr über
  100 ms (vorher 1–2 je 2 min), schlechtester Frame 101–124 → 84–88 ms,
  etwa 7 % mehr Frames über 33 ms. Speicher etwa +50 MB: die Bilder bleiben
  im Flutter-ImageCache, dessen Deckel (Standard 100 MB) die Obergrenze ist.
- Braucht vector_map_tiles aus dem Fork `local_map_pi` ab 8d730e2
  (`VectorTileController.prefetch`).

## 0.5.2

- `MapConfig.rasterTilesPerFrame`: wie viele neue Kacheln der Raster-Modus
  pro Frame rastert, `0` = unbegrenzt (Default, wie bisher). Kommen beim
  Schieben oder Zoomen viele Kacheln auf einmal, rastert die Engine sonst
  alle vor dem nächsten Frame. Auf einem Pi 4 halbiert `2` im Mittel
  die Zeit in langen Frames, die Karte füllt sich dafür etwas später.
- Braucht vector_map_tiles aus dem Fork `local_map_pi` ab a7ccd5f. Seit 4de0ba4
  schreibt der Fork Kacheln aus MBTiles nicht mehr in den Dateicache
  `/tmp/.vector_map` (dazu vector_map_tiles_mbtiles ab 3342bab); auf einem Pi 4
  sank dadurch die Rechenzeit der Oberfläche beim Schieben um etwa 30 %.

## 0.5.1

- `searchPlaces` mit `near`: Treffer aus dem Umkreis von 50 km stehen vor
  denen von weiter weg, erst darin gilt die Typ-Rangfolge. Bisher schlug der
  Bahnhof „Hauptstraße“ in Freiburg die Hauptstraßen um Alsfeld, weil POIs
  vor Straßen kamen. Bewohnte Orte bleiben vorn: „Berlin“ findet die Stadt,
  nicht das Gasthaus nebenan.

## 0.5.0

Braucht für Standortanzeige, Ortsbezug und Umkreissuche eine Namensdatenbank
aus `scripts/extract_names_to_sqlite.py` ab diesem Stand. Mit einer älteren
läuft alles wie in 0.4.1.

- Neue Schnittstelle `ReverseGeocoder` mit `LocationName` (Straße, Ort,
  Ortsteil). `OfflineGeocoder` implementiert sie über die neuen
  `reverse_*`-Tabellen der Namensdatenbank.
- `LocalMapController` nimmt optional einen `reverseGeocoder` und führt ohne
  Route `locationName` nach, sobald man sich 25 m bewegt hat.
- `GeocoderResult.area`: der Ort, zu dem ein Treffer gehört (bei Orten der
  größere Ort in der Nähe). Die Namensdatenbank kennt Namen jetzt einmal je
  Ort statt einmal im ganzen Land, gleichnamige Straßen und Bahnhöfe
  unterscheidet erst `area`.
- `searchPlaces` mit `near` sucht zuerst im Umkreis von 50 km (ab drei
  Zeichen), dann landesweit. Genaue Treffer stehen vor Teiltreffern, POIs,
  die wie eine Straße im selben Ort heißen, hinter den Straßen. „Hauptstraße
  Alsfeld“ findet Name und Ort zusammen. Bindestriche in der Eingabe führen
  nicht mehr zu einem FTS-Syntaxfehler.
- `PlaceSearchBar` sucht nahe `nearPosition` (Vorgabe: Kartenmitte), behält
  die Reihenfolge der Suche bei und zeigt „Typ · Ort · Entfernung“ statt
  Klasse und Zoom. Neue Texte `PlaceSearchTexts.near` und `decimalSeparator`.
- `GeocoderResult.searchRank` ersetzt die feste Typ-Rangfolge,
  `typePriority` gibt ihn weiter. Benannte Stellen ohne Einwohner
  (`locality`, Plätze, Felder) zählen wie Straßen.
- `GeocoderResult.isRegion` für Gebiete (Bundesland, Kanton, Kreis …);
  `PlaceSearchBar` nennt sie „Gebiet“ statt „Ort“ (`PlaceSearchTexts.region`).
  Gebiete tragen keinen Ortsbezug mehr.
- Suche auf dem Pi 4 mit DACH (5,3 Mio. Namen) unter 180 ms statt bis zu
  3,4 s: Typ und Rasterfeld stehen im Suchindex, kurze Eingaben nutzen den
  Präfix-Index. Das braucht eine Namensdatenbank mit der Spalte `cell`;
  ältere suchen weiter landesweit.

## 0.4.1

- Die mitgelieferten Vektorstyles beschriften jetzt: Sie lesen die Namen
  aus `name:latin` (Rückfall `name`). tilemaker schreibt Namen nur als
  `name:latin`, mit `{name}` erschien kein Orts-, Straßen- oder
  Gewässername.
- `id` und `metadata.version` der drei Styles sind erhöht, damit
  `vector_map_tiles` keine gecachten Kacheln vom alten Stand zeigt.

## 0.4.0

- `PlaceSearchBar`, `DownloadOverlay` und `StorageSettingsDialog` nehmen ihre
  Texte aus `PlaceSearchTexts`, `DownloadOverlayTexts` und
  `StorageSettingsTexts`. Die Vorgabe ist jetzt englisch (vorher deutsch); die
  bisherigen Texte liefern die Konstanten `.german`.
- `hintText` von `PlaceSearchBar` und `title` von `DownloadOverlay` sind
  optional und überschreiben den Wert aus den Texten.
- `GeocoderResult.typeLabel` und `MapDownloader.storageLocationName` sind
  englisch.

## 0.3.0

- `MapView.errorBuilder`: Fehler an Stelle der Karte selbst darstellen und
  anhand von `MapError.category` übersetzen. Neue Kategorie `noMapData`.
- `MapError.userMessage` ist jetzt englisch (vorher deutsch).
- `MapConfig.center` ist optional; ohne Angabe startet die Karte in der Mitte
  der Kacheln. `MapConfig.defaults` ist ortsneutral, `gpsTourFilePaths` ist
  standardmäßig leer. Das bisherige Verhalten liefert `MapConfig.hessen`.

## 0.2.0

Die Karte bezieht Routing, Position und Suche jetzt über Schnittstellen und
bringt keine eigene Bedienung mehr mit. Das bricht die API von 0.1.0.

- `RoutingProvider`, `PositionSource`, `PlaceSearch`: Der Gastgeber entscheidet,
  woher Route, Position und Suchtreffer kommen. `ValhallaRoutingService`,
  `GpsNmeaSimulatorService` und `OfflineGeocoder` sind mitgelieferte
  Umsetzungen. Log-Ausgaben gehen über `MapErrorHandler.sink`.
- `LocalMapController` hält Zustand und Befehle (Start/Ziel, Route, Zoom,
  Stil, Folgen). `MapView` zeichnet nur noch Kacheln und Ebenen; Suchfelder
  und Knöpfe legt der Gastgeber darüber.
- Navigationsmodus: `headingUp` dreht die Karte nach Kurs, `RouteTracker`
  liefert `RouteProgress` (Reststrecke, Restzeit, nächstes Manöver).
- `ValhallaRoutingService.routeAlongTrace`: aufgezeichnete Tour per
  Map-Matching als Route, auch wenn sie dieselbe Straße zurückfährt;
  `language` für die Anweisungen.
- Ortssuche mit `near`; der genaue Name steht vor Präfix-Treffern.
- `MapLayerStyle` für die Farben der Ebenen, mit `backgroundColor` gegen
  einen hellen Blitz vor dem ersten Kachelbild.

## 0.1.0

Erste Fassung, aus der Demo-App herausgelöst.
