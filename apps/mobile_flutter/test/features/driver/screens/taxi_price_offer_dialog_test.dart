import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/features/driver/widgets/taxi_price_offer_dialog.dart';

void main() {
  for (final method in {
    'CASH': 'наличными',
    'CARD': 'банковской картой',
    'CARD_TRANSFER': 'переводом',
    'KASPI_TRANSFER': 'Перевод на Kaspi',
    'HALYK_TRANSFER': 'Перевод на Halyk',
    'BONUS': 'бонусами',
    'BONUSES': 'бонусами',
    'CASH_BONUS': 'Бонусы + наличные',
  }.entries) {
    testWidgets('payment ${method.key} is visible before the driver decides',
        (tester) async {
      var rejected = false;
      double? accepted;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: TaxiPriceOfferDialog(
        order: {
          'price': 1000,
          'currency': 'KZT',
          'paymentMethod': method.key,
          'fromAddress': 'A',
          'toAddress': 'B',
          'noBargain': true
        },
        secondsLeft: 30,
        onSubmit: (value) => accepted = value,
        onReject: () => rejected = true,
      ))));
      expect(find.text(method.value), findsOneWidget);
      expect(accepted, isNull);
      await tester.tap(find.byType(OutlinedButton));
      expect(rejected, isTrue);
      expect(accepted, isNull);
    });
  }
  testWidgets(
      'no-bargain popup displays both addresses and only the exact fare',
      (tester) async {
    double? submitted;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TaxiPriceOfferDialog(
          order: const {
            'price': 1000,
            'paymentMethod': 'HALYK_TRANSFER',
            'currency': 'KZT',
            'fromAddress': 'Школьная улица, 7',
            'toAddress': 'Улица Абая, 12',
            'noBargain': true,
          },
          secondsLeft: 30,
          onSubmit: (price) => submitted = price,
          onReject: () {},
        ),
      ),
    ));
    expect(find.text('Школьная улица, 7'), findsOneWidget);
    expect(find.text('Улица Абая, 12'), findsOneWidget);
    expect(find.text('Без торга'), findsOneWidget);
    expect(find.text('Перевод на Halyk'), findsOneWidget);
    expect(find.text('Цена пассажира: 1000 ₸'), findsOneWidget);
    expect(find.byType(OutlinedButton), findsOneWidget);
    await tester.tap(find.text('Принять цену пассажира'));
    expect(submitted, 1000);
  });

  for (final extra in [0, 200, 500, 700]) {
    testWidgets('driver immediately sends price with increment $extra',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      double? submitted;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: TaxiPriceOfferDialog(
        order: const {
          'price': 725,
          'currency': 'KZT',
          'fromAddress': 'Шакарима 10',
          'toAddress': 'Серикбаева 8/1А'
        },
        secondsLeft: 30,
        onSubmit: (price) => submitted = price,
        onReject: () {},
      ))));
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find
          .text(extra == 0 ? 'Принять цену пассажира' : '${725 + extra} ₸'));
      expect(submitted, 725 + extra);
      expect(tester.takeException(), isNull);
    });
  }
}
