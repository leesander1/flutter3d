// RTS game template tool.
//
// The engine ships a ready-to-run real-time-strategy starter in
// `templates/rts_game/`: a deterministic lockstep simulation, map
// generation, pathfinding, fog of war, an AI opponent, live PvP over a
// relay, save/load, an isometric renderer and a HUD. It is the base of the
// Polis game with the game-specific names taken out, in the way Very Good
// CLI's game template is a real, tested project you start from.
//
// Two commands:
//
//   dart run tool/rts_template.dart create <name> [options]
//       Start a new game from the template.
//         --out <dir>      Where to put it (default: ./<name>)
//         --title <text>   Display name (default: derived from <name>)
//         --prefix <Name>  Class prefix replacing `Rts` (default: keep Rts)
//         --org <id>       Bundle id prefix for `flutter create`
//                          (default: com.example)
//         --platforms <l>  Platforms for `flutter create`
//                          (default: web,macos)
//         --engine <ref>   flutter3d dependency: a path, or a git URL
//                          (default: the path to this engine checkout)
//         --no-flutter     Copy and rename only; skip `flutter create`
//                          and `flutter pub get`
//
//   dart run tool/rts_template.dart sync <polis-dir>
//       Rebuild templates/rts_game from a Polis checkout (maintainers: run
//       this after Polis gains something the template should have, then run
//       the template's tests).
//
// Run it with the Dart that ships in your Flutter SDK (`flutter/bin/dart`);
// a separate, older Dart on the PATH may refuse the package's SDK constraint.
//
// Written in Dart, unlike most CLI tools, because anyone using a Flutter
// template already has the Dart SDK and nothing else is guaranteed.
import 'dart:io';

const String kTemplateName = 'rts_game';
const String kTemplateTitle = 'RTS Game';
const String kTemplatePrefix = 'Rts';

/// File types that are read, renamed inside, and written back.
const Set<String> _text = <String>{
  '.dart', '.yaml', '.yml', '.md', '.go', '.mod', '.sum', '.html', '.json',
  '.txt', '.gitignore', '',
};

void main(List<String> args) {
  if (args.isEmpty) _usage();
  switch (args.first) {
    case 'create':
      _create(args.sublist(1));
    case 'sync':
      _sync(args.sublist(1));
    default:
      _usage();
  }
}

Never _usage([String? error]) {
  if (error != null) stderr.writeln('error: $error\n');
  stderr.writeln('usage:\n'
      '  dart run tool/rts_template.dart create <name> [--out dir] '
      '[--title text] [--prefix Name] [--org id] [--platforms list] '
      '[--engine path-or-git-url] [--no-flutter]\n'
      '  dart run tool/rts_template.dart sync <polis-dir>');
  exit(64);
}

/// The engine checkout this script lives in.
Directory get _engineRoot => File.fromUri(Platform.script).parent.parent;

Directory get _templateDir =>
    Directory('${_engineRoot.path}/templates/$kTemplateName');

String _ext(String path) {
  final name = path.split(Platform.pathSeparator).last;
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? (name.startsWith('.') ? name : '') : name.substring(dot);
}

String _titleOf(String snake) => snake
    .split('_')
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1))
    .join(' ');

