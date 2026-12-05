import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Transform, Matrix4;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/src/gpu_scene_common.dart';

/// Left half red, right half blue.
ImageTexture halves() {
  final px = Uint8List(8 * 8 * 4);
  for (int y = 0; y < 8; y++) {
    for (int x = 0; x < 8; x++) {
      final o = (y * 8 + x) * 4;
      px[o] = x < 4 ? 255 : 0;
      px[o + 2] = x < 4 ? 0 : 255;
      px[o + 3] = 255;
    }
  }
  return ImageTexture(8, 8, px, repeat: false);
}

void main() {
  shadowMapTests();
  uvAndOcclusionTests();
  cullingTests();
  test('ImageTexture samples, tiles and clamps', () {
    final out = Float32List(4);
    final t = halves();
    t.sample(0.1, 0.5, out);
    expect(out, <double>[1, 0, 0, 1]);
    t.sample(0.9, 0.5, out);
    expect(out, <double>[0, 0, 1, 1]);
    t.sample(7.0, 0.5, out); // clamped to the right edge
    expect(out[2], 1);
    final c = ImageTexture.checker(size: 16, cells: 2);
    c.sample(0.25, 0.25, out);
    final a = out[0];
    c.sample(1.75, 0.25, out); // tiles: 1.75 is the second cell again
    expect(out[0], isNot(a));
    c.sample(1.25, 0.25, out);
    expect(out[0], a);
  });

  test('mip chain halves down to 1x1 and averages', () {
    final mips = buildMipChain(halves());
    expect(mips.map((m) => m.width).toList(), <int>[8, 4, 2, 1]);
    // The last level is the mean of the image: half red, half blue.
    expect(mips.last.pixels[0], closeTo(128, 1));
    expect(mips.last.pixels[2], closeTo(128, 1));
    expect(mips.last.pixels[3], 255);
  });

  test('MeshBuilder gives quads and grids UVs', () {
    final q = (MeshBuilder()..quad(Vector3(0, 0, 0), Vector3(2, 0, 0), Vector3(2, 1, 0), Vector3(0, 1, 0))).build();
    final uvs = q.uvs!;
    for (int i = 0; i < q.vertexCount; i++) {
      // u follows x; v runs from 1 at the bottom to 0 at the top.
      expect(uvs[i].x, closeTo(q.positions[i].x / 2, 1e-6));
      expect(uvs[i].y, closeTo(1 - q.positions[i].y, 1e-6));
    }
    final g = (MeshBuilder()..grid(4, 4, 2, 2)).build();
    expect(g.uvs!.map((v) => v.x).reduce((a, b) => a > b ? a : b), 1);
    expect(g.uvs!.map((v) => v.y).reduce((a, b) => a < b ? a : b), 0);
    // Packed for the GPU devices: 12 floats a vertex, uv last.
    final v = packSceneVertices(q);
    expect(v.data.length, q.vertexCount * kSceneVertexFloats);
    expect(v.data[10], uvs[0].x);
    expect(v.data[11], uvs[0].y);
  });

  test('round shapes get UVs that wrap once', () {
    for (final mesh in <Mesh>[
      (MeshBuilder()..cylinder(Vector3.zero(), 1, 2, segments: 8)).build(),
      (MeshBuilder()..cylinder(Vector3.zero(), 1, 2, segments: 8, smooth: false)).build(),
      (MeshBuilder()..sphere(Vector3.zero(), 1, segments: 8, rings: 6)).build(),
      (MeshBuilder()..torus(Vector3.zero(), 2, 0.5, segments: 8, sides: 6)).build(),
      (MeshBuilder()..lathe(<Vector2>[Vector2(1, 0), Vector2(1, 1), Vector2(0.5, 2)], segments: 8)).build(),
      (MeshBuilder()..roundedBox(Vector3.zero(), Vector3(2, 1, 3), 0.2)).build(),
      (MeshBuilder()
            ..extrude(<Vector2>[Vector2(0, 0), Vector2(2, 0), Vector2(2, 1), Vector2(0, 1)], 0.5, bevel: 0.05))
          .build(),
    ]) {
      final uvs = mesh.uvs!;
      expect(uvs.length, mesh.vertexCount);
      double lo = 1, hi = 0, vlo = 1, vhi = 0;
      for (final t in uvs) {
        expect(t.x, inInclusiveRange(0, 1));
        expect(t.y, inInclusiveRange(0, 1));
        if (t.x < lo) lo = t.x;
        if (t.x > hi) hi = t.x;
        if (t.y < vlo) vlo = t.y;
        if (t.y > vhi) vhi = t.y;
      }
      // The wall uses the whole texture both ways (caps sit at 0, 0).
      expect(lo, 0);
      expect(hi, 1);
      expect(vlo, 0);
      expect(vhi, 1);
    }
    // A cylinder's v follows its height: 1 at the base, 0 at the top.
    final c = (MeshBuilder()..cylinder(Vector3.zero(), 1, 2, segments: 8, caps: false)).build();
    for (int i = 0; i < c.vertexCount; i++) {
      expect(c.uvs![i].y, closeTo(c.positions[i].y < 0 ? 1 : 0, 1e-6));
    }
  });

  test('extrude caps lay the texture over the outline, front and back', () {
    final m = (MeshBuilder()
          ..maxEdge = 0.3
          ..extrude(<Vector2>[Vector2(0, 0), Vector2(2, 0), Vector2(2, 1), Vector2(0, 1)], 0.5))
        .build();
    for (int i = 0; i < m.vertexCount; i++) {
      final p = m.positions[i], t = m.uvs![i];
      if ((p.z - 0.25).abs() < 1e-9 && m.normals![i].z > 0.9) {
        // Front cap: u follows x, v runs down from the top.
        expect(t.x, closeTo(p.x / 2, 1e-6));
        expect(t.y, closeTo(1 - p.y, 1e-6));
      } else if ((p.z + 0.25).abs() < 1e-9 && m.normals![i].z < -0.9) {
        // Back cap, seen from behind: u runs the other way.
        expect(t.x, closeTo(1 - p.x / 2, 1e-6));
      }
    }
  });

  test('normalFromHeight points normals down the slope, up the image as +y', () {
    // A ramp rising to the right: normals lean left (-x).
    final ramp = ImageTexture.normalFromHeight(16, (u, v) => u, repeat: false);
    final out = Float32List(4);
    ramp.sample(0.5, 0.5, out);
    expect(out[0], lessThan(0.45));
    expect(out[1], closeTo(0.5, 0.02));
    // A slope rising toward the top of the image (v small): normals lean
    // down the image, which is -y in the map's convention.
    final hill = ImageTexture.normalFromHeight(16, (u, v) => 1 - v, repeat: false);
    hill.sample(0.5, 0.5, out);
    expect(out[1], lessThan(0.45));
    // Flat: straight out.
    final flat = ImageTexture.normalFromHeight(8, (u, v) => 0);
    flat.sample(0.3, 0.7, out);
    expect(out[0], closeTo(0.5, 0.01));
    expect(out[2], closeTo(1, 0.01));
  });

  test('the draw block flags which maps a surface uses', () {
    final data = Float32List(kSceneDrawFloats);
    final cmd = DrawCommand(mesh: cuboidMesh(), model: Matrix4.identity(), tint: Vector4(1, 1, 1, 1), vertexCount: 36);
    writeSceneDraw(data, 0, cmd, Surface());
    expect(data.sublist(40, 43), <double>[0, 0, 0]);
    final map = ImageTexture.checker(size: 4);
    writeSceneDraw(data, 0, cmd,
        Surface(normalMap: map, normalScale: 2, roughnessMap: map, emissiveMap: map, emissiveMapStrength: 0.5));
    expect(data.sublist(40, 43), <double>[2, 1, 0.5]);
  });

  testWidgets('canvas device adds an emissive map at each vertex', (tester) async {
    await tester.runAsync(() async {
      final scene = Scene3D(camera: Camera(position: Vector3(0, 0, 6), lookAt: Vector3.zero()), ambient: 0);
      final b = MeshBuilder(color: Vector4(0, 0, 0, 1))..maxEdge = 0.5;
      b.quad(Vector3(-2, -2, 0), Vector3(2, -2, 0), Vector3(2, 2, 0), Vector3(-2, 2, 0));
      final red = ImageTexture(1, 1, Uint8List.fromList(<int>[255, 0, 0, 255]));
      scene.add(b.build(), surface: Surface(specular: 0, emissiveMap: red));
      final rec = ui.PictureRecorder();
      scene.render(Canvas(rec), const Rect.fromLTWH(0, 0, 50, 50));
      final img = await rec.endRecording().toImage(50, 50);
      final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      const o = (25 * 50 + 25) * 4;
      expect(data.getUint8(o), 255);
      expect(data.getUint8(o + 1), 0);
    });
  });

  testWidgets('canvas device tints a mesh by its texture', (tester) async {
    await tester.runAsync(() async {
      final scene = Scene3D(camera: Camera(position: Vector3(0, 0, 6), lookAt: Vector3.zero()));
      final b = MeshBuilder()..maxEdge = 0.1;
      b.quad(Vector3(-2, -2, 0), Vector3(2, -2, 0), Vector3(2, 2, 0), Vector3(-2, 2, 0));
      scene.add(b.build(), surface: Surface(unlit: true, texture: halves()));
      final rec = ui.PictureRecorder();
      scene.render(Canvas(rec), const Rect.fromLTWH(0, 0, 100, 100));
      final img = await rec.endRecording().toImage(100, 100);
      final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      int at(int x, int y) => (data.getUint8((y * 100 + x) * 4) << 16) | data.getUint8((y * 100 + x) * 4 + 2);
      expect(at(30, 50), 0xFF0000); // left half: red
      expect(at(70, 50), 0x0000FF); // right half: blue
    });
  });

  testWidgets('paintTexture and textureFromBytes produce pixels', (tester) async {
    await tester.runAsync(() async {
      final t = await paintTexture(4, 2, (canvas, size) {
        canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF00FF00));
      });
      expect(t.width, 4);
      expect(t.pixels.sublist(0, 4), <int>[0, 255, 0, 255]);
      expect(t.repeat, isFalse);
    });
  });

  test('glTF hands back a material\'s embedded base-color image', () {
    final fake = base64Encode(<int>[1, 2, 3, 4, 5]);
    final json = <String, dynamic>{
      'asset': <String, dynamic>{'version': '2.0'},
      'nodes': <dynamic>[
        <String, dynamic>{'mesh': 0}
      ],
      'meshes': <dynamic>[
        <String, dynamic>{
          'primitives': <dynamic>[
            <String, dynamic>{
              'attributes': <String, int>{'POSITION': 0, 'TEXCOORD_0': 1},
              'material': 0
            }
          ]
        }
      ],
      'materials': <dynamic>[
        <String, dynamic>{
          'pbrMetallicRoughness': <String, dynamic>{
            'baseColorTexture': <String, int>{'index': 0}
          },
          'normalTexture': <String, num>{'index': 1, 'scale': 0.5},
          'emissiveTexture': <String, int>{'index': 0},
          'emissiveFactor': <double>[0.8, 0.2, 0.1],
        }
      ],
      'textures': <dynamic>[
        <String, int>{'source': 0},
        <String, int>{'source': 1},
      ],
      'images': <dynamic>[
        <String, String>{'uri': 'data:image/png;base64,$fake'},
        <String, String>{'uri': 'data:image/png;base64,${base64Encode(<int>[9, 9])}'},
      ],
      'buffers': <dynamic>[
        <String, dynamic>{
          'byteLength': 60,
          'uri': 'data:application/octet-stream;base64,${base64Encode(Float32List.fromList(<double>[
                0, 0, 0, 1, 0, 0, 0, 1, 0, // positions
                0, 1, 1, 1, 0, 0, // uvs
              ]).buffer.asUint8List())}'
        }
      ],
      'bufferViews': <dynamic>[
        <String, int>{'buffer': 0, 'byteOffset': 0, 'byteLength': 36},
        <String, int>{'buffer': 0, 'byteOffset': 36, 'byteLength': 24},
      ],
      'accessors': <dynamic>[
        <String, dynamic>{'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'},
        <String, dynamic>{'bufferView': 1, 'componentType': 5126, 'count': 3, 'type': 'VEC2'},
      ],
    };
    final prim = loadGltf(jsonEncode(json)).nodes.single.primitives.single;
    expect(prim.baseColorImage, <int>[1, 2, 3, 4, 5]);
    expect(prim.normalImage, <int>[9, 9]);
    expect(prim.emissiveImage, <int>[1, 2, 3, 4, 5]);
    expect(prim.surface.normalScale, 0.5);
    expect(prim.surface.emissive, 0); // the glow comes from the map
    expect(prim.surface.emissiveMapStrength, closeTo(0.8, 1e-9));
    expect(prim.mesh.uvs![1], Vector2(1, 1));
    expect(prim.surface.texture, isNull); // decoded later, by decodeGltfTextures
  });
}

