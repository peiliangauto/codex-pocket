#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
swiftc -module-cache-path "$PWD/.build/cache" Sources/{Background,Server,History,Paste,Route,Photos,Mac}.swift Tests/Offline/main.swift -o .build/offline-test
dir=$(mktemp -d /private/tmp/pocket-local-test.XXXXXXXX)
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/.codex"
cat > "$dir/.codex/config.toml" <<'EOF'
model = "test"
model_provider = "stub"
sandbox_mode = "read-only"
[analytics]
enabled = false
[model_providers.stub]
name = "offline"
base_url = "http://127.0.0.1:1/v1"
wire_api = "responses"
request_max_retries = 0
stream_max_retries = 0
EOF
env -i HOME="$dir" PATH='/usr/bin:/bin:/usr/sbin:/sbin' TMPDIR="$dir" HTTPS_PROXY=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 NO_PROXY=127.0.0.1 .build/offline-test "$dir"
