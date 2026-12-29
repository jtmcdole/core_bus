/// This library provides a centralized communication channel ([EventBus])
/// through which different parts of an application can interact without
/// direct dependencies, using [Event] objects to define the communication
/// protocol.
///
/// It aims to avoid the bottleneck of one stream for all producers and
/// listeners and instead allow for multiple buses and independent Event
/// callback distribution.
///
/// Use [Event.addListener] for high-performance direct callbacks, or
/// [EventStreamExtension.on] for a reactive [Stream]-based API.
library;

import 'dart:async';

part 'src/broadcast_event.dart';
part 'src/replay_event.dart';

/// A callback function that receives an event of type [T].
typedef EventCallback<T> = void Function(T event);

/// Defines a single "bus" which hosts multiple asynchronous listeners.
///
/// An [EventBus] acts as a central hub for event distribution. It manages
/// active listeners and optional replayed (cached) events.
///
/// While you can use a single global bus, multiple event buses can be used
/// to isolate different parts of a system.
///
/// To interact with the bus, use [Event.post] to emit events and
/// [Event.addListener] or [EventStreamExtension.on] to listen for them.
///
/// ### Example:
/// ```dart
/// final bus = EventBus();
///
/// // Later...
/// await bus.reset(); // Clears everything
/// ```
final class EventBus {
  // All listeners on this bus.
  // Note to future self: `Function` used to get around Dart generic invariance.
  final _listeners = <Event<Object?>, Set<Function>>{};

  final _replays = <Event<Object?>, _RingBuffer<Object?>>{};

  final _controllers = <Event<Object?>, Set<StreamController<Object?>>>{};

  /// Active nested dispatch depth (`post` or replay `addListener`).
  var _dispatchDepth = 0;

  /// Incremented on every [reset] so in-flight dispatches stop immediately.
  var _resetEpoch = 0;

  /// Incremented on every [reset] or in-dispatch [Event.close] so hot-path
  /// dispatch loops skip map lookups with a single integer check.
  var _teardownCounter = 0;

  /// Per-event teardown counter populated only when [Event.close] runs during
  /// an active dispatch, and cleared once the outermost dispatch exits.
  final _eventCloseEpochs = <Event<Object?>, int>{};

  bool get _isDispatching => _dispatchDepth > 0;

  int _closeEpochFor(Event<Object?> event) =>
      _eventCloseEpochs.isEmpty ? 0 : (_eventCloseEpochs[event] ?? 0);

  bool _isTeardownTriggered(
    Event<Object?> event,
    int resetEpoch,
    int closeEpoch,
  ) => _resetEpoch != resetEpoch || _closeEpochFor(event) != closeEpoch;

  void _exitDispatch() {
    _dispatchDepth--;
    if (_dispatchDepth == 0 && _eventCloseEpochs.isNotEmpty) {
      _eventCloseEpochs.clear();
    }
  }

  /// Returns true if there are any active listeners for any event.
  ///
  /// This can be useful for debugging or optimization to check if anyone
  /// is actually listening to the bus.
  bool get hasListeners => _listeners.isNotEmpty;

  /// Returns the number of distinct [Event] instances that have active
  /// listeners.
  int get listenerCount => _listeners.length;

  /// Returns true if there are any cached replays for any event on this bus.
  bool get hasReplays => _replays.isNotEmpty;

  /// Returns the number of active [StreamController]s managed by this bus.
  int get streamCount {
    var count = 0;
    for (final controllers in _controllers.values) {
      count += controllers.length;
    }
    return count;
  }

  /// Returns the number of active [StreamController]s managed by this bus.
  @Deprecated('Use streamCount instead.')
  int get hasStreams => streamCount;

  /// Returns true if the given [event] has at least one cached value on this
  /// bus.
  bool hasReplayFor(Event<Object?> event) => _replays.containsKey(event);

  /// Returns true if the given [event] has at least one listener.
  bool hasListenerFor(Event<Object?> event) => _listeners.containsKey(event);

  /// The number of listeners for [event] on this bus.
  int listenerCountFor(Event<Object?> event) =>
      (_listeners[event] ?? const {}).length;

  /// Closes all active listeners and removes all cached replayed events.
  ///
  /// This is typically used during teardown or when resetting application
  /// state. It returns a [Future] that completes once all managed stream
  /// controllers have closed.
  Future<void> reset() async {
    _resetEpoch++;
    _teardownCounter++;
    _listeners.clear();
    _replays.clear();
    _eventCloseEpochs.clear();

    final controllers = [for (final set in _controllers.values) ...set];
    _controllers.clear();
    if (controllers.isEmpty) return;

    await [
      for (final controller in controllers) Future.sync(controller.close),
    ].wait;
  }
}

