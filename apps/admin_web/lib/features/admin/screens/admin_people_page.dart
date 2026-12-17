import 'package:dio/dio.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/api/admin_api_client.dart';
import 'admin_dashboard_page.dart';
import 'driver_review_tools.dart';

const recordStatuses = {
  'PENDING': 'На проверке',
  'APPROVED': 'Одобрен',
  'ACTIVE': 'Активен',
  'REJECTED': 'Отклонён',
  'VERIFIED': 'Пройдена',
  'READY': 'Ожидает записи',
  'PROCESSING': 'Обрабатывается',
  'FAILED': 'Ошибка обработки',
  'REVIEW': 'Нужна проверка',
  'EXPIRED': 'Срок истёк',
  'CREATED': 'Создан',
  'SEARCHING_DRIVER': 'Поиск водителя',
  'OPEN': 'Поиск предложений',
  'ACCEPTED': 'Водитель выбран',
  'DRIVER_ASSIGNED': 'Водитель назначен',
  'DRIVER_EN_ROUTE': 'Водитель едет',
  'DRIVER_ARRIVED': 'Водитель прибыл',
  'IN_PROGRESS': 'В пути',
  'COMPLETED': 'Завершён',
  'CANCELLED': 'Отменён'
};
const recordModes = {
  'CITY': 'Городская поездка',
  'CITY_FIXED': 'Городская поездка',
  'CITY_AUCTION': 'Городской аукцион',
  'INTERCITY': 'Межгород',
  'CARGO': 'Грузовые',
  'DELIVERY': 'Доставка',
  'DELIVERY_CITY': 'Доставка по городу',
  'DELIVERY_INTERCITY': 'Междугородняя доставка',
  'DELIVERY_RF': 'Доставка по РФ'
};
String recordRole(Map user) => user['role'] == 'ADMIN'
    ? 'Администратор'
    : user['driverProfile'] != null || user['role'] == 'DRIVER'
        ? 'Водитель'
        : 'Пассажир';
String recordTime(dynamic raw) {
  final d = DateTime.tryParse('$raw')?.toUtc().add(const Duration(hours: 5));
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String recordError(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map) {
      final message = data['message'];
      if (message is String &&
          message.length < 500 &&
          RegExp('[А-Яа-яЁё]').hasMatch(message)) {
        return message;
      }
    }
  }
  return 'Не удалось выполнить действие. Проверьте права доступа и соединение, затем повторите.';
}

String recordMoney(dynamic value, String currency) =>
    '${(num.tryParse('$value') ?? 0).toStringAsFixed(2)} ${currency == 'RUB' ? '₽' : '₸'}';
Widget recordSection(
        BuildContext context, String title, List<Widget> children) =>
    Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 14),
                  ...children
                ])));
Widget recordLine(String label, dynamic value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Wrap(spacing: 12, children: [
      SizedBox(
          width: 180,
          child: Text(label, style: const TextStyle(color: Colors.blueGrey))),
      SelectableText(
          value == null || '$value'.isEmpty ? 'Не указано' : '$value')
    ]));
Future<String?> recordReason(BuildContext context, String title) async {
  String reason = '';
  return showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
                  title: Text(title),
                  content: SizedBox(
                      width: 460,
                      child: TextField(
                          minLines: 2,
                          maxLines: 4,
                          onChanged: (v) => update(() => reason = v),
                          decoration: const InputDecoration(
                              labelText: 'Причина действия',
                              helperText:
                                  'Не менее 5 символов. Сохранится в истории.'))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('Назад')),
                    FilledButton(
                        onPressed: reason.trim().length < 5
                            ? null
                            : () => Navigator.pop(dialog, reason.trim()),
                        child: const Text('Подтвердить'))
                  ])));
}

Future<void> _openDriverChat(BuildContext context, String driverId) async {
  try {
    final result = await AdminApiClient.instance
        .get('/admin/drivers/$driverId/whatsapp-dialog');
    if (!context.mounted) return;
    final data = result.data as Map;
    await Navigator.pushNamed(context, '/whatsapp-dialogs', arguments: data);
  } catch (error) {
    if (!context.mounted) return;
    final unavailable = error is DioException &&
        {409, 503}.contains(error.response?.statusCode);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(recordError(error)),
      action: unavailable
          ? SnackBarAction(
              label: 'Канал WhatsApp',
              onPressed: () => Navigator.pushNamed(context, '/whatsapp'),
            )
          : null,
    ));
  }
}

String _driverRejectionResult(dynamic data) {
  return data is Map && data['pushAccepted'] == true
      ? 'Анкета возвращена. Пуш принят сервисом уведомлений.'
      : 'Анкета возвращена. Отправку пуша подтвердить не удалось.';
}

class AdminPeoplePage extends StatefulWidget {
  const AdminPeoplePage(
      {super.key, this.drivers = false, this.reviewOnly = false});
  final bool drivers;
  final bool reviewOnly;
  @override
  State<AdminPeoplePage> createState() => _AdminPeoplePageState();
}

