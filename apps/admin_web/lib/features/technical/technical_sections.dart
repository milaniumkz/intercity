import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'technical_api.dart';

part 'technical_actions.dart';

class TechnicalHome extends StatelessWidget {
  const TechnicalHome({
    super.key,
    required this.api,
    required this.permissions,
    required this.onSignOut,
    this.beforeSignOut,
    this.onSessionEnded,
  });

  final TechnicalApi api;
  final Set<String> permissions;
  final VoidCallback onSignOut;
  final Future<void> Function()? beforeSignOut;
  final VoidCallback? onSessionEnded;

  @override
  Widget build(BuildContext context) {
    final sections = [
      ('Состояние сервисов', '/overview', Icons.monitor_heart_outlined),
      if (permissions.contains('events')) ...[
        (
          'Требуют внимания',
          '/attention',
          Icons.notification_important_outlined
        ),
        ('Проблемы', '/issues', Icons.warning_amber_outlined),
        ('Уведомления', '/notifications', Icons.notifications_outlined),
        ('Действия пользователей', '/activity', Icons.history),
        ('Файлы', '/files', Icons.folder_outlined),
        ('События', '/events', Icons.receipt_long_outlined),
      ],
      if (permissions.contains('personal')) ...[
        ('Пользователи', '/users', Icons.people_outline),
        ('Видеопроверки', '/identity-attempts', Icons.verified_user_outlined),
        ('Данные', '/data', Icons.dataset_outlined),
      ],
      if (permissions.contains('settings'))
        ('Настройки', '/settings', Icons.settings_outlined),
      if (permissions.containsAll({'settings', 'personal'}))
        ('Журнал аудита', '/audit', Icons.policy_outlined),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Техническая панель'),
        actions: [
          IconButton(
            tooltip: 'Выйти',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              try {
                await beforeSignOut?.call();
                await api.post('/logout', {});
              } catch (_) {
                // End the local session even if the network is unavailable.
              }
              await api.clear();
              onSignOut();
            },
          ),
        ],
      ),
      body: ListView(
        children: [
          for (final (title, path, icon) in sections)
            ListTile(
              title: Text(title),
              leading: Icon(icon),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openTechnicalSection(
                  context, api, title, path, permissions,
                  onSessionEnded: onSessionEnded ?? onSignOut),
            ),
        ],
      ),
    );
  }
}

Future<void> openTechnicalSection(BuildContext context, TechnicalApi api,
    String title, String path, Set<String> permissions,
    {VoidCallback? onSessionEnded}) {
  final uri = Uri.parse(path);
  return Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _SectionPage(
            api: api,
            title: title,
            path: uri.path,
            filters: uri.queryParameters,
            permissions: permissions,
            onSessionEnded: onSessionEnded,
          )));
}

class _SectionPage extends StatefulWidget {
  const _SectionPage({
    required this.api,
    required this.title,
    required this.path,
    required this.filters,
    required this.permissions,
    this.onSessionEnded,
  });

  final TechnicalApi api;
  final String title;
  final String path;
  final Map<String, String> filters;
  final VoidCallback? onSessionEnded;
  final Set<String> permissions;

