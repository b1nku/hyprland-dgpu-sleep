# aquamarine-lazy-dgpu

Let the NVIDIA dGPU on a hybrid laptop sleep under Hyprland while its HDMI
port stays usable — the way Windows does it.

Status: **working** (2026-12-23). The dGPU sleeps in D3cold, plugging in HDMI wakes it
and shows a picture, and unplugging lets it sleep again. Two local causes, no aquamarine patch needed:
1. The Ambxst shell's `nvidia-smi` polling kept the dGPU awake.
   Fix (installed): `patches/ambxst-nvidia-idle-backoff.patch`.
2. `hl.env("__EGL_VENDOR_LIBRARY_FILENAMES", mesa)` also hid the NVIDIA EGL driver
   from Hyprland itself, so HDMI got no signal.
   Fix (applied): `patches/hyprland-egl-env.patch`.

## The problem

On hybrid laptops where the HDMI port is wired to the dGPU, Hyprland has two
options today:

| Setup | dGPU | HDMI |
|---|---|---|
| Both GPUs in `AQ_DRM_DEVICES` (default) | always awake, ~8 W | works, hot-plug works |
| iGPU only in `AQ_DRM_DEVICES` | sleeps (D3cold, ~0 W) | dead until Hyprland restarts |

Neither is acceptable on a laptop that is used on battery all day *and*
plugged into projectors without warning.

Windows does both: the dGPU sleeps, plugging in HDMI wakes it, the display
lights up, unplugging lets it sleep again.

## Why the dGPU stays awake

> The original theory (aquamarine keeps a renderer/allocator on the secondary
> GPU for the whole session) is **wrong for aquamarine 0.16.0**. The lazy
> design this project set out to write was merged upstream in February 2026:
> hyprwm/aquamarine#239, `CDRMBackend::updateSecondaryRendererState()`.

Findings from a live session, 2026-12-23, nothing on HDMI:

- aquamarine never created a renderer on the dGPU (Hyprland log), and no
  NVIDIA userspace library is mapped in Hyprland or Xwayland.
- Hyprland does keep `card0` (twice) and `renderD129` open, and Xwayland keeps
  `card0`. In nvidia-drm 620.85.02 I found no power reference taken by
  `nv_drm_open` or by becoming DRM master with the fbdev console active.
- **Ambxst's resource monitor runs `nvidia-smi` every 2 s.** It skips the call
  when `runtime_status` is not `active`, so it never wakes a sleeping GPU, but
  it keeps an awake one busy. In Phase 0 the GPU needed ~13 s to suspend.
  Hiding the GPU item in the bar does not stop the sampling
  (`Monitor.sampleGPU()` has no such switch).

**Confirmed 2026-12-23** by turning the monitor off in a live session: the dGPU
reached D3cold ~10 s after the last `nvidia-smi`, while Hyprland and Xwayland
still held `card0` and `renderD129`. See Results, Phase 0b.

## Open question that decides everything (Phase 0)

**Does a dGPU in D3cold notice an HDMI cable being plugged in?**

- **Yes** (the firmware routes HDMI hot-plug detection to an ACPI event / GPIO that wakes
  the GPU — what Windows relies on): sleep and hot-plug can coexist. **This is the case here.**
- **No**: nothing on Linux can see the cable while the GPU is fully off.
  Fallbacks would be periodic polling (wakes the GPU each time) or deciding
  at login. The patch would still help on hardware that does route HPD.

`phase0-hpd-test.sh` measures this, with no compositor running.

## Plan

### Phase 0 — measure (5 minutes, needs an HDMI cable + any screen)
- [x] Log out of Hyprland, switch to a TTY, run `./phase0-hpd-test.sh`.
- [x] Confirm the dGPU reaches `suspended` with nothing holding it.
- [x] Plug in HDMI while suspended: does the GPU wake? Is there a `drm`
      `change` uevent with `HOTPLUG=1`?
- [x] Unplug: does it return to `suspended`?
- [x] Record the result below.

### Phase 0b — find the real blocker
- [x] In a normal Hyprland session, turn off Ambxst's resource monitor and see
      whether the dGPU suspends within ~30 s.
- [x] It does. Then plug and unplug HDMI in that session; check that the display
      lights up and the GPU suspends again afterwards.
- `./phase0b-fd-test.sh` (TTY) was not needed. It tests the
      render node, the card node, and card + DRM master separately.

### Phase 1 — read the code
- [x] aquamarine 0.16.0: secondary renderer is already created and destroyed
      on demand.
- [x] nvidia-drm 620.85.02: open / master paths.

