#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
check_dir=$(mktemp -d "${TMPDIR:-/tmp}/menu-bar-icons-settings.XXXXXX")
trap 'rm -rf "$check_dir"' EXIT
xcrun swiftc -swift-version 6 -parse-as-library \
    MenuBarIcons/Core/*.swift MenuBarIcons/AppAppearance.swift MenuBarIcons/AppModel.swift \
    scripts/check_settings.swift -o "$check_dir/check-settings"
"$check_dir/check-settings"
