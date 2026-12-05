#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
gate_binary=$(mktemp "${TMPDIR:-/tmp}/kkmic-capture-gate.XXXXXXXX")
profiles_binary=$(mktemp "${TMPDIR:-/tmp}/kkmic-remote-profiles.XXXXXXXX")
helper_binary=$(mktemp "${TMPDIR:-/tmp}/kkmic-remote-helper-tests.XXXXXXXX")
trap 'rm -f "$gate_binary" "$profiles_binary" "$helper_binary"' EXIT

clang -std=c11 -Wall -Wextra -Werror -I "$root/Native/Helper" \
  "$root/NativeTests/capture-gate.c" -o "$gate_binary"
"$gate_binary"

cc -std=c11 -Wall -Wextra -Werror -I "$root/Native/Helper" \
  "$root/NativeTests/remote-profiles-tests.c" -o "$profiles_binary"
"$profiles_binary"

clang -fobjc-arc -Wall -Werror -Wno-unused-parameter -mmacosx-version-min=12.0 \
  -DKKMIC_HELPER_TESTING=1 -I "$root/Native/Helper" \
  -framework Foundation -framework AppKit -framework CoreBluetooth \
  -framework CoreGraphics -framework IOKit -framework Carbon -framework ApplicationServices \
  "$root/NativeTests/remote-helper-tests.m" -o "$helper_binary"
"$helper_binary"
