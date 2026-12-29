import 'package:core_bus/core_bus.dart';
import 'package:test/test.dart';

void main() {
  group('Broadcast events', () {
    late EventBus bus;
    late Event<String> event;

    setUp(() {
      bus = EventBus();
      event = const .broadcast(name: 'broadcast');
    });

    tearDown(() => bus.reset());

    test('send nothing with no listeners', () {
      expect(bus.hasListeners, isFalse);
      event.post(bus, 'test');
      expect(bus.hasListeners, isFalse);
    });

    test('can be subscribed to', () async {
      expect(bus.hasListeners, isFalse);

      final received = <String>[];
      final sub = event.on(bus).listen(received.add);

      expect(bus.hasListeners, isTrue);

      event.post(bus, 'test2');
      await pumpEventQueue();

      expect(received, ['test2']);
      await sub.cancel();
    });

    test('can be unsubscribed to', () async {
      expect(bus.hasListeners, isFalse);
      final sub = event.on(bus).listen((_) {});
      expect(bus.hasListeners, isTrue);

      await sub.cancel();
      expect(bus.hasListeners, isFalse);
    });

    test('can have multiple listeners', () async {
      final counts = <int>[0, 0];
      final subs = [
        event.on(bus).listen((_) => counts[0]++),
        event.on(bus).listen((_) => counts[1]++),
      ];

      event.post(bus, 'test');
      await pumpEventQueue();

      expect(counts, [1, 1]);

      for (final s in subs) {
        await s.cancel();
      }
    });

    test('does not cache for late listeners', () async {
      final lastSeen = <String?>[null, null];
      final counts = <int>[0, 0];
      final subs = [
        event.on(bus).listen((value) {
          counts[0]++;
          lastSeen[0] = value;
        }),
      ];

      event.post(bus, 'test');
      await pumpEventQueue();

      expect(counts, [1, 0]);
      expect(lastSeen, ['test', null]);

      subs.add(
        event.on(bus).listen((value) {
          counts[1]++;
          lastSeen[1] = value;
        }),
      );

      event.post(bus, 'test2');
      await pumpEventQueue();

      expect(counts, [2, 1]);
      expect(lastSeen, ['test2', 'test2']);
      for (final s in subs) {
        await s.cancel();
      }
    });
  });

  group('Replay', () {
    late EventBus bus;
    late Event<String?> event;

    setUp(() {
      bus = EventBus();
      event = const .replay(name: 'replay');
    });

    tearDown(() => bus.reset());

    test('caches with no listeners', () {
      expect(bus.hasReplays, isFalse);
      event.post(bus, 'test');
      expect(bus.hasReplays, isTrue);
      expect(event.lastEvent(bus), 'test');
    });

    test('can be subscribed to', () async {
      expect(bus.hasListeners, isFalse);

      final received = <String?>[];
      final sub = event.on(bus).listen(received.add);

      expect(bus.hasListeners, isTrue);

      event.post(bus, 'test2');
      await pumpEventQueue();

      expect(received, ['test2']);
      await sub.cancel();
    });

    test('can be unsubscribed to', () async {
      expect(bus.hasListeners, isFalse);
      final sub = event.on(bus).listen((_) {});
      expect(bus.hasListeners, isTrue);

      event.post(bus, 'not disposed');

      await sub.cancel();
      expect(bus.hasListeners, isFalse);
      expect(event.lastEvent(bus), 'not disposed');
    });

    test('can have replays removed', () async {
      final sub = event.on(bus).listen((_) {});
      event.post(bus, 'to be disposed');
      await pumpEventQueue();
      expect(event.lastEvent(bus), 'to be disposed');

      event.clearReplays(bus);
      expect(event.hasLastEvent(bus), isFalse);
      await sub.cancel();
    });

    test('can have multiple listeners', () async {
      final counts = <int>[0, 0];
      final subs = [
        event.on(bus).listen((_) => counts[0]++),
        event.on(bus).listen((_) => counts[1]++),
      ];

      event.post(bus, 'test');
      await pumpEventQueue();

      expect(counts, [1, 1]);

      for (final s in subs) {
        await s.cancel();
      }
    });

    test('caches for later listeners', () async {
      final lastSeen = <String?>[null, null];
      final counts = <int>[0, 0];
      final subs = [
        event.on(bus).listen((value) {
          counts[0]++;
          lastSeen[0] = value;
        }),
      ];

      event.post(bus, 'test');
      await pumpEventQueue();

      expect(counts, [1, 0]);
      expect(lastSeen, ['test', null]);

      subs.add(
        event.on(bus).listen((value) {
          counts[1]++;
          lastSeen[1] = value;
        }),
      );
      await pumpEventQueue();

      expect(counts, [1, 1]);
      expect(lastSeen, ['test', 'test']);

      event.post(bus, 'test2');
      await pumpEventQueue();

      expect(counts, [2, 2]);
      expect(lastSeen, ['test2', 'test2']);
      for (final s in subs) {
        await s.cancel();
      }
    });

    test('hasLastEvent', () {
      expect(event.hasLastEvent(bus), isFalse);
      expect(event.lastEvent(bus), isNull);

      event.post(bus, null);

      expect(event.hasLastEvent(bus), isTrue);
      expect(event.lastEvent(bus), isNull);

      event.post(bus, 'test');

      expect(event.hasLastEvent(bus), isTrue);
      expect(event.lastEvent(bus), 'test');
    });

    test('replays multiple events with a limit', () async {
      const Event<int> multiEvent = .replays(name: 'multi', limit: 3);
      multiEvent.post(bus, 1);
      multiEvent.post(bus, 2);
      multiEvent.post(bus, 3);
      multiEvent.post(bus, 4);

      expect(multiEvent.events(bus), [2, 3, 4]);
      expect(multiEvent.lastEvent(bus), 4);

      await expectLater(multiEvent.on(bus), emitsInOrder([2, 3, 4]));
    });
  });

  group('EventBus', () {
    late EventBus bus;
    late Event<String> event1;
    late Event<String> event2;

    setUp(() {
      bus = EventBus();
      event1 = const .broadcast(name: 'one');
      event2 = const .replay(name: 'two');
    });

    tearDown(() => bus.reset());

    test('reset clears listeners and replays', () async {
      var canceled1 = false;
      var canceled2 = false;
      event1.on(bus).listen((_) {}, onDone: () => canceled1 = true);
      event2.on(bus).listen((_) {}, onDone: () => canceled2 = true);

      event1.post(bus, '1');
      event2.post(bus, '2');

      await pumpEventQueue();

      expect(event2.lastEvent(bus), '2');
      expect(canceled1, isFalse);
      expect(canceled2, isFalse);

      await bus.reset();
      expect(bus.hasReplays, isFalse);
      expect(bus.hasListeners, isFalse);
      expect(canceled1, isTrue);
      expect(canceled2, isTrue);
    });
  });
}
