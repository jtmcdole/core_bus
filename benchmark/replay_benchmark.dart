import 'package:core_bus/core_bus.dart';

const postIterations = 2_000_000;
const postWithListenersIterations = 1_000_000;
const lastEventIterations = 2_000_000;
const replayReadIterations = 200_000;
const listenerCount = 5;
const warmupIterations = 50_000;

/// Benchmarks replay event caching, dispatch, and history reads across
/// multiple buffer limits.
void main() {
  print('=== core_bus Replay Benchmark ===');
  print(
    'Posts (0 listeners): $postIterations | '
    'Posts ($listenerCount listeners): $postWithListenersIterations | '
    'lastEvent: $lastEventIterations | '
    'Replay reads: $replayReadIterations',
  );
  print('');

  _runSuite('Event.replay (single)', const .replay(name: 'bench_single'));
  for (final limit in const [1, 5, 8, 64, 100]) {
    _runSuite(
      'Event.replays (limit: $limit)',
      Event<int>.replays(name: 'bench_$limit', limit: limit),
    );
  }
}

void _runSuite(String label, Event<int> event) {
  final bus = EventBus();
  var sink = 0;

  // Warm up JIT.
  for (var i = 0; i < warmupIterations; i++) {
    event.post(bus, i);
  }
  event.clearReplays(bus);

  // 1. Pure post() with 0 listeners (isolates cache write overhead).
  final postWatch = Stopwatch()..start();
  for (var i = 0; i < postIterations; i++) {
    event.post(bus, i);
  }
  postWatch.stop();

  // 2. post() with 5 callback listeners (end-to-end dispatch + cache).
  final callbacks = <EventCallback<int>>[];
  for (var i = 0; i < listenerCount; i++) {
    void cb(int value) => sink += value;
    callbacks.add(cb);
    event.addListener(bus, cb);
  }
  final dispatchWatch = Stopwatch()..start();
  for (var i = 0; i < postWithListenersIterations; i++) {
    event.post(bus, i);
  }
  dispatchWatch.stop();
  for (final cb in callbacks) {
    event.removeListener(bus, cb);
  }

  // 3. lastEvent(bus) reads.
  final lastWatch = Stopwatch()..start();
  for (var i = 0; i < lastEventIterations; i++) {
    sink += event.lastEvent(bus) ?? 0;
  }
  lastWatch.stop();

  // 4. events(bus) iteration.
  final eventsWatch = Stopwatch()..start();
  for (var i = 0; i < replayReadIterations; i++) {
    for (final value in event.events(bus)) {
      sink += value;
    }
  }
  eventsWatch.stop();

  // 5. Late subscriber addListener + removeListener (replays full history).
  void lateCb(int value) => sink += value;
  final lateSubWatch = Stopwatch()..start();
  for (var i = 0; i < replayReadIterations; i++) {
    event.addListener(bus, lateCb);
    event.removeListener(bus, lateCb);
  }
  lateSubWatch.stop();

  // Prevent dead-code elimination of `sink`.
  if (sink == -1) print(sink);

  print(label);
  print(
    '  post (0 listeners):  ${postWatch.elapsedMilliseconds.toString().padLeft(4)}ms '
    '(${(postWatch.elapsedMicroseconds / postIterations).toStringAsFixed(4)}μs/op)',
  );
  print(
    '  post (5 listeners):  ${dispatchWatch.elapsedMilliseconds.toString().padLeft(4)}ms '
    '(${(dispatchWatch.elapsedMicroseconds / postWithListenersIterations).toStringAsFixed(4)}μs/op)',
  );
  print(
    '  lastEvent():         ${lastWatch.elapsedMilliseconds.toString().padLeft(4)}ms '
    '(${(lastWatch.elapsedMicroseconds / lastEventIterations).toStringAsFixed(4)}μs/op)',
  );
  print(
    '  events() iterate:    ${eventsWatch.elapsedMilliseconds.toString().padLeft(4)}ms '
    '(${(eventsWatch.elapsedMicroseconds / replayReadIterations).toStringAsFixed(4)}μs/op)',
  );
  print(
    '  late addListener():  ${lateSubWatch.elapsedMilliseconds.toString().padLeft(4)}ms '
    '(${(lateSubWatch.elapsedMicroseconds / replayReadIterations).toStringAsFixed(4)}μs/op)',
  );
}
