/// RTS Game app shell: mode select + game screen wiring.
library;

import 'package:material_ui/material_ui.dart';

import 'game.dart';
import 'greek.dart';
import 'ui.dart' show RtsMenuFrame;
import 'pvp_screen.dart';
import 'net.dart' show RtsMode;

/// Mode-select screen: choose Solo / AI / PvP and open the game.
class RtsModeSelectScreen extends StatelessWidget {
  const RtsModeSelectScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF17304A),
      body: DecoratedBox(
        // The Aegean dusk behind the map in the game.
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.1),
            radius: 1.1,
            colors: <Color>[
              Color(0xFF2E5A78),
              Color(0xFF17304A),
              Color(0xFF0D1826),
            ],
            stops: <double>[0, 0.6, 1],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const GreekInscription('RTS GAME', height: 64),
                const SizedBox(height: 8),
                const Text(
                  'AN ANCIENT GREEK CITY-BUILDER',
                  style: TextStyle(
                    color: Color(0xFFD9CFBC),
                    fontSize: 12,
                    letterSpacing: 3,
                  ),
                ),
                const SizedBox(height: 28),
                RtsMenuFrame(
                  title: '',
                  width: 340,
                  children: <Widget>[
                    _buildModeButton(
                      context,
                      'Solo free-play',
                      RtsMode.solo,
                      'Build your rts_game, grow your people, no opponents.',
                    ),
                    const Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: Color(0xFFD6C7AB),
                    ),
                    _buildModeButton(
                      context,
                      'AI skirmish',
                      RtsMode.ai,
                      'Face a computer opponent on the same deterministic sim.',
                    ),
                    const Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: Color(0xFFD6C7AB),
                    ),
                    _buildModeButton(
                      context,
                      'Live PvP',
                      RtsMode.pvp,
                      'Play someone on another device: create a match or join with its code.',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildModeButton(
    BuildContext context,
    String label,
    RtsMode mode,
    String subtitle,
  ) {
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          // Live PvP: create or join a match over the relay first.
          if (mode == RtsMode.pvp) {
            Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const RtsPvpScreen()),
            );
            return;
          }
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => RtsGameScreen(mode: mode),
            ),
          );
        },
      ),
    );
  }
}
