import 'dart:async';

import 'package:dio/dio.dart';

import '../api/auth_session_signals.dart';

/// Serializes optional push registration. A definite 401 can be retried once
/// after a confirmed refresh in the same session, never after a new login.
class PushTokenRegistration {
  PushTokenRegistration({
    required AuthSessionSignals session,
    required Future<bool> Function() canRegister,
    required Future<void> Function(String, String, int) send,
    void Function(bool, int)? onResult,
  })  : _session = session,
        _canRegister = canRegister,
        _send = send,
        _onResult = onResult {
    _subscription = _session.confirmedRefreshes.listen((_) => _tryRecovery());
  }

  final AuthSessionSignals _session;
  final Future<bool> Function() _canRegister;
  final Future<void> Function(String, String, int) _send;
  final void Function(bool, int)? _onResult;
  late final StreamSubscription<int> _subscription;
  _Registration? _active;
  _Registration? _queued;
  _Registration? _pending;
  int _pendingRevision = 0;
  bool _disposed = false;

  Future<bool> register(String token, String platform, int generation) {
    if (_disposed || !_session.isCurrent(generation) || token.isEmpty) {
      return Future.value(false);
    }
    final active = _active;
    final queued = _queued;
    if (queued != null && queued.matches(token, platform, generation)) {
      return queued.done.future;
    }
    if (queued == null &&
        active != null &&
        active.matches(token, platform, generation)) {
      return active.done.future;
    }

    final pending = _pending;
    if (active == null &&
        pending != null &&
        pending.matches(token, platform, generation)) {
      // Startup and driver permission callbacks can repeat the same request.
      // Do not keep replaying a known authorization failure before refresh.
      if (_session.refreshRevision <= _pendingRevision) {
        return Future.value(false);
      }
      _tryRecovery();
      return _active?.done.future ?? Future.value(false);
    }

    // A newer registration supersedes older deferred work.
    _pending = null;
    final item = _Registration(token, platform, generation);
    if (active != null) {
      queued?.done.complete(false);
      _queued = item;
    } else {
      _start(item);
    }
    return item.done.future;
  }

  void _start(_Registration item) {
    _active = item;
    unawaited(_run(item));
  }

  Future<void> _run(_Registration item) async {
    var success = false;
    var revision = _session.refreshRevision;
    try {
      if (!_disposed &&
          _session.isCurrent(item.generation) &&
          await _canRegister() &&
          _session.isCurrent(item.generation)) {
        revision = _session.refreshRevision;
        await _send(item.token, item.platform, item.generation);
        success = _session.isCurrent(item.generation);
      }
    } on DioException catch (error) {
      // Only a definite authorization failure is eligible. No transport,
      // permission or server failure is blindly replayed.
      if (!_disposed &&
          !item.recovery &&
          _queued == null &&
          _session.isCurrent(item.generation) &&
          error.response?.statusCode == 401) {
        _pending = item;
        _pendingRevision = revision;
      }
    } catch (_) {
      // Push registration must not interrupt a booking or login.
    } finally {
      if (!_disposed &&
          _queued == null &&
          _session.isCurrent(item.generation)) {
        try {
          _onResult?.call(success, item.generation);
        } catch (_) {
          // Optional notification status UI must not stall the queue.
        }
      }
      item.done.complete(success);
      _active = null;
      final next = _queued;
      _queued = null;
      if (!_disposed && next != null) {
        _start(next);
      } else {
        _tryRecovery();
      }
    }
  }

  void _tryRecovery() {
    if (_disposed || _active != null) return;
    final pending = _pending;
    if (pending == null) return;
    if (!_session.isCurrent(pending.generation)) {
      _pending = null;
      return;
    }
    if (_session.refreshRevision <= _pendingRevision) return;
    _pending = null;
    _start(_Registration(pending.token, pending.platform, pending.generation,
        recovery: true));
  }

  Future<void> dispose() async {
    _disposed = true;
    _pending = null;
    _queued?.done.complete(false);
    _queued = null;
    await _subscription.cancel();
  }
}

class _Registration {
  _Registration(this.token, this.platform, this.generation,
      {this.recovery = false});
  final String token;
  final String platform;
  final int generation;
  final bool recovery;
  final done = Completer<bool>();

  bool matches(String token, String platform, int generation) =>
      this.token == token &&
      this.platform == platform &&
      this.generation == generation;
}
