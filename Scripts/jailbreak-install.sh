#!/bin/sh
#
# Installs an unsigned Amperfy.ipa on a jailbroken iOS device.
#
# Run this ON THE DEVICE over SSH (or copy it over and run it there).
#
# Why the entitlements below matter
# ---------------------------------
# A plain ldid signature with only the CarPlay/Siri keys makes the app start and
# then die in Core Data with
#
#   NSCocoaErrorDomain 513  "No permissions to create file; code = 1"
#
# even though the container directory is writable by the mobile user. The app is
# sandboxed but its container was never granted access, so `loadPersistentStores`
# cannot create Amperfy.sqlite.
#
# `com.apple.private.security.no-container` lifts that restriction (the same key
# NewTerm and other jailbreak apps use). `platform-application` and
# `com.apple.private.skip-library-validation` are required to load the embedded
# Swift package frameworks.
#
# Side effect of `no-container`: the Core Data store is no longer placed inside
# the app's sandbox container but in the shared
# /var/mobile/Library/Application Support directory. That is fine for a personal
# jailbreak build; the file names are Amperfy-specific, so nothing collides.
#
# Why the signature identifier matters (the real networking fix)
# -------------------------------------------------------------
# ldid uses the executable file name as the signature identifier unless told
# otherwise, so the app ended up signed as "Amperfy" while its bundle identifier
# is "de.familie-zimba.amperfy-music". iOS matches the per-app network policy by
# bundle identifier, so the mismatch made every request fail with
#
#   URLError -1009  "The Internet connection appears to be offline"
#   _NSURLErrorNWPathKey = unsatisfied (Denied over Wi-Fi interface)
#
# even though curl on the same device reached the same server fine. Signing with
# `ldid -I"$BUNDLE_ID"` fixes it; after that iOS asks for local network access on
# first launch and the app works once it is allowed.
#
# Why the Team identifier matters (the CarPlay blank screen fix)
# -------------------------------------------------------------
# CarPlay renders the app through the CarPlayTemplateUIHost system process. It silently
# refuses templates whose app has no team-scoped code signing identity, so the CarPlay
# screen stays black with no crash, no `launchd.log` denial, `templates` stays empty and
# the `setRootTemplate` completion block never runs.
#
# The app needs all three keys below, with the SAME team prefix as `application-identifier`:
#
#   application-identifier              <TEAM>.de.familie-zimba.amperfy-music
#   com.apple.developer.team-identifier <TEAM>
#   keychain-access-groups              [ <TEAM>.de.familie-zimba.amperfy-music ]
#
# Reproduced with a minimal two-item CPListTemplate app: the same binary only renders
# when those keys are present (and matches, i.e. `application-identifier` is Team scoped).
# An `application-identifier` without the "<TEAM>." prefix leaves `com.apple.developer.
# team-identifier` unset and CarPlay silently drops the template.
#
# Usage:
#   scp Amperfy-unsigned.ipa root@<device-ip>:/var/mobile/IPAs/Amperfy.ipa
#   scp Scripts/jailbreak-install.sh root@<device-ip>:/var/mobile/
#   ssh root@<device-ip> 'sh /var/mobile/jailbreak-install.sh /var/mobile/IPAs/Amperfy.ipa'
#
set -eu

IPA_PATH="${1:-/var/mobile/IPAs/Amperfy-unsigned.ipa}"
APP_NAME="Amperfy"
BUNDLE_ID="de.familie-zimba.amperfy-music"
TEAM_ID="U3R6D65S8W"
WORK_DIR="/var/mobile/amperfy-install"
ENTITLEMENTS="$WORK_DIR/Amperfy.entitlements"

# Rootless jailbreaks keep system apps under /var/jb
if [ -d /var/jb/Applications ]; then
  INSTALL_DIR="/var/jb/Applications"
else
  INSTALL_DIR="/Applications"
fi

echo "==> IPA:        $IPA_PATH"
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

echo "==> Preparing entitlements"
cat > "$ENTITLEMENTS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>platform-application</key>
	<true/>
	<key>com.apple.private.skip-library-validation</key>
	<true/>
	<key>com.apple.private.security.sandbox</key>
	<false/>
	<key>com.apple.private.security.no-sandbox</key>
	<true/>
	<key>com.apple.private.security.container</key>
	<false/>
	<key>com.apple.private.security.no-container</key>
	<true/>
	<key>com.apple.private.security.container-required</key>
	<false/>
	<key>com.apple.private.network.socket-delegate</key>
	<true/>
	<key>com.apple.security.network.client</key>
	<true/>
	<key>com.apple.developer.networking.multipath</key>
	<true/>
	<key>com.apple.private.security.storage.AppDataContainers</key>
	<true/>
	<key>com.apple.private.MobileContainerManager.allowed</key>
	<true/>
	<key>com.apple.private.coreservices.canmaplsdatabase</key>
	<true/>
	<key>dynamic-codesigning</key>
	<true/>
	<key>get-task-allow</key>
	<true/>
	<key>com.apple.developer.carplay-audio</key>
	<true/>
	<key>com.apple.developer.siri</key>
	<true/>
	<key>com.apple.security.exception.files.absolute-path.read-write</key>
	<array>
		<string>/</string>
		<string>/var/</string>
		<string>/private/var/</string>
	</array>
	<key>application-identifier</key>
	<string>$TEAM_ID.$BUNDLE_ID</string>
	<key>com.apple.developer.team-identifier</key>
	<string>$TEAM_ID</string>
	<key>keychain-access-groups</key>
	<array>
		<string>$TEAM_ID.$BUNDLE_ID</string>
	</array>
</dict>
</plist>
EOF

echo "==> Signing with ldid"

# The -I flag is essential: without it ldid uses the executable file name as the
# signature identifier ("Amperfy"), but iOS matches per-app network policies by
# bundle identifier. The mismatch makes every request fail with URLError -1009
# ("The Internet connection appears to be offline") while curl on the same device
# reaches the server fine. Signing with -I$BUNDLE_ID fixes that.
sign() {
  target="$1"
  identifier="$2"
  entitlements="$3"
  if [ -n "$entitlements" ]; then
    ldid -I"$identifier" -S"$entitlements" "$target"
  else
    ldid -I"$identifier" -S "$target"
  fi
}

# Nested frameworks must be signed too, otherwise dyld refuses to load them
find "$APP_PATH" -name "*.framework" -type d | while read -r fw; do
  fw_name=$(basename "$fw" .framework)
  if [ -f "$fw/$fw_name" ]; then
    echo "    framework: $fw_name"
    sign "$fw/$fw_name" "$fw_name" ""
  fi
done
# App extensions
find "$APP_PATH" -name "*.appex" -type d | while read -r ext; do
  ext_name=$(basename "$ext" .appex)
  if [ -f "$ext/$ext_name" ]; then
    echo "    extension: $ext_name"
    sign "$ext/$ext_name" "$ext_name" "$ENTITLEMENTS"
  fi
done
# Debug dylibs from a Debug build
find "$APP_PATH" -maxdepth 1 -name "*.debug.dylib" | while read -r dylib; do
  echo "    dylib: $(basename "$dylib")"
  sign "$dylib" "$(basename "$dylib")" ""
done
sign "$APP_PATH/$APP_NAME" "$BUNDLE_ID" "$ENTITLEMENTS"

echo "    main identifier: $(ldid -h "$APP_PATH/$APP_NAME" 2>/dev/null | grep -o 'Identifier=[^ ]*')"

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
