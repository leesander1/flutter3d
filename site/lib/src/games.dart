/// Games built on flutter3d, each running on the web at its own address.
library;

import 'package:material_ui/material_ui.dart';

import 'shell.dart';
import 'theme.dart';

class Game {
  const Game(this.id, this.title, this.blurb, this.url, this.accent);

  /// Also the name of its icon, `web/games/<id>.png`.
  final String id;
  final String title, blurb, url;
  final Color accent;
}

const List<Game> kGames = <Game>[
  Game(
    'skylark',
    'Skylark',
    'An open-world flyer. Pick a plane or the helicopter, take off from the airfield and fly over hills, lakes and woods.',
    'https://skylark.leesander.workers.dev',
    Color(0xFF6FE3FF),
  ),
  Game(
    'contrail',
    'Contrail',
    'A strike-fighter game. Lock on to radar sites, tanks and drones and take them out with guided missiles, wave by wave.',
    'https://contrail.leesander.workers.dev',
    Color(0xFFFF7AD9),
  ),
  Game(
    'red-rock-crawl',
    'Red Rock Crawl',
    "Off-road trail crawling. Pick a line over slickrock, ledges and boulders, reach every checkpoint and don't tip over.",
    'https://red-rock-crawl.leesander.workers.dev',
    Color(0xFFFFA36B),
  ),
  Game(
    'midnight-run',
    'Midnight Run',
    'A night highway racer. Thread the traffic in a mid-engine coupe and beat the clock to every checkpoint.',
    'https://midnight-run.leesander.workers.dev',
    Color(0xFF8CFFB5),
  ),
];

/// The games as a grid of cards, each opening the game in a new tab.
class GamesGrid extends StatelessWidget {
  const GamesGrid({super.key});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final cols = width > 1100 ? 4 : (width > 640 ? 2 : 1);
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 16.0;
        final w = (box.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[for (final g in kGames) SizedBox(width: w, child: _GameCard(g))],
        );
      },
    );
  }
}

class _GameCard extends StatelessWidget {
  const _GameCard(this.game);
  final Game game;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Palette.panel,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => go(context, game.url),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Palette.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.network(
                  '/games/${game.id}.png',
                  width: 72,
                  height: 72,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              const SizedBox(height: 16),
              Text(game.title, style: Type.sans(size: 18, weight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(game.blurb, style: Type.sans(size: 14.5, color: Palette.dim, height: 1.5)),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Text(
                    'Play in your browser',
                    style: Type.sans(size: 14, weight: FontWeight.w600, color: game.accent),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.open_in_new, size: 16, color: game.accent),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
