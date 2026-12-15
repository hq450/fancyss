const std = @import("std");
const build_options = @import("build_options");
const mem = std.mem;
const posix = std.posix;
const linux = std.os.linux;

const version = build_options.version;

const QTYPE_A: u16 = 1;
const QTYPE_NS: u16 = 2;
const QTYPE_MX: u16 = 15;
const QTYPE_AAAA: u16 = 28;
const QCLASS_IN: u16 = 1;

const MAX_DOMAIN_LEN: usize = 253;
const MAX_PACKET_LEN: usize = 4096;
const MAX_RESULTS: usize = 64;
const MAX_JUMPS: usize = 64;

const ServerAddr = union(enum) {
    v4: [4]u8,
    v6: [16]u8,
};

const Config = struct {
    port: u16 = 53,
    timeout_ms: u64 = 5000,
    retries: u32 = 3,
    qtype_count: u8 = 1,
    qtypes: [2]u16 = .{ QTYPE_A, 0 },
    all: bool = false,
    server: []const u8 = "",
    domain: []const u8 = "",
};

const ResultList = struct {
    bufs: [MAX_RESULTS][256]u8 = undefined,
    lens: [MAX_RESULTS]u16 = [_]u16{0} ** MAX_RESULTS,
    count: usize = 0,

    fn addUnique(self: *ResultList, item: []const u8) void {
        if (item.len == 0 or item.len > 255 or self.count >= MAX_RESULTS) return;
        for (0..self.count) |i| {
            if (mem.eql(u8, self.bufs[i][0..self.lens[i]], item)) return;
        }
        @memcpy(self.bufs[self.count][0..item.len], item);
        self.lens[self.count] = @intCast(item.len);
        self.count += 1;
    }

    fn slice(self: *const ResultList, idx: usize) []const u8 {
        return self.bufs[idx][0..self.lens[idx]];
    }
};

fn writeAllFd(fd: posix.fd_t, msg: []const u8) void {
    var off: usize = 0;
    while (off < msg.len) {
        const rc = linux.write(fd, msg.ptr + off, msg.len - off);
        const signed: isize = @bitCast(rc);
        if (signed < 0) {
            if (-signed == @intFromEnum(linux.E.INTR)) continue;
            return;
        }
        if (rc == 0) return;
        off += rc;
    }
}

fn writeErr(msg: []const u8) void {
    writeAllFd(2, "ERROR ");
    writeAllFd(2, msg);
    writeAllFd(2, "\n");
}

fn printUsage(fd: posix.fd_t) void {
    writeAllFd(
        fd,
        "USAGE: dnsclient [-p <port>] [-t <timeout>] [-i <max-retries>] " ++
            "[-4|-6|-46|-64] [-q|--ip-only] [--all] [-ns|-mx] [-V|--version] @<server> <name>\n",
    );
}

fn monotonicMs() u64 {
    var ts: linux.timespec = undefined;
    const rc = linux.clock_gettime(linux.CLOCK.MONOTONIC, &ts);
    const signed: isize = @bitCast(rc);
    if (signed < 0) return 0;
    const sec: u64 = if (ts.sec > 0) @intCast(ts.sec) else 0;
    const nsec: u64 = if (ts.nsec > 0) @intCast(ts.nsec) else 0;
    return sec * 1000 + nsec / 1_000_000;
}

fn genTxId(salt: u32) u16 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(linux.CLOCK.MONOTONIC, &ts);
    const pid_rc = linux.getpid();
    const pid_u: u64 = @intCast(@as(u32, @bitCast(pid_rc)));
    const sec_u: u64 = @bitCast(@as(i64, ts.sec));
    const nsec_u: u64 = @bitCast(@as(i64, ts.nsec));
    const addr_u: u64 = @intFromPtr(&ts);
    var x: u64 = nsec_u ^ (sec_u *% 0x9E3779B97F4A7C15) ^ (pid_u << 16) ^ addr_u ^ (@as(u64, salt) *% 0xBF58476D1CE4E5B9);
    x ^= x >> 30;
    x *%= 0xBF58476D1CE4E5B9;
    x ^= x >> 27;
    const id: u16 = @truncate(x ^ (x >> 16));
    return if (id == 0) 1 else id;
}

