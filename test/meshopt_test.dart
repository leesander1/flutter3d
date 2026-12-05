import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter3d_engine/src/meshopt.dart';

/// Vectors made with the meshoptimizer npm package (1.3.0): its encoder
/// compressed the data and its own decoder produced `decoded`.
void main() {
  final vectors = (jsonDecode(File('test/fixtures/meshopt_vectors.json').readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();

  test('the fixtures cover both attribute versions and every mode and filter', () {
    final headers = <int>{
      for (final v in vectors)
        if (v['mode'] == 'ATTRIBUTES') base64Decode(v['encoded'] as String)[0],
    };
    expect(headers, containsAll(<int>[0xa0, 0xa1]));
    expect(vectors.map((v) => v['filter']).toSet(),
        containsAll(<String>['NONE', 'OCTAHEDRAL', 'QUATERNION', 'EXPONENTIAL', 'COLOR']));
    expect(vectors.map((v) => v['mode']).toSet(), <String>{'ATTRIBUTES', 'TRIANGLES', 'INDICES'});
  });

  for (final v in vectors) {
    test('decodes ${v['name']} (${v['mode']}, ${v['filter']}) as the reference does', () {
      final got = decodeMeshopt(base64Decode(v['encoded'] as String),
          count: v['count'] as int, stride: v['stride'] as int, mode: v['mode'] as String, filter: v['filter'] as String);
      final want = base64Decode(v['decoded'] as String);
      if (v['filter'] == 'NONE' || v['filter'] == 'EXPONENTIAL') {
        expect(got, want);
      } else {
        // Filters are specified to one unit in the last place.
        final wide = v['stride'] == 8;
        final a = wide ? Int16List.sublistView(got) : Int8List.sublistView(got);
        final b = wide ? Int16List.sublistView(want) : Int8List.sublistView(want);
        final u = v['filter'] == 'COLOR';
        var worst = 0;
        for (int i = 0; i < a.length; i++) {
          final x = u ? (wide ? a[i] & 0xffff : a[i] & 0xff) : a[i];
          final y = u ? (wide ? b[i] & 0xffff : b[i] & 0xff) : b[i];
          if ((x - y).abs() > worst) worst = (x - y).abs();
        }
        expect(worst, lessThanOrEqualTo(1));
      }
    });
  }

  test('a truncated stream is an error, not garbage', () {
    final v = vectors.firstWhere((v) => v['mode'] == 'TRIANGLES');
    final bytes = base64Decode(v['encoded'] as String);
    expect(
        () => decodeMeshopt(Uint8List.sublistView(bytes, 0, bytes.length - 20),
            count: v['count'] as int, stride: v['stride'] as int, mode: 'TRIANGLES'),
        throwsA(isA<MeshoptFormatException>()));
  });
}
