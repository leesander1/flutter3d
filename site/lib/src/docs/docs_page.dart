/// A page of the docs: the section list on the left, the document in the
/// middle, and its headings on the right.
library;

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../shell.dart';
import '../theme.dart';
import 'markdown_view.dart';
import 'registry.dart';

class DocsPage extends StatefulWidget {
  const DocsPage({super.key, required this.page, this.anchor});

  final DocPage page;

  /// A heading to scroll to once loaded.
  final String? anchor;

  @override
  State<DocsPage> createState() => _DocsPageState();
}

class _DocsPageState extends State<DocsPage> {
  final ScrollController _scroll = ScrollController();
  MarkdownDoc? _doc;
  String? _error;
  String? _active;

  @override
  void initState() {
    super.initState();
    _load();
    _scroll.addListener(_track);
  }

  @override
  void dispose() {
    _doc?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final text = await rootBundle.loadString(widget.page.asset);
      if (!mounted) return;
      setState(() => _doc = MarkdownDoc(text, onLink: _onLink, imageFor: _imageFor));
      if (widget.anchor != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _jumpTo(widget.anchor!, animate: false));
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  String? _imageFor(String src) {
    if (src.startsWith('http')) return src;
    final path = resolveRepoPath(widget.page.repoPath, src);
    if (path.contains('media/')) return 'assets/media/${path.split('/').last}';
    return null;
  }

  void _onLink(String href) {
    if (href.startsWith('#')) {
      _jumpTo(href.substring(1));
      return;
    }
    if (href.startsWith('http') || href.startsWith('mailto:')) {
      go(context, href);
      return;
    }
    final hash = href.indexOf('#');
    final file = hash < 0 ? href : href.substring(0, hash);
    final anchor = hash < 0 ? '' : href.substring(hash);
    final path = resolveRepoPath(widget.page.repoPath, file);
    final doc = docByRepoPath(path);
    if (doc != null) {
      go(context, '/docs/${doc.slug}$anchor');
    } else {
      // Source files, tests and the like: open them on GitHub.
      final kind = path.contains('.') ? 'blob' : 'tree';
      go(context, '$kRepoUrl/$kind/main/$path');
    }
  }

  void _jumpTo(String id, {bool animate = true}) {
    final doc = _doc;
    if (doc == null) return;
    for (final h in doc.headings) {
      if (h.id == id && h.key.currentContext != null) {
        Scrollable.ensureVisible(
          h.key.currentContext!,
          duration: animate ? const Duration(milliseconds: 450) : Duration.zero,
          curve: Curves.easeInOutCubic,
          alignment: 0.02,
        );
        return;
      }
    }
  }

  /// Underline the heading nearest the top of the view.
  void _track() {
    final doc = _doc;
    if (doc == null) return;
    String? active;
    for (final h in doc.headings) {
      final box = h.key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (box.localToGlobal(Offset.zero).dy < 160) active = h.id;
    }
    if (active != _active) setState(() => _active = active);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 900;
    final showToc = width >= 1240;
    final page = widget.page;
    final i = kDocs.indexOf(page);
    final prev = i > 0 ? kDocs[i - 1] : null;
    final next = i < kDocs.length - 1 ? kDocs[i + 1] : null;

    final content = _doc == null
        ? Padding(
            padding: const EdgeInsets.only(top: 80),
            child: Center(
              child: _error == null
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : Text('This page is missing from the build. Run tool/sync.sh.', style: Type.sans(color: Palette.dim)),
            ),
          )
        : SelectionArea(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              Text(page.section.toUpperCase(), style: Type.kicker(Palette.accent)),
              const SizedBox(height: 14),
              ..._doc!.build(context),
              const SizedBox(height: 48),
              const Divider(color: Palette.line),
              const SizedBox(height: 20),
              Row(children: <Widget>[
                if (prev != null) _PageLink(prev, back: true),
                const Spacer(),
                if (next != null) _PageLink(next),
              ]),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => go(context, '$kRepoUrl/edit/main/${page.repoPath}'),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: Text('Edit this page on GitHub', style: Type.sans(size: 13, color: Palette.dim)),
                  style: TextButton.styleFrom(foregroundColor: Palette.dim),
                ),
              ),
            ]),
          );

    return Title(
      title: '${page.title} · flutter3d',
      color: Palette.accent,
      child: Scaffold(
        drawer: narrow ? Drawer(backgroundColor: Palette.panel, child: SafeArea(child: _Sidebar(current: page))) : null,
        body: Column(children: <Widget>[
          Builder(
            builder: (context) => TopBar(
              current: 'docs',
              onMenu: narrow ? () => Scaffold.of(context).openDrawer() : null,
            ),
          ),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              if (!narrow)
                Container(
                  width: 260,
                  decoration: const BoxDecoration(border: Border(right: BorderSide(color: Palette.line))),
                  child: _Sidebar(current: page),
                ),
              Expanded(
                child: Scrollbar(
                  controller: _scroll,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    child: Column(children: <Widget>[
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 780),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(narrow ? 20 : 48, 40, narrow ? 20 : 48, 64),
                            child: content,
                          ),
                        ),
                      ),
                      const Footer(),
                    ]),
                  ),
                ),
              ),
              if (showToc && _doc != null)
                SizedBox(width: 240, child: _Toc(doc: _doc!, active: _active, onTap: _jumpTo)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.current});
  final DocPage current;

  @override
  Widget build(BuildContext context) {
    final sections = <String>{for (final d in kDocs) d.section};
    return ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 28), children: <Widget>[
      for (final s in sections) ...<Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Text(s.toUpperCase(), style: Type.kicker(Palette.faint).copyWith(fontSize: 11)),
        ),
        for (final d in kDocs.where((d) => d.section == s)) _NavItem(d.title, '/docs/${d.slug}', on: d == current),
        if (s == 'Reference') ...<Widget>[
          const _NavItem('API reference ↗', '/api/index.html'),
          const _NavItem('Live examples', '/examples'),
        ],
        const SizedBox(height: 22),
      ],
    ]);
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem(this.label, this.to, {this.on = false});
  final String label, to;
  final bool on;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: on ? const Color(0x146FE3FF) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              if (Scaffold.maybeOf(context)?.isDrawerOpen ?? false) Navigator.of(context).pop();
              go(context, to);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Text(label,
                  style: Type.sans(size: 14.5, weight: on ? FontWeight.w600 : FontWeight.w400, color: on ? Palette.accent : Palette.dim)),
            ),
          ),
        ),
      );
}

