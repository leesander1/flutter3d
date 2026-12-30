/// Canvas drawing for isometric games built on [BspModel]s: the renderer
/// behind Polis and the RTS template, as reusable engine pieces.
///
/// - [IsoFrame]: the screen terms of an [IsoProjectionMatrix] for one frame.
/// - [IsoLighting]: flat shading with a warm sun, a cool sky and a soft fill.
/// - [IsoModelPainter]: draws placed models ([IsoModelInstance]) with
///   inked facet edges and roof ribs, walking each model's depth tree for
///   exact back-to-front order. Every model pose is cached, first as a
///   recorded picture and then, once the camera settles, as an image, so a
///   city of thousands of models costs one image draw each. It also casts
///   planar ground shadows ([IsoModelPainter.paintShadows]).
/// - [paintIsoGroundMesh]: a whole tile map as one smooth-shaded triangle
///   mesh (a single draw call).
///
/// Everything here runs on a plain Flutter [ui.Canvas], on the web and
/// natively, without a GPU shader bundle.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'bsp_model.dart';
import 'isometric.dart';

/// The screen mapping of an [IsoProjectionMatrix] for one frame:
///
///     sx = ox + ax * x + az * z
///     sy = oy + bx * x + bz * z - th * y
///
/// and the depth along the view direction, `kx * x + kz * z + y` (larger is
/// nearer the camera).
class IsoFrame {
  IsoFrame._(this.ox, this.oy, this.ax, this.az, this.bx, this.bz, this.th, this.kx, this.kz);

  factory IsoFrame.of(IsoProjectionMatrix p) {
    final c = math.cos(p.rotation), s = math.sin(p.rotation);
    final hw = p.tileWidth / 2.0, hh = p.tileHeight / 2.0;
    return IsoFrame._(
      p.originX,
      p.originY,
      hw * (c - s),
      hw * (-s - c),
      hh * (c + s),
      hh * (c - s),
      p.tileHeight,
      c + s,
      c - s,
    );
  }

  final double ox, oy, ax, az, bx, bz, th, kx, kz;

  double sx(double x, double z) => ox + ax * x + az * z;
  double sy(double x, double y, double z) => oy + bx * x + bz * z - th * y;
  ui.Offset point(double x, double y, double z) => ui.Offset(sx(x, z), sy(x, y, z));

  /// The ground point (y = 0) under screen point (sx, sy).
  (double, double) groundAt(double sx, double sy) {
    final det = ax * bz - az * bx;
    final dx = sx - ox, dy = sy - oy;
    return ((bz * dx - az * dy) / det, (-bx * dx + ax * dy) / det);
  }
}

/// Blend two opaque ARGB colours: [t] = 0 gives [a], 1 gives [b].
int isoMix(int a, int b, double t) {
  if (t <= 0) return a;
  if (t >= 1) return b;
  final ar = (a >> 16) & 255, ag = (a >> 8) & 255, ab = a & 255;
  final br = (b >> 16) & 255, bg = (b >> 8) & 255, bb = b & 255;
  return 0xFF000000 |
      ((ar + (br - ar) * t).round() << 16) |
      ((ag + (bg - ag) * t).round() << 8) |
      (ab + (bb - ab) * t).round();
}

List<double> _unit(double x, double y, double z) {
  final l = math.sqrt(x * x + y * y + z * z);
  return <double>[x / l, y / l, z / l];
}

/// Flat shading for iso models: a sky ambient that brightens upward faces,
/// a warm key light ([sun]) and a soft fill from the far side ([fill]).
/// Directions point toward the lights, in world space.
class IsoLighting {
  IsoLighting({
    List<double>? sun,
    List<double>? fill,
    this.sky = const <double>[0.50, 0.55, 0.68],
    this.sunColor = const <double>[0.64, 0.56, 0.42],
    this.fillColor = const <double>[0.10, 0.12, 0.16],
    this.ambient = 0.82,
    this.ambientUp = 0.18,
  })  : sun = sun ?? _unit(0.6, 0.72, -0.35),
        fill = fill ?? _unit(-0.45, 0.35, 0.6);

  /// Unit direction toward the sun (also the direction shadows are cast from).
  final List<double> sun;

  /// Unit direction toward the fill light.
  final List<double> fill;

