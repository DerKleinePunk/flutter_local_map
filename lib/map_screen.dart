import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:local_map/local_map.dart';

import 'route_format.dart';

/// Die Karte mit der Bedienung dieser Demo-App.
///
/// Hier entsteht, was ein Gastgeber der Karte selbst mitbringt: Suche,
/// Routing, Positionsquelle und die Knöpfe darüber. Die Karte selbst
/// ([MapView]) kennt davon nur den [LocalMapController].
class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    required this.mbtilesPath,
    required this.config,
    this.mapController,
  });

  final String? mbtilesPath;
  final MapConfig config;

  /// Nur für den Messlauf, der die Kamera von außen fährt.
  final MapController? mapController;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final OfflineGeocoder _geocoder = OfflineGeocoder();
  final GpsNmeaSimulatorService _gpsSimulator = GpsNmeaSimulatorService();
  late final ValhallaRoutingService _routing;
  late final LocalMapController _map;

  /// Staus und Sperrungen der Autobahn GmbH. Braucht Netz; ohne bleibt die
  /// Route einfach ohne Verkehr.
  final AutobahnTrafficService _traffic = AutobahnTrafficService();

  /// Dazu wahlweise eine DATEX-II-Quelle aus der Umgebung
  /// ([datex2FromEnvironment]), etwa MobiData BW oder ein Mobilithek-Abo.
  final Datex2TrafficService? _datex2 = datex2FromEnvironment(
    Platform.environment,
  );

  bool _geocoderReady = false;
  bool _matchingTour = false;
  int _gpsLoadedFixes = 0;
  String? _gpsSimMessage;

  /// Nur fuer den Messlauf `LOCAL_MAP_BENCH=remount`: die Karte wird
  /// abwechselnd aus- und wieder eingehaengt, der Controller bleibt - so
  /// wie in Carnine2 beim Wechsel zwischen Karte und anderen Seiten.
  bool _mapShown = true;

  @override
  void initState() {
    super.initState();
    final bench = Platform.environment['LOCAL_MAP_BENCH'] ?? '';
    if (bench.startsWith('drive-gps')) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startBenchDrive());
    }
    if (bench.startsWith('remount')) {
      _runRemountBench(exitWhenDone: bench.endsWith('exit'));
    }
    _routing = ValhallaRoutingService(baseUri: widget.config.valhallaBaseUri);
    _map = LocalMapController(
      routingProvider: _routing,
      trafficProvider: _datex2 == null
          ? _traffic
          : CombinedTrafficProvider([_traffic, _datex2]),
      reverseGeocoder: _geocoder,
      positionSource: _gpsSimulator,
      mapController: widget.mapController,
    );
    _map.checkRoutingAvailability();
    _initializeGeocoder();
  }

  @override
  void dispose() {
    _map.dispose();
    _traffic.close();
    _datex2?.close();
    _gpsSimulator.dispose();
    _geocoder.close();
    super.dispose();
  }

  /// Die Namensdatenbank liegt neben den Kacheln:
  /// `germany.mbtiles` -> `germany_names.db`.
  Future<void> _initializeGeocoder() async {
    final namesDbPath = widget.mbtilesPath?.replaceAll('.mbtiles', '_names.db');
    if (namesDbPath == null || !File(namesDbPath).existsSync()) {
      MapErrorHandler.logInfo(
        'Keine Namensdatenbank, Suche aus',
        context: '$namesDbPath',
      );
      return;
    }
    final ok = await _geocoder.initialize(namesDbPath);
    if (mounted) {
      setState(() => _geocoderReady = ok);
    }
  }

  /// Fuer den Fahr-Messlauf mit echten Fixen (LOCAL_MAP_BENCH=drive-gps*):
  /// Tour laden, beschleunigt abspielen, Navigationsmodus an, Zoom setzen.
  Future<void> _startBenchDrive() async {
    final speed =
        double.tryParse(Platform.environment['LOCAL_MAP_BENCH_SPEED'] ?? '') ??
        20;
    final zoom =
        double.tryParse(Platform.environment['LOCAL_MAP_BENCH_ZOOM'] ?? '') ??
        16;
    _gpsLoadedFixes = await _gpsSimulator.loadDefaultTourFile(
      candidatePaths: widget.config.gpsTourFilePaths,
    );
    _map.followPosition = true;
    _map.headingUp = true;
    _gpsSimulator.start(loop: false, speedFactor: speed);
    final first = _gpsSimulator.loadedFixes.first.position;
    // Die Kamera ist erst nach dem ersten FlutterMap-Frame bereit.
    for (var i = 0; i < 50; i++) {
      try {
        _map.mapController.move(first, zoom);
        break;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    if (mounted) setState(() {});
  }

  /// Haengt die Karte LOCAL_MAP_BENCH_CYCLES-mal (Vorgabe 30) aus und wieder
  /// ein, je LOCAL_MAP_BENCH_PERIOD_S Sekunden (Vorgabe 8) sichtbar und
  /// halb so lange weg, und schreibt nach jedem Aushaengen den RSS ins Log.
  /// Mit LOCAL_MAP_BENCH_ROUTE=tour liegt dabei die Demo-Tour als Route,
  /// mit LOCAL_MAP_BENCH_DRIVE=1 faehrt sie dabei.
  /// Waechst er von Runde zu Runde, bleibt beim Abbau der Karte etwas liegen.
  Future<void> _runRemountBench({required bool exitWhenDone}) async {
    final cycles =
        int.tryParse(Platform.environment['LOCAL_MAP_BENCH_CYCLES'] ?? '') ??
        30;
    final period = Duration(
      seconds:
          int.tryParse(
            Platform.environment['LOCAL_MAP_BENCH_PERIOD_S'] ?? '',
          ) ??
          8,
    );
    int rssMb() => ProcessInfo.currentRss >> 20;
    // LOCAL_MAP_BENCH_ROUTE=tour: die Demo-Tour vorher als Route zeigen, so
    // wie in Carnine2 eine Route über die Seitenwechsel hinweg liegt.
    if (Platform.environment['LOCAL_MAP_BENCH_ROUTE'] == 'tour') {
      _gpsLoadedFixes = await _gpsSimulator.loadDefaultTourFile(
        candidatePaths: widget.config.gpsTourFilePaths,
      );
      await _showTourAsRoute();
      debugPrint(
        '[remount] Route aus der Tour: ${_map.routePoints.length} Punkte',
      );
    }
    // LOCAL_MAP_BENCH_DRIVE=1: dabei faehrt die Tour, die Karte folgt - nach
    // jedem Einhaengen steht das Fahrzeug woanders (wie Carnine2 im Auto).
    if (Platform.environment['LOCAL_MAP_BENCH_DRIVE'] == '1') {
      if (_gpsLoadedFixes == 0) {
        _gpsLoadedFixes = await _gpsSimulator.loadDefaultTourFile(
          candidatePaths: widget.config.gpsTourFilePaths,
        );
      }
      _map.followPosition = true;
      _map.headingUp = true;
      _gpsSimulator.start(loop: true);
      debugPrint('[remount] Fahrt: Tour mit $_gpsLoadedFixes Fixen');
    }
    debugPrint('[remount] Start, $cycles Runden, RSS ${rssMb()} MB');
    for (var i = 1; i <= cycles; i++) {
      await Future<void>.delayed(period);
      if (!mounted) return;
      final shown = rssMb();
      setState(() => _mapShown = false);
      await Future<void>.delayed(period ~/ 2);
      debugPrint(
        '[remount] Runde $i: mit Karte $shown MB, ohne Karte ${rssMb()} MB',
      );
      if (!mounted) return;
      setState(() => _mapShown = true);
    }
    await Future<void>.delayed(period);
    debugPrint('[remount] Ende, RSS ${rssMb()} MB');
    if (exitWhenDone) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      exit(0);
    }
  }

  Future<void> _toggleGpsSimulation() async {
    if (_gpsSimulator.isRunning) {
      _gpsSimulator.stop();
      setState(() {});
      return;
    }

    try {
      if (!_gpsSimulator.hasData) {
        _gpsLoadedFixes = await _gpsSimulator.loadDefaultTourFile(
          candidatePaths: widget.config.gpsTourFilePaths,
        );
      }
      _gpsSimulator.start(loop: true);
      _gpsSimMessage = null;
    } catch (e) {
      _gpsSimMessage = e.toString();
    }
    if (mounted) setState(() {});
  }

  /// Legt die geladene Tour per Map-Matching auf die Straßen und zeigt sie
  /// als Route. Damit passen Route und Abbiegehinweise genau zu dem, was der
  /// Simulator abfährt - eine selbst berechnete Route zum selben Ziel nähme
  /// oft einen anderen Weg.
  Future<void> _showTourAsRoute() async {
    final fixes = _gpsSimulator.loadedFixes;
    if (fixes.length < 2 || _matchingTour) return;
    setState(() => _matchingTour = true);
    try {
      final route = await _routing.routeAlongTrace(
        fixes.map((f) => f.position).toList(),
      );
      _map.setRoute(route);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Tour als Route: $e')));
      }
    } finally {
      if (mounted) setState(() => _matchingTour = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      // expand, damit die Karte die volle Flaeche bekommt: ein Stack misst
      // sich sonst an seinem nicht positionierten Kind, und FlutterMap wuerde
      // unter losen Vorgaben nicht mehr fuellen.
      fit: StackFit.expand,
      children: [
        if (_mapShown)
          MapView(
            mbtilesPath: widget.mbtilesPath,
            config: widget.config,
            controller: _map,
          )
        else
          const ColoredBox(color: Colors.black),
        // Bedienelemente liegen bewusst ueber der Karte und nicht in ihr.
        // Als Kartenebenen konkurrierte ein Tipp mit der Gestenerkennung der
        // Karte: auf einem Touchscreen wackelt der Finger immer ein paar
        // Pixel, die Skaliergeste gewinnt, und der Knopf bekommt nichts ab.
        ListenableBuilder(
          listenable: _map,
          builder: (context, _) =>
              Stack(fit: StackFit.expand, children: _buildControls(context)),
        ),
      ],
    );
  }

  List<Widget> _buildControls(BuildContext context) {
    return [
      if (_geocoderReady)
        Positioned(
          top: 12,
          left: 200,
          right: 200,
          child: Column(
            children: [
              PlaceSearchBar(
                mapController: _map.mapController,
                geocoder: _geocoder,
                hintText: 'Start suchen...',
                texts: PlaceSearchTexts.german,
                prefixIcon: Icons.trip_origin,
                moveToResult: (_, result) => _map.showPlace(result),
                nearPosition: () => _map.position?.position,
                onClearSearch: () => _map.setStart(null),
                onPlaceSelected: _map.setStart,
              ),
              PlaceSearchBar(
                mapController: _map.mapController,
                geocoder: _geocoder,
                hintText: 'Ziel suchen...',
                texts: PlaceSearchTexts.german,
                prefixIcon: Icons.flag,
                moveToResult: (_, result) => _map.showPlace(result),
                nearPosition: () => _map.position?.position,
                onClearSearch: () => _map.setDestination(null),
                onPlaceSelected: _map.setDestination,
              ),
            ],
          ),
        ),
      Positioned(
        top: 112,
        left: 12,
        child: IgnorePointer(child: _buildRoutingBadge(context)),
      ),
      Positioned(
        top: 12,
        left: 12,
        child: IgnorePointer(child: _ZoomBadge(zoom: _map.zoom)),
      ),
      Positioned(
        top: 12,
        right: 12,
        child: IgnorePointer(
          child: _Badge(
            icon: _map.isVectorMode ? Icons.layers : Icons.grid_on,
            label: _map.isVectorMode
                ? 'Vektor MBTiles (PBF)'
                : 'Raster MBTiles',
            tone: _map.isVectorMode ? _Tone.tertiary : _Tone.primary,
          ),
        ),
      ),
      if (_map.isVectorMode)
        Positioned(
          top: 48,
          right: 12,
          child: _Badge(
            icon: Icons.palette_outlined,
            label: _map.activeStyleName ?? 'Fallback',
            tone: _Tone.secondary,
            onTap: _map.cycleVectorStyle,
          ),
        ),
      Positioned(top: 84, right: 12, child: _buildGpsSimulatorChip(context)),
      if (_gpsSimulator.hasData)
        Positioned(
          top: 120,
          right: 12,
          child: _Badge(
            icon: _matchingTour ? Icons.sync : Icons.alt_route,
            label: _matchingTour
                ? 'Tour wird abgeglichen...'
                : 'Tour als Route',
            tone: _Tone.secondary,
            onTap: _matchingTour ? null : _showTourAsRoute,
          ),
        ),
      Positioned(
        bottom: 16,
        right: 12,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildNavigationButtons(context),
            const SizedBox(height: 12),
            _buildZoomButtons(context),
          ],
        ),
      ),
      if (_map.progress?.nextManeuver != null)
        Positioned(
          bottom: 16,
          left: 200,
          right: 200,
          child: _ManeuverCard(
            progress: _map.progress!,
            trafficDelaySeconds: _map.trafficDelaySeconds,
            nextJam: _map.routeTraffic?.nextSpan(_map.progress!.traveledMeters),
          ),
        )
      else if (_map.route == null && _map.locationName != null)
        Positioned(
          bottom: 16,
          left: 200,
          right: 200,
          child: IgnorePointer(
            child: _LocationCard(location: _map.locationName!),
          ),
        ),
    ];
  }

  /// Folgen und Ausrichtung - die beiden Schalter des Navigationsmodus.
  Widget _buildNavigationButtons(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ZoomButton(
            icon: _map.followPosition
                ? Icons.my_location
                : Icons.location_searching,
            tooltip: _map.followPosition ? 'Folgt der Position' : 'Folgen',
            onPressed: _map.position == null
                ? null
                : () => _map.followPosition = !_map.followPosition,
          ),
          Divider(height: 1, thickness: 1, color: colorScheme.outlineVariant),
          _ZoomButton(
            icon: _map.headingUp ? Icons.navigation : Icons.explore,
            tooltip: _map.headingUp ? 'Fahrtrichtung oben' : 'Norden oben',
            onPressed: () => _map.headingUp = !_map.headingUp,
          ),
        ],
      ),
    );
  }

  Widget _buildRoutingBadge(BuildContext context) {
    final route = _map.route;
    if (_map.isRerouting) {
      return const _Badge(
        icon: Icons.sync,
        label: 'Route wird neu berechnet...',
        tone: _Tone.tertiary,
      );
    }
    if (_map.offRoute) {
      final rerouteError = _map.rerouteError;
      return _Badge(
        icon: Icons.wrong_location,
        label: rerouteError == null
            ? 'Route verlassen'
            : 'Route verlassen - $rerouteError',
        tone: _Tone.error,
      );
    }
    if (_map.isRouting) {
      return const _Badge(
        icon: Icons.sync,
        label: 'Route wird berechnet...',
        tone: _Tone.tertiary,
      );
    }
    if (route != null) {
      return _Badge(
        icon: Icons.route,
        label:
            '${formatDistance(route.distanceMeters)} • '
            '${formatDuration(route.durationSeconds + _map.trafficDelaySeconds)}'
            '${_map.trafficDelaySeconds >= 60 ? ' (+${formatDuration(_map.trafficDelaySeconds)} Stau)' : ''}'
            '${_map.rerouteCount > 0 ? ' • neu berechnet ${_map.rerouteCount}x' : ''}',
        tone: _Tone.primary,
      );
    }
    final error = _map.routingError;
    if (error != null) {
      return _Badge(
        icon: Icons.warning_amber_rounded,
        label: error,
        tone: _Tone.error,
      );
    }
    return switch (_map.routingAvailable) {
      true => const _Badge(
        icon: Icons.route,
        label: 'Routing bereit',
        tone: _Tone.secondary,
      ),
      false => _Badge(
        icon: Icons.cloud_off,
        label: 'Valhalla nicht erreichbar (${_routing.baseUri.authority})',
        tone: _Tone.error,
      ),
      null => const SizedBox.shrink(),
    };
  }

  Widget _buildGpsSimulatorChip(BuildContext context) {
    final isRunning = _gpsSimulator.isRunning;
    final label = _gpsLoadedFixes > 0
        ? 'GPS Sim ${isRunning ? 'an' : 'aus'} ($_gpsLoadedFixes)'
        : (_gpsSimMessage ?? 'GPS Sim laden');
    return _Badge(
      icon: isRunning ? Icons.stop_circle_outlined : Icons.play_circle,
      label: label,
      tone: isRunning ? _Tone.primary : _Tone.secondary,
      onTap: _toggleGpsSimulation,
      trailing: GestureDetector(
        onTap: () => _map.followPosition = !_map.followPosition,
        child: Icon(
          _map.followPosition ? Icons.my_location : Icons.location_disabled,
          size: 14,
        ),
      ),
    );
  }

  /// Zoomknoepfe fuer die Bedienung mit dem Finger.
  ///
  /// Auf einem kleinen Fahrzeugdisplay ist die Kneifgeste unpraktisch - sie
  /// braucht zwei Finger und eine ruhige Hand. Die Knoepfe sind 56 px gross,
  /// damit sie mit dem Daumen sicher zu treffen sind.
  Widget _buildZoomButtons(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return ValueListenableBuilder<double>(
      valueListenable: _map.zoom,
      builder: (context, zoom, _) {
        return Material(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ZoomButton(
                icon: Icons.add,
                tooltip: 'Hineinzoomen',
                // Am Anschlag abgeschaltet, damit der Knopf nicht wirkungslos
                // gedrueckt wird.
                onPressed: zoom < _map.maxZoom ? _map.zoomIn : null,
              ),
              Divider(
                height: 1,
                thickness: 1,
                color: colorScheme.outlineVariant,
              ),
              _ZoomButton(
                icon: Icons.remove,
                tooltip: 'Herauszoomen',
                onPressed: zoom > _map.minZoom ? _map.zoomOut : null,
              ),
            ],
          ),
        );
      },
    );
  }
}

