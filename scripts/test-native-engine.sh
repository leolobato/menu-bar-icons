#!/bin/bash
set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/menu-bar-native.XXXXXX")"
trap 'rm -rf "$fixture_dir"' EXIT

xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
    "$repo_dir/MenuBarIcons/MenuBarItemEngine.swift" \
    "$repo_dir"/MenuBarIcons/Engine/*.swift \
    "$repo_dir/scripts/NativeEngineFixtures.swift" \
    -o "$fixture_dir/NativeEngineFixtures"

# A second watchdog still removes the source process (and therefore its status
# items) if an unexpected native modal loop prevents the app's own timer firing.
python3 - "$fixture_dir/NativeEngineFixtures" <<'PY'
import subprocess
import sys

try:
    result = subprocess.run([sys.argv[1]], timeout=30, check=False)
except subprocess.TimeoutExpired:
    print("FAIL: native fixture exceeded its outer timeout", file=sys.stderr)
    sys.exit(124)
sys.exit(result.returncode)
PY
