import 'package:core_bus/core_bus.dart';
import 'package:test/test.dart';

void main() {
  group('Callback API', () {
    late EventBus bus;
    late Event<String> event;

    setUp(() {
      bus = EventBus();
      event = const .broadcast(name: 'test');
    });

    tearDown(() => bus.reset());

    test('can add and receive events via callback', () {
      String? received;
      void listener(String data) {
        received = data;
      }

      event.addListener(bus, listener);
      expect(bus.listenerCount, 1);
      event.post(bus, 'hello');
      expect(received, 'hello');

      event.removeListener(bus, listener);
      expect(bus.listenerCount, 0);
    });

    test('can remove listener', () {
      var count = 0;
      void listener(String data) {
        count++;
      }

      event.addListener(bus, listener);
      event.post(bus, 'first');
      expect(count, 1);

      event.removeListener(bus, listener);
      event.post(bus, 'second');
      expect(count, 1);
    });

    test('multiple listeners', () {
      var count1 = 0;
      var count2 = 0;
      event.addListener(bus, (_) => count1++);
      event.addListener(bus, (_) => count2++);

      event.post(bus, 'event');
      expect(count1, 1);
      expect(count2, 1);
    });

    test('broadcast replay inspection methods return empty/false', () {
      event.post(bus, 'ignored');
      expect(event.hasLastEvent(bus), isFalse);
      expect(event.lastEvent(bus), isNull);
      expect(event.events(bus), isEmpty);
      expect(bus.hasReplayFor(event), isFalse);
      // Should be a safe no-op.
      event.clearReplays(bus);
      expect(event.hasLastEvent(bus), isFalse);
    });

    test('replay events to new listeners and inspect cache', () {
      const Event<int> replayEvent = .replay(name: 'replay');
      expect(replayEvent.events(bus), isEmpty);
      expect(bus.hasReplayFor(replayEvent), isFalse);

      replayEvent.post(bus, 42);
      expect(bus.hasReplayFor(replayEvent), isTrue);
      expect([...replayEvent.events(bus)], [42]);

      int? received;
      var callCount = 0;
      void listener(int data) {
        received = data;
        callCount++;
      }

      replayEvent.addListener(bus, listener);
      expect(received, 42);
      expect(callCount, 1);

      // Re-adding an already registered callback does not double-replay.
      replayEvent.addListener(bus, listener);
      expect(callCount, 1);
    });

    test(
      'replays multiple events to new listeners and supports clearReplays',
      () {
        const Event<int> replaysEvent = .replays(name: 'replays', limit: 2);
        expect(replaysEvent.hasLastEvent(bus), isFalse);

        replaysEvent.post(bus, 1);
        replaysEvent.post(bus, 2);
        replaysEvent.post(bus, 3);
        expect(replaysEvent.hasLastEvent(bus), isTrue);
        expect(bus.hasReplayFor(replaysEvent), isTrue);

        final received = <int>[];
        replaysEvent.addListener(bus, received.add);
        expect(received, [2, 3]);

        replaysEvent.clearReplays(bus);
        expect(replaysEvent.hasLastEvent(bus), isFalse);
        expect(bus.hasReplayFor(replaysEvent), isFalse);
      },
    );

    test(
      'ring buffer handles limit: 1, partial fill, wrap-around, and nulls',
      () {
        const Event<int> one = .replays(name: 'limit_one', limit: 1);
        expect(one.lastEvent(bus), isNull);
        expect(one.events(bus), isEmpty);

        one.post(bus, 10);
        expect(one.lastEvent(bus), 10);
        expect([...one.events(bus)], [10]);

        one.post(bus, 20);
        expect(one.lastEvent(bus), 20);
        expect([...one.events(bus)], [20]);
        final oneSeen = <int>[];
        one.addListener(bus, oneSeen.add);
        expect(oneSeen, [20]);

        const Event<String?> partial = .replays(name: 'partial_null', limit: 3);
        partial.post(bus, null);
        partial.post(bus, 'b');
        expect(partial.events(bus).length, 2);
        expect(partial.events(bus).isEmpty, isFalse);
        expect(partial.events(bus).isNotEmpty, isTrue);
        expect(partial.lastEvent(bus), 'b');
        expect([...partial.events(bus)], [null, 'b']);

        final partialSeen = <String?>[];
        partial.addListener(bus, partialSeen.add);
        expect(partialSeen, [null, 'b']);

        // Fill to exact capacity (_next wraps to 0) then wrap twice.
        partial.post(bus, 'c');
        expect(partial.lastEvent(bus), 'c');
        expect([...partial.events(bus)], [null, 'b', 'c']);

        partial.post(bus, 'd');
        partial.post(bus, null);
        expect(partial.lastEvent(bus), isNull);
        expect([...partial.events(bus)], ['c', 'd', null]);

        final wrappedSeen = <String?>[];
        partial.addListener(bus, wrappedSeen.add);
        expect(wrappedSeen, ['c', 'd', null]);
      },
    );

    test('Event.replays rejects non-positive limit via assertion', () {
      expect(
        () => Event<int>.replays(name: 'zero', limit: 0),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => Event<int>.replays(name: 'negative', limit: -1),
        throwsA(isA<AssertionError>()),
      );
    });

    test('const dot-shorthand events canonicalize; non-const are distinct', () {
      const Event<String> a = .broadcast(name: 'same');
      const b = Event<String>.broadcast(name: 'same');
      expect(identical(a, b), isTrue);

      const Event<int> r1 = .replay(name: 'same_replay');
      const Event<int> r2 = .replays(name: 'same_replay', limit: 1);
      expect(identical(r1, r2), isTrue);

      // ignore: prefer_const_constructors
      final nonConst1 = Event<String>.broadcast(name: 'same');
      // ignore: prefer_const_constructors
      final nonConst2 = Event<String>.broadcast(name: 'same');
      expect(identical(nonConst1, nonConst2), isFalse);

      var heard = 0;
      nonConst1.addListener(bus, (_) => heard++);
      nonConst2.post(bus, 'missed');
      expect(heard, 0);
    });
  });
}
