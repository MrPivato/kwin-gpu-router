#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
export LC_ALL=C

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
NO_COLOR_MODE=0
for arg in "$@"; do
    case "$arg" in
        --no-color) NO_COLOR_MODE=1 ;;
        -h|--help)
            cat <<'EOF'
Usage: scripts/diagnose.sh [--no-color]

Collects the display/GPU state and says whether KWin is rendering on the GPU
that owns the active external output. Paste the output into a bug report.
EOF
            exit 0
            ;;
        *) printf 'unknown argument: %s\n' "$arg" >&2; exit 2 ;;
    esac
done

if [ -t 1 ] && [ "$NO_COLOR_MODE" = 0 ] && [ -z "${NO_COLOR:-}" ]; then
    red=$'\033[31m'; green=$'\033[32m'; yellow=$'\033[33m'
    bold=$'\033[1m'; reset=$'\033[0m'
else
    red=""; green=""; yellow=""; bold=""; reset=""
fi

section() { printf '\n%s== %s ==%s\n' "$bold" "$1" "$reset"; }
kv() { printf '%-22s %s\n' "$1" "$2"; }

vendor_name() {
    case "$1" in
        0x10de) printf 'NVIDIA' ;;
        0x8086) printf 'Intel' ;;
        0x1002) printf 'AMD' ;;
        0x1af4) printf 'virtio' ;;
        0x15ad) printf 'VMware' ;;
        *) printf '%s' "$1" ;;
    esac
}

is_internal_connector() {
    case "$1" in
        *-eDP-*|*-eDP|*-LVDS-*|*-DSI-*|*-DPI-*) return 0 ;;
        *) return 1 ;;
    esac
}

section "Session"
kv "kernel" "$(uname -r)"
kv "distro" "$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release 2>/dev/null | tr -d '"')"
kv "session type" "${XDG_SESSION_TYPE:-unknown}"
kv "desktop" "${XDG_CURRENT_DESKTOP:-unknown}"
kv "WAYLAND_DISPLAY" "${WAYLAND_DISPLAY:-unset}"
kv "KWIN_DRM_DEVICES" "${KWIN_DRM_DEVICES:-unset}"

section "GPUs and DRM cards"
declare -A card_name=()
declare -a card_order=()

for d in /sys/class/drm/card[0-9]; do
    [ -e "$d/device/vendor" ] || continue
    card=$(basename "$d")
    vendor=$(cat "$d/device/vendor" 2>/dev/null || echo "?")
    driver=""
    if [ -e "$d/device/driver" ]; then
        resolved=$(readlink -f "$d/device/driver" 2>/dev/null || true)
        [ -n "$resolved" ] && driver=$(basename "$resolved")
    fi
    boot=$(cat "$d/device/boot_vga" 2>/dev/null || echo "?")
    card_order+=("$card")
    card_name["$card"]=$(vendor_name "$vendor")
    printf '%-10s %-14s driver=%-16s boot_vga=%s\n' \
        "$card" "$(vendor_name "$vendor")" "${driver:-unknown}" "$boot"
done

if [ "${#card_order[@]}" -eq 0 ]; then
    printf '%sNo DRM cards found.%s\n' "$red" "$reset"
fi

