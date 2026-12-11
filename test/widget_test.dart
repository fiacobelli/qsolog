// Basic smoke test: the app builds without throwing.

import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:log599/services/app_state.dart';
import 'package:log599/main.dart';

void main() {
  testWidgets('App builds without throwing', (WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => AppState()..initialize(),
        child: const Log599App(),
      ),
    );
    await tester.pump();
    expect(find.byType(Log599App), findsOneWidget);
  });
}
