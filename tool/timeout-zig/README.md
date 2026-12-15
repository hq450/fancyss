# timeout-zig

Ultra-lightweight, zero-libc pure-Zig GNU-compatible `timeout` utility for fancyss routers (Linux 2.6.36 – 6.x).

## Features

- **Zero libc, zero UPX**: pure Zig direct Linux syscalls (`link_libc = false`, `single_threaded = true`, stripped), ~10–15 KB per binary across all architectures.
- **GNU coreutils semantics**:
  - `timeout-zig [OPTION] DURATION COMMAND [ARG]...`
  - Decimal durations and suffixes (`s`, `m`, `h`, `d`), `0` disables timeout.
  - `-s/--signal`, `-k/--kill-after`, `--foreground`, `--preserve-status`, plus `-t` BusyBox compatibility.
  - Standard exit codes: `124` (timed out), `137` (killed by `-k` SIGKILL), `125` (invalid option / internal error), `126` (cannot invoke), `127` (command not found).
- **Clean process-group teardown & instant wake-up**:
  - Isolates children via `setpgid` and kills the entire process group on timeout so background grandchildren do not leak.
  - Uses a non-blocking `pipe2` self-pipe + `poll` for race-free, sub-millisecond exit detection with zero polling overhead.

## Build

```bash
zig build test
bash ./scripts/build-release.sh
```