/// Event is used to [post] events to, or listen [EventStreamExtension.on], an
/// [EventBus].
///
/// Events are identified by instance identity. Two `const` events created with
/// the same factory, [name], and type [T] canonicalize to the same instance;
/// non-const instances never match each other, so declare shared events as
/// `const` top-level variables or static members.
///
/// ### Simple Broadcast Example:
/// ```dart
/// const Event<User> userLoggedIn = .broadcast(name: 'userLoggedIn');
///
/// // Elsewhere:
/// userLoggedIn.addListener(bus, (user) => print('Welcome ${user.name}'));
///
/// // Reactive Stream:
/// userLoggedIn.on(bus).listen((user) => print('Stream: Welcome ${user.name}'));
///
/// // In another part:
/// userLoggedIn.post(bus, currentUser);
/// ```
sealed class Event<T> {
  /// The name of the event.
  ///
  /// This should be unique among events shared on the same [EventBus] to
  /// avoid unexpected collisions between canonicalized `const` events.
  final String name;

  const Event._({required this.name});

  /// Creates a non-caching broadcast event.
  ///
  /// Listeners only receive events that are [post]ed after they have
  /// subscribed using [EventStreamExtension.on] or [addListener].
  ///
  /// [name] must be provided for identification.
  const factory Event.broadcast({required String name}) = _BroadcastEvent<T>;

  /// Creates a caching event that replays the single most recent value.
  ///
  /// New listeners will immediately receive the last value that was [post]ed,
  /// even if it was posted before they subscribed.
  ///
  /// [name] must be provided for identification.
  const factory Event.replay({required String name}) = _ReplayEvent<T>;

  /// Creates a caching event that replays multiple recent values.
  ///
  /// New listeners will receive up to [limit] most recent values upon
  /// subscribing.
  ///
  /// [name] must be provided for identification.
  /// [limit] specifies the maximum number of events to cache (defaults to 1
  /// and must be positive).
  const factory Event.replays({required String name, int limit}) =
      _ReplayEvent<T>;

  /// Post a new [event] value to the [bus].
  ///
  /// All active listeners on the [bus] for this specific [Event] will be
  /// notified. If this is a replay event, the [event] value will also
  /// be cached for future listeners.
  void post(EventBus bus, T event);

  /// Adds a [callback] to be notified when events are posted to the [bus].
  ///
  /// Direct callbacks provide the highest performance by avoiding [Stream]
  /// overhead.
  ///
  /// If this is a replay event, the [callback] will immediately be called
  /// with any currently cached values.
  void addListener(EventBus bus, EventCallback<T> callback);

  /// Removes a previously added [callback] from the [bus].
  void removeListener(EventBus bus, EventCallback<T> callback) {
    final set = bus._listeners[this];
    if (set == null || !set.contains(callback)) return;

    if (bus._isDispatching) {
      bus._teardownCounter++;
    }

    if (set.length == 1) {
      bus._listeners.remove(this);
      return;
    }

    if (bus._isDispatching) {
      bus._listeners[this] = {
        for (final existing in set)
          if (existing != callback) existing,
      };
    } else {
      set.remove(callback);
    }
  }

  /// Registers [callback] without replaying cached values.
  ///
  /// Returns `true` if [callback] was newly added, or `false` if it was
  /// already registered.
  bool _registerListener(EventBus bus, EventCallback<T> callback) {
    final set = bus._listeners[this];
    if (set == null) {
      bus._listeners[this] = <Function>{callback};
      return true;
    }
    if (set.contains(callback)) return false;

    if (bus._isDispatching) {
      bus._listeners[this] = {...set, callback};
    } else {
      set.add(callback);
    }
    return true;
  }

  /// Dispatches [event] to all listeners registered for this event on [bus].
  void _notify(EventBus bus, T event) {
    final set = bus._listeners[this];
    if (set == null || set.isEmpty) return;

    final teardown = bus._teardownCounter;
    final resetEpoch = bus._resetEpoch;
    final closeEpoch = bus._closeEpochFor(this);
    bus._dispatchDepth++;
    try {
      for (final callback in set) {
        if (bus._teardownCounter != teardown &&
            bus._isTeardownTriggered(this, resetEpoch, closeEpoch)) {
          break;
        }
        (callback as EventCallback<T>)(event);
      }
    } finally {
      bus._exitDispatch();
    }
  }

  /// Whether any events have been posted to the [bus] and are currently cached.
  ///
  /// Only returns true for caching events ([Event.replay] or [Event.replays])
  /// that have had at least one event [post]ed.
  bool hasLastEvent(EventBus bus);

  /// Returns the most recent event value posted to [bus].
  ///
  /// Returns `null` if no event has been posted yet or if this is a
  /// non-caching [Event.broadcast] event.
  T? lastEvent(EventBus bus);

