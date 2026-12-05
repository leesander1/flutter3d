import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter3d_engine/modeling.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(Uint8List glb) {
  final d = ByteData.sublistView(glb);
  final len = d.getUint32(12, Endian.little);
  return jsonDecode(utf8.decode(glb.sublist(20, 20 + len))) as Map<String, dynamic>;
}

void main() {
  test('a scene round-trips through exportGlb and loadGlb', () {
    final scene = Scene3D();
    final root = scene.group(position: Vector3(1, 0, 0));
    final arm = scene.group(parent: root, position: Vector3(0, 2, 0), rotation: Quaternion.axisAngle(Vector3(0, 1, 0), 0.5));
    final red = MeshBuilder()..box(Vector3.zero(), Vector3(1, 2, 3), color: Vector4(1, 0, 0, 1));
    final glass = MeshBuilder()..box(Vector3(0, 1, 0), Vector3(1, 1, 1), color: Vector4(0.2, 0.3, 0.4, 0.5));
    scene.add(red.build(), parent: arm, surface: Surface(emissive: 1));
    scene.add(glass.build(), parent: arm, surface: Surface(unlit: true));
    final hidden = scene.add(red.build(), parent: root);
    scene.setVisible(hidden, false);

    final glb = exportGlb(scene, root: root);
    expect(ByteData.sublistView(glb).getUint32(0, Endian.little), 0x46546C67);
    expect(ByteData.sublistView(glb).getUint32(8, Endian.little), glb.length);
    expect(glb.length % 4, 0);

    final json = _json(glb);
    expect(json['extensionsUsed'], <String>['KHR_materials_unlit']);
    final materials = json['materials'] as List<dynamic>;
    expect((materials[0] as Map)['emissiveFactor'], <double>[1, 0, 0]);
    expect((materials[1] as Map)['alphaMode'], 'BLEND');

    final model = loadGlb(glb);
    // root, arm, two meshes and the hidden one (a node without a mesh).
    expect(model.nodes.length, 5);
    final drawn = <GltfPrimitive>[for (final n in model.nodes) ...n.primitives];
    expect(drawn.length, 2);
    // The same triangles, from fewer vertices (identical corners welded).
    int corners(Mesh m) => m.indexData?.length ?? m.vertexCount;
    expect(corners(drawn[0].mesh), red.build().vertexCount);
    expect(drawn[0].mesh.vertexCount, lessThan(red.build().vertexCount));
    expect(drawn[0].mesh.colorData[0], closeTo(1, 1e-6));
    expect(drawn[1].mesh.colorData[3], closeTo(0.5, 1e-6));
    // The arm's mesh ends up where it was: root (1,0,0) + arm (0,2,0).
    final armIndex = model.nodes.indexWhere((n) => n.primitives.isEmpty && n.position.y == 2);
    expect(model.globals[armIndex].getTranslation(), Vector3(1, 2, 0));
  });

  test('measureModel counts triangles and measures the size', () {
    final scene = Scene3D();
    final root = scene.group();
    scene.add((MeshBuilder()..box(Vector3(0, 0.5, 0), Vector3(2, 1, 4))).build(), parent: root);
    final stats = measureModel(scene, root);
    expect(stats.triangles, 12);
    expect(stats.meshes, 1);
    expect(stats.size.x, closeTo(2, 1e-6));
    expect(stats.size.z, closeTo(4, 1e-6));
    expect(stats.describe(), contains('4.00 L × 2.00 W × 1.00 H m'));
  });
}
