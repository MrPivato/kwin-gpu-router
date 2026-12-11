# Contributing

Thanks for taking the time to improve `kwin-gpu-router`. Hardware reports are
just as valuable as code: the tool only gets better when it is tested on more
hybrid-GPU combinations.

## Ways to contribute

- **Report a result.** Run `scripts/diagnose.sh` and `scripts/verify.sh` and
  open an issue with the output. Please include your distro, Plasma/KWin
  version, GPU pair, and whether the external port is HDMI, DisplayPort or
  USB-C.
- **Test a fix.** Try the latest `main` and report whether it changes the
  renderer in `qdbus6 org.kde.KWin /KWin supportInformation`.
- **Improve docs.** Troubleshooting entries for new laptops and drivers are
  very welcome.
- **Send code.** Small, focused pull requests are easiest to review.

## Development setup

The router is POSIX shell; the helpers are Bash; the probe is C.

```bash
git clone https://github.com/MrPivato/kwin-gpu-router.git
cd kwin-gpu-router
make probe          # build the frame-pacing probe
make test           # GPU-selection tests (no display needed)
make lint           # shellcheck + markdownlint
```

Dependencies for the probe on Debian/Ubuntu:

```bash
sudo apt install build-essential pkg-config libwayland-dev wayland-protocols
```

Fedora: `gcc pkgconf-pkg-config wayland-devel wayland-protocols-devel`.
Arch: `base-devel pkgconf wayland wayland-protocols`.

## Code style

- Keep `scripts/kwin-gpu-router` POSIX `sh` so it works on minimal systems.
- Use `set -euo pipefail` and quote variables in Bash scripts.
- Run `shellcheck scripts/*.sh tests/*.sh scripts/kwin-gpu-router` before a PR.
- Keep Markdown lines readable; long tables and badges are fine.
- Add a `SPDX-License-Identifier: MIT` header to new source files.
- Do not hard-code card numbers, PCI addresses or user names. Resolve DRM
  devices from `/sys/class/drm` at runtime.

## Testing changes to the compositor

This project edits a systemd user drop-in for KWin. A bad change can leave you
without a desktop. Before testing:

1. Keep a TTY available (`Ctrl+Alt+F3`).
2. Know the escape hatch: `scripts/uninstall.sh --yes`, then reboot.
3. Use `--dry-run` on the installer first.
4. Test on a machine you can recover, not a remote production desktop.

## Commit messages

Use the imperative mood and a short subject (50 characters or so). Explain the
*why* in the body. Example:

```text
fix: ignore simple-framebuffer cards

simpledrm exposes a synthetic connected connector and can win the
internal-display tie-break on recovery boots.
```

## Pull request checklist

- [ ] `make test` passes.
- [ ] `make lint` passes (or the failures are unrelated to this change).
- [ ] New behavior is documented in `README.md` or `docs/`.
- [ ] No personal data, hostnames, serial numbers or credentials are included.
- [ ] The PR explains the hardware/software it was tested on.
- [ ] By contributing, you agree that your contribution is licensed under MIT.

By participating, you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
