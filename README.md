<p align="center">
  <a href="https://github.com/MrPivato/kwin-gpu-router">
    <img src="assets/banner.svg" alt="kwin-gpu-router — same-GPU compositing for hybrid Linux laptops" width="100%">
  </a>
</p>

<h1 align="center">kwin-gpu-router</h1>

<p align="center">
  <b>Make KWin render on the GPU that owns the display.</b><br>
  A reversible, user-level fix for hybrid-GPU stutter on KDE Plasma 6 Wayland.
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-2ea44f?style=flat-square" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/platform-Linux-1f6feb?style=flat-square" alt="Linux">
  <img src="https://img.shields.io/badge/KDE_Plasma-6-1d99f3?style=flat-square" alt="KDE Plasma 6">
  <img src="https://img.shields.io/badge/session-Wayland-5ee39a?style=flat-square" alt="Wayland">
  <img src="https://img.shields.io/badge/shell-POSIX-89e051?style=flat-square" alt="POSIX shell">
  <a href="https://github.com/MrPivato/kwin-gpu-router/actions/workflows/ci.yml"><img src="https://github.com/MrPivato/kwin-gpu-router/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="CONTRIBUTING.md"><img src="https://img.shields.io/badge/PRs-welcome-brightgreen?style=flat-square" alt="PRs welcome"></a>
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#the-problem">The problem</a> ·
  <a href="#evidence">Evidence</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#troubleshooting">Troubleshooting</a> ·
  <a href="docs/architecture.md">Architecture</a>
</p>

> **TL;DR** — On many hybrid laptops the HDMI port is wired to the discrete GPU, but KWin renders on the integrated GPU. Every composed frame is then copied across PCIe for scanout. At 2560×1080@75 Hz that capped the compositor at **37.5 fps**. `kwin-gpu-router` makes KWin render on the GPU that owns the active output: **74.99 fps, 0 late frames**, and Chrome at **13.33 ms per frame**.

<details>
<summary>Table of contents</summary>

