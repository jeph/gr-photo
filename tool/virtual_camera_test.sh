#!/usr/bin/env bash
# Runs the app on an emulator or simulator against the virtual camera
# program (packages/gr_fake_camera/bin/virtual_camera.dart), which this
# starts on free ports and always stops: app/integration_test/
# virtual_camera_test.dart pairs, downloads and loses the camera in several
# ways, playing the user at the camera through the program's control API.
#
#   tool/virtual_camera_test.sh [--host <address>] <flutter device id>
#
# The device is a running Android emulator (`emulator-<port>`) or a booted
# iOS simulator's UDID. Any other device needs --host, this computer's
# address as that device reaches it: the program then listens on every
# network interface, its control API included. The test deletes the app's
# virtual camera data and saves two pictures to the device's photo library.
set -euo pipefail

usage() {
  echo "usage: $0 [--host <address>] <flutter device id>" >&2
  exit 64
}

host=''
device=''
while [[ $# -gt 0 ]]; do
  case "$1" in
  --host)
    [[ -n "${2:-}" ]] || usage
    host="$2"
    shift
    ;;
  -*) usage ;;
  *)
    [[ -z "$device" ]] || usage
    device="$1"
    ;;
  esac
  shift
done
[[ -n "$device" ]] || usage

bind=127.0.0.1
[[ -z "$host" ]] || bind=0.0.0.0
simulator=false
if [[ "$device" == emulator-* ]]; then
  host="${host:-10.0.2.2}"
elif [[ "$(uname)" == Darwin ]] && xcrun simctl list devices booted | grep -qF "($device)"; then
  simulator=true
  host="${host:-127.0.0.1}"
elif [[ -z "$host" ]]; then
  echo "$device is not a running Android emulator or a booted iOS simulator; pass --host to use it" >&2
  exit 64
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bundle=io.jeph.grphoto.dev
log="$(mktemp)"
program=''
stop() {
  if [[ -n "$program" ]]; then
    kill "$program" 2>/dev/null || true
    wait "$program" 2>/dev/null || true
  fi
  rm -f "$log"
}
trap stop EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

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
defines=(
  "--dart-define=GR_VIRTUAL_CAMERA=ws://$host:$(port link)"
  "--dart-define=GR_VIRTUAL_CAMERA_CONTROL=http://$host:$(port control)"
)
if $simulator; then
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
if ! flutter test integration_test/virtual_camera_test.dart --flavor dev \
  "${defines[@]}" -d "$device"; then
  echo "the virtual camera's log:" >&2
  cat "$log" >&2
  exit 1
fi
