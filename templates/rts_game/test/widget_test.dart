import 'package:flutter_test/flutter_test.dart';

import 'package:rts_game/main.dart';
import 'package:rts_game/src/greek.dart';

void main() {
  testWidgets('RTS Game mode-select renders the three modes', (WidgetTester tester) async {
    await tester.pumpWidget(const RtsApp());

    // The title is carved lettering, not text.
    expect(
      find.byWidgetPredicate((w) => w is GreekInscription && w.text == 'RTS GAME'),
      findsOneWidget,
    );
    expect(find.text('Solo free-play'), findsOneWidget);
    expect(find.text('AI skirmish'), findsOneWidget);
    expect(find.text('Live PvP'), findsOneWidget);
  });
}
