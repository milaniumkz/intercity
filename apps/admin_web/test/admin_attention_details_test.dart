import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/core/api/admin_api_client.dart';
import 'package:intercity_admin/features/admin/screens/admin_attention_page.dart';

class _AttentionApi implements AdminApi {
  bool resolved = false;
  bool readAll = false;
  static const at = '2026-12-17T09:00:00Z';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? query}) async {
    final data = path.endsWith('/details')
        ? {
            'title': 'Отказ доступа или входа',
            'description': 'Номер телефона или пароль не подошёл.',
            'technical': {
              'count': 2,
              'firstAt': at,
              'lastAt': at,
              'events': [
                {
                  'action': 'Вход в аккаунт',
                  'at': at,
                  'description': 'Доступ отклонён',
                  'platform': 'Android',
                  'status': 401,
                  'user': {
                    'id': 'person-1',
                    'name': 'Тестовый клиент',
                    'phone': '+70000000000'
                  }
                },
              ],
            },
            'handling': {'status': 'NEW', 'canManage': true, 'lastAt': at},
          }
        : {
            'total': resolved ? 0 : 1,
            'items': [
              if (!resolved)
                {
                  'id': 'alert',
                  'title': 'Отказ доступа или входа',
                  'body': 'Ошибка',
                  'adminRoute': '/attention?category=technical',
                  'category': 'technical'
                },
            ],
          };
    return Response(requestOptions: RequestOptions(path: path), data: data);
  }

  @override
  Future<Response<dynamic>> post(String path, {dynamic data}) async {
    if (path == '/admin/attention/read-all') {
      readAll = true;
      return Response(
          requestOptions: RequestOptions(path: path), data: {'marked': 15});
    }
    expect(path, '/admin/attention/alert/review');
    expect(data['status'], 'RESOLVED');
    expect(data['lastAt'], at);
    resolved = true;
    return Response(requestOptions: RequestOptions(path: path), data: {});
  }
}

void main() {
  testWidgets('mark all is a single request and leaves the task open',
      (tester) async {
    final api = _AttentionApi();
    AdminApiClient.debugOverride(api);
    addTearDown(() => AdminApiClient.debugOverride(null));
    tester.view.physicalSize = const Size(1480, 990);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: AdminAttentionPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отметить всё прочитанным'));
    await tester.pumpAndSettle();
    expect(api.readAll, true);
    expect(api.resolved, false);
    expect(find.text('Отмечено прочитанным · 15'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Открыть'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('old technical alert opens the event and can be resolved',
      (tester) async {
    final api = _AttentionApi();
    AdminApiClient.debugOverride(api);
    addTearDown(() => AdminApiClient.debugOverride(null));
    tester.view.physicalSize = const Size(1480, 990);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
        home: AdminAttentionPage(initialCategory: 'technical')));
    await tester.pumpAndSettle();
    final open = find.widgetWithText(FilledButton, 'Открыть');
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Вход в аккаунт'), findsOneWidget);
    expect(find.textContaining('Тестовый клиент'), findsOneWidget);
    final note = find.widgetWithText(TextField, 'Что проверили или исправили');
    await tester.ensureVisible(note);
    await tester.enterText(note, 'Проверили повторный вход');
    await tester.tap(find.text('Отметить решённой'));
    await tester.pumpAndSettle();
    expect(api.resolved, true);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
