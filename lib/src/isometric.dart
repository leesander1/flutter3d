/// Isometric grid projection — map 3D world coords onto a 2D isometric grid.
///
/// An isometric view rotates the camera ~45° around the Y axis and tilts it
/// ~35.264° (atan(1/sqrt(2))) so the three axes project to the screen with a
/// classic 2:1 diamond. A tile at grid (x, z) lands at:
///
///     screen.x = (x - z) * tileWidth  / 2
///     screen.y = (x + z) * tileHeight / 2 - worldY * depthScale
///
/// [IsoProjectionMatrix] builds the full 4x4 transform (world → iso screen).
/// [IsoGridSystem] is the ECS pass: it takes every entity that carries a
/// [Transform] + [IsoGridPosition], projects it, and writes a [ScreenPosition]
/// component. The math is pure arithmetic — no randomness — so it stays
/// deterministic across the lockstep simulation.
library;

import 'dart:math' as math;
import 'package:vector_math/vector_math.dart';

import 'camera.dart';
import 'ecs.dart';
import 'mesh.dart';
import 'transform.dart';

/// The classic 2:1 isometric tile ratio (width : height).
const double kIsoAspect = 2.0;

/// A tile's grid coordinate in world space (x = column, z = row).
class IsoGridPosition implements Component {
  IsoGridPosition({required this.x, required this.z});

  /// Column index along the X axis.
  final int x;

  /// Row index along the Z axis.
  final int z;
}

/// A projected on-screen position (2D) plus the depth used for draw order.
class ScreenPosition implements Component {
  ScreenPosition({this.x = 0.0, this.y = 0.0, this.depth = 0.0});

  double x;
  double y;

  /// Larger depth = drawn first (further away). Sort ascending before draw.
  double depth;
}

/// A reusable 4x4 isometric projection matrix.
///
/// Builds a matrix that maps world `(x, y, z)` into a 2D iso plane where y is
/// elevation (depth). Pass world coordinates through [project] to get 2D
/// screen points, or multiply against a model matrix for batched draws.
class IsoProjectionMatrix {
  IsoProjectionMatrix({
    this.tileWidth = 1.0,
    this.tileHeight = 0.5,
    this.originX = 0.0,
    this.originY = 0.0,
    this.rotation = 0.0,
  }) {
    _recompute();
  }

  /// Width of one tile on screen (X-axis extent).
  double tileWidth;

  /// Height of one tile on screen (Z-axis extent).
  double tileHeight;

  /// Screen origin offset (top-left corner of the grid's origin tile).
  double originX;
  double originY;

  /// Camera yaw in radians: rotates the ground plane (x, z) around the vertical
  /// axis before iso projection, giving a 360° view. 0 = classic diamond.
  double rotation;

  Matrix4 _matrix = Matrix4.identity();
  double _cacheTileW = -1.0, _cacheTileH = -1.0;
  double _cacheOx = 0.0, _cacheOy = 0.0;
  double _cacheRot = -1.0;

  Matrix4 _recompute() {
    // Rebuild only when inputs changed.
    if (_cacheTileW == tileWidth &&
        _cacheTileH == tileHeight &&
        _cacheOx == originX &&
        _cacheOy == originY &&
        _cacheRot == rotation) {
      return _matrix;
    }
    _cacheTileW = tileWidth;
    _cacheTileH = tileHeight;
    _cacheOx = originX;
    _cacheOy = originY;
    _cacheRot = rotation;

    final hw = tileWidth / 2.0;
    final hh = tileHeight / 2.0;
    final cos = math.cos(rotation);
    final sin = math.sin(rotation);

    // World (x, y, z) → iso screen (sx, sy) with y acting as depth/elevation.
    // The ground plane (x, z) is first rotated by `rotation`, so the camera
    // can orbit around the map:
    //   rx = x*cos - z*sin, rz = x*sin + z*cos
    //   sx = originX + (rx - rz) * hw
    //   sy = originY + (rx + rz) * hh - y * (tileHeight)  [y shrinks = up]
    // Expand (rx - rz) and (rx + rz) in terms of x, z and bake cos/sin into
    // the matrix entries.
    //   rx - rz = x*(cos - sin) + z*(-sin - cos)
    //   rx + rz = x*(cos + sin) + z*(-sin + cos)
    final m = Matrix4.zero();
    m.setEntry(0, 0, hw * (cos - sin)); // sx from x
    m.setEntry(0, 2, hw * (-sin - cos)); // sx from z
    m.setEntry(1, 0, hh * (cos + sin)); // sy from x
    m.setEntry(1, 2, hh * (-sin + cos)); // sy from z
    m.setEntry(1, 1, -tileHeight); // sy from y (elevation/depth)
    m.setEntry(0, 3, originX);
    m.setEntry(1, 3, originY);
    m.setEntry(3, 3, 1.0);
    _matrix = m;
    return m;
  }