  /// Returns an [Iterable] of all currently cached event values on the [bus].
  ///
  /// For [Event.broadcast] events, this always returns an empty iterable.
  /// For [Event.replay] events, this returns an iterable containing at most
  /// one item.
  /// For [Event.replays] events, this returns an iterable containing up to the
  /// configured replay limit.
  Iterable<T> events(EventBus bus);

  /// Removes all replay event values for this event from the [bus].
  ///
  /// This only affects future listeners.
  void clearReplays(EventBus bus);

  /// Closes all active listeners and stream controllers for this event on the
  /// [bus].
  ///
  /// This unsubscribes direct listeners and closes streams created via
  /// [EventStreamExtension.on], delivering `onDone` to stream subscribers.
  Future<void> close(EventBus bus) async {
    bus._listeners.remove(this);
    if (bus._isDispatching) {
      bus._teardownCounter++;
      bus._eventCloseEpochs[this] = (bus._eventCloseEpochs[this] ?? 0) + 1;
    }

    final controllers = bus._controllers.remove(this);
    if (controllers == null || controllers.isEmpty) return;

    await [
      for (final controller in [...controllers]) Future.sync(controller.close),
    ].wait;
  }
}

/// Provides a [Stream]-based API for [Event]s.
extension EventStreamExtension<T> on Event<T> {
  /// Returns a [Stream] of events posted to the [bus].
  ///
  /// This is a convenience wrapper around [Event.addListener] and
  /// [Event.removeListener] for use with Dart's reactive programming patterns.
  ///
  /// If this is a replay event, each subscriber immediately receives any
  /// currently cached values before receiving subsequent events.
  Stream<T> on(EventBus bus, {bool sync = false}) {
    late StreamController<T> controller;
    void listener(T event) {
      if (!controller.isClosed) {
        controller.add(event);
      }
    }

    controller = .broadcast(
      sync: sync,
      onListen: () {
        (bus._controllers[this] ??= {}).add(controller);
        _registerListener(bus, listener);
      },
      onCancel: () {
        final controllers = bus._controllers[this];
        if (controllers != null) {
          controllers.remove(controller);
          if (controllers.isEmpty) {
            bus._controllers.remove(this);
          }
        }
        removeListener(bus, listener);
      },
    );

    if (this is _BroadcastEvent<T>) {
      return controller.stream;
    }
    return _ReplayBroadcastStream<T>(bus, this, controller, sync: sync);
  }
}

/// Broadcast [Stream] wrapper that replays cached events to each new
/// subscriber while sharing one underlying controller on [EventBus].
final class _ReplayBroadcastStream<T> extends Stream<T> {
  final EventBus _bus;
  final Event<T> _event;
  final StreamController<T> _controller;
  final bool _sync;

  _ReplayBroadcastStream(
    this._bus,
    this._event,
    this._controller, {
    required bool sync,
  }) : _sync = sync;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final buffer = _bus._replays[_event] as _RingBuffer<T>?;
    if (buffer == null) {
      return _controller.stream.listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
    }
    final cached = buffer.snapshot();

    final resetEpoch = _bus._resetEpoch;
    final closeEpoch = _bus._closeEpochFor(_event);
    // Use a sync single-subscription controller so live events forwarded from
    // `_controller` (which already honors `_sync`) incur zero extra microtask
    // hops, and `onDone` propagates synchronously when `_controller` closes.
    final replayController = StreamController<T>(sync: true);
    StreamSubscription<T>? liveSub;
    var canceled = false;

    replayController.onCancel = () {
      canceled = true;
      return liveSub?.cancel();
    };

    final sub = replayController.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );

    if (_sync) {
      _emitCached(
        cached,
        replayController,
        () => canceled,
        resetEpoch,
        closeEpoch,
      );
      if (canceled || replayController.isClosed) {
        return sub;
      }
      if (_controller.isClosed ||
          _bus._isTeardownTriggered(_event, resetEpoch, closeEpoch)) {
        unawaited(replayController.close());
        return sub;
      }
    } else {
      // Queue replay before any subsequent `_controller.add` microtask.
      scheduleMicrotask(
        () => _emitCached(
          cached,
          replayController,
          () => canceled,
          resetEpoch,
          closeEpoch,
        ),
      );
    }

    liveSub = _controller.stream.listen(
      replayController.add,
      onError: replayController.addError,
      onDone: replayController.close,
    );
    return sub;
  }

  void _emitCached(
    List<T> cached,
    StreamController<T> replayController,
    bool Function() isCanceled,
    int resetEpoch,
    int closeEpoch,
  ) {
    _bus._dispatchDepth++;
    try {
      for (final value in cached) {
        if (isCanceled() ||
            replayController.isClosed ||
            _bus._isTeardownTriggered(_event, resetEpoch, closeEpoch)) {
          break;
        }
        replayController.add(value);
      }
    } finally {
      _bus._exitDispatch();
    }
  }
}
