import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/app/app.dart';

import '../konto/hilfe.dart';

void main() {
  testWidgets('starts in German with the name of the app', (tester) async {
    await tester.pumpWidget(
      ProviderScope(overrides: Umgebung().ersatz, child: const SchnappApp()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Schnapp'), findsOneWidget);
    expect(find.text('Neu anfangen'), findsOneWidget);
  });
}