// Shadow maps: the maths both GPU devices share.
void shadowMapTests() {
  test('the light matrix frames the shadow area and orders depth along the light', () {
    final settings = CanvasRenderDevice()
      ..shadowDirection = Vector3(-0.4, -1, -0.3)
      ..shadowCenter = Vector3(5, 1, -2)
      ..shadowExtent = 6;
    final m = sceneLightMatrix(settings);
    // The centre lands in the middle of the map.
    final c = m.transformed3(settings.shadowCenter.clone());
    expect(c.x, closeTo(0, 1e-4));
    expect(c.y, closeTo(0, 1e-4));
    expect(c.z, inInclusiveRange(-1, 1));
    // A point further along the light's travel is deeper.
    final dir = settings.shadowDirection.normalized();
    final nearer = m.transformed3(settings.shadowCenter - dir * 2);
    final further = m.transformed3(settings.shadowCenter + dir * 2);
    expect(further.z, greaterThan(nearer.z));
    // Points at the edge of the extent are at the edge of the map.
    var edge = 0.0;
    for (final p in <Vector3>[Vector3(11, 1, -2), Vector3(-1, 1, -2), Vector3(5, 1, 4), Vector3(5, 1, -8)]) {
      final q = m.transformed3(p);
      edge = edge < q.x.abs() ? q.x.abs() : edge;
      edge = edge < q.y.abs() ? q.y.abs() : edge;
    }
    expect(edge, lessThanOrEqualTo(1.0 + 1e-4));
    expect(edge, greaterThan(0.8));
    // A light pointing straight down still gives a usable matrix.
    settings.shadowDirection = Vector3(0, -1, 0);
    expect(sceneLightMatrix(settings).storage.every((v) => v.isFinite), isTrue);
  });

  test('frame block carries the shadow map settings; the light pass turns them off', () {
    final settings = CanvasRenderDevice()
      ..shadowMaps = true
      ..shadowMapSize = 1024
      ..shadowOpacity = 0.5;
    final frame = Float32List(kSceneFrameFloats);
    packSceneFrame(frame, const <DrawCommand>[], settings);
    expect(frame[kFrameShadowMap], 1);
    expect(frame[kFrameShadowMap + 1], 1024);
    expect(frame[kFrameShadowMap + 2], 1, reason: 'one cascade by default');
    expect(frame[kFrameShadowMap + 3], 0.5);
    expect(sceneShadowPasses(settings), 0); // the map replaces planar shadows
    // One cascade is exactly the old fixed box.
    final box = sceneLightMatrix(settings).storage;
    for (int i = 0; i < 16; i++) {
      expect(frame[kFrameCascadeMatrices + i], closeTo(box[i], 1e-6));
    }
    final light = Float32List(kSceneFrameFloats);
    packSceneLightFrame(frame, light);
    // The light pass sees with the light's matrix and does not sample the map.
    for (int i = 0; i < 16; i++) {
      expect(light[i], frame[kFrameCascadeMatrices + i]);
    }
    expect(light[kFrameShadowMap], 0);
    settings.shadowMaps = false;
    expect(sceneShadowPasses(settings), 8);
  });

  group('shadow cascades', () {
    CanvasRenderDevice looking(Vector3 from, Vector3 at) {
      final camera = Camera(position: from, lookAt: at, fovDegrees: 60, near: 0.5, far: 400);
      return CanvasRenderDevice()
        ..shadowMaps = true
        ..shadowMapSize = 1024
        ..shadowCascades = 3
        ..shadowDistance = 90
        ..cameraPosition = from
        ..viewProjection = camera.viewProjection(16 / 9);
    }

    test('slices run from the camera out to the shadow distance, nearer ones smaller', () {
      final settings = looking(Vector3(0, 6, 20), Vector3(0, 0, 0));
      final c = sceneShadowCascades(settings);
      expect(c.length, 3);
      expect(c[0].far, lessThan(c[1].far));
      expect(c[1].far, lessThan(c[2].far));
      expect(c[2].far, closeTo(90, 1e-6));
      expect(c[0].radius, lessThan(c[1].radius));
      expect(c[1].radius, lessThan(c[2].radius));

      final frame = Float32List(kSceneFrameFloats);
      packSceneFrame(frame, const <DrawCommand>[], settings);
      expect(sceneCascadeCount(frame), 3);
      expect(frame[kFrameShadowSplits + 2], closeTo(90, 1e-3));
      final light = Float32List(kSceneFrameFloats);
      packSceneLightFrame(frame, light, 2);
      expect(light[0], frame[kFrameCascadeMatrices + 32]);
    });

    test('each cascade box holds what the camera sees in its slice', () {
      final from = Vector3(3, 8, 25), at = Vector3(-2, 0, -10);
      final settings = looking(from, at);
      final cascades = sceneShadowCascades(settings);
      final forward = (at - from).normalized();
      var start = 0.6;
      for (final c in cascades) {
        // Points straight ahead and off to the sides, within the slice.
        final side = forward.cross(Vector3(0, 1, 0)).normalized();
        for (final d in <double>[start, (start + c.far) / 2, c.far - 1e-3]) {
          for (final s in <double>[-0.4, 0, 0.4]) {
            final p = from + forward * d + side * (s * d);
            final q = c.lightMatrix.transformed3(p);
            expect(q.x.abs(), lessThanOrEqualTo(1.0 + 1e-4), reason: 'x at depth $d');
            expect(q.y.abs(), lessThanOrEqualTo(1.0 + 1e-4), reason: 'y at depth $d');
          }
        }
        start = c.far;
      }
    });

    test('boxes sit on the shadow-map texel grid, so edges do not crawl', () {
      final settings = looking(Vector3(0, 6, 20), Vector3(0, 0, 0));
      double centreX(ShadowCascade c) {
        // The box centre in light space: where the matrix maps x to 0.
        final inv = Matrix4.inverted(c.lightMatrix);
        final mid = inv.transformed3(Vector3.zero());
        final dir = settings.shadowDirection.normalized();
        final view = Camera(position: Vector3.zero(), lookAt: dir).viewMatrix();
        return view.transformed3(mid).x;
      }

      for (final c in sceneShadowCascades(settings)) {
        final texel = 2 * c.radius / settings.shadowMapSize;
        final steps = centreX(c) / texel;
        expect((steps - steps.round()).abs(), lessThan(1e-2));
      }
      // A camera nudge smaller than a texel leaves the near box where it
      // was on the map (only its depth range may shift, which is harmless).
      final before = sceneShadowCascades(settings).first.lightMatrix;
      final nudged = looking(Vector3(0.001, 6, 20), Vector3(0.001, 0, 0));
      final after = sceneShadowCascades(nudged).first.lightMatrix;
      for (final p in <Vector3>[Vector3(0, 0, 0), Vector3(3, 1, -4), Vector3(-2, 0.5, 6)]) {
        final a = before.transformed3(p.clone()), b = after.transformed3(p.clone());
        expect(b.x, closeTo(a.x, 1e-5));
        expect(b.y, closeTo(a.y, 1e-5));
      }
    });
  });
}

