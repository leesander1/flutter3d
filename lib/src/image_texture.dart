/// Image textures — pixels laid over a mesh by its UVs.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// How a texture is sampled outside 0..1 along one axis (glTF's sampler
/// `wrapS` / `wrapT`).
enum TextureWrap {
  /// Tile: 1.25 reads the same texel as 0.25.
  repeat,

  /// Stretch the edge texel.
  clamp,

  /// Tile, flipping every other copy.
  mirror,
}

/// An image as plain RGBA bytes (8 bits a channel, straight alpha, rows top
/// to bottom). Pure data, so it works on every target and in tests; see
/// `texture_tools.dart` for making one from a Flutter image or a painter.
class ImageTexture {
  ImageTexture(this.width, this.height, this.pixels,
      {bool repeat = true, TextureWrap? wrapU, TextureWrap? wrapV})
      : assert(pixels.length == width * height * 4),
        wrapU = wrapU ?? (repeat ? TextureWrap.repeat : TextureWrap.clamp),
        wrapV = wrapV ?? (repeat ? TextureWrap.repeat : TextureWrap.clamp);

  /// The same pixels with other wrap modes (shares [pixels]).
  ImageTexture withWrap(TextureWrap u, TextureWrap v) =>
      ImageTexture(width, height, pixels, wrapU: u, wrapV: v);

  /// A [size] x [size] checkerboard of [a] and [b] (0xAARRGGBB), [cells]
  /// squares a side. Handy for checking UVs.
  factory ImageTexture.checker(
      {int size = 64, int cells = 8, int a = 0xFFFFFFFF, int b = 0xFF404040}) {
    final px = Uint8List(size * size * 4);
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        final c = ((x * cells ~/ size) + (y * cells ~/ size)).isEven ? a : b;
        final o = (y * size + x) * 4;
        px[o] = (c >> 16) & 0xFF;
        px[o + 1] = (c >> 8) & 0xFF;
        px[o + 2] = c & 0xFF;
        px[o + 3] = (c >> 24) & 0xFF;
      }
    }
    return ImageTexture(size, size, px);
  }

  /// A tangent-space normal map from a height field: [heightAt] gives the
  /// surface height at (u, v) in 0..1 (v runs down the image), and
  /// [strength] scales how steep the bumps look. Tiles seamlessly when
  /// [heightAt] does.
  factory ImageTexture.normalFromHeight(
      int size, double Function(double u, double v) heightAt,
      {double strength = 1, bool repeat = true}) {
    final px = Uint8List(size * size * 4);
    double h(int x, int y) => heightAt(((x % size) + size) % size / size, ((y % size) + size) % size / size);
    for (int y = 0; y < size; y++) {
      for (int x = 0; x < size; x++) {
        // Slopes by central differences; image y runs down, the map's +y up.
        final dx = (h(x + 1, y) - h(x - 1, y)) * strength * size / 2;
        final dy = (h(x, y - 1) - h(x, y + 1)) * strength * size / 2;
        var nx = -dx, ny = -dy, nz = 1.0;
        final len = math.sqrt(nx * nx + ny * ny + nz * nz);
        nx /= len;
        ny /= len;
        nz /= len;
        final o = (y * size + x) * 4;
        px[o] = ((nx * 0.5 + 0.5) * 255).round();
        px[o + 1] = ((ny * 0.5 + 0.5) * 255).round();
        px[o + 2] = ((nz * 0.5 + 0.5) * 255).round();
        px[o + 3] = 255;
      }
    }
    return ImageTexture(size, size, px, repeat: repeat);
  }

  final int width, height;

  /// `width * height * 4` bytes: R, G, B, A per pixel.
  final Uint8List pixels;

  /// How [u] and [v] outside 0..1 are read, per axis.
  final TextureWrap wrapU, wrapV;

  /// Whether it tiles at all (either axis repeats or mirrors).
  bool get repeat => wrapU != TextureWrap.clamp || wrapV != TextureWrap.clamp;

  static double _wrap(double t, TextureWrap mode) {
    switch (mode) {
      case TextureWrap.repeat:
        return t - t.floorToDouble();
      case TextureWrap.clamp:
        return t < 0 ? 0 : (t > 1 ? 1 : t);
      case TextureWrap.mirror:
        final f = t.floorToDouble();
        final r = t - f;
        return f.toInt().isOdd ? 1 - r : r;
    }
  }

  /// Write the color at ([u], [v]) into [out] as r, g, b, a in 0..1
  /// (nearest pixel; v = 0 is the top row).
  void sample(double u, double v, Float32List out) {
    var x = (_wrap(u, wrapU) * width).floor(), y = (_wrap(v, wrapV) * height).floor();
    if (x >= width) x = width - 1;
    if (y >= height) y = height - 1;
    final o = (y * width + x) * 4;
    out[0] = pixels[o] / 255;
    out[1] = pixels[o + 1] / 255;
    out[2] = pixels[o + 2] / 255;
    out[3] = pixels[o + 3] / 255;
  }
}
