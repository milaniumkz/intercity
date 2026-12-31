import 'dart:async';

/// In-memory, credential-free signals for optional background work.
/// A new login/logout invalidates queued work; a refresh preserves identity.
class AuthSessionSignals {
  final _confirmedRefreshes = StreamController<int>.broadcast();
  int _generation = 0;
  int _refreshRevision = 0;
  bool _replacing = false;

  int get generation => _generation;
  int get refreshRevision => _refreshRevision;
  Stream<int> get confirmedRefreshes => _confirmedRefreshes.stream;

  bool isCurrent(int generation) => generation == _generation && !_replacing;

  int beginReplacement() {
    _replacing = true;
    return ++_generation;
  }

  void finishReplacement(int generation) {
    if (generation == _generation) _replacing = false;
  }

  void confirmRefresh(int generation) {
    if (!isCurrent(generation)) return;
    _refreshRevision++;
    _confirmedRefreshes.add(generation);
  }

  Future<void> dispose() => _confirmedRefreshes.close();
}
