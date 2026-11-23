/// The vehicles on show, in the order the showroom lists them.
library;

import 'package:flutter3d/flutter3d.dart';

import 'airplane.dart';
import 'carnival.dart';
import 'escalade.dart';
import 'fighter_jet.dart';
import 'fire_truck.dart';
import 'package:flutter3d/modeling.dart';

/// A vehicle the showroom can build: a file-name [id], a short [label]
/// for the picker, and how to make it in a scene.
typedef GarageEntry = ({String id, String label, Vehicle Function(Scene3D scene) make});

final List<GarageEntry> kGarage = <GarageEntry>[
  (id: 'carnival', label: 'Carnival', make: Carnival.new),
  (id: 'escalade', label: 'Escalade', make: Escalade.new),
  (id: 'airplane', label: 'Airplane', make: Airplane.new),
  (id: 'fire_truck', label: 'Fire truck', make: FireTruck.new),
  (id: 'fighter_jet', label: 'Fighter jet', make: FighterJet.new),
];
