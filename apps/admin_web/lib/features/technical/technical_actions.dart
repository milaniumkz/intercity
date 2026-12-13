part of 'technical_sections.dart';

const _accountOperations = {
  'edit-profile': 'Изменить имя и телефон',
  'block': 'Заблокировать',
  'unblock': 'Разблокировать',
  'revoke-sessions': 'Завершить все сеансы',
  'temporary-password': 'Установить временный пароль',
  'delete-account': 'Удалить аккаунт',
};

const _walletFields = {
  'money': 'Денежный баланс, ₸',
  'bonus': 'Бонусы, ₸',
  'moneyRub': 'Денежный баланс, ₽',
  'bonusRub': 'Бонусы, ₽',
  'referralMoney': 'Реферальный баланс, ₸',
};

const _technicalPermissions = {
  'events': 'События',
  'personal': 'Персональные данные',
  'originals': 'Оригиналы файлов',
  'users': 'Управление пользователями',
  'danger': 'Подтверждаемые операции',
  'settings': 'Настройки',
};

extension on _SectionPageState {
  bool get _canManage => widget.permissions.containsAll({'users', 'danger'});

  Widget _action(String label, VoidCallback run) => OutlinedButton(
        onPressed: run,
        child: Text(label),
      );

  void _open(String label, String path) {
    openTechnicalSection(context, widget.api, label, path, widget.permissions,
            onSessionEnded: widget.onSessionEnded)
        .then((_) {
      if (mounted) _reload();
    });
  }

