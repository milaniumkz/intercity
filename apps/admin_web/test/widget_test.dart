import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/core/api/admin_api_client.dart';
import 'package:intercity_admin/main.dart';
import 'package:intercity_admin/features/admin/screens/admin_dashboard_page.dart';

void main() {
  late _FakeAdminApi api;
  String? copiedCsv;

  setUp(() {
    copiedCsv = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedCsv = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    api = _FakeAdminApi();
    AdminApiClient.debugOverride(api);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    AdminApiClient.debugOverride(null);
  });

  testWidgets('login can be scrolled to the submit button on a small screen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const IntercityAdminApp());
    await tester.pumpAndSettle();
    final submit = _buttonFinder('Войти');
    await tester.scrollUntilVisible(submit, 200,
        scrollable: find.byType(Scrollable).first);
    expect(tester.getRect(submit).bottom, lessThanOrEqualTo(640));
    expect(tester.takeException(), isNull);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('Панель'), findsWidgets);
  });

  testWidgets('expired session returns to login and removes protected routes',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const IntercityAdminApp());
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Войти'));
    await tester.pumpAndSettle();
    expect(find.text('Панель'), findsWidgets);
    AdminApiClient.sessionExpired.value++;
    AdminApiClient.sessionExpired.value++;
    await tester.pumpAndSettle();
    expect(_buttonFinder('Войти'), findsOneWidget);
    expect(find.text('Панель'), findsNothing);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(navigator.canPop(), isFalse);
  });

  testWidgets('admin interface main buttons are wired', (tester) async {
    tester.view.physicalSize = const Size(1600, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const IntercityAdminApp());
    await tester.pumpAndSettle();

    expect(find.text('INTERCITY Admin'), findsWidgets);

    await tester.tap(_buttonFinder('Войти'));
    await tester.pumpAndSettle();

    expect(find.text('Панель'), findsWidgets);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Обновить').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Пользователи').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Имя или телефон'), '+700');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Пассажир'));
    await tester.pumpAndSettle();
    expect(find.text('Карточка пользователя'), findsNothing);
    await tester.tap(find.text('Изменить данные'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'ФИО'), 'Иванов Олег Сергеевич');
    await tester.enterText(find.widgetWithText(TextField, 'Причина изменения'),
        'Исправление данных');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
    await tester.pumpAndSettle();
    expect(api.lastPatchData, {
      'fields': {'name': 'Иванов Олег Сергеевич'},
      'reason': 'Исправление данных',
    });
    await tester.tap(find.text('Водители').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'ID водителя'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Олег'));
    await tester.pumpAndSettle();
    final settings = find.text('Настройки водителя');
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Есть шашки'));
    await tester.enterText(find.widgetWithText(TextField, 'Причина изменения'),
        'Проверка автомобиля');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
    await tester.pumpAndSettle();
    final fuel = find.text('Топливный бонус на 24 часа');
    await tester.ensureVisible(fuel);
    await tester.tap(fuel);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Причина действия'), 'Тестовый бонус');
    await tester.pump();
    await tester.tap(find.text('Подтвердить'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Города').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'ID города для обновления'), 'city-1');
    await tester.enterText(
        find.widgetWithText(TextField, 'Название города'), 'Astana');
    await tester.enterText(find.widgetWithText(TextField, 'Регион'), 'Akmola');
    await tester.tap(_buttonFinder('Создать город'));
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Обновить город'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Удалить').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Тарифы').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(
            TextField, 'Город тарифа — начните вводить название'),
        'Almaty');
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Almaty,').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'ID городского тарифа для отключения'),
        'ct-1');
    await tester.enterText(
        find.widgetWithText(TextField, 'ID грузового тарифа для отключения'),
        'cg-1');
    await tester.enterText(
        find.widgetWithText(TextField, 'ID тарифа доставки для отключения'),
        'dl-1');
    await tester.tap(_buttonFinder('Создать городской тариф'));
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Создать грузовой тариф'));
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Создать тариф доставки'));
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Отключить городской тариф'));
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Отключить грузовой тариф'));
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Отключить тариф доставки'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Настройки').last);
    await tester.pumpAndSettle();
    final minimum =
        find.widgetWithText(TextField, 'Минимальная цена пассажира');
    expect(tester.widget<TextField>(minimum).controller!.text, '500');
    await tester.enterText(minimum, '650');
    await tester.tap(_buttonFinder('Сохранить минимум'));
    await tester.pumpAndSettle();
    expect(
        api.lastSavedSetting, {'key': 'passengerMinPriceKzt', 'value': '650'});

    final settingKey = find.widgetWithText(TextField, 'Ключ настройки');
    final saveSetting = _buttonFinder('Сохранить настройку');
    final settingsList = find.byKey(const ValueKey('admin-settings-list'));
    await tester.scrollUntilVisible(settingKey, 420,
        scrollable: find
            .descendant(of: settingsList, matching: find.byType(Scrollable))
            .first);
    await tester.enterText(settingKey, 'featureFlag');
    await tester.enterText(find.widgetWithText(TextField, 'Значение'), 'on');
    await tester.ensureVisible(saveSetting);
    await tester.tap(saveSetting);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Пополнения').last);
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Одобрить').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Отклонить').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Выплаты').last);
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Одобрить').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Отклонить').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Push-рассылки').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Заголовок'), 'Promo');
    await tester.enterText(find.widgetWithText(TextField, 'Текст'), 'Body');
    await tester.tap(_buttonFinder('Создать кампанию'));
    await tester.pumpAndSettle();
    final send = _buttonFinder('В очередь').last;
    await tester.ensureVisible(send);
    await tester.tap(send);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    final retry = find.widgetWithText(OutlinedButton, 'Повторить').first;
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Финансовый аудит').last);
    await tester.pumpAndSettle();
    await tester.tap(_buttonFinder('Обновить'));
    await tester.pumpAndSettle();
    await tester
        .ensureVisible(find.widgetWithText(OutlinedButton, 'Экспорт CSV'));
    await tester.tap(find.widgetWithText(OutlinedButton, 'Экспорт CSV'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CSV готов'), findsOneWidget);
    expect(copiedCsv, contains('Валюта'));
    expect(api.calls, contains('GET /admin/finance-dashboard'));

    await tester.tap(find.text('Заказы').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Таймлайн').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Таймлайн заказа'), findsOneWidget);
    await tester.tap(find.text('Закрыть'));
    await tester.pumpAndSettle();
    await tester.tap(find
        .byWidgetPredicate((widget) => widget is PopupMenuButton<String>)
        .first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('COMPLETED').last);
    await tester.pumpAndSettle();

    expect(api.calls, contains('GET /admin/people'));
    expect(api.calls, contains('PATCH /admin/people/user-1'));
    expect(api.calls, contains('PATCH /admin/people/user-driver/driver'));
    expect(api.calls, contains('POST /admin/drivers/driver-1/fuel-bonus'));
    expect(api.calls, contains('POST /admin/cities'));
    expect(api.calls, contains('PATCH /admin/cities/city-1'));
    expect(api.calls, contains('POST /admin/tariffs/city'));
    expect(api.calls, contains('POST /admin/topups/topup-1/approve'));
    expect(api.calls, contains('POST /admin/payouts/payout-1/approve'));
    expect(api.calls, contains('POST /admin/notifications/campaign-2/send'));
    expect(api.calls, contains('POST /admin/notifications/jobs/job-1/requeue'));
    expect(api.calls, contains('PATCH /admin/orders/order-1'));
  });
  testWidgets(
      'tariffs show live commission settings and edit the selected band',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 2100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api.extraSettings = [
      {'key': 'orderCommissionPercent', 'value': '12'},
      {'key': 'referralCommissionPercent', 'value': '25'},
      {
        'key': 'intercityCommissionByDistanceKm',
        'value': '[{"fromKm":0,"toKm":200,"fee":500}]',
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: AdminTariffsPage()));
    await tester.pumpAndSettle();
    expect(find.text('Город, доставка и грузовые · 12% от цены'), findsOneWidget);
    expect(find.textContaining('Реферальное начисление · 25%'), findsOneWidget);
    final band =
        find.widgetWithText(ListTile, 'От 0 до 200 км · 500 ₸ за место');
    await tester.ensureVisible(band);
    await tester
        .tap(find.descendant(of: band, matching: find.byType(IconButton)));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextFormField)),
        '650');
    await tester.tap(find.widgetWithText(FilledButton, 'Сохранить'));
    await tester.pumpAndSettle();
    expect(api.lastSavedSetting, {
      'key': 'intercityCommissionByDistanceKm',
      'value': '[{"fromKm":0,"toKm":200,"fee":650}]',
    });
  });
}

