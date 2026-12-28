import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../api/api_client.dart';

class VtbSandboxCheckout {
  static Future<Map<String, dynamic>> instructions(ApiClient api) async {
    final response = await api.get('/wallet/vtb/sandbox');
    return Map<String, dynamic>.from(response.data as Map);
  }

  static Future<Map<String, dynamic>> check(ApiClient api, String id) async {
    final response = await api.post('/wallet/vtb/sandbox/payments/$id/check');
    return Map<String, dynamic>.from(response.data as Map);
  }

  static Future<bool> openBank(BuildContext context, String value) async {
    final url = Uri.tryParse(value);
    if (!context.mounted || url == null || url.scheme != 'https' ||
        !const {'vtbkz.rbsuat.com', 'payment.vtb.kz'}.contains(url.host) ||
        url.port != 443 || url.userInfo.isNotEmpty || !url.path.startsWith('/payment/')) {
      return false;
    }
    // Hosted bank checkout must not be embedded in an iframe (3DS/frame policies).
    return launchUrl(url, mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_self');
  }

  static Future<Map<String, dynamic>> pay(BuildContext context, ApiClient api,
      {required double amount, required String purpose,
      Future<bool> Function(BuildContext, String)? opener}) async {
    final info = await instructions(api);
    if (info['eligible'] != true || info['available'] != true) {
      throw Exception((info['message'] ?? 'Оплата ВТБ в рублях пока недоступна').toString());
    }
    // Older responses may omit the mode. Only an explicit LIVE response can
    // start a production payment, and the created operation must match.
    final mode = info['paymentMode'] ?? 'TEST';
    final live = mode == 'LIVE';
    if (mode != 'TEST' && !live) {
      throw const FormatException('Некорректный режим оплаты ВТБ');
    }
    final response = await api.post('/wallet/vtb/sandbox/payments', data: {
      'amount': amount, 'currency': 'RUB', 'purpose': purpose, if (live) 'paymentMode': mode,
      'requestKey': DateTime.now().microsecondsSinceEpoch.toString(),
    });
    final data = Map<String, dynamic>.from(response.data as Map);
    final id = data['id']?.toString() ?? '';
    if (id.isEmpty || data['currency'] != 'RUB' ||
        data['paymentMode'] != mode || data['creditsWallet'] is! bool ||
        data['purpose'] != purpose || (purpose != 'TOPUP' && data['creditsWallet'] == true)) {
      throw const FormatException('Некорректный ответ оплаты ВТБ');
    }
    if (data['bankCurrency'] != 'KZT' || data['conversionRate'] != 7 ||
        data['bankAmount'] is! num) {
      throw const FormatException('Не подтверждён курс оплаты ВТБ');
    }
    final url = (data['paymentUrl'] ?? '').toString();
    if (url.isEmpty || !context.mounted) return {...data, 'bankOpened': false};
    final bankUri = Uri.tryParse(url);
    if (bankUri?.host != (live ? 'payment.vtb.kz' : 'vtbkz.rbsuat.com')) {
      throw const FormatException('Адрес ВТБ не соответствует режиму оплаты');
    }
    final appAmount = (data['amount'] as num).toStringAsFixed(2);
    final bankAmount = (data['bankAmount'] as num).toStringAsFixed(2);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(live ? 'Пополнение через ВТБ' : 'Тестовая оплата ВТБ'),
        content: Text('Сумма в приложении: $appAmount ₽\nВ банке: $bankAmount ₸\n'
            'Курс приложения: 1 ₽ = 7 ₸.\nСумма списания с рублёвой карты зависит от курса её банка.\n'
            '${data['creditsWallet'] == true ? 'После подтверждения банком на баланс поступит $appAmount ₽.${live ? '' : ' ВТБ: тестовый контур.'}' : 'Эта тестовая операция не зачисляет деньги на баланс и не оплачивает реальную поездку.'}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Перейти в ВТБ')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) {
      return {...data, 'bankOpened': false, 'message': 'Переход к оплате отменён. Баланс не изменён.'};
    }
    final opened = await (opener ?? openBank)(context, url);
    if (!opened) return {...data, 'bankOpened': false, 'message': 'Не удалось открыть ВТБ. Повторно оплачивать не нужно: проверьте созданную операцию.'};
    return {...(await check(api, id)), 'bankOpened': true};
  }

  static String message(Map<String, dynamic> data) {
    switch (data['status']) {
      case 'SUCCEEDED':
        if (data['creditsWallet'] == true && data['creditedAt'] != null) {
          final amount = (data['amount'] as num).toStringAsFixed(2);
          return data['paymentMode'] == 'LIVE'
              ? '$amount ₽ зачислено на баланс через ВТБ.'
              : '$amount ₽ зачислено на баланс. ВТБ · тестовый контур.';
        }
        if (data['creditsWallet'] == true) {
          return 'Оплата ВТБ подтверждена. Ожидаем зачисление: повторите проверку, повторно платить не нужно.';
        }
        return 'Тестовая оплата ВТБ подтверждена. Настоящий баланс не изменён; реальная поездка не оплачена.';
      case 'FAILED':
      case 'CANCELLED':
        return 'Оплата ВТБ отклонена или отменена. Баланс не изменён.';
      default:
        return (data['message'] ?? 'Ожидаем подтверждение оплаты ВТБ. Баланс пополнится после подтверждения банка.').toString();
    }
  }
}
