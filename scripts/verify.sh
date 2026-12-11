#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
export LC_ALL=C

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
PROBE="$ROOT/probe/fpsprobe"
FRAMES=500
SIZE=""

usage() {
    cat <<'EOF'
Usage: scripts/verify.sh [--size WxH] [--frames N] [--quick] [--help]

Builds and runs the wp_presentation frame-pacing probe against the first
enabled output, then checks that it hits the panel refresh rate with <= 1%
late frames. The probe opens a window for a few seconds.

  --size WxH   override auto-detected output size
  --frames N   frames to present (default 500)
  --quick      shorthand for --frames 200
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --size)
            [ "$#" -ge 2 ] || { printf 'error: --size needs WxH\n' >&2; exit 2; }
            SIZE=$2; shift 2 ;;
        --frames)
            [ "$#" -ge 2 ] || { printf 'error: --frames needs a number\n' >&2; exit 2; }
            FRAMES=$2; shift 2 ;;
        --quick) FRAMES=200; shift ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'unknown argument: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done

if [ -z "${WAYLAND_DISPLAY:-}" ]; then
    printf 'error: WAYLAND_DISPLAY is unset; run this inside a Wayland session.\n' >&2
    exit 1
fi

for tool in cc pkg-config wayland-scanner; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        printf 'error: missing build tool: %s\n' "$tool" >&2
        printf 'Debian/Ubuntu: sudo apt install build-essential pkg-config libwayland-dev wayland-protocols\n' >&2
        printf 'Fedora:        sudo dnf install gcc pkgconf-pkg-config wayland-devel wayland-protocols-devel\n' >&2
        printf 'Arch:          sudo pacman -S base-devel pkgconf wayland wayland-protocols\n' >&2
        exit 1
    fi
done
if ! pkg-config --exists wayland-client; then
    printf 'error: wayland-client development files not found (libwayland-dev).\n' >&2
    exit 1
fi

if [ ! -x "$PROBE" ]; then
    printf 'building fpsprobe...\n'
    make -C "$ROOT/probe"
fi

detect_geometry() {
    command -v kscreen-doctor >/dev/null 2>&1 || return 1
    kscreen-doctor -o 2>/dev/null |
        sed -e 's/\x1b\[[0-9;]*[a-zA-Z]//g' |
        awk '
            /^Output:/ {
                if (on && geom != "") { print geom; found=1; exit }
                on = 0; geom = ""
            }
            /^[[:space:]]*enabled[[:space:]]*$/ { on = 1 }
            /Geometry:/ {
                for (i = 1; i <= NF; i++)
                    if ($i ~ /^[0-9]+x[0-9]+$/) { geom = $i; break }
            }
            END { if (!found && on && geom != "") print geom }
        '
}

if [ -n "$SIZE" ]; then
    geometry=$SIZE
else
    geometry=$(detect_geometry || true)
fi
if [ -z "$geometry" ]; then
    printf 'error: could not detect the active output size; pass --size WxH.\n' >&2
    exit 1
fi
case "$geometry" in
    [0-9]*x[0-9]*) ;;
    *) printf 'error: invalid size: %s\n' "$geometry" >&2; exit 1 ;;
esac

W=${geometry%x*}
H=${geometry#*x}

# The dGPU can be in a low power state after idle. A short warm-up avoids
# reporting its P8 -> P0 ramp as a compositor failure.
printf 'warming up the GPU...\n'
set +e
"$PROBE" "$W" "$H" 120 0 >/dev/null 2>&1
set -e

printf 'running fpsprobe %sx%s for %s frames (a small window will appear)...\n\n' \
    "$W" "$H" "$FRAMES"

set +e
out=$("$PROBE" "$W" "$H" "$FRAMES" 0 2>&1)
status=$?
set -e
printf '%s\n' "$out"
if [ "$status" -ne 0 ]; then
    printf '\nerror: fpsprobe exited with status %s\n' "$status" >&2
    exit 1
fi

refresh=$(printf '%s\n' "$out" | sed -n 's/^refresh_reported=\([0-9.]*\) Hz.*/\1/p' | head -1)
fps=$(printf '%s\n' "$out" | sed -n 's/^duration=.*effective_fps=\([0-9.]*\).*/\1/p' | head -1)
late=$(printf '%s\n' "$out" | sed -n 's/^late>1.5x=[0-9]* (\([0-9.]*\)%).*/\1/p' | head -1)

if [ -z "$refresh" ] || [ -z "$fps" ] || [ -z "$late" ]; then
    printf '\nerror: could not parse probe output.\n' >&2
    exit 1
fi

if awk -v f="$fps" -v r="$refresh" -v l="$late" \
    'BEGIN { exit !(r > 0 && f >= r * 0.98 && l <= 1.0) }'; then
    printf '\nPASS: %.2f fps of %.2f Hz, %.2f%% late frames at %s.\n' \
        "$fps" "$refresh" "$late" "$geometry"
    exit 0
fi

printf '\nFAIL: %.2f fps of %.2f Hz, %.2f%% late frames at %s.\n' \
    "$fps" "$refresh" "$late" "$geometry" >&2
printf 'Check scripts/diagnose.sh and docs/troubleshooting.md.\n' >&2
exit 1
