import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intercity_shared/intercity_shared.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/features/auth/screens/startup_screen.dart';

class _StartupApi extends ApiClient {
  _StartupApi({this.unauthorized = false});
  final bool unauthorized;
  bool online = false;
  int clears = 0;

  @override
  Future<String?> getAccessToken() async => 'saved-token';
  @override
  Future<void> clearTokens() async {
    clears++;
  }

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    final request = RequestOptions(path: path);
    if (unauthorized) {
      throw DioException(
          requestOptions: request,
          type: DioExceptionType.badResponse,
          error: const AuthSessionExpiredException(),
          response: Response(requestOptions: request, statusCode: 401));
    }
    if (!online) {
      throw DioException(
          requestOptions: request, type: DioExceptionType.connectionError);
    }
    return Response(requestOptions: request, data: {'role': 'ADMIN'});
  }
}

void main() {
  for (final unauthorized in [false, true]) {
    testWidgets(
        unauthorized
            ? 'expired startup session returns to login'
            : 'offline startup preserves session and retries after reconnect',
        (tester) async {
      final api = _StartupApi(unauthorized: unauthorized);
      final router = GoRouter(initialLocation: '/startup', routes: [
        GoRoute(
            path: '/startup',
            builder: (_, __) => StartupScreen(
                apiClient: api, initialDriverOffer: () async => null)),
        GoRoute(
            path: '/login',
            builder: (_, __) => const Scaffold(body: Text('Login'))),
        GoRoute(
            path: '/admin/dashboard',
            builder: (_, __) => const Scaffold(body: Text('Account'))),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      if (unauthorized) {
        expect(api.clears, 1);
        expect(find.text('Login'), findsOneWidget);
      } else {
        expect(api.clears, 0);
        expect(find.text('Login'), findsNothing);
        api.online = true;
        await tester.tap(find.text('Не удалось загрузить аккаунт. Повторить'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(api.clears, 0);
        expect(find.text('Account'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    });
  }
}
