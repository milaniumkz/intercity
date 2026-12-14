import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/widgets/startup_screen.dart';

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(768, 1024),
    const Size(1024, 768)
  ]) {
    testWidgets('startup artwork fills $size until initialization completes',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ready = Completer<void>();
      await tester.pumpWidget(MaterialApp(
          home: AppBootstrap(
              initialize: () => ready.future, child: const Text('Ready'))));
      final artwork = find.byKey(const ValueKey('startup-artwork'));
      expect(tester.getSize(artwork), size);
      expect(tester.getTopLeft(artwork), Offset.zero);
      expect(tester.widget<Image>(artwork).fit,
          size.width / size.height > 9 / 16 ? BoxFit.contain : BoxFit.cover);
      expect(find.text('Ready'), findsNothing);
      ready.complete();
      await tester.pump();
      expect(find.text('Ready'), findsOneWidget);
      expect(artwork, findsNothing);
    });
  }

  testWidgets(
      'failed initialization keeps artwork and can recover without restarting',
      (tester) async {
    var attempts = 0;
    await tester.pumpWidget(AppBootstrap(
        initialize: () async {
          if (++attempts == 1) throw StateError('storage unavailable');
        },
        child: const Directionality(
            textDirection: TextDirection.ltr, child: Text('Ready'))));
    await tester.pump();
    expect(find.byKey(const ValueKey('startup-artwork')), findsOneWidget);
    await tester.tap(find.text('Не удалось запустить приложение. Повторить'));
    await tester.pump();
    expect(attempts, 2);
    expect(find.text('Ready'), findsOneWidget);
  });
}
