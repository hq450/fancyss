# dnsclient-zig

Zero-libc, static, stripped DNS query CLI written in pure Zig for `fancyss` routers (installed as `/koolshare/bin/dnsclient`).

## Usage

```sh
dnsclient [-p <port>] [-t <timeout>] [-i <max-retries>] [-4|-6|-46|-64] [-q|--ip-only] [--all] [-ns|-mx] @<server> <name>
```

- `-p <port>`: DNS server UDP port (default `53`)
- `-t <timeout>`: timeout per attempt in seconds (default `5`, supports decimals e.g. `0.5`)
- `-i <max-retries>`: max retries after timeout (default `3`, `0` = single attempt)
- `-4`: query `A` record only (default)
- `-6`: query `AAAA` record only
- `-46`: prefer `A`, fallback to `AAAA`
- `-64`: prefer `AAAA`, fallback to `A`
- `-q`, `--ip-only`: print pure IP only (always enabled, kept for compatibility)
- `--all`: print all unique matching IPs (one per line)
- `-ns`, `-mx`: query `NS` or `MX` records
- `-V`, `--version`: print version
- `@<server>`: IPv4 or IPv6 server address (supports `@[::1]`)

## Build

```sh
bash scripts/build-release.sh
```
