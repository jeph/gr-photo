# GR Photo privacy policy

Last updated: 31 December 2026

GR Photo is an app for Ricoh GR cameras. It pairs with your camera over Bluetooth (or connects directly over Wi-Fi for a GR II), connects to the camera's own Wi-Fi network, and lets you browse and download your photos and videos and shoot remotely. If you turn geotagging on, it also uses your phone's location to add the place to your photos (see Your location below). GR Photo has no accounts, no analytics, no advertising and no crash reporting. It sends nothing to the developer. The only thing it fetches from the internet is the map of where a photo was taken, from OpenFreeMap (see The map below); the standalone Android APK and the Mac app also get their own updates from GitHub. This policy speaks of your phone; what is different on a Mac is under GR Photo on a Mac.

## What GR Photo keeps on your phone

GR Photo keeps the following in its own app storage on your phone:

- Your settings: the theme, the language if you chose one, whether GR Photo connects to your camera when it is nearby, the auto-disconnect time, the name of the album your downloads are saved to if you changed it, the folder your downloads are saved to if you chose one (its name and what your phone needs to find it again), the Shoot mode you used last and whether debug logging is on.
- Your paired cameras: the name you gave each one, its model, serial number, firmware version, Bluetooth name and address (for Bluetooth cameras), the identifier your phone uses for it, when you paired or added it, whether your phone has already joined its Wi-Fi, whether Live geotagging, Background geotagging and Sync camera clock are on for it, whether its Store Location Info setting still has to be changed to match, and for a Wi-Fi-only camera (GR II) the camera's Wi-Fi network name and password you entered.
- A record of your downloads: which files from which camera you have saved, with the date and size the camera reported for each (so GR Photo notices when a camera later holds a different file under the same name), and downloads still waiting.
- Your saved looks: the name you gave each one, its Image Control settings, where it came from (a photo's file name or a Custom slot) and, for a look saved from a photo, a smaller copy of that photo, which way up it was taken and the Image Control settings it was taken with.
- Copies of what your cameras sent, so the Library opens quickly: the list of files on each camera with their date, size and orientation, thumbnails and previews, videos you played, and files that are still being downloaded. These are kept in the app's cache, which your phone may clear when it needs space. GR Photo keeps the thumbnails and previews of all your cameras to 256 MB and the videos you played to 1 GB: when they grow past that, it deletes the ones you looked at or played longest ago first, and fetches them from the camera again when you open them. It does not delete what is on screen, a video while it is open or a video still being copied.
- Your location history, while background geotagging is on for a camera (see Your location below).
- The parts of the map you have looked at (see The map below).
- In the standalone Android APK, your update preferences, the last check time, details of the latest update and whether you have been told about it, the language of the update notification in the form of its text, and the downloaded update in the app's cache. GR Photo removes old update files when it finds a newer release or starts after an update.
- The debug log, when it is on (see below).

For cameras with Bluetooth (GR III and GR IV series), GR Photo reads your camera's Wi-Fi password from the camera over Bluetooth each time it connects and passes it to your phone's Wi-Fi system to join the camera's network; the password is not saved with your paired cameras. For a GR II, which has no Bluetooth, GR Photo saves the Wi-Fi network name and password you enter in its app storage on your phone so it can rejoin later, and removes them when you forget the camera. While debug logging is on, the password is written to the debug log on your phone, like the rest of the exchange with the camera (see below).

Photos and videos you download are saved to your phone's photo library, in an album called GR Photo unless you give it another name in Settings: on iOS an album in Photos, on Android a folder of that name under Pictures. If you turn on Save to a folder in Settings, they are saved as files in the folder you choose with your phone's folder picker instead, and not in your photo library. That folder can belong to another app, such as a cloud storage app; what that app does with the files, uploading them included, is up to it and its own privacy policy. While background geotagging is on for the camera they come from, GR Photo adds a location to a photo that has none before it saves it (see Your location below). Once saved they are yours and are managed by your photo app or the app the folder belongs to; GR Photo does not change or delete them.

The demo version of GR Photo uses a simulated camera with sample photos included in the app. It keeps its data apart from that of real cameras.

On Android, GR Photo turns off backup to your Google account. When you move to a new Android phone with a cable or Wi-Fi transfer, Android can still copy GR Photo's data, including the debug log, to the new phone. On iOS, GR Photo leaves all of its data out of your iCloud and computer backups.

## Your location

GR Photo does not use your phone's location unless you turn one of its two kinds of geotagging on for a camera. Both are off until you do, and your location goes to your camera and into your own photos. One more thing depends on it: when you look at the details of a photo that background geotagging has a place for, the map of the area around that place is fetched from OpenFreeMap (see The map below). Nothing else of your location leaves your phone.

Live geotagging is a switch on a camera's card under Cameras. GR cameras have no GPS, so while the camera is switched on and linked over Bluetooth, GR Photo finds your phone's precise location and sends it to the camera: latitude, longitude, altitude and the time the location was taken. The camera saves it in the photos you take and keeps it for up to ten minutes after the last one it was sent. Turning Live geotagging on also turns on Store Location Info in the camera's menu, and turning it off turns that off, which makes the camera forget the location. GR Photo finds your location while the camera is on and Store Location Info is on, and for five minutes after the camera is switched off or goes out of reach, so that a location is ready if you switch it on again soon; after that it does not until the camera is back. Live geotagging starts once you have opened GR Photo, carries on while you use another app or lock the phone, and on Android shows a notification with a Stop button while it does. GR Photo does not start by itself when you switch the camera on. GR Photo does not keep the locations it sends to the camera, unless background geotagging is on for a camera as well.

Background geotagging, a switch in each camera's details, is the hands-free kind. While it is on for at least one camera, your phone records where it is from time to time, also while GR Photo is closed, and GR Photo keeps these places with their times as a location history on your phone, together with the locations live geotagging takes. A place is recorded when your phone has moved a fair distance or stayed somewhere for a while, so the history is coarse. When you download a photo that has no location from a camera that has background geotagging on, GR Photo writes the place recorded closest to the time the photo was taken into the photo before saving it; a location the camera saved is never replaced. Each entry is deleted after 90 days. The history stays in GR Photo's app storage, is in no backup, and is never sent anywhere, the camera included. Turning background geotagging off for every camera stops the recording and keeps what was recorded until it is 90 days old or you delete it (see Deleting your data).

While Sync camera clock is on for a camera, which it is unless you turn it off and always is with background geotagging, GR Photo reads the camera's clock and sets it to your phone's time when the two differ.

## The map

When you open a photo's details, in the Library or after taking it in live view, GR Photo shows a map of where the photo was taken if it knows the place. That is the location the camera saved with the photo. For a photo without one, while background geotagging is on for the camera, it is the place in your location history recorded closest to the time the photo was taken, which is the place GR Photo writes into the photo when you download it. A photo with neither has no map, and videos have none.

The map is not included in the app. GR Photo fetches the pieces of it around that place (map tiles and the fonts of its labels) over the internet from OpenFreeMap (openfreemap.org), a free map service that serves OpenStreetMap data. A request names a square of the map about a kilometre across or larger, not the place itself, and carries what every internet request does: your phone's IP address. With it go only the name GR Photo and what kind of data it asks for: no coordinates, no photo or file name, nothing about your camera, and nothing that identifies you or your phone. From these requests OpenFreeMap can tell that someone at your IP address looked at a map of that area. What OpenFreeMap keeps is described in its own privacy policy at openfreemap.org/privacy.

The map is fetched over your phone's internet connection. While your phone is on the camera's Wi-Fi, which has no internet, that is usually mobile data. Without an internet connection you only see the maps GR Photo still keeps.

GR Photo keeps the pieces it fetched in its app storage, up to about 50 MB with the oldest replaced first, so that a map you have seen can be shown again without fetching it. They stay on your phone.

## What GR Photo sends, and to whom

GR Photo makes the following connections.

- Over Bluetooth, to pair with the camera, find it nearby, wake it, turn on its Wi-Fi, read its Wi-Fi network name and password, work as a remote shutter with its shooting settings, read and write the looks in its Custom slots C1 to C3, read and set its clock and, while Live geotagging is on for the camera, send it your phone's location and turn its Store Location Info setting on or off. When pairing, GR Photo gives the camera your phone's name, which the camera shows in its list of paired devices. On Android this is the device name you set; on iOS it is the model, such as iPhone.
- Over the camera's own Wi-Fi network, to list, preview and download your photos and videos, show the camera's live view and shoot. These requests go only to the camera, at the address 192.168.0.1 on its network.
- Over the internet with OpenFreeMap, to fetch the map of where a photo was taken (see The map above).
- Only in the standalone Android APK and on a Mac, over the internet with GitHub for app updates. The Google Play and iOS apps leave updates to the store.

The standalone APK checks GitHub for new releases about once a day, including in the background. It downloads updates automatically on unmetered Wi-Fi. You can turn off automatic downloads or all automatic checks under Settings › About › App updates. You can also check and download manually, which can use mobile data. GitHub and its download servers receive your IP address, the app name and, for a download, the version requested. GR Photo sends no camera information, photos, location or device identifier with these requests. GitHub describes what it keeps in its General Privacy Statement at docs.github.com.

GR Photo makes no other network connections. It sends nothing to the developer. Its own fonts and license texts are included in the app.

## The debug log

The debug log helps find bugs. While it is on, GR Photo records every exchange with your camera in full, along with the app's own messages and errors. The log therefore contains your camera's serial number, its Bluetooth name and address, its Wi-Fi network name and password, the names, dates and sizes of the files on the camera and your phone's name. While Live geotagging is on for a camera, it also contains every location your phone took for the camera and every location sent to it. It does not contain your location history, your photos or your videos.

Debug logging is off unless you turn it on, under Settings, Debug log, Enable debug logging. It is on by default only in GR Photo Dev, the test version of the app. The log is limited to about 50 MB; the oldest entries are deleted first.

The log stays on your phone. On iOS it is in GR Photo's app storage. On Android it is in GR Photo's folder under Android/data, which developer tools on a computer connected to the phone can also read. It is not in backups, except that Android can copy it when you transfer to a new phone (see above); clear the log first if you don't want that. Otherwise it leaves your phone only if you tap Export log and choose where to send it in the share sheet; the app you choose then handles it under its own terms. Because the log contains your camera's Wi-Fi password, share it only with someone you trust, such as the developer when you report a bug.

## Permissions

On Android, GR Photo asks for or uses:

- Nearby devices (Bluetooth scan and connect), to find, pair with and control your camera. GR Photo tells Android that it does not use Bluetooth scans to work out your location.
- Wi-Fi and network access, to join the camera's Wi-Fi network, which Android asks you to approve, to check that the phone is on it, to send the camera's traffic over it and to send the requests for the map over your internet connection instead.
- Internet, which Android requires for any network connection. GR Photo uses it to talk to the camera, fetch the map and, in the standalone APK, get app updates.
- Only in the standalone APK, permission to install apps from this source, requested when you choose to install an update. GR Photo uses it only for its own updates. Android asks you to confirm installation.
- Location, only when you turn Live geotagging or Background geotagging on. Live geotagging needs precise location; with approximate location alone it sends nothing, because that can be kilometres off. Allowing location all the time is needed for background geotagging only; live geotagging works with location allowed while the app is in use.
- Notifications, to show a running download with its progress and buttons to pause or cancel it while you use another app, to show that live geotagging is running, with a Stop button, and to show that your phone is on a camera's Wi-Fi, with a Disconnect button. Android asks you to allow them the first time you download a photo or turn Live geotagging on. If allowed, the standalone APK can also notify you about new versions. Downloads and geotagging run whether or not you allow notifications.
- Running in the background and keeping the phone awake, only while downloads run or live geotagging is sending locations to a camera that is on, so that they carry on when you leave GR Photo or lock the phone.
- Being left out of battery optimisation, which Android asks you about when you turn Live geotagging on. Some phones pause apps while the screen is off; with this allowed, GR Photo still notices the camera being switched on then. Live geotagging works either way once the screen is on.
- Starting when the phone restarts, to set up recording of the location history again while background geotagging is on for a camera. In the standalone APK, Android can also resume scheduled update checks and downloads after a restart.

Saving photos and videos to Pictures needs no permission on the Android versions GR Photo runs on. Saving to a folder you chose needs none either: choosing the folder in Android's folder picker gives GR Photo access to that folder, which it uses only to add what you download. Turning Save to a folder off, or choosing another folder, gives the access up.

On iOS, GR Photo asks for:

- Bluetooth, to find, pair with, wake and control your camera. While Live geotagging is on for a camera, GR Photo also uses Bluetooth after you leave the app, to go on sending your location to that camera.
- Location, only when you turn Live geotagging or Background geotagging on. Live geotagging needs precise location; with approximate location alone it sends nothing, because that can be kilometres off. Always is needed for background geotagging only; with While Using the App, live geotagging starts when you open GR Photo and carries on after you leave it, and iOS shows its location indicator while it does.
- Local network, to talk to the camera over its Wi-Fi network.
- Photos, to save the photos and videos you download to its album (GR Photo, or the name you chose in Settings). iOS lets an app keep an album only with full access to your library, so that is what GR Photo asks for. It uses the access only to add what you download and to find the album by its name; it does not look at, change or delete your other photos and videos. If you allow limited access or Add Photos Only instead, GR Photo still saves what you download, outside the album. While Save to a folder is on, GR Photo does not use Photos: choosing the folder in the iOS folder picker gives GR Photo access to that folder, which it uses only to add what you download, and turning Save to a folder off, or choosing another folder, gives the access up.
- Joining the camera's Wi-Fi network, which iOS asks you to approve. GR Photo also reads the name of the Wi-Fi network your phone is on, only to check that it has joined the camera.

On iOS, GR Photo shows two things on the Lock Screen and in the Dynamic Island while you use another app: that live geotagging is running, with the camera's name and a Stop button (iOS 17 and later), and a running download (iOS 26 and later). Neither needs a permission. You can turn Live Activities off for GR Photo in the Settings app; downloads and geotagging run either way.

GR Photo does not use your phone's camera, microphone or contacts, and it uses your location only for geotagging and for the map of where a photo was taken, as described under Your location and The map. It shows notifications only on Android.

## Deleting your data

- Forget camera, on the camera's page under Cameras, removes the camera from GR Photo's paired cameras and deletes what GR Photo keeps about it: the cached file list, thumbnails, previews and videos of that camera, its downloads still waiting and the record of its files you saved. Photos and videos you saved to your photo library or to a folder stay there, and so do your saved looks, including those saved from that camera. The debug log is not changed; Clear log deletes it. Your phone's Bluetooth settings may still list the camera, and the camera may still list your phone; you can remove those entries in the phone's Bluetooth settings and on the camera.
- Delete, in a saved look's menu under Looks, removes the look and its copy of the photo from your phone. Looks you loaded into the camera's Custom slots stay on the camera.
- Delete location history, under Settings, Location, deletes the location history from your phone. Photos you already downloaded keep the location they were given.
- Clear log, under Settings, Debug log, deletes the debug log from your phone.
- The parts of the map kept on your phone have no button of their own: clearing GR Photo's storage in your phone's settings, or uninstalling GR Photo, deletes them.
- Uninstalling GR Photo deletes everything GR Photo keeps on your phone, including the location history, the parts of the map and the debug log. Photos and videos you saved to your photo library or to a folder stay there.

## GR Photo on a Mac

On a Mac, GR Photo keeps the same things on your Mac as on a phone, with these differences.

- It does not use your location and has no geotagging, so it keeps no location history. The map of where a photo was taken, beside a photo in the Library, works as described under The map, over the connection your Mac has, and only for photos the camera saved a location with.
- While it is open, it checks GitHub for a new version about once a day, downloads it and installs it when you quit. You can turn off the downloads or all automatic checks under Settings › About, and check there yourself. GitHub and its download servers receive your IP address, the app's name and version and, for a download, the version requested. GR Photo sends no camera information, photos or device identifier with these requests. The map and its own updates are the only things it fetches from the internet. It keeps your choices, the time of the last check and the version it found in its preferences, and a downloaded update in the Caches folder until it is installed.
- It also keeps these settings: how the Library shows your photos and how large, whether the details beside them are shown and how wide they are, and whether the sidebar is collapsed.
- Downloads are saved as files in a folder called GR Photo in your Pictures folder, or in the folder you choose in Settings, and not in Photos.
- GR Photo keeps its settings, paired cameras, looks, record of downloads, the parts of the map it fetched and debug log in the Application Support folder of your user account's Library, a few notes for itself in its preferences there, and copies of what your cameras sent in the Caches folder there. Other apps you run on your Mac can read these files. Time Machine and other backups of your Mac can include them, apart from the caches, which Time Machine leaves out. That includes the debug log; clear it first if you don't want that.
- When you pair a camera, macOS asks for an administrator's password. macOS checks it, and GR Photo never sees it. With that approval GR Photo turns on a Bluetooth setting of macOS that covers the whole Mac, called OverrideInitiatorKeys, pairs the camera, and puts the setting back as it was. This restarts Bluetooth twice. Until the setting is back, GR Photo keeps a note that it turned it on, with the value it had before, so that it can offer to finish if it was interrupted.
- To join the camera's Wi-Fi, GR Photo gives macOS the network's name and password, and macOS saves both among its known networks and in your keychain. When GR Photo leaves the Wi-Fi it removes the network and the password again. It keeps the network's name in its preferences until that is done and your Mac is off the network, so that it can finish after it was closed early. On a Mac where only an administrator may remove a network, macOS can go on listing the camera's.
- When pairing, GR Photo gives the camera the name Mac, not the name of your Mac.
- macOS asks you to allow Bluetooth, and can ask you to allow GR Photo to find devices on your local network. GR Photo uses both only for your camera. It asks for no other permission.
- The debug log stays in the Application Support folder unless you export it and choose where to send or save it.
- Moving GR Photo to the Trash does not delete what it keeps in your Library folder. Forget camera, Delete in a look's menu and Clear log delete it as on a phone. To delete everything, also delete the folders and the preferences file named io.jeph.grphoto in Application Support, Caches and Preferences in your Library folder. Your downloads stay where they were saved.

## Children

GR Photo is not directed at children. It sends no personal information about anyone, children included, to the developer. The only requests to third parties are for maps and, in the standalone Android APK and on a Mac, app updates.

## Contact

If you have a question about this policy or about GR Photo, contact jeph, GR Photo's developer, by opening an issue in GR Photo's GitHub repository, jeph/gr-photo, at github.com/jeph/gr-photo.

## Changes to this policy

When GR Photo changes what it keeps on your phone or Mac, what it sends or the permissions it asks for, this policy is updated in the next version of the app and the date at the top changes.
