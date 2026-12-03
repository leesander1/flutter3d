/// Markdown drawn as Flutter widgets: headings with anchors, code with
/// colouring, tables, lists, images, and `<!-- live: id -->` comments that
/// become running examples.
library;

import 'package:flutter/gestures.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../code_view.dart';
import '../examples.dart';
import '../theme.dart';

/// A heading of the document, for the page's table of contents.
class Heading {
  Heading(this.level, this.text, this.id);
  final int level;
  final String text, id;
  final GlobalKey key = GlobalKey();
}

/// GitHub's anchor for a heading: lower case, punctuation dropped, spaces
/// to dashes.
String anchorFor(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 _-]'), '').trim().replaceAll(RegExp(r'\s'), '-');

final RegExp _live = RegExp(r'^<!--\s*live:\s*([\w-]+)\s*-->');

/// A parsed document and the widgets for it.
///
/// [onLink] receives every link's raw href; [imageFor] maps an image's
/// src to an asset or URL (or null to drop it). Call [dispose] when done:
/// the links' tap recognizers live here.
class MarkdownDoc {
  MarkdownDoc(String source, {required this.onLink, required this.imageFor}) {
    nodes = md.Document(extensionSet: md.ExtensionSet.gitHubWeb, encodeHtml: false)
        .parseLines(source.replaceAll('\r\n', '\n').split('\n'));
    for (final n in nodes) {
      if (n is md.Element && RegExp(r'^h[1-4]$').hasMatch(n.tag)) {
        final text = n.textContent;
        var id = anchorFor(text);
        // Repeated headings get -1, -2 like GitHub's.
        var k = 1;
        final base = id;
        while (headings.any((h) => h.id == id)) {
          id = '$base-${k++}';
        }
        headings.add(Heading(int.parse(n.tag[1]), text, id));
      }
    }
  }

  late final List<md.Node> nodes;
  final List<Heading> headings = <Heading>[];
  final void Function(String href) onLink;
  final String? Function(String src) imageFor;
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  /// The first heading's text: the page's own title.
  String? get title => headings.isEmpty ? null : headings.first.text;

  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  // ------------------------------------------------------------- styles

  static final TextStyle body = Type.sans(size: 16, color: const Color(0xFFC9D2E3), height: 1.72);

  TextStyle _headingStyle(int level) => switch (level) {
        1 => Type.display(40).copyWith(height: 1.15),
        2 => Type.sans(size: 27, weight: FontWeight.w700, height: 1.3).copyWith(letterSpacing: -0.5),
        3 => Type.sans(size: 20, weight: FontWeight.w600, height: 1.35),
        _ => Type.sans(size: 17, weight: FontWeight.w600, height: 1.4),
      };

  // ------------------------------------------------------------- blocks

  /// The document's widgets, top to bottom.
  List<Widget> build(BuildContext context) {
    _headingIndex = 0;
    return <Widget>[for (final n in nodes) ..._block(context, n)];
  }

  int _headingIndex = 0;

