import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/api/admin_api_client.dart';
import '../../../core/services/identity_push.dart';
import 'admin_dashboard_page.dart';
import 'admin_people_page.dart';
import 'admin_attention_details.dart';

const attentionCategories = {
  'whatsapp-message': 'Сообщения WhatsApp',
  'whatsapp-channel': 'Подключение WhatsApp',
  'whatsapp-send': 'Отправка кодов WhatsApp',
  'identity': 'Видеопроверки',
  'identity-failed': 'Отказы видеопроверки',
  'topup-completed': 'Завершённые пополнения',
  'trip-review': 'Проверка поездок',
  'driver': 'Документы водителей',
  'topup': 'Пополнения',
  'payout': 'Выплаты',
  'kaspi-payout': 'Kaspi выводы',
  'complaint': 'Обращения',
  'technical': 'Технические проблемы'
};

class AdminAttentionBell extends StatefulWidget {
  const AdminAttentionBell({super.key});
  @override
  State<AdminAttentionBell> createState() => _AdminAttentionBellState();
}

class _AdminAttentionBellState extends State<AdminAttentionBell> {
  Timer? _timer;
  int _count = 0;
  String? _latest;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    try {
      final r = await AdminApiClient.instance
          .get('/admin/attention', query: {'unread': 'true', 'take': 1});
      if (!mounted) return;
      final rows = r.data['items'] as List? ?? [];
      final newest = rows.isEmpty ? null : '${rows.first['id']}';
      if (_latest != null && newest != null && newest != _latest) {
        IdentityPush.sound();
      }
      _latest = newest;
      setState(() => _count = (r.data['total'] as num? ?? 0).toInt());
    } catch (_) {
      /* Other admin sections remain usable during reconnect. */
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
      tooltip: 'Требуют внимания',
      onPressed: () => Navigator.pushNamed(context, '/attention'),
      icon: Badge(
          label: Text('$_count'),
          isLabelVisible: _count > 0,
          child: const Icon(Icons.notifications_active_outlined)));
}

class AdminAttentionPage extends StatefulWidget {
  const AdminAttentionPage(
      {super.key, this.initialCategory, this.initialAlertId});
  final String? initialCategory;
  final String? initialAlertId;
  @override
  State<AdminAttentionPage> createState() => _AdminAttentionPageState();
}

