import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/features/technical/technical_api.dart';
import 'package:intercity_admin/features/technical/technical_sections.dart';

class _TechnicalApi extends TechnicalApi {
  final writes = <(String, Map<String, dynamic>)>[];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async =>
      switch (path) {
        '/users' => {
            'items': [
              {'id': 'fixture', 'name': 'Тестовый пассажир'}
            ]
          },
        '/users/fixture' => {
            'user': {
              'id': 'fixture',
              'name': 'Тестовый пассажир',
              'phone': '+77000000000',
              'role': 'PASSENGER'
            }
          },
        '/users/fixture/wallet' => {
            'wallet': {'money': 5100},
            'transactions': []
          },
        _ => throw StateError('Unexpected route $path'),
      };

  @override
  Future<dynamic> post(String path, Map<String, dynamic> data) async {
    writes.add((path, data));
    return {'ok': true};
  }
}

void main() {
  Future<void> openUser(
      WidgetTester tester, _TechnicalApi api, Set<String> permissions) async {
    await tester.pumpWidget(MaterialApp(
        home: TechnicalHome(
      api: api,
      permissions: permissions,
      onSignOut: () {},
    )));
    await tester.tap(find.text('Пользователи'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тестовый пассажир'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'wallet adjustment requires confirmation and sends the expected balance',
      (tester) async {
    final api = _TechnicalApi();
    await openUser(tester, api, {'personal', 'users', 'danger'});
    await tester.tap(find.text('Кошелёк'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Денежный баланс, ₸ · 5100.00'));
    await tester.pumpAndSettle();

    final save = find.widgetWithText(FilledButton, 'Подтвердить');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), '5000,50');
    await tester.enterText(fields.at(1), 'Проверка корректировки');
    await tester.enterText(fields.at(2), 'technical-fixture');
    await tester.tap(find.text('Подтверждаю операцию'));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(api.writes, hasLength(1));
    expect(api.writes.single.$1, '/users/fixture/wallet-adjustment');
    expect(api.writes.single.$2, containsPair('value', 5000.5));
    expect(api.writes.single.$2, containsPair('expected', 5100));
    expect(api.writes.single.$2, containsPair('confirm', true));
    expect(api.writes.single.$2['operationId'], matches(r'^[a-f0-9-]{36}$'));
  });

  testWidgets('read access cannot show destructive management actions',
      (tester) async {
    final api = _TechnicalApi();
    await openUser(tester, api, {'personal', 'users'});
    expect(find.text('Кошелёк'), findsOneWidget);
    expect(find.text('Удалить аккаунт'), findsNothing);
    await tester.tap(find.text('Кошелёк'));
    await tester.pumpAndSettle();
    expect(find.text('Денежный баланс, ₸ · 5100.00'), findsNothing);
    expect(api.writes, isEmpty);
  });
}
