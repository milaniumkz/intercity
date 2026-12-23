import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/widgets/card_payment_security.dart';

void main() {
  testWidgets('shows four payment marks and explains bank confirmation',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SizedBox(width: 290, child: CardPaymentSecurity()),
      ),
    ));
    await tester.pumpAndSettle();

    for (final mark in [
      'Visa',
      'Mastercard',
      'Visa Secure',
      'Mastercard Identity Check',
    ]) {
      expect(
          find.byWidgetPredicate(
              (widget) => widget is Image && widget.semanticLabel == mark),
          findsOneWidget);
    }
    expect(find.textContaining('3D Secure'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
