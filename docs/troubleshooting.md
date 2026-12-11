# Troubleshooting

Start with the verdict:

```bash
./scripts/diagnose.sh --no-color
```

If it says `LIKELY AFFECTED`, install and log out/in. If it says `OK`, the
compositor is already on the right GPU; the remaining stutter has another
cause.

## The drop-in is not being used

Check what systemd sees:

```bash
systemctl --user show plasma-kwin_wayland.service -p DropInPaths -p ExecStart
```

Expected:

```text
DropInPaths=/home/you/.config/systemd/user/plasma-kwin_wayland.service.d/10-gpu-router.conf
ExecStart={ path=/home/you/.local/bin/kwin-gpu-router ; argv[]=... --drm --xwayland ... }
```

If `DropInPaths` is empty:

```bash
systemctl --user daemon-reload
```

Then log out and back in. Check the wrapper log:

```bash
journalctl --user -u plasma-kwin_wayland.service -b |
  grep -E 'kwin-gpu-router|choosing drm|OpenGL'
```

You should see a line like:

```text
kwin-gpu-router: KWIN_DRM_DEVICES=/dev/dri/card0:/dev/dri/card1
```

If you see `automatically choosing Wayland` or `X11`, the compositor was
started with the wrong backend. The drop-in uses `--drm` to prevent that; make
sure the installed drop-in contains it.

## Still Intel after logout/login

```bash
qdbus6 org.kde.KWin /KWin supportInformation |
  grep 'OpenGL renderer'
scripts/kwin-gpu-router --print-selection
```

If the wrapper chooses the right card but KWin still uses the other GPU, check
the KWin version. The selection behavior described in
[architecture.md](architecture.md) was verified on KWin 6.6. Future versions
may change `KWIN_DRM_DEVICES` or prefer `KWIN_RENDER_NODES`; please open an
issue with the version and the two outputs above.

## Black screen or KWin will not start

You are not stuck. Switch to a text console with `Ctrl+Alt+F3` (or `F4`), log in
as your user, then:

```bash
cd /path/to/kwin-gpu-router
./scripts/uninstall.sh --yes
sudo reboot
```

If you installed manually:

```bash
rm ~/.local/bin/kwin-gpu-router
rm ~/.config/systemd/user/plasma-kwin_wayland.service.d/10-gpu-router.conf
systemctl --user daemon-reload
sudo reboot
```

Recovery mode (`nomodeset`) can also hide the iGPU and change card numbering.
Do not measure or debug the router there; boot normally first.

## The internal panel is missing

The router registers both GPU cards when both are present. If eDP does not
appear:

1. Open **System Settings → Display & Monitor** and enable the internal output.
2. Make sure the lid is open (some firmware disconnects eDP when closed).
3. Check that the Intel/AMD card is present:

```bash
ls /sys/class/drm/card[0-9]
scripts/kwin-gpu-router --print-selection
```

`KWIN_DRM_DEVICES` should list both cards. If it only lists NVIDIA, the iGPU
driver may not be bound (check `lspci -nnk`, `dmesg`, and whether you booted
with `nomodeset`).

## Both panels at once are not equally smooth

This is expected. The internal panel and the external port are wired to
different GPUs; KWin renders on one and copies to the other for the second
output. There is no configuration that makes both native simultaneously on
this hardware.

The router prioritises the external output while it is connected. If you mostly
use the internal panel with HDMI attached, you can start the session with HDMI
disconnected and plug it in afterwards; the internal panel is then native and
HDMI is the cross-GPU output. The reverse applies when docked.

## HDMI was plugged in after login

The router evaluates at compositor startup. If you start undocked (iGPU primary)
and later plug in HDMI, the output works but is driven cross-GPU, which may
stutter. Log out and back in for the external-first order. The same applies in
reverse if you unplug HDMI while docked and want the internal panel native.

Hotplug is detected by KWin, so the screen still works; only the *routing
priority* is fixed for the session.

## `verify.sh` cannot build the probe

Install the build dependencies:

```bash
# Debian / Ubuntu
sudo apt install build-essential pkg-config libwayland-dev wayland-protocols

# Fedora
sudo dnf install gcc pkgconf-pkg-config wayland-devel wayland-protocols-devel

# Arch
sudo pacman -S base-devel pkgconf wayland wayland-protocols
```

Then:

```bash
make -C probe clean all
```

`wayland-scanner` comes with `libwayland-bin` (Debian) or `wayland`
(Arch/Fedora).

## `verify.sh` cannot detect the output size

`kscreen-doctor` is part of Plasma. If it is unavailable, pass the size:

```bash
./scripts/verify.sh --size 2560x1080
```

On a scaled output, use the *physical* pixel size, not the logical size.

## Probe passes but an app still stutters

The compositor is delivering frames. Look at the app and its own pipeline:

- Chrome: check `chrome://gpu` for “hardware accelerated”; check video decode,
  extensions, and whether the page is doing heavy main-thread work.
- Video: confirm VA-API/decoder use and the player’s renderer.
- Games: they may use their own vsync/present mode; the compositor can only
  present what the game submits.
- VRR/HDR: the router does not enable them; mixed refresh rates and HDR can
  introduce their own behavior.

## The desktop works but feels less smooth right after idle

The dGPU can be in P8 (very low clocks) after the desktop has been idle. A new
animation may lose a handful of frames for ~0.5 s while it ramps. On AC power
you can keep a minimum clock:

```bash
sudo nvidia-smi -lgc 600,2100
sudo nvidia-smi -rgc   # undo
```

This is optional and not installed by default.

## AMD / Intel Arc / nouveau

The selection logic is vendor-agnostic; it only looks at DRM cards and connector
states. Tested on Intel + NVIDIA. If you have an AMD dGPU or Arc, run
`scripts/diagnose.sh` and open an issue with the output. The same rule applies:
the GPU that owns the active external output should be first.

## X11, GNOME, KWin 5

Not supported. The project changes KWin's `KWIN_DRM_DEVICES` and forces the DRM
backend, both specific to KWin 6 Wayland. On X11 the compositor model is
different; on GNOME there is no KWin.

## Collecting a useful report

```bash
./scripts/diagnose.sh --no-color
./scripts/verify.sh --size 2560x1080
journalctl --user -u plasma-kwin_wayland.service -b > /tmp/kwin.log
```

Remove any personal data from logs before attaching them. The diagnose output
itself contains no hostname, username or serial numbers.
