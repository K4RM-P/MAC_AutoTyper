#!/bin/bash
# Runs the engine tests. With only the Command Line Tools installed, SwiftPM doesn't find the
# Swift Testing macro plugin on its own, so pass its path explicitly (harmless with full Xcode).
set -euo pipefail
cd "$(dirname "$0")/.."
PLUGINS="$(dirname "$(xcrun --find swift-frontend)")/../lib/swift/host/plugins/testing"
exec swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