  /// RGB multipliers of the sky ambient, the sun and the fill.
  final List<double> sky, sunColor, fillColor;

  /// Ambient strength: `ambient + ambientUp * ny` for a face with normal y ny.
  final double ambient, ambientUp;

  /// [argb] lit for a surface with world normal (nx, ny, nz).
  int shade(int argb, double nx, double ny, double nz) {
    double d = nx * sun[0] + ny * sun[1] + nz * sun[2];
    if (d < 0) d = 0;
    double f = nx * fill[0] + ny * fill[1] + nz * fill[2];
    if (f < 0) f = 0;
    final amb = ambient + ambientUp * ny;
    final lr = sky[0] * amb + sunColor[0] * d + fillColor[0] * f;
    final lg = sky[1] * amb + sunColor[1] * d + fillColor[1] * f;
    final lb = sky[2] * amb + sunColor[2] * d + fillColor[2] * f;
    int r = (((argb >> 16) & 255) * lr).round();
    int g = (((argb >> 8) & 255) * lg).round();
    int b = ((argb & 255) * lb).round();
    if (r > 255) r = 255;
    if (g > 255) g = 255;
    if (b > 255) b = 255;
    return 0xFF000000 | (r << 16) | (g << 8) | b;
  }
}

/// One model placed on the map for a frame.
///
/// Its look ([model], [yaw], [scale], [yScale], [tint], [team], [outline],
/// [dim]) picks the cached image; where it stands ([x], [z]) and the
/// per-frame animation ([lift], [pop], [flash]) do not.
class IsoModelInstance {
  IsoModelInstance(
    this.model,
    this.x,
    this.z, {
    this.yaw = 0,
    this.scale = 1,
    this.yScale = 1,
    this.tint = 0,
    this.team = 0xFFFFFFFF,
    this.outline = true,
  });

  final BspModel model;

  /// Ground position (tile units).
  final double x, z;

  /// Turn about the vertical axis, uniform scale, and extra vertical scale.
  final double yaw, scale, yScale;

  /// 0..1 blend toward [IsoModelPainter.tintColor] (e.g. a building site).
  final double tint;

  /// Colour of faces marked as team-coloured.
  final int team;

  /// Draw inked facet edges.
  final bool outline;

  /// Drawn darker (e.g. remembered through fog of war).
  bool dim = false;

  /// Sort key for the caller (painters draw in the order given).
  double depth = 0;

  /// Height above the ground (tile heights), drawing scale about the
  /// anchor, 0..1 red hit flash, and 0..1 soft amber glow (an idle building
  /// that needs a worker pulses this, see [PolisFx.idleGlow]).
  double lift = 0, pop = 1, flash = 0, glow = 0;
}

/// A model rasterized for one camera pose: [image] covers [rect] (logical
/// pixels, relative to the model's anchor); [src] is the whole image.
class _Sprite {
  _Sprite(this.image, this.rect, this.src, this.tileWidth);
  final ui.Image image;
  final ui.Rect rect, src;

  /// Zoom it was drawn at; at another zoom it is drawn scaled until redrawn.
  final double tileWidth;
}

/// Cache key: everything about an instance except where it stands.
class _Key {
  _Key(IsoModelInstance it)
      : model = it.model,
        yaw = it.yaw,
        scale = it.scale,
        yScale = it.yScale,
        tint = it.tint,
        team = it.team,
        outline = it.outline,
        dim = it.dim;
  final BspModel model;
  final double yaw, scale, yScale, tint;
  final int team;
  final bool outline, dim;

  @override
  bool operator ==(Object other) =>
      other is _Key &&
      other.dim == dim &&
      identical(other.model, model) &&
      other.yaw == yaw &&
      other.scale == scale &&
      other.yScale == yScale &&
      other.tint == tint &&
      other.team == team &&
      other.outline == outline;

  @override
  int get hashCode => Object.hash(identityHashCode(model), yaw, scale, yScale, tint, team, outline, dim);
}