  /// The column-major 4x4 iso projection matrix (rebuilt on demand).
  Matrix4 get matrix => _recompute();

  /// Project a world-space point to a 2D iso point.
  /// Returns a new [Vector3] where `.x/.y` are screen coords and `.z` is depth.
  Vector3 project(Vector3 world) {
    final m = matrix;
    final s = m.storage;
    return Vector3(
      s[0] * world.x + s[4] * world.y + s[8] * world.z + s[12],
      s[1] * world.x + s[5] * world.y + s[9] * world.z + s[13],
      // Depth from elevation: higher world.y = closer to viewer (lower depth).
      (world.x + world.z) * tileHeight / 2.0 + world.y * tileHeight,
    );
  }

  /// Project a grid tile (x, z) with optional elevation [y] to a 2D point.
  Vector3 projectTile(int x, int z, {double y = 0.0}) =>
      project(Vector3(x.toDouble(), y, z.toDouble()));

  /// Project a tile and return only the screen X/Y (discards depth).
  Vector2 projectTile2(int x, int z, {double y = 0.0}) {
    final p = projectTile(x, z, y: y);
    return Vector2(p.x, p.y);
  }

  /// Inverse: given iso screen coords, recover the (x, z) tile at elevation
  /// [y]. Returns `null` when the point is off-grid (negative tile index).
  ///
  ///     x = (sx / hw + sy / hh) / 2
  ///     z = (sy / hh - sx / hw) / 2
  ///
  /// This is the click-to-tile lookup used by the input system.
  ({int x, int z})? screenToTile(double sx, double sy, {double y = 0.0}) {
    final hw = tileWidth / 2.0;
    final hh = tileHeight / 2.0;
    final cos = math.cos(rotation);
    final sin = math.sin(rotation);

    // Undo the screen-space projection to recover the rotated ground coords
    // (rx, rz), then undo the yaw rotation to get the true tile (x, z).
    final dx = (sx - originX) / hw;
    final dy = (sy - originY + y * tileHeight) / hh;
    final rx = (dx + dy) / 2.0;
    final rz = (dy - dx) / 2.0;

    // Inverse of the ground-plane rotation:
    //   x = rx*cos + rz*sin
    //   z = -rx*sin + rz*cos
    final x = rx * cos + rz * sin;
    final z = -rx * sin + rz * cos;
    if (x < 0 || z < 0) return null;
    return (x: x.round(), z: z.round());
  }
}

/// ECS system: project every entity that has [IsoGridPosition] + [Transform]
/// into a [ScreenPosition], using the shared [IsoProjectionMatrix].
///
/// The transform's Y is treated as elevation; its X/Z are the tile world
/// offset. Entities without a grid position are left untouched.
class IsoGridSystem extends System {
  IsoGridSystem({IsoProjectionMatrix? matrix})
      : matrix = matrix ?? IsoProjectionMatrix();

  /// The projection used for every entity. Shared so the whole scene draws
  /// consistently on one grid.
  final IsoProjectionMatrix matrix;

