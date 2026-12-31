# Agent instructions for GR Photo

GR Photo talks to Ricoh GR cameras over a protocol that was reverse-engineered, not documented by Ricoh. Most bugs show up only on real hardware. These rules exist so that a log from a tester's phone is enough to see what happened.

## Layout

| Path | Role |
|---|---|
| `packages/gr_protocol` | Wire format and protocol primitives in pure Dart: BLE catalog and codecs, HTTP client, change WebSocket, live view, session, tracing types |
| `packages/gr_camera` | The camera layer: the only code that talks to cameras or to the phone's Bluetooth and Wi-Fi. Platform adapters, native Wi-Fi code, session lifecycle, pairing, scanning, Library, Shoot and live view |
| `packages/gr_fake_camera` | Simulated GR III and GR IV cameras for tests and demo mode, and the virtual camera: the same simulation as a program of its own; see Virtual camera |
| `packages/gr2_emulator` | Standalone GR II firmware 3.00 network emulator; development/testing only, never an app or demo dependency |
| `app` | The Flutter app, one directory per feature: screens, state, stored data, saving to the photo library; see Architecture |
| `site` | The website: GR Photo's landing page, in Astro; see Builds |
| `tool/check.sh` | Every code-quality check; see Checks |
| `.agents/skills` | Guides for writing Dart, Kotlin, Swift and tests; see Skills |
| `research` | Protocol research: how each route and characteristic was found, firmware evidence, hardware results, what is still unknown. `research/README.md` indexes it |

## Branches and worktrees

Several agents work on this repository at once, so make every change in its own git worktree instead of in the main checkout at `~/Developer/gr-photo`. Create the worktree next to the main checkout on a new branch from `dev`, for example `git worktree add ../gr-photo-<branch> -b <branch> dev`, and leave the main checkout on `dev`.

Documentation changes are the exception. Edit Markdown files such as `AGENTS.md`, `README.md` and the files in `research/` directly in the main checkout on `dev`; they don't need a worktree. The exception covers documentation only: changes to the build system or toolchain, such as `pubspec.yaml` files, `analysis_options.yaml`, the Gradle files, the Xcode project, `Package.swift` or `tool/`, go in a worktree like any code change, even though they aren't application logic.

Development is trunk-based: `dev` is the trunk and the repository's default branch, and work reaches it in small, frequent pushes. Always pull `dev` into the worktree before building, with `git fetch origin && git rebase origin/dev`. Resolve any conflicts, and if changes other agents landed on `dev` break yours or don't work with them, fix that in your branch before you build. That way every build you test is the current `dev` plus your work.

Finished work goes directly to `dev`; this project doesn't use pull requests. Once your work is finished and `tool/check.sh` passes, rebase the branch onto `origin/dev` and run `git push origin HEAD:dev` from the worktree. Never push to `main` without the user's explicit approval; `main` only moves when the user asks for `dev` to be promoted to it. Never force push, to any branch, with `--force`, `--force-with-lease` or a `+` refspec. If the push is rejected because `dev` moved, fetch, rebase onto `origin/dev` again, fix any conflicts or breakage, and push again. Worktree branches stay local: never push them under their own names.

Once the push has landed, remove the worktree and its branch. Confirm the work is on `dev` with `git fetch origin && git merge-base --is-ancestor HEAD origin/dev`, then from the main checkout run `git worktree remove ../gr-photo-<branch>` and `git branch -D <branch>`. Finally, bring the main checkout up to date with `git pull --ff-only origin dev`.

## Commits

Write commit messages in the [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) format: `<type>(<optional scope>): <description>`, for example `fix(wifi): rejoin the camera network after Android drops it`. Use `feat` for new behaviour, `fix` for bug fixes, `docs` for documentation-only changes (including `research/`), and `refactor`, `perf`, `test`, `build`, `ci` or `chore` where they fit. Useful scopes are the areas of the app and the packages: `shoot`, `library`, `pairing`, `connection`, `settings`, `wifi`, `ble`, `protocol`, `camera`, `fake-camera`. Mark breaking changes with `!` after the type or scope and a `BREAKING CHANGE:` footer.

Commits are signed through 1Password, so commit normally first. If 1Password doesn't allow the signature, for example because the request times out or the agent returns an error, commit again without signing using `git -c commit.gpgsign=false commit`. Don't change the repository's or the global Git signing settings to get around it.

## Personal data

Nothing in this repository may identify a real camera, phone or person: not in code, tests, the simulated camera, demo data, `research/`, commit messages or anything else that gets committed. Hardware traces and logs carry real identifiers, so never copy values out of them; write synthetic ones instead.

- Serial numbers: use a synthetic serial such as `1234567`, never one a camera reported, even to make a test look realistic.
- Bluetooth and Wi-Fi addresses: use the documentation range `00:00:5E:00:53:xx` (RFC 7042) in code and tests, and mask real ones in `research/` (`F0:3E:05:xx:xx:xx`). Camera network and Bluetooth names are built from the address (`GR_H` plus its last three bytes), so they identify the camera too: derive them from a synthetic address.
- No Wi-Fi passphrases, home network names, phone or computer names, Bluetooth device IDs, or keys and tokens taken from Ricoh's apps. A passphrase in a test is made up, not an edited real one.
- Other details from traces, photos and test sessions point to a camera or its owner too, so describe them in general terms or make them up: the location `/v1/props` reports, a photo's EXIF (shutter count, manufacture date), what is on the memory card (file names, sizes, file counts, shots left and recordable time), the model and OS build of the phone or computer used ("an Android phone"), which language splits an app install has, home network addresses and interface names, and trace file names.

