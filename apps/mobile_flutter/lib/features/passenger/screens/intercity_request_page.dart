import '../../wallet/widgets/ride_payment_instructions.dart';
import '../../../core/services/vtb_trip_checkout.dart';
import '../../../core/widgets/passenger_map_tiles.dart';
import '../widgets/driver_rating_dialog.dart';
import '../../../core/utils/route_query.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/utils/freight_details.dart';
import '../widgets/passenger_offers_panel.dart';
import '../../driver/widgets/route_departure_field.dart';
import '../../../core/services/trip_status_sound.dart';
import '../../../core/services/push_notifications_service.dart';
import '../../../core/services/payment_fallback_notifier.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intercity_shared/intercity_shared.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/api/api_client.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/utils/error_message_ru.dart';
import '../../../core/utils/location_display.dart';
import '../../../core/utils/navigation_back.dart';
import '../../../core/utils/request_flow_utils.dart';
import '../../../core/widgets/intercity_map_fallback.dart';
import '../../../core/widgets/road_route_layer.dart';
import '../../shared/widgets/order_chat_sheet.dart';
import '../widgets/passenger_bottom_nav.dart';

class IntercityRequestPage extends StatefulWidget {
  const IntercityRequestPage({
    super.key,
    required this.requestId,
    this.apiClient,
    this.pollingInterval = const Duration(seconds: 4),
    this.enableLiveMap = true,
  });

  final String requestId;
  final ApiClient? apiClient;
  final Duration pollingInterval;
  final bool enableLiveMap;

  @override
  State<IntercityRequestPage> createState() => _IntercityRequestPageState();
}

class _IntercityRequestPageState extends State<IntercityRequestPage> {
  final _paymentNotifier = PaymentFallbackNotifier();
  late final ApiClient _api = widget.apiClient ?? ApiClient();
  final MapController _mapController = MapController();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();

  final _activeSheetController = DraggableScrollableController();
  bool _hasFittedMap = false;
  Map<String, dynamic>? _request;
  List<Map<String, dynamic>> _matchingDrivers = const [];
  final _driversFeedKey = GlobalKey();
  bool _matchingDriversLoading = false;
  bool _matchingDriversLoaded = false;
  String? _matchingDriversError;
  final Set<String> _invitingDrivers = {};
  bool _loading = true;
  bool _actionBusy = false;
  bool _ratingDialogOpen = false;
  bool _ratingPrompted = false;
  bool _linkedChatOpened = false;
  String? _actionError;
  double? _pickupEtaMinutes;
  String? _pickupEtaKey;
  late final _roadRoutes = RoadRouteRepository(_api);
  bool _leavingBusy = false;
  String? _lastNotifiedStatus;
  final Set<String> _notifiedOffers = {};
  String _message = 'Ищем отклики исполнителей на вашу заявку...';
  Timer? _pollTimer;
  Timer? _offerTickTimer;
  LatLng? _fromPoint;
  LatLng? _toPoint;

  bool get _isActiveTripBoard => (widget.requestId == 'active' ||
      Uri.base.fragment.contains('/intercity/request/active'));