  Iterable<Widget> _block(BuildContext context, md.Node n) sync* {
    if (n is md.Text) {
      final m = _live.firstMatch(n.text.trim());
      if (m != null) {
        final ex = exampleById(m.group(1)!);
        if (ex != null) {
          yield Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: AspectRatio(aspectRatio: 16 / 9, child: LiveView(ex)),
          );
        }
      } else if (!n.text.trim().startsWith('<!--')) {
        yield _para(<md.Node>[n]);
      }
      return;
    }
    final e = n as md.Element;
    switch (e.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final level = int.parse(e.tag[1]);
        final h = level <= 4 && _headingIndex < headings.length ? headings[_headingIndex++] : null;
        yield Padding(
          key: h?.key,
          padding: EdgeInsets.only(top: level == 1 ? 0 : (level == 2 ? 44 : 28), bottom: level == 1 ? 18 : 12),
          child: Text.rich(TextSpan(children: _inlines(e.children, _headingStyle(level)))),
        );
      case 'p':
        final kids = e.children ?? const <md.Node>[];
        if (kids.length == 1 && kids.first is md.Element && (kids.first as md.Element).tag == 'img') {
          yield _image(kids.first as md.Element, block: true);
        } else {
          yield _para(kids);
        }
      case 'pre':
        final code = e.children?.whereType<md.Element>().firstOrNull;
        final lang = (code?.attributes['class'] ?? '').replaceFirst('language-', '');
        yield Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: CodeView(code?.textContent ?? e.textContent, language: lang.isEmpty ? 'plain' : lang),
        );
      case 'ul' || 'ol':
        yield _list(context, e);
      case 'blockquote':
        yield Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.fromLTRB(18, 4, 12, 4),
          decoration: const BoxDecoration(border: Border(left: BorderSide(color: Palette.accent, width: 3))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[for (final c in e.children ?? const <md.Node>[]) ..._block(context, c)],
          ),
        );
      case 'table':
        yield _table(e);
      case 'hr':
        yield const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Divider(color: Palette.line));
      default:
        yield _para(<md.Node>[e]);
    }
  }

  Widget _para(List<md.Node> kids) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text.rich(TextSpan(children: _inlines(kids, body))),
      );

  static const Set<String> _blockTags = <String>{
    'p', 'ul', 'ol', 'pre', 'blockquote', 'table', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr',
  };

  Widget _list(BuildContext context, md.Element list) {
    final ordered = list.tag == 'ol';
    var n = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    final items = <Widget>[];
    for (final li in (list.children ?? const <md.Node>[]).whereType<md.Element>()) {
      final kids = li.children ?? const <md.Node>[];
      // A tight item is inline content; a loose one holds paragraphs and
      // maybe a nested list.
      final blocks = <Widget>[];
      var run = <md.Node>[];
      void flush() {
        if (run.isNotEmpty) blocks.add(Text.rich(TextSpan(children: _inlines(run, body))));
        run = <md.Node>[];
      }

      for (final k in kids) {
        if (k is md.Element && _blockTags.contains(k.tag)) {
          flush();
          if (k.tag == 'p') {
            blocks.add(Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text.rich(TextSpan(children: _inlines(k.children ?? const <md.Node>[], body))),
            ));
          } else {
            blocks.addAll(_block(context, k));
          }
        } else {
          run.add(k);
        }
      }
      flush();
      final marker = ordered ? '${n++}.' : '•';
      items.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          SizedBox(
            width: ordered ? 28 : 20,
            child: Text(marker, style: body.copyWith(color: ordered ? Palette.dim : Palette.accent)),
          ),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: blocks)),
        ]),
      ));
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8, left: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: items),
    );
  }

  Widget _table(md.Element table) {
    final rows = <TableRow>[];
    for (final section in (table.children ?? const <md.Node>[]).whereType<md.Element>()) {
      final head = section.tag == 'thead';
      for (final tr in (section.children ?? const <md.Node>[]).whereType<md.Element>()) {
        rows.add(TableRow(
          decoration: BoxDecoration(
            color: head ? Palette.raised : null,
            border: const Border(bottom: BorderSide(color: Palette.line)),
          ),
          children: <Widget>[
            for (final cell in (tr.children ?? const <md.Node>[]).whereType<md.Element>())
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Text.rich(TextSpan(
                  children: _inlines(
                    cell.children ?? const <md.Node>[],
                    head ? Type.sans(size: 14, weight: FontWeight.w600) : body.copyWith(fontSize: 14.5, height: 1.5),
                  ),
                )),
              ),
          ],
        ));
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    final cols = rows.map((r) => r.children.length).reduce((a, b) => a > b ? a : b);
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (r.children.length < cols) {
        rows[i] = TableRow(
          decoration: r.decoration,
          children: <Widget>[...r.children, for (var k = r.children.length; k < cols; k++) const SizedBox()],
        );
      }
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border.all(color: Palette.line),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              defaultVerticalAlignment: TableCellVerticalAlignment.top,
              children: rows,
            ),
          ),
        ),
      ),
    );
  }

  Widget _image(md.Element img, {bool block = false}) {
    final src = imageFor(img.attributes['src'] ?? '');
    if (src == null) return const SizedBox.shrink();
    final alt = img.attributes['alt'] ?? '';
    final image = src.startsWith('http')
        ? Image.network(src, semanticLabel: alt)
        : Image.asset(src, semanticLabel: alt, errorBuilder: (_, _, _) => const SizedBox.shrink());
    if (!block) return image;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 520), child: image),
        ),
      ),
    );
  }

  // ------------------------------------------------------------- inline

  List<InlineSpan> _inlines(List<md.Node>? nodes, TextStyle style, {TapGestureRecognizer? link}) => <InlineSpan>[
        for (final n in nodes ?? const <md.Node>[]) _inline(n, style, link),
      ];

  InlineSpan _inline(md.Node n, TextStyle style, TapGestureRecognizer? link) {
    if (n is md.Text) {
      // Inline HTML the docs use as text (<key>) stays as written.
      return TextSpan(text: n.text, style: style, recognizer: link);
    }
    final e = n as md.Element;
    switch (e.tag) {
      case 'strong':
        return TextSpan(children: _inlines(e.children, style.copyWith(fontWeight: FontWeight.w700, color: Palette.text), link: link));
      case 'em':
        return TextSpan(children: _inlines(e.children, style.copyWith(fontStyle: FontStyle.italic), link: link));
      case 'del':
        return TextSpan(children: _inlines(e.children, style.copyWith(decoration: TextDecoration.lineThrough), link: link));
      case 'code':
        return TextSpan(
          text: ' ${e.textContent} ',
          recognizer: link,
          style: Type.mono(size: (style.fontSize ?? 16) * 0.86, color: link != null ? Palette.accent : const Color(0xFFFFC9EE))
              .copyWith(backgroundColor: const Color(0xFF141C30), height: style.height),
        );
      case 'a':
        final href = e.attributes['href'] ?? '';
        final r = TapGestureRecognizer()..onTap = () => onLink(href);
        _recognizers.add(r);
        return TextSpan(
          children: _inlines(
            e.children,
            style.copyWith(color: Palette.accent, decoration: TextDecoration.underline, decorationColor: const Color(0x556FE3FF)),
            link: r,
          ),
        );
      case 'img':
        return WidgetSpan(child: _image(e));
      case 'br':
        return const TextSpan(text: '\n');
      case 'input':
        return TextSpan(text: e.attributes.containsKey('checked') ? '☑ ' : '☐ ', style: style);
      default:
        return TextSpan(children: _inlines(e.children, style, link: link));
    }
  }
}
