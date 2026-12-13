import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/core/api/admin_api_client.dart';
import 'package:intercity_admin/features/admin/screens/whatsapp_page.dart';

const _qr =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a/9sAAAAASUVORK5CYII=';

class _PairingApi implements AdminApi {
  String status = 'SCAN_QR_CODE';
  bool unavailable = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? query}) async {
    final options = RequestOptions(path: path);
    if (unavailable) throw DioException(requestOptions: options);
    return Response(
      requestOptions: options,
      data: {'status': status, 'image': status == 'SCAN_QR_CODE' ? _qr : null},
    );
  }

  @override
  Future<Response<dynamic>> post(String path, {dynamic data}) async {
    expect(path, '/admin/whatsapp/pairing-code');
    expect(data, {'phone': '+77000000000'});
    return Response(
      requestOptions: RequestOptions(path: path),
      data: {'code': 'ABCD-1234'},
    );
  }
}

void main() {
  testWidgets('keeps the same QR through polling and shows the pairing code',
      (tester) async {
    final api = _PairingApi();
    AdminApiClient.debugOverride(api);
    addTearDown(() => AdminApiClient.debugOverride(null));
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: WhatsappPage()));
    await tester.pumpAndSettle();
    final qr = find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is MemoryImage);
    final original = tester.widget<Image>(qr).image;
    expect(find.text('Подключить WhatsApp'), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.widget<Image>(qr).image, original);

    api.unavailable = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.widget<Image>(qr).image, original);
    api.unavailable = false;

    await tester.enterText(find.byType(TextField), '+77000000000');
    await tester.tap(find.text('Получить код привязки'));
    await tester.pumpAndSettle();
    expect(find.text('ABCD-1234'), findsOneWidget);

    api.status = 'WORKING';
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(qr, findsNothing);
    expect(find.text('ABCD-1234'), findsNothing);
    expect(find.text('Подключён'), findsOneWidget);
  });
}
