#!/usr/bin/env bash
# Runs programs on a Windows computer over ssh ($BENCH_PC), only inside one folder there ($BENCH_PC_DIR, like D:\program\rife-vulkan). Settings: .env.example
#   pc.sh push <file ...>                 (the folder may hold 50 MB)
#   pc.sh run <log name> "<program.exe arguments ...>" ...     programs one after the other, together at most 60 s, then killed; ROUNDS=n repeats the list,
#                                         so that two engines are timed in turn at the same clock. The log comes back to $BENCH_LOGS.
#   pc.sh rm <file ...>;  pc.sh get <file or pattern> <local directory>
#   pc.sh clean                           (deletes the folder)
# TEMP and LOCALAPPDATA of the programs point into the folder, so nothing is written to C:. After every run the script reports display driver resets
# (event 4101) and the free space of C:.
set -euo pipefail
PC=${BENCH_PC:?ssh name of the computer} DIR=${BENCH_PC_DIR:?folder on it} LIMIT_MB=50 SECONDS_MAX=60 ROUNDS=${ROUNDS:-1}
LOGS=${BENCH_LOGS:?directory for the logs}

ps1() { # PowerShell from stdin
  { echo '$ProgressPreference="SilentlyContinue"'; cat; } | iconv -t UTF-16LE | base64 -w0 | {
    read -r code || true
    timeout $((SECONDS_MAX + 60)) ssh -n -o ConnectTimeout=15 "$PC" "powershell -NoProfile -EncodedCommand $code"
  }
}
size_mb() { ps1 <<< "[math]::Ceiling((Get-ChildItem '$DIR' -File -Recurse -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB)" | tr -dc 0-9; }

case "${1:-}" in
  push)
    shift
    new=$(du -cbm "$@" | tail -1 | cut -f1)  # also when they replace files of the same name
    # the driver's cache of older kernels is of no use any more
    ps1 <<< "New-Item -ItemType Directory -Force '$DIR\\tmp' | Out-Null; Remove-Item '$DIR\\pipelines-*.bin' -ErrorAction SilentlyContinue; exit 0"
    old=$(size_mb)
    [ $((new + ${old:-0})) -le $LIMIT_MB ] || { echo "$new MB on top of $old: more than $LIMIT_MB (remove files first: pc.sh rm)"; exit 1; }
    scp -q "$@" "$PC:${DIR//\\//}/"
    echo "folder: $(size_mb) MB"
    ;;
  get)  # name or pattern, local directory
    scp -q "$PC:${DIR//\\//}/$2" "$3"
    ;;
  rm)
    shift
    for f in "$@"; do ps1 <<< "Remove-Item '$DIR\\$f'"; done
    echo "folder: $(size_mb) MB"
    ;;
  run)
    name=$2
    shift 2
    mkdir -p "$LOGS"
    list=$(printf "'%s'," "$@")
    ps1 << EOS | tee "$LOGS/$name.log"
\$start = Get-Date; \$free = [math]::Round((Get-PSDrive C).Free / 1GB, 3)
\$env:TEMP = \$env:TMP = \$env:LOCALAPPDATA = '$DIR\\tmp'
foreach (\$round in 1..$ROUNDS) { foreach (\$line in @(${list%,})) {
  '# ' + \$line
  \$program, \$rest = \$line -split ' ', 2
  \$o = @{FilePath = '$DIR\\' + \$program; WorkingDirectory = '$DIR'; NoNewWindow = \$true; PassThru = \$true; RedirectStandardOutput = '$DIR\\out.log'; RedirectStandardError = '$DIR\\err.log'}
  if (\$rest) { \$o.ArgumentList = \$rest }
  \$p = Start-Process @o
  \$null = \$p.Handle
  \$left = [int]($SECONDS_MAX * 1000 - ((Get-Date) - \$start).TotalMilliseconds)
  if (-not \$p.WaitForExit([math]::Max(\$left, 1))) { \$p.Kill(); \$p.WaitForExit(); 'KILLED: $SECONDS_MAX s are over' }
  Get-Content '$DIR\\out.log'; Get-Content '$DIR\\err.log'
  'exit code ' + \$p.ExitCode
} }
[math]::Round(((Get-Date) - \$start).TotalSeconds, 1).ToString() + ' s, C: free ' + \$free + ' -> ' + [math]::Round((Get-PSDrive C).Free / 1GB, 3) + ' GB'
\$resets = @(Get-WinEvent -FilterHashtable @{LogName='System'; Id=4101; StartTime=\$start} -ErrorAction SilentlyContinue)
'display driver resets: ' + \$resets.Count
EOS
    ;;
  clean) ps1 <<< "Remove-Item -Recurse -Force '$DIR'; 'folder exists: ' + (Test-Path '$DIR')" ;;
  *) sed -n 2,10p "$0"; exit 1 ;;
esac
