#!/usr/bin/env bash
# Writes the appcast that tells the installed Mac apps of a release, signed
# with GR Photo's update key: the apps (app/macos/Runner/UpdatesPlugin.swift)
# install only a disk image, and read only an appcast, with that signature.
# .github/workflows/release.yml runs this in a job that holds the key and
# nothing else, after the image was notarized, which changes it.
#
# Usage: tool/macos_appcast.sh <app.dmg> <download URL prefix> <output.xml>
#
# Environment: SPARKLE_ED_PRIVATE_KEY, the private key of SUPublicEDKey in
# app/macos/Runner/Info.plist, as Sparkle's generate_keys exports it.
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "usage: $0 <app.dmg> <download URL prefix> <output.xml>" >&2
  exit 2
fi
dmg=$1
prefix=$2
output=$3

: "${SPARKLE_ED_PRIVATE_KEY:?is not set}"

# The version of the package in Runner.xcodeproj.
sparkle=2.11.2
digest=5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528

work=$(mktemp -d)
mount="$work/mount"
cleanup() {
  [[ ! -d "$mount" ]] || hdiutil detach -quiet -force "$mount" || true
  rm -rf "$work"
}
trap cleanup EXIT

curl --fail --silent --show-error --location --retry 3 --output "$work/sparkle.tar.xz" \
  "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle/Sparkle-$sparkle.tar.xz"
echo "$digest  $work/sparkle.tar.xz" | shasum -a 256 --check --quiet
mkdir "$work/sparkle" "$work/updates" "$mount"
tar -xf "$work/sparkle.tar.xz" -C "$work/sparkle"
cp "$dmg" "$work/updates/"

printf '%s' "$SPARKLE_ED_PRIVATE_KEY" |
  "$work/sparkle/bin/generate_appcast" --ed-key-file - --download-url-prefix "$prefix" \
    -o "$output" "$work/updates"

# generate_appcast leaves out what it can't read or sign without failing, and
# a key other than the app's would cut every installed app off from updates.
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dmg"
info=("$mount"/*.app/Contents/Info.plist)
property() {
  /usr/libexec/PlistBuddy -c "Print :$1" "${info[0]}"
}
enclosure() {
  xmllint --xpath "string(//*[local-name()='item']/*[local-name()='$1'])" "$output"
}
attribute() {
  xmllint --xpath "string(//*[local-name()='enclosure']/@*[local-name()='$1'])" "$output"
}
[[ "$(enclosure version)" == "$(property CFBundleVersion)" ]]
[[ "$(enclosure shortVersionString)" == "$(property CFBundleShortVersionString)" ]]
[[ "$(attribute url)" == "$prefix$(basename "$dmg")" ]]
[[ "$(attribute length)" == "$(stat -f %z "$dmg")" ]]
printf '%s' "$SPARKLE_ED_PRIVATE_KEY" |
  "$work/sparkle/bin/sign_update" --verify --ed-key-file - "$dmg" "$(attribute edSignature)"
printf '%s' "$SPARKLE_ED_PRIVATE_KEY" |
  "$work/sparkle/bin/sign_update" --verify --ed-key-file - "$output"