class _AdminPeoplePageState extends State<AdminPeoplePage> {
  final _search = TextEditingController();
  Timer? _debounce;
  Map<String, dynamic> _filter = {};
  List<dynamic> _items = [];
  bool _loading = true, _initialized = false;
  String? _error;
  int _skip = 0, _total = 0, _request = 0;
  List<Map<String, dynamic>> _locations = [];

  Future<void> _loadLocations() async {
    try {
      final response = await AdminApiClient.instance.get(
          '/admin/people/locations',
          query: {if (widget.drivers) 'kind': 'driver'});
      if (mounted) {
        setState(() => _locations = (response.data as List?)
                ?.map((row) => Map<String, dynamic>.from(row as Map))
                .toList() ??
            []);
      }
    } catch (_) {
      // The directory remains usable while the location list is unavailable.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _filter = {
        ...((ModalRoute.of(context)?.settings.arguments as Map?)
                ?.cast<String, dynamic>() ??
            {}),
        if (!widget.reviewOnly) 'sort': 'city',
        if (widget.drivers) 'kind': 'driver',
        if (widget.reviewOnly) 'driverStatus': 'PENDING',
      };
      if (widget.reviewOnly) _filter.remove('approved');
      _search.text = '${_filter.remove('search') ?? ''}';
      _load();
      if (!widget.reviewOnly) _loadLocations();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  bool _manageDrivers = false;
  bool _contactDrivers = false;
  bool _reviewBusy = false;

  Future<void> _reviewDriver(String driverId, {required bool reject}) async {
    if (_reviewBusy) return;
    setState(() => _reviewBusy = true);
    try {
      final data =
          reject ? await driverRejectionDialog(context) : <String, dynamic>{};
      if (data == null || !mounted) return;
      final result = await AdminApiClient.instance.post(
        '/admin/drivers/$driverId/${reject ? 'reject' : 'approve'}',
        data: data,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            reject ? _driverRejectionResult(result.data) : 'Водитель одобрен'),
      ));
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(recordError(error))));
      }
    } finally {
      if (mounted) setState(() => _reviewBusy = false);
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final query = {
        ..._filter,
        'search': _search.text.trim(),
        'skip': _skip,
        'take': 30,
      };
      Future<Response<dynamic>> fetch() =>
          AdminApiClient.instance.get('/admin/people', query: query);
      Response<dynamic> r;
      try {
        r = await fetch();
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (status != 502 &&
            status != 503 &&
            status != 504 &&
            error.type != DioExceptionType.connectionError) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted || request != _request) return;
        r = await fetch();
      }
      if (mounted && request == _request) {
        setState(() {
          _items = r.data['items'] as List;
          _manageDrivers = r.data['permissions']?['manageDrivers'] == true;
          _contactDrivers = r.data['permissions']?['contactDrivers'] == true;
          _total = (r.data['total'] as num).toInt();
        });
      }
    } catch (e) {
      if (mounted && request == _request) {
        setState(() => _error = recordError(e));
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _change(String key, dynamic value) {
    setState(() {
      if (value == null || value == '') {
        _filter.remove(key);
      } else {
        _filter[key] = value;
      }
      _skip = 0;
    });
    _load();
  }

  String get _reviewStatus => _filter['approved'] == 'true'
      ? 'APPROVED'
      : _filter['driverStatus'] ?? 'PENDING';

  void _selectReviewStatus(String status) {
    if (status == _reviewStatus) return;
    setState(() {
      _filter.remove('approved');
      _filter.remove('driverStatus');
      if (status == 'APPROVED') {
        _filter['approved'] = 'true';
      } else {
        _filter['driverStatus'] = status;
      }
      _skip = 0;
      _items = [];
      _total = 0;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) => AdminShell(
      title: widget.reviewOnly
          ? 'Водители на проверке'
          : widget.drivers
              ? 'Водители'
              : 'Пользователи',
      subtitle: widget.reviewOnly
          ? 'Откройте документы и примите решение по анкете.'
          : widget.drivers
              ? 'Все водители: одобренные, на проверке и отклонённые. Поиск по имени, телефону или автомобилю.'
              : 'Найдите человека по имени или телефону и откройте его карточку.',
      child: ListView(children: [
        if (widget.reviewOnly)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in const {
                  'PENDING': 'Ожидающие',
                  'APPROVED': 'Одобренные',
                  'REJECTED': 'Отклонённые',
                }.entries)
                  ChoiceChip(
                    label: Text(option.value),
                    selected: _reviewStatus == option.key,
                    onSelected: (_) => _selectReviewStatus(option.key),
                  ),
              ],
            ),
          ),
        recordSection(context, 'Поиск и фильтры', [
          TextField(
              controller: _search,
              decoration: InputDecoration(
                  labelText: widget.drivers
                      ? 'Имя, телефон, госномер или модель автомобиля'
                      : 'Имя или телефон',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: IconButton(
                      tooltip: 'Очистить поиск',
                      onPressed: () {
                        _search.clear();
                        _skip = 0;
                        _load();
                      },
                      icon: const Icon(Icons.close))),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), () {
                  _skip = 0;
                  _load();
                });
              },
              onSubmitted: (_) {
                _skip = 0;
                _load();
              }),
          const SizedBox(height: 14),
          Wrap(spacing: 12, runSpacing: 12, children: [
            if (!widget.reviewOnly)
              ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 290),
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: _filter['cityId'] ?? '',
                    items: [
                      const DropdownMenuItem(
                          value: '', child: Text('Все города')),
                      const DropdownMenuItem(
                          value: 'UNKNOWN', child: Text('Город не определён')),
                      for (final city in _locations)
                        DropdownMenuItem(
                            value: city['id'] as String,
                            child: Text(
                                '${city['name']}${city['region'] == null ? '' : ' · ${city['region']}'}',
                                overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (value) => _change('cityId', value),
                  )),
            if (!widget.drivers)
              DropdownButton<String>(
                  value: _filter['kind'] ?? '',
                  items: const [
                    DropdownMenuItem(
                        value: '', child: Text('Все пользователи')),
                    DropdownMenuItem(
                        value: 'passenger', child: Text('Пассажиры')),
                    DropdownMenuItem(value: 'driver', child: Text('Водители'))
                  ],
                  onChanged: (v) => _change('kind', v)),
            if (widget.drivers && !widget.reviewOnly)
              DropdownButton<String>(
                  value: _filter['driverStatus'] ?? '',
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('Все статусы')),
                    for (final s in [
                      'PENDING',
                      'APPROVED',
                      'ACTIVE',
                      'REJECTED'
                    ])
                      DropdownMenuItem(
                          value: s, child: Text(recordStatuses[s]!))
                  ],
                  onChanged: (v) => _change('driverStatus', v)),
            OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Обновить')),
            if (_filter.containsKey('from'))
              InputChip(
                  label: const Text('Период с главной страницы'),
                  onDeleted: () {
                    _filter.remove('from');
                    _filter.remove('to');
                    _skip = 0;
                    _load();
                  })
          ]),
        ]),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          recordSection(context, 'Не удалось загрузить список', [
            Text(_error!),
            TextButton(onPressed: _load, child: const Text('Повторить'))
          ]),
        if (!_loading && _error == null)
        recordSection(context, 'Найдено: $_total', [
          if (_items.isEmpty)
            const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                    'По этим условиям никто не найден. Попробуйте изменить поиск или убрать фильтры.')),
          for (final raw in _items)
            Builder(builder: (context) {
              final u = Map<String, dynamic>.from(raw as Map);
              final d = u['driverProfile'] as Map?;
              final name = '${u['name'] ?? 'Без имени'}';
              return Card(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          leading: CircleAvatar(
                              child: Icon(d == null
                                  ? Icons.person_outline
                                  : Icons.directions_car)),
                          title: Text(name,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                              '${u['phone']} • ${u['city']?['name'] ?? 'Город не указан'}\n${d == null ? recordRole(u) : 'Водитель • ${recordStatuses[d['status']] ?? d['status']}'}${d == null ? '' : ' • ${d['carModel'] ?? 'Автомобиль не указан'} ${d['carNumber'] ?? ''}'}${u['blockedAt'] != null ? ' • Заблокирован' : ''}'),
                          isThreeLine: true,
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () async {
                            await Navigator.pushNamed(
                                context, '/person/${u['id']}');
                            if (mounted && widget.reviewOnly) await _load();
                          },
                        ),
                        if (widget.reviewOnly && d != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                    onPressed: () => openDriverDocuments(
                                        context, '${u['id']}'),
                                    icon: const Icon(Icons.folder_open),
                                    label: const Text('Документы')),
                                if (_contactDrivers)
                                  OutlinedButton.icon(
                                      onPressed: () => _openDriverChat(
                                          context, '${d['id']}'),
                                      icon: const Icon(Icons.chat_outlined),
                                      label: const Text('WhatsApp')),
                                if (_manageDrivers &&
                                    d['status'] == 'PENDING') ...[
                                  FilledButton(
                                      onPressed: _reviewBusy
                                          ? null
                                          : () => _reviewDriver('${d['id']}',
                                              reject: false),
                                      child: const Text('Одобрить')),
                                  OutlinedButton(
                                      onPressed: _reviewBusy
                                          ? null
                                          : () => _reviewDriver('${d['id']}',
                                              reject: true),
                                      child: const Text('Отклонить')),
                                ],
                              ],
                            ),
                          ),
                      ]));
            }),
          const SizedBox(height: 12),
          Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(_total == 0
                    ? 'Нет записей'
                    : '${_skip + 1}–${(_skip + _items.length).clamp(0, _total)} из $_total'),
                OutlinedButton(
                    onPressed: _loading || _skip == 0
                        ? null
                        : () {
                            _skip = (_skip - 30).clamp(0, _total);
                            _load();
                          },
                    child: const Text('Назад')),
                OutlinedButton(
                    onPressed: _loading || _skip + 30 >= _total
                        ? null
                        : () {
                            _skip += 30;
                            _load();
                          },
                    child: const Text('Далее'))
              ])
        ])
      ]));
}

