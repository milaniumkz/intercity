import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/utils/request_flow_utils.dart';

void main() {
  group('request flow utils', () {
    test('a completed order goes to the matching booking form', () {
      for (final (type, path) in [
        (requestTypeCityAuction, '/order/auction'),
        (requestTypeIntercity, '/order/intercity_start'),
        (requestTypeDeliveryCity, '/order/delivery_city'),
        (requestTypeDeliveryIntercity, '/order/delivery_intercity'),
        (requestTypeCargo, '/order/delivery_cargo'),
      ]) {
        final route = Uri.parse(freshPassengerBookingRoute(type));
        expect(route.path, path);
        expect(route.queryParameters['reset'], isNotEmpty);
      }
    });

    test('city fixed requires confirmed coordinates and system price', () {
      expect(requiresConfirmedCoordinates(requestTypeCityFixed), isTrue);
      expect(supportsSystemPriceForRequestType(requestTypeCityFixed), isTrue);
      expect(
        paymentMethodsForRequestType(requestTypeCityFixed),
        contains(paymentMethodBonus),
      );
    });

    test('city auction allows manual addresses and disables system price', () {
      expect(
          supportsManualAddressForRequestType(requestTypeCityAuction), isTrue);
      expect(requiresConfirmedCoordinates(requestTypeCityAuction), isFalse);
      expect(
          supportsSystemPriceForRequestType(requestTypeCityAuction), isFalse);
    });

    test('delivery supports saved cards and transfers without bonus payment',
        () {
      for (final requestType in const [
        requestTypeDeliveryCity,
        requestTypeDeliveryIntercity,
        requestTypeDeliveryRf,
      ]) {
        expect(
          paymentMethodsForRequestType(requestType),
          const [
            paymentMethodCash,
            paymentMethodCard,
            paymentMethodKaspi,
            paymentMethodHalyk,
          ],
        );
      }
    });

    test('Russian rides show only Russian banks for direct transfer', () {
      expect(
        paymentMethodsForRequestType(requestTypeIntercity, currency: 'RUB'),
        const [
          paymentMethodCash,
          paymentMethodCard,
          paymentMethodTbank,
          paymentMethodSber,
          paymentMethodVtb,
          paymentMethodBonus,
          paymentMethodCashBonus,
        ],
      );
    });

    test('labels stay user-facing and stable', () {
      expect(requestTypeLabel(requestTypeCityAuction), 'Аукцион');
      expect(paymentMethodLabel(paymentMethodCardTransfer), 'переводом');
      expect(paymentMethodLabel(paymentMethodCard), 'банковской картой');
      expect(paymentMethodLabel(paymentMethodBonus), 'бонусами');
    });
  });
}