enum _Tone { primary, secondary, tertiary, error }

/// Kleine Pille mit Symbol und Text, wahlweise antippbar.
class _Badge extends StatelessWidget {
  const _Badge({
    required this.icon,
    required this.label,
    required this.tone,
    this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final _Tone tone;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (tone) {
      _Tone.primary => (
        colorScheme.primaryContainer,
        colorScheme.onPrimaryContainer,
      ),
      _Tone.secondary => (
        colorScheme.secondaryContainer,
        colorScheme.onSecondaryContainer,
      ),
      _Tone.tertiary => (
        colorScheme.tertiaryContainer,
        colorScheme.onTertiaryContainer,
      ),
      _Tone.error => (colorScheme.errorContainer, colorScheme.onErrorContainer),
    };

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: IconTheme.merge(
        data: IconThemeData(color: fg),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
      ),
    );

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

class _ZoomBadge extends StatelessWidget {
  const _ZoomBadge({required this.zoom});

  final ValueListenable<double> zoom;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<double>(
      valueListenable: zoom,
      builder: (context, value, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.zoom_in,
                size: 14,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                'Zoom ${value.toStringAsFixed(1)}',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Nächstes Manöver mit Entfernung, darunter Restweg, Restzeit und
/// Ankunftszeit. Kurz vor einem Manöver mit Spurangabe stehen die Spuren
/// darüber.
class _ManeuverCard extends StatelessWidget {
  const _ManeuverCard({
    required this.progress,
    this.trafficDelaySeconds = 0,
    this.nextJam,
  });

  final RouteProgress progress;

  /// Zeitverlust durch Staus voraus, geht in Restzeit und Ankunft ein.
  final int trafficDelaySeconds;

  /// Der nächste Stau oder die nächste Sperrung auf der Route.
  final RouteTrafficSpan? nextJam;

  /// Ab dieser Entfernung zum Manöver zeigt die Karte die Spuren - etwa
  /// so weit vorher, wie auf der Autobahn die ersten Wegweiser stehen.
  static const double lanesFromMeters = 2000;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final maneuver = progress.nextManeuver!;
    final toNext = progress.distanceToNextManeuverMeters ?? 0;
    final showLanes = maneuver.lanes.isNotEmpty && toNext <= lanesFromMeters;

    return Material(
      color: colorScheme.surface.withValues(alpha: 0.95),
      elevation: 4,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showLanes) ...[
              LaneGuidance(lanes: maneuver.lanes),
              const SizedBox(height: 8),
            ],
            _row(theme, colorScheme, maneuver, toNext),
          ],
        ),
      ),
    );
  }

