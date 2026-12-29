## 1.0.2

 - **REFACTOR**: extract event_stream part, strip changelog header, and align CI SHAs. ([28f1e320](https://github.com/jtmcdole/core_bus/commit/28f1e3209883a5a4a68c228de53f0be017018725))
 - **PERF**: replace replay Queue with fixed-length ring buffer. ([d75c5ad7](https://github.com/jtmcdole/core_bus/commit/d75c5ad7c5dbf312b183cca168696eb236989405))
 - **FIX**: harden dispatch, stream teardown, strict analysis, and tests. ([338102c4](https://github.com/jtmcdole/core_bus/commit/338102c4b2d279ccc86d8a48e227d287242b0de0))

## 1.0.1

* Make default constructor for `Event` private. Non-breaking because you cannot
  actually use this outside the package.

## 1.0.0

* Initial release.
* Support for `BroadcastEvent` (non-caching).
* Support for `ReplayEvent` (caching with configurable limits).
* Optimized `EventBus` with individual stream controllers per event.
* Added `reset()` to cleanly dispose of all bus listeners.