fn parseTimeoutMs(raw: []const u8) ?u64 {
    if (raw.len == 0) return null;
    if (mem.indexOfScalar(u8, raw, '.')) |dot| {
        const sec_str = raw[0..dot];
        const frac_str = raw[dot + 1 ..];
        const sec: u64 = if (sec_str.len == 0) 0 else (std.fmt.parseUnsigned(u64, sec_str, 10) catch return null);
        var frac_ms: u64 = 0;
        var scale: u64 = 100;
        for (frac_str) |ch| {
            if (ch < '0' or ch > '9') return null;
            if (scale > 0) {
                frac_ms += @as(u64, ch - '0') * scale;
                scale /= 10;
            }
        }
        const total = sec * 1000 + frac_ms;
        return if (total == 0) 100 else total;
    }
    const sec = std.fmt.parseUnsigned(u64, raw, 10) catch return null;
    if (sec == 0) return 1000;
    return sec * 1000;
}

fn parseIpv4(raw: []const u8) ?[4]u8 {
    var out: [4]u8 = undefined;
    var part: usize = 0;
    var val: u16 = 0;
    var digits: usize = 0;
    for (raw) |ch| {
        if (ch == '.') {
            if (digits == 0 or part >= 3) return null;
            out[part] = @intCast(val);
            part += 1;
            val = 0;
            digits = 0;
        } else if (ch >= '0' and ch <= '9') {
            if (digits > 0 and val == 0) return null; // reject leading zero like 01
            val = val * 10 + (ch - '0');
            if (val > 255) return null;
            digits += 1;
        } else {
            return null;
        }
    }
    if (digits == 0 or part != 3) return null;
    out[3] = @intCast(val);
    return out;
}

fn parseHexGroup(s: []const u8) ?u16 {
    if (s.len == 0 or s.len > 4) return null;
    var v: u16 = 0;
    for (s) |ch| {
        const d: u16 = switch (ch) {
            '0'...'9' => ch - '0',
            'a'...'f' => ch - 'a' + 10,
            'A'...'F' => ch - 'A' + 10,
            else => return null,
        };
        v = (v << 4) | d;
    }
    return v;
}

fn parseIpv6(raw_in: []const u8) ?[16]u8 {
    var s = raw_in;
    if (s.len >= 2 and s[0] == '[' and s[s.len - 1] == ']') {
        s = s[1 .. s.len - 1];
    }
    if (s.len < 2) return null;

    var head: [8]u16 = [_]u16{0} ** 8;
    var head_len: usize = 0;
    var tail: [8]u16 = [_]u16{0} ** 8;
    var tail_len: usize = 0;
    var seen_compress = false;

    var i: usize = 0;
    if (s[0] == ':') {
        if (s.len < 2 or s[1] != ':') return null;
        seen_compress = true;
        i = 2;
    }

    while (i < s.len) {
        if (s[i] == ':') {
            if (seen_compress) return null;
            seen_compress = true;
            i += 1;
            continue;
        }
        const start = i;
        while (i < s.len and s[i] != ':') : (i += 1) {}
        const token = s[start..i];
        if (mem.indexOfScalar(u8, token, '.') != null) {
            // Trailing IPv4-mapped notation (only valid at end)
            if (i != s.len) return null;
            const v4 = parseIpv4(token) orelse return null;
            const g1: u16 = (@as(u16, v4[0]) << 8) | v4[1];
            const g2: u16 = (@as(u16, v4[2]) << 8) | v4[3];
            if (!seen_compress) {
                if (head_len + 2 > 8) return null;
                head[head_len] = g1;
                head[head_len + 1] = g2;
                head_len += 2;
            } else {
                if (tail_len + 2 > 8) return null;
                tail[tail_len] = g1;
                tail[tail_len + 1] = g2;
                tail_len += 2;
            }
            break;
        }
        const g = parseHexGroup(token) orelse return null;
        if (!seen_compress) {
            if (head_len >= 8) return null;
            head[head_len] = g;
            head_len += 1;
        } else {
            if (tail_len >= 8) return null;
            tail[tail_len] = g;
            tail_len += 1;
        }
        if (i < s.len) {
            if (s[i] != ':') return null;
            i += 1;
            if (i == s.len) return null; // trailing single ':'
        }
    }

    var groups: [8]u16 = [_]u16{0} ** 8;
    if (!seen_compress) {
        if (head_len != 8) return null;
        groups = head;
    } else {
        if (head_len + tail_len >= 8) return null;
        for (0..head_len) |k| groups[k] = head[k];
        const tail_start = 8 - tail_len;
        for (0..tail_len) |k| groups[tail_start + k] = tail[k];
    }

    var out: [16]u8 = undefined;
    for (0..8) |k| {
        out[k * 2] = @intCast(groups[k] >> 8);
        out[k * 2 + 1] = @intCast(groups[k] & 0xff);
    }
    return out;
}

