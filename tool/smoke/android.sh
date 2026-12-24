#!/usr/bin/env bash
# Uses the release build on the connected Android device the way someone would: starts it, opens a PDF, scans, picks a file
# and searches a scan. Only this build is shrunk, so only here does it show when that took something out. Says how long
# starting took and what the app uses, and fails if it ended or reported an error. Pictures: build/smoke/.
#
#   flutter build apk --release --target-platform android-x64 && tool/smoke/android.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
app=app.paddlefish to=build/smoke
mkdir -p "$to"

memory() { adb shell dumpsys meminfo "$app" | awk '/TOTAL PSS/ { printf "%d MB", $3 / 1024 }'; }
look() {
  sleep 6
  adb shell pidof "$app" >/dev/null || { adb logcat -d | grep -A 30 'FATAL EXCEPTION'; exit 1; }
  adb exec-out screencap -p >"$to/android-$1.png"
}

# What is on the screen, one thing per line. Asking for it is what makes Flutter describe its screens.
screen() { adb exec-out uiautomator dump /dev/tty 2>/dev/null | tr '>' '\n'; }

# Waits until something on the screen matches $1, and prints its line.
find_on_screen() {
  local seen
  for _ in $(seq 20); do
    seen=$(screen || true)
    grep -m 1 -E "$1" <<<"$seen" && return
    sleep 1
  done
  echo "Nothing on the screen matches: $1" >&2
  adb exec-out screencap -p >"$to/android-missing.png"
  screen | grep -oE '(text|content-desc)="[^"]+"' >&2 || true
  adb logcat -d | grep -E 'Paddlefish|flutter ' | tail -60 >&2 || true
  exit 1
}

tap() {
  local line
  line=$(find_on_screen "(text|content-desc|hint)=\"$1")
  adb shell input tap $(sed -E 's/.*bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]".*/\1 \2 \3 \4/' <<<"$line" |
    awk '{ print int(($1 + $3) / 2), int(($2 + $4) / 2) }')
}

# Opens the fixture $1 from the device's own files, as a file manager would.
open_pdf() {
  adb push "test/fixtures/$1" "/sdcard/Download/$1" >/dev/null
  adb shell content call --uri content://media --method scan_volume --arg external_primary >/dev/null
  local id
  id=$(adb shell content query --uri content://media/external/file --projection _id --where "\"_display_name='$1'\"" |
    sed -n 's/.*_id=\([0-9]*\).*/\1/p' | head -1)
  adb shell am start -W -a android.intent.action.VIEW -t application/pdf --grant-read-uri-permission \
    -d "content://media/external/file/$id" -n "$app/.MainActivity"
}

adb uninstall "$app" >/dev/null 2>&1 || true
adb install build/app/outputs/flutter-apk/app-release.apk
adb logcat -c || true # Now and then it refuses.
for run in first second third; do
  adb shell am force-stop "$app"
  adb shell am start -W -n "$app/.MainActivity" | awk -v run="$run" '/TotalTime/ { print "The " run " start took " $2 " ms" }'
done
look library
echo "The library uses $(memory)"

# The scanner is part of Google Play services, which a test device may lack. Then the app has to say so.
tap 'Make a PDF'
tap 'Scan paper'
find_on_screen 'The scanner comes with Google Play services|package="com\.google\.android\.gms"' >/dev/null
look scan
if [[ $(screen) == *'package="com.google.android.gms"'* ]]; then adb shell input keyevent BACK; fi
# Whatever came of that, the file picker still opens.
tap 'Make a PDF'
tap 'Combine files'
find_on_screen 'package="com\.(google\.)?android\.documentsui"' >/dev/null
adb shell input keyevent BACK

open_pdf report.pdf
look document
echo "With a document it uses $(memory)"

open_pdf scan.pdf
tap 'Search in document'
sleep 2
adb shell input text Riverside
tap 'Read them'
find_on_screen '"1 of 1' >/dev/null
look searched

if adb logcat -d | grep -A 20 -E 'FATAL EXCEPTION|E[/ ]flutter|E[/ ]Paddlefish'; then exit 1; fi
