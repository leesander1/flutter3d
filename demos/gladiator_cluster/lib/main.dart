/// Gladiator cockpit — a gauge cluster and infotainment screen drawn with
/// the flutter3d engine.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import 'cluster.dart';
import 'infotainment.dart';
import 'theme.dart';
import 'vehicle_state.dart';

void main() => runApp(const CockpitApp());

class CockpitApp extends StatelessWidget {
  const CockpitApp({super.key, this.initialPage = InfoPage.vehicle});

  final InfoPage initialPage;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Gladiator Cockpit',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true).copyWith(scaffoldBackgroundColor: Dash.bg),
        home: Cockpit(initialPage: initialPage),
      );
}

class Cockpit extends StatefulWidget {
  const Cockpit({super.key, this.initialPage = InfoPage.vehicle});

  final InfoPage initialPage;

  @override
  State<Cockpit> createState() => _CockpitState();
}

class _CockpitState extends State<Cockpit> with SingleTickerProviderStateMixin {
  final VehicleState _state = VehicleState();
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((now) {
      final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
      _last = now;
      _state.tick(dt);
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cluster = Cluster(state: _state);
    final info = Infotainment(state: _state, initialPage: widget.initialPage);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            // A wide window is one dashboard; a tall one stacks the screens.
            final wide = box.maxWidth > box.maxHeight * 1.9;
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: <Widget>[
                  Expanded(
                    child: wide
                        ? Row(
                            children: <Widget>[
                              Expanded(flex: 128, child: Center(child: cluster)),
                              const SizedBox(width: 16),
                              Expanded(flex: 77, child: Center(child: info)),
                            ],
                          )
                        : Column(
                            children: <Widget>[
                              Expanded(flex: 48, child: Center(child: cluster)),
                              const SizedBox(height: 16),
                              Expanded(flex: 60, child: Center(child: info)),
                            ],
                          ),
                  ),
                  const SizedBox(height: 12),
                  _DriveBar(state: _state),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Pedals for driving it yourself.
class _DriveBar extends StatelessWidget {
  const _DriveBar({required this.state});

  final VehicleState state;

  @override
  Widget build(BuildContext context) {
    Widget pedal(String label, Color color, void Function(bool down) set) => Listener(
          onPointerDown: (_) => set(true),
          onPointerUp: (_) => set(false),
          onPointerCancel: (_) => set(false),
          child: Container(
            width: 92,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: color.withValues(alpha: 0.7)),
              color: color.withValues(alpha: 0.12),
            ),
            child: Text(label, style: Dash.label(10, color)),
          ),
        );
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => SizedBox(
        height: 38,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            GestureDetector(
              onTap: () => state
                ..manual = !state.manual
                ..throttle = 0
                ..brake = 0
                ..steerInput = 0,
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Dash.stroke),
                  color: Dash.panel,
                ),
                child: Text(state.manual ? 'MANUAL DRIVE' : 'AUTO DEMO · TAP TO DRIVE',
                    style: Dash.label(10, state.manual ? Dash.ice : Dash.dim)),
              ),
            ),
            if (state.manual) ...<Widget>[
              const SizedBox(width: 12),
              pedal('◀ LEFT', Dash.dim, (d) => state.steerInput = d ? 1 : 0),
              const SizedBox(width: 8),
              pedal('BRAKE', Dash.red, (d) => state.brake = d ? 1 : 0),
              const SizedBox(width: 8),
              pedal('GAS', Dash.green, (d) => state.throttle = d ? 1 : 0),
              const SizedBox(width: 8),
              pedal('RIGHT ▶', Dash.dim, (d) => state.steerInput = d ? -1 : 0),
            ],
          ],
        ),
      ),
    );
  }
}