class AdminPersonPage extends StatefulWidget {
  const AdminPersonPage({super.key, required this.userId});
  final String userId;
  @override
  State<AdminPersonPage> createState() => _AdminPersonPageState();
}

class _AdminPersonPageState extends State<AdminPersonPage> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = false;
  int _tab = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r =
          await AdminApiClient.instance.get('/admin/people/${widget.userId}');
      if (mounted) {
        setState(() => _data = Map<String, dynamic>.from(r.data as Map));
      }
    } catch (e) {
      if (mounted) setState(() => _error = recordError(e));
    }
  }

  Future<void> _action(String path, Map<String, dynamic> data,
      {bool patch = false, String success = 'Изменения сохранены'}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (patch) {
        await AdminApiClient.instance.patch(path, data: data);
      } else {
        await AdminApiClient.instance.post(path, data: data);
      }
      if (!mounted) return;
      await _load();
      if (mounted && _error == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = recordError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit() async {
    final u = _data!['user'] as Map;
    final originalName = '${u['name'] ?? ''}'.trim();
    final originalPhone = '${u['phone'] ?? ''}'.trim();
    final originalCity = '${u['city']?['name'] ?? ''}';
    String name = originalName, phone = originalPhone, reason = '';
    String? cityId = u['cityId'];
    Map<String, dynamic> changedFields() => {
          if (name.trim() != originalName) 'name': name.trim(),
          if (phone.trim() != originalPhone) 'phone': phone.trim(),
          if (cityId != u['cityId']) 'cityId': cityId,
        };
    bool cityValid = true;
    final values = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialog) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: const Text('Изменить данные пользователя'),
                    content: SizedBox(
                        width: 480,
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              TextFormField(
                                  initialValue: name,
                                  onChanged: (v) => update(() => name = v),
                                  textCapitalization: TextCapitalization.words,
                                  maxLength: 100,
                                  decoration: InputDecoration(
                                      labelText: 'ФИО',
                                      hintText: 'Иванов Олег Сергеевич',
                                      helperMaxLines: 2,
                                      helperText: u['driverProfile'] != null
                                          ? 'Для Kaspi укажите фамилию, имя и отчество как в удостоверении.'
                                          : 'Укажите фамилию, имя и отчество, если оно есть.')),
                              const SizedBox(height: 12),
                              TextFormField(
                                  initialValue: phone,
                                  onChanged: (v) => update(() => phone = v),
                                  keyboardType: TextInputType.phone,
                                  decoration: const InputDecoration(
                                      labelText: 'Телефон, начиная с +7')),
                              const SizedBox(height: 12),
                              Autocomplete<Map<String, dynamic>>(
                                  initialValue:
                                      TextEditingValue(text: originalCity),
                                  displayStringForOption: (o) =>
                                      '${o['name']} • ${o['countryCode']} ${o['region'] ?? ''}',
                                  optionsBuilder: (value) async {
                                    if (value.text.trim().length < 2) {
                                      return const <Map<String, dynamic>>[];
                                    }
                                    try {
                                      final r = await AdminApiClient.instance
                                          .get('/admin/people-cities', query: {
                                        'search': value.text.trim()
                                      });
                                      return r.data is List
                                          ? (r.data as List).map((x) =>
                                              Map<String, dynamic>.from(
                                                  x as Map))
                                          : const <Map<String, dynamic>>[];
                                    } catch (_) {
                                      return const <Map<String, dynamic>>[];
                                    }
                                  },
                                  onSelected: (o) => update(() {
                                        cityId = o['id'];
                                        cityValid = true;
                                      }),
                                  fieldViewBuilder: (context, controller, focus,
                                          submit) =>
                                      TextField(
                                          controller: controller,
                                          focusNode: focus,
                                          onChanged: (v) => update(() {
                                                cityValid = v.trim().isEmpty ||
                                                    v.trim() == originalCity;
                                                if (cityValid) {
                                                  cityId = v.trim().isEmpty
                                                      ? null
                                                      : u['cityId'];
                                                }
                                              }),
                                          decoration: InputDecoration(
                                              labelText:
                                                  'Город — выберите из подсказки',
                                              helperText: cityValid
                                                  ? null
                                                  : 'Выберите город из списка'))),
                              const SizedBox(height: 12),
                              TextField(
                                  onChanged: (v) => update(() => reason = v),
                                  decoration: const InputDecoration(
                                      labelText: 'Причина изменения',
                                      helperText:
                                          'При смене телефона пользователь войдёт заново.'))
                            ]))),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('Отмена')),
                      FilledButton(
                          onPressed: reason.trim().length < 5 ||
                                  !cityValid ||
                                  name.trim().length < 2 ||
                                  changedFields().isEmpty
                              ? null
                              : () => Navigator.pop(dialog, {
                                    'fields': changedFields(),
                                    'reason': reason.trim()
                                  }),
                          child: const Text('Сохранить'))
                    ])));
    if (values != null) {
      await _action('/admin/people/${widget.userId}', values, patch: true);
    }
  }

  Future<void> _editDriver() async {
    final d = _data!['user']['driverProfile'] as Map;
    String car = '${d['carModel'] ?? ''}',
        plate = '${d['carNumber'] ?? ''}',
        reason = '';
    final flags = <String, bool>{
      for (final key in [
        'acceptCityFixed',
        'acceptCityAuction',
        'acceptIntercity',
        'acceptDelivery',
        'acceptCargo'
      ])
        key: d[key] == true,
      'hasCheckers': d['priorityFlags']?['hasCheckers'] == true,
      'hasBranding': d['priorityFlags']?['hasBranding'] == true
    };
    final values = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialog) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: const Text('Настройки водителя'),
                    content: SizedBox(
                        width: 520,
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              TextFormField(
                                  initialValue: car,
                                  onChanged: (v) => car = v,
                                  decoration: const InputDecoration(
                                      labelText: 'Марка и модель автомобиля')),
                              const SizedBox(height: 12),
                              TextFormField(
                                  initialValue: plate,
                                  onChanged: (v) => plate = v,
                                  decoration: const InputDecoration(
                                      labelText: 'Госномер')),
                              const SizedBox(height: 12),
                              const Text(
                                  'Изменение автомобиля потребует повторной сверки документов. Во время активной поездки менять автомобиль нельзя.'),
                              SwitchListTile(
                                  title: const Text('Городские поездки'),
                                  value: flags['acceptCityFixed'] == true ||
                                      flags['acceptCityAuction'] == true,
                                  onChanged: (v) => update(() {
                                        flags['acceptCityFixed'] = v;
                                        flags['acceptCityAuction'] = v;
                                      })),
                              for (final entry in {
                                'acceptIntercity': 'Межгород',
                                'acceptDelivery': 'Доставка',
                                'acceptCargo': 'Грузовые'
                              }.entries)
                                SwitchListTile(
                                    title: Text(entry.value),
                                    value: flags[entry.key]!,
                                    onChanged: (v) =>
                                        update(() => flags[entry.key] = v)),
                              for (final entry in {
                                'hasCheckers': 'Есть шашки',
                                'hasBranding': 'Есть брендирование'
                              }.entries)
                                SwitchListTile(
                                    title: Text(entry.value),
                                    value: flags[entry.key]!,
                                    onChanged: (v) =>
                                        update(() => flags[entry.key] = v)),
                              TextField(
                                  onChanged: (v) => update(() => reason = v),
                                  decoration: const InputDecoration(
                                      labelText: 'Причина изменения'))
                            ]))),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('Отмена')),
                      FilledButton(
                          onPressed: reason.trim().length < 5
                              ? null
                              : () => Navigator.pop(dialog, {
                                    'fields': {
                                      ...flags,
                                      if (car.trim().isNotEmpty)
                                        'carModel': car.trim(),
                                      if (plate.trim().isNotEmpty)
                                        'carNumber': plate.trim()
                                    },
                                    'reason': reason.trim()
                                  }),
                          child: const Text('Сохранить'))
                    ])));
    if (values != null) {
      await _action('/admin/people/${widget.userId}/driver', values,
          patch: true);
    }
  }

  Future<void> _documents() => openDriverDocuments(context, widget.userId);

  Future<void> _changeDriverStatus(Map driver) async {
    final current =
        driver['status'] == 'APPROVED' ? 'ACTIVE' : driver['status'];
    const actions = {
      'PENDING': ('Вернуть на проверку', 'return-to-review'),
      'REJECTED': ('Отклонить', 'reject'),
    };
    final status = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Изменить статус водителя'),
        children: [
          for (final entry in actions.entries)
            if (entry.key != current)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialog, entry.key),
                child: Text(entry.value.$1),
              ),
        ],
      ),
    );
    if (status == null || !mounted) return;
    final (label, action) = actions[status]!;
    if (status == 'REJECTED') {
      final decision = await driverRejectionDialog(context);
      if (!mounted || decision == null) return;
      await _action('/admin/drivers/${driver['id']}/$action', decision);
      return;
    }
    final reason = await recordReason(context, '$label?');
    if (reason == null || !mounted) return;
    await _action('/admin/drivers/${driver['id']}/$action', {'reason': reason});
  }

  Future<void> _block() async {
    final blocked = _data!['user']['blockedAt'] != null;
    final reason = await recordReason(
        context,
        blocked
            ? 'Разблокировать пользователя?'
            : 'Заблокировать пользователя?');
    if (reason != null) {
      await _action(
          '/admin/people/${widget.userId}',
          {
            'fields': {'blocked': !blocked},
            'reason': reason
          },
          patch: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = _data?['user'] as Map?, d = u?['driverProfile'] as Map?;
    return AdminShell(
        title: u?['name'] ?? 'Карточка пользователя',
        subtitle: 'Профиль, заказы, операции и проверки — в одном месте.',
        child: ListView(children: [
          Wrap(spacing: 12, runSpacing: 8, children: [
            TextButton.icon(
                onPressed: () => Navigator.canPop(context)
                    ? Navigator.pop(context)
                    : Navigator.pushReplacementNamed(context, '/users'),
                icon: const Icon(Icons.arrow_back),
                label: const Text('К списку')),
            OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Обновить')),
            if (u != null) ...[
              FilledButton.icon(
                  onPressed: _busy ? null : _edit,
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Изменить данные')),
              if (d != null &&
                  _data!['permissions']['manageDrivers'] == true) ...[
                if (d['manuallyApprovedAt'] == null || d['status'] != 'ACTIVE')
                  FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _action('/admin/drivers/${d['id']}/approve', {},
                            success: 'Водитель одобрен'),
                    icon: const Icon(Icons.check),
                    label: const Text('Одобрить'),
                  ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _editDriver,
                  icon: const Icon(Icons.tune),
                  label: const Text('Настройки водителя'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _changeDriverStatus(d),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Изменить статус'),
                ),
              ],
              OutlinedButton(
                  onPressed: _busy ? null : _block,
                  child: Text(u['blockedAt'] == null
                      ? 'Заблокировать'
                      : 'Разблокировать'))
            ]
          ]),
          const SizedBox(height: 16),
          if (_error != null) Text(_error!),
          if (u == null && _error == null) const LinearProgressIndicator(),
          if (u != null) ...[
            recordSection(context, '${u['name']} • ${recordRole(u)}', [
              recordLine('Телефон', u['phone']),
              recordLine('Город', u['city']?['name']),
              recordLine('Дата регистрации', recordTime(u['createdAt'])),
              recordLine('Доступ',
                  u['blockedAt'] == null ? 'Разрешён' : 'Заблокирован'),
              if (d != null) ...[
                recordLine(
                    'Статус водителя',
                    d['status'] == 'ACTIVE' && d['manuallyApprovedAt'] != null
                        ? 'Одобрен вручную'
                        : recordStatuses[d['status']] ?? d['status']),
                recordLine('Автомобиль',
                    '${d['carModel'] ?? 'Не указан'} • ${d['carNumber'] ?? 'Номер не указан'}'),
                recordLine('На линии',
                    d['online']?['isOnline'] == true ? 'Да' : 'Нет'),
                recordLine('Причина отклонения', d['rejectionReason'])
              ]
            ]),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var i = 0; i < 3; i++)
                ChoiceChip(
                    label: Text(['Заказы', 'Операции', 'Рефералы'][i]),
                    selected: _tab == i,
                    onSelected: (_) => setState(() => _tab = i))
            ]),
            const SizedBox(height: 16),
            if (_tab == 0) AdminTripList(userId: widget.userId),
            if (_tab == 1)
              recordSection(context, 'Кошелёк и операции', [
                if (_data!['permissions']['finance'] != true)
                  const Text('Нет доступа к финансовой информации.')
                else ...[
                  recordLine('Деньги, тенге',
                      recordMoney(_data!['wallet']?['money'], 'KZT')),
                  recordLine('Бонусы, тенге',
                      recordMoney(_data!['wallet']?['bonus'], 'KZT')),
                  recordLine('Деньги, рубли',
                      recordMoney(_data!['wallet']?['moneyRub'], 'RUB')),
                  recordLine('Реферальные средства',
                      recordMoney(_data!['wallet']?['referralMoney'], 'KZT')),
                  AdminRecordFeed(
                      path: '/admin/people/${widget.userId}/transactions')
                ]
              ]),
            if (_tab == 2)
              recordSection(context, 'Реферальная система', [
                recordLine('Код приглашения', _data!['referrals']['code']),
                recordLine('Приглашено людей', _data!['referrals']['invited']),
                AdminInviteList(userId: widget.userId),
                recordLine(
                    'Кто пригласил', _data!['referrals']['referrer']?['name']),
                if (_data!['referrals']['referrer'] != null)
                  TextButton(
                      onPressed: () => Navigator.pushNamed(context,
                          '/person/${_data!['referrals']['referrer']['id']}'),
                      child: const Text('Открыть пригласившего'))
              ]),
            if (d != null)
              recordSection(context, 'Работа водителя', [
                recordLine('Рейтинг',
                    '${d['rating']?['ratingAvg'] ?? 5} • оценок: ${d['rating']?['ratingCount'] ?? 0}'),
                recordLine(
                    'Оценка активности', d['serviceStats']?['activityScore']),
                recordLine('Топливный бонус до',
                    recordTime(d['fuelBonus']?['bonusActiveUntil'])),
                OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            final reason = await recordReason(context,
                                'Включить топливный бонус на 24 часа?');
                            if (reason != null) {
                              await _action(
                                  '/admin/drivers/${d['id']}/fuel-bonus',
                                  {'hours': 24, 'reason': reason});
                            }
                          },
                    icon: const Icon(Icons.local_gas_station_outlined),
                    label: const Text('Топливный бонус на 24 часа')),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                      onPressed: _busy ? null : _documents,
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Документы водителя')),
                  if (_data?['permissions']?['contactDrivers'] == true)
                    OutlinedButton.icon(
                      onPressed: () => _openDriverChat(context, '${d['id']}'),
                      icon: const Icon(Icons.chat_outlined),
                      label: const Text('Открыть WhatsApp'),
                    ),
                ]),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final entry in {
                    'Городские поездки': d['acceptCityFixed'] == true ||
                        d['acceptCityAuction'] == true,
                    'Межгород': d['acceptIntercity'] == true,
                    'Доставка': d['acceptDelivery'] == true,
                    'Грузовые': d['acceptCargo'] == true
                  }.entries)
                    Chip(
                        avatar: Icon(
                            entry.value
                                ? Icons.check_circle
                                : Icons.cancel_outlined,
                            size: 18),
                        label: Text(entry.key))
                ]),
                const SizedBox(height: 12),
              ]),
          ]
        ]));
  }
}

