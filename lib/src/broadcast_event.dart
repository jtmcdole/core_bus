part of '../core_bus.dart';

/// A non-caching [Event] implementation.
///
/// Listeners to this event will only receive data that is posted *after*
/// they have subscribed to the [EventBus].
final class _BroadcastEvent<T> extends Event<T> {
  const _BroadcastEvent({required super.name}) : super._();

  @override
  void post(EventBus bus, T event) => _notify(bus, event);

  @override
  void addListener(EventBus bus, EventCallback<T> callback) {
    _registerListener(bus, callback);
  }

  @override
  bool hasLastEvent(EventBus bus) => false;

  @override
  T? lastEvent(EventBus bus) => null;

  @override
  Iterable<T> events(EventBus bus) => const [];

  @override
  void clearReplays(EventBus bus) {
    // No-op for broadcast events.
  }
}
