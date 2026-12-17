#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p native/.build native/QA
swiftc -D CHECK -swift-version 5 -target "$(uname -m)-apple-macos14.0" native/Sources/*.swift native/Tests/*.swift -o native/.build/check
native/.build/check "$@"
