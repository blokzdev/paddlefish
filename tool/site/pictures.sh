#!/usr/bin/env bash
# Takes the website's pictures from the real app, in light and dark, and puts them into site/src/pictures.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ ${1:-} != again ]]; then
  rm -f build/shots/site_*.png
  SHOTS=1 SCALE=2 flutter test tool/site/phone_test.dart tool/site/desktop_test.dart -j 2
fi
# The document that can be pulled out of the phone: the first page of the guide.
pdftoppm -r 80 -f 1 -l 1 -singlefile -png tool/store/documents/guide.pdf build/shots/cover
node tool/site/pictures.js