fn parseServerAddr(raw: []const u8) ?ServerAddr {
    var s = raw;
    if (s.len > 0 and s[0] == '@') s = s[1..];
    if (s.len == 0) return null;
    if (mem.indexOfScalar(u8, s, ':') != null) {
        const v6 = parseIpv6(s) orelse return null;
        return .{ .v6 = v6 };
    }
    const v4 = parseIpv4(s) orelse return null;
    return .{ .v4 = v4 };
}

fn formatIpv4(bytes: [4]u8, out: []u8) []const u8 {
    return std.fmt.bufPrint(out, "{d}.{d}.{d}.{d}", .{ bytes[0], bytes[1], bytes[2], bytes[3] }) catch "";
}

fn formatIpv6(bytes: [16]u8, out: []u8) []const u8 {
    var groups: [8]u16 = undefined;
    for (0..8) |i| {
        groups[i] = (@as(u16, bytes[i * 2]) << 8) | bytes[i * 2 + 1];
    }
    // RFC 5952: find longest run of consecutive zero groups (length >= 2)
    var best_start: usize = 8;
    var best_len: usize = 0;
    var cur_start: usize = 0;
    var cur_len: usize = 0;
    for (0..8) |i| {
        if (groups[i] == 0) {
            if (cur_len == 0) cur_start = i;
            cur_len += 1;
            if (cur_len > best_len) {
                best_start = cur_start;
                best_len = cur_len;
            }
        } else {
            cur_len = 0;
        }
    }
    if (best_len < 2) {
        best_start = 8;
        best_len = 0;
    }

    var pos: usize = 0;
    var i: usize = 0;
    while (i < 8) {
        if (i == best_start) {
            out[pos] = ':';
            out[pos + 1] = ':';
            pos += 2;
            i += best_len;
            continue;
        }
        if (i > 0 and i != best_start + best_len) {
            out[pos] = ':';
            pos += 1;
        }
        const chunk = std.fmt.bufPrint(out[pos..], "{x}", .{groups[i]}) catch return "";
        pos += chunk.len;
        i += 1;
    }
    return out[0..pos];
}

fn buildDnsQuery(buf: []u8, domain_in: []const u8, txid: u16, qtype: u16) ?usize {
    var domain = domain_in;
    while (domain.len > 0 and domain[domain.len - 1] == '.') {
        domain = domain[0 .. domain.len - 1];
    }
    if (domain.len == 0 or domain.len > MAX_DOMAIN_LEN) return null;
    if (buf.len < 12 + domain.len + 6) return null;

    @memset(buf[0..12], 0);
    buf[0] = @intCast(txid >> 8);
    buf[1] = @intCast(txid & 0xff);
    buf[2] = 0x01; // RD=1
    buf[3] = 0x00;
    buf[5] = 1; // QDCOUNT=1

    var pos: usize = 12;
    var start: usize = 0;
    while (start <= domain.len) {
        const end = mem.indexOfScalarPos(u8, domain, start, '.') orelse domain.len;
        const label = domain[start..end];
        if (label.len == 0 or label.len > 63) return null;
        buf[pos] = @intCast(label.len);
        pos += 1;
        @memcpy(buf[pos .. pos + label.len], label);
        pos += label.len;
        if (end == domain.len) break;
        start = end + 1;
    }
    buf[pos] = 0;
    pos += 1;
    buf[pos] = @intCast(qtype >> 8);
    buf[pos + 1] = @intCast(qtype & 0xff);
    buf[pos + 2] = @intCast(QCLASS_IN >> 8);
    buf[pos + 3] = @intCast(QCLASS_IN & 0xff);
    return pos + 4;
}

fn skipDnsName(pkt: []const u8, start_off: usize) ?usize {
    var off = start_off;
    var jumps: usize = 0;
    while (off < pkt.len) {
        const b = pkt[off];
        if (b == 0) return off + 1;
        if ((b & 0xC0) == 0xC0) {
            if (off + 1 >= pkt.len) return null;
            return off + 2;
        }
        if ((b & 0xC0) != 0) return null; // reserved label bits
        const next = off + 1 + b;
        if (next > pkt.len) return null;
        off = next;
        jumps += 1;
        if (jumps > 128) return null;
    }
    return null;
}