class _AdminAttentionPageState extends State<AdminAttentionPage> {
  Timer? _timer;
  List<dynamic> _rows = [];
  String _category = '', _severity = '', _state = 'OPEN';
  bool _unread = false, _busy = false;
  String? _error;
  bool _markingAll = false;
  int _skip = 0, _total = 0, _request = 0;
  DateTimeRange? _period;
  @override
  void initState() {
    super.initState();
    if (attentionCategories.containsKey(widget.initialCategory)) {
      _category = widget.initialCategory!;
    }
    _load();
    final alert = widget.initialAlertId;
    if (alert != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openDetails(alert);
      });
    }
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  Future<void> _openDetails(String id) async {
    final action = await showDialog<Object>(
      context: context,
      builder: (_) => AdminAttentionDetails(id: id),
    );
    if (!mounted) return;
    if (action is String) await Navigator.pushNamed(context, action);
    if (mounted && action != null) _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool replace = false}) async {
    if (_busy && !replace) return;
    _busy = true;
    final id = ++_request;
    try {
      final r = await AdminApiClient.instance.get('/admin/attention', query: {
        'state': _state,
        if (_category.isNotEmpty) 'category': _category,
        if (_severity.isNotEmpty) 'severity': _severity,
        if (_unread) 'unread': 'true',
        'skip': _skip,
        'take': 30,
        if (_period != null) ...{
          'from': _period!.start.toUtc().toIso8601String(),
          'to': _period!.end
              .add(const Duration(days: 1))
              .toUtc()
              .toIso8601String()
        }
      });
      if (mounted && id == _request) {
        setState(() {
          _rows = r.data['items'] as List? ?? [];
          _total = (r.data['total'] as num? ?? 0).toInt();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && id == _request) setState(() => _error = recordError(e));
    } finally {
      if (id == _request) _busy = false;
    }
  }

  Future<void> _markAllRead() async {
    if (_markingAll) return;
    setState(() => _markingAll = true);
    try {
      final response = await AdminApiClient.instance
          .post('/admin/attention/read-all', data: {});
      if (!mounted) return;
      setState(() => _skip = 0);
      await _load(replace: true);
      if (!mounted) return;
      final marked = response.data['marked'] as num? ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(marked == 0
            ? 'Непрочитанных уведомлений нет'
            : 'Отмечено прочитанным · $marked'),
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(recordError(error))));
      }
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) => AdminShell(
      title: 'Требуют внимания',
      subtitle:
          'Проверки, деньги, обращения и технические проблемы. Создание обычных заказов сюда не попадает.',
      child: ListView(children: [
        recordSection(context, 'Фильтры и уведомления', [
          Wrap(spacing: 16, runSpacing: 12, children: [
            DropdownButton<String>(
                value: _category,
                items: [
                  const DropdownMenuItem(
                      value: '', child: Text('Все категории')),
                  for (final e in attentionCategories.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value))
                ],
                onChanged: (v) {
                  setState(() {
                    _category = v ?? '';
                    _skip = 0;
                  });
                  _load();
                }),
            DropdownButton<String>(
                value: _severity,
                items: const [
                  DropdownMenuItem(value: '', child: Text('Вся критичность')),
                  DropdownMenuItem(
                      value: 'CRITICAL', child: Text('Критические')),
                  DropdownMenuItem(
                      value: 'WARNING', child: Text('Требуют внимания')),
                  DropdownMenuItem(value: 'INFO', child: Text('Информационные'))
                ],
                onChanged: (v) {
                  setState(() => _severity = v ?? '');
                  _load();
                }),
            DropdownButton<String>(
                value: _state,
                items: const [
                  DropdownMenuItem(
                      value: 'OPEN', child: Text('Ожидают действий')),
                  DropdownMenuItem(value: 'DONE', child: Text('Обработанные')),
                  DropdownMenuItem(value: 'ALL', child: Text('Все состояния'))
                ],
                onChanged: (v) {
                  setState(() => _state = v ?? 'OPEN');
                  _load();
                }),
            OutlinedButton(
                onPressed: () async {
                  final p = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now());
                  if (p != null) {
                    setState(() => _period = p);
                    _load();
                  }
                },
                child: const Text('Выбрать даты')),
            TextButton(
                onPressed: () {
                  setState(() => _period = null);
                  _load();
                },
                child: const Text('Убрать даты')),
            OutlinedButton.icon(
                onPressed: _markingAll ? null : _markAllRead,
                icon: const Icon(Icons.done_all),
                label: Text(
                    _markingAll ? 'Отмечаю…' : 'Отметить всё прочитанным')),
            const Text(
                'Push-уведомления подключаются автоматически после разрешения в браузере.')
          ]),
          SwitchListTile(
              title: const Text('Только непрочитанные'),
              value: _unread,
              onChanged: (v) {
                setState(() => _unread = v);
                _load();
              }),
          const Text(
              'Список обновляется автоматически каждые 5 секунд. Для фоновых push нужно разрешение браузера.'),
          if (_error != null) Text(_error!),
        ]),
        Text('Найдено: $_total'),
        for (final row in _rows)
          recordSection(context, '${row['title']}', [
            Text('${row['body']}'),
            if (row['pushError'] != null)
              Text('${row['pushError']}',
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            Text(
                '${recordTime(row['createdAt'])} · ${attentionCategories[row['category']] ?? row['category']} · ${row['resolvedAt'] == null ? 'Ожидает действий' : 'Обработано'}'),
            Wrap(spacing: 12, children: [
              FilledButton(
                  onPressed: () => _openDetails('${row['id']}'),
                  child: const Text('Открыть')),
              OutlinedButton(
                  onPressed: row['read'] == true
                      ? null
                      : () async {
                          await AdminApiClient.instance.post(
                              '/admin/attention/${row['id']}/read',
                              data: {});
                          _load();
                        },
                  child: Text(row['read'] == true
                      ? 'Прочитано'
                      : 'Отметить прочитанным'))
            ]),
          ]),
        if (_rows.isEmpty)
          const Padding(
              padding: EdgeInsets.all(16),
              child: Text('По выбранным условиям уведомлений нет.')),
        Row(children: [
          TextButton(
              onPressed: _skip == 0
                  ? null
                  : () {
                      _skip = (_skip - 30).clamp(0, 1 << 30);
                      _load();
                    },
              child: const Text('Назад')),
          TextButton(
              onPressed: _skip + 30 >= _total
                  ? null
                  : () {
                      _skip += 30;
                      _load();
                    },
              child: const Text('Далее'))
        ])
      ]));
}
