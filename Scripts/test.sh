#!/bin/zsh
# Runs the tests. With only the Command Line Tools installed, Swift Testing has to be pointed out.
set -euo pipefail
cd "${0:A:h}/.."
frameworks=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
flags=()
if [[ $(xcode-select -p) == *CommandLineTools* ]]; then
  flags=(-Xswiftc -F$frameworks -Xlinker -F$frameworks -Xlinker -rpath -Xlinker $frameworks)
fi
swift test $flags "$@"
