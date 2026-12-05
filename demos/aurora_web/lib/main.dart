/// Aurora — a scroll-driven 3D web page built with the flutter3d engine.
///
/// One 3D scene sits fixed behind the page. Scrolling flies its camera from
/// set piece to set piece while ordinary Flutter widgets (text, cards,
/// buttons) scroll over it.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;

import 'world.dart';

void main() => runApp(const AuroraApp());

class AuroraApp extends StatelessWidget {
  const AuroraApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Aurora — flutter3d',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true),
        home: const AuroraPage(),
      );
}

class _Section {
  const _Section(this.kicker, this.title, this.body, this.points, this.accent);
  final String kicker, title, body;
  final List<String> points;
  final Color accent;
}

const List<_Section> _sections = <_Section>[
  _Section('FLUTTER3D ENGINE', 'Real 3D,\nright in your\nwidget tree.',
      'A scene graph, lights, materials and a camera, drawn by Flutter itself. No plugin, no WebGL canvas bolted on the side. This page is one Flutter app.',
      <String>[], Color(0xFF7FE3FF)),
  _Section('01 — MODELS FROM CODE', 'Shapes you\ncan type.',
      'Boxes, rounded boxes, tori, lathes, extrusions and height fields come from a mesh builder. Every object on this page is a few lines of Dart, with no asset files to load.',
      <String>['MeshBuilder', 'Smooth & flat shading', 'Transform stack'], Color(0xFF35E0C8)),
  _Section('02 — ALIVE AT 60 FPS', 'A thousand\nmoving parts.',
      'Over a thousand pillars below are one instanced draw: each copy has its own transform and tint, and the GPU repeats the mesh for all of them in a single call.',
      <String>['Instancing', 'ECS world', 'Parent / child transforms'], Color(0xFFFF7AD9)),
  _Section('03 — LIGHT & ATMOSPHERE', 'Worlds with\nweather.',
      'Directional, point and spot lights, hemisphere ambient, glossy reflections, soft ground shadows and distance fog give a scene depth and mood.',
      <String>['3 light types', 'Reflections', 'Fog & shadows'], Color(0xFFFFB36B)),
  _Section('EVERYWHERE FLUTTER RUNS', 'One scene.\nEvery screen.',
      'Web, desktop and mobile draw the same frame from the same code. Layer it under your UI, scroll it, clip it, animate it like any other widget.',
      <String>['Web', 'macOS / Windows / Linux', 'iOS / Android'], Color(0xFF7FE3FF)),
];

class AuroraPage extends StatefulWidget {
  const AuroraPage({super.key});

  @override
  State<AuroraPage> createState() => _AuroraPageState();
}

class _AuroraPageState extends State<AuroraPage> {
  final AuroraWorld _world = AuroraWorld();
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<int> _sky = ValueNotifier<int>(0);
  f3d.Vector2 _pointer = f3d.Vector2.zero();
  double _viewport = 800;

  double get _progress =>
      _scroll.hasClients ? (_scroll.offset / _viewport).clamp(0.0, _sections.length - 1.0) : 0;

  @override
  void dispose() {
    _scroll.dispose();
    _sky.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LayoutBuilder(builder: (context, box) {
        _viewport = box.maxHeight;
        final narrow = box.maxWidth < 760;
        return MouseRegion(
          onHover: (e) => _pointer = f3d.Vector2(
              e.localPosition.dx / box.maxWidth * 2 - 1, e.localPosition.dy / box.maxHeight * 2 - 1),
          child: Stack(
            children: <Widget>[
              Positioned.fill(child: CustomPaint(painter: _SkyPainter(_world, _sky))),
              Positioned.fill(
                child: f3d.Scene3DView(
                  scene: _world.scene,
                  orbit: _world.orbit,
                  interactive: false,
                  onFrame: (dt) {
                    _world.update(dt, _progress, _pointer, sideShift: narrow ? 0 : 1);
                    _sky.value++;
                  },
                ),
              ),
              Positioned.fill(
                child: ListView.builder(
                  controller: _scroll,
                  itemCount: _sections.length,
                  itemExtent: box.maxHeight,
                  itemBuilder: (context, i) => _SectionView(
                    section: _sections[i],
                    index: i,
                    narrow: narrow,
                    scroll: _scroll,
                    viewport: box.maxHeight,
                  ),
                ),
              ),
              Positioned(left: 0, right: 0, top: 0, child: _NavBar(narrow: narrow, onJump: _jump)),
              Positioned(
                right: narrow ? 12 : 28,
                top: 0,
                bottom: 0,
                child: Center(child: _Dots(scroll: _scroll, viewport: box.maxHeight, onJump: _jump)),
              ),
            ],
          ),
        );
      }),
    );
  }

  void _jump(int i) => _scroll.animateTo(i * _viewport,
      duration: const Duration(milliseconds: 900), curve: Curves.easeInOutCubic);
}

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.world, Listenable repaint) : super(repaint: repaint);

  final AuroraWorld world;

  static Color _color(f3d.Vector4 v) => Color.from(alpha: 1, red: v.x, green: v.y, blue: v.z);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[_color(world.skyTop), _color(world.skyBottom)],
          ).createShader(rect));
  }

  @override
  bool shouldRepaint(_SkyPainter old) => false;
}

