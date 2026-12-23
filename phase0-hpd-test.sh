#!/usr/bin/env bash
# Phase 0: does a sleeping (D3cold) NVIDIA dGPU notice an HDMI cable?
#
# Run from a TTY with NO graphical session running (log out of Hyprland first),
# because the compositor holds the dGPU awake.
#
#   ./phase0-hpd-test.sh
#
# Writes a log next to this script. It never reads the dGPU's connector status
# while waiting, since that read itself wakes the GPU and would spoil the test.

set -u
DGPU=${DGPU:-0000:01:00.0}
PM=/sys/bus/pci/devices/$DGPU/power
NVPOWER=/proc/driver/nvidia/gpus/$DGPU/power
LOG="$(dirname "$(readlink -f "$0")")/phase0-$(date +%Y%m%d-%H%M%S).log"

log() { printf '%s  %s\n' "$(date +%T.%3N)" "$*" | tee -a "$LOG"; }
state() { cat "$PM/runtime_status"; }

watch_state() {   # watch_state SECONDS: log every change of runtime_status
  local end=$((SECONDS + $1)) last="" now
  while [ $SECONDS -lt $end ]; do
    now=$(state)
    [ "$now" != "$last" ] && log "runtime_status: $now" && last=$now
    sleep 0.2
  done
}

log "Phase 0 HPD test, dGPU $DGPU, kernel $(uname -r)"
log "Video memory: $(grep -m1 'Video Memory' "$NVPOWER" | awk -F: '{print $2}' | xargs)"

holders=$(fuser /dev/nvidia* /dev/dri/by-path/pci-$DGPU-* 2>/dev/null | xargs)
if [ -n "$holders" ]; then
  log "WARNING: processes hold the dGPU: $holders"
  ps -o pid,comm -p ${holders// /,} | tee -a "$LOG"
  echo "Close them (log out of the graphical session) and run again."
  exit 1
fi

log "Waiting up to 60 s for the dGPU to suspend..."
for _ in $(seq 120); do [ "$(state)" = suspended ] && break; sleep 0.5; done
if [ "$(state)" != suspended ]; then
  log "dGPU did not suspend (status: $(state)). Test cannot continue."
  exit 1
fi
log "dGPU is suspended. Starting event monitor."

udevadm monitor --kernel --property >>"$LOG.uevents" 2>&1 &
MON=$!
trap 'kill $MON 2>/dev/null' EXIT
sleep 1

read -r -p ">>> PLUG IN the HDMI cable (screen on), then press Enter... " _
log "user: plugged in"
watch_state 30

read -r -p ">>> UNPLUG the HDMI cable, then press Enter... " _
log "user: unplugged"
watch_state 30

kill $MON 2>/dev/null
log "Uevents during test: $(grep -c '^KERNEL\[' "$LOG.uevents") total,"\
" $(grep -c 'HOTPLUG=1' "$LOG.uevents") drm hotplug"
log "Video memory now: $(grep -m1 'Video Memory' "$NVPOWER" | awk -F: '{print $2}' | xargs)"
log "Done. Log: $LOG (+ .uevents). Log back in and hand these to Claude."
