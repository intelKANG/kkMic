#!/bin/zsh
set -euo pipefail
root="${0:A:h:h}"
cd "$root"

resolve_codesign_identity() {
  if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    print -r -- "$CODESIGN_IDENTITY"
    return
  fi
  local identities id
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  id="$(print -r -- "$identities" | awk '/"Developer ID Application:/ {print $2; exit}')"
  if [[ -z "$id" ]]; then
    id="$(print -r -- "$identities" | awk '/"Apple Development:/ {print $2; exit}')"
  fi
  if [[ -n "$id" ]]; then
    print -r -- "$id"
  else
    print -r -- "-"
  fi
}

is_blackhole_built_driver() {
  local drv="$1"
  local plist="$drv/Contents/Info.plist"
  [[ -d "$drv" && -f "$plist" ]] || return 1
  local bundle_id provenance
  bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null || true)"
  provenance="$(/usr/libexec/PlistBuddy -c 'Print :kkMicBuildSource' "$plist" 2>/dev/null || true)"
  [[ "$bundle_id" == "local.kkmic.driver" && "$provenance" == ExistentialAudio/BlackHole@* ]]
}

driver_build="$root/.build/kkMic.driver"
if ! is_blackhole_built_driver "$driver_build"; then
  if command -v xcodebuild >/dev/null 2>&1 && xcodebuild -version >/dev/null 2>&1; then
    "$root/Driver/build-blackhole-driver.sh"
  fi
fi

"$root/Scripts/build-helper.sh"
swift build -c release

app="$root/dist/kkMic.app"
contents="$app/Contents"
/bin/rm -rf "$app"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$root/.build/release/kkMic" "$contents/MacOS/kkMic"
cp "$root/Native/Info.plist" "$contents/Info.plist"
cp "$root/Native/Assets/kkMic.icns" "$contents/Resources/kkMic.icns"
cp "$root/Native/Assets/kkMic-logo.png" "$contents/Resources/kkMic-logo.png"
cp "$root/Native/Assets/kkMic-Bluetooth-Logging.mobileconfig" "$contents/Resources/kkMic-Bluetooth-Logging.mobileconfig"
if [[ -f "$root/Driver/LICENSES/BlackHole-GPL-3.0.txt" ]]; then
  cp "$root/Driver/LICENSES/BlackHole-GPL-3.0.txt" "$contents/Resources/BlackHole-GPL-3.0.txt"
fi
ditto "$root/.build/kkMicRemoteHelper.app" "$contents/Resources/kkMicRemoteHelper.app"

sign_identity="$(resolve_codesign_identity)"
ts_flag="--timestamp=none"
if [[ "${CODESIGN_TIMESTAMP:-0}" == "1" ]]; then
  ts_flag="--timestamp"
fi

# Sign inside-out: 1) kkMic.driver -> 2) kkMicRemoteHelper.app -> 3) kkMic.app
if is_blackhole_built_driver "$driver_build"; then
  ditto "$driver_build" "$contents/Resources/kkMic.driver"
  if [[ "$sign_identity" == "-" ]]; then
    codesign --force --deep --sign - --timestamp=none "$contents/Resources/kkMic.driver"
  else
    codesign --force --deep --options runtime "$ts_flag" --sign "$sign_identity" "$contents/Resources/kkMic.driver"
  fi
  codesign --verify --deep --strict "$contents/Resources/kkMic.driver"
else
  if [[ "${ALLOW_MISSING_DRIVER:-0}" == "1" ]]; then
    print -u2 "Warning: skipping kkMic.driver bundling (ALLOW_MISSING_DRIVER=1)."
  else
    print -u2 "Error: kkMic.driver is missing or not built from BlackHole source ($driver_build)."
    print -u2 "Run Driver/build-blackhole-driver.sh with full Xcode selected, or set ALLOW_MISSING_DRIVER=1 for unsigned local testing."
    exit 1
  fi
fi

app_entitlements="$root/Native/kkMic.entitlements"
helper_entitlements="$root/Native/Helper/kkMicRemoteHelper.entitlements"
if [[ "$sign_identity" == "-" ]]; then
  codesign --force --sign - --timestamp=none --entitlements "$helper_entitlements" --requirements '=designated => identifier "local.kkvoice.remote-helper"' "$contents/Resources/kkMicRemoteHelper.app"
  codesign --force --sign - --timestamp=none --entitlements "$app_entitlements" --requirements '=designated => identifier "local.kkvoice.app"' "$app"
else
  codesign --force --options runtime "$ts_flag" --entitlements "$helper_entitlements" --sign "$sign_identity" "$contents/Resources/kkMicRemoteHelper.app"
  codesign --force --options runtime "$ts_flag" --entitlements "$app_entitlements" --sign "$sign_identity" "$app"
fi

codesign --verify --deep --strict "$app"
print "Built: $app (signed with $sign_identity)"
