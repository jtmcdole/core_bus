part of '../core_bus.dart';

/// An [Event] implementation that caches and replays the single most recent
/// value to new listeners.
///
/// This is an optimized version of [_ReplayEvent] where [limit] is 1.
final class _SingleReplayEvent<T> extends _ReplayEvent<T> {
  const _SingleReplayEvent({required super.name}) : super(limit: 1);

  @override
  void post(EventBus bus, T event) {
    final list = bus._replays[this] as List<T>?;
    if (list == null) {
      bus._replays[this] = List<T>.filled(1, event, growable: false);
    } else {
      list[0] = event;
    }

    _notify(bus, event);
  }

  @override
  T? lastEvent(EventBus bus) => (bus._replays[this] as List<T>?)?.first;

  @override
  bool hasLastEvent(EventBus bus) => bus._replays.containsKey(this);

  @override
  Iterable<T> events(EventBus bus) =>
      bus._replays[this] as List<T>? ?? const [];
}

/// An [Event] implementation that caches and replays multiple recent values
/// to new listeners.
final class _ReplayEvent<T> extends Event<T> {
  /// The maximum number of events to cache and replay.
  final int limit;

  const _ReplayEvent({required super.name, this.limit = 1})
    : assert(limit > 0, 'limit must be positive'),
      super._();

  @override
  void post(EventBus bus, T event) {
    if (limit > 0) {
      final queue = (bus._replays[this] ??= Queue<T>()) as Queue<T>;
      queue.addLast(event);
      if (queue.length > limit) {
        queue.removeFirst();
      }
    }

    _notify(bus, event);
  }

  @override
  void addListener(EventBus bus, EventCallback<T> callback) {
    if (!_registerListener(bus, callback)) return;

    final cached = bus._replays[this];
    if (cached == null || cached.isEmpty) return;

    final resetEpoch = bus._resetEpoch;
    final closeEpoch = bus._closeEpochFor(this);
    bus._dispatchDepth++;
    try {
      for (final value in [...cached]) {
        if (bus._isTeardownTriggered(this, resetEpoch, closeEpoch) ||
            !(bus._listeners[this]?.contains(callback) ?? false)) {
          break;
        }
        callback(value as T);
      }
    } finally {
      bus._exitDispatch();
    }
  }

  @override
  bool hasLastEvent(EventBus bus) => bus._replays[this]?.isNotEmpty ?? false;

  @override
  T? lastEvent(EventBus bus) => bus._replays[this]?.lastOrNull as T?;

  @override
  Iterable<T> events(EventBus bus) => bus._replays[this]?.cast<T>() ?? const [];

  @override
  void clearReplays(EventBus bus) {
    bus._replays.remove(this);
  }
}
