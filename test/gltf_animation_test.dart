import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';

/// Builds a glTF: binary data goes into one buffer, each added array gets a
/// buffer view and an accessor.
class _Gltf {
  final BytesBuilder _bin = BytesBuilder();
  final List<Map<String, dynamic>> views = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> accessors = <Map<String, dynamic>>[];

  int _view(Uint8List bytes) {
    while (_bin.length % 4 != 0) {
      _bin.addByte(0);
    }
    views.add(<String, dynamic>{'buffer': 0, 'byteOffset': _bin.length, 'byteLength': bytes.length});
    _bin.add(bytes);
    return views.length - 1;
  }

  /// Floats as an accessor of [type] (SCALAR, VEC3, VEC4...).
  int floats(List<double> v, String type) {
    final width = const {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[type]!;
    accessors.add(<String, dynamic>{
      'bufferView': _view(Float32List.fromList(v).buffer.asUint8List()),
      'componentType': 5126,
      'count': v.length ~/ width,
      'type': type,
    });
    return accessors.length - 1;
  }

  int indices(List<int> v) {
    accessors.add(<String, dynamic>{
      'bufferView': _view(Uint16List.fromList(v).buffer.asUint8List()),
      'componentType': 5123,
      'count': v.length,
      'type': 'SCALAR',
    });
    return accessors.length - 1;
  }

  /// A VEC3 accessor of [count] zeros except [at] (sparse storage).
  int sparseVec3(int count, Map<int, List<double>> at) {
    final keys = at.keys.toList()..sort();
    accessors.add(<String, dynamic>{
      'componentType': 5126,
      'count': count,
      'type': 'VEC3',
      'sparse': <String, dynamic>{
        'count': keys.length,
        'indices': <String, dynamic>{
          'bufferView': _view(Uint16List.fromList(keys).buffer.asUint8List()),
          'componentType': 5123,
        },
        'values': <String, dynamic>{
          'bufferView': _view(Float32List.fromList(<double>[for (final k in keys) ...at[k]!]).buffer.asUint8List()),
        },
      },
    });
    return accessors.length - 1;
  }

  Uint8List get bin => _bin.toBytes();

  String json(Map<String, dynamic> rest, {String? binUri}) => jsonEncode(<String, dynamic>{
        'asset': <String, dynamic>{'version': '2.0'},
        ...rest,
        'buffers': <dynamic>[
          <String, dynamic>{
            'byteLength': bin.length,
            'uri': binUri ?? 'data:application/octet-stream;base64,${base64Encode(bin)}',
          }
        ],
        'bufferViews': views,
        'accessors': accessors,
      });
}

/// A 1 x 1 quad in the xy plane: positions accessor and indices accessor.
(int, int) _quad(_Gltf g) => (
      g.floats(<double>[0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0], 'VEC3'),
      g.indices(<int>[0, 1, 2, 0, 2, 3]),
    );

Scene3D _scene() => Scene3D(camera: Camera(position: Vector3(0, 2, 10), lookAt: Vector3.zero()));

void main() {
  test('node animations move, turn and scale whole nodes, then rest again', () {
    final g = _Gltf();
    final (pos, idx) = _quad(g);
    final t = g.floats(<double>[0, 1], 'SCALAR');
    final s = math.sin(math.pi / 4), c = math.cos(math.pi / 4);
    final turn = g.floats(<double>[0, 0, 0, 1, 0, s, 0, c], 'VEC4'); // 0 -> 90 deg about y
    final lift = g.floats(<double>[0, 0, 0, 0, 2, 0], 'VEC3');
    final grow = g.floats(<double>[1, 1, 1, 3, 3, 3], 'VEC3');
    final model = loadGltf(g.json(<String, dynamic>{
      'nodes': <dynamic>[
        <String, dynamic>{'name': 'door', 'mesh': 0, 'translation': <double>[4, 0, 0]},
        <String, dynamic>{'name': 'crate', 'mesh': 0},
      ],
      'meshes': <dynamic>[
        <String, dynamic>{
          'primitives': <dynamic>[
            <String, dynamic>{'attributes': <String, int>{'POSITION': pos}, 'indices': idx}
          ]
        }
      ],
      'animations': <dynamic>[
        <String, dynamic>{
          'name': 'open',
          'channels': <dynamic>[
            <String, dynamic>{'sampler': 0, 'target': <String, dynamic>{'node': 0, 'path': 'rotation'}},
            <String, dynamic>{'sampler': 1, 'target': <String, dynamic>{'node': 1, 'path': 'translation'}},
            <String, dynamic>{'sampler': 2, 'target': <String, dynamic>{'node': 1, 'path': 'scale'}},
          ],
          'samplers': <dynamic>[
            <String, dynamic>{'input': t, 'output': turn},
            <String, dynamic>{'input': t, 'output': lift},
            <String, dynamic>{'input': t, 'output': grow},
          ],
        }
      ],
    }));
    expect(model.animations.single.nodes.tracks.keys, unorderedEquals(<int>[0, 1]));

    final scene = _scene();
    final it = scene.spawnGltf(model);
    expect(it.play('open', loop: false), isTrue);
    scene.update(0.5);
    final door = scene.transformOf(it.nodes[0]), crate = scene.transformOf(it.nodes[1]);
    // Halfway: 45 degrees, half the lift and half the growth.
    final facing = door.rotation.asRotationMatrix().transformed(Vector3(1, 0, 0));
    expect(math.atan2(-facing.z, facing.x), closeTo(math.pi / 4, 1e-3));
    expect(door.position.x, closeTo(4, 1e-6), reason: 'translation untouched keeps the rest value');
    expect(crate.position.y, closeTo(1, 1e-5));
    expect(crate.scale.x, closeTo(2, 1e-5));
    scene.update(5);
    expect(crate.position.y, closeTo(2, 1e-5), reason: 'holds the end pose');

    it.stop();
    scene.update(0.1);
    expect(scene.transformOf(it.nodes[1]).position.y, closeTo(0, 1e-9));
    expect(scene.transformOf(it.nodes[1]).scale.x, closeTo(1, 1e-9));
  });

  test('morph targets blend by weight, read from sparse data, animated per node', () {
    final g = _Gltf();
    final (pos, idx) = _quad(g);
    // Target 0 lifts the top edge (vertices 2 and 3) by 1; stored sparse.
    final lift = g.sparseVec3(4, <int, List<double>>{2: <double>[0, 1, 0], 3: <double>[0, 1, 0]});
    // Target 1 pushes vertex 1 along +x by 2.
    final push = g.floats(<double>[0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0], 'VEC3');
    final t = g.floats(<double>[0, 1], 'SCALAR');
    final w = g.floats(<double>[0, 0.5, 1, 0.5], 'SCALAR'); // two weights per key
    final model = loadGltf(g.json(<String, dynamic>{
      'nodes': <dynamic>[
        <String, dynamic>{'name': 'face', 'mesh': 0},
      ],
      'meshes': <dynamic>[
        <String, dynamic>{
          'weights': <double>[0, 0.5],
          'extras': <String, dynamic>{'targetNames': <String>['lift', 'push']},
          'primitives': <dynamic>[
            <String, dynamic>{
              'attributes': <String, int>{'POSITION': pos},
              'indices': idx,
              'targets': <dynamic>[
                <String, int>{'POSITION': lift},
                <String, int>{'POSITION': push},
              ],
            }
          ]
        }
      ],
      'animations': <dynamic>[
        <String, dynamic>{
          'name': 'smile',
          'channels': <dynamic>[
            <String, dynamic>{'sampler': 0, 'target': <String, dynamic>{'node': 0, 'path': 'weights'}},
          ],
          'samplers': <dynamic>[
            <String, dynamic>{'input': t, 'output': w},
          ],
        }
      ],
    }));
    final prim = model.nodes.single.primitives.single;
    expect(prim.morphTargets.map((t) => t.name), <String>['lift', 'push']);
    expect(prim.morphTargets.first.positions!.sublist(6, 9), <double>[0, 1, 0]);
    expect(model.nodes.single.morphWeights, <double>[0, 0.5], reason: 'mesh default weights');

    final scene = _scene();
    final it = scene.spawnGltf(model);
    scene.update(0);
    Mesh drawn() {
      for (final e in scene.world.query<MorphMesh>()) {
        return scene.world.componentOf<MeshRender>(e)!.mesh;
      }
      throw StateError('no morph mesh');
    }

    // Rest weights (0, 0.5): vertex 1 pushed by 1, top not lifted.
    expect(drawn().positions[1].x, closeTo(2, 1e-6));
    expect(drawn().positions[2].y, closeTo(1, 1e-6));

    it.play('smile', loop: false);
    scene.update(0.5); // weights (0.5, 0.5)
    expect(drawn().positions[2].y, closeTo(1.5, 1e-5));
    expect(drawn().positions[3].y, closeTo(1.5, 1e-5));
    scene.update(1); // end: (1, 0.5)
    expect(drawn().positions[2].y, closeTo(2, 1e-5));
    expect(drawn().positions[0].y, closeTo(0, 1e-9), reason: 'vertices the target leaves alone stay');

    // Weights set by hand work too (no animation playing).
    it.stop();
    scene.update(0);
    final weights = scene.world.componentOf<MorphWeights>(it.nodes.single)!;
    weights.values[1] = 0;
    scene.update(0);
    expect(drawn().positions[1].x, closeTo(1, 1e-6));
  });

  test('joint scale keys scale the skinned mesh', () {
    final g = _Gltf();
    // A strip from y = 0 to y = 2 on one joint at the origin.
    final pos = g.floats(<double>[-0.1, 0, 0, 0.1, 0, 0, 0.1, 2, 0, -0.1, 2, 0], 'VEC3');
    final jnt = g.floats(<double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 'VEC4');
    final wgt = g.floats(<double>[1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0], 'VEC4');
    final idx = g.indices(<int>[0, 1, 2, 0, 2, 3]);
    final t = g.floats(<double>[0, 1], 'SCALAR');
    final sc = g.floats(<double>[1, 1, 1, 1, 2, 1], 'VEC3');
    final model = loadGltf(g.json(<String, dynamic>{
      'nodes': <dynamic>[
        <String, dynamic>{'name': 'bone'},
        <String, dynamic>{'name': 'body', 'mesh': 0, 'skin': 0},
      ],
      'skins': <dynamic>[
        <String, dynamic>{'joints': <int>[0]}
      ],
      'meshes': <dynamic>[
        <String, dynamic>{
          'primitives': <dynamic>[
            <String, dynamic>{
              'attributes': <String, int>{'POSITION': pos, 'JOINTS_0': jnt, 'WEIGHTS_0': wgt},
              'indices': idx,
            }
          ]
        }
      ],
      'animations': <dynamic>[
        <String, dynamic>{
          'name': 'stretch',
          'channels': <dynamic>[
            <String, dynamic>{'sampler': 0, 'target': <String, dynamic>{'node': 0, 'path': 'scale'}},
          ],
          'samplers': <dynamic>[
            <String, dynamic>{'input': t, 'output': sc},
          ],
        }
      ],
    }));
    final scene = _scene();
    final it = scene.spawnGltf(model);
    it.play('stretch', loop: false);
    scene.update(1);
    final skinned = scene.world.query<SkinnedMesh>().single;
    final top = scene.world.componentOf<MeshRender>(skinned)!.mesh.positions[2];
    expect(top.y, closeTo(4, 1e-4), reason: 'the joint doubled in y');
    expect(top.x, closeTo(0.1, 1e-5));
  });

  test('a .gltf with separate .bin and image files loads through resolve', () {
    final g = _Gltf();
    final (pos, idx) = _quad(g);
    final uv = g.floats(<double>[0, 0, 1, 0, 1, 1, 0, 1], 'VEC2');
    final png = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
    final text = g.json(<String, dynamic>{
      'nodes': <dynamic>[
        <String, dynamic>{'mesh': 0},
      ],
      'meshes': <dynamic>[
        <String, dynamic>{
          'primitives': <dynamic>[
            <String, dynamic>{
              'attributes': <String, int>{'POSITION': pos, 'TEXCOORD_0': uv},
              'indices': idx,
              'material': 0,
            }
          ]
        }
      ],
      'materials': <dynamic>[
        <String, dynamic>{
          'pbrMetallicRoughness': <String, dynamic>{
            'baseColorTexture': <String, dynamic>{'index': 0}
          }
        }
      ],
      'textures': <dynamic>[
        <String, dynamic>{'source': 0}
      ],
      'images': <dynamic>[
        <String, dynamic>{'uri': 'textures/wood%20grain.png'}
      ],
    }, binUri: 'model%20data.bin');

    expect(() => loadGltf(text), throwsA(isA<GltfFormatException>().having((e) => e.message, 'message', contains('resolve'))));

    final asked = <String>[];
    final files = <String, Uint8List>{'model data.bin': g.bin, 'textures/wood grain.png': png};
    final model = loadGltf(text, resolve: (uri) {
      asked.add(uri);
      return files[uri];
    });
    expect(asked, containsAll(<String>['model data.bin', 'textures/wood grain.png']), reason: 'URIs are decoded');
    final prim = model.nodes.single.primitives.single;
    expect(prim.mesh.vertexCount, 4);
    expect(prim.baseColorImage, png);
  });

  test('two instances of one model move independently, and the model is untouched', () {
    final g = _Gltf();
    final (pos, idx) = _quad(g);
    final model = loadGltf(g.json(<String, dynamic>{
      'nodes': <dynamic>[
        <String, dynamic>{'mesh': 0, 'translation': <double>[1, 2, 3]},
      ],
      'meshes': <dynamic>[
        <String, dynamic>{
          'primitives': <dynamic>[
            <String, dynamic>{'attributes': <String, int>{'POSITION': pos}, 'indices': idx}
          ]
        }
      ],
    }));
    final scene = _scene();
    final a = scene.spawnGltf(model), b = scene.spawnGltf(model);
    scene.setPosition(a.nodes.single, Vector3(9, 9, 9));
    expect(scene.transformOf(b.nodes.single).position, Vector3(1, 2, 3));
    expect(model.nodes.single.position, Vector3(1, 2, 3));
  });
}
