# GR Photo on macOS: pairing, Wi-Fi and distribution

A design for a macOS version of GR Photo. `app/macos` has the desktop layout (`AGENTS.md`, Desktop layout). The camera layer's part of pairing (§3) and of the Wi-Fi (§5) are built and tried in a virtual machine, not yet on a real Mac with a camera. The hard part is pairing, because a Mac that pairs normally can never reconnect to the camera. The design pairs with a macOS debug setting switched on for that one pairing, then puts the Mac back as it was.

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

A design, built in the camera layer: `GuardedPairingRun` does the steps and `LeftoverPairingSetting` the check at launch (`packages/gr_camera/lib/src/guarded_pairing.dart`). How the root process works is below.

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

What this section calls **found in code** was read in the `networksetup` and CoreWLAN of macOS 27, and **observed in a VM** was run in a macOS 27.2 VM, which has no Wi-Fi (§8), both on 2026-12-26. No join of GR Photo's own has run against a camera yet: everything about it is a design until then.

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
- **The current network's name needs Location access**, which GR Photo doesn't ask for on a Mac, so it never knows the name. Nothing depends on it: an unknown name leads to a join, which the camera's `/v1/props` then confirms.

### What GR Photo does on a Mac

`MacWifiControl` (Dart) runs `networksetup`; `HostNetwork.swift` tells it about the Mac's connections. Design, untested with a camera:

- **Join.** Repeat `networksetup` until the time is over, a second apart. A join succeeds when the Wi-Fi interface has an address in `192.168.0.0/24`; without one after 15 s it is tried again. A home network can use the same addresses, so an address the Mac had there before is distrusted for 2 s, and the serial number in `/v1/props` stays the proof. Wi-Fi that is off, and a Mac without Wi-Fi, fail at once as `WifiUnavailable.off` and `.missing`, and end the recovery of a lost connection too.
- **Loss.** The connection is lost when that address leaves the Wi-Fi interface (`SCDynamicStore`, `State:/Network/Interface/<name>/IPv4`; its reports were observed in a VM on other interfaces).
- **Leave.** Take the network from the preferred ones (`-removepreferredwirelessnetwork`) and delete its password, or the Mac could join the camera by itself whenever its Wi-Fi is on. The camera's Wi-Fi off then sends the Mac back. `networksetup` stores the password in two places (found in code). `CWKeychainDeleteWiFiPassword` deletes the one in the login keychain without a question, also when another program stored it (observed in a VM). The other is behind macOS's Wi-Fi agent, which doesn't run in the VM (error 4097), so its deletion is untested. The keychain can keep its caller waiting (inferred), so leaving goes on after 3 s whatever macOS has answered. Where the removal needs an administrator the network stays preferred, and GR Photo tries again at each start.
- **No `CWInterface.disassociate`.** Whether macOS joins its own network by itself after it is unknown, and the camera's Wi-Fi off does the job. A join that worked but was followed by a camera that does not answer (local network access refused, a VPN) turns the camera's Wi-Fi off too, which a phone leaves on.
- **Still on the camera's Wi-Fi.** Without Bluetooth nothing turns the camera's Wi-Fi off and the Mac stays on it. When it still has its address there 15 s after leaving, `ComputerNetwork.stillOnCamera` says so until it is gone, for the app to tell the user what to do: connect to that camera and disconnect again, pick another network in the Wi-Fi menu, or turn the camera off.
- **Quitting** disconnects first, for 6 s at most, once the user has agreed to quit where the app asks. Flutter lets a second request to quit through while the app still answers the first, which would cut that short, so `AppDelegate.swift` refuses it. Observed in a VM with the simulated camera: Quit, closing the window and logging out each turned the camera's Wi-Fi off before the app ended. So was, with the disconnect made to take 4 s, that two more requests to quit changed nothing.
- **After a crash**, or a quit without Bluetooth, the next start forgets the network again: its name is kept in the app's settings from the join until the network is forgotten and the Mac is off it. If the Mac has an address in the camera's network on Wi-Fi, the start asks `/v1/props` from it and compares the network name, since other networks use the same addresses. When it is the camera, the app says that the Mac is still on it. It never turns the Mac's Wi-Fi off and on: a failure in between would leave the user without Wi-Fi.
- **Hidden or minimised, it stays connected** (observed in a VM for 45 s, with the simulated camera); only Auto-disconnect ends it, as on Android. While joined the app tells macOS it is in use, so that App Nap does not slow a download or that timer.
- **Sleep** ends both the Bluetooth and the Wi-Fi link (inferred). After waking, the missing address counts as a loss and the session recovers as after any other. Nothing keeps a Mac from sleeping during a download.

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
- **Ask before the Mac goes offline** (design). Without such a route, a join the app starts by itself waits for a question in the page: the Library opening, live view, coming back to either. The camera is not woken meanwhile.
  - With such a route nothing is asked: at worst the Mac loses a Wi-Fi network that did reach the internet, until it disconnects. A Mac still on a camera's Wi-Fi is not asked either, as it is offline already. Before `computerNetwork` has its first value the app asks.
  - Connect for the camera's Wi-Fi, on the camera's page or beside "Not connected to the camera's Wi-Fi", and Try again are the answer themselves.
  - After Join Wi-Fi nothing asks again until the user or auto-disconnect leaves the Wi-Fi or the Bluetooth session ends: getting a lost Wi-Fi back, or a camera switched off and on, joins by itself.
  - Not now leaves the photos seen before, with Connect above them. Nothing joins by itself until the user opens a page again. A page that needs no Wi-Fi withdraws the question.
  - "Don't ask again" counts with Join Wi-Fi only: with Not now it would mean joining without a question from then on.
