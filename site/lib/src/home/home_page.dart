/// The landing page: one 3D scene fixed behind the page, its camera flying
/// from set piece to set piece as the sections scroll over it, then the
/// feature list, a first program and the footer.
library;

import 'package:flutter3d_engine/flutter3d.dart' as f3d;
import 'package:material_ui/material_ui.dart';

import '../code_view.dart';
import '../examples.dart';
import '../games.dart';
import '../shell.dart';
import '../theme.dart';
import 'world.dart';

class _Section {
  const _Section(this.kicker, this.title, this.body, this.points, this.accent, {this.link});
  final String kicker, title, body;
  final List<String> points;
  final Color accent;
  final (String, String)? link;
}

const List<_Section> _sections = <_Section>[
  _Section(
    'FLUTTER3D · v$kVersion',
    '3D for Flutter,\nwritten in Dart.',
    'Scenes, lights, materials, physics, particles and glTF, drawn inside your widget tree on the GPU, with a canvas '
        'fallback wherever there is no GPU path. Everything on this page is one Flutter web app built with it.',
    <String>[],
    Palette.accent,
  ),
  _Section(
    '01 · MODELS FROM CODE',
    'Shapes you\ncan type.',
    'Every vehicle here is a Dart class: boxes, lathes, extrusions and swept sections from a mesh builder, with '
        'wheels that steer, lamps that flash and parts that move. No asset files. A model bench shows any model '
        'with hot reload while you build it.',
    <String>['MeshBuilder', 'Model & Vehicle', 'Model bench', 'glTF export'],
    Color(0xFF35E0C8),
    link: ('Modelling guide', '/docs/modeling'),
  ),
  _Section(
    '02 · PHYSICS',
    'Things that\nfall over.',
    'A rigid-body solver with boxes, spheres, capsules, convex hulls and triangle meshes, friction, restitution, '
        'sleeping and swept collision for fast movers. Fixed steps, so it plays the same on every device.',
    <String>['PhysicsSystem', 'RigidBody', 'Terrain', 'Deterministic'],
    Palette.pink,
    link: ('Physics guide', '/docs/physics'),
  ),
  _Section(
    '03 · LIGHT & MATERIAL',
    'Light with\nsomewhere\nto go.',
    'Directional, point and spot lights, shadow maps, normal, roughness and emissive maps, reflections, fog, bloom '
        'and tone mapping. Instancing draws thousands of copies in one call.',
    <String>['Shadow maps', 'Texture maps', 'Post effects', 'Instancing'],
    Palette.warm,
    link: ('Rendering guide', '/docs/rendering'),
  ),
  _Section(
    'EVERYWHERE FLUTTER RUNS',
    'One scene.\nEvery screen.',
    'iOS, Android, macOS, Windows, Linux and the web draw the same frame from the same code. Layer it under your '
        'UI, scroll it, clip it and animate it like any other widget.',
    <String>[],
    Palette.accent,
  ),
];

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final HomeWorld _world = HomeWorld();
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<int> _sky = ValueNotifier<int>(0);
  f3d.Vector2 _pointer = f3d.Vector2.zero();
  double _viewport = 800;
  bool _past = false;

  double get _progress => _scroll.hasClients ? (_scroll.offset / _viewport).clamp(0.0, _sections.length - 1.0) : 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      // Past the 3D sections the page is opaque: stop drawing the scene.
      final past = _scroll.offset > _viewport * (_sections.length - 0.2);
      if (past != _past) setState(() => _past = past);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _sky.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Title(
      title: 'flutter3d · 3D for Flutter, written in Dart',
      color: Palette.accent,
      child: Scaffold(
        body: LayoutBuilder(
          builder: (context, box) {
            _viewport = box.maxHeight;
            final narrow = box.maxWidth < 820;
            return MouseRegion(
              onHover: (e) => _pointer = f3d.Vector2(
                e.localPosition.dx / box.maxWidth * 2 - 1,
                e.localPosition.dy / box.maxHeight * 2 - 1,
              ),
              child: Stack(
                children: <Widget>[
                  Positioned.fill(child: CustomPaint(painter: _SkyPainter(_world, _sky))),
                  Positioned.fill(
                    child: f3d.Scene3DView(
                      scene: _world.scene,
                      orbit: _world.orbit,
                      interactive: false,
                      animate: !_past,
                      onFrame: (dt) {
                        _world.update(dt, _progress, _pointer, sideShift: narrow ? 0 : 1);
                        _sky.value++;
                      },
                    ),
                  ),
                  Positioned.fill(
                    child: SingleChildScrollView(
                      controller: _scroll,
                      child: Column(
                        children: <Widget>[
                          for (int i = 0; i < _sections.length; i++)
                            SizedBox(
                              height: box.maxHeight,
                              child: _SectionView(
                                section: _sections[i],
                                index: i,
                                narrow: narrow,
                                scroll: _scroll,
                                viewport: box.maxHeight,
                              ),
                            ),
                          const _Below(),
                        ],
                      ),
                    ),
                  ),
                  Positioned(left: 0, right: 0, top: 0, child: TopBar(overlay: !_past)),
                  if (!narrow && !_past)
                    Positioned(
                      right: 24,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: _Dots(scroll: _scroll, viewport: box.maxHeight, onJump: _jump),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  void _jump(int i) =>
      _scroll.animateTo(i * _viewport, duration: const Duration(milliseconds: 900), curve: Curves.easeInOutCubic);
}

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.world, Listenable repaint) : super(repaint: repaint);
  final HomeWorld world;

  static Color _color(f3d.Vector4 v) => Color.from(alpha: 1, red: v.x, green: v.y, blue: v.z);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        // The bottom colour is the fog's, reached at the horizon (the
        // middle of the screen), so the far floor melts into the sky.
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[_color(world.skyTop), _color(world.skyBottom), _color(world.skyBottom)],
          stops: const <double>[0, 0.55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SkyPainter old) => false;
}

class _SectionView extends StatelessWidget {
  const _SectionView({
    required this.section,
    required this.index,
    required this.narrow,
    required this.scroll,
    required this.viewport,
  });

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
    final titleSize = narrow ? (hero ? 46.0 : 38.0) : (hero ? 80.0 : 62.0);
    final content = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: narrow ? 560 : (last ? 640 : 480)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: last ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: <Widget>[
          Text(section.kicker, style: Type.kicker(section.accent)),
          const SizedBox(height: 18),
          Text(
            section.title,
            textAlign: last ? TextAlign.center : TextAlign.start,
            style: Type.display(titleSize)
                .copyWith(shadows: const <Shadow>[Shadow(color: Color(0x88000000), blurRadius: 24)]),
          ),
          const SizedBox(height: 22),
          Text(
            section.body,
            textAlign: last ? TextAlign.center : TextAlign.start,
            style: Type.sans(
              size: 17,
              color: const Color(0xE6FFFFFF),
              height: 1.55,
            ).copyWith(shadows: const <Shadow>[Shadow(color: Color(0xAA000000), blurRadius: 16)]),
          ),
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
                      color: const Color(0x26070B16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: section.accent.withValues(alpha: 0.55)),
                    ),
                    child: Text(p, style: Type.sans(size: 13, weight: FontWeight.w500)),
                  ),
              ],
            ),
          ],
          if (section.link case (final label, final to)) ...<Widget>[
            const SizedBox(height: 20),
            TextButton(
              onPressed: () => go(context, to),
              style: TextButton.styleFrom(foregroundColor: section.accent, padding: EdgeInsets.zero),
              child: Text(
                '$label →',
                style: Type.sans(size: 15, weight: FontWeight.w600, color: section.accent),
              ),
            ),
          ],
          if (hero || last) ...<Widget>[
            SizedBox(height: narrow ? 20 : 28),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: <Widget>[
                FilledButton(
                  onPressed: () => go(context, '/docs/getting-started'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Palette.accent,
                    foregroundColor: Palette.ink,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  ),
                  child: Text(
                    'Get started',
                    style: Type.sans(size: 15, weight: FontWeight.w700, color: Palette.ink),
                  ),
                ),
                OutlinedButton(
                  onPressed: () => go(context, '/examples'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Palette.text,
                    side: const BorderSide(color: Color(0x66FFFFFF)),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  ),
                  child: Text('Live examples', style: Type.sans(size: 15, weight: FontWeight.w600)),
                ),
              ],
            ),
            if (!narrow || last) ...<Widget>[const SizedBox(height: 22), const _Install()],
          ],
          if (hero) ...<Widget>[
            const SizedBox(height: 34),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.south, size: 16, color: Color(0xB3FFFFFF)),
                const SizedBox(width: 8),
                Text('Scroll to fly through', style: Type.sans(size: 13, color: const Color(0xB3FFFFFF))),
              ],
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
      child: DecoratedBox(
        // On a phone the text sits low, over the scene: darken the bottom
        // of the screen, edge to edge, so it reads.
        decoration: BoxDecoration(
          gradient: narrow && !last
              ? const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[Color(0x00070B16), Color(0xA6070B16)],
                  stops: <double>[0.3, 0.75],
                )
              : null,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(narrow ? 24 : 72, 90, narrow ? 24 : 96, 40),
          child: Align(
            alignment: last
                ? Alignment.center
                : narrow
                ? Alignment.bottomLeft
                : (right ? Alignment.centerRight : Alignment.centerLeft),
            // The closing words sit over the whole world: give them a soft
            // dark backing to read against.
            child: last
                ? DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: RadialGradient(
                        colors: <Color>[Color(0xB3070B16), Color(0x00070B16)],
                        stops: <double>[0.35, 1],
                      ),
                    ),
                    child: Padding(padding: const EdgeInsets.all(64), child: content),
                  )
                : content,
          ),
        ),
      ),
    );
  }
}

