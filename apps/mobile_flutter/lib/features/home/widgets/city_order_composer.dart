import '../../../core/services/app_ui_settings.dart';
import 'dart:math' as math;
import 'package:intercity_shared/intercity_shared.dart';
import 'package:flutter/material.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/utils/request_flow_utils.dart';

/// One booking surface: the map stays visible and the submit button stays pinned.
class CityOrderComposer extends StatelessWidget {
  const CityOrderComposer(
      {super.key,
      required this.map,
      required this.fromController,
      required this.toController,
      required this.commentController,
      required this.isFrom,
      required this.onFieldSelected,
      required this.onAddressChanged,
      required this.onAddressSubmitted,
      required this.suggestions,
      required this.onSuggestionSelected,
      required this.searching,
      required this.paymentMethod,
      required this.onPaymentSelected,
      required this.cardAvailable,
      this.showOnlineCards = true,
      this.allowBonus = true,
      this.allowFullBonus = true,
      required this.currency,
      required this.price,
      required this.routeMeta,
      required this.busy,
      required this.calculating,
      required this.canOrder,
      required this.onOrder,
      required this.message,
      required this.onRetry,
      required this.commentExpanded,
      required this.onCommentToggle,
      this.cardPanel,
      this.auctionPriceController,
      this.minimumPriceHint,
      this.onAuctionPriceChanged,
      this.noBargain = false,
      this.onNoBargainChanged,
      this.onClearAddress,
      this.onBack});
  final TextEditingController? auctionPriceController;
  final String? minimumPriceHint;
  final ValueChanged<String>? onAuctionPriceChanged;
  final bool noBargain;
  final ValueChanged<bool>? onNoBargainChanged;
  final Widget map;
  final TextEditingController fromController, toController, commentController;
  final bool isFrom,
      searching,
      busy,
      calculating,
      canOrder,
      cardAvailable,
      commentExpanded;
  final bool showOnlineCards, allowBonus, allowFullBonus;
  final VoidCallback onCommentToggle;
  final void Function(bool) onFieldSelected;
  final void Function(String, bool) onAddressChanged;
  final void Function(bool) onAddressSubmitted;
  final List<Map<String, dynamic>> suggestions;
  final void Function(Map<String, dynamic>) onSuggestionSelected;
  final String paymentMethod, currency, routeMeta, message;
  final String? price;
  final ValueChanged<String> onPaymentSelected;
  final VoidCallback onOrder, onRetry;
  final VoidCallback? onBack;
  final void Function(bool isFrom)? onClearAddress;
  final Widget? cardPanel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return LayoutBuilder(builder: (context, constraints) {
      final available = math.max(0.0, constraints.maxHeight - 72);
      return Column(children: [
        Expanded(
            child: Stack(children: [
          Positioned.fill(child: map),
          Positioned(
              top: 10,
              left: 12,
              right: 12,
              child: Row(children: [
                if (onBack != null) ...[
                  _mapButton(context, Icons.arrow_back_rounded,
                      'К выбору режима', onBack!),
                  const SizedBox(width: 8),
                ],
                IgnorePointer(
                    child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                            color: theme.colorScheme.surface
                                .withValues(alpha: .95),
                            borderRadius: BorderRadius.circular(16)),
                        child: const Text('Заказ поездки',
                            style: TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 16)))),
              ])),
          Positioned(
              bottom: 8,
              left: 12,
              right: 12,
              child: Center(
                  child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                          color:
                              theme.colorScheme.surface.withValues(alpha: .96),
                          borderRadius: BorderRadius.circular(14)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        for (final field in [true, false])
                          Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 2),
                              child: ChoiceChip(
                                  key: ValueKey(
                                      field ? 'city-map-from' : 'city-map-to'),
                                  label: Text(field ? 'Откуда' : 'Куда'),
                                  avatar: Icon(
                                      field
                                          ? Icons.trip_origin_rounded
                                          : Icons.location_on_rounded,
                                      size: 16),
                                  selected: isFrom == field,
                                  onSelected: busy
                                      ? null
                                      : (_) {
                                          FocusManager.instance.primaryFocus
                                              ?.unfocus();
                                          onFieldSelected(field);
                                        },
                                  visualDensity: VisualDensity.compact,
                                  showCheckmark: false)),
                      ])))),
        ])),
        ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight:
                    math.min(430.0, available * (keyboard ? 0.70 : 0.72))),
            child: Material(
                color: theme.colorScheme.surface,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                child: SingleChildScrollView(
                    key: const ValueKey('city-order-controls'),
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _address(context, true),
                          const SizedBox(height: 6),
                          _address(context, false),
                          if (searching)
                            const Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: LinearProgressIndicator(minHeight: 2)),
                          if (suggestions.isNotEmpty)
                            ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxHeight: 150),
                                child: ListView.builder(
                                    shrinkWrap: true,
                                    itemCount: suggestions.length,
                                    itemBuilder: (context, index) {
                                      final item = suggestions[index];
                                      return ListTile(
                                          key: ValueKey(
                                              'city-suggestion-$index'),
                                          dense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 4),
                                          leading: const Icon(
                                              Icons.location_on_outlined,
                                              size: 20,
                                              color: AppTheme.primaryColor),
                                          title: Text(
                                              '${item['displayName'] ?? ''}',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis),
                                          onTap: busy
                                              ? null
                                              : () {
                                                  FocusManager
                                                      .instance.primaryFocus
                                                      ?.unfocus();
                                                  onSuggestionSelected(item);
                                                });
                                    })),
                          if (auctionPriceController != null) ...[
                            const SizedBox(height: 8),
                            TextField(
                              key: const ValueKey('taxi-passenger-price'),
                              controller: auctionPriceController,
                              enabled: !busy,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              onChanged: onAuctionPriceChanged,
                              decoration: InputDecoration(
                                labelText: 'Ваша цена',
                                helperText: minimumPriceHint,
                                suffixText:
                                    rideCurrencySymbol({'currency': currency}),
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          if (onNoBargainChanged != null)
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Без торга'),
                              value: noBargain,
                              onChanged: busy ? null : onNoBargainChanged,
                            ),
                          Row(children: [
                            const Expanded(
                                child: Text('Оплата',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700))),
                            TextButton.icon(
                                onPressed: busy ? null : onCommentToggle,
                                style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    minimumSize: const Size(0, 28)),
                                icon: const Icon(
                                    Icons.chat_bubble_outline_rounded,
                                    size: 14),
                                label: const Text('Комментарий',
                                    style: TextStyle(fontSize: 11)))
                          ]),
                          const SizedBox(height: 4),
                          PassengerPaymentRow(
                            methods: [
                              paymentMethodCash,
                              if (currency == 'KZT') ...[
                                paymentMethodKaspi,
                                paymentMethodHalyk,
                              ],
                            ],
                            paymentMethod: paymentMethod,
                            allowBonus: allowBonus,
                            fullBonus: allowFullBonus,
                            onSelected: busy ? null : onPaymentSelected,
                          ),
                          if (showOnlineCards)
                            TextButton.icon(
                              key: const ValueKey('city-payment-CARD'),
                              onPressed: busy
                                  ? null
                                  : () => onPaymentSelected(paymentMethodCard),
                              icon: Icon(cardAvailable
                                  ? Icons.credit_card
                                  : Icons.lock_outline),
                              label: const Text('Карта'),
                            ),
                          if (commentExpanded)
                            Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: TextField(
                                    key: const ValueKey('city-comment'),
                                    controller: commentController,
                                    maxLines: 2,
                                    maxLength: 500,
                                    decoration: const InputDecoration(
                                        hintText: 'Пожелания водителю',
                                        isDense: true))),
                          if (cardPanel != null) cardPanel!,
                          if (message.isNotEmpty)
                            Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Row(children: [
                                  Expanded(
                                      child: Text(message,
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: theme.colorScheme.error),
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis)),
                                  if (!busy && price == null)
                                    IconButton(
                                        onPressed: onRetry,
                                        tooltip: 'Повторить расчёт',
                                        icon:
                                            const Icon(Icons.refresh_rounded)),
                                ])),
                        ])))),
        Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            color: theme.colorScheme.surface,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (price != null && routeMeta.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(routeMeta,
                        style: TextStyle(
                            fontSize: 11,
                            color: theme.colorScheme.onSurfaceVariant))),
              SizedBox(
                  height: 48,
                  width: double.infinity,
                  child: FilledButton(
                      key: const ValueKey('city-order-submit'),
                      onPressed: canOrder && !busy ? onOrder : null,
                      style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.primaryColor,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16))),
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                                child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                        busy
                                            ? 'Отправляем…'
                                            : calculating
                                                ? 'Рассчитываем…'
                                                : appUiText('cityOrder'),
                                        style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800)))),
                            const SizedBox(width: 10),
                            if (busy || calculating)
                              const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                            else
                              Flexible(
                                  child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(price ?? 'Выберите адреса',
                                          style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w800)))),
                          ]))),
            ])),
      ]);
    });
  }

  Widget _address(BuildContext context, bool from) {
    final active = isFrom == from;
    final controller = from ? fromController : toController;
    return TextField(
        key: ValueKey(from ? 'city-address-from' : 'city-address-to'),
        controller: controller,
        enabled: !busy,
        onTap: () => onFieldSelected(from),
        onChanged: (v) => onAddressChanged(v, from),
        onSubmitted: (_) => onAddressSubmitted(from),
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        decoration: InputDecoration(
            labelText: from ? 'Откуда' : 'Куда',
            hintText: from ? 'Адрес подачи' : 'Адрес назначения',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) => value.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      tooltip: from
                          ? 'Очистить адрес подачи'
                          : 'Очистить адрес назначения',
                      onPressed: busy ? null : () {
                        onFieldSelected(from);
                        final clear = onClearAddress;
                        if (clear != null) {
                          clear(from);
                        } else {
                          controller.clear();
                          onAddressChanged('', from);
                        }
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
            prefixIcon: IconButton(
                tooltip: from
                    ? 'Выбрать подачу на карте'
                    : 'Выбрать назначение на карте',
                onPressed: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  onFieldSelected(from);
                },
                icon: Icon(
                    from
                        ? Icons.trip_origin_rounded
                        : Icons.location_on_rounded,
                    color: active
                        ? AppTheme.primaryColor
                        : Theme.of(context).colorScheme.onSurfaceVariant)),
            filled: true,
            fillColor: active
                ? AppTheme.primaryColor.withValues(alpha: .06)
                : Theme.of(context).colorScheme.surfaceContainerLow,
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                    color: active
                        ? AppTheme.primaryColor
                        : Theme.of(context)
                            .colorScheme
                            .outline
                            .withValues(alpha: .16))),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                    color: AppTheme.primaryColor, width: 1.5))));
  }

  Widget _mapButton(BuildContext context, IconData icon, String label,
          VoidCallback callback) =>
      Material(
          color: Theme.of(context).colorScheme.surface.withValues(alpha: .95),
          borderRadius: BorderRadius.circular(14),
          child: IconButton(
              tooltip: label, onPressed: callback, icon: Icon(icon, size: 20)));
}