/// Draws [IsoModelInstance]s through an [IsoProjectionMatrix].
///
/// Per frame: call [beginFrame] once the projection is set, optionally
/// [paintShadows], then [draw] each instance in back-to-front order with
/// the canvas translated to the projection origin (`frame.ox, frame.oy`).
class IsoModelPainter {
  IsoModelPainter(
    this.projection, {
    IsoLighting? lighting,
    this.inkColor = 0xFF2A1E14,
    this.inkAmount = 0.42,
    this.ribAmount = 0.26,
    this.ribMinTileWidth = 30,
    this.tintColor = 0xFFC8AE84,
    this.dimColor = 0xFF1B2533,
    this.dimAmount = 0.5,
    this.spritesPerFrame = 20,
    this.settleMilliseconds = 150,
    this.maxCached = 4000,
  }) : lighting = lighting ?? IsoLighting();

  final IsoProjectionMatrix projection;
  final IsoLighting lighting;

  /// Edge ink: facet colours blended [inkAmount] toward [inkColor]; roof
  /// ribs [ribAmount] toward it, drawn once tiles are [ribMinTileWidth] wide.
  final int inkColor;
  final double inkAmount, ribAmount, ribMinTileWidth;

  /// What [IsoModelInstance.tint] and [IsoModelInstance.dim] blend toward.
  final int tintColor, dimColor;
  final double dimAmount;

  /// Sprites rasterized per frame once the camera has been still for
  /// [settleMilliseconds] (none while it moves: a zoom would rasterize
  /// every model every frame).
  final int spritesPerFrame, settleMilliseconds;

  /// Cache size at which everything is dropped and rebuilt.
  final int maxCached;

  /// Rasterize models into images (off: replay recorded pictures).
  bool useSprites = true;

  /// Device pixels per logical pixel, so sprites stay sharp.
  double pixelRatio = 1;

  /// How many models are cached as images.
  int get spriteCount => _sprites.length;

  IsoFrame _frame = IsoFrame.of(IsoProjectionMatrix());

  /// This frame's projection terms (set by [beginFrame]).
  IsoFrame get frame => _frame;

  final Map<_Key, ui.Picture> _pictures = <_Key, ui.Picture>{};
  final Map<_Key, ui.Rect> _picBounds = <_Key, ui.Rect>{};
  final Map<_Key, _Sprite> _sprites = <_Key, _Sprite>{};
  final Map<_Key, ui.Picture> _shadowPics = <_Key, ui.Picture>{};
  double _cacheRot = double.nan, _cacheTw = 0, _cacheTh = 0;
  int _spriteBudget = 0;
  final Stopwatch _poseAge = Stopwatch()..start();

  final ui.Path _path = ui.Path();
  final ui.Path _ink = ui.Path();
  final List<BspFace> _faceScratch = <BspFace>[];
  final ui.Paint _fillPaint = ui.Paint()..style = ui.PaintingStyle.fill;
  final ui.Paint _edgePaint = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeJoin = ui.StrokeJoin.round;
  final ui.Paint _spritePaint = ui.Paint()..filterQuality = ui.FilterQuality.low;

  // Per-instance draw state (set by [_record], read by the tree walk).
  double _dcy = 1, _dsy = 0, _ds = 1, _dys = 1, _dvx = 1, _dvz = 1, _dtint = 0;
  double _dEdge = 1;
  bool _dDim = false;
  int _dTeam = 0;
  bool _dOutline = true;
  // Screen bounds of the model being recorded.
  double _bx0 = 0, _by0 = 0, _bx1 = 0, _by1 = 0;

  /// Start a frame: read the projection, drop caches made for another
  /// camera pose, and set this frame's sprite budget.
  void beginFrame() {
    _frame = IsoFrame.of(projection);
    if (_cacheRot != projection.rotation ||
        _cacheTw != projection.tileWidth ||
        _cacheTh != projection.tileHeight ||
        _pictures.length + _sprites.length >= maxCached) {
      for (final p in _pictures.values) {
        p.dispose();
      }
      _pictures.clear();
      for (final p in _shadowPics.values) {
        p.dispose();
      }
      _shadowPics.clear();
      // A zoom keeps the sprites (drawn scaled until they are redrawn
      // sharp); anything else about the pose changes their shading.
      if (_cacheRot != projection.rotation || _pictures.length + _sprites.length >= maxCached) {
        for (final sp in _sprites.values) {
          sp.image.dispose();
        }
        _sprites.clear();
      }
      _picBounds.clear();
      _poseAge.reset();
      _cacheRot = projection.rotation;
      _cacheTw = projection.tileWidth;
      _cacheTh = projection.tileHeight;
    }
    _spriteBudget = useSprites && _poseAge.elapsedMilliseconds > settleMilliseconds ? spritesPerFrame : 0;
  }

