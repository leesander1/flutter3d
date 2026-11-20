/// Flutter's widgets library and flutter3d in one import, without the
/// `Matrix4` and `Transform` clashes (see `material.dart` for details).
library;

export 'package:flutter/widgets.dart' hide Matrix4, Transform;

// Flutter keeps `Texture` (its widget); use the engine's ImageTexture.
export 'flutter3d.dart' hide Texture;
