import 'package:flutter/material.dart';

import 'technical_api.dart';
import 'technical_sections.dart';

class TechnicalApp extends StatefulWidget {
  const TechnicalApp({super.key});

  @override
  State<TechnicalApp> createState() => _TechnicalAppState();
}

class _TechnicalAppState extends State<TechnicalApp> {
  final _api = TechnicalApi();
  Map<String, dynamic>? _account;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _resume();
  }

  Future<void> _resume() async {
    try {
      final account = await _api.resume();
      if (mounted) setState(() => _account = account);
    } catch (error) {
      if (mounted) setState(() => _error = TechnicalApi.message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'InterCity Техническая',
        theme: ThemeData(colorSchemeSeed: const Color(0xFF0F5B7A)),
        home: _loading
            ? const Scaffold(body: Center(child: CircularProgressIndicator()))
            : _account == null || _account!['mustChangePassword'] == true
                ? _SignIn(
                    api: _api,
                    needsPassword: _account?['mustChangePassword'] == true,
                    error: _error,
                    onSignIn: (account) => setState(() {
                      _account = account;
                      _error = null;
                    }),
                  )
                : TechnicalHome(
                    api: _api,
                    permissions: Set<String>.from(
                        _account!['permissions'] as List? ?? const []),
                    onSignOut: () => setState(() => _account = null),
                  ),
      );
}

class _SignIn extends StatefulWidget {
  const _SignIn({
    required this.api,
    required this.needsPassword,
    required this.onSignIn,
    this.error,
  });

  final TechnicalApi api;
  final bool needsPassword;
  final ValueChanged<Map<String, dynamic>?> onSignIn;
  final String? error;

  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_phone, _password, _newPassword, _confirm]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_password.text.isEmpty ||
        (!widget.needsPassword && _phone.text.trim().isEmpty)) {
      setState(() => _error = 'Заполните поля входа');
      return;
    }
    if (widget.needsPassword &&
        (_newPassword.text.length < 6 ||
            _newPassword.text != _confirm.text ||
            _newPassword.text == _password.text)) {
      setState(() => _error =
          'Новый пароль должен отличаться от временного. Введите от 6 символов и повторите пароль.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.needsPassword) {
        await widget.api.post('/me/password', {
          'currentPassword': _password.text,
          'newPassword': _newPassword.text,
        });
        await widget.api.clear();
        if (!mounted) return;
        _password.clear();
        _newPassword.clear();
        _confirm.clear();
        setState(() => _error = 'Пароль изменён. Войдите с новым паролем.');
        widget.onSignIn(null);
      } else {
        final account = await widget.api.login(
          _phone.text.trim(),
          _password.text,
        );
        if (mounted) {
          if (account['mustChangePassword'] != true) _password.clear();
          widget.onSignIn(account);
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = TechnicalApi.message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _input(TextEditingController controller, String label,
          {bool obscure = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: TextField(
          controller: controller,
          obscureText: obscure,
          enabled: !_busy,
          decoration: InputDecoration(
              labelText: label, border: const OutlineInputBorder()),
          onSubmitted: (_) => _submit(),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Техническая панель')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                if (!widget.needsPassword) _input(_phone, 'Телефон или логин'),
                _input(_password,
                    widget.needsPassword ? 'Временный пароль' : 'Пароль',
                    obscure: true),
                if (widget.needsPassword) ...[
                  _input(_newPassword, 'Новый пароль', obscure: true),
                  _input(_confirm, 'Повторите пароль', obscure: true),
                ],
                if ((_error ?? widget.error) case final message?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(message),
                  ),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(widget.needsPassword
                      ? 'Сменить пароль'
                      : 'Войти в техническую панель'),
                ),
              ],
            ),
          ),
        ),
      );
}
