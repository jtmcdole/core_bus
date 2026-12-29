import 'dart:async';

import 'package:core_bus/core_bus.dart';

const iterations = 1_000_000;
const listenerCount = 5;

Future<void> main() async {
  final bus = EventBus();
  const Event<int> event = .broadcast(name: 'benchmark');

  print(
    'Starting benchmark with $iterations iterations and $listenerCount listeners...',
  );

  // --- Benchmark Callback API ---
  final stopwatchCallback = Stopwatch()..start();
  var callbackCount = 0;

  final callbacks = <void Function(int)>[];
  for (var i = 0; i < listenerCount; i++) {
    void listener(int _) {
      callbackCount++;
    }

    callbacks.add(listener);
    event.addListener(bus, listener);
  }

  for (var i = 0; i < iterations; i++) {
    event.post(bus, i);
  }

  stopwatchCallback.stop();
  for (final c in callbacks) {
    event.removeListener(bus, c);
  }

  print('Callback API:');
  print('  Time: ${stopwatchCallback.elapsedMilliseconds}ms');
  print(
    '  Average: ${(stopwatchCallback.elapsedMicroseconds / iterations).toStringAsFixed(3)}μs per post',
  );
  print('  Total events delivered: $callbackCount');

  // --- Benchmark Stream API (Sync) ---
  // Using sync: true because callbacks are naturally sync,
  // and we want a fair comparison of distribution overhead.
  final stopwatchStream = Stopwatch()..start();
  var streamCount = 0;

  final subs = <StreamSubscription<int>>[];
  for (var i = 0; i < listenerCount; i++) {
    subs.add(
      event.on(bus, sync: true).listen((_) {
        streamCount++;
      }),
    );
  }

  for (var i = 0; i < iterations; i++) {
    event.post(bus, i);
  }

  stopwatchStream.stop();
  for (final s in subs) {
    await s.cancel();
  }

  print('Stream API (Sync):');
  print('  Time: ${stopwatchStream.elapsedMilliseconds}ms');
  print(
    '  Average: ${(stopwatchStream.elapsedMicroseconds / iterations).toStringAsFixed(3)}μs per post',
  );
  print('  Total events delivered: $streamCount');

  // --- Comparison ---
  final ratio =
      stopwatchStream.elapsedMicroseconds /
      stopwatchCallback.elapsedMicroseconds;
  print('Comparison:');
  print(
    '  Callback API is ${ratio.toStringAsFixed(2)}x faster than Stream API.',
  );

  await bus.reset();
}
