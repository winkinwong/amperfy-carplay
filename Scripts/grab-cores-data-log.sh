#!/bin/sh
# Grab the Amperfy NSLog output written by the diagnostic build.
# The diagnostic build logs the Core Data store URL and the load error details
# right before it crashes, so this is where the real reason shows up.

echo "=============================================="
echo " 1. NSLog output (CoreData / Amperfy)"
echo "=============================================="

# The system log is readable through the private log tool if present,
# otherwise fall back to the shared memory log via /var/log or a syslog helper.
if [ -x /usr/bin/log ]; then
  /usr/bin/log show --last 15m --style compact \
    --predicate 'process == "Amperfy" OR eventMessage CONTAINS "Amperfy/CoreData"' 2>/dev/null | tail -120
elif [ -x /var/jb/usr/bin/log ]; then
  /var/jb/usr/bin/log show --last 15m --style compact \
    --predicate 'process == "Amperfy" OR eventMessage CONTAINS "Amperfy/CoreData"' 2>/dev/null | tail -120
else
  echo "no log binary found, trying alternatives"
  for cand in /usr/bin/syslog /var/jb/usr/bin/syslog /usr/bin/asl_manager; do
    [ -x "$cand" ] && echo "found: $cand"
  done
  # last resort: the plain text logs
  for f in /var/log/syslog /var/log/system.log /var/log/com.apple.xpc.launchd/launchd.log; do
    [ -f "$f" ] && { echo "--- $f"; tail -80 "$f"; }
  done
fi

echo
echo "=============================================="
echo " 2. Newest crash report"
echo "=============================================="
latest=$(ls -t /var/mobile/Library/Logs/CrashReporter/Amperfy-*.ips 2>/dev/null | head -1)
if [ -n "$latest" ]; then
  echo ">>> $latest"
  cat "$latest"
else
  echo "no crash report"
fi
