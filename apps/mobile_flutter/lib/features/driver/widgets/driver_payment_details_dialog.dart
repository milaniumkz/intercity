import 'package:flutter/material.dart';
import '../../../core/api/api_client.dart';
import '../../../core/utils/error_message_ru.dart';

Future<void> showDriverPaymentDetails(BuildContext context, ApiClient api) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DriverPaymentDetailsDialog(api: api),
  );
}

class _DriverPaymentDetailsDialog extends StatefulWidget {
  const _DriverPaymentDetailsDialog({required this.api});
  final ApiClient api;

  @override
  State<_DriverPaymentDetailsDialog> createState() =>
      _DriverPaymentDetailsDialogState();
}

class _DriverPaymentDetailsDialogState
    extends State<_DriverPaymentDetailsDialog> {
  static const _kazakhstanFields = {
    'kaspiPhone': 'Номер телефона Kaspi',
    'halykPhone': 'Номер телефона Halyk',
    'kaspiPayUrl': 'Ссылка Kaspi Pay',
  };
  static const _russiaFields = {
    'tbankPhone': 'Номер телефона Т-Банка',
    'sberPhone': 'Номер телефона Сбера',
    'vtbPhone': 'Номер телефона ВТБ',
  };
  final _fields = {
    for (final key in [..._kazakhstanFields.keys, ..._russiaFields.keys])
      key: TextEditingController(),
  };
  Map<String, String> _visibleFields = _kazakhstanFields;
  bool _working = true;
  bool _loaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _working = true);
    try {
      final response = await widget.api.get('/driver/profile/payment-details');
      if (!mounted) return;
      final data = response.data as Map;
      for (final field in _fields.entries) {
        field.value.text = '${data[field.key] ?? ''}';
      }
      setState(() {
        _visibleFields =
            switch (data['countryCode']?.toString().toUpperCase()) {
          'RU' => _russiaFields,
          'KZ' => _kazakhstanFields,
          _ => {..._kazakhstanFields, ..._russiaFields},
        };
        _loaded = true;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = errorMessageRu(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _save() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await widget.api.post('/driver/profile/payment-details', data: {
        for (final key in _visibleFields.keys) key: _fields[key]!.text.trim(),
      });
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = errorMessageRu(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Реквизиты для оплаты поездок'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_working) const LinearProgressIndicator(),
            if (_loaded) ...[
              const Text(
                  'Реквизиты видит пассажир после назначения на поездку.'),
              for (final field in _visibleFields.entries)
                TextField(
                  controller: _fields[field.key],
                  enabled: !_working,
                  keyboardType: field.key == 'kaspiPayUrl'
                      ? TextInputType.url
                      : TextInputType.phone,
                  decoration: InputDecoration(labelText: field.value),
                ),
            ],
            if (_error != null)
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: _working ? null : () => Navigator.of(context).pop(),
              child: const Text('Закрыть')),
          FilledButton(
            onPressed: _working
                ? null
                : _loaded
                    ? _save
                    : _load,
            child: Text(_loaded ? 'Сохранить' : 'Повторить'),
          ),
        ],
      );
}
