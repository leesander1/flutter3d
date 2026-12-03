/// Source code with syntax colouring and a copy button.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A block of code, coloured for [language] (dart, yaml, bash, xml or
/// plain), with a copy button in the corner.
class CodeView extends StatefulWidget {
  const CodeView(this.code, {super.key, this.language = 'dart', this.expand = false});

  final String code;
  final String language;

  /// Fill the space given and scroll inside it (for a long file beside a
  /// live example) instead of growing to fit.
  final bool expand;

  @override
  State<CodeView> createState() => _CodeViewState();
}

class _CodeViewState extends State<CodeView> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final text = Text.rich(
      TextSpan(style: Type.mono(), children: highlight(widget.code.trimRight(), widget.language)),
      softWrap: false,
    );
    final body = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(18, 16, 56, 16),
      child: text,
    );
    return Container(
      decoration: BoxDecoration(
        color: Palette.code,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Palette.line),
      ),
      child: Stack(children: <Widget>[
        if (widget.expand) Positioned.fill(child: SingleChildScrollView(child: body)) else body,
        Positioned(
          top: 6,
          right: 6,
          child: Tooltip(
            message: _copied ? 'Copied' : 'Copy',
            child: IconButton(
              onPressed: _copy,
              iconSize: 17,
              color: _copied ? Palette.accent : Palette.faint,
              icon: Icon(_copied ? Icons.check : Icons.content_copy),
            ),
          ),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ highlighting

const Color _keyword = Color(0xFFFF7AD9);
const Color _type = Color(0xFF6FE3FF);
const Color _string = Color(0xFFB4E88C);
const Color _number = Color(0xFFFFB36B);
const Color _comment = Color(0xFF66728C);
const Color _annotation = Color(0xFFFFD580);

const Set<String> _dartKeywords = <String>{
  'abstract', 'as', 'assert', 'async', 'await', 'base', 'break', 'case', 'catch', 'class', 'const',
  'continue', 'default', 'deferred', 'do', 'dynamic', 'else', 'enum', 'export', 'extends',
  'extension', 'external', 'factory', 'false', 'final', 'finally', 'for', 'get', 'if', 'implements',
  'import', 'in', 'interface', 'is', 'late', 'library', 'mixin', 'new', 'null', 'on', 'operator',
  'part', 'required', 'rethrow', 'return', 'sealed', 'set', 'show', 'hide', 'static', 'super',
  'switch', 'sync', 'this', 'throw', 'true', 'try', 'typedef', 'var', 'void', 'when', 'while',
  'with', 'yield', 'int', 'double', 'bool', 'num', 'String',
};

final RegExp _dartToken = RegExp(
  r"(?<comment>//[^\n]*|/\*[\s\S]*?\*/)"
  r"|(?<string>r?'''[\s\S]*?'''|r?" '"""' r"[\s\S]*?" '"""' r"|r?'(?:\\.|[^'\\\n])*'|r?" '"' r'(?:\\.|[^"\\\n])*"' r")"
  r"|(?<annotation>@[A-Za-z_]\w*)"
  r"|(?<number>\b\d+(?:\.\d+)?(?:e[+-]?\d+)?\b)"
  r"|(?<word>[A-Za-z_]\w*)",
);

final RegExp _yamlToken = RegExp(
  r"(?<comment>#[^\n]*)|(?<key>^\s*[\w.-]+(?=:))|(?<string>'[^'\n]*'|" '"' r'[^"\n]*")|(?<number>\b\d[\w.+-]*\b)',
  multiLine: true,
);

final RegExp _bashToken = RegExp(
  r"(?<comment>#[^\n]*)|(?<string>'[^'\n]*'|" '"' r'[^"\n]*")|(?<flag>\s--?[\w-]+)|(?<command>^\s*[\w./-]+)',
  multiLine: true,
);

final RegExp _xmlToken = RegExp(r'(?<comment><!--[\s\S]*?-->)|(?<tag></?[\w:-]+>?|/?>)|(?<string>"[^"]*")');

/// The spans of [code] coloured for [language].
List<TextSpan> highlight(String code, String language) {
  final lang = language.toLowerCase();
  final (RegExp re, Color? Function(RegExpMatch m) colour) = switch (lang) {
    'yaml' || 'yml' => (
        _yamlToken,
        (m) => m.namedGroup('comment') != null
            ? _comment
            : m.namedGroup('key') != null
                ? _type
                : m.namedGroup('string') != null
                    ? _string
                    : _number
      ),
    'bash' || 'sh' || 'shell' || 'console' => (
        _bashToken,
        (m) => m.namedGroup('comment') != null
            ? _comment
            : m.namedGroup('string') != null
                ? _string
                : m.namedGroup('flag') != null
                    ? _number
                    : _type
      ),
    'xml' || 'html' => (
        _xmlToken,
        (m) => m.namedGroup('comment') != null
            ? _comment
            : m.namedGroup('tag') != null
                ? _keyword
                : _string
      ),
    'dart' || 'json' => (_dartToken, _dartColour),
    _ => (RegExp(r'(?!)'), (_) => null),
  };
  final spans = <TextSpan>[];
  var at = 0;
  for (final m in re.allMatches(code)) {
    if (m.start > at) spans.add(TextSpan(text: code.substring(at, m.start)));
    final c = colour(m);
    spans.add(TextSpan(
      text: m[0],
      style: c == null ? null : TextStyle(color: c, fontStyle: c == _comment ? FontStyle.italic : null),
    ));
    at = m.end;
  }
  if (at < code.length) spans.add(TextSpan(text: code.substring(at)));
  return spans;
}

Color? _dartColour(RegExpMatch m) {
  if (m.namedGroup('comment') != null) return _comment;
  if (m.namedGroup('string') != null) return _string;
  if (m.namedGroup('annotation') != null) return _annotation;
  if (m.namedGroup('number') != null) return _number;
  final w = m.namedGroup('word')!;
  if (_dartKeywords.contains(w)) return _keyword;
  if (w[0].toUpperCase() == w[0] && w[0] != '_') return _type;
  return null;
}
