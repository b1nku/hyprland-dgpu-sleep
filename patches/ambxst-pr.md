# systemmonitor: let idle NVIDIA GPUs runtime-suspend

## Problem

On hybrid laptops the resource monitor can keep the NVIDIA GPU awake for the
whole session. `sampleGPU()` skips `nvidia-smi` when `runtime_status` is not
`active`, so it never wakes a sleeping GPU. But once the GPU is awake for any
other reason, `nvidia-smi` runs every 2 s, and each run restarts the driver's
idle countdown (about 10 s here). The GPU then never suspends. Hiding the GPU
item in the bar does not help, since sampling continues.

## Change

After three 0 % readings in a row, query `nvidia-smi` every 30 s instead of on
every sample, and return the last reading in between. Any non-zero reading
restores the normal rate. This applies only when the GPU's `power/control` is
`auto`, so systems without runtime PM behave as before.

Trade-off: if load starts on an awake but idle GPU, the reading can lag by up
to 30 s.

## Testing

- Unit tests for suspended, idle, busy and no-runtime-PM GPUs, plus recovery
  from idle to busy. `go vet` and `go test -race` pass for the package.
- ASUS ROG Zephyrus G16 (RTX 5080 Laptop, driver 620.85.02, Hyprland 0.57.2),
  bar resource monitor enabled. Before: stays in D0. After: reaches D3cold on
  its own after login, and again within 60 s of unplugging an HDMI display.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
