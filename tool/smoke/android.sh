#!/usr/bin/env bash
# Starts the release build on the connected Android device and opens a PDF in it, the way someone's phone would. Says how
# long that took and what it uses, and fails if the app ended or reported an error. Pictures: build/smoke/.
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

adb uninstall "$app" >/dev/null 2>&1 || true
adb install build/app/outputs/flutter-apk/app-release.apk
adb logcat -c || true # Now and then it refuses.
for run in first second third; do
  adb shell am force-stop "$app"
  adb shell am start -W -n "$app/.MainActivity" | awk -v run="$run" '/TotalTime/ { print "The " run " start took " $2 " ms" }'
done
look library
echo "The library uses $(memory)"

adb push test/fixtures/report.pdf /sdcard/Download/report.pdf >/dev/null
adb shell content call --uri content://media --method scan_volume --arg external_primary >/dev/null
id=$(adb shell content query --uri content://media/external/file --projection _id --where "\"_display_name='report.pdf'\"" |
  sed -n 's/.*_id=\([0-9]*\).*/\1/p' | head -1)
adb shell am start -W -a android.intent.action.VIEW -t application/pdf --grant-read-uri-permission \
  -d "content://media/external/file/$id" -n "$app/.MainActivity"
look document
echo "With a document it uses $(memory)"

if adb logcat -d | grep -E 'FATAL EXCEPTION|E/flutter|E flutter'; then exit 1; fi
