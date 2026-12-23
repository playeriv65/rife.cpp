#!/system/bin/sh
# Runs on an Android phone, detached from adb: power during playback from the battery's current, so the charger must be unplugged. Nothing here needs root. It stops above 48 C.
#   [SCREEN=<package/activity of a black screen>] [PASSES=1] energy.sh <cases> <seconds per case> [now]
# Without SCREEN the screen stays on as it is, at its lowest brightness.
# cases: a file, one case per line, `name|command` with $seconds in it; the command ends after them by itself. Without `now` it waits up to 60 minutes for the
# charger to be unplugged. Every case runs twice, the second time in reverse order; before, between and after the screen alone is measured.
# Output: `b <uptime s> <current mA> <counter uAh> <voltage mV> <battery 0.1 C> <level %>` once per second, `case <name>` lines, and what the commands print.
cases=$1 seconds=$2 mode=$3
level() { dumpsys battery | sed -n "s/^  $1: //p"; }
plugged() { [ "$(level 'AC powered')" = true ] || [ "$(level 'USB powered')" = true ]; }
if [ -z "$SCREEN" ]; then
  kept="$(settings get system screen_brightness_mode) $(settings get system screen_brightness) $(settings get system screen_off_timeout)"
  settings put system screen_brightness_mode 0; settings put system screen_brightness 1; settings put system screen_off_timeout 3600000
fi
finish() {
  [ -n "$sampler" ] && kill $sampler
  [ -n "$SCREEN" ] && return
  set -- $kept
  settings put system screen_brightness $2; settings put system screen_brightness_mode $1; settings put system screen_off_timeout $3
}
trap finish EXIT
trap 'exit 1' TERM
black() {
  [ -z "$SCREEN" ] && { input keyevent KEYCODE_WAKEUP; return; }
  am start -W -n "$SCREEN" --ez continuous true --ei gray 0 > /dev/null 2>&1
  sleep 1
  window=$(dumpsys window)
  case "$window" in *isKeyguardShowing=true*) echo "error: the phone is locked"; exit 1;; esac
  echo "$window" | grep mCurrentFocus | grep -q "${SCREEN%%/*}" || { echo "error: the black screen has no focus"; exit 1; }
  [ "$(dumpsys SurfaceFlinger | grep -c OplusOSEdgeFloatBar)" = 0 ] || { echo "error: the sidebar is drawn above the black screen"; exit 1; }
}
sampler() {
  while true; do
    now=$(cmd battery get -f current_now)
    set -- $(dumpsys battery | sed -n 's/^  Charge counter: //p; s/^  level: //p; s/^  voltage: //p; s/^  temperature: //p')
    echo "b $(cut -d' ' -f1 /proc/uptime) $now $1 $3 $4 $2"
    [ "$4" -gt 480 ] && { echo "error: battery above 48 C"; kill $$; }
    sleep 0.93
  done
}
idle() { echo "case idle $(cut -d' ' -f1 /proc/uptime)"; sleep "$1"; echo "end idle $(cut -d' ' -f1 /proc/uptime)"; }
run() {
  while IFS='|' read -r name command <&3; do
    if [ -z "$mode" ] && plugged; then echo "error: the charger is connected again"; exit 1; fi
    echo "case $name $(cut -d' ' -f1 /proc/uptime)"
    eval "$command" 2>&1 | grep -E 'play|check|rror'
    echo "end $name $(cut -d' ' -f1 /proc/uptime)"
  done 3< "$1"
}
black
if [ -z "$mode" ]; then
  echo "waiting for the charger to be unplugged"
  i=0
  while plugged; do
    i=$((i + 1))
    [ $i -gt 1800 ] && { echo "error: still on the charger after an hour"; exit 1; }
    sleep 2
  done
  echo "unplugged $(date +%T)"
  sleep 5
  black
fi
sampler &
sampler=$!
echo "start $(date +%T) $(cut -d' ' -f1 /proc/uptime)"
idle "$seconds"
run "$cases"
idle "$seconds"
if [ "${PASSES:-2}" = 2 ]; then
  tac "$cases" > "$cases.reversed"
  run "$cases.reversed"
  idle "$seconds"
fi
echo "done $(date +%T), the charger may be connected"
