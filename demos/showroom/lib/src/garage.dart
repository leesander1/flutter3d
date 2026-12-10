/// The vehicles on show, in the order the showroom lists them.
library;

import 'package:flutter3d_engine/bench.dart';

import 'airplane.dart';
import 'carnival.dart';
import 'dump_truck.dart';
import 'escalade.dart';
import 'fighter_jet.dart';
import 'fire_truck.dart';
import 'heavy_fighter.dart';
import 'helicopter.dart';
import 'luna.dart';
import 'trash_truck.dart';

/// The models on show, as bench entries: a file-name id, a label for the
/// picker, and how to make each in a scene.
final List<BenchEntry> kGarage = <BenchEntry>[
  (id: 'carnival', label: 'Carnival', make: Carnival.new),
  (id: 'escalade', label: 'Escalade', make: Escalade.new),
  (id: 'airplane', label: 'Airplane', make: Airplane.new),
  (id: 'fire_truck', label: 'Fire truck', make: FireTruck.new),
  (id: 'dump_truck', label: 'Dump truck', make: DumpTruck.new),
  (id: 'trash_truck', label: 'Garbage truck', make: TrashTruck.new),
  (id: 'luna', label: 'Luna', make: Luna.new),
  (id: 'luna_cartoon', label: 'Luna (cartoon)', make: Luna.cartoon),
  (id: 'fighter_jet', label: 'Fighter jet', make: FighterJet.new),
  (id: 'heavy_fighter', label: 'Heavy fighter', make: HeavyFighter.new),
  (id: 'helicopter', label: 'Helicopter', make: Helicopter.new),
];
