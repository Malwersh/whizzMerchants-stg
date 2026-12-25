/// Serializes mutations of the Cognito SDK's shared session. A new revision
/// invalidates older work immediately, including work already in flight.
class PersonalAuthOperations {
  Future<void> _tail = Future.value();
  int _revision = 0;

  int get revision => _revision;

  int invalidate() => ++_revision;

  bool isCurrent(int revision) => revision == _revision;

  Future<T> run<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<T?> whileCurrent<T>(int revision, Future<T> Function() operation) =>
      run(() async {
        if (!isCurrent(revision)) return null;
        final result = await operation();
        return isCurrent(revision) ? result : null;
      });
}
