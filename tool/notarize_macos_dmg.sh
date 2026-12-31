#!/usr/bin/env bash
# Has Apple notarize a disk image from tool/sign_macos_app.sh and staples the
# ticket to it, so that macOS opens the app without a warning, also offline.
# .github/workflows/release.yml runs this in a job that holds the App Store
# Connect key and nothing else.
#
# Usage: tool/notarize_macos_dmg.sh <app.dmg>
#
# Environment: APP_STORE_CONNECT_API_KEY_P8, APP_STORE_CONNECT_API_KEY_ID and
# APP_STORE_CONNECT_API_ISSUER_ID, as for tool/upload_testflight.sh. The
# Developer role is enough, but it has to be a team key: Apple's notary
# service takes no individual ones.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <app.dmg>" >&2
  exit 2
fi
dmg=$1

: "${APP_STORE_CONNECT_API_KEY_P8:?is not set}"
: "${APP_STORE_CONNECT_API_KEY_ID:?is not set}"
: "${APP_STORE_CONNECT_API_ISSUER_ID:?is not set}"

work=$(mktemp -d)
mount="$work/mount"
cleanup() {
  [[ ! -d "$mount" ]] || hdiutil detach -quiet -force "$mount" || true
  rm -rf "$work"
}
trap cleanup EXIT
(
  umask 077
  printf '%s\n' "$APP_STORE_CONNECT_API_KEY_P8" >"$work/key.p8"
)
credentials=(
  --key "$work/key.p8"
  --key-id "$APP_STORE_CONNECT_API_KEY_ID"
  --issuer "$APP_STORE_CONNECT_API_ISSUER_ID"
)

# notarytool succeeds also when Apple refuses the app; only the status tells.
if ! xcrun notarytool submit "$dmg" "${credentials[@]}" --wait --timeout 1h \
  --output-format plist >"$work/result.plist"; then
  cat "$work/result.plist" >&2
  exit 1
fi
result() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$work/result.plist"
}
status=$(result status)
if [[ "$status" != Accepted ]]; then
  echo "Apple did not notarize ${dmg##*/}: $status" >&2
  xcrun notarytool log "$(result id)" "${credentials[@]}" >&2
  exit 1
fi
xcrun stapler staple "$dmg"

# What macOS checks when the image, and then the app in it, is opened.
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
mkdir "$mount"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dmg"
spctl --assess --type execute --verbose "$mount"/*.app
