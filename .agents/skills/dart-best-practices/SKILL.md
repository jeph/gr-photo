---
name: dart-best-practices
description: Use whenever writing or modifying Dart code.
---

# Dart Best Practices

Based on [Effective Dart](https://dart.dev/effective-dart), for the Dart SDK the `pubspec.yaml` files name (3.14 or later).

**`AGENTS.md` wins over this guide**, and so do `dart format` and the analyzer (`very_good_analysis`, with every info fatal). What they already enforce is mentioned here only where it is easy to get wrong. Where to put code, and what each layer may import, is under Architecture in `AGENTS.md`.

## Constructors

Declare constructors with `new` or `factory` instead of the class name. This is for declarations only: never write `new` at a call site.

```dart
@immutable
final class SaveFolder extends SaveDestination {
  const new({required this.id, required this.name});

  final String id;
  final String name;
}

final class SettingsController extends ChangeNotifier {
  new _(this._file);

  final JsonFile _file;
}

enum AutoDisconnect {
  oneMinute(Duration(minutes: 1)),
  never(null);

  new(this.after);

  final Duration? after;
}
```

- Named and factory constructors follow the same pattern: `new _(…)`, `const new pairingMenu(…)`, `factory fromJson(Map<String, Object?> json)`.
- Constructors come before fields and methods, the unnamed one first. A static asynchronous `load` or `open` that builds the object may follow them.
- A named parameter can initialize a private field: `new({required this._channel})` is called with `channel:`. Use it instead of an initializer list that only copies.
- The code declares its fields in the class body. Primary constructors (`class const Point(final int x)`) are valid Dart, but don't convert existing classes to them.
- Prefer an initializer list or a value at the declaration to `late`. `late final` is for a value that needs `this` or a `BuildContext`.
- Make a constructor `const` when every field is final and the value is immutable.

## Types

- Make classes `final` unless they are meant to be extended or implemented. Use `sealed` for a closed set of cases, such as `SaveDestination`, and `abstract interface class` for a port.
- Mark value types `@immutable`. Give them `==` and `hashCode` when callers or tests compare them, covering every field. Never define equality on a mutable class.
- Use a record for a few values that travel together inside one library or function. Once they have a meaning of their own, name a class.
- Leave types off local variables and closure parameters; write them on public APIs and on fields whose type isn't obvious from the initializer.
- Use `Object?` for a value of unknown type and narrow it with a pattern. `dynamic` calls don't pass the analyzer, and neither do raw generics such as `List` or `Map`.
- Boolean parameters are named: `setLiveGeotagging(serial, on: true)`. Name them for the positive case.
- Return an empty collection rather than null, unless null means something different. If it does, document what.
- Prefer a function parameter to an interface when a class needs one simple callback. A port is for a capability with a real adapter.

## Patterns and collections

Match the shape of untyped data instead of casting it. Anything read from disk, a method channel or the network can be wrong:

```dart
static SaveFolder? _savedFolder(Object? json) => switch (json) {
  {'id': final String id, 'name': final String name} => SaveFolder(
    id: id,
    name: name,
  ),
  _ => null,
};
```

- Switch over enums and sealed types without `default` or `_`, so that adding a case makes the analyzer point at every place that has to handle it.
- Build collections with literals, spreads, `if` and `for`. `?value` adds an element only when it isn't null: `[?jpeg, ?raw, ?movie]`, `{'debugLogging': ?_debugLogging}`.
- Use `whereType<T>()` to filter by type, and `firstOrNull` instead of catching `StateError`.
- Loop with `for`, not `forEach` with a function literal. Pass a tear-off where a closure would only forward its arguments.
- Bind a nullable field to a local with `if (gate case final gate?)` or a guard; public and mutable fields aren't promoted.

## Errors

- Catch the exception you expect, with `on`: `on FileSystemException`, `on PlatformException catch (e)`. A `catch` without `on` doesn't pass the analyzer.
- `on Object catch (e)` belongs only at a boundary that must keep going, such as a queue that carries on with its next job. Report the failure there; never swallow it silently.
- Throw an `Exception` type for a failure that can happen, an `Error` (`StateError`, `ArgumentError`) for a bug, and don't catch `Error` types.
- Adapters turn a plugin's exceptions into the domain's own types, as `PlatformMediaSaver` turns a `PlatformException` into a `MediaSaveException`. A failure carries a typed reason, never a sentence for the user.
- Use `rethrow`, which keeps the stack trace.

## Asynchrony

- Prefer `async` and `await` to `then` chains. Leave `async` out when a function only passes on a future.
- Await every future or wrap it in `unawaited(…)`. Before using `unawaited`, know where its error goes: an unhandled one reaches the zone.
- State can change during an `await`. Check it again afterwards: `if (!mounted) return;` in a `State`, a generation counter or `identical` check in a state holder.
- Keep synchronous code synchronous. Adding `await` to a method moves everything after it to a later turn, which callers and `notifyListeners` order may depend on.
- Run futures together with `Future.wait` when they don't depend on each other.
- Use a `Completer` only to bridge callbacks to a future.
- Whoever creates a subscription, timer, controller or listener ends it, in `dispose` or `close`.
- When behaviour depends on the time of day, read `clock.now()` from `package:clock`, so that a test can set the time.

## Flutter

- Import `package:material_ui/material_ui.dart` and `package:cupertino_ui/cupertino_ui.dart` instead of Flutter's own Material and Cupertino libraries.
- State holders are `ChangeNotifier`s in a feature's domain. They depend on ports and import no widgets. Change every field first, then call `notifyListeners` once.
- Rebuild with `ListenableBuilder` or `ValueListenableBuilder`, around the smallest part of the tree that depends on the notifier.
- `Provided.of<T>(context)` finds a model without subscribing to it, so it can be called in `initState`. Listen to the model itself to rebuild.
- Keep `build` free of side effects and of work that belongs in a state holder.
- Extract a deep subtree into a small widget class rather than a method that returns a widget. A private class in the same file is enough until something else needs it.
- Text comes from `context.l10n`; colours and sizes that the theme defines come from `app/lib/src/shared/theme`.

## Files and names

- In `lib`, import with `package:` paths only: `dart:` imports first, then packages, sorted. A test may import its support files by relative path.
- Never import another package's `lib/src`.
- Name files in `lowercase_with_underscores`, and everything that isn't a type in `lowerCamelCase`, constants included. Acronyms longer than two letters are written as words (`GrHttpClient`).
- Name a value with a noun, a boolean with a phrase that reads as true or false (`isPair`, `wifiBusy`), and an action with a verb. Avoid `get` in method names.
- Keep declarations private unless another library uses them. Put functions and constants at the top level rather than in a class that has only static members.
- Never edit `app/lib/l10n/app_localizations*.dart`; they are generated from the ARB files.

## Comments

Follow Comments in `AGENTS.md`. For Dart in particular:

- `public_member_api_docs` applies in `packages/`, where every public member needs a doc comment, and is off in `app`. Use the required comment to say what the signature can't: the unit, what null means, when the value changes, what is thrown.
- `///` for documentation, `//` inside code. The first sentence stands on its own.
- `[name]` must resolve in the file (`comment_references`). Put a name that isn't in scope in backticks, and escape evidence tags: `\[inferred\]`.
