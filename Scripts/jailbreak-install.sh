#!/bin/sh
#
# Installs an unsigned Amperfy.ipa on a jailbroken iOS device.
#
# Run this ON THE DEVICE over SSH (or copy it over and run it there). It unpacks the
# IPA, re-signs the binary with ldid so the CarPlay entitlement is preserved, installs
# it into /Applications and refreshes the icon cache.
#
# Requirements on the device: ldid, unzip, and a jailbreak that allows writing to
# /Applications (rootless jailbreaks use /var/jb/Applications instead).
#
# Usage:
#   scp Amperfy-unsigned.ipa root@<device-ip>:/var/mobile/Amperfy.ipa
#   ssh root@<device-ip> 'sh /var/mobile/jailbreak-install.sh /var/mobile/Amperfy.ipa'
#
set -eu

IPA_PATH="${1:-/var/mobile/Amperfy.ipa}"
APP_NAME="Amperfy"
BUNDLE_ID="de.familie-zimba.amperfy-music"
WORK_DIR="/var/mobile/amperfy-install"
ENTITLEMENTS="$WORK_DIR/Amperfy.entitlements"

# Rootless jailbreaks keep system apps under /var/jb
if [ -d /var/jb/Applications ]; then
  INSTALL_DIR="/var/jb/Applications"
else
  INSTALL_DIR="/Applications"
fi

echo "==> IPA:       $IPA_PATH"
echo "==> Install to: $INSTALL_DIR"

if [ ! -f "$IPA_PATH" ]; then
  echo "!! IPA not found: $IPA_PATH" >&2
  exit 1
fi

for tool in ldid unzip; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "!! '$tool' is missing. Install it first (e.g. 'apt install ldid' or via Sileo)." >&2
    exit 1
  fi
done

echo "==> Unpacking"
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"
unzip -q "$IPA_PATH" -d "$WORK_DIR"

APP_PATH="$WORK_DIR/Payload/$APP_NAME.app"
if [ ! -d "$APP_PATH" ]; then
  echo "!! Payload/$APP_NAME.app not found in the IPA" >&2
  exit 1
fi

# The CarPlay entitlement must be present, otherwise the app will not show up in the car.
# Copy the entitlements shipped in the repository if the archive carries them, else
# write the minimum set Amperfy needs.
echo "==> Preparing entitlements"
cat > "$ENTITLEMENTS" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.carplay-audio</key>
	<true/>
	<key>com.apple.developer.siri</key>
	<true/>
	<key>application-identifier</key>
	<string>de.familie-zimba.amperfy-music</string>
	<key>com.apple.developer.team-identifier</key>
	<string>U3R6D65S8W</string>
	<key>get-task-allow</key>
	<true/>
	<key>keychain-access-groups</key>
	<array>
		<string>de.familie-zimba.amperfy-music</string>
	</array>
</dict>
</plist>
EOF

echo "==> Signing with ldid"
# Nested bundles (frameworks, app extensions) must be signed as well
find "$APP_PATH" -name "*.framework" -type d | while read -r fw; do
  fw_name=$(basename "$fw" .framework)
  if [ -f "$fw/$fw_name" ]; then
    echo "    framework: $fw_name"
    ldid -S "$fw/$fw_name"
  fi
done
find "$APP_PATH" -name "*.appex" -type d | while read -r ext; do
  ext_name=$(basename "$ext" .appex)
  if [ -f "$ext/$ext_name" ]; then
    echo "    extension: $ext_name"
    ldid -S"$ENTITLEMENTS" "$ext/$ext_name"
  fi
done
ldid -S"$ENTITLEMENTS" "$APP_PATH/$APP_NAME"

echo "==> Stopping running instance (if any)"
killall "$APP_NAME" 2>/dev/null || true

echo "==> Installing"
TARGET="$INSTALL_DIR/$APP_NAME.app"
rm -rf "$TARGET"
cp -R "$APP_PATH" "$TARGET"
chown -R root:wheel "$TARGET"
chmod -R 755 "$TARGET"
chmod 644 "$TARGET/Info.plist"

echo "==> Refreshing icon cache"
if command -v uicache >/dev/null 2>&1; then
  uicache -p "$TARGET" || uicache -a || true
else
  echo "    uicache not found, respring manually"
fi

echo
echo "==> Done. $APP_NAME installed as $BUNDLE_ID"
echo "    If the icon does not appear, respring the device."
echo "    CarPlay lyrics: open the player in CarPlay, tap the lyrics button"
echo "    (it replaces the playback rate button)."
