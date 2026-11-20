/// The simulated truck: everything the displays read.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Height of the trail terrain at (x, z), in metres.
double trailHeight(double x, double z) =>
    1.25 * math.sin(x * 0.17 + 0.4) * math.cos(z * 0.15) +
    0.55 * math.sin(x * 0.41 + 1.3) * math.sin(z * 0.37 + 0.6) +
    0.16 * math.sin(x * 1.1) * math.cos(z * 0.9 + 2.0);

/// Radius of the loop the truck crawls around on the trail page.
const double kTrailRadius = 15;

enum DriveMode { h2, h4, l4 }

/// A self-driving demo of a truck's signals, stepped once per frame.
///
/// By default it drives itself (speed wanders, gears shift, the trail tilts
/// the body). With [manual] on, [throttle], [brake] and [steerInput] are
/// yours.
class VehicleState extends ChangeNotifier {
  double time = 0;

  // Road driving.
  double speedMph = 0;
  double rpm = 750;
  int gear = 1;
  double steer = 0; // radians at the front wheels, + = left
  double accel = 0; // mph per second
  double odometer = 18427.3;
  double tripMiles = 0;
  double fuel = 0.72; // 0..1
  double coolantF = 196;
  double roadMetres = 0; // distance rolled, for the scrolling road

  bool manual = false;
  double throttle = 0, brake = 0, steerInput = 0;

  // Body and lamps.
  bool headlights = true;
  bool topOn = true;
  bool bedCover = true;
  bool doorsOn = true;
  final List<bool> doors = <bool>[false, false, false, false];
  DriveMode mode = DriveMode.h4;
  bool rearLocker = false, frontLocker = false, swayBarOff = false;

  // Trail crawl (the off-road page), independent of road speed.
  double trailAngle = 0;
  double trailMph = 7;
  double pitchDeg = 0, rollDeg = 0;
  double trailX = kTrailRadius, trailZ = 0, trailY = 0, trailYaw = 0;
  double trailMetres = 0;

  bool get braking => accel < -2.5;
  bool get leftSignal => steer > 0.12 && (time * 2.6) % 1 < 0.5;
  bool get rightSignal => steer < -0.12 && (time * 2.6) % 1 < 0.5;
  int get rangeMiles => (fuel * 22 * 19.5).round();
  double get headingDeg => (trailYaw * 180 / math.pi) % 360;
  double get altitudeFt => 4026 + trailY * 3.28 * 8;

  static const List<double> _shift = <double>[0, 11, 20, 30, 41, 53, 66, 80, 200];

  void tick(double dt) {
    time += dt;

    // --- Road.
    double target;
    if (manual) {
      accel = throttle * 9 - brake * 24 - 1.2 - speedMph * 0.035;
      if (speedMph <= 0 && accel < 0) accel = 0;
      steer += (steerInput * 0.5 - steer) * math.min(1, dt * 5);
    } else {
      target = 44 + 26 * math.sin(time * 0.11) + 13 * math.sin(time * 0.37 + 1);
      // Every so often, a stop.
      if ((time % 58) > 50) target = 0;
      accel = ((target - speedMph) * 0.55).clamp(-13.0, 7.0);
      steer = 0.2 * math.sin(time * 0.23) * math.sin(time * 0.071 + 0.5);
    }
    speedMph = (speedMph + accel * dt).clamp(0.0, 112.0);
    final metres = speedMph * 0.44704 * dt;
    roadMetres += metres;
    odometer += metres / 1609.344;
    tripMiles += metres / 1609.344;
    fuel = (fuel - metres / 1609.344 / (22 * 19.5)).clamp(0.0, 1.0);

    // Eight-speed automatic: pick the gear for the speed, rev within it.
    var g = 1;
    while (g < 8 && speedMph > _shift[g]) {
      g++;
    }
    gear = g;
    final lo = _shift[g - 1], hi = _shift[g];
    final span = ((speedMph - lo) / (hi - lo)).clamp(0.0, 1.0);
    final load = (accel / 7).clamp(0.0, 1.0);
    final want = speedMph < 0.5 ? 750.0 : 1250 + span * 1500 + load * 1100;
    rpm += (want - rpm) * math.min(1, dt * 6);
    coolantF += (198 + load * 14 - coolantF) * math.min(1, dt * 0.2);

    // --- Trail: crawl round a loop; the terrain under the wheels sets the
    // body's pitch and roll.
    final v = trailMph * 0.44704;
    trailAngle += v * dt / kTrailRadius;
    trailMetres += v * dt;
    final a = trailAngle;
    trailX = math.cos(a) * kTrailRadius;
    trailZ = math.sin(a) * kTrailRadius;
    // Heading: the loop's tangent, as a yaw with forward = (sin, 0, cos).
    final fx = -math.sin(a), fz = math.cos(a);
    trailYaw = math.atan2(fx, fz);
    // Left of forward (y up, right-handed): (fz, 0, -fx).
    final lx = fz, lz = -fx;
    const hw = 1.745, ht = 0.8;
    double h(double f, double l) =>
        trailHeight(trailX + fx * f + lx * l, trailZ + fz * f + lz * l);
    final fl = h(hw, ht), fr = h(hw, -ht), rl = h(-hw, ht), rr = h(-hw, -ht);
    trailY = (fl + fr + rl + rr) / 4;
    final pitch = math.atan2((fl + fr) / 2 - (rl + rr) / 2, 2 * hw);
    final roll = math.atan2((fl + rl) / 2 - (fr + rr) / 2, 2 * ht);
    final k = math.min(1.0, dt * 8);
    pitchDeg += (pitch * 180 / math.pi - pitchDeg) * k;
    rollDeg += (roll * 180 / math.pi - rollDeg) * k;

    notifyListeners();
  }

  void toggleDoor(int i) {
    doors[i] = !doors[i];
    notifyListeners();
  }
}