  @override
  void initState() {
    super.initState();
    if (_isActiveTripBoard) {
      _loading = false;
      _message = 'Поездка в пути';
      _fromPoint = const LatLng(43.2389, 76.8897);
      _toPoint = const LatLng(59.9343, 30.3351);
      return;
    }
    _loadRequest();
    _startPolling();
    _offerTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _request?['status'] == 'OPEN') setState(() {});
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _offerTickTimer?.cancel();
    _mapController.dispose();
    _sheetController.dispose();
    _activeSheetController.dispose();
    super.dispose();
  }

  Future<void> _loadRequest() async {
    try {
      final res = await _api.get('/intercity/requests/${widget.requestId}');
      final request = Map<String, dynamic>.from(res.data as Map);
      request['passengerLeavingAt'] ??= _request?['passengerLeavingAt'];
      final fromLat = request['fromLat'];
      final fromLng = request['fromLng'];
      final toLat = request['toLat'];
      final toLng = request['toLng'];
      final offers = List<dynamic>.from(request['offers'] as List? ?? const []);

      if (!mounted) return;
      unawaited(_paymentNotifier.notify(context, request, 'PASSENGER'));
      final status = '${request['status'] ?? ''}';
      final notices = <String, (String, String)>{
        'DRIVER_ASSIGNED': (
          'Заказ подтверждён',
          'Ваше место забронировано. Водитель собирает пассажиров; о выезде к вам сообщим отдельно.'
        ),
        'DRIVER_EN_ROUTE': (
          'Водитель выехал к вам',
          'Водитель направляется к вашей точке подачи.'
        ),
        'DRIVER_ARRIVED': ('Водитель прибыл', 'Водитель уже на месте подачи.'),
        'IN_PROGRESS': ('Поездка началась', 'Хорошей поездки.'),
        'COMPLETED': ('Поездка завершена', 'Оцените работу водителя.'),
      };
      if (status != _lastNotifiedStatus && notices.containsKey(status)) {
        unawaited(TripStatusSound.playOnce(widget.requestId, status));
        final notice = notices[status]!;
        if (status == 'DRIVER_ASSIGNED') {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Заказ подтверждён. Ваше место забронировано.'),
              duration: Duration(seconds: 6)));
        }
        unawaited(PushNotificationsService.instance.showOrderStatusNotification(
          orderId: widget.requestId,
          title: notice.$1,
          body: notice.$2,
          data: {
            'isIntercity': true,
            'route': '/intercity/request/${widget.requestId}'
          },
        ));
      }
      if (status == 'OPEN') {
        for (final raw in offers.whereType<Map>()) {
          if (raw['status'] != 'PENDING') continue;
          final key =
              '${raw['id']}:${raw['price']}:${raw['updatedAt'] ?? raw['createdAt']}';
          if (!_notifiedOffers.add(key)) continue;
          unawaited(TripStatusSound.playOnce(widget.requestId, 'OFFER:$key'));
          unawaited(PushNotificationsService.instance.showOrderStatusNotification(
              orderId: widget.requestId,
              title: 'Водитель предложил цену',
              body:
                  'Новое предложение: ${raw['price']} ${rideCurrencySymbol(request)}',
              data: {
                'isIntercity': true,
                'offerId': raw['id'],
                'route': '/intercity/request/${widget.requestId}'
              }));
        }
      }
      if (_request?['status'] != status &&
          ['ACCEPTED', 'DRIVER_ASSIGNED', 'DRIVER_EN_ROUTE', 'IN_PROGRESS']
              .contains(status)) {
        _hasFittedMap = false;
      }
      _lastNotifiedStatus = status;
      setState(() {
        _request = request;
        _loading = false;
        _fromPoint = fromLat is num && fromLng is num
            ? LatLng(fromLat.toDouble(), fromLng.toDouble())
            : null;
        _toPoint = toLat is num && toLng is num
            ? LatLng(toLat.toDouble(), toLng.toDouble())
            : null;
        _message = _statusMessage(
          request,
          (request['status'] ?? '').toString(),
          offers.length,
        );
      });
      if (status == 'OPEN' && request['requestType'] == 'INTERCITY') {
        unawaited(_loadMatchingDrivers());
      }
      _openLinkedChatIfNeeded();
      _promptRatingIfNeeded();
      unawaited(_refreshPickupEta(request));
      _fitMap();
      if (_isFinalStatus(status)) {
        _stopPolling();
        if (!_actionBusy &&
            !_canRateDriver &&
            !_ratingDialogOpen &&
            ModalRoute.of(context)?.isCurrent == true) {
          context.go(freshPassengerBookingRoute(_requestTypeOf(request)));
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = errorMessageRu(e);
      });
    }
  }

  Future<void> _loadMatchingDrivers() async {
    if (_matchingDriversLoading) return;
    setState(() => _matchingDriversLoading = true);
    try {
      final response =
          await _api.get('/intercity/requests/${widget.requestId}/drivers');
      if (!mounted || _request?['status'] != 'OPEN') return;
      final drivers = (response.data as List)
          .whereType<Map>()
          .map(Map<String, dynamic>.from)
          .toList();
      setState(() {
        _matchingDrivers = drivers;
        _matchingDriversLoaded = true;
        _matchingDriversError = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _matchingDriversError = errorMessageRu(error));
      }
    } finally {
      if (mounted) setState(() => _matchingDriversLoading = false);
    }
  }

  Future<void> _showDriverRoutes() async {
    unawaited(_loadMatchingDrivers());
    if (!_sheetController.isAttached) return;
    await _sheetController.animateTo(0.88,
        duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    final feedContext = _driversFeedKey.currentContext;
    if (feedContext != null && feedContext.mounted) {
      await Scrollable.ensureVisible(feedContext);
    }
  }

  Future<void> _inviteDriver(Map<String, dynamic> driver) async {
    final id = '${driver['driverId']}';
    if (_invitingDrivers.contains(id)) return;
    setState(() => _invitingDrivers.add(id));
    try {
      await _api.post('/intercity/requests/${widget.requestId}/invite-driver',
          data: {'driverId': id});
      if (!mounted) return;
      setState(() {
        _matchingDrivers = [
          for (final entry in _matchingDrivers)
            entry['driverId'] == id ? {...entry, 'status': 'INVITED'} : entry,
        ];
      });
      await _loadMatchingDrivers();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessageRu(error))));
      }
    } finally {
      if (mounted) setState(() => _invitingDrivers.remove(id));
    }
  }

  Future<void> _raiseRequestPrice() async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await _api.post('/intercity/requests/${widget.requestId}/increase-price');
      await _loadRequest();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessageRu(error))));
      }
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Widget _publishedDriverRoutes() => Column(
        key: _driversFeedKey,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Маршруты водителей на эту дату',
              style: TextStyle(fontWeight: FontWeight.bold)),
          if (_matchingDriversError != null)
            TextButton.icon(
              onPressed: _loadMatchingDrivers,
              icon: const Icon(Icons.refresh),
              label: const Text('Не удалось загрузить маршруты. Повторить'),
            )
          else if (!_matchingDriversLoaded)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('Загружаем маршруты водителей…'),
            )
          else if (_matchingDrivers.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('Подходящих опубликованных маршрутов пока нет'),
            ),
          for (final driver in _matchingDrivers)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${driver['name'] ?? 'Водитель'}'),
              subtitle: Text([
                if (driver['carModel'] case final String model
                    when model.isNotEmpty)
                  model,
                formatRouteDeparture(
                    DateTime.tryParse('${driver['departureAt']}'),
                    offsetMinutes:
                        (driver['departureOffsetMinutes'] as num?)?.toInt()),
                '${driver['seatsAvailable']} мест',
              ].join(' · ')),
              onTap: !const [
                        'INVITED',
                        'INVITE_DECLINED',
                        'PENDING',
                        'ACCEPTED'
                      ].contains(driver['status']) &&
                      !_invitingDrivers.contains('${driver['driverId']}')
                  ? () => _inviteDriver(driver)
                  : null,
              trailing: TextButton(
                onPressed: !const [
                          'INVITED',
                          'INVITE_DECLINED',
                          'PENDING',
                          'ACCEPTED'
                        ].contains(driver['status']) &&
                        !_invitingDrivers.contains('${driver['driverId']}')
                    ? () => _inviteDriver(driver)
                    : null,
                child: Text(switch (driver['status']) {
                  'INVITED' => 'Отправлено',
                  'INVITE_DECLINED' => 'Отклонено',
                  'PENDING' || 'ACCEPTED' => 'Есть ответ',
                  _ => 'Предложить заказ',
                }),
              ),
            ),
        ],
      );

  Future<void> _passengerLeaving() async {
    if (_leavingBusy || _request?['passengerLeavingAt'] != null) return;
    unawaited(TripStatusSound.prepare());
    unawaited(PushNotificationsService.instance.enableDriverNotifications());
    setState(() => _leavingBusy = true);
    try {
      final res = await _api
          .post('/intercity/requests/${widget.requestId}/passenger-leaving');
      if (mounted) {
        setState(() => _request = {
              ...?_request,
              'passengerLeavingAt': res.data['passengerLeavingAt']
            });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorMessageRu(e))));
      }
    } finally {
      if (mounted) setState(() => _leavingBusy = false);
    }
  }

  Widget _leavingButton() => SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: _leavingBusy || _request?['passengerLeavingAt'] != null
            ? null
            : _passengerLeaving,
        icon: const Icon(Icons.directions_walk_rounded),
        label: Text(_leavingBusy
            ? 'Отправляем...'
            : _request?['passengerLeavingAt'] != null
                ? 'Водитель уведомлён: выхожу'
                : 'Выхожу'),
      ));

  bool get _canRateDriver =>
      _request?['status'] == 'COMPLETED' &&
      _request?['selectedDriverId'] != null &&
      _request?['driverRating'] == null;

  void _promptRatingIfNeeded() {
    if (!_canRateDriver ||
        _ratingPrompted ||
        _ratingDialogOpen ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _ratingPrompted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_rateDriver());
    });
  }

  Future<void> _rateDriver() async {
    if (!_canRateDriver || _ratingDialogOpen) return;
    _ratingDialogOpen = true;
    final offers = (_request?['offers'] as List? ?? []).whereType<Map>();
    final accepted = offers.where((o) => o['status'] == 'ACCEPTED').firstOrNull;
    try {
      await showDriverRatingDialog(
          context: context,
          driverName: accepted?['driver']?['name']?.toString(),
          allowSkip: true,
          onSubmit: (_) async {},
          onSubmitWithReason: (rating, reason) async {
            try {
              final response = await _api.post(
                  '/intercity/requests/${widget.requestId}/rate',
                  data: {'rating': rating, 'reason': reason});
              if (mounted) {
                setState(() => _request = {
                      ...?_request,
                      'driverRating': rating,
                      'driverRatingStatus': response.data is Map &&
                              response.data['pendingReview'] == true
                          ? 'PENDING'
                          : 'COUNTED'
                    });
              }
            } catch (error) {
              throw Exception(errorMessageRu(error));
            }
          });
      if (mounted) {
        _stopPolling();
        context.go(freshPassengerBookingRoute(_requestTypeOf(_request)));
      }
    } finally {
      _ratingDialogOpen = false;
    }
  }

  void _openLinkedChatIfNeeded() {
    if (_linkedChatOpened ||
        _request == null ||
        Uri.tryParse(currentRouteText(context))?.queryParameters['chat'] !=
            '1') {
      return;
    }
    _linkedChatOpened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openIntercityChat());
    });
  }

  Future<void> _refreshPickupEta(Map<String, dynamic> request) async {
    final progress = request['pickupProgress'];
    final location = progress is Map ? progress['driverLocation'] : null;
    final lat = location is Map ? location['lat'] : null;
    final lng = location is Map ? location['lng'] : null;
    final fromLat = request['fromLat'], fromLng = request['fromLng'];
    if (request['status'] != 'DRIVER_EN_ROUTE' ||
        lat is! num ||
        lng is! num ||
        fromLat is! num ||
        fromLng is! num) {
      _pickupEtaKey = null;
      if (mounted && _pickupEtaMinutes != null) {
        setState(() => _pickupEtaMinutes = null);
      }
      return;
    }
    final key = '$lat:$lng:$fromLat:$fromLng';
    if (_pickupEtaKey == key) return;
    _pickupEtaKey = key;
    try {
      final details = await _roadRoutes.details(
          LatLng(lat.toDouble(), lng.toDouble()),
          LatLng(fromLat.toDouble(), fromLng.toDouble()));
      if (mounted && _pickupEtaKey == key) {
        setState(() => _pickupEtaMinutes = details.durationMinutes);
      }
    } catch (_) {
      if (mounted && _pickupEtaKey == key) {
        setState(() => _pickupEtaMinutes = null);
        _pickupEtaKey = null;
      }
    }
  }

  void _startPolling() {
    if (_pollTimer?.isActive == true) return;
    _pollTimer = Timer.periodic(widget.pollingInterval, (_) => _loadRequest());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  bool _isFinalStatus(String status) {
    final normalized = status.toUpperCase();
    return normalized == 'CANCELLED' || normalized == 'COMPLETED';
  }

  Future<void> _cancelRequest() async {
    if (_actionBusy || _request == null) return;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('Отменить заявку?'),
                content: const Text(
                    'Водитель увидит отмену, ваше место будет освобождено.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Оставить поездку')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Да, отменить'))
                ]));
    if (confirmed != true || !mounted) return;
    setState(() {
      _actionBusy = true;
      _actionError = null;
    });
    try {
      final messenger = ScaffoldMessenger.of(context);
      final router = GoRouter.of(context);
      final requestType = _requestTypeOf(_request);
      await _api.post('/intercity/requests/${widget.requestId}/cancel');
      if (!mounted) return;
      await _loadRequest();
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Межгородняя заявка отменена')),
      );
      router.go(freshPassengerBookingRoute(requestType));
    } catch (e) {
      if (!mounted) return;
      setState(() => _actionError = errorMessageRu(e));
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _acceptOffer(Map<String, dynamic> offer) async {
    if (_actionBusy || _request == null) return;
    final offerId = (offer['id'] ?? '').toString();
    if (offerId.isEmpty) return;

    setState(() {
      _actionBusy = true;
      _actionError = null;
    });
    try {
      unawaited(TripStatusSound.prepare());
      unawaited(PushNotificationsService.instance.enableDriverNotifications());
      await _api.post('/intercity/offers/$offerId/accept', data: {
        'expectedPrice': offer['price'],
        'expectedDepartureAt': offer['departureAt']
      });
      if (!mounted) return;
      await _loadRequest();
      if (!mounted) return;
    } catch (e) {
      if (!mounted) return;
      setState(() => _actionError = errorMessageRu(e));
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  String? _offeredDepartureLabel(Map<String, dynamic> offer) {
    final time = DateTime.tryParse('${offer['departureAt']}');
    if (time == null) return null;
    return formatRouteDeparture(time,
        offsetMinutes:
            (_request?['departureOffsetMinutes'] as num?)?.toInt() ?? 300);
  }

  void _fitMap({bool force = false}) {
    if (_hasFittedMap && !force) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pickupPhase = {
        'ACCEPTED',
        'DRIVER_ASSIGNED',
        'DRIVER_EN_ROUTE',
        'DRIVER_ARRIVED'
      }.contains(_request?['status']);
      final points = <LatLng>[
        if (_fromPoint != null) _fromPoint!,
        if (_pickupDriverPoint != null) _pickupDriverPoint!,
        if (_toPoint != null && !pickupPhase) _toPoint!,
      ];
      if (points.isEmpty) return;
      try {
        if (points.length == 1) {
          _mapController.move(points.first, 10);
          _hasFittedMap = true;
          return;
        }
        _mapController.fitCamera(CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(points),
            padding: EdgeInsets.fromLTRB(
                44, 110, 44, MediaQuery.sizeOf(context).height * .38)));
        _hasFittedMap = true;
      } catch (_) {}
    });
  }

  String _statusMessage(
    Map<String, dynamic>? request,
    String status,
    int offersCount,
  ) {
    final requestType = _requestTypeOf(request);
    final entityLabel = _requestEntityLabel(requestType);
    final counterpartiesLabel = _counterpartyLabel(requestType);
    switch (status.toUpperCase()) {
      case 'OPEN':
        return offersCount > 0
            ? 'Поступили отклики $counterpartiesLabel. Выберите подходящее предложение.'
            : '$entityLabel опубликована. Ожидаем отклики $counterpartiesLabel.';
      case 'ACCEPTED':
      case 'DRIVER_ASSIGNED':
        return 'Водитель собирает пассажиров. О выезде к вам сообщим отдельно.';
      case 'DRIVER_EN_ROUTE':
        return 'Водитель выехал к вам.';
      case 'DRIVER_ARRIVED':
        return 'Водитель прибыл. Выходите к точке подачи.';
      case 'IN_PROGRESS':
        return 'Поездка началась.';
      case 'COMPLETED':
        return 'Поездка завершена.';
      case 'CANCELLED':
        return '$entityLabel отменена.';
      default:
        return 'Обновляем данные заявки...';
    }
  }

  Color _statusColor(String status) {
    switch (status.toUpperCase()) {
      case 'OPEN':
        return AppTheme.secondaryColor;
      case 'ACCEPTED':
      case 'DRIVER_ASSIGNED':
      case 'DRIVER_EN_ROUTE':
      case 'DRIVER_ARRIVED':
      case 'IN_PROGRESS':
      case 'COMPLETED':
        return Colors.greenAccent;
      case 'CANCELLED':
        return Colors.redAccent;
      default:
        return Colors.white70;
    }
  }

  String _offerStatusLabel(String status) {
    switch (status.toUpperCase()) {
      case 'PENDING':
        return 'Ожидает';
      case 'ACCEPTED':
        return 'Принято';
      case 'REJECTED':
        return 'Отклонено';
      case 'CANCELLED':
        return 'Отменено';
      default:
        return 'Статус';
    }
  }

  bool _canAcceptOffers(String status) => status.toUpperCase() == 'OPEN';

  String _requestTypeOf(Map<String, dynamic>? request) {
    return (request?['requestType'] ?? requestTypeIntercity).toString();
  }

  bool _isDeliveryRequestType(String requestType) {
    return requestType.startsWith('DELIVERY');
  }

  String _requestEntityLabel(String requestType) {
    switch (requestType) {
      case requestTypeCityAuction:
        return 'Городская аукционная заявка';
      case requestTypeDeliveryCity:
      case requestTypeDeliveryIntercity:
      case requestTypeDeliveryRf:
        return 'Заявка на доставку';
      case requestTypeIntercity:
      default:
        return 'Межгородняя заявка';
    }
  }

  String _counterpartyLabel(String requestType, {bool singular = false}) {
    if (_isDeliveryRequestType(requestType)) {
      return singular ? 'исполнителем' : 'исполнителей';
    }
    return singular ? 'водителем' : 'водителей';
  }

  String _formatDateOnly(dynamic raw) {
    final value = raw?.toString();
    if (value == null || value.isEmpty) return '-';
    final parsed = DateTime.tryParse(value)?.toLocal();
    if (parsed == null) return value;
    final day = parsed.day.toString().padLeft(2, '0');
    final month = parsed.month.toString().padLeft(2, '0');
    final hour = parsed.hour.toString().padLeft(2, '0');
    final minute = parsed.minute.toString().padLeft(2, '0');
    return '$day.$month.${parsed.year} $hour:$minute';
  }

  Widget _surfaceCard({required Widget child, EdgeInsets? padding}) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : scheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppTheme.primaryColor.withValues(alpha: 0.12),
        ),
        boxShadow: [
          if (!isDark)
            BoxShadow(
              color: AppTheme.primaryColor.withValues(alpha: 0.08),
              blurRadius: 22,
              offset: const Offset(0, 10),
            ),
        ],
      ),
      child: child,
    );
  }

  Widget _requestActionButton({
    required String label,
    required VoidCallback? onPressed,
    required IconData icon,
    bool danger = false,
  }) {
    final enabled = onPressed != null;
    final color = danger ? Colors.redAccent : AppTheme.primaryColor;
    final radius = BorderRadius.circular(18);
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: radius,
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: color.withValues(alpha: 0.38)),
              color: color.withValues(alpha: 0.06),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: color, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _compactActionButton({
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(999);
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: radius,
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: AppTheme.primaryColor.withValues(alpha: 0.10),
              borderRadius: radius,
              border: Border.all(
                color: AppTheme.primaryColor.withValues(alpha: 0.22),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: AppTheme.primaryColor),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: AppTheme.primaryColor,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _glassHint({
    required IconData icon,
    required String text,
    Color? accent,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = accent ?? AppTheme.primaryColor;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: borderColor.withValues(alpha: isDark ? 0.10 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: borderColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: isDark ? Colors.white70 : scheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricTile(String label, String value) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.03)
            : AppTheme.lightBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppTheme.primaryColor.withValues(alpha: isDark ? 0.08 : 0.10),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: isDark ? Colors.white60 : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: scheme.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _sortOffers(List<Map<String, dynamic>> offers) {
    final sorted = [...offers];
    sorted.sort((a, b) {
      final statusWeight = _offerStatusPriority(
        (a['status'] ?? '').toString(),
      ).compareTo(_offerStatusPriority((b['status'] ?? '').toString()));
      if (statusWeight != 0) return statusWeight;

      final priceCompare = _offerPrice(a).compareTo(_offerPrice(b));
      if (priceCompare != 0) return priceCompare;

      return _offerCreatedAt(a).compareTo(_offerCreatedAt(b));
    });
    return sorted;
  }

  int _offerStatusPriority(String status) {
    switch (status.toUpperCase()) {
      case 'ACCEPTED':
        return 0;
      case 'PENDING':
        return 1;
      case 'REJECTED':
        return 2;
      default:
        return 3;
    }
  }

  DateTime _offerCreatedAt(Map<String, dynamic> offer) {
    return DateTime.tryParse((offer['createdAt'] ?? '').toString()) ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }

  double _offerPrice(Map<String, dynamic> offer) {
    return (offer['price'] as num?)?.toDouble() ?? double.infinity;
  }

  Map<String, dynamic>? _acceptedOfferOf(List<Map<String, dynamic>> offers) {
    for (final offer in offers) {
      if ((offer['status'] ?? '').toString().toUpperCase() == 'ACCEPTED') {
        return offer;
      }
    }
    return null;
  }

  Map<String, dynamic>? _bestPendingOfferOf(List<Map<String, dynamic>> offers) {
    for (final offer in offers) {
      if ((offer['status'] ?? '').toString().toUpperCase() == 'PENDING') {
        return offer;
      }
    }
    return null;
  }

  Future<void> _callDriver(String phone) async {
    if (phone.trim().isEmpty) return;
    final number = phone.replaceAll(RegExp(r'[^+0-9]'), '');
    try {
      if (number.isNotEmpty &&
          await launchUrl(Uri(scheme: 'tel', path: number))) {
        return;
      }
    } catch (_) {}
    await Clipboard.setData(ClipboardData(text: phone));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Номер скопирован')));
  }

  Future<void> _openIntercityChat() async {
    final request = _request;
    final requestId = (request?['id'] ?? widget.requestId).toString();
    if (requestId.isEmpty || requestId == 'active') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Чат доступен после создания заявки')),
      );
      return;
    }
    await showOrderChatSheet(
      context: context,
      orderId: requestId,
      orderStatus: (request?['status'] ?? 'ACCEPTED').toString(),
      title: 'Чат с водителем',
      currentRole: 'PASSENGER',
      intercity: true,
      apiClient: _api,
    );
    if (mounted) _promptRatingIfNeeded();
  }

  Widget _metaChip({
    required IconData icon,
    required String label,
    Color? color,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = color ?? (isDark ? Colors.white70 : AppTheme.deepViolet);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: accent),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: accent,
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _driverHero(
    Map<String, dynamic> offer, {
    required String requestType,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final driver = offer['driver'] is Map
        ? Map<String, dynamic>.from(offer['driver'] as Map)
        : null;
    final driverProfile = driver?['driverProfile'] is Map
        ? Map<String, dynamic>.from(driver!['driverProfile'] as Map)
        : null;
    final rating = driverProfile?['rating'] is Map
        ? Map<String, dynamic>.from(driverProfile!['rating'] as Map)
        : null;
    final phone = (driver?['phone'] ?? '').toString();
    final name = (driver?['name'] ?? 'Водитель').toString();
    final carModel = (driverProfile?['carModel'] ?? '').toString();
    final carNumber = (driverProfile?['carNumber'] ?? '').toString();
    final ratingAvg = (rating?['ratingAvg'] as num?)?.toDouble();
    final ratingCount = (rating?['ratingCount'] as num?)?.toInt() ?? 0;

    return _surfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.verified_rounded,
                color: Colors.greenAccent,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                _isDeliveryRequestType(requestType)
                    ? 'Выбранный исполнитель'
                    : 'Выбранный водитель',
                style: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppTheme.primaryColor, AppTheme.deepViolet],
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                alignment: Alignment.center,
                child: Text(
                  name.isNotEmpty ? name.characters.first.toUpperCase() : 'В',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 20,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                      ),
                    ),
                    if (carModel.isNotEmpty || carNumber.isNotEmpty)
                      Text(
                        [
                          carModel,
                          carNumber,
                        ].where((item) => item.trim().isNotEmpty).join(' • '),
                        style: TextStyle(
                          color:
                              isDark ? Colors.white70 : scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.greenAccent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  '${offer['price']} ${rideCurrencySymbol(_request)}',
                  style: const TextStyle(
                    color: Colors.greenAccent,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (requestType == requestTypeIntercity)
                _metaChip(
                  icon: Icons.event_seat_rounded,
                  label: '${offer['seats']} мест(а)',
                  color: AppTheme.secondaryColor,
                ),
              if (ratingAvg != null)
                _metaChip(
                  icon: Icons.star_rounded,
                  label: '${ratingAvg.toStringAsFixed(1)} • $ratingCount',
                  color: Colors.amberAccent,
                ),
              if (phone.isNotEmpty)
                _metaChip(
                  icon: Icons.phone_rounded,
                  label: phone,
                  color: Colors.greenAccent,
                ),
            ],
          ),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: _requestActionButton(
                label: 'Скопировать номер водителя',
                icon: Icons.copy_rounded,
                onPressed: () => _callDriver(phone),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _offerSummaryCard({
    required List<Map<String, dynamic>> offers,
    required Map<String, dynamic>? bestPendingOffer,
    required String requestType,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pendingCount = offers
        .where(
          (offer) =>
              (offer['status'] ?? '').toString().toUpperCase() == 'PENDING',
        )
        .length;
    return _surfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Сравните предложения',
            style: TextStyle(
              color: scheme.onSurface,
              fontWeight: FontWeight.w800,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            pendingCount > 0
                ? 'Сейчас доступно $pendingCount предложений. Можно выбрать самое выгодное по цене, рейтингу и машине.'
                : 'Сейчас нет активных предложений. Экран продолжит обновляться автоматически.',
            style: TextStyle(
              color: isDark ? Colors.white70 : scheme.onSurfaceVariant,
              height: 1.35,
            ),
          ),
          if (bestPendingOffer != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _metaChip(
                  icon: Icons.savings_rounded,
                  label:
                      'Лучшая цена: ${bestPendingOffer['price']} ${rideCurrencySymbol(_request)}',
                  color: Colors.greenAccent,
                ),
                if (requestType == requestTypeIntercity)
                  _metaChip(
                    icon: Icons.event_seat_rounded,
                    label: '${bestPendingOffer['seats']} мест(а)',
                    color: AppTheme.secondaryColor,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _requestRouteCard({
    required String fromText,
    required String toText,
    required String requestType,
    required bool wholeCabin,
    required int seats,
    required String paymentText,
    required int offersCount,
    required Map<String, dynamic> request,
    required bool manualWarning,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return _surfaceCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(18),
              ),
              gradient: LinearGradient(
                colors: [
                  AppTheme.primaryColor.withValues(alpha: isDark ? 0.28 : 0.16),
                  AppTheme.secondaryColor.withValues(
                    alpha: isDark ? 0.18 : 0.08,
                  ),
                ],
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    requestTypeLabel(requestType),
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                    ),
                  ),
                ),
                _metaChip(
                  icon: Icons.forum_rounded,
                  label: '$offersCount откл.',
                  color: AppTheme.primaryColor,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _requestRouteLine(from: fromText, to: toText),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _metricTile(
                        requestType == requestTypeIntercity
                            ? 'Формат'
                            : 'Оплата',
                        requestType == requestTypeIntercity
                            ? (wholeCabin ? 'Весь салон' : '$seats мест(а)')
                            : paymentText,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _metricTile(
                        'Дата',
                        _formatDateOnly(request['date']),
                      ),
                    ),
                  ],
                ),
                if (requestType == requestTypeIntercity) ...[
                  const SizedBox(height: 10),
                  _metricTile('Оплата', paymentText),
                ],
                if ((request['comment'] ?? '')
                    .toString()
                    .trim()
                    .isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _requestNote(
                    icon: Icons.notes_rounded,
                    text: 'Комментарий: ${request['comment']}',
                  ),
                ],
                for (final detail in freightDetails(request)) ...[
                  const SizedBox(height: 10),
                  _requestNote(icon: Icons.inventory_2_outlined, text: detail)
                ],
                if (manualWarning) ...[
                  const SizedBox(height: 10),
                  _requestNote(
                    icon: Icons.warning_amber_rounded,
                    text: 'Адрес введён вручную, геоточка не подтверждена.',
                    color: Colors.orangeAccent,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _requestRouteLine({required String from, required String to}) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            _routeDot(AppTheme.primaryColor),
            Container(
              width: 2,
              height: 36,
              color: AppTheme.primaryColor.withValues(alpha: 0.36),
            ),
            _routeDot(AppTheme.secondaryColor),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                from,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                to,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _routeDot(Color color) {
    return Container(
      width: 13,
      height: 13,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.28),
            blurRadius: 10,
            spreadRadius: 2,
          ),
        ],
      ),
    );
  }

  Widget _requestNote({
    required IconData icon,
    required String text,
    Color color = AppTheme.primaryColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.20)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _intercityOfferSeconds(Map<String, dynamic> offer) {
    final at = DateTime.tryParse('${offer['updatedAt'] ?? offer['createdAt']}');
    if (at == null) return 0;
    return ((at
                    .add(const Duration(seconds: 30))
                    .difference(DateTime.now())
                    .inMilliseconds /
                1000)
            .ceil())
        .clamp(0, 30);
  }

  Future<void> _rejectIntercityOffer(Map<String, dynamic> offer) async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await _api.post('/intercity/offers/${offer['id']}/reject');
      await _loadRequest();
    } catch (e) {
      if (mounted) setState(() => _message = errorMessageRu(e));
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Widget _intercityOfferButton(
      {required String label,
      required IconData icon,
      VoidCallback? onPressed,
      bool danger = false,
      bool filled = false}) {
    final child = FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18),
              const SizedBox(width: 6),
              Text(label)
            ]));
    return filled
        ? FilledButton(onPressed: onPressed, child: child)
        : OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
                foregroundColor: danger ? Colors.redAccent : Colors.white),
            child: child);
  }

  Widget _intercityOfferTile(Map<String, dynamic> offer,
      {required bool timed}) {
    final user = offer['driver'] is Map
        ? Map<String, dynamic>.from(offer['driver'] as Map)
        : <String, dynamic>{};
    final driver = user['driverProfile'] is Map
        ? Map<String, dynamic>.from(user['driverProfile'] as Map)
        : <String, dynamic>{};
    final rating = driver['rating'] is Map
        ? Map<String, dynamic>.from(driver['rating'] as Map)
        : <String, dynamic>{};
    final name = (user['name'] ?? 'Водитель').toString();
    final car = (driver['carModel'] ?? 'Авто не указано').toString();
    final carNumber = (driver['carNumber'] ?? '').toString();
    final ratingText =
        ((rating['ratingAvg'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(1);
    final price = (offer['price'] as num?)?.toDouble() ?? 0;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(
        children: [
          Row(children: [
            const CircleAvatar(
                radius: 20, child: Icon(Icons.local_taxi_rounded)),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(car,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12)),
                  Text(
                      '$carNumber · Рейтинг ${rating['ratingCount'] == 0 || rating.isEmpty ? '—' : ratingText}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12)),
                ])),
            const SizedBox(width: 8),
            ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 105),
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                        '${price.toStringAsFixed(price == price.roundToDouble() ? 0 : 2)} ${_request?['currency'] == 'RUB' ? 'руб.' : 'тг'}',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w900)))),
          ]),
          if (_offeredDepartureLabel(offer) case final departure?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Предложенное время: $departure',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          const SizedBox(height: 8),
          if (timed) ...[
            Row(children: [
              const Icon(Icons.timer_outlined, size: 15, color: Colors.white70),
              const SizedBox(width: 6),
              Text('Ответьте за ${_intercityOfferSeconds(offer)} сек.',
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ]),
            const SizedBox(height: 6),
            LinearProgressIndicator(
                value: _intercityOfferSeconds(offer) / 30,
                minHeight: 3,
                color: AppTheme.primaryColor,
                backgroundColor: Colors.white12),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _intercityOfferButton(
                  label: 'Отклонить',
                  icon: Icons.close_rounded,
                  danger: true,
                  onPressed:
                      _actionBusy ? null : () => _rejectIntercityOffer(offer),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _intercityOfferButton(
                  label: 'Принять',
                  icon: Icons.check_rounded,
                  filled: true,
                  onPressed: _actionBusy ? null : () => _acceptOffer(offer),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _offerCard(
    Map<String, dynamic> offer, {
    required String status,
    required bool isBestPrice,
    required String requestType,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final driver = offer['driver'] is Map
        ? Map<String, dynamic>.from(offer['driver'] as Map)
        : null;
    final driverProfile = driver?['driverProfile'] is Map
        ? Map<String, dynamic>.from(driver!['driverProfile'] as Map)
        : null;
    final rating = driverProfile?['rating'] is Map
        ? Map<String, dynamic>.from(driverProfile!['rating'] as Map)
        : null;
    final name = (driver?['name'] ?? 'Водитель').toString();
    final phone = (driver?['phone'] ?? '').toString();
    final carModel = (driverProfile?['carModel'] ?? '').toString();
    final carNumber = (driverProfile?['carNumber'] ?? '').toString();
    final offerStatus = (offer['status'] ?? '').toString().toUpperCase();
    final isAccepted = offerStatus == 'ACCEPTED';
    final ratingAvg = (rating?['ratingAvg'] as num?)?.toDouble();
    final ratingCount = (rating?['ratingCount'] as num?)?.toInt() ?? 0;
    final highlightColor = isAccepted
        ? Colors.greenAccent
        : (isBestPrice
            ? Colors.amberAccent
            : AppTheme.primaryColor.withValues(alpha: isDark ? 0.28 : 0.18));

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: isAccepted
              ? const LinearGradient(
                  colors: [Color(0x223DDC97), Color(0x103D1B7A)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : isBestPrice
                  ? const LinearGradient(
                      colors: [Color(0x22FFC107), Color(0x103D1B7A)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : null,
          border: Border.all(color: highlightColor.withValues(alpha: 0.28)),
        ),
        child: _surfaceCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [
                          AppTheme.secondaryColor,
                          AppTheme.primaryColor,
                        ],
                      ),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.primaryColor.withValues(alpha: 0.22),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      name.isNotEmpty
                          ? name.characters.first.toUpperCase()
                          : 'В',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          carModel.isNotEmpty
                              ? [carModel, carNumber]
                                  .where((value) => value.trim().isNotEmpty)
                                  .join(' • ')
                              : _isDeliveryRequestType(requestType)
                                  ? 'Отклик на доставку'
                                  : requestType == requestTypeCityAuction
                                      ? 'Отклик на городской аукцион'
                                      : 'Отклик на межгороднюю заявку',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white60
                                : scheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isBestPrice && !isAccepted)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amberAccent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'ЛУЧШАЯ ЦЕНА',
                          style: TextStyle(
                            color: Colors.amberAccent,
                            fontWeight: FontWeight.w800,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _statusColor(offerStatus).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _offerStatusLabel(offerStatus),
                      style: TextStyle(
                        color: _statusColor(offerStatus),
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: LinearGradient(
                    colors: isDark
                        ? const [Color(0xFF1B1233), Color(0xFF100D20)]
                        : const [Color(0xFFF4EDFF), Color(0xFFFFFFFF)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  border: Border.all(
                    color: AppTheme.primaryColor.withValues(alpha: 0.16),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isBestPrice && !isAccepted
                                ? 'Лучшее предложение'
                                : 'Цена за поездку',
                            style: TextStyle(
                              color: isDark
                                  ? Colors.white60
                                  : scheme.onSurfaceVariant,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${offer['price']} ${rideCurrencySymbol(_request)}',
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontWeight: FontWeight.w900,
                              fontSize: 28,
                              letterSpacing: 0,
                            ),
                          ),
                          if (_offeredDepartureLabel(offer)
                              case final departure?)
                            Text('Предложенное время: $departure'),
                        ],
                      ),
                    ),
                    Container(
                      width: 74,
                      height: 50,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            AppTheme.secondaryColor,
                            AppTheme.primaryColor,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.primaryColor.withValues(
                              alpha: 0.18,
                            ),
                            blurRadius: 14,
                            offset: const Offset(0, 7),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.directions_car_filled_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (requestType == requestTypeIntercity)
                    _metaChip(
                      icon: Icons.event_seat_rounded,
                      label: '${offer['seats']} мест(а)',
                      color: AppTheme.secondaryColor,
                    ),
                  if (ratingAvg != null)
                    _metaChip(
                      icon: Icons.star_rounded,
                      label: '${ratingAvg.toStringAsFixed(1)} • $ratingCount',
                      color: Colors.amberAccent,
                    ),
                  _metaChip(
                    icon: Icons.schedule_rounded,
                    label: _offerEtaText(offer),
                    color: Colors.greenAccent,
                  ),
                ],
              ),
              if ((offer['comment'] ?? '').toString().trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  (offer['comment'] ?? '').toString(),
                  style: TextStyle(
                    color: isDark ? Colors.white70 : scheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
              if (phone.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.03)
                        : AppTheme.lightBackground,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppTheme.primaryColor.withValues(alpha: 0.10),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.phone_rounded,
                        color: isDark ? Colors.white70 : AppTheme.primaryColor,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          phone,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      _compactActionButton(
                        label: 'Скопировать',
                        icon: Icons.copy_rounded,
                        onPressed: () => _callDriver(phone),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              if (_canAcceptOffers(status) && offerStatus == 'PENDING')
                SizedBox(
                  width: double.infinity,
                  child: _requestActionButton(
                    label: _actionBusy
                        ? 'Подтверждаем...'
                        : 'Принять предложение водителя',
                    icon: Icons.check_circle_rounded,
                    onPressed: _actionBusy ? null : () => _acceptOffer(offer),
                  ),
                ),
              if (isAccepted)
                const Text(
                  'Это предложение уже принято. Свяжитесь с водителем для деталей поездки.',
                  style: TextStyle(
                    color: Colors.greenAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _offerEtaText(Map<String, dynamic> offer) {
    final raw = offer['etaMinutes'] ??
        offer['arrivalMinutes'] ??
        offer['estimatedArrivalMinutes'];
    final minutes = raw is num ? raw.round() : int.tryParse('$raw');
    if (minutes != null && minutes > 0) {
      return 'Прибудет ~ $minutes мин';
    }
    return 'На связи';
  }

  Widget _searchingOffersHero({required String requestType}) {
    final isDelivery = _isDeliveryRequestType(requestType);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: const LinearGradient(
          colors: [Color(0xFF090713), Color(0xFF1B1234)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(
          color: AppTheme.primaryColor.withValues(alpha: 0.28),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x553D1B7A),
            blurRadius: 24,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.manage_search_rounded,
            color: AppTheme.secondaryColor,
            size: 34,
          ),
          const SizedBox(height: 14),
          Text(
            isDelivery
                ? 'Ищем исполнителей\nдля доставки'
                : 'Ищем предложения\nот водителей',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 25,
              fontWeight: FontWeight.w900,
              height: 1.05,
              letterSpacing: 0,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _request?['marketPushSentAt'] != null
                ? 'Отправили водителям уведомления о заявке. Им может понадобиться время, чтобы откликнуться.'
                : isDelivery
                    ? 'Исполнители увидят адреса, груз и способ оплаты.'
                    : 'Водители увидят маршрут и смогут откликнуться. Оставьте заявку открытой, если поездка ещё нужна.',
            style: const TextStyle(
              color: Colors.white70,
              height: 1.35,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          _requestActionButton(
            label: 'Обновить',
            icon: Icons.refresh_rounded,
            onPressed: _loadRequest,
          ),
        ],
      ),
    );
  }

  LatLng? get _pickupDriverPoint {
    final progress = _request?['pickupProgress'];
    final location = progress is Map ? progress['driverLocation'] : null;
    if (location is! Map ||
        location['lat'] is! num ||
        location['lng'] is! num) {
      return null;
    }
    return LatLng((location['lat'] as num).toDouble(),
        (location['lng'] as num).toDouble());
  }

  Widget _mapLayer() {
    if (!widget.enableLiveMap || (_isActiveTripBoard && _request == null)) {
      return const IntercityMapFallback();
    }

    return Stack(
      children: [
        const Positioned.fill(child: IntercityMapFallback()),
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _fromPoint ?? const LatLng(43.2220, 76.8512),
            initialZoom: 6.8,
          ),
          children: [
            const PassengerMapTiles(),
            const MapDataAttribution(),
            if (_pickupDriverPoint != null)
              MarkerLayer(markers: [
                Marker(
                    point: _pickupDriverPoint!,
                    width: 44,
                    height: 44,
                    child: const Tooltip(
                        message: 'Водитель',
                        child: Icon(Icons.local_taxi,
                            color: AppTheme.primaryColor, size: 36)))
              ]),
            if (_fromPoint != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: _fromPoint!,
                    width: 40,
                    height: 40,
                    child: const Icon(
                      Icons.radio_button_checked,
                      color: Colors.greenAccent,
                      size: 24,
                    ),
                  ),
                ],
              ),
            if (_toPoint != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: _toPoint!,
                    width: 42,
                    height: 42,
                    child: const Icon(
                      Icons.location_on,
                      color: Colors.redAccent,
                      size: 32,
                    ),
                  ),
                ],
              ),
            if (_request?['status'] == 'DRIVER_EN_ROUTE' &&
                _pickupDriverPoint != null &&
                _fromPoint != null)
              RoadRouteLayer(
                  arrivalRadiusMeters: 50,
                  arrivalLabel: 'Водитель рядом',
                  from: _pickupDriverPoint!,
                  to: _fromPoint!,
                  strokeWidth: 5,
                  color: AppTheme.primaryColor,
                  repository: _roadRoutes)
            else if (_fromPoint != null && _toPoint != null)
              RoadRouteLayer(
                  from: _fromPoint!,
                  to: _toPoint!,
                  strokeWidth: 5,
                  color: AppTheme.primaryColor),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isActiveTripBoard) {
      return _boardActiveIntercityTripScreen();
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final request = _request;
    final status = (request?['status'] ?? '').toString();
    final requestType = _requestTypeOf(request);
    final entityLabel = _requestEntityLabel(requestType).toUpperCase();
    final fromText =
        request == null ? '-' : formatLocationDisplay(request, isFrom: true);
    final toText =
        request == null ? '-' : formatLocationDisplay(request, isFrom: false);
    final paymentText = paymentMethodLabel(
      request?['paymentMethod']?.toString(),
    );
    final offers = _sortOffers(
      List<Map<String, dynamic>>.from(
        (request?['offers'] as List? ?? const []).whereType<Map>().map(
              (offer) => Map<String, dynamic>.from(offer),
            ),
      ),
    );
    final acceptedOffer = _acceptedOfferOf(offers);
    final bestPendingOffer = _bestPendingOfferOf(offers);
    final accent = _statusColor(status);
    final seats = (request?['seats'] as num?)?.toInt() ?? 0;
    final wholeCabin = seats == 4;
    final manualWarning = request != null &&
        (hasUnconfirmedLocation(request, isFrom: true) ||
            hasUnconfirmedLocation(request, isFrom: false));
    final normalizedStatus = status.toUpperCase();
    final timedOffers = requestType == 'INTERCITY';
    final showDriverRoutes = timedOffers && normalizedStatus == 'OPEN';
    final useTopOffers = (timedOffers || requestType.startsWith('DELIVERY')) &&
        normalizedStatus == 'OPEN';
    final topOffers = useTopOffers
        ? offers
            .where((offer) =>
                offer['status'] == 'PENDING' &&
                (!timedOffers ||
                    offer['isDirect'] == true ||
                    _intercityOfferSeconds(offer) > 0))
            .toList()
        : <Map<String, dynamic>>[];

    if (request != null &&
        const {
          'ACCEPTED',
          'DRIVER_ASSIGNED',
          'DRIVER_EN_ROUTE',
          'DRIVER_ARRIVED',
          'IN_PROGRESS',
          'COMPLETED',
        }.contains(normalizedStatus)) {
      return _boardActiveIntercityTripScreen();
    }

    return Scaffold(
      backgroundColor: isDark ? AppTheme.darkBackground : AppTheme.lightSurface,
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        RidePaymentInstructions(trip: _request),
        VtbTripPaymentPanel(
            api: _api,
            kind: 'INTERCITY',
            tripId: widget.requestId,
            trip: _request),
        PassengerBottomNav(
            currentIndex:
                _isDeliveryRequestType(_requestTypeOf(_request)) ? 2 : 1),
      ]),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: _mapLayer()),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.34),
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.72),
                      ],
                      stops: const [0, 0.30, 1],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.darkSurface.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: AppTheme.primaryColor.withValues(alpha: 0.24),
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x407C2DFF),
                            blurRadius: 18,
                            offset: Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entityLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Expanded(
                                  child: Text(
                                status.isEmpty
                                    ? 'Загружаем...'
                                    : status == 'OPEN'
                                        ? 'Поиск водителя'
                                        : 'Статус: $status',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              )),
                              if (showDriverRoutes)
                                TextButton(
                                  key: const ValueKey(
                                      'passenger-matching-drivers'),
                                  onPressed: _showDriverRoutes,
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    minimumSize: const Size(0, 30),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  child: Text(_matchingDriversLoaded
                                      ? 'Водители (${_matchingDrivers.length})'
                                      : 'Водители'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: AppTheme.darkSurface.withValues(alpha: 0.90),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () => goBackOr(context, fallback: '/order'),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppTheme.primaryColor.withValues(
                              alpha: 0.24,
                            ),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.arrow_back_rounded,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned.fill(
              child: DraggableScrollableSheet(
                controller: _sheetController,
                initialChildSize: topOffers.isNotEmpty
                    ? 0.32
                    : (showDriverRoutes ? 0.64 : 0.50),
                minChildSize: 0.18,
                maxChildSize: 0.90,
                snap: true,
                snapSizes: const [0.18, 0.32, 0.50, 0.64, 0.90],
                builder: (context, scrollController) => Container(
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppTheme.darkBackground
                        : AppTheme.lightSurface,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                    border: Border.all(
                      color: AppTheme.primaryColor.withValues(alpha: 0.26),
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x99000000),
                        blurRadius: 28,
                        offset: Offset(0, -8),
                      ),
                    ],
                  ),
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                    children: [
                      Center(
                        child: Container(
                          width: 44,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppTheme.secondaryColor.withValues(
                              alpha: 0.42,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (normalizedStatus == 'OPEN') ...[
                        if (requestType == 'INTERCITY')
                          _publishedDriverRoutes(),
                        Row(children: [
                          Expanded(
                              child: Text(
                            '${request?['noBargain'] == true ? 'Без торга · ' : ''}'
                            '${request?['price'] ?? 0} ${rideCurrencySymbol(request)}',
                          )),
                          TextButton(
                            onPressed: _actionBusy ? null : _raiseRequestPrice,
                            child: const Text('Повысить цену'),
                          ),
                        ]),
                      ],
                      if (_loading)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: const LinearProgressIndicator(minHeight: 4),
                        ),
                      _glassHint(
                        icon: Icons.notifications_active_outlined,
                        text: _message,
                        accent: accent,
                      ),
                      const SizedBox(height: 12),
                      if (request != null)
                        _requestRouteCard(
                          fromText: fromText,
                          toText: toText,
                          requestType: requestType,
                          wholeCabin: wholeCabin,
                          seats: seats,
                          paymentText: paymentText,
                          offersCount: offers.length,
                          request: request,
                          manualWarning: manualWarning,
                        ),
                      if (acceptedOffer != null) ...[
                        const SizedBox(height: 12),
                        _driverHero(acceptedOffer, requestType: requestType),
                      ] else if (offers.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _offerSummaryCard(
                          offers: offers,
                          bestPendingOffer: bestPendingOffer,
                          requestType: requestType,
                        ),
                      ],
                      if (request != null) const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              offers.isEmpty
                                  ? 'Поиск предложений'
                                  : 'Найдено ${offers.length} предложений',
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                          if (offers.isNotEmpty)
                            Icon(
                              Icons.tune_rounded,
                              color: scheme.onSurfaceVariant,
                              size: 20,
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (offers.isEmpty)
                        _searchingOffersHero(requestType: requestType),
                      ...offers.where((_) => !useTopOffers).map(
                            (offer) => _offerCard(
                              offer,
                              status: status,
                              requestType: requestType,
                              isBestPrice: bestPendingOffer != null &&
                                  (bestPendingOffer['id'] ?? '').toString() ==
                                      (offer['id'] ?? '').toString(),
                            ),
                          ),
                      if (status == 'DRIVER_ARRIVED') ...[
                        const SizedBox(height: 10),
                        _leavingButton()
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _requestActionButton(
                              label: 'Обновить предложения',
                              icon: Icons.refresh_rounded,
                              onPressed: _loadRequest,
                            ),
                          ),
                          if (!_isFinalStatus(status) &&
                              status != 'IN_PROGRESS') ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: _requestActionButton(
                                label: _actionBusy
                                    ? 'Подождите...'
                                    : 'Отменить заявку',
                                icon: Icons.close_rounded,
                                danger: true,
                                onPressed: _actionBusy ? null : _cancelRequest,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (topOffers.isNotEmpty)
              Positioned(
                  top: 78,
                  left: 16,
                  right: 16,
                  child: PassengerOffersPanel(
                      panelKey:
                          const ValueKey('passenger-top-intercity-offers'),
                      offerCount: topOffers.length,
                      itemBuilder: (_, index) => _intercityOfferTile(
                          topOffers[index],
                          timed: timedOffers &&
                              topOffers[index]['isDirect'] != true))),
          ],
        ),
      ),
    );
  }

  Widget _boardActiveIntercityTripScreen() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final request = _request;
    final offers = _sortOffers(
      List<Map<String, dynamic>>.from(
        (request?['offers'] as List? ?? const []).whereType<Map>().map(
              (offer) => Map<String, dynamic>.from(offer),
            ),
      ),
    );
    final acceptedOffer = _acceptedOfferOf(offers);
    final driver = acceptedOffer?['driver'] is Map
        ? Map<String, dynamic>.from(acceptedOffer!['driver'] as Map)
        : null;
    final driverProfile = driver?['driverProfile'] is Map
        ? Map<String, dynamic>.from(driver!['driverProfile'] as Map)
        : null;
    final rating = driverProfile?['rating'] is Map
        ? Map<String, dynamic>.from(driverProfile!['rating'] as Map)
        : null;
    final fromText = request == null
        ? 'Откуда не указано'
        : formatLocationDisplay(request, isFrom: true).split(',').first.trim();
    final toText = request == null
        ? 'Куда не указано'
        : formatLocationDisplay(request, isFrom: false).split(',').first.trim();
    final driverName = (driver?['name'] ?? 'Водитель не назначен').toString();
    final phone = (driver?['phone'] ?? '').toString();
    final carModel =
        (driverProfile?['carModel'] ?? 'Автомобиль не указан').toString();
    final carNumber = (driverProfile?['carNumber'] ?? '').toString();
    final ratingValue =
        rating?['ratingAvg'] ?? rating?['avg'] ?? rating?['average'];
    final ratingCount = rating?['ratingCount'];
    final ratingText = ratingValue is num && ratingCount != 0
        ? ratingValue.toStringAsFixed(1)
        : '—';
    final status = '${request?['status'] ?? ''}';
    final statusTitle = switch (status) {
      'IN_PROGRESS' => 'Поездка в пути',
      'DRIVER_ARRIVED' => 'Водитель на месте',
      'DRIVER_EN_ROUTE' => 'Водитель едет к вам',
      'ACCEPTED' || 'DRIVER_ASSIGNED' => _requestTypeOf(request) == 'INTERCITY'
          ? 'Водитель собирает пассажиров'
          : 'Водитель назначен',
      'COMPLETED' => 'Поездка завершена',
      'CANCELLED' => 'Поездка отменена',
      _ => 'Обновляем поездку',
    };
    final pickup = request?['pickupProgress'];
    final route =
        pickup is Map && pickup['route'] is Map ? pickup['route'] as Map : null;
    final agreedDeparture = pickup is Map ? pickup['agreedDepartureAt'] : null;
    final departure =
        DateTime.tryParse('${agreedDeparture ?? route?['departureAt']}');
    final departureOffset = (agreedDeparture is String
        ? (request?['departureOffsetMinutes'])
        : (route?['departureOffsetMinutes'])) as num?;
    final departureText = departure == null
        ? 'Время отправления пока не указано'
        : 'Отправление ${formatRouteDeparture(departure, offsetMinutes: departureOffset?.toInt())}';
    final phaseText = switch (status) {
      'ACCEPTED' || 'DRIVER_ASSIGNED' => _requestTypeOf(request) != 'INTERCITY'
          ? 'Водитель принял ваш заказ.'
          : 'Заказ принят, место забронировано. $departureText. ${route == null ? '' : "Забронировано ${(route['seatsTotal'] as num) - (route['seatsAvailable'] as num)} из ${route['seatsTotal']} мест, свободно ${route['seatsAvailable']}."} Водитель ещё не сообщил о выезде к вам.',
      'DRIVER_EN_ROUTE' => _pickupEtaMinutes == null
          ? 'Водитель едет к вам. Время прибытия пока не определено: ожидаем актуальную геопозицию и дорожный маршрут.'
          : 'До приезда около ${_pickupEtaMinutes!.ceil().clamp(1, 9999)} мин. Оценка по дорожному маршруту, без учёта пробок.',
      'DRIVER_ARRIVED' =>
        'Водитель ждёт в точке подачи. Нажмите «Выхожу», когда будете готовы.',
      'IN_PROGRESS' => 'Вы в пути к месту назначения.',
      _ => statusTitle,
    };
    final progress = switch (status) {
      'DRIVER_ARRIVED' => 0.5,
      'IN_PROGRESS' => 0.75,
      'COMPLETED' => 1.0,
      _ => 0.25,
    };
    return Scaffold(
      backgroundColor: isDark ? AppTheme.darkBackground : AppTheme.lightSurface,
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        RidePaymentInstructions(trip: _request),
        VtbTripPaymentPanel(
            api: _api,
            kind: 'INTERCITY',
            tripId: widget.requestId,
            trip: _request),
        PassengerBottomNav(
            currentIndex:
                _isDeliveryRequestType(_requestTypeOf(_request)) ? 2 : 1),
      ]),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: _mapLayer()),
            Positioned(
              top: 12,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  _roundBoardButton(
                    Icons.arrow_back_rounded,
                    onTap: () => goBackOr(context, fallback: '/orders-history'),
                  ),
                  Expanded(
                      child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(18)),
                    child: Text(statusTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: theme.colorScheme.onSurface,
                            fontWeight: FontWeight.w900,
                            fontSize: 16)),
                  )),
                  const SizedBox(width: 46),
                ],
              ),
            ),
            Positioned(
                top: 84,
                right: 16,
                child: _roundBoardButton(Icons.my_location,
                    onTap: () => _fitMap(force: true))),
            DraggableScrollableSheet(
              key: const ValueKey('intercity-active-sheet'),
              controller: _activeSheetController,
              initialChildSize: .42,
              minChildSize: .16,
              maxChildSize: .82,
              snap: true,
              snapSizes: const [.16, .42, .82],
              builder: (context, scrollController) => Container(
                key: const ValueKey('intercity-active-card'),
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: AppTheme.primaryColor.withValues(alpha: 0.12),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 24,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: SingleChildScrollView(
                    controller: scrollController,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                            width: 44,
                            height: 5,
                            margin: const EdgeInsets.only(bottom: 4),
                            decoration: BoxDecoration(
                                color: theme.colorScheme.outlineVariant,
                                borderRadius: BorderRadius.circular(8))),
                        TextButton(
                            onPressed: () => _activeSheetController.animateTo(
                                _activeSheetController.size > 0.6 ? 0.16 : 0.82,
                                duration: const Duration(milliseconds: 250),
                                curve: Curves.easeOut),
                            child: const Text(
                                'Детали поездки · развернуть / свернуть')),
                        if (_pickupDriverPoint == null)
                          const Text(
                              'Геопозиция водителя пока недоступна. Ожидаем обновление GPS.',
                              key: ValueKey(
                                  'intercity-driver-location-unavailable')),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '$fromText — $toText',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.star_rounded,
                              color: Colors.amber,
                              size: 18,
                            ),
                            Text(
                              ratingText,
                              style: TextStyle(
                                color: theme.colorScheme.onSurface,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(phaseText,
                            key: const ValueKey('intercity-pickup-progress')),
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          minHeight: 5,
                          value: progress,
                          borderRadius: BorderRadius.circular(99),
                          color: AppTheme.primaryColor,
                          backgroundColor: AppTheme.primaryColor.withValues(
                            alpha: 0.12,
                          ),
                        ),
                        if (request?['status'] == 'DRIVER_ARRIVED') ...[
                          const SizedBox(height: 10),
                          _leavingButton()
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Container(
                              width: 58,
                              height: 58,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(
                                  colors: [
                                    AppTheme.secondaryColor,
                                    AppTheme.primaryColor,
                                  ],
                                ),
                              ),
                              child: const Icon(
                                Icons.person_rounded,
                                color: Colors.white,
                                size: 32,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    driverName,
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '$carModel\n$carNumber',
                                    style: TextStyle(
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      height: 1.25,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _boardTripMetric('Статус', statusTitle),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                                child: _boardTripMetric('Стоимость',
                                    '${acceptedOffer?['price'] ?? request?['price'] ?? '—'} ${request?['currency'] == 'RUB' ? 'руб.' : 'тг'}')),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            if (phone.isNotEmpty) ...[
                              Expanded(
                                child: _boardOutlinedAction(
                                  Icons.call_rounded,
                                  'Позвонить',
                                  onPressed: () => _callDriver(phone),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: _boardOutlinedAction(
                                Icons.chat_bubble_outline_rounded,
                                'Чат',
                                onPressed: _openIntercityChat,
                              ),
                            ),
                          ],
                        ),
                        if (_canRateDriver)
                          FilledButton.icon(
                              onPressed: _ratingDialogOpen ? null : _rateDriver,
                              icon: const Icon(Icons.star_outline),
                              label: const Text('Оценить водителя')),
                        if (_request?['driverRating'] != null)
                          Text(_request?['driverRatingStatus'] == 'PENDING'
                              ? 'Оценка отправлена на проверку'
                              : 'Ваша оценка: ${_request?['driverRating']} ★'),
                        if (!['IN_PROGRESS', 'COMPLETED', 'CANCELLED']
                            .contains(status))
                          TextButton.icon(
                              onPressed: _actionBusy ? null : _cancelRequest,
                              icon: const Icon(Icons.close),
                              label: const Text('Отменить заявку')),
                        if (_actionError != null) Text(_actionError!),
                      ],
                    )),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _roundBoardButton(IconData icon, {VoidCallback? onTap}) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 16,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Icon(icon, color: AppTheme.primaryColor),
        ),
      ),
    );
  }

  Widget _boardTripMetric(String label, String value) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.primaryColor.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }

  Widget _boardOutlinedAction(
    IconData icon,
    String label, {
    VoidCallback? onPressed,
  }) {
    return OutlinedButton.icon(
      onPressed: onPressed ??
          () async {
            await Clipboard.setData(ClipboardData(text: label));
            if (!mounted) return;
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('$label скопировано')));
          },
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        side: const BorderSide(color: AppTheme.primaryColor),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}
