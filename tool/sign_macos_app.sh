#!/usr/bin/env bash
# Signs a release build of the Mac app with GR Photo's Developer ID
# certificate, for distribution outside the Mac App Store, and packs it in a
# signed disk image, for tool/notarize_macos_dmg.sh to have notarized.
# .github/workflows/release.yml runs this in a job that holds the certificate
# and nothing else.
#
# Usage: tool/sign_macos_app.sh <GR Photo.app> <output.dmg>
#
# Environment:
#   MACOS_DEVELOPER_ID_CERTIFICATE_P12_BASE64  the Developer ID Application
#                                              certificate and its private key
#                                              as PKCS12, base64-encoded
#   MACOS_DEVELOPER_ID_CERTIFICATE_PASSWORD    the PKCS12 file's password
set -euo pipefail

# shellcheck source=tool/signing_keychain.sh
source "$(dirname "${BASH_SOURCE[0]}")/signing_keychain.sh"

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <GR Photo.app> <output.dmg>" >&2
  exit 2
fi
app=${1%/}
output=$2

: "${MACOS_DEVELOPER_ID_CERTIFICATE_P12_BASE64:?is not set}"
: "${MACOS_DEVELOPER_ID_CERTIFICATE_PASSWORD:?is not set}"

work=$(mktemp -d)
cleanup() {
  close_signing_keychain
  rm -rf "$work"
}
trap cleanup EXIT

(
  umask 077
  printf '%s' "$MACOS_DEVELOPER_ID_CERTIFICATE_P12_BASE64" | base64 --decode >"$work/certificate.p12"
)
open_signing_keychain "$work" "$work/certificate.p12" "$MACOS_DEVELOPER_ID_CERTIFICATE_PASSWORD"

identity=$(security find-identity -v -p codesigning "$work/signing.keychain-db" |
  sed -n 's/^ *[0-9]*) \([0-9A-F]*\) "Developer ID Application: .*/\1/p')
if [[ ! "$identity" =~ ^[0-9A-F]{40}$ ]]; then
  echo "the certificate is not one valid Developer ID Application certificate with its private key" >&2
  exit 1
fi

# Notarization requires a secure timestamp on every signature and the hardened
# runtime on the code. The app needs none of the runtime's exceptions, so it
# gets no entitlements. Nested code is signed first: what holds it seals its
# signature. Sparkle's programs, which replace the app with an update, come
# signed by nobody.
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
code=(
  "$sparkle"/XPCServices/*.xpc
  "$sparkle/Autoupdate"
  "$sparkle/Updater.app"
  "$app"/Contents/Frameworks/*.framework
  "$app"
)
for bundle in "${code[@]}"; do
  codesign --force --options runtime --timestamp --sign "$identity" "$bundle"
done

# Opened, the image shows the app beside the Applications folder to drag it to.
mkdir "$work/image"
ditto "$app" "$work/image/$(basename "$app")"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -volname "$(basename "$app" .app)" -srcfolder "$work/image" \
  -fs HFS+ -format UDZO "$output"
codesign --timestamp --sign "$identity" "$output"

# Everything has to be signed by one team's Developer ID, with a timestamp.
codesign --verify --deep --strict "$app"
codesign --verify --strict "$output"
team=
for signed in "${code[@]}" "$output"; do
  signature=$(codesign --display --verbose=2 "$signed" 2>&1)
  team=${team:-$(sed -n 's/^TeamIdentifier=\([A-Z0-9]\{10\}\)$/\1/p' <<<"$signature")}
  if [[ -z "$team" ]] ||
    ! grep -q "^Authority=Developer ID Application: .*($team)$" <<<"$signature" ||
    ! grep -q "^TeamIdentifier=$team$" <<<"$signature" ||
    ! grep -q '^Timestamp=' <<<"$signature"; then
    echo "${signed##*/} is not signed with the Developer ID Application certificate and a timestamp" >&2
    exit 1
  fi
done
