# GR Photo on macOS: pairing, Wi-Fi and distribution

How GR Photo works on macOS, and why. The app is built, with its own layout (`AGENTS.md`, Desktop layout), pairing (§3) and the camera's Wi-Fi (§5), and tried in a virtual machine with a simulated camera. On a real Mac with a camera it has paired, joined the Wi-Fi and shown the photos (2026-12-27, below §7's list); most of the test in §7 is still to do. Releases include it from the first one after 2026-12-30 (§6). The hard part is pairing, because a Mac that pairs normally can never reconnect to the camera. The design pairs with a macOS debug setting switched on for that one pairing, then puts the Mac back as it was.

Status of each statement: **observed** (our own hardware runs, GR IV HDF, fw 1.20, macOS 27, 2026-11-07, in the [results log](hardware-validation.md#4-results-log)), **observed in the VM** (macOS 27.2 under Tart, which has no Bluetooth radio, 2026-12-26; §8), **found in code** (disassembly of that macOS's `bluetoothd`), **reported** (measured by [nimbus-ricoh-grabber](https://github.com/njoubert/nimbus-ricoh-grabber), a macOS app built on these notes, on a GR IV, fw 1.21, macOS 27.2.1; its write-up `docs/spikes/2026-12-25-ble-wifi-spike.md`, read 2026-12-26; not reproduced by us), **design** (our choice), **inferred** or **unknown**. That project is GPL-3.0: use its findings, not its code.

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
- `bluetoothd` reads it once, as an integer, while it sets up LE pairing, and takes only a value above 0; 0 is the same as no setting. It then logs `Warning: Overriding initiator keys to 0x1` at the default level, which the log keeps, and uses the lowest 8 bits (found in code; the log line was observed). Without a radio that code never runs, so nothing is logged in a VM (observed in the VM).
- It asks for the file through CFPreferences (found in code), so `cfprefsd` answers. Written with `defaults`, the value is on disk and visible to every other process at once, without root as well; a write straight to the file was picked up too (observed in the VM). `defaults write <domain> LE -dict-add` changes one key of the `LE` section and leaves the others, while the `-dict` above replaces the section.

## 2. Effect on other Bluetooth devices

The setting covers the whole Mac; it cannot be limited to the camera.

- **Devices already paired** keep their keys and should be unaffected (inferred). They disconnect for a few seconds at each restart of `bluetoothd`, twice per camera pairing. That includes a Bluetooth keyboard or mouse.
- **Devices paired while it is on** get neither the Mac's identity key nor a link key over Bluetooth LE. A device that uses both LE and Classic might then need a second pairing (inferred). Turning the setting off does not repair such a pairing; forgetting the device and pairing it again should (inferred).
- **Devices paired after it is off** and `bluetoothd` has restarted pair normally (inferred).

No other device has been tested with the setting on, by us or in the reported runs.

## 3. Pairing flow

A design, built: `DesktopPairingSheet` leads the user through it, `GuardedPairingRun` does the steps and `LeftoverPairingSetting` the check at launch (`packages/gr_camera/lib/src/guarded_pairing.dart`). How the root process works is below.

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

### The root process

`RootStep.swift` starts it and `PairingSettingScript.swift` is what it runs, in `packages/gr_camera/macos`. All of this was observed in the VM unless marked.

- **Starting it.** `AuthorizationCopyRights` for `system.privilege.admin` shows the prompt, and `AuthorizationExecuteWithPrivileges` starts the process and gives the app a two-way socket to it. The second call has been deprecated since macOS 10.7 and Swift hides it, so it is looked up by name; if it is ever gone the app reports the setting as unavailable. Every other way either installs a helper or loses the connection.
- **The prompt** on macOS 27.2 reads "Allow administrator access for “GR Photo”?" with a password field, Allow Access and Don't Allow. macOS ignores a text the app gives with it. For an app signed ad hoc it adds that Apple could not verify it. It comes back for every approval, also in the same build. Cancelling gives `errAuthorizationCanceled` (-60006), and nothing has changed by then.
- **What runs** is `/bin/zsh -f` with a program that is a constant in the app, started through `env -i` so that nothing comes from the environment. The app passes `pair` or `remove`, and for a leftover the value to put back, checked to be a number from 0 to 255 other than 1. Anything the app sends later only ends the wait.
- **Root in full.** The process starts with root as its effective user only, and any program of the user could kill it. zsh takes on root as the real user too (`UID=0`; bash can't), after which a signal from the user is refused. The thread that starts it must not block signals, since the process inherits that and would then miss the system's request to end.
- **One at a time.** It holds a lock on `/var/run/io.jeph.grphoto.pairing-setting` until it ends, however that happens; a second one, of another copy of the app or another user, says so and changes nothing. Otherwise the first to finish would turn the setting off under the other's pairing. The app can ask without root whether the lock is held (`F_GETLK`). The lock is zsh's `zsystem flock`: it worked between two processes in zsh 5.9 and in 5.8.1, built from source as the stand-in for the one of macOS 12.
- **Finishing.** It waits on the socket, which also closes when the app quits, crashes or is killed. It puts the value back after any of these, after SIGTERM and after 10 minutes. Only root can still kill it with the setting on. It writes to the app with `syswrite`: zsh's `print` keeps what it could not write to an app that has gone, and the script then ended with the setting still on when the app was killed before the setting was confirmed.
- **Confirming.** It looks for the log line of the new `bluetoothd` process for up to 20 s, about 1 to 3 s when the line is there. A `log` that is stuck is killed then, and it gets nothing of the app's socket, which would otherwise stay open. Without the line it puts the value back at once, so the app never gets to pair.
- **Restoring** writes the value the key had, or removes the key, and the `LE` section with it when nothing else is in it. Dates, data and nested values in the section came through unchanged. An empty settings file stays behind where there was none. It leaves the key alone when something else has changed it meanwhile. Settings that can't be read are never taken for "not set": nothing is changed then, and at the end the setting is reported as left on.
- **Restarting.** launchd holds `bluetoothd` back when it had only just started; it took up to 8 s to come back. The script waits up to 15 s.

| What ended it, with the setting on | Setting before | While on | After |
|---|---|---|---|
| The app finished, and the user cancelled the run | none | 1 | none |
| The prompt cancelled | none | never on | none |
| The app quit, crashed (`abort`) or killed (`SIGKILL`) | none | 1 | none |
| The app killed 0 to 3 s after the setting went on, before it was confirmed | none | 1 | none |
| A second copy of the app that pairs or looks for a leftover meanwhile | none | 1 | 1 until the first copy is done, then none |
| `defaults` failing at the end | none | 1 | **1**, found at the next launch; none after an approval |
| The time limit | none | 1 | none |
| `SIGTERM` from root | none | 1 | none |
| The root process killed by root | 3 | 1 | **1**, found at the next launch; 3 after an approval |
| A restart that quits the app first, as the Apple menu's | none | 1 | none |
| `shutdown -r now` | none | 1 | **1** after the restart |

These runs used a stand-in for `bluetoothd` that reads the setting the same way and logs the same line; with the VM's own `bluetoothd` the run ended as "not in effect" after 20 s with the setting put back, also with a stuck `log`.

### Decisions in the app \[design\]

- One approval is one attempt: a failed or cancelled pairing turns the setting off, so the next one asks again. The camera has left Execute Pairing by then as well.
- A restart of Bluetooth is watched from before it starts, because CoreBluetooth can still report the old state for a moment.
- The note that the setting is GR Photo's is written before the setting changes and holds the earlier value. It is dropped with the setting, and at launch when the setting is not on. Without a note, a setting that is on is someone else's: it stays on through a pairing and after it.
- While another copy of the app holds the setting, no pairing starts, before any prompt, and its setting is no leftover. The copies share the note, so none drops it while the lock is held.
- A leftover found when pairing starts is put back by that run, without a second approval.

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

What this section calls **found in code** was read in the `networksetup` and CoreWLAN of macOS 27, and **observed in a VM** was run in a macOS 27.2 VM, which has no Wi-Fi (§8), both on 2026-12-26. GR Photo's own joins worked with a camera on 2026-12-27 ([§7](#what-has-been-seen)); what isn't listed there is a design until it is seen.

- **Join with `networksetup -setairportnetwork <interface> <network> -`**, which worked in our prototype with the passphrase as an argument (observed) and in the reported runs. `CWInterface.associate` failed with error -3900 on a camera set to WPA3 on 5 GHz (reported); whether WPA3 or missing Location access is the cause is unknown. `networksetup` calls CoreWLAN too (found in code), so the difference may be who asks.
- **The passphrase goes in on standard input.** As an argument it is visible in the process list while the command runs (reported). With `-` in its place `networksetup` reads one line from standard input (its own help says so, found in code, and observed in a VM: the command waited for the line).
- **What it does** (found in code): it scans all channels for the network's name once, associates with what it found, adds the network to the preferred ones and stores the password. It takes the security type from the scan, so the camera's WLAN Security value changes nothing on a Mac.
- **What it says.** A failed join exits with status 0 (reported; observed in a VM), so the text decides:

| Output (found in code) | Meaning |
|---|---|
| nothing | joined |
| `Failed to add … to preferred networks list` | joined, but macOS will not remember it |
| `Could not find network …` | not in range, or not up yet |
| `Failed to join network …`, `Error: <code>  <text>` | macOS or the camera refused |
| `You cannot join a network when Wi-Fi power is off.` | Wi-Fi is off |
| `All Wi-Fi network services are disabled.` | the Wi-Fi service is off in System Settings, and also what a Mac without Wi-Fi says (observed in a VM) |
| `… is not a Wi-Fi interface.` | wrong interface |

- **Start the first attempt about 5 s after the Wi-Fi-on write.** An attempt scans for about 10 s before it joins; started at 5 s it joined about 16 s after the write (reported). Keep retrying, as on other platforms.
- **On Wi-Fi alone the Mac is off its own network while joined**, because its one Wi-Fi radio holds one network at a time. Tell the user before joining. With Ethernet it stays online: see below.
- When finished, write Wi-Fi off over Bluetooth. macOS then rejoins its own network by itself within seconds (reported).
- **Administrators** (found in code; observed in a VM). `networksetup` never asks for a password. `-setairportnetwork` and `-setairportpower` run for anyone. Every command that starts with `remove`, among others, is refused with exit status 14 and `** Error: Command requires admin privileges.` for a user who is no administrator, and for everyone on a Mac that requires an administrator password for system-wide settings. Whether macOS asks for one when it associates on such a Mac is unknown.
- **The current network's name needs Location access**, which GR Photo doesn't ask for on a Mac, so it knows only the name of a network it joined itself. Nothing else depends on it: an unknown name leads to a join, which the camera's `/v1/props` then confirms.

### What GR Photo does on a Mac

`MacWifiControl` (Dart) runs `networksetup`; `HostNetwork.swift` tells it about the Mac's connections. Design, seen with a camera only where [§7](#what-has-been-seen) says so:

- **Join.** Repeat `networksetup` until the time is over, a second apart. A join succeeds when the Wi-Fi interface has an address in `192.168.0.0/24`; without one after 15 s it is tried again. A home network can use the same addresses, so an address the Mac had there before is distrusted for 2 s, and the serial number in `/v1/props` stays the proof. Wi-Fi that is off, and a Mac without Wi-Fi, fail at once as `WifiUnavailable.off` and `.missing`, and end the recovery of a lost connection too.
- **Loss.** The connection is lost when that address leaves the Wi-Fi interface (`SCDynamicStore`, `State:/Network/Interface/<name>/IPv4`; its reports were observed in a VM on other interfaces).
- **Leave.** Take the network from the preferred ones (`-removepreferredwirelessnetwork`) and delete its password, or the Mac could join the camera by itself whenever its Wi-Fi is on. The camera's Wi-Fi off then sends the Mac back. `networksetup` stores the password in two places (found in code). `CWKeychainDeleteWiFiPassword` deletes the one in the login keychain without a question, also when another program stored it (observed in a VM). The other is behind macOS's Wi-Fi agent, which doesn't run in the VM (error 4097), so its deletion is untested. The keychain can keep its caller waiting (inferred), so leaving goes on after 3 s whatever macOS has answered. Where the removal needs an administrator the network stays preferred, and GR Photo tries again at each start.
- **No `CWInterface.disassociate`.** Whether macOS joins its own network by itself after it is unknown, and the camera's Wi-Fi off does the job. A join that worked but was followed by a camera that does not answer (local network access refused, a VPN) turns the camera's Wi-Fi off too, which a phone leaves on.
- **Still on the camera's Wi-Fi.** Without Bluetooth nothing turns the camera's Wi-Fi off and the Mac stays on it. When it still has its address there 15 s after leaving, `ComputerNetwork.stillOnCamera` says so until it is gone, for the app to tell the user what to do: connect to that camera and disconnect again, pick another network in the Wi-Fi menu, or turn the camera off.
- **Quitting** disconnects first, for 6 s at most, once the user has agreed to quit where the app asks. Flutter lets a second request to quit through while the app still answers the first, which would cut that short, so `AppDelegate.swift` refuses it. Observed in a VM with the simulated camera: Quit, closing the window (which quit the app until 2026-12-28) and logging out each turned the camera's Wi-Fi off before the app ended. So was, with the disconnect made to take 4 s, that two more requests to quit changed nothing.
- **Closing the window** leaves the app running in the Dock, as macOS apps with one window do, and disconnects as quitting does, after the same questions (design). The window goes at once and the disconnect ends behind it. Nothing links the camera while it is closed; a click in the Dock opens the window again and connects as a new launch does. The log has `windowClose.disconnect`. Observed in a VM with the simulated camera (macOS 27), also from full screen.
- **After a crash**, or a quit without Bluetooth, the next start forgets the network again: its name is kept in the app's settings from the join until the network is forgotten and the Mac is off it. If the Mac has an address in the camera's network on Wi-Fi, the start asks `/v1/props` from it and compares the network name, since other networks use the same addresses. When it is the camera, the app says that the Mac is still on it. It never turns the Mac's Wi-Fi off and on: a failure in between would leave the user without Wi-Fi.
- **Hidden or minimised, it stays connected** (observed in a VM for 45 s, with the simulated camera); only Auto-disconnect ends it, as on Android. While joined the app tells macOS it is in use, so that App Nap does not slow a download or that timer.
- **Sleep** ends both the Bluetooth and the Wi-Fi link (inferred). After waking, the missing address counts as a loss and the session recovers as after any other. Nothing keeps a Mac from sleeping during a download.

### A GR II

A GR II has no Bluetooth, so the Mac needs no pairing and no Bluetooth setting for it. The user types the network name and password the camera shows, as on a phone; GR Photo joins, checks `/v1/props` and goes on with the connection it has. The app calls it experimental wherever it is added or shown. Design, seen in a VM only where [§8](#8-testing-in-a-virtual-machine) says so:

- **Only the user joins**, with Connect, Try again or by adding it. Opening a page, choosing the camera or starting the app joins nothing. The pages say to turn the camera on and hold Effect, because its Wi-Fi is off each time it is turned on ([GR II connection §3](protocol/gr2-connection.md)).
- **Turning the camera off is what lets the Mac go.** GR Photo can't turn a GR II's Wi-Fi off, only the camera (`POST /v1/device/finish`). So everything that ends the connection asks first, with Cancel, Leave it on and Turn off: disconnecting, choosing or adding another camera, forgetting it, closing the window and quitting. A camera already lost is not asked about, and one that refuses to turn off keeps the app open and connected, for Leave it on.
- **Not used for a while** (Auto-disconnect), it is turned off without a question, as the Mac would stay offline on its Wi-Fi. A phone leaves the network and the camera on.
- **Left on**, the Mac probably stays on its Wi-Fi (inferred), and the app says so after 15 s as for any camera, with what helps here: hold Effect, or turn the camera off.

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

What GR Photo does about it:

- **Connect from the Mac's own address on the camera's network.** HTTP, the change WebSocket and live view all do (`GrHttpClient`'s `sourceAddress`). Android binds the whole process to the camera's network instead, which macOS has no equivalent for. Observed in a VM with two interfaces that both had an address in `192.168.0.0/24` and a route to `192.168.0.1`: Dart's `Socket.connect` and `HttpClient` went out on the first interface when nothing was said, and on the interface that has the source address when one was given. So binding needs no native code.
- **Check that the answer comes from the camera**: compare the serial number in `/v1/props` with the paired camera's before using anything else. An address in `192.168.0.x` does not prove the Mac is on the camera's network.
- **Say whether the Mac stays online.** `GrCameraEnvironment.computerNetwork` tells whether a connection other than Wi-Fi has a usable route, and whether one uses the camera's addresses, and changes as cables come and go (observed in a VM by turning Ethernet off and on and adding an interface in `192.168.0.x`). It asks `NWPathMonitor` for a path without Wi-Fi and without VPNs: a Mac always has some `utun` interfaces with a router (observed in a VM), which say nothing about being online. A usable route is not the internet: Ethernet to a router that is offline itself counts as online too. While joined, the sidebar says either that the Mac is offline until it disconnects, or that it is still online over another connection (design; what kind of connection is not known, so it isn't named).
- **Only the user joins** (design). The Mac leaves the network it is used on for the camera's, so the app links Bluetooth by itself but joins the Wi-Fi only when Connect is pressed, also with another connection that keeps the Mac online. Until 2026-12-30 it joined by itself in that case and asked in the others.
  - The Library, and Shoot in live view, say "Not connected to the camera's Wi-Fi" with Connect, and without photos to show also what joining does to the internet. The camera is not woken meanwhile. Connect pressed while Bluetooth is being linked joins once it is.
  - Opening a page or choosing it again, a camera switched off and on, a window shown again and a new start join nothing.
  - A Wi-Fi lost in use is still got back by the session, which gives up after a few attempts, or sooner when Bluetooth is gone as well. That ends with Connect again, also while the window is hidden.
- **Say why a join failed** where it is known: Wi-Fi off, no Wi-Fi, or another connection with an address in `192.168.0.x`, which may not be the reason but is worth ruling out first.
- **Quitting during a download asks first** (design), as it leaves the camera's Wi-Fi. The queue is kept for the next run.

**Local network access** is a permission of its own in macOS. A program without it gets "No route to host" (`errno` 65) at once for every address on the local network, the camera's included, while programs run as root are let through (observed in a VM with a command-line tool). GR Photo names the reason in its `Info.plist` and got through in the VM without a question (§8). On a real Mac macOS may ask when the app first talks to the camera, and a refusal would look like a camera that does not answer (inferred).

## 6. Distribution

- **A direct download and Homebrew, not the Mac App Store** (design). The prototype had to run outside the App Sandbox to use `networksetup`, and the App Store requires the sandbox. Pairing needs root as well.
- **Signed with a Developer ID and notarized.** Every release puts a disk image on the GitHub releases page: `tool/sign_macos_app.sh` signs, `tool/notarize_macos_dmg.sh` has Apple notarize it. Notarization does not require the sandbox, but it does require the hardened runtime. The app needs none of that runtime's exceptions: the optimised build signed ad hoc with it paired, joined, downloaded and showed live view in a VM with the simulated camera (observed, macOS 27.2, 2026-12-30). Library validation was off there, as an ad hoc signature names no team. The administrator prompt (§3) under the hardened runtime has not been tried.
- **The credentials.** Apple's notary service takes the App Store Connect key the iOS releases use. Signing needs a Developer ID Application certificate, which only the account's holder can make; signing with a cloud-managed one is said to fail with an App Store Connect key, a known bug (reported, 2025; [Apple's forum](https://developer.apple.com/forums/thread/776036)).
- **Homebrew:** the cask `gr-photo` in our own tap, `jeph/homebrew-tap`; the main cask repository has its own acceptance rules. `tool/update_homebrew_cask.sh` points it at each release. It says `auto_updates`, as the app replaces itself.
- **Updates** come through [Sparkle](https://sparkle-project.org) 2.11.2 from `appcast.xml` on the latest GitHub release, signed, like the disk image, with an EdDSA key of our own beside Apple's signature. `UpdatesPlugin.swift` is Sparkle's user interface as well as its delegate, so what the user sees is Settings › About. An update found by itself is downloaded in silence and installed when the app quits; quitting takes the app's own path, so it asks about a running download and leaves the camera's Wi-Fi first. On the camera's Wi-Fi there is no internet: a check that failed runs again when the app comes to the front, as Sparkle itself would wait a day.
- Observed in a macOS 27.2 VM with ad hoc signed builds and a feed on the host (2026-12-31): an update found at launch installed on quitting; Install and restart opened the new version; an image with one bit changed and a feed changed after signing were both refused; an app opened from its disk image said it has to be moved. A check made while the feed was away ran again once the app came to the front. `brew install --cask jeph/tap/gr-photo` installed 0.0.27 there, which macOS accepted as notarized. Not seen: an update between two notarized releases, and one while a camera is connected.

## 7. Risks and what to settle first

The main risk is that the setting is undocumented and Apple can remove it in any release. It was present in macOS 27.0.1 and 27.2.1. If it went, existing pairings would probably keep working and new ones could not be made (inferred), so the app should stop before pairing when the override does not take effect.

The root step works in a VM: one approval sets the override, stays while the user pairs and restores it, also after a cancel, a timeout and an app that is killed, and the launch check finds what a killed root process left (§3).

The app is complete and its flows pass against the virtual camera, and for a GR II against its emulator. What is left needs a real Mac with a camera.

### What has been seen

**Observed** 2026-12-27: GR IV HDF, fw 1.21, macOS 27.3, the optimised dev build, with Ethernet connected.

- **Pairing** (steps 5 and 8) worked the first time. The setting was on about 3 s after the approval, was put back after pairing, and the connection made after that, which proves the pairing lasts, held at once.
- **Wi-Fi** (step 16): four joins, each 20 to 24 s after the Wi-Fi-on write. The photos were listed and live view ran.
- **Staying online over Ethernet** (step 25): the app saw it and asked nothing.
- **Turning the camera off and on over Bluetooth** (step 13): the first connection to the off camera failed each time with "Failed to encrypt the connection", and the second held after about 7 s.
- **Looks** (step 15): with the camera nearby, off and not linked, opening the page sent it nothing: the log had only advertisements for the 15 s watched. Connect linked it, turned it on and read the three Custom slots, within the 20 s until the page was looked at. No look has been loaded from a Mac.
- **Quitting** (step 20) turned the camera off or its Wi-Fi off, as it should.
- **A new build is a new app to macOS** when it is signed ad hoc: it asks for Bluetooth again, and the app waits at "Connecting…" until it is allowed.
- **The camera refused to turn its Wi-Fi on** from one start until the next, for a reason not known: [connection lifecycle](protocol/connection-lifecycle.md#when-the-camera-refuses).

### The first test, in order

The order goes from what changes nothing to what changes most, and each step relies on the ones before it. Stop at the first step that fails and keep the log; if that leaves the Bluetooth setting on, turn it off first (below).

What this writes to the camera: its clock and its list of paired devices; the drive mode, which the self-timer of step 14 changes; the exposure value changed in step 18; and a Custom slot if step 15 loads one. Steps 14 and 18 also add pictures to the card. Note the drive mode and the exposure values before those steps and set them back afterwards.

**Before.** Use the dev build, whose debug log is on from the start: `cd app && flutter build macos --debug`, then open `app/build/macos/Build/Products/Debug-dev/GR Photo Dev.app`. Have a mouse, keyboard or headphones paired with the Mac, a charged camera with a few photos, and the Mac on its usual Wi-Fi without Ethernet or a VPN. Delete this Mac from the camera's Paired Devices and the camera from the Mac's Bluetooth settings if either has the other. Write down the output of `defaults read /Library/Preferences/com.apple.MobileBluetooth.debug`; "does not exist" is the usual one. After each part, Settings › About › Export log saves the log. It holds the camera's Wi-Fi password and serial number, so keep it off the repository (Personal data in `AGENTS.md`).

**If the Bluetooth setting stays on.** The app then says "The temporary Bluetooth setting is still on", or offers to put it back at the next start after a crash or a power cut. Have a built-in or wired keyboard and pointer at hand, since Bluetooth ones drop.

- Choose **Turn it off** in the app, or start the app again and accept its offer.
- Only if that fails, quit the app and do it by hand. These touch that one key and leave any others of the `LE` section alone. If there was no value before:

  ```sh
  sudo /usr/libexec/PlistBuddy -c 'Delete :LE:OverrideInitiatorKeys' /Library/Preferences/com.apple.MobileBluetooth.debug.plist
  ```

  If it had one, put that number in place of `N`:

  ```sh
  sudo defaults write /Library/Preferences/com.apple.MobileBluetooth.debug LE -dict-add OverrideInitiatorKeys -int N
  ```

  Then restart Bluetooth, without which the setting stays in effect, and check with `defaults read` as in step 7:

  ```sh
  sudo killall bluetoothd
  ```

**A. Bluetooth scan.** Nothing changes yet.

1. Switch the camera on and choose Add a camera. macOS asks for Bluetooth; allow it. The camera must be listed with its model and serial number within about 10 s.
2. Switch the camera off with Action Mode set to stay on when it is off. The list must say that it is off, and that it is on again once it is.
3. Cancel, choose Add a camera again, and check that it is found again.

**B. The setting, without pairing.** Choose the camera and Continue. Look at the page about other devices, and approve macOS's prompt.

4. How does the prompt read, and does Touch ID work in it? Cancel it the first time: nothing may have changed, and the sheet must say so. Approve it the second time.
5. The log must show the lines of the root process in this order: `pid`, `before none`, `bluetoothd <number>`, `on`. How long from approval to `on`? `notInEffect` means that it did not find the log line of the real `bluetoothd`: pairing can't go on, and the design has to change.
6. Do the mouse, keyboard and headphones drop and come back by themselves? Does the sheet move on to Execute Pairing by itself, and how long is Bluetooth away?
7. Choose Cancel **without pairing**. The sheet must say that the settings are back, the log must end with `restored`, and in the output of `defaults read` `OverrideInitiatorKeys` must be gone, or have its old value if it had one. `{ }` is right too where the domain did not exist before: an empty file stays behind (§3). The other devices drop once more and must come back.

**C. Pairing.** Repeat Continue and the approval, open Execute Pairing on the camera and choose Pair.

8. Accept the code in macOS's window, then OK on the camera. The steps must reach "Connecting to … again", which is the proof that the pairing lasts, and then say that the camera is paired. The log must say `restored` before that connection. `proofFailed` means that the reconnect is the problem and not the pairing.
9. Check the setting with `defaults read` again, as in step 7, and that the other devices still work.

**D. Bluetooth only.** Leave Connect in the Library alone: the Mac must stay on its own network.

10. The camera's page shows Bluetooth as connected, the battery and the shots left.
11. Quit the app and open it again: it must link by itself.
12. Restart the Mac and do the same. Nobody has tried this yet.
13. Switch the camera off with the button on its page, then on again. The first connection to an off camera may fail and the second hold (§4).
14. Shoot › Remote: take a picture with a click and with Space, with and without the self-timer, and cancel one. Set the self-timer back.
15. Looks: without a link to the camera nothing connects until Connect is pressed; then the three Custom slots appear with their names. Load a look into a slot only if its content may be replaced.

**E. The camera's Wi-Fi.** The Mac goes offline from here until it disconnects.

16. Open the Library and press Connect. How long does it take, does macOS ask for anything (a password, local network access), and what does each `networksetup.done` line say? A `Could not find network` or two before the join are expected.
17. The photos are listed with previews; open a RAW, a JPEG and a movie. Download one of each, then several at once, and open them in the Finder.
18. Shoot › Live view: the picture, focusing by a click, changing an exposure value, a picture. Set the value back.
19. Choose Disconnect Wi-Fi in the sidebar. How long until the Mac is back on its own network by itself? The camera must be gone from the known networks in System Settings › Wi-Fi and from Passwords. What does `deletePasswords.done` say for `user`, which can't be tested in a VM? Does macOS leave the network already when it is removed, before the camera's Wi-Fi goes off? The log must not say `stillOnCamera: true` afterwards.
20. Join again and quit the app with ⌘Q: the log must have `exit.disconnect`, and the Mac must return to its own network. The same with the window's close button: the log must have `windowClose.disconnect`, the app must stay in the Dock, and a click there must bring the window back and link the camera over Bluetooth only.

**F. What goes wrong in use.** Only once A to E work.

21. Switch the camera off while the Library is open and on again, and carry it out of reach and back. The app must notice, say so, and join again only with Connect.
22. Force the app to quit while it is on the camera's Wi-Fi, and start it again. It must say that the Mac is still on a camera's Wi-Fi, and connecting and disconnecting again must bring the Mac back. The same with Bluetooth turned off before quitting.
23. Close the lid during a download and open it a minute later: is the loss noticed, and does the download carry on?
24. Refuse local network access in System Settings › Privacy & Security and join: what does the app show?
25. With Ethernet connected: the page beside Connect says that the Mac stays online, nothing joins without it, the sidebar says that the Mac stays online, and it does, with Ethernet above Wi-Fi in the service order and below it. Again with a network whose router is `192.168.0.1`.
26. With a common VPN on: does the camera's traffic get through?
27. Force the app to quit at the page about Execute Pairing: the setting must be put back within seconds, and nothing may be offered at the next start.

**G. Other Macs, cameras and settings.** As they become available: the camera set to WPA3 and 5 GHz; a GR III or GR IIIx, whose pairing from a Mac nobody has tried; a user who is no administrator and types another one's name; a Mac that requires an administrator password for system-wide settings, both joining and disconnecting; macOS before 27; and a build signed with a Developer ID, whose prompt reads differently. System Integrity Protection was off in the VM, so part B on any normal Mac is its test.

**H. A GR II.** Nobody has connected one to a Mac. Add it with the name and password it shows, then: does the Mac join, and stay on its network? After Turn off, does the Mac go back to its own network by itself, and how soon? After Leave it on, does it stay on the camera's, and does the app say so? Do live view, focus, the shutter and a download work? With Ethernet connected, does the Mac stay online?

Record the answers with the date, body, firmware and macOS version, here and in the [results log](hardware-validation.md#4-results-log).

## 8. Testing in a virtual machine

A macOS build can be tested in a Tart VM against the virtual camera (`AGENTS.md`, Virtual camera). Pairing with a camera and joining its Wi-Fi need a real Mac: in a macOS 27.2 VM under Tart 2.43.0, the Bluetooth controller is an Apple virtual one that is off and has no address, and the only network ports are Ethernet (observed, 2026-12-26). The VM's address was `192.168.64.x` and the host's on that network `192.168.64.1`, so the camera program on the host listens there (`--bind 192.168.64.1`). GR Photo in the VM reached it, and macOS showed no local network prompt (observed, 2026-12-26). `tool/virtual_camera_test.sh macos` pairs, downloads and recovers from losses this way.

A GR II is tested there with its emulator (`AGENTS.md`, Standalone GR II emulator), `--bind 192.168.64.1` and `httpd.acceptedHosts` set to `null`, and an app built with `--dart-define=GR_DIRECT_HTTP=http://192.168.64.1:<port>`, for which every Wi-Fi join succeeds at once. Observed that way on 2026-12-31 (macOS 27 VM, emulated firmware 3.00): adding it, also with its Wi-Fi off at first; the photo list, a photo and a download; live view, focus lock and a shot; the question on disconnecting, quitting and closing the window, with the emulator off after Turn off and on after Leave it on; no join after a restart; and connecting again. What the Mac's own Wi-Fi does can't be seen there.

What macOS showed about building and testing there (observed, same day): a tar streamed through `tart exec` broke off each time, and Tart's shared folder does not keep symbolic links, which every framework in an app has, so `tool/macos_vm.sh` puts a tar in the shared folder. The app Flutter builds is signed ad hoc and runs in the VM.
