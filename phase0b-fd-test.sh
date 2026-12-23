#!/usr/bin/env bash
# Phase 0b: which open DRM handle keeps the NVIDIA dGPU awake?
#
# Run from a TTY with NO graphical session running and HDMI UNPLUGGED.
# No root needed. About a minute if handles don't block sleep, about 2 at worst,
# plus the plug/unplug step.
#
#   ./phase0b-fd-test.sh
set -u
DGPU=${DGPU:-0000:01:00.0}
TIMEOUT=${TIMEOUT:-25}      # Phase 0: suspended ~13 s after the last activity
DEV=/sys/bus/pci/devices/$DGPU
NVPOWER=/proc/driver/nvidia/gpus/$DGPU/power
HERE=$(dirname "$(readlink -f "$0")")
LOG=$HERE/phase0-b-$(date +%Y%m%d-%H%M%S).log
CARD=$(readlink -f "/dev/dri/by-path/pci-$DGPU-card")
RENDER=$(readlink -f "/dev/dri/by-path/pci-$DGPU-render")
TMP=$(mktemp -d)
HOLD=$TMP/hold
PIDS=() MON=""

log() { printf '%s  %s\n' "$(date +%T.%3N)" "$*" | tee -a "$LOG"; }
state() { cat "$DEV/power/runtime_status"; }
full() { echo "$(state) $(cat "$DEV/power_state") vidmem=$(awk -F': *' '/^Video Memory:/{print $2}' "$NVPOWER")"; }
release() { [ ${#PIDS[@]} -gt 0 ] && kill "${PIDS[@]}" 2>/dev/null && wait "${PIDS[@]}" 2>/dev/null; PIDS=(); }
trap 'release; [ -n "$MON" ] && kill "$MON" 2>/dev/null; rm -rf "$TMP"' EXIT

wait_suspend() {   # true once suspended for 2 s in a row
  local end=$((SECONDS + TIMEOUT)) n=0
  while [ $SECONDS -lt $end ]; do
    if [ "$(state)" = suspended ]; then n=$((n + 1)); [ $n -ge 8 ] && return 0; else n=0; fi
    sleep 0.25
  done
  return 1
}

hold() {   # hold NODE [kms]
  local out=$TMP/out.${#PIDS[@]}
  : >"$out"
  "$HOLD" "$@" >"$out" 2>&1 &
  PIDS+=($!)
  for _ in $(seq 50); do grep -q ready "$out" && break; kill -0 $! 2>/dev/null || break; sleep 0.1; done
  log "    $(cat "$out")"
  grep -q ready "$out"
}

RESULTS=()
verdict() {   # verdict NAME
  local t0=$SECONDS r
  if wait_suspend; then r="SLEEPS (after $((SECONDS - t0)) s)"; else r="STAYS AWAKE (${TIMEOUT} s)"; fi
  log "    $r  [$(full)]"
  RESULTS+=("$1: $r")
  [[ $r == SLEEPS* ]]
}

gcc -O1 -Wall -o "$HOLD" "$HERE/phase0b-hold.c" $(pkg-config --cflags --libs libdrm) || exit 1

log "Phase 0b, dGPU $DGPU ($CARD, $RENDER), kernel $(uname -r), nvidia $(cat /sys/module/nvidia/version)"
holders=$(fuser /dev/nvidia* "$CARD" "$RENDER" 2>/dev/null | xargs)
if [ -n "$holders" ]; then
  log "Processes hold the dGPU: $holders"
  ps -o pid,comm -p "${holders// /,}" | tee -a "$LOG"
  echo "Log out of the graphical session and run again."; exit 1
fi

log "[1] nothing open"
verdict "nothing open" || { log "Baseline failed, stopping."; exit 1; }

log "[2] render node only"
hold "$RENDER" && verdict "render node only"; release

log "[3] card node, not master"
hold "$CARD" && verdict "card, not master"; release

log "[4] card node, master + KMS enumeration (what a lazy aquamarine would hold)"
card_ok=0
hold "$CARD" kms && verdict "card, master + KMS" && card_ok=1

if [ $card_ok = 1 ]; then
  udevadm monitor --kernel --subsystem-match=drm --property >"$LOG.uevents" 2>&1 & MON=$!
  sleep 0.5
  log "[5] hot-plug while the card is held open and the GPU sleeps: $(full)"
  read -r -p ">>> PLUG IN HDMI, wait 5 s, then press Enter... " _
  sleep 1
  n=$(grep -c HOTPLUG=1 "$LOG.uevents"); s=$(full)
  log "    after plug-in: $s, hotplug uevents: $n"
  RESULTS+=("plug-in with card held: $s, $n hotplug uevents")
  read -r -p ">>> UNPLUG HDMI, then press Enter... " _
  verdict "after unplug, card held"
else
  log "[5] skipped: the GPU does not sleep with the card held"
fi
release

log "=== Summary ==="
for r in "${RESULTS[@]}"; do log "$r"; done
log "Log: $LOG"
