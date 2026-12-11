#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
export LC_ALL=C

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/plasma-kwin_wayland.service.d"
DROPIN="$CONF_DIR/10-gpu-router.conf"
WRAPPER="$BIN_DIR/kwin-gpu-router"
TEMPLATE="$ROOT/systemd/10-gpu-router.conf.in"
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: scripts/install.sh [--dry-run] [--help]

Installs the user-level KWin GPU router:
  ~/.local/bin/kwin-gpu-router
  ~/.config/systemd/user/plasma-kwin_wayland.service.d/10-gpu-router.conf

No root privileges are required. The compositor is not restarted: log out and
back in to apply the change. Use scripts/uninstall.sh --yes to undo it.
EOF
}

for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'unknown argument: %s\n\n' "$arg" >&2; usage >&2; exit 2 ;;
    esac
done

say() { printf '%s\n' "$*"; }
run() {
    if [ "$DRY_RUN" = 1 ]; then
        printf '  + %s\n' "$*"
    else
        "$@"
    fi
}
warn() { printf 'warning: %s\n' "$*" >&2; }

[ "$(uname -s)" = "Linux" ] || { printf 'error: Linux only\n' >&2; exit 1; }
command -v systemctl >/dev/null 2>&1 || { printf 'error: systemctl not found\n' >&2; exit 1; }
[ -e "$TEMPLATE" ] || { printf 'error: missing %s\n' "$TEMPLATE" >&2; exit 1; }

if [ "${XDG_SESSION_TYPE:-}" != "wayland" ]; then
    warn "XDG_SESSION_TYPE is '${XDG_SESSION_TYPE:-unset}', not wayland; install anyway."
fi
case "${XDG_CURRENT_DESKTOP:-}" in
    *KDE*|*Plasma*|*plasma*) ;;
    *) warn "XDG_CURRENT_DESKTOP is '${XDG_CURRENT_DESKTOP:-unset}', not KDE; install anyway." ;;
esac
if ! systemctl --user cat plasma-kwin_wayland.service >/dev/null 2>&1; then
    warn "plasma-kwin_wayland.service not found; this is meant for KDE Plasma 6 Wayland."
fi
if ! command -v kwin_wayland_wrapper >/dev/null 2>&1; then
    warn "kwin_wayland_wrapper not found; install the KWin Wayland package first."
fi

card_count=$(find /sys/class/drm -maxdepth 1 -type l -name 'card[0-9]' 2>/dev/null | wc -l | tr -d ' ')
if [ "$card_count" -lt 2 ]; then
    warn "found $card_count DRM card(s); the router is only useful on hybrid GPU systems."
fi

say "repo:      $ROOT"
say "wrapper:   $WRAPPER"
say "drop-in:   $DROPIN"
say "mode:      $([ "$DRY_RUN" = 1 ] && echo dry-run || echo install)"
say

run install -Dm755 "$ROOT/scripts/kwin-gpu-router" "$WRAPPER"
run mkdir -p "$CONF_DIR"

if [ -e "$DROPIN" ] && [ "$DRY_RUN" = 0 ]; then
    backup="$DROPIN.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$DROPIN" "$backup"
    say "backed up existing drop-in to $backup"
fi

if [ "$DRY_RUN" = 1 ]; then
    say "  + write $DROPIN (ExecStart=$WRAPPER --drm --xwayland)"
else
    sed "s#@EXEC@#$WRAPPER#g" "$TEMPLATE" > "$DROPIN"
fi
run systemctl --user daemon-reload

say
say "current decision:"
if [ "$DRY_RUN" = 1 ]; then
    "$ROOT/scripts/kwin-gpu-router" --print-selection
else
    "$WRAPPER" --print-selection
fi

say
say "Installed. Now log out and back in (do not use recovery mode)."
say "Then verify with: $ROOT/scripts/verify.sh"
say "Undo with:        $ROOT/scripts/uninstall.sh --yes"
