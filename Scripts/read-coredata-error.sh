#!/bin/sh
# Reads the Core Data failure diagnostic written by the instrumented build.
#
# The build writes the store path and the NSPersistentStore error details to a
# file right before it terminates, because NSLog does not reach the crash report
# on this device.

D=/var/mobile/Containers/Data/Application/42BA55D7-E9B5-4485-B151-72FAAF99D7BF

echo "=============================================="
echo " Core Data failure diagnostic"
echo "=============================================="

found=0
for f in \
  "$D/Library/Application Support/amperfy-coredata-error.log" \
  "$D/tmp/amperfy-coredata-error.log" \
  "/var/mobile/Library/Logs/amperfy-coredata-error.log" \
  "$D/Documents/amperfy-coredata-error.log"
do
  if [ -f "$f" ]; then
    found=1
    echo ">>> $f"
    echo "----------------------------------------------"
    cat "$f"
    echo "----------------------------------------------"
  fi
done

if [ "$found" -eq 0 ]; then
  echo "No diagnostic file found."
  echo
  echo "Contents of the container:"
  find "$D" -maxdepth 3 2>/dev/null
fi

echo
echo "=============================================="
echo " Newest crash report"
echo "=============================================="
latest=$(ls -t /var/mobile/Library/Logs/CrashReporter/Amperfy-*.ips 2>/dev/null | head -1)
echo ">>> ${latest:-none}"