/// The one-line install, with a copy button.
class _Install extends StatelessWidget {
  const _Install();

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 340),
    child: const CodeView(r'flutter pub add flutter3d_engine', language: 'bash'),
  );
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
      final p = scroll.hasClients ? scroll.offset / viewport : 0.0;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < _sections.length; i++)
            GestureDetector(
              onTap: () => onJump(i),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  width: 8,
                  height: (p - i).abs() < 0.5 ? 26 : 8,
                  decoration: BoxDecoration(
                    color: (p - i).abs() < 0.5 ? Palette.accent : const Color(0x55FFFFFF),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

// --------------------------------------------------------------- below

const String _firstScene = '''import 'package:flutter3d_engine/material.dart';

void main() {
  final scene = Scene3D(
    lights: [Light.directional(direction: Vector3(0.4, 0.8, 0.5))],
  );
  final cube = scene.add(
    (MeshBuilder(color: Vector4(0.44, 0.89, 1, 1))
          ..roundedBox(Vector3.zero(), Vector3.all(1.6), 0.18))
        .build(),
    surface: Surface(specular: 0.8, shininess: 48),
  );
  var angle = 0.0;

  runApp(MaterialApp(
    home: Scene3DView(
      scene: scene,
      orbit: OrbitController(distance: 6, pitch: 0.4),
      onFrame: (dt) => scene.setRotation(
          cube, Quaternion.axisAngle(Vector3(0, 1, 0), angle += dt)),
    ),
  ));
}''';

/// The ordinary page after the flight: what's in the box, a first program,
/// and the footer.
class _Below extends StatelessWidget {
  const _Below();

  static const List<(IconData, String, String)> _features = <(IconData, String, String)>[
    (
      Icons.view_in_ar,
      'Scene graph & ECS',
      'Entities, components and systems, with parent and child transforms and a world you tick.',
    ),
    (
      Icons.memory,
      'GPU first',
      'Flutter GPU on mobile and desktop, WebGPU on the web, and a canvas renderer as a fallback.',
    ),
    (
      Icons.light_mode_outlined,
      'Lights & shadows',
      'Directional, point and spot lights, cascaded shadow maps, fog and hemisphere ambient.',
    ),
    (
      Icons.texture,
      'Materials',
      'Colour, normal, roughness, emissive and occlusion maps, reflections, unlit and double-sided surfaces.',
    ),
    (
      Icons.category_outlined,
      'Models in code',
      'A mesh builder, Model and Vehicle classes, level of detail, and a bench with hot reload.',
    ),
    (
      Icons.sports_basketball_outlined,
      'Physics',
      'Rigid bodies of many shapes, terrain, friction, sleeping, collision layers and swept tests.',
    ),
    (
      Icons.blur_on,
      'Particles & effects',
      'Emitters, instancing, bloom, tone mapping, vignette and ambient occlusion.',
    ),
    (
      Icons.animation,
      'glTF & animation',
      'Load .glb and .gltf with skins, morph targets and clips; export what you build back to glTF.',
    ),
    (
      Icons.hub_outlined,
      'Multiplayer',
      'Lockstep simulation, an authoritative server and network sync, built on the same ECS.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 820;
    final cols = width > 1100 ? 3 : (width > 700 ? 2 : 1);
    final cube = exampleById('spinning-cube')!;
    return Container(
      color: Palette.ink,
      child: Column(
        children: <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(narrow ? 20 : 40, 96, narrow ? 20 : 40, 40),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kMaxWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text("WHAT'S IN THE BOX", style: Type.kicker(Palette.accent)),
                    const SizedBox(height: 14),
                    Text('A whole engine, as a package.', style: Type.display(narrow ? 34 : 48)),
                    const SizedBox(height: 40),
                    LayoutBuilder(
                      builder: (context, box) {
                        const gap = 16.0;
                        final w = (box.maxWidth - gap * (cols - 1)) / cols;
                        return Wrap(
                          spacing: gap,
                          runSpacing: gap,
                          children: <Widget>[
                            for (final (icon, title, body) in _features)
                              SizedBox(
                                width: w,
                                child: Container(
                                  padding: const EdgeInsets.all(22),
                                  decoration: BoxDecoration(
                                    color: Palette.panel,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: Palette.line),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Icon(icon, color: Palette.accent, size: 24),
                                      const SizedBox(height: 14),
                                      Text(title, style: Type.sans(size: 17, weight: FontWeight.w700)),
                                      const SizedBox(height: 6),
                                      Text(body, style: Type.sans(size: 14.5, color: Palette.dim, height: 1.5)),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 110),
                    Text('BUILT WITH FLUTTER3D', style: Type.kicker(Palette.accent)),
                    const SizedBox(height: 14),
                    Text('Four games, every model made in code.', style: Type.display(narrow ? 34 : 48)),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Text(
                        'Planes, jets, trucks and cars, all built with the mesh builder, running on the same engine as this '
                        'page. Play them right here on the web, with a keyboard or touch.',
                        style: Type.sans(size: 17, color: Palette.dim, height: 1.55),
                      ),
                    ),
                    const SizedBox(height: 32),
                    const GamesGrid(),
                    const SizedBox(height: 110),
                    Text('YOUR FIRST SCENE', style: Type.kicker(Palette.pink)),
                    const SizedBox(height: 14),
                    Text('A spinning cube in one file.', style: Type.display(narrow ? 34 : 48)),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Text(
                        'A scene, a light, a mesh and a view. Scene3DView is a widget, so it goes anywhere a widget '
                        'goes: under a scroll view, inside a card, behind your HUD.',
                        style: Type.sans(size: 17, color: Palette.dim, height: 1.55),
                      ),
                    ),
                    const SizedBox(height: 32),
                    if (narrow) ...<Widget>[
                      const CodeView(_firstScene),
                      const SizedBox(height: 16),
                      AspectRatio(aspectRatio: 4 / 3, child: LiveView(cube)),
                    ] else
                      SizedBox(
                        height: 520,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            const Expanded(flex: 6, child: CodeView(_firstScene, expand: true)),
                            const SizedBox(width: 16),
                            Expanded(flex: 5, child: LiveView(cube)),
                          ],
                        ),
                      ),
                    const SizedBox(height: 28),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: <Widget>[
                        FilledButton(
                          onPressed: () => go(context, '/docs/getting-started'),
                          style: FilledButton.styleFrom(
                            backgroundColor: Palette.accent,
                            foregroundColor: Palette.ink,
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                          ),
                          child: Text(
                            'Read the getting started guide',
                            style: Type.sans(size: 15, weight: FontWeight.w700, color: Palette.ink),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: () => go(context, '/api/index.html'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Palette.text,
                            side: const BorderSide(color: Palette.line),
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                          ),
                          child: Text('API reference', style: Type.sans(size: 15, weight: FontWeight.w600)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 60),
                  ],
                ),
              ),
            ),
          ),
          const Footer(),
        ],
      ),
    );
  }
}
