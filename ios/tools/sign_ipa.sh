#!/bin/bash
# Signs the Release build with ios-signing/cert.mobileprovision and writes 小宁键盘.ipa
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
SIGN="$HERE/../ios-signing"
APP=/tmp/xn-dd-dev/Build/Products/Release-iphoneos/XiaoNing.app
OUT="$HERE/build"
KC=xnsign.keychain
security unlock-keychain -p "$(cat "$SIGN/.kcpass")" "$KC"
IDENTITY=$(security find-identity -v -p codesigning "$KC" | awk 'NR==1{print $2}')
rm -rf "$OUT/Payload" && mkdir -p "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/"
A="$OUT/Payload/XiaoNing.app"
security cms -D -i "$SIGN/cert.mobileprovision" > "$OUT/profile.plist"
TEAM=$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "$OUT/profile.plist")
APPID=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$OUT/profile.plist")
BUNDLE=${APPID#$TEAM.}
# bundle ids must match the profile's App ID
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE" "$A/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE.keyboard" "$A/PlugIns/XiaoNingKeyboard.appex/Info.plist"
ent() { # ent <application-identifier> <file>
  cat > "$2" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>$1</string>
<key>com.apple.developer.team-identifier</key><string>$TEAM</string>
<key>get-task-allow</key><false/>
<key>keychain-access-groups</key><array><string>$TEAM.*</string></array>
</dict></plist>
P
}
ent "$APPID" "$OUT/app.ent"
ent "${XN_EXT_APPID:-$APPID}" "$OUT/ext.ent"
for b in "$A/PlugIns/XiaoNingKeyboard.appex" "$A"; do
  cp "$SIGN/cert.mobileprovision" "$b/embedded.mobileprovision"
done
codesign -f -s "$IDENTITY" --keychain "$KC" --entitlements "$OUT/ext.ent" --generate-entitlement-der "$A/PlugIns/XiaoNingKeyboard.appex"
codesign -f -s "$IDENTITY" --keychain "$KC" --entitlements "$OUT/app.ent" --generate-entitlement-der "$A"
codesign --verify --deep --strict "$A"
(cd "$OUT" && rm -f "小宁键盘.ipa" && zip -qr "小宁键盘.ipa" Payload)
rm -rf "$OUT/Payload" "$OUT/profile.plist" "$OUT"/*.ent
VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist")
printf '{"version":"%s","build":%s}\n' "$VER" "$BUILD" > "$OUT/latest.json"
echo "$OUT/小宁键盘.ipa ($VER build $BUILD)"
