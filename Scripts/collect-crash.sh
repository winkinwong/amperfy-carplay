#!/bin/sh
#
# Collects the crash information for Amperfy on a jailbroken iOS device.
#
# Run this ON THE DEVICE over SSH after the app has crashed at least once:
#   ssh root@<device-ip> 'sh /var/mobile/collect-crash.sh'
#
# It prints the newest Amperfy crash report plus the tail of the system log.
#
set -u

APP="Amperfy"
BUNDLE_ID="de.familie-zimba.amperfy-music"

echo "=============================================="
echo " 1. Crash reports (newest first)"
echo "=============================================="
CRASH_DIRS="/var/mobile/Library/Logs/CrashReporter /private/var/mobile/Library/Logs/CrashReporter /var/root/Library/Logs/CrashReporter"

FOUND=0
for dir in $CRASH_DIRS; do
  if [ -d "$dir" ]; then
    # newest Amperfy crash report
    latest=$(ls -t "$dir"/${APP}*.ips "$dir"/${APP}*.crash 2>/dev/null | head -1)
    if [ -n "$latest" ]; then
      FOUND=1
      echo ">>> $latest"
      echo "----------------------------------------------"
      cat "$latest"
      echo "----------------------------------------------"
      break
    fi
  fi
done

if [ "$FOUND" -eq 0 ]; then
  echo "No crash report found in the usual locations."
  echo "Trying a broader search (this can take a moment)..."
  find /var/mobile/Library/Logs /var/root/Library/Logs -iname "*${APP}*" -type f 2>/dev/null | head -20
fi

echo
echo "=============================================="
echo " 2. Recent system log for Amperfy"
echo "=============================================="
if command -v log >/dev/null 2>&1; then
  log show --last 10m --predicate "process == \"${APP}\" OR eventMessage CONTAINS \"${BUNDLE_ID}\"" 2>/dev/null | tail -80
else
  echo "'log' tool not available on this device."
fi

echo
echo "=============================================="
echo " 3. App installation state"
echo "=============================================="
for base in /Applications /var/jb/Applications; do
  APP_PATH="$base/${APP}.app"
  if [ -d "$APP_PATH" ]; then
    echo "Installed at: $APP_PATH"
    ls -la "$APP_PATH" | head -15
    echo "--- signature / entitlements ---"
    if command -v ldid >/dev/null 2>&1; then
      ldid -e "$APP_PATH/${APP}" 2>/dev/null | head -40
    fi
    echo "--- minimum OS version ---"
    if command -v plutil >/dev/null 2>&1; then
      plutil -p "$APP_PATH/Info.plist" 2>/dev/null | grep -E "MinimumOSVersion|CFBundleVersion"
    fi
  fi
done

echo
echo "=============================================="
echo " 4. Device info"
echo "=============================================="
if command -v sw_vers >/dev/null 2>&1; then
  sw_vers
fi
uname -a

echo
echo "Done. Copy the output above back to the assistant."
