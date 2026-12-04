/// The examples: pick one, and see it running beside its source.
library;

import 'package:flutter/services.dart' show SystemNavigator, rootBundle;
import 'package:material_ui/material_ui.dart';

import 'code_view.dart';
import 'examples.dart';
import 'shell.dart';
import 'theme.dart';

class ExamplesPage extends StatefulWidget {
  const ExamplesPage({super.key, required this.example});
  final Example example;

  @override
  State<ExamplesPage> createState() => _ExamplesPageState();
}

class _ExamplesPageState extends State<ExamplesPage> {
  /// Example sources already loaded, by file.
  static final Map<String, String> _sources = <String, String>{};

  late Example _ex = widget.example;
  String? get _source => _sources[_ex.file];

  @override
  void initState() {
    super.initState();
    _load(_ex);
  }

  Future<void> _load(Example ex) async {
    if (_sources.containsKey(ex.file)) return;
    String text;
    try {
      text = await rootBundle.loadString('assets/examples/${ex.file}');
    } catch (_) {
      text = '// The source is missing from the build. Run tool/sync.sh.';
    }
    _sources[ex.file] = text;
    if (mounted) setState(() {});
  }

  /// Switch examples in place: the same page and 3D view, so no new route
  /// or GPU device. The address bar follows, so links and reloads still land
  /// on the example shown.
  void _select(Example e) {
    if (e.id == _ex.id) return;
    setState(() => _ex = e);
    _load(e);
    SystemNavigator.routeInformationUpdated(uri: Uri.parse('/examples/${e.id}'), replace: true);
  }

  @override
  Widget build(BuildContext context) {
    final ex = _ex;
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 980;
    final pad = narrow ? 20.0 : 40.0;

    final live = LiveView(ex);
    final code = _source == null
        ? const SizedBox()
        : CodeView(_source!, expand: !narrow);

    return Title(
      title: '${ex.title} · flutter3d examples',
      color: Palette.accent,
      child: Scaffold(
        body: Column(children: <Widget>[
          const TopBar(current: 'examples'),
          Expanded(
            child: SingleChildScrollView(
              child: Column(children: <Widget>[
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 32, pad, 0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                    Text('LIVE EXAMPLES', style: Type.kicker(Palette.accent)),
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: <Widget>[
                        for (final e in kExamples)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(e.title, style: Type.sans(size: 14, weight: FontWeight.w500)),
                              selected: e.id == ex.id,
                              showCheckmark: false,
                              selectedColor: const Color(0x266FE3FF),
                              backgroundColor: Palette.panel,
                              side: BorderSide(color: e.id == ex.id ? Palette.accent : Palette.line),
                              shape: const StadiumBorder(),
                              onSelected: (_) => _select(e),
                            ),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 26),
                    Text(ex.title, style: Type.display(narrow ? 32 : 42)),
                    const SizedBox(height: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Text(ex.blurb, style: Type.sans(size: 17, color: Palette.dim, height: 1.55)),
                    ),
                    const SizedBox(height: 12),
                    Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
                      for (final t in ex.tags)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: Palette.raised, borderRadius: BorderRadius.circular(6)),
                          child: Text(t, style: Type.mono(size: 12, color: Palette.dim)),
                        ),
                    ]),
                    const SizedBox(height: 24),
                    if (narrow) ...<Widget>[
                      AspectRatio(aspectRatio: 4 / 3, child: live),
                      const SizedBox(height: 16),
                      code,
                    ] else
                      SizedBox(
                        height: (MediaQuery.sizeOf(context).height - 230).clamp(440.0, 680.0),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                          Expanded(flex: 6, child: live),
                          const SizedBox(width: 16),
                          Expanded(flex: 5, child: code),
                        ]),
                      ),
                    const SizedBox(height: 14),
                    Text.rich(
                      TextSpan(children: <InlineSpan>[
                        TextSpan(text: 'site/lib/examples/${ex.file}. To use it in your app, show it with '),
                        TextSpan(
                          text: 'Scene3DView(scene: e.scene, orbit: e.orbit, onFrame: e.tick)',
                          style: Type.mono(size: 12.5, color: Palette.dim),
                        ),
                        const TextSpan(text: '.'),
                      ]),
                      style: Type.sans(size: 13, color: Palette.faint),
                    ),
                    const SizedBox(height: 56),
                  ]),
                ),
                const Footer(),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
