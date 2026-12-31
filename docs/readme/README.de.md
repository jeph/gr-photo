<p align="center">
  <img src="../icon.png" alt="Symbol von GR Photo" width="128" height="128">
</p>

<h1 align="center">GR Photo</h1>

<p align="center">
  <a href="https://github.com/jeph/gr-photo/actions/workflows/release.yml"><img src="https://github.com/jeph/gr-photo/actions/workflows/release.yml/badge.svg" alt="Release-Workflow"></a>
  <a href="https://github.com/jeph/gr-photo/releases/latest"><img src="https://img.shields.io/github/v/release/jeph/gr-photo" alt="Neueste Version"></a>
  <a href="../../LICENSE"><img src="https://img.shields.io/github/license/jeph/gr-photo" alt="Lizenz: MIT"></a>
  <img src="https://img.shields.io/badge/platform-iOS%20%7C%20Android%20%7C%20macOS-lightgrey" alt="Plattformen: iOS, Android und macOS">
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6833800832"><img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/de-de" alt="Laden im App Store" height="40"></a>
  <a href="https://play.google.com/store/apps/details?id=io.jeph.grphoto"><img src="../../site/public/badges/google-play-de.svg" alt="Jetzt bei Google Play" height="40"></a>
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <a href="README.fr.md">Français</a> ·
  <b>Deutsch</b> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.pt.md">Português</a> ·
  <a href="README.it.md">Italiano</a> ·
  <a href="README.nl.md">Nederlands</a> ·
  <a href="README.da.md">Dansk</a> ·
  <a href="README.sv.md">Svenska</a> ·
  <a href="README.fi.md">Suomi</a> ·
  <a href="README.pl.md">Polski</a> ·
  <a href="README.cs.md">Čeština</a> ·
  <a href="README.hu.md">Magyar</a> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="README.el.md">Ελληνικά</a> ·
  <a href="README.ru.md">Русский</a> ·
  <a href="README.th.md">ไทย</a> ·
  <a href="README.ko.md">한국어</a> ·
  <a href="README.zh.md">中文简体</a> ·
  <a href="README.zh-Hant.md">中文繁體</a> ·
  <a href="README.ja.md">日本語</a>
</p>

**GR Photo** ist eine Begleit-App für Ricoh-GR-Kameras (GR III, GR IIIx und GR IV) unter iOS,
Android und macOS. Sie zeigt die Fotos auf deiner Kamera an und lädt sie herunter, dient als
Fernauslöser mit Live-View und sammelt deine Looks für die Bildsteuerung an einem Ort. Sie soll
schnell und einfach zu bedienen sein und die Farbprofile der Kamera ordentlich verwalten: Speichere
den Look, mit dem ein Foto aufgenommen wurde, bearbeite ihn mit einer Vorschau und lade ihn in die
Individuell-Slots der Kamera.

GR Photo ist ein unabhängiges Projekt und steht in keiner Verbindung zu Ricoh. Die App spricht mit
der Kamera über ein Protokoll, das per Reverse Engineering aus Ricohs eigenen Apps und der
Kamera-Firmware ermittelt wurde; die Ergebnisse sind in [`research/`](../../research/README.md)
dokumentiert.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../screenshots/library-dark.png">
    <img src="../screenshots/library-light.png" alt="Die Mediathek: die Fotos der Kamera nach Tagen, mit Filtern für JPEG, RAW und Video" height="400">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../screenshots/looks-dark.png">
    <img src="../screenshots/looks-light.png" alt="Die Seite „Looks“: die drei Individuell-Slots der Kamera über den auf dem Smartphone gespeicherten Looks" height="400">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../screenshots/look-editor-dark.png">
    <img src="../screenshots/look-editor-light.png" alt="Der Look-Editor: eine Vorher-Nachher-Vorschau über den Reglern der Bildsteuerung" height="400">
  </picture>
  <img src="../screenshots/live-view.png" alt="Live-View: das Bild der Kamera mit Belichtungsanzeigen und dem Auslöser" height="400">
</p>

<p align="center">
  <sub>Mediathek, Looks, der Look-Editor und Live-View, im Demomodus mit der simulierten Kamera.</sub>
