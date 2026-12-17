import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/core/api/admin_api_client.dart';
import 'package:intercity_admin/features/admin/screens/whatsapp_dialogs_page.dart';

class _DialogApi implements AdminApi {
  final sent = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? query}) async {
    return Response(requestOptions: RequestOptions(path: path), data: []);
  }

  @override
  Future<Response<dynamic>> post(String path, {dynamic data}) async {
    expect(path, '/admin/whatsapp/dialogs/12345%40c.us/messages');
    sent.add(data['text'] as String);
    return Response(requestOptions: RequestOptions(path: path));
  }
}

void main() {
  testWidgets('a template personalizes an editable draft and only sends on tap',
      (tester) async {
    final api = _DialogApi();
    AdminApiClient.debugOverride(api);
    addTearDown(() => AdminApiClient.debugOverride(null));
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home:
          WhatsappDialogsPage(initialChat: '12345@c.us', initialName: 'Алёна'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Шаблоны ответов'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Имя специалиста'), 'Анна');
    await tester.enterText(
        find.widgetWithText(TextField, 'Найти шаблон'), 'проблему после');
    await tester.pumpAndSettle();
    final template = find.text('Уточнить проблему после регистрации');
    await tester.ensureVisible(template);
    await tester.tap(template);
    await tester.pumpAndSettle();
    final draft = tester
        .widget<TextField>(find.widgetWithText(TextField, 'Сообщение клиенту'));
    expect(draft.controller!.text, startsWith('Здравствуйте, Алёна!'));
    expect(draft.controller!.text, contains('Меня зовут Анна'));
    expect(api.sent, isEmpty);
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();
    expect(api.sent, hasLength(1));
    expect(api.sent.single, contains('Алёна'));
  });
}