/// Copy [from] into [to], passing every relative path through [rename] and
/// every text file's contents through [rewrite]. [skip] drops paths.
int _copyTree(
  Directory from,
  Directory to, {
  required bool Function(String relative) skip,
  required String Function(String relative) rename,
  required String Function(String relative, String content) rewrite,
}) {
  int count = 0;
  for (final entity in from.listSync(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final rel = entity.path.substring(from.path.length + 1);
    if (skip(rel)) continue;
    final out = File('${to.path}/${rename(rel)}')
      ..parent.createSync(recursive: true);
    if (_text.contains(_ext(rel))) {
      out.writeAsStringSync(rewrite(rel, entity.readAsStringSync()));
    } else {
      out.writeAsBytesSync(entity.readAsBytesSync());
    }
    count++;
  }
  return count;
}

// ------------------------------------------------------------------ create

void _create(List<String> args) {
  String? name, out, title, prefix, engine;
  var org = 'com.example', platforms = 'web,macos';
  var runFlutter = true;
  for (int i = 0; i < args.length; i++) {
    final a = args[i];
    String value() => i + 1 < args.length ? args[++i] : _usage('$a needs a value');
    switch (a) {
      case '--out':
        out = value();
      case '--title':
        title = value();
      case '--prefix':
        prefix = value();
      case '--org':
        org = value();
      case '--platforms':
        platforms = value();
      case '--engine':
        engine = value();
      case '--no-flutter':
        runFlutter = false;
      default:
        if (a.startsWith('-') || name != null) _usage('unexpected "$a"');
        name = a;
    }
  }
  if (name == null) _usage('missing project name');
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(name)) {
    _usage('"$name" is not a valid Dart package name (lower_snake_case)');
  }
  if (prefix != null && !RegExp(r'^[A-Z][A-Za-z0-9]*$').hasMatch(prefix)) {
    _usage('--prefix must be UpperCamelCase, e.g. Dune');
  }
  final template = _templateDir;
  if (!template.existsSync()) {
    _usage('template not found at ${template.path}');
  }
  final target = Directory(out ?? name).absolute;
  if (target.existsSync() && target.listSync().isNotEmpty) {
    _usage('${target.path} already exists and is not empty');
  }
  final displayTitle = title ?? _titleOf(name);
  final classPrefix = prefix ?? kTemplatePrefix;
  final lowerPrefix = classPrefix[0].toLowerCase() + classPrefix.substring(1);

  // flutter3d dependency: a git URL, or a path (absolute, so the project
  // can live anywhere).
  final engineRef = engine ?? _engineRoot.absolute.path;
  final isGit = engineRef.contains('://') || engineRef.startsWith('git@');
  final dependency = isGit
      ? '  flutter3d_engine:\n    git:\n      url: $engineRef'
      : '  flutter3d_engine:\n    path: ${Directory(engineRef).absolute.path}';

  String rewrite(String rel, String s) {
    if (rel == 'pubspec.yaml') {
      s = s.replaceFirst(
          RegExp(r'  flutter3d_engine:\n    path: [^\n]+'), dependency);
    }
    s = s
        .replaceAll(kTemplateName, name!)
        .replaceAll(kTemplateTitle, displayTitle)
        .replaceAll(kTemplateTitle.toUpperCase(), displayTitle.toUpperCase());
    if (classPrefix != kTemplatePrefix) {
      // `RtsUnit` -> `DuneUnit`, `rtsMoveUnit` -> `duneMoveUnit`.
      s = s
          .replaceAllMapped(RegExp('\\b$kTemplatePrefix(?=[A-Z])'),
              (_) => classPrefix)
          .replaceAllMapped(
              RegExp('\\b${kTemplatePrefix.toLowerCase()}(?=[A-Z])'),
              (_) => lowerPrefix);
    }
    return s;
  }

  final files = _copyTree(
    template,
    target,
    skip: (rel) =>
        rel.startsWith('build/') ||
        rel.startsWith('.dart_tool/') ||
        rel == 'pubspec.lock',
    rename: (rel) => rel.replaceAll(kTemplateName, name!),
    rewrite: rewrite,
  );
  stdout.writeln('Created ${target.path} ($files files) from the RTS template.');

  if (runFlutter) {
    void run(List<String> cmd) {
      stdout.writeln('> flutter ${cmd.join(' ')}');
      final r = Process.runSync('flutter', cmd,
          workingDirectory: target.path, runInShell: true);
      if (r.exitCode != 0) {
        stderr
          ..writeln(r.stdout)
          ..writeln(r.stderr)
          ..writeln('flutter ${cmd.first} failed; the project files are in '
              'place, so fix the cause and run it again.');
        exit(r.exitCode);
      }
    }

    run(<String>[
      'create', '--project-name', name, '--org', org, '--platforms',
      platforms, '.',
    ]);
    run(<String>['pub', 'get']);
  }
  stdout.writeln('\nNext:\n'
      '  cd ${target.path}\n'
      '  flutter test          # the template\'s suite should pass as is\n'
      '  flutter run -d chrome\n'
      'Then make it yours: start with lib/src/content.dart (units, buildings,\n'
      'research) and lib/src/models.dart (their 3D models). See README.md.');
}