Before committing, search the change for the values in the traces you worked from. If a real identifier has already been pushed, tell the user rather than rewriting history yourself: removing it takes a force push, which only the user can approve.

## Research

`research/` is the record of what the camera does and how we know it. The code cites it (for example `research/protocol/remote-shooting.md §4.2`).

- Read the relevant file before changing protocol behaviour.
- When a change depends on protocol behaviour that `research/` doesn't establish, find it out rather than guessing: use the REA reverse-engineering tools (the `rea` MCP server) on Ricoh's apps (GR WORLD, Image Sync) or the camera firmware in `../gr`, then record what you found in `research/` with its source. A camera fact that only hardware can settle is marked unknown and listed for a hardware test.
- Update it in the same change whenever you discover something new or notice drift: the camera, a firmware version or Ricoh's apps behaving differently from what the notes say, or the code relying on behaviour the notes don't describe. Correct the wrong text rather than appending a contradiction, and say what was seen, on which body and firmware, and when.
- Mark every fact as observed (on hardware, with date, body and firmware), found in code (with its source), inferred or unknown, as the files already do.
- Paths such as `firmware/evidence/…`, `work/…` and `apk/…` refer to the local research workspace (`../gr`), which holds Ricoh's APKs, their decompilation and the extracted firmware. Those are Ricoh's copyrighted files: never add them, or large excerpts of decompiled code, to this repository.

## Skills

Read the matching guide in `.agents/skills` before you write or change code:

- `dart-best-practices`: any Dart code.
- `kotlin-best-practices`: the native Android code in `app/android` and `packages/gr_camera/android`.
- `swift-best-practices`: the native iOS and macOS code in `app/ios`, `app/macos`, `packages/gr_camera/ios` and `packages/gr_camera/macos`.
- `testing-best-practices`: any test, together with the guide for its language.

Where a guide and this file disagree, this file wins.

## Architecture

`app/lib/src` is organized by feature, and each feature keeps its logic apart from the phone and the screen (hexagonal architecture, or ports and adapters):

| Path | Holds |
|---|---|
| `app/` | The composition root and the app's shell: `app_models.dart` builds every object and connects them |
| `demo/` | The composition root of demo mode |
| `shared/<capability>/` | What several features use: `theme`, `widgets`, `window`, `storage`, `format`. Named for what it does, never `utils` |
| `<feature>/domain/` | State, rules and the ports the feature needs |
| `<feature>/data/` | Adapters that implement the ports with files, plugins or platform channels |
| `<feature>/presentation/` | Screens, widgets and the formatting of what they show |

The features are `cameras`, `connection`, `pairing`, `library`, `downloads`, `shoot`, `looks`, `geotag`, `settings`, `updates`, `debug_log`, `map`, `navigation` and `home`. A feature has only the layers it needs. Tests mirror the layout under `app/test`.

- **Ports and adapters:** a port is an `abstract interface class` in the domain that uses it, named for the capability (`CameraRepository`) and written in domain types. Its adapter, normally in `data`, is named for the technology (`JsonCameraRepository`). Add a port when the domain needs something it may not import, not for its own sake: no wrapper classes that only pass calls on, and no barrel files.
- **State:** state holders are `ChangeNotifier`s in `domain`. They report failures as typed values and never build text for the user. When a platform notice needs words, the domain takes a port that supplies them.
- **Dependency injection:** a class takes what it needs through its constructor, and only that: a port, a delay, the `GrCameraEnvironment`, never the whole `AppServices`. Concrete adapters are created only in `app/` and `demo/`; nothing reaches for a global or a singleton.
- **Models in widgets:** the root installs `Provided<T>` widgets (`shared/scope.dart`), and a widget finds a model with `Provided.of<T>(context)`. That doesn't subscribe the widget to changes; it listens to the model itself.
- **Camera types:** the public types of `package:gr_camera/gr_camera.dart` are domain vocabulary in every feature. Use them directly instead of wrapping or mapping them.
- **Behaviour across features**, such as forgetting a camera, is a small class in the domain of the feature it belongs to, put together at the root.

`tool/check_layers.dart` enforces the layers:

- Every file is in `app/`, `demo/`, `shared/` or a feature's `domain`, `data` or `presentation`.
- `domain` imports only other domains, `package:gr_camera/gr_camera.dart`, `package:flutter/foundation.dart`, `package:clock`, `package:collection`, `package:meta`, the `dart:` libraries `async`, `collection`, `convert`, `math` and `typed_data`, and shared files that keep to the same list themselves. So no `dart:io`, `dart:ui`, widgets, translations, plugins or platform channels.
- `data` imports domains, `shared` and any package, but never `presentation`, translations or another feature's `data`.
- `presentation` imports domains, `shared`, translations and other features' `presentation`, but never `data`. It imports `dart:io` only as `import 'dart:io' show File;`, to show a file.
- `shared` imports no feature. Only `main.dart`, tests and the two roots themselves import `app/` or `demo/`.
- The dependencies between the layers of all features (`<feature>/<layer>`) have no cycles.

To add a feature, create `app/lib/src/<feature>/domain` with its state and rules, and declare ports for what it needs from outside. Implement them in `data`, build the screens in `presentation`, and connect it all in `app/app_models.dart`, and in `demo/` when demo mode needs something else. Test the domain with fakes of its ports.

### Where we stop on purpose

The structure keeps logic testable and platform code replaceable. It isn't followed further than that pays off, so the following is deliberate. Don't "fix" it as part of other work, and don't report it in a review:

