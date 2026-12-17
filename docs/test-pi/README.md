# Test-Pi neu aufbauen (Vorlage: jeep-pi)

Was ein Raspberry Pi braucht, damit er als Test-Pi für local_map und CarNine
taugt, so wie `jeep-pi`. Stand: 16.11.2026, abgelesen auf jeep-pi
(Pi 4, 7,6 GB RAM, SSD über USB).

Neue Pakete oder Werkzeuge auf dem Test-Pi kommen **hier** in die Liste
„Nachträge“ unten, mit Datum und Grund.

## 1. Grundsystem

- **Raspberry Pi OS Lite 64 Bit** auf Basis Debian 13 „trixie“ (aarch64), mit dem
  Raspberry Pi Imager. Benutzer `pi`, SSH an, WLAN-Land DE.
- `pi` in den Gruppen `sudo render video input audio gpio i2c spi`
  (`sudo usermod -aG render,video,input pi`). `sudo` ohne Passwort, wie bei
  der Imager-Vorgabe.
- **Linger** für `pi`: `sudo loginctl enable-linger pi`. Dann gibt es
  `/run/user/1000` auch ohne Anmeldung, und der Embedder findet sein
  XDG_RUNTIME_DIR.

### `/boot/firmware/cmdline.txt`

Am Ende der einen Zeile ergänzen, wenn das Waveshare-Panel über den
Audio-Splitter hängt:

```
drm.edid_firmware=HDMI-A-1:edid/waveshare-7h-splitter-261013.bin
```

Die EDID-Dateien liegen in [`../edid/`](../edid/) und gehören nach
`/lib/firmware/edid/`. Welche wofür: [`../waveshare-1024x600-full-kms.md`](../waveshare-1024x600-full-kms.md).
Ein echtes 7C-Panel ohne Splitter braucht **keine** Vorgabe.

### `/boot/firmware/config.txt` (Abweichungen vom Standard)

```
dtoverlay=vc4-kms-v3d          # Full KMS, kein fkms
dtparam=i2c_arm=on
dtoverlay=i2c-rtc,ds3231       # Uhr (RTC)
dtoverlay=pwm-2chan,pin=18,func=2,pin2=19,func2=2
[pi4]
dtoverlay=uart5
```

## 2. Pakete

```sh
sudo apt-get update
# Laufzeit für Embedder, Karten-App und CarNine-Frontend
sudo apt-get install -y seatd fonts-dejavu-core adwaita-icon-theme \
    libsqlite3-0 libegl1 libgles2 libgbm1 libinput10 libxkbcommon0 \
    ffmpeg v4l-utils
# Test- und Messwerkzeuge
sudo apt-get install -y bc tcpdump jq curl zstd rsync python3 python3-venv \
    evtest libinput-tools drm-info kms++-utils strace gdb htop ncdu \
    i2c-tools gpiod sqlite3 spatialite-bin
# Valhalla selbst bauen (siehe 3.)
sudo apt-get install -y --no-install-recommends git cmake make pkg-config \
    g++ gcc ninja-build libtool autoconf automake libcurl4-openssl-dev \
    zlib1g-dev liblz4-dev libprotobuf-dev protobuf-compiler libgeos-dev \
    libgeos++-dev libluajit-5.1-dev libspatialite-dev libsqlite3-dev \
    libgeotiff-dev libzmq3-dev libczmq-dev libboost-dev
sudo systemctl enable --now seatd
```

- **seatd** ist Pflicht. Ohne ihn hängt `homescreen` beim Start über SSH ohne
  Fehlermeldung.
- **adwaita-icon-theme**: Ohne es ist der Mauszeiger unsichtbar
  (`[DrmCursor] no XCursor theme found`). Gestartet wird mit `-t Adwaita`.
- **fonts-dejavu-core**: Ohne es zeigt die Karte keine Beschriftung.
- **ffmpeg**: für die Rückfahrkamera (video_grabber) und Medien in CarNine.
- `carnine-voice` (Sprachausgabe) kommt aus dem CarNine-Paket, nicht aus Debian.

## 3. Valhalla 3.9.0

Mit [`werkzeuge/build_valhalla_on_pi.sh`](werkzeuge/build_valhalla_on_pi.sh)
nativ nach `/opt/valhalla` gebaut, mit prime_server, 3 Jobs. Dauert einige
Stunden.

- Daten: `~/valhalla-data/` mit `valhalla.json`, `valhalla_tiles.tar`
  (Symlink auf den aktuellen Stand, z. B. `valhalla_tiles-dach-261016.tar`),
  `admins.sqlite` und `timezones.sqlite` aus demselben Bau.
- Dienst: [`units/valhalla.service`](units/valhalla.service) nach
  `/etc/systemd/system/`, dann `sudo systemctl enable --now valhalla`.
  Er lauscht nur auf `127.0.0.1:8002` und läuft als `pi`.
