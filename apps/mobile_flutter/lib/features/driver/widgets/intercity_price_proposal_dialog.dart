import 'package:flutter/material.dart';
import 'route_departure_field.dart';
import '../../../core/utils/error_message_ru.dart';
import '../../../core/utils/location_display.dart';
import 'intercity_request_card.dart';

Future<DateTime?> pickIntercityDepartureTime(
  BuildContext context,
  Map<String, dynamic> request,
  DateTime? departureAt,
) async {
  final original = DateTime.tryParse('${request['date']}');
  if (original == null) return null;
  final offset = Duration(
      minutes: (request['departureOffsetMinutes'] as num?)?.toInt() ?? 300);
  final localDate = original.toUtc().add(offset);
  final current = (departureAt ?? original).toUtc().add(offset);
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: current.hour, minute: current.minute),
  );
  if (time == null) return null;
  return DateTime.utc(localDate.year, localDate.month, localDate.day, time.hour,
          time.minute)
      .subtract(offset);
}

class IntercityPriceProposalDialog extends StatefulWidget {
  const IntercityPriceProposalDialog(
      {super.key, required this.request, required this.onSubmit, this.onGuardAction});
  final Map<String, dynamic> request;
  final Future<void> Function(double price, DateTime? departureAt) onSubmit;
  final ValueChanged<DriverOrderGuard>? onGuardAction;
  @override
  State<IntercityPriceProposalDialog> createState() =>
      _IntercityPriceProposalDialogState();
}

class _IntercityPriceProposalDialogState
    extends State<IntercityPriceProposalDialog> {
  late final _price = TextEditingController(text: _initialPrice());

  String _initialPrice() {
    final value = (widget.request['myOffer'] as Map?)?['price'] ??
        widget.request['price'];
    final text = value?.toString().trim() ?? '';
    final amount = double.tryParse(text.replaceAll(',', '.'));
    return amount != null && amount.isFinite && amount > 0 ? text : '';
  }

  bool _saving = false;
  String _error = '';
  DriverOrderGuard? _guard;
  DateTime? _departureAt;
  bool get _isIntercity => widget.request['requestType'] == 'INTERCITY';
  int get _departureOffset =>
      (widget.request['departureOffsetMinutes'] as num?)?.toInt() ?? 300;

  Future<void> _pickDepartureTime() async {
    final proposed =
        await pickIntercityDepartureTime(context, widget.request, _departureAt);
    if (!mounted || proposed == null) return;
    setState(() {
      _departureAt = proposed;
      _error = '';
    });
  }

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final price = double.tryParse(_price.text.trim().replaceAll(',', '.'));
    if (price == null || !price.isFinite || price <= 0) {
      setState(() => _error = 'Укажите цену больше нуля');
      return;
    }
    if (_departureAt case final time? when !time.isAfter(DateTime.now())) {
      setState(() => _error = 'Выберите будущее время отправления');
      return;
    }
    setState(() {
      _saving = true;
      _error = '';
      _guard = null;
    });
    try {
      await widget.onSubmit(price, _departureAt);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = errorMessageRu(error);
          _guard = driverOrderGuard(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(
            _isIntercity ? 'Предложить условия поездки' : 'Предложить цену'),
        content: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text(
                  '${widget.request['requestType']}'.startsWith('DELIVERY')
                      ? '${formatLocationDisplay(widget.request, isFrom: true)} → ${formatLocationDisplay(widget.request, isFrom: false)}'
                      : '${widget.request['fromCity']} → ${widget.request['toCity']}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(_isIntercity
                  ? 'Пассажир хочет выехать: ${formatRouteDeparture(DateTime.tryParse('${widget.request['date']}'), offsetMinutes: _departureOffset)}'
                  : intercityDepartureLabel(widget.request['date'])),
              Text('${widget.request['requestType']}'.startsWith('DELIVERY')
                  ? '${widget.request['itemDescription'] ?? 'Груз'}${widget.request['itemWeightKg'] == null ? '' : ' · ${widget.request['itemWeightKg']} кг'} · ${intercityCurrencyLabel(widget.request)}'
                  : '${widget.request['seats'] ?? 1} мест(а) · ${intercityCurrencyLabel(widget.request)}'),
              const SizedBox(height: 16),
              TextField(
                  controller: _price,
                  readOnly: widget.request['noBargain'] == true,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText:
                          'Цена, ${intercityCurrencyLabel(widget.request)}')),
              if (_isIntercity) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: _saving ? null : _pickDepartureTime,
                  icon: const Icon(Icons.schedule),
                  label: Text(_departureAt == null
                      ? 'Предложить время'
                      : formatRouteDeparture(_departureAt,
                          offsetMinutes: _departureOffset)),
                ),
                if (_departureAt != null)
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => setState(() => _departureAt = null),
                    child: const Text('Оставить время пассажира'),
                  ),
              ],
              if (_error.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error))),
            ])),
        actions: [
          if (widget.onGuardAction != null &&
              driverOrderGuardActionLabel(_guard) != null)
            TextButton(
              onPressed: _saving ? null : () {
                final guard = _guard!;
                Navigator.pop(context);
                widget.onGuardAction!(guard);
              },
              child: Text(driverOrderGuardActionLabel(_guard)!),
            ),
          TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: _saving ? null : _submit,
              child: Text(_saving ? 'Отправляем…' : 'Отправить предложение'))
        ],
      );
}
