# shellcheck shell=bash
# Sourced by the scripts that sign with an Apple certificate from the
# environment (sign_ios_archive.sh, sign_macos_app.sh): keeps the certificate
# in a keychain of its own, with a password nobody else has, while they sign.

# Creates the keychain in <folder> with the PKCS12 certificate in it and has
# codesign and xcodebuild find it. Call close_signing_keychain when done, also
# after a failure.
#
# Usage: open_signing_keychain <folder> <certificate.p12> <its password>
open_signing_keychain() {
  local folder=$1 certificate=$2 certificate_password=$3 password line
  # The keychains searched until now. security prints each one indented and in
  # double quotes.
  searched_keychains=()
  while IFS= read -r line; do
    line=${line#"${line%%[![:space:]]*}"}
    line=${line#\"}
    searched_keychains+=("${line%\"}")
  done < <(security list-keychains -d user)
  signing_keychain="$folder/signing.keychain-db"
  password=$(openssl rand -hex 32)
  security create-keychain -p "$password" "$signing_keychain"
  security set-keychain-settings -lut 3600 "$signing_keychain"
  security unlock-keychain -p "$password" "$signing_keychain"
  security import "$certificate" -P "$certificate_password" \
    -f pkcs12 -k "$signing_keychain" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
    -k "$password" "$signing_keychain" >/dev/null
  # The certificate is looked for in the keychains the user searches.
  security list-keychains -d user \
    -s "$signing_keychain" ${searched_keychains[@]+"${searched_keychains[@]}"} >/dev/null
}

# Deletes the keychain, if there is one, and searches the user's again.
close_signing_keychain() {
  [[ -n "${signing_keychain:-}" ]] || return 0
  security list-keychains -d user \
    -s ${searched_keychains[@]+"${searched_keychains[@]}"} >/dev/null 2>&1 || true
  security delete-keychain "$signing_keychain" >/dev/null 2>&1 || true
}