  Future<void> _operate(
    String title,
    String path,
    List<_ActionInput> inputs,
    Map<String, dynamic> Function(Map<String, String>) payload, {
    bool confirm = true,
    bool closePage = false,
    bool signOut = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ManagementDialog(
        title: title,
        inputs: inputs,
        confirm: confirm,
        submit: (values) => widget.api.post(path, payload(values)),
      ),
    );
    if (result != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(signOut
              ? 'Пароль изменён. Войдите с новым паролем.'
              : 'Операция выполнена')),
    );
    if (signOut) {
      await widget.api.clear();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
      widget.onSessionEnded?.call();
    } else if (closePage) {
      Navigator.of(context).pop();
    } else {
      await _reload();
    }
  }

  Iterable<Widget> _identityActions(Map row) sync* {
    final id = row['id'];
    if (row['hasVideo'] == true &&
        id is String &&
        widget.permissions.contains('originals')) {
      yield _action('Посмотреть видео', () {
        final url = widget.api
            .mediaUri('/identity-attempts/${Uri.encodeComponent(id)}/video');
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) =>
              _TechnicalVideo(uri: url, headers: widget.api.mediaHeaders),
        ));
      });
    }
    final userId = row['userId'];
    if (userId is String && widget.permissions.contains('personal')) {
      yield _action('Открыть пользователя',
          () => _open('Пользователь', '/users/${Uri.encodeComponent(userId)}'));
    }
  }

  void _showDocument(String title, String path) {
    final pending = widget.api.getImage(path);
    showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
              scrollable: true,
              title: Text(title),
              content: FutureBuilder(
                future: pending,
                builder: (_, snapshot) {
                  if (snapshot.hasError) {
                    return Text(TechnicalApi.message(snapshot.error!));
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return InteractiveViewer(
                      child: Image.memory(snapshot.data!,
                          errorBuilder: (_, __, ___) =>
                              const Text('Не удалось открыть изображение')));
                },
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: const Text('Закрыть'))
              ],
            ));
  }

  Iterable<Widget> _managementActions(Map data) sync* {
    final path = widget.path;
    final user = data['user'];
    if (RegExp(r'^/files/[^/]+$').hasMatch(path) &&
        widget.permissions.contains('originals') &&
        data['deletedAt'] == null) {
      yield _action('Открыть оригинал',
          () => _showDocument('Оригинал', '$path/original'));
    }
    if (user is Map && RegExp(r'^/users/[^/]+$').hasMatch(path)) {
      yield _action(
          'Заказы и поездки', () => _open('Заказы и поездки', '$path/trips'));
      yield _action(
          'Видеопроверки',
          () => _open('Видеопроверки',
              '/identity-attempts?userId=${Uri.encodeQueryComponent(user['id'].toString())}&status=ALL'));
      if (widget.permissions.contains('users')) {
        yield _action('Кошелёк', () => _open('Кошелёк', '$path/wallet'));
      }
      if (widget.permissions.contains('originals') &&
          user['driverProfile'] is Map) {
        final documents = user['driverProfile'] as Map;
        for (final entry in const {
          'selfieUrl': 'Фото водителя',
          'passportUrl': 'Удостоверение личности',
          'driverLicenseUrl': 'Водительское удостоверение',
          'techPassportFrontUrl': 'Техпаспорт · лицевая сторона',
          'techPassportBackUrl': 'Техпаспорт · оборотная сторона',
        }.entries) {
          final url = documents[entry.key];
          if (url is! String || url.isEmpty) continue;
          final documentPath = url.startsWith('/api/driver/docs/files/')
              ? '/files/${Uri.encodeComponent(url.split('/').last)}/original'
              : '$path/documents/${entry.key}';
          yield _action(
              entry.value, () => _showDocument(entry.value, documentPath));
        }
      }
      if (_canManage && user['role'] != 'ADMIN') {
        for (final operation in _accountOperations.entries) {
          if (operation.key == 'block' && user['blockedAt'] != null ||
              operation.key == 'unblock' && user['blockedAt'] == null) {
            continue;
          }
          yield _action(
              operation.value, () => _editUser(path, user, operation));
        }
      }
    }
    if (RegExp(r'^/users/[^/]+/wallet$').hasMatch(path) && _canManage) {
      final wallet = data['wallet'] as Map? ?? const {};
      for (final entry in _walletFields.entries) {
        final current = num.tryParse('${wallet[entry.key]}') ?? 0;
        yield _action('${entry.value} · ${current.toStringAsFixed(2)}',
            () => _adjustWallet(path, entry, current));
      }
    }
    final record = data['record'];
    if (_canManage && record is Map && path.startsWith('/data/')) {
      final model = Uri.parse(path).pathSegments[1];
      if (const {'Order', 'IntercityRequest'}.contains(model) &&
          !const {'IN_PROGRESS', 'COMPLETED', 'CANCELLED'}
              .contains(record['status'])) {
        yield _action(
            'Отменить заказ',
            () => _operate(
                'Отменить заказ', '$path/cancel', const [], _confirmation));
      }
      yield _action('Изменить поля записи',
          () => _chooseRecordField(path, model, record, data['version']));
    }
    if (path == '/settings') {
      yield _action(
          'Сменить свой пароль',
          () => _operate(
                'Сменить свой пароль',
                '/me/password',
                const [
                  _ActionInput('currentPassword', 'Текущий пароль',
                      secret: true),
                  _ActionInput('newPassword', 'Новый пароль', secret: true)
                ],
                (values) => {...values},
                confirm: false,
                signOut: true,
              ));
      final rules = (data['rules'] as List? ?? const []).whereType<Map>();
      final defaults = data['defaults'];
      if (defaults is Map) {
        for (final rule in defaults.entries) {
          final key = rule.key.toString();
          final title = const {
                'image': 'Качество изображений',
                'retention': 'Сроки хранения',
                'security': 'Правило повторных отказов'
              }[key] ??
              key;
          final value = rules
                  .where((entry) => entry['key'] == key)
                  .firstOrNull?['value'] ??
              rule.value;
          yield _action(title, () => _editRule(key, title, value));
        }
      }
      yield _action('Проверить цепочку аудита', () async {
        try {
          final result = await widget.api.post('/audit/verify', {});
          if (mounted) {
            await showDialog<void>(
                context: context,
                builder: (dialog) => AlertDialog(
                      title: const Text('Цепочка аудита'),
                      content: SingleChildScrollView(
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: result is Map
                                  ? _fields(result).toList()
                                  : [Text('$result')])),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(dialog),
                            child: const Text('Закрыть'))
                      ],
                    ));
          }
        } catch (error) {
          _showActionError(error);
        }
      });
      if (widget.permissions.contains('danger')) {
        yield _action('Создать технический доступ', () => _editAccess(null));
        for (final account
            in (data['accounts'] as List? ?? const []).whereType<Map>()) {
          yield _action(
              'Доступ · ${account['login']}', () => _editAccess(account));
        }
      }
    }
  }

  void _showActionError(Object error) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(TechnicalApi.message(error))),
      );
    }
  }

  Future<void> _editUser(String path, Map user, MapEntry<String, String> op) =>
      _operate(
          op.value,
          '$path/${op.key}',
          [
            if (op.key == 'edit-profile') ...[
              _ActionInput('name', 'Имя пользователя',
                  initial: user['name']?.toString() ?? ''),
              _ActionInput('phone', 'Телефон пользователя',
                  initial: user['phone']?.toString() ?? ''),
            ],
            if (op.key == 'temporary-password')
              const _ActionInput('temporaryPassword', 'Новый временный пароль',
                  secret: true),
          ],
          (values) => {
                ..._confirmation(values),
                if (op.key == 'edit-profile')
                  'fields': {'name': values['name'], 'phone': values['phone']},
                if (op.key == 'temporary-password')
                  'temporaryPassword': values['temporaryPassword'],
              },
          closePage: op.key == 'delete-account');

  Future<void> _adjustWallet(
      String path, MapEntry<String, String> field, num current) {
    final random = Random.secure();
    final chars =
        List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
    final operationId =
        '${chars.substring(0, 8)}-${chars.substring(8, 12)}-${chars.substring(12, 16)}-${chars.substring(16, 20)}-${chars.substring(20)}';
    return _operate(
        field.value,
        '$path-adjustment',
        [
          _ActionInput('value', 'Новый итоговый баланс',
              initial: current.toStringAsFixed(2), number: true),
        ],
        (values) => {
              ..._confirmation(values),
              'field': field.key,
              'expected': current,
              'operationId': operationId,
              'value': _number(values['value']!),
            });
  }

  Future<void> _chooseRecordField(
      String path, String model, Map record, Object? version) async {
    try {
      final catalog = await widget.api.get('/data') as List;
      final meta =
          catalog.whereType<Map>().firstWhere((item) => item['name'] == model);
      final editable = (meta['fields'] as List)
          .whereType<Map>()
          .where((field) => field['editable'] == true)
          .toList();
      if (!mounted) return;
      if (editable.isEmpty) {
        throw const FormatException('У записи нет редактируемых полей');
      }
      final field = await showDialog<Map>(
          context: context,
          builder: (dialog) => SimpleDialog(
                title: const Text('Поле записи'),
                children: [
                  for (final entry in editable)
                    SimpleDialogOption(
                        onPressed: () => Navigator.pop(dialog, entry),
                        child: Text('${entry['label']}'))
                ],
              ));
      if (field == null || !mounted) return;
      final key = field['name'] as String;
      final value = record[key];
      final type = field['type'];
      final options = <String>[
        if (type == 'Boolean') ...['true', 'false'],
        ...(field['options'] as List? ?? const [])
            .map((item) => item.toString()),
      ];
      await _operate('Изменить ${field['label']}', path, [
        _ActionInput('value', '${field['label']}',
            initial: value == null
                ? ''
                : field['list'] == true
                    ? (value as List).join(', ')
                    : type == 'Json'
                        ? jsonEncode(value)
                        : value.toString(),
            options: options,
            required: field['nullable'] != true,
            number: const {'Int', 'Float', 'Decimal'}.contains(type)),
      ], (values) {
        final raw = values['value']!;
        final Object? converted;
        if (raw.isEmpty && field['nullable'] == true) {
          converted = null;
        } else if (field['list'] == true) {
          converted = raw
              .split(',')
              .map((part) => part.trim())
              .where((part) => part.isNotEmpty)
              .toList();
        } else {
          converted = switch (type) {
            'Int' => int.tryParse(raw) ??
                (throw const FormatException('Введите целое число')),
            'Decimal' || 'Float' => _number(raw),
            'Boolean' => raw == 'true',
            'DateTime' => DateTime.parse(raw).toUtc().toIso8601String(),
            'Json' => jsonDecode(raw),
            _ => raw,
          };
        }
        return {
          ..._confirmation(values),
          'version': version,
          'fields': {key: converted}
        };
      });
    } catch (error) {
      _showActionError(error);
    }
  }

  Future<void> _editRule(String key, String title, Object? value) => _operate(
        title,
        '/settings/rules/${Uri.encodeComponent(key)}',
        [
          _ActionInput('value', 'Правило (JSON)',
              initial: const JsonEncoder.withIndent('  ').convert(value),
              lines: 6),
          const _ActionInput('password', 'Ваш технический пароль',
              secret: true),
        ],
        (values) => {
          'value': jsonDecode(values['value']!),
          'password': values['password']
        },
        confirm: false,
      );

  Future<void> _editAccess(Map? account) => _operate(
        account == null
            ? 'Создать технический доступ'
            : 'Изменить технический доступ',
        '/settings/accounts',
        [
          _ActionInput('login', 'Логин',
              initial: account?['login']?.toString() ?? ''),
          _ActionInput('newPassword', 'Новый пароль',
              secret: true, required: account == null),
          for (final permission in _technicalPermissions.entries)
            _ActionInput(permission.key, permission.value,
                toggle: true,
                initial: ((account?['permissions'] as List? ?? const ['events'])
                        .contains(permission.key))
                    .toString()),
          _ActionInput('disabled', 'Доступ отключён',
              toggle: true, initial: (account?['disabled'] == true).toString()),
          const _ActionInput('password', 'Ваш технический пароль',
              secret: true),
        ],
        (values) => {
          if (account != null) 'id': account['id'],
          'login': values['login'],
          if (values['newPassword']!.isNotEmpty)
            'newPassword': values['newPassword'],
          'permissions': _technicalPermissions.keys
              .where((key) => values[key] == 'true')
              .toList(),
          'disabled': values['disabled'] == 'true',
          'password': values['password'],
        },
        confirm: false,
      );
}

