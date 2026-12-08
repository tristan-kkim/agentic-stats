#!/bin/bash
# Ad-hoc sign an Agentic Stats build so macOS accepts its login item
# (SMAppService) and loads the widget extension. A bundle with no signature
# at all is rejected by both. Usage: adhoc-sign.sh <path/to/Stats.app> <repo root>
set -euo pipefail
APP="$1"
ROOT="${2:-.}"
TEAM="$(/usr/libexec/PlistBuddy -c 'Print TeamId' "$APP/Contents/Info.plist")"
TMP="$(mktemp -d)"
expand() { sed "s/\$(TeamIdentifierPrefix)/${TEAM}./g" "$1" > "$2"; }
expand "$ROOT/Stats/Supporting Files/Stats.entitlements" "$TMP/app.entitlements"
expand "$ROOT/Widgets/Supporting Files/Widgets.entitlements" "$TMP/widgets.entitlements"
expand "$ROOT/LaunchAtLogin/LaunchAtLogin.entitlements" "$TMP/launchatlogin.entitlements"

sign() { codesign --force --sign - --timestamp=none "$@"; }

# nested code first: frameworks and dylibs anywhere (the appex has its own copies)
while IFS= read -r f; do sign "$f"; done < <(find "$APP" \( -name "*.framework" -o -name "*.dylib" \) -prune -print | awk '{ print length, $0 }' | sort -rn | cut -d" " -f2-)
for f in "$APP"/Contents/Library/LaunchServices/*; do sign "$f"; done
sign --entitlements "$TMP/launchatlogin.entitlements" "$APP/Contents/Library/LoginItems/LaunchAtLogin.app"
sign --entitlements "$TMP/widgets.entitlements" "$APP/Contents/PlugIns/WidgetsExtension.appex"
sign --entitlements "$TMP/app.entitlements" "$APP"
codesign --verify --strict --verbose=2 "$APP"
rm -rf "$TMP"