  /// Free every cached picture and image.
  void dispose() {
    for (final p in _pictures.values) {
      p.dispose();
    }
    for (final p in _shadowPics.values) {
      p.dispose();
    }
    for (final s in _sprites.values) {
      s.image.dispose();
    }
    _pictures.clear();
    _shadowPics.clear();
    _sprites.clear();
    _picBounds.clear();
  }

  /// Draw [it]. The canvas must be translated to the projection origin.
  void draw(ui.Canvas canvas, IsoModelInstance it) {
    final f = _frame;
    final key = _Key(it);
    var sprite = _sprites[key];
    final tw = projection.tileWidth;
    ui.Picture? pic;
    if (sprite != null && sprite.tileWidth != tw && _spriteBudget > 0) {
      // Drawn at another zoom: redraw it sharp now the camera has settled.
      sprite = null;
    }
    if (sprite == null) {
      pic = _pictures[key];
      if (pic == null) {
        final rec = ui.PictureRecorder();
        _record(ui.Canvas(rec), it);
        pic = rec.endRecording();
        _pictures[key] = pic;
        _picBounds[key] = ui.Rect.fromLTRB(_bx0, _by0, _bx1, _by1).inflate(_dEdge + 1.5);
      }
      if (_spriteBudget > 0) {
        _spriteBudget--;
        sprite = _rasterize(pic, _picBounds[key]!);
        if (sprite != null) {
          _sprites.remove(key)?.image.dispose();
          _sprites[key] = sprite;
          _pictures.remove(key)?.dispose();
        }
      } else {
        // No budget left: a sprite from another zoom, scaled, beats
        // replaying every facet.
        sprite = _sprites[key];
      }
    }
    if (sprite != null && sprite.tileWidth != tw) {
      final k = tw / sprite.tileWidth;
      final r = sprite.rect;
      final dst = ui.Rect.fromLTWH(f.ax * it.x + f.az * it.z + r.left * k,
          f.bx * it.x + f.bz * it.z - f.th * it.lift + r.top * k, r.width * k, r.height * k);
      canvas.drawImageRect(sprite.image, sprite.src, dst, _spritePaint);
      return;
    }
    if (sprite != null && it.pop == 1 && it.flash <= 0) {
      // Snap to the device pixel grid so the image is copied, not resampled.
      final r = sprite.rect;
      final dpr = pixelRatio;
      double snap(double v) => (v * dpr).roundToDouble() / dpr;
      final x = snap(f.ox + f.ax * it.x + f.az * it.z + r.left) - f.ox;
      final y = snap(f.oy + f.bx * it.x + f.bz * it.z - f.th * it.lift + r.top) - f.oy;
      canvas.drawImageRect(sprite.image, sprite.src, ui.Rect.fromLTWH(x, y, r.width, r.height), _spritePaint);
      return;
    }
    canvas.save();
    canvas.translate(f.ax * it.x + f.az * it.z, f.bx * it.x + f.bz * it.z - f.th * it.lift);
    if (it.pop != 1) canvas.scale(it.pop);
    void body() {
      if (sprite != null) {
        canvas.drawImageRect(sprite.image, sprite.src, sprite.rect, _spritePaint);
      } else {
        canvas.drawPicture(pic!);
      }
    }

    if (it.flash > 0) {
      canvas.saveLayer(
          null,
          ui.Paint()
            ..colorFilter = ui.ColorFilter.mode(
                ui.Color.fromRGBO(255, 70, 50, 0.65 * it.flash), ui.BlendMode.srcATop));
      body();
      canvas.restore();
    } else if (it.glow > 0) {
      // A "needs a worker" idle building: a soft amber pulse over the model.
      canvas.saveLayer(
          null,
          ui.Paint()
            ..colorFilter = ui.ColorFilter.mode(
                ui.Color.fromRGBO(255, 190, 90, 0.35 * it.glow), ui.BlendMode.srcATop));
      body();
      canvas.restore();
    } else {
      body();
    }
    canvas.restore();
  }

