/// The flutter3d website: the landing page, the docs and the live examples,
/// all one Flutter web app drawn with the engine itself. The API reference
/// is `dart doc` output served beside it at /api/.
library;

import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:material_ui/material_ui.dart';

import 'src/docs/docs_page.dart';
import 'src/docs/registry.dart';
import 'src/examples.dart';
import 'src/examples_page.dart';
import 'src/home/home_page.dart';
import 'src/shell.dart';
import 'src/theme.dart';

void main() {
  // Real paths (/docs/physics), not /#/docs/physics. The host serves
  // index.html for every path it has no file for (see web/_redirects).
  usePathUrlStrategy();
  runApp(const SiteApp());
}

class SiteApp extends StatelessWidget {
  const SiteApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'flutter3d',
        debugShowCheckedModeBanner: false,
        theme: siteTheme(),
        onGenerateRoute: (settings) => _route(settings.name ?? '/', settings),
      );
}

Route<void> _route(String name, RouteSettings settings) {
  final uri = Uri.parse(name);
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final anchor = uri.fragment.isEmpty ? null : uri.fragment;
  Widget page;
  if (segs.isEmpty) {
    page = const HomePage();
  } else if (segs.first == 'docs') {
    final doc = docBySlug(segs.length > 1 ? segs[1] : 'getting-started');
    page = doc == null ? const _NotFound() : DocsPage(key: ValueKey<String>(doc.slug), page: doc, anchor: anchor);
  } else if (segs.first == 'examples') {
    final ex = segs.length > 1 ? exampleById(segs[1]) : kExamples.first;
    page = ex == null ? const _NotFound() : ExamplesPage(key: ValueKey<String>(ex.id), example: ex);
  } else {
    page = const _NotFound();
  }
  return PageRouteBuilder<void>(
    settings: settings,
    pageBuilder: (_, _, _) => page,
    transitionDuration: const Duration(milliseconds: 180),
    transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
  );
}

class _NotFound extends StatelessWidget {
  const _NotFound();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: <Widget>[
          const TopBar(),
          Expanded(
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Text('404', style: Type.display(96).copyWith(color: Palette.accent)),
                const SizedBox(height: 12),
                Text('There is nothing at this address.', style: Type.sans(size: 18, color: Palette.dim)),
                const SizedBox(height: 24),
                FilledButton(onPressed: () => go(context, '/'), child: const Text('Go home')),
              ]),
            ),
          ),
        ]),
      );
}
