#!/bin/sh
# dmbar — Instagram DMs in the macOS menu bar.
# Copyright (C) 2026 Jacob Wiltshire
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU Affero General Public License as published
# by the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version. See LICENSE.

# Builds, notarises and publishes a release to GitHub Releases, with the
# appcast Sparkle reads from the latest release.
#   ./release.sh 1.2.0
#
# Runs on the Mac, from a clean main that matches origin, with the screen
# unlocked (the keychain holds the notary credentials and the update key).
#   NOTARY_PROFILE  notarytool keychain profile (default terminus-notary: the
#                   Apple team's credentials, first saved for terminus)
#   NOTES           a Markdown file of release notes (default: the feat and
#                   fix commits since the last release)
set -eu
# NOTES is read after the cd below, so make it absolute first.
case "${NOTES:-}" in "" | /*) ;; *) NOTES="$(pwd)/$NOTES" ;; esac
cd "$(dirname "$0")/.."
ROOT=$(pwd)

die() { echo "release: $*" >&2; exit 1; }

VERSION=${1:-}
echo "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "usage: app/release.sh X.Y.Z"
TAG="v$VERSION"
NOTARY_PROFILE=${NOTARY_PROFILE:-terminus-notary}
REPO=rcnsh/dmbar
OUT="$ROOT/app/build/release/$VERSION"
ZIP="dmbar-$VERSION.zip"

# --- Preflight: everything that can fail cheaply fails before the build.
[ "$(git branch --show-current)" = main ] || die "not on main"
[ -z "$(git status --porcelain)" ] || die "the working tree isn't clean"
git fetch -q origin main --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || die "main doesn't match origin/main"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "$TAG already exists"
[ -z "${NOTES:-}" ] || [ -s "$NOTES" ] || die "NOTES file $NOTES is missing or empty"
gh auth status >/dev/null 2>&1 || die "gh isn't logged in"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 ||
  die "notarytool can't use the keychain profile $NOTARY_PROFILE: is the screen locked? Otherwise: xcrun notarytool store-credentials $NOTARY_PROFILE"
(cd app && swift package resolve --force-resolved-versions >/dev/null) || die "the Swift packages don't resolve to Package.resolved"
SIGN_UPDATE="$ROOT/app/.build/artifacts/sparkle/Sparkle/bin/sign_update"
[ -x "$SIGN_UPDATE" ] || die "no sign_update at $SIGN_UPDATE"
PREV=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)
if [ -n "$PREV" ]; then
  # Sparkle offers an update only when the build number goes up.
  [ "$(git rev-list --count HEAD)" -gt "$(git rev-list --count "$PREV")" ] || die "no commits since $PREV"
fi

make check

# --- Build and notarise.
RELEASE=1 VERSION="$VERSION" app/build.sh
APP="$ROOT/app/build/dmbar.app"
for code in "$APP" "$APP/Contents/MacOS/dmbard" "$APP/Contents/Frameworks/Sparkle.framework" \
  "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate" \
  "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app"; do
  codesign -dv "$code" 2>&1 | grep -q '^CodeDirectory .*flags=.*runtime' || die "$code isn't signed with the hardened runtime"
  codesign -dv "$code" 2>&1 | grep -q '^Timestamp=' || die "$code has no secure timestamp"
done

rm -rf "$OUT"
mkdir -p "$OUT"
ditto -c -k --keepParent "$APP" "$OUT/notarise.zip"
echo "notarising (this takes a few minutes)"
result=$(xcrun notarytool submit "$OUT/notarise.zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json) ||
  die "notarytool couldn't submit the app"
rm -f "$OUT/notarise.zip"
status=$(printf '%s' "$result" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("status", ""))')
if [ "$status" != Accepted ]; then
  id=$(printf '%s' "$result" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("id", ""))')
  die "Apple didn't accept the app ($status); its log: xcrun notarytool log $id --keychain-profile $NOTARY_PROFILE"
fi
xcrun stapler staple -q "$APP"
spctl --assess --type execute "$APP" || die "Gatekeeper refuses the app after notarising"
ditto -c -k --keepParent "$APP" "$OUT/$ZIP"

# --- Sign the update and write the appcast. sign_update reads the private
# key from the keychain item generate_keys --account dmbar made.
SIG=$("$SIGN_UPDATE" --account dmbar "$OUT/$ZIP") || die "sign_update couldn't sign $ZIP"
echo "$SIG" | grep -q 'sparkle:edSignature=' || die "sign_update gave no signature"

if [ -n "${NOTES:-}" ]; then
  cp "$NOTES" "$OUT/notes.md"
else
  range=${PREV:+$PREV..}HEAD
  git log --no-merges --format='%s' "$range" | grep -E '^(feat|fix)(\(.*\))?!?: ' |
    sed -E 's/^[a-z]+(\([^)]*\))?!?: /- /' >"$OUT/notes.md" || true
  [ -s "$OUT/notes.md" ] || echo "- Small fixes." >"$OUT/notes.md"
fi

BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")
MINOS=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")
python3 - "$OUT/appcast.xml" "$VERSION" "$BUILD" "$MINOS" "$SIG" "$OUT/notes.md" \
  "https://github.com/$REPO/releases/download/$TAG/$ZIP" "https://github.com/$REPO/releases/tag/$TAG" <<'EOF'
import html, re, sys
from email.utils import formatdate
out, version, build, minos, sig, notes, url, page = sys.argv[1:]
attrs = dict(re.findall(r'(sparkle:edSignature|length)="([^"]+)"', sig))
text = open(notes).read()
items = [l[2:].strip() for l in text.splitlines() if l.startswith(("- ", "* "))]
if items:
    desc = "<ul>" + "".join(f"<li>{html.escape(i)}</li>" for i in items) + "</ul>"
else:
    desc = "".join(f"<p>{html.escape(p.strip())}</p>" for p in text.split("\n\n") if p.strip())
open(out, "w").write(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>dmbar</title>
    <item>
      <title>{version}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{minos}</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>{page}</sparkle:fullReleaseNotesLink>
      <description><![CDATA[{desc}]]></description>
      <enclosure url="{url}" type="application/octet-stream"
        sparkle:edSignature="{attrs['sparkle:edSignature']}" length="{attrs['length']}"/>
    </item>
  </channel>
</rss>
""")
EOF

# --- Publish. gh makes the tag on GitHub at this commit.
gh release create "$TAG" "$OUT/$ZIP" "$OUT/appcast.xml" --repo "$REPO" --target "$(git rev-parse HEAD)" \
  --title "dmbar $VERSION" --notes-file "$OUT/notes.md"
git fetch -q origin --tags
live=$(curl -fsSL "https://github.com/$REPO/releases/latest/download/appcast.xml") || die "couldn't read the live appcast"
echo "$live" | grep -q "<sparkle:version>$BUILD</sparkle:version>" || die "the live appcast isn't build $BUILD"
echo "released $TAG: https://github.com/$REPO/releases/tag/$TAG"
