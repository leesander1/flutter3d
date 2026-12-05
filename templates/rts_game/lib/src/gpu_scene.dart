/// The GPU half of the RTS renderer: every building, unit and scenery
/// prop drawn by the engine's depth-buffered GPU device (Metal, Vulkan,
/// WebGPU), lit by the same sun and sky as the canvas models, with real
/// shadow-mapped shadows falling on the canvas-painted ground through a
/// shadow catcher.
///
/// The canvas renderer ([RtsRenderer]) keeps drawing the ground, fog,
/// water glints, move orders and selection under the 3D view and the
/// effects, bars and minimap over it. The camera is an [f3d.IsoCamera] on
/// the renderer's own projection, so taps, pans and zoom line up exactly.
/// Where no GPU device starts (an old browser), [active] stays false and
/// the canvas renderer draws everything as before.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter3d_engine/flutter3d.dart' as f3d;

/// One draw batch: every copy of one model in one team colour.
class _Batch {
  _Batch(this.entity, this.copies);
  final f3d.Entity entity;
  final f3d.InstancedMesh copies;
}

class RtsGpuScene {
  RtsGpuScene({required this.projection, required this.gridSize}) {
    final g = gridSize.toDouble();
    camera = f3d.IsoCamera(projection,
        boundsMin: f3d.Vector3(-2, -2, -2), boundsMax: f3d.Vector3(g + 2, 8, g + 2));
    // The canvas models' light (f3d.IsoLighting): sky ambient that is
    // brighter facing up, a warm sun and a cool fill.
    final iso = f3d.IsoLighting();
    f3d.Vector3 v(List<double> c) => f3d.Vector3(c[0], c[1], c[2]);
    final sun = v(iso.sun), fill = v(iso.fill);
    // (A directional light's direction points toward the light, as
    // IsoLighting's do; shadows travel the other way.)
    scene = f3d.Scene3D(camera: camera, ambient: 1, lights: <f3d.Light>[
      f3d.Light.directional(direction: sun, color: f3d.Vector4(iso.sunColor[0], iso.sunColor[1], iso.sunColor[2], 1)),
      f3d.Light.directional(direction: fill, color: f3d.Vector4(iso.fillColor[0], iso.fillColor[1], iso.fillColor[2], 1)),
    ]);
    scene.renderer.specular = 0;
    final sky = v(iso.sky);
    scene.device
      ..skyColor = sky * (iso.ambient + iso.ambientUp)
      ..groundColor = sky * (iso.ambient - iso.ambientUp)
      ..envSky = f3d.Vector3.zero()
      ..envHorizon = f3d.Vector3.zero()
      ..envGround = f3d.Vector3.zero()
      ..shadowMaps = true
      ..shadowDirection = -sun
      ..shadowOpacity = 0.42
      ..shadowMapSize = 2048;
    // The ground as a shadow catcher: the canvas ground shows through, with
    // the models' shadows on it.
    final ground = (f3d.MeshBuilder()
          ..quad(f3d.Vector3(0, 0, g), f3d.Vector3(g, 0, g), f3d.Vector3(g, 0, 0), f3d.Vector3(0, 0, 0)))
        .build();
    scene.add(ground, surface: f3d.Surface(shadowCatcher: true, castsShadow: false, specular: 0));
  }

  final f3d.IsoProjectionMatrix projection;
  final int gridSize;
  late final f3d.IsoCamera camera;
  late final f3d.Scene3D scene;
  final Map<(f3d.BspModel, int), _Batch> _batches = <(f3d.BspModel, int), _Batch>{};

  /// Whether the GPU drew the last frame (the canvas then leaves the models
  /// to it).
  bool get active => scene.drawnOnGpu;

  /// Draw [models] (from [RtsRenderer.lastModels]) in a view of
  /// [viewSize] logical pixels.
  void sync(List<f3d.IsoModelInstance> models, Size viewSize) {
    camera
      ..viewWidth = math.max(1, viewSize.width)
      ..viewHeight = math.max(1, viewSize.height);
    _fitShadows(viewSize);
    for (final b in _batches.values) {
      b.copies.clear();
    }
    for (final it in models) {
      final key = (it.model, it.team);
      final batch = _batches[key] ??= _newBatch(it.model, it.team);
      final s = it.scale * it.pop;
      final m = f3d.Matrix4.compose(
        f3d.Vector3(it.x, it.lift, it.z),
        f3d.Quaternion.axisAngle(f3d.Vector3(0, 1, 0), it.yaw),
        f3d.Vector3(s, s * it.yScale, s),
      );
      // Remembered through fog: dimmer and bluer. Hit: a red flash.
      var r = 1.0, g = 1.0, b = 1.0;
      if (it.dim) {
        r = 0.5;
        g = 0.55;
        b = 0.65;
      }
      if (it.flash > 0) {
        g *= 1 - 0.47 * it.flash;
        b *= 1 - 0.52 * it.flash;
      }
      batch.copies.add(m, tint: f3d.Vector4(r, g, b, 1));
    }
  }

  _Batch _newBatch(f3d.BspModel model, int team) {
    final mesh = f3d.bspMeshOf(model, teamColor: team).mesh;
    final copies = f3d.InstancedMesh(mesh);
    final e = scene.group();
    scene.world
      ..addComponent(e, copies)
      ..addComponent(e, f3d.Surface(specular: 0));
    return _Batch(e, copies);
  }

  /// The shadow map covers what is on screen (sharper zoomed in).
  void _fitShadows(Size view) {
    final f = f3d.IsoFrame.of(projection);
    final (cx, cz) = f.groundAt(view.width / 2, view.height / 2);
    final across = math.max(view.width / projection.tileWidth, view.height / projection.tileHeight);
    final g = gridSize.toDouble();
    scene.device
      ..shadowCenter = f3d.Vector3(cx.clamp(0, g), 0, cz.clamp(0, g))
      ..shadowExtent = (across * 0.8 + 3).clamp(6, g);
  }
}
