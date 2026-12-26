---
name: kotlin-best-practices
description: Use whenever writing or modifying Kotlin code.
---

# Kotlin Best Practices

Based on Google's [Kotlin style guide](https://developer.android.com/kotlin/style-guide), for the native Android code: the camera layer's plugin in `packages/gr_camera/android` and the app's own channels and services in `app/android`.

**`AGENTS.md` wins over this guide.** Compiler warnings are errors (`allWarningsAsErrors`). No formatter or linter runs on Kotlin, so match the file you are in. `tool/check.sh` doesn't compile Kotlin either: build the app for Android after a change.

## What belongs in Kotlin

- Keep the native side small: it calls the Android API and reports what happened. Decisions, retries and state that Dart can hold belong in Dart, where the tests are.
- Code that serves the camera, Bluetooth, Wi-Fi or location goes in `gr_camera`. Code that serves the app, such as saving photos and showing notifications, goes in `app/android`.
- Text the user sees comes from Dart, already translated, in the arguments of the call, as `CameraWifiChannel` gets its notification texts.
- A change to a channel's method, argument or error code changes both ends, and the iOS side when it implements the same channel, in one commit.

## Method channels

- Answer every `MethodChannel.Result` exactly once, on every path. When an answer comes later, keep the result in a nullable property and clear it before answering, as `WifiChannel.fail` does:

```kotlin
private fun fail(code: String, message: String) {
    val result = pending ?: return
    pending = null
    log("join ended: $code: $message")
    result.error(code, message, null)
}
```

- Read integers as `Number` (`call.argument<Number>("timeoutMs")?.toLong()`): the codec sends an `Int` or a `Long` depending on the value.
- Check arguments first and answer with an error when one is missing. Don't use `!!` on them.
- Report a failure as a short, stable error code that Dart maps to a type; the message is for the debug log.
- End the `when` over `call.method` with `else -> result.notImplemented()`.
- In `dispose`, remove the call handler, answer what is still pending and release receivers, callbacks and services.

## Threads and lifecycle

- Channel calls and their state stay on the main thread, so the state needs no locks. Ask Android for callbacks there, for example by passing a main-looper `Handler` to `requestNetwork`.
- Do file and network work on a single-thread executor and post the answer back to the main thread. The code doesn't use coroutines; don't add them for one call.
- Every callback can arrive late. Compare it with the current request before acting on it: `if (callback !== this) return`.
- Pair every `register`, `bind` and `acquire` with its counterpart, also on the failure paths.
- A service or receiver can run with no activity and no Flutter engine. Don't assume either exists.
- `minSdk` is 31. Guard newer APIs with `Build.VERSION.SDK_INT` and keep the old path working.

## Null safety and control flow

- Leave early with `?: return`, `?: continue` or a one-line guard instead of nesting null checks or `?.let` blocks.
- Use `when` for more than two cases, and leave `else` out when it covers a sealed type or an enum.
- Prefer `val`, and read a mutable property once into a local before checking it for null.
- Platform types from Java can be null. Declare the type you rely on.
- Catch the specific exception an Android call throws. When a call throws different ones on different versions, catch the narrowest common type and say which are meant.

## Style

- Indent with 4 spaces, and wrap at about 100 characters when the line reads better for it. A signature or call that doesn't fit gets one parameter per line and a trailing comma.
- Braces around every body, except an `if` or a `when` branch that fits on one line.
- Use an expression body for a function that is a single expression.
- Import single names, sorted, without wildcards.
- Types are `PascalCase`, functions and properties `camelCase`, constants `UPPER_SNAKE_CASE`. Acronyms are words (`visibleSsid`).
- Constants are `private const val`, at the top level or in a companion object, whichever the file already uses. Put the unit in the name or type: `RESCAN_MS`.
- Use the narrowest visibility: `private`, then `internal` in the plugin, public only for what the app uses.
- `@Suppress` is a last resort, usually for a deprecated API that an older Android needs. Put it on the single declaration or statement, with a comment that gives the reason.

## Comments

Follow Comments in `AGENTS.md`. In native code the comments worth writing are about Android: which version or phone maker behaves differently, why calls happen in this order, which thread runs a callback. Use KDoc (`/** … */`) on declarations and `//` inside functions, and cite `research/` for what was observed.

## Logging and tests

- Log through the plugin's `log`, which goes to Dart and respects "Enable debug logging". Never log positions from the location history.
- The JVM tests are in `app/android/app/src/testStandalone` (TestNG), with names that state the behaviour in `camelCase`: `badMetadataCannotBeReportedAsUpToDate`. Run them from `app/android` with `./gradlew :app:testStandaloneDebugUnitTest`.
- To make logic testable there, write it as functions without Android types, as `readLatestRelease` is.
