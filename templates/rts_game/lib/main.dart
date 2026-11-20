/// RTS Game — Ancient Greek isometric city-builder on the flutter3d engine.
library;

import 'package:material_ui/material_ui.dart';

import 'src/app.dart';
import 'src/content.dart';
import 'src/sound.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 6x the rules-data build times: a house takes 3 s and a town center 12 s
  // at 20 ticks per second, so the construction stages are visible.
  GameContent.buildTimeScale = 6;
  // A tile step every 6 ticks (~3.3 tiles/s) instead of every tick, so the
  // renderer can walk units between tiles rather than teleporting them.
  GameContent.ticksPerStep = 6;
  // Idle soldiers go after enemies within 4 tiles instead of standing by.
  GameContent.aggroRange = 4;
  // Villagers build every building and work the farms, lumber camps,
  // quarries and mines; nothing goes up or produces without them.
  GameContent.villagerWork = true;
  // Sound effects (tests leave this off so they never load the audio plugin).
  RtsSound.enabled = true;
  RtsSound.instance.load();
  runApp(const RtsApp());
}

/// RTS Game root widget: mode select screen.
class RtsApp extends StatelessWidget {
  const RtsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RTS Game',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: const RtsModeSelectScreen(),
    );
  }
}
