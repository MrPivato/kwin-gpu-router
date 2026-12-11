# Changelog

All notable changes to this project are documented here. The format is based
on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-10

### Added

- `kwin-gpu-router`: orders `KWIN_DRM_DEVICES` so KWin renders on the GPU that
  owns the connected external display, with the internal GPU as fallback.
- Vendor-agnostic selection for Intel, NVIDIA and AMD DRM cards.
- `fpsprobe`: a Wayland `wp_presentation` frame-pacing probe that reports
  effective FPS, interval distribution, missed vblanks and commit-to-photon
  latency.
- `scripts/diagnose.sh`: one-command state report and a likely-affected verdict.
- `scripts/verify.sh`: builds the probe, detects the active output size, and
  fails if the compositor misses more than 1% of frames.
- User-level installer, confirmation-guarded uninstaller, systemd drop-in
  template, selection tests and CI.
- Case study: Intel Iris Xe + NVIDIA RTX 3050 laptop, 2560x1080@75 Hz HDMI,
  37.50 -> 74.99 fps and 0 late frames after routing rendering to NVIDIA.