- **Say why a join failed** where it is known: Wi-Fi off, no Wi-Fi, or another connection with an address in `192.168.0.x`, which may not be the reason but is worth ruling out first.
- **Quitting during a download asks first** (design), as it leaves the camera's Wi-Fi. The queue is kept for the next run.

**Local network access** is a permission of its own in macOS. A program without it gets "No route to host" (`errno` 65) at once for every address on the local network, the camera's included, while programs run as root are let through (observed in a VM with a command-line tool). GR Photo names the reason in its `Info.plist` and got through in the VM without a question (§8). On a real Mac macOS may ask when the app first talks to the camera, and a refusal would look like a camera that does not answer (inferred).

## 6. Distribution (design)

- **Homebrew and a direct download, not the Mac App Store.** The prototype had to run outside the App Sandbox to use `networksetup`, and the App Store requires the sandbox. Pairing needs root as well.
- Sign with a Developer ID certificate and have Apple notarize the build. Notarization does not require the sandbox.
- Start with our own Homebrew tap; the main cask repository has its own acceptance rules.

## 7. Risks and what to settle first

The main risk is that the setting is undocumented and Apple can remove it in any release. It was present in macOS 27.0.1 and 27.2.1. If it went, existing pairings would probably keep working and new ones could not be made (inferred), so the app should stop before pairing when the override does not take effect.

The root step works in a VM: one approval sets the override, stays while the user pairs and restores it, also after a cancel, a timeout and an app that is killed, and the launch check finds what a killed root process left (§3).

Still to settle on a real Mac with a camera:

1. Does the root process find the log line of the real `bluetoothd`, and how long does that take on a Mac with a large log?
2. How long is Bluetooth away at each restart, does CoreBluetooth report it as `resetting`, and does the app hear the camera again afterwards under the same identifier?
3. Do headphones, a keyboard and a mouse paired beforehand all come back after both restarts and keep working?
4. Does the whole run pair a GR IV, and does the reconnect that proves it work as soon as Bluetooth is back?
5. Does our own GR IV HDF still reconnect after the override is removed and after the Mac restarts? The first is reported on another body and firmware; the second is unknown.
6. Does the root process work with System Integrity Protection on, which the VM has off, for a user who isn't an administrator and types another one's name, and with Touch ID?
7. What does the prompt look like for a build with a Developer ID, and on macOS versions before 27?

For the network (§5), once a Mac can join the camera, with debug logging on:

1. Does a join work with the passphrase on standard input, how long does it take after the Wi-Fi-on write, and what does each `networksetup.done` line in the log say? Once with the camera on WPA3 and 5 GHz.
2. After Disconnect Wi-Fi: is the camera gone from the known networks in System Settings and from Passwords, did macOS ask for anything, what did `deletePasswords.done` say for `user`, and how long until the Mac is back on its own network? Does removing the network alone already end the connection?
3. With Ethernet on a `192.168.0.x` network whose router is `192.168.0.1`, do the Library and live view reach the camera? A connection from the right source address left on the right interface in a VM.
4. Kill the app while it is on the camera's Wi-Fi and start it again: does the log say `stillOnCamera`, and does connecting and disconnecting again bring the Mac back? The same with Bluetooth turned off before quitting.
5. Close the lid during a download and open it a minute later: is the loss noticed, and does the download carry on?
6. Does macOS ask for local network access, and what does the app show after Don't Allow?
7. On a Mac that requires an administrator password for system-wide settings, does the join ask for one?
8. Does the Mac stay online with Wi-Fi above Ethernet in the service order?
9. What do common VPNs do to the camera's traffic, and does binding to the interface get past them?

GR III and GR IIIx pairing from a Mac is untested.

## 8. Testing in a virtual machine

A macOS build can be tested in a Tart VM against the virtual camera (`AGENTS.md`, Virtual camera). Pairing with a camera and joining its Wi-Fi need a real Mac: in a macOS 27.2 VM under Tart 2.43.0, the Bluetooth controller is an Apple virtual one that is off and has no address, and the only network ports are Ethernet (observed, 2026-12-26). The VM's address was `192.168.64.x` and the host's on that network `192.168.64.1`, so the camera program on the host listens there (`--bind 192.168.64.1`). GR Photo in the VM reached it, and macOS showed no local network prompt (observed, 2026-12-26). `tool/virtual_camera_test.sh macos` pairs, downloads and recovers from losses this way.

What macOS showed about building and testing there (observed, same day): a tar streamed through `tart exec` broke off each time, and Tart's shared folder does not keep symbolic links, which every framework in an app has, so `tool/macos_vm.sh` puts a tar in the shared folder. The app Flutter builds is signed ad hoc and runs in the VM.
