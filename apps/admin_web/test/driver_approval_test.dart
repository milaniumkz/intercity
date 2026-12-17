import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/core/api/admin_api_client.dart';
import 'package:intercity_admin/features/admin/screens/admin_people_page.dart';

class _ApprovalApi implements AdminApi {
  bool approved = false;
  bool manageDrivers = true;
  int approvals = 0;
  final driverQueries = <Map<String, dynamic>>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? query}) async {
    if (path == '/admin/people') driverQueries.add({...?query});
    if (path == '/admin/people' && query?['driverStatus'] == 'PENDING') {
      return Response(requestOptions: RequestOptions(path: path), data: {
        'items': [
          {
            'id': 'test-driver',
            'name': 'Водитель',
            'driverProfile': {'id': 'driver-profile', 'status': 'PENDING'}
          },
        ],
        'total': 1,
        'permissions': {'manageDrivers': true},
      });
    }
    if (path == '/admin/people/test-driver/documents') {
      return Response(requestOptions: RequestOptions(path: path), data: {
        'passportUrl': '/api/driver/docs/files/first',
        'driverLicenseUrl': '/api/driver/docs/files/second',
      });
    }
    if (path.startsWith('/driver/docs/files/')) {
      return Response(
          requestOptions: RequestOptions(path: path),
          data: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a/f0AAAAASUVORK5CYII=',
          ));
    }
    final data = path == '/admin/people/test-driver'
        ? {
            'user': {
              'name': 'Водитель',
              'role': 'DRIVER',
              'driverProfile': {
                'id': 'driver-profile',
                'status': approved ? 'ACTIVE' : 'PENDING',
                'manuallyApprovedAt': approved ? '2026-12-08T09:00:00Z' : null,
              },
            },
            'permissions': {'manageDrivers': manageDrivers},
          }
        : {'items': [], 'total': 0};
    return Response(requestOptions: RequestOptions(path: path), data: data);
  }

  @override
  Future<Response<dynamic>> post(String path, {dynamic data}) async {
    expect(path, '/admin/drivers/driver-profile/approve');
    expect(data, isEmpty);
    approvals++;
    approved = true;
    return Response(requestOptions: RequestOptions(path: path));
  }
}

void main() {
  testWidgets('approval submits once and refreshes status without a dialog',
      (tester) async {
    final api = _ApprovalApi();
    AdminApiClient.debugOverride(api);
    addTearDown(() => AdminApiClient.debugOverride(null));
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        const MaterialApp(home: AdminPersonPage(userId: 'test-driver')));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Одобрить'));
    await tester.pumpAndSettle();

    expect(api.approvals, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Одобрен вручную'), findsOneWidget);
    expect(find.text('Водитель одобрен'), findsOneWidget);
    expect(find.text('Одобрить'), findsNothing);
  });

  testWidgets('queue opens documents in full screen with zoom and switching',
      (tester) async {
    AdminApiClient.debugOverride(_ApprovalApi());
    addTearDown(() => AdminApiClient.debugOverride(null));
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: AdminPeoplePage(drivers: true, reviewOnly: true),
    ));
    await tester.pumpAndSettle();
    final open = find.widgetWithText(OutlinedButton, 'Документы');
    await tester.tap(open);
    await tester.pumpAndSettle();
    final viewer = find.byType(InteractiveViewer);
    expect(viewer, findsOneWidget);
    await tester.tap(find.byTooltip('Увеличить'));
    await tester.pump();
    expect(
        tester
            .widget<InteractiveViewer>(viewer)
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        greaterThan(1));
    await tester
        .tap(find.widgetWithText(ChoiceChip, 'Водительское удостоверение'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<InteractiveViewer>(viewer)
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        1);
  });

  testWidgets('driver review filters default to waiting and query each status',
      (tester) async {
    final api = _ApprovalApi();
    AdminApiClient.debugOverride(api);
    addTearDown(() => AdminApiClient.debugOverride(null));
    await tester.pumpWidget(const MaterialApp(
      home: AdminPeoplePage(drivers: true, reviewOnly: true),
    ));
    await tester.pumpAndSettle();
    expect(api.driverQueries.last['driverStatus'], 'PENDING');
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Ожидающие'))
            .selected,
        isTrue);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Одобренные'));
    await tester.pumpAndSettle();
    expect(api.driverQueries.last['approved'], 'true');
    expect(api.driverQueries.last.containsKey('driverStatus'), isFalse);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Отклонённые'));
    await tester.pumpAndSettle();
    expect(api.driverQueries.last['driverStatus'], 'REJECTED');
    expect(api.driverQueries.last.containsKey('approved'), isFalse);
  });

  testWidgets('view-only admins have no approval button', (tester) async {
    final api = _ApprovalApi()..manageDrivers = false;
    AdminApiClient.debugOverride(api);
    addTearDown(() => AdminApiClient.debugOverride(null));
    await tester.pumpWidget(
        const MaterialApp(home: AdminPersonPage(userId: 'test-driver')));
    await tester.pumpAndSettle();
    expect(find.text('Одобрить'), findsNothing);
    expect(api.approvals, 0);
  });
}
