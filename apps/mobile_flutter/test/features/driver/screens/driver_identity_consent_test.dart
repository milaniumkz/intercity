import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/features/driver/screens/driver_verification_page.dart';

class ConsentApi extends ApiClient {
  final posts = <Map<String, dynamic>>[];
  @override
  Future<Response<dynamic>> get(String path,
          {Map<String, dynamic>? queryParameters, Options? options}) async =>
      Response(
          requestOptions: RequestOptions(path: path),
          data: switch (path) {
            '/tax/me' => {'driverTaxIntegrationPaused': true},
            '/driver/profile' => {
                'id': 'driver',
                'carModel': 'BMW X5',
                'carNumber': '123ABC02',
                'passportUrl': '/passport',
                'driverLicenseUrl': '/license',
                'techPassportFrontUrl': '/vehicle',
              },
            _ => {'name': 'Олег', 'phone': '+77000000000'},
          });
  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data,
      Map<String, dynamic>? queryParameters,
      Options? options}) async {
    posts.add({'path': path, 'data': data});
    return Response(
        requestOptions: RequestOptions(path: path), data: {'success': true});
  }
}

void main() {
  testWidgets('documents submit directly to manual review', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(430, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = ConsentApi();
    final router = GoRouter(routes: [
      GoRoute(
          path: '/',
          builder: (_, __) =>
              DriverVerificationPage(routeStage: 'docs', apiClient: api)),
      GoRoute(path: '/order', builder: (_, __) => const Text('Заказы')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    expect(find.text('Марка'), findsNothing);
    expect(find.text('Гос. номер'), findsNothing);
    expect(find.text('Класс'), findsNothing);
    expect(find.text('Разрешить сверку удостоверения'), findsNothing);
    expect(find.text('Пароль аккаунта'), findsNothing);
    final submit = find.text('Отправить');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(api.posts, [
      {'path': '/driver/docs/complete', 'data': <String, dynamic>{}},
    ]);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Заказы'), findsOneWidget);
  });
}
