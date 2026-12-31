#!/usr/bin/env bash
# Points GR Photo's Homebrew cask (tool/homebrew/gr-photo.rb), in the tap
# jeph/homebrew-tap, at a published release: `brew install --cask
# jeph/tap/gr-photo`. .github/workflows/release.yml runs this in a job that
# holds the tap's deploy key and nothing else.
#
# Usage: tool/update_homebrew_cask.sh <version>
#
# Environment:
#   GH_TOKEN                 to read this repository's releases, for `gh`
#   HOMEBREW_TAP_DEPLOY_KEY  an SSH private key that may push to the tap
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <version>" >&2
  exit 2
fi
version=$1

: "${HOMEBREW_TAP_DEPLOY_KEY:?is not set}"

repository=jeph/gr-photo
template="$(dirname "${BASH_SOURCE[0]}")/homebrew/gr-photo.rb"

# Rerunning an old release must not take the cask back to it.
latest=$(gh release view --repo "$repository" --json tagName --jq .tagName)
if [[ "$latest" != "v$version" ]]; then
  echo "$latest is the latest release; the cask stays as it is"
  exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The image people download, not one a rerun built again.
dmg="gr-photo-v$version.dmg"
gh release download "v$version" --repo "$repository" --dir "$work" \
  --pattern "$dmg" --pattern SHA256SUMS
digest=$(shasum -a 256 "$work/$dmg" | cut -d ' ' -f 1)
if ! grep -Fxq "$digest  ./$dmg" "$work/SHA256SUMS"; then
  echo "$dmg does not match the release's SHA256SUMS" >&2
  exit 1
fi

(
  umask 077
  printf '%s\n' "$HOMEBREW_TAP_DEPLOY_KEY" >"$work/key"
)
unset HOMEBREW_TAP_DEPLOY_KEY
# From https://api.github.com/meta.
echo 'github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl' \
  >"$work/known_hosts"
export GIT_SSH_COMMAND="ssh -i $work/key -o IdentityAgent=none -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$work/known_hosts"

tap="$work/tap"
git clone --quiet git@github.com:jeph/homebrew-tap.git "$tap"
git -C "$tap" config user.name 'github-actions[bot]'
git -C "$tap" config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git -C "$tap" config commit.gpgsign false
sed -e "s/@VERSION@/$version/" -e "s/@SHA256@/$digest/" "$template" >"$tap/Casks/gr-photo.rb"
git -C "$tap" add Casks/gr-photo.rb
if git -C "$tap" diff --cached --quiet; then
  echo "the cask already has $version"
  exit 0
fi
git -C "$tap" commit --quiet -m "chore(cask): update GR Photo to $version"

# Other projects push to the tap as well.
for attempt in 1 2 3; do
  if git -C "$tap" push --quiet; then exit 0; fi
  if [[ $attempt == 3 ]]; then exit 1; fi
  git -C "$tap" pull --quiet --rebase
done
