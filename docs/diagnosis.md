# Diagnosis

This page walks through confirming the problem by hand, so you can trust the
verdict from `scripts/diagnose.sh` and reproduce the measurements.

## 1. Confirm the session

KWin routing only applies to KDE Plasma 6 on Wayland:

```bash
echo "$XDG_SESSION_TYPE"        # wayland
echo "$XDG_CURRENT_DESKTOP"     # KDE
qdbus6 org.kde.KWin /KWin supportInformation | head -5
```

On X11, or with another desktop, stop here: this project does not apply.

## 2. List GPUs and connectors

```bash
for c in /sys/class/drm/card[0-9]; do
  echo "== $(basename "$c") =="
  echo "vendor: $(cat "$c/device/vendor")"
  echo "driver: $(basename "$(readlink -f "$c/device/driver")")"
  echo "boot_vga: $(cat "$c/device/boot_vga" 2>/dev/null)"
  for s in "$c"-*/status; do
    echo "  $(basename "$(dirname "$s")"): $(cat "$s")"
  done
done
```

You are looking for a card whose **external** connector (HDMI-A-1, DP-1, …) is
`connected`, and an internal connector (eDP-1, LVDS-1) on another card. Note
the card names: they can swap between boots, which is why the router resolves
them at runtime.

Use `lspci -nnk` if you want the PCI addresses and driver names:

```bash
lspci -nnk | grep -A3 -E 'VGA|3D|Display'
```

## 3. See which GPU KWin renders on

```bash
qdbus6 org.kde.KWin /KWin supportInformation |
  grep -E 'OpenGL vendor string|OpenGL renderer string|Number of Screens|Name: |Enabled:'
```

Example of the affected state:

```text
OpenGL renderer string: Mesa Intel(R) Iris(R) Xe Graphics (ADL GT2)
Number of Screens: 2
Name: eDP-1
Enabled: 0
Name: HDMI-A-1
Enabled: 1
```

The external HDMI is enabled, but the renderer is Intel, while the HDMI
connector belongs to the NVIDIA card. That mismatch is the signal.

## 4. Read the router's decision

```bash
scripts/kwin-gpu-router --print-selection
```

```text
preferred=/dev/dri/card0
KWIN_DRM_DEVICES=/dev/dri/card0:/dev/dri/card1
```

`preferred` is the card that will become the primary render GPU. If it is not
the card that owns your enabled external output, something is wrong (or the
connector is not actually connected).

## 5. Reproduce the frame pacing

After installing and logging back in:

```bash
scripts/verify.sh
```

The probe opens a small window and reports:

- `effective_fps` and the reported refresh;
- the interval distribution (`median`, `p95`, `p99`, `max`);
- `late>1.5x` — frames that missed a vblank;
- `commit->photon` — time from the client's commit to the displayed frame.

A healthy result at 2560×1080@75 Hz looks like:

```text
refresh_reported=74.991 Hz
duration=6.654 s  effective_fps=74.99
interval mean=13.335 ms  median=13.334 ms  sd=0.082 ms  p95=13.478  p99=13.556  max=13.638
late>1.5x=0 (0.00%)  late>2.5x=0 (0.00%)
commit->photon mean=21.660 ms  sd=0.676 ms  p99=23.563 ms
```

The affected result is a regular integer fraction of the refresh:

```text
refresh_reported=74.991 Hz
duration=13.308 s  effective_fps=37.50
interval mean=26.670 ms  median=26.681 ms  sd=0.123 ms  p95=26.869  p99=26.925
```

## 6. Interpret unusual results

| Observation | Meaning |
| --- | --- |
| Exactly half/third of refresh at one size, fine at smaller sizes | Classic cross-GPU copy / compositor scheduling limit. |
| `effective_fps` low but intervals irregular | CPU load, thermal throttling or a different bottleneck. Re-run on an idle system. |
| Renderer contains `llvmpipe`, `softpipe`, `swrast` | Software rendering; fix Mesa/EGL/driver first. |
| One DRM card | Single-GPU system; the router is not needed. |
| No connected external output | The router will prefer the internal panel; the HDMI complaint cannot be reproduced. |
| Probe cannot find a display | `kscreen-doctor` missing or no enabled output; pass `--size WxH`. |
| Recovery/nomodeset boot | The iGPU may not be bound and card numbering differs; measure on a normal boot. |

## The one-liner

```bash
./scripts/diagnose.sh --no-color
```

It performs steps 1–4, prints a hardware table and ends with `OK`,
`LIKELY AFFECTED`, or a not-applicable reason. Attach that output to an issue.
