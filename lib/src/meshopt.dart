/// Decoder for glTF's meshopt compression (`EXT_meshopt_compression` and
/// `KHR_meshopt_compression`): the attribute codec (bitstream versions 0
/// and 1), the triangle and index codecs, and the octahedral, quaternion,
/// exponential and color filters. Written from the KHR specification's
/// bitstream appendix; the glTF loader calls it for compressed buffer views.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// Thrown for a compressed stream that does not decode.
class MeshoptFormatException implements Exception {
  MeshoptFormatException(this.message);
  final String message;
  @override
  String toString() => 'MeshoptFormatException: $message';
}

/// Decode [source] into [count] elements of [stride] bytes. [mode] is
/// `ATTRIBUTES`, `TRIANGLES` or `INDICES`; [filter] (attributes only) is
/// `NONE`, `OCTAHEDRAL`, `QUATERNION`, `EXPONENTIAL` or `COLOR`.
Uint8List decodeMeshopt(Uint8List source,
    {required int count, required int stride, required String mode, String filter = 'NONE'}) {
  final out = Uint8List(count * stride);
  switch (mode) {
    case 'ATTRIBUTES':
      _decodeAttributes(source, out, count, stride);
      _filter(out, count, stride, filter);
    case 'TRIANGLES':
      _decodeTriangles(source, out, count, stride);
    case 'INDICES':
      _decodeIndices(source, out, count, stride);
    default:
      throw MeshoptFormatException('unknown mode $mode');
  }
  return out;
}

// --- Mode 0: attributes.

void _decodeAttributes(Uint8List src, Uint8List out, int count, int stride) {
  if (stride < 4 || stride > 256 || stride % 4 != 0) throw MeshoptFormatException('bad attribute stride $stride');
  if (src.isEmpty) throw MeshoptFormatException('empty stream');
  final header = src[0];
  if (header != 0xa0 && header != 0xa1) throw MeshoptFormatException('bad attribute header 0x${header.toRadixString(16)}');
  final v1 = header == 0xa1;
  final channels = stride ~/ 4;
  final tailSize = stride + (v1 ? channels : 0);
  if (src.length < 1 + tailSize) throw MeshoptFormatException('stream too short');
  final tail = src.length - tailSize;
  final last = Uint8List.fromList(src.sublist(tail, tail + stride)); // the baseline
  final channelModes = v1 ? src.sublist(tail + stride, tail + stride + channels) : Uint8List(channels);
  for (final c in channelModes) {
    final m = c & 15;
    if (m > 2 || (m < 2 && c >> 4 != 0)) throw MeshoptFormatException('bad channel mode $c');
  }

  final maxBlock = math.min((8192 ~/ stride) & ~15, 256);
  final deltas = Uint8List(maxBlock * stride); // [byte k][element i]
  var p = 1;
  var done = 0;
  while (done < count) {
    final n = math.min(count - done, maxBlock);
    final groups = (n + 15) >> 4;
    final aligned = groups * 16;
    final controlAt = p;
    if (v1) p += channels;
    for (int k = 0; k < stride; k++) {
      final control = v1 ? (src[controlAt + (k >> 2)] >> ((k & 3) * 2)) & 3 : 0;
      final row = k * maxBlock;
      if (v1 && control == 2) {
        deltas.fillRange(row, row + aligned, 0);
        continue;
      }
      if (v1 && control == 3) {
        // Literal: the block's deltas as plain bytes (not padded to 16).
        if (p + n > tail) throw MeshoptFormatException('stream ends early');
        deltas.setRange(row, row + n, src, p);
        p += n;
        continue;
      }
      final headerAt = p;
      p += (groups + 3) >> 2;
      if (p > tail) throw MeshoptFormatException('stream ends early');
      for (int g = 0; g < groups; g++) {
        final bits = (src[headerAt + (g >> 2)] >> ((g & 3) * 2)) & 3;
        final at = row + g * 16;
        // Bits per delta for this group (0: all zero, 8: raw bytes).
        final int width;
        if (!v1) {
          width = const <int>[0, 2, 4, 8][bits];
        } else if (control == 0) {
          width = const <int>[0, 1, 2, 4][bits];
        } else {
          width = const <int>[1, 2, 4, 8][bits];
        }
        p = _decodeGroup(src, p, tail, deltas, at, width);
      }
    }
    // Rebuild the elements from their deltas, channel by channel.
    for (int c = 0; c < channels; c++) {
      final mode = channelModes[c] & 15;
      final b = c * 4;
      if (mode == 0) {
        for (int k = b; k < b + 4; k++) {
          var v = last[k];
          final row = k * maxBlock;
          for (int i = 0; i < n; i++) {
            final d = deltas[row + i];
            v = (v + ((d & 1) != 0 ? ~(d >> 1) : (d >> 1))) & 0xff;
            out[(done + i) * stride + k] = v;
          }
          last[k] = v;
        }
      } else if (mode == 1) {
        for (int k = b; k < b + 4; k += 2) {
          var v = last[k] | (last[k + 1] << 8);
          final r0 = k * maxBlock, r1 = (k + 1) * maxBlock;
          for (int i = 0; i < n; i++) {
            final d = deltas[r0 + i] | (deltas[r1 + i] << 8);
            v = (v + ((d & 1) != 0 ? ~(d >> 1) : (d >> 1))) & 0xffff;
            final o = (done + i) * stride + k;
            out[o] = v & 0xff;
            out[o + 1] = v >> 8;
          }
          last[k] = v & 0xff;
          last[k + 1] = v >> 8;
        }
      } else {
        final r = channelModes[c] >> 4;
        var v = last[b] | (last[b + 1] << 8) | (last[b + 2] << 16) | (last[b + 3] << 24);
        for (int i = 0; i < n; i++) {
          var d = deltas[b * maxBlock + i] |
              (deltas[(b + 1) * maxBlock + i] << 8) |
              (deltas[(b + 2) * maxBlock + i] << 16) |
              (deltas[(b + 3) * maxBlock + i] << 24);
          // The encoder rotated left by r; undo it.
          d = ((d >> r) | (d << ((32 - r) & 31))) & 0xffffffff;
          v = (v ^ d) & 0xffffffff;
          final o = (done + i) * stride + b;
          out[o] = v & 0xff;
          out[o + 1] = (v >> 8) & 0xff;
          out[o + 2] = (v >> 16) & 0xff;
          out[o + 3] = (v >> 24) & 0xff;
        }
        last[b] = v & 0xff;
        last[b + 1] = (v >> 8) & 0xff;
        last[b + 2] = (v >> 16) & 0xff;
        last[b + 3] = (v >> 24) & 0xff;
      }
    }
    done += n;
  }
  if (p > tail) throw MeshoptFormatException('stream ends early');
}

