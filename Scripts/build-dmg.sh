#!/bin/zsh
set -euo pipefail
root="${0:A:h:h}"
cd "$root"

usage() {
  cat <<'EOF'
Usage: Scripts/build-dmg.sh [--build] [--output <path>] [--skip-finder-layout]

Options:
  --build                Rebuild dist/kkMic.app via Scripts/build-app.sh before packaging
  --output <path>        Override output DMG path (same as DMG_OUTPUT env)
  --skip-finder-layout   Skip AppleScript Finder window styling (useful for headless CI)
  -h, --help             Show this help message

Environment:
  DMG_OUTPUT             Override output .dmg path (default: dist/kkMic-<version>.dmg)
  DMG_VOLUME_NAME        Volume name mounted by the DMG (default: kkMic)
  DMG_FINDER_TIMEOUT     Seconds before Finder layout osascript falls back (default: 20)
  DMG_SKIP_FINDER_LAYOUT Set to 1 to skip AppleScript Finder layout
  CODESIGN_IDENTITY      Signing identity (default: auto-detect Developer ID Application)
  CODESIGN_TIMESTAMP     Set to 1 to enable --timestamp on codesign
EOF
}

force_build=0
skip_finder_layout="${DMG_SKIP_FINDER_LAYOUT:-0}"
output_override=""

while (( $# > 0 )); do
  case "$1" in
    --build)
      force_build=1
      shift
      ;;
    --output)
      if (( $# < 2 )); then
        print -u2 "Error: --output requires a file path."
        exit 1
      fi
      output_override="$2"
      shift 2
      ;;
    --skip-finder-layout)
      skip_finder_layout=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      print -u2 "Error: unknown argument '$1'"
      usage >&2
      exit 1
      ;;
  esac
done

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

detach_dmg() {
  local target="$1"
  [[ -n "$target" ]] || return 0
  local attempt
  for attempt in 1 2 3 4 5; do
    if hdiutil detach "$target" -quiet 2>/dev/null; then
      return 0
    fi
    sleep 1
  done
  hdiutil detach "$target" -force -quiet 2>/dev/null || true
}

app="$root/dist/kkMic.app"
if (( force_build )) || [[ ! -d "$app" ]]; then
  "$root/Scripts/build-app.sh"
fi

plist="$app/Contents/Info.plist"
if [[ ! -f "$plist" ]]; then
  print -u2 "Error: $plist not found."
  exit 1
fi

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || true)"
if [[ -z "$version" ]]; then
  print -u2 "Error: CFBundleShortVersionString missing in $plist."
  exit 1
fi

vol_name="${DMG_VOLUME_NAME:-kkMic}"
dmg_output="${output_override:-${DMG_OUTPUT:-$root/dist/kkMic-${version}.dmg}}"
bg_png="$root/.build/dmg-bg.png"
finder_timeout="${DMG_FINDER_TIMEOUT:-20}"

staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/kkmic-dmg-stage.XXXXXX")"
rw_dir="$(mktemp -d "${TMPDIR:-/tmp}/kkmic-dmg-rw.XXXXXX")"
rw_dmg="$rw_dir/kkMic-${version}-rw.dmg"
attached_device=""

cleanup() {
  if [[ -n "$attached_device" ]]; then
    detach_dmg "$attached_device"
    attached_device=""
  fi
  /bin/rm -rf "$staging_dir" "$rw_dir"
}
trap cleanup EXIT INT TERM

# 1. Generate Retina DMG background (640x400 @2x = 1280x800 px, 144 DPI).
swift "$root/Scripts/generate-dmg-bg.swift" "$bg_png"

# 2. Populate staging folder (kkMic.app + /Applications symlink + hidden background).
ditto "$app" "$staging_dir/kkMic.app"
ln -s /Applications "$staging_dir/Applications"
mkdir -p "$staging_dir/.background"
cp "$bg_png" "$staging_dir/.background/background.png"

# 3. Create read-write temporary DMG with headroom for HFS+ metadata and .DS_Store.
staging_kb="$(du -sk "$staging_dir" | awk '{print $1}')"
dmg_mb=$(( (staging_kb / 1024) + 32 ))
if (( dmg_mb < 40 )); then
  dmg_mb=40
fi

print "Creating read-write DMG (${dmg_mb} MB)..."
hdiutil create \
  -srcfolder "$staging_dir" \
  -volname "$vol_name" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -size "${dmg_mb}m" \
  -quiet \
  "$rw_dmg"

