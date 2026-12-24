/// A small map whose entries expire. The oldest entry makes room for a new one,
/// so another device cannot fill this one's memory.
class Expiring<T> {
  Expiring(this._capacity);

  final int _capacity;
  final _entries = <String, (T, DateTime)>{};

  void add(String key, T value, Duration lifetime) {
    if (_entries.length >= _capacity) _entries.remove(_entries.keys.first);
    _entries[key] = (value, DateTime.now().add(lifetime));
  }

  T? operator [](String key) => switch (_entries[key]) {
    (final value, final expires) when DateTime.now().isBefore(expires) => value,
    _ => null,
  };

  T? remove(String key) {
    final value = this[key];
    _entries.remove(key);
    return value;
  }
}