</p>

## Inhalt

- [Funktionen](#funktionen)
- [Voraussetzungen](#voraussetzungen)
- [Installation](#installation)
- [Verwendung](#verwendung)
- [Entwicklung](#entwicklung)
- [Mitwirken](#mitwirken)
- [Danksagungen](#danksagungen)
- [Lizenz](#lizenz)

## Funktionen

Drei Dinge stehen bei GR Photo an erster Stelle: schnell an deine Fotos zu kommen, dir nicht im Weg
zu stehen und Looks für die Bildsteuerung als etwas zu behandeln, das Verwaltung verdient.

- **Schnell.** GR Photo verbindet sich beim Öffnen über Bluetooth mit deiner Kamera, wenn sie in der
  Nähe ist. Das Öffnen der Mediathek weckt die Kamera, schaltet ihr WLAN ein und verbindet sich
  damit in einem Zug. Das WLAN bleibt danach bestehen, während du zwischen den Seiten wechselst, es
  wird also nichts zweimal verbunden und ein Download läuft weiter. Dateilisten, Miniaturen und
  Vorschauen werden auf dem Smartphone zwischengespeichert, damit die Mediathek schnell öffnet. Mit
  einer GR IV HDF und einem Android-Smartphone war eine ausgeschaltete Kamera nach etwa 13 Sekunden
  in ihrer Mediathek.
- **Einfach zu bedienen.** Ein Bildschirm zeigt deine Kameras, und Mediathek, Aufnehmen und Looks
  sind von dort nur einmal Tippen entfernt. GR Photo schaltet die Kamera ein, aktiviert ihr WLAN und
  verbindet sich für dich damit, nach dem Koppeln ist an der Kamera also nichts mehr einzustellen.
  Wenn etwas fehlschlägt, sagt die App, warum und was zu prüfen ist, und bietet „Erneut versuchen“
  an. Eine abgebrochene Verbindung kommt von selbst zurück.
- **Looks, die sich verwalten lassen.** Jedes Foto in der Mediathek zeigt die Bildsteuerung, mit
  der es aufgenommen wurde, und einmal Tippen speichert sie als Look. Looks liegen auf deinem
  Smartphone, egal von welcher Kamera sie stammen, mit ihren Einstellungen, dem Foto, aus dem sie
  entstanden sind, und einer Markierung für den Individuell-Slot, der sie enthält.
- **Ein Look-Editor mit Vorschau.** Ändere das Basisbild und jeden seiner Parameter, gruppiert in
  Tonwerte, Farbe, Details und Effekte, und sieh dir das Ergebnis an deinem eigenen Foto oder einem
  Beispielfoto an: Schiebe eine Trennlinie zwischen Vorher und Nachher, stelle beide nebeneinander
  oder tippe, um zu wechseln. Die Vorschau ist eine Annäherung an die Bildverarbeitung der Kamera,
  hergeleitet aus ihrer Firmware
  ([`research/image-control-processing.md`](../../research/image-control-processing.md)).
- **Looks in die Kamera laden.** Die Seite „Looks“ zeigt, was die Individuell-Slots C1 bis C3 der
  Kamera enthalten. Ziehe einen gespeicherten Look auf einen Slot oder wähle in seinem Menü das
  Laden in einen Slot, und die Kamera hat ihn. Das Lesen und Laden der Slots funktioniert allein
  über Bluetooth, ohne Verbindung zum WLAN der Kamera.
- **Mediathek.** Sieh dir die Fotos und Videos der Kamera nach Tagen an, filtere nach JPEG, RAW,
  Video oder „Nicht geladen“ und öffne jede Aufnahme im Vollbild mit ihren Details. Lade eine
  einzelne Aufnahme oder eine Auswahl als JPEG, RAW oder beides in ein Album „GR Photo“ in der
  Fotomediathek deines Smartphones; in den Einstellungen kannst du dem Album einen anderen Namen
  geben oder Downloads stattdessen als Dateien in einem Ordner deiner Wahl speichern. Downloads
  laufen weiter, während du eine andere App benutzt oder das Smartphone sperrst: Android zeigt sie
  in einer Benachrichtigung mit „Pausieren“ und „Alle abbrechen“, iOS 26 oder neuer zeigt den
  Fortschritt auf dem Sperrbildschirm und in der Dynamic Island. Videos werden in der App
  abgespielt.
- **Fernauslöser.** Ein großer Auslöser allein über Bluetooth, mit Selbstauslöser, Aufnahmemodus,
  Moduswahlrad, verbleibenden Aufnahmen und Akkustand. Unter Android lösen auch die Lautstärketasten
  aus.
- **Live-View.** Das Bild der Kamera über WLAN: Tippe zum Fokussieren, stelle Blende,
  Verschlusszeit, ISO und Belichtungskorrektur auf einem Wählrad mit den Werten ein, die die Kamera
  anbietet, und ändere Aufnahmemodus, Selbstauslöser, Belichtungsmessung und Bildsteuerung.
- **Geotagging.** GR-Kameras haben kein GPS. Ist Live-Geotagging für eine Kamera eingeschaltet,
  sendet GR Photo den Standort deines Smartphones über Bluetooth an sie, solange die Kamera
  eingeschaltet ist, und die Kamera speichert ihn in jedem Foto. Es startet, sobald du GR Photo
  geöffnet hast, und läuft weiter, während du eine andere App verwendest oder das Smartphone
  sperrst. Hintergrund-Geotagging ist die Alternative ohne eigenes Zutun: Das Smartphone führt einen
  90-Tage-Verlauf seiner Aufenthaltsorte, und GR Photo fügt beim Herunterladen eines Fotos den Ort
  hinzu, der zeitlich am nächsten an der Aufnahme aufgezeichnet wurde, bei JPEG- und RAW-Dateien
  gleichermaßen. Beide sind aus, bis du sie für eine Kamera einschaltest.
- **Mehrere Kameras.** Kopple so viele, wie du besitzt, und wechsle zwischen ihnen; jede lässt sich
  umbenennen oder entfernen.
- **Designs und Sprachen.** Die Designs Hell, Dunkel, Dunkelkammer, Papier und Cyanotypie sowie die
  21 Sprachen der Kameramenüs.
- **Privat.** Keine Konten, keine Analyse, keine Werbung, keine Absturzberichte. GR Photo verbindet
  sich mit deiner Kamera und zeigt den Aufnahmeort auf einer Karte von OpenFreeMap an. Nur das
  separate Android-APK und die Mac-App greifen für Updates auf GitHub zu. Siehe die
  [Datenschutzerklärung](../../app/assets/privacy.md).

## Voraussetzungen

- Eine Ricoh GR III, GR IIIx oder GR IV, einschließlich der HDF-Modelle und der GR IV Monochrome.
- Looks setzen eine GR IV mit Firmware 1.04 oder neuer, eine GR IV HDF oder eine GR IV Monochrome
  voraus. Die Firmware der GR III und GR IIIx bietet keine Möglichkeit, Einstellungen der
  Bildsteuerung von einem Smartphone aus zu lesen oder zu schreiben.
- Android 12 oder neuer, iOS 15.5 oder neuer bzw. macOS 14.3 oder neuer.

GR Photo ist jung. Das Hardware-Protokoll verzeichnet Durchläufe mit einer GR IV HDF mit Firmware
1.20: Koppeln, Verbinden, Wecken der Kamera, Durchsehen, Herunterladen, Live-View, Fokus- und
Belichtungsänderungen. Die Unterstützung für GR III und GR IIIx beruht auf der Protokollforschung
und wurde noch nicht an einer Kamera getestet. Was bisher beobachtet wurde, steht in
[`research/hardware-validation.md`](../../research/hardware-validation.md).

## Installation

### Android

Unter Android installierst du GR Photo aus
[Google Play](https://play.google.com/store/apps/details?id=io.jeph.grphoto).

Du kannst die App auch über ein APK installieren: Lade `gr-photo-v<version>.apk` aus dem
[neuesten Release](https://github.com/jeph/gr-photo/releases/latest) auf dein Smartphone und öffne
die Datei. Android fragt einmalig nach der Erlaubnis, Apps aus deinem Browser zu installieren.
Google Play und das APK sind mit demselben Release-Schlüssel signiert, sodass beide übereinander
installiert werden können und deine Kameras und Einstellungen erhalten bleiben.

Standardmäßig sucht die APK-Version täglich auf GitHub nach Updates und lädt sie über WLAN ohne
Datenlimit automatisch herunter. Unter **Einstellungen › Info › App-Updates** kannst du beide
Funktionen einzeln ausschalten oder manuell nach Updates suchen und sie herunterladen. Tippe auf
Update installieren und bestätige die Installation in Android. Erlaube GR Photo auf Nachfrage,
Apps zu installieren.

### iOS

Unter iOS installierst du GR Photo aus dem [App Store](https://apps.apple.com/app/id6833800832). Ein
Release erscheint im App Store und bei Google Play nach der Prüfung, und kann dort daher ein oder
zwei Tage nach dem GitHub-Release ankommen.

### Mac (Beta)

GR Photo für den Mac ist eine Betaversion: Rechne mit Ecken und Kanten und [melde, was nicht
funktioniert](https://github.com/jeph/gr-photo/issues).

Auf einem Mac installierst du GR Photo mit [Homebrew](https://brew.sh):

```sh
brew install --cask jeph/tap/gr-photo
```

Oder du lädst `gr-photo-v<version>.dmg` aus dem [neuesten
Release](https://github.com/jeph/gr-photo/releases/latest), öffnest die Datei und ziehst GR Photo in
den Ordner „Programme“. Die App ist mit einer Developer ID signiert und von Apple beglaubigt und
läuft auf Macs mit Apple Chips und mit Intel-Prozessor. Sie sucht einmal am Tag auf GitHub nach
einer neuen Version, lädt sie selbst und installiert sie, wenn du die App beendest; deine Kameras
und Einstellungen bleiben dabei erhalten. Unter **Einstellungen › Info** kannst du das ausschalten
oder sofort suchen. macOS fragt nach dem Passwort eines Admins, wenn du eine Kamera koppelst. Für
Geotagging brauchst du ein Smartphone.

### Aus dem Quellcode bauen

Für den Build aus dem Quellcode wird [Flutter](https://flutter.dev) 3.50 oder neuer mit
eingerichtetem Android SDK oder Xcode benötigt.

```sh
git clone https://github.com/jeph/gr-photo.git
cd gr-photo/app
flutter run --flavor prod --release
```

`flutter run` installiert die App auf dem Smartphone, das an deinen Computer angeschlossen ist.
iOS-Builds brauchen dein eigenes Signing-Team mit den Capabilities Hotspot Configuration und Access
Wi-Fi Information. Ein Android-Build aus dem Quellcode ist mit dem Debug-Schlüssel deines Computers
signiert, nicht mit dem Release-Schlüssel. Android installiert deshalb keinen der beiden über den
anderen: Deinstalliere zuerst die vorhandene App.

Um die App ohne Kamera auszuprobieren, starte sie im Demomodus. Er verwendet eine simulierte GR IV
mit Beispielfotos und funktioniert im Android-Emulator und im iOS-Simulator:

```sh
flutter run --dart-define=GR_DEMO=true
```

## Verwendung

1. **Kopple deine Kamera.** Tippe auf „Kamera hinzufügen“ und folge der Anleitung. Auf der Kamera
   findest du die Kopplung unter MENU → E6 → Drahtlose Kommunikation: Stelle „Aktionsmodus“ auf
   „An“, öffne „Kopplung“ und wähle „Kopplung ausführen“, bestätige dann den Code auf dem Smartphone
   und drücke an der Kamera OK. Bei einer GR III oder GR IIIx liegt die Kopplung unter MENU → E6 →
   Bluetooth-Einstellung: Stelle „Aktionsmodus“ auf „Wenn eingeschalt. an“ oder „Immer an“ und gib
   den Code, den die Kamera anzeigt, auf dem Smartphone ein, statt ihn zu bestätigen. Die Kamera
   steht danach auf dem Bildschirm „Kameras“, und GR Photo verbindet sich von selbst mit ihr, wenn
   es geöffnet wird und die Kamera in der Nähe ist.
2. **Öffne die Mediathek.** GR Photo schaltet die Kamera ein, falls sie aus ist, und verbindet sich
   mit ihrem WLAN. Android bittet dich einmalig, dem Netzwerk der Kamera zuzustimmen. Tippe auf eine
   Aufnahme, um sie anzusehen, halte gedrückt, um mehrere auszuwählen, und lade herunter, was du
   behalten möchtest.
3. **Nimm auf.** „Fernauslöser“ ist ein Auslöser über Bluetooth. „Live-View“ verbindet sich mit dem
   WLAN der Kamera und zeigt ihr Bild, mit Bedienelementen für Fokus und Belichtung.
4. **Speichere einen Look.** Öffne ein Foto in der Mediathek und tippe auf „Look speichern“, oder
   erstelle mit + auf der Seite „Looks“ einen ganz neuen. Tippe auf einen Look, um ihn zu
   bearbeiten, und ziehe ihn auf C1, C2 oder C3, um ihn in die Kamera zu laden.
5. **Füge Standorte hinzu.** Schalte Live-Geotagging auf der Karte der Kamera ein, unter
   „Mediathek“, „Aufnehmen“ und „Looks“. Dein Smartphone fragt, ob GR Photo seinen Standort
   verwenden darf. Von da an wird der Standort gesendet, solange GR Photo läuft und die Kamera
   eingeschaltet und in Reichweite ist. Hintergrund-Geotagging findest du unter ⋯ auf der Karte der
   Kamera; dafür muss der Standortzugriff immer erlaubt sein.

„Automatisch trennen“ in den Einstellungen verlässt das WLAN der Kamera, nachdem GR Photo eine Weile
nicht verwendet wurde (standardmäßig 5 Minuten). [So verhält sich GR Photo](../behaviour.md)
beschreibt jeden Bildschirm und jeden Verbindungszustand im Detail.

## Entwicklung

### Aufbau

| Pfad | Inhalt |
|---|---|
| `packages/gr_protocol` | BLE GATT, die HTTP-API über WLAN, der WebSocket für Änderungen und die Sitzung für Verbindungsaufbau und Wiederherstellung, in reinem Dart |
| `packages/gr_camera` | Die Kameraschicht, die die App für alles aufruft, was mit der Kamera zu tun hat: Bluetooth- und WLAN-Adapter (mit dem Kotlin- und Swift-Code für die WLAN-Verbindung), Sitzung, Kopplung, Suche, Mediathek, Aufnehmen und Live-View sowie die Aufzeichnung jedes Austauschs |
| `packages/gr_fake_camera` | Simulierte GR IV (BLE, WLAN-Verbindung, HTTP-Server auf Loopback) für Tests und den Demomodus |
| `app` | Die Flutter-App, mit Kotlin- und Swift-Code für das Speichern in der Fotomediathek |
| `research` | Protokollforschung: wie jede Route und jede Characteristic gefunden wurde, Belege aus der Firmware, Hardware-Ergebnisse, offene Fragen |
| `tool` | `check.sh`, alle Prüfungen der Codequalität; die Skripte, die ein Release bauen, signieren und hochladen; `testflight.sh`, ein iOS-Upload von einem Mac |

### Ausführen

```sh
cd app
flutter run                                  # dev-Build, echte Kamera (benötigt ein Smartphone mit Bluetooth)
flutter run --profile                        # dasselbe, mit der Geschwindigkeit eines Release-Builds
flutter run --flavor prod --release          # Google Play / iOS
flutter build apk --flavor standalone --release  # Android APK
flutter run --dart-define=GR_DEMO=true       # simulierte Kamera, funktioniert im Android-Emulator und im iOS-Simulator
```

Das Android-APK (`standalone`) hat dieselbe App-ID wie `prod`. `dev` (`io.jeph.grphoto.dev`, mit
dem Namen „GR Photo Dev“) wird neben `prod` (`io.jeph.grphoto`, „GR Photo“) installiert. Ohne
`--flavor` bauen `flutter run` und `flutter build` `dev`.

`flutter run` allein erzeugt einen Debug-Build, der jedes Frame um ein Mehrfaches langsamer aufbaut
als ein Profile- oder Release-Build (3- bis 4-mal langsamer in der Mediathek auf einem
Android-Emulator, 2026-11-10). Beurteile mit `--profile` oder `--release`, wie flüssig ein
Bildschirm läuft.

Der Demomodus legt seine Daten in einem eigenen Ordner `demo/` ab. Beim ersten Start findet „Kamera
hinzufügen“ die simulierte Kamera, und sie bestätigt die Kopplung von selbst; spätere Starts
beginnen mit ausgeschalteter Kamera, die aus bleibt, bis du die Mediathek öffnest (das Wecken gehört
zum Verbinden mit ihrem WLAN) oder die Ein/Aus-Taste der Karte drückst. Die RAW-Dateien des
Demomodus sind JPEG-Bytes mit einem `.DNG`-Namen.

### Prüfungen

```sh
tool/check.sh            # Formatter, Analyzer, Grenze der Kameraschicht, Übersetzungen, alle Testsuiten
tool/check.sh --static   # ohne die Tests
```

Der Analyzer verwendet `very_good_analysis`, wobei Infos als Fehler behandelt werden. Android- und
iOS-Builds führen zuerst `tool/check.sh --static` aus und brechen ab, wenn es fehlschlägt.
Warnungen in Kotlin und Swift sind Fehler. Die Regeln stehen in [`AGENTS.md`](../../AGENTS.md).

### Tests

```sh
(cd packages/gr_protocol && dart test)
(cd packages/gr_fake_camera && dart test)
(cd packages/gr_camera && flutter test)
(cd app && flutter test)
(cd app && flutter build apk --debug --flavor dev --dart-define=GR_DEMO=true)
(cd app && flutter test integration_test --flavor dev --dart-define=GR_DEMO=true -d <device>)
```

Der Integrationstest durchläuft den gesamten Demo-Ablauf (koppeln, verbinden, durchsehen, zwei
Aufnahmen herunterladen) auf einem Gerät, Emulator oder Simulator. Ein Debug-Build braucht etwa
400 MB freien Speicher auf dem Emulator. Unter Android übernimmt `flutter test` weder den
Standard-Flavor noch die ID der App aus dem Projekt und braucht deshalb `--flavor dev` und eine
vorab gebaute APK; ohne sie bricht es mit „No application found“ ab.

Im iOS-Simulator muss die App installiert sein, wenn der Zugriff auf Fotos gewährt wird, und
`flutter test` deinstalliert sie anschließend, wodurch die Freigabe gelöscht wird. GR Photo fragt
nach vollem Zugriff, um sein Album zu führen, und im Simulator mit iOS 26.3 hielt `simctl privacy
grant photos` allein iOS nicht vom Nachfragen ab: Die Freigabe, die es einträgt, hat `auth_version`
1, und iOS wertet sie erst bei 2 als vollen Zugriff. Gewähre den Zugriff und setze diesen Wert vor
jedem Durchlauf:

```sh
cd app
flutter build ios --simulator --debug --dart-define=GR_DEMO=true
xcrun simctl install booted build/ios/iphonesimulator/Runner.app
xcrun simctl privacy booted grant photos io.jeph.grphoto.dev
sqlite3 "$(xcrun simctl getenv booted HOME)/Library/TCC/TCC.db" \
  "UPDATE access SET auth_version = 2 WHERE service = 'kTCCServicePhotos' AND client = 'io.jeph.grphoto.dev'"
flutter test integration_test --dart-define=GR_DEMO=true -d <simulator>
```

### Debug-Protokoll

GR Photo führt Debug-Protokolle, solange Einstellungen > Debug-Protokoll aktivieren eingeschaltet
ist: alles, was die App an die Kamera sendet und von ihr empfängt (Bluetooth-Scans, Lese- und
Schreibvorgänge und Benachrichtigungen, jede HTTP-Anfrage und -Antwort, WebSocket-Nachrichten, die
Frame-Größen des Live-View und die Schritte der WLAN-Verbindung), jede Zeile, die die App ausgibt,
nicht abgefangene Fehler und die Zeilen des nativen WLAN-Codes. Die Einstellung ist in `dev`
standardmäßig ein- und in `prod` und `standalone` ausgeschaltet. Solange sie aus ist, wird nichts
protokolliert,
auch nicht in logcat oder auf der Konsole, mit einer Ausnahme: Die Flutter-Engine meldet nicht
abgefangene Fehler dort weiterhin selbst, Abstürze bleiben also sichtbar. Einstellungen >
Debug-Protokoll exportiert das Protokoll über das Teilen-Menü als JSON-Lines-Dateien und löscht es.
Das Protokoll behält etwa 50 MB. Es enthält das WLAN-Passwort der Kamera.

### Releases

Jeder Push auf `main` ist ein Release, erstellt von
[`.github/workflows/release.yml`](../../.github/workflows/release.yml). Der Workflow nummeriert das
Release mit 0.0.N, eins höher als das letzte, führt `tool/check.sh` aus und baut `prod` für Google
Play, iOS und macOS sowie `standalone` für das Android-APK im Release-Modus. Das Android-APK wird
mit dem Release-Schlüssel von GR Photo signiert
und auf der [Release-Seite](https://github.com/jeph/gr-photo/releases) veröffentlicht, zusammen mit
seiner SHA-256-Prüfsumme, einer Attestierung der Build-Herkunft und dem R8-Mapping, mit dem sich
seine Kotlin-Stacktraces lesen lassen. Die iOS-App wird für den App Store signiert und zu App Store
Connect hochgeladen. Sobald Apple den Build verarbeitet hat, legt der Workflow ihn in einer neuen
App-Store-Version mit den Neuerungen (What's New) des Releases ab und reicht sie zur Prüfung ein;
die Version erscheint, sobald Apple sie freigibt. Eine Version, die noch auf die Prüfung wartet,
wird aus der Prüfung genommen und durch die neue ersetzt. Der Build geht außerdem an die öffentliche
TestFlight-Gruppe, wofür Apples Beta-Prüfung nötig ist. Die Schlüssel liegen in GitHub-Umgebungen,
die nur `main` verwenden kann, und die Jobs, die die Apps bauen, haben auf keinen davon Zugriff.

Jedes Release wird außerdem als Android App Bundle gebaut, mit einem eigenen Upload-Schlüssel für
Google Play signiert und bei Google Play in dem Track veröffentlicht, den die Variable `PLAY_TRACK`
nennt (`production`). Google Play signiert die App für die Nutzer mit demselben
Release-Schlüssel wie das APK auf der Release-Seite, sodass jede der beiden Installationen die
andere aktualisiert.

Die Mac-App wird mit dem Developer-ID-Zertifikat des Teams signiert, in ein Image verpackt, von
Apple beglaubigt und neben dem APK auf der Release-Seite veröffentlicht, zusammen mit ihrer
Prüfsumme und Attestierung. Zum Release gehört auch `appcast.xml`, mit einem eigenen Schlüssel
signiert, aus dem die installierten Apps von der neuen Version erfahren.

Jedes Release braucht seine Neuerungen (What's New) in allen 21 Sprachen, eine Datei pro Sprache in
`tool/app_store/whats_new/0.0.N/<locale>.txt`, benannt wie die ARB-Dateien. Der Workflow bricht ab,
bevor er irgendetwas baut, wenn eine davon fehlt oder leer ist; die Notizen entstehen also in
derselben Änderung wie die Arbeit, die sie beschreiben.

`gh attestation verify gr-photo-v<version>.apk --repo jeph/gr-photo` prüft, ob ein APK von diesem
Workflow aus diesem Repository gebaut wurde. Mit der `.dmg` für den Mac funktioniert das genauso.

```sh
tool/testflight.sh       # baut die prod-iOS-App und lädt sie zu TestFlight hoch
```

Das Skript bringt von einem Mac aus einen Build zu TestFlight, der kein Release ist. Es baut den
Flavor `prod` mit dem Zeitpunkt des Uploads als Build-Nummer und sendet ihn an App Store Connect, wo
er nach der Verarbeitung unter TestFlight erscheint. Interne Tester installieren ihn aus der
TestFlight-App, ohne Kabel. Xcode signiert den Build und lädt ihn mit einem
API-Schlüssel für App Store Connect hoch; die Einrichtung auf einem Mac besteht daher aus der Datei
`AuthKey_<key id>.p8` des Schlüssels in `~/.appstoreconnect/private_keys` sowie `ASC_KEY_ID` und
`ASC_ISSUER_ID` in `~/.appstoreconnect/gr-photo.env`. Der Schlüssel braucht die Rolle „Admin“: Apple
lässt einen Schlüssel mit der Rolle „App-Manager“ das Distributionszertifikat des Teams nicht
verwenden. Das Archiv wird unsigniert gebaut und beim Export für den App Store signiert
(`app/ios/ExportOptions.plist`), weil das Signieren des Archivs selbst ein registriertes Testgerät
im Team erfordern würde.

## Mitwirken

Fehlerberichte und Pull Requests sind willkommen. Die meisten Fehler zeigen sich nur an echter
Hardware. Wenn du [ein Issue eröffnest](https://github.com/jeph/gr-photo/issues), gib deshalb bitte
dein Kameramodell und die Firmware-Version, dein Smartphone-Modell und dessen Android- oder
iOS-Version an und beschreibe, was du getan hast. Ein exportiertes Debug-Protokoll (Einstellungen,
Debug-Protokoll, Protokoll exportieren) zeigt meist, was passiert ist, enthält aber die Seriennummer
und das WLAN-Passwort deiner Kamera; hänge es also nur an, wenn du damit einverstanden bist, diese
weiterzugeben.

Führe `tool/check.sh` aus, bevor du eine Änderung einreichst; jede Prüfung muss bestanden werden.
[`AGENTS.md`](../../AGENTS.md) beschreibt, wie der Code aufgebaut ist und welchen Regeln er folgt.

Melde vermutete Sicherheitslücken nicht in öffentlichen Issues. Folge der
[Sicherheitsrichtlinie](../../.github/SECURITY.md), um eine Sicherheitslücke vertraulich zu melden.

## Danksagungen

GR Photo ist mit [Flutter](https://flutter.dev) gebaut und verwendet
[universal_ble](https://pub.dev/packages/universal_ble) für Bluetooth,
[image](https://pub.dev/packages/image), [video_player](https://pub.dev/packages/video_player),
[share_plus](https://pub.dev/packages/share_plus) und
[path_provider](https://pub.dev/packages/path_provider). Der Text ist in
[Inter](https://rsms.me/inter/) und [JetBrains Mono](https://www.jetbrains.com/lp/mono/) gesetzt.

Die Protokollforschung stützt sich auf Ricohs Apps GR WORLD und Image Sync und die GR-Firmware sowie
auf die Notizen des Projekts [Ricoh3x](https://github.com/Trimz/Ricoh3x) zu den Einstellungen der
Bildsteuerung der GR IIIx.

## Lizenz

GR Photo wird unter der [MIT-Lizenz](../../LICENSE) veröffentlicht. Pakete und Schriften von
Drittanbietern, die GR Photo enthält, behalten ihre eigenen Lizenzen. Die App führt sie unter
**Einstellungen › Info › Lizenzen** auf, und die Lizenztexte der Schriften liegen in
[`app/assets/fonts/`](../../app/assets/fonts/).

Die Beispielfotos des Demomodus stammen von [Unsplash](https://unsplash.com) und werden unter der
[Unsplash-Lizenz](https://unsplash.com/license) verwendet, nicht unter der MIT-Lizenz;
[`app/assets/photo-credits.txt`](../../app/assets/photo-credits.txt) führt sie mit ihren
Fotografinnen und Fotografen auf.

Ricohs Apps und Firmware, die in der Forschung zitiert werden, gehören Ricoh und sind nicht Teil
dieses Repositorys.