- **State holders are `ChangeNotifier`s in the domain,** from `package:flutter/foundation.dart`. There are no use-case classes, no separate state objects for every screen, and no state management or dependency injection framework.
- **`gr_camera` types are used as they are,** `GrCameraEnvironment` included, in every layer. `gr_camera` is already the port to the camera, so the app adds no second interface or copied types over it. The Shoot page even calls `live.cameraLiveView?.focusAt(…)` itself, because that method takes a `dart:ui` `Offset`, which the domain may not import.
- **An adapter that needs the translations lives in `presentation`,** such as `LocalizedGeotagNotice`, because `data` may not import them.
- **`packages/` keep their own structure.** The feature layout and `tool/check_layers.dart` cover `app/lib` only; the packages answer to the Camera layer section and `tool/check_boundary.sh`.
- **Large screens stay in one file,** such as `viewer.dart` and `live_view_page.dart`. Length alone is no reason to split one. Move logic out of it when that logic needs a test or a second user.

Go further when there is a concrete need, such as a second platform or a bug that couldn't be tested, and update this list in the same change.

### Shared values and code

Define each shared value once, in the feature or package that owns it, and refer to it everywhere else: timeouts, limits, retry delays, file names, channel names, defaults. Extract code when several places follow the same rule, so that a change to the rule is made in one place. Leave code apart that only looks alike. Tests are the exception: repeat setup and expected values there when it makes a test readable by itself.

## Desktop layout

On macOS the app has a layout for a window with a sidebar and a mouse. `usesDesktopLayout` (`shared/window/desktop_layout.dart`) is the one place that decides it; ask it instead of the platform, and keep code that isn't about the Mac itself free of the Mac, so another desktop system can follow. Phones never show any of it.

