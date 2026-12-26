#!/usr/bin/env bash
# The app talks to cameras only through package:gr_camera (AGENTS.md,
# "Camera layer"). Fails when app code imports the protocol, the BLE plugin
# or gr_camera internals. The demo composition root may build the simulated
# camera from gr_fake_camera; nothing else in app/lib may. The GR II emulator
# (packages/gr2_emulator) is a standalone testing tool: no other workspace
# member may use it, and it uses none of them.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

status=0
report() {
  echo "camera layer boundary: $1" >&2
  echo "$2" >&2
  status=1
}

# Reports the lines matching the extended regular expression $2. The
# remaining arguments are grep options followed by the files to read. grep
# exits with 1 when nothing matches; a higher status (a missing or
# unreadable path) fails the check instead of passing it.
scan() {
  local rule="$1" pattern="$2" hits rc=0
  shift 2
  hits=$(grep -HnE -e "$pattern" "$@") || rc=$?
  if ((rc == 0)); then
    report "$rule" "$hits"
  elif ((rc > 1)); then
    report "$rule" "grep failed with status $rc"
  fi
}

# Dart sources and pubspecs of the workspace member $1, without the
# member's own build output and tool cache (any deeper directory named
# build is source and is read).
member_files() {
  find "$1" \( -path "$1/build" -o -path "$1/.dart_tool" \) -prune -o \
    -type f \( -name '*.dart' -o -name 'pubspec.yaml' \
    -o -name 'pubspec_overrides.yaml' \) -print
}

# Sets files to member_files "$1". A traversal error (an unreadable
# directory) fails the check rather than scanning a partial list.
list_member() {
  local list line
  files=()
  if ! list=$(member_files "$1"); then
    report "could not list every source file in $1" ""
    return
  fi
  while IFS= read -r line; do
    if [[ -n "$line" ]]; then
      files+=("$line")
    fi
  done <<<"$list"
}

scan "app/lib must use package:gr_camera/gr_camera.dart only" \
  "package:(gr_protocol|universal_ble)/|package:gr_camera/src/" -r app/lib

scan "only app/lib/src/demo may use the simulated camera" \
  "package:gr_fake_camera/" -r --exclude-dir=demo app/lib

emulator=packages/gr2_emulator
members=()
while IFS= read -r line; do
  case "$line" in
  "  - $emulator") ;;
  "  - "*) members+=("${line#  - }") ;;
  esac
done < <(sed -n '/^workspace:/,/^[^ ]/p' pubspec.yaml)
if ((${#members[@]} == 0)); then
  report "no workspace members found in pubspec.yaml" ""
fi

shipped=()
for member in ${members[@]+"${members[@]}"}; do
  if [[ ! -d "$member" ]]; then
    report "workspace member $member is not a directory" ""
    continue
  fi
  list_member "$member"
  shipped+=(${files[@]+"${files[@]}"})
done
if ((${#shipped[@]})); then
  scan "the GR II emulator is a standalone tool; nothing the app ships may use it" \
    "package:gr2_emulator/|^[[:space:]]+gr2_emulator:|['\"](\.\./)+(packages/)?gr2_emulator/" \
    -- "${shipped[@]}"
fi

list_member "$emulator"
own=(${files[@]+"${files[@]}"})
if ((${#own[@]})); then
  scan "the GR II emulator may not use the app or its camera packages" \
    "package:(grphoto|gr_camera|gr_protocol|gr_fake_camera)/|^[[:space:]]+(grphoto|gr_camera|gr_protocol|gr_fake_camera):|['\"](\.\./)+(app|(packages/)?gr_(camera|protocol|fake_camera))/" \
    -- "${own[@]}"
else
  report "no sources found in $emulator" ""
fi

exit "$status"
