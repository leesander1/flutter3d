/// Post-processing: what happens to the finished frame before it is shown.
///
/// Set [CanvasRenderDevice.postEffects] (`scene.device.postEffects`) to a
/// [PostEffects] to turn it on; null (the default) leaves the image as
/// drawn. On the GPU devices the scene is then drawn in high dynamic range
/// and gets, in order: ambient occlusion, bloom, exposure, tone mapping,
/// grading (tint, saturation, contrast) and a vignette. The canvas device
/// has no per-pixel passes and applies only exposure, the grading and the
/// vignette.
///
///     scene.device.postEffects = PostEffects(
///       bloom: 0.6,                 // glow round bright lights
///       toneMapping: ToneMapping.aces,
///       ambientOcclusion: 0.8,      // darken creases and contact
///       vignette: 0.25,
///     );
library;

import 'package:vector_math/vector_math.dart';

/// How bright values (above 1) are brought into the screen's range.
enum ToneMapping {
  /// Clip at 1 (the image as drawn).
  none,

  /// x / (1 + x): soft, keeps colour, a little flat.
  reinhard,

  /// The ACES filmic curve (Narkowicz's fit): contrasty, film-like.
  aces,
}

/// See the library comment.
class PostEffects {
  PostEffects({
    this.exposure = 1,
    this.toneMapping = ToneMapping.aces,
    this.bloom = 0,
    this.bloomThreshold = 1,
    this.bloomKnee = 0.5,
    this.saturation = 1,
    this.contrast = 1,
    Vector3? tint,
    this.vignette = 0,
    this.ambientOcclusion = 0,
    this.ambientOcclusionRadius = 0.5,
  }) : tint = tint ?? Vector3(1, 1, 1);

  /// Multiplies the image's brightness before tone mapping.
  double exposure;

  ToneMapping toneMapping;

  /// GPU only. Strength of the glow around what is brighter than
  /// [bloomThreshold] (0 = none; 0.3 to 1 typical). [bloomKnee] (0..1)
  /// softens the threshold.
  double bloom, bloomThreshold, bloomKnee;

  /// 1 = unchanged; 0 = grey; above 1 = more vivid.
  double saturation;

  /// 1 = unchanged; above 1 = more contrast.
  double contrast;

  /// Colour balance: the image is multiplied by it (white = none).
  Vector3 tint;

  /// 0..1: how much the corners darken.
  double vignette;

  /// GPU only. 0..1: how much creases, corners and contact shadows darken
  /// (screen-space ambient occlusion), looking [ambientOcclusionRadius]
  /// world units around each point. It costs an extra depth pass.
  double ambientOcclusion, ambientOcclusionRadius;

  /// Whether the GPU devices need their post-processing passes.
  bool get usesHdr => true;

  /// The grading as a 5x4 colour matrix (row-major, the form Flutter's
  /// `ColorFilter.matrix` takes): exposure, tint, saturation, contrast.
  List<double> get colorMatrix {
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    final s = saturation, c = contrast;
    final e = exposure;
    // Saturation about luminance, then contrast about mid grey.
    final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
    final rows = <List<double>>[
      <double>[sr + s, sg, sb],
      <double>[sr, sg + s, sb],
      <double>[sr, sg, sb + s],
    ];
    final t = <double>[tint.x, tint.y, tint.z];
    final offset = 0.5 * (1 - c) * 255;
    return <double>[
      for (int r = 0; r < 3; r++) ...<double>[
        for (int k = 0; k < 3; k++) rows[r][k] * c * e * t[k],
        0,
        offset,
      ],
      0, 0, 0, 1, 0,
    ];
  }
}
