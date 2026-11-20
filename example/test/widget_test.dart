import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter3d_example/main.dart';

void main() {
  testWidgets('sandbox renders, builds a mine on tap and drops a crate', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    await tester.pumpWidget(const SandboxApp());
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(SandboxScreen), findsOneWidget);
    expect(find.text('Gold  100 / $kGoalGold'), findsOneWidget);

    // The camera looks at the middle of the field, so the centre of the
    // screen is a tile: tapping it builds a mine and spends gold.
    await tester.tapAt(const Offset(450, 380));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Mines 1'), findsOneWidget);
    expect(find.text('Gold  100 / $kGoalGold'), findsNothing);

    await tester.tap(find.textContaining('Drop a crate'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Crates 1'), findsOneWidget);
    await tester.binding.setSurfaceSize(null);
  });
}