/// One group of 16 deltas, [width] bits each (0: zeros, 8: raw bytes),
/// into [out] at [at]; returns the read position after it.
int _decodeGroup(Uint8List src, int p, int end, Uint8List out, int at, int width) {
  if (width == 0) {
    out.fillRange(at, at + 16, 0);
    return p;
  }
  if (width == 8) {
    if (p + 16 > end) throw MeshoptFormatException('stream ends early');
    out.setRange(at, at + 16, src, p);
    return p + 16;
  }
  final packed = 16 * width ~/ 8;
  if (p + packed > end) throw MeshoptFormatException('stream ends early');
  var extra = p + packed; // sentinel values follow the packed bits
  final sentinel = (1 << width) - 1;
  for (int i = 0; i < 16; i++) {
    int d;
    if (width == 1) {
      d = (src[p + (i >> 3)] >> (i & 7)) & 1; // least significant first
    } else if (width == 2) {
      d = (src[p + (i >> 2)] >> (6 - (i & 3) * 2)) & 3; // most significant first
    } else {
      d = (src[p + (i >> 1)] >> (4 - (i & 1) * 4)) & 15;
    }
    if (d == sentinel) {
      if (extra >= end) throw MeshoptFormatException('stream ends early');
      d = src[extra++];
    }
    out[at + i] = d;
  }
  return extra;
}

// --- Mode 1: triangles.

