#!/usr/bin/env bash
# Runs programs on an Android phone over adb, only inside $PHONE_DIR, default /data/local/tmp/rife_hand (at most 200 MB). Settings: .env.example
#   phone.sh push <dir>            copies new and changed files of <dir>
#   phone.sh mode <default|performance|fixed>
#   phone.sh run <log name> <command in the folder ...>     (log in $BENCH_LOGS, with mode, temperatures and focus before and after)
#   phone.sh clean                 back to mode default, deletes the folder
# Modes, the phone's own switches, no root and no clock above the normal ones:
#   default      as the user has it
#   performance  high performance mode of OxygenOS (system setting high_performance_mode_on, normally 0)
#   fixed        Android's fixed performance mode for benchmarks, and software thermal status held at 0
# None of them changes the GPU clock or the shell-temperature caps of the vendor (docs/vulkan.md).
# Every run starts an activity that keeps the whole screen black and the phone awake ($BENCH_BLACK_SCREEN), and stops with an error when another window has
# the focus, the phone is locked, or the battery is above 48 degrees C.
set -euo pipefail
ADB=${ADB:-adb} SERIAL=${ANDROID_SERIAL:?serial of the phone} SCREEN=${BENCH_BLACK_SCREEN:?package/activity of a black screen} DIR=${PHONE_DIR:-/data/local/tmp/rife_hand} LIMIT_MB=200 HOT=480
sh() { "$ADB" -s "$SERIAL" shell "$@"; }

black() {
  sh 'am start -W -n '$SCREEN' --ez continuous true --ei gray 0 > /dev/null 2>&1; sleep 1
    fail() { echo "error: $1"; exit 1; }
    window=$(dumpsys window) power=$(dumpsys power)
    case "$window" in *isKeyguardShowing=true*) fail "the phone is locked";; esac
    echo "$window" | grep mCurrentFocus | grep -q '${SCREEN%%/*}' || fail "the black screen has no focus"
    case "$power" in *mWakefulness=Awake*) ;; *) fail "the screen is off";; esac
    echo "$power" | grep "BlackScreenTest:session" | tail -1 | grep -q ACQ || fail "no wakelock of the black screen"
    [ "$(dumpsys SurfaceFlinger | grep -c OplusOSEdgeFloatBar)" = 0 ] || fail "the sidebar is drawn above the black screen"
    [ "$(cat /sys/class/power_supply/battery/temp 2>/dev/null || dumpsys battery | sed -n "s/  temperature: //p")" -lt '$HOT' ] || fail "battery above the limit"'
}
state() {
  sh 'max() { m=0; for z in /sys/class/thermal/thermal_zone*; do case "$(cat $z/type 2>/dev/null)" in $1*) t=$(cat $z/temp); [ "$t" -gt "$m" ] && m=$t;; esac; done; echo $((m / 1000)); }
    echo "{\"state\": \"$(date +%H:%M:%S)\", \"battery_c\": $(max battery), \"shell_c\": $(max shell_front), \"gpu_c\": $(max gpuss), \"thermal_status\": $(dumpsys thermalservice | sed -n "s/^Thermal Status: //p"), \"mode\": \"$(cat '$DIR'/mode 2>/dev/null || echo default)\"}"'
}
mode() {
  case "$1" in default | performance | fixed) ;; *) echo "no mode $1"; exit 1 ;; esac
  sh "mkdir -p $DIR; cmd power set-fixed-performance-mode-enabled false > /dev/null; cmd thermalservice reset > /dev/null; settings put system high_performance_mode_on 0"
  case "$1" in
    performance) sh 'settings put system high_performance_mode_on 1' ;;
    fixed) sh 'cmd power set-fixed-performance-mode-enabled true; cmd thermalservice override-status 0' ;;
  esac
  sh "echo $1 > $DIR/mode"
}

case "${1:-}" in
  push)
    sh "mkdir -p $DIR"
    "$ADB" -s "$SERIAL" push --sync "$2/." $DIR/ | tail -1
    size=$(sh "du -sm $DIR | cut -f1")
    [ "$size" -le $LIMIT_MB ] || { echo "$size MB on the phone: more than $LIMIT_MB"; exit 1; }
    ;;
  mode) mode "$2"; state ;;
  run)
    log=${BENCH_LOGS:?directory for the logs}/$2.log
    shift 2
    mkdir -p "$(dirname "$log")"
    { echo "# $*"; black; state; sh "cd $DIR && $*; echo exit code \$?"; state; } 2>&1 | tee "$log"
    ;;
  black) black ;;
  state) state ;;
  clean) mode default; sh "rm -rf $DIR; ls -d $DIR" || true ;;
  *) sed -n 2,14p "$0"; exit 1 ;;
esac
