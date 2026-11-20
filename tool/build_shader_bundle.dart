#!/usr/bin/env dart
/// Dart wrapper for `shaders/build_bundle.sh` — runs the shader bundle build
/// in a portable way (usable from `dart run tool/build_shader_bundle.dart`).
///
/// This avoids shell portability issues on Windows and makes it easy to hook
/// into CI via `dart run tool/build_shader_bundle.dart`.
library;

import 'dart:convert';
import 'dart:io';

void main(List<String> args) async {
  final scriptDir = File(Platform.script.toFilePath()).parent;
  final repoRoot = scriptDir.parent;
  final shScript = File('${repoRoot.path}/shaders/build_bundle.sh');

  if (!await shScript.exists()) {
    stderr.writeln('Error: ${shScript.path} not found');
    exit(1);
  }

  // Make executable if needed
  try {
    await Process.run('chmod', <String>['+x', shScript.path]);
  } catch (_) {}

  // Allow IMPELLERC override from env
  final env = <String, String>{...Platform.environment};
  if (args.contains('--impellerc')) {
    final idx = args.indexOf('--impellerc');
    if (idx + 1 < args.length) {
      env['IMPELLERC'] = args[idx + 1];
    }
  }

  final process = await Process.start(
    shScript.path,
    [],
    workingDirectory: repoRoot.path,
    environment: env,
    runInShell: true,
  );

  // Stream output
  process.stdout.transform(utf8.decoder).listen(stdout.write);
  process.stderr.transform(utf8.decoder).listen(stderr.write);

  final exitCode = await process.exitCode;
  if (exitCode != 0) {
    stderr.writeln('\nShader bundle build failed with exit code $exitCode');
  } else {
    stdout.writeln('\nShader bundle built successfully.');
  }
  exit(exitCode);
}