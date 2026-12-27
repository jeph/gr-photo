#!/usr/bin/env bash
# Runs the app on an emulator, a simulator or a macOS VM against the virtual
# camera program (packages/gr_fake_camera/bin/virtual_camera.dart), which this
# starts on free ports and always stops: app/integration_test/
# virtual_camera_test.dart, or desktop_virtual_camera_test.dart on macOS,
# pairs, downloads and loses the camera in several ways, playing the user at
# the camera through the program's control API.
#
#   tool/virtual_camera_test.sh [--host <address>] <flutter device id>
#   tool/virtual_camera_test.sh [--release] macos
#
# The device is a running Android emulator (`emulator-<port>`) or a booted
# iOS simulator's UDID. Any other device needs --host, this computer's
# address as that device reaches it: the program then listens on every
# network interface, its control API included. The test deletes the app's
# virtual camera data and saves two pictures to the device's photo library.
#
# `macos` runs the dev build, or with --release the optimised prod build, in
# a fresh Tart VM that is deleted afterwards (tool/macos_vm.sh). When the
# test fails, app/build/virtual-camera-test.png shows the VM's screen.
set -euo pipefail

usage() {
  echo "usage: $0 [--host <address>] <flutter device id>" >&2
  echo "       $0 [--release] macos" >&2
  exit 64
}

host=''
device=''
release=false
while [[ $# -gt 0 ]]; do
  case "$1" in
  --host)
    [[ -n "${2:-}" ]] || usage
    host="$2"
    shift
    ;;
  --release) release=true ;;
  -*) usage ;;
  *)
    [[ -z "$device" ]] || usage
    device="$1"
    ;;
  esac
  shift
done
[[ -n "$device" ]] || usage

kind=other
bind=127.0.0.1
[[ -z "$host" ]] || bind=0.0.0.0
if [[ "$device" == macos ]]; then
  [[ -z "$host" ]] || usage
  kind=macos
elif $release; then
  usage
elif [[ "$device" == emulator-* ]]; then
  host="${host:-10.0.2.2}"
elif [[ "$(uname)" == Darwin && "$(xcrun simctl list devices booted)" == *"($device)"* ]]; then
  kind=simulator
  host="${host:-127.0.0.1}"
elif [[ -z "$host" ]]; then
  echo "$device is not a running Android emulator or a booted iOS simulator; pass --host to use it" >&2
  exit 64
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bundle=io.jeph.grphoto.dev
log="$(mktemp)"
program=''
vm=''
stop() {
  # A second Ctrl-C must not leave the VM behind.
  trap '' INT TERM
  if [[ -n "$program" ]]; then
    kill "$program" 2>/dev/null || true
    wait "$program" 2>/dev/null || true
  fi
  [[ -z "$vm" ]] || "$root/tool/macos_vm.sh" delete "$vm" || true
  rm -f "$log"
}
trap stop EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ "$kind" == macos ]]; then
  vm="gr-photo-test-$$"
  host="$("$root/tool/macos_vm.sh" start "$vm")"
  # Only VMs reach this address, not the rest of the network.
  bind="$host"
fi

cd "$root/packages/gr_fake_camera"
dart run gr_fake_camera:virtual_camera --port 0 --http-port 0 --control-port 0 \
  --bind "$bind" --control-bind "$bind" >"$log" 2>&1 &
program=$!
until grep -q '^virtual camera ready: ' "$log"; do
  if ! kill -0 "$program" 2>/dev/null; then
    cat "$log" >&2
    exit 1
  fi
  sleep 0.2
done
ready="$(grep '^virtual camera ready: ' "$log")"
port() { sed -E "s/.* $1=([0-9]+).*/\\1/" <<<"$ready"; }

cd "$root/app"
test=integration_test/virtual_camera_test.dart
[[ "$kind" != macos ]] || test=integration_test/desktop_virtual_camera_test.dart
defines=(
  "--dart-define=GR_VIRTUAL_CAMERA=ws://$host:$(port link)"
  "--dart-define=GR_VIRTUAL_CAMERA_CONTROL=http://$host:$(port control)"
)

# `flutter test` reaches only devices of this Mac, so the VM gets an app that
# is the test, and its output says how it went.
run_in_vm() {
  local app output
  if $release; then
    flutter build macos --release --flavor prod -t "$test" "${defines[@]}"
    app="build/macos/Build/Products/Release-prod/GR Photo.app"
  else
    flutter build macos --debug --flavor dev -t "$test" "${defines[@]}"
    app="build/macos/Build/Products/Debug-dev/GR Photo Dev.app"
  fi
  "$root/tool/macos_vm.sh" install "$vm" "$app"
  "$root/tool/macos_vm.sh" open "$vm" "$app"
  # Longer than the test's own timeout.
  for ((i = 0; i < 220; i++)); do
    output="$(tart exec "$vm" cat /tmp/app.log 2>/dev/null || true)"
    case "$output" in
    *'All tests passed!'*)
      tail -n 2 <<<"$output"
      return
      ;;
    *'Some tests failed.'*) break ;;
    esac
    sleep 3
  done
  echo "$output" >&2
  "$root/tool/macos_vm.sh" screenshot "$vm" build/virtual-camera-test.png || true
  return 1
}

run_on_device() {
  if [[ "$kind" == simulator ]]; then
    # Installed first, as iOS grants Photos access only to an app it has
    # (README.md, Tests).
    flutter build ios --simulator --debug --flavor dev "${defines[@]}"
    xcrun simctl install "$device" build/ios/iphonesimulator/Runner.app
    xcrun simctl privacy "$device" grant photos "$bundle"
    sqlite3 "$(xcrun simctl getenv "$device" HOME)/Library/TCC/TCC.db" \
      "UPDATE access SET auth_version = 2 WHERE service = 'kTCCServicePhotos' AND client = '$bundle'"
  else
    # `flutter test` finds the app's ID in the APK.
    flutter build apk --debug --flavor dev "${defines[@]}"
  fi
  flutter test "$test" --flavor dev "${defines[@]}" -d "$device"
}

# Not `if ! run…`: inside a condition a failing build would not stop it.
trap 'echo "the virtual camera'\''s log:" >&2; cat "$log" >&2' ERR
set -E
if [[ "$kind" == macos ]]; then run_in_vm; else run_on_device; fi
