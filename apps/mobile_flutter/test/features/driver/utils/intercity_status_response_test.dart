import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/features/driver/utils/intercity_status_response.dart';

void main() {
  IntercityStatusResult decide(Object? response,
          {String? current = 'trip',
          String? profile = 'profile',
          String? user = 'driver',
          String? requestedUser = 'driver',
          bool intercity = true}) =>
      resolveIntercityStatus(
        response: response,
        requestId: 'trip',
        currentTripId: current,
        requestDriverProfileId: 'profile',
        currentDriverProfileId: profile,
        requestDriverUserId: requestedUser,
        currentDriverUserId: user,
        currentIsIntercity: intercity,
      );
  Map<String, dynamic> row(String state,
          {String id = 'trip', String driver = 'driver'}) =>
      {'id': id, 'status': state, 'selectedDriverId': driver};
  for (final state in ['DRIVER_EN_ROUTE', 'CANCELLED', 'COMPLETED']) {
    test('uses server state $state', () {
      final result = decide(row(state));
      expect(result.kind, IntercityStatusResultKind.apply);
      expect(result.status, state);
    });
  }
  for (final response in [
    row('IN_PROGRESS', id: 'wrong'),
    row('DRIVER_ARRIVED', driver: 'wrong'),
    row('OPEN'),
    null,
    {'id': 'trip', 'status': 'DRIVER_ARRIVED'},
  ]) {
    test('invalid response requires a readback: $response', () {
      final result = decide(response);
      expect(result.kind, IntercityStatusResultKind.refresh);
      expect(result.status, isNull);
    });
  }
  test('unknown signed-in driver requires readback', () {
    expect(decide(row('COMPLETED'), user: null, requestedUser: null).kind,
        IntercityStatusResultKind.refresh);
  });
  test('selection or signed-in account switches ignore delayed response', () {
    final response = row('COMPLETED');
    for (final result in [
      decide(response, current: 'other'),
      decide(response, profile: 'other'),
      decide(response, user: 'other'),
      decide(response, intercity: false),
    ]) {
      expect(result.kind, IntercityStatusResultKind.ignore);
      expect(result.status, isNull);
    }
  });
  test('same-trip status is monotonic; terminal state cannot reopen', () {
    expect(intercityStatusWouldRegress('IN_PROGRESS', 'DRIVER_ARRIVED'), isTrue);
    expect(intercityStatusWouldRegress('DRIVER_EN_ROUTE', 'ACCEPTED'), isTrue);
    expect(intercityStatusWouldRegress('DRIVER_ARRIVED', 'IN_PROGRESS'), isFalse);
    expect(intercityStatusWouldRegress('ACCEPTED', 'DRIVER_ASSIGNED'), isFalse);
    expect(intercityStatusWouldRegress('IN_PROGRESS', 'COMPLETED'), isFalse);
    expect(intercityStatusWouldRegress('CANCELLED', 'DRIVER_ARRIVED'), isTrue);
    expect(intercityStatusWouldRegress('COMPLETED', 'CANCELLED'), isTrue);
    expect(intercityStatusWouldRegress('COMPLETED', 'COMPLETED'), isFalse);
  });

}
