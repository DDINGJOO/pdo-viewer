#!/bin/bash
# Runs all tests. Some Command Line Tools releases lose the Swift Testing macro plugin on every other
# build ("plugin for module 'TestingMacros' not found"), so its location is passed explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."
flags=()
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$plugins" ]; then flags=(-Xswiftc -plugin-path -Xswiftc "$plugins"); fi
exec swift test ${flags[@]+"${flags[@]}"} "$@"