# Connectors and which GPU owns a connected external/internal output.
external_card=""
internal_card=""
for card in "${card_order[@]}"; do
    printf '\n%s connectors:\n' "$card"
    for status_file in /sys/class/drm/"$card"-*/status; do
        [ -e "$status_file" ] || continue
        status=$(cat "$status_file" 2>/dev/null || echo "?")
        connector=$(basename "$(dirname "$status_file")")
        connector=${connector#"$card"-}
        printf '  %-16s %s\n' "$connector" "$status"
        [ "$status" = "connected" ] || continue
        if is_internal_connector "$connector"; then
            [ -n "$internal_card" ] || internal_card=$card
        else
            [ -n "$external_card" ] || external_card=$card
        fi
    done
done

section "KWin"
qdbus_bin=""
if command -v qdbus6 >/dev/null 2>&1; then
    qdbus_bin=qdbus6
elif command -v qdbus >/dev/null 2>&1; then
    qdbus_bin=qdbus
fi
support=""
if [ -n "$qdbus_bin" ]; then
    support=$("$qdbus_bin" org.kde.KWin /KWin supportInformation 2>/dev/null || true)
fi
if [ -z "$support" ]; then
    printf '%sCould not query org.kde.KWin. Is KWin running in this session?%s\n' "$yellow" "$reset"
else
    renderer=$(printf '%s\n' "$support" | sed -n 's/^OpenGL renderer string: //p' | head -1)
    kwin_version=$(printf '%s\n' "$support" | sed -n 's/^KWin version: //p' | head -1)
    screens=$(printf '%s\n' "$support" | sed -n 's/^Number of Screens: //p' | head -1)
    kv "KWin version" "${kwin_version:-unknown}"
    kv "screens" "${screens:-unknown}"
    kv "OpenGL renderer" "${renderer:-unknown}"
    printf '%s\n' "$support" | awk '
        /^Name: / {
            show = ($0 ~ /^Name: (eDP|HDMI|DP|LVDS|DSI|DVI|VGA)/)
            if (show) print "  output: " substr($0, 7)
            next
        }
        /^Enabled: / { if (show) print "    enabled: " substr($0, 10) }
    ' | head -20
fi

section "Router decision"
if [ -x "$ROOT/scripts/kwin-gpu-router" ]; then
    "$ROOT/scripts/kwin-gpu-router" --print-selection
else
    printf 'scripts/kwin-gpu-router not found\n'
fi

section "Verdict"
if [ -z "${renderer:-}" ]; then
    printf '%sCould not determine the KWin renderer.%s Is KWin running in this session?\n' "$yellow" "$reset"
    exit 0
fi
renderer_lc=$(printf '%s' "${renderer:-}" | tr '[:upper:]' '[:lower:]')
case "$renderer_lc" in
    *llvmpipe*|*softpipe*|*swrast*|*software*)
        printf '%sSoftware rendering detected.%s Check Mesa/EGL and driver installation first.\n' "$yellow" "$reset"
        exit 0
        ;;
esac

if [ "${XDG_SESSION_TYPE:-}" != "wayland" ]; then
    printf '%sNot applicable: this is not a Wayland session.%s\n' "$yellow" "$reset"
    exit 0
fi
if [ "${#card_order[@]}" -lt 2 ]; then
    printf '%sSingle-GPU system: the router is not needed.%s\n' "$green" "$reset"
    exit 0
fi
if [ -z "$external_card" ]; then
    printf '%sNo connected external display.%s The router will prefer the internal panel%s at next login.\n' \
        "$green" "$reset" "${internal_card:+ ($internal_card)}"
    exit 0
fi

external_name=${card_name[$external_card]}
renderer_name=""
case "$renderer_lc" in
    *nvidia*) renderer_name=NVIDIA ;;
    *intel*) renderer_name=Intel ;;
    *amd*|*radeon*) renderer_name=AMD ;;
esac

if [ "$renderer_name" = "$external_name" ]; then
    printf '%sOK%s  KWin renders on %s, which owns the external output (%s).\n' \
        "$green" "$reset" "$external_name" "$external_card"
    printf 'If the image still stutters, run scripts/verify.sh to measure frame pacing.\n'
else
    printf '%sLIKELY AFFECTED%s\n' "$red" "$reset"
    printf '  KWin renderer : %s\n' "${renderer:-unknown}"
    printf '  external output owned by: %s (%s)\n' "$external_name" "$external_card"
    printf '  Every frame is copied across GPUs for scanout.\n\n'
    printf 'Next step: ./scripts/install.sh, then log out and back in.\n'
fi