// -------------------------------------------------------------------- sync

void _sync(List<String> args) {
  if (args.length != 1) _usage('sync takes the path to a Polis checkout');
  final polis = Directory(args.single).absolute;
  if (!File('${polis.path}/lib/src/sim.dart').existsSync()) {
    _usage('${polis.path} does not look like a Polis checkout');
  }
  final target = _templateDir;
  // Keep the hand-written files; replace everything that comes from Polis.
  const keep = <String>{'README.md', '.gitignore'};
  if (target.existsSync()) {
    for (final e in target.listSync()) {
      final name = e.path.split(Platform.pathSeparator).last;
      if (keep.contains(name)) continue;
      e.deleteSync(recursive: true);
    }
  }

  const roots = <String>['lib/', 'test/', 'relay/', 'assets/', 'tool/bench_sim.dart'];
  const files = <String>{'pubspec.yaml', 'analysis_options.yaml'};
  bool skip(String rel) {
    if (rel == 'relay/README.md') return true; // deployment notes, not template
    if (rel.endsWith('.iml') || rel.endsWith('.DS_Store')) return true;
    if (files.contains(rel)) return false;
    return !roots.any(rel.startsWith);
  }

  String rewrite(String rel, String s) {
    // Private deployment details never go into the template.
    s = s
        .replaceAll(RegExp(r'wss://[A-Za-z0-9.\-]+/ws'), 'ws://localhost:8787/ws')
        .replaceAll(RegExp(r'module github\.com/[^\n]+'),
            'module example.com/$kTemplateName/relay');
    s = s.split('\n').where((l) => !l.contains('sanderai-workspaces')).join('\n');
    // Names: GreekContent -> GameContent, PolisUnit -> RtsUnit,
    // polisMoveUnit -> rtsMoveUnit, package/file names -> rts_game.
    s = s
        .replaceAll('GreekContent', 'GameContent')
        .replaceAll('package:polis/', 'package:$kTemplateName/')
        .replaceAll('POLIS_', 'RTS_')
        .replaceAll('POLIS', kTemplateTitle.toUpperCase())
        .replaceAllMapped(RegExp(r'Polis(?=[A-Z])'), (_) => kTemplatePrefix)
        .replaceAllMapped(RegExp(r'polis(?=[A-Z])'), (_) => 'rts')
        .replaceAll('polis_', 'rts_')
        .replaceAllMapped(RegExp(r'\bPolis\b'), (_) => kTemplateTitle)
        .replaceAllMapped(RegExp(r'\bpolis\b'), (_) => kTemplateName);
    if (rel == 'pubspec.yaml') {
      s = s
          .replaceFirst(RegExp(r'description: >\n(  [^\n]*\n)+'),
              'description: >\n'
                  '  A real-time strategy game on the flutter3d engine: deterministic\n'
                  '  lockstep simulation, AI skirmish and live PvP. Web + native.\n')
          .replaceFirst(RegExp(r'version: [^\n]+'), 'version: 0.1.0+1')
          .replaceFirst(RegExp(r'  flutter3d_engine:\n    path: [^\n]+'),
              '  flutter3d_engine:\n    path: ../..');
    }
    return s;
  }

  final count = _copyTree(
    polis,
    target,
    skip: skip,
    rename: (rel) => rel.replaceAll('polis_', 'rts_'),
    rewrite: rewrite,
  );
  stdout.writeln('Synced $count files into ${target.path}.\n'
      'Now run: (cd ${target.path} && flutter pub get && flutter analyze && flutter test)');
}
