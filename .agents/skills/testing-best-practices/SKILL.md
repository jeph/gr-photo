---
name: testing-best-practices
description: Use whenever writing or modifying tests.
---

# Testing Best Practices

Based on Google's [Testing on the Toilet](https://testing.googleblog.com/) articles.

**`AGENTS.md` wins over this guide**, in particular its Tests, Saved data and Personal data sections: break the change on purpose to see the test fail, and use only synthetic serials, addresses and passphrases.

## What to test

- Test behaviour that a user or a caller can observe, through the public API or the screen. A refactoring that changes no behaviour should change no assertion.
- Start with what would hurt most: lost photos or settings, a camera left on, a connection that doesn't recover, a wrong write to the camera.
- For a bug fix, write the test that fails without it.
- Don't write tests that repeat the implementation, check a constant against itself or only show that nothing throws.
- Test a private helper through the code that uses it. Test it directly only when it is complex on its own, as `groupShots` and the EXIF reader are.
- Prefer the cheapest test that would catch the bug: plain `test` for domain and data code, `testWidgets` for what depends on the interface. `app/integration_test` needs a device and is for what the others can't show.

Tests mirror the code: `app/test/<feature>/<layer>/…` for a feature, `app/test/shared/…` and `app/test/app/…`. Stored formats are tested in `app/test/storage`, and shared helpers are in `app/test/support`.

## Names and structure

A name is a plain statement of the behaviour, with its condition when that matters. Don't start it with "should":

```dart
test('cancelling the running transfer saves nothing', () async { … });

test('a camera saved before GR Photo had geotagging loads with both '
    'kinds of geotagging off and its clock kept in sync', () async { … });
```

- Use `group` for a subject or a situation with several tests (`group('lost Wi-Fi', …)`).
- Test one behaviour at a time. A test may take several steps when the sequence is the behaviour, such as leaving the screen, losing the Wi-Fi and coming back.
- Arrange, act, assert, in that order, with the values that matter visible in the test. Setup that doesn't matter goes in a helper; if the assertion depends on a value, pass it to the helper explicitly rather than rely on its default.
- Repeating a few lines is better than a helper that hides what a test does. Avoid logic in tests: write out the expected value instead of computing it as the code does.
- A loop that declares one test per case is fine when each has its own name.

## Assertions

- Compare whole values when the type has `==`, so that a wrong neighbouring field fails too. For a type without it, compare the relevant fields as records:

```dart
expect(
  [for (final c in reloaded.cameras) (c.serial, c.name)],
  [('1234567', 'GR IV'), ('7654321', 'Street')],
);
```

- Don't add `==` to a class only for a test.
- Use the most specific matcher, so that a failure explains itself: `throwsA(isA<FileSystemException>())`, `unorderedEquals`, `containsPair`; not `expect(x == y, isTrue)`.
- Choose values that can't pass by accident: not the default, and different for each parameter.
- Leave out details that aren't part of the behaviour, such as the order of a set or the wording of a log line nobody relies on.

## Fakes

Use the real class when it is fast and predictable, and otherwise a fake. There is no mocking library; don't add one.

- The camera is `FakeGrCamera` from `gr_fake_camera`, set up with a `FakeCameraConfig`. It answers over real HTTP on loopback and a simulated Bluetooth transport, so the camera layer runs as it does in the app. When it can't do what the real camera does, extend it; don't stub the layer above.
- The phone's location is `FakePhoneLocation`.
- Fakes of the app's own ports record what they were asked and let the test script the answer, as `RecordingMediaSaver` in `app/test/support/test_app.dart` does. Keep them small, and share one instead of writing a second.
- Fake a port you own, not a plugin's class. Test an adapter against its method channel with `setMockMethodCallHandler`.
- Assert the outcome, such as which shots were saved, rather than which methods were called. Count calls only when the number matters: one save per shot, no second Bluetooth scan.
- Files are real files in a directory from `Directory.systemTemp.createTemp`, deleted in `tearDown`.

## Time and waiting

- Never wait for a fixed time and hope. Wait for a condition, with a limit, and say what was awaited when it runs out.
- Widget tests run in fake time, while the fake camera's sockets need real time. Create the app with `(await tester.runAsync(createTestApp))!`, wait with `pumpUntil`, `pumpUntilFound` or `tapWhenReady`, and end with `await app.dispose()`.
- `pumpAndSettle` is only for widgets without a fake camera or an endless animation.
- Set the time of day with `withClock(Clock.fixed(…), …)`. Shorten delays through the constructor (`redialDelays`, `GrSessionOptions`).
- To test what happens during an operation, hold it with a `Completer` and complete it when the test is ready.
- A test leaves nothing behind: undo changes to globals with `addTearDown`, and don't depend on the order of the tests.

## Widget tests

- Act as the user does: find what is on the screen and tap it. Don't call a state holder's method to stand in for a tap that the test is about.
- Find by the text or the semantics the user meets, or by widget type; use a key when nothing else tells two widgets apart.
- Check a layout in the sizes and text scales it has to support, and check visible states rather than exact pixels, unless the pixels are the behaviour.

## Stored files

A test of a stored format starts from the literal text of a file as a released version wrote it, loads it and checks every value. Saving a value and loading it again can't replace that, because it passes when the writer and the reader change together. When a format changes, keep the fixtures of the old one and add one for the new.

## Running

Run what you changed first: `flutter test --no-pub test/<feature>` in `app` or `packages/gr_camera`, `dart test` in the pure Dart packages. `tool/check.sh` runs everything. Fix a flaky test by finding what it doesn't wait for, never with a retry, a longer delay or a skip.