class PassengerPaymentRow extends StatelessWidget {
  const PassengerPaymentRow({
    super.key,
    required this.methods,
    required this.paymentMethod,
    required this.onSelected,
    this.allowBonus,
    this.fullBonus = false,
  });

  final List<String> methods;
  final String paymentMethod;
  final ValueChanged<String>? onSelected;
  final bool? allowBonus;
  final bool fullBonus;

  @override
  Widget build(BuildContext context) {
    final bonusSelected = paymentMethod == paymentMethodBonus ||
        paymentMethod == paymentMethodCashBonus ||
        paymentMethod == 'BONUSES';
    return Row(
      children: [
        for (final method in methods)
          _tile(context, method,
              selected: paymentMethod == method ||
                  (bonusSelected && method == paymentMethodCash),
              onTap: onSelected == null ? null : () => onSelected!(method)),
        if (allowBonus != null)
          _tile(context, paymentMethodBonus,
              selected: bonusSelected,
              onTap: allowBonus == true && onSelected != null
                  ? () => onSelected!(bonusSelected
                      ? paymentMethodCash
                      : fullBonus
                          ? paymentMethodBonus
                          : paymentMethodCashBonus)
                  : null),
      ],
    );
  }

  Widget _tile(BuildContext context, String method,
      {required bool selected, required VoidCallback? onTap}) {
    final colors = Theme.of(context).colorScheme;
    final bonus = method == paymentMethodBonus;
    final label = switch (method) {
      paymentMethodCash => 'Наличные',
      paymentMethodKaspi => 'Kaspi',
      paymentMethodHalyk => 'Halyk',
      paymentMethodCardTransfer => 'Перевод',
      _ => 'Бонусы',
    };
    final asset = switch (method) {
      paymentMethodKaspi => 'assets/branding/kaspi.png',
      paymentMethodHalyk => 'assets/branding/halyk.png',
      _ => null,
    };
    final icon = bonus
        ? selected
            ? Icons.check_box_outlined
            : Icons.check_box_outline_blank
        : method == paymentMethodCash
            ? Icons.payments_outlined
            : Icons.credit_card_outlined;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Semantics(
          checked: bonus ? selected : null,
          selected: bonus ? null : selected,
          button: true,
          child: Material(
            color:
                selected ? colors.primaryContainer : colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              key: ValueKey('city-payment-$method'),
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: SizedBox(
                height: 48,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (asset != null)
                      Image.asset(asset,
                          width: 19, height: 19, excludeFromSemantics: true)
                    else
                      Icon(icon,
                          size: 19,
                          color: onTap == null
                              ? colors.outline
                              : colors.onSurface),
                    Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            color: onTap == null
                                ? colors.onSurfaceVariant
                                : colors.onSurface)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