void _decodeTriangles(Uint8List src, Uint8List out, int count, int stride) {
  if (stride != 2 && stride != 4) throw MeshoptFormatException('bad index stride $stride');
  if (count % 3 != 0) throw MeshoptFormatException('triangle count must be a multiple of 3');
  final triangles = count ~/ 3;
  if (src.length < 1 + triangles + 16 || src[0] != 0xe1) throw MeshoptFormatException('bad triangle stream');
  const codeAt = 1;
  var data = 1 + triangles;
  final dataEnd = src.length - 16;
  final aux = src.length - 16;
  final edges = Uint32List(32);
  final verts = Uint32List(16);
  var edgeHead = 0, vertHead = 0;
  var next = 0, last = 0;
  final view = ByteData.sublistView(out);

  int varint() {
    var v = 0, shift = 0;
    while (true) {
      if (data >= dataEnd) throw MeshoptFormatException('stream ends early');
      final b = src[data++];
      v |= (b & 0x7f) << shift;
      if (b < 0x80) break;
      shift += 7;
      if (shift > 28) throw MeshoptFormatException('varint too long');
    }
    return v & 0xffffffff;
  }

  int decodeIndex() {
    final v = varint();
    final delta = (v & 1) != 0 ? ~(v >> 1) : (v >> 1);
    last = (last + delta) & 0xffffffff;
    return last;
  }

  void pushEdge(int a, int b) {
    edges[(edgeHead & 15) * 2] = a;
    edges[(edgeHead & 15) * 2 + 1] = b;
    edgeHead++;
  }

  void pushVert(int v) => verts[(vertHead++) & 15] = v;
  int edgeAt(int x, int k) => edges[((edgeHead - 1 - x) & 15) * 2 + k];
  int vertAt(int x) => verts[(vertHead - 1 - x) & 15];

  for (int t = 0; t < triangles; t++) {
    final code = src[codeAt + t];
    final hi = code >> 4, lo = code & 15;
    int a, b, c;
    if (hi < 15) {
      a = edgeAt(hi, 0);
      b = edgeAt(hi, 1);
      if (lo == 0) {
        c = next;
        next = (next + 1) & 0xffffffff;
        pushVert(c);
      } else if (lo < 13) {
        c = vertAt(lo);
      } else if (lo < 15) {
        c = last = (lo == 13 ? last - 1 : last + 1) & 0xffffffff;
        pushVert(c);
      } else {
        c = decodeIndex();
        pushVert(c);
      }
      pushEdge(c, b);
      pushEdge(a, c);
    } else if (lo < 14) {
      final zw = src[aux + lo];
      final z = zw >> 4, w = zw & 15;
      a = next;
      next = (next + 1) & 0xffffffff;
      if (z == 0) {
        b = next;
        next = (next + 1) & 0xffffffff;
      } else {
        b = vertAt(z - 1);
      }
      if (w == 0) {
        c = next;
        next = (next + 1) & 0xffffffff;
      } else {
        c = vertAt(w - 1);
      }
      pushEdge(b, a);
      pushEdge(c, b);
      pushEdge(a, c);
      pushVert(a);
      if (z == 0) pushVert(b);
      if (w == 0) pushVert(c);
    } else {
      if (data >= dataEnd) throw MeshoptFormatException('stream ends early');
      final zw = src[data++];
      if (zw == 0) next = 0;
      final z = zw >> 4, w = zw & 15;
      if (lo == 14) {
        a = next;
        next = (next + 1) & 0xffffffff;
      } else {
        a = decodeIndex();
      }
      if (z == 0) {
        b = next;
        next = (next + 1) & 0xffffffff;
      } else if (z < 15) {
        b = vertAt(z - 1);
      } else {
        b = decodeIndex();
      }
      if (w == 0) {
        c = next;
        next = (next + 1) & 0xffffffff;
      } else if (w < 15) {
        c = vertAt(w - 1);
      } else {
        c = decodeIndex();
      }
      pushEdge(b, a);
      pushEdge(c, b);
      pushEdge(a, c);
      pushVert(a);
      if (z == 0 || z == 15) pushVert(b);
      if (w == 0 || w == 15) pushVert(c);
    }
    _writeIndex(view, stride, t * 3, a);
    _writeIndex(view, stride, t * 3 + 1, b);
    _writeIndex(view, stride, t * 3 + 2, c);
  }
  if (data != dataEnd) throw MeshoptFormatException('unread data after the triangles');
}

void _writeIndex(ByteData view, int stride, int i, int v) {
  if (stride == 2) {
    view.setUint16(i * 2, v & 0xffff, Endian.little);
  } else {
    view.setUint32(i * 4, v, Endian.little);
  }
}

// --- Mode 2: indices.

void _decodeIndices(Uint8List src, Uint8List out, int count, int stride) {
  if (stride != 2 && stride != 4) throw MeshoptFormatException('bad index stride $stride');
  if (src.length < 1 + 4 || src[0] != 0xd1) throw MeshoptFormatException('bad index stream');
  final end = src.length - 4;
  var p = 1;
  final last = <int>[0, 0];
  final view = ByteData.sublistView(out);
  for (int i = 0; i < count; i++) {
    var v = 0, shift = 0;
    while (true) {
      if (p >= end) throw MeshoptFormatException('stream ends early');
      final b = src[p++];
      v |= (b & 0x7f) << shift;
      if (b < 0x80) break;
      shift += 7;
      if (shift > 28) throw MeshoptFormatException('varint too long');
    }
    v &= 0xffffffff;
    final which = v & 1;
    final delta = (v & 2) != 0 ? ~(v >> 2) : (v >> 2);
    last[which] = (last[which] + delta) & 0xffffffff;
    _writeIndex(view, stride, i, last[which]);
  }
  if (p != end) throw MeshoptFormatException('unread data after the indices');
}

