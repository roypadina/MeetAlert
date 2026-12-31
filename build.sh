#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build -c release --arch arm64 --arch x86_64  # universal
BIN=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)
APP=build/MeetAlert.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp CHANGELOG.md "$APP/Contents/Resources/"
# Relay for Report a Bug + usage data: release builds only, never committed, so forks and source builds post nowhere.
if [ -n "${FEEDBACK_ENDPOINT:-}" ]; then
  case "$FEEDBACK_ENDPOINT" in https://*) ;; *) echo "FEEDBACK_ENDPOINT must start with https://" >&2; exit 1;; esac
  /usr/libexec/PlistBuddy -c "Add :FeedbackEndpoint string '$FEEDBACK_ENDPOINT'" "$APP/Contents/Info.plist"
fi
echo "FeedbackEndpoint: ${FEEDBACK_ENDPOINT:-none (reports open GitHub in the browser, no usage data)}"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"  # macOS 14/15 icon (CFBundleIconFile)
# macOS 26+ icon with Dark/Clear/Tinted looks, once an Icon Composer AppIcon.icon exists (needs Xcode 26+ actool).
if [ -d AppIcon.icon ]; then
  # Absolute paths only: Xcode 27 actool resolves relative ones in its shared daemon's cwd (another build's folder).
  xcrun actool "$PWD/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist "$PWD/$APP/icon-partial.plist" >/dev/null
  rm -f "$APP/icon-partial.plist"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$APP/Contents/Info.plist"
fi
cp "$BIN/MeetAlert" "$APP/Contents/MacOS/MeetAlert"
# Sparkle (in-app updates): the framework SwiftPM puts next to the binary; ditto keeps its symlinks.
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
# Stable identity (when in the keychain) keeps Calendar/notification grants across updates; ad-hoc otherwise.
# No hardened runtime: it was never enabled, and it would need the calendar entitlement.
ID="${MEETALERT_SIGN_IDENTITY:-}"
if [ -z "$ID" ] && security find-identity -v -p codesigning | grep -q "KeyLayoutSwitcher Dev"; then
  ID="KeyLayoutSwitcher Dev"
fi
SIGN="${ID:--}"
# Inside-out: Sparkle's helpers and framework, then the app.
find "$APP/Contents" -depth \( -name '*.framework' -o -name '*.xpc' -o -name '*.app' -o -name '*.dylib' \
  -o \( -name Autoupdate -type f \) \) | while read -r f; do
  codesign --force --preserve-metadata=identifier,entitlements,flags --sign "$SIGN" "$f"
done
codesign --force --sign "$SIGN" --identifier com.roy.meetalert "$APP"
codesign --verify --deep --strict "$APP"
if [ -n "$ID" ]; then echo "signed with: $ID"; else echo "stable signing identity not found: ad-hoc signed"; fi
echo "built $APP"

# RELEASE=1: zip for GitHub Releases + the cask, and the Sparkle feed (uploaded next to the zip) when the
# maintainer's key matching SUPublicEDKey is in the keychain; any other key makes a feed every copy refuses.
if [ -n "${RELEASE:-}" ]; then
  rm -f build/MeetAlert.zip
  ditto -c -k --keepParent "$APP" build/MeetAlert.zip
  echo "SHA-256: $(shasum -a 256 build/MeetAlert.zip | cut -d' ' -f1)"
  SPARKLE=.build/artifacts/sparkle/Sparkle/bin
  if [ "$("$SPARKLE/generate_keys" -p 2>/dev/null || true)" = "$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' Info.plist)" ]; then
    VER=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
    D=$(mktemp -d)
    cp build/MeetAlert.zip "$D/"
    # Sparkle needs this release and every older release to show changes across skipped updates.
    awk -v v="## [$VER]" '($0 == v || index($0, v " - ") == 1) {f=1} f' CHANGELOG.md > "$D/MeetAlert.md"
    rm -f build/appcast.xml  # generate_appcast merges into an existing file
    "$SPARKLE/generate_appcast" --embed-release-notes \
      --download-url-prefix "https://github.com/roypadina/MeetAlert/releases/download/v$VER/" \
      -o build/appcast.xml "$D"
    rm -rf "$D"
    echo build/appcast.xml
  else
    echo "Sparkle signing key (matching SUPublicEDKey) not in the keychain: no appcast.xml"
  fi
fi