  @override
  void update(World world, double dt) {
    for (final entity in world.query<IsoGridPosition>()) {
      final grid = world.componentOf<IsoGridPosition>(entity);
      if (grid == null) continue;

      final transform = world.componentOf<Transform>(entity);
      final baseX = grid.x.toDouble();
      final baseZ = grid.z.toDouble();
      final baseY = transform?.position.y ?? 0.0;
      final offsetX = transform?.position.x ?? 0.0;
      final offsetZ = transform?.position.z ?? 0.0;

      final p = matrix.project(
        Vector3(baseX + offsetX, baseY, baseZ + offsetZ),
      );

      ScreenPosition? sp = world.componentOf<ScreenPosition>(entity);
      if (sp == null) {
        sp = ScreenPosition();
        world.addComponent(entity, sp);
      }
      sp
        ..x = p.x
        ..y = p.y
        ..depth = p.z;
    }
  }
}

/// Convenience: build a default 2:1 isometric projection for a [tileWidth].
IsoProjectionMatrix isoProjection({double tileWidth = 1.0}) =>
    IsoProjectionMatrix(
      tileWidth: tileWidth,
      tileHeight: tileWidth / kIsoAspect,
    );

/// Convenience: the classic isometric tilt angle in radians.
double get isoCameraTiltRad => math.atan(1.0 / math.sqrt(2.0));

/// Build a flat, colored isometric grid mesh for [gridSize] x [gridSize]
/// tiles.
///
/// Each tile is a single quad (2 triangles) in world space occupying the
/// square `[x, x+1] x [z, z+1]` at y = 0. Colors come from [placedColors]
/// (a color per tile index, used to mark placed tiles) or fall back to
/// [unplacedColor] for every tile. The returned [Mesh] is immutable and can be
/// uploaded once and reused every frame — the GPU render device caches meshes
/// by identity.
///
/// Tile index is `x * gridSize + z` (column-major), matching
/// [IsoProjectionMatrix.screenToTile] and the example's tap-to-place lookup.
Mesh isoMesh({
  required int gridSize,
  List<Vector4>? placedColors,
  Vector4? unplacedColor,
  Vector4? placedColor,
}) {
  final unplaced = unplacedColor ?? Vector4(0.16, 0.23, 0.31, 1.0);
  final placed = placedColor ?? Vector4(0.31, 0.49, 0.55, 1.0);
  final positions = <Vector3>[];
  final colors = <Vector4>[];
  final normals = <Vector3>[];
  final uvs = <Vector2>[];
  final up = Vector3(0, 1, 0);

  for (int x = 0; x < gridSize; x++) {
    for (int z = 0; z < gridSize; z++) {
      final id = x * gridSize + z;
      final color =
          placedColors != null && id < placedColors.length
              ? placedColors[id]
              : (placedColors != null ? placed : unplaced);

      // Two triangles forming the tile quad at (x, z).
      positions.addAll(<Vector3>[
        Vector3(x.toDouble(), 0, z.toDouble()),
        Vector3((x + 1).toDouble(), 0, z.toDouble()),
        Vector3((x + 1).toDouble(), 0, (z + 1).toDouble()),
        Vector3(x.toDouble(), 0, z.toDouble()),
        Vector3((x + 1).toDouble(), 0, (z + 1).toDouble()),
        Vector3(x.toDouble(), 0, (z + 1).toDouble()),
      ]);
      colors.addAll(<Vector4>[color, color, color, color, color, color]);
      normals.addAll(<Vector3>[up, up, up, up, up, up]);
      uvs.addAll(<Vector2>[
        Vector2(0, 0), Vector2(1, 0), Vector2(1, 1),
        Vector2(0, 0), Vector2(1, 1), Vector2(0, 1),
      ]);
    }
  }

  return Mesh(positions: positions, colors: colors, normals: normals, uvs: uvs);
}