fn decodeDnsName(pkt: []const u8, start_off: usize, out: []u8) ?[]const u8 {
    var off = start_off;
    var out_pos: usize = 0;
    var jumps: usize = 0;
    var steps: usize = 0;
    while (off < pkt.len) {
        const b = pkt[off];
        if (b == 0) {
            return out[0..out_pos];
        }
        if ((b & 0xC0) == 0xC0) {
            if (off + 1 >= pkt.len) return null;
            const ptr: usize = (@as(usize, b & 0x3F) << 8) | pkt[off + 1];
            if (ptr >= pkt.len) return null;
            off = ptr;
            jumps += 1;
            if (jumps > MAX_JUMPS) return null;
            continue;
        }
        if ((b & 0xC0) != 0) return null;
        const llen: usize = b;
        if (off + 1 + llen > pkt.len) return null;
        if (out_pos > 0) {
            if (out_pos >= out.len) return null;
            out[out_pos] = '.';
            out_pos += 1;
        }
        if (out_pos + llen > out.len) return null;
        @memcpy(out[out_pos .. out_pos + llen], pkt[off + 1 .. off + 1 + llen]);
        out_pos += llen;
        off += 1 + llen;
        steps += 1;
        if (steps > 128) return null;
    }
    return null;
}

const ParseError = error{
    Malformed,
    TxIdMismatch,
    NotResponse,
    FormatError,
    ServerFailure,
    NotImplemented,
    Refused,
    OtherRcode,
};

fn parseDnsResponse(pkt: []const u8, expected_txid: u16, want_qtype: u16, results: *ResultList) ParseError!void {
    if (pkt.len < 12) return error.Malformed;
    const rx_txid: u16 = (@as(u16, pkt[0]) << 8) | pkt[1];
    if (rx_txid != expected_txid) return error.TxIdMismatch;
    if ((pkt[2] & 0x80) == 0) return error.NotResponse;

    const rcode = pkt[3] & 0x0F;
    switch (rcode) {
        0 => {},
        1 => return error.FormatError,
        2 => return error.ServerFailure,
        3 => return, // NXDOMAIN -> empty results, exit 1 without stderr error
        4 => return error.NotImplemented,
        5 => return error.Refused,
        else => return error.OtherRcode,
    }

    const qdcount: u16 = (@as(u16, pkt[4]) << 8) | pkt[5];
    const ancount: u16 = (@as(u16, pkt[6]) << 8) | pkt[7];

    var off: usize = 12;
    for (0..qdcount) |_| {
        off = skipDnsName(pkt, off) orelse return error.Malformed;
        if (off + 4 > pkt.len) return error.Malformed;
        off += 4;
    }

    var fmt_buf: [256]u8 = undefined;
    for (0..ancount) |_| {
        off = skipDnsName(pkt, off) orelse return error.Malformed;
        if (off + 10 > pkt.len) return error.Malformed;
        const rtype: u16 = (@as(u16, pkt[off]) << 8) | pkt[off + 1];
        const rclass: u16 = (@as(u16, pkt[off + 2]) << 8) | pkt[off + 3];
        const rdlen: u16 = (@as(u16, pkt[off + 8]) << 8) | pkt[off + 9];
        off += 10;
        if (off + rdlen > pkt.len) return error.Malformed;
        const rdata_off = off;
        off += rdlen;

        if (rclass != QCLASS_IN or rtype != want_qtype) continue;

        switch (want_qtype) {
            QTYPE_A => {
                if (rdlen == 4) {
                    const s = formatIpv4(pkt[rdata_off .. rdata_off + 4][0..4].*, &fmt_buf);
                    results.addUnique(s);
                }
            },
            QTYPE_AAAA => {
                if (rdlen == 16) {
                    const s = formatIpv6(pkt[rdata_off .. rdata_off + 16][0..16].*, &fmt_buf);
                    results.addUnique(s);
                }
            },
            QTYPE_NS => {
                if (decodeDnsName(pkt, rdata_off, &fmt_buf)) |host| {
                    results.addUnique(host);
                }
            },
            QTYPE_MX => {
                if (rdlen >= 3) {
                    if (decodeDnsName(pkt, rdata_off + 2, &fmt_buf)) |host| {
                        results.addUnique(host);
                    }
                }
            },
            else => {},
        }
    }
}

