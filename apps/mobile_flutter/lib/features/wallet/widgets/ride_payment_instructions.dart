import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/services/kaspi_app.dart';

class RidePaymentInstructions extends StatelessWidget {
  const RidePaymentInstructions({super.key, required this.trip});
  final Map<String, dynamic>? trip;

  @override
  Widget build(BuildContext context) {
    final data = trip;
    if (data == null ||
        ![
          'ACCEPTED',
          'DRIVER_ASSIGNED',
          'DRIVER_EN_ROUTE',
          'DRIVER_ARRIVED',
          'IN_PROGRESS'
        ].contains(data['status'])) {
      return const SizedBox.shrink();
    }
    final payment = data['directPayment'];
    final bonus = (data['bonusUsedAmount'] as num?) ?? 0;
    final total = (data['paymentFare'] as num?) ?? (data['price'] as num?) ?? 0;
    final remaining = (total - bonus).clamp(0, total);
    final currency = data['currency'] == 'RUB' ? '₽' : '₸';
    final split = data['paymentMethod'] == 'CASH_BONUS';
    if (payment is! Map && !split) return const SizedBox.shrink();
    final bank = payment is Map ? payment['bank']?.toString() : null;
    final phone = payment is Map ? payment['phone']?.toString() : null;
    final url = payment is Map ? Uri.tryParse('${payment['url'] ?? ''}') : null;
    final canOpen = url?.scheme == 'https' &&
        ['pay.kaspi.kz', 'kaspi.kz'].contains(url?.host);
    final copyOpensKaspi = bank == 'Kaspi' && !canOpen;
    final title = split
        ? 'Бонусами: ${_money(bonus)} $currency · Наличными: ${_money(remaining)} $currency'
        : 'Перевод водителю через $bank · ${_money(total)} $currency';
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (phone != null || canOpen)
              Wrap(
                spacing: 8,
                children: [
                  if (phone != null)
                    Tooltip(
                      message: copyOpensKaspi
                          ? 'Скопировать номер и открыть Kaspi'
                          : 'Скопировать номер',
                      child: TextButton.icon(
                        onPressed: () => _copyPhone(context, phone,
                            openKaspi: copyOpensKaspi),
                        icon: const Icon(Icons.copy, size: 16),
                        label: Text(phone),
                      ),
                    ),
                  if (canOpen)
                    FilledButton(
                      onPressed: () async {
                        final opened = await launchUrl(url!,
                            mode: LaunchMode.externalApplication);
                        if (!opened && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text('Не удалось открыть Kaspi Pay')),
                          );
                        }
                      },
                      child: const Text('Перейти к оплате'),
                    ),
                ],
              )
            else if (!split)
              const Text('Уточните способ оплаты у водителя.'),
          ],
        ),
      ),
    );
  }

  Future<void> _copyPhone(BuildContext context, String phone,
      {required bool openKaspi}) async {
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: phone));
      if (openKaspi && await openKaspiApp()) return;
      message = openKaspi
          ? 'Номер скопирован. Откройте Kaspi вручную.'
          : 'Номер скопирован';
    } on PlatformException {
      message = 'Не удалось скопировать номер';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  String _money(num amount) => amount == amount.roundToDouble()
      ? amount.toStringAsFixed(0)
      : amount.toStringAsFixed(2);
}