- **Shell:** `app/desktop_shell.dart` puts the sidebar beside, and under the toolbar of, the page that `DesktopNavigation` (`navigation/domain`) says the user chose. Pages are built when first shown and stay built, so `TickerMode` and `DesktopNavigation.page` tell a page whether it shows, not `initState` and `dispose`. A camera that goes away never closes or changes a page. The sidebar has the active camera (`CameraStore.current`), which the pages are for, apart from the others; choosing another one makes it the active one.
- **What a page needs of the camera** is decided in `DesktopNavigation` alone: Wi-Fi for the Library, Bluetooth for Shoot, nothing for the others. Looks is about the looks on the Mac: it reads the Custom slots of a camera that is linked and on, and links one or turns it on only after the user presses Connect there (`cameraAsked`). Bluetooth links by itself, but only the user joins the camera's Wi-Fi, by pressing Connect, as the Mac leaves its own network for it (`ConnectionController.joinsWifiByItself`): not opening or choosing a page, the camera or the window coming back, nor a retry later on. Only a Wi-Fi lost in use is got back by the session. A Wi-Fi-only camera (GR II) needs Wi-Fi for Shoot too, and only turning it off ends its Wi-Fi, so whatever ends its session asks through `mayLeaveWifiOnlyCamera` first. A page doesn't open or close the camera itself (`openCamera`, `selectTab` and `closeCamera` are the phone's). While `ConnectionController.needsConnect`, nothing is being connected: the page says so with `DesktopNotConnected`, above whatever it can still show, and never that it is connecting. The Library's photos have `DesktopConnectionBanner` over them instead, whenever the camera's Wi-Fi isn't connected.
- **Pages** are `<feature>/presentation/desktop_<name>_page.dart`, each in a `DesktopScaffold`, whose toolbar is as wide as the window: the button that collapses the sidebar comes first on it, and nothing on it moves when the sidebar changes. Domain code is shared with the phone's screens; so are widgets, when they suit both.
- **The Library's views** are modes of one page, `desktop_library_page.dart`, never screens of their own: the grid beside the chosen photo (`LibraryView.split`, the default), the grid and the gallery. Comparing (`DesktopShotCompare`) takes the same place under the toolbar. There is one way to see a photo large, `DesktopWholePhoto`, which covers the window: the button in a photo's corner, a double click, Space, Return and F all lead to it from every view, and closing it leads back to that view. The shots taken on Shoot open in it too, without choosing (`choosing`), as that page shows no choice. The filters and the toolbar's buttons are the same in each and keep their place; what only some views need goes before the view switch. The shot looked at (`ShotSelection.current`: a ring, the preview, the details) is something else than those chosen (a tick, `DesktopSelectionTray`, Download): looking at a shot never changes what is chosen, nor does a filter.
- **Widgets** that several pages use are `shared/widgets/desktop_*.dart`. Build a control on `DesktopPressable`, which gives it hover, the keyboard's focus ring, Space and Enter, and a screen reader's label. A question is a `GrDialog` on every device; it draws itself as a `DesktopSheet` here.
- **Leaving:** a page that would lose something the user did, or cut it short, asks through `DesktopNavigation.askBeforeLeaving`. The question then comes before another page or camera is shown and before the app quits or its window closes. Closing the window (`DesktopShell._onCloseRequest`) leaves the app in the Dock and disconnects from the camera, as quitting does; a click in the Dock opens the window as it was left, and it connects as after a new launch. While it is closed no frame is drawn, so nothing may wait for one. What quitting does to the connection goes in `ConnectionRoot._onExitRequested`, after `mayQuit`, never in an exit listener of its own: Flutter runs all of them even when the user cancelled.
- **Keys** for a page go through `DesktopShortcuts`, which never fires while the user types in a field. What the whole app does belongs in the menu bar (`DesktopMenuBar`).
- **Window:** the app draws the title bar. The top 52 points of every page drag the window (`WindowDragArea`), and its left end holds the window buttons. Windows are at least 960 x 640; from 1040 down (`isNarrowDesktop`) the sidebar is a rail, and in a wider one when the user collapsed it (`DesktopSidebarMode`, which what is on the sidebar asks instead). Every page has to work at 960 x 640, in every theme and in the longest translation.
- **Tests** run as on a Mac with `variant: onMac` and open the window with `TestApp.pumpDesktop`. The runner's own part (`app/macos/Runner`: window buttons, dragging, full screen) shows only in a VM.

## Saved data

People have GR Photo's data on their phones, and an update must load all of it: `cameras.json`, `settings.json`, `looks.json` with the photos in `looks/`, `downloads.json`, `location-history/`, the debug log, the caches and what the native code stores. File names and places, JSON keys and the names of enum values written to disk are part of the format, so renaming one in the code must not rename it on disk.

A change to a stored format needs a reader for the old one, for as long as phones may still have it, and a test in `app/test/storage` that loads a file as the released version wrote it. Don't change the expected files there to make a test pass.

## Camera layer

- UI code never talks to a camera. The app's features call `package:gr_camera/gr_camera.dart`, and nothing in `app/lib` imports `gr_protocol`, `universal_ble`, `gr_camera/src/` or the native Wi-Fi channel.
- Only `app/lib/src/demo` may use `gr_fake_camera`, to build the demo environment.
- New camera behaviour (a route, a characteristic, a retry, a timing rule) goes into `gr_camera` or `gr_protocol`, with an API the UI calls. If the UI needs something the layer does not offer, add it to the layer.
- Behaviour that differs by camera model or firmware version is decided in one place: the minimum-firmware table in `packages/gr_camera/lib/src/camera_features.dart`, which lists, for each `CameraFeature`, the oldest firmware of each model that has it (`0.00` for any version; a model left out never has it). Code asks `CameraBody.supports(CameraFeature.…)` instead of comparing models, families or versions; when new behaviour depends on them, add a feature there with the evidence for its rows. `GrModel` (`packages/gr_protocol/lib/src/ble/model.dart`) is the only code that tells models apart: `fromCode` for the advertised model code, `fromModelString` for the Camera Information model name and `/v1/props` `model`. The app reads the camera's model and firmware from `CameraSession.body`, which fills whatever a link did not read from the saved camera passed to `connectBluetooth` (`SavedCamera.body`), so the UI and the camera layer judge the same camera. Adapting to the characteristics a camera exposes (`GrBleClient.isPresent`) is protocol code, not a feature gate.
- `tool/check_boundary.sh` enforces these import rules.

## Log every exchange with the camera

Many routes and characteristics were reverse-engineered, so what the camera actually sends is the evidence. Log more rather than less.

- Every exchange with a camera, or with the phone's Bluetooth and Wi-Fi stack on behalf of one, goes to the `TraceSink` as a `TraceEvent`: what was sent and what came back, in full.
  - BLE: scans and every advertisement, connects, discovery, every read, write, subscription and notification with UUIDs and bytes, disconnects and errors.
  - HTTP: method, URL, headers and full body of every request; status, headers and full body of every JSON or text response; content type, length and headers of binary responses; timing and errors.
  - WebSocket: every message in both directions, open, close and errors.
  - Live view: request, response headers, and each frame's number, size and dimensions.
  - Wi-Fi: every platform call with its arguments and result, every native event, and the native code's log lines.
  - Session and UI-level camera decisions (why a retry happened, why a setting was locked) as `session` events.
- New code that talks to the camera adds its tracing in the same change. Never use `print` or `debugPrint` for camera traffic.
- Other diagnostic output uses `print`/`debugPrint` in Dart, or the plugin's `log` in Kotlin and Swift: all of it goes to the debug log and only while "Enable debug logging" is on. Don't add a second logging path.
- Debug logging is on by default in the `dev` build and off in `prod`, where Settings can turn it on and export the log. The log holds the camera's Wi-Fi passphrase; that is intended for diagnosis.

## Code you touch

Leave code you change better than you found it, and limit the cleanup to that code: don't refactor whole files or unrelated parts of the codebase. Where a change touches a function or block, flatten its nesting where you can, using early returns and guards and reordering conditions so the common path reads straight down, and simplify what's there. Some nesting is unavoidable; keep it when flattening would make the code harder to follow. Rename variables, properties and functions in that code whose names no longer match what they hold or do, or could say it more precisely.

## Comments

Prefer names, types and structure to a comment. Write one for what the code can't say: a reason, an invariant, a rule about order or timing, a quirk of a platform or camera, a unit, or what a port or public API promises beyond its signature.

- Facts about the camera and its protocol keep their evidence tag and their `research/` citation (see Tests).
- Don't restate a name or signature, narrate steps, tell what changed or how the code used to be, or address the reader.
- One or two sentences are usually enough. Longer reasoning belongs in `research/` or `docs/`, with a citation in the code.
- In `packages/`, the `public_member_api_docs` lint requires a doc comment on every public member; it is off in `app`. Where the lint asks for one and the name already says nearly everything, keep it to one short sentence that adds what it can, such as the unit or what null means.
- Update or remove a comment in the change that makes it wrong.

## iOS and Android

GR Photo ships on iOS and Android, and every change has to work on both. A fix or feature aimed at one platform must not break or degrade the other, and shared Dart code must suit both platforms' native paths: for example, Android joins the camera network with a `WifiNetworkSpecifier` request and iOS with an `NEHotspotConfiguration`, and they differ in approval prompts, timing and errors. Keep platform differences inside the platform adapters and native code in `gr_camera`, behind one API for the UI. When one platform can't do what the other does, give it the closest equivalent and say why in the code and in `research/`. Before finishing, check what the change does on the other platform; test it on both where you can, and say in your summary which platforms you verified and which you couldn't.

## Checks

Run `tool/check.sh` before considering any change done. It runs the formatter, the analyzer with `very_good_analysis` on every package and on `tool/` (infos are fatal), the camera layer boundary check, the app's layer check (`tool/check_layers.dart`), the translated-text and translations checks and every test suite. The Android, iOS and macOS builds run `tool/check.sh --static` and refuse to build when it fails.

- Every check must pass, whether or not a finding looks important, including failures in code you didn't change: fix them rather than leaving them for later. Fix the code, not the check.
- Do not disable a lint, add `// ignore`, relax `analysis_options.yaml`, add a baseline, skip a test or bypass the build gate to get past a finding. Needing an escape hatch usually means you are taking a shortcut, and avoiding that shortcut is the point of this rule. An escape hatch is a last resort, only when a finding truly cannot be fixed (for example a false positive or a third-party API you cannot change). It must be as narrow as possible (one line, one rule, never a whole file) and carry a comment saying why the rule doesn't fit there.
- Kotlin and Swift warnings are errors too.

## Review

Once per request, when the work is finished and before you push it, have one read-only subagent check the change against this file. Skip this for changes to documentation only.

- It looks only at the code the change adds or modifies, and reports only clear violations of high or critical severity, without nits. Tell it that finding nothing is fine.
- Fix the findings that are genuine, then run the affected checks again. Don't start a second review for the same request.

## Virtual camera

The virtual camera is a simulated GR III or GR IV that runs as its own program on the computer, so the app can be tested on an emulator or simulator without a camera and a test can act as the person holding it. The app reaches it over the network: Bluetooth and joining the Wi-Fi go through a WebSocket link, and the camera's HTTP API is served as it is.

- Run it with `cd packages/gr_fake_camera && dart run gr_fake_camera:virtual_camera` (`--help` lists the options: model, firmware, already paired, switched off, a Mac's pairing setting left on, ports). It prints the `flutter run` command for each kind of device; the app needs `--dart-define=GR_VIRTUAL_CAMERA=ws://10.0.2.2:8090` on an Android emulator and `ws://127.0.0.1:8090` on an iOS simulator. Start it before the app, which stops at its launch screen without it; the app links again by itself when the program restarts, but a restarted camera has forgotten its pairing unless it is given `--bonded`. Another `--serial` is another camera, so one phone can have several. The app keeps its data apart from real and demo cameras. Several agents run it at once, so give each its own ports; `0` picks a free one.
- Act on the camera with `curl http://127.0.0.1:8092/state` and `curl -d '{"on":false}' http://127.0.0.1:8092/actions/range`. The actions are power, Wi-Fi, range, dropped Bluetooth, pairing, new and deleted pictures, battery, orientation, mode dial, the phone's own Bluetooth, a computer's other connections and a Mac's pairing setting (`virtual_camera_control.dart`). An action with nothing to do answers `"accepted":false`. The GR II emulator's control API has the same shape, and the same name for an action both have.
- `tool/virtual_camera_test.sh <device id>` starts a virtual camera, runs `app/integration_test/virtual_camera_test.dart` on an emulator or simulator and stops the camera. `tool/virtual_camera_test.sh macos` runs it on the macOS dev build in a Tart VM, and with `--release` on the release build. The Mac has its own test, `desktop_virtual_camera_test.dart`, made of one function per step; a page that changes what a step does changes the step. Run it when a change touches pairing, connecting, reconnecting or downloading.
- To the app on a Mac the program also plays the Bluetooth setting that pairing there needs (`research/macos-desktop.md` §3): the administrator prompt answers itself after 2 s and Bluetooth restarts for 2 s, twice for each pairing. `curl -d '{"do":"decline"}' http://127.0.0.1:8092/actions/pairing-setting` makes the user cancel every prompt from then on; `in-use` has another copy of the app hold the setting; `not-in-effect`, `bluetooth-stays-off` and `not-restored` make the later steps fail, and `allow` goes back to normal. While a pairing holds the setting (`"pairingSetting":"held"` in `/state`), `expire` runs out its time limit and `kill` ends the root process, which leaves it on (`left-on`). For an app that was killed while pairing, `kill`, then end the app and start it again, or start the program with `--setting-left-on`. The setting and the app's note of it outlive the app, not the program.
- Another machine, such as a phone, needs `--bind 0.0.0.0` and this computer's address; a Tart VM needs only `--bind 192.168.64.1`, the address `tool/macos_vm.sh start` prints. The control API stays on loopback unless `--control-bind` says otherwise.
- It is an approximation: it proves the app matches our idea of the camera, not the camera. It doesn't cover the native Bluetooth and Wi-Fi code, the root process that changes a Mac's pairing setting, the phone's own pairing and Wi-Fi prompts, or real radio timing; those still need a real camera, and the summary of a change says so. When a real camera turns out to behave differently, or a bug gets past it, make `gr_fake_camera` do what the camera does in the same change and record the finding in `research/`. Keep it simple: add realism that catches bugs we could plausibly have, not every detail of the camera.
- Store builds contain none of it: `main.dart` picks it with a compile-time constant, so a build without the define drops the code.

## Standalone GR II emulator

- Run `cd packages/gr2_emulator && dart run gr2_emulator --port 8080 --control-port 8081`. An app built with `--dart-define=GR_DIRECT_HTTP=http://<host>:<port>` takes every Wi-Fi join as done and talks to that address. Android emulators reach `http://10.0.2.2:8080`; iOS simulators and the host use `http://127.0.0.1:8080`. No Wi-Fi radio or DHCP server is created.
- The camera listener follows simulated power, Wi-Fi and station association. When the access point stops, the listener and every client connection close at once, even while a movie records or a sequence runs, and the listener opens again once the access point is back and the web service is running (in an idle camera that is after a phone joins again). The separate control port remains up, on loopback by default: `GET /state`; `POST /actions/power-on`, `/actions/power-off`, `/actions/wifi` with `{"on":true}`, and other physical controls documented in [research/protocol/gr2-emulator.md](research/protocol/gr2-emulator.md). `--control-bind` must be explicit to expose those unauthenticated controls.
- Fake images: `--pictures N` generates N pictures (JPEG, DNG, RAW+JPEG pairs and movies, each showing its own file name, a movie in its preview image). `--dcim /path/to/DCIM` serves a DCF tree read-only: a GR II's own files as the camera would, and any other JPEG, DNG or MOV with the fallbacks in [research/protocol/gr2-emulator.md](research/protocol/gr2-emulator.md), printing one line per file that needed one. Captures, the shutter and the `add-picture` control action add pictures in memory. Never commit imported photos, identifiers or captured private traffic.
- `--config file.json` sets named `camera`, `httpd`, `media` and `webApi` policies. Unknown keys fail rather than being ignored. `--strict-host` admits only the camera's Host prefix; otherwise loopback/Android addresses work. A LAN phone needs `--bind 0.0.0.0` (or the host's LAN address) and either an `httpd.acceptedHosts` list that names the host address or `null` to turn host-name matching off; a configured list replaces the defaults, so keep `192.168.0.1`, `127.0.0.1`, `[::1]`, `localhost` and `10.0.2.2` in it as needed.
- Use the raw-socket emulator tests, not Dart `HttpServer`, to verify firmware wire quirks. `tool/check.sh` includes this package, and its tests need no external tools. Firmware/decompiler dumps and the local Unicorn oracle remain in `../gr`; only independently authored code and synthetic protocol fixtures belong here. Preserve proven firmware defects on the wire; label fake-camera behaviour the firmware doesn't settle as `\[design\]`. Keep app, `gr_camera`, `gr_protocol` and `gr_fake_camera` independent of this package.

## Builds

- Flavors: `dev` (application ID `io.jeph.grphoto.dev`, "GR Photo Dev") and `prod` (`io.jeph.grphoto`, "GR Photo"). `flutter run` and `flutter build` without `--flavor` build `dev`.
- macOS: `app/macos` builds the app with its desktop layout. Every release has it as a notarized disk image. `flutter build macos --debug` makes the unoptimised dev build and `flutter build macos --release --flavor prod` the optimised one, in `app/build/macos/Build/Products`; both run the static checks first and are signed ad hoc, for this computer and VMs only; `tool/sign_macos_app.sh` signs a release with the Developer ID certificate and the hardened runtime, and `tool/notarize_macos_dmg.sh` has Apple notarize it. It pairs with a camera, joins its Wi-Fi, downloads to a folder in Pictures and has every page of the phone's app in its own layout; it has no location and no geotagging. Pairing, Wi-Fi and the Library have run with a real camera on a real Mac, the rest only against the virtual camera, and a GR II only against its emulator: `research/macos-desktop.md` §7 lists what has been seen and what is left. Correct the notes there with what it shows.
- Demo mode: `--dart-define=GR_DEMO=true` runs against the simulated camera.
- Releases: every push to `main` runs `.github/workflows/release.yml`, which releases that commit as version 0.0.N, one more than the last: a signed APK on the GitHub releases page, an app bundle on Google Play's internal testing track and on the track named by the `PLAY_TRACK` variable (`production`), and an iOS build on TestFlight, which the workflow also submits for TestFlight's beta review and for App Review, released on the App Store as soon as Apple approves it; a version still in review is taken out of review and replaced (`tool/app_store/submit.py`, see `README.md`). The Mac app is a notarized disk image on the GitHub releases page, there a second time as `gr-photo.dmg` for the website's download badge, with the signed `appcast.xml` from which installed Mac apps update themselves (`tool/macos_appcast.sh`; `research/macos-desktop.md` §6), and the Homebrew cask `jeph/tap/gr-photo` is pointed at it (`tool/update_homebrew_cask.sh`). The key that signs the appcast can't be replaced: installed apps accept only updates signed with it. Promoting `dev` to `main` therefore publishes to users and testers. Each release's What's New is in `tool/app_store/whats_new/0.0.N/<locale>.txt`, in all 21 languages, and the workflow stops before building when one is missing: a change users notice adds to the next version's What's New, in every language, in the same change (N is one more than the latest `v0.0.*` tag). The signing keys are in the `release`, `play`, `testflight` and `homebrew` GitHub environments, which only `main` can use; never print them, copy them into the repository or widen those environments. Google Play signs the app for users with the same release key as the GitHub APK; the `play` environment holds only the Play upload key, and the upload signs in to Google Cloud through Workload Identity Federation, so no Google credential is stored. Each release first runs `tool/check_security.sh`: `zizmor --pedantic`, `actionlint`, `shellcheck`, a search for secrets in the whole history and one for known vulnerabilities in the locked packages. A finding stops the release, so run it before pushing a change to a workflow, a script or a lockfile, and before `dev` is promoted. Format scripts in `tool/` with `shfmt -i 2`.
- TestFlight from a Mac: `tool/testflight.sh` builds the `prod` iOS app and uploads it to App Store Connect outside a release (see `README.md`). Uploading publishes a build to the user's testers, so run it only when the user asks.
- Store screenshots: `tool/store_screenshots/run.sh <device>=<id> ... [locale ...]` walks the `dev` app through its screens on an iPhone, an iPad and an open iPhone Duo simulator (`iphone=`, `ipad=`, `duo=`) and on an Android emulator (`android=emulator-<port>`, the worktree's own, with a Google APIs system image without Google Play so `adb root` can set its language and clock), in the dark theme, in each language asked for and against a simulated camera with a full card (`app/integration_test/store_screens_test.dart`), and `tool/store_screenshots/compose.py` lays the screens out under their captions (`captions/<locale>.json`, one file per language like the ARB files) at the sizes the App Store and Google Play take, and makes each language's images for the top of the App Store's product page and for its search results and Google Play's feature graphic from the same screens, and Google Play's 512 px app icon from `app/icon/icon.svg`. Both write to `build/store-screenshots`. Xcode has no command that opens an iPhone Duo simulator, so `run.sh` waits for Open to be pressed in Device Hub before each language's walk. A changed caption is changed in every language. The photos on the card are Unsplash photos listed in `photos.json`, fetched when the script runs: they aren't in the repository or in the app.
- Website: `site/` is GR Photo's landing page, an Astro site built for Vercel as Pipkin's is (`cd site && pnpm install && pnpm dev`; `pnpm build` writes `site/dist`). It has a page in each of the app's languages (English at `/`, the others at `/<language tag>/`; the English page sends a visitor who hasn't picked a language to the one their browser asks for) and the app's themes, Auto by default, picked from the theme menu in its header and kept in the browser. The app's screens on it are real screenshots, each taken in every theme: `tool/store_screenshots/run.sh --site iphone=<udid> [locale ...]` walks the app as for the store screenshots and writes the screens the site shows to `site/public/screens/<locale>/<theme>/`; retake them when one of those screens changes. `site/public/licenses.txt` lists what the site serves that isn't GR Photo's own (the Inter font, the Unsplash photos of `tool/store_screenshots/photos.json`, Apple's App Store badges and Google Play badges); keep it up to date with them.
- Vercel: the `gr-photo` project in the `slow-poke` team is linked to `jeph/gr-photo`, with Root Directory `site`, Node.js 24 and files outside the root included (the build reads the app's ARB files). `main` is the production branch for `grphoto.jeph.io`; `dev.grphoto.jeph.io` tracks `dev`. `site/vercel.json` enables Git deployments only for `dev` and `main`. `SITE_URL=https://grphoto.jeph.io` in Production and Preview keeps canonical URLs and the sitemap on the production domain. Promoting the website follows the existing app release approval: pushing to `main` still releases the mobile apps; website-only pushes are not exempt. DNS is managed separately in Cloudflare.
- Run Vercel CLI commands from the repository root, not from `site/`, because the project already sets Root Directory to `site`. The project's Install Command is `corepack pnpm install --frozen-lockfile` and Build Command is `corepack pnpm run build`, so both use the pnpm version pinned in `site/package.json` rather than Vercel's default.

## Testing on devices

Most of GR Photo needs a real camera, but demo mode (`--dart-define=GR_DEMO=true`) runs the whole app against the simulated camera on an Android emulator. Several agents work at once, so each worktree gets its own emulator, and agents never share one: installs, app data and taps from one agent would otherwise overwrite or interrupt another's test. Don't install on, drive or shut down an emulator that another worktree or project is using.

Before testing, create an emulator for the worktree, named after its branch, with the Pixel 9 hardware profile and a system image under `~/Library/Android/sdk/system-images`, for example `echo no | avdmanager create avd -n gr-photo-<branch> -d pixel_9 -k "system-images;android-36;google_apis_playstore;arm64-v8a"` (the `echo no` answers its custom hardware profile prompt). Boot it on a free even port with `emulator -avd gr-photo-<branch> -port <port> -memory 4096`, and pass `-s emulator-<port>` to every `adb` command and `-d emulator-<port>` to `flutter` so it can't reach another agent's emulator or the phone. When you remove the worktree, shut the emulator down with `adb -s emulator-<port> emu kill` and delete it with `avdmanager delete avd -n gr-photo-<branch>`.

Run macOS builds in a throwaway Tart VM, not on the user's Mac: `tool/macos_vm.sh` starts one from Cirrus Labs' macOS image, installs and opens an app in it, takes screenshots and deletes it. Name the VM after the branch, always delete it, and leave other VMs and the base image alone; macOS runs two macOS VMs at most, so wait when two are running. A VM has no Bluetooth or Wi-Fi.

The user's phone is sometimes reachable over `adb`, and it's the only way to test with the user's camera, but it's their own phone, not a test device. Ask the user before you install a build on it, run commands on it (pulling a log included) or test on it, and do only what they agreed to. Install the `dev` build (`io.jeph.grphoto.dev`) unless the user asks for `prod`. Never change settings on the phone, whether in Android, GR Photo or any other app, without asking first.

## Tests

- Behaviour changes come with tests against the simulated camera. Extend `gr_fake_camera` when the real camera does something it cannot yet simulate.
- Break the change on purpose and confirm a test fails before trusting it.
- Hardware findings (what a GR IV did on a given date and firmware) go into `research/`, marked as observed; guesses are marked as inferred.
- In doc comments, protocol facts that are not established carry an evidence tag with escaped brackets, `\[inferred\]`, `\[unknown\]` or `\[design\]` (our choice, not the camera's), so `comment_references` does not read them as code references. Do not state a meaning `research/` or the code does not support.

## Text the user sees

GR Photo is set up for translation, so every text the app itself shows comes from the localized messages in `app/lib/l10n/app_en.arb`: labels, buttons, errors, notices, dialogs and toasts alike. Read them through `context.l10n` (the generated `AppLocalizations`). Text from the camera, such as its name, file names and setting values, is shown as the camera sends it. The camera layer reports failures as typed values, never as English sentences; the app turns each into a message. Give every message an `@` description, and describe each placeholder. Format numbers, sizes, times and dates with the locale (`intl`'s `NumberFormat` and `DateFormat`), not fixed patterns or English suffixes.

`tool/check_strings.dart` fails when a string literal with words in it goes straight to a widget that shows text (`Text('…')`, `title: '…'`, `tooltip: '…'` and similar) in `app/lib`. It matches common shapes, so passing it doesn't prove a screen is translated. A literal that truly must not be translated, such as the GR Photo brand name, carries `// not-translated: <why>` on the same line; like any escape hatch, it is a last resort.

GR Photo is translated into the 21 languages of the camera's own menus (`research/camera-menu-languages.md`), one `app/lib/l10n/app_<locale>.arb` each, listed in `app/l10n.yaml`. It follows the phone's language, falls back to English when the phone's is none of them, and lets the user choose one in Settings.

Everything a user reads is kept in all 21 languages. A change to text the app shows, to text iOS shows on its behalf or to the README is made in every language in the same change, never in English alone with the translations left for later.

- A new or changed message is translated into every language in the same change; `tool/check_translations.dart` fails when a translation lacks a message or doesn't keep its placeholders, plural and select cases, `<b>` tags and line breaks. Translations hold the texts only: descriptions stay in `app_en.arb`. After editing an ARB file, run `flutter pub get` in `app` to regenerate `AppLocalizations`.
- Word camera things as the camera does in each language: menu entries, Image Control names and their values come from the camera's firmware, which `research/tools/menu_strings.py` prints for every language. Write everything else the way the phone's own system text reads in that language, and build sentences so a name the user typed (`{cameraName}`) needs no case ending.
- A message that names the device GR Photo runs on ("your phone") is a `select` over a `device` placeholder, with a whole text for each case: `{device, select, mac{… your Mac …} other{… your phone …}}`. The app passes `thisDevice` (`shared/window/desktop_layout.dart`). Use it as well where the two differ in more than the name, such as "click" and "tap", and give a text that only one of them shows a message of its own.
- The Mac's menu bar uses the words macOS uses for the same commands in that language.
- Texts that iOS shows on GR Photo's behalf, the permission explanations in `app/ios/Runner/Info.plist`, are translated in `app/ios/Runner/InfoPlist.xcstrings`.
- `README.md` is translated in `docs/readme/README.<locale>.md`, one file per language (`README.zh-Hant.md` for `zh_Hant`). A change to `README.md` is made in every translation in the same change, the Development section included, so each stays a complete translation with the same sections, lists, tables, code blocks and links. Name the app's screens, buttons and settings as that language's ARB file does and camera menu entries as the camera does. Relative links are rewritten for where the file is (`../../LICENSE`, `../screenshots/…`), and the Contents list uses the anchors of the translated headings. Every README, the English one included, opens with the same list of languages in the order of `app/l10n.yaml`; a new language gets a file and an entry in each list.
- The website's text is in `site/src/i18n/messages/<locale>.json`, one file per language like the ARB files, worded by the same rules; the words the app already has (theme names, Theme, Language, Privacy policy, Licenses, each language's own name) come from the ARB files instead. The site's build fails when a language lacks a message. Its screenshots are taken in each language too.
- Capitals for a label go through `AppLocalizations.upperCase`, not `toUpperCase`, which is wrong for Turkish and Greek.
- The privacy policy (`app/assets/privacy.md`) is in English only.

## Privacy policy

`app/assets/privacy.md` is GR Photo's privacy policy, which Settings › About shows. App stores require it to be accurate, so when you add a feature or change behaviour, check whether the policy still describes what GR Photo does. Update it when a change affects what data GR Photo stores, where it stores it, or what it sends off the phone and to whom, or when GR Photo asks for a new permission or uses one for something new. Examples are a new network request other than to the camera, a new kind of file kept on the phone, a new export or share, or telemetry. When you update the policy, change the date at its top in the same commit.

## Third-party licenses

Before adding a dependency, whether a Dart or Flutter package in a `pubspec.yaml`, a Gradle dependency, or a Swift package, check its license. Don't add copyleft code (GPL, LGPL, AGPL) without asking first, since it would change how GR Photo can be distributed.

When you copy or adapt code, icons or other assets from another project, keep a header in the copied file naming the source, version and license.

The app has to show the license of everything third-party that it ships, in Settings › About › Licenses. Flutter adds the licenses of Dart and Flutter packages itself. Anything else it ships, such as fonts, photos, copied assets, or native libraries from Gradle or Swift packages, needs its license file in `app/assets/` and an entry in the list in `app/lib/src/settings/presentation/bundled_licenses.dart`, as the Inter and JetBrains Mono fonts and the sample photos (`app/assets/photo-credits.txt`) have. A photo or video added to `app/assets/` gets its credit in that file in the same change.
