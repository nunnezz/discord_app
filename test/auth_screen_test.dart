import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cord_app/auth/auth_screen.dart';

void main() {
  testWidgets('login uses Cord branding and dark theme', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: AuthScreen()),
    );

    expect(find.text('Cord'), findsOneWidget);
    expect(find.text('Boas-vindas de volta'), findsOneWidget);
    expect(find.text('E-mail'), findsOneWidget);
    expect(find.text('Entrar'), findsOneWidget);

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, const Color(0xFF080B14));
  });

  testWidgets(
      'account creation asks for a display name limited to 10 characters',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: AuthScreen()),
    );

    final modeToggle = find.byType(TextButton).last;
    await tester.ensureVisible(modeToggle);
    await tester.tap(modeToggle);
    await tester.pumpAndSettle();

    expect(find.text('Nome de exibição'), findsOneWidget);
    final nameField = tester.widget<TextFormField>(
      find.byType(TextFormField).first,
    );

    await tester.enterText(find.byType(TextFormField).first, '12345678901');
    await tester.pump();

    expect(nameField.controller!.text, '1234567890');
  });
}
