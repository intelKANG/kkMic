#!/bin/zsh
set -euo pipefail
root="${0:A:h:h}"
cd "$root"

suites=(
  "./NativeTests/run.sh"
  "./AudioTests/run.sh"
  "./SessionTests/run.sh"
  "./SnapNoteTests/run.sh"
)

if [[ -x "./KeyboardTests/run.sh" ]]; then
  suites+=("./KeyboardTests/run.sh")
fi

for suite in "${suites[@]}"; do
  print "==> Running $suite"
  "$suite"
done

print "==> Running swift test"
swift test
print "All test suites passed."