class _FakeAdminApi implements AdminApi {
  final List<String> calls = [];
  Object? lastPatchData;
  Object? lastSavedSetting;
  List<Map<String, String>> extraSettings = [];
  Map<String, dynamic> _person(bool driver) => {
        'id': driver ? 'user-driver' : 'user-1',
        'name': driver ? 'Олег' : 'Пассажир',
        'phone': '+70000000003',
        'role': driver ? 'DRIVER' : 'PASSENGER',
        'cityId': 'city-1',
        'city': {'id': 'city-1', 'name': 'Алматы'},
        'createdAt': '2026-11-05T00:00:00Z',
        'blockedAt': null,
        'driverProfile': driver
            ? {
                'id': 'driver-1',
                'status': 'ACTIVE',
                'carModel': 'ГАЗ Газель',
                'carNumber': 'A123BC77',
                'acceptCityFixed': true,
                'acceptCityAuction': true,
                'acceptDelivery': true,
                'acceptIntercity': true,
                'acceptCargo': false,
                'priorityFlags': {'hasCheckers': false, 'hasBranding': false}
              }
            : null
      };

  @override
  Future<Response<dynamic>> delete(String path) async {
    calls.add('DELETE $path');
    return _response(path, {'ok': true});
  }

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? query}) async {
    calls.add('GET $path');
    if (path == '/admin/people') {
      return _response(path, {
        'items': [_person(query?['kind'] == 'driver')],
        'total': 1,
        'take': 30,
        'skip': 0
      });
    }
    if (path == '/admin/people-cities') return _response(path, []);
    if (path == '/admin/people/user-1' || path == '/admin/people/user-driver') {
      return _response(path, {
        'user': _person(path.endsWith('user-driver')),
        'wallet': null,
        'vehicles': [],
        'referrals': {'code': 'REF123', 'invited': 0, 'referrer': null},
        'permissions': {'finance': false, 'manageDrivers': true}
      });
    }
    if (path.startsWith('/admin/people/') &&
        (path.endsWith('/trips') ||
            path.endsWith('/referrals') ||
            path.endsWith('/transactions'))) {
      return _response(path, {'items': [], 'total': 0, 'take': 20, 'skip': 0});
    }
    if (path == '/admin/drivers/pending') {
      return _response(path, [
        {
          'id': 'driver-pending-1',
          'status': 'PENDING',
          'user': {'phone': '+70000000001'}
        }
      ]);
    }
    if (path == '/admin/users') {
      return _response(path, {
        'items': [
          {
            'id': 'user-1',
            'phone': '+70000000003',
            'name': 'Admin One',
            'role': 'ADMIN',
            'cityId': 'city-1',
            'city': {'id': 'city-1', 'name': 'Almaty'},
          }
        ],
        'total': 1,
        'take': 100,
        'skip': 0,
      });
    }
    if (path == '/admin/topups') {
      return _response(path, [
        {'id': 'topup-1', 'amount': 1000, 'status': 'PENDING'}
      ]);
    }
    if (path == '/admin/payouts') {
      return _response(path, [
        {'id': 'payout-1', 'amount': 500, 'status': 'PENDING'}
      ]);
    }
    if (path == '/admin/orders') {
      return _response(path, [
        {
          'id': 'order-1',
          'mode': 'CITY',
          'status': 'SEARCHING_DRIVER',
          'price': 2500
        }
      ]);
    }
    if (path == '/admin/dashboard/kpis') {
      return _response(path, {
        'notificationDispatchDegraded24h': false,
        'activeOrders': 4,
        'onlineDrivers': 12,
        'problemOrders': 1,
        'notificationDispatchQueued': 2,
        'notificationDispatchRunning': 1,
        'notificationDispatchFailed': 0,
        'notificationDispatchDone24h': 11,
        'notificationDispatchFailed24h': 1,
        'notificationDispatchSuccessRate24h': 91,
        'notificationDispatchRetries24h': 3,
        'notificationDispatchRetryDone24h': 2,
      });
    }
    if (path == '/admin/drivers/driver-1/priority') {
      return _response(path, 'priority-score-1');
    }
    if (path == '/admin/cities') {
      return _response(path, [
        {
          'id': 'city-1',
          'name': 'Almaty',
          'region': 'South',
          'lat': 43.2,
          'lng': 76.8
        }
      ]);
    }
    if (path == '/admin/tariffs/city') {
      return _response(path, [
        {
          'id': 'ct-1',
          'name': 'City Standard',
          'isActive': true,
          'city': {'name': 'Almaty'}
        }
      ]);
    }
    if (path == '/admin/tariffs/cargo') {
      return _response(path, [
        {'id': 'cg-1', 'name': 'Cargo Standard', 'isActive': true}
      ]);
    }
    if (path == '/admin/tariffs/delivery') {
      return _response(path, [
        {'id': 'dl-1', 'name': 'Delivery Standard', 'isActive': true}
      ]);
    }
    if (path == '/admin/settings') {
      return _response(path, [
        {'key': 'searchRadiusKm', 'value': '5'},
        ...extraSettings,
      ]);
    }
    if (path == '/admin/notifications') {
      return _response(path, [
        {'id': 'campaign-1', 'title': 'Sale', 'body': 'Today', 'isSent': false, 'audience': 'ALL'},
        {'id': 'campaign-2', 'title': 'New', 'body': 'Today', 'isSent': false, 'audience': 'ALL'},

      ]);
    }
    if (path == '/admin/notifications/jobs') {
      return _response(path, [
        {
          'id': 'job-1',
          'campaignId': 'campaign-1',
          'status': 'FAILED',
          'queuedAt': '2026-03-13T10:00:00Z',
        }
      ]);
    }
    if (path == '/admin/finance-dashboard') {
      return _response(path, {
        'range': {'from': '2026-11-04T19:00:00Z', 'to': '2026-11-05T19:00:00Z'},
        'groups': [],
        'trips': []
      });
    }
    if (path == '/admin/finance-entries' || path == '/admin/attention') {
      return _response(path, {'items': [], 'total': 0});
    }
    if (path == '/admin/wallet-transactions') {
      return _response(path, [
        {
          'type': 'TOPUP',
          'direction': 'IN',
          'amount': 1000,
          'balanceSource': 'CARD',
          'createdAt': '2026-03-13T10:00:00Z',
          'wallet': {
            'user': {'phone': '+70000000002'}
          }
        }
      ]);
    }
    if (path == '/admin/reports/wallet-transactions/csv') {
      return _response(path, {'csv': 'a,b\n1,2'});
    }
    if (path == '/admin/orders/order-1/events') {
      return _response(path, [
        {
          'fromStatus': 'SEARCHING_DRIVER',
          'toStatus': 'DRIVER_ASSIGNED',
          'createdAt': '2026-03-13T10:05:00Z',
          'source': 'SYSTEM',
        }
      ]);
    }
    throw UnimplementedError('Unhandled GET $path');
  }

  @override
  Future<Map<String, dynamic>> login(String phone, String password) async {
    calls.add('LOGIN');
    return {'role': 'ADMIN'};
  }

  @override
  Future<void> logout() async {
    calls.add('LOGOUT');
  }

  @override
  Future<Response<dynamic>> patch(String path, {data}) async {
    calls.add('PATCH $path');
    lastPatchData = data;
    return _response(path, {'ok': true});
  }

  @override
  Future<Response<dynamic>> post(String path, {data}) async {
    calls.add('POST $path');
    if (path == '/admin/settings') lastSavedSetting = data;
    if (path == '/admin/notifications/preview') return _response(path, {'users': 5, 'devices': 4});
    return _response(path, {'ok': true});
  }

  Response<dynamic> _response(String path, dynamic data) {
    return Response<dynamic>(
      requestOptions: RequestOptions(path: path),
      data: data,
      statusCode: 200,
    );
  }
}

Finder _buttonFinder(String label) {
  return find.byWidgetPredicate(
    (widget) =>
        widget is ButtonStyleButton &&
        widget.child is Text &&
        (widget.child as Text).data == label,
  );
}
