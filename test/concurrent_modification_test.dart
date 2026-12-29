import 'dart:async';

import 'package:core_bus/core_bus.dart';
import 'package:test/test.dart';

void main() {
  group('Concurrent Modification Handling', () {
    late EventBus bus;

    setUp(() {
      bus = EventBus();
    });

    tearDown(() => bus.reset());

    test(
      'Broadcast: listener can safely remove itself during notification',
      () {
        const Event<String> event = .broadcast(name: 'test');
        var callCount = 0;
        void listener(String data) {
          callCount++;
          event.removeListener(bus, listener);
        }

        event.addListener(bus, listener);

        event.post(bus, 'first');
        expect(callCount, 1);
        expect(bus.hasListenerFor(event), isFalse);

        event.post(bus, 'second');
        expect(callCount, 1);
      },
    );

    test(
      'Single Replay: listener can safely remove itself during notification',
      () {
        const Event<String> event = .replay(name: 'test');
        var callCount = 0;
        void listener(String data) {
          callCount++;
          event.removeListener(bus, listener);
        }

        event.addListener(bus, listener);

        event.post(bus, 'first');
        expect(callCount, 1);
        expect(bus.hasListenerFor(event), isFalse);

        event.post(bus, 'second');
        expect(callCount, 1);
      },
    );

    test(
      'Multiple Replays: listener can safely remove another during notification',
      () {
        const Event<int> event = .replays(name: 'test', limit: 5);
        var countA = 0;
        var countB = 0;

        void listenerB(int data) {
          countB++;
        }

        void listenerA(int data) {
          countA++;
          event.removeListener(bus, listenerB);
        }

        event.addListener(bus, listenerA);
        event.addListener(bus, listenerB);

        event.post(bus, 1);
        event.post(bus, 2);

        expect(countA, 2);
        // Both are called because removal is deferred until after the loop.
        expect(countB, 1);
        expect(bus.listenerCountFor(event), 1);
      },
    );

    test('Handles nested posts correctly', () {
      const Event<String> event = .broadcast(name: 'test');
      var count = 0;
      final heard = <String>[];
      void listener(String data) {
        count++;
        heard.add(data);
        if (data == 'outer') {
          event.post(bus, 'inner');
        }
        event.removeListener(bus, listener);
      }

      event.addListener(bus, listener);
      event.post(bus, 'outer');

      expect(count, 2);
      expect(heard, ['outer', 'inner']);
      expect(bus.hasListenerFor(event), isFalse);
    });

    test('re-adding a listener removed mid-post keeps it registered', () {
      const Event<String> event = .broadcast(name: 'readd');
      var count = 0;
      void listener(String data) {
        count++;
        if (data == 'first') {
          event.removeListener(bus, listener);
        }
      }

      event.addListener(bus, listener);
      event.post(bus, 'first');
      expect(bus.hasListenerFor(event), isFalse);

      event.addListener(bus, listener);
      event.post(bus, 'second');
      expect(count, 2);
      expect(bus.hasListenerFor(event), isTrue);
    });

    test(
      'cross-event removeListener during post does not throw or poison bus',
      () {
        const Event<String> strEvent = .broadcast(name: 'str');
        const Event<int> intEvent = .broadcast(name: 'int');
        const Event<bool> boolEvent = .broadcast(name: 'bool');

        var intCount = 0;
        var boolCount = 0;
        void intListener(int _) => intCount++;

        intEvent.addListener(bus, intListener);
        boolEvent.addListener(bus, (_) => boolCount++);
        strEvent.addListener(bus, (_) {
          intEvent.removeListener(bus, intListener);
        });

        expect(() => strEvent.post(bus, 'trigger'), returnsNormally);
        expect(bus.hasListenerFor(intEvent), isFalse);

        intEvent.post(bus, 1);
        expect(intCount, 0);

        expect(() => boolEvent.post(bus, true), returnsNormally);
        expect(boolCount, 1);
      },
    );

    test(
      'cross-event StreamSubscription.cancel during post succeeds cleanly',
      () async {
        const Event<String> strEvent = .broadcast(name: 'str_sub');
        const Event<int> intEvent = .broadcast(name: 'int_sub');
        const Event<bool> boolEvent = .broadcast(name: 'bool_sub');

        final intSub = intEvent.on(bus).listen((_) {});
        strEvent.addListener(bus, (_) => unawaited(intSub.cancel()));

        expect(() => strEvent.post(bus, 'logout'), returnsNormally);
        expect(bus.hasListenerFor(intEvent), isFalse);
        expect(() => boolEvent.post(bus, true), returnsNormally);
      },
    );

    test('reentrant addListener during post preserves active listeners', () {
      const Event<String> event = .broadcast(name: 'add_mid_post');
      final seen = <String>[];

      event.addListener(bus, (value) {
        seen.add('L1:$value');
        if (value == 'first') {
          event.addListener(bus, (v) => seen.add('L3:$v'));
        }
      });
      event.addListener(bus, (value) => seen.add('L2:$value'));

      event.post(bus, 'first');
      expect(seen, ['L1:first', 'L2:first']);

      event.post(bus, 'second');
      expect(seen, [
        'L1:first',
        'L2:first',
        'L1:second',
        'L2:second',
        'L3:second',
      ]);
    });

    test('reentrant post during replay addListener does not throw', () {
      const Event<int> replays = .replays(name: 'reentrant_replay', limit: 3);
      replays.post(bus, 1);
      replays.post(bus, 2);

      var posted = false;
      final seen = <int>[];
      replays.addListener(bus, (value) {
        seen.add(value);
        if (!posted) {
          posted = true;
          replays.post(bus, 3);
        }
      });

      expect(seen, containsAll([1, 2, 3]));
      expect(replays.events(bus), [1, 2, 3]);
    });

    test('self-removal during replay addListener stops remaining replays', () {
      const Event<int> replays = .replays(name: 'self_remove_replay', limit: 3);
      replays.post(bus, 1);
      replays.post(bus, 2);
      replays.post(bus, 3);

      final seen = <int>[];
      void listener(int value) {
        seen.add(value);
        replays.removeListener(bus, listener);
      }

      replays.addListener(bus, listener);
      expect(seen, [1]);
      expect(bus.hasListenerFor(replays), isFalse);
    });

    test(
      'bus.reset() inside listener stops remaining callbacks and stream adds',
      () async {
        const Event<String> event = .replay(name: 'shutdown');
        var secondCalled = false;

        event.addListener(bus, (_) => unawaited(bus.reset()));
        event.addListener(bus, (_) => secondCalled = true);
        final sub = event.on(bus).listen((_) => secondCalled = true);

        expect(() => event.post(bus, 'bye'), returnsNormally);
        expect(secondCalled, isFalse);
        expect(bus.hasReplays, isFalse);
        expect(event.hasLastEvent(bus), isFalse);
        await sub.cancel();
      },
    );

    test(
      'event.close(bus) inside listener stops same event but not other events',
      () {
        const Event<String> eventA = .broadcast(name: 'close_a');
        const Event<String> eventB = .broadcast(name: 'close_b');
        var afterCloseSame = false;
        var afterCloseOther = false;

        eventA.addListener(bus, (_) => unawaited(eventA.close(bus)));
        eventA.addListener(bus, (_) => afterCloseSame = true);
        eventA.post(bus, 'stop');
        expect(afterCloseSame, isFalse);

        eventA.addListener(bus, (_) => unawaited(eventB.close(bus)));
        eventA.addListener(bus, (_) => afterCloseOther = true);
        eventA.post(bus, 'keep_going');
        expect(afterCloseOther, isTrue);
      },
    );

    test(
      'replay caches before notifying so nested history and throws stay valid',
      () {
        const Event<String> single = .replay(name: 'single_order');
        String? seenLastDuringCallback;
        single.addListener(bus, (value) {
          seenLastDuringCallback ??= single.lastEvent(bus);
          if (value == 'outer') {
            single.post(bus, 'inner');
          }
        });

        single.post(bus, 'outer');
        expect(seenLastDuringCallback, 'outer');
        expect(single.lastEvent(bus), 'inner');

        const Event<String> multi = .replays(name: 'multi_order', limit: 3);
        List<String>? seenEventsDuringCallback;
        multi.addListener(bus, (value) {
          seenEventsDuringCallback ??= [...multi.events(bus)];
          if (value == 'outer') {
            multi.post(bus, 'inner');
          }
        });

        multi.post(bus, 'outer');
        expect(seenEventsDuringCallback, ['outer']);
        expect([...multi.events(bus)], ['outer', 'inner']);

        const Event<String> throwing = .replay(name: 'throwing_replay');
        throwing.addListener(bus, (_) => throw StateError('boom'));
        expect(() => throwing.post(bus, 'kept'), throwsStateError);
        expect(throwing.hasLastEvent(bus), isTrue);
        expect(throwing.lastEvent(bus), 'kept');
      },
    );

    test('throwing broadcast listener leaves bus usable for next post', () {
      const Event<String> event = .broadcast(name: 'throw_broadcast');
      var secondCalled = false;
      void bad(String _) {
        event.removeListener(bus, bad);
        throw StateError('boom');
      }

      event.addListener(bus, bad);
      event.addListener(bus, (_) => secondCalled = true);

      expect(() => event.post(bus, 'first'), throwsStateError);
      expect(bus.listenerCountFor(event), 1);

      event.post(bus, 'second');
      expect(secondCalled, isTrue);
    });
  });
}