fn queryOnce(server: ServerAddr, cfg: *const Config, qtype: u16, results: *ResultList, err_msg: *[]const u8) bool {
    var qbuf: [512]u8 = undefined;
    var rbuf: [MAX_PACKET_LEN]u8 = undefined;

    const af: u32 = switch (server) {
        .v4 => linux.AF.INET,
        .v6 => linux.AF.INET6,
    };
    const sock_rc = linux.socket(af, linux.SOCK.DGRAM, 0);
    const sock_signed: isize = @bitCast(sock_rc);
    if (sock_signed < 0) {
        err_msg.* = "could not open socket";
        return false;
    }
    const fd: posix.fd_t = @intCast(sock_signed);
    defer _ = linux.close(fd);

    var sa4: posix.sockaddr.in = undefined;
    var sa6: posix.sockaddr.in6 = undefined;
    var sa_ptr: *const linux.sockaddr = undefined;
    var sa_len: linux.socklen_t = 0;

    switch (server) {
        .v4 => |ip4| {
            sa4 = .{
                .family = linux.AF.INET,
                .port = mem.nativeToBig(u16, cfg.port),
                .addr = @bitCast(ip4),
                .zero = [_]u8{0} ** 8,
            };
            sa_ptr = @ptrCast(&sa4);
            sa_len = @sizeOf(posix.sockaddr.in);
        },
        .v6 => |ip6| {
            sa6 = .{
                .family = linux.AF.INET6,
                .port = mem.nativeToBig(u16, cfg.port),
                .flowinfo = 0,
                .addr = ip6,
                .scope_id = 0,
            };
            sa_ptr = @ptrCast(&sa6);
            sa_len = @sizeOf(posix.sockaddr.in6);
        },
    }

    const max_attempts: u32 = cfg.retries + 1;
    var attempt: u32 = 0;
    while (attempt < max_attempts) : (attempt += 1) {
        const txid = genTxId(attempt ^ (@as(u32, qtype) << 8));
        const qlen = buildDnsQuery(&qbuf, cfg.domain, txid, qtype) orelse {
            err_msg.* = "invalid domain name";
            return false;
        };

        const sent_rc = linux.sendto(fd, &qbuf, qlen, 0, sa_ptr, sa_len);
        const sent_signed: isize = @bitCast(sent_rc);
        if (sent_signed != @as(isize, @intCast(qlen))) {
            err_msg.* = "could not send request packet";
            return false;
        }

        const deadline = monotonicMs() + cfg.timeout_ms;
        while (true) {
            const now = monotonicMs();
            if (now >= deadline) break;
            const rem_u64 = deadline - now;
            const rem_ms: i32 = if (rem_u64 > std.math.maxInt(i32)) std.math.maxInt(i32) else @intCast(rem_u64);

            var pfd = [1]posix.pollfd{.{
                .fd = fd,
                .events = posix.POLL.IN,
                .revents = 0,
            }};
            const prc = linux.poll(&pfd, 1, rem_ms);
            const psigned: isize = @bitCast(prc);
            if (psigned < 0) {
                if (-psigned == @intFromEnum(linux.E.INTR)) continue;
                err_msg.* = "poll failed";
                return false;
            }
            if (psigned == 0) break; // attempt timed out

            const rrc = linux.recvfrom(fd, &rbuf, rbuf.len, 0, null, null);
            const rsigned: isize = @bitCast(rrc);
            if (rsigned < 0) {
                const e = -rsigned;
                if (e == @intFromEnum(linux.E.INTR) or e == @intFromEnum(linux.E.AGAIN)) continue;
                break;
            }
            const rlen: usize = @intCast(rsigned);
            parseDnsResponse(rbuf[0..rlen], txid, qtype, results) catch |err| switch (err) {
                error.TxIdMismatch, error.NotResponse => continue, // stale/unrelated packet, keep waiting
                error.FormatError => {
                    err_msg.* = "format error";
                    return false;
                },
                error.ServerFailure => {
                    err_msg.* = "unable to process due to server error";
                    return false;
                },
                error.NotImplemented => {
                    err_msg.* = "query type not supported";
                    return false;
                },
                error.Refused => {
                    err_msg.* = "query refused";
                    return false;
                },
                error.Malformed, error.OtherRcode => {
                    err_msg.* = "invalid dns response";
                    return false;
                },
            };
            return true;
        }
    }

    err_msg.* = "no response from server";
    return false;
}

