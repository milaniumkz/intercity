import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/features/referral/screens/referral_account_page.dart';
import 'package:intercity_mobile/features/referral/widgets/tax_status_panel.dart';

class TaxApi extends ApiClient {
  TaxApi({
    this.profile = const {'kind': 'SELF_EMPLOYED', 'status': 'VERIFIED'},
    this.isDriver = false,
    this.balance = '6240',
    this.paused = false,
    this.kaspi = false,
  });
  final Map<String, dynamic>? profile;
  final bool isDriver;
  final bool paused;
  final bool kaspi;
  final String balance;
  Map<String, dynamic>? payload;
  String? posted;
  @override
  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async =>
      Response(
        requestOptions: RequestOptions(path: path),
        data: path == '/app/runtime-settings'
            ? {'driverTaxIntegrationPaused': paused}
            : path == '/tax/me'
                ? {
                    'enabled': true,
                    'driverTaxIntegrationPaused': paused,
                    'profile': profile,
                    'isDriver': isDriver,
                    'referralBalance': balance,
                    'minPayout': '5000',
                    'income': [],
                    if (kaspi)
                      'paymentModes': {
                        'manualKaspiPayoutEnabled': true,
                        'legacyPayoutEnabled': false,
                      },
                  }
                : {
                    'refCode': 'TEST',
                    'refLink': 'https://example.test/#/ref/TEST',
                    'invitedCount': 0,
                  },
      );
  @override
  Future<Response<dynamic>> post(
    String path, {
    dynamic data,
    Options? options,
  }) async {
    posted = path;
    payload = Map<String, dynamic>.from(data);
    if (path == '/wallet/payout-request') {
      throw DioException(
        requestOptions: RequestOptions(path: path),
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: RequestOptions(path: path),
          statusCode: 400,
          data: {'message': 'Недостаточно средств'},
        ),
      );
    }
    return Response(
      requestOptions: RequestOptions(path: path),
      data: {'status': 'PENDING'},
    );
  }
}

void main() {
  testWidgets(
      'paused driver can request referral withdrawal without a tax profile',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: ReferralAccountPage(
            apiClient: TaxApi(isDriver: true, profile: null, paused: true))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вывести на карту'));
    await tester.tap(find.text('Вывести на карту'));
    await tester.pumpAndSettle();
    expect(find.text('Создать заявку'), findsOneWidget);
    expect(find.text('Ваш налоговый статус'), findsNothing);
  });
  testWidgets('paused driver tax shows information without status selection',
      (tester) async {
    final api = TaxApi(isDriver: true, paused: true);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListView(
                children: [TaxStatusPanel(apiClient: api, driver: true)]))));
    await tester.pumpAndSettle();
    expect(find.text('Налоги и чеки водителя'), findsOneWidget);
    expect(find.textContaining('удерживает только комиссию'), findsOneWidget);
    expect(find.text('Физическое лицо'), findsNothing);
    expect(find.text('Сохранить статус'), findsNothing);
    expect(api.payload, isNull);
  });
  testWidgets(
    'withdrawal uses only referral source and retains an actionable server error',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = TaxApi(profile: null);
      await tester.pumpWidget(
        MaterialApp(home: ReferralAccountPage(apiClient: api)),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Обычные бонусы и бонусы акций не доступны для вывода.'),
        findsOneWidget,
      );
      expect(find.text('Ваш налоговый статус'), findsNothing);
      expect(find.byType(TaxStatusPanel), findsNothing);
      await tester.tap(find.text('Вывести на карту'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Номер карты'),
        '4000000000000002',
      );
      await tester.tap(find.text('Создать заявку'));
      await tester.pumpAndSettle();
      expect(api.posted, '/wallet/payout-request');
      expect(api.payload?['source'], 'REFERRAL');
      expect(api.payload?['currency'], 'KZT');
      expect(api.payload?['amount'], 6240);
      expect(find.textContaining('Недостаточно'), findsOneWidget);
      expect(find.text('Создать заявку'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
      'Kaspi mode hides the card form and sends phone, full name and amount',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = TaxApi(kaspi: true);
    await tester
        .pumpWidget(MaterialApp(home: ReferralAccountPage(apiClient: api)));
    await tester.pumpAndSettle();
    expect(find.text('Вывести на карту'), findsNothing);
    await tester.tap(find.text('Вывести через Kaspi'));
    await tester.pumpAndSettle();
    expect(find.textContaining('09:00 до 22:00'), findsWidgets);
    expect(find.text('Номер карты'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Сумма, тг'), '5000');
    await tester.enterText(
        find.widgetWithText(TextField, 'Номер телефона Kaspi'), '+77001234567');
    await tester.enterText(
        find.widgetWithText(TextField, 'Фамилия, имя, отчество'),
        'Иванов Иван Иванович');
    await tester.tap(find.text('Создать заявку'));
    await tester.pumpAndSettle();
    expect(api.payload, {
      'source': 'REFERRAL',
      'currency': 'KZT',
      'amount': 5000,
      'kaspiPhone': '+77001234567',
      'recipientName': 'Иванов Иван Иванович',
    });
  });
  testWidgets(
    'passenger with rejected legacy status sees no registration or verification',
    (tester) async {
      final api = TaxApi(profile: {'kind': 'IE', 'status': 'REJECTED'});
      await tester.pumpWidget(
        MaterialApp(home: ReferralAccountPage(apiClient: api)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TaxStatusPanel), findsNothing);
      expect(find.text('Индивидуальный предприниматель'), findsNothing);
      await tester.tap(find.text('Вывести на карту'));
      await tester.pumpAndSettle();
      expect(find.text('Создать заявку'), findsOneWidget);
    },
  );
  testWidgets('passenger withdrawal remains disabled below 5000', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ReferralAccountPage(
          apiClient: TaxApi(profile: null, balance: '4999'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Вывести на карту'));
    await tester.pumpAndSettle();
    expect(find.text('Создать заявку'), findsNothing);
  });
  testWidgets(
    'individual driver saves without IIN, activities or tax approval',
    (tester) async {
      final api = TaxApi(isDriver: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [TaxStatusPanel(apiClient: api, driver: true)],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Физическое лицо'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
          tester.element(find.text('Сохранить статус')),
          alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить статус'));
      await tester.pumpAndSettle();
      expect(api.payload?['kind'], 'INDIVIDUAL');
      expect(api.payload?.containsKey('iin'), false);
      expect(api.payload?.containsKey('activities'), false);
      expect(
        find.text('Физическое лицо · статус сохранён без проверки'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'tax declaration requires explicit status and consent; no client exemptions can be submitted',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = TaxApi();
      var saved = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                TaxStatusPanel(
                  apiClient: api,
                  driver: true,
                  onSaved: () => saved++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
          tester.element(find.text('Сохранить статус')),
          alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить статус'));
      await tester.pumpAndSettle();
      expect(api.posted, isNull);
      await tester.ensureVisible(find.text('ИП'));
      await tester.tap(find.text('ИП'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '900101300010');
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
          tester.element(find.text('Сохранить статус')),
          alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить статус'));
      await tester.pumpAndSettle();
      expect(api.payload?['kind'], 'IE');
      expect(api.payload?['countryCode'], 'KZ');
      expect(api.payload?['consent'], true);
      expect(api.payload?['activities'], ['49320', '82990']);
      expect(api.payload?.containsKey('exemptions'), false);
      expect(saved, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
