import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/core/api/admin_api_client.dart';
import 'package:intercity_admin/features/admin/screens/whatsapp_dialogs_page.dart';

class _PhotoApi implements AdminApi {
  static const chat = '12345@lid';
  final requests = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? query}) async {
    requests.add(path);
    final data = switch (path) {
      '/admin/whatsapp/dialogs/12345%40lid/messages' => [
          {'id': 'photo_1', 'photo': true, 'text': 'Подпись', 'mine': false},
        ],
      '/admin/whatsapp/dialogs/12345%40lid/messages/photo_1/photo' =>
        base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a/f0AAAAASUVORK5CYII='),
      _ => [],
    };
    return Response(requestOptions: RequestOptions(path: path), data: data);
  }
}

void main() {
  testWidgets(
      'photo uses the authenticated file endpoint and opens a large view',
      (tester) async {
    final api = _PhotoApi();
    AdminApiClient.debugOverride(api);
    addTearDown(() => AdminApiClient.debugOverride(null));
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: WhatsappDialogsPage(initialChat: _PhotoApi.chat),
    ));
    await tester.pumpAndSettle();
    expect(api.requests,
        contains('/admin/whatsapp/dialogs/12345%40lid/messages/photo_1/photo'));
    expect(find.text('Подпись'), findsOneWidget);
    expect(find.byTooltip('Прикрепить фото'), findsOneWidget);
    await tester.tap(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
