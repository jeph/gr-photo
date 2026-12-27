#!/usr/bin/env bash
# Runs macOS builds of GR Photo in a throwaway Tart VM, never on this Mac.
#
#   tool/macos_vm.sh start <name>              a fresh VM, once its desktop is up;
#                                              prints this Mac's address as the VM
#                                              reaches it
#   tool/macos_vm.sh install <name> <app>      copies an app into its Applications
#   tool/macos_vm.sh open <name> <app>         opens it; its output goes to
#                                              /tmp/app.log in the VM
#   tool/macos_vm.sh screenshot <name> <png>   takes a picture of its screen
#   tool/macos_vm.sh delete <name>             stops and deletes it
#
# Name the VM after the branch. macOS runs at most two macOS VMs at a time.
# Anything else: `tart exec <name> <command>`.
set -euo pipefail

image=ghcr.io/cirruslabs/macos-golden-gate-base:latest

usage() {
  sed -n '4,14s/^# *//p' "$0" >&2
  exit 64
}

[[ $# -ge 2 ]] || usage
command="$1"
vm="$2"
# The VM sees this folder. An app crosses it as a tar: the share doesn't keep
# the symbolic links inside frameworks.
share="${TMPDIR:-/tmp}/$vm-share"

case "$command" in
start)
  if (($(tart list --source local --format json | grep -c '"State" : "running"') >= 2)); then
    echo "two VMs are running already; wait for one to stop" >&2
    exit 1
  fi
  tart clone "$image" "$vm"
  # In points. The image's own is too narrow for the app's full sidebar.
  tart set "$vm" --display 1440x900
  mkdir -p "$share"
  nohup tart run --no-graphics --no-clipboard --dir="share:$share:ro" "$vm" \
    </dev/null >"$share/run.log" 2>&1 &
  run=$!
  deadline=$((SECONDS + 300))
  until tart exec "$vm" pgrep -x Finder >/dev/null 2>&1; do
    if ! kill -0 "$run" 2>/dev/null; then
      cat "$share/run.log" >&2
      exit 1
    fi
    if ((SECONDS > deadline)); then
      echo "$vm shows no desktop after 5 minutes; delete it" >&2
      exit 1
    fi
    sleep 2
  done
  # Tart's network gives this Mac the first address.
  address="$(tart ip "$vm")"
  echo "${address%.*}.1"
  ;;
install)
  [[ $# -eq 3 && -d "$3" ]] || usage
  name="$(basename "$3")"
  COPYFILE_DISABLE=1 tar -C "$(dirname "$3")" -cf "$share/app.tar" "$name"
  # shellcheck disable=SC2016 # $1 is the VM's shell's.
  tart exec "$vm" sh -c 'rm -rf "/Applications/$1" &&
    tar -C /Applications -xf "/Volumes/My Shared Files/share/app.tar" &&
    codesign --verify --deep "/Applications/$1"' sh "$name"
  rm "$share/app.tar"
  ;;
open)
  [[ $# -eq 3 ]] || usage
  tart exec "$vm" open -n --stdout /tmp/app.log --stderr /tmp/app.log \
    "/Applications/$(basename "$3")"
  ;;
screenshot)
  [[ $# -eq 3 ]] || usage
  tart exec "$vm" sh -c 'screencapture -x /tmp/screen.png && cat /tmp/screen.png' >"$3"
  ;;
delete)
  # `start` made this folder: another agent's VM has none.
  if [[ ! -d "$share" ]]; then
    echo "$vm was not started by this script" >&2
    exit 1
  fi
  tart stop "$vm" 2>/dev/null || true
  tart delete "$vm"
  rm -rf "$share"
  ;;
*) usage ;;
esac