### Phase 2 — fix Ambxst
- [x] After 3 idle readings, query `nvidia-smi` every 30 s instead of every
      2 s, only if the GPU's `power/control` is `auto`. Unit tests pass.
- [x] Installed; after a new login the dGPU was in D3cold.
- [ ] Send to Axenide/Ambxst (draft: `patches/ambxst-pr.md`).
- [ ] Not tested: many repeated plug cycles,
      suspend/hibernate with HDMI attached or changed during sleep.

Trade-off: when load starts on an idle but awake GPU, the bar can show 0 % for
up to 30 s.

### Fallback (independent of the patch)
Login-time choice: a wrapper around `start-hyprland` that checks the HDMI
connector at login and sets `AQ_DRM_DEVICES` to iGPU-only when nothing is
plugged in, plus a notification on hot-plug offering a session restart.
Cheap, but closes windows when you plug in mid-session.

## Hardware this was investigated on

| | |
|---|---|
| Laptop | ASUS ROG Zephyrus G16 (2025), GU605CW |
| iGPU | Intel Core Ultra 9 285H (Arc, i915) → `card1`, eDP-1, DP-1..3 |
| dGPU | NVIDIA RTX 5080 Laptop (`0000:01:00.0`) → `card0`, HDMI-A-2, DP-4 |
| Driver | nvidia 620.85.02, `NVreg_DynamicPowerManagement=0x02` |
| Stack | Hyprland 0.57.2, aquamarine 0.16.0, kernel 7.3 (CachyOS) |

## Results

### Phase 0
**Yes: the suspended dGPU wakes on HDMI plug-in.** One run, 2026-12-23, from a TTY
with no process holding the GPU.

| Time | Event |
|---|---|
| 17:50:55 | `suspended`, `Video Memory: Off` |
| 17:51:40.9 | GPU wakes (kernel: `Enabling HDA controller`) |
| 17:51:42.9 | `drm` `change` uevent on `card0`, `HOTPLUG=1` (~2 s after wake) |
| 17:51:50 | Enter pressed to confirm "plugged in" |
| 17:52:20 | Enter pressed to confirm "unplugged" |
| 17:52:25.9 | `HOTPLUG=1` uevents for the unplug |
| 17:52:39.3 | `suspended` again (~13 s after the uevents), `Video Memory: Off` |

Not covered by this run:
- The GPU had no open file descriptors. Whether it still suspends, and still
  wakes on plug-in, while a process holds `card0` open (which the lazy design
  needs) is untested.
- The PCI `power_state` was not logged, so D3cold is inferred from
  `suspended` + `Video Memory: Off`.
- Repeatability.

### Phase 0b
Live Hyprland session, 2026-12-23, Ambxst `resources.enabled` set to `false`:

| Time | Event |
|---|---|
| 0-5 s | monitor on: `active`, D0, `nvidia-smi` every 2 s |
| 5.3 s | monitor turned off |
| 6.1 s | last open of `/dev/nvidia0` |
| 16.6 s | `suspended`, `power_state` D3cold |
| 21.7 s | monitor turned back on |
| 33.7 s | still suspended, no opens of `/dev/nvidia0` |

### HDMI plug-in from D3cold
2026-12-23, fixed Ambxst installed: the GPU woke and aquamarine found the TV
(connected, 3840x2160), but `eglInitialize` failed for `card0` with Mesa errors
(`DRI2: failed to create screen`), so no renderer, no modeset, no signal. Only
`libEGL_mesa` was mapped in Hyprland.

A test program that loads both EGL drivers still let the GPU reach D3cold, both
before and after creating and destroying an NVIDIA context in the same process.

After moving that setting to the `hyprland.start` event and logging in again:
picture on the external display, and D3cold within 60 s of unplugging. The log
shows HDMI was **already connected when Hyprland started**, so this run did not
test plugging in from D3cold.

On unplug (18:42:09) nvidia-drm logged `Flip event timeout on head 0` and a
`WARNING` in `__nv_drm_handle_flip_event` (`nv_flip == NULL`). The GPU still
suspended. The same warning came back on the next unplug (18:45:07), so it is
reproducible (2 of 2 unplugs with a picture). Harmless so far; cause not investigated.

Same session, plugged in while the dGPU was in D3cold: picture appeared (D0);
after unplugging, D3cold again in about 10 s.

## Notes
- `/proc/driver/nvidia/gpus/<bdf>/power` also shows `S0ix Power Management:
  Status: Disabled`; enabling `NVreg_EnableS0ixPowerManagement=1` is a
  separate (suspend) improvement, not part of this project.