Map<String, dynamic> _confirmation(Map<String, String> values) => {
      'reason': values['reason'],
      'password': values['password'],
      'confirm': true,
    };

num _number(String value) {
  final result = num.tryParse(value.replaceAll(',', '.'));
  if (result == null || !result.isFinite) {
    throw const FormatException('Введите корректное число');
  }
  return result;
}

class _ActionInput {
  const _ActionInput(this.key, this.label,
      {this.initial = '',
      this.secret = false,
      this.required = true,
      this.number = false,
      this.toggle = false,
      this.lines = 1,
      this.options = const []});

  final String key;
  final String label;
  final String initial;
  final bool secret;
  final bool required;
  final bool number;
  final bool toggle;
  final int lines;
  final List<String> options;
}

class _ManagementDialog extends StatefulWidget {
  const _ManagementDialog(
      {required this.title,
      required this.inputs,
      required this.submit,
      required this.confirm});

  final String title;
  final List<_ActionInput> inputs;
  final Future<dynamic> Function(Map<String, String>) submit;
  final bool confirm;

  @override
  State<_ManagementDialog> createState() => _ManagementDialogState();
}

class _ManagementDialogState extends State<_ManagementDialog> {
  final _form = GlobalKey<FormState>();
  late final _inputs = [
    ...widget.inputs,
    if (widget.confirm) ...const [
      _ActionInput('reason', 'Причина', lines: 2),
      _ActionInput('password', 'Ваш технический пароль', secret: true),
    ],
  ];
  late final _controllers = {
    for (final input in _inputs)
      input.key: TextEditingController(text: input.initial),
  };
  bool _confirmed = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy ||
        (widget.confirm && !_confirmed) ||
        !_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.submit({
        for (final input in _inputs)
          input.key: input.secret
              ? _controllers[input.key]!.text
              : _controllers[input.key]!.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = TechnicalApi.message(error);
        });
      }
    }
  }

  Widget _field(_ActionInput input) {
    final controller = _controllers[input.key]!;
    if (input.toggle) {
      return CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(input.label),
          value: controller.text == 'true',
          onChanged: _busy
              ? null
              : (value) =>
                  setState(() => controller.text = (value == true).toString()));
    }
    final decoration = InputDecoration(labelText: input.label);
    String? validate(String? value) =>
        input.required && (value ?? '').trim().isEmpty
            ? 'Заполните поле'
            : null;
    if (input.options.isNotEmpty) {
      return DropdownButtonFormField<String>(
        initialValue:
            input.options.contains(controller.text) ? controller.text : null,
        isExpanded: true,
        decoration: decoration,
        items: input.options
            .map((choice) => DropdownMenuItem(
                value: choice,
                child: Text(choice == 'true'
                    ? 'Да'
                    : choice == 'false'
                        ? 'Нет'
                        : choice)))
            .toList(),
        validator: validate,
        onChanged: _busy ? null : (value) => controller.text = value ?? '',
      );
    }
    return TextFormField(
      controller: controller,
      enabled: !_busy,
      decoration: decoration,
      obscureText: input.secret,
      autocorrect: !input.secret,
      enableSuggestions: !input.secret,
      maxLines: input.lines,
      keyboardType: input.number
          ? const TextInputType.numberWithOptions(decimal: true, signed: true)
          : null,
      validator: validate,
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: AlertDialog(
          scrollable: true,
          title: Text(widget.title),
          content: SizedBox(
              width: 440,
              child: Form(
                  key: _form,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final input in _inputs) _field(input),
                      if (widget.confirm)
                        CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Подтверждаю операцию'),
                            value: _confirmed,
                            onChanged: _busy
                                ? null
                                : (value) =>
                                    setState(() => _confirmed = value == true)),
                      if (_error != null)
                        Text(_error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                    ],
                  ))),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('Отмена')),
            FilledButton(
                onPressed:
                    _busy || (widget.confirm && !_confirmed) ? null : _save,
                child: Text(_busy ? 'Сохраняем…' : 'Подтвердить')),
          ],
        ),
      );
}

