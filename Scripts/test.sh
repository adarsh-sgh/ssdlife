#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
developer=$(xcode-select -p)
if [[ $developer == */CommandLineTools ]]; then
    # The standalone CLT ships Testing without its Foundation overlay module.
    frameworks="$developer/Library/Developer/Frameworks"
    exec swift test --disable-xctest -Xswiftc "-F$frameworks" \
        -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
        -Xlinker -rpath -Xlinker "$frameworks" "$@"
fi
exec swift test "$@"
