#!/usr/bin/env bash
# Runs the real app through its screens and saves a picture of each to build/shots.
# Usage: tool/shots.sh [test file or folder]
set -euo pipefail
cd "$(dirname "$0")/.."
SHOTS=1 flutter test "${1:-test/screens}"
ls build/shots
