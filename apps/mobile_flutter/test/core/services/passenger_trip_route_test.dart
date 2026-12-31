import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/utils/passenger_trip_route.dart';
import 'package:intercity_mobile/core/services/push_notification_payloads.dart';

void main() {
  test('typed city and intercity routes take the same ID to distinct screens',
      () {
    expect(passengerTripRoute('id', 'CITY'), '/order/searching/id');
    expect(passengerTripRoute('id', 'INTERCITY'), '/market/request/id');
    expect(passengerTripRoute('id', null), isNull);
    expect(passengerTripRoute('', 'INTERCITY'), isNull);
    expect(
        passengerTripRoute('id/other', 'CITY'), '/order/searching/id%2Fother');
  });
  test('active session recovery retains only safe chat fields', () {
    final source =
        Uri.parse('/order/searching/id?chat=1&chatMessageId=msg&other=drop');
    expect(
        recoverStaleCityTrip(
            {'id': 'id', 'type': 'INTERCITY', 'status': 'OPEN'}, 'id',
            source: source),
        '/market/request/id?chat=1&chatMessageId=msg');
    expect(recoverStaleCityTrip({'id': 'other', 'type': 'INTERCITY'}, 'id'),
        isNull);
    expect(recoverStaleCityTrip({'id': 'id', 'type': 'CITY'}, 'id'), isNull);
    expect(
        recoverStaleCityTrip(
            {'id': 'id', 'type': 'INTERCITY', 'status': 'COMPLETED'}, 'id'),
        isNull);
  });
  test(
      'decoded push chat payload ignores stale city or unrelated route strings',
      () {
    final data = {
      'type': 'chat_message',
      'kind': 'INTERCITY',
      'orderId': 'id',
      'messageId': 'msg',
      'recipientRole': 'PASSENGER',
      'route': '/order/searching/id'
    };
    expect(typedChatNoticeRoute(decodePushPayload(encodePushPayload(data))!),
        '/market/request/id?chat=1&chatMessageId=msg');
    expect(
        typedChatNoticeRoute(
            {...data, 'kind': 'CITY', 'route': '/intercity/request/id'}),
        '/order/searching/id?chat=1&chatMessageId=msg');
    expect(typedChatNoticeRoute({...data, 'recipientRole': 'DRIVER'}),
        '/driver/home?intercityRequestId=id&chat=1&chatMessageId=msg');
    expect(typedChatNoticeRoute({...data, 'kind': 'UNKNOWN'}), isNull);
  });
}
