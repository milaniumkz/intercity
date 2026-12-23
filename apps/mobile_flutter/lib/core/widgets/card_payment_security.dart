import 'package:flutter/material.dart';

import '../utils/localization_service.dart';

class CardPaymentSecurity extends StatelessWidget {
  const CardPaymentSecurity({super.key});

  static const _marks = [
    ('visa', 'Visa', 52.0),
    ('mastercard', 'Mastercard', 46.0),
    ('visa-secure', 'Visa Secure', 43.0),
    ('mastercard-id-check', 'Mastercard Identity Check', 120.0),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (asset, label, width) in _marks)
              Container(
                height: 48,
                width: width + 12,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Image.asset(
                  'assets/branding/payment-$asset.png',
                  semanticLabel: label,
                  fit: BoxFit.contain,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          LocalizationService.translate(
            'При оплате или добавлении карты банк может запросить подтверждение через 3D Secure. Подтвердите операцию в приложении банка или в его защищённой форме.',
            'Картамен төлегенде немесе картаны қосқанда банк 3D Secure арқылы растауды сұрауы мүмкін. Операцияны банк қолданбасында немесе банктің қорғалған бетінде растаңыз.',
          ),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