void uvAndOcclusionTests() {
  group('texture transform and occlusion', () {
    test('uvMatrix follows KHR_texture_transform: scale, then rotate, then offset', () {
      (double, double) apply(Surface s, double u, double v) {
        final m = s.uvMatrix;
        return (m[0] * u + m[1] * v + m[2], m[3] * u + m[4] * v + m[5]);
      }

      final plain = Surface();
      expect(plain.hasUvTransform, isFalse);
      expect(apply(plain, 0.3, 0.7), (0.3, 0.7));
      // The spec's rotation turns (1, 0) towards (0, 1).
      final (u, v) = apply(Surface(uvRotation: math.pi / 2), 1, 0);
      expect(u, closeTo(0, 1e-12));
      expect(v, closeTo(1, 1e-12));
      // Scale first, then rotate, then offset.
      final (u2, v2) = apply(Surface(uvScaleU: 2, uvRotation: math.pi / 2, uvOffsetU: 0.5), 1, 0);
      expect(u2, closeTo(0.5, 1e-12));
      expect(v2, closeTo(2, 1e-12));
    });

    test('the draw block carries the occlusion strength and the transform rows', () {
      final data = Float32List(kSceneDrawFloats);
      final cmd = DrawCommand(mesh: cuboidMesh(), model: Matrix4.identity(), tint: Vector4(1, 1, 1, 1), vertexCount: 36);
      writeSceneDraw(data, 0, cmd, Surface());
      expect(data.sublist(43, 52), <double>[0, 1, 0, 0, 0, 0, 1, 0, 0], reason: 'identity transform');
      final ao = ImageTexture(1, 1, Uint8List.fromList(<int>[128, 0, 0, 255]));
      writeSceneDraw(data, 0, cmd, Surface(occlusionMap: ao, occlusionStrength: 0.75, uvScaleU: 4, uvOffsetV: 0.25));
      expect(data[43], 0.75);
      expect(data[44], 4);
      expect(data[50], 0.25);
    });

    test('glTF reads the occlusion texture and KHR_texture_transform', () {
      final png = base64Encode(<int>[9, 9, 9]);
      final pos = Float32List.fromList(<double>[0, 0, 0, 1, 0, 0, 0, 1, 0]).buffer.asUint8List();
      final text = jsonEncode(<String, dynamic>{
        'asset': <String, dynamic>{'version': '2.0'},
        'nodes': <dynamic>[<String, dynamic>{'mesh': 0}],
        'meshes': <dynamic>[
          <String, dynamic>{
            'primitives': <dynamic>[
              <String, dynamic>{'attributes': <String, int>{'POSITION': 0}, 'material': 0}
            ]
          }
        ],
        'materials': <dynamic>[
          <String, dynamic>{
            'pbrMetallicRoughness': <String, dynamic>{
              'baseColorTexture': <String, dynamic>{
                'index': 0,
                'extensions': <String, dynamic>{
                  'KHR_texture_transform': <String, dynamic>{
                    'offset': <double>[0.5, 0.25], 'rotation': 0.3, 'scale': <double>[2, 3],
                  }
                },
              },
            },
            'occlusionTexture': <String, dynamic>{'index': 0, 'strength': 0.6},
          }
        ],
        'textures': <dynamic>[<String, dynamic>{'source': 0}],
        'images': <dynamic>[<String, dynamic>{'uri': 'data:image/png;base64,$png'}],
        'buffers': <dynamic>[
          <String, dynamic>{'byteLength': pos.length, 'uri': 'data:application/octet-stream;base64,${base64Encode(pos)}'}
        ],
        'bufferViews': <dynamic>[<String, dynamic>{'buffer': 0, 'byteLength': pos.length}],
        'accessors': <dynamic>[
          <String, dynamic>{'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'}
        ],
      });
      final p = loadGltf(text).nodes.single.primitives.single;
      expect(p.occlusionImage, <int>[9, 9, 9]);
      expect(p.surface.occlusionStrength, closeTo(0.6, 1e-9));
      expect(p.surface.uvOffsetU, 0.5);
      expect(p.surface.uvOffsetV, 0.25);
      expect(p.surface.uvScaleU, 2);
      expect(p.surface.uvScaleV, 3);
      expect(p.surface.uvRotation, closeTo(0.3, 1e-9));
    });

    testWidgets('canvas device applies the texture transform and darkens occluded ambient', (tester) async {
      await tester.runAsync(() async {
        Future<int Function(int, int)> render(Surface surface, {double ambient = 0.3, List<Light>? lights}) async {
          final scene = Scene3D(
              camera: Camera(position: Vector3(0, 0, 6), lookAt: Vector3.zero()),
              ambient: ambient,
              lights: lights ?? const <Light>[]);
          final b = MeshBuilder()..maxEdge = 0.1;
          b.quad(Vector3(-2, -2, 0), Vector3(2, -2, 0), Vector3(2, 2, 0), Vector3(-2, 2, 0));
          scene.add(b.build(), surface: surface);
          final rec = ui.PictureRecorder();
          scene.render(Canvas(rec), const Rect.fromLTWH(0, 0, 100, 100));
          final img = await rec.endRecording().toImage(100, 100);
          final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          return (x, y) => (data.getUint8((y * 100 + x) * 4) << 16) | data.getUint8((y * 100 + x) * 4 + 2);
        }

        // Sliding a repeating halves texture by half its width swaps the
        // colours.
        final tiled = ImageTexture(8, 8, halves().pixels, repeat: true);
        final slid = await render(Surface(unlit: true, texture: tiled, uvOffsetU: 0.5));
        expect(slid(30, 50), 0x0000FF);
        expect(slid(70, 50), 0xFF0000);

        // Occlusion: the black half of the map takes the ambient away.
        final ao = halves(); // red channel: 255 on the left, 0 on the right
        final lit = await render(Surface(specular: 0, occlusionMap: ao), ambient: 0.8);
        final left = lit(30, 50) >> 16, right = lit(70, 50) >> 16;
        expect(left, greaterThan(30));
        expect(right, lessThan(left / 4), reason: 'occluded: $right, open: $left');
        // Without the map both halves match.
        final open = await render(Surface(specular: 0), ambient: 0.8);
        expect(open(70, 50) >> 16, closeTo(left, 2));
      });
    });
  });
}