class AdminTripRegisterPage extends StatelessWidget {
  const AdminTripRegisterPage({super.key});
  @override
  Widget build(BuildContext context) => AdminShell(
      title: 'Заказы и поездки',
      subtitle:
          'Все режимы. Откройте заказ, чтобы посмотреть детали и доступные действия.',
      child: ListView(children: [
        AdminTripList(
            filter: (ModalRoute.of(context)?.settings.arguments as Map?)
                    ?.cast<String, dynamic>() ??
                {})
      ]));
}

class AdminTripList extends StatefulWidget {
  const AdminTripList({super.key, this.userId, this.filter = const {}});
  final String? userId;
  final Map<String, dynamic> filter;
  @override
  State<AdminTripList> createState() => _AdminTripListState();
}

class _AdminTripListState extends State<AdminTripList> {
  List<dynamic> _items = [];
  int _skip = 0, _total = 0;
  bool _loading = true;
  String? _error;
  String _status = '';
  @override
  void initState() {
    super.initState();
    _status = '${widget.filter['status'] ?? ''}';
    if (!['', 'ACTIVE', 'COMPLETED', 'CANCELLED', 'EXPIRED_GROUP']
        .contains(_status)) {
      _status = '';
    }
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await AdminApiClient.instance.get(
          widget.userId == null
              ? '/admin/trip-register'
              : '/admin/people/${widget.userId}/trips',
          query: {
            ...widget.filter,
            'status': _status,
            'skip': _skip,
            'take': 20
          });
      if (mounted) {
        setState(() {
          _items = r.data['items'] as List;
          _total = (r.data['total'] as num).toInt();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = recordError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(Map row) async {
    await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
                title: Text(recordModes[row['mode']] ?? 'Заказ'),
                content: SizedBox(
                    width: 600,
                    child: SingleChildScrollView(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                          recordLine('Состояние',
                              recordStatuses[row['status']] ?? row['status']),
                          recordLine('Откуда', row['origin']),
                          recordLine('Куда', row['destination']),
                          recordLine('Создан', recordTime(row['createdAt'])),
                          recordLine(
                              'Отправление', recordTime(row['departure'])),
                          recordLine('Стоимость',
                              recordMoney(row['price'], '${row['currency']}')),
                          recordLine('Пассажир',
                              '${row['passengerName'] ?? 'Не указан'} • ${row['passengerPhone'] ?? ''}'),
                          if (row['passengerId'] != null)
                            TextButton(
                                onPressed: () {
                                  Navigator.pop(dialog);
                                  Navigator.pushNamed(
                                      context, '/person/${row['passengerId']}');
                                },
                                child: const Text('Карточка пассажира')),
                          recordLine('Водитель',
                              '${row['driverName'] ?? 'Не назначен'} • ${row['driverPhone'] ?? ''}'),
                          if (row['driverUserId'] != null)
                            TextButton(
                                onPressed: () {
                                  Navigator.pop(dialog);
                                  Navigator.pushNamed(context,
                                      '/person/${row['driverUserId']}');
                                },
                                child: const Text('Карточка водителя')),
                          ExpansionTile(
                              title:
                                  const Text('Номер обращения для поддержки'),
                              children: [SelectableText('${row['id']}')])
                        ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('Закрыть')),
                  if (![
                    'IN_PROGRESS',
                    'COMPLETED',
                    'CANCELLED',
                    'EXPIRED',
                    'REJECTED'
                  ].contains(row['status']))
                    OutlinedButton(
                        onPressed: () async {
                          final reason = await recordReason(context,
                              'Отменить заказ? Бонусы вернутся по правилам заказа.');
                          if (reason == null || !mounted) return;
                          try {
                            await AdminApiClient.instance.post(
                                '/admin/trip-register/${row['source']}/${row['id']}/cancel',
                                data: {'reason': reason});
                            if (dialog.mounted) Navigator.pop(dialog);
                            await _load();
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(recordError(e))));
                            }
                          }
                        },
                        child: const Text('Отменить заказ'))
                ]));
  }

  @override
  Widget build(BuildContext context) =>
      recordSection(context, 'Заказы: $_total', [
        Wrap(spacing: 12, children: [
          DropdownButton<String>(
              value: _status,
              items: [
                const DropdownMenuItem(value: '', child: Text('Все состояния')),
                for (final s in [
                  'ACTIVE',
                  'COMPLETED',
                  'CANCELLED',
                  'EXPIRED_GROUP'
                ])
                  DropdownMenuItem(
                      value: s,
                      child: Text({
                            'ACTIVE': 'Активные',
                            'EXPIRED_GROUP': 'Истёкшие / отклонённые'
                          }[s] ??
                          recordStatuses[s]!))
              ],
              onChanged: (v) {
                _status = v ?? '';
                _skip = 0;
                _load();
              }),
          TextButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Обновить'))
        ]),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (!_loading && _items.isEmpty)
          const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Заказов по выбранным условиям нет.')),
        for (final raw in _items)
          Builder(builder: (context) {
            final row = raw as Map;
            return ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                leading: const Icon(Icons.route_outlined),
                title: Text('${row['origin']} → ${row['destination']}'),
                subtitle: Text(
                    '${recordModes[row['mode']] ?? row['mode']} • ${recordStatuses[row['status']] ?? row['status']}\n${recordTime(row['createdAt'])} • ${recordMoney(row['price'], '${row['currency']}')}'),
                isThreeLine: true,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(row));
          }),
        Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Показано ${_items.length} из $_total'),
              OutlinedButton(
                  onPressed: _loading || _skip == 0
                      ? null
                      : () {
                          _skip = (_skip - 20).clamp(0, _total);
                          _load();
                        },
                  child: const Text('Назад')),
              OutlinedButton(
                  onPressed: _loading || _skip + 20 >= _total
                      ? null
                      : () {
                          _skip += 20;
                          _load();
                        },
                  child: const Text('Далее'))
            ])
      ]);
}