class _NavBar extends StatelessWidget {
  const _NavBar({required this.narrow, required this.onJump});

  final bool narrow;
  final void Function(int) onJump;

  @override
  Widget build(BuildContext context) {
    Widget link(String label, int i) => TextButton(
          onPressed: () => onJump(i),
          child: Text(label, style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 13, letterSpacing: 0.4)),
        );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 40, vertical: 18),
      child: Row(
        children: <Widget>[
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              gradient: const LinearGradient(colors: <Color>[Color(0xFF7FE3FF), Color(0xFFFF7AD9)]),
            ),
          ),
          const SizedBox(width: 10),
          const Text('aurora', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
          const Spacer(),
          if (!narrow) ...<Widget>[link('Models', 1), link('Motion', 2), link('Light', 3)],
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () => onJump(4),
            style: FilledButton.styleFrom(
                backgroundColor: Colors.white, foregroundColor: const Color(0xFF0B0F1F), shape: const StadiumBorder()),
            child: const Text('Get started'),
          ),
        ],
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.scroll, required this.viewport, required this.onJump});

  final ScrollController scroll;
  final double viewport;
  final void Function(int) onJump;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: scroll,
        builder: (context, _) {
          final at = scroll.hasClients ? (scroll.offset / viewport).round() : 0;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int i = 0; i < _sections.length; i++)
                GestureDetector(
                  onTap: () => onJump(i),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      width: 6,
                      height: i == at ? 26 : 6,
                      decoration: BoxDecoration(
                        color: i == at ? _sections[i].accent : const Color(0x55FFFFFF),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}

class _SectionView extends StatelessWidget {
  const _SectionView(
      {required this.section, required this.index, required this.narrow, required this.scroll, required this.viewport});

  final _Section section;
  final int index;
  final bool narrow;
  final ScrollController scroll;
  final double viewport;

  @override
  Widget build(BuildContext context) {
    final hero = index == 0;
    final last = index == _sections.length - 1;
    final right = index.isOdd && !narrow;
    final titleSize = narrow ? (hero ? 46.0 : 38.0) : (hero ? 84.0 : 64.0);
    final content = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: narrow ? 520 : 480),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(section.kicker,
              style: TextStyle(color: section.accent, fontSize: 12, letterSpacing: 3, fontWeight: FontWeight.w700)),
          const SizedBox(height: 18),
          Text(section.title,
              style: TextStyle(
                  fontSize: titleSize, height: 0.98, fontWeight: FontWeight.w800, letterSpacing: -titleSize * 0.035)),
          const SizedBox(height: 22),
          Text(section.body, style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 17, height: 1.5)),
          if (section.points.isNotEmpty) ...<Widget>[
            const SizedBox(height: 22),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final p in section.points)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0x14FFFFFF),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: section.accent.withValues(alpha: 0.5)),
                    ),
                    child: Text(p, style: const TextStyle(fontSize: 13)),
                  ),
              ],
            ),
          ],
          if (hero) ...<Widget>[
            const SizedBox(height: 30),
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.south, size: 16, color: Color(0xB3FFFFFF)),
                SizedBox(width: 8),
                Text('Scroll to fly', style: TextStyle(color: Color(0xB3FFFFFF), fontSize: 13, letterSpacing: 1)),
              ],
            ),
          ],
          if (last) ...<Widget>[
            const SizedBox(height: 26),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xB3070B1F),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0x33FFFFFF)),
              ),
              child: const Text(
                'final scene = Scene3D();\n'
                'scene.add((MeshBuilder()\n'
                '      ..torus(Vector3.zero(), 1, 0.3))\n'
                '    .build());\n\n'
                'Scene3DView(scene: scene, orbit: OrbitController());',
                style: TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.5, color: Color(0xFFBFE9FF)),
              ),
            ),
          ],
        ],
      ),
    );
    // Each block drifts up and fades in as its section arrives.
    return ListenableBuilder(
      listenable: scroll,
      builder: (context, child) {
        final d = scroll.hasClients ? (scroll.offset / viewport - index) : -index.toDouble();
        final vis = (1 - d.abs() * 1.5).clamp(0.0, 1.0);
        return Opacity(
          opacity: Curves.easeOut.transform(vis),
          child: Transform.translate(offset: Offset(0, d * -70), child: child),
        );
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(narrow ? 24 : 72, 90, narrow ? 44 : 96, 40),
        child: Align(
          alignment: narrow ? Alignment.bottomLeft : (right ? Alignment.centerRight : Alignment.centerLeft),
          child: content,
        ),
      ),
    );
  }
}
