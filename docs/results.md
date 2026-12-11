# Results

These are the measurements from the machine that motivated the project. They
are a case study, not a benchmark of every hybrid laptop. The effect, however,
is large and has a very distinctive signature: an exact integer fraction of the
panel refresh rate at full resolution.

## Test environment

| Component | Value |
| --- | --- |
| Laptop | ASUS, Intel 12th-gen H-series |
| CPU | Intel Core i5-12500H |
| iGPU | Intel Iris Xe Graphics (ADL GT2), PCI `00:02.0` |
| dGPU | NVIDIA GeForce RTX 3050 Laptop, PCI `01:00.0` |
| Display | LG HDR WFHD, 2560×1080, 74.99 Hz, HDMI |
| OS | Ubuntu 26.04 |
| Session | KDE Plasma 6.6.7, Wayland |
| Compositor | KWin 6.6.7 |
| NVIDIA driver | 595.112.07 (proprietary open kernel modules) |
| Mesa | 26.2.4 |

The HDMI connector is physically attached to the NVIDIA card (`card0-HDMI-A-1`
on the original boot). The internal eDP panel is attached to Intel. KWin was
rendering on Intel and scanning HDMI out through NVIDIA.

## Method

`probe/fpsprobe.c` is a minimal Wayland client:

- three shared-memory buffers, filled on the CPU (the cost is reported as
  `client_fill`, so it cannot be confused with compositor time);
- one commit per available buffer, paced with `wl_surface.frame` callbacks;
- `wp_presentation_feedback` on every commit, which returns the actual vblank
  timestamp and refresh interval from the compositor/driver;
- 500 presented frames per size, in a normal window at 2560×1080, 1600×900 and
  1280×720;
- the same session and monitor for before/after; “before” means KWin on Intel,
  “after” means KWin on NVIDIA.

`commit -> photon` is the time between the client’s `wl_surface_commit` and the
reported display timestamp. It includes compositor scheduling and the scanout
pipeline; it is not a CPU-only timer.

Chrome measurements use the same session with a temporary profile and the
DevTools protocol: `chrome://gpu` for the feature/GPU report and 300
`requestAnimationFrame` samples for pacing.

## Before and after

| Workload | Before: KWin on Intel | After: KWin on NVIDIA |
| --- | --- | --- |
| 2560×1080 | 37.50 fps, 26.670 ms mean, 26.677 ms median, sd 0.127 ms, p99 26.987 ms | **74.99 fps**, 13.335 ms mean, 13.334 ms median, sd 0.082 ms, p99 13.556 ms |
| 1600×900 | 59.97–69.64 fps, p99 26.7 ms, 8–25% late frames | **74.99 fps**, 13.335 ms, p99 13.599 ms, 0 late |
| 1280×720 | 73.64 fps, p99 26.7 ms, 1.8% late frames | **74.99 fps**, 13.335 ms, p99 13.559 ms, 0 late |
| 2560×1080 fullscreen | 37.50 fps, commit→photon 47.2 ms mean / 49.6 ms p99 | windowed after: 21.7 ms mean / 23.6 ms p99 |
| Vulkan client on NVIDIA | 48.7 fps (cross-GPU import + copy) | ~72 fps (same GPU, 600 frames in 8.36 s) |
| Vulkan client on Intel | 37.5 fps (cross-GPU scanout) | >35 s for 450 frames (pathological cross-GPU import) |

The 2560×1080 “before” row is exactly `75 / 2`: KWin scheduled two vblanks per
frame. At smaller sizes the copy fit in one vblank, which is why the problem
looked size-dependent.

A representative raw run after the fix:

```text
PROBE w=2560 h=1080 fullscreen=0 target=500
client_fill mean=0.818 ms
presented=500 discarded=0 committed=500
refresh_reported=74.991 Hz (13334933.00 ns)
duration=6.654 s  effective_fps=74.99
interval mean=13.335 ms  median=13.334 ms  sd=0.082 ms  p95=13.478  p99=13.556  max=13.638
late>1.5x=0 (0.00%)  late>2.5x=0 (0.00%)  early<0.5x=0
commit->photon mean=21.660 ms  sd=0.676 ms  p95=22.823 ms  p99=23.563 ms  max=23.656 ms
```

The complete verification output is in [`../examples/after.txt`](../examples/after.txt).

## Chrome 158

Chrome was already selecting the NVIDIA render node once KWin did. No flags were
required.

| Check | Result |
| --- | --- |
| Active GPU | `VENDOR=0x10de, DEVICE=0x25a2, DRIVER_VENDOR=NVIDIA` |
| GL renderer | `ANGLE (NVIDIA Corporation, NVIDIA GeForce RTX 3050 Laptop GPU/PCIe/SSE2, OpenGL ES 3.2 NVIDIA 595.112.07)` |
| GPU process | `--ozone-platform=wayland --render-node-override=/dev/dri/renderD129` |
| Canvas / compositing / raster / WebGL / WebGPU | hardware accelerated |
| 300 rAF samples | mean 13.334 ms, median 13.3 ms, p95 13.4 ms, p99 13.4 ms, max 13.5 ms, **0 late** |

Chrome follows the compositor’s GPU. Forcing it to the *other* GPU while KWin
was on NVIDIA crashed the GPU process in testing, which is consistent with that
coupling and is why no Chrome override is included.

## Cold start after GPU idle

The dGPU drops to P8 (210 MHz) when the desktop is idle. After 20 s of idle, the
first 36–37 frames of a new animation took 26.7 ms (two vblanks) while the GPU
ramped P8 → P5 → P0; from frame 37 onward every interval was 13.33 ms. This is a
sub-second warm-up, not the persistent half-rate bug.

If you want to remove it on AC power:

```bash
sudo nvidia-smi -lgc 600,2100   # keep a modest clock floor
sudo nvidia-smi -rgc            # revert
```

This increases idle power by a few watts. It is not part of the installer.

## Caveats

- One laptop, one monitor, one driver stack. The direction of the fix is
  architectural, but the exact numbers will differ elsewhere.
- The “before” and “after” runs used the same session and probe, but were
  separated by a compositor restart; the probe reports exact vblank timestamps,
  so the half-rate signature is not measurement noise.
- The Intel Vulkan client timing out is a useful warning, not a typical app
  path: Chrome and the desktop follow the compositor. Do not force apps onto
  the non-render GPU while KWin scans out elsewhere.
- The project does not change display modes. The 74.99 Hz mode is the panel’s
  native 75 Hz timing from EDID.

## Reproduce it

```bash
# from the repository root, inside a KDE Wayland session
make probe
./scripts/verify.sh

# or explicitly at the panel resolution
./scripts/verify.sh --size 2560x1080 --frames 500
```
