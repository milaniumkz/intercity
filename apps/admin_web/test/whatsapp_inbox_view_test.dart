import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/core/api/admin_api_client.dart';
import 'package:intercity_admin/features/admin/screens/whatsapp_dialogs_page.dart';

class _InboxApi implements AdminApi {
  int unread = 2;
  int recoveryRequests = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? query}) async {
    final data = switch (path) {
      '/admin/whatsapp/dialogs' => [
          {
            'id': '12345@lid',
            'name': 'Алёна',
            'text': 'Новый вопрос',
            'unread': unread
          },
          {'id': '54321@lid', 'name': 'Илья', 'unread': 0},
        ],
      '/admin/whatsapp/dialogs/12345%40lid/messages' => [
          {'id': 'incoming', 'mine': false, 'text': 'Полный текст сообщения'},
        ],
      _ => [],
    };
    return Response(requestOptions: RequestOptions(path: path), data: data);
  }

  @override
  Future<Response<dynamic>> post(String path, {dynamic data}) async {
    if (path == '/admin/whatsapp/dialogs/12345%40lid/recovery-code') {
      recoveryRequests++;
    } else {
      expect(path, '/admin/whatsapp/dialogs/12345%40lid/read');
      unread = 0;
    }
    return Response(requestOptions: RequestOptions(path: path));
  }
}

void main() {
  for (final width in [390.0, 1440.0]) {
    testWidgets(
        'shows unread chat and opens the incoming message at width $width',
        (tester) async {
      final api = _InboxApi();
      AdminApiClient.debugOverride(api);
      addTearDown(() => AdminApiClient.debugOverride(null));
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: WhatsappDialogsPage()));
      await tester.pumpAndSettle();
      expect(find.text('Новый вопрос'), findsOneWidget);
      await tester.tap(find.text('Непрочитанные'));
      await tester.pumpAndSettle();
      expect(find.text('Илья'), findsNothing);
      await tester.tap(find.text('Алёна'));
      await tester.pumpAndSettle();
      expect(find.text('Полный текст сообщения'), findsOneWidget);
      await tester.tap(find.text('Код восстановления'));
      await tester.pumpAndSettle();
      expect(api.recoveryRequests, 0);
      await tester.tap(find.text('Отправить код'));
      await tester.pumpAndSettle();
      expect(api.recoveryRequests, 1);

      await tester.tap(find.byTooltip('Отметить прочитанным'));
      await tester.pumpAndSettle();
      expect(api.unread, 0);
      expect(find.byTooltip('Отметить прочитанным'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
