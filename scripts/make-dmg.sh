#!/bin/zsh
# Builds the Release app and packages it as build/TransPop.dmg: a disk image with
# TransPop.app and a shortcut to /Applications, so users can drag the app in.
#
# Usage: scripts/make-dmg.sh
# Uses only tools that ship with macOS and Xcode (xcodebuild, codesign, hdiutil, ditto).
#
# Signing: the app is built ad hoc, then signed with the project's own self-signed certificate
# "TransPop Signing" (in the maintainer's login keychain; backup and setup in DESIGN.md →
# "Release signing"). macOS identifies an app for its privacy permissions (Accessibility,
# Screen Recording) by its designated requirement. Ad hoc, that is the hash of each build, so
# every update looked like a new app and lost its permissions; with this certificate it is the
# bundle ID plus the certificate, the same for every release. The certificate carries no
# Apple ID or team ID, and the script refuses any Apple-issued identity. Gatekeeper treats the
# app like an ad-hoc one (not notarized).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
DERIVED="$BUILD/DerivedData-dmg"
APP="$DERIVED/Build/Products/Release/TransPop.app"
STAGING="$BUILD/dmg-staging"
DMG="$BUILD/TransPop.dmg"

IDENTITY="TransPop Signing"
# SHA-1 of the "TransPop Signing" certificate. Every release must be signed with this exact
# certificate; a different one (even with the same name) would make users grant permissions again.
CERTIFICATE_SHA1="2CFD3CDEFB7909DB5D54B88E7A0BBBB1437011E0"
REQUIREMENT="identifier \"local.transpop.TransPop\" and certificate leaf = H\"${CERTIFICATE_SHA1:l}\""

if ! security find-identity -p codesigning | grep -q "$CERTIFICATE_SHA1 \"$IDENTITY\""; then
  echo "error: the \"$IDENTITY\" certificate ($CERTIFICATE_SHA1) isn't in the keychain." >&2
  echo "       Import the backup (.p12) into the login keychain; see DESIGN.md → \"Release signing\"." >&2
  exit 1
fi

echo "Building Release…"
xcodebuild -project "$ROOT/TransPop.xcodeproj" -scheme TransPop -configuration Release \
  -derivedDataPath "$DERIVED" build -quiet \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=

# The linker leaves debugging entries in the executable: the full path of every source and object
# file, so the maintainer's user name and folders. Take them out before signing. Function names stay,
# and the full symbols are kept next to the app (TransPop.app.dSYM) to read crash reports with.
strip -S "$APP/Contents/MacOS/TransPop"
# grep answers 1 when it finds nothing; any other failure stops the script instead of passing for clean.
LEAKS="$(LC_ALL=C grep -rlaF -e "/Users/" -e "$HOME" -e "$ROOT" "$APP" || [[ $? == 1 ]])"
if [[ -n "$LEAKS" ]]; then
  echo "error: paths on this Mac are still in the app; refusing to package it:" >&2
  echo "$LEAKS" >&2
  exit 1
fi

echo "Signing with \"$IDENTITY\"…"
codesign --force --sign "$CERTIFICATE_SHA1" --options runtime --timestamp=none "$APP"
codesign --verify --strict "$APP"

SIGNATURE="$(codesign -dvv "$APP" 2>&1)"
if print -r -- "$SIGNATURE" | grep -q -E '^TeamIdentifier=[A-Z0-9]' \
   || print -r -- "$SIGNATURE" | grep '^Authority=' | grep -v -q -x "Authority=$IDENTITY"; then
  echo "error: the app carries a developer identity; refusing to package it" >&2
  exit 1
fi
if [[ "$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')" != "$REQUIREMENT" ]]; then
  echo "error: unexpected designated requirement; permissions wouldn't carry over to this build" >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
echo "Packaging TransPop $VERSION…"

rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/TransPop.app"
ln -s /Applications "$STAGING/Applications"

hdiutil create -volname "TransPop $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DMG" -quiet
rm -rf "$STAGING"

echo "Created $DMG ($(du -h "$DMG" | cut -f1)), signed with \"$IDENTITY\""
