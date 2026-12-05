import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/src/gpu_scene_common.dart' show kSceneDrawFloats, writeSceneDraw;

/// A glTF with one triangle and [rest] merged in.
GltfModel _load(Map<String, dynamic> rest, {List<Map<String, dynamic>>? extraViews, List<Map<String, dynamic>>? extraAccessors}) {
  final bin = Float32List.fromList(<double>[0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0]).buffer.asUint8List();
  return loadGltf(jsonEncode(<String, dynamic>{
    'asset': <String, dynamic>{'version': '2.0'},
    'buffers': <dynamic>[
      <String, dynamic>{'byteLength': bin.length, 'uri': 'data:application/octet-stream;base64,${base64Encode(bin)}'},
    ],
    'bufferViews': <dynamic>[
      <String, dynamic>{'buffer': 0, 'byteOffset': 0, 'byteLength': 36},
      <String, dynamic>{'buffer': 0, 'byteOffset': 36, 'byteLength': 24},
      ...?extraViews,
    ],
    'accessors': <dynamic>[
      <String, dynamic>{'bufferView': 0, 'componentType': 5126, 'count': 3, 'type': 'VEC3'},
      <String, dynamic>{'bufferView': 1, 'componentType': 5126, 'count': 3, 'type': 'VEC2'},
      ...?extraAccessors,
    ],
    ...rest,
  }));
}

const _png = 'data:image/png;base64,AAAA';