class _TechnicalVideo extends StatefulWidget {
  const _TechnicalVideo({required this.uri, required this.headers});
  final Uri uri;
  final Map<String, String> headers;

  @override
  State<_TechnicalVideo> createState() => _TechnicalVideoState();
}

class _TechnicalVideoState extends State<_TechnicalVideo> {
  late final _controller =
      VideoPlayerController.networkUrl(widget.uri, httpHeaders: widget.headers);
  late final _initialize = _controller.initialize();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Запись видеопроверки')),
        body: FutureBuilder<void>(
            future: _initialize,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(
                    child: Text('Не удалось открыть видеозапись'));
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              return ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: _controller,
                builder: (_, value, __) => Column(
                  children: [
                    Expanded(
                        child: Center(
                            child: AspectRatio(
                                aspectRatio: value.aspectRatio,
                                child: VideoPlayer(_controller)))),
                    VideoProgressIndicator(_controller,
                        allowScrubbing: true,
                        padding: const EdgeInsets.all(12)),
                    IconButton(
                      tooltip: value.isPlaying ? 'Пауза' : 'Воспроизвести',
                      onPressed: value.isPlaying
                          ? _controller.pause
                          : _controller.play,
                      icon: Icon(
                          value.isPlaying ? Icons.pause : Icons.play_arrow),
                    ),
                  ],
                ),
              );
            }),
      );
}
