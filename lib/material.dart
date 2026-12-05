/// Material widgets (the `material_ui` package) and flutter3d in one import.
///
/// Importing `package:material_ui/material_ui.dart` and `flutter3d.dart` side by
/// side clashes on two names: Flutter's `Matrix4` (from the 64-bit
/// `vector_math_64`) against the engine's (32-bit `vector_math`), and the
/// `Transform` widget against the engine's `Transform` component. This
/// library gives you both packages with the engine's meaning for each:
///
///     import 'package:flutter3d_engine/material.dart';
///
/// Need Flutter's `Transform` widget or 64-bit `Matrix4` as well? Import
/// them under a prefix: `import 'package:flutter/widgets.dart' as fw;` and
/// write `fw.Transform.rotate(...)`.
library;

export 'package:material_ui/material_ui.dart' hide Matrix4, Transform;

// Flutter keeps these three names: Colors (vector_math's colour helpers),
// and the engine's legacy CPU-lighting Material and Texture (use Surface and
// ImageTexture with Scene3D).
export 'flutter3d.dart' hide Colors, Material, Texture;
