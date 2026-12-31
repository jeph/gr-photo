#!/usr/bin/env bash
# Scans the repository for security problems; any finding fails it. A release
# starts with this, in a job without secrets (.github/workflows/release.yml).
#
#   zizmor       the workflows: injection, excess permissions, unpinned
#                actions, credentials left behind, vulnerable actions
#   actionlint   the workflows' syntax and expressions, and their shell code
#   ShellCheck   the shell scripts, new ones included
#   gitleaks     secrets in any commit reachable from HEAD (.gitleaks.toml)
#   osv-scanner  known vulnerabilities in the Dart and npm packages that the
#                lockfiles name
#
# It needs uv, a full clone and the internet. zizmor asks GitHub about the
# actions with GH_TOKEN, or with the GitHub CLI's login; without either it
# leaves those checks out.
set -euo pipefail

zizmor=1.34.0
actionlint=1.7.12.25
shellcheck=0.12.0.1
gitleaks=8.30.1
osv_scanner=2.8.1

# The digests are those in the checksum files of the scanners' releases.
case "$(uname -s)-$(uname -m)" in
Linux-x86_64)
  gitleaks_file="gitleaks_${gitleaks}_linux_x64.tar.gz"
  gitleaks_sha256=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
  osv_scanner_file=osv-scanner_linux_amd64
  osv_scanner_sha256=57f5f728d1d2e5fe74c38e9e900d3ce707316b206360cfc3a798eb997d183b1f
  ;;
Darwin-arm64)
  gitleaks_file="gitleaks_${gitleaks}_darwin_arm64.tar.gz"
  gitleaks_sha256=b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5
  osv_scanner_file=osv-scanner_darwin_arm64
  osv_scanner_sha256=93c32a5854767fe0d99a5065ee082d9d9f62a20499b3dae2d0d7d21e62d84fe5
  ;;
*)
  echo "no pinned scanners for $(uname -s) $(uname -m)" >&2
  exit 1
  ;;
esac

cd "$(dirname "${BASH_SOURCE[0]}")/.."
if [[ "$(git rev-parse --is-shallow-repository)" != false ]]; then
  echo "a shallow clone lacks the commits to look for secrets in" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Usage: download <repository> <version> <file> <sha256>
download() {
  curl --fail --silent --show-error --location --output "$work/$3" \
    "https://github.com/$1/releases/download/v$2/$3"
  echo "$4  $work/$3" | shasum --algorithm 256 --check --quiet
}
download gitleaks/gitleaks "$gitleaks" "$gitleaks_file" "$gitleaks_sha256"
tar -xzf "$work/$gitleaks_file" -C "$work" gitleaks
download google/osv-scanner "$osv_scanner" "$osv_scanner_file" "$osv_scanner_sha256"
chmod +x "$work/$osv_scanner_file"

failed=()
# Usage: scan <name> <command...>
scan() {
  echo "== $1"
  "${@:2}" || failed+=("$1")
}

GH_TOKEN="${GH_TOKEN:-$(gh auth token 2>/dev/null || true)}"
if [[ -n "$GH_TOKEN" ]]; then export GH_TOKEN; else unset GH_TOKEN; fi
scan zizmor uvx "zizmor@$zizmor" --pedantic .github
unset GH_TOKEN
scan actionlint uvx --from "actionlint-py==$actionlint" --with "shellcheck-py==$shellcheck" actionlint
scripts=()
while IFS= read -r script; do scripts+=("$script"); done < <(
  git ls-files --cached --others --exclude-standard '*.sh'
)
scan shellcheck uvx --from "shellcheck-py==$shellcheck" shellcheck -x "${scripts[@]}"
scan gitleaks "$work/gitleaks" git --no-banner --redact --verbose .
scan osv-scanner "$work/$osv_scanner_file" scan source \
  --lockfile pubspec.lock --lockfile site/pnpm-lock.yaml

if ((${#failed[@]})); then
  echo "Findings from: ${failed[*]}" >&2
  exit 1
fi
echo "No security findings."
