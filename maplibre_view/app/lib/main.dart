// Probe-App: MapLibre Native als Platform View (libmaplibre_view.so).
//
// Zeigt die Karte im Vollbild, Gesten (verschieben, zoomen) gehen per FFI an
// MapLibre. Oben: Bilder/s (an die Shell übergeben / angezeigt) und Speicher.
// Knöpfe: Zoom, Probefahrt durch Frankfurt (wie die Kamerafahrten in
// scripts/maplibre_probe/probe_ring.py).
//
// MLV_STYLE (Umgebung) oder --dart-define=STYLE=... gibt den Stil vor.

import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

const String viewType = 'local_map/maplibre';
const String defaultStyle = String.fromEnvironment(
  'STYLE',
  defaultValue: 'file:///home/pi/maplibre-probe/nav.json',
);

class MlvApi {
  MlvApi._(ffi.DynamicLibrary lib)
    : register = lib.lookupFunction<ffi.Int32 Function(), int Function()>(
        'mlv_register',
      ),
      camera = lib
          .lookupFunction<
            ffi.Int32 Function(
              ffi.Int32,
              ffi.Double,
              ffi.Double,
              ffi.Double,
              ffi.Double,
              ffi.Double,
              ffi.Double,
            ),
            int Function(int, double, double, double, double, double, double)
          >('mlv_camera'),
      gesture = lib
          .lookupFunction<
            ffi.Int32 Function(
              ffi.Int32,
              ffi.Int32,
              ffi.Double,
              ffi.Double,
              ffi.Double,
              ffi.Double,
              ffi.Double,
            ),
            int Function(int, int, double, double, double, double, double)
          >('mlv_gesture'),
      _stats = lib
          .lookupFunction<
            ffi.Int32 Function(ffi.Int32, ffi.Pointer<ffi.Uint64>),
            int Function(int, ffi.Pointer<ffi.Uint64>)
          >('mlv_stats');

  static MlvApi? open() {
    for (final p in [
      ?Platform.environment['MLV_LIBRARY'],
      'libmaplibre_view.so',
      'lib/libmaplibre_view.so',
    ]) {
      try {
        return MlvApi._(ffi.DynamicLibrary.open(p));
      } on ArgumentError catch (e) {
        debugPrint('[maplibre_view] $p: $e');
      }
    }
    return null;
  }

  final int Function() register;
  final int Function(int, double, double, double, double, double, double)
  camera;
  final int Function(int, int, double, double, double, double, double) gesture;
  final int Function(int, ffi.Pointer<ffi.Uint64>) _stats;
  final ffi.Pointer<ffi.Uint64> _buf = _alloc();

  static ffi.Pointer<ffi.Uint64> _alloc() {
    final lib = ffi.DynamicLibrary.process();
    final malloc = lib
        .lookupFunction<
          ffi.Pointer<ffi.Void> Function(ffi.Size),
          ffi.Pointer<ffi.Void> Function(int)
        >('malloc');
    return malloc(4 * 8).cast<ffi.Uint64>();
  }

  /// [demanded, submitted, presented, errors] or null.
  List<int>? stats(int id) {
    if (_stats(id, _buf) != 0) return null;
    return [_buf[0], _buf[1], _buf[2], _buf[3]];
  }
}

void main() {
  runApp(const ProbeApp());
}

class ProbeApp extends StatelessWidget {
  const ProbeApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(),
    home: const ProbePage(),
  );
}

class ProbePage extends StatefulWidget {
  const ProbePage({super.key});

