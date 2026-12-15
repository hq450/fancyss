# timeout-zig binaries

Source project:
- [Local source tree](../../tool/timeout-zig)

Purpose:
- Ultra-lightweight, zero-libc pure-Zig GNU-compatible `timeout` utility bundled in all fancyss `lite` and `full` packages across all 7 platforms.
- Replaces BusyBox 1.25.1 `timeout` incompatibilities (`-t` legacy syntax / exit `143` instead of `124`) and slow shell `sleep + kill + wait` fallbacks.
- Supports fractional durations (`0.2`, `1.5s`, `m/h/d`), `-s/--signal`, `-k/--kill-after`, `--foreground`, `--preserve-status`, BusyBox `-t` compat, clean process-group teardown (`setpgid` + `kill(-pid)`), and race-free self-pipe wake-up.

Packaging note:
- Built via `bash tool/timeout-zig/scripts/build-release.sh`.
- Stripped static binaries (~9–11 KB) with **no UPX** on any architecture.
- Verified with `SHA256SUMS-v<version>`.
