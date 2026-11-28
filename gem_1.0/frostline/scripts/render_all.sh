#!/usr/bin/env bash
# FROSTLINE final pass: one Blender process per QC shot (a GPU driver fault then costs one shot, not the run),
# retry each shot up to 3 times (3rd attempt in --safe mode: no EEVEE ray tracing), then export + save without
# rendering, then build the compare_* sheets.  Usage: bash render_all.sh [samples] [scale]
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
BL="/c/Program Files/Blender Foundation/Blender 5.2/blender.exe"
LOG="$HERE/../renders/logs"
SAMPLES="${1:-48}"
SCALE="${2:-1.0}"
mkdir -p "$LOG"
cd "$HERE"
for shot in kit iso top ext garage interior eye; do
  ok=0
  for attempt in 1 2 3; do
    extra=""
    [ "$attempt" = "3" ] && extra="--safe"
    "$BL" --background --python-exit-code 1 --python build_frostline.py -- --renders "$shot" --samples "$SAMPLES" \
      --scale "$SCALE" --no-export --no-save $extra > "$LOG/$shot.$attempt.txt" 2>&1
    if grep -q "FRAMECHECK qc_$shot.png" "$LOG/$shot.$attempt.txt" && ! grep -q "blank or flat frame\|EXCEPTION_ACCESS_VIOLATION" "$LOG/$shot.$attempt.txt"; then
      ok=1; echo "SHOT $shot OK (attempt $attempt $extra) $(grep -h FRAMECHECK "$LOG/$shot.$attempt.txt")"; break
    fi
    echo "SHOT $shot FAILED attempt $attempt"
  done
  [ "$ok" = "1" ] || echo "SHOT $shot GAVE UP"
done
"$BL" --background --python-exit-code 1 --python build_frostline.py -- > "$LOG/export.txt" 2>&1
grep -h "EXPORT:\|SAVED" "$LOG/export.txt"
"$BL" --background --factory-startup --python-exit-code 1 --python make_compare.py 2>&1 | grep -c COMPARE
echo DONE
