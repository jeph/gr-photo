# GR camera protocol research

How Ricoh GR cameras talk to phones, reverse-engineered for GR Photo. Sources include the official Android app **RICOH GR WORLD 2.0.0** (`com.ricohimaging.grworld`, versionCode 26101500), Ricoh's older Image Sync 2.1.32, and extracted GR III/IIIx and GR IV firmware. Findings come from static analysis unless the [hardware results log](hardware-validation.md#4-results-log) or a file's own "observed" note says otherwise. On a GR IV HDF (fw 1.20) the following has been run end to end: pairing from a Mac, BLE identity and Wi-Fi credential reads, WLAN-on, joining the camera AP, `/v1/props`, photo listing and download, power-on from off (Android), and live view, focus and exposure changes (GR Photo on Android). No GR III/IIIx has been tested.

Paths such as `apk/…`, `work/…`, `firmware/…`, `captures/…` and `tools/blutter/` refer to the local research workspace (`../gr` beside this repository). It holds Ricoh's APKs, their decompilation, the extracted firmware and its decompiled evidence; those are Ricoh's copyrighted files and are not in this repository. See `AGENTS.md` for how to keep these notes current.

## Documents

| File | Contents |
|---|---|
| [camera-models.md](camera-models.md) | Which bodies we can support, byte-identical firmware groups (GR IV = IV HDF = IV Monochrome; GR III/IIIx share BLE/HTTP binaries), and how to identify the model (BLE scan-response model code, model characteristic, `/v1/props`) |
| [protocol/ble.md](protocol/ble.md) | BLE GATT map (6 custom services + Device Information, every UUID), payload encodings, scanning, pairing, reconnect, Wi-Fi-on hand-off, remote shutter, clock and GPS push |
| [protocol/ble-imagesync.md](protocol/ble-imagesync.md) | BLE extensions from Ricoh's Image Sync 2.1.32: 27 extra characteristics (exposure, focus, lists, aggregate notifications), BLE wake from power-off, advert tag `03` = power, link parameters versus GR WORLD |
| [protocol/geotagging.md](protocol/geotagging.md) | Geotagging: what the camera firmware does with a location the phone writes (accepted only with Store Location Info on, valid for 600 s, what clears it), when GR WORLD and Image Sync acquire and write one, what GR Photo writes and when, how it notices the camera coming on with the app closed, its location history and how it writes a location into a JPEG or DNG, and the hardware tests still to run |
| [protocol/http-api.md](protocol/http-api.md) | Camera HTTP API at `http://192.168.0.1/v1/...` (18 endpoints), photo import and auto-transfer flows, WebSocket `ws://192.168.0.1/v1/changes`, error codes |
| [protocol/firmware-update.md](protocol/firmware-update.md) | Firmware update from the phone (GR IV family only): GR WORLD's cloud lookup and package, the prepare/upload/cancel routes and what the GR IV firmware does with them, the BLE start/result characteristics, error reasons, and the WebSocket open/close that cancels an upload |
| [protocol/remote-shooting.md](protocol/remote-shooting.md) | Wi-Fi remote shooting from Ricoh's Image Sync 2.1.32: live view MJPEG stream, HTTP shutter/focus/compose/cancel, exposure writes and value tables, WebSocket completion tracking, per-model behaviour, firmware cross-check, GR IV observations |
| [protocol/image-control.md](protocol/image-control.md) | Image Control looks: GR WORLD never builds a blob (it copies camera bytes), the parameters of each base image from GR IV firmware keys, value ranges and names, slot-name rules, and GR Photo's choices where facts stop |
| [image-control-processing.md](image-control-processing.md) | How the GR IV and GR III/IIIx render each Image Control base and parameter, from the firmware: processing only (the capture is unchanged), pipeline order, tone curve and its four sliders, per-base colour matrices, saturation and hue, multi-axis colour correction, per-channel curves (Cinema, Cross Processing, Hi-Contrast B&W, Solarized), monochrome conversion and toning, each base's default values, Shading, Clarity, Grain, HDR Tone and Sharpness, the side effect on noise reduction, how to approximate them in a preview, and the independent second pass that checked the GR IV findings |
| [protocol/usb.md](protocol/usb.md) | Wired support: GR WORLD has none; camera USB is a read-only PTP device (VID/PIDs, supported ops, unreachable Pentax tether code), wired-vs-wireless feature parity and per-platform effort |
| [protocol/connection-lifecycle.md](protocol/connection-lifecycle.md) | How the app joins and loses camera Wi-Fi, connection state machine, observed defects versus causal hypotheses, per-platform fixes, how GR Photo keeps downloads running in the background |
| [protocol/connection-imagesync.md](protocol/connection-imagesync.md) | How Ricoh's Image Sync keeps the link: 2 Hz `/v1/props` heartbeat, loss rule, WebSocket auto-reopen, BSSID pinning, 60 s background WLAN-off, BLE↔Wi-Fi handoff, per-model capability matrix, liveness comparison with GR WORLD |
| [protocol/grworld-connect-flow.md](protocol/grworld-connect-flow.md) | GR WORLD's connect sequence step by step, from the decompiled app |
| [protocol/power-on-grworld.md](protocol/power-on-grworld.md) | How GR WORLD powers an off camera on over BLE |
| [protocol/firmware-bonding.md](protocol/firmware-bonding.md) | The camera firmware's Bluetooth pairing and bonding rules, and why a Mac cannot reconnect |
| [protocol/firmware-bonding-gr3.md](protocol/firmware-bonding-gr3.md) | How a GR III pairs: its code is typed on the phone instead of confirmed with OK on the camera, the same Execute Pairing gate, and its Bluetooth Setting menu |
| [protocol/gr2.md](protocol/gr2.md) | The GR II, which has Wi-Fi and no Bluetooth: how its firmware package is laid out and decompiled, an overview of what the camera does, how its API differs from what GR Photo sends a GR IV, and what GR Photo would need to support one |
| [protocol/gr2-connection.md](protocol/gr2-connection.md) | How a phone gets onto a GR II, from firmware 3.00: the access point, its default name and passphrase derived from the MAC address, DHCP, what turns Wi-Fi on and off, auto power off, USB, resets, and the NFC tag |
| [protocol/gr2-http-api.md](protocol/gr2-http-api.md) | The GR II's web server as decompiled: connection limits, headers and status pages, every route with its parameters, preconditions and exact answer, photo lists and sizes, shooting and focus, live view, the change WebSocket and the `/_gr` console |
| [protocol/gr2-console.md](protocol/gr2-console.md) | The GR II's `/_gr` console routes as decompiled: the one-parameter rule, property reads and writes with their answers, the 53 commands and 17 command pairs a client may run and what each does, the `cors` passcode, and the tables of property and value names |
| [protocol/gr2-clients.md](protocol/gr2-clients.md) | What Ricoh's GR Remote, Image Sync and GR WORLD send a GR II, what they read from its answers, and what each requires of the camera |
| [protocol/gr2-emulator.md](protocol/gr2-emulator.md) | Standalone GR II emulator for developing GR Photo without a camera: the firmware 3.00 HTTP service on the wire, the fake camera behind it, fake images (`--pictures`, `--dcim`), CLI and configuration, the control port, how it was verified and what still needs hardware |
| [framework.md](framework.md) | Framework recommendation for Windows/macOS/iOS/Android |
| [macos-desktop.md](macos-desktop.md) | How GR Photo works on macOS: pairing with a temporary Bluetooth override so the Mac can reconnect, the root process that sets it, what that does to other Bluetooth devices, joining the camera's Wi-Fi, distribution outside the Mac App Store, and the first test on a real Mac with a camera, step by step |
| [firmware-protocol-inventory.md](firmware-protocol-inventory.md) | Firmware hashes/extraction coverage, HTTP routes beyond the app, GATT UUID comparison, REA native findings and camera-side shutdown limits |
| [firmware-network-config.md](firmware-network-config.md) | Camera boot/AP startup, hostapd generation, DHCP, radio power settings and timeout distinctions |
| [hardware-validation.md](hardware-validation.md) | Phone/Mac traffic-capture setup (iPhone PacketLogger + `rvictl`, Android HCI snoop), capture sessions, safe direct probes and a results log |
| [burst-grouping.md](burst-grouping.md) | Idea: grouping continuous shots in the library. What the camera exposes per photo, what is unknown (GR IV drive-mode values, thumbnail EXIF, range requests) and the test to settle it |
| [camera-menu-languages.md](camera-menu-languages.md) | The 21 languages of the camera's menus (GR Photo's languages), where the firmware keeps the menu text of each, how GR Photo's translations use it, and what a camera still has to settle |
| [iphone-duo.md](iphone-duo.md) | iPhone Duo (iOS 27.1): what the system tells an app in each pose (vertical bar edge, fold and occlusion regions, hinge), what the simulator reported, how GR Photo reads it through its own channel and lays its pages out, and what a real phone still has to settle |
| [saving-downloads.md](saving-downloads.md) | Where GR Photo saves a download on the phone: the photo library or a folder the user picks (Android's document tree, the iOS folder picker and bookmarks), what an emulator and a simulator showed, how a folder that can no longer be used is handled, and what a real phone, an SD card and a cloud storage app still have to settle |
| [notes/](notes) | Working notes behind the documents above: per-service BLE analysis of GR WORLD (`notes/ble/`), HTTP notes, and public-source history of the extra HTTP routes. Superseded where a document says otherwise |
| [tools/dartdis.py](tools/dartdis.py) | Linear disassembler for GR WORLD's Dart AOT snapshot (see "Reproducing the analysis") |
| [tools/menu_strings.py](tools/menu_strings.py) | Prints an entry of the camera's menu text in every language from a firmware RTOS image (see [camera-menu-languages.md](camera-menu-languages.md)) |

## Protocol in one paragraph

The observed GR WORLD paths control GR III, IIIx and IV over **BLE**, with ordinary OS bonding. The phone writes `01` to WLAN Control `9111CDD0-…`, reads the SSID/passphrase and joins the camera AP. Shutter, drive mode, clock, GPS, Wi-Fi settings and Image Control slots also use BLE writes. Images move over **Wi-Fi**: plain HTTP/1.1 JSON + image data at `192.168.0.1`, plus a change-notification WebSocket. GR II is Wi-Fi only. GR WORLD has no live view; Ricoh's older **Image Sync** app does, for GR II and GR III/IIIx (it rejects GR IV): `GET /v1/liveview` streams MJPEG, `POST /v1/camera/shoot` takes `pos=X,Y` with `af=on` (GR III/IIIx) or `af=camera` (GR II), `POST /v1/lens/focus` focuses a GR III/IIIx at `pos=X,Y` (a GR II has no `/v1/lens/focus`, only `/v1/lens/focus/lock` and `/v1/lens/focus/unlock`, and Image Sync's request for the lock never reaches the camera, [GR II clients §3.5](protocol/gr2-clients.md#35-what-it-writes)), and `PUT /v1/params/camera` sets exposure ([remote shooting](protocol/remote-shooting.md)). Image Sync also wakes a powered-off camera by a bare BLE connection and controls exposure over BLE ([Image Sync BLE](protocol/ble-imagesync.md)). The GR IV firmware carries the same routes and almost all the same characteristics, but GR IV behaviour is untested.

## Connectivity defects and unresolved causes

Detail and evidence are in `connection-lifecycle.md` §8. In short:
1. The app sends no periodic Wi-Fi heartbeat. Firmware registers ping and liveview routes, but ping reads camera time; neither its keep-awake effect nor the camera's Wi-Fi idle threshold is established. Missing heartbeats are a hypothesis, not a confirmed cause.
2. The Android Wi-Fi request is held by `MainActivity`, with no foreground service during a normal session. A `requestNetwork` request lives until it is unregistered or the process exits, so backgrounding alone does not release it. The risk is that a backgrounded app without a foreground service is likely to be killed by Android or an OEM battery manager, and process death releases the request and drops the camera network **[inferred]**.
3. The app's BLE "release" routine writes WLAN-off and disconnects Wi-Fi; it runs from the BLE auto-connect path.
4. Lost networks are handled silently or not at all. After a WPA2-fallback join, `onLost` does nothing and the whole process stays bound to a dead network.
5. Background losses update WebSocket state but suppress the dialog; nothing ever rejoins automatically.

## Hardware findings that shape the client

From the [results log](hardware-validation.md#4-results-log); rules for clients are in [BLE §camera-side pairing and reconnect rules](protocol/ble.md#camera-side-pairing-and-reconnect-rules-observed-on-gr-iv-hdf-fw-120).

- **A Mac that pairs normally cannot reconnect to the camera.** macOS connects third-party Bluetooth devices from its fixed public address and hands the camera its identity key (IRK) during pairing; the camera's controller then ignores that address. Only the link that did the pairing gets encrypted access. Isolated with an HCI trace and a control run ([firmware bonding §7(a)](protocol/firmware-bonding.md#a-the-mac-cannot-reconnect-after-pairing)). Pairing with a root-only `bluetoothd` setting switched on avoids it ([macOS design](macos-desktop.md)). Android reconnects fine; iOS and Windows are untested.
- **Pairing is strict:** only on the camera's Execute Pairing screen, with the code accepted on the device **and** OK pressed on the camera; retries faster than about 15 s lock pairing out; a bond deleted on one side only breaks every later connect until both sides are cleared.
- **Power-on from off works from a bonded Android phone** using GR WORLD's method (connect, Operation Mode `02` → write `01`), but the first link always drops after about 5.5 s while the camera wakes; the client must reconnect at once.
- **The camera AP takes about 16 s to appear** after WLAN-on; join with retries.
- **`GET /v1/photos/latest/info` does not exist on GR IV** (errCode 400); use the photo list.

## Recommended stack

Flutter for the UI on all four platforms, a pure-Dart `gr_protocol` package for BLE + HTTP + the connection state machine (BLE through `universal_ble`, BSD-3-Clause; `flutter_blue_plus` 2.x needs a paid licence for for-profit use), and a small native `camera_wifi` plugin per platform for joining the AP and, on Android, binding camera sockets to that network. A Rust core (btleplug + UniFFI behind native UIs) is the alternative if native UIs or a headless CLI matter more than a single UI codebase. See [framework.md](framework.md). GR Photo follows this: `packages/gr_protocol`, and `packages/gr_camera` as the plugin and camera layer.

## Code

GR Photo's own code is in this repository (`packages/gr_protocol`, `packages/gr_camera`, `packages/gr_fake_camera`, `app`). The early prototypes used for the first hardware runs stay in the local research workspace (`../gr`):

GR Photo was named GR Lab until 2026-11-12, with the application ID `io.jeph.grlab`. In these notes "GR Lab" now means only the Mac prototype below (`apps/gr_lab`), and names quoted from that time, such as the client name `GR Lab Mac` it registered on the camera, are left as they were.

| Path in `../gr` | What |
|---|---|
| `packages/gr_cli` | `gr` command-line tool for the camera's HTTP/WebSocket API (`dart run gr_cli:gr --help`). |
| `apps/gr_lab` | GR Lab, a Flutter test app: `universal_ble` transport, scan, BLE-only or full sessions, camera actions and a trace file. Wi-Fi join is automatic on macOS (`networksetup`, so the macOS app is not sandboxed) and manual elsewhere. `flutter run -d macos`. |
| `packages/gr_protocol` | The prototype of this repository's `gr_protocol`. |

How to use them against a camera: [hardware validation §1.1](hardware-validation.md#11-repo-tools).

## Still to verify on hardware

Each document ends with "Open questions". The highest-value remaining checks:
1. A GR III/IIIx: GATT discovery, bonding rules and Wi-Fi hand-off (only GR IV has been tested).
2. iOS and Windows reconnects to a bonded camera (the Mac fails; static analysis of iOS `bluetoothd` suggests iOS does not force the public address, untested: [firmware bonding §7(a)](protocol/firmware-bonding.md#a-the-mac-cannot-reconnect-after-pairing)).
3. Whether the camera drops idle HTTP/WebSocket clients, and its Wi-Fi idle timeout with and without periodic probes. GR Photo probes `GET /v1/ping` every 5 s, which a GR IV HDF answers (fw 1.20, 2026-11-11); no GR III has been tried ([connection lifecycle §9, What GR Photo does, open questions 12 and 13](protocol/connection-lifecycle.md#what-gr-photo-does)).
4. HTTP proxy capture of GR WORLD's own `/v1/transfers` and WebSocket traffic.
5. iOS with Tailscale, and another VPN, on: does a GR Photo join reach the camera at `192.168.0.1`, with and without the VPN routing the camera's subnet, and what does the app show if it fails? Android refuses the camera network under a VPN that apps cannot bypass, and GR Photo now says so there; iOS has no VPN check yet ([connection lifecycle §9 iOS, open question 9](protocol/connection-lifecycle.md#9-recommendations-for-a-robust-client)).
6. GR Photo's background downloads with a real camera: on an iPhone with iOS 26 or later, whether the continued processing task starts, shows its Live Activity and keeps the transfer going with the app in the background and the phone locked (it cannot run on the simulator); on an Android phone, whether the camera network stays up through a long download with the screen off ([connection lifecycle §9, open questions 10 and 11](protocol/connection-lifecycle.md#9-recommendations-for-a-robust-client)).

Two GR WORLD 2.0.0 details to keep in mind ([GR II clients §4.1](protocol/gr2-clients.md#41-registering-a-gr-ii)): registering a GR II needs firmware 1.10 or later, as the UI text says, while a second check at connect time (`0x54b6c0`) wants "3.00" and sets a flag (`isValidFirmwareVersion`) without that HTTP caller refusing solely on false, presumably shown as needing an update **[inferred]**; and both checks use the shared string-test dispatch interpreted as `contains` **[inferred]** (selector/context evidence, not a resolved named target), the connect-time one in the order "GR IV", "GR IIIx", "GR III", "GR II", so the order decides which model a name counts as.

## Reproducing the analysis

Binaries and derived output live only in the local research workspace (`../gr`: `apk/`, `work/`, `firmware/`, `tools/blutter/`); the commands below run from there.

1. **APK.** Split APK set installed from Google Play on a phone (installer `com.android.vending`) and pulled from it with `adb`, saved to `apk/grworld-play/`. Base APK SHA-256 `daa375bc…8d1b8b`, signed (v2+v3) with certificate SHA-256 `648876f2…2240f6` and a Play source stamp. That certificate is Google Play App Signing's, so the APK matches what Play distributes, but Ricoh's authorship is not verified cryptographically. The arm64 split carries `libapp.so` (Dart AOT, Dart 3.11.1, obfuscated) and `libflutter.so`. Image Sync 2.1.32 is a single APK in `apk/imagesync/` (SHA-256 `00756f0c…639442`), signed (v1+v2) with a certificate whose subject is `CN=RicohImaging` (SHA-256 `46b245ad…87187c`), and has no Play source stamp. The subject is whatever the signer wrote and the fingerprint has not been matched to a copy Ricoh or Google Play distributes, so Ricoh's authorship is not verified; where that copy was obtained is not recorded.
2. **REA** (`identify_flutter_build`, `inspect_apk_signature`) for the build and signer facts. REA's Android/JADX provider was not configured (`REA_JADX_MCP_JAR` unset), so the Java side was decompiled with the local `jadx` CLI into `work/jadx/`.
3. **blutter** (github.com/worawit/blutter, built for Dart 3.11.1) for the object pool (`pp.txt`), const objects (`objs.txt`) and names. Run it on a **case-sensitive** volume: obfuscated library names differ only by case and overwrite each other on default macOS APFS (`hdiutil create -fs "Case-sensitive APFS" …`). blutter only emits asm for functions that still have Code objects (~3 % here).
4. **`research/tools/dartdis.py`** for full coverage: linear Capstone disassembly of `_kDartIsolateSnapshotInstructions`, with object-pool loads (x27) resolved against `pp.txt` and call targets named from blutter's `addNames.py`.
   ```
   tools/blutter/.venv/bin/python ../gr-photo/research/tools/dartdis.py work/lib/arm64-v8a/libapp.so work/cs/blutter_out work/dis
   ```
   Outputs `dis.txt`, `xrefs.json` (pool offset → referencing functions). The docs cite `0x…` addresses in `dis.txt` and `pp+0x…` offsets in `pp.txt`.
