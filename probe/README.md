# fpsprobe

A tiny Wayland client that measures end-to-end presentation pacing with
`wp_presentation`, the same source of truth the compositor uses for its vblank
timestamps.

It is a diagnostic tool, not a synthetic benchmark: it renders a moving bar into
three shared-memory buffers, commits at the compositor's frame pace, and asks
for presentation feedback on every commit. The reported numbers include
compositor scheduling and scanout.

## Build

```bash
make
```

Dependencies (Debian/Ubuntu):

```bash
sudo apt install build-essential pkg-config libwayland-dev wayland-protocols
```

Fedora: `gcc pkgconf-pkg-config wayland-devel wayland-protocols-devel`.
Arch: `base-devel pkgconf wayland wayland-protocols`.

## Usage

```bash
./fpsprobe [width] [height] [frames] [fullscreen]
```

Defaults: `1600 900 600 0`. Example:

```bash
WAYLAND_DISPLAY=wayland-0 ./fpsprobe 2560 1080 500 0
```

A window appears for the duration. The process writes `last.csv` in the current
directory with one row per presented frame.

## Reading the output

| Field | Meaning |
| --- | --- |
| `client_fill` | CPU time spent filling the shm buffer; guards against blaming the compositor for client cost |
| `refresh_reported` | Refresh interval reported by the compositor/driver |
| `effective_fps` | Presented frames divided by the measured duration |
| `interval ... p95/p99/max` | Frame-interval distribution in milliseconds |
| `late>1.5x` | Frames that missed at least one vblank |
| `commit->photon` | Time from the client's commit to the display timestamp |

A healthy 75 Hz session has a median near **13.33 ms** and `late>1.5x=0`. An
exact **26.67 ms** median at 2560×1080 is the signature of two vblanks per frame;
see [`../docs/results.md`](../docs/results.md).

## Notes

- The first ~0.5 s after a dGPU has been idle can include its P8 -> P0 ramp.
  `scripts/verify.sh` warms the GPU up before taking the measured run.
- Run it inside the target Wayland session; `WAYLAND_DISPLAY` must point at the
  compositor socket.
- The probe only needs the standard Wayland client libraries; it does not use
  libdrm or any privileged interface.

License: MIT.
