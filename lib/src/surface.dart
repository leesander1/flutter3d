/// Surface properties for a drawn entity.
library;

import 'dart:math' as math;

import 'ecs.dart';
import 'image_texture.dart';

/// A texture transform (glTF `KHR_texture_transform`), applied in the order
/// scale, rotate, offset: uv' = rotate(uv * scale) + offset.
class UvTransform {
  UvTransform({this.offsetU = 0, this.offsetV = 0, this.scaleU = 1, this.scaleV = 1, this.rotation = 0});

  double offsetU, offsetV, scaleU, scaleV, rotation;

  /// As a 2x3 matrix (a, b, c, d, e, f): u' = a u + b v + c,
  /// v' = d u + e v + f. As in `KHR_texture_transform` (translation *
  /// rotation * scale, with its column-major rotation): the UVs turn
  /// counter-clockwise, so the image turns clockwise.
  List<double> get matrix {
    final cs = math.cos(rotation), sn = math.sin(rotation);
    return <double>[cs * scaleU, -sn * scaleV, offsetU, sn * scaleU, cs * scaleV, offsetV];
  }

  bool get isIdentity => offsetU == 0 && offsetV == 0 && scaleU == 1 && scaleV == 1 && rotation == 0;
}

/// How an entity's mesh responds to light and where it sits in draw order.
///
/// Attach next to a `MeshRender`; `RenderSystem` passes it to the render
/// device with the draw. Fields are mutable so a system can animate them
/// (switch a lamp on by raising [emissive]).
class Surface implements Component {
  Surface({
    this.specular = 0.2,
    this.shininess = 32,
    this.emissive = 0,
    this.reflectivity = 0,
    this.unlit = false,
    this.doubleSided = false,
    this.castsShadow = true,
    this.layer = 0,
    this.depthBias = 0,
    this.texture,
    this.normalMap,
    this.normalScale = 1,
    this.roughnessMap,
    this.emissiveMap,
    this.emissiveMapStrength = 1,
    this.occlusionMap,
    this.occlusionStrength = 1,
    this.uvOffsetU = 0,
    this.uvOffsetV = 0,
    this.uvScaleU = 1,
    this.uvScaleV = 1,
    this.uvRotation = 0,
    this.normalUv,
    this.roughnessUv,
    this.emissiveUv,
    this.occlusionUv,
    this.shadowCatcher = false,
    this.toonBands = 0,
  });

  /// What an entity with no [Surface] gets.
  static final Surface standard = Surface();

  /// An image laid over the mesh by its UVs; it multiplies the vertex
  /// colors and tint. The GPU devices sample it per pixel; the canvas device
  /// samples it at each vertex, so only fine meshes show its detail there.
  ImageTexture? texture;

  /// GPU devices only. A tangent-space normal map (OpenGL / glTF
  /// convention: +x right, +y up in the image, +z out of the surface) that
  /// adds small bumps and grooves to the lighting without more triangles.
  /// Needs UVs. [normalScale] strengthens (above 1) or flattens it.
  ImageTexture? normalMap;
  double normalScale;

  /// GPU devices only. glTF's metallic-roughness layout: green is roughness
  /// (1 = matte), blue is metallic (1 = tints highlights with the base
  /// color). It scales [specular], [shininess] and [reflectivity] per pixel.
  ImageTexture? roughnessMap;

  /// Light the surface gives off by itself (lamps, screens, signs), added on
  /// top of its lit color at [emissiveMapStrength]. GPU devices sample it per
  /// pixel; the canvas device at each vertex.
  ImageTexture? emissiveMap;
  double emissiveMapStrength;

  /// Ambient occlusion: how much of the surrounding light reaches each spot
  /// (red channel: 1 = open, 0 = a deep crease). It darkens the ambient and
  /// sky light only, by [occlusionStrength] (0 = off, 1 = full). glTF often
  /// packs it into the red channel of the [roughnessMap] image. GPU devices
  /// sample it per pixel; the canvas device at each vertex.
  ImageTexture? occlusionMap;
  double occlusionStrength;

  /// Texture transform (glTF `KHR_texture_transform`), applied to the
  /// [texture] and to every other map without its own ([normalUv], ...),
  /// in the order scale, rotate, offset: uv' = rotate(uv * scale) + offset.
  /// Tiles a texture ([uvScaleU] / [uvScaleV] of 4 repeats it 4 times; the
  /// texture must repeat), slides it, or turns it ([uvRotation], radians).
  double uvOffsetU, uvOffsetV, uvScaleU, uvScaleV, uvRotation;

  /// Whether a texture transform is set.
  bool get hasUvTransform =>
      uvOffsetU != 0 || uvOffsetV != 0 || uvScaleU != 1 || uvScaleV != 1 || uvRotation != 0;

  /// The texture transform as a 2x3 matrix (a, b, c, d, e, f):
  /// u' = a u + b v + c, v' = d u + e v + f. As in `KHR_texture_transform`
  /// (translation * rotation * scale, with its column-major rotation): the
  /// UVs turn counter-clockwise, so the image turns clockwise.
  List<double> get uvMatrix {
    final cs = math.cos(uvRotation), sn = math.sin(uvRotation);
    return <double>[
      cs * uvScaleU, -sn * uvScaleV, uvOffsetU,
      sn * uvScaleU, cs * uvScaleV, uvOffsetV,
    ];
  }

  /// A map's own texture transform, or null to use the surface's
  /// ([uvOffsetU] ...). glTF lets each map carry its own.
  UvTransform? normalUv, roughnessUv, emissiveUv, occlusionUv;

  /// The transform matrix (as [uvMatrix]) the given map is read with.
  List<double> uvMatrixOf(UvTransform? own) => own?.matrix ?? uvMatrix;

  /// Strength of the specular highlight (0 = matte).
  double specular;

  /// Tightness of the highlight (higher = smaller, glossier).
  double shininess;

  /// 0..1: how much of the base color shows regardless of light (1 = a lamp).
  double emissive;

  /// 0..1: how strongly the surface mirrors the environment (car paint,
  /// glass, chrome).
  double reflectivity;

  /// Skip lighting and draw the vertex colors as they are.
  bool unlit;

  /// Cartoon (cel) shading: the light from the lamps falls in this many
  /// flat steps, with soft edges between them, instead of a smooth
  /// gradient (all the lamps banded together, as if one light; the
  /// darkest step keeps 45% of it), and the light from the sky is even all
  /// round. 0 (the
  /// default) shades smoothly; 2 or 3 suits most cartoon art. Pair it with
  /// an ink line from `outlineShell` (`modeling.dart`).
  int toonBands;

  /// Draw both faces (sheets, glass panes, open shells).
  bool doubleSided;

  /// Whether the mesh casts a planar shadow.
  bool castsShadow;

  /// GPU devices with shadow maps: draw nothing of the mesh but the
  /// shadows falling on it, darkening whatever is behind the 3D view (a
  /// ground painted by a canvas, a camera feed). It casts no shadow itself;
  /// the canvas device skips it.
  bool shadowCatcher;

  /// Draw order group for sorted (depth-buffer-less) devices: lower layers
  /// are drawn first. Layers below 0 are drawn under the shadow pass, so put
  /// the ground there.
  int layer;

  /// Added to the sort depth (positive = treated as further away).
  double depthBias;
}