  /// Rasterize [pic] (covering [bounds]) at [pixelRatio], or null when it is
  /// empty or too large to be worth an image.
  _Sprite? _rasterize(ui.Picture pic, ui.Rect bounds) {
    final w = (bounds.width * pixelRatio).ceil();
    final h = (bounds.height * pixelRatio).ceil();
    if (w <= 0 || h <= 0 || w > 1024 || h > 1024) return null;
    final rec = ui.PictureRecorder();
    ui.Canvas(rec)
      ..scale(pixelRatio)
      ..translate(-bounds.left, -bounds.top)
      ..drawPicture(pic);
    final shifted = rec.endRecording();
    final image = shifted.toImageSync(w, h);
    shifted.dispose();
    return _Sprite(
        image,
        ui.Rect.fromLTWH(bounds.left, bounds.top, w / pixelRatio, h / pixelRatio),
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        projection.tileWidth);
  }

  /// Draw [it] as if it stood on the world origin.
  void _record(ui.Canvas canvas, IsoModelInstance it) {
    final f = _frame;
    _dcy = math.cos(it.yaw);
    _dsy = math.sin(it.yaw);
    _ds = it.scale;
    _dys = it.yScale;
    // View direction and depth weights in the model's local frame.
    //   world = (lx*cy + lz*sy, ly, -lx*sy + lz*cy)
    _dvx = f.kx * _dcy - f.kz * _dsy;
    _dvz = f.kx * _dsy + f.kz * _dcy;
    _dEdge = math.max(0.6, projection.tileWidth * 0.014);
    _dTeam = it.team;
    _dtint = it.tint;
    _dOutline = it.outline;
    _dDim = it.dim;
    _bx0 = _by0 = double.infinity;
    _bx1 = _by1 = double.negativeInfinity;
    _walk(canvas, it.model.tree);
    if (_bx0 > _bx1) _bx0 = _by0 = _bx1 = _by1 = 0;
  }

  /// Far side first, so nearer parts paint over farther ones.
  void _walk(ui.Canvas canvas, BspNode node) {
    if (node.isLeaf) {
      final parts = node.parts;
      if (parts.length == 1) {
        _drawPart(canvas, parts[0]);
      } else if (parts.isNotEmpty) {
        final sorted = List<BspPart>.of(parts);
        double pd(BspPart p) => _dvx * p.cx + _dvz * p.cz + p.cy * _dys;
        sorted.sort((a, b) => pd(a).compareTo(pd(b)));
        for (final p in sorted) {
          _drawPart(canvas, p);
        }
      }
      return;
    }
    final s = node.nx * _dvx + node.ny / _dys + node.nz * _dvz;
    if (s > 0) {
      _walk(canvas, node.back!);
      _walk(canvas, node.front!);
    } else {
      _walk(canvas, node.front!);
      _walk(canvas, node.back!);
    }
  }

