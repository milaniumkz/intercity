import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'admin_attention_page.dart';
import '../widgets/finance_dashboard.dart';
import 'dart:async';
import '../widgets/dashboard_statistics.dart';
import '../widgets/freight_tariff_dialog.dart';
import 'admin_trip_reviews_page.dart';
import 'admin_rating_reviews_page.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intercity_shared/intercity_shared.dart';

import '../../../core/api/admin_api_client.dart';
import '../widgets/driver_route_top_settings_card.dart';

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key});

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  final _overviewLoader = _AdminOverviewLoader(() => AdminApiClient.instance);
  String _summary = 'Загрузка панели...';
  Map<String, dynamic>? _kpis;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final snapshot = await _overviewLoader.load();
      if (!mounted) return;
      setState(() {
        _summary = snapshot.summary;
        _kpis = snapshot.kpis;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _summary = 'Ошибка загрузки: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final degraded = _kpis?['notificationDispatchDegraded24h'] == true;
    return AdminShell(
      title: 'Панель',
      subtitle: 'Пользователи, поездки, заказы и финансы.',
      child: ListView(
        children: [
          const DashboardStatistics(),
          const SizedBox(height: 16),
          _StatusBanner(
            message: _summary,
            tone: _summary.startsWith('Ошибка загрузки')
                ? BannerTone.error
                : BannerTone.info,
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Состояние рассылок',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_kpis != null) ...[
                  _HealthStrip(
                    title: degraded
                        ? 'Рассылка ухудшилась за последние 24 часа'
                        : 'Рассылка работает стабильно за последние 24 часа',
                    healthy: !degraded,
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      _StatChip(
                          label: 'В очереди',
                          value:
                              '${_kpis!['notificationDispatchQueued'] ?? 0}'),
                      _StatChip(
                          label: 'В работе',
                          value:
                              '${_kpis!['notificationDispatchRunning'] ?? 0}'),
                      _StatChip(
                          label: 'С ошибкой',
                          value:
                              '${_kpis!['notificationDispatchFailed'] ?? 0}'),
                      _StatChip(
                          label: 'Успешно за 24ч',
                          value:
                              '${_kpis!['notificationDispatchDone24h'] ?? 0}'),
                      _StatChip(
                          label: 'Ошибок за 24ч',
                          value:
                              '${_kpis!['notificationDispatchFailed24h'] ?? 0}'),
                      _StatChip(
                          label: 'Успех за 24ч',
                          value:
                              '${_kpis!['notificationDispatchSuccessRate24h'] ?? 0}'),
                      _StatChip(
                          label: 'Повторы за 24ч',
                          value:
                              '${_kpis!['notificationDispatchRetries24h'] ?? 0}'),
                      _StatChip(
                          label: 'Успешные повторы',
                          value:
                              '${_kpis!['notificationDispatchRetryDone24h'] ?? 0}'),
                    ],
                  ),
                ] else
                  const Text('Данные KPI пока недоступны.'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminOverviewSnapshot {
  const _AdminOverviewSnapshot({
    required this.summary,
    required this.kpis,
  });

  final String summary;
  final Map<String, dynamic> kpis;
}

class _AdminOverviewLoader {
  const _AdminOverviewLoader(this._apiFactory);

  final AdminApi Function() _apiFactory;

  Future<_AdminOverviewSnapshot> load() async {
    final api = _apiFactory();
    final response = await api.get('/admin/dashboard/kpis');
    return _AdminOverviewSnapshot(
      summary:
          'Текущее состояние заказов и уведомлений. Статистика за выбранный период показана выше.',
      kpis: Map<String, dynamic>.from((response.data as Map?) ?? const {}),
    );
  }
}

class AdminDriversPage extends StatefulWidget {
  const AdminDriversPage({super.key});

  @override
  State<AdminDriversPage> createState() => _AdminDriversPageState();
}

class _AdminDriversPageState extends State<AdminDriversPage> {
  List<dynamic> _pending = [];
  final _driverIdCtrl = TextEditingController();
  bool _checkers = false;
  bool _branding = false;
  String _priority = '';
  String _message = '';
  bool _loading = false;
  String? _busyAction;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _driverIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _runAction(String action, Future<void> Function() task) async {
    setState(() => _busyAction = action);
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '$action failed: $e');
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  String? _driverIdOrError() {
    final id = _driverIdCtrl.text.trim();
    if (id.isEmpty) {
      setState(() => _message = 'Для этого действия нужен ID водителя');
      return null;
    }
    return id;
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await AdminApiClient.instance.get('/admin/drivers/pending');
      if (!mounted) return;
      setState(() {
        _pending = List<dynamic>.from(res.data as List);
        _message = 'Загружено водителей на проверке: ${_pending.length}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Ошибка загрузки: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _approve(String id) =>
      _runAction('Подтвердить водителя', () async {
        await AdminApiClient.instance.post('/admin/drivers/$id/approve', data: {
          'reason': 'Подтверждено через admin_web',
        });
        await _load();
      });

  Future<void> _reject(String id) => _runAction('Отклонить водителя', () async {
        await AdminApiClient.instance.post('/admin/drivers/$id/reject', data: {
          'reason': 'Отклонено через admin_web',
        });
        await _load();
      });

  Future<void> _saveFlags() => _runAction('Сохранить флаги', () async {
        final id = _driverIdOrError();
        if (id == null) return;
        await AdminApiClient.instance.post('/admin/drivers/$id/flags', data: {
          'hasCheckers': _checkers,
          'hasBranding': _branding,
        });
        setState(() => _message = 'Флаги обновлены');
      });

  Future<void> _fuelBonus() => _runAction('Топливный бонус', () async {
        final id = _driverIdOrError();
        if (id == null) return;
        await AdminApiClient.instance
            .post('/admin/drivers/$id/fuel-bonus', data: {'hours': 24});
        setState(() => _message = 'Топливный бонус +24ч применён');
      });

  Future<void> _loadPriority() => _runAction('Получить приоритет', () async {
        final id = _driverIdOrError();
        if (id == null) return;
        final res =
            await AdminApiClient.instance.get('/admin/drivers/$id/priority');
        setState(() => _priority = res.data.toString());
      });

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: 'Водители',
      subtitle: 'Проверка новых водителей и ручное управление флагами.',
      child: ListView(
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Ожидают проверки',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: _pending.isEmpty
                ? const Text('Нет водителей, ожидающих проверки.')
                : Column(
                    children: _pending.map((d) {
                      final driver = d as Map<String, dynamic>;
                      final id = (driver['id'] ?? '').toString();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18)),
                          tileColor: const Color(0xFFF7FAFC),
                          title: Text(
                              '${driver['user']?['phone'] ?? 'Телефон не указан'}'),
                          subtitle:
                              Text('ID $id\nСтатус ${driver['status'] ?? '-'}'),
                          isThreeLine: true,
                          trailing: Wrap(
                            spacing: 8,
                            children: [
                              FilledButton.tonal(
                                onPressed: _busyAction == null
                                    ? () => _approve(id)
                                    : null,
                                child: const Text('Подтвердить'),
                              ),
                              OutlinedButton(
                                onPressed: _busyAction == null
                                    ? () => _reject(id)
                                    : null,
                                child: const Text('Отклонить'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Инструменты водителя',
            child: Column(
              children: [
                TextField(
                  controller: _driverIdCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ID водителя',
                    helperText:
                        'Нужен для флагов, топливного бонуса и проверки приоритета',
                  ),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  value: _checkers,
                  onChanged: (v) => setState(() => _checkers = v),
                  title: const Text('Есть шашки'),
                ),
                SwitchListTile(
                  value: _branding,
                  onChanged: (v) => setState(() => _branding = v),
                  title: const Text('Есть брендирование'),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                        onPressed: _busyAction == null ? _saveFlags : null,
                        child: const Text('Сохранить флаги')),
                    FilledButton.tonal(
                        onPressed: _busyAction == null ? _fuelBonus : null,
                        child: const Text('Топливо +24ч')),
                    OutlinedButton(
                        onPressed: _busyAction == null ? _loadPriority : null,
                        child: const Text('Получить приоритет')),
                  ],
                ),
                if (_priority.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Приоритет: $_priority'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AdminUsersPage extends StatefulWidget {
  const AdminUsersPage({super.key});

  @override
  State<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends State<AdminUsersPage> {
  List<dynamic> _users = [];
  final _searchCtrl = TextEditingController();
  final _roleCtrl = TextEditingController(text: 'ALL');
  final _selectedUserIdCtrl = TextEditingController();
  final _deleteReasonCtrl =
      TextEditingController(text: 'Удаление через админку');
  String _message = '';
  bool _loading = false;
  String? _busyAction;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _roleCtrl.dispose();
    _selectedUserIdCtrl.dispose();
    _deleteReasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _runAction(String action, Future<void> Function() task) async {
    setState(() => _busyAction = action);
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '$action: $e');
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  void _selectUser(Map<String, dynamic> user) {
    _selectedUserIdCtrl.text = (user['id'] ?? '').toString();
    setState(() {
      _message = 'Выбран пользователь ${user['phone'] ?? user['id']}';
    });
  }

  Future<void> _deleteUser(String id) =>
      _runAction('Удаление пользователя', () async {
        final reason = _deleteReasonCtrl.text.trim();
        if (reason.isEmpty) {
          setState(() => _message = 'Укажите причину удаления');
          return;
        }
        await AdminApiClient.instance.delete(
            '/admin/users/$id?reason=${Uri.encodeQueryComponent(reason)}');
        if (_selectedUserIdCtrl.text.trim() == id) {
          _selectedUserIdCtrl.clear();
        }
        setState(() => _message = 'Пользователь удалён');
        await _load();
      });

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await AdminApiClient.instance.get('/admin/users', query: {
        'take': 100,
        'search': _searchCtrl.text.trim(),
        'role': _roleCtrl.text.trim().isEmpty ? 'ALL' : _roleCtrl.text.trim(),
      });
      final map = Map<String, dynamic>.from((res.data as Map?) ?? const {});
      setState(() {
        _users = List<dynamic>.from((map['items'] as List?) ?? const []);
        _message = 'Загружено пользователей: ${map['total'] ?? _users.length}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Ошибка загрузки: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: 'Пользователи',
      subtitle: 'Поиск пользователей, ролей и городов.',
      child: ListView(
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Фильтры',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Поиск',
                    helperText: 'Телефон, имя или ID пользователя',
                  ),
                  onSubmitted: (_) => _load(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _roleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Роль',
                    helperText: 'Используйте ALL, ADMIN, PASSENGER или DRIVER',
                  ),
                  onSubmitted: (_) => _load(),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                        onPressed: _loading ? null : _load,
                        child: const Text('Загрузить пользователей')),
                    OutlinedButton(
                      onPressed: _loading
                          ? null
                          : () {
                              _searchCtrl.clear();
                              _roleCtrl.text = 'ALL';
                              _load();
                            },
                      child: const Text('Сбросить фильтры'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Управление пользователем',
            child: Column(
              children: [
                TextField(
                  controller: _selectedUserIdCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ID выбранного пользователя',
                    helperText:
                        'Можно вставить вручную или нажать "Выбрать" в списке',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _deleteReasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Причина удаления',
                    helperText:
                        'Обязательна для безопасного удаления пользователя',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: _loading ? null : _load,
                      child: const Text('Обновить список'),
                    ),
                    OutlinedButton(
                      onPressed: _busyAction == null
                          ? () {
                              _selectedUserIdCtrl.clear();
                              setState(
                                  () => _message = 'Выбор пользователя очищен');
                            }
                          : null,
                      child: const Text('Сбросить выбор'),
                    ),
                    FilledButton(
                      onPressed: _busyAction == null
                          ? () {
                              final id = _selectedUserIdCtrl.text.trim();
                              if (id.isEmpty) {
                                setState(() =>
                                    _message = 'Сначала выберите пользователя');
                                return;
                              }
                              _deleteUser(id);
                            }
                          : null,
                      child: const Text('Удалить пользователя'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Список пользователей',
            child: _users.isEmpty
                ? const Text('Пользователи не найдены.')
                : Column(
                    children: _users.map((raw) {
                      final user = raw as Map<String, dynamic>;
                      final city = user['city'] as Map<String, dynamic>?;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18)),
                          tileColor: const Color(0xFFF7FAFC),
                          title: Text(user['phone']?.toString() ?? '-'),
                          subtitle: Text(
                            'ID ${user['id']}\n'
                            '${user['name'] ?? 'Без имени'} • роль ${user['role'] ?? '-'} • город ${city?['name'] ?? user['cityId'] ?? '-'}',
                          ),
                          isThreeLine: true,
                          trailing: Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton(
                                onPressed: _busyAction == null
                                    ? () => _selectUser(user)
                                    : null,
                                child: const Text('Выбрать'),
                              ),
                              FilledButton.tonal(
                                onPressed: _busyAction == null
                                    ? () => _deleteUser(
                                        (user['id'] ?? '').toString())
                                    : null,
                                child: const Text('Удалить'),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}

class AdminCitiesPage extends StatefulWidget {
  const AdminCitiesPage({super.key});

  @override
  State<AdminCitiesPage> createState() => _AdminCitiesPageState();
}

class _AdminCitiesPageState extends State<AdminCitiesPage> {
  List<dynamic> _cities = [];
  String _cityQuery = '';
  String? _cityCountry;
  Iterable<dynamic> get _filteredCities => _cities.where((city) =>
      (_cityCountry == null || city['countryCode'] == _cityCountry) &&
      [city['name'], city['region'], ...(city['aliases'] as List? ?? [])].any(
          (name) =>
              (name ?? '').toString().toLowerCase().contains(_cityQuery)));

  final _cityIdCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _regionCtrl = TextEditingController();
  final _latCtrl = TextEditingController(text: '43.2220');
  final _lngCtrl = TextEditingController(text: '76.8512');
  bool _isActive = true;
  String _countryCode = 'KZ';
  String _message = '';
  bool _loading = false;
  String? _busyAction;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cityIdCtrl.dispose();
    _nameCtrl.dispose();
    _regionCtrl.dispose();
    _latCtrl.dispose();
    _lngCtrl.dispose();
    super.dispose();
  }

  Future<void> _runAction(String action, Future<void> Function() task) async {
    setState(() => _busyAction = action);
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '$action failed: $e');
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await AdminApiClient.instance.get('/admin/cities');
      if (!mounted) return;
      setState(() {
        _cities = List<dynamic>.from(res.data as List);
        _message = 'Загружено городов: ${_cities.length}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Ошибка загрузки: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _create() => _runAction('Создать город', () async {
        await AdminApiClient.instance.post('/admin/cities', data: {
          'name': _nameCtrl.text.trim(),
          'region': _regionCtrl.text.trim(),
          'countryCode': _countryCode,
          'lat': double.parse(_latCtrl.text),
          'lng': double.parse(_lngCtrl.text),
        });
        await _load();
      });

  Future<void> _delete(String id) => _runAction('Удалить город', () async {
        await AdminApiClient.instance.delete('/admin/cities/$id');
        await _load();
      });

  Future<void> _update() => _runAction('Обновить город', () async {
        final id = _cityIdCtrl.text.trim();
        if (id.isEmpty) {
          setState(() => _message = 'Для обновления нужен ID города');
          return;
        }
        await AdminApiClient.instance.patch('/admin/cities/$id', data: {
          'name': _nameCtrl.text.trim(),
          'region': _regionCtrl.text.trim(),
          'countryCode': _countryCode,
          'lat': double.parse(_latCtrl.text),
          'lng': double.parse(_lngCtrl.text),
          'isActive': _isActive,
        });
        await _load();
      });

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: 'Города',
      subtitle: 'Управление городами и координатами.',
      child: ListView(
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Форма города',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: Column(
              children: [
                TextField(
                    controller: _cityIdCtrl,
                    decoration: const InputDecoration(
                        labelText: 'ID города для обновления')),
                const SizedBox(height: 12),
                TextField(
                    controller: _nameCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Название города')),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _countryCode,
                  key: ValueKey(_countryCode),
                  decoration:
                      const InputDecoration(labelText: 'Страна и валюта'),
                  items: const [
                    DropdownMenuItem(
                        value: 'KZ', child: Text('Казахстан — тенге (₸)')),
                    DropdownMenuItem(
                        value: 'RU', child: Text('Россия — рубли (₽)')),
                  ],
                  onChanged: (value) => setState(() => _countryCode = value!),
                ),
                const SizedBox(height: 12),
                TextField(
                    controller: _regionCtrl,
                    decoration: const InputDecoration(labelText: 'Регион')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                        child: TextField(
                            controller: _latCtrl,
                            decoration:
                                const InputDecoration(labelText: 'Широта'))),
                    const SizedBox(width: 12),
                    Expanded(
                        child: TextField(
                            controller: _lngCtrl,
                            decoration:
                                const InputDecoration(labelText: 'Долгота'))),
                  ],
                ),
                SwitchListTile(
                  value: _isActive,
                  onChanged: (v) => setState(() => _isActive = v),
                  title: const Text('Город активен'),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                        onPressed: _busyAction == null ? _create : null,
                        child: const Text('Создать город')),
                    FilledButton.tonal(
                        onPressed: _busyAction == null ? _update : null,
                        child: const Text('Обновить город')),
                    OutlinedButton(
                        onPressed: _loading ? null : _load,
                        child: const Text('Обновить список')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Города и населённые пункты',
            child: Column(children: [
              TextField(
                  decoration: const InputDecoration(
                      labelText: 'Поиск по названию или области'),
                  onChanged: (value) =>
                      setState(() => _cityQuery = value.trim().toLowerCase())),
              DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Страна'),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('Все страны')),
                    DropdownMenuItem(value: 'KZ', child: Text('Казахстан')),
                    DropdownMenuItem(value: 'RU', child: Text('Россия'))
                  ],
                  initialValue: 'ALL',
                  onChanged: (value) => setState(
                      () => _cityCountry = value == 'ALL' ? null : value)),
              Text('Найдено: ${_filteredCities.length}. Показаны первые 100.'),
              _cities.isEmpty
                  ? const Text('Города не загружены.')
                  : Column(
                      children: _filteredCities.take(100).map((c) {
                        final city = c as Map<String, dynamic>;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18)),
                            tileColor: const Color(0xFFF7FAFC),
                            onTap: () => setState(() {
                              _cityIdCtrl.text = city['id'].toString();
                              _nameCtrl.text = city['name'].toString();
                              _regionCtrl.text =
                                  (city['region'] ?? '').toString();
                              _latCtrl.text = city['lat'].toString();
                              _lngCtrl.text = city['lng'].toString();
                              _countryCode =
                                  (city['countryCode'] ?? 'KZ').toString();
                              _isActive = city['isActive'] == true;
                            }),
                            title: Text(
                                '${city['name']} • ${rideCurrencySymbol(city)}'),
                            subtitle: Text(
                                'ID ${city['id']} • ${city['region'] ?? '-'}\n${city['lat']}, ${city['lng']}'),
                            isThreeLine: true,
                            trailing: OutlinedButton(
                              onPressed: _busyAction == null
                                  ? () => _delete(city['id'] as String)
                                  : null,
                              child: const Text('Удалить'),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
            ]),
          ),
        ],
      ),
    );
  }
}

class AdminTariffsPage extends StatefulWidget {
  const AdminTariffsPage({super.key});

  @override
  State<AdminTariffsPage> createState() => _AdminTariffsPageState();
}

class _AdminTariffsPageState extends State<AdminTariffsPage> {
  final _cityIdCtrl = TextEditingController();
  final _cityTariffIdCtrl = TextEditingController();
  final _cargoTariffIdCtrl = TextEditingController();
  final _deliveryTariffIdCtrl = TextEditingController();
  List<dynamic> _cities = [];
  final _tariffNameCtrl = TextEditingController(text: 'Стандарт');
  final _baseCtrl = TextEditingController(text: '500');
  final _kmCtrl = TextEditingController(text: '50');
  final _minCtrl = TextEditingController(text: '5');
  final _minimumCtrl = TextEditingController(text: '600');
  String _cityLabel(Map city) =>
      '${city['name']}, ${city['region'] ?? '${city['lat']}, ${city['lng']}'} — ${rideCurrencySymbol(city)}';
  String get _tariffSymbol => rideCurrencySymbol(_cities
      .cast<Map?>()
      .firstWhere((city) => city?['id'] == _cityIdCtrl.text,
          orElse: () => null));
  List<dynamic> _city = [];
  List<dynamic> _cargo = [];
  List<dynamic> _delivery = [];
  String _message = '';
  bool _loading = false;
  String? _busyAction;
  Map<String, String>? _commissionSettings;
  String? _commissionError;
  bool _savingCommission = false;

  String get _orderCommission =>
      _commissionSettings?['orderCommissionPercent'] ?? '10';
  String get _referralCommission =>
      _commissionSettings?['referralCommissionPercent'] ?? '25';

  String? get _commissionCaption => _commissionSettings == null
      ? null
      : 'Комиссия: $_orderCommission% от цены · Рефералы: '
          '$_referralCommission% от списанной комиссии каждому пригласившему';

  Future<void> _loadCommissionSettings() async {
    try {
      final response = await AdminApiClient.instance.get('/admin/settings');
      final settings = {
        for (final row in (response.data as List).whereType<Map>())
          row['key'].toString(): row['value'].toString()
      };
      if (!mounted) return;
      setState(() {
        _commissionSettings = settings;
        _commissionError = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _commissionError = 'Не удалось загрузить комиссии.');
      }
    }
  }

  Future<void> _editCommission({
    required String key,
    required String label,
    required String current,
    bool percentage = false,
    String Function(String)? encode,
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _CommissionRateDialog(
        label: label,
        initialValue: current,
        percentage: percentage,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _savingCommission = true);
    try {
      final value = encode == null ? result : encode(result);
      await AdminApiClient.instance.post(
        '/admin/settings',
        data: {'key': key, 'value': value},
      );
      if (!mounted) return;
      setState(() {
        _commissionSettings = {...?_commissionSettings, key: value};
        _commissionError = null;
        _message = 'Настройка комиссии сохранена';
      });
      await _loadCommissionSettings();
    } catch (_) {
      if (mounted) {
        setState(() => _commissionError =
            'Не удалось сохранить настройку. Проверьте права доступа и повторите.');
      }
    } finally {
      if (mounted) setState(() => _savingCommission = false);
    }
  }

  Widget _intercityCommission(String currency) {
    final rub = currency == 'RUB';
    final suffix = rub ? 'Rub' : '';
    final symbol = rub ? '₽' : '₸';
    final bandsKey = 'intercityCommissionByDistanceKm$suffix';
    final fallbackKey = 'intercityAcceptedRequestFee$suffix';
    final fallback = _commissionSettings?[fallbackKey] ?? (rub ? '0' : '500');
    final raw = _commissionSettings?[bandsKey];
    List<dynamic> bands = [];
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) bands = decoded;
      } on FormatException {
        // The server uses the fallback when the setting is malformed.
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(rub ? 'Россия · RUB' : 'Казахстан · KZT',
            style: Theme.of(context).textTheme.titleMedium),
        for (final (index, entry) in bands.indexed)
          if (entry is Map &&
              num.tryParse('${entry['fee'] ?? entry['amount'] ?? 0}') != null)
            Builder(builder: (context) {
              final from = entry['fromKm'] ?? entry['from'] ?? 0;
              final to = entry['toKm'] ?? entry['to'];
              final distance =
                  to == null || to == '' ? 'От $from км' : 'От $from до $to км';
              final fee = '${entry['fee'] ?? entry['amount'] ?? 0}';
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('$distance · $fee $symbol за место'),
                subtitle: Text(
                    'Рефералы: $_referralCommission% от списания каждому пригласившему'),
                trailing: IconButton(
                  tooltip: 'Изменить списание за место',
                  onPressed: _savingCommission
                      ? null
                      : () => _editCommission(
                            key: bandsKey,
                            label: '$distance · $currency за место',
                            current: fee,
                            encode: (value) => jsonEncode([
                              for (final (row, band) in bands.indexed)
                                if (row == index)
                                  {...entry, 'fee': num.parse(value)}
                                else
                                  band,
                            ]),
                          ),
                  icon: const Icon(Icons.edit_outlined),
                ),
              );
            }),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(bands.isEmpty
              ? '$fallback $symbol за место'
              : 'Вне диапазонов · $fallback $symbol за место'),
          subtitle: Text(
              'Рефералы: $_referralCommission% от списания каждому пригласившему'),
          trailing: IconButton(
            tooltip: 'Изменить базовое списание за место',
            onPressed: _savingCommission
                ? null
                : () => _editCommission(
                      key: fallbackKey,
                      label: 'Базовое списание за место · $currency',
                      current: fallback,
                    ),
            icon: const Icon(Icons.edit_outlined),
          ),
        ),
      ],
    );
  }

  Widget _commissionSection() => _SectionCard(
        title: 'Комиссии и реферальные начисления',
        trailing: TextButton(
          onPressed: _savingCommission ? null : _loadCommissionSettings,
          child: const Text('Обновить ставки'),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_commissionError != null) Text(_commissionError!),
            if (_commissionSettings == null && _commissionError == null)
              const LinearProgressIndicator(),
            if (_commissionSettings != null) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                    'Город, доставка и грузовые · $_orderCommission% от цены'),
                subtitle: const Text('Одна ставка применяется к этим режимам.'),
                trailing: IconButton(
                  tooltip: 'Изменить общую комиссию',
                  onPressed: _savingCommission
                      ? null
                      : () => _editCommission(
                            key: 'orderCommissionPercent',
                            label: 'Общая комиссия за заказ',
                            current: _orderCommission,
                            percentage: true,
                          ),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Реферальное начисление · $_referralCommission%'),
                subtitle: const Text(
                    'Общая ставка для всех режимов. Начисляется каждому пригласившему от списанной комиссии после завершения и подтверждения поездки.'),
                trailing: IconButton(
                  tooltip: 'Изменить процент реферального начисления',
                  onPressed: _savingCommission
                      ? null
                      : () => _editCommission(
                            key: 'referralCommissionPercent',
                            label: 'Реферальное начисление от комиссии',
                            current: _referralCommission,
                            percentage: true,
                          ),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
              const Divider(),
              const Text(
                  'Межгород · списание с водителя при принятии заказа за каждое место. Расстояние между точками по прямой.'),
              const SizedBox(height: 12),
              _intercityCommission('KZT'),
              const Divider(),
              _intercityCommission('RUB'),
            ],
          ],
        ),
      );

  @override
  void initState() {
    super.initState();
    _load();
    _loadCommissionSettings();
  }

  @override
  void dispose() {
    _cityIdCtrl.dispose();
    for (final controller in [
      _tariffNameCtrl,
      _baseCtrl,
      _kmCtrl,
      _minCtrl,
      _minimumCtrl
    ]) {
      controller.dispose();
    }
    _cityTariffIdCtrl.dispose();
    _cargoTariffIdCtrl.dispose();
    _deliveryTariffIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _runAction(String action, Future<void> Function() task) async {
    setState(() => _busyAction = action);
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '$action failed: $e');
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final citiesRes = await AdminApiClient.instance.get('/admin/cities');
      final cityRes = await AdminApiClient.instance.get('/admin/tariffs/city');
      final cargoRes =
          await AdminApiClient.instance.get('/admin/tariffs/cargo');
      final deliveryRes =
          await AdminApiClient.instance.get('/admin/tariffs/delivery');
      if (!mounted) return;
      setState(() {
        _cities = List<dynamic>.from(citiesRes.data as List);
        _city = List<dynamic>.from(cityRes.data as List);
        _cargo = List<dynamic>.from(cargoRes.data as List);
        _delivery = List<dynamic>.from(deliveryRes.data as List);
        _message = 'Тарифы загружены';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Не удалось загрузить данные: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _editFreight(String kind, [Map<String, dynamic>? tariff]) async {
    final saved = await showDialog<bool>(
        context: context,
        builder: (_) => FreightTariffDialog(kind: kind, tariff: tariff));
    if (saved == true && mounted) await _load();
  }

  Future<void> _createCargo() => _editFreight('cargo');

  Future<void> _createCity() => _saveCityTariff(update: false);

  Future<void> _saveCityTariff({required bool update}) =>
      _runAction('Сохранить городской тариф', () async {
        if (_cityIdCtrl.text.isEmpty) {
          setState(() => _message = 'Выберите город');
          return;
        }
        final payload = <String, dynamic>{'name': _tariffNameCtrl.text.trim()};
        for (final entry in {
          'basePrice': _baseCtrl,
          'pricePerKm': _kmCtrl,
          'pricePerMin': _minCtrl,
          'minPrice': _minimumCtrl
        }.entries) {
          final value = double.tryParse(entry.value.text.replaceAll(',', '.'));
          if (value == null || !value.isFinite || value < 0) {
            setState(() => _message = 'Укажите неотрицательные суммы тарифа');
            return;
          }
          payload[entry.key] = value;
        }
        if ((payload['name'] as String).isEmpty) {
          setState(() => _message = 'Введите название тарифа');
          return;
        }
        if (update) {
          if (!_city.any((tariff) =>
              tariff['id'] == _cityTariffIdCtrl.text &&
              tariff['cityId'] == _cityIdCtrl.text)) {
            setState(() => _message =
                'Выберите тариф города из списка для редактирования');
            return;
          }
          await AdminApiClient.instance.patch(
              '/admin/tariffs/city/${_cityTariffIdCtrl.text}',
              data: payload);
        } else {
          await AdminApiClient.instance.post('/admin/tariffs/city',
              data: {...payload, 'cityId': _cityIdCtrl.text});
        }
        await _load();
      });

  void _editCityTariff(Map<String, dynamic> tariff) => setState(() {
        _cityIdCtrl.text = tariff['cityId'].toString();
        _cityTariffIdCtrl.text = tariff['id'].toString();
        _tariffNameCtrl.text = tariff['name'].toString();
        _baseCtrl.text = tariff['basePrice'].toString();
        _kmCtrl.text = tariff['pricePerKm'].toString();
        _minCtrl.text = tariff['pricePerMin'].toString();
        _minimumCtrl.text = tariff['minPrice'].toString();
      });

  Future<void> _deleteCityTariff(String id) =>
      _runAction('Delete city tariff', () async {
        await AdminApiClient.instance.delete('/admin/tariffs/city/$id');
        await _load();
      });

  Future<void> _deleteCargoTariff(String id) =>
      _runAction('Delete cargo tariff', () async {
        await AdminApiClient.instance.delete('/admin/tariffs/cargo/$id');
        await _load();
      });

  Future<void> _deleteDeliveryTariff(String id) =>
      _runAction('Delete delivery tariff', () async {
        await AdminApiClient.instance.delete('/admin/tariffs/delivery/$id');
        await _load();
      });

  Future<void> _deactivateCityTariff() =>
      _runAction('Deactivate city tariff', () async {
        final id = _cityTariffIdCtrl.text.trim();
        if (id.isEmpty) {
          setState(() => _message = 'Укажите ID городского тарифа');
          return;
        }
        await AdminApiClient.instance
            .patch('/admin/tariffs/city/$id', data: {'isActive': false});
        await _load();
      });

  Future<void> _deactivateCargoTariff() =>
      _runAction('Deactivate cargo tariff', () async {
        final id = _cargoTariffIdCtrl.text.trim();
        if (id.isEmpty) {
          setState(() => _message = 'Укажите ID грузового тарифа');
          return;
        }
        await AdminApiClient.instance
            .patch('/admin/tariffs/cargo/$id', data: {'isActive': false});
        await _load();
      });

  Future<void> _deactivateDeliveryTariff() =>
      _runAction('Deactivate delivery tariff', () async {
        final id = _deliveryTariffIdCtrl.text.trim();
        if (id.isEmpty) {
          setState(() => _message = 'Укажите ID тарифа доставки');
          return;
        }
        await AdminApiClient.instance
            .patch('/admin/tariffs/delivery/$id', data: {'isActive': false});
        await _load();
      });

  Future<void> _createDelivery() => _editFreight('delivery');

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: 'Тарифы',
      subtitle: 'Цены, комиссии и реферальные начисления по режимам.',
      child: ListView(
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Управление тарифами',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: Column(
              children: [
                Autocomplete<Map<String, dynamic>>(
                  key: ValueKey(_cityIdCtrl.text),
                  initialValue: TextEditingValue(
                      text: _cities
                              .where((city) => city['id'] == _cityIdCtrl.text)
                              .map((city) => _cityLabel(city as Map))
                              .firstOrNull ??
                          ''),
                  displayStringForOption: (city) => _cityLabel(city),
                  optionsBuilder: (value) {
                    final query = value.text.trim().toLowerCase();
                    return _cities
                        .cast<Map<String, dynamic>>()
                        .where((city) => [
                              city['name'],
                              city['region'],
                              ...(city['aliases'] as List? ?? [])
                            ].any((name) => (name ?? '')
                                .toString()
                                .toLowerCase()
                                .contains(query)))
                        .take(50);
                  },
                  fieldViewBuilder: (context, controller, focusNode, submit) =>
                      TextField(
                          controller: controller,
                          focusNode: focusNode,
                          decoration: const InputDecoration(
                              labelText:
                                  'Город тарифа — начните вводить название')),
                  onSelected: (city) => setState(() {
                    _cityIdCtrl.text = city['id'].toString();
                    _cityTariffIdCtrl.clear();
                  }),
                ),
                const SizedBox(height: 12),
                TextField(
                    controller: _tariffNameCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Название тарифа')),
                for (final entry in {
                  'Базовая стоимость': _baseCtrl,
                  'Цена за км': _kmCtrl,
                  'Цена за минуту': _minCtrl,
                  'Минимальная стоимость': _minimumCtrl
                }.entries) ...[
                  const SizedBox(height: 12),
                  TextField(
                      controller: entry.value,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                          labelText: entry.key, suffixText: _tariffSymbol)),
                ],
                const SizedBox(height: 12),
                TextField(
                    controller: _cityTariffIdCtrl,
                    decoration: const InputDecoration(
                        labelText: 'ID городского тарифа для отключения')),
                const SizedBox(height: 12),
                TextField(
                    controller: _cargoTariffIdCtrl,
                    decoration: const InputDecoration(
                        labelText: 'ID грузового тарифа для отключения')),
                const SizedBox(height: 12),
                TextField(
                    controller: _deliveryTariffIdCtrl,
                    decoration: const InputDecoration(
                        labelText: 'ID тарифа доставки для отключения')),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                        onPressed: _busyAction == null ? _createCity : null,
                        child: const Text('Создать городской тариф')),
                    FilledButton.tonal(
                        onPressed: _busyAction == null
                            ? () => _saveCityTariff(update: true)
                            : null,
                        child: const Text('Сохранить изменения тарифа')),
                    FilledButton(
                        onPressed: _busyAction == null ? _createCargo : null,
                        child: const Text('Создать грузовой тариф')),
                    FilledButton(
                        onPressed: _busyAction == null ? _createDelivery : null,
                        child: const Text('Создать тариф доставки')),
                    FilledButton.tonal(
                        onPressed:
                            _busyAction == null ? _deactivateCityTariff : null,
                        child: const Text('Отключить городской тариф')),
                    FilledButton.tonal(
                        onPressed:
                            _busyAction == null ? _deactivateCargoTariff : null,
                        child: const Text('Отключить грузовой тариф')),
                    FilledButton.tonal(
                        onPressed: _busyAction == null
                            ? _deactivateDeliveryTariff
                            : null,
                        child: const Text('Отключить тариф доставки')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _commissionSection(),
          const SizedBox(height: 16),
          _SectionCard(
              title: 'Городские тарифы — нажмите для редактирования',
              child: _TariffList(
                  items: _city
                      .where((tariff) => tariff['cityId'] == _cityIdCtrl.text)
                      .toList(),
                  emptyMessage: _cityIdCtrl.text.isEmpty
                      ? 'Выберите город в поиске выше.'
                      : 'Для выбранного города тарифы не найдены.',
                  commissionCaption: _commissionCaption,
                  onDelete: _deleteCityTariff,
                  cityAware: true,
                  onEdit: _editCityTariff)),
          const SizedBox(height: 16),
          _SectionCard(
              title: 'Грузовые тарифы — нажмите для редактирования',
              child: _TariffList(
                  items: _cargo,
                  commissionCaption: _commissionCaption,
                  onDelete: _deleteCargoTariff,
                  onEdit: (tariff) => _editFreight('cargo', tariff))),
          const SizedBox(height: 16),
          _SectionCard(
              title:
                  'Фиксированные тарифы доставки — нажмите для редактирования',
              child: _TariffList(
                  items: _delivery,
                  commissionCaption: _commissionCaption,
                  onDelete: _deleteDeliveryTariff,
                  onEdit: (tariff) => _editFreight('delivery', tariff))),
        ],
      ),
    );
  }
}

class _CommissionRateDialog extends StatefulWidget {
  const _CommissionRateDialog({
    required this.label,
    required this.initialValue,
    required this.percentage,
  });

  final String label;
  final String initialValue;
  final bool percentage;

  @override
  State<_CommissionRateDialog> createState() => _CommissionRateDialogState();
}

class _CommissionRateDialogState extends State<_CommissionRateDialog> {
  final _form = GlobalKey<FormState>();
  late final _value = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.label),
        content: Form(
          key: _form,
          child: TextFormField(
            controller: _value,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration:
                InputDecoration(suffixText: widget.percentage ? '%' : null),
            validator: (text) {
              final value =
                  double.tryParse((text ?? '').trim().replaceAll(',', '.'));
              if (value == null ||
                  !value.isFinite ||
                  value < 0 ||
                  (widget.percentage && value > 100)) {
                return widget.percentage
                    ? 'Введите число от 0 до 100.'
                    : 'Введите неотрицательную сумму.';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (_form.currentState!.validate()) {
                Navigator.pop(context, _value.text.trim().replaceAll(',', '.'));
              }
            },
            child: const Text('Сохранить'),
          ),
        ],
      );
}

class AdminSettingsPage extends StatefulWidget {
  const AdminSettingsPage({super.key});

  @override
  State<AdminSettingsPage> createState() => _AdminSettingsPageState();
}

class _AdminSettingsPageState extends State<AdminSettingsPage> {
  List<dynamic> _settings = [];
  final _keyCtrl = TextEditingController(text: 'searchRadiusKm');
  final _valueCtrl = TextEditingController(text: '5');
  final _minimumPriceCtrl = TextEditingController(text: '500');
  final _mapZoomCtrl = TextEditingController();
  final _bookingEnabled = {for (final key in appBookingOptions.keys) key: true};
  final _appTextCtrl = {
    for (final key in appUiTextDefaults.keys) key: TextEditingController(),
  };
  static const _appTextLabels = {
    'city': 'Вкладка города',
    'intercity': 'Вкладка межгорода',
    'delivery': 'Вкладка доставки',
    'profile': 'Вкладка профиля пассажира',
    'deliveryCity': 'Доставка по городу',
    'deliveryIntercity': 'Междугородняя доставка у водителя',
    'passengerDeliveryIntercity': 'Междугородняя доставка у пассажира',
    'cargo': 'Грузовая доставка',
    'cityOrder': 'Кнопка заказа по городу',
    'publishRequest': 'Публикация заявки',
    'publishDelivery': 'Публикация доставки',
    'createOrder': 'Создание заказа',
    'publishRoute': 'Публикация маршрута водителя',
    'myRoutes': 'Маршруты водителя',
    'goOnline': 'Выход на линию',
    'online': 'Статус водителя на линии',
  };
  String _message = '';
  bool _loading = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _valueCtrl.dispose();
    _minimumPriceCtrl.dispose();
    _mapZoomCtrl.dispose();
    for (final controller in _appTextCtrl.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await AdminApiClient.instance.get('/admin/settings');
      if (!mounted) return;
      setState(() {
        _settings = List<dynamic>.from(res.data as List);
        _minimumPriceCtrl.text = _settings
                .where((row) => row['key'] == 'passengerMinPriceKzt')
                .map((row) => row['value'].toString())
                .firstOrNull ??
            '500';
        final rawUi = _settings
            .where((row) => row['key'] == 'appUi')
            .map((row) => row['value'].toString())
            .firstOrNull;
        final ui = _decodeAppUi(rawUi);
        _mapZoomCtrl.text = ui['addressMapZoom']?.toString() ?? '';
        for (final key in appBookingOptions.keys) {
          _bookingEnabled[key] = ui[key] != false;
        }
        for (final entry in _appTextCtrl.entries) {
          entry.value.text = ui[entry.key]?.toString() ?? '';
        }
        _message = 'Загружено настроек: ${_settings.length}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Не удалось загрузить настройки: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Map<String, dynamic> _decodeAppUi(String? raw) {
    try {
      final decoded = raw == null ? null : jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // Use the application's defaults when stored settings are malformed.
    }
    return {};
  }

  Future<void> _saveAppUi() async {
    final zoomText = _mapZoomCtrl.text.trim().replaceAll(',', '.');
    final zoom = double.tryParse(zoomText);
    if (zoomText.isNotEmpty &&
        (zoom == null || !zoom.isFinite || zoom < 12 || zoom > 17)) {
      setState(() => _message = 'Укажите масштаб карты от 12 до 17.');
      return;
    }
    await _save(
      key: 'appUi',
      value: jsonEncode({
        if (zoom != null) 'addressMapZoom': zoom,
        ..._bookingEnabled,
        for (final entry in _appTextCtrl.entries)
          if (entry.value.text.trim().isNotEmpty)
            entry.key: entry.value.text.trim(),
      }),
    );
  }

  Future<void> _save({String? key, String? value}) async {
    setState(() => _saving = true);
    try {
      await AdminApiClient.instance.post('/admin/settings', data: {
        'key': key ?? _keyCtrl.text.trim(),
        'value': value ?? _valueCtrl.text.trim(),
      });
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Не удалось сохранить настройку: $e');
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _setDriverTaxMode(bool enabled) async {
    setState(() => _saving = true);
    try {
      await AdminApiClient.instance.post('/admin/settings', data: {
        'key': 'driverTaxIntegrationPaused',
        'value': (!enabled).toString()
      });
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _message = 'Не удалось изменить налоговый режим: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _setPaymentMode(String key, bool enabled) async {
    setState(() => _saving = true);
    try {
      await AdminApiClient.instance.post('/admin/settings',
          data: {'key': key, 'value': enabled.toString()});
      if (mounted) await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _message = 'Не удалось сохранить настройку: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: 'Настройки',
      subtitle: 'Параметры приложения и правила работы сервиса.',
      child: ListView(
        key: const ValueKey('admin-settings-list'),
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
              title: 'Налоговая интеграция водителей',
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                            'Проверка налогового статуса и удержания платформой'),
                        subtitle: const Text(
                            'Выключено: выбор статуса не нужен, удерживается только комиссия. Включайте после получения интеграции и настройки налогового учёта.'),
                        value: !_settings.any((row) =>
                            row['key'] == 'driverTaxIntegrationPaused' &&
                            row['value'] == 'true'),
                        onChanged:
                            _loading || _saving ? null : _setDriverTaxMode),
                    const Text(
                        'Исторические начисления и удержания сохраняются. Перечисления в государственные системы не включаются этим переключателем.'),
                  ])),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Минимальная цена заказа',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _minimumPriceCtrl,
                  enabled: !_loading && !_saving,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Минимальная цена пассажира',
                    suffixText: '₸',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _loading || _saving
                      ? null
                      : () => _save(
                          key: 'passengerMinPriceKzt',
                          value: _minimumPriceCtrl.text.trim()),
                  child: const Text('Сохранить минимум'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Настройки приложения',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Активность водителей'),
                  subtitle: const Text(
                      'Баллы, ограничения и учёт в приоритете выдачи.'),
                  value: _settings.any((row) =>
                      row['key'] == 'driverActivityEnabled' &&
                      row['value'] == 'true'),
                  onChanged: _loading || _saving
                      ? null
                      : (enabled) => _save(
                          key: 'driverActivityEnabled',
                          value: enabled.toString()),
                ),
                ExpansionTile(
                  title: const Text('Режимы, тексты и масштаб карты'),
                  children: [
                    for (final entry in appBookingOptions.entries)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(entry.value),
                        value: _bookingEnabled[entry.key] ?? true,
                        onChanged: _loading || _saving
                            ? null
                            : (enabled) => setState(
                                () => _bookingEnabled[entry.key] = enabled),
                      ),
                    TextField(
                      controller: _mapZoomCtrl,
                      enabled: !_loading && !_saving,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Начальный масштаб карты адреса',
                        hintText: defaultAddressMapZoom.toString(),
                      ),
                    ),
                    for (final entry in _appTextCtrl.entries)
                      TextField(
                        controller: entry.value,
                        enabled: !_loading && !_saving,
                        decoration: InputDecoration(
                          labelText: _appTextLabels[entry.key],
                          hintText: appUiTextDefaults[entry.key],
                        ),
                      ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _loading || _saving ? null : _saveAppUi,
                      child: const Text('Сохранить настройки приложения'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const DriverRouteTopSettingsCard(),
          const SizedBox(height: 16),
          const _DriverDailyBonusSettingsCard(),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Оплата и вывод средств',
            child: Column(children: [
              for (final mode in const {
                'onlineCardPaymentsEnabled':
                    'Онлайн-оплата банковскими картами',
                'legacyPayoutEnabled': 'Реферальный вывод на карту',
                'manualKaspiPayoutEnabled': 'Ручной вывод через Kaspi',
                'driverDailyPromotionEnabled': 'Ежедневная акция для водителей',
              }.entries)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(mode.value),
                  value: _settings.whereType<Map>().any((setting) =>
                      setting['key'] == mode.key && setting['value'] == 'true'),
                  onChanged: _loading || _saving
                      ? null
                      : (enabled) => _setPaymentMode(mode.key, enabled),
                ),
            ]),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Редактор настроек',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: Column(
              children: [
                TextField(
                    controller: _keyCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Ключ настройки')),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  for (final preset in const {
                    'allowDemoTopupCredits': 'Тестовые пополнения (true/false)',
                    'referralCommissionPercent': 'Бонус от комиссии, %',
                    'appStoreUrl': 'Ссылка App Store',
                    'googlePlayUrl': 'Ссылка Google Play',
                    'testFlightUrl': 'Общедоступная ссылка TestFlight',
                    'iosDistributionMode':
                        'Режим iPhone: web / testflight / appstore',
                    'kassa24SavedCardsEnabled':
                        'Сохранённые карты Kassa24 (true/false)',
                    'kassa24AcquiringId': 'Терминал Kassa24 (acquiringId)',
                  }.entries)
                    ActionChip(
                        label: Text(preset.value),
                        onPressed: () {
                          _keyCtrl.text = preset.key;
                          final stored = _settings
                              .whereType<Map>()
                              .where((item) => item['key'] == preset.key);
                          _valueCtrl.text = stored.isEmpty
                              ? ''
                              : stored.first['value'].toString();
                        }),
                ]),
                const SizedBox(height: 12),
                TextField(
                    controller: _valueCtrl,
                    decoration: const InputDecoration(labelText: 'Значение')),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                        onPressed: _saving ? null : _save,
                        child: const Text('Сохранить настройку')),
                    OutlinedButton(
                        onPressed: _loading ? null : _load,
                        child: const Text('Обновить')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Текущие настройки',
            child: _settings.isEmpty
                ? const Text('Настроек пока нет.')
                : Column(
                    children: _settings.map((s) {
                      final m = s as Map<String, dynamic>;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${m['key']}'),
                        subtitle: Text('${m['value']}'),
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}

class AdminTopupsPage extends StatefulWidget {
  const AdminTopupsPage({super.key});

  @override
  State<AdminTopupsPage> createState() => _AdminTopupsPageState();
}

class _AdminTopupsPageState extends State<AdminTopupsPage> {
  List<dynamic> _topups = [];
  String _message = '';
  bool _loading = false;
  String? _busyAction;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _runAction(String action, Future<void> Function() task) async {
    setState(() => _busyAction = action);
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '$action failed: $e');
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await AdminApiClient.instance.get('/admin/topups');
      if (!mounted) return;
      setState(() {
        _topups = List<dynamic>.from(res.data as List);
        _message = 'Загружено пополнений: ${_topups.length}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Не удалось загрузить данные: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _approve(String id) => _runAction('Approve topup', () async {
        await AdminApiClient.instance.post('/admin/topups/$id/approve', data: {
          'reason': 'Approved via admin_web',
        });
        await _load();
      });

  Future<void> _reject(String id) => _runAction('Reject topup', () async {
        await AdminApiClient.instance.post('/admin/topups/$id/reject', data: {
          'reason': 'Rejected via admin_web',
        });
        await _load();
      });

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: 'Пополнения',
      subtitle: 'Проверка заявок на пополнение кошельков.',
      child: ListView(
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Заявки',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: _topups.isEmpty
                ? const Text('Заявок на пополнение пока нет.')
                : Column(
                    children: _topups.map((t) {
                      final m = t as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18)),
                          tileColor: const Color(0xFFF7FAFC),
                          title: Text(
                              'Сумма ${m['amount']} ${rideCurrencySymbol(m)}'),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('ID ${m['id']} • ${m['status']}'),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                children: [
                                  FilledButton.tonal(
                                    onPressed: _busyAction == null &&
                                            m['status'] == 'PENDING'
                                        ? () => _approve(m['id'] as String)
                                        : null,
                                    child: const Text('Одобрить'),
                                  ),
                                  OutlinedButton(
                                    onPressed: _busyAction == null &&
                                            m['status'] == 'PENDING'
                                        ? () => _reject(m['id'] as String)
                                        : null,
                                    child: const Text('Отклонить'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}

class AdminPayoutsPage extends StatefulWidget {
  const AdminPayoutsPage({super.key, this.kaspi = false});
  final bool kaspi;

  @override
  State<AdminPayoutsPage> createState() => _AdminPayoutsPageState();
}

class _AdminPayoutsPageState extends State<AdminPayoutsPage> {
  List<dynamic> _payouts = [];
  String _message = '';
  bool _loading = false;
  String? _busyAction;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _runAction(String action, Future<void> Function() task) async {
    setState(() => _busyAction = action);
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '$action failed: $e');
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await AdminApiClient.instance
          .get(widget.kaspi ? '/admin/kaspi-payouts' : '/admin/payouts');
      if (!mounted) return;
      setState(() {
        _payouts = List<dynamic>.from(res.data as List);
        _message = 'Загружено выплат: ${_payouts.length}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Не удалось загрузить данные: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _decide(String id, {required bool paid}) async {
    final label = paid ? 'Выведено' : 'Отменить';
    if (widget.kaspi) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(paid ? 'Подтвердить перевод?' : 'Отменить заявку?'),
          content: Text(paid
              ? 'Отметьте выплату после перевода в Kaspi. Пользователь получит уведомление.'
              : 'Зарезервированная сумма вернётся на доступный баланс пользователя.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Назад'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(label),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || _busyAction != null) return;
    }
    final action = paid ? 'approve' : 'reject';
    await _runAction(label, () async {
      await AdminApiClient.instance.post('/admin/payouts/$id/$action', data: {
        'reason': widget.kaspi
            ? (paid
                ? 'Перевод Kaspi выполнен вручную'
                : 'Ручной вывод Kaspi отменён')
            : (paid
                ? 'Выплата одобрена в админке'
                : 'Выплата отклонена в админке'),
      });
      if (mounted) await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: widget.kaspi ? 'Kaspi выводы' : 'Выплаты',
      subtitle: widget.kaspi
          ? 'Ручные переводы с 09:00 до 22:00 по времени Астаны'
          : 'Обработка заявок на вывод средств.',
      child: ListView(
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Заявки',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: _payouts.isEmpty
                ? const Text('Заявок на вывод пока нет.')
                : Column(
                    children: _payouts.map((p) {
                      final m = p as Map<String, dynamic>;
                      final wallet = m['wallet'] as Map?;
                      final user = wallet?['user'] as Map?;
                      final status = switch (m['status']) {
                        'PENDING' => 'Ожидает перевода',
                        'APPROVED' => 'Выведено',
                        'REJECTED' => 'Отменено',
                        _ => '${m['status']}',
                      };
                      final recipient = '${m['kaspiPhone'] ?? ''}';
                      final role =
                          user?['role'] == 'DRIVER' ? 'Водитель' : 'Пассажир';
                      final referral = m['source'] == 'REFERRAL';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18)),
                          tileColor: const Color(0xFFF7FAFC),
                          title: Text(
                              'Сумма ${m['amount']} ${rideCurrencySymbol(m)}'),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(status),
                              if (widget.kaspi) ...[
                                const SizedBox(height: 6),
                                Text(
                                    '$role · ${user?['name'] ?? ''} · ${user?['phone'] ?? ''}'),
                                SelectableText(
                                    '${m['recipientName']} · $recipient'),
                                Text(
                                    'Текущий доступный баланс: ${wallet?['money'] ?? 0} ₸'),
                                if (referral)
                                  Text(
                                      'Доступный реферальный баланс: ${wallet?['referralMoney'] ?? 0} ₸'),
                                if (m['status'] == 'PENDING')
                                  Text(
                                      'В резерве по этой заявке: ${m['amount']} ₸'),
                                TextButton.icon(
                                  onPressed: () => Clipboard.setData(
                                      ClipboardData(text: recipient)),
                                  icon:
                                      const Icon(Icons.copy_outlined, size: 16),
                                  label: const Text('Скопировать номер Kaspi'),
                                ),
                              ],
                              SelectableText('ID ${m['id']}'),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                children: [
                                  FilledButton.tonal(
                                    onPressed: _busyAction == null &&
                                            m['status'] == 'PENDING'
                                        ? () => _decide(m['id'] as String,
                                            paid: true)
                                        : null,
                                    child: Text(
                                        widget.kaspi ? 'Выведено' : 'Одобрить'),
                                  ),
                                  OutlinedButton(
                                    onPressed: _busyAction == null &&
                                            m['status'] == 'PENDING'
                                        ? () => _decide(m['id'] as String,
                                            paid: false)
                                        : null,
                                    child: Text(widget.kaspi
                                        ? 'Отменить'
                                        : 'Отклонить'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}

class AdminOrdersPage extends StatefulWidget {
  const AdminOrdersPage({super.key});

  @override
  State<AdminOrdersPage> createState() => _AdminOrdersPageState();
}

class _AdminOrdersPageState extends State<AdminOrdersPage> {
  List<dynamic> _orders = [];
  String _message = '';
  bool _loading = false;
  String? _busyAction;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await AdminApiClient.instance.get('/admin/orders');
      if (!mounted) return;
      setState(() {
        _orders = List<dynamic>.from(res.data as List);
        _message = 'Загружено заказов: ${_orders.length}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Ошибка загрузки: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _setStatus(String id, String status) async {
    setState(() => _busyAction = 'status');
    try {
      await AdminApiClient.instance.patch('/admin/orders/$id', data: {
        'status': status,
        'reason': 'Ручное изменение статуса через admin_web',
      });
      setState(() => _message = 'Статус заказа $id изменён на $status');
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Ошибка смены статуса: $e');
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  Future<void> _showTimeline(String id) async {
    try {
      final res = await AdminApiClient.instance
          .get('/admin/orders/$id/events', query: {'take': 100});
      final events = List<dynamic>.from(res.data as List);
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Таймлайн заказа: $id'),
          content: SizedBox(
            width: 680,
            child: events.isEmpty
                ? const Text('Событий нет')
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: events.length,
                    itemBuilder: (context, i) {
                      final e = events[i] as Map<String, dynamic>;
                      return ListTile(
                        dense: true,
                        title: Text(
                            '${e['fromStatus'] ?? '-'} -> ${e['toStatus'] ?? '-'}'),
                        subtitle:
                            Text('${e['createdAt']} • ${e['source'] ?? '-'}'),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Закрыть')),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Ошибка загрузки таймлайна: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: 'Заказы',
      subtitle: 'Контроль статусов заказов и просмотр таймлайна.',
      child: ListView(
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Заказы',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: _orders.isEmpty
                ? const Text('Заказы не загружены.')
                : Column(
                    children: _orders.map((o) {
                      final m = o as Map<String, dynamic>;
                      final id = (m['id'] ?? '').toString();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18)),
                          tileColor: const Color(0xFFF7FAFC),
                          title: Text('${m['mode']} • ${m['status']}'),
                          subtitle: Text(
                              'ID $id • цена ${m['price']} ${rideCurrencySymbol(m)}'),
                          trailing: Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton(
                                onPressed: () => _showTimeline(id),
                                child: const Text('Таймлайн'),
                              ),
                              PopupMenuButton<String>(
                                enabled: _busyAction == null,
                                tooltip: 'Change status',
                                onSelected: (status) => _setStatus(id, status),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                      value: 'SEARCHING_DRIVER',
                                      child: Text('SEARCHING_DRIVER')),
                                  PopupMenuItem(
                                      value: 'DRIVER_ASSIGNED',
                                      child: Text('DRIVER_ASSIGNED')),
                                  PopupMenuItem(
                                      value: 'DRIVER_EN_ROUTE',
                                      child: Text('DRIVER_EN_ROUTE')),
                                  PopupMenuItem(
                                      value: 'DRIVER_ARRIVED',
                                      child: Text('DRIVER_ARRIVED')),
                                  PopupMenuItem(
                                      value: 'IN_PROGRESS',
                                      child: Text('IN_PROGRESS')),
                                  PopupMenuItem(
                                      value: 'COMPLETED',
                                      child: Text('COMPLETED')),
                                  PopupMenuItem(
                                      value: 'CANCELLED',
                                      child: Text('CANCELLED')),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}

class AdminNotificationsPage extends StatefulWidget {
  const AdminNotificationsPage({super.key});

  @override
  State<AdminNotificationsPage> createState() => _AdminNotificationsPageState();
}

class _AdminNotificationsPageState extends State<AdminNotificationsPage> {
  static const _audiences = {
    'ALL': 'Все пользователи',
    'DRIVER': 'Водители',
    'PASSENGER': 'Пассажиры',
  };
  static const _driverStatuses = {
    'ANY': 'Любой статус',
    'ONLINE': 'На линии',
    'OFFLINE': 'Вне линии',
  };
  static const _orderActivities = {
    'ANY': 'Любая активность',
    'RECENT': 'Заказывали за указанный период',
    'INACTIVE': 'Не заказывали за указанный период',
    'NEVER': 'Никогда не заказывали',
  };
  List<Map<String, dynamic>> _locations = [];
  Set<String> _cities = {}, _regions = {};
  String _audience = 'ALL', _driverStatus = 'ANY', _orderActivity = 'ANY';
  final _daysCtrl = TextEditingController(text: '30');
  bool _locationScoped = false;
  Map? _preview;
  int _previewRequest = 0;

  void _invalidatePreview() {
    _previewRequest++;
    _preview = null;
  }

  Map<String, dynamic> _filters() => {
        'audience': _audience,
        'cityIds': _locationScoped ? _cities.toList() : <String>[],
        'regionKeys': _locationScoped ? _regions.toList() : <String>[],
        'driverStatus': _driverStatus,
        'orderActivity': _orderActivity,
        'days': ['RECENT', 'INACTIVE'].contains(_orderActivity)
            ? int.tryParse(_daysCtrl.text) ?? 0
            : 30,
      };

  bool _canPreview() {
    if (_locationScoped && _cities.isEmpty && _regions.isEmpty) {
      setState(() => _message = 'Выберите хотя бы один город или область');
      return false;
    }
    return true;
  }

  Future<void> _loadLocations() async {
    try {
      final result =
          await AdminApiClient.instance.get('/admin/notifications/locations');
      if (mounted) {
        setState(() => _locations = (result.data as List)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList());
      }
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Не удалось загрузить города пользователей');
      }
    }
  }

  Map<String, String> get _cityOptions => {
        for (final city in _locations)
          '${city['id']}':
              '${city['name']}${city['region'] == null ? '' : ' · ${city['region']}'}',
      };
  Map<String, String> get _regionOptions => {
        for (final city in _locations)
          if ((city['region'] as String?)?.trim().isNotEmpty ?? false)
            '${city['countryCode']}|${city['region']}':
                '${city['region']} · ${city['countryCode']}',
      };

  Future<void> _selectLocations({required bool regions}) async {
    final options = regions ? _regionOptions : _cityOptions;
    final selected = {...(regions ? _regions : _cities)};
    var search = '';
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, update) {
        final rows = options.entries
            .where((row) => row.value.toLowerCase().contains(search))
            .toList()
          ..sort((a, b) => a.value.compareTo(b.value));
        return AlertDialog(
          title:
              Text(regions ? 'Области пользователей' : 'Города пользователей'),
          content: SizedBox(
              width: 440,
              height: 400,
              child: Column(children: [
                TextField(
                    decoration: const InputDecoration(labelText: 'Поиск'),
                    onChanged: (value) =>
                        update(() => search = value.trim().toLowerCase())),
                Expanded(
                    child: rows.isEmpty
                        ? const Center(child: Text('Нет совпадений'))
                        : ListView.builder(
                            itemCount: rows.length,
                            itemBuilder: (_, i) {
                              final row = rows[i];
                              return CheckboxListTile(
                                title: Text(row.value),
                                value: selected.contains(row.key),
                                onChanged: (checked) => update(() {
                                  if (checked == true) {
                                    selected.add(row.key);
                                  } else {
                                    selected.remove(row.key);
                                  }
                                }),
                              );
                            })),
              ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: () => Navigator.pop(context, selected),
                child: const Text('Применить')),
          ],
        );
      }),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (regions) {
        _regions = result;
      } else {
        _cities = result;
      }
      _invalidatePreview();
    });
  }

  Future<void> _previewAudience() =>
      _runAction('Проверить аудиторию', () async {
        if (!_canPreview()) return;
        final serial = ++_previewRequest;
        final response = await AdminApiClient.instance
            .post('/admin/notifications/preview', data: _filters());
        if (mounted && serial == _previewRequest) {
          setState(() => _preview = response.data as Map);
        }
      });

  Widget _dropdown(String label, String value, Map<String, String> options,
      ValueChanged<String> change) {
    return DropdownButtonFormField<String>(
      key: ValueKey(label),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: options.entries
          .map((entry) =>
              DropdownMenuItem(value: entry.key, child: Text(entry.value)))
          .toList(),
      onChanged: (next) {
        if (next == null) return;
        setState(() {
          change(next);
          _invalidatePreview();
        });
      },
    );
  }

  String _campaignLabel(Map<String, dynamic> campaign) {
    final filters = (campaign['targeting'] as Map?) ?? {};
    final cityIds = (filters['cityIds'] as List?) ?? [];
    final regions = (filters['regionKeys'] as List?) ?? [];
    final geography = [
      if (campaign['city'] is Map) (campaign['city'] as Map)['name'],
      for (final id in cityIds) _cityOptions[id] ?? 'Город пользователя',
      for (final key in regions)
        _regionOptions[key] ?? key.toString().split('|').last,
    ];
    return [
      _audiences[campaign['audience']] ?? campaign['audience'],
      geography.isEmpty ? 'Все города' : geography.join(', '),
      if (filters['driverStatus'] != null && filters['driverStatus'] != 'ANY')
        _driverStatuses[filters['driverStatus']],
      if (filters['orderActivity'] != null && filters['orderActivity'] != 'ANY')
        '${_orderActivities[filters['orderActivity']]}${[
          'RECENT',
          'INACTIVE'
        ].contains(filters['orderActivity']) ? ' (${filters['days']} дн.)' : ''}',
    ].join(' · ');
  }

  List<dynamic> _campaigns = [];
  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  final Map<String, Map<String, dynamic>> _jobsByCampaign = {};
  String _message = '';
  bool _loading = false;
  String? _busyAction;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _loadLocations();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!_loading &&
          _jobsByCampaign.values
              .any((j) => ['QUEUED', 'RUNNING'].contains(j['status']))) {
        _load();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    _daysCtrl.dispose();
    super.dispose();
  }

  Future<void> _runAction(String action, Future<void> Function() task) async {
    setState(() => _busyAction = action);
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      final reason = e is DioException ? e.response?.data : null;
      final message = reason is Map ? reason['message'] : null;
      setState(() => _message = message is String
          ? message
          : 'Не удалось выполнить действие «$action».');
    } finally {
      if (mounted) {
        setState(() => _busyAction = null);
      }
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final campaignsRes =
          await AdminApiClient.instance.get('/admin/notifications');
      final jobsRes = await AdminApiClient.instance
          .get('/admin/notifications/jobs', query: {'limit': 200});
      final campaigns = List<dynamic>.from(campaignsRes.data as List);
      final jobs = List<dynamic>.from(jobsRes.data as List);
      final map = <String, Map<String, dynamic>>{};
      for (final raw in jobs) {
        if (raw is! Map) continue;
        final job = Map<String, dynamic>.from(raw);
        final campaignId = (job['campaignId'] ?? '').toString();
        if (campaignId.isEmpty) continue;
        final prev = map[campaignId];
        if (prev == null) {
          map[campaignId] = job;
          continue;
        }
        final prevAt = (prev['queuedAt'] ?? '').toString();
        final curAt = (job['queuedAt'] ?? '').toString();
        if (curAt.compareTo(prevAt) > 0) {
          map[campaignId] = job;
        }
      }
      if (!mounted) return;
      setState(() {
        _campaigns = campaigns;
        _jobsByCampaign
          ..clear()
          ..addAll(map);
        _message = 'Загружено кампаний: ${_campaigns.length}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Не удалось загрузить данные: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _create() => _runAction('Создать кампанию', () async {
        if (!_canPreview()) return;
        if (_titleCtrl.text.trim().isEmpty || _bodyCtrl.text.trim().isEmpty) {
          setState(() => _message = 'Укажите заголовок и текст уведомления');
          return;
        }
        await AdminApiClient.instance.post('/admin/notifications', data: {
          'title': _titleCtrl.text.trim(),
          'body': _bodyCtrl.text.trim(),
          ..._filters(),
        });
        if (!mounted) return;
        _titleCtrl.clear();
        _bodyCtrl.clear();
        await _load();
      });

  Future<void> _queueSend(Map<String, dynamic> campaign,
          {String? retryJobId}) =>
      _runAction('Отправить кампанию', () async {
        final id = campaign['id'];
        final response = await AdminApiClient.instance
            .post('/admin/notifications/preview', data: {
          ...?campaign['targeting'] as Map?,
          'audience': campaign['audience'],
          if (campaign['cityId'] != null) 'cityIds': [campaign['cityId']],
        });
        if (!mounted) return;
        final count = response.data as Map;
        if (count['devices'] == 0) {
          setState(
              () => _message = 'В выбранной аудитории нет устройств с push');
          return;
        }
        final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                  title: const Text('Отправить push-рассылку?'),
                  content: Text(
                      '${campaign['title']}\n${_campaignLabel(campaign)}\nПодходящих пользователей: ${count['users']}. Устройств с push: ${count['devices']}.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Отмена')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Отправить')),
                  ],
                ));
        if (!mounted || confirmed != true) return;
        final path = retryJobId == null
            ? '/admin/notifications/$id/send'
            : '/admin/notifications/jobs/$retryJobId/requeue';
        await AdminApiClient.instance.post(path, data: {
          'reason': 'Подтверждена отправка push-уведомления',
        });
        if (mounted) await _load();
      });

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      title: 'Push-рассылки',
      subtitle: 'Настройте аудиторию и проверьте получателей перед отправкой.',
      child: ListView(
        children: [
          _StatusBanner(message: _message),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Создание кампании',
            trailing: _RefreshButton(
                onPressed: _loading ? null : _load, loading: _loading),
            child: Column(
              children: [
                TextField(
                    controller: _titleCtrl,
                    decoration: const InputDecoration(labelText: 'Заголовок')),
                const SizedBox(height: 12),
                TextField(
                  controller: _bodyCtrl,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Текст'),
                ),
                const SizedBox(height: 12),
                _dropdown('Получатели', _audience, _audiences, (value) {
                  _audience = value;
                  _driverStatus = 'ANY';
                  _orderActivity = 'ANY';
                }),
                const SizedBox(height: 12),
                if (_audience == 'DRIVER')
                  _dropdown('Статус водителя', _driverStatus, _driverStatuses,
                      (value) => _driverStatus = value),
                if (_audience == 'PASSENGER')
                  _dropdown('Заказы пассажира', _orderActivity,
                      _orderActivities, (value) => _orderActivity = value),
                if (['RECENT', 'INACTIVE'].contains(_orderActivity))
                  Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: TextField(
                        controller: _daysCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        onChanged: (_) => setState(_invalidatePreview),
                        decoration:
                            const InputDecoration(labelText: 'Период, дней'),
                      )),
                SwitchListTile(
                  title: const Text('Ограничить городами и областями'),
                  value: _locationScoped,
                  onChanged: (value) => setState(() {
                    _locationScoped = value;
                    _invalidatePreview();
                  }),
                ),
                if (_locationScoped)
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    OutlinedButton(
                        onPressed: () => _selectLocations(regions: false),
                        child: Text('Города (${_cities.length})')),
                    OutlinedButton(
                        onPressed: () => _selectLocations(regions: true),
                        child: Text('Области (${_regions.length})')),
                    for (final id in _cities)
                      Chip(
                          label: Text(_cityOptions[id] ?? id),
                          onDeleted: () => setState(() {
                                _cities.remove(id);
                                _invalidatePreview();
                              })),
                    for (final id in _regions)
                      Chip(
                          label: Text(_regionOptions[id] ?? id),
                          onDeleted: () => setState(() {
                                _regions.remove(id);
                                _invalidatePreview();
                              })),
                  ]),
                if (_preview != null)
                  Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                          'Пользователей: ${_preview!['users']} · устройств с push: ${_preview!['devices']}')),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _busyAction == null ? _previewAudience : null,
                      child: const Text('Проверить аудиторию'),
                    ),
                    FilledButton(
                        onPressed: _busyAction == null ? _create : null,
                        child: const Text('Создать кампанию')),
                    OutlinedButton(
                        onPressed: _loading ? null : _load,
                        child: const Text('Обновить статусы')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Кампании',
            child: _campaigns.isEmpty
                ? const Text('Кампании не найдены.')
                : Column(
                    children: _campaigns.map((raw) {
                      final c = raw as Map<String, dynamic>;
                      final job = _jobsByCampaign[c['id']];
                      final jobStatus =
                          (job?['status'] ?? '').toString().toUpperCase();
                      final jobLabel = const {
                            'QUEUED': 'В очереди',
                            'RUNNING': 'Отправляется',
                            'DONE': 'Завершена',
                            'FAILED': 'Ошибка'
                          }[jobStatus] ??
                          jobStatus;
                      final jobId = (job?['id'] ?? '').toString();
                      final sent = c['isSent'] == true;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18)),
                          tileColor: const Color(0xFFF7FAFC),
                          title: Text('${c['title'] ?? ''}'),
                          subtitle: Text(
                              '${c['body'] ?? ''}\n${_campaignLabel(c)}\n${sent ? 'Передано push-сервису' : (job?['successCount'] ?? 0) > 0 ? 'Отправлено частично' : 'Не отправлено'}${jobStatus.isNotEmpty ? ' • $jobLabel' : ''}\nПринято сервисом: ${job?['successCount'] ?? 0}, ошибок: ${job?['failCount'] ?? 0}${(job?['lastError'] ?? '').toString().isNotEmpty ? '\n${job?['lastError']}' : ''}'),
                          isThreeLine: true,
                          trailing: sent
                              ? const Text('Отправлено')
                              : Wrap(
                                  spacing: 8,
                                  children: [
                                    FilledButton.tonal(
                                      onPressed:
                                          _busyAction == null && job == null
                                              ? () => _queueSend(c)
                                              : null,
                                      child: const Text('В очередь'),
                                    ),
                                    if (jobStatus == 'FAILED' &&
                                        jobId.isNotEmpty &&
                                        (job?['successCount'] ?? 0) == 0)
                                      OutlinedButton(
                                        onPressed: _busyAction == null
                                            ? () =>
                                                _queueSend(c, retryJobId: jobId)
                                            : null,
                                        child: const Text('Повторить'),
                                      ),
                                  ],
                                ),
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}

class AdminFinanceAuditPage extends StatelessWidget {
  const AdminFinanceAuditPage({super.key});
  @override
  Widget build(BuildContext context) => const AdminShell(
      title: 'Финансовый аудит',
      subtitle: 'Деньги, бонусы, комиссии и поездки за выбранный период.',
      child: SingleChildScrollView(child: FinanceDashboard()));
}

class AdminShell extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;

  const AdminShell(
      {super.key, required this.title, required this.child, this.subtitle});

  static const _items = [
    ('/dashboard', 'Панель', Icons.grid_view_rounded),
    ('/drivers/review', 'Водители на проверке', Icons.fact_check_outlined),
    ('/whatsapp', 'Канал WhatsApp', Icons.chat_outlined),
    ('/users', 'Пользователи', Icons.people_alt_outlined),
    ('/drivers', 'Водители', Icons.verified_user_outlined),
    ('/trip-register', 'Заказы и поездки', Icons.route_outlined),
    ('/cities', 'Города', Icons.location_city_outlined),
    ('/tariffs', 'Тарифы', Icons.sell_outlined),
    ('/whatsapp-dialogs', 'Диалоги WhatsApp', Icons.forum_outlined),
    ('/settings', 'Настройки', Icons.tune_rounded),
    ('/topups', 'Пополнения', Icons.account_balance_wallet_outlined),
    ('/kaspi-payouts', 'Kaspi выводы', Icons.account_balance_wallet_outlined),
    ('/payouts', 'Выплаты', Icons.payments_outlined),
    ('/notifications', 'Push-рассылки', Icons.notifications_active_outlined),
    ('/attention', 'Требуют внимания', Icons.notification_important_outlined),
    ('/finance-audit', 'Финансовый аудит', Icons.receipt_long_outlined),
    ('/tax-self-employed', 'Самозанятые', Icons.person_outline),
    ('/tax-ie', 'ИП', Icons.business_center_outlined),
    ('/orders', 'Заказы', Icons.local_taxi_outlined),
    ('/trip-reviews', 'Проверка поездок', Icons.route_outlined),
    ('/rating-reviews', 'Разбор оценок', Icons.rate_review_outlined),
  ];

  Future<void> _logout(BuildContext context) async {
    await AdminApiClient.instance.logout();
    if (!context.mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, '/login', (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context)?.settings.name;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1100;
        final navigation = _SideNavigation(
          currentRoute: route,
          onLogout: () => _logout(context),
          onNavigate: (target) {
            if (route == target) {
              if (Scaffold.maybeOf(context)?.isDrawerOpen ?? false) {
                Navigator.pop(context);
              }
              return;
            }
            if (Scaffold.maybeOf(context)?.isDrawerOpen ?? false) {
              Navigator.pop(context);
            }
            Navigator.pushReplacementNamed(context, target);
          },
        );

        final content = Scaffold(
          appBar: AppBar(
            title: Text(title),
            actions: [
              IconButton(
                tooltip: 'Водители на проверке',
                onPressed: route == '/drivers/review'
                    ? null
                    : () => Navigator.pushNamed(context, '/drivers/review'),
                icon: const Icon(Icons.fact_check_outlined),
              ),
              IconButton(
                tooltip: 'Канал WhatsApp',
                onPressed: route == '/whatsapp'
                    ? null
                    : () => Navigator.pushNamed(context, '/whatsapp'),
                icon: const Icon(Icons.chat_outlined),
              ),
              const AdminAttentionBell(),
              const AdminRatingReviewBell(),
              const AdminTripReviewBell(),
              if (!wide)
                IconButton(
                  tooltip: 'Выйти',
                  onPressed: () => _logout(context),
                  icon: const Icon(Icons.logout_rounded),
                ),
            ],
          ),
          drawer: wide ? null : Drawer(child: navigation),
          body: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFFF4F7FB), Color(0xFFEAF2F7)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (wide) ...[
                      SizedBox(width: 280, child: navigation),
                      const SizedBox(width: 20),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineMedium
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          if (subtitle != null) ...[
                            const SizedBox(height: 6),
                            Text(subtitle!,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyLarge
                                    ?.copyWith(color: const Color(0xFF516173))),
                          ],
                          const SizedBox(height: 20),
                          Expanded(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(28),
                                border:
                                    Border.all(color: const Color(0xFFD7E2EC)),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: child,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        return content;
      },
    );
  }
}

class _SideNavigation extends StatelessWidget {
  final String? currentRoute;
  final VoidCallback onLogout;
  final ValueChanged<String> onNavigate;

  const _SideNavigation({
    required this.currentRoute,
    required this.onLogout,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF0B2239),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'INTERCITY Admin',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'Операции, финансы и диспетчеризация в одном месте.',
              style: TextStyle(color: Color(0xFF9FB3C8)),
            ),
            const SizedBox(height: 20),
            Expanded(
              child: ListView(
                children: AdminShell._items.map((item) {
                  final selected = currentRoute == item.$1;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(18),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18)),
                        selected: selected,
                        selectedTileColor: const Color(0xFF123B5B),
                        iconColor: Colors.white,
                        textColor: Colors.white,
                        selectedColor: Colors.white,
                        leading: Icon(item.$3),
                        title: Text(item.$2),
                        onTap: () => onNavigate(item.$1),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onLogout,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFF31506E)),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Выйти'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;

  const _SectionCard({required this.title, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}

enum BannerTone { info, error }

class _StatusBanner extends StatelessWidget {
  final String message;
  final BannerTone tone;

  const _StatusBanner({
    required this.message,
    this.tone = BannerTone.info,
  });

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return const SizedBox.shrink();
    final error =
        tone == BannerTone.error || message.toLowerCase().contains('ошибка');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: error ? const Color(0xFFFFF1F0) : const Color(0xFFEAF6FF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
            color: error ? const Color(0xFFF3B7B2) : const Color(0xFFB8D8EF)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(error
                ? Icons.error_outline_rounded
                : Icons.info_outline_rounded),
            const SizedBox(width: 12),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }
}

class _RefreshButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final bool loading;

  const _RefreshButton({required this.onPressed, required this.loading});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: loading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded),
      label: Text(loading ? 'Загрузка' : 'Обновить'),
    );
  }
}

class _HealthStrip extends StatelessWidget {
  final String title;
  final bool healthy;

  const _HealthStrip({required this.title, required this.healthy});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: healthy ? const Color(0xFFEAFBF3) : const Color(0xFFFFF3E8),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(
              healthy
                  ? Icons.check_circle_outline_rounded
                  : Icons.warning_amber_rounded,
              color:
                  healthy ? const Color(0xFF15803D) : const Color(0xFFB45309),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(title)),
          ],
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;

  const _StatChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 180,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF7FAFC),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD7E2EC)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: const Color(0xFF516173))),
          const SizedBox(height: 6),
          Text(value,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _TariffList extends StatelessWidget {
  final List<dynamic> items;
  final Future<void> Function(String id) onDelete;
  final bool cityAware;
  final String emptyMessage;
  final String? commissionCaption;
  final void Function(Map<String, dynamic>)? onEdit;

  const _TariffList({
    required this.items,
    required this.onDelete,
    this.cityAware = false,
    this.emptyMessage = 'Тарифы не загружены.',
    this.onEdit,
    this.commissionCaption,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Text(emptyMessage);
    }
    return Column(
      children: items.map((t) {
        final m = t as Map<String, dynamic>;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ListTile(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            tileColor: const Color(0xFFF7FAFC),
            onTap: onEdit == null ? null : () => onEdit!(m),
            title: Text('${m['name']}'),
            subtitle: Text(
              (cityAware
                      ? 'ID ${m['id']} • активен ${m['isActive']} • город ${((m['city'] as Map?)?['name'] ?? m['cityId'])}\nБаза: ${m['basePrice']} ${rideCurrencySymbol(m)} • км: ${m['pricePerKm']} ${rideCurrencySymbol(m)} • мин: ${m['pricePerMin']} ${rideCurrencySymbol(m)} • минимум: ${m['minPrice']} ${rideCurrencySymbol(m)}'
                      : 'ID ${m['id']} • активен ${m['isActive']} • ${m['countryCode'] ?? 'KZ'}\nБаза: ${m['basePrice']} • км: ${m['pricePerKm']} • кг: ${m['pricePerKg']} • минимум: ${m['minPrice']}') +
                  (commissionCaption == null ? '' : '\n$commissionCaption'),
            ),
            trailing: OutlinedButton(
              onPressed: () => onDelete(m['id'] as String),
              child: const Text('Удалить'),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _DriverDailyBonusSettingsCard extends StatefulWidget {
  const _DriverDailyBonusSettingsCard();
  @override
  State<_DriverDailyBonusSettingsCard> createState() =>
      _DriverDailyBonusSettingsCardState();
}

class _DriverDailyBonusSettingsCardState
    extends State<_DriverDailyBonusSettingsCard> {
  final _targets = {
    for (final c in ['KZT', 'RUB']) c: TextEditingController(text: '10')
  };
  final _rewards = {
    for (final c in ['KZT', 'RUB']) c: TextEditingController(text: '1000')
  };
  final _enabled = {'KZT': false, 'RUB': false};
  bool _busy = true;
  bool _ready = false;
  String _error = '';
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _targets.values) {
      c.dispose();
    }
    for (final c in _rewards.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await AdminApiClient.instance.get('/admin/settings');
      if (!mounted) return;
      for (final currency in _enabled.keys) {
        final rows = (res.data as List)
            .whereType<Map>()
            .where((r) => r['key'] == 'driverDailyBonus$currency');
        if (rows.isNotEmpty) {
          final data = jsonDecode(rows.first['value'].toString()) as Map;
          _enabled[currency] = data['enabled'] == true;
          _targets[currency]!.text = '${data['targetOrders']}';
          _rewards[currency]!.text = '${data['rewardAmount']}';
        }
      }
      _ready = true;
    } catch (e) {
      _error = 'Не удалось загрузить акцию: $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    for (final c in _enabled.keys) {
      final target = int.tryParse(_targets[c]!.text),
          amount = double.tryParse(_rewards[c]!.text);
      if (target == null ||
          target < 1 ||
          target > 1000 ||
          amount == null ||
          !amount.isFinite ||
          amount <= 0 ||
          amount > 1000000) {
        setState(() => _error =
            'Укажите от 1 до 1000 заказов и положительную сумму до 1000000.');
        return;
      }
    }
    setState(() => _busy = true);
    try {
      for (final c in _enabled.keys) {
        await AdminApiClient.instance.post('/admin/settings', data: {
          'key': 'driverDailyBonus$c',
          'value': jsonEncode({
            'enabled': _enabled[c],
            'targetOrders': int.parse(_targets[c]!.text),
            'rewardAmount': double.parse(_rewards[c]!.text)
          })
        });
      }
      if (mounted) setState(() => _error = 'Ежедневные бонусы сохранены');
    } catch (e) {
      if (mounted) setState(() => _error = 'Ошибка сохранения: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _SectionCard(
      title: 'Ежедневные бонусы водителям',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text(
            'Сутки акции: 00:00–24:00 UTC+5. Бонус за цель начисляется один раз в сутки на основной баланс. Городские и межгородские завершённые заказы учитываются в своей валюте.'),
        for (final c in _enabled.keys) ...[
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(c == 'KZT' ? 'Казахстан · тенге' : 'Россия · рубли'),
              value: _enabled[c]!,
              onChanged: _busy ? null : (v) => setState(() => _enabled[c] = v)),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _targets[c],
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Заказов за сутки'))),
            const SizedBox(width: 12),
            Expanded(
                child: TextField(
                    controller: _rewards[c],
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: 'Бонус, $c')))
          ]),
          const SizedBox(height: 12),
        ],
        if (_error.isNotEmpty) Text(_error),
        FilledButton(
            onPressed: _busy || !_ready ? null : _save,
            child: Text(_busy ? 'Загрузка…' : 'Сохранить акцию')),
      ]));
}