- [The problem](#the-problem)
- [Evidence](#evidence)
- [Quick start](#quick-start)
- [What it does](#what-it-does)
- [Diagnose first](#diagnose-first)
- [How it works](#how-it-works)
- [Compatibility](#compatibility)
- [Manual install](#manual-install)
- [Uninstall](#uninstall)
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)
- [Roadmap](#roadmap)
- [Contributing](#contributing)
- [License](#license)
- [Acknowledgements](#acknowledgements)

</details>

## The problem

Hybrid laptops have two GPUs: a power-efficient integrated GPU (Intel/AMD) and
a discrete GPU (usually NVIDIA). On many models the external HDMI port is
physically wired to the **discrete** GPU, while the internal eDP panel belongs
to the **integrated** one.

KWin 6 renders the whole scene on a single *primary render GPU*. Without an
explicit device order it tends to pick the boot VGA / integrated GPU. That is
fine for the internal panel, but for HDMI it means:

1. Intel renders the scene.
2. The result is copied across PCIe to the NVIDIA framebuffer.
3. NVIDIA scans it out to HDMI.

The copy is proportional to pixel area, so small windows look fine while
maximized Chrome and full-screen animations stutter. On the test machine the
copy did not fit in one 75 Hz vblank, so KWin scheduled **two vblanks per
frame** — exactly 37.5 fps, a perfectly regular half-rate stutter.

<p align="center">
  <img src="assets/architecture.svg" alt="Before: Intel renders and NVIDIA scans out, with a PCIe copy. After: NVIDIA renders and scans out directly." width="100%">
</p>

### Is this you?

- KDE Plasma 6 on Wayland (KWin).
- A laptop with **two GPUs**.
- The external HDMI/DisplayPort is wired to a *different* GPU than the internal panel.
- Stutter in maximized Chrome, video, or full-screen window animations.
- Small windows seem fine; the problem scales with window size.
- `qdbus6 org.kde.KWin /KWin supportInformation` shows an **Intel/AMD** OpenGL renderer while the external output belongs to **NVIDIA** (or vice versa).

Run the one-liner below to get a verdict.

## Evidence

All numbers below are from a real ASUS Intel/NVIDIA laptop: Intel Iris Xe
(`00:02.0`) + NVIDIA RTX 3050 Laptop (`01:00.0`), LG 2560×1080@74.99 Hz over
HDMI, KDE Plasma 6.6.7, KWin 6.6.7 Wayland, NVIDIA 595.112.07.

The probe is a small Wayland client that asks `wp_presentation` for the actual
vblank timestamp of every frame, so these are end-to-end measurements, not
estimates. 500 frames per size; same monitor and session; before = KWin on
Intel, after = KWin on NVIDIA.

<p align="center">
  <img src="assets/fps-before-after.svg" alt="Effective frame rate: 37.5 fps before, 74.99 fps after" width="100%">
</p>

| Workload | Before (iGPU render) | After (dGPU render) |
| --- | --- | --- |
| 2560×1080 | **37.50 fps**, 26.67 ms/frame (2 vblanks) | **74.99 fps**, 13.33 ms/frame, **0 late** |
| 1600×900 | 60–70 fps, 8–25% late frames | **74.99 fps**, 0 late |
| 1280×720 | 73.6 fps, 1.8% late | **74.99 fps**, 0 late |
| commit → photon, 2560×1080 | 47 ms mean, 50 ms p99 (fullscreen) | **21.7 ms mean, 23.6 ms p99** (windowed) |

Chrome 158, measured through `chrome://gpu` and the DevTools protocol:

| Chrome check | Result |
| --- | --- |
| GPU | `ANGLE (NVIDIA RTX 3050)` — active GPU `0x10de`, hardware accelerated |
| GPU process render node | `/dev/dri/renderD129` (NVIDIA) |
| 300 `requestAnimationFrame` samples | **13.334 ms mean, 13.4 ms p99, 13.5 ms max, 0 late** |
| Canvas / compositing / raster / WebGL / WebGPU | all hardware accelerated |

Chrome follows the compositor's GPU automatically; no Chrome flags are needed.
The frame-by-frame data and the full verification output are in
[`docs/results.md`](docs/results.md) and [`examples/`](examples/).

> **Cold-start note:** after the NVIDIA GPU has been idle for ~20 s it sits in
> P8 / 210 MHz. The first ~0.5 s of a new animation can lose a few frames while
> it ramps. Steady state is 0 late frames. On AC you can remove even that with
> `sudo nvidia-smi -lgc 600,2100` (revert: `sudo nvidia-smi -rgc`).

## Quick start

### Requirements

- KDE Plasma 6 with KWin on **Wayland**.
- Two GPUs, with the external port wired to a GPU that KWin is not rendering on.
- `systemd --user` (standard on Plasma 6).
- No root required for the router itself; the optional probe needs build packages.

### Install

```bash
git clone https://github.com/MrPivato/kwin-gpu-router.git
cd kwin-gpu-router
./scripts/install.sh
```

Then **log out and back in** (or reboot). GPU selection is read when KWin
starts; the installer deliberately does not restart your compositor.

### Verify

```bash
./scripts/verify.sh
```

The first run builds `fpsprobe` and opens small windows for a few seconds
(warm-up + measurement). It prints a `PASS`/`FAIL` summary, for example:

```text
PASS: 74.99 fps of 74.99 Hz, 0.00% late frames at 2560x1080.
```

Build dependencies for the probe (Debian/Ubuntu):

```bash
sudo apt install build-essential pkg-config libwayland-dev wayland-protocols
```

Fedora: `gcc pkgconf-pkg-config wayland-devel wayland-protocols-devel`.
Arch: `base-devel pkgconf wayland wayland-protocols`.

## What it does

`kwin-gpu-router` is a tiny wrapper around `kwin_wayland_wrapper`. At compositor
startup it inspects `/sys/class/drm`, finds which GPU owns each connected
output, and orders `KWIN_DRM_DEVICES` so KWin's primary render GPU is the one
that owns the display you are actually using:

| State at login | First entry | Primary render GPU |
| --- | --- | --- |
| External display connected | GPU that owns it | that GPU (dGPU on most laptops) |
| No external display | GPU that owns the internal panel | iGPU |
| No displays connected | boot VGA device | boot VGA |
| Single GPU | that GPU | that GPU |

All other cards are appended, so hot-plugging keeps working. The selection is
vendor-agnostic: Intel, NVIDIA and AMD cards are treated by what they are
connected to, not by name. It never uses PCI by-path names in
`KWIN_DRM_DEVICES` because that variable is colon-separated and PCI addresses
contain colons.

## Diagnose first

Before installing, see what KWin is doing:

```bash
./scripts/diagnose.sh --no-color
```

A likely-affected system ends with:

```text
LIKELY AFFECTED
  KWin renderer : Mesa Intel(R) Iris(R) Xe Graphics (ADL GT2)
  external output owned by: NVIDIA (card0)
  Every frame is copied across GPUs for scanout.

Next step: ./scripts/install.sh, then log out and back in.
```

A healthy one says:

```text
OK  KWin renders on NVIDIA, which owns the external output (card0).
```

The report is safe to paste into an issue: it contains no hostname, username,
serial numbers or file paths.

## How it works

KWin 6.6 selects its render device from the **first path in
`KWIN_DRM_DEVICES`**; if the variable is empty it prefers the GPU with the most
internal outputs. That default is why laptops with an eDP panel render on the
iGPU even when the external HDMI is on the dGPU. The wrapper simply makes the
ordering explicit, then forces KWin's DRM backend with `--drm`.

The wrapper is installed as a systemd user drop-in:

```ini
[Service]
ExecStart=
ExecStart=/home/you/.local/bin/kwin-gpu-router --drm --xwayland
```

The probe has its own [README](probe/README.md). The source-level details,
including the KWin 6.6 `selectRenderDevice()` and `GpuManager` code paths, are
in [docs/architecture.md](docs/architecture.md).
The diagnostic method and raw numbers are in [docs/results.md](docs/results.md).

## Compatibility

| Component | Tested |
| --- | --- |
| OS | Ubuntu 26.04 |
| Desktop | KDE Plasma 6.6.7 on Wayland |
| Compositor | KWin 6.6.7 |
| GPUs | Intel Iris Xe + NVIDIA RTX 3050 Laptop |
| Driver | NVIDIA 595.112.07 (proprietary), Mesa 26.2.4 |
| Display | LG HDR WFHD, 2560×1080@74.99 Hz, HDMI |

Expected to work on **KWin 6.x Wayland** with any GPU vendor combination where
the external connector is on a different GPU than the internal panel. Not
applicable to X11, KWin 5, GNOME/Mutter, or single-GPU systems. AMD and
Intel-only hybrid combinations should work by construction; reports are
welcome (see [CONTRIBUTING.md](CONTRIBUTING.md)).

## Manual install

If you prefer to see every file first:

```bash
install -Dm755 scripts/kwin-gpu-router ~/.local/bin/kwin-gpu-router
mkdir -p ~/.config/systemd/user/plasma-kwin_wayland.service.d
cat > ~/.config/systemd/user/plasma-kwin_wayland.service.d/10-gpu-router.conf <<'EOF'
[Service]
ExecStart=
ExecStart=%h/.local/bin/kwin-gpu-router --drm --xwayland
EOF
systemctl --user daemon-reload
```

`%h` expands to your home directory. Log out and back in afterwards.
The installer does the same thing and backs up any existing drop-in.

## Uninstall

```bash
./scripts/uninstall.sh --yes
```

Then log out and back in. Or manually:

```bash
rm ~/.local/bin/kwin-gpu-router
rm ~/.config/systemd/user/plasma-kwin_wayland.service.d/10-gpu-router.conf
systemctl --user daemon-reload
```

The uninstaller refuses to run without `--yes`; this is intentional.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Still Intel after logout/login | `systemctl --user show plasma-kwin_wayland.service -p DropInPaths -p ExecStart`; the drop-in must be listed and `ExecStart` must point at `kwin-gpu-router`. |
| Black screen / KWin does not start | Switch to a TTY (`Ctrl+Alt+F3`), run `./scripts/uninstall.sh --yes`, reboot. |
| Internal panel missing | Open **System Settings → Display & Monitor**; the router registers the eDP output. Enable it there. |
| Both panels stutter | Only the GPU that owns each output can be native. HDMI is prioritised while connected; the internal panel then crosses GPUs. Use one at a time, or see the FAQ. |
| Plugged HDMI in after login | The router evaluates at compositor startup. Log out and back in for the optimal path; the display may still work but cross-GPU in the meantime. |
| Probe cannot find the output | Pass `--size 2560x1080` to `verify.sh`; `kscreen-doctor` may be missing. |
| Still stuttering, but probe passes | The compositor is fine; check the app itself (browser flags, video decode, VRR/HDR settings). |
| Recovery/nomodeset boot | The iGPU may be absent and `card` numbering differs; measurements there are not representative. Reboot normally. |

More in [docs/troubleshooting.md](docs/troubleshooting.md).

## FAQ

**Does this use more power?**
While docked it renders on the dGPU, which may draw a few extra watts. When
undocked the router chooses the iGPU as primary, so the dGPU can stay idle.
Notebook battery life is a deliberate trade-off, documented in
[architecture.md](docs/architecture.md#power-and-the-dual-panel-trade-off).

**Do I need to set Chrome/Firefox flags?**
No. Wayland clients follow the compositor's GPU. Verified with Chrome 158 on
the test machine.

**Does it change resolution, refresh rate, VRR or HDR?**
No. It only changes which GPU KWin uses for rendering. Your existing display
configuration is untouched.

**Will it survive Plasma updates?**
The drop-in lives in your home directory and is read on every login. Major KWin
changes to GPU selection could require an update; check the issue tracker or
run `scripts/diagnose.sh` after upgrades.

**Can I use both the internal panel and HDMI at once?**
Yes, but only one can be GPU-native. This is a hardware wiring limit, not a
software bug. The router prioritises the external output. If you mainly use the
internal panel while HDMI is attached, you can start the session with HDMI
disconnected and plug it in afterwards; the reverse trade-off applies.

**Why not just plug the monitor into an Intel/AMD port?**
If your laptop has a USB-C/DisplayPort wired to the iGPU, that is the
zero-copy alternative and works without this tool. Most HDMI ports are wired to
the dGPU, which is exactly the case this project targets.

**Does it work on X11?**
No. X11 has a different compositing model; this targets KWin Wayland.

## Roadmap

- [x] Vendor-agnostic GPU ordering from connected outputs
- [x] `wp_presentation` frame-pacing probe with missed-vblank counts
- [x] One-command diagnosis, installer, verification and guarded uninstall
- [x] Selection tests and CI
- [ ] Reports on AMD Radeon / Intel Arc hybrid laptops
- [ ] Test matrix for Plasma 6.4, 6.5, 6.7 and future KWin GPU selection changes
- [ ] Optional “prioritise internal panel even when docked” toggle
- [ ] Package recipes (AUR, Fedora COPR) once the interface is stable

## Contributing

Hardware reports are the most valuable contribution: run
`scripts/diagnose.sh --no-color` and `scripts/verify.sh`, then open an issue
with the output and your GPU pair. Code and docs are welcome too — see
[CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md).

## License

[MIT](LICENSE) © 2026 Gabriel Pivato.

## Acknowledgements

- The KWin team for the multi-GPU DRM and render-device architecture, and for
  documenting `KWIN_DRM_DEVICES`.
- The Wayland `presentation-time` protocol, which makes honest frame pacing
  measurements possible.
- [Make a README](https://www.makeareadme.com/), [Awesome README](https://github.com/matiassingers/awesome-readme),
  [Best-README-Template](https://github.com/othneildrew/Best-README-Template)
  and the [Open Source Guides](https://opensource.guide/) for the structure and
  community-health conventions.
- [Contributor Covenant](https://www.contributor-covenant.org/) for the code of
  conduct and [Shields.io](https://shields.io/) for the badges.
