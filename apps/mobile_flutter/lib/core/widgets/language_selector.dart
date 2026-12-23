import 'package:flutter/material.dart';

import '../utils/localization_service.dart';

class LanguageSelector extends StatelessWidget {
  const LanguageSelector({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppLanguage>(
      valueListenable: LocalizationService.notifier,
      builder: (context, language, _) => SegmentedButton<AppLanguage>(
        segments: const [
          ButtonSegment(value: AppLanguage.russian, label: Text('Русский')),
          ButtonSegment(value: AppLanguage.kazakh, label: Text('Қазақша')),
        ],
        selected: {language},
        onSelectionChanged: (values) =>
            LocalizationService.setLanguage(values.single),
      ),
    );
  }
}
