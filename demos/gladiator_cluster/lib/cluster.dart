/// The gauge cluster: speedometer, tachometer and the 3D drive view.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'drive_scene.dart';
import 'gauges.dart';
import 'studio.dart';
import 'theme.dart';
import 'vehicle_state.dart';

/// Laid out on a 1280 x 480 design surface and scaled to fit.
class Cluster extends StatefulWidget {
  const Cluster({super.key, required this.state});

  final VehicleState state;

  @override
  State<Cluster> createState() => _ClusterState();
}

class _ClusterState extends State<Cluster> {
  final DriveScene _drive = DriveScene();

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    return FittedBox(
      child: SizedBox(
        width: 1280,
        height: 480,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Stack(
            children: <Widget>[
              const Positioned.fill(child: CustomPaint(painter: _Backdrop())),
              Positioned.fill(
                left: 250,
                right: 250,
                child: f3d.Scene3DView(
                  scene: _drive.scene,
                  orbit: _drive.orbit,
                  interactive: false,
                  onFrame: (dt) => _drive.update(s, dt),
                ),
              ),
              // Soft vignette so the dials read over the road.
              const Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _Vignette()))),
              ListenableBuilder(
                listenable: s,
                builder: (context, _) => Stack(
                  children: <Widget>[
                    Positioned(left: 28, top: 36, width: 408, height: 408, child: _speedo(s)),
                    Positioned(right: 28, top: 36, width: 408, height: 408, child: _tacho(s)),
                    Positioned(left: 0, right: 0, top: 18, child: _topBar(s)),
                    Positioned(left: 440, right: 440, bottom: 16, child: _bottomBar(s)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _speedo(VehicleState s) => CustomPaint(
        painter: DialPainter(value: s.speedMph, max: 120, majorStep: 20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const SizedBox(height: 26),
            Text(s.speedMph.round().toString(), style: Dash.number(96)),
            Text('MPH', style: Dash.label(13)),
            const SizedBox(height: 34),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.local_gas_station, size: 16, color: s.fuel < 0.15 ? Dash.amber : Dash.dim),
                const SizedBox(width: 8),
                _bar(s.fuel, 92, s.fuel < 0.15 ? Dash.amber : Dash.ice),
                const SizedBox(width: 8),
                Text('${s.rangeMiles} mi', style: Dash.label(12, Dash.text)),
              ],
            ),
          ],
        ),
      );

  Widget _tacho(VehicleState s) => CustomPaint(
        painter: DialPainter(
            value: s.rpm, max: 7000, majorStep: 1000, minorPerMajor: 5, redFrom: 5800, labelScale: 1000, accent: Dash.amber),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const SizedBox(height: 26),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Text(s.speedMph < 0.5 ? 'P' : 'D', style: Dash.number(96)),
                if (s.speedMph >= 0.5) Text('${s.gear}', style: Dash.number(44, Dash.amber)),
              ],
            ),
            Text('RPM x1000', style: Dash.label(13)),
            const SizedBox(height: 34),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.thermostat, size: 16, color: Dash.dim),
                const SizedBox(width: 8),
                _bar(((s.coolantF - 120) / 140).clamp(0, 1), 92, Dash.amber),
                const SizedBox(width: 8),
                Text('${s.coolantF.round()}°F', style: Dash.label(12, Dash.text)),
              ],
            ),
          ],
        ),
      );

  Widget _bar(double t, double width, Color color) => Container(
        width: width,
        height: 5,
        decoration: BoxDecoration(color: const Color(0xFF202022), borderRadius: BorderRadius.circular(3)),
        alignment: Alignment.centerLeft,
        child: Container(
            width: width * t.clamp(0, 1),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
      );

  Widget _topBar(VehicleState s) {
    Widget lamp(IconData icon, bool on, Color color) =>
        Icon(icon, size: 22, color: on ? color : const Color(0xFF2A2A2D));
    final modeName = switch (s.mode) { DriveMode.h2 => '2H', DriveMode.h4 => '4H AUTO', DriveMode.l4 => '4L' };
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        lamp(Icons.arrow_back_rounded, s.leftSignal, Dash.green),
        const SizedBox(width: 22),
        lamp(Icons.highlight, s.headlights, Dash.green),
        const SizedBox(width: 22),
        Text(modeName, style: Dash.label(13, s.mode == DriveMode.h2 ? Dash.dim : Dash.amber)),
        const SizedBox(width: 22),
        lamp(Icons.warning_amber_rounded, s.braking, Dash.red),
        const SizedBox(width: 22),
        lamp(Icons.arrow_forward_rounded, s.rightSignal, Dash.green),
      ],
    );
  }

  Widget _bottomBar(VehicleState s) {
    Widget cell(String label, String value) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(value, style: Dash.number(20)),
            const SizedBox(height: 4),
            Text(label, style: Dash.label(10)),
          ],
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xB3080808),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Dash.stroke),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          cell('ODO', '${s.odometer.toStringAsFixed(0)} mi'),
          cell('TRIP', '${s.tripMiles.toStringAsFixed(1)} mi'),
          cell('PITCH', '${s.pitchDeg.round()}°'),
          cell('ROLL', '${s.rollDeg.round()}°'),
        ],
      ),
    );
  }
}

class _Backdrop extends CustomPainter {
  const _Backdrop();
  @override
  void paint(Canvas canvas, Size size) => paintStudioBackdrop(canvas, Offset.zero & size);
  @override
  bool shouldRepaint(_Backdrop old) => false;
}

class _Vignette extends CustomPainter {
  const _Vignette();
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(colors: <Color>[
            Color(0xFF030303),
            Color(0x00030303),
            Color(0x00030303),
            Color(0xFF030303),
          ], stops: <double>[0.16, 0.36, 0.64, 0.84])
              .createShader(rect));
    canvas.drawRect(
        rect,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[Color(0xCC030303), Color(0x00030303)],
              stops: <double>[0, 0.3]).createShader(rect));
  }

  @override
  bool shouldRepaint(_Vignette old) => false;
}