# 4. Attach RW DMG and configure Finder icon view layout (with safe timeout/fallback).
attach_out="$(hdiutil attach -readwrite -noverify -noautoopen "$rw_dmg")"
attached_device="$(print -r -- "$attach_out" | awk -F'\t' '$1 ~ /^\/dev\/disk/ {gsub(/[[:space:]]+$/, "", $1); print $1; exit}')"
mount_point="$(print -r -- "$attach_out" | awk -F'\t' '$3 ~ /^\/Volumes\// {print $3; exit}')"

if [[ -z "$attached_device" || -z "$mount_point" ]]; then
  print -u2 "Error: failed to attach temporary DMG ($rw_dmg)."
  exit 1
fi

apply_finder_layout() {
  local mp="$1"
  local timeout_sec="$2"

  if (( skip_finder_layout )); then
    print "Skipping Finder layout (DMG_SKIP_FINDER_LAYOUT=1)."
    return 0
  fi

  if ! pgrep -x Finder >/dev/null 2>&1; then
    print -u2 "Warning: Finder is not running; skipping Finder window layout."
    return 0
  fi

  local err_log="$rw_dir/osascript.err"
  local osa_pid=""
  local elapsed=0

  osascript - "$mp" "background.png" > /dev/null 2>"$err_log" <<'APPLESCRIPT' &
on run argv
  set mountPath to item 1 of argv
  set bgFileName to item 2 of argv
  set appAlias to (POSIX file (mountPath & "/kkMic.app")) as alias
  with timeout of 15 seconds
    tell application "Finder"
      -- Resolve the exact mounted disk via its POSIX path (safe even when another
      -- /Volumes/kkMic is already mounted and this RW image mounts at /Volumes/kkMic 1),
      -- and probe Finder Automation access before opening any Finder window.
      set targetDisk to disk of (item appAlias)
      tell targetDisk
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {160, 120, 800, 520}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 104
        set text size of viewOptions to 13
        set label position of viewOptions to bottom
        set shows item info of viewOptions to false
        set background picture of viewOptions to file (".background:" & bgFileName)
        set position of item "kkMic.app" of container window to {170, 205}
        set position of item "Applications" of container window to {470, 205}
        close
        open
        update without registering applications
        delay 2
        close
      end tell
    end tell
  end timeout
end run
APPLESCRIPT
  osa_pid=$!

  while kill -0 "$osa_pid" 2>/dev/null; do
    if (( elapsed >= timeout_sec )); then
      kill "$osa_pid" 2>/dev/null || true
      sleep 1
      kill -9 "$osa_pid" 2>/dev/null || true
      wait "$osa_pid" 2>/dev/null || true
      print -u2 "Warning: Finder layout timed out after ${timeout_sec}s (likely headless/TCC restricted); continuing without custom Finder layout."
      return 0
    fi
    sleep 1
    elapsed=$(( elapsed + 1 ))
  done

  if ! wait "$osa_pid"; then
    local err_msg
    err_msg="$(tr '\n' ' ' < "$err_log" 2>/dev/null || true)"
    print -u2 "Warning: Finder layout skipped (${err_msg:-osascript exited non-zero}); continuing without custom Finder layout."
    return 0
  fi

  print "Applied Finder layout (640x400, icon size 104, kkMic.app@{170,205}, Applications@{470,205})."
}

sleep 1
apply_finder_layout "$mount_point" "$finder_timeout"
chflags hidden "$mount_point/.background" 2>/dev/null || true
sync
sleep 1

# 5. Detach cleanly and convert to compressed read-only UDZO DMG.
detach_dmg "$attached_device"
attached_device=""

mkdir -p "${dmg_output:h}"
/bin/rm -f "$dmg_output"

print "Converting to compressed UDZO DMG: $dmg_output..."
hdiutil convert "$rw_dmg" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -quiet \
  -o "$dmg_output"

# 6. Sign the DMG and verify signature.
sign_identity="$(resolve_codesign_identity)"
ts_flag="--timestamp=none"
if [[ "${CODESIGN_TIMESTAMP:-0}" == "1" ]]; then
  ts_flag="--timestamp"
fi

if [[ "$sign_identity" == "-" ]]; then
  print -u2 "Warning: no Developer ID Application / Apple Development identity found; using ad-hoc signature."
  codesign --force --sign - --identifier "local.kkvoice.dmg" --timestamp=none "$dmg_output"
else
  codesign --force --sign "$sign_identity" --identifier "local.kkvoice.dmg" "$ts_flag" "$dmg_output"
fi

codesign --verify --verbose=2 "$dmg_output"
print "Built: $dmg_output (signed with $sign_identity)"