- Valhalla 3.9.0 liest Kacheln aus 3.5.1 und aus 3.9.1, gemessen am
  10.11. und am 16.11.2026.
- `valhalla_build_extract` (liegt mit in `/opt/valhalla/bin`) baut ein tar mit
  `index.bin`. Ohne Index braucht Valhalla beim Start etwa 16 s statt 1,5 s
  (gemessen am 16.11.2026).

## 4. Kartendaten

- `~/.local/share/homescreen/offline_maps/` mit `germany.mbtiles` und
  `germany_names.db`. Beides sind Symlinks auf den aktiven Stand, auf jeep-pi
  `dach-261016.mbtiles` und `dach_names-261016.db`.
- Der Name `germany.mbtiles` ist fest, sagt aber nichts über den Inhalt.
  Vektor oder Raster prüft man mit `sqlite3`, siehe Skill `run-map-app`.

## 5. CarNine (Weg B: eigene Units statt Paket)

- Das Backend liegt unter `~/carnine-test/` (`bin/`, `var/`, `config.d/`), das
  Frontend als Bündel unter `~/carnine-frontend/`. Ein neues Frontend aus dem
  `.deb` packt man mit `dpkg-deb -x` aus und nimmt `opt/carnine/frontend/`.
  Der alte Ordner bleibt als `~/carnine-frontend.vor-<commit>` liegen, als
  Rückweg.
- Units: [`units/`](units/) nach `/etc/systemd/system/`, dann
  `sudo systemctl daemon-reload && sudo systemctl enable carnine-backend
  carnine-frontend carnine-ac3`.
- Die Karte für das Frontend kommt aus `CARNINE_MAP_TILES` in der Unit. Zum
  Probieren einer anderen Karte reicht ein Drop-in
  `/etc/systemd/system/carnine-frontend.service.d/<name>.conf` mit
  `Environment=CARNINE_MAP_TILES=…`. Zurück: Drop-in löschen,
  `daemon-reload`, nur das Frontend neu starten.
- **Lautstärke** an jeep-pi nicht hochdrehen: Dort hängt eine 160-W-Endstufe.

## 6. Eigene Werkzeuge (in `~` auf dem Pi)

| Datei | Wozu | Quelle |
|---|---|---|
| `~/drm_shot.py` | Bildschirmfoto vom DRM-Scanout: `sudo python3 ~/drm_shot.py aus.png /dev/dri/card0` | [`werkzeuge/drm_shot.py`](werkzeuge/drm_shot.py) |
| `~/demo/touchplay` | Touch-Gesten per uinput (tap, swipe, pinch), z. B. `printf 'tap 974 237\n' \| sudo ~/demo/touchplay`. Ein Prozess je Ablauf, Panel 1024×600 | [`werkzeuge/touchplay.c`](werkzeuge/touchplay.c), statisch bauen: `aarch64-linux-gnu-gcc -O2 -Wall -static -o touchplay touchplay.c` |
| `~/build_valhalla_on_pi.sh` | Valhalla bauen (siehe 3.) | [`werkzeuge/build_valhalla_on_pi.sh`](werkzeuge/build_valhalla_on_pi.sh) |

- touchplay braucht `sudo`, weil `/dev/uinput` root gehört.
- Das Paket-Frontend von CarNine hat kein MCP. Bedient wird es mit touchplay,
  Bilder kommen von drm_shot.
- Die Demo-App aus diesem Repo hat MCP, wenn sie mit
  `-D BUILD_ACCESSIBILITY=ON -D BUILD_MCP=ON` gebaut und mit `--enable-mcp`
  gestartet wird.

## Nachträge

