# Architecture

## The short version

KWin renders the scene on one **primary render GPU**. The result is scanned out
by the GPU that owns each display. If rendering and scanout happen on different
GPUs, every frame must be copied across PCIe.

On a hybrid laptop the external HDMI/DP port is often wired to the discrete
GPU, while the internal eDP panel belongs to the integrated GPU. KWin's default
choice (the boot VGA / integrated GPU) is therefore wrong for the external
display: it renders on the iGPU and copies to the dGPU for scanout.

`kwin-gpu-router` does not reimplement KWin. It only supplies an explicit,
connection-aware device order and forces the DRM backend.

```mermaid
flowchart LR
  subgraph Before
    A[Intel iGPU<br/>renders] -->|compose| B[frame in iGPU memory]
    B -->|PCIe copy<br/>~11 MB/frame| C[NVIDIA dGPU]
    C -->|scanout| D[HDMI 2560x1080]
  end
```

```mermaid
flowchart LR
  subgraph After
    E[NVIDIA dGPU<br/>renders + scans out] -->|same memory| F[HDMI 2560x1080]
  end
```

## How KWin 6.6 chooses the render GPU

The relevant code is in the KWin tree:

- [`src/compositor.cpp`](https://invent.kde.org/plasma/kwin/-/blob/master/src/compositor.cpp)
  — `selectRenderDevice()` and `attemptOpenGLCompositing()`.
- [`src/core/gpumanager.cpp`](https://invent.kde.org/plasma/kwin/-/blob/master/src/core/gpumanager.cpp)
  — render-device discovery and compatibility.
- [`src/backends/drm/drm_backend.cpp`](https://invent.kde.org/plasma/kwin/-/blob/master/src/backends/drm/drm_backend.cpp)
  — opening the explicit DRM devices.

`selectRenderDevice()` starts with the paths in `KWIN_DRM_DEVICES`:

```cpp
const auto s_drmDevicesEnv = splitPathList(qgetenv("KWIN_DRM_DEVICES"), ':');

for (const QByteArray &path : s_drmDevicesEnv) {
    // stat(path), find the compatible render device, return it
}
```

So **the first valid path is the primary render GPU**. Only when the variable
is empty does KWin fall back to its output-count heuristic, which prefers the
device with the most internal outputs — the integrated GPU on a laptop.

KWin 6.6 also has a newer `KWIN_RENDER_NODES` variable, used by `GpuManager`
to list render nodes directly. It is not required here: `KWIN_DRM_DEVICES`
already selects the render device through `GpuManager::compatibleRenderDevice()`,
and it is the stable interface across KWin 6.x. The wrapper unsets
`KWIN_RENDER_NODES` so a stale value cannot bypass the explicit DRM ordering.
If you are debugging a future KWin version, inspect both variables.

## Why the frame rate becomes exactly half

A compositor presents one frame per vblank in the ideal case. If the
cross-GPU copy does not fit inside one refresh interval, KWin's frame scheduler
waits for the next vblank. On the test machine at 2560×1080@75 Hz:

- one vblank = 13.333 ms;
- the Intel→NVIDIA copy made a frame take between one and two vblanks;
- KWin consistently scheduled **two** vblanks per frame;
- result: 26.667 ms per frame = **37.5 fps**, with a very regular cadence.

The tell-tale sign is a frame rate that is an exact integer fraction of the
panel refresh (75/2, 75/3) at one resolution but fine at smaller sizes. That is
why window-area-dependent stutter is a routing problem, not a slow app.

## The ordering algorithm

`scripts/kwin-gpu-router` reads `/sys/class/drm/cardN/`:

1. Collect every real DRM card (skip `simple-framebuffer`/`simpledrm`).
2. For each card, inspect `cardN-*/status` and classify connectors:
   - internal: `eDP-*`, `LVDS-*`, `DSI-*`, `DPI-*`;
   - external: everything else that is connected.
3. Choose the first entry:
   - a GPU with a connected external output (most external outputs wins; ties
     go to the lowest card);
   - otherwise a GPU with a connected internal panel;
   - otherwise the boot VGA device;
   - otherwise the first card.
4. Build `KWIN_DRM_DEVICES` as that card first, then all remaining cards.
5. `exec kwin_wayland_wrapper "$@"` so KWin inherits the variable.

All paths are `/dev/dri/cardN`. PCI by-path names are deliberately avoided:
`KWIN_DRM_DEVICES` is colon-separated, and `pci-0000:01:00.0-card` contains
colons. Card numbers can change between boots, so the script resolves them from
sysfs every time instead of hard-coding them.

## Power and the dual-panel trade-off

With two GPUs and two panels, only one panel can be GPU-native:

| Use case | Router choice | Native | Cross-GPU |
| --- | --- | --- | --- |
| Docked, external only | external GPU | HDMI | — |
| Undocked, internal only | internal GPU | eDP | — |
| Both at once | external GPU | HDMI | internal eDP |

The last row is a hardware limit: the panels are physically wired to different
GPUs. The router prioritises the external display because that is the common
“docked” case and the original stutter report. If you mostly use the internal
panel while docked, start the session with HDMI disconnected and plug it in
afterwards (the reverse trade-off then applies), or change the order manually.

While docked, the dGPU does the rendering, which can cost a few watts compared
to the iGPU. While undocked, the iGPU is primary and the dGPU can stay idle.

## What the router does not do

- It does not change resolution, refresh rate, VRR, HDR, or color settings.
- It does not touch `/etc`, the kernel command line, or the NVIDIA driver.
- It does not force applications onto a GPU. Wayland clients follow the
  compositor's GPU; Chrome was verified to switch automatically.
- It does not restart KWin. A compositor restart logs the session out on
  Wayland, so the installer asks you to log out and back in instead.

## Debugging the decision

```bash
# What would the router choose right now?
scripts/kwin-gpu-router --print-selection

# What is KWin actually using?
qdbus6 org.kde.KWin /KWin supportInformation | grep 'OpenGL renderer'

# Is the drop-in loaded?
systemctl --user show plasma-kwin_wayland.service -p DropInPaths -p ExecStart

# What did the wrapper log?
journalctl --user -u plasma-kwin_wayland.service | grep kwin-gpu-router
```

For a fake sysfs tree (used by the test suite):

```bash
KWIN_DRM_SYSFS=/tmp/fake-drm scripts/kwin-gpu-router --print-selection
```
