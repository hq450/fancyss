# proc-tool

Ultra-lightweight zero-libc static Zig utility for Linux `/proc` process readiness checks,
socket listener ownership inspection, managed fancyss port cleanup, graceful process stop,
and fast free-port allocation (compatible with Linux 2.6.36+).

## Subcommands

- `proc-tool inodes --proto <tcp|udp|any|tcp4|tcp6|udp4|udp6> --ports <p1,p2|...> [--bind any|local4]`
- `proc-tool owners --proto <...> --ports <...> [--pids all|<p1,p2>] [--bind any|local4]`
- `proc-tool named-listener --proto <...> --ports <...> --bins <b1,b2,...> [--bind any|local4]`
- `proc-tool wait [--bin <name>] [--pid <pid>] [--pidfile <path>] [--match <substr>] [--port <ports>] [--proto <proto>] [--timeout-ms <ms>] [--report-conflicts]`
- `proc-tool stop --bin <name> [--timeout-ms <ms>] [--force-after-ms <ms>]`
- `proc-tool cleanup-ports --ports <p1,p2,...> [--skip-xray]`
- `proc-tool avail-ports --count <N> [--min 12000] [--max 31999] [--exclude-file <path>]...`
