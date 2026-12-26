# GR II: firmware package, overview, and what GR Photo would need

Scope: the Ricoh GR II (2015), which has Wi-Fi and NFC and no Bluetooth. This file covers the firmware package and how it was opened, an overview of what the camera does, and what GR Photo would need to support one. The detail is in these files:

| File | Content |
|---|---|
| [GR II connection](gr2-connection.md) | the access point and its default name and passphrase, DHCP, when Wi-Fi is on, auto power off, NFC |
| [GR II HTTP API](gr2-http-api.md) | the web server, every route, parameter, precondition and answer, the change WebSocket, live view |
| [GR II console](gr2-console.md) | the `/_gr` routes GR Remote is built on: property reads and writes, the allowed commands, the tables of property and value names |
| [GR II clients](gr2-clients.md) | what GR Remote, Image Sync and GR WORLD send a GR II and require of it |
| [GR II emulator](gr2-emulator.md) | standalone emulator, configuration, fidelity limits and observed verification |

Sources are the official firmware 3.00 package (`rg2_v003.frm`, [camera models §2](../camera-models.md#2-official-firmware-packages-and-byte-identity)), decrypted on 2026-11-16 and decompiled on 2026-11-19, Ricoh's GR Remote 1.2.1, Image Sync 2.1.32 and GR WORLD 2.0.0, Ricoh's manuals, and GR Photo's own code. No GR II was contacted; its behavior here comes from firmware analysis. The GR IV comparison also cites an existing hardware observation.

Labels: **[found]** = read from the firmware's code, strings and data tables; **[inferred]** = reasoned from them; **[unknown]** = not settled statically. Addresses are file offsets in the decrypted `b01firm8.bin` unless they start `0xa0`, which are load addresses (file offset + `0xa0020200`).

## 1. Summary

- The GR II firmware package is a "UNITY FILE" container whose data blocks are encrypted (§2). How they are decrypted is deliberately not recorded in this repository. The main image is big-endian ARM and Thumb code, and Ghidra decompiles it (§2.3).
- "Pairing" with a GR II is joining its Wi-Fi network. The camera is a WPA2 access point at `192.168.0.1` whose default name is `RICOH_` plus the last three bytes of its MAC address and whose default passphrase is the last four bytes, both in hex. Wi-Fi is off after an ordinary power-on, so the user normally turns it on at the camera; nothing a phone sends can turn it on once it is off, except an NFC write that Image Sync makes on Android. A connected client can only end or restart it (a Wi-Fi settings write that changes a stored value restarts it; resending the current settings, or a clock, position or comment write, does not; the console's `reset network` restarts it when the name or passphrase had been changed), and the console's `restart` asks for Wi-Fi again at the next boot ([connection §3.2](gr2-connection.md#32-what-turns-it-on)).
- The GR II serves the same family of API as the GR III and GR IV: plain HTTP on port 80, `/v1/...` routes, `errCode` in every JSON answer, and a change WebSocket. Its route table has 52 entries ([HTTP API §4](gr2-http-api.md#4-routes)). Photo listing, photo info, the three image sizes, `/v1/props`, `/v1/ping`, live view and `PUT /v1/params/camera` are the routes GR Photo already sends.
- Client details to account for: the server wants one connection per request and has six slots, the JSON is written in its own spellings, `storages` advertises both the card and internal memory but photo lists cover only the active medium, and `/v1/props` is malformed when the passphrase is 63 characters long (§3, §7). JSON errors come under `200 OK`, but that is not unique to the GR II: it is also observed on a GR IV HDF (§4).
- It differs where GR Photo depends on Bluetooth or on GR III/IV-only routes: there is no BLE at all, focus is `POST /v1/lens/focus/lock` instead of `/v1/lens/focus`, the `storage` change names no file, and there is no `/imgctrl`, no `/v1/transfers`, no `PUT /v1/params/lens` and no firmware-update route (§4).
- Ricoh has three clients for it. GR Remote, a web page, is the full remote. Image Sync browses, transfers and shoots. GR WORLD imports pictures only (§5).
- GR Photo has no way to add or connect a camera without Bluetooth, so GR II support is a new connection path, not a feature gate (§6, §7).

## 2. Firmware package

**[found]**, by decrypting `rg2_v003.frm` (14,033,920 bytes, SHA-256 `3643850f…838331`).

### 2.1 Container

| Offset | Content |
|---|---|
| `0x00` | `UNITY FILE V1.10 / RICOH COMPANY` |
| `0x20` | uint32 total size, uint32 entry count (big-endian, as every field) |
| `0x40 + 0x40·i` | entry `i`: uint32 start block, uint32 size in bytes, 16-byte name, then fields not decoded |
| `0x800` | first entry's data; blocks are `0x200` bytes |

The package holds two entries. `b01firm6` (block 4, 7,896,704 bytes) is data. `rg2_v001up` (block `0x3c44`, 6,134,784 bytes) is itself a UNITY FILE, stored as is, with one data entry `b01firm8` (block 4, 6,132,308 bytes).

### 2.2 Contents

- Both data entries start with a `0x200`-byte header whose text has bit 7 set on every byte (`R_RG2_REFLECTOR`, `RC2015`, `R_RG2_UPDATED!!!` after clearing it). At `0x10` each has four version bytes: `01 00 03 00` in `b01firm8`, `02 00 03 00` in `b01firm6`. Both have the BCD date `2016 06 28` at `0x18`.
- `b01firm8` (SHA-256 `13fa830b…20de95`) is the main firmware: a table at `0x20` of 16 module rows of five big-endian words (payload-relative offset, add `0x200` for the offset in `b01firm8.bin`; load address; size; address and size of the module's zero-initialized data, which the file does not hold, **[inferred]** from how the oracle and the Ghidra setup use them; 15 rows load at `0xa0020400` plus their offset, between `0xa0020400` and `0xa05f5400`, one at `0x400`), followed by a row holding `0xa0020400`, the payload length `0x5d9054` and the file length `0x5d9254`; then big-endian ARM and Thumb code loaded at `0xa0020400` for file offset `0x200`. It holds about 60,000 strings, among them build paths (`…/KB567.ReleaseBuild/workspace/source/domain/…`), an SQLite build, the web server's sources `WebAPIRouter.c`, `ControlMedia.c`, `ControlCamera.c`, `WebJSON.c`, `WebOut.c`, `HTTPdTransferIF.c`, and the firmware's own tables of property and message names (`PROPID_…`, `MSGID_…`).
- `b01firm6` (SHA-256 `9e0d291f…96abf8`) is the resource image: bitmaps, and a file table at `0x786000` with, among others, the settings file `A:/fix/Sys_F.bin` and `A:/cpu1/cp1.bin`, the module of the second processor. That module is loaded at `0xbfe00000` and holds the wireless driver (a Marvell micro-AP driver) and the TCP/IP stack with its DHCP server. The main image calls it through an export table. The menu text of the GR II has not been located.

### 2.3 Decompiling

Ghidra 12 reads the main image as raw `ARM:BE:32:v5t` at base `0xa0020400`, given the image without its `0x200`-byte header. A seeding script creates functions at every ARM `stmdb sp!, {…, lr}` and at every odd pointer in the image that points at a Thumb `push {…, lr}`, after which auto-analysis finds the rest. The route table, the name tables and the strings then give most functions of the web server a meaning. The local workspace has the script (`work/ghidra/scripts/SeedGr2.java`), the project (`work/ghidra/proj/rtos_gr2_v300`) and the decompiler output the three detail files cite (`work/gr2/`).

REA's raw-binary loader takes `arm` with no byte order, which is why the image was opened in Ghidra directly.

## 3. What the camera does, in short

Each point is established in the file it links to.

- **Network.** WPA2-PSK with AES on 2.4 GHz by default (the public `/_gr` console can store another security setting, as can the shell's generic `pset` in development mode), `192.168.0.1/24`, DHCP for eight clients, no DNS, TCP port 80 only ([connection §2](gr2-connection.md#2-access-point)).
- **Wi-Fi on and off.** Off after an ordinary power-on; a power-on with Playback held, the wake from auto power off and the boot after the console's `restart` are exceptions. On by the Effect button, the menu, holding Playback while switching on, or Image Sync's NFC write. Nothing switches it off for an idle client, but auto power off can run while no phone is associated, subject to its setting and the camera's busy and lock conditions ([connection §3](gr2-connection.md#3-when-wi-fi-is-on)).
- **Server.** Six connection slots, one request handler at a time, one connection per request. Routed JSON, image and movie answers say `Server: server` and `Connection: close`; the live view stream's header has no `Connection` line, and the WebSocket `101` says `Connection: Upgrade` ([HTTP API §2](gr2-http-api.md#2-the-server)).
- **Errors.** `200 OK` with `errCode` 400, 406 or 412 in the JSON; an HTML 404 page for an unknown path or a missing picture ([HTTP API §3](gr2-http-api.md#3-requests-and-answers)).
- **State.** `/v1/props` has 44 members in a fixed order: `model` is `GR II`, `firmwareVersion` reads `03.00` **[inferred]** ([HTTP API §5.1](gr2-http-api.md#51-constants)), `battery` is 0, 30, 60 or 100, and `storages` has `sd1` and `in` ([HTTP API §5](gr2-http-api.md#5-reading-state-props-variables-status-params-constants)).
- **Pictures.** Lists by folder and file number with `after` and `limit`; `full`, `view` and `thumb`; no thumbnail for a DNG or a movie; `Range` only on plain file paths ([HTTP API §6](gr2-http-api.md#6-photos)).
- **Shooting.** `POST /v1/camera/shoot` for single frames, `/shoot/start` and `/shoot/finish` for movies, bulb and bursts, `POST /v1/lens/focus/lock` and `/unlock`. Each handler posts a message to the capture side and answers without waiting for its outcome; the answer is the fixed OK line (untimed `shoot/start`, `unlock`) or the focus and capture flags as they stand. Nothing orders the answer against the capture task. Focus/lock-triggered change lines are **[inferred]** and sample state at web-job time, not an immutable completion result (see Changes below). A timed `shoot/start` (`ms`) is the exception to asynchronous answering: it posts the start, sleeps, posts the stop and only then answers ([HTTP API §8](gr2-http-api.md#8-shooting-focus-and-live-view), [§8.3](gr2-http-api.md#83-post-v1camerashootstart-and-finish)).
- **Live view.** A stream of JPEG frames with `--boundarydonotcross` between them. `maxfps` defaults to 30, with a conditional, history-dependent throttle rather than a guaranteed 30-fps ceiling; actual sensor cadence is **[unknown]** ([HTTP API §8.5](gr2-http-api.md#85-get-v1liveview-and-v1display)).
- **Changes.** Fixed lines for `storage`, `battery`, `camera`, `orientation` and `echo`, plus an optional heartbeat. A watcher with its own 2-second wait samples `camera`, `orientation` and `battery` and queues their messages and the heartbeat whatever the web API is doing; the camera queues `storage` when a started still write completes, including failure (and **[inferred]** `camera` when the focus result or lock changes), without waiting for that poll. Neither `storage` nor `captured=true` proves a new file was saved; `/v1/photos/latest/info` can still name the preceding picture, or find none. Every line is published by the web API task, so it can wait behind a handler that holds it, such as a timed `shoot/start`. Publication does not guarantee a distinct delivered frame per transition. `POST /v1/ping` publishes `echo` in its own handler, before its answer ([HTTP API §10](gr2-http-api.md#10-change-notifications-get-v1changes)).
- **Power.** `POST /v1/device/finish` switches the camera off ([HTTP API §11.4](gr2-http-api.md#114-post-v1devicefinish)).
- **Console.** `/_gr` runs the camera's own console commands (button presses, property reads and writes, `shutdown`, `restart`) for anyone on its network. GR Remote is built on it, and it is the only way to set what `/v1` cannot, the self-timer and the drive mode among them ([HTTP API §9](gr2-http-api.md#9-the-_gr-console-routes)).

## 4. Compared with the GR III and GR IV API

| GR Photo does | On a GR IV | On a GR II, firmware 3.00 |
|---|---|---|
| Find, pair, wake and reconnect | Bluetooth | no Bluetooth; the user turns the camera and its Wi-Fi on |
| Learn the Wi-Fi name and passphrase | Bluetooth read | the user reads them on the camera, or they are the defaults derived from its MAC address; afterwards `/v1/props` `ssid` and `key` |
| Identify the camera | Bluetooth, then `/v1/props` | `/v1/props` only; `model` is `GR II` |
| Keep-alive | `GET /v1/ping` | same route |
| HTTP connections | reused | one per request, closed by the client; six at most |
| An error | `200 OK` with JSON `errCode: 400` for `/v1/photos/latest/info` **[observed]** on GR IV HDF, firmware 1.20 ([remote shooting](remote-shooting.md)); other error/status combinations remain **[unknown]** | `200 OK` with `errCode` in the JSON, or an HTML 404 page |
| List, info, thumbnails, downloads | `/v1/photos…`, `size=view`, `size=full` | same routes and sizes; only the active medium is listed, `storage=` is ignored; `thumb` only for a JPEG; no `Range` |
| Look a photo was taken with | `/imgctrl` | no route |
| Live view | `GET /v1/liveview` | same route, other boundary, default `maxfps=30` with conditional throttle; sensor cadence unknown |
| Tap to focus | `POST /v1/lens/focus`, result in a `lens` change with a `captureId` | `POST /v1/lens/focus/lock` with `pos` and `/unlock`, queryable `focused` and `focusLocked`; focus/lock-triggered `camera` notification **[inferred]**, sampling state at web-job time ([HTTP API §8](gr2-http-api.md#8-shooting-focus-and-live-view)) |
| Shutter | Bluetooth Operation Request | `POST /v1/camera/shoot` (`af=camera`); `/shoot/start` and `/shoot/finish` outside single-frame shooting |
| Self-timer, drive mode | Bluetooth | not settable through `/v1`, where the drive mode is readable as `shootMode`; settable through the console route, as GR Remote does with `POST /_gr` `pset=SELFTIMER SELF_MODE_2SEC` and `pset=CONT_MODE …` ([clients §2.6](gr2-clients.md#26-console-commands-it-sends)); `selftimer` and `cont_mode` are in firmware 3.00's property list (`GET /_gr/p`) |
| Mode dial, capture state | Bluetooth notifications | `/v1/props` (`exposureMode`, `state`) and `camera` changes |
| Exposure settings | `PUT /v1/params/camera` `av`, `tv`, `sv`, `xv` | same route and keys; `tv` uses the shared `N.D` notation, e.g. `1.250` for 1/250 s ([remote shooting §4.3](remote-shooting.md#43-keyvalue-tables-exact-strings)) |
| New picture during live view | `storage` change with the file | bare `storage` on started still-write completion, including failure; neither it nor `captured=true` proves a new file; `/v1/photos/latest/info` may name the preceding picture or find none |
| Picture orientation in live view | `cameraOrientation` | `orientation` change with `ori` |
| Clock and location | Bluetooth | `PUT /v1/params/device` `datetime`, `latlng`, `gpgga`, `gprmc`, only while Wi-Fi is joined |
| Image Control slots | Bluetooth, GR IV only | none |
| Power off | Bluetooth | `POST /v1/device/finish` |

## 5. Ricoh's apps with a GR II

In short; [GR II clients](gr2-clients.md) has the requests and what each app requires.

- **GR Remote 1.2.1** is a web page on Ricoh's site that calls `http://192.168.0.1/` from the browser: live view, shutter, touch focus, every exposure setting, and through `/_gr` the camera's buttons and settings. It is the only client that uses the console routes, and it can be pointed at another address than the camera's.
- **Image Sync 2.1.32** accepts a camera whose `/v1/props` `model` is exactly `GR II`. It reads `/v1/props` about twice a second while idle, lists and downloads pictures, shoots, shows live view and opens the WebSocket. On Android it reads the network name and passphrase from the camera's NFC tag and tells the camera to turn Wi-Fi on.
- **GR WORLD 2.0.0** registers a GR II by having the user join its network in the phone's settings, then imports pictures. It reads both entries of `storages` and repairs the malformed `key`. It registers a camera with firmware 1.10 or later and, at connect time, sets `isValidFirmwareVersion` according to a 3.00 minimum without refusing it **[found]**; that an older camera is shown as needing an update is **[inferred]** ([clients §4.1](gr2-clients.md#41-registering-a-gr-ii)).

## 6. GR Photo on a GR II, feature by feature

Assuming the work in §7 is done. "Should work" means the routes match in the firmware and nothing was run on a camera.

| Feature | GR II |
|---|---|
| Library: browse, photo details, download, background downloads, movies | should work with one active-medium listing, not one per `storages` entry (§7); a photo's location is in `latlng`, which GR Photo does not read (it reads `gpsInfo`); `/info` has no file size; a DNG and a movie have no `thumb` |
| Battery and card status | should work from `/v1/props`; the battery has four levels |
| Live view picture | should work |
| Exposure settings in live view | should work |
| Tap to focus, shutter, last shot | possible with GR II-specific requests (§4) |
| Turn the camera off | possible over HTTP |
| Clock sync | possible over HTTP, only while Wi-Fi is joined |
| Geotagging by the camera | a position can be sent while the HTTP service is reachable (Wi-Fi joined); the web service clears the stored position's validity when it starts and when it stops ([HTTP API §7.2](gr2-http-api.md#72-put-v1paramsdevice)); whether pictures actually carry it is **[unknown]** |
| Turn the camera on from the phone, notice the camera coming on, start its Wi-Fi remotely | not possible: no Bluetooth or background wake. Near-field only: touching an NFC phone to the camera can switch its Wi-Fi on, and, with the NFC power-on option set (off by default), may power it on ([connection §5.3](gr2-connection.md#53-what-a-touch-does)); real radio and power behavior is **[unknown]** without hardware |
| Reconnect after a drop, in the background too | only while the camera's Wi-Fi is still up, by rejoining the stored network; whether iOS and Android let the app do that in the background is **[unknown]** |
| Self-timer and drive mode from the phone | possible only through the console route `/_gr`, as GR Remote does; not through `/v1` |
| Image Control: read a photo's look, read and load Custom slots | not possible |
| Pairing | replaced by typing the Wi-Fi name and passphrase once, or by reading them from the NFC tag |

## 7. Work GR Photo would need

1. **A session without Bluetooth.** `GrSession` and `CameraSession` start with `connectBluetooth`, and Wi-Fi start, recovery, power and status all go through the Bluetooth link. A GR II needs a second path: join with stored credentials, verify `/v1/props`, run the WebSocket and pings, recover by rejoining only.
2. **Adding the camera.** A flow in place of pairing: explain turning Wi-Fi on, take the network name and passphrase (the platform join APIs need both), join, read `/v1/props`, save. `SavedCamera` requires a Bluetooth device ID today.
3. **HTTP client.** One connection per request and repair of the malformed `key` remain work. Reuse and verify the existing error handling: `_throwForError` in `packages/gr_protocol/lib/src/http/client.dart` already raises `GrApiException` for a non-200 JSON `errCode`, including under HTTP 200; a non-JSON HTTP 404 becomes `GrHttpStatusException`. Ordinary `tv` notation needs no new parser: `models.dart` retains the text and `_shutterLabel` in `app/lib/src/shoot/presentation/shoot_format.dart` already displays `1.250` as `1/250` and `25.10` as `2.5"`. The GR II's negative `/info` spelling for long exposures is a separate case to verify ([HTTP API §6.5](gr2-http-api.md#65-info)), not a new ordinary `N.D` decoder.
4. **Model.** `GrModel` needs a GR II without an advertised code, a third family, feature rows, and a drawing.
5. **Shoot.** An HTTP remote beside the Bluetooth one: shutter, capture state, mode dial, focus lock and unlock, shots from `/v1/photos/latest/info`, orientation from `ori`. Self-timer and drive control would have to go through `/_gr` `pset`, which hands out the camera's whole console; whether GR Photo should use it is a decision to make.
6. **Library.** List the active medium once, without `storage=`, rather than treating `sd1` and `in` as independently addressable photo namespaces ([HTTP API §4](gr2-http-api.md#4-routes), [§5.3](gr2-http-api.md#53-lens-and-device-status), [§6.1](gr2-http-api.md#61-lists)). With a usable card, today's `listedStorages` and `CameraLibrary.listFiles` in `packages/gr_camera/lib/src/library/camera_library.dart` select both advertised entries and append the same list twice; `CameraFile.key` and equality in `camera_file.dart` include storage, so those become distinct app files, not duplicates removed later. Also read `latlng`, hide the look of a photo, and show a DNG or a movie by its `view`.
7. **Simulated camera.** `gr_fake_camera` simulates a GR IV; tests need a Wi-Fi-only GR II ([GR II emulator](gr2-emulator.md)).
8. **Text.** The new flow and its errors in 21 languages, the README and the store text.

## 8. Open questions (hardware)

Each detail file ends with its own list ([connection §7](gr2-connection.md#7-open-questions-hardware), [HTTP API §12](gr2-http-api.md#12-open-questions-hardware), [clients §6](gr2-clients.md#6-open-questions)). The ones that decide most:

1. Whether iOS (`NEHotspotConfiguration`) and Android (`WifiNetworkSpecifier`) join the camera's network as they join a GR III or GR IV, and how long Wi-Fi takes to come up.
2. A real `/v1/props`, `/v1/photos` and `/info` answer, to check the decompiled text byte for byte.
3. When the `camera` and `storage` changes arrive around a shot.
4. Whether `order=desc` lists nothing after a picture has been taken.
5. The pixel sizes of `view` and of live view frames.
6. Firmware older than 3.00: GR WORLD registers 1.10 and later but flags anything below 3.00, Image Sync works around a Wi-Fi channel fault below 1.10, and GR Remote hides its channel selector below 1.10.