fn printResults(results: *const ResultList, all: bool) void {
    const n = if (all) results.count else @min(results.count, 1);
    for (0..n) |i| {
        writeAllFd(1, results.slice(i));
        writeAllFd(1, "\n");
    }
}

pub fn main() u8 {
    const argc = std.os.argv.len;
    if (argc >= 2) {
        const arg1 = mem.span(std.os.argv[1]);
        if (mem.eql(u8, arg1, "-V") or mem.eql(u8, arg1, "--version")) {
            writeAllFd(1, version);
            writeAllFd(1, "\n");
            return 0;
        }
        if (mem.eql(u8, arg1, "-h") or mem.eql(u8, arg1, "--help")) {
            printUsage(1);
            return 0;
        }
    }
    if (argc < 3) {
        printUsage(1);
        return 1;
    }

    var cfg = Config{};
    const opt_end = argc - 2;
    var i: usize = 1;
    while (i < opt_end) : (i += 1) {
        const arg = mem.span(std.os.argv[i]);
        if (mem.eql(u8, arg, "-t")) {
            if (i + 1 >= opt_end) {
                writeErr("must specify a timeout value with -t");
                return 1;
            }
            i += 1;
            cfg.timeout_ms = parseTimeoutMs(mem.span(std.os.argv[i])) orelse {
                writeErr("invalid timeout value");
                return 1;
            };
        } else if (mem.eql(u8, arg, "-i")) {
            if (i + 1 >= opt_end) {
                writeErr("must specify a retry value with -i");
                return 1;
            }
            i += 1;
            const r = std.fmt.parseUnsigned(u32, mem.span(std.os.argv[i]), 10) catch {
                writeErr("invalid retry value");
                return 1;
            };
            cfg.retries = @min(r, 20);
        } else if (mem.eql(u8, arg, "-p")) {
            if (i + 1 >= opt_end) {
                writeErr("must specify a port with -p");
                return 1;
            }
            i += 1;
            const p = std.fmt.parseUnsigned(u16, mem.span(std.os.argv[i]), 10) catch {
                writeErr("invalid port value");
                return 1;
            };
            if (p == 0) {
                writeErr("invalid port value");
                return 1;
            }
            cfg.port = p;
        } else if (mem.eql(u8, arg, "-4")) {
            cfg.qtype_count = 1;
            cfg.qtypes = .{ QTYPE_A, 0 };
        } else if (mem.eql(u8, arg, "-6")) {
            cfg.qtype_count = 1;
            cfg.qtypes = .{ QTYPE_AAAA, 0 };
        } else if (mem.eql(u8, arg, "-46")) {
            cfg.qtype_count = 2;
            cfg.qtypes = .{ QTYPE_A, QTYPE_AAAA };
        } else if (mem.eql(u8, arg, "-64")) {
            cfg.qtype_count = 2;
            cfg.qtypes = .{ QTYPE_AAAA, QTYPE_A };
        } else if (mem.eql(u8, arg, "-ns")) {
            cfg.qtype_count = 1;
            cfg.qtypes = .{ QTYPE_NS, 0 };
        } else if (mem.eql(u8, arg, "-mx")) {
            cfg.qtype_count = 1;
            cfg.qtypes = .{ QTYPE_MX, 0 };
        } else if (mem.eql(u8, arg, "-q") or mem.eql(u8, arg, "--ip-only")) {
            // always prints pure IP only
        } else if (mem.eql(u8, arg, "--all")) {
            cfg.all = true;
        } else if (mem.eql(u8, arg, "-V") or mem.eql(u8, arg, "--version")) {
            writeAllFd(1, version);
            writeAllFd(1, "\n");
            return 0;
        } else if (mem.eql(u8, arg, "-h") or mem.eql(u8, arg, "--help")) {
            printUsage(1);
            return 0;
        }
    }

    cfg.server = mem.span(std.os.argv[argc - 2]);
    cfg.domain = mem.span(std.os.argv[argc - 1]);
    if (cfg.domain.len == 0 or cfg.domain.len > MAX_DOMAIN_LEN) {
        writeErr("invalid domain length");
        return 1;
    }

    const server = parseServerAddr(cfg.server) orelse {
        writeErr("invalid server address");
        return 1;
    };

    var results = ResultList{};
    var err_msg: []const u8 = "";

    if (cfg.qtype_count == 1) {
        if (!queryOnce(server, &cfg, cfg.qtypes[0], &results, &err_msg)) {
            if (err_msg.len > 0) writeErr(err_msg);
            return 1;
        }
        if (results.count > 0) {
            printResults(&results, cfg.all);
            return 0;
        }
        return 1;
    }

    // Prefer mode (-46 / -64): try primary qtype, fallback to secondary if empty.
    if (queryOnce(server, &cfg, cfg.qtypes[0], &results, &err_msg) and results.count > 0) {
        printResults(&results, cfg.all);
        return 0;
    }

    results = .{};
    err_msg = "";
    if (!queryOnce(server, &cfg, cfg.qtypes[1], &results, &err_msg)) {
        if (err_msg.len > 0) writeErr(err_msg);
        return 1;
    }
    if (results.count > 0) {
        printResults(&results, cfg.all);
        return 0;
    }
    return 1;
}

