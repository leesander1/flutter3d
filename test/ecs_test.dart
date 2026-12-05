import 'package:flutter3d_engine/flutter3d.dart';
import 'package:flutter_test/flutter_test.dart';

class _A extends Component {
  _A(this.v);
  final int v;
}

class _B extends Component {}

void main() {
  test('query lists only the entities holding the type, in id order', () {
    final w = World();
    final ids = <Entity>[for (int i = 0; i < 6; i++) w.spawn()];
    // Added out of order on purpose.
    for (final i in <int>[4, 1, 5, 2]) {
      w.addComponent(ids[i], _A(i));
    }
    w.addComponent(ids[0], _B());
    expect(w.query<_A>(), <Entity>[ids[1], ids[2], ids[4], ids[5]]);
    expect(w.query<_B>(), <Entity>[ids[0]]);
    expect(w.count<_A>(), 4);
    expect(w.query<Transform>(), isEmpty);
  });

  test('query follows removes, despawns, bag edits and clear', () {
    final w = World();
    final a = w.spawn(), b = w.spawn(), c = w.spawn();
    w
      ..addComponent(a, _A(1))
      ..addComponent(b, _A(2));
    w.bagOf(c)!.add(_A(3)); // straight through the bag
    expect(w.query<_A>(), <Entity>[a, b, c]);

    w.removeComponent<_A>(a);
    expect(w.query<_A>(), <Entity>[b, c]);
    w.despawn(b);
    expect(w.query<_A>(), <Entity>[c]);
    w.bagOf(c)!.remove<_A>();
    expect(w.query<_A>(), isEmpty);

    w.addComponent(a, _A(4));
    w.clear();
    expect(w.query<_A>(), isEmpty);
    final d = w.spawn();
    w.addComponent(d, _A(5));
    expect(w.query<_A>(), <Entity>[d]);
  });

  test('a loop keeps its list when the type changes under it', () {
    final w = World();
    for (int i = 0; i < 4; i++) {
      w.addComponent(w.spawn(), _A(i));
    }
    var seen = 0;
    for (final e in w.query<_A>()) {
      seen++;
      if (e == 0) {
        w.despawn(2);
        w.addComponent(w.spawn(), _A(9));
      }
    }
    expect(seen, 4, reason: 'the list it started with');
    expect(w.componentOf<_A>(2), isNull);
    expect(w.query<_A>(), <Entity>[0, 1, 3, 4]);
  });

  test('versionOf moves only when that type changes', () {
    final w = World();
    final e = w.spawn();
    w.addComponent(e, _A(1));
    final va = w.versionOf<_A>(), vb = w.versionOf<_B>(), v = w.version;
    w.addComponent(e, _B());
    expect(w.versionOf<_A>(), va);
    expect(w.versionOf<_B>(), greaterThan(vb));
    expect(w.version, greaterThan(v));
    w.addComponent(e, _A(2)); // replaced in place
    expect(w.versionOf<_A>(), greaterThan(va));
    expect(w.query<_A>(), <Entity>[e]);
    final v2 = w.versionOf<_A>();
    w.clear();
    expect(w.versionOf<_A>(), greaterThan(v2));
  });
}
