# Examples

Sanitized output from the test machine. No hostname, username, serial numbers
or personal paths are included.

| File | What it is |
| --- | --- |
| `before.txt` | The affected state: KWin on Intel, HDMI on NVIDIA. Exactly 37.50 fps at 2560×1080. |
| `after.txt` | `scripts/verify.sh` after the fix: 74.99 fps, 0 late frames. |
| `diagnose.txt` | `scripts/diagnose.sh --no-color` on the healthy (routed) state. |

The before/after pair uses the same probe and monitor. See
[`../docs/results.md`](../docs/results.md) for the full methodology and the
Chrome measurements.