  @override
  State<_SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<_SectionPage> {
  final _search = TextEditingController();
  late Future<dynamic> _pending;
  int _page = 1;
  String? _filter;
  static const _pageSize = 30;

  bool get _canSearch =>
      const {
        '/issues',
        '/users',
        '/events',
        '/activity',
        '/identity-attempts',
        '/files'
      }.contains(widget.path) ||
      RegExp(r'^/data/[^/]+$').hasMatch(widget.path);

  @override
  void initState() {
    super.initState();
    _pending = _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<dynamic> _load() => widget.api.get(widget.path, query: {
        if (widget.path == '/identity-attempts') 'status': 'ALL',
        ...widget.filters,
        if (_filter != null)
          (widget.path == '/activity' ? 'period' : 'status'): _filter,
        if (_search.text.trim().isNotEmpty) 'search': _search.text.trim(),
        'limit': _pageSize,
        'take': _pageSize,
        'page': _page,
        'skip': (_page - 1) * _pageSize,
      });

  void _goToPage(int page) {
    _page = page;
    _reload();
  }

  Future<void> _reload() async {
    final pending = _load();
    setState(() {
      _pending = pending;
    });
    try {
      await pending;
    } catch (_) {
      // FutureBuilder renders the service error.
    }
  }

  String? _rowPath(Map row) {
    final id = row['id'];
    final route = row['technicalRoute'];
    final issue = row['issueId'];
    final model = row['name'];
    if (widget.path == '/activity' && id is String) {
      return '/events/${Uri.encodeComponent(id)}';
    }
    if (widget.path == '/attention' && route is String) {
      return technicalNotificationPath(
          route.startsWith('/') ? route : '/$route');
    }
    if (widget.path == '/notifications' && issue is String) {
      return '/issues/${Uri.encodeComponent(issue)}';
    }
    if (widget.path == '/data' && model is String) {
      return '/data/${Uri.encodeComponent(model)}';
    }
    if (id is String &&
        (const {'/issues', '/users', '/events', '/files'}
                .contains(widget.path) ||
            widget.path.startsWith('/data/'))) {
      return '${widget.path}/${Uri.encodeComponent(id)}';
    }
    return null;
  }

  Future<void> _ack(Map row) async {
    try {
      await widget.api.post(
          widget.path == '/attention'
              ? '/attention/${row['id']}/read'
              : '/notifications/${row['id']}/ack',
          {});
      if (mounted) await _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(TechnicalApi.message(error))));
      }
    }
  }

  Iterable<Widget> _rows(List<dynamic> rows) sync* {
    if (rows.isEmpty) yield const Center(child: Text('Записей пока нет'));
    for (final row in rows.whereType<Map>()) {
      final title = widget.path == '/data'
          ? row['title']?.toString() ?? _title(row)
          : _title(row);
      final path = _rowPath(row);
      final subtitle = [
        row['body'],
        row['phone'],
        row['status'],
        row['severity']
      ].whereType<String>().join(' · ');
      final canAck = (widget.path == '/attention' && row['read'] != true) ||
          (widget.path == '/notifications' && row['acknowledgedAt'] == null);
      yield Card(
        child: ListTile(
          title: Text(title),
          subtitle: subtitle.isEmpty ? null : Text(subtitle),
          onTap: () {
            if (path != null) {
              openTechnicalSection(
                      context, widget.api, title, path, widget.permissions,
                      onSessionEnded: widget.onSessionEnded)
                  .then((_) {
                if (mounted) _reload();
              });
            } else {
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                        appBar: AppBar(title: Text(title)),
                        body: ListView(children: [
                          if (widget.path == '/identity-attempts')
                            ..._identityActions(row),
                          ..._fields(row),
                        ]),
                      )));
            }
          },
          trailing: canAck
              ? IconButton(
                  tooltip: 'Отметить прочитанным',
                  onPressed: () => _ack(row),
                  icon: const Icon(Icons.done),
                )
              : const Icon(Icons.chevron_right),
        ),
      );
    }
  }

  Future<void> _editIssue(Map issue) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _IssueEditor(
        issue: issue,
        save: (data) => widget.api.post(widget.path, data),
      ),
    );
    if (saved == true && mounted) await _reload();
  }

  Widget _periodOrStatus() {
    final activity = widget.path == '/activity';
    final options = activity
        ? const {
            '24h': 'За сутки',
            'week': 'За 7 дней',
            'month': 'За 30 дней',
            'all': 'За всё время'
          }
        : const {
            'ALL': 'Все попытки',
            'FAILURES': 'Неудачные попытки',
            'REVIEW': 'Ручная проверка',
            'VERIFIED': 'Пройденные',
            'FAILED': 'Ошибки',
            'REJECTED': 'Не пройдены',
            'EXPIRED': 'Срок истёк',
            'CONSUMED': 'Использованы'
          };
    final current = _filter ?? widget.filters[activity ? 'period' : 'status'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: DropdownButton<String>(
        isExpanded: true,
        value: options.containsKey(current) ? current : options.keys.first,
        items: options.entries
            .map((entry) =>
                DropdownMenuItem(value: entry.key, child: Text(entry.value)))
            .toList(),
        onChanged: (value) {
          _filter = value;
          _goToPage(1);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            IconButton(
                tooltip: 'Обновить',
                icon: const Icon(Icons.refresh),
                onPressed: _reload),
          ],
        ),
        body: Column(
          children: [
            if (widget.path == '/identity-attempts' ||
                widget.path == '/activity')
              _periodOrStatus(),
            if (_canSearch)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _goToPage(1),
                  decoration: const InputDecoration(
                    labelText: 'Поиск',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
            Expanded(
              child: FutureBuilder<dynamic>(
                future: _pending,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(TechnicalApi.message(snapshot.error!)),
                          TextButton(
                              onPressed: _reload,
                              child: const Text('Повторить')),
                        ],
                      ),
                    );
                  }
                  final data = snapshot.data;
                  final rows = data is List
                      ? data
                      : data is Map && data['items'] is List
                          ? data['items'] as List
                          : null;
                  final total = data is Map ? data['total'] as num? : null;
                  final paged =
                      rows != null && total != null && total > _pageSize;
                  return RefreshIndicator(
                    onRefresh: _reload,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (data is Map &&
                            data['issue'] is Map &&
                            widget.permissions.contains('events') &&
                            widget.path.startsWith('/issues/'))
                          OutlinedButton.icon(
                            onPressed: () => _editIssue(data['issue'] as Map),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Изменить состояние'),
                          ),
                        if (rows != null) ..._rows(rows),
                        if (data is Map) ..._managementActions(data),
                        if (rows == null && data is Map) ..._fields(data),
                        if (paged)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                tooltip: 'Предыдущая страница',
                                onPressed: _page <= 1
                                    ? null
                                    : () => _goToPage(_page - 1),
                                icon: const Icon(Icons.chevron_left),
                              ),
                              Text('Страница $_page'),
                              IconButton(
                                tooltip: 'Следующая страница',
                                onPressed: _page * _pageSize >= total
                                    ? null
                                    : () => _goToPage(_page + 1),
                                icon: const Icon(Icons.chevron_right),
                              ),
                            ],
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
}

class _IssueEditor extends StatefulWidget {
  const _IssueEditor({required this.issue, required this.save});

  final Map issue;
  final Future<dynamic> Function(Map<String, dynamic>) save;

  @override
  State<_IssueEditor> createState() => _IssueEditorState();
}

class _IssueEditorState extends State<_IssueEditor> {
  static const _statuses = {
    'NEW': 'Новая',
    'IN_REVIEW': 'На проверке',
    'CONFIRMED': 'Подтверждена',
    'NOT_CONFIRMED': 'Не подтверждена',
    'RESOLVED': 'Исправлена',
  };
  late String _status = _statuses.containsKey(widget.issue['status'])
      ? widget.issue['status'] as String
      : 'NEW';
  final _comment = TextEditingController();
  late final _verification =
      TextEditingController(text: widget.issue['verification'] as String?);
  late final _version =
      TextEditingController(text: widget.issue['fixedVersion'] as String?);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    _verification.dispose();
    _version.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_status == 'RESOLVED' &&
        (_verification.text.trim().isEmpty || _version.text.trim().isEmpty)) {
      setState(
          () => _error = 'Укажите результат проверки и версию исправления.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.save({
        'status': _status,
        if (_comment.text.trim().isNotEmpty) 'comment': _comment.text.trim(),
        if (_status == 'RESOLVED') ...{
          'verification': _verification.text.trim(),
          'fixedVersion': _version.text.trim(),
        },
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = TechnicalApi.message(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Состояние проблемы'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _status,
                items: [
                  for (final entry in _statuses.entries)
                    DropdownMenuItem(
                        value: entry.key, child: Text(entry.value)),
                ],
                onChanged:
                    _busy ? null : (value) => setState(() => _status = value!),
              ),
              if (_status == 'RESOLVED') ...[
                TextField(
                  controller: _verification,
                  decoration:
                      const InputDecoration(labelText: 'Результат проверки'),
                ),
                TextField(
                  controller: _version,
                  decoration:
                      const InputDecoration(labelText: 'Версия исправления'),
                ),
              ],
              TextField(
                controller: _comment,
                decoration: const InputDecoration(labelText: 'Комментарий'),
              ),
              if (_error case final error?) Text(error),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: _busy ? null : _submit,
              child: const Text('Сохранить')),
        ],
      );
}

