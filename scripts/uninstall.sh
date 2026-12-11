#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
export LC_ALL=C

BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/plasma-kwin_wayland.service.d"
WRAPPER="$BIN_DIR/kwin-gpu-router"
DROPIN="$CONF_DIR/10-gpu-router.conf"

usage() {
    cat <<'EOF'
Usage: scripts/uninstall.sh --yes

Removes the user-level KWin GPU router and its systemd drop-in. Log out and
back in afterwards. Without --yes nothing is changed.
EOF
}

if [ "${1:-}" != "--yes" ]; then
    usage
    printf '\nRefusing to remove files without --yes.\n' >&2
    exit 1
fi

if [ -e "$WRAPPER" ]; then
    rm -f "$WRAPPER"
    printf 'removed %s\n' "$WRAPPER"
fi
if [ -e "$DROPIN" ]; then
    rm -f "$DROPIN"
    printf 'removed %s\n' "$DROPIN"
fi
rmdir "$CONF_DIR" 2>/dev/null || true
systemctl --user daemon-reload 2>/dev/null || true
printf '\nUninstalled. Log out and back in for KWin to use its default GPU again.\n'
