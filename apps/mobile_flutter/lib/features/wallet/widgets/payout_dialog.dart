import 'package:flutter/material.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/driver_fio.dart';
import '../../../core/utils/error_message_ru.dart';

const kaspiPayoutHours =
    'Вывод обрабатывается с 09:00 до 22:00 по времени Астаны.';

Future<bool> showPayoutDialog(
  BuildContext context, {
  required ApiClient api,
  required bool kaspi,
  String currency = 'KZT',
  String source = 'MONEY',
  String initialAmount = '',
}) async {
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _PayoutDialog(
          api: api,
          kaspi: kaspi,
          currency: currency,
          source: source,
          initialAmount: initialAmount,
        ),
      ) ??
      false;
}

class _PayoutDialog extends StatefulWidget {
  const _PayoutDialog({
    required this.api,
    required this.kaspi,
    required this.currency,
    required this.source,
    required this.initialAmount,
  });

  final ApiClient api;
  final bool kaspi;
  final String currency;
  final String source;
  final String initialAmount;

  @override
  State<_PayoutDialog> createState() => _PayoutDialogState();
}

class _PayoutDialogState extends State<_PayoutDialog> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: widget.initialAmount);
  final _number = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  String? _message;
  bool _done = false;

  bool get _useProfileName => widget.kaspi && widget.source == 'MONEY';

  @override
  void dispose() {
    _amount.dispose();
    _number.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final response = await widget.api.post('/wallet/payout-request', data: {
        'amount': double.parse(_amount.text.replaceAll(',', '.')),
        'currency': widget.currency,
        'source': widget.source,
        if (widget.kaspi) ...{
          'kaspiPhone': _number.text.trim(),
          if (!_useProfileName) 'recipientName': _name.text.trim(),
        } else
          'cardNumber': _number.text.trim(),
      });
      if (mounted) {
        setState(() {
          _done = true;
          _message = '${response.data['message'] ?? 'Заявка на вывод создана'}';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _message = errorMessageRu(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy && !_done,
        child: AlertDialog(
          title: Text(widget.kaspi ? 'Вывод через Kaspi' : 'Вывод на карту'),
          content: SingleChildScrollView(
            child: _done
                ? Text(_message!)
                : Form(
                    key: _form,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.kaspi) ...[
                          const Text(kaspiPayoutHours),
                          const Text(
                              'После вывода должно остаться минимум 100 ₸.'),
                        ],
                        TextFormField(
                          controller: _amount,
                          enabled: !_busy,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                              labelText: widget.currency == 'KZT'
                                  ? 'Сумма, тг'
                                  : 'Сумма, ₽'),
                          validator: (text) {
                            final amount = double.tryParse(
                                (text ?? '').replaceAll(',', '.'));
                            return amount == null ||
                                    !amount.isFinite ||
                                    amount <= 0
                                ? 'Введите сумму больше нуля'
                                : null;
                          },
                        ),
                        TextFormField(
                          controller: _number,
                          enabled: !_busy,
                          keyboardType: widget.kaspi
                              ? TextInputType.phone
                              : TextInputType.number,
                          decoration: InputDecoration(
                            labelText: widget.kaspi
                                ? 'Номер телефона Kaspi'
                                : 'Номер карты',
                          ),
                          validator: (value) {
                            final number = (value ?? '')
                                .replaceAll(RegExp(r'[+()\s-]'), '');
                            final valid = widget.kaspi
                                ? RegExp(r'^(?:[78])?\d{10}$').hasMatch(number)
                                : RegExp(r'^\d{12,19}$').hasMatch(number);
                            return valid ? null : 'Проверьте номер';
                          },
                        ),
                        if (_useProfileName)
                          const Text('ФИО получателя берётся из профиля.'),
                        if (widget.kaspi && !_useProfileName)
                          TextFormField(
                            controller: _name,
                            enabled: !_busy,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                                labelText: 'Фамилия, имя, отчество'),
                            validator: (value) => hasFullDriverFio(value ?? '')
                                ? null
                                : driverFioRequired,
                          ),
                        if (_message != null)
                          Text(_message!,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)),
                      ],
                    ),
                  ),
          ),
          actions: _done
              ? [
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Понятно'),
                  ),
                ]
              : [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Отмена'),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Text(_busy ? 'Отправляем…' : 'Создать заявку'),
                  ),
                ],
        ),
      );
}
