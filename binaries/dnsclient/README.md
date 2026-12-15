# dnsclient (dnsclient-zig)

Zero-libc, static, stripped DNS query CLI built from `tool/dnsclient-zig` (Zig `ReleaseSmall`, no UPX).

| fancyss platform | artifact |
| --- | --- |
| `mtk`, `hnd_v8`, `ipq64` | `dnsclient-v0.1.0-linux-aarch64` |
| `hnd` | `dnsclient-v0.1.0-linux-armv7hf` |
| `ipq32`, `qca` | `dnsclient-v0.1.0-linux-armv7a` |
| `arm` | `dnsclient-v0.1.0-linux-armv5te` |
| host / tests | `dnsclient-v0.1.0-linux-x86_64` |

Installed binary name in router packages remains `/koolshare/bin/dnsclient`.
Legacy C source and pre-Zig binaries are archived under `dnsclient_source/` and `v20260117-325f3f2/`.
