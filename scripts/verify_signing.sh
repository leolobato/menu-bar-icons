#!/bin/sh
set -eu
app_bundle=${1:?Usage: verify_signing.sh APP_BUNDLE}
signature=$(/usr/bin/codesign --display --verbose=2 "$app_bundle" 2>&1)
case "$signature" in
    *Signature=adhoc*|*TeamIdentifier=not\ set*)
        echo "A certificate-backed signature is required so Accessibility approvals survive rebuilds." >&2
        echo "Configure your Developer ID in Configuration/LocalSigning.xcconfig." >&2
        exit 1
        ;;
esac
/usr/bin/codesign --verify --strict "$app_bundle"