// ============================================================================
// Unit Tests
// ============================================================================

test "parseIpv4 and parseIpv6" {
    const v4 = parseIpv4("223.5.5.5").?;
    try std.testing.expectEqualSlices(u8, &[_]u8{ 223, 5, 5, 5 }, &v4);
    try std.testing.expect(parseIpv4("256.1.1.1") == null);
    try std.testing.expect(parseIpv4("1.2.3") == null);
    try std.testing.expect(parseIpv4("01.2.3.4") == null);

    const lo6 = parseIpv6("[::1]").?;
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 }, &lo6);

    const g6 = parseIpv6("2001:4860:4860::8888").?;
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("2001:4860:4860::8888", formatIpv6(g6, &buf));
    try std.testing.expectEqualStrings("::1", formatIpv6(lo6, &buf));
    try std.testing.expect(parseIpv6("2001::1::2") == null);
}

test "buildDnsQuery and parseDnsResponse A + AAAA + compression loop guard" {
    var qbuf: [256]u8 = undefined;
    const qlen = buildDnsQuery(&qbuf, "www.google.com.", 0x1234, QTYPE_A).?;
    try std.testing.expectEqual(@as(usize, 32), qlen);
    try std.testing.expectEqual(@as(u8, 0x12), qbuf[0]);
    try std.testing.expectEqual(@as(u8, 0x34), qbuf[1]);

    // Synthetic A response with CNAME + 2 A records (one duplicate)
    const resp_a = [_]u8{
        0x12, 0x34, 0x81, 0x80, 0x00, 0x01, 0x00, 0x03, 0x00, 0x00, 0x00, 0x00,
        // Question: www.google.com A IN (offset 12..32)
        3, 'w', 'w', 'w', 6, 'g', 'o', 'o', 'g', 'l', 'e', 3, 'c', 'o', 'm', 0,
        0x00, 0x01, 0x00, 0x01,
        // Answer 1: CNAME -> pointer to offset 12 (should be ignored for QTYPE_A)
        0xC0, 0x0C, 0x00, 0x05, 0x00, 0x01, 0x00, 0x00, 0x00, 0x3C, 0x00, 0x02, 0xC0, 0x0C,
        // Answer 2: A 142.251.153.119
        0xC0, 0x0C, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x3C, 0x00, 0x04, 142, 251, 153, 119,
        // Answer 3: A 142.251.153.120
        0xC0, 0x0C, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x3C, 0x00, 0x04, 142, 251, 153, 120,
    };
    var res = ResultList{};
    try parseDnsResponse(&resp_a, 0x1234, QTYPE_A, &res);
    try std.testing.expectEqual(@as(usize, 2), res.count);
    try std.testing.expectEqualStrings("142.251.153.119", res.slice(0));
    try std.testing.expectEqualStrings("142.251.153.120", res.slice(1));

    // Malformed self-referential compression pointer in NS RDATA must not hang
    const bad_ns = [_]u8{
        0x12, 0x34, 0x81, 0x80, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x02, 0x00, 0x01, 0x00, 0x00, 0x00, 0x3C, 0x00, 0x02, 0xC0, 0x17,
    };
    var res2 = ResultList{};
    try parseDnsResponse(&bad_ns, 0x1234, QTYPE_NS, &res2);
    try std.testing.expectEqual(@as(usize, 0), res2.count);
}
