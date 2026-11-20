/// Making [ImageTexture]s with Flutter: from a decoded image, from encoded
/// bytes (PNG, JPEG, ...), or by painting one.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'gltf_loader.dart';
import 'image_texture.dart';

/// The pixels of [image] as a texture.
Future<ImageTexture> textureFromImage(ui.Image image, {bool repeat = true}) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  if (data == null) throw StateError('could not read the image\'s pixels');
  return ImageTexture(image.width, image.height, data.buffer.asUint8List(), repeat: repeat);
}

/// Decode [bytes] (any format Flutter reads) into a texture.
Future<ImageTexture> textureFromBytes(Uint8List bytes, {bool repeat = true}) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  try {
    return await textureFromImage(frame.image, repeat: repeat);
  } finally {
    frame.image.dispose();
    codec.dispose();
  }
}

/// Paint a [width] x [height] texture with a canvas: text, gradients,
/// decals, anything Flutter can draw.
Future<ImageTexture> paintTexture(
    int width, int height, void Function(ui.Canvas canvas, ui.Size size) paint,
    {bool repeat = false}) async {
  final recorder = ui.PictureRecorder();
  paint(ui.Canvas(recorder), ui.Size(width.toDouble(), height.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  try {
    return await textureFromImage(image, repeat: repeat);
  } finally {
    image.dispose();
  }
}

/// Decode the images a glTF model's materials point at (base color, normal,
/// metallic-roughness, emissive, occlusion) and set them on its surfaces. Call once
/// after `loadGlb` / `loadGltf`; a map that is missing or fails to decode is
/// left unset.
Future<void> decodeGltfTextures(GltfModel model) async {
  final cache = <Uint8List, ImageTexture?>{};
  Future<ImageTexture?> decode(Uint8List? bytes) async {
    if (bytes == null) return null;
    if (!cache.containsKey(bytes)) {
      try {
        cache[bytes] = await textureFromBytes(bytes);
      } catch (_) {
        cache[bytes] = null;
      }
    }
    return cache[bytes];
  }

  // One texture per image and wrap modes (they share the decoded pixels).
  final wrapped = <(ImageTexture, TextureWrap, TextureWrap), ImageTexture>{};
  Future<ImageTexture?> map(GltfPrimitive p, Uint8List? bytes, int k) async {
    final t = await decode(bytes);
    if (t == null || k >= p.imageWraps.length) return t;
    final (u, v) = p.imageWraps[k];
    if (u == t.wrapU && v == t.wrapV) return t;
    return wrapped[(t, u, v)] ??= t.withWrap(u, v);
  }

  for (final node in model.nodes) {
    for (final p in node.primitives) {
      final s = p.surface;
      s.texture = await map(p, p.baseColorImage, 0) ?? s.texture;
      s.normalMap = await map(p, p.normalImage, 1) ?? s.normalMap;
      s.roughnessMap = await map(p, p.metallicRoughnessImage, 2) ?? s.roughnessMap;
      s.emissiveMap = await map(p, p.emissiveImage, 3) ?? s.emissiveMap;
      s.occlusionMap = await map(p, p.occlusionImage, 4) ?? s.occlusionMap;
    }
  }
}
