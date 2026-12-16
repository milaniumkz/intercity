import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/services/app_ui_settings.dart';
import 'package:intercity_mobile/features/passenger/widgets/passenger_bottom_nav.dart';

void main() {
  testWidgets('server labels refresh navigation without changing its routes',
      (tester) async {
    addTearDown(() => updateAppUiSettings(const {}));
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(bottomNavigationBar: PassengerBottomNav(currentIndex: 0)),
    ));
    expect(find.text('Город'), findsOneWidget);
    updateAppUiSettings({
      'city': 'Такси',
      'addressMapZoom': 14.5,
      'cityBookingEnabled': false,
    });
    await tester.pump();
    expect(find.text('Такси'), findsOneWidget);
    expect(find.byKey(const ValueKey('passenger-nav-0')), findsOneWidget);
    expect(appAddressMapZoom, 14.5);
    expect(appBookingEnabled('cityBookingEnabled'), isFalse);
    expect(appBookingEnabled('cargoBookingEnabled'), isTrue);
  });
}