// --- Filters.

int _roundAway(double x) => x < 0 ? -((-x) + 0.5).floor() : (x + 0.5).floor();

void _filter(Uint8List out, int count, int stride, String filter) {
  final view = ByteData.sublistView(out);
  switch (filter) {
    case 'NONE':
      return;
    case 'OCTAHEDRAL':
      if (stride != 4 && stride != 8) throw MeshoptFormatException('octahedral filter needs stride 4 or 8');
      final wide = stride == 8;
      final maxv = wide ? 32767.0 : 127.0;
      int get(int o) => wide ? view.getInt16(o, Endian.little) : view.getInt8(o);
      void put(int o, int v) => wide ? view.setInt16(o, v, Endian.little) : view.setInt8(o, v);
      final size = wide ? 2 : 1;
      for (int i = 0; i < count; i++) {
        final o = i * stride;
        final one = get(o + 2 * size).toDouble();
        var x = get(o) / one, y = get(o + size) / one;
        final z = 1.0 - x.abs() - y.abs();
        final t = math.min(z, 0.0);
        // x -= copysign(t, x): t <= 0, so that is |t| = -t for x >= 0 and
        // -|t| = t for x < 0.
        x -= x < 0 ? t : -t;
        y -= y < 0 ? t : -t;
        final len = math.sqrt(x * x + y * y + z * z);
        put(o, _roundAway(x / len * maxv));
        put(o + size, _roundAway(y / len * maxv));
        put(o + 2 * size, _roundAway(z / len * maxv));
      }
    case 'QUATERNION':
      if (stride != 8) throw MeshoptFormatException('quaternion filter needs stride 8');
      const range = 0.7071067811865476; // 1 / sqrt(2)
      for (int i = 0; i < count; i++) {
        final o = i * 8;
        final i3 = view.getInt16(o + 6, Endian.little);
        final one = (i3 | 3).toDouble();
        final x = view.getInt16(o, Endian.little) / one * range;
        final y = view.getInt16(o + 2, Endian.little) / one * range;
        final z = view.getInt16(o + 4, Endian.little) / one * range;
        final w = math.sqrt(math.max(0.0, 1.0 - x * x - y * y - z * z));
        final maxc = i3 & 3;
        view.setInt16(o + ((maxc + 1) % 4) * 2, _roundAway(x * 32767), Endian.little);
        view.setInt16(o + ((maxc + 2) % 4) * 2, _roundAway(y * 32767), Endian.little);
        view.setInt16(o + ((maxc + 3) % 4) * 2, _roundAway(z * 32767), Endian.little);
        view.setInt16(o + (maxc % 4) * 2, _roundAway(w * 32767), Endian.little);
      }
    case 'EXPONENTIAL':
      if (stride % 4 != 0) throw MeshoptFormatException('exponential filter needs a stride divisible by 4');
      for (int o = 0; o < count * stride; o += 4) {
        final v = view.getInt32(o, Endian.little);
        final e = v >> 24;
        final m = (v << 8).toSigned(32) >> 8;
        view.setFloat32(o, m * math.pow(2.0, e).toDouble(), Endian.little);
      }
    case 'COLOR':
      if (stride != 4 && stride != 8) throw MeshoptFormatException('color filter needs stride 4 or 8');
      final wide = stride == 8;
      final umax = wide ? 65535.0 : 255.0;
      final size = wide ? 2 : 1;
      int getU(int o) => wide ? view.getUint16(o, Endian.little) : view.getUint8(o);
      int getS(int o) => wide ? view.getInt16(o, Endian.little) : view.getInt8(o);
      void put(int o, int v) {
        final c = v.clamp(0, umax.toInt());
        wide ? view.setUint16(o, c, Endian.little) : view.setUint8(o, c);
      }

      for (int i = 0; i < count; i++) {
        final o = i * stride;
        final a3 = getU(o + 3 * size);
        final as = a3 == 0 ? 1 : (1 << (a3.bitLength)) - 1;
        final y = getU(o), co = getS(o + size), cg = getS(o + 2 * size);
        final r = y + co - cg, g = y + cg, b = y - co - cg;
        var a = a3 & (as >> 1);
        a = (a << 1) | (a & 1);
        final ss = umax / as;
        put(o, _roundAway(r * ss));
        put(o + size, _roundAway(g * ss));
        put(o + 2 * size, _roundAway(b * ss));
        put(o + 3 * size, _roundAway(a * ss));
      }
    default:
      throw MeshoptFormatException('unknown filter $filter');
  }
}