void main() {
  group('texture wrap modes', () {
    test('sample clamps, repeats or mirrors each axis', () {
      // Four pixels in a row: red, green, blue, white.
      final px = Uint8List.fromList(<int>[255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255]);
      final out = Float32List(4);
      String at(ImageTexture t, double u) {
        t.sample(u, 0.5, out);
        return out[0] == 1 && out[1] == 1 ? 'w' : (out[0] == 1 ? 'r' : (out[1] == 1 ? 'g' : 'b'));
      }

      final repeat = ImageTexture(4, 1, px);
      final clamp = repeat.withWrap(TextureWrap.clamp, TextureWrap.clamp);
      final mirror = repeat.withWrap(TextureWrap.mirror, TextureWrap.repeat);
      expect(<String>[for (final u in <double>[1.1, 1.9, -0.1]) at(repeat, u)], <String>['r', 'w', 'w']);
      expect(<String>[for (final u in <double>[1.1, 1.9, -0.1]) at(clamp, u)], <String>['w', 'w', 'r']);
      // Mirrored: 1..2 runs back from white to red.
      expect(<String>[for (final u in <double>[1.1, 1.9, 2.1]) at(mirror, u)], <String>['w', 'r', 'r']);
      expect(identical(mirror.pixels, repeat.pixels), isTrue, reason: 'shares the pixels');
      expect(clamp.repeat, isFalse);
      expect(mirror.repeat, isTrue);
    });

    test("glTF samplers' wrapS / wrapT reach each map", () {
      final model = _load(<String, dynamic>{
        'images': <dynamic>[<String, dynamic>{'uri': _png}],
        'samplers': <dynamic>[
          <String, dynamic>{'wrapS': 33071, 'wrapT': 33648}, // clamp, mirror
          <String, dynamic>{}, // repeat, repeat
        ],
        'textures': <dynamic>[
          <String, dynamic>{'source': 0, 'sampler': 0},
          <String, dynamic>{'source': 0, 'sampler': 1},
        ],
        'materials': <dynamic>[
          <String, dynamic>{
            'pbrMetallicRoughness': <String, dynamic>{'baseColorTexture': <String, dynamic>{'index': 0}},
            'normalTexture': <String, dynamic>{'index': 1},
          }
        ],
        'meshes': <dynamic>[
          <String, dynamic>{
            'primitives': <dynamic>[
              <String, dynamic>{'attributes': <String, int>{'POSITION': 0, 'TEXCOORD_0': 1}, 'material': 0}
            ]
          }
        ],
        'nodes': <dynamic>[<String, dynamic>{'mesh': 0}],
      });
      final p = model.nodes.single.primitives.single;
      expect(p.imageWraps[0], (TextureWrap.clamp, TextureWrap.mirror));
      expect(p.imageWraps[1], (TextureWrap.repeat, TextureWrap.repeat));
    });
  });

  group('per-map texture transforms', () {
    test('glTF: the base color sets the surface; other maps keep their own', () {
      Map<String, dynamic> xf(List<double> offset, double rotation) => <String, dynamic>{
            'extensions': <String, dynamic>{
              'KHR_texture_transform': <String, dynamic>{'offset': offset, 'rotation': rotation},
            },
          };
      final model = _load(<String, dynamic>{
        'images': <dynamic>[<String, dynamic>{'uri': _png}],
        'textures': <dynamic>[<String, dynamic>{'source': 0}],
        'materials': <dynamic>[
          <String, dynamic>{
            'pbrMetallicRoughness': <String, dynamic>{
              'baseColorTexture': <String, dynamic>{'index': 0, ...xf(<double>[0.5, 0], 0)},
              'metallicRoughnessTexture': <String, dynamic>{'index': 0, ...xf(<double>[0.5, 0], 0)},
            },
            'normalTexture': <String, dynamic>{'index': 0, ...xf(<double>[0, 0.25], 1)},
            'occlusionTexture': <String, dynamic>{'index': 0},
          }
        ],
        'meshes': <dynamic>[
          <String, dynamic>{
            'primitives': <dynamic>[
              <String, dynamic>{'attributes': <String, int>{'POSITION': 0, 'TEXCOORD_0': 1}, 'material': 0}
            ]
          }
        ],
        'nodes': <dynamic>[<String, dynamic>{'mesh': 0}],
      });
      final s = model.nodes.single.primitives.single.surface;
      expect(s.uvOffsetU, 0.5);
      expect(s.roughnessUv, isNull, reason: 'same as the base color: shares it');
      expect(s.normalUv!.offsetV, 0.25);
      expect(s.normalUv!.rotation, 1);
      // No transform of its own, while the surface has one: identity.
      expect(s.occlusionUv!.isIdentity, isTrue);
    });

    test('each map gets its rows in the draw block', () {
      final s = Surface(uvOffsetU: 0.5, normalUv: UvTransform(scaleU: 2), occlusionUv: UvTransform());
      final data = Float32List(kSceneDrawFloats);
      writeSceneDraw(
          data,
          0,
          DrawCommand(mesh: Mesh.flat(positions: Float32List(9)), model: Matrix4.identity(), tint: Vector4.all(1), vertexCount: 3),
          s);
      // Base: u' = u + 0.5.
      expect(<double>[data[44], data[45], data[46]], <double>[1, 0, 0.5]);
      // Normal map: its own (u * 2).
      expect(<double>[data[56], data[57], data[58]], <double>[2, 0, 0]);
      // Roughness: the surface's.
      expect(<double>[data[64], data[65], data[66]], <double>[1, 0, 0.5]);
      // Occlusion: its own identity.
      expect(<double>[data[80], data[81], data[82], data[84], data[85], data[86]], <double>[1, 0, 0, 0, 1, 0]);
    });
  });

  test('cameras come back placed by their nodes', () {
    final s = math.sin(math.pi / 4), c = math.cos(math.pi / 4);
    final model = _load(<String, dynamic>{
      'cameras': <dynamic>[
        <String, dynamic>{
          'name': 'shot',
          'type': 'perspective',
          'perspective': <String, dynamic>{'yfov': 0.5, 'znear': 0.2, 'zfar': 50},
        },
        <String, dynamic>{
          'type': 'orthographic',
          'orthographic': <String, dynamic>{'xmag': 4, 'ymag': 3, 'znear': 0.1, 'zfar': 20},
        },
      ],
      'nodes': <dynamic>[
        // Turned 90 degrees about y: looks down -x instead of -z.
        <String, dynamic>{'camera': 0, 'translation': <double>[0, 2, 5], 'rotation': <double>[0, s, 0, c]},
        <String, dynamic>{'camera': 1, 'translation': <double>[1, 1, 1]},
      ],
    });
    expect(model.cameras, hasLength(2));
    final shot = model.cameras.first;
    expect(shot.name, 'shot');
    final cam = shot.cameraAt(model);
    expect(cam.position.distanceTo(Vector3(0, 2, 5)), lessThan(1e-6));
    expect((cam.lookAt - cam.position).normalized().distanceTo(Vector3(-1, 0, 0)), lessThan(1e-6));
    expect(cam.fovDegrees, closeTo(0.5 * 180 / math.pi, 1e-9));
    expect(cam.near, 0.2);
    expect(cam.far, 50);
    final ortho = model.cameras.last;
    expect(ortho.orthographic, isTrue);
    expect(ortho.ymag, 3);
    final oc = ortho.cameraAt(model);
    // Stands in with a narrow lens far back along its axis, aimed at it.
    expect(oc.lookAt.distanceTo(Vector3(1, 1, 1)), lessThan(1e-6));
    expect(oc.position.z, greaterThan(100));
  });

  test('meshopt-compressed buffer views load (positions from the reference fixture)', () {
    final v = (jsonDecode(File('test/fixtures/meshopt_vectors.json').readAsStringSync()) as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((v) => v['name'] == 'attr v1 300x16');
    final packed = base64Decode(v['encoded'] as String);
    final want = Float32List.sublistView(base64Decode(v['decoded'] as String));
    final model = loadGltf(jsonEncode(<String, dynamic>{
      'asset': <String, dynamic>{'version': '2.0'},
      'extensionsUsed': <String>['KHR_meshopt_compression'],
      'extensionsRequired': <String>['KHR_meshopt_compression'],
      'buffers': <dynamic>[
        <String, dynamic>{'byteLength': packed.length, 'uri': 'data:application/octet-stream;base64,${base64Encode(packed)}'},
        // The uncompressed data has no file at all.
        <String, dynamic>{
          'byteLength': 300 * 16,
          'extensions': <String, dynamic>{'KHR_meshopt_compression': <String, dynamic>{'fallback': true}},
        },
      ],
      'bufferViews': <dynamic>[
        <String, dynamic>{
          'buffer': 1,
          'byteLength': 300 * 16,
          'byteStride': 16,
          'extensions': <String, dynamic>{
            'KHR_meshopt_compression': <String, dynamic>{
              'buffer': 0,
              'byteLength': packed.length,
              'byteStride': 16,
              'count': 300,
              'mode': 'ATTRIBUTES',
            },
          },
        },
      ],
      'accessors': <dynamic>[
        <String, dynamic>{'bufferView': 0, 'componentType': 5126, 'count': 300, 'type': 'VEC3'},
      ],
      'meshes': <dynamic>[
        <String, dynamic>{
          'primitives': <dynamic>[
            <String, dynamic>{'attributes': <String, int>{'POSITION': 0}}
          ]
        }
      ],
      'nodes': <dynamic>[<String, dynamic>{'mesh': 0}],
    }));
    final pos = model.nodes.single.primitives.single.mesh.positionData;
    expect(pos.length, 900);
    for (int i = 0; i < 300; i++) {
      for (int k = 0; k < 3; k++) {
        expect(pos[i * 3 + k], want[i * 4 + k]);
      }
    }
  });

  test('a file that needs Draco says so', () {
    expect(
        () => loadGltf(jsonEncode(<String, dynamic>{
              'asset': <String, dynamic>{'version': '2.0'},
              'extensionsRequired': <String>['KHR_draco_mesh_compression'],
            })),
        throwsA(isA<GltfFormatException>().having((e) => e.message, 'message', contains('Draco'))));
  });
}
