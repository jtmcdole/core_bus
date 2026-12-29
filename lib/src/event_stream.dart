part of '../core_bus.dart';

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
