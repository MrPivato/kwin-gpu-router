# Security Policy

## Supported versions

Only the `main` branch is supported. The project is a set of user-level scripts
and a small diagnostic client; it does not run a daemon, open a network port,
or require root.

## What the installer changes

`scripts/install.sh` writes exactly two user-owned files:

- `~/.local/bin/kwin-gpu-router`
- `~/.config/systemd/user/plasma-kwin_wayland.service.d/10-gpu-router.conf`

It backs up an existing drop-in before overwriting it and never edits files
under `/etc`. `scripts/uninstall.sh --yes` removes those two files.

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use GitHub's private
vulnerability reporting:

1. Open the repository on GitHub.
2. Go to **Security** -> **Report a vulnerability**.
3. Include a description, reproduction steps, and the affected commit/version.

You can expect an initial response within 7 days. If the report is accepted,
a fix and advisory will be published; credit is given unless you prefer to stay
anonymous.

## Scope notes

- The router only reads `/sys/class/drm`, the environment, and systemd unit
  metadata. It does not parse untrusted network input.
- The probe reads Wayland protocol events and writes a local `last.csv`.
- A malicious local user who can already write to your `~/.config/systemd/user`
  can run code as you; this project does not change that boundary.