class _Toc extends StatelessWidget {
  const _Toc({required this.doc, required this.active, required this.onTap});
  final MarkdownDoc doc;
  final String? active;
  final void Function(String id) onTap;

  @override
  Widget build(BuildContext context) {
    final items = doc.headings.where((h) => h.level == 2 || h.level == 3).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    return ListView(padding: const EdgeInsets.fromLTRB(8, 44, 24, 24), children: <Widget>[
      Text('ON THIS PAGE', style: Type.kicker(Palette.faint).copyWith(fontSize: 11)),
      const SizedBox(height: 12),
      for (final h in items)
        InkWell(
          onTap: () => onTap(h.id),
          child: Padding(
            padding: EdgeInsets.only(left: h.level == 3 ? 14 : 0, top: 5, bottom: 5),
            child: Text(h.text,
                style: Type.sans(
                  size: 13,
                  height: 1.35,
                  color: h.id == active ? Palette.accent : (h.level == 3 ? Palette.faint : Palette.dim),
                )),
          ),
        ),
    ]);
  }
}

class _PageLink extends StatelessWidget {
  const _PageLink(this.page, {this.back = false});
  final DocPage page;
  final bool back;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => go(context, '/docs/${page.slug}'),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: back ? CrossAxisAlignment.start : CrossAxisAlignment.end, children: <Widget>[
            Text(back ? 'Previous' : 'Next', style: Type.sans(size: 12, color: Palette.faint)),
            const SizedBox(height: 4),
            Text(back ? '← ${page.title}' : '${page.title} →',
                style: Type.sans(size: 15, weight: FontWeight.w600, color: Palette.accent)),
          ]),
        ),
      );
}
