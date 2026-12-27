---
name: swift-best-practices
description: Use whenever writing or modifying Swift code.
---

# Swift Best Practices

Based on Google's [Swift style guide](https://google.github.io/swift/) and Apple's [API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/), for the native iOS code: the camera layer's plugin in `packages/gr_camera/ios`, and the app's plugins and Live Activity in `app/ios`. The macOS code, the small runner in `app/macos` and the plugin in `packages/gr_camera/macos`, follows it too.

**`AGENTS.md` wins over this guide.** Warnings are errors in both. The code builds in Swift 5 language mode with a current compiler, so don't write code that needs Swift 6 mode. No formatter or linter runs on Swift, so match the file you are in. `tool/check.sh` doesn't compile Swift either: build the app for iOS after a change.

## What belongs in Swift

- Keep the native side small: it calls the iOS API and reports what happened. Decisions, retries and state that Dart can hold belong in Dart, where the tests are.
- Code that serves the camera, Bluetooth, Wi-Fi or location goes in `gr_camera`. Code that serves the app, such as saving photos and the Live Activity, goes in `app/ios`.
- Text the user sees comes from Dart, already translated, in the arguments of the call, as `GrCameraRunNotice` gets its texts.
- A change to a channel's method, argument or error code changes both ends, and the Android side when it implements the same channel, in one commit.

## Method channels

- Call every `FlutterResult` exactly once, on the main queue, on every path, including the one where `self` is gone. When an answer comes later, clear the pending call before answering, as `WifiPlugin.settle` does:

```swift
private func settle(_ attempt: Attempt?, _ error: FlutterError?) {
  guard let attempt, pending === attempt else { return }
  pending = nil
  attempt.result(error)
}
```

- Read arguments with `as?` in one `guard`, and answer with a `FlutterError` when one is missing. Numbers arrive as `NSNumber`.
- Report a failure as a short, stable error code that Dart maps to a type; the message is for the debug log.
- Send null inside a dictionary or list as `NSNull()`.
- End the `switch` over `call.method` with `result(FlutterMethodNotImplemented)`.

## Queues and lifecycle

- Plugin state lives on the main queue. Many iOS callbacks arrive on another one: hop with `DispatchQueue.main.async` before touching state or calling Dart.
- Capture `[weak self]` in closures that iOS or a timer keeps, then `guard let self else { … }`. Compare with the current request before acting, since a callback can arrive late: `guard pending === attempt else { return }`.
- Do slow file and image work on a global queue and answer on the main one.
- End every background task, on expiry too: iOS ends an app whose task outlives its handler.
- iOS can start the app in the background with no Flutter engine. Code that runs then, such as `PhoneLocator`, can't rely on Dart listening.
- The app supports iOS 15.5 and later. Guard newer APIs with `#available` or `@available` and keep the old path working.

## Optionals, errors and types

- Leave early with `guard` and combine related conditions in one. Don't nest `if let`.
- Avoid `!`, `as!` and `try!`. Use `guard`, `??` or `as?`, or handle the error.
- `try?` is for a failure that really doesn't matter. Otherwise use `do` and `catch`, and report it.
- Return an optional for "not there", and throw when a caller needs the reason.
- Prefer a `struct` or `enum` for values. Use a `final class` where identity matters, such as a pending request compared with `===`.
- Switch over your own enums without `default`. A system enum can gain cases, so it needs one.
- A caseless `enum` groups static functions and constants (`NativeStorage`). Nest helper types inside the type that uses them.

## Style

- Indent with 2 spaces and wrap at about 100 characters. Continuation lines are indented by 2.
- No semicolons and no parentheses around conditions. Use trailing commas in multi-line collection literals.
- Leave out `return` in a body that is a single expression, `get` in a read-only property and `internal` everywhere.
- Use shorthand types: `[String: Any]`, `String?`, `() -> Void`.
- Names are `lowerCamelCase`, constants included, and types `UpperCamelCase`. Write argument labels so that a call reads as a phrase: `removeConfiguration(installedBy: attempt)`.
- Use the narrowest access that works: `private`, then internal, and `public` only for what the app uses of the plugin. Put access levels on members, not on an `extension`.

## Comments

Follow Comments in `AGENTS.md`. In native code the comments worth writing are about iOS: which version behaves differently, why calls happen in this order, which queue calls back, what the system does without telling. Use `///` on declarations and `//` inside functions, and cite `research/` for what was observed.

## Logging and tests

- Log through the plugin's `log` or `DartLink`, which goes to Dart and respects "Enable debug logging". Never use `print`, and never log positions from the location history.
- There is no native test suite: `RunnerTests` is Xcode's placeholder. Test the Dart side against a fake, and the Swift side on a simulator or phone. Neither Wi-Fi joins nor Bluetooth work in the simulator, so say in your summary what was not tested on hardware.