class AdminRecordFeed extends StatefulWidget {
  const AdminRecordFeed({super.key, required this.path});
  final String path;
  @override
  State<AdminRecordFeed> createState() => _AdminRecordFeedState();
}

class _AdminRecordFeedState extends State<AdminRecordFeed> {
  List<dynamic> _items = [];
  int _skip = 0, _total = 0;
  bool _loading = true;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await AdminApiClient.instance
          .get(widget.path, query: {'skip': _skip, 'take': 20});
      if (mounted) {
        setState(() {
          _items = r.data['items'] as List;
          _total = (r.data['total'] as num).toInt();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = recordError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (!_loading && _items.isEmpty) const Text('Операций пока нет.'),
        for (final r in _items)
          ListTile(
              leading: Icon(r['direction'] == 'CREDIT'
                  ? Icons.south_west
                  : Icons.north_east),
              title: Text(
                  '${r['direction'] == 'CREDIT' ? 'Начисление' : 'Списание'} • ${recordMoney(r['amount'], '${r['currency']}')}'),
              subtitle: Text(
                  '${r['note'] ?? _transactionName('${r['type']}')}\n${recordTime(r['createdAt'])}')),
        Wrap(spacing: 8, children: [
          Text('Операций: $_total'),
          TextButton(
              onPressed: _skip == 0 || _loading
                  ? null
                  : () {
                      _skip -= 20;
                      _load();
                    },
              child: const Text('Назад')),
          TextButton(
              onPressed: _skip + 20 >= _total || _loading
                  ? null
                  : () {
                      _skip += 20;
                      _load();
                    },
              child: const Text('Далее'))
        ])
      ]);
}

String _transactionName(String type) =>
    {
      'ORDER_COMMISSION_DEBIT': 'Комиссия за поездку',
      'ORDER_BONUS_REFUND': 'Возврат бонусов за отменённый заказ',
      'REFERRAL_BONUS': 'Реферальный бонус',
      'TECHNICAL_BALANCE_ADJUSTMENT': 'Корректировка баланса администратором',
      'REFERRAL_ORDER_BONUS': 'Реферальный бонус за поездку',
      'TOPUP': 'Пополнение баланса',
      'DEBIT_INTERCITY_ACCEPTED_REQUEST': 'Комиссия за межгород',
      'DEBIT_INTERCITY_COMPLETED_REQUEST': 'Комиссия за межгород'
    }[type] ??
    'Операция по кошельку';

class AdminInviteList extends StatefulWidget {
  const AdminInviteList({super.key, required this.userId});
  final String userId;
  @override
  State<AdminInviteList> createState() => _AdminInviteListState();
}

class _AdminInviteListState extends State<AdminInviteList> {
  List<dynamic> _items = [];
  int _skip = 0, _total = 0;
  bool _loading = true;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await AdminApiClient.instance.get(
          '/admin/people/${widget.userId}/referrals',
          query: {'skip': _skip, 'take': 20});
      if (mounted) {
        setState(() {
          _items = r.data['items'] as List;
          _total = (r.data['total'] as num).toInt();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = recordError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (!_loading && _items.isEmpty)
          const Text('Пока никого не пригласил.'),
        for (final u in _items)
          ListTile(
              title: Text('${u['name']}'),
              subtitle: Text('${u['phone']} • ${recordTime(u['createdAt'])}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushNamed(context, '/person/${u['id']}')),
        if (_total > 20)
          Wrap(spacing: 8, children: [
            Text('Всего приглашённых: $_total'),
            TextButton(
                onPressed: _skip == 0 || _loading
                    ? null
                    : () {
                        _skip -= 20;
                        _load();
                      },
                child: const Text('Назад')),
            TextButton(
                onPressed: _skip + 20 >= _total || _loading
                    ? null
                    : () {
                        _skip += 20;
                        _load();
                      },
                child: const Text('Далее'))
          ])
      ]);
}
