import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

/// A two-joint arm under an "Armature" node at x = 5, skinning a strip from
/// y = 0 to y = 2. The mesh node itself sits at x = 2 (glTF ignores a skinned
/// mesh node's own transform). One animation, "bend", turns the elbow a
/// quarter turn about z over one second.
String armGltf() {
  final b = BytesBuilder();
  int at() => b.length;
  void f32(List<double> v) => b.add(Float32List.fromList(v).buffer.asUint8List());
  final pos = at();
  f32(<double>[-0.1, 0, 0, 0.1, 0, 0, 0.1, 2, 0, -0.1, 2, 0]);
  final jnt = at();
  b.add(Uint8List.fromList(<int>[0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]));
  final wgt = at();
  f32(<double>[1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]);
  final idx = at();
  b.add(Uint16List.fromList(<int>[0, 1, 2, 0, 2, 3]).buffer.asUint8List());
  final ibm = at();
  f32(<double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, /**/ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, -1, 0, 1]);
  final tin = at();
  f32(<double>[0, 1]);
  final rot = at();
  final s = math.sin(math.pi / 4), c = math.cos(math.pi / 4);
  f32(<double>[0, 0, 0, 1, 0, 0, s, c]);
  final bytes = b.toBytes();
  Map<String, dynamic> view(int offset, int length) =>
      <String, dynamic>{'buffer': 0, 'byteOffset': offset, 'byteLength': length};
  return jsonEncode(<String, dynamic>{
    'asset': <String, dynamic>{'version': '2.0'},
    'scene': 0,
    'scenes': <dynamic>[
      <String, dynamic>{'nodes': <int>[0, 3]}
    ],
    'nodes': <dynamic>[
      <String, dynamic>{'name': 'Armature', 'translation': <double>[5, 0, 0], 'children': <int>[1]},
      <String, dynamic>{'name': 'root', 'children': <int>[2]},
      <String, dynamic>{'name': 'tip', 'translation': <double>[0, 1, 0]},
      <String, dynamic>{'name': 'body', 'mesh': 0, 'skin': 0, 'translation': <double>[2, 0, 0]},
    ],
    'skins': <dynamic>[
      <String, dynamic>{'joints': <int>[1, 2], 'inverseBindMatrices': 4}
    ],
    'meshes': <dynamic>[
      <String, dynamic>{
        'primitives': <dynamic>[
          <String, dynamic>{
            'attributes': <String, int>{'POSITION': 0, 'JOINTS_0': 1, 'WEIGHTS_0': 2},
            'indices': 3,
          }
        ]
      }
    ],
    'animations': <dynamic>[
      <String, dynamic>{
        'name': 'bend',
        'channels': <dynamic>[
          <String, dynamic>{
            'sampler': 0,
            'target': <String, dynamic>{'node': 2, 'path': 'rotation'}
          }
        ],
        'samplers': <dynamic>[
          <String, dynamic>{'input': 5, 'output': 6, 'interpolation': 'LINEAR'}
        ],
      }
    ],
    'buffers': <dynamic>[
      <String, dynamic>{'byteLength': bytes.length, 'uri': 'data:application/octet-stream;base64,${base64Encode(bytes)}'}
    ],
    'bufferViews': <dynamic>[
      view(pos, 48), view(jnt, 16), view(wgt, 64), view(idx, 12), view(ibm, 128), view(tin, 8), view(rot, 32),
    ],
    'accessors': <dynamic>[
      <String, dynamic>{'bufferView': 0, 'componentType': 5126, 'count': 4, 'type': 'VEC3'},
      <String, dynamic>{'bufferView': 1, 'componentType': 5121, 'count': 4, 'type': 'VEC4'},
      <String, dynamic>{'bufferView': 2, 'componentType': 5126, 'count': 4, 'type': 'VEC4'},
      <String, dynamic>{'bufferView': 3, 'componentType': 5123, 'count': 6, 'type': 'SCALAR'},
      <String, dynamic>{'bufferView': 4, 'componentType': 5126, 'count': 2, 'type': 'MAT4'},
      <String, dynamic>{'bufferView': 5, 'componentType': 5126, 'count': 2, 'type': 'SCALAR'},
      <String, dynamic>{'bufferView': 6, 'componentType': 5126, 'count': 2, 'type': 'VEC4'},
    ],
  });
}

/// World positions of the skinned strip's four corners.
List<Vector3> corners(Scene3D scene) {
  final e = scene.world.query<SkinnedMesh>().single;
  final mesh = scene.world.componentOf<MeshRender>(e)!.mesh;
  final model = RenderSystem.modelMatrixOf(scene.world, e);
  return <Vector3>[for (final p in mesh.positions) model.transformed3(p.clone())];
}

void main() {
  test('reads the skin, its joints and weights, and the animation', () {
    final model = loadGltf(armGltf());
    expect(model.skins.length, 1);
    final skin = model.skins.single;
    expect(skin.skeleton.jointCount, 2);
    expect(skin.skeleton.joint(1).parentIndex, 0);
    expect(skin.skeleton.joint(1).bindPosition.y, 1);
    expect(model.nodes[skin.rootParent].name, 'Armature');
    expect(skin.inverseBind[1].getTranslation().y, -1);
    final prim = model.nodes.firstWhere((n) => n.name == 'body').primitives.single;
    expect(prim.joints!.sublist(8, 12), <int>[1, 0, 0, 0]);
    expect(prim.weights!.sublist(0, 4), <double>[1, 0, 0, 0]);
    expect(model.animations.single.name, 'bend');
    final clip = model.animations.single.clips[0]!;
    expect(clip.duration, 1);
    expect(clip.tracks.length, 2);
  });

  test('spawnGltf skins the mesh to the armature and plays the animation', () {
    final scene = Scene3D();
    final instance = scene.spawnGltf(loadGltf(armGltf()));
    expect(instance.animations, <String>['bend']);
    scene.update(0);
    // Rest pose: the strip stands at the armature (x = 5), not at the mesh
    // node (x = 2).
    var c = corners(scene);
    expect(c[2].x, closeTo(5.1, 1e-5));
    expect(c[2].y, closeTo(2, 1e-5));

    expect(instance.play('bend', loop: false), isTrue);
    scene.update(1);
    c = corners(scene);
    // The upper corners have swung a quarter turn about the elbow (5, 1);
    // the lower ones have not moved.
    expect(c[2].x, closeTo(4, 1e-4));
    expect(c[2].y, closeTo(1.1, 1e-4));
    expect(c[0].x, closeTo(4.9, 1e-5));
    expect(c[0].y, closeTo(0, 1e-5));

    // Past the end of a clip that does not loop, it holds the last pose
    // (it used to snap back to the first keyframe).
    scene.update(1);
    expect(corners(scene)[2].x, closeTo(4, 1e-4));

    expect(instance.play('missing'), isFalse);
    instance.stop();
    scene.update(0);
    expect(corners(scene)[2].x, closeTo(5.1, 1e-5));
  });
}
