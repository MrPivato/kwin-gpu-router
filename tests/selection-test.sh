#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
export LC_ALL=C

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
ROUTER="$ROOT/scripts/kwin-gpu-router"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail=0

make_card() { # root card vendor boot_vga [driver]
    local root="$1" card="$2" vendor="$3" boot="$4" driver="${5:-}"
    mkdir -p "$root/$card/device"
    printf '%s\n' "$vendor" > "$root/$card/device/vendor"
    printf '%s\n' "$boot" > "$root/$card/device/boot_vga"
    if [ -n "$driver" ]; then
        mkdir -p "$TMP/drivers/$driver"
        ln -s "$TMP/drivers/$driver" "$root/$card/device/driver"
    fi
}

make_conn() { # root card connector status
    local root="$1" card="$2" connector="$3" status="$4"
    mkdir -p "$root/$card-$connector"
    printf '%s\n' "$status" > "$root/$card-$connector/status"
}

selection() { # root
    KWIN_DRM_SYSFS="$1" "$ROUTER" --print-selection |
        sed -n 's/^KWIN_DRM_DEVICES=//p'
}

check() { # name expected root
    local name="$1" expected="$2" root="$3" actual
    actual=$(selection "$root")
    if [ "$actual" = "$expected" ]; then
        printf 'PASS  %s\n' "$name"
    else
        printf 'FAIL  %s\n      expected: %s\n      actual:   %s\n' \
            "$name" "$expected" "${actual:-<empty>}"
        fail=1
    fi
}

# 1. Docked: NVIDIA HDMI connected, Intel eDP connected -> NVIDIA first.
s="$TMP/1"; make_card "$s" card0 0x10de 0
make_card "$s" card1 0x8086 1
make_conn "$s" card0 HDMI-A-1 connected
make_conn "$s" card0 eDP-2 disconnected
make_conn "$s" card1 eDP-1 connected
check "docked prefers external NVIDIA" "/dev/dri/card0:/dev/dri/card1" "$s"

# 2. Undocked: HDMI disconnected, Intel eDP connected -> Intel first.
s="$TMP/2"; make_card "$s" card0 0x10de 0
make_card "$s" card1 0x8086 1
make_conn "$s" card0 HDMI-A-1 disconnected
make_conn "$s" card1 eDP-1 connected
check "undocked prefers internal Intel" "/dev/dri/card1:/dev/dri/card0" "$s"

# 3. Only NVIDIA.
s="$TMP/3"; make_card "$s" card0 0x10de 0
make_conn "$s" card0 HDMI-A-1 connected
check "single NVIDIA" "/dev/dri/card0" "$s"

# 4. Only Intel.
s="$TMP/4"; make_card "$s" card1 0x8086 1
make_conn "$s" card1 eDP-1 connected
check "single Intel" "/dev/dri/card1" "$s"

# 5. Two external outputs, one per GPU -> tie goes to the lowest card.
s="$TMP/5"; make_card "$s" card0 0x10de 0
make_card "$s" card1 0x8086 1
make_conn "$s" card0 HDMI-A-1 connected
make_conn "$s" card1 DP-1 connected
check "external tie prefers lowest card" "/dev/dri/card0:/dev/dri/card1" "$s"

# 6. simpledrm card is ignored.
s="$TMP/6"; make_card "$s" card0 0x8086 1 "simple-framebuffer"
make_conn "$s" card0 Unknown-1 connected
make_card "$s" card1 0x8086 1
make_conn "$s" card1 eDP-1 connected
check "simpledrm ignored" "/dev/dri/card1" "$s"

# 7. No connected displays -> boot VGA wins.
s="$TMP/7"; make_card "$s" card0 0x10de 0
make_card "$s" card1 0x8086 1
make_conn "$s" card0 HDMI-A-1 disconnected
make_conn "$s" card1 eDP-1 disconnected
check "no displays falls back to boot VGA" "/dev/dri/card1:/dev/dri/card0" "$s"

exit "$fail"