/// Compose the iso projection into an orthographic clip-space matrix so the
/// GPU's `u_viewProjection` renders a grid exactly as the Canvas painter does.
///
/// [iso] maps world → screen pixels (with [iso]'s origin at the top-left of
/// the grid). The grid occupies a screen box of [gridWidth] x [gridHeight]
/// starting at the iso origin, so an orthographic projection over that box
/// converts screen pixels to NDC [-1, 1]. Depth is spread over [near, far]
/// so stacked geometry sorts correctly.
Matrix4 isoViewProjection({
  required IsoProjectionMatrix iso,
  double gridWidth = 1,
  double gridHeight = 1,
  double near = -1,
  double far = 1,
}) {
  final o = iso.matrix;
  // Screen box for the whole grid: origin → origin + extent.
  final left = o.storage[12];
  final top = o.storage[13];
  final right = left + gridWidth;
  final bottom = top + gridHeight;
  final ortho = Camera.orthographicMatrix(
    left: left,
    right: right,
    bottom: bottom,
    top: top,
    near: near,
    far: far,
  );
  return ortho.multiplied(o);
}


/// A camera that sees exactly what an [IsoProjectionMatrix] draws: the
/// same tile under the same screen pixel, so a game that maps taps and
/// pans with the projection can draw its 3D models on the GPU over (or
/// under) its own canvas. The view is orthographic along the projection's
/// viewing direction.
///
/// Set [viewWidth] / [viewHeight] to the logical size the projection's
/// pixels are in (the canvas it centres on), and [boundsMin] / [boundsMax]
/// to a box holding everything drawn (it sets the depth range).
class IsoCamera extends Camera {
  IsoCamera(this.projection, {Vector3? boundsMin, Vector3? boundsMax, this.viewWidth = 1, this.viewHeight = 1})
      : boundsMin = boundsMin ?? Vector3(-10, -5, -10),
        boundsMax = boundsMax ?? Vector3(100, 20, 100),
        super(fovDegrees: 1, near: 1, far: 2000);

  final IsoProjectionMatrix projection;
  Vector3 boundsMin, boundsMax;
  double viewWidth, viewHeight;

  /// Unit direction from the scene toward the viewer.
  Vector3 get towardViewer {
    final c = math.cos(projection.rotation), s = math.sin(projection.rotation);
    return Vector3(c + s, 1, c - s)..normalize();
  }

  @override
  Matrix4 viewProjection(double aspect) {
    final p = projection;
    final c = math.cos(p.rotation), s = math.sin(p.rotation);
    final hw = p.tileWidth / 2, hh = p.tileHeight / 2;
    final ax = hw * (c - s), az = hw * (-s - c);
    final bx = hh * (c + s), bz = hh * (c - s);
    final th = p.tileHeight;
    final kx = c + s, kz = c - s;
    // Depth along the view (larger is nearer) over the bounds' corners.
    var dmin = double.infinity, dmax = -double.infinity;
    for (final x in <double>[boundsMin.x, boundsMax.x]) {
      for (final y in <double>[boundsMin.y, boundsMax.y]) {
        for (final z in <double>[boundsMin.z, boundsMax.z]) {
          final d = kx * x + kz * z + y;
          dmin = math.min(dmin, d);
          dmax = math.max(dmax, d);
        }
      }
    }
    final range = math.max(dmax - dmin, 1e-6);
    final w = viewWidth, h = viewHeight;
    final m = Matrix4.zero()
      ..setRow(0, Vector4(2 * ax / w, 0, 2 * az / w, 2 * p.originX / w - 1))
      ..setRow(1, Vector4(-2 * bx / h, 2 * th / h, -2 * bz / h, 1 - 2 * p.originY / h))
      // Nearest (dmax) at -1, farthest at 1.
      ..setRow(2, Vector4(-2 * kx / range, -2 / range, -2 * kz / range, 1 + 2 * dmin / range))
      ..setRow(3, Vector4(0, 0, 0, 1));
    // Where the "eye" is, for lighting and anything that asks.
    final centre = (boundsMin + boundsMax) * 0.5;
    lookAt = centre;
    position = centre + towardViewer * 1000;
    return m;
  }
}
