/// Instancing — many copies of one mesh in a single draw.
///
/// An [InstancedMesh] component holds a mesh and a list of per-copy
/// transforms and tints. The GPU scene devices draw all the copies with one
/// draw call (per-instance vertex data), so thousands of trees, rocks or
/// crowd members cost about as much CPU as one. The canvas device draws
/// them one by one.
///
/// The copies are placed in the entity's own space: move, turn or parent
/// the entity and they all follow.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart';

import 'ecs.dart';
import 'mesh.dart';

/// Floats per instance: a 4x4 transform (column-major) then an rgba tint.
const int kInstanceFloats = 20;

class InstancedMesh implements Component {
  InstancedMesh(this.mesh, {int capacity = 16})
      : _data = Float32List(math.max(1, capacity) * kInstanceFloats);

  /// The mesh every copy shares. Mutable, like `MeshRender.mesh`.
  Mesh mesh;

  Float32List _data;
  int _count = 0;
  int _version = 0;

  /// Copies currently placed.
  int get count => _count;

  /// Bumped on every change, so a device knows when to upload again.
  int get version => _version;

  /// The packed instance data ([count] * [kInstanceFloats] floats used).
  Float32List get data => _data;

  void _grow(int need) {
    if (need * kInstanceFloats <= _data.length) return;
    final bigger = Float32List(math.max(need, _data.length ~/ kInstanceFloats * 2) * kInstanceFloats)
      ..setRange(0, _count * kInstanceFloats, _data);
    _data = bigger;
  }

  /// Add a copy at [transform] (in the entity's space) with [tint] (white by
  /// default). Returns its index.
  int add(Matrix4 transform, {Vector4? tint}) {
    _grow(_count + 1);
    final i = _count++;
    _write(i, transform);
    _writeTint(i, tint);
    _version++;
    return i;
  }

  /// Add a copy from position, rotation and uniform or per-axis scale.
  int addAt(Vector3 position, {Quaternion? rotation, Vector3? scale, Vector4? tint}) =>
      add(Matrix4.compose(position, rotation ?? Quaternion.identity(), scale ?? Vector3.all(1)), tint: tint);

  /// Append copy [index] of [other] (its transform and tint) to this batch.
  int addCopyOf(InstancedMesh other, int index) {
    RangeError.checkValidIndex(index, other, 'index', other._count);
    _grow(_count + 1);
    final i = _count++;
    _data.setRange(i * kInstanceFloats, (i + 1) * kInstanceFloats, other._data, index * kInstanceFloats);
    _version++;
    return i;
  }

  void setTransform(int index, Matrix4 transform) {
    RangeError.checkValidIndex(index, this, 'index', _count);
    _write(index, transform);
    _version++;
  }

  void setTint(int index, Vector4 tint) {
    RangeError.checkValidIndex(index, this, 'index', _count);
    _writeTint(index, tint);
    _version++;
  }

  Matrix4 transformAt(int index) {
    RangeError.checkValidIndex(index, this, 'index', _count);
    final m = Matrix4.zero(), o = index * kInstanceFloats;
    for (int k = 0; k < 16; k++) {
      m.storage[k] = _data[o + k];
    }
    return m;
  }

  /// Remove copy [index]; the last copy moves into its place.
  void removeAt(int index) {
    RangeError.checkValidIndex(index, this, 'index', _count);
    final last = --_count;
    if (index != last) {
      _data.setRange(index * kInstanceFloats, (index + 1) * kInstanceFloats, _data, last * kInstanceFloats);
    }
    _version++;
  }

  void clear() {
    _count = 0;
    _version++;
  }

  void _write(int i, Matrix4 m) {
    final s = m.storage, o = i * kInstanceFloats;
    for (int k = 0; k < 16; k++) {
      _data[o + k] = s[k];
    }
  }

  void _writeTint(int i, Vector4? t) {
    final o = i * kInstanceFloats + 16;
    _data[o] = t?.x ?? 1;
    _data[o + 1] = t?.y ?? 1;
    _data[o + 2] = t?.z ?? 1;
    _data[o + 3] = t?.w ?? 1;
  }
}

/// One identity copy, white: what the GPU devices bind for a plain draw.
final Float32List kSingleInstance = Float32List.fromList(<double>[
  1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, // identity
  1, 1, 1, 1, // tint
]);
