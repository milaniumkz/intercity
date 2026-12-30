import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/features/wallet/widgets/ride_payment_instructions.dart';

void main() {
  for (final bank in ['Kaspi', 'Halyk', 'Т-Банк', 'Сбер', 'ВТБ']) {
    final russian = ['Т-Банк', 'Сбер', 'ВТБ'].contains(bank);
    testWidgets('$bank without saved details asks the driver', (tester) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
        body: RidePaymentInstructions(trip: {
          'status': 'DRIVER_ASSIGNED',
          'currency': russian ? 'RUB' : 'KZT',
          'price': 1500,
          'paymentMethod': '${bank.toUpperCase()}_TRANSFER',
          'directPayment': {'bank': bank, 'phone': null, 'url': null},
        }),
      )));
      expect(find.text('Спросите у водителя'), findsOneWidget);
      expect(
          find.text(
              'Перевод водителю через $bank · 1500 ${russian ? '₽' : '₸'}'),
          findsOneWidget);
      expect(find.byIcon(Icons.copy), findsNothing);
      expect(find.text('Перейти к оплате'), findsNothing);
    });
  }
  const phone = '+77001234567';
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');

  for (final scenario in [
    (bank: 'Kaspi', url: null, opens: true),
    (bank: 'Kaspi', url: 'https://pay.kaspi.kz/pay/driver-test', opens: true),
    (bank: 'Halyk', url: null, opens: false),
    (bank: 'Т-Банк', url: null, opens: false),
    (bank: 'Сбер', url: null, opens: false),
    (bank: 'ВТБ', url: null, opens: false),
  ]) {
    testWidgets('copy for ${scenario.bank}, link ${scenario.url}',
        (tester) async {
      final events = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          events.add('copy:${(call.arguments as Map)['text']}');
        }
        return null;
      });
      messenger.setMockMethodCallHandler(launcher, (call) async {
        events.add('open:${(call.arguments as Map)['url']}');
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(launcher, null);
      });

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RidePaymentInstructions(trip: {
            'status': 'DRIVER_ASSIGNED',
            'currency': 'KZT',
            'price': 1500,
            'directPayment': {
              'bank': scenario.bank,
              'phone': phone,
              'url': scenario.url,
            },
          }),
        ),
      ));

      expect(find.text(phone), findsOneWidget);
      expect(find.text('Перейти к оплате'),
          scenario.url == null ? findsNothing : findsOneWidget);
      await tester.tap(find.byIcon(Icons.copy));
      await tester.pumpAndSettle();

      expect(
          events, ['copy:$phone', if (scenario.opens) 'open:https://kaspi.kz']);
      if (scenario.url != null) {
        await tester.tap(find.text('Перейти к оплате'));
        await tester.pumpAndSettle();
        expect(events.last, 'open:${scenario.url}');
      }
    });
  }
}