  Widget _row(
    ThemeData theme,
    ColorScheme colorScheme,
    RoutingManeuver maneuver,
    double toNext,
  ) {
    return Row(
      children: [
        Text(
          formatDistance(toNext),
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: colorScheme.primary,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                maneuver.instruction,
                style: theme.textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                'noch ${formatDistance(progress.remainingMeters)} • '
                '${formatDuration(progress.remainingSeconds + trafficDelaySeconds)} • '
                '${formatArrival(progress.remainingSeconds + trafficDelaySeconds)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  // Ab 15 min Verlust rot, ab 1 min gelb - wie die Linie.
                  color: trafficDelaySeconds >= 15 * 60
                      ? const Color(0xFFD32F2F)
                      : trafficDelaySeconds >= 60
                      ? const Color(0xFFB08800)
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              if (nextJam != null)
                Text(
                  formatTrafficSpan(
                    nextJam!,
                    traveledMeters: progress.traveledMeters,
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: const MapLayerStyle().trafficColor(
                      nextJam!.severity,
                    ),
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Wo man gerade ist, solange keine Zielführung läuft.
class _LocationCard extends StatelessWidget {
  const _LocationCard({required this.location});

  final LocationName location;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final place = [?location.locality, ?location.district].join(' – ');
    final title = location.street ?? place;

    return Material(
      color: colorScheme.surface.withValues(alpha: 0.95),
      elevation: 4,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.place, color: colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (location.street != null && place.isNotEmpty)
                    Text(
                      place,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZoomButton extends StatelessWidget {
  const _ZoomButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          width: 56,
          height: 56,
          child: Icon(
            icon,
            size: 28,
            color: enabled
                ? colorScheme.onSurface
                : colorScheme.onSurface.withValues(alpha: 0.3),
          ),
        ),
      ),
    );
  }
}

/// Eine DATEX-II-Quelle aus Umgebungsvariablen, `null` ohne
/// `LOCAL_MAP_DATEX2_URL`.
///
/// - `LOCAL_MAP_DATEX2_URL`: Adresse, z. B.
///   `https://api.mobidata-bw.de/datasets/traffic/incidents/incidents_lmsbw.datex2.xml`
///   oder die eines Mobilithek-Abos.
/// - `LOCAL_MAP_DATEX2_NAME`: Name im Protokoll (Vorgabe `DATEX II`).
/// - `LOCAL_MAP_DATEX2_P12`, `LOCAL_MAP_DATEX2_P12_PASSWORD`:
///   Maschinenzertifikat der Mobilithek als `.p12` und dessen Kennwort.
///
/// Ein falsches Zertifikat oder Kennwort lässt die Quelle weg und sagt es
/// im Protokoll, statt die App anzuhalten.
Datex2TrafficService? datex2FromEnvironment(Map<String, String> env) {
  final url = env['LOCAL_MAP_DATEX2_URL'] ?? '';
  if (url.isEmpty) return null;
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme) {
    debugPrint('[verkehr] LOCAL_MAP_DATEX2_URL ungültig: $url');
    return null;
  }
  final name = env['LOCAL_MAP_DATEX2_NAME'] ?? 'DATEX II';
  final p12 = env['LOCAL_MAP_DATEX2_P12'] ?? '';
  if (p12.isEmpty) return Datex2TrafficService(uri: uri, name: name);
  try {
    return Datex2TrafficService.withClientCertificate(
      uri: uri,
      name: name,
      pkcs12: File(p12).readAsBytesSync(),
      password: env['LOCAL_MAP_DATEX2_P12_PASSWORD'],
    );
  } catch (e) {
    debugPrint('[verkehr] Zertifikat $p12 nicht nutzbar: $e');
    return null;
  }
}
