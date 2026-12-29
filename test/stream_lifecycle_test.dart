import 'dart:async';

import 'package:core_bus/core_bus.dart';
import 'package:test/test.dart';

void main() {
  group('Stream Lifecycle', () {
    late EventBus bus;
    late Event<String> event;

    setUp(() {
      bus = EventBus();
      event = const .broadcast(name: 'test');
    });

    tearDown(() => bus.reset());

    test('controller is tracked only while listened to', () async {
      expect(bus.streamCount, 0);
      // ignore: deprecated_member_use_from_same_package
      expect(bus.hasStreams, 0);

      final stream = event.on(bus);
      // Unlistened stream does not leak into bus tracking.
      expect(bus.streamCount, 0);

      final subscription = stream.listen((_) {});
      expect(bus.streamCount, 1);
      // ignore: deprecated_member_use_from_same_package
      expect(bus.hasStreams, 1);

      await subscription.cancel();
      expect(bus.streamCount, 0);
    });

    test('reset() closes and removes all active controllers', () async {
      var done1 = false;
      var done2 = false;
      event.on(bus).listen((_) {}, onDone: () => done1 = true);
      event.on(bus).listen((_) {}, onDone: () => done2 = true);
      expect(bus.streamCount, 2);

      await bus.reset();
      expect(bus.streamCount, 0);
      expect(done1, isTrue);
      expect(done2, isTrue);
    });

    test(
      'reset() closes sync: true streams without ConcurrentModificationError',
      () async {
        const Event<String> e1 = .broadcast(name: 'sync1');
        const Event<String> e2 = .broadcast(name: 'sync2');
        var done1 = false;
        var done2 = false;

        e1.on(bus, sync: true).listen((_) {}, onDone: () => done1 = true);
        e2.on(bus).listen((_) {}, onDone: () => done2 = true);
        expect(bus.streamCount, 2);

        await expectLater(bus.reset(), completes);
        expect(bus.streamCount, 0);
        expect(done1, isTrue);
        expect(done2, isTrue);
      },
    );

    test(
      'Event.close(bus) closes only that event streams and fires onDone',
      () async {
        const Event<String> other = .broadcast(name: 'other');
        var closedDone = false;
        var otherDone = false;

        final sub1 = event
            .on(bus)
            .listen((_) {}, onDone: () => closedDone = true);
        final sub2 = other
            .on(bus)
            .listen((_) {}, onDone: () => otherDone = true);

        await event.close(bus);
        expect(bus.hasListenerFor(event), isFalse);
        expect(closedDone, isTrue);
        expect(otherDone, isFalse);
        expect(bus.hasListenerFor(other), isTrue);
        expect(bus.streamCount, 1);

        await sub1.cancel();
        await sub2.cancel();
      },
    );

    test(
      'multiple listeners on same broadcast stream share one controller',
      () async {
        final stream = event.on(bus);
        expect(bus.streamCount, 0);

        final sub1 = stream.listen((_) {});
        final sub2 = stream.listen((_) {});
        expect(bus.streamCount, 1);

        await sub1.cancel();
        expect(bus.streamCount, 1);

        await sub2.cancel();
        expect(bus.streamCount, 0);
      },
    );

    test(
      're-listening to cancelled broadcast stream re-tracks controller',
      () async {
        final stream = event.on(bus);
        await stream.listen((_) {}).cancel();
        expect(bus.streamCount, 0);

        var done2 = false;
        final sub2 = stream.listen((_) {}, onDone: () => done2 = true);
        expect(bus.streamCount, 1);

        await bus.reset();
        expect(done2, isTrue);
        expect(bus.streamCount, 0);
        await sub2.cancel();
      },
    );

    test(
      'shared replay stream delivers cached events to additional subscribers',
      () async {
        const Event<int> replays = .replays(name: 'shared_replay', limit: 2);
        replays.post(bus, 10);
        replays.post(bus, 20);

        final stream = replays.on(bus);
        expect(stream.isBroadcast, isTrue);
        final seen1 = <int>[];
        final seen2 = <int>[];
        var done1 = false;
        final sub1 = stream.listen(seen1.add, onDone: () => done1 = true);
        final sub2 = stream.listen(seen2.add);

        expect(bus.streamCount, 1);

        replays.post(bus, 30);
        await pumpEventQueue();

        expect(seen1, [10, 20, 30]);
        expect(seen2, [10, 20, 30]);

        await replays.close(bus);
        expect(done1, isTrue);
        expect(bus.streamCount, 0);

        await sub1.cancel();
        await sub2.cancel();
      },
    );

    test('sync: true replay stream delivers cached and live values', () async {
      const Event<int> single = .replay(name: 'sync_single');
      single.post(bus, 42);

      final stream = single.on(bus, sync: true);
      final seen1 = <int>[];
      final seen2 = <int>[];
      final sub1 = stream.listen(seen1.add);
      final sub2 = stream.listen(seen2.add);

      expect(seen1, [42]);
      expect(seen2, [42]);

      single.post(bus, 99);
      expect(seen1, [42, 99]);
      expect(seen2, [42, 99]);

      await sub1.cancel();
      await sub2.cancel();
    });

    test('sync: true replay stops cleanly if callback resets bus', () async {
      const Event<int> replays = .replays(name: 'sync_reset_replay', limit: 3);
      replays.post(bus, 1);
      replays.post(bus, 2);

      final seen = <int>[];
      var done = false;
      final sub = replays.on(bus, sync: true).listen((v) {
        seen.add(v);
        unawaited(bus.reset());
      }, onDone: () => done = true);

      expect(seen, [1]);
      expect(done, isTrue);
      expect(bus.streamCount, 0);
      await sub.cancel();
    });
  });
}
