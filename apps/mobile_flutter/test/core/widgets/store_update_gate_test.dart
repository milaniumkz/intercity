import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/widgets/store_update_gate.dart';

void main() {
  test('compares App Store versions numerically and rejects invalid values',
      () {
    expect(isNewerStoreVersion('1.0.9', '1.0.10'), isTrue);
    expect(isNewerStoreVersion('1.0.15', '1.0.15.0'), isFalse);
    expect(isNewerStoreVersion('2.0.0', '1.9.9'), isFalse);
    expect(isNewerStoreVersion('1.0.15', 'unknown'), isFalse);
  });

  testWidgets('Google Play update blocks interaction until installed',
      (tester) async {
    const channel = MethodChannel('intercity/store_update');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'requiresUpdate') return true;
      if (call.method == 'startUpdate') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var actions = 0;
    await tester.pumpWidget(MaterialApp(
      home: StoreUpdateGate(
        child: Scaffold(
          body: Center(
            child: TextButton(
                onPressed: () => actions++, child: const Text('Заказ')),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Обновите InterCity'), findsOneWidget);
    await tester.tap(find.text('Обновить'));
    await tester.pumpAndSettle();
    expect(find.text('Обновите InterCity'), findsOneWidget);
    expect(actions, 0);
  });
}