  void _drawPart(ui.Canvas canvas, BspPart part) {
    final fr = _frame;
    final cy = _dcy, sy = _dsy, s = _ds, ys = _dys, vx = _dvx, vz = _dvz;
    List<BspFace> faces = part.faces;
    if (part.sorted) {
      faces = _faceScratch
        ..clear()
        ..addAll(part.faces);
      double fd(BspFace f) => vx * f.cx + vz * f.cz + f.cy * ys;
      faces.sort((a, b) => fd(a).compareTo(fd(b)));
    }
    for (final f in faces) {
      // Back-face cull against the iso view direction.
      final facing = vx * f.nx + vz * f.nz + f.ny / ys;
      double nx = f.nx, ny = f.ny, nz = f.nz;
      if (facing <= 0) {
        if (!f.twoSided) continue;
        nx = -nx;
        ny = -ny;
        nz = -nz;
      }
      // World-space normal for lighting.
      final wnx = nx * cy + nz * sy, wnz = -nx * sy + nz * cy;
      int base = f.team ? _dTeam : f.color;
      if (_dtint > 0) base = isoMix(base, tintColor, _dtint);
      final lit = lighting.shade(base, wnx, ny, wnz);
      final c = _dDim ? isoMix(lit, dimColor, dimAmount) : lit;

      final v = f.v;
      final n = f.count;
      final all = f.edges == -1;
      _path.reset();
      if (!all) _ink.reset();
      double fx = 0, fy = 0, lx0 = 0, ly0 = 0;
      for (int i = 0; i < n; i++) {
        final lx = v[i * 3] * s, ly = v[i * 3 + 1] * s * ys, lz = v[i * 3 + 2] * s;
        final wx = lx * cy + lz * sy;
        final wz = -lx * sy + lz * cy;
        final px = fr.ax * wx + fr.az * wz;
        final py = fr.bx * wx + fr.bz * wz - fr.th * ly;
        if (px < _bx0) _bx0 = px;
        if (px > _bx1) _bx1 = px;
        if (py < _by0) _by0 = py;
        if (py > _by1) _by1 = py;
        if (i == 0) {
          _path.moveTo(px, py);
          fx = px;
          fy = py;
        } else {
          _path.lineTo(px, py);
          if (!all && (f.edges & (1 << (i - 1))) != 0) {
            _ink
              ..moveTo(lx0, ly0)
              ..lineTo(px, py);
          }
        }
        lx0 = px;
        ly0 = py;
      }
      if (!all && (f.edges & (1 << (n - 1))) != 0) {
        _ink
          ..moveTo(lx0, ly0)
          ..lineTo(fx, fy);
      }
      _path.close();
      _fillPaint.color = ui.Color(c);
      canvas.drawPath(_path, _fillPaint);
      // Inked facet edge (also seals anti-aliasing seams between faces).
      final ink = ui.Color(_dOutline ? isoMix(c, inkColor, inkAmount) : c);
      if (all) {
        _edgePaint
          ..strokeWidth = _dOutline ? _dEdge : 0.7
          ..color = ink;
        canvas.drawPath(_path, _edgePaint);
      } else {
        _edgePaint
          ..strokeWidth = 0.7
          ..color = ui.Color(c);
        canvas.drawPath(_path, _edgePaint);
        if (_dOutline) {
          _edgePaint
            ..strokeWidth = _dEdge
            ..color = ink;
          canvas.drawPath(_ink, _edgePaint);
        }
      }

      // Roof-tile ribs: ink lines from the eave edge up to the ridge.
      final rl = f.ribLines;
      if (rl != null && projection.tileWidth >= ribMinTileWidth) {
        _path.reset();
        for (int i = 0; i + 5 < rl.length; i += 6) {
          for (int k = 0; k < 2; k++) {
            final lx = rl[i + k * 3] * s, ly = rl[i + k * 3 + 1] * s * ys;
            final lz = rl[i + k * 3 + 2] * s;
            final wx = lx * cy + lz * sy;
            final wz = -lx * sy + lz * cy;
            final px = fr.ax * wx + fr.az * wz;
            final py = fr.bx * wx + fr.bz * wz - fr.th * ly;
            if (k == 0) {
              _path.moveTo(px, py);
            } else {
              _path.lineTo(px, py);
            }
          }
        }
        _edgePaint
          ..strokeWidth = _dEdge * 0.8
          ..color = ui.Color(isoMix(c, inkColor, ribAmount));
        canvas.drawPath(_path, _edgePaint);
      }
    }
  }

  /// Planar ground shadows: every sun-facing face of every instance is
  /// projected along the sun onto y = 0 and composited as one translucent
  /// layer, so overlapping shadows don't darken twice. Shadow shapes are
  /// cached per model pose. The canvas is in screen space (not translated).
  void paintShadows(ui.Canvas canvas, Iterable<IsoModelInstance> instances,
      {ui.Path? clip, ui.Color color = const ui.Color(0x52000000)}) {
    final f = _frame;
    canvas.save();
    if (clip != null) canvas.clipPath(clip);
    canvas.saveLayer(null, ui.Paint()..color = color);
    for (final it in instances) {
      final key = _Key(it);
      final pic = _shadowPics[key] ??= _recordShadow(it);
      canvas.save();
      canvas.translate(f.ox + f.ax * it.x + f.az * it.z, f.oy + f.bx * it.x + f.bz * it.z);
      canvas.drawPicture(pic);
      canvas.restore();
    }
    canvas.restore();
    canvas.restore();
  }

