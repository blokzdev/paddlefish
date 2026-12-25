#!/usr/bin/env bash
# Tries the real app on a machine without a screen: tap, type and look at pictures of it.
#
#   tool/try/try.sh build                                     once, and after each change
#   tool/try/try.sh start NAME KIND [dark] [text=1.6] [file.pdf]
#       KIND: phone, small (phone), side (phone on its side), folded, unfolded, tablet-7, tablet, tablet-10 (on its side),
#             chromebook, desktop
#   tool/try/try.sh NAME size KIND|WxH                        folds, turns or resizes it while the app runs
#   tool/try/try.sh NAME shot [picture.png]                   prints the path of the picture
#   tool/try/try.sh NAME tap X Y | double X Y | hold X Y | drag X1 Y1 X2 Y2 | wheel X Y up|down [N]
#   tool/try/try.sh NAME shift X Y | ctrl X Y | right X Y        clicks with a key held, or the right button
#   tool/try/try.sh NAME type "text" | key ctrl+f | wait SECONDS
#   tool/try/try.sh NAME memory                               what it uses now, and at most so far
#   tool/try/try.sh NAME stop
#
# X and Y are points as seen in the picture. Each NAME is its own device: several can run side by side.
# Its files are in build/try/NAME/files. What its camera sees is in build/try/NAME/paper, one photo after the other.
# It has no scanner of Google's if there is a file build/try/NAME/no-scanner. Needs Xvfb, xdotool, ImageMagick and tesseract.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD app=build/try-app

size_of() {
  case $1 in
    phone) echo 393x852 ;;
    small) echo 320x568 ;;
    side) echo 852x393 ;;
    folded) echo 368x864 ;;
    unfolded) echo 832x864 ;;
    tablet-7) echo 600x960 ;;
    tablet) echo 834x1112 ;;
    tablet-10) echo 1280x800 ;;
    chromebook) echo 1366x720 ;;
    desktop) echo 1280x800 ;;
    [0-9]*x[0-9]*) echo "$1" ;;
    *) echo "No such screen: $1" >&2; exit 1 ;;
  esac
}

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
  size=$(size_of "$kind") touch=1
  case $kind in chromebook | desktop) touch=0 ;; esac
  dark=0 text=1 open=()
  for a in "$@"; do
    case $a in dark) dark=1 ;; text=*) text=${a#text=} ;; *) open=("$(realpath "$a")") ;; esac
  done
  # Xvfb picks a free screen number itself and writes it down.
  # It is as large as any of the sizes, and the pictures show only the app's part.
  Xvfb -displayfd 3 -screen 0 1440x1440x24 -nolisten tcp 3>"$dir/display" >/dev/null 2>&1 &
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
  echo "$window" >"$dir/window"
  echo "$size" >"$dir/size"
  xdotool windowmove "$window" 0 0 windowsize "$window" ${size/x/ } windowfocus "$window"
  sleep 3
  echo "Started $name ($kind, $size). Files: $dir/files. Log: $dir/log.txt"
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
    import -window root -crop "$(cat "$dir/size")+0+0" +repage "$to"
    echo "$to"
    ;;
  size)
    size=$(size_of "$1")
    echo "$size" >"$dir/size"
    xdotool windowsize "$(cat "$dir/window")" ${size/x/ }
    settle 1.5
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
    rm -f "${dir:?}"/{app.pid,screen.pid,display,window,size}
    ;;
esac
