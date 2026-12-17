#!/bin/sh
# dmbar — Instagram DMs in the macOS menu bar.
# Copyright (C) 2026 Jacob Wiltshire
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published
# by the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version. See LICENSE.

# Builds build/dmbar.app: the Swift app with the Go daemon and Sparkle inside.
#   ./build.sh           build
#   ./build.sh install   build, copy to /Applications and open
#
# VERSION sets the version shown (default: from the last v* tag). The build
# number Sparkle compares is the commit count, so a build from main is never
# offered the release it came after (BUILD overrides it, for testing an
# update locally). RELEASE=1 is for release.sh: it needs a
# Developer ID and adds the secure timestamp notarisation wants.
set -eu
cd "$(dirname "$0")"

swift build -c release --arch arm64 --force-resolved-versions
OUT="$(swift build -c release --arch arm64 --force-resolved-versions --show-bin-path)"

APP=build/dmbar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$OUT/Dmbar" "$APP/Contents/MacOS/Dmbar"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/Dmbar"
# The daemon sits beside the executable, where Bundle.url(forAuxiliaryExecutable:) looks.
(cd .. && CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags "-s -w" -o "app/$APP/Contents/MacOS/dmbard" ./cmd/dmbard)
# The XPC services are for sandboxed apps only; dmbar isn't sandboxed.
ditto "$OUT/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" "$APP/Contents/Frameworks/Sparkle.framework/XPCServices"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

PLIST="$APP/Contents/Info.plist"
cp Support/Info.plist "$PLIST"
if [ -z "${VERSION:-}" ]; then
  VERSION=$(git describe --tags --match 'v[0-9]*' 2>/dev/null | sed 's/^v//') || VERSION=""
  [ -n "$VERSION" ] || VERSION=0.0.0-dev
fi
BUILD=${BUILD:-$(git rev-list --count HEAD)}
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$PLIST"

# Sign with the Developer ID when it is in the keychain, else ad hoc. A stable
# identity keeps the notification and login-item permissions across rebuilds.
# SIGN_IDENTITY=- forces an ad hoc build.
#
# By SHA-1 hash, not name: a renewed certificate has the same name as the one
# it replaces, and codesign refuses a name that matches two. Of the valid
# identities, the one whose certificate expires last wins.
newest_developer_id() {
  valid=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2}')
  pem= hash=
  security find-certificate -a -c "Developer ID Application" -Z -p 2>/dev/null |
    while IFS= read -r line; do
      case $line in
        "SHA-1 hash: "*) hash=${line#SHA-1 hash: }; pem= ;;
        "-----BEGIN CERTIFICATE-----") pem=$line ;;
        "-----END CERTIFICATE-----")
          end=$(printf '%s\n%s\n' "$pem" "$line" | openssl x509 -noout -enddate | cut -d= -f2)
          case $valid in *"$hash"*) echo "$(date -j -f '%b %e %T %Y %Z' "$end" +%s) $hash" ;; esac
          pem= ;;
        *) [ -n "$pem" ] && pem="$pem
$line" ;;
      esac
    done | sort -rn | awk '{print $2; exit}'
}
if [ -z "${SIGN_IDENTITY:-}" ]; then
  SIGN_IDENTITY=$(newest_developer_id)
fi
[ "$SIGN_IDENTITY" = - ] && SIGN_IDENTITY=""
TS=--timestamp=none
if [ -n "${RELEASE:-}" ]; then
  [ -n "$SIGN_IDENTITY" ] || { echo "no Developer ID Application certificate in the keychain; a release needs one" >&2; exit 1; }
  TS=--timestamp
fi
sign() { codesign --force --options runtime "$TS" --sign "${SIGN_IDENTITY:--}" "$@"; }
# Inside out: Sparkle's helpers, the framework, the daemon, then the app.
FW="$APP/Contents/Frameworks/Sparkle.framework"
sign "$FW/Versions/B/Autoupdate"
sign "$FW/Versions/B/Updater.app"
sign "$FW"
sign --identifier sh.rcn.dmbar.dmbard "$APP/Contents/MacOS/dmbard"
if [ -n "$SIGN_IDENTITY" ]; then
  sign --identifier sh.rcn.dmbar "$APP"
else
  # An ad hoc build has no Team ID, so library validation would refuse to
  # load Sparkle; the hardened runtime is told not to check.
  ENT=$(mktemp -t dmbar-ent)
  trap 'rm -f "$ENT"' EXIT
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
    '<plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>' >"$ENT"
  sign --identifier sh.rcn.dmbar --entitlements "$ENT" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "built $APP $VERSION ($BUILD), signed: ${SIGN_IDENTITY:-ad hoc}"

if [ "${1:-}" = install ]; then
  pkill -x Dmbar 2>/dev/null || true
  rm -rf /Applications/dmbar.app
  cp -R "$APP" /Applications/dmbar.app
  open /Applications/dmbar.app
  echo "installed /Applications/dmbar.app"
fi
