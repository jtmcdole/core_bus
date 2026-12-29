part of '../core_bus.dart';

/// An [Event] implementation that caches and replays recent values to new
/// listeners.
final class _ReplayEvent<T> extends Event<T> {
  /// The maximum number of events to cache and replay.
  final int limit;

  const _ReplayEvent({required super.name, this.limit = 1})
    : assert(limit > 0, 'limit must be positive'),
      super._();

  @override
  void post(EventBus bus, T event) {
    if (limit > 0) {
      final buffer = bus._replays[this] as _RingBuffer<T>?;
      if (buffer == null) {
        bus._replays[this] = _RingBuffer<T>(limit, event);
      } else {
        buffer.add(event);
      }
    }

    _notify(bus, event);
  }

  @override
  void addListener(EventBus bus, EventCallback<T> callback) {
    if (!_registerListener(bus, callback)) return;

    final buffer = bus._replays[this] as _RingBuffer<T>?;
    if (buffer == null) return;

    final snapshot = buffer.snapshot();
    final teardown = bus._teardownCounter;
    final resetEpoch = bus._resetEpoch;
    final closeEpoch = bus._closeEpochFor(this);
    bus._dispatchDepth++;
    try {
      for (final value in snapshot) {
        if (bus._teardownCounter != teardown &&
            (bus._isTeardownTriggered(this, resetEpoch, closeEpoch) ||
                !(bus._listeners[this]?.contains(callback) ?? false))) {
          break;
        }
        callback(value);
      }
    } finally {
      bus._exitDispatch();
    }
  }

  @override
  bool hasLastEvent(EventBus bus) => bus._replays.containsKey(this);

  @override
  T? lastEvent(EventBus bus) => (bus._replays[this] as _RingBuffer<T>?)?.last;

  @override
  Iterable<T> events(EventBus bus) =>
      bus._replays[this] as _RingBuffer<T>? ?? const [];

  @override
  void clearReplays(EventBus bus) {
    bus._replays.remove(this);
  }
}

/// Fixed-capacity circular buffer backed by a non-growable [List].
///
/// Created lazily on the first posted event so every slot holds a valid [T]
/// without nullable boxing or casts on read. Once full, [add] overwrites the
/// oldest element in O(1) without allocating or removing.
final class _RingBuffer<T> extends Iterable<T> {
  final List<T> _buffer;
  var _next = 1;
  var _length = 1;

  _RingBuffer(int capacity, T first)
    : _buffer = List<T>.filled(capacity, first, growable: false) {
    if (capacity == 1) _next = 0;
  }

  void add(T value) {
    final cap = _buffer.length;
    _buffer[_next] = value;
    final next = _next + 1;
    _next = next == cap ? 0 : next;
    if (_length < cap) _length++;
  }

  /// Copies buffered elements in oldest-to-newest order via [List.setRange].
  List<T> snapshot() {
    final len = _length;
    final out = List<T>.filled(len, _buffer[0], growable: false);
    if (len < _buffer.length) {
      out.setRange(0, len, _buffer, 0);
      return out;
    }
    final tail = len - _next;
    out.setRange(0, tail, _buffer, _next);
    if (_next > 0) {
      out.setRange(tail, len, _buffer, 0);
    }
    return out;
  }

  @override
  int get length => _length;

  @override
  bool get isEmpty => false;

  @override
  bool get isNotEmpty => true;

  @override
  T get last => _buffer[(_next == 0 ? _buffer.length : _next) - 1];

  @override
  Iterator<T> get iterator => _RingBufferIterator<T>(_buffer, _length, _next);
}

final class _RingBufferIterator<T> implements Iterator<T> {
  final List<T> _buffer;
  var _nextIndex = 0;
  var _currentIndex = 0;
  var _remaining = 0;

  _RingBufferIterator(this._buffer, int length, int next)
    : _nextIndex = length == _buffer.length ? next : 0,
      _remaining = length;

  @override
  T get current => _buffer[_currentIndex];

  @override
  bool moveNext() {
    if (_remaining == 0) return false;
    _currentIndex = _nextIndex;
    final next = _nextIndex + 1;
    _nextIndex = next == _buffer.length ? 0 : next;
    _remaining--;
    return true;
  }
}
