import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:loputh/screens/login_screen.dart';

void main() {
  testWidgets('login screen renders', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: LoginScreen()),
    );

    expect(find.text('LOPUTH'), findsOneWidget);
    expect(find.text('Send SMS code'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
  });
}
