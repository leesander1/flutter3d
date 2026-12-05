/// The centre screen: Vehicle, Off-Road and Trail pages.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'gauges.dart';
import 'gladiator.dart';
import 'studio.dart';
import 'theme.dart';
import 'trail_scene.dart';
import 'vehicle_state.dart';

enum InfoPage { vehicle, offroad, trail }

/// Laid out on a 960 x 600 design surface and scaled to fit.
class Infotainment extends StatefulWidget {
  const Infotainment({super.key, required this.state, this.initialPage = InfoPage.vehicle});

  final VehicleState state;
  final InfoPage initialPage;

  @override
  State<Infotainment> createState() => _InfotainmentState();
}

class _InfotainmentState extends State<Infotainment> {
  late InfoPage _page = widget.initialPage;

  // Vehicle page: the truck on a turntable.
  late final f3d.Scene3D _studio = buildStudio();
  late final Gladiator _truck = Gladiator.build(_studio)
    ..also((t) => plateTexture().then(t.setPlateTexture));
  final f3d.OrbitController _orbit = f3d.OrbitController(
      target: f3d.Vector3(0, 1.0, -0.2), yaw: 0.75, pitch: 0.2, distance: 12.5, minPitch: 0.03, maxPitch: 1.2,
      minDistance: 7, maxDistance: 18, damping: 6);
  double _idle = 10; // seconds since the last drag
  double _topLift = 0;

  // Off-road and trail pages share one scene.
  late final TrailScene _trail = TrailScene();

  VehicleState get s => widget.state;

  void _studioFrame(double dt) {
    _idle += dt;
    if (_idle > 2.5) _orbit.yaw += dt * 0.22; // drift when left alone
    for (int i = 0; i < 4; i++) {
      final want = s.doors[i] ? 1.0 : 0.0;
      final now = _truck.doorOpen[i];
      if ((want - now).abs() > 1e-3) _truck.setDoor(i, now + (want - now) * math.min(1, dt * 5));
    }
    // The hardtop lifts off, then disappears; it comes back the same way.
    final lift = s.topOn ? 0.0 : 1.0;
    _topLift += (lift - _topLift) * math.min(1, dt * 3.5);
    _truck
      ..topOn = _topLift < 0.97
      ..liftTop(_topLift * 1.1)
      ..bedCover = s.bedCover
      ..doorsOn = s.doorsOn
      ..setLights(headlights: s.headlights, brake: false)
      ..wave(_studioTime * 2, 0.1);
    _truck.drive(0, steerAngle: 0.38 * math.sin(_studioTime += dt * 0.5));
  }