| Datum | Was | Warum |
|---|---|---|
| 16.11.2026 | `bc`, `tcpdump` | `bc` für Zeitrechnung in Messskripten; `tcpdump` fehlte beim Verkehrs-Gerätetest am 15.11. (Ersatz war `ss -tnp` alle 0,2 s) |
| 16.11.2026 | `sqlite3` (Kommandozeile) | MBTiles-Metadaten auf dem Pi prüfen (`format`, `bounds`); fehlte am 15.11. |
| 04.12.2026 | `heaptrack` | Speicherleck des Frontends mit MapLibre eingrenzen (wächst ~1,2 GB in 8 h, Demo nicht) |
| 04.12.2026 | `gdb` (steht in der Liste oben, fehlte auf jeep-pi) | `malloc_stats` im laufenden Frontend, `heaptrack -p` |
| 16.11.2026 | EDID `waveshare-7h-splitter-261013.bin` ins Repo übernommen | lag bisher nur auf jeep-pi unter `/lib/firmware/edid/` |
| 23.11.2026 | `bluez-alsa-utils`, `libasound2-plugin-bluez`; `bluealsa-aplay.service` maskiert; Drop-in `/etc/systemd/system/bluealsa.service.d/10-carnine-test.conf` (nur `-p a2dp-sink`); Bluetooth per rfkill entsperrt; A55 gekoppelt | Vorab-Test „Musik vom Handy“ (A2DP + AVRCP). Bleibt stehen (Michael 23.11. 09:22). Rückweg: Pakete purgen, Drop-in und Maske weg, `bluetoothctl remove`, `rfkill block bluetooth` |
| 27.11.2026 | `rtl-sdr` 2.0.2 (`rtl_test`); venv `~/fnb58-venv` mit `bleak`, `~/fnb58_ble_log.py` | USB-Strommessung mit FNB58 (DAB-Stick unter Last, FNB58 per Bluetooth mitschreiben). Die vorübergehende Boot-Unit `fnb58-boot.service` ist schon wieder entfernt. Rückweg: `apt purge rtl-sdr librtlsdr2`, `rm -r ~/fnb58-venv ~/fnb58_ble_log.py ~/fnb58-*.csv` |
| 01.12.2026 | venv `~/fnb58-venv` und Messdateien entfernt (gesichert auf dem Share `anhaenge/usb-strom/fnb58-2026-11-27/`) | Messung fertig, FNB58 abgezogen. `rtl-sdr` bleibt |
| 01.12.2026 | `libgbm-dev`, `libdrm-dev`, `libglib2.0-dev`; Ordner `~/maplibre-probe` (MapLibre-Native-Bibliotheken, Glyphen, Messskripte) | MapLibre-Probe Stufe 2: Platform-View-Plugin direkt auf dem Pi bauen. Rückweg: `apt purge libgbm-dev libdrm-dev libglib2.0-dev`, `rm -r ~/maplibre-probe` |
| 01.12.2026 | `libegl-dev`, `libgles-dev` | MapLibre-Probe: EGLImage-Weg des Platform-View-Plugins auf dem Pi bauen. Rückweg: `apt purge libegl-dev libgles-dev` |
| 11.12.2026 | `smartmontools` (`smartctl`; der Dienst `smartd` hat sich dabei selbst eingeschaltet) | Zustand der NVMe-SSD hinter dem RTL9210-Gehäuse nach hartem Ausschalten prüfen: `sudo smartctl -H -A -d sntrealtek /dev/sda`. Rückweg: `apt purge smartmontools` |
| 11.12.2026 | `/etc/cloud/cloud-init.disabled` angelegt (Michael im Fenster) | cloud-init aus dem Imager-Image lief bei jedem Start mit und meldete „Failed to start NetworkManager-wait-online“, wenn das Netz fehlte. Rückweg: Datei löschen |
| 11.12.2026 | `rpi-connect-lite` entfernt (`apt purge`, Michael 0819) | Cloud-Fernzugang aus dem Raspberry-Pi-Image, war schon deaktiviert, wird nicht gebraucht. Rückweg: `apt install rpi-connect-lite` |
| 13.12.2026 | `/etc/systemd/journald.conf.d/90-carnine-persistent.conf` (`Storage=persistent`, `SystemMaxUse=200M`) | Raspberry Pi OS hält das Journal ab Werk nur im RAM (`40-rpi-volatile-storage.conf`). Nach einem missglückten Start (11.12., 13.12.) war deshalb nichts nachzulesen. Nachlesen mit `journalctl --list-boots`, `journalctl -b -1`. Rückweg: Datei löschen, `systemctl restart systemd-journald`, `rm -r /var/log/journal/*` |
| 13.12.2026 | `libfaad-dev`, `libfftw3-dev`, `libmp3lame-dev`, `libmpg123-dev`, `librtlsdr-dev`, `xxd`; `~/welle-src` (welle.io v2.7, nur `welle-cli` gebaut: `build/welle-cli`) | DAB-Empfangstest mit Bias-Tee und Aktivantenne (7B hr, SNR 13 dB, hr TPEG im Ensemble). Ohne Ton: `welle-cli -c 7B -g -1 -w 7979 -C 1 -T`, dann `curl localhost:7979/mux.json`. Rückweg: `apt purge` der Pakete, `rm -r ~/welle-src` |
| 17.12.2026 | `systemctl enable bluealsa` (Michael 1015); Backend-Konfiguration `[bluetooth] name = "carnine-jeep"` in `~/carnine-test/config.toml` | bluealsa war seit dem Bluetooth-Test vom 23.11. nicht eingeschaltet. Ohne ihn trennt sich ein gekoppeltes Handy nach wenigen Sekunden, weil es keinen A2DP-Kanal gibt; das Log zeigte nur „phone connected/disconnected“ (Warnung kommt mit carnine2#351). Im Image richtet `carnine-bluetooth.sh` das ein. Der Name: carnine-pc heißt „carnine“ und steht daneben, das Handy erwischte das falsche Gerät. Rückweg: `systemctl disable --now bluealsa`; Abschnitt `[bluetooth]` aus der Konfiguration löschen (Sicherung `config.toml.vor-bt-name`), Backend neu starten |
