#!/usr/bin/env bash
# Takes the website's pictures from the real app, in light and dark, and puts them into site/src/pictures.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ ${1:-} != again ]]; then
  rm -f build/shots/site_*.png
  SHOTS=1 SCALE=2 flutter test tool/site/phone_test.dart tool/site/desktop_test.dart -j 2
fi
node tool/site/pictures.js