  double _studioTime = 0;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      child: SizedBox(
        width: 960,
        height: 600,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: ColoredBox(
            color: Dash.panel,
            child: Row(
              children: <Widget>[
                _rail(),
                Expanded(
                  child: switch (_page) {
                    InfoPage.vehicle => _vehiclePage(),
                    InfoPage.offroad => _trailPage(map: false),
                    InfoPage.trail => _trailPage(map: true),
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _rail() {
    Widget item(InfoPage page, IconData icon, String label) {
      final on = _page == page;
      return InkWell(
        onTap: () => setState(() => _page = page),
        child: Container(
          width: 92,
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: on ? Dash.ice : Colors.transparent, width: 3)),
            color: on ? const Color(0xFF161617) : Colors.transparent,
          ),
          child: Column(
            children: <Widget>[
              Icon(icon, color: on ? Dash.ice : Dash.dim, size: 26),
              const SizedBox(height: 8),
              Text(label, style: Dash.label(10, on ? Dash.text : Dash.dim)),
            ],
          ),
        ),
      );
    }

    return Material(
      color: const Color(0xFF060606),
      child: Column(
        children: <Widget>[
          const SizedBox(height: 22),
          Text('GLADIATOR', style: Dash.label(9, Dash.text)),
          const SizedBox(height: 18),
          item(InfoPage.vehicle, Icons.directions_car_filled_outlined, 'VEHICLE'),
          item(InfoPage.offroad, Icons.terrain_outlined, 'OFF-ROAD'),
          item(InfoPage.trail, Icons.map_outlined, 'TRAIL'),
          const Spacer(),
          ListenableBuilder(
            listenable: s,
            builder: (_, _) {
              final t = TimeOfDay.fromDateTime(DateTime(2026, 1, 1, 9, 41).add(Duration(seconds: s.time.round() * 20)));
              return Text('${t.hourOfPeriod}:${t.minute.toString().padLeft(2, '0')}', style: Dash.number(20));
            },
          ),
          const SizedBox(height: 4),
          Text('72°F', style: Dash.label(10)),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- vehicle

  Widget _vehiclePage() {
    return Stack(
      children: <Widget>[
        const Positioned.fill(child: CustomPaint(painter: _StudioBackdrop())),
        // The 3D view stops at the controls card so the truck is centred in
        // the space that is actually visible.
        Positioned.fill(
          right: 200,
          child: Listener(
            onPointerDown: (_) => _idle = 0,
            onPointerMove: (_) => _idle = 0,
            child: f3d.Scene3DView(
              key: const ValueKey<String>('studio'),
              scene: _studio,
              orbit: _orbit,
              onFrame: _studioFrame,
              foreground: _tyreLabels,
              // Tap a door on the truck itself to swing it.
              onPick: (hit) {
                final door = hit == null ? null : _truck.doorOf(hit.entity);
                if (door != null) s.toggleDoor(door);
              },
            ),
          ),
        ),
        Positioned(left: 28, top: 24, child: _title('VEHICLE', 'Bright White · Rubicon')),
        Positioned(
          right: 20,
          top: 20,
          bottom: 20,
          width: 196,
          child: ListenableBuilder(listenable: s, builder: (_, _) => _vehicleControls()),
        ),
        Positioned(left: 28, bottom: 22, child: Text('DRAG TO ORBIT · SCROLL TO ZOOM · TAP A DOOR', style: Dash.label(9))),
      ],
    );
  }

  void _tyreLabels(Canvas canvas, Size size, f3d.Scene3D scene) {
    const psi = <int>[36, 36, 37, 35];
    final rect = Offset.zero & size;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (int i = 0; i < 4; i++) {
      final x = i.isEven ? kTrackX : -kTrackX;
      final z = i < 2 ? kAxleZ : -kAxleZ;
      // Only label the wheels on the camera's side of the truck.
      if ((scene.camera.position.x > 0) != (x > 0)) continue;
      final p = scene.project(f3d.Vector3(x * 1.2, kWheelRadius, z), rect);
      if (p == null) continue;
      final end = p + const Offset(0, 56);
      canvas.drawLine(p, end, Paint()..color = Dash.ice.withValues(alpha: 0.7)..strokeWidth = 1);
      canvas.drawCircle(p, 3, Paint()..color = Dash.ice);
      tp
        ..text = TextSpan(children: <TextSpan>[
          TextSpan(text: '${psi[i]}', style: Dash.number(20)),
          TextSpan(text: ' PSI', style: Dash.label(9)),
        ])
        ..layout();
      final box = RRect.fromRectAndRadius(
          Rect.fromCenter(center: end + Offset(0, tp.height / 2 + 6), width: tp.width + 20, height: tp.height + 12),
          const Radius.circular(8));
      canvas.drawRRect(box, Paint()..color = const Color(0xD9080808));
      canvas.drawRRect(box, Paint()..style = PaintingStyle.stroke..color = Dash.stroke);
      tp.paint(canvas, Offset(box.left + 10, box.top + 6));
    }
  }

  Widget _vehicleControls() {
    const names = <String>['FRONT L', 'FRONT R', 'REAR L', 'REAR R'];
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('DOORS', style: Dash.label(10)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (int i = 0; i < 4; i++)
                _chip(names[i], s.doors[i], () => s.toggleDoor(i), width: 74, onColor: Dash.amber),
            ],
          ),
          const SizedBox(height: 8),
          _chip(s.doorsOn ? 'DOORS ON' : 'DOORS OFF', !s.doorsOn, () => setState(() => s.doorsOn = !s.doorsOn),
              width: 156),
          const SizedBox(height: 20),
          Text('TOP & BED', style: Dash.label(10)),
          const SizedBox(height: 10),
          _chip(s.topOn ? 'HARDTOP ON' : 'TOP OFF', !s.topOn, () => setState(() => s.topOn = !s.topOn), width: 156),
          const SizedBox(height: 8),
          _chip(s.bedCover ? 'BED COVER ON' : 'BED OPEN', !s.bedCover, () => setState(() => s.bedCover = !s.bedCover),
              width: 156),
          const SizedBox(height: 20),
          Text('LIGHTING', style: Dash.label(10)),
          const SizedBox(height: 10),
          _chip('HEADLAMPS', s.headlights, () => setState(() => s.headlights = !s.headlights), width: 156),
          const Spacer(),
          _stat('Oil life', '82%'),
          _stat('Battery', '14.1 V'),
          _stat('Range', '${s.rangeMiles} mi'),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ trail pages

  Widget _trailPage({required bool map}) {
    _trail.mapView = map;
    return Stack(
      children: <Widget>[
        const Positioned.fill(child: CustomPaint(painter: _DuskBackdrop())),
        Positioned.fill(
          child: f3d.Scene3DView(
            key: const ValueKey<String>('trail'),
            scene: _trail.scene,
            orbit: _trail.orbit,
            interactive: false,
            onFrame: (dt) => _trail.update(s, dt),
            foreground: map ? _waypointLabels : null,
          ),
        ),
        Positioned(
            left: 28,
            top: 24,
            child: _title(map ? 'TRAIL' : 'OFF-ROAD', map ? 'Hell’s Revenge · Moab, UT' : 'Pitch & roll · live')),
        ListenableBuilder(
          listenable: s,
          builder: (_, _) => map ? _mapOverlay() : _offroadOverlay(),
        ),
      ],
    );
  }

  void _waypointLabels(Canvas canvas, Size size, f3d.Scene3D scene) {
    final rect = Offset.zero & size;
    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (final (angle, name) in TrailScene.waypoints) {
      final p = scene.project(_trail.waypointPosition(angle), rect);
      if (p == null) continue;
      final top = p - const Offset(0, 34);
      canvas.drawLine(p, top, Paint()..color = Dash.amber..strokeWidth = 1.2);
      canvas.drawCircle(p, 3.5, Paint()..color = Dash.amber);
      tp
        ..text = TextSpan(text: name.toUpperCase(), style: Dash.label(9, Dash.text))
        ..layout();
      final box = RRect.fromRectAndRadius(
          Rect.fromCenter(center: top - Offset(0, tp.height / 2 + 5), width: tp.width + 16, height: tp.height + 10),
          const Radius.circular(6));
      canvas.drawRRect(box, Paint()..color = const Color(0xE6080808));
      canvas.drawRRect(box, Paint()..style = PaintingStyle.stroke..color = Dash.amber.withValues(alpha: 0.6));
      tp.paint(canvas, Offset(box.left + 8, box.top + 5));
    }
  }

  Widget _offroadOverlay() {
    Widget tilt(String label, double deg, bool side) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(width: 132, height: 132, child: CustomPaint(painter: TiltPainter(degrees: deg, limit: 30, side: side))),
            const SizedBox(height: 8),
            Text('${deg.abs().toStringAsFixed(0)}°', style: Dash.number(28)),
            const SizedBox(height: 2),
            Text(label, style: Dash.label(10)),
          ],
        );
    return Stack(
      children: <Widget>[
        Positioned(left: 28, bottom: 24, child: tilt('PITCH', s.pitchDeg, true)),
        Positioned(left: 184, bottom: 24, child: tilt('ROLL', s.rollDeg, false)),
        Positioned(
          right: 20,
          top: 20,
          width: 196,
          child: _card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text('TRANSFER CASE', style: Dash.label(10)),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    for (final (m, name) in <(DriveMode, String)>[(DriveMode.h2, '2H'), (DriveMode.h4, '4H'), (DriveMode.l4, '4L')])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _chip(name, s.mode == m, () => setState(() => s.mode = m), width: 48, onColor: Dash.amber),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Text('AXLE LOCKERS', style: Dash.label(10)),
                const SizedBox(height: 10),
                _chip('FRONT', s.frontLocker, () => setState(() => s.frontLocker = !s.frontLocker), width: 156, onColor: Dash.amber),
                const SizedBox(height: 8),
                _chip('REAR', s.rearLocker, () => setState(() => s.rearLocker = !s.rearLocker), width: 156, onColor: Dash.amber),
                const SizedBox(height: 18),
                Text('SWAY BAR', style: Dash.label(10)),
                const SizedBox(height: 10),
                _chip(s.swayBarOff ? 'DISCONNECTED' : 'CONNECTED', s.swayBarOff,
                    () => setState(() => s.swayBarOff = !s.swayBarOff), width: 156, onColor: Dash.amber),
                const SizedBox(height: 18),
                _stat('Crawl speed', '${s.trailMph.toStringAsFixed(0)} mph'),
                _stat('Altitude', '${s.altitudeFt.round()} ft'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _mapOverlay() {
    const points = <String>['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final compass = points[((s.headingDeg + 22.5) % 360 ~/ 45)];
    final lap = 2 * math.pi * kTrailRadius;
    return Positioned(
      left: 28,
      bottom: 24,
      child: _card(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _big('${s.headingDeg.round()}° $compass', 'HEADING'),
            const SizedBox(width: 28),
            _big('${s.altitudeFt.round()} ft', 'ALTITUDE'),
            const SizedBox(width: 28),
            _big('${(s.trailMetres / lap * 6.5).toStringAsFixed(1)} mi', 'TRAIL DONE'),
            const SizedBox(width: 28),
            _big('${s.trailMph.round()} mph', 'CRAWL'),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- pieces

  Widget _title(String title, String sub) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: Dash.label(16, Dash.text)),
          const SizedBox(height: 6),
          Text(sub, style: const TextStyle(color: Dash.dim, fontSize: 13)),
        ],
      );

  Widget _big(String value, String label) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(value, style: Dash.number(24)),
          const SizedBox(height: 5),
          Text(label, style: Dash.label(9)),
        ],
      );

  Widget _stat(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(label, style: const TextStyle(color: Dash.dim, fontSize: 12)),
            Text(value, style: const TextStyle(color: Dash.text, fontSize: 13, fontWeight: FontWeight.w600)),
          ],
        ),
      );

  Widget _card(Widget child) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xD9080808),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Dash.stroke),
        ),
        child: child,
      );

  Widget _chip(String label, bool on, VoidCallback onTap, {double? width, Color onColor = Dash.ice}) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: width,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? onColor.withValues(alpha: 0.16) : const Color(0xFF161617),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: on ? onColor : Dash.stroke, width: 1.2),
          ),
          child: Text(label, style: Dash.label(10, on ? onColor : Dash.dim)),
        ),
      );
}

class _StudioBackdrop extends CustomPainter {
  const _StudioBackdrop();
  @override
  void paint(Canvas canvas, Size size) => paintStudioBackdrop(canvas, Offset.zero & size);
  @override
  bool shouldRepaint(_StudioBackdrop old) => false;
}

class _DuskBackdrop extends CustomPainter {
  const _DuskBackdrop();
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[Color(0xFF0A0A0B), Color(0xFF3A1414), Color(0xFF120C0C)],
            stops: <double>[0, 0.42, 0.7],
          ).createShader(rect));
  }

  @override
  bool shouldRepaint(_DuskBackdrop old) => false;
}

extension<T> on T {
  /// Run [f] on this and return it (for setup inside a cascade).
  void also(void Function(T it) f) => f(this);
}
