#!/usr/bin/env bash
# Tries the real app on a machine without a screen: tap, type and look at pictures of it.
#
#   tool/try/try.sh build                                     once, and after each change
#   tool/try/try.sh start NAME phone|tablet|desktop [dark] [text=1.6] [file.pdf]
#   tool/try/try.sh NAME shot [picture.png]                   prints the path of the picture
#   tool/try/try.sh NAME tap X Y | double X Y | hold X Y | drag X1 Y1 X2 Y2 | wheel X Y up|down [N]
#   tool/try/try.sh NAME shift X Y | ctrl X Y | right X Y        clicks with a key held, or the right button
#   tool/try/try.sh NAME type "text" | key ctrl+f | wait SECONDS
#   tool/try/try.sh NAME memory                               what it uses now, and at most so far
#   tool/try/try.sh NAME stop
#
# X and Y are points as seen in the picture. Each NAME is its own device: several can run side by side.
# Its files are in build/try/NAME/files. Needs Xvfb, xdotool, ImageMagick and tesseract.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD app=build/try-app

if [[ $1 == build ]]; then
  flutter build linux --release -t tool/try/main.dart | tail -1
  mkdir -p "$app"
  rsync -a --delete build/linux/x64/release/bundle/ "$app/"
  exit
fi

if [[ $1 == start ]]; then
  name=$2 kind=$3
  shift 3
  dir=$root/build/try/$name
  [[ ! -e $dir/app.pid ]] || "$0" "$name" stop
  mkdir -p "$dir"/{files,paper,temp,home}
  [[ -n $(ls "$dir/files") ]] || cp test/fixtures/*.pdf "$dir/files/"
  [[ -n $(ls "$dir/paper") ]] || cp tool/try/paper/* "$dir/paper/"
  case $kind in
    phone) w=393 h=852 touch=1 ;;
    tablet) w=834 h=1112 touch=1 ;;
    desktop) w=1280 h=800 touch=0 ;;
  esac
  dark=0 text=1 open=()
  for a in "$@"; do
    case $a in dark) dark=1 ;; text=*) text=${a#text=} ;; *) open=("$(realpath "$a")") ;; esac
  done
  # Xvfb picks a free screen number itself and writes it down.
  Xvfb -displayfd 3 -screen 0 "${w}x${h}x24" -nolisten tcp 3>"$dir/display" >/dev/null 2>&1 &
  echo $! >"$dir/screen.pid"
  until [[ -s $dir/display ]]; do sleep 0.1; done
  export DISPLAY=:$(cat "$dir/display") HOME=$dir/home XDG_DATA_HOME=$dir/home LIBGL_ALWAYS_SOFTWARE=1
  TRY_BEGAN=$(date +%s%3N) TRY_DIR=$dir TRY_TOUCH=$touch TRY_DARK=$dark TRY_TEXT=$text "$root/$app/paddlefish" "${open[@]}" >"$dir/log.txt" 2>&1 &
  echo $! >"$dir/app.pid"
  window=
  for _ in $(seq 100); do
    window=$(xdotool search --onlyvisible --name paddlefish 2>/dev/null | tail -1 || true)
    [[ -z $window ]] || break
    sleep 0.2
  done
  xdotool windowmove "$window" 0 0 windowsize "$window" "$w" "$h" windowfocus "$window"
  sleep 3
  echo "Started $name ($kind, ${w}x$h). Files: $dir/files. Log: $dir/log.txt"
  exit
fi

name=$1 does=$2
shift 2
dir=$root/build/try/$name
export DISPLAY=:$(cat "$dir/display")
settle() { sleep "${1:-0.7}"; }
case $does in
  memory) awk '/VmRSS|VmHWM/ { printf "%s %d MB  ", $1, $2 / 1024 } END { print "" }' "/proc/$(cat "$dir/app.pid")/status" ;;
  shot)
    to=${1:-$dir/shot.png}
    import -window root "$to"
    echo "$to"
    ;;
  tap) xdotool mousemove "$1" "$2" sleep 0.05 mousedown 1 sleep 0.06 mouseup 1; settle ;;
  shift | ctrl) xdotool mousemove "$1" "$2" sleep 0.2 keydown "$does" sleep 0.2 click 1 sleep 0.2 keyup "$does"; settle ;;
  right) xdotool mousemove "$1" "$2" sleep 0.05 click 3; settle ;;
  double) xdotool mousemove "$1" "$2" sleep 0.05 click --repeat 2 --delay 120 1; settle ;;
  hold) xdotool mousemove "$1" "$2" sleep 0.05 mousedown 1 sleep 0.9 mouseup 1; settle ;;
  drag)
    xdotool mousemove "$1" "$2" sleep 0.05 mousedown 1 sleep 0.1
    for i in $(seq 12); do xdotool mousemove $(($1 + ($3 - $1) * i / 12)) $(($2 + ($4 - $2) * i / 12)) sleep 0.02; done
    xdotool sleep 0.15 mouseup 1
    settle
    ;;
  wheel) xdotool mousemove "$1" "$2" click --repeat "${4:-3}" --delay 40 "$([[ $3 == up ]] && echo 4 || echo 5)"; settle ;;
  type) xdotool type --delay 30 -- "$1"; settle ;;
  key) xdotool key "$1"; settle ;;
  wait) settle "$1" ;;
  stop)
    kill "$(cat "$dir/app.pid")" "$(cat "$dir/screen.pid")" 2>/dev/null || true
    rm -f "${dir:?}/app.pid" "${dir:?}/screen.pid" "${dir:?}/display"
    ;;
esac
