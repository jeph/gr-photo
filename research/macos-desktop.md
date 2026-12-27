# GR Photo on macOS: pairing, Wi-Fi and distribution

A design for a macOS version of GR Photo. None of it is built yet: `app/macos` has the desktop layout (`AGENTS.md`, Desktop layout), but it pairs with no real camera. The hard part is pairing, because a Mac that pairs normally can never reconnect to the camera. The design pairs with a macOS debug setting switched on for that one pairing, then puts the Mac back as it was.

Status of each statement: **observed** (our own hardware runs, GR IV HDF, fw 1.20, macOS 27, 2026-11-07, in the [results log](hardware-validation.md#4-results-log)), **reported** (measured by [nimbus-ricoh-grabber](https://github.com/njoubert/nimbus-ricoh-grabber), a macOS app built on these notes, on a GR IV, fw 1.21, macOS 27.2.1; its write-up `docs/spikes/2026-12-25-ble-wifi-spike.md`, read 2026-12-26; not reproduced by us), **design** (our choice), **inferred** or **unknown**. That project is GPL-3.0: use its findings, not its code.

## Decisions

Agreed with the maintainer on 2026-12-26. macOS had been left out of GR Photo because of the reconnect problem in §1: the override was known, but was treated as a test tool since it needs root. It was reconsidered when a third-party Mac app was reported to pair, reconnect and download photos with it, and to need it only while pairing.

| Decision | Concern | Why |
|---|---|---|
| Use the override to support macOS | It is undocumented, needs root, and Apple could remove it | It is the only way found to make a Mac reconnect without extra hardware, and it is needed only for the pairing itself |
| Turn it on just before the camera pairs and off straight after | It covers the whole Mac, so it could affect Bluetooth devices that have nothing to do with GR Photo | Only devices paired while it is on get different keys. Keeping that time to about a minute leaves the camera as the only one, as long as the user pairs nothing else |
| Warn the user, and rely on them not to pair anything else meanwhile | Bluetooth devices drop for a few seconds, twice, and macOS offers no way to limit the setting to one device | The drops are short and expected once explained. A device paired by mistake can be forgotten and paired again |
| Ask for administrator rights when pairing, not at install | Users should have to set this up only once | One approval per camera pairing is once for most people. The camera has to be in Execute Pairing at that moment, so an install step could not finish the job |
| Start without a privileged background helper | A second camera or a repeated pairing asks for approval again | That is rare, and nothing that runs as root stays on the Mac |
| Distribute with Homebrew and as a direct download | The Mac App Store requires the sandbox | Being outside the App Store is acceptable, and the design cannot work inside the sandbox |

The last word on other devices is still a test: no device other than the camera has been checked with the override on (§7).

## 1. The problem and the override

When a Mac pairs, it gives the camera its identity key (IRK), then reconnects from its fixed public address, which the camera ignores from then on. Cause and evidence: [firmware bonding §7(a)](protocol/firmware-bonding.md#a-the-mac-cannot-reconnect-after-pairing).

`bluetoothd` has a debug setting, `OverrideInitiatorKeys = 1`, that makes the Mac pair without handing over that key:

```sh
sudo defaults write /Library/Preferences/com.apple.MobileBluetooth.debug LE -dict OverrideInitiatorKeys -int 1
sudo killall bluetoothd
```

- With it set, pairing works and so do later reconnects (observed; also reported).
- **It is needed only while pairing.** With the setting removed and `bluetoothd` restarted, three more reconnects worked, two of them to the camera while off (reported).
- Writing it needs root, and `bluetoothd` reads it when it starts, so turning it on and turning it off each need a restart of `bluetoothd`.

## 2. Effect on other Bluetooth devices

The setting covers the whole Mac; it cannot be limited to the camera.

- **Devices already paired** keep their keys and should be unaffected (inferred). They disconnect for a few seconds at each restart of `bluetoothd`, twice per camera pairing. That includes a Bluetooth keyboard or mouse.
- **Devices paired while it is on** get neither the Mac's identity key nor a link key over Bluetooth LE. A device that uses both LE and Classic might then need a second pairing (inferred). Turning the setting off does not repair such a pairing; forgetting the device and pairing it again should (inferred).
- **Devices paired after it is off** and `bluetoothd` has restarted pair normally (inferred).

No other device has been tested with the setting on, by us or in the reported runs.

## 3. Pairing flow (design)

The app asks for administrator rights when the user pairs a camera, not when GR Photo is installed: the setting must be on only while the camera shows Execute Pairing. Most users pair one camera once and see one prompt.

1. Explain that Bluetooth devices will disconnect briefly, twice, and ask the user not to pair anything else until setup finishes. If the camera or the Mac still lists the other from an earlier pairing, have the user delete it on both sides first.
2. Ask for administrator rights once. The approval starts one short-lived root process that does steps 3 and 6, so there is no second prompt.
3. Record the current value of `OverrideInitiatorKeys`, set it to `1` without changing other keys in the `LE` section, and restart `bluetoothd`. Wait for CoreBluetooth to report that Bluetooth is on again.
4. Ask the user to open Execute Pairing on the camera, then pair by the usual rules ([BLE](protocol/ble.md#camera-side-pairing-and-reconnect-rules-observed-on-gr-iv-hdf-fw-120)): the code accepted on the Mac, OK pressed on the camera, no retry within 15 s.
5. Do the Client Registration write, which the camera accepts only once pairing is complete.
6. Restore the recorded value, or remove the key if there was none, and restart `bluetoothd`. Removing the setting without the restart leaves it in effect.
7. Reconnect and read an encrypted characteristic. Only this shows that the pairing will last; report setup as finished after it, not before.

Rules:

- **Step 6 always runs**: after success, failure, cancelling, and when the app quits or crashes. The root process therefore does not rely on the app to tell it: it restores when the app exits, and after a time limit.
- **Check at every launch.** If the root process was itself killed, or the Mac lost power, the setting is still there. GR Photo records that it turned the setting on, and offers to remove it if it finds that record. It leaves a setting it did not make alone.
- **Never pair without the override.** That leaves a pairing which cannot reconnect and has to be deleted by hand on both sides.

The flow is needed again for a second camera, after the pairing is deleted on either side or the camera is reset, and when the camera drops the Mac because it keeps only six devices. Reconnecting, waking the camera and downloading need no administrator rights (reported).

### Alternatives not chosen

| Alternative | Why not |
|---|---|
| Leave the override on permanently | Every device the Mac pairs from then on is affected (§2) |
| Set it when Homebrew installs the app | It would stay on until the user pairs a camera, which might be never |
| Install a privileged background helper | One approval would cover later pairings too, but it leaves a root service on the Mac to maintain and secure. Reconsider if repeat prompts turn out to matter |
| Pair normally and store the Wi-Fi credentials | The Mac could not turn the camera's Wi-Fi on, or control the camera, after the first link |

## 4. After pairing

- **Waking an off camera works** from a Mac paired this way (reported). The first connect fails after about 1.5 s; the second takes about 6 s and holds. Operation Mode then reads `02`, and writing `01` starts playback mode.
- **A link to an off camera that is not turned on lasts about 24 s** (reported, every run). Our own runs saw about 8 s, from an Android phone. Whether the body, the firmware or the client makes the difference is unknown.
- **A camera woken over Bluetooth stays on while the link is held** and turns off within a couple of minutes of letting go (reported), so hold the link for as long as the camera is in use.
- **Restart the scan about every 10 s.** Within one long scan macOS reports the camera's change from on to off late or not at all (reported). Decide on or off from the advertised service; the manufacturer data can be left over from an earlier packet.

## 5. Wi-Fi

- **Join with `networksetup -setairportnetwork`**, which worked in our prototype (observed) and in the reported runs. `CWInterface.associate` failed with error -3900 on a camera set to WPA3 on 5 GHz (reported); whether WPA3 or missing Location access is the cause is unknown.
- `networksetup` reports a failed join on stdout with exit status 0, so read its output. The passphrase is visible in the process list while it runs (reported).
- **Start the first attempt about 5 s after the Wi-Fi-on write.** An attempt scans for about 10 s before it joins; started at 5 s it joined about 16 s after the write (reported). Keep retrying, as on other platforms.
- **On Wi-Fi alone the Mac is off its own network while joined**, because its one Wi-Fi radio holds one network at a time. Tell the user before joining. With Ethernet it stays online: see below.
- When finished, write Wi-Fi off over Bluetooth. macOS then rejoins its own network by itself within seconds (reported).
- A Mac set to require an administrator password for network changes might ask for one at each join (inferred).

### Ethernet and the camera's Wi-Fi together

**A Mac on Ethernet stays online while it uses the camera** (observed 2026-11-07: the default route stayed on Ethernet and `192.168.0.1` went over Wi-Fi; also reported, through a whole download). Neither connection has to win, because macOS picks a route by destination before it looks at priority:

| Traffic | Goes over | Why |
|---|---|---|
| The camera, `192.168.0.1` | Wi-Fi | The Mac has an address on the camera's own network, `192.168.0.0/24`, and the most specific route wins |
| Everything else | Ethernet | Only the default route matches, and the service order in System Settings › Network decides whose default route is used |

- Ethernet above Wi-Fi in the service order therefore does not get in the way of the camera (observed).
- Wi-Fi above Ethernet should work too (inferred, untested): the camera's DHCP configuration names no router or DNS server ([network configuration §3](firmware-network-config.md#3-addressing-and-dhcp-duration)), so its network offers no default route to prefer.
- Any second connection to the internet should do the same as Ethernet, such as a phone tethered over USB (inferred).

Two cases can break it:

- **The other network also uses `192.168.0.x`** (inferred). Many home routers do, often at `192.168.0.1` itself. Two interfaces then claim the camera's address, and requests can go to the router. This only happens with a second connection: on Wi-Fi alone the Mac has left that network.
- **A VPN** that sends all traffic through itself, or blocks the local network, can take the camera's traffic too. Untested on a Mac; what it did on Android is in [connection lifecycle §8](protocol/connection-lifecycle.md).

What GR Photo does about it (design):

- **Tie the camera's connections to the Wi-Fi interface** instead of leaving the choice to macOS. HTTP, the change WebSocket and live view's raw socket all need it. `GrHttpClient` accepts an `HttpClient` with its own `connectionFactory` and a `socketConnector` for live view, but nothing uses them yet: Android binds the whole process to the camera's network instead, which macOS has no equivalent for. This needs native code or a bound source address (§7).
- **Check that the answer comes from the camera**: compare the serial number in `/v1/props` with the paired camera's before using anything else. An address in `192.168.0.x` does not prove the Mac is on the camera's network.
- **Say whether the Mac stays online.** While joined, the sidebar says either that the Mac is offline until it disconnects, or that it is still online over Ethernet. With Ethernet there is nothing to warn about, so joining should not need a question first.

## 6. Distribution (design)

- **Homebrew and a direct download, not the Mac App Store.** The prototype had to run outside the App Sandbox to use `networksetup`, and the App Store requires the sandbox. Pairing needs root as well.
- Sign with a Developer ID certificate and have Apple notarize the build. Notarization does not require the sandbox.
- Start with our own Homebrew tap; the main cask repository has its own acceptance rules.

## 7. Risks and what to settle first

The main risk is that the setting is undocumented and Apple can remove it in any release. It was present in macOS 27.0.1 and 27.2.1. If it went, existing pairings would probably keep working and new ones could not be made (inferred), so the app should stop before pairing when the override does not take effect.

Prototype the root step before anything else, since both our run and the reported ones set it by hand with `sudo`:

1. Can one administrator approval set the override, stay alive while the user pairs, and restore it afterwards?
2. Is it restored after cancelling, a failed pairing, a timeout and a killed app, and does the launch check catch a killed root process?
3. Do headphones, a keyboard and a mouse paired beforehand all come back after both restarts and keep working?
4. How can the app tell that the override took effect before it pairs? `bluetoothd` logs "Overriding initiator keys to 0x1" when it starts (observed).
5. Does our own GR IV HDF still reconnect after the override is removed and after the Mac restarts? The first is reported on another body and firmware; the second is unknown.

For the network (§5), once a Mac can join the camera:

1. With Ethernet on a `192.168.0.x` network whose router is `192.168.0.1`, does a connection bound to the Wi-Fi interface reach the camera? Is binding the source address from Dart enough, or does it take the interface option from native code?
2. Does the Mac stay online with Wi-Fi above Ethernet in the service order?
3. What do common VPNs do to the camera's traffic, and does binding to the interface get past them?

GR III and GR IIIx pairing from a Mac is untested.

## 8. Testing in a virtual machine

A macOS build can be tested in a Tart VM against the virtual camera (`AGENTS.md`, Virtual camera). Pairing, the override and joining the camera's Wi-Fi need a real Mac: in a macOS 27.2 VM under Tart 2.43.0, the Bluetooth controller is an Apple virtual one that is off and has no address, and the only network ports are Ethernet (observed, 2026-12-26). The VM's address was `192.168.64.x` and the host's on that network `192.168.64.1`, so the camera program on the host listens there (`--bind 192.168.64.1`). GR Photo in the VM reached it, and macOS showed no local network prompt (observed, 2026-12-26). `tool/virtual_camera_test.sh macos` pairs, downloads and recovers from losses this way.

What macOS showed about building and testing there (observed, same day): a tar streamed through `tart exec` broke off each time, and Tart's shared folder does not keep symbolic links, which every framework in an app has, so `tool/macos_vm.sh` puts a tar in the shared folder. The app Flutter builds is signed ad hoc and runs in the VM.
