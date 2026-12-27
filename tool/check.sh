#!/usr/bin/env bash
# Code-quality checks for the whole workspace. Every check must pass; see
# AGENTS.md. `--static` skips the test suites (used by the Android, iOS and macOS
# builds, which refuse to build when a static check fails).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# Xcode and Gradle run this with a minimal PATH; Flutter's SDK has dart.
if [[ -n "${FLUTTER_ROOT:-}" ]]; then
  PATH="$FLUTTER_ROOT/bin:$PATH"
fi

static_only=false
for arg in "$@"; do
  case "$arg" in
  --static) static_only=true ;;
  *)
    echo "usage: tool/check.sh [--static]" >&2
    exit 2
    ;;
  esac
done

failed=()
step() {
  local name="$1"
  shift
  echo "== $name"
  if ! "$@"; then
    failed+=("$name")
  fi
}

dart_packages=(packages/gr_protocol packages/gr_fake_camera packages/gr2_emulator)
flutter_packages=(packages/gr_camera app)

# Format source directories rather than package roots so generated files under
# `app/build/` (such as `flutter test integration_test`'s `build/test/listener_0.dart`
# during a Gradle or Xcode build) are not checked.
format_targets=(tool)
for p in "${dart_packages[@]}" "${flutter_packages[@]}"; do
  for dir in bin lib test integration_test; do
    [[ -d "$p/$dir" ]] && format_targets+=("$p/$dir")
  done
done
step "format" dart format --output=none --set-exit-if-changed \
  "${format_targets[@]}"

for p in "${dart_packages[@]}" "${flutter_packages[@]}"; do
  step "analyze $p" bash -c "cd '$p' && dart analyze --fatal-infos"
done
step "analyze tool" dart analyze --fatal-infos tool

step "camera layer boundary" "$root/tool/check_boundary.sh"
step "app layers" dart run tool/check_layers.dart app/lib
step "translated text" dart run tool/check_strings.dart app/lib
step "translations" dart run tool/check_translations.dart app/lib/l10n

if [[ "$static_only" == false ]]; then
  for p in "${dart_packages[@]}"; do
    step "test $p" bash -c "cd '$p' && dart test"
  done
  for p in "${flutter_packages[@]}"; do
    if [[ -d "$p/test" ]]; then
      step "test $p" bash -c "cd '$p' && flutter test --no-pub"
    fi
  done
  step "test tool/check_layers" dart run tool/check_layers_test.dart
  step "test tool/app_store" python3 -m unittest discover -s tool/app_store -p '*_test.py'
  # The website's types, lint, formatting and build, which also fails on a
  # missing translation. Not in --static: the app's builds don't need Node.
  step "site" bash -c "cd site && pnpm install --frozen-lockfile --silent && pnpm check && pnpm build"
fi

if ((${#failed[@]})); then
  printf 'FAILED: %s\n' "${failed[@]}" >&2
  exit 1
fi
echo "All checks passed."
