/// The frame round every page: the top bar and the footer.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'games.dart';
import 'theme.dart';

const String kRepoUrl = 'https://github.com/leesander1/flutter3d';
const String kVersion = '0.1.0';
const String kPubUrl = 'https://pub.dev/packages/flutter3d_engine';

/// Go to a page of the site ('/docs/physics') or open an outside link.
void go(BuildContext context, String to) {
  if (to.startsWith('http')) {
    launchUrl(Uri.parse(to), webOnlyWindowName: '_blank');
  } else if (to.startsWith('/api')) {
    // The API reference is static `dart doc` output served beside the app.
    launchUrl(Uri.parse(to), webOnlyWindowName: '_self');
  } else {
    Navigator.of(context).pushNamed(to);
  }
}

/// The top bar. [overlay] draws it see-through over the landing page's
/// scene; otherwise it sits on a solid strip.
class TopBar extends StatelessWidget {
  const TopBar({super.key, this.overlay = false, this.current, this.onMenu});

  final bool overlay;

  /// The section being shown ('docs', 'examples'), underlined.
  final String? current;

  /// Shows a menu button at the end of the bar (the docs' page list on a
  /// phone).
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final narrow = isNarrow(context);
    Widget link(String label, String to, {String? id}) {
      final on = id != null && id == current;
      return TextButton(
        onPressed: () => go(context, to),
        style: TextButton.styleFrom(foregroundColor: on ? Palette.accent : Palette.dim),
        child: Text(label, style: Type.sans(size: 14, weight: FontWeight.w500, color: on ? Palette.accent : Palette.dim)),
      );
    }

    return Container(
      height: 64,
      decoration: BoxDecoration(
        color: overlay ? Colors.transparent : Palette.ink.withValues(alpha: 0.96),
        border: overlay ? null : const Border(bottom: BorderSide(color: Palette.line)),
      ),
      padding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 28),
      child: Row(children: <Widget>[
        InkWell(
          onTap: () => go(context, '/'),
          borderRadius: BorderRadius.circular(8),
          child: const Padding(padding: EdgeInsets.all(6), child: Logo()),
        ),
        const Spacer(),
        link('Docs', '/docs/getting-started', id: 'docs'),
        link('Examples', '/examples', id: 'examples'),
        if (!narrow) link('API', '/api/index.html'),
        if (!narrow) link('pub.dev', kPubUrl),
        if (!narrow) link('GitHub', kRepoUrl),
        if (!narrow) ...<Widget>[
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () => go(context, '/docs/getting-started'),
            style: FilledButton.styleFrom(
              backgroundColor: Palette.text,
              foregroundColor: Palette.ink,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            ),
            child: Text('Get started', style: Type.sans(size: 14, weight: FontWeight.w600, color: Palette.ink)),
          ),
        ],
        if (onMenu != null) IconButton(onPressed: onMenu, icon: const Icon(Icons.menu, color: Palette.dim)),
      ]),
    );
  }
}

/// The wordmark: a small isometric cube and the name.
class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 22});
  final double size;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        CustomPaint(size: Size.square(size), painter: _CubePainter()),
        const SizedBox(width: 10),
        Text('flutter3d', style: Type.sans(size: size * 0.82, weight: FontWeight.w700).copyWith(letterSpacing: -0.4)),
      ]);
}

class _CubePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    Offset at(double a) => c + Offset(math.cos(a), math.sin(a)) * r;
    final top = <Offset>[at(-math.pi / 2), at(-math.pi / 6), c, at(-5 * math.pi / 6)];
    final left = <Offset>[at(-5 * math.pi / 6), c, at(math.pi / 2), at(5 * math.pi / 6)];
    final right = <Offset>[c, at(-math.pi / 6), at(math.pi / 6), at(math.pi / 2)];
    void face(List<Offset> p, Color color) => canvas.drawPath(Path()..addPolygon(p, true), Paint()..color = color);
    face(top, Palette.accent);
    face(left, const Color(0xFF2F8FB3));
    face(right, Palette.pink);
  }

  @override
  bool shouldRepaint(_CubePainter old) => false;
}

/// The footer, at the end of every page.
class Footer extends StatelessWidget {
  const Footer({super.key});

  @override
  Widget build(BuildContext context) {
    Widget col(String title, List<(String, String)> links) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title.toUpperCase(), style: Type.kicker(Palette.faint).copyWith(fontSize: 11)),
            const SizedBox(height: 12),
            for (final (label, to) in links)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  onTap: () => go(context, to),
                  child: Text(label, style: Type.sans(size: 14, color: Palette.dim)),
                ),
              ),
          ],
        );
    return Container(
      decoration: const BoxDecoration(color: Palette.ink, border: Border(top: BorderSide(color: Palette.line))),
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 44),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kMaxWidth),
          child: Wrap(spacing: 72, runSpacing: 32, children: <Widget>[
            SizedBox(
              width: 280,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                const Logo(),
                const SizedBox(height: 12),
                Text('A 3D engine for Flutter, written in Dart. This site is built with it.',
                    style: Type.sans(size: 14, color: Palette.faint, height: 1.5)),
                const SizedBox(height: 12),
                Text('Version $kVersion · MIT licence', style: Type.sans(size: 13, color: Palette.faint)),
              ]),
            ),
            col('Learn', <(String, String)>[
              ('Getting started', '/docs/getting-started'),
              ('Rendering', '/docs/rendering'),
              ('Modelling', '/docs/modeling'),
              ('Physics', '/docs/physics'),
            ]),
            col('Explore', <(String, String)>[
              ('Live examples', '/examples'),
              ('API reference', '/api/index.html'),
              ('Status', '/docs/status'),
              ('Changelog', '/docs/changelog'),
            ]),
            col('Games', <(String, String)>[
              for (final g in kGames) (g.title, g.url),
            ]),
            col('Project', <(String, String)>[
              ('pub.dev', kPubUrl),
              ('GitHub', kRepoUrl),
              ('Issues', '$kRepoUrl/issues'),
            ]),
          ]),
        ),
      ),
    );
  }
}
