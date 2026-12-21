# proc-tool

Ultra-lightweight zero-libc static Zig utility for Linux `/proc` process readiness checks,
socket listener ownership inspection, managed fancyss port cleanup, graceful process stop,
and fast free-port allocation (compatible with Linux 2.6.36+).

## Subcommands

- `proc-tool inodes --proto <tcp|udp|any|tcp4|tcp6|udp4|udp6> --ports <p1,p2|...> [--bind any|local4]`
- `proc-tool slot-scan [--owner PID START_TICKS /absolute/path/to/executable]`
- `proc-tool owners --proto <...> --ports <...> [--pids all|<p1,p2>] [--bind any|local4]`
- `proc-tool named-listener --proto <...> --ports <...> --bins <b1,b2,...> [--bind any|local4]`
- `proc-tool wait [--bin <name>] [--pid <pid>] [--pidfile <path>] [--match <substr>] [--port <ports>] [--proto <proto>] [--timeout-ms <ms>] [--report-conflicts]`
- `proc-tool stop --bin <name> [--timeout-ms <ms>] [--force-after-ms <ms>]`
- `proc-tool cleanup-ports --ports <p1,p2,...> [--skip-xray]`
- `proc-tool avail-ports --count <N> [--min 12000] [--max 31999] [--exclude-file <path>]...`

## Read-only shunt listener inventory

`slot-scan` reads all four TCP/UDP tables and joins socket inodes to process FDs. It observes 3341–3399 and the service ports 53, 3333–3335, 7913–7933, 10085 and 23456. The JSON contains `rows` by family and protocol, `draining` for non-listening sockets in the dedicated range, and `ownerStatus`. Socket inode, executable device/inode and start ticks are strings to preserve precision. `START_TICKS` is field 22 of the launch-time `/proc/PID/stat` record.

Only an unshared socket with a matching PID, start time and executable device/inode has `owned=true`. Treat every other listener as occupied, including missing owner data and IPv6 wildcards. A wildcard alone does not prove IPv4 readiness. Treat a failed scan, unavailable table or overflow as an incomplete inventory and stop the commit. Recheck at publication. This command neither sends signals nor changes sockets.
