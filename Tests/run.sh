#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
python3 Tests/fixture.py "$PWD/.build/fixture"
# Keep tests off the installed port and never send anything to a desktop.
sed -e 's/18731/18732/g' -e 's/Desktop.send(/mockPaste(/g' -e 's/AXIsProcessTrusted()/true/g' -e 's/locked()/false/g' Sources/Server.swift > .build/TestServer.swift
grep -q 'mockPaste(' .build/TestServer.swift
swiftc -module-cache-path "$PWD/.build/cache" -target "$(uname -m)-apple-macos13.0" Sources/{History,Paste,Mac,Photos,Route,Background}.swift .build/TestServer.swift Tests/main.swift -o .build/test
.build/test "$PWD/.build/fixture" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
sleep 1
node Tests/web.cjs
node Tests/panels.cjs
