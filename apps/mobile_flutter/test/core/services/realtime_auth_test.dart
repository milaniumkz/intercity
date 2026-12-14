import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/services/realtime_auth.dart';

class _RealtimeApi extends ApiClient {
  String? token = 'saved';
  int checks = 0;
  bool offline = false;
  @override
  Future<String?> getAccessToken() async => token;
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    checks++;
    expect(path, '/me');
    if (offline) {
      throw DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.connectionError);
    }
    token = 'refreshed';
    return Response(requestOptions: RequestOptions(path: path), data: {});
  }
}

void main() {
  test(
      'realtime reconnect reads the refreshed token rather than a stale snapshot',
      () async {
    final api = _RealtimeApi();
    expect(await realtimeAccessToken(api: api), 'refreshed');
    expect(api.checks, 1);
  });
  test('offline reconnect preserves saved credentials and can recover',
      () async {
    final api = _RealtimeApi()..offline = true;
    expect(await realtimeAccessToken(api: api), isNull);
    expect(api.token, 'saved');
    api.offline = false;
    expect(await realtimeAccessToken(api: api), 'refreshed');
  });
  test('signed-out realtime does not send an authenticated request', () async {
    final api = _RealtimeApi()..token = null;
    expect(await realtimeAccessToken(api: api), isNull);
    expect(api.checks, 0);
  });
}