  /// The ground shadow of [it] cast by the sun, relative to its anchor.
  ui.Picture _recordShadow(IsoModelInstance it) {
    final f = _frame;
    final sun = lighting.sun;
    final pos = <double>[];
    final kxs = sun[0] / sun[1], kzs = sun[2] / sun[1];
    final cy = math.cos(it.yaw), sy = math.sin(it.yaw);
    final s = it.scale, ys = it.yScale;
    // Sun direction in the model's local frame.
    final lx = sun[0] * cy - sun[2] * sy;
    final lz = sun[0] * sy + sun[2] * cy;
    for (final part in it.model.parts) {
      if (!part.shadow) continue;
      for (final face in part.faces) {
        final d = face.nx * lx + face.ny * sun[1] / ys + face.nz * lz;
        if (d <= 0 && !face.twoSided) continue;
        final v = face.v;
        final n = face.count;
        double x0 = 0, y0 = 0, xp = 0, yp = 0;
        for (int i = 0; i < n; i++) {
          final mx = v[i * 3] * s, my = v[i * 3 + 1] * s * ys, mz = v[i * 3 + 2] * s;
          final wx = mx * cy + mz * sy - kxs * my;
          final wz = -mx * sy + mz * cy - kzs * my;
          final px = f.ax * wx + f.az * wz;
          final py = f.bx * wx + f.bz * wz;
          if (i == 0) {
            x0 = px;
            y0 = py;
          } else if (i >= 2) {
            pos
              ..add(x0)
              ..add(y0)
              ..add(xp)
              ..add(yp)
              ..add(px)
              ..add(py);
          }
          xp = px;
          yp = py;
        }
      }
    }
    final rec = ui.PictureRecorder();
    if (pos.isNotEmpty) {
      ui.Canvas(rec).drawVertices(
        ui.Vertices.raw(ui.VertexMode.triangles, Float32List.fromList(pos)),
        ui.BlendMode.src,
        ui.Paint()..color = const ui.Color(0xFF101830),
      );
    }
    return rec.endRecording();
  }
}

/// Draw tiles [x0]..[x1] x [z0]..[z1] (inclusive) of a ground map as one
/// smooth-shaded triangle mesh on the y = 0 plane.
///
/// Each tile is four triangles fanned from its corners to its centre.
/// [colors] fills `out[0..4]` for tile (x, z) with the ARGB colours of its
/// corners (x, z), (x + 1, z), (x + 1, z + 1), (x, z + 1) and its centre.
/// Sharing corner colours between neighbouring tiles blends the map
/// smoothly; the centre keeps each tile's own character.
void paintIsoGroundMesh(
  ui.Canvas canvas,
  IsoFrame f, {
  required int x0,
  required int x1,
  required int z0,
  required int z1,
  required void Function(int x, int z, Int32List out) colors,
}) {
  final w = x1 - x0 + 1, h = z1 - z0 + 1;
  if (w <= 0 || h <= 0) return;
  final tiles = w * h;
  final pos = Float32List(tiles * 24);
  final col = Int32List(tiles * 12);
  final out = Int32List(5);
  final px = Float64List(4), pz = Float64List(4);
  int pi = 0, ci = 0;
  for (int x = x0; x <= x1; x++) {
    for (int z = z0; z <= z1; z++) {
      colors(x, z, out);
      final xa = x.toDouble(), za = z.toDouble();
      px
        ..[0] = xa
        ..[1] = xa + 1
        ..[2] = xa + 1
        ..[3] = xa;
      pz
        ..[0] = za
        ..[1] = za
        ..[2] = za + 1
        ..[3] = za + 1;
      final mx = f.sx(xa + 0.5, za + 0.5), my = f.sy(xa + 0.5, 0, za + 0.5);
      for (int k = 0; k < 4; k++) {
        final k2 = (k + 1) & 3;
        pos[pi++] = f.sx(px[k], pz[k]);
        pos[pi++] = f.sy(px[k], 0, pz[k]);
        pos[pi++] = f.sx(px[k2], pz[k2]);
        pos[pi++] = f.sy(px[k2], 0, pz[k2]);
        pos[pi++] = mx;
        pos[pi++] = my;
        col[ci++] = out[k];
        col[ci++] = out[k2];
        col[ci++] = out[4];
      }
    }
  }
  canvas.drawVertices(
    ui.Vertices.raw(ui.VertexMode.triangles, pos, colors: col),
    ui.BlendMode.dst,
    ui.Paint(),
  );
}