void cullingTests() {
  group('GPU culling bounds', () {
    test('a draw\'s sphere follows its model matrix', () {
      final v = packSceneVertices(cuboidMesh()); // the cube spans -1..1
      expect(v.radius, closeTo(math.sqrt(3), 1e-6));
      final cmd = DrawCommand(
          mesh: cuboidMesh(),
          model: Matrix4.compose(Vector3(5, 0, 0), Quaternion.identity(), Vector3.all(2)),
          tint: Vector4(1, 1, 1, 1),
          vertexCount: 36);
      final sphere = sceneDrawSphere(cmd, v.center, v.radius);
      expect(sphere.center.x, closeTo(5, 1e-6));
      expect(sphere.radius, closeTo(2 * math.sqrt(3), 1e-5));
    });

    test('an instanced batch is bounded by all its copies, refreshed when it changes', () {
      final batch = InstancedMesh(cuboidMesh())
        ..addAt(Vector3(-10, 0, 0))
        ..addAt(Vector3(10, 0, 0));
      final v = packSceneVertices(batch.mesh);
      DrawCommand cmd() => DrawCommand(
          mesh: batch.mesh, model: Matrix4.identity(), tint: Vector4(1, 1, 1, 1), vertexCount: 36, instances: batch);
      var s = sceneDrawSphere(cmd(), v.center, v.radius);
      expect(s.center.x, closeTo(0, 1e-6));
      expect(s.radius, greaterThanOrEqualTo(10 + math.sqrt(3) - 1e-6));
      batch.addAt(Vector3(0, 0, 40));
      s = sceneDrawSphere(cmd(), v.center, v.radius);
      expect(s.radius, greaterThan(20), reason: 'the new copy is inside the bounds');
    });

    test('a caster counts for a cascade when it overlaps the box across the light', () {
      final settings = CanvasRenderDevice()
        ..shadowMaps = true
        ..shadowCenter = Vector3.zero()
        ..shadowExtent = 10
        ..shadowDirection = Vector3(0, -1, 0.01);
      final frame = Float32List(kSceneFrameFloats);
      packSceneFrame(frame, const <DrawCommand>[], settings);
      expect(sceneSphereInCascade(frame, 0, (center: Vector3(5, 0, 5), radius: 1)), isTrue);
      expect(sceneSphereInCascade(frame, 0, (center: Vector3(30, 0, 0), radius: 1)), isFalse);
      expect(sceneSphereInCascade(frame, 0, (center: Vector3(11.5, 0, 0), radius: 2)), isTrue,
          reason: 'its edge reaches into the box');
      expect(sceneSphereInCascade(frame, 0, (center: Vector3(0, 50, 0), radius: 1)), isTrue,
          reason: 'high above the box along the light still casts into it');
    });
  });
}
