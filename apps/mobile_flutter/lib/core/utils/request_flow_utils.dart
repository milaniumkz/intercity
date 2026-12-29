import 'localization_service.dart';

const String requestTypeCargo = 'CARGO';
const String requestTypeCityFixed = 'CITY_FIXED';
const String requestTypeCityAuction = 'CITY_AUCTION';
const String requestTypeIntercity = 'INTERCITY';
const String requestTypeDeliveryCity = 'DELIVERY_CITY';
const String requestTypeDeliveryIntercity = 'DELIVERY_INTERCITY';
const String requestTypeDeliveryRf = 'DELIVERY_RF';

String freshPassengerBookingRoute(String? requestType) {
  final stage = switch (requestType) {
    requestTypeIntercity => 'intercity_start',
    requestTypeDeliveryCity => 'delivery_city',
    requestTypeDeliveryIntercity => 'delivery_intercity',
    requestTypeDeliveryRf => 'delivery_rf',
    requestTypeCargo => 'delivery_cargo',
    _ => 'auction',
  };
  return '/order/$stage?reset=${DateTime.now().millisecondsSinceEpoch}';
}

const String paymentMethodCard = 'CARD';
const String paymentMethodCash = 'CASH';
const String paymentMethodCardTransfer = 'CARD_TRANSFER';
const String paymentMethodBonus = 'BONUS';
const String paymentMethodCashBonus = 'CASH_BONUS';
const String paymentMethodKaspi = 'KASPI_TRANSFER';
const String paymentMethodHalyk = 'HALYK_TRANSFER';

const String paymentMethodTbank = 'TBANK_TRANSFER';
const String paymentMethodSber = 'SBER_TRANSFER';
const String paymentMethodVtb = 'VTB_TRANSFER';

const kazakhstanBankTransfers = {
  paymentMethodKaspi: 'Kaspi',
  paymentMethodHalyk: 'Halyk',
};
const russianBankTransfers = {
  paymentMethodTbank: 'Т-Банк',
  paymentMethodSber: 'Сбер',
  paymentMethodVtb: 'ВТБ',
};
const bankTransferNames = {...kazakhstanBankTransfers, ...russianBankTransfers};

Iterable<String> bankTransferMethods(String currency) => currency == 'RUB'
    ? russianBankTransfers.keys
    : kazakhstanBankTransfers.keys;

List<String> paymentMethodsForRequestType(String requestType,
    {String currency = 'KZT'}) {
  return [
    paymentMethodCash,
    paymentMethodCard,
    ...bankTransferMethods(currency),
    if (const {
      requestTypeCityFixed,
      requestTypeCityAuction,
      requestTypeIntercity
    }.contains(requestType)) ...[
      paymentMethodBonus,
      paymentMethodCashBonus,
    ],
  ];
}

bool supportsManualAddressForRequestType(String requestType) {
  return requestType != requestTypeCityFixed && requestType != requestTypeCargo;
}

bool requiresConfirmedCoordinates(String requestType) {
  return requestType == requestTypeCityFixed || requestType == requestTypeCargo;
}

bool supportsSystemPriceForRequestType(String requestType) {
  return requestType == requestTypeCityFixed || requestType == requestTypeCargo;
}

bool isMarketRequestType(String requestType) {
  return requestType != requestTypeCityFixed && requestType != requestTypeCargo;
}

String requestTypeLabel(String requestType) {
  switch (requestType) {
    case requestTypeCargo:
      return LocalizationService.translate('Грузовые', 'Жүк тасымалы');
    case requestTypeCityFixed:
      return LocalizationService.translate(
        'Легковой по городу',
        'Қала бойынша жеңіл көлік',
      );
    case requestTypeCityAuction:
      return LocalizationService.translate('Аукцион', 'Аукцион');
    case requestTypeIntercity:
      return LocalizationService.translate('Межгород', 'Қалааралық');
    case requestTypeDeliveryCity:
      return LocalizationService.translate(
        'Доставка по городу',
        'Қала ішіндегі жеткізу',
      );
    case requestTypeDeliveryIntercity:
      return LocalizationService.translate(
        'Междугородняя доставка',
        'Қалааралық жеткізу',
      );
    case requestTypeDeliveryRf:
      return LocalizationService.translate(
        'Доставка по РФ',
        'РФ бойынша жеткізу',
      );
    default:
      return requestType;
  }
}

String paymentMethodLabel(String? paymentMethod) {
  final method = (paymentMethod ?? '').toUpperCase();
  final bank = bankTransferNames[method];
  if (bank != null) return 'Перевод на $bank';
  switch (method) {
    case paymentMethodCard:
      return LocalizationService.translate(
          'банковской картой', 'банк картасымен');
    case paymentMethodCardTransfer:
      return LocalizationService.translate('переводом', 'аударыммен');
    case paymentMethodCashBonus:
      return 'Бонусы + наличные';
    case 'BONUSES':
    case paymentMethodBonus:
      return LocalizationService.translate('бонусами', 'бонустармен');
    case paymentMethodCash:
    default:
      return LocalizationService.translate('наличными', 'қолма-қол');
  }
}

String ridePaymentSummary(Map<dynamic, dynamic>? ride) {
  final method = ride?['paymentMethod']?.toString();
  if (method != paymentMethodCashBonus || ride?['bonusUsedAmount'] is! num) {
    return paymentMethodLabel(method);
  }
  final bonus = ride!['bonusUsedAmount'] as num;
  final price = (ride['paymentFare'] as num?) ?? (ride['price'] as num?) ?? 0;
  final cash = (price - bonus).clamp(0, price);
  final currency = ride['currency'] == 'RUB' ? '₽' : '₸';
  String money(num amount) => amount.toStringAsFixed(amount % 1 == 0 ? 0 : 2);
  return 'Бонусами ${money(bonus)} $currency · Наличными ${money(cash)} $currency';
}