String _title(Map row) =>
    '${row['title'] ?? row['name'] ?? row['action'] ?? row['login'] ?? row['type'] ?? row['id'] ?? 'Запись'}';

const _labels = {
  'status': 'Состояние',
  'phone': 'Телефон',
  'name': 'Имя',
  'title': 'Название',
  'database': 'База данных',
  'storage': 'Хранилище',
  'application': 'Приложение',
  'checkedAt': 'Время проверки',
  'issues': 'Проблемы',
  'issue': 'Описание проблемы',
  'events': 'События',
  'recommendation': 'Рекомендация',
  'records': 'Записи',
  'createdAt': 'Создано',
  'updatedAt': 'Обновлено',
  'severity': 'Важность',
  'rules': 'Правила',
  'accounts': 'Технические аккаунты',
  'permissions': 'Разрешения',
  'role': 'Роль',
};

Iterable<Widget> _fields(Map<dynamic, dynamic> values) sync* {
  for (final MapEntry(:key, :value) in values.entries) {
    if (value == null) continue;
    final label = _labels[key] ?? '$key';
    if (value is Map) {
      yield ExpansionTile(
          title: Text(label), children: _fields(value).toList());
    } else if (value is List) {
      yield ExpansionTile(
        title: Text('$label (${value.length})'),
        children: [
          for (final item in value)
            if (item is Map)
              ExpansionTile(
                  title: Text(_title(item)), children: _fields(item).toList())
            else
              ListTile(title: Text('$item')),
        ],
      );
    } else {
      yield ListTile(title: Text(label), subtitle: SelectableText('$value'));
    }
  }
}

String? technicalNotificationPath(String? path) {
  if (path == null || !path.startsWith('/')) return null;
  final uri = Uri.tryParse(path);
  const supported = {
    'attention',
    'issues',
    'users',
    'data',
    'notifications',
    'activity',
    'events',
    'files',
    'identity',
  };
  if (uri == null ||
      uri.hasAuthority ||
      uri.pathSegments.isEmpty ||
      !supported.contains(uri.pathSegments.first)) {
    return null;
  }
  final record = uri.queryParameters['record'];
  if (uri.path.startsWith('/data/') && record != null) {
    return '${uri.path}/${Uri.encodeComponent(record)}';
  }
  return uri.path == '/identity'
      ? uri.replace(path: '/identity-attempts').toString()
      : uri.toString();
}