  @override
  State<ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<ProbePage> {
  final MlvApi? api = MlvApi.open();
  int? viewId;
  Timer? timer;
  List<int>? last;
  String line = 'warte auf Karte';
  double zoom = 14;
  Offset? lastFocal;
  double lastScale = 1;

  @override
  void initState() {
    super.initState();
    api?.register();
    timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    if (Platform.environment['MLV_AUTODRIVE'] == '1') {
      Future<void>.delayed(const Duration(seconds: 8), () async {
        for (var i = 0; i < 2; i++) {
          await drive();
        }
      });
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  int rssMb() {
    try {
      final s = File('/proc/self/status').readAsStringSync();
      final m = RegExp(r'VmRSS:\s+(\d+)').firstMatch(s);
      return m == null ? -1 : int.parse(m.group(1)!) ~/ 1024;
    } on Object {
      return -1;
    }
  }

  void tick() {
    final id = viewId;
    if (api == null || id == null) return;
    final s = api!.stats(id);
    if (s == null) return;
    final p = last;
    last = s;
    if (p == null) return;
    final text =
        'übergeben ${s[1] - p[1]}/s  angezeigt ${s[2] - p[2]}/s  '
        'Fehler ${s[3]}  RSS ${rssMb()} MB';
    stderr.writeln('[probe] $text');
    setState(() => line = text);
  }

  void cam(double lat, double lon, double z, {double ms = 0}) {
    final id = viewId;
    if (id == null) return;
    zoom = z;
    api?.camera(id, lat, lon, z, double.nan, double.nan, ms);
  }

  Future<void> drive() async {
    // Wie probe_ring.py: Frankfurt z14 nach Osten, z16 nach Norden, Hessen z8.
    final rides = [
      (50.1109, 8.6821, 50.1109, 8.7621, 14.0),
      (50.1109, 8.6821, 50.1209, 8.6821, 16.0),
      (50.60, 9.00, 50.60, 10.0, 8.0),
    ];
    for (final r in rides) {
      cam(r.$1, r.$2, r.$5);
      await Future<void>.delayed(const Duration(seconds: 3));
      stderr.writeln('[probe] Fahrt z${r.$5} start');
      cam(r.$3, r.$4, r.$5, ms: 6000);
      await Future<void>.delayed(const Duration(milliseconds: 6500));
    }
    stderr.writeln('[probe] Fahrten fertig');
  }

  @override
  Widget build(BuildContext context) {
    if (api == null) {
      return const Scaffold(
        body: Center(child: Text('libmaplibre_view.so nicht geladen')),
      );
    }
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (d) {
                lastFocal = d.localFocalPoint;
                lastScale = 1;
                api?.gesture(viewId ?? -1, 1, 0, 0, 1, 0, 0);
              },
              onScaleUpdate: (d) {
                final f = lastFocal ?? d.localFocalPoint;
                final delta = d.localFocalPoint - f;
                final scale = d.scale / lastScale;
                lastFocal = d.localFocalPoint;
                lastScale = d.scale;
                api?.gesture(
                  viewId ?? -1,
                  2,
                  delta.dx,
                  delta.dy,
                  scale,
                  d.localFocalPoint.dx,
                  d.localFocalPoint.dy,
                );
              },
              onScaleEnd: (_) =>
                  api?.gesture(viewId ?? -1, 3, 0, 0, 1, 0, 0),
              child: _MapView(onCreated: (id) => setState(() => viewId = id)),
            ),
          ),
          Positioned(
            left: 8,
            top: 8,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.all(6),
              child: Text(line, style: const TextStyle(fontSize: 16)),
            ),
          ),
          Positioned(
            right: 8,
            bottom: 8,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FloatingActionButton.small(
                  heroTag: 'in',
                  onPressed: () => api?.gesture(
                    viewId ?? -1,
                    0,
                    0,
                    0,
                    2,
                    MediaQuery.sizeOf(context).width / 2,
                    MediaQuery.sizeOf(context).height / 2,
                  ),
                  child: const Icon(Icons.add),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'out',
                  onPressed: () => api?.gesture(
                    viewId ?? -1,
                    0,
                    0,
                    0,
                    0.5,
                    MediaQuery.sizeOf(context).width / 2,
                    MediaQuery.sizeOf(context).height / 2,
                  ),
                  child: const Icon(Icons.remove),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'drive',
                  onPressed: drive,
                  child: const Icon(Icons.directions_car),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Der Platform View, angelegt über flutter/platform_views wie video_grabber.
class _MapView extends StatelessWidget {
  const _MapView({required this.onCreated});

  final ValueChanged<int> onCreated;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      return PlatformViewLink(
        viewType: viewType,
        surfaceFactory: (context, controller) => PlatformViewSurface(
          controller: controller,
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        ),
        onCreatePlatformView: (params) {
          final style = Platform.environment['MLV_STYLE'] ?? defaultStyle;
          final controller = _Controller(
            id: params.id,
            params: Uint8List.fromList(
              'style=$style\nlat=50.1109\nlon=8.6821\nzoom=14\n'.codeUnits,
            ),
            width: math.max(1, constraints.maxWidth * dpr),
            height: math.max(1, constraints.maxHeight * dpr),
          );
          unawaited(
            controller.create().then((_) {
              params.onPlatformViewCreated(params.id);
              onCreated(params.id);
            }),
          );
          return controller;
        },
      );
    },
  );
}

class _Controller extends PlatformViewController {
  _Controller({
    required this.id,
    required this.params,
    required this.width,
    required this.height,
  });

  final int id;
  final Uint8List params;
  final double width;
  final double height;
  bool _created = false;
  Future<void>? _creation;

  @override
  int get viewId => id;

  @override
  bool get awaitingCreation => !_created;

  @override
  Future<void> create({Size? size, Offset? position}) =>
      _creation ??= _createOnce();

  Future<void> _createOnce() async {
    await SystemChannels.platform_views.invokeMethod<void>('create', {
      'id': id,
      'viewType': viewType,
      'direction': 0,
      'width': width,
      'height': height,
      'params': params,
    });
    _created = true;
  }

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async {}

  @override
  Future<void> clearFocus() async {}

  @override
  Future<void> dispose() async {
    if (!_created) return;
    await SystemChannels.platform_views.invokeMethod<void>('dispose', {
      'id': id,
    });
  }
}
