const std = @import("std");
const build_options = @import("build_options");
const mem = std.mem;
const posix = std.posix;
const linux = std.os.linux;

const version = build_options.version;

const MAX_PORTS = 64;
const MAX_BINS = 32;
const MAX_PIDS = 128;
const MAX_SOCKETS = 256;
const MAX_OWNERS = 256;

const Proto = enum {
    tcp4,
    tcp6,
    tcp,
    udp4,
    udp6,
    udp,
    any,
};

const BindMode = enum {
    any,
    local4,
};

const SocketEntry = struct {
    port: u16,
    inode: u64,
    is_tcp: bool,
    is_wild6: bool,
};

const OwnerEntry = struct {
    port: u16,
    pid: i32,
};

const PortList = struct {
    items: [MAX_PORTS]u16 = undefined,
    len: usize = 0,

    fn contains(self: *const PortList, port: u16) bool {
        for (self.items[0..self.len]) |p| {
            if (p == port) return true;
        }
        return false;
    }

    fn add(self: *PortList, port: u16) void {
        if (port == 0 or self.len >= MAX_PORTS or self.contains(port)) return;
        self.items[self.len] = port;
        self.len += 1;
    }
};

const BinList = struct {
    items: [MAX_BINS][]const u8 = undefined,
    len: usize = 0,

    fn add(self: *BinList, name: []const u8) void {
        if (name.len == 0 or self.len >= MAX_BINS) return;
        self.items[self.len] = name;
        self.len += 1;
    }

    fn contains(self: *const BinList, name: []const u8) bool {
        for (self.items[0..self.len]) |b| {
            const cmp = if (b.len > 15) b[0..15] else b;
            if (mem.eql(u8, cmp, name) or mem.eql(u8, b, name)) return true;
        }
        return false;
    }
};

const PidList = struct {
    items: [MAX_PIDS]i32 = undefined,
    len: usize = 0,
    all: bool = false,

    fn add(self: *PidList, pid: i32) void {
        if (pid <= 0 or self.len >= MAX_PIDS) return;
        for (self.items[0..self.len]) |p| {
            if (p == pid) return;
        }
        self.items[self.len] = pid;
        self.len += 1;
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

fn formatU64(buf: []u8, val: u64) []const u8 {
    return std.fmt.bufPrint(buf, "{d}", .{val}) catch "";
}

fn parseUint(comptime T: type, s: []const u8) ?T {
    if (s.len == 0) return null;
    var acc: T = 0;
    for (s) |c| {
        if (c < '0' or c > '9') return null;
        const d: T = @intCast(c - '0');
        acc = std.math.mul(T, acc, 10) catch return null;
        acc = std.math.add(T, acc, d) catch return null;
    }
    return acc;
}

fn parseHexU16(s: []const u8) ?u16 {
    if (s.len == 0 or s.len > 4) return null;
    var acc: u16 = 0;
    for (s) |c| {
        const v: u16 = switch (c) {
            '0'...'9' => c - '0',
            'a'...'f' => c - 'a' + 10,
            'A'...'F' => c - 'A' + 10,
            else => return null,
        };
        acc = (acc << 4) | v;
    }
    return acc;
}

fn parseProto(s: []const u8) ?Proto {
    if (mem.eql(u8, s, "tcp4")) return .tcp4;
    if (mem.eql(u8, s, "tcp6")) return .tcp6;
    if (mem.eql(u8, s, "tcp")) return .tcp;
    if (mem.eql(u8, s, "udp4")) return .udp4;
    if (mem.eql(u8, s, "udp6")) return .udp6;
    if (mem.eql(u8, s, "udp")) return .udp;
    if (mem.eql(u8, s, "any")) return .any;
    return null;
}

fn parseBindMode(s: []const u8) ?BindMode {
    if (mem.eql(u8, s, "any")) return .any;
    if (mem.eql(u8, s, "local4")) return .local4;
    return null;
}

fn parsePorts(s: []const u8, out: *PortList) void {
    var it = mem.tokenizeAny(u8, s, " ,|\t");
    while (it.next()) |tok| {
        if (parseUint(u16, tok)) |p| {
            if (p > 0) out.add(p);
        }
    }
}

fn parseBins(s: []const u8, out: *BinList) void {
    var it = mem.tokenizeAny(u8, s, " ,\t");
    while (it.next()) |tok| {
        out.add(tok);
    }
}

fn parsePids(s: []const u8, out: *PidList) void {
    if (mem.eql(u8, s, "all")) {
        out.all = true;
        return;
    }
    var it = mem.tokenizeAny(u8, s, " ,\t");
    while (it.next()) |tok| {
        if (parseUint(u32, tok)) |p| {
            if (p > 0 and p <= std.math.maxInt(i32)) {
                out.add(@intCast(p));
            }
        }
    }
}

fn openReadOnlyZ(path: [*:0]const u8) ?posix.fd_t {
    const flags: linux.O = .{ .ACCMODE = .RDONLY, .CLOEXEC = true };
    const rc = linux.openat(linux.AT.FDCWD, path, flags, 0);
    const signed: isize = @bitCast(rc);
    if (signed < 0) return null;
    return @intCast(rc);
}

fn openDirZ(path: [*:0]const u8) ?posix.fd_t {
    const flags: linux.O = .{ .ACCMODE = .RDONLY, .DIRECTORY = true, .CLOEXEC = true };
    const rc = linux.openat(linux.AT.FDCWD, path, flags, 0);
    const signed: isize = @bitCast(rc);
    if (signed < 0) return null;
    return @intCast(rc);
}

fn readFileSmallZ(path: [*:0]const u8, buf: []u8) ?[]const u8 {
    const fd = openReadOnlyZ(path) orelse return null;
    defer _ = linux.close(fd);
    var total: usize = 0;
    while (total < buf.len) {
        const rc = linux.read(fd, buf.ptr + total, buf.len - total);
        const signed: isize = @bitCast(rc);
        if (signed < 0) {
            if (-signed == @intFromEnum(linux.E.INTR)) continue;
            return null;
        }
        if (rc == 0) break;
        total += rc;
    }
    return buf[0..total];
}

fn readProcComm(pid: i32, buf: []u8) ?[]const u8 {
    var path_buf: [64]u8 = undefined;
    const path_z = std.fmt.bufPrintZ(&path_buf, "/proc/{d}/comm", .{pid}) catch return null;
    const raw = readFileSmallZ(path_z.ptr, buf) orelse return null;
    return mem.trimRight(u8, raw, "\r\n");
}

fn readProcCmdline(pid: i32, buf: []u8) ?[]const u8 {
    var path_buf: [64]u8 = undefined;
    const path_z = std.fmt.bufPrintZ(&path_buf, "/proc/{d}/cmdline", .{pid}) catch return null;
    return readFileSmallZ(path_z.ptr, buf);
}

pub fn statPathZ(path: [*:0]const u8) ?linux.Stat {
    var st: linux.Stat = undefined;
    // Direct fstatat syscall (fstatat64 on 32-bit ARM, newfstatat on 64-bit) — avoids statx for Linux 2.6.36+.
    const rc = linux.fstatat(linux.AT.FDCWD, path, &st, 0);
    const signed: isize = @bitCast(rc);
    if (signed < 0) return null;
    return st;
}

pub fn lstatPathZ(path: [*:0]const u8) ?linux.Stat {
    var st: linux.Stat = undefined;
    const rc = linux.fstatat(linux.AT.FDCWD, path, &st, linux.AT.SYMLINK_NOFOLLOW);
    const signed: isize = @bitCast(rc);
    if (signed < 0) return null;
    return st;
}

fn readlinkZ(path: [*:0]const u8, buf: []u8) ?[]const u8 {
    const rc = linux.readlinkat(linux.AT.FDCWD, path, buf.ptr, buf.len);
    const signed: isize = @bitCast(rc);
    if (signed <= 0) return null;
    return buf[0..@intCast(signed)];
}

/// Stat `/proc/<pid>/exe`, falling back to `argv[0]` ONLY when `/proc/<pid>/exe`
/// is a dangling symlink (Linux 2.6.36 UPX-unmapped C/Rust binaries).
pub fn statProcExe(pid: i32) ?linux.Stat {
    var exe_path: [64]u8 = undefined;
    const exe_z = std.fmt.bufPrintZ(&exe_path, "/proc/{d}/exe", .{pid}) catch return null;
    if (statPathZ(exe_z.ptr)) |st| return st;

    // Only fall back when `/proc/<pid>/exe` itself exists as a broken symlink.
    const lst = lstatPathZ(exe_z.ptr) orelse return null;
    if ((lst.mode & linux.S.IFMT) != linux.S.IFLNK) return null;

    var cmd_buf: [2048]u8 = undefined;
    const cmdline = readProcCmdline(pid, &cmd_buf) orelse return null;
    const argv0_end = mem.indexOfScalar(u8, cmdline, 0) orelse cmdline.len;
    const argv0 = cmdline[0..argv0_end];
    if (argv0.len == 0) return null;

    var resolved_buf: [std.fs.max_path_bytes]u8 = undefined;
    if (argv0[0] == '/') {
        const z = std.fmt.bufPrintZ(&resolved_buf, "{s}", .{argv0}) catch return null;
        return statPathZ(z.ptr);
    }

    var cwd_path: [64]u8 = undefined;
    const cwd_z = std.fmt.bufPrintZ(&cwd_path, "/proc/{d}/cwd", .{pid}) catch return null;
    var cwd_buf: [std.fs.max_path_bytes]u8 = undefined;
    const cwd = readlinkZ(cwd_z.ptr, &cwd_buf) orelse return null;
    const z = std.fmt.bufPrintZ(&resolved_buf, "{s}/{s}", .{ cwd, argv0 }) catch return null;
    return statPathZ(z.ptr);
}

const ProcStatInfo = struct {
    state: u8,
    ppid: i32,
    start_time: u64,
};

fn isDeadState(state: u8) bool {
    return state == 'Z' or state == 'X' or state == 'x';
}

fn parseProcStatInfo(stat_data: []const u8) ?ProcStatInfo {
    const rparen = mem.lastIndexOfScalar(u8, stat_data, ')') orelse return null;
    if (rparen + 1 >= stat_data.len) return null;
    var tok = mem.tokenizeAny(u8, stat_data[rparen + 1 ..], " \t\r\n");
    const st_tok = tok.next() orelse return null;
    if (st_tok.len == 0) return null;
    const ppid_tok = tok.next() orelse return null;
    const ppid_u = parseUint(u32, ppid_tok) orelse 0;
    const ppid: i32 = if (ppid_u <= std.math.maxInt(i32)) @intCast(ppid_u) else 0;
    // Field 3 is token 0 (state), field 4 is token 1 (ppid); skip tokens 2..18 (17 tokens) to reach field 22 (starttime).
    var skip: usize = 0;
    while (skip < 17) : (skip += 1) {
        _ = tok.next() orelse return null;
    }
    const start_tok = tok.next() orelse return null;
    const start_time = parseUint(u64, start_tok) orelse return null;
    return .{
        .state = st_tok[0],
        .ppid = ppid,
        .start_time = start_time,
    };
}

pub fn readProcStatInfo(pid: i32) ?ProcStatInfo {
    var path_buf: [64]u8 = undefined;
    var stat_buf: [512]u8 = undefined;
    const path_z = std.fmt.bufPrintZ(&path_buf, "/proc/{d}/stat", .{pid}) catch return null;
    const raw = readFileSmallZ(path_z.ptr, &stat_buf) orelse return null;
    return parseProcStatInfo(raw);
}

fn isProcZombie(pid: i32) bool {
    const info = readProcStatInfo(pid) orelse return false;
    return isDeadState(info.state);
}

fn pidAlive(pid: i32) bool {
    if (pid <= 0) return false;
    const rc = linux.kill(pid, 0);
    const signed: isize = @bitCast(rc);
    if (signed == 0 or -signed == @intFromEnum(linux.E.PERM)) {
        const info = readProcStatInfo(pid) orelse return false;
        return !isDeadState(info.state);
    }
    return false;
}

fn sleepMs(ms: u64) void {
    const req = linux.timespec{
        .sec = @intCast(ms / 1000),
        .nsec = @intCast((ms % 1000) * 1_000_000),
    };
    _ = linux.nanosleep(&req, null);
}

fn nowMs() u64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(linux.CLOCK.MONOTONIC, &ts);
    const s: u64 = if (ts.sec > 0) @intCast(ts.sec) else 0;
    const ns: u64 = if (ts.nsec > 0) @intCast(ts.nsec) else 0;
    return s * 1000 + ns / 1_000_000;
}

fn parseProcNetTable(
    data: []const u8,
    is_tcp: bool,
    ports: *const PortList,
    bind: BindMode,
    out: *[MAX_SOCKETS]SocketEntry,
    out_len: *usize,
) void {
    var line_it = mem.splitScalar(u8, data, '\n');
    _ = line_it.next(); // skip header line
    while (line_it.next()) |raw_line| {
        const line = mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0) continue;

        var col_it = mem.tokenizeAny(u8, line, " \t");
        _ = col_it.next() orelse continue; // col 0: sl
        const local_addr = col_it.next() orelse continue; // col 1: local_address
        const rem_addr = col_it.next() orelse continue; // col 2: rem_address
        const st = col_it.next() orelse continue; // col 3: st

        if (is_tcp) {
            if (!mem.eql(u8, st, "0A")) continue;
        } else {
            if (!mem.eql(u8, st, "07")) continue;
            if (!mem.endsWith(u8, rem_addr, ":0000")) continue;
        }

        // Advance to col 9: inode (skip cols 4..8)
        var skip: usize = 0;
        while (skip < 5) : (skip += 1) {
            _ = col_it.next() orelse break;
        }
        if (skip < 5) continue;
        const inode_str = col_it.next() orelse continue;
        const inode = parseUint(u64, inode_str) orelse continue;
        if (inode == 0) continue;

        const colon = mem.lastIndexOfScalar(u8, local_addr, ':') orelse continue;
        const ip_hex = local_addr[0..colon];
        const port_hex = local_addr[colon + 1 ..];
        const port = parseHexU16(port_hex) orelse continue;
        if (!ports.contains(port)) continue;

        var is_wild6 = false;
        if (bind == .local4) {
            if (mem.eql(u8, ip_hex, "00000000000000000000000000000000")) {
                is_wild6 = true;
            } else if (!mem.eql(u8, ip_hex, "0100007F") and
                !mem.eql(u8, ip_hex, "00000000") and
                !mem.eql(u8, ip_hex, "0000000000000000FFFF00000100007F"))
            {
                continue;
            }
        }

        if (out_len.* < MAX_SOCKETS) {
            out[out_len.*] = .{
                .port = port,
                .inode = inode,
                .is_tcp = is_tcp,
                .is_wild6 = is_wild6,
            };
            out_len.* += 1;
        }
    }
}

fn readProcNetStream(
    path_z: [*:0]const u8,
    is_tcp: bool,
    ports: *const PortList,
    bind: BindMode,
    out: *[MAX_SOCKETS]SocketEntry,
    out_len: *usize,
) void {
    const fd = openReadOnlyZ(path_z) orelse return;
    defer _ = linux.close(fd);

    // Stream line-by-line so even huge /proc/net/tcp tables never truncate.
    var buf: [16384]u8 = undefined;
    var carry: usize = 0;
    var first_line = true;
    while (true) {
        const rc = linux.read(fd, buf[carry..].ptr, buf.len - carry);
        const signed: isize = @bitCast(rc);
        if (signed < 0) {
            if (-signed == @intFromEnum(linux.E.INTR)) continue;
            return;
        }
        const n: usize = @intCast(rc);
        const total = carry + n;
        if (total == 0) break;

        var start: usize = 0;
        while (mem.indexOfScalarPos(u8, buf[0..total], start, '\n')) |nl| {
            const line = buf[start..nl];
            if (first_line) {
                first_line = false;
            } else {
                parseProcNetSingleLine(line, is_tcp, ports, bind, out, out_len);
            }
            start = nl + 1;
        }
        if (n == 0) {
            if (!first_line and start < total) {
                parseProcNetSingleLine(buf[start..total], is_tcp, ports, bind, out, out_len);
            }
            break;
        }
        carry = total - start;
        if (carry == buf.len) {
            // Overlong line; drop safely.
            carry = 0;
        } else if (carry > 0 and start > 0) {
            mem.copyForwards(u8, buf[0..carry], buf[start..total]);
        }
    }
}

fn parseProcNetSingleLine(
    raw_line: []const u8,
    is_tcp: bool,
    ports: *const PortList,
    bind: BindMode,
    out: *[MAX_SOCKETS]SocketEntry,
    out_len: *usize,
) void {
    const line = mem.trim(u8, raw_line, " \t\r");
    if (line.len == 0) return;

    var col_it = mem.tokenizeAny(u8, line, " \t");
    _ = col_it.next() orelse return;
    const local_addr = col_it.next() orelse return;
    const rem_addr = col_it.next() orelse return;
    const st = col_it.next() orelse return;

    if (is_tcp) {
        if (!mem.eql(u8, st, "0A")) return;
    } else {
        if (!mem.eql(u8, st, "07")) return;
        if (!mem.endsWith(u8, rem_addr, ":0000")) return;
    }

    var skip: usize = 0;
    while (skip < 5) : (skip += 1) {
        _ = col_it.next() orelse return;
    }
    const inode_str = col_it.next() orelse return;
    const inode = parseUint(u64, inode_str) orelse return;
    if (inode == 0) return;

    const colon = mem.lastIndexOfScalar(u8, local_addr, ':') orelse return;
    const ip_hex = local_addr[0..colon];
    const port_hex = local_addr[colon + 1 ..];
    const port = parseHexU16(port_hex) orelse return;
    if (!ports.contains(port)) return;

    var is_wild6 = false;
    if (bind == .local4) {
        if (mem.eql(u8, ip_hex, "00000000000000000000000000000000")) {
            is_wild6 = true;
        } else if (!mem.eql(u8, ip_hex, "0100007F") and
            !mem.eql(u8, ip_hex, "00000000") and
            !mem.eql(u8, ip_hex, "0000000000000000FFFF00000100007F"))
        {
            return;
        }
    }

    if (out_len.* < MAX_SOCKETS) {
        out[out_len.*] = .{
            .port = port,
            .inode = inode,
            .is_tcp = is_tcp,
            .is_wild6 = is_wild6,
        };
        out_len.* += 1;
    }
}

fn filterLocal4Precedence(entries: *[MAX_SOCKETS]SocketEntry, len: *usize) void {
    // A separate IPv4 listener takes precedence over an IPv6 wildcard for the same (proto, port).
    var w: usize = 0;
    for (entries[0..len.*]) |e| {
        if (e.is_wild6) {
            var shadowed = false;
            for (entries[0..len.*]) |other| {
                if (!other.is_wild6 and other.is_tcp == e.is_tcp and other.port == e.port) {
                    shadowed = true;
                    break;
                }
            }
            if (shadowed) continue;
        }
        entries[w] = e;
        w += 1;
    }
    len.* = w;
}

fn collectListenerInodes(proto: Proto, ports: *const PortList, bind: BindMode, out: *[MAX_SOCKETS]SocketEntry) usize {
    var len: usize = 0;
    switch (proto) {
        .tcp4 => readProcNetStream("/proc/net/tcp", true, ports, bind, out, &len),
        .tcp6 => readProcNetStream("/proc/net/tcp6", true, ports, bind, out, &len),
        .tcp => {
            readProcNetStream("/proc/net/tcp", true, ports, bind, out, &len);
            readProcNetStream("/proc/net/tcp6", true, ports, bind, out, &len);
        },
        .udp4 => readProcNetStream("/proc/net/udp", false, ports, bind, out, &len),
        .udp6 => readProcNetStream("/proc/net/udp6", false, ports, bind, out, &len),
        .udp => {
            readProcNetStream("/proc/net/udp", false, ports, bind, out, &len);
            readProcNetStream("/proc/net/udp6", false, ports, bind, out, &len);
        },
        .any => {
            readProcNetStream("/proc/net/tcp", true, ports, bind, out, &len);
            readProcNetStream("/proc/net/tcp6", true, ports, bind, out, &len);
            readProcNetStream("/proc/net/udp", false, ports, bind, out, &len);
            readProcNetStream("/proc/net/udp6", false, ports, bind, out, &len);
        },
    }
    if (bind == .local4) {
        filterLocal4Precedence(out, &len);
    }
    return len;
}

fn addOwnerDedup(owners: *[MAX_OWNERS]OwnerEntry, len: *usize, port: u16, pid: i32) void {
    for (owners[0..len.*]) |o| {
        if (o.port == port and o.pid == pid) return;
    }
    if (len.* < MAX_OWNERS) {
        owners[len.*] = .{ .port = port, .pid = pid };
        len.* += 1;
    }
}

fn scanPidFds(pid: i32, sockets: []const SocketEntry, owners: *[MAX_OWNERS]OwnerEntry, owners_len: *usize) void {
    var dir_path: [64]u8 = undefined;
    const dir_z = std.fmt.bufPrintZ(&dir_path, "/proc/{d}/fd", .{pid}) catch return;
    const dir_fd = openDirZ(dir_z.ptr) orelse return;
    defer _ = linux.close(dir_fd);

    var dent_buf: [4096]u8 align(@alignOf(linux.dirent64)) = undefined;
    var link_buf: [128]u8 = undefined;

    while (true) {
        const rc = linux.getdents64(dir_fd, &dent_buf, dent_buf.len);
        const signed: isize = @bitCast(rc);
        if (signed <= 0) break;
        const nread: usize = @intCast(rc);
        var pos: usize = 0;
        while (pos < nread) {
            const dent: *const linux.dirent64 = @ptrCast(@alignCast(&dent_buf[pos]));
            if (dent.reclen == 0) break;
            pos += dent.reclen;

            const name_ptr: [*:0]const u8 = @ptrCast(&dent.name);
            const name = mem.sliceTo(name_ptr, 0);
            if (name.len == 0 or name[0] == '.') continue;

            const lrc = linux.readlinkat(dir_fd, name_ptr, &link_buf, link_buf.len);
            const lsigned: isize = @bitCast(lrc);
            if (lsigned <= 0) continue;
            const target = link_buf[0..@intCast(lrc)];
            if (target.len > 9 and mem.startsWith(u8, target, "socket:[") and target[target.len - 1] == ']') {
                const inode = parseUint(u64, target[8 .. target.len - 1]) orelse continue;
                for (sockets) |s| {
                    if (s.inode == inode) {
                        addOwnerDedup(owners, owners_len, s.port, pid);
                    }
                }
            }
        }
    }
}

fn collectProcPidsMatching(bins: ?*const BinList, out: *[MAX_PIDS]i32) usize {
    const dir_fd = openDirZ("/proc") orelse return 0;
    defer _ = linux.close(dir_fd);

    const self_pid = linux.getpid();
    var dent_buf: [8192]u8 align(@alignOf(linux.dirent64)) = undefined;
    var comm_buf: [128]u8 = undefined;
    var len: usize = 0;

    while (true) {
        const rc = linux.getdents64(dir_fd, &dent_buf, dent_buf.len);
        const signed: isize = @bitCast(rc);
        if (signed <= 0) break;
        const nread: usize = @intCast(rc);
        var pos: usize = 0;
        while (pos < nread) {
            const dent: *const linux.dirent64 = @ptrCast(@alignCast(&dent_buf[pos]));
            if (dent.reclen == 0) break;
            pos += dent.reclen;

            const name_ptr: [*:0]const u8 = @ptrCast(&dent.name);
            const name = mem.sliceTo(name_ptr, 0);
            if (name.len == 0 or name[0] < '0' or name[0] > '9') continue;
            const pid_u = parseUint(u32, name) orelse continue;
            if (pid_u == 0 or pid_u > std.math.maxInt(i32)) continue;
            const pid: i32 = @intCast(pid_u);
            if (pid == self_pid) continue;

            if (bins) |bl| {
                const comm = readProcComm(pid, &comm_buf) orelse continue;
                if (!bl.contains(comm)) continue;
            }
            const st_info = readProcStatInfo(pid) orelse continue;
            if (isDeadState(st_info.state)) continue;
            if (len < MAX_PIDS) {
                out[len] = pid;
                len += 1;
            }
        }
    }
    return len;
}

fn findOwners(
    proto: Proto,
    ports: *const PortList,
    pids: *const PidList,
    bins: ?*const BinList,
    bind: BindMode,
    owners: *[MAX_OWNERS]OwnerEntry,
) usize {
    var sockets: [MAX_SOCKETS]SocketEntry = undefined;
    const slen = collectListenerInodes(proto, ports, bind, &sockets);
    if (slen == 0) return 0;

    var owners_len: usize = 0;
    if (bins != null) {
        var matched_pids: [MAX_PIDS]i32 = undefined;
        const mlen = collectProcPidsMatching(bins, &matched_pids);
        for (matched_pids[0..mlen]) |pid| {
            scanPidFds(pid, sockets[0..slen], owners, &owners_len);
        }
        return owners_len;
    }

    if (pids.all) {
        const dir_fd = openDirZ("/proc") orelse return 0;
        defer _ = linux.close(dir_fd);
        var dent_buf: [8192]u8 align(@alignOf(linux.dirent64)) = undefined;
        while (true) {
            const rc = linux.getdents64(dir_fd, &dent_buf, dent_buf.len);
            const signed: isize = @bitCast(rc);
            if (signed <= 0) break;
            const nread: usize = @intCast(rc);
            var pos: usize = 0;
            while (pos < nread) {
                const dent: *const linux.dirent64 = @ptrCast(@alignCast(&dent_buf[pos]));
                if (dent.reclen == 0) break;
                pos += dent.reclen;
                const name_ptr: [*:0]const u8 = @ptrCast(&dent.name);
                const name = mem.sliceTo(name_ptr, 0);
                if (name.len == 0 or name[0] < '0' or name[0] > '9') continue;
                const pid_u = parseUint(u32, name) orelse continue;
                if (pid_u == 0 or pid_u > std.math.maxInt(i32)) continue;
                scanPidFds(@intCast(pid_u), sockets[0..slen], owners, &owners_len);
            }
        }
    } else {
        for (pids.items[0..pids.len]) |pid| {
            scanPidFds(pid, sockets[0..slen], owners, &owners_len);
        }
    }
    return owners_len;
}

fn cmdlineHasFlagPair(cmdline: []const u8, flag: []const u8, expected: []const u8) bool {
    var it = mem.splitScalar(u8, cmdline, 0);
    var prev: []const u8 = "";
    while (it.next()) |arg| {
        if (arg.len == 0) continue;
        if (mem.eql(u8, prev, flag) and mem.eql(u8, arg, expected)) return true;
        prev = arg;
    }
    return false;
}

fn cmdlineEqualsArgs(cmdline: []const u8, expected_args: []const []const u8) bool {
    var it = mem.splitScalar(u8, cmdline, 0);
    _ = it.next() orelse return false; // skip argv[0]
    var idx: usize = 0;
    while (it.next()) |arg| {
        if (arg.len == 0) continue;
        if (idx >= expected_args.len) return false;
        if (!mem.eql(u8, arg, expected_args[idx])) return false;
        idx += 1;
    }
    return idx == expected_args.len;
}

fn isManagedFancyssProcess(pid: i32, comm: []const u8) bool {
    if (pid <= 1) return false;

    const MatchRule = union(enum) {
        flag_pair: struct { flag: []const u8, val: []const u8 },
        exact: []const []const u8,
    };

    const ipt2socks_args = [_][]const u8{ "-p", "23456", "-l", "3333", "-b", "0.0.0.0", "-B", "::", "-n", "10000", "-R" };
    const naive_args = [_][]const u8{"/proc/self/fd/0"};

    const rule: MatchRule = if (mem.eql(u8, comm, "xray"))
        .{ .flag_pair = .{ .flag = "-c", .val = "/koolshare/ss/xray.json" } }
    else if (mem.eql(u8, comm, "smartdns"))
        .{ .flag_pair = .{ .flag = "-c", .val = "/tmp/smartdns_fancyss.conf" } }
    else if (mem.eql(u8, comm, "chinadns-ng"))
        .{ .flag_pair = .{ .flag = "-C", .val = "/tmp/chinadns_ng.conf" } }
    else if (mem.eql(u8, comm, "rss-local"))
        .{ .flag_pair = .{ .flag = "-c", .val = "/koolshare/ss/ssr.json" } }
    else if (mem.eql(u8, comm, "tuic-client"))
        .{ .flag_pair = .{ .flag = "-c", .val = "/koolshare/ss/tuic.json" } }
    else if (mem.eql(u8, comm, "anytls-zig"))
        .{ .flag_pair = .{ .flag = "--password-file", .val = "/tmp/anytls_pass" } }
    else if (mem.eql(u8, comm, "ipt2socks"))
        .{ .exact = &ipt2socks_args }
    else if (mem.eql(u8, comm, "naive"))
        .{ .exact = &naive_args }
    else
        return false;

    // Verify /proc/<pid>/exe (or Linux 2.6.36 UPX dangling-exe argv[0]) refers to /koolshare/bin/<comm>.
    var bin_path: [128]u8 = undefined;
    const bin_z = std.fmt.bufPrintZ(&bin_path, "/koolshare/bin/{s}", .{comm}) catch return false;
    const st_exe = statProcExe(pid) orelse return false;
    const st_bin = statPathZ(bin_z.ptr) orelse return false;
    if (st_exe.dev != st_bin.dev or st_exe.ino != st_bin.ino) return false;

    var cmd_buf: [2048]u8 = undefined;
    const cmdline = readProcCmdline(pid, &cmd_buf) orelse return false;
    return switch (rule) {
        .flag_pair => |fp| cmdlineHasFlagPair(cmdline, fp.flag, fp.val),
        .exact => |ex| cmdlineEqualsArgs(cmdline, ex),
    };
}

fn findByCmdlineMatch(bin_name: []const u8, substr: []const u8) ?i32 {
    var bins: BinList = .{};
    if (bin_name.len > 0) bins.add(bin_name);
    var pids: [MAX_PIDS]i32 = undefined;
    const plen = collectProcPidsMatching(if (bins.len > 0) &bins else null, &pids);
    var cmd_buf: [2048]u8 = undefined;

    for (pids[0..plen]) |pid| {
        const cmdline = readProcCmdline(pid, &cmd_buf) orelse continue;
        // Replace NULs with spaces in-place inside cmd_buf to match substring across args.
        for (cmd_buf[0..cmdline.len]) |*c| {
            if (c.* == 0) c.* = ' ';
        }
        const text = cmd_buf[0..cmdline.len];
        if (substr.len == 0 or mem.indexOf(u8, text, substr) != null) {
            return pid;
        }
    }
    return null;
}

fn cmdInodes(args: []const []const u8) u8 {
    var proto: Proto = .any;
    var bind: BindMode = .any;
    var ports: PortList = .{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "--proto") and i + 1 < args.len) {
            i += 1;
            proto = parseProto(args[i]) orelse return 1;
        } else if (mem.eql(u8, args[i], "--ports") and i + 1 < args.len) {
            i += 1;
            parsePorts(args[i], &ports);
        } else if (mem.eql(u8, args[i], "--bind") and i + 1 < args.len) {
            i += 1;
            bind = parseBindMode(args[i]) orelse return 1;
        }
    }
    if (ports.len == 0) return 1;
    var sockets: [MAX_SOCKETS]SocketEntry = undefined;
    const slen = collectListenerInodes(proto, &ports, bind, &sockets);
    if (slen == 0) return 1;
    var line_buf: [64]u8 = undefined;
    for (sockets[0..slen]) |s| {
        const line = std.fmt.bufPrint(&line_buf, "{d} {d}\n", .{ s.port, s.inode }) catch continue;
        writeAllFd(1, line);
    }
    return 0;
}

fn cmdOwners(args: []const []const u8) u8 {
    var proto: Proto = .any;
    var bind: BindMode = .any;
    var ports: PortList = .{};
    var pids: PidList = .{ .all = true };
    var pids_set = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "--proto") and i + 1 < args.len) {
            i += 1;
            proto = parseProto(args[i]) orelse return 1;
        } else if (mem.eql(u8, args[i], "--ports") and i + 1 < args.len) {
            i += 1;
            parsePorts(args[i], &ports);
        } else if (mem.eql(u8, args[i], "--pids") and i + 1 < args.len) {
            i += 1;
            pids = .{};
            parsePids(args[i], &pids);
            pids_set = true;
        } else if (mem.eql(u8, args[i], "--bind") and i + 1 < args.len) {
            i += 1;
            bind = parseBindMode(args[i]) orelse return 1;
        }
    }
    if (ports.len == 0) return 1;
    if (pids_set and !pids.all and pids.len == 0) return 1;

    var owners: [MAX_OWNERS]OwnerEntry = undefined;
    const olen = findOwners(proto, &ports, &pids, null, bind, &owners);
    if (olen == 0) return 1;
    var line_buf: [64]u8 = undefined;
    for (owners[0..olen]) |o| {
        const line = std.fmt.bufPrint(&line_buf, "{d} {d}\n", .{ o.port, o.pid }) catch continue;
        writeAllFd(1, line);
    }
    return 0;
}

fn cmdNamedListener(args: []const []const u8) u8 {
    var proto: Proto = .any;
    var bind: BindMode = .any;
    var ports: PortList = .{};
    var bins: BinList = .{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "--proto") and i + 1 < args.len) {
            i += 1;
            proto = parseProto(args[i]) orelse return 1;
        } else if (mem.eql(u8, args[i], "--ports") and i + 1 < args.len) {
            i += 1;
            parsePorts(args[i], &ports);
        } else if (mem.eql(u8, args[i], "--bins") and i + 1 < args.len) {
            i += 1;
            parseBins(args[i], &bins);
        } else if (mem.eql(u8, args[i], "--bind") and i + 1 < args.len) {
            i += 1;
            bind = parseBindMode(args[i]) orelse return 1;
        }
    }
    if (ports.len == 0 or bins.len == 0) return 1;
    var dummy_pids: PidList = .{};
    var owners: [MAX_OWNERS]OwnerEntry = undefined;
    const olen = findOwners(proto, &ports, &dummy_pids, &bins, bind, &owners);
    if (olen == 0) return 1;

    var buf: [32]u8 = undefined;
    const out = std.fmt.bufPrint(&buf, "{d}\n", .{owners[0].pid}) catch return 1;
    writeAllFd(1, out);
    return 0;
}

fn pidMatchesCmdline(pid: i32, substr: []const u8) bool {
    if (substr.len == 0) return true;
    var cmd_buf: [2048]u8 = undefined;
    const cmdline = readProcCmdline(pid, &cmd_buf) orelse return false;
    for (cmd_buf[0..cmdline.len]) |*c| {
        if (c.* == 0) c.* = ' ';
    }
    return mem.indexOf(u8, cmd_buf[0..cmdline.len], substr) != null;
}

fn pidSatisfiesWait(
    pid: i32,
    bins: *const BinList,
    match_sub: []const u8,
    proto: Proto,
    ports: *const PortList,
    bind: BindMode,
    expected_start_time: ?u64,
    min_start_time: ?u64,
) bool {
    if (pid <= 0) return false;
    const info = readProcStatInfo(pid) orelse return false;
    if (isDeadState(info.state)) return false;
    if (expected_start_time) |est| {
        if (info.start_time != est) return false;
    }
    if (min_start_time) |mst| {
        if (info.start_time < mst) return false;
    }
    if (bins.len > 0) {
        var comm_buf: [128]u8 = undefined;
        const comm = readProcComm(pid, &comm_buf) orelse return false;
        if (!bins.contains(comm)) return false;
    }
    if (match_sub.len > 0) {
        if (!pidMatchesCmdline(pid, match_sub)) return false;
    }
    if (ports.len > 0) {
        var single: PidList = .{};
        single.add(pid);
        var owners: [MAX_OWNERS]OwnerEntry = undefined;
        const olen = findOwners(proto, ports, &single, null, bind, &owners);
        if (olen == 0) return false;
    }
    return true;
}

fn readPidfile(pidfile_path: []const u8) ?i32 {
    var pf_z_buf: [256]u8 = undefined;
    var pf_content: [64]u8 = undefined;
    const pf_z = std.fmt.bufPrintZ(&pf_z_buf, "{s}", .{pidfile_path}) catch return null;
    const raw = readFileSmallZ(pf_z.ptr, &pf_content) orelse return null;
    const trimmed = mem.trim(u8, raw, " \t\r\n");
    const pf_u = parseUint(u32, trimmed) orelse return null;
    if (pf_u == 0 or pf_u > std.math.maxInt(i32)) return null;
    return @intCast(pf_u);
}

fn cmdWait(args: []const []const u8) u8 {
    var bin_name: []const u8 = "";
    var match_sub: []const u8 = "";
    var pidfile_path: []const u8 = "";
    var watch_pid: i32 = 0;
    var allow_fork = false;
    var expected_start_time: ?u64 = null;
    var min_start_time: ?u64 = null;
    var stable_ms: u64 = 0;
    var ports: PortList = .{};
    var proto: Proto = .any;
    var bind: BindMode = .any;
    var timeout_ms: u64 = 5000;
    var report_conflicts = false;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "--bin") and i + 1 < args.len) {
            i += 1;
            bin_name = args[i];
        } else if (mem.eql(u8, args[i], "--pid") and i + 1 < args.len) {
            i += 1;
            if (parseUint(u32, args[i])) |p| {
                if (p > 0 and p <= std.math.maxInt(i32)) watch_pid = @intCast(p);
            }
        } else if (mem.eql(u8, args[i], "--allow-fork")) {
            allow_fork = true;
        } else if (mem.eql(u8, args[i], "--start-time") and i + 1 < args.len) {
            i += 1;
            expected_start_time = parseUint(u64, args[i]);
        } else if (mem.eql(u8, args[i], "--min-start-time") and i + 1 < args.len) {
            i += 1;
            min_start_time = parseUint(u64, args[i]);
        } else if (mem.eql(u8, args[i], "--stable-ms") and i + 1 < args.len) {
            i += 1;
            stable_ms = parseUint(u64, args[i]) orelse 0;
        } else if (mem.eql(u8, args[i], "--pidfile") and i + 1 < args.len) {
            i += 1;
            pidfile_path = args[i];
        } else if (mem.eql(u8, args[i], "--match") and i + 1 < args.len) {
            i += 1;
            match_sub = args[i];
        } else if ((mem.eql(u8, args[i], "--port") or mem.eql(u8, args[i], "--ports")) and i + 1 < args.len) {
            i += 1;
            parsePorts(args[i], &ports);
        } else if (mem.eql(u8, args[i], "--proto") and i + 1 < args.len) {
            i += 1;
            proto = parseProto(args[i]) orelse return 1;
        } else if (mem.eql(u8, args[i], "--bind") and i + 1 < args.len) {
            i += 1;
            bind = parseBindMode(args[i]) orelse return 1;
        } else if (mem.eql(u8, args[i], "--timeout-ms") and i + 1 < args.len) {
            i += 1;
            timeout_ms = parseUint(u64, args[i]) orelse 5000;
        } else if (mem.eql(u8, args[i], "--report-conflicts")) {
            report_conflicts = true;
        }
    }

    var bins: BinList = .{};
    if (bin_name.len > 0) parseBins(bin_name, &bins);

    if (watch_pid == 0 and pidfile_path.len == 0 and bins.len == 0 and ports.len == 0 and match_sub.len == 0) {
        return 1;
    }

    var effective_min_start = min_start_time;
    if (watch_pid > 0) {
        if (readProcStatInfo(watch_pid)) |info| {
            if (!isDeadState(info.state)) {
                if (expected_start_time == null and !allow_fork) {
                    expected_start_time = info.start_time;
                }
                if (allow_fork and effective_min_start == null) {
                    effective_min_start = info.start_time;
                }
            }
        }
    }

    const start_ms = nowMs();
    var tick: usize = 0;
    var dead_ticks: usize = 0;
    var out_buf: [64]u8 = undefined;

    while (true) {
        var ready_pid: ?i32 = null;
        var watch_dead = false;

        if (watch_pid > 0 and !allow_fork) {
            // Strict foreground PID mode: ONLY watch_pid itself (with matching start_time, comm, match, port) can satisfy readiness.
            const info_opt = readProcStatInfo(watch_pid);
            const alive = if (info_opt) |info|
                !isDeadState(info.state) and (expected_start_time == null or info.start_time == expected_start_time.?)
            else
                false;
            if (!alive) {
                watch_dead = true;
            } else {
                dead_ticks = 0;
                if (expected_start_time == null) expected_start_time = info_opt.?.start_time;
                if (pidSatisfiesWait(watch_pid, &bins, match_sub, proto, &ports, bind, expected_start_time, effective_min_start)) {
                    ready_pid = watch_pid;
                }
            }
        } else if (watch_pid > 0 and allow_fork) {
            // Daemonizing fork mode: accept watch_pid or a freshly spawned child matching bins/match/ports with start_time >= watch start_time.
            if (pidSatisfiesWait(watch_pid, &bins, match_sub, proto, &ports, bind, expected_start_time, effective_min_start)) {
                ready_pid = watch_pid;
            } else if (bins.len > 0 or match_sub.len > 0 or ports.len > 0) {
                var cands: [MAX_PIDS]i32 = undefined;
                const clen = collectProcPidsMatching(if (bins.len > 0) &bins else null, &cands);
                for (cands[0..clen]) |cpid| {
                    if (pidSatisfiesWait(cpid, &bins, match_sub, proto, &ports, bind, null, effective_min_start)) {
                        ready_pid = cpid;
                        break;
                    }
                }
            }
            if (ready_pid == null and !pidAlive(watch_pid)) {
                var any_fresh_alive = false;
                if (bins.len > 0) {
                    var cands: [MAX_PIDS]i32 = undefined;
                    const clen = collectProcPidsMatching(&bins, &cands);
                    for (cands[0..clen]) |cpid| {
                        const cinfo = readProcStatInfo(cpid) orelse continue;
                        if (effective_min_start == null or cinfo.start_time >= effective_min_start.?) {
                            any_fresh_alive = true;
                            break;
                        }
                    }
                }
                if (!any_fresh_alive) watch_dead = true else dead_ticks = 0;
            } else if (ready_pid == null) {
                dead_ticks = 0;
            }
        } else if (pidfile_path.len > 0) {
            if (readPidfile(pidfile_path)) |pf_pid| {
                if (pidSatisfiesWait(pf_pid, &bins, match_sub, proto, &ports, bind, null, effective_min_start)) {
                    ready_pid = pf_pid;
                }
            }
        } else if (bins.len > 0 or match_sub.len > 0) {
            var cands: [MAX_PIDS]i32 = undefined;
            const clen = collectProcPidsMatching(if (bins.len > 0) &bins else null, &cands);
            for (cands[0..clen]) |cpid| {
                if (pidSatisfiesWait(cpid, &bins, match_sub, proto, &ports, bind, null, effective_min_start)) {
                    ready_pid = cpid;
                    break;
                }
            }
        } else if (ports.len > 0) {
            var all_pids: PidList = .{ .all = true };
            var owners: [MAX_OWNERS]OwnerEntry = undefined;
            const olen = findOwners(proto, &ports, &all_pids, null, bind, &owners);
            for (owners[0..olen]) |o| {
                const info = readProcStatInfo(o.pid) orelse continue;
                if (isDeadState(info.state)) continue;
                if (effective_min_start) |mst| {
                    if (info.start_time < mst) continue;
                }
                ready_pid = o.pid;
                break;
            }
        }

        if (ready_pid) |rpid| {
            if (stable_ms == 0) {
                const line = std.fmt.bufPrint(&out_buf, "{d}\n", .{rpid}) catch return 0;
                writeAllFd(1, line);
                return 0;
            }
            const hold_st = if (readProcStatInfo(rpid)) |hi| hi.start_time else null;
            const hold_start = nowMs();
            var held_ok = (hold_st != null);
            while (held_ok) {
                const held = nowMs() -| hold_start;
                if (held >= stable_ms) break;
                const rem_hold = stable_ms - held;
                sleepMs(@min(@as(u64, 25), rem_hold));
                if (!pidSatisfiesWait(rpid, &bins, match_sub, proto, &ports, bind, hold_st, effective_min_start)) {
                    held_ok = false;
                }
            }
            if (held_ok) {
                const line = std.fmt.bufPrint(&out_buf, "{d}\n", .{rpid}) catch return 0;
                writeAllFd(1, line);
                return 0;
            }
            if (watch_pid > 0 and !allow_fork) {
                if (report_conflicts and ports.len > 0) emitConflicts(proto, &ports, bind);
                return 2;
            }
        }

        if (watch_dead) {
            dead_ticks += 1;
            if (dead_ticks >= 2) {
                if (report_conflicts and ports.len > 0) emitConflicts(proto, &ports, bind);
                return 2;
            }
        }

        const elapsed = nowMs() -| start_ms;
        if (elapsed >= timeout_ms) {
            if (report_conflicts and ports.len > 0) emitConflicts(proto, &ports, bind);
            return 1;
        }

        const step_ms: u64 = if (tick < 10) 10 else if (tick < 20) 25 else 50;
        const remain = timeout_ms - elapsed;
        sleepMs(@min(step_ms, remain));
        tick += 1;
    }
}

const WaitSpec = struct {
    proto: Proto,
    port: u16,
};

fn collectPidSocketInodes(pid: i32, out: *[512]u64) usize {
    var dir_path: [64]u8 = undefined;
    const dir_z = std.fmt.bufPrintZ(&dir_path, "/proc/{d}/fd", .{pid}) catch return 0;
    const dir_fd = openDirZ(dir_z.ptr) orelse return 0;
    defer _ = linux.close(dir_fd);

    var dent_buf: [4096]u8 align(@alignOf(linux.dirent64)) = undefined;
    var link_buf: [128]u8 = undefined;
    var len: usize = 0;

    while (true) {
        const rc = linux.getdents64(dir_fd, &dent_buf, dent_buf.len);
        const signed: isize = @bitCast(rc);
        if (signed <= 0) break;
        const nread: usize = @intCast(rc);
        var pos: usize = 0;
        while (pos < nread) {
            const dent: *const linux.dirent64 = @ptrCast(@alignCast(&dent_buf[pos]));
            if (dent.reclen == 0) break;
            pos += dent.reclen;

            const name_ptr: [*:0]const u8 = @ptrCast(&dent.name);
            const name = mem.sliceTo(name_ptr, 0);
            if (name.len == 0 or name[0] == '.') continue;

            const lrc = linux.readlinkat(dir_fd, name_ptr, &link_buf, link_buf.len);
            const lsigned: isize = @bitCast(lrc);
            if (lsigned <= 0) continue;
            const target = link_buf[0..@intCast(lrc)];
            if (target.len > 9 and mem.startsWith(u8, target, "socket:[") and target[target.len - 1] == ']') {
                const inode = parseUint(u64, target[8 .. target.len - 1]) orelse continue;
                if (len < out.len) {
                    out[len] = inode;
                    len += 1;
                }
            }
        }
    }
    return len;
}

fn hasSocketInode(inodes: []const u64, inode: u64) bool {
    for (inodes) |item| {
        if (item == inode) return true;
    }
    return false;
}

fn checkTableSatisfiesSpecs(
    path_z: [*:0]const u8,
    is_tcp: bool,
    is_v6: bool,
    specs: []const WaitSpec,
    inodes: []const u64,
    satisfied: *[MAX_PORTS]bool,
) void {
    var all_ports: PortList = .{};
    for (specs, 0..) |sp, idx| {
        if (satisfied[idx]) continue;
        const match_proto = if (is_tcp)
            (sp.proto == .tcp or sp.proto == .any or (if (is_v6) sp.proto == .tcp6 else sp.proto == .tcp4))
        else
            (sp.proto == .udp or sp.proto == .any or (if (is_v6) sp.proto == .udp6 else sp.proto == .udp4));
        if (match_proto) all_ports.add(sp.port);
    }
    if (all_ports.len == 0) return;

    var sockets: [MAX_SOCKETS]SocketEntry = undefined;
    var slen: usize = 0;
    readProcNetStream(path_z, is_tcp, &all_ports, .any, &sockets, &slen);
    for (sockets[0..slen]) |s| {
        if (!hasSocketInode(inodes, s.inode)) continue;
        for (specs, 0..) |sp, idx| {
            if (satisfied[idx] or sp.port != s.port) continue;
            const match_proto = if (is_tcp)
                (sp.proto == .tcp or sp.proto == .any or (if (is_v6) sp.proto == .tcp6 else sp.proto == .tcp4))
            else
                (sp.proto == .udp or sp.proto == .any or (if (is_v6) sp.proto == .udp6 else sp.proto == .udp4));
            if (match_proto) satisfied[idx] = true;
        }
    }
}

fn parseWaitSpec(text: []const u8) ?WaitSpec {
    const colon = mem.indexOfScalar(u8, text, ':') orelse return null;
    const proto = parseProto(text[0..colon]) orelse return null;
    const port = parseUint(u16, text[colon + 1 ..]) orelse return null;
    if (port == 0) return null;
    return .{ .proto = proto, .port = port };
}

fn parsePortsTsvLine(line: []const u8, exclude_port: u16) ?WaitSpec {
    const trimmed = mem.trim(u8, line, " \t\r\n");
    if (trimmed.len == 0 or trimmed[0] == '#') return null;
    var it = mem.tokenizeAny(u8, trimmed, " \t");
    const port_str = it.next() orelse return null;
    const proto_str = it.next() orelse return null;
    const af_str = it.next() orelse "";
    const port = parseUint(u16, port_str) orelse return null;
    if (port == 0 or (exclude_port != 0 and port == exclude_port)) return null;
    var pbuf: [16]u8 = undefined;
    const combined = std.fmt.bufPrint(&pbuf, "{s}{s}", .{ proto_str, af_str }) catch return null;
    const proto = parseProto(combined) orelse return null;
    return .{ .proto = proto, .port = port };
}

fn cmdWaitAll(args: []const []const u8) u8 {
    var watch_pid: i32 = 0;
    var expected_start_time: ?u64 = null;
    var match_sub: []const u8 = "";
    var ports_file: []const u8 = "";
    var exclude_port: u16 = 0;
    var timeout_ms: u64 = 5000;
    var specs: [MAX_PORTS]WaitSpec = undefined;
    var spec_len: usize = 0;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "--pid") and i + 1 < args.len) {
            i += 1;
            if (parseUint(u32, args[i])) |p| {
                if (p > 0 and p <= std.math.maxInt(i32)) watch_pid = @intCast(p);
            }
        } else if (mem.eql(u8, args[i], "--start-time") and i + 1 < args.len) {
            i += 1;
            expected_start_time = parseUint(u64, args[i]);
        } else if (mem.eql(u8, args[i], "--match") and i + 1 < args.len) {
            i += 1;
            match_sub = args[i];
        } else if (mem.eql(u8, args[i], "--ports-file") and i + 1 < args.len) {
            i += 1;
            ports_file = args[i];
        } else if (mem.eql(u8, args[i], "--exclude-port") and i + 1 < args.len) {
            i += 1;
            exclude_port = parseUint(u16, args[i]) orelse 0;
        } else if (mem.eql(u8, args[i], "--spec") and i + 1 < args.len) {
            i += 1;
            const sp = parseWaitSpec(args[i]) orelse return 1;
            if (spec_len < MAX_PORTS) {
                specs[spec_len] = sp;
                spec_len += 1;
            }
        } else if (mem.eql(u8, args[i], "--timeout-ms") and i + 1 < args.len) {
            i += 1;
            timeout_ms = parseUint(u64, args[i]) orelse 5000;
        } else {
            return 1;
        }
    }

    if (ports_file.len > 0) {
        var pz_buf: [512]u8 = undefined;
        const pz = std.fmt.bufPrintZ(&pz_buf, "{s}", .{ports_file}) catch return 1;
        var fbuf: [16384]u8 = undefined;
        const content = readFileSmallZ(pz.ptr, &fbuf) orelse return 1;
        var lines = mem.splitScalar(u8, content, '\n');
        while (lines.next()) |line| {
            if (parsePortsTsvLine(line, exclude_port)) |sp| {
                if (spec_len < MAX_PORTS) {
                    specs[spec_len] = sp;
                    spec_len += 1;
                }
            }
        }
    }

    if (watch_pid <= 0 or spec_len == 0) return 1;

    if (expected_start_time == null) {
        if (readProcStatInfo(watch_pid)) |info| {
            if (!isDeadState(info.state)) expected_start_time = info.start_time;
        }
    }

    const start_ms = nowMs();
    var tick: usize = 0;
    var dead_ticks: usize = 0;
    var out_buf: [32]u8 = undefined;

    while (true) {
        const info_opt = readProcStatInfo(watch_pid);
        const alive = if (info_opt) |info|
            !isDeadState(info.state) and (expected_start_time == null or info.start_time == expected_start_time.?)
        else
            false;
        if (!alive) {
            dead_ticks += 1;
            if (dead_ticks >= 2) return 2;
        } else {
            dead_ticks = 0;
            if (expected_start_time == null) expected_start_time = info_opt.?.start_time;
            if (match_sub.len == 0 or pidMatchesCmdline(watch_pid, match_sub)) {
                var inodes: [512]u64 = undefined;
                const ilen = collectPidSocketInodes(watch_pid, &inodes);
                var satisfied = [_]bool{false} ** MAX_PORTS;
                checkTableSatisfiesSpecs("/proc/net/tcp", true, false, specs[0..spec_len], inodes[0..ilen], &satisfied);
                checkTableSatisfiesSpecs("/proc/net/tcp6", true, true, specs[0..spec_len], inodes[0..ilen], &satisfied);
                checkTableSatisfiesSpecs("/proc/net/udp", false, false, specs[0..spec_len], inodes[0..ilen], &satisfied);
                checkTableSatisfiesSpecs("/proc/net/udp6", false, true, specs[0..spec_len], inodes[0..ilen], &satisfied);
                var all_ok = true;
                for (satisfied[0..spec_len]) |ok| {
                    if (!ok) {
                        all_ok = false;
                        break;
                    }
                }
                if (all_ok) {
                    const line = std.fmt.bufPrint(&out_buf, "{d}\n", .{watch_pid}) catch return 0;
                    writeAllFd(1, line);
                    return 0;
                }
            }
        }

        const elapsed = nowMs() -| start_ms;
        if (elapsed >= timeout_ms) return 1;
        const step_ms: u64 = if (tick < 10) 10 else if (tick < 20) 25 else 50;
        sleepMs(@min(step_ms, timeout_ms - elapsed));
        tick += 1;
    }
}

fn emitConflicts(proto: Proto, ports: *const PortList, bind: BindMode) void {
    var all_pids: PidList = .{ .all = true };
    var owners: [MAX_OWNERS]OwnerEntry = undefined;
    const olen = findOwners(proto, ports, &all_pids, null, bind, &owners);
    var comm_buf: [128]u8 = undefined;
    var line_buf: [192]u8 = undefined;
    for (owners[0..olen]) |o| {
        const comm = readProcComm(o.pid, &comm_buf) orelse continue;
        const line = std.fmt.bufPrint(&line_buf, "CONFLICT {d} {d} {s}\n", .{ o.port, o.pid, comm }) catch continue;
        writeAllFd(2, line);
    }
}

fn cmdStop(args: []const []const u8) u8 {
    var bins: BinList = .{};
    var timeout_ms: u64 = 3000;
    var force_after_ms: u64 = 1500;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if ((mem.eql(u8, args[i], "--bin") or mem.eql(u8, args[i], "--bins")) and i + 1 < args.len) {
            i += 1;
            parseBins(args[i], &bins);
        } else if (mem.eql(u8, args[i], "--timeout-ms") and i + 1 < args.len) {
            i += 1;
            timeout_ms = parseUint(u64, args[i]) orelse 3000;
        } else if (mem.eql(u8, args[i], "--force-after-ms") and i + 1 < args.len) {
            i += 1;
            force_after_ms = parseUint(u64, args[i]) orelse 1500;
        }
    }
    if (bins.len == 0) return 1;

    var pids: [MAX_PIDS]i32 = undefined;
    var plen = collectProcPidsMatching(&bins, &pids);
    if (plen == 0) return 0;

    for (pids[0..plen]) |pid| {
        _ = linux.kill(pid, linux.SIG.TERM);
    }

    const start_ms = nowMs();
    var forced = false;
    while (true) {
        sleepMs(20);
        plen = collectProcPidsMatching(&bins, &pids);
        if (plen == 0) return 0;

        const elapsed = nowMs() -| start_ms;
        if (!forced and elapsed >= force_after_ms) {
            for (pids[0..plen]) |pid| {
                _ = linux.kill(pid, linux.SIG.KILL);
            }
            forced = true;
        }
        if (elapsed >= timeout_ms) {
            for (pids[0..plen]) |pid| {
                _ = linux.kill(pid, linux.SIG.KILL);
            }
            sleepMs(20);
            return if (collectProcPidsMatching(&bins, &pids) == 0) 0 else 1;
        }
    }
}

fn cmdCleanupPorts(args: []const []const u8) u8 {
    var ports: PortList = .{};
    var skip_xray = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "--ports") and i + 1 < args.len) {
            i += 1;
            parsePorts(args[i], &ports);
        } else if (mem.eql(u8, args[i], "--skip-xray")) {
            skip_xray = true;
        }
    }
    if (ports.len == 0) return 0;

    var all_pids: PidList = .{ .all = true };
    var owners: [MAX_OWNERS]OwnerEntry = undefined;
    const olen = findOwners(.any, &ports, &all_pids, null, .any, &owners);
    if (olen == 0) return 0;

    var comm_buf: [128]u8 = undefined;
    var line_buf: [192]u8 = undefined;
    for (owners[0..olen]) |o| {
        const comm = readProcComm(o.pid, &comm_buf) orelse continue;
        if (skip_xray and mem.eql(u8, comm, "xray")) {
            const line = std.fmt.bufPrint(&line_buf, "SKIP_XRAY {d} {d} {s}\n", .{ o.port, o.pid, comm }) catch continue;
            writeAllFd(1, line);
            continue;
        }
        // Recheck ownership right before acting on the saved PID.
        var one_port: PortList = .{};
        one_port.add(o.port);
        var one_pid: PidList = .{};
        one_pid.add(o.pid);
        var verify_owners: [MAX_OWNERS]OwnerEntry = undefined;
        if (findOwners(.any, &one_port, &one_pid, null, .any, &verify_owners) == 0) continue;

        if (!isManagedFancyssProcess(o.pid, comm)) {
            const line = std.fmt.bufPrint(&line_buf, "KEEP_OTHER {d} {d} {s}\n", .{ o.port, o.pid, comm }) catch continue;
            writeAllFd(1, line);
            continue;
        }
        _ = linux.kill(o.pid, linux.SIG.KILL);
        const line = std.fmt.bufPrint(&line_buf, "KILLED {d} {d} {s}\n", .{ o.port, o.pid, comm }) catch continue;
        writeAllFd(1, line);
    }
    return 0;
}

fn markUsedPortsFromProcNet(path_z: [*:0]const u8, used: *[8192]u8) void {
    const fd = openReadOnlyZ(path_z) orelse return;
    defer _ = linux.close(fd);
    var buf: [16384]u8 = undefined;
    var carry: usize = 0;
    var first_line = true;
    while (true) {
        const rc = linux.read(fd, buf[carry..].ptr, buf.len - carry);
        const signed: isize = @bitCast(rc);
        if (signed < 0) {
            if (-signed == @intFromEnum(linux.E.INTR)) continue;
            return;
        }
        const n: usize = @intCast(rc);
        const total = carry + n;
        if (total == 0) break;

        var start: usize = 0;
        while (mem.indexOfScalarPos(u8, buf[0..total], start, '\n')) |nl| {
            const line = buf[start..nl];
            if (first_line) {
                first_line = false;
            } else {
                markUsedPortLine(line, used);
            }
            start = nl + 1;
        }
        if (n == 0) {
            if (!first_line and start < total) markUsedPortLine(buf[start..total], used);
            break;
        }
        carry = total - start;
        if (carry == buf.len) {
            carry = 0;
        } else if (carry > 0 and start > 0) {
            mem.copyForwards(u8, buf[0..carry], buf[start..total]);
        }
    }
}

fn markUsedPortLine(raw_line: []const u8, used: *[8192]u8) void {
    const line = mem.trim(u8, raw_line, " \t\r");
    if (line.len == 0) return;
    var col_it = mem.tokenizeAny(u8, line, " \t");
    _ = col_it.next() orelse return;
    const local_addr = col_it.next() orelse return;
    const colon = mem.lastIndexOfScalar(u8, local_addr, ':') orelse return;
    const port = parseHexU16(local_addr[colon + 1 ..]) orelse return;
    used[port >> 3] |= (@as(u8, 1) << @as(u3, @truncate(port)));
}

fn markUsedPortsFromFile(path: []const u8, used: *[8192]u8) void {
    var path_buf: [512]u8 = undefined;
    const path_z = std.fmt.bufPrintZ(&path_buf, "{s}", .{path}) catch return;
    const fd = openReadOnlyZ(path_z.ptr) orelse return;
    defer _ = linux.close(fd);
    var buf: [8192]u8 = undefined;
    var carry: usize = 0;
    while (true) {
        const rc = linux.read(fd, buf[carry..].ptr, buf.len - carry);
        const signed: isize = @bitCast(rc);
        if (signed <= 0) break;
        const n: usize = @intCast(rc);
        const total = carry + n;
        var start: usize = 0;
        while (mem.indexOfScalarPos(u8, buf[0..total], start, '\n')) |nl| {
            const tok = mem.trim(u8, buf[start..nl], " \t\r");
            if (parseUint(u16, tok)) |p| {
                used[p >> 3] |= (@as(u8, 1) << @as(u3, @truncate(p)));
            }
            start = nl + 1;
        }
        carry = total - start;
        if (carry == buf.len) carry = 0 else if (carry > 0 and start > 0) mem.copyForwards(u8, buf[0..carry], buf[start..total]);
    }
    if (carry > 0) {
        const tok = mem.trim(u8, buf[0..carry], " \t\r");
        if (parseUint(u16, tok)) |p| {
            used[p >> 3] |= (@as(u8, 1) << @as(u3, @truncate(p)));
        }
    }
}

fn cmdAvailPorts(args: []const []const u8) u8 {
    var need: usize = 1;
    var min_port: u32 = 12000;
    var max_port: u32 = 31999;
    var used: [8192]u8 = [_]u8{0} ** 8192;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "--count") and i + 1 < args.len) {
            i += 1;
            need = parseUint(usize, args[i]) orelse 1;
            if (need == 0) need = 1;
        } else if (mem.eql(u8, args[i], "--min") and i + 1 < args.len) {
            i += 1;
            min_port = parseUint(u32, args[i]) orelse 12000;
        } else if (mem.eql(u8, args[i], "--max") and i + 1 < args.len) {
            i += 1;
            max_port = parseUint(u32, args[i]) orelse 31999;
        } else if (mem.eql(u8, args[i], "--exclude-file") and i + 1 < args.len) {
            i += 1;
            markUsedPortsFromFile(args[i], &used);
        }
    }
    if (min_port < 1 or max_port > 65535 or min_port > max_port) return 1;

    markUsedPortsFromProcNet("/proc/net/tcp", &used);
    markUsedPortsFromProcNet("/proc/net/tcp6", &used);
    markUsedPortsFromProcNet("/proc/net/udp", &used);
    markUsedPortsFromProcNet("/proc/net/udp6", &used);
    markUsedPortsFromProcNet("/proc/net/raw", &used);
    markUsedPortsFromProcNet("/proc/net/raw6", &used);

    const range: u32 = max_port - min_port + 1;
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(linux.CLOCK.REALTIME, &ts);
    const seed: u64 = (@as(u64, @bitCast(@as(i64, ts.sec))) ^ @as(u64, @bitCast(@as(i64, ts.nsec))) ^ (@as(u64, @intCast(linux.getpid())) << 16));
    const start_off: u32 = @intCast(seed % range);

    var found: usize = 0;
    var offset: u32 = 0;
    var out_buf: [16]u8 = undefined;
    while (offset < range and found < need) : (offset += 1) {
        const port: u16 = @intCast(min_port + ((start_off + offset) % range));
        const bit = (@as(u8, 1) << @as(u3, @truncate(port)));
        if ((used[port >> 3] & bit) == 0) {
            used[port >> 3] |= bit;
            const line = std.fmt.bufPrint(&out_buf, "{d}\n", .{port}) catch continue;
            writeAllFd(1, line);
            found += 1;
        }
    }
    return if (found == need) 0 else 1;
}

test {
    _ = @import("slot_scan.zig");
}

fn printUsage() void {
    writeAllFd(
        1,
        "Usage: proc-tool <command> [options]\n" ++
            "Commands:\n" ++
            "  inodes          List listening socket port+inode pairs\n" ++
            "  slot-scan       Inspect shunt sockets [--owner PID START_TICKS EXE]\n" ++
            "  owners          List listening socket port+pid pairs\n" ++
            "  named-listener  Find PID of named binary listening on port(s)\n" ++
            "  wait            Wait for process/port readiness with fail-fast\n" ++
            "  stop            Gracefully stop process(es) by binary name\n" ++
            "  cleanup-ports   Clean up managed fancyss listeners on port(s)\n" ++
            "  avail-ports     Allocate free random port(s)\n" ++
            "  stats           Collect PIDs, VmRSS (kB), and uptime for binary name(s)\n" ++
            "  wait-socket     Wait until a Unix socket path exists\n" ++
            "  log             Print UTC+8 timestamped log line (fast echo_date)\n" ++
            "  -V, --version   Show version\n",
    );
}

pub fn main() u8 {
    var argv_buf: [128][]const u8 = undefined;
    var argc: usize = 0;
    for (std.os.argv) |cstr| {
        if (argc >= argv_buf.len) break;
        argv_buf[argc] = mem.sliceTo(cstr, 0);
        argc += 1;
    }
    const args = argv_buf[0..argc];
    if (args.len < 2) {
        printUsage();
        return 1;
    }
    const sub = args[1];
    if (mem.eql(u8, sub, "-V") or mem.eql(u8, sub, "--version")) {
        writeAllFd(1, version ++ "\n");
        return 0;
    }
    if (mem.eql(u8, sub, "-h") or mem.eql(u8, sub, "--help")) {
        printUsage();
        return 0;
    }
    const rest = args[2..];
    if (mem.eql(u8, sub, "slot-scan")) {
        @import("slot_scan.zig").run(rest) catch {
            writeAllFd(2, "slot-scan: invalid arguments or incomplete socket inventory\n");
            return 1;
        };
        return 0;
    }
    if (mem.eql(u8, sub, "inodes")) return cmdInodes(rest);
    if (mem.eql(u8, sub, "owners")) return cmdOwners(rest);
    if (mem.eql(u8, sub, "named-listener")) return cmdNamedListener(rest);
    if (mem.eql(u8, sub, "wait")) return cmdWait(rest);
    if (mem.eql(u8, sub, "wait-all")) return cmdWaitAll(rest);
    if (mem.eql(u8, sub, "stop")) return cmdStop(rest);
    if (mem.eql(u8, sub, "cleanup-ports")) return cmdCleanupPorts(rest);
    if (mem.eql(u8, sub, "avail-ports")) return cmdAvailPorts(rest);
    if (mem.eql(u8, sub, "stats")) return cmdStats(rest);
    if (mem.eql(u8, sub, "wait-socket")) return cmdWaitSocket(rest);
    if (mem.eql(u8, sub, "log")) return cmdLog();
    printUsage();
    return 1;
}

fn readSystemUptimeSec() u64 {
    var buf: [128]u8 = undefined;
    const raw = readFileSmallZ("/proc/uptime", &buf) orelse return 0;
    var it = mem.tokenizeAny(u8, raw, " \t\r\n");
    const first = it.next() orelse return 0;
    const dot = mem.indexOfScalar(u8, first, '.') orelse first.len;
    return parseUint(u64, first[0..dot]) orelse 0;
}

fn parseVmRssKb(status_data: []const u8) u64 {
    var line_it = mem.splitScalar(u8, status_data, '\n');
    while (line_it.next()) |line| {
        if (mem.startsWith(u8, line, "VmRSS:")) {
            var tok = mem.tokenizeAny(u8, line[6..], " \t\r");
            const num = tok.next() orelse return 0;
            return parseUint(u64, num) orelse 0;
        }
    }
    return 0;
}

fn parseStatStartTimeTicks(stat_data: []const u8) ?u64 {
    const info = parseProcStatInfo(stat_data) orelse return null;
    return info.start_time;
}

fn readProcRssKb(pid: i32) u64 {
    var path_buf: [64]u8 = undefined;
    var buf: [4096]u8 = undefined;
    const path_z = std.fmt.bufPrintZ(&path_buf, "/proc/{d}/status", .{pid}) catch return 0;
    const raw = readFileSmallZ(path_z.ptr, &buf) orelse return 0;
    return parseVmRssKb(raw);
}

fn readProcUptimeSec(pid: i32, sys_uptime: u64) u64 {
    var path_buf: [64]u8 = undefined;
    var buf: [1024]u8 = undefined;
    const path_z = std.fmt.bufPrintZ(&path_buf, "/proc/{d}/stat", .{pid}) catch return 0;
    const raw = readFileSmallZ(path_z.ptr, &buf) orelse return 0;
    const ticks = parseStatStartTimeTicks(raw) orelse return 0;
    const start_sec = ticks / 100;
    return if (sys_uptime >= start_sec) sys_uptime - start_sec else 0;
}

fn cmdStats(args: []const []const u8) u8 {
    var bins: BinList = .{};
    for (args) |arg| {
        var it = mem.tokenizeAny(u8, arg, ", ");
        while (it.next()) |name| bins.add(name);
    }
    if (bins.len == 0) return 1;

    const Agg = struct {
        pids: [32]i32 = undefined,
        pid_len: usize = 0,
        rss_kb: u64 = 0,
        max_uptime: u64 = 0,
    };
    var aggs: [MAX_BINS]Agg = [_]Agg{.{}} ** MAX_BINS;
    const sys_uptime = readSystemUptimeSec();

    const dir_fd = openDirZ("/proc") orelse return 1;
    defer _ = linux.close(dir_fd);

    var dent_buf: [4096]u8 align(@alignOf(linux.dirent64)) = undefined;
    var comm_buf: [64]u8 = undefined;
    var cmd_buf: [512]u8 = undefined;

    while (true) {
        const rc = linux.getdents64(dir_fd, &dent_buf, dent_buf.len);
        const signed: isize = @bitCast(rc);
        if (signed <= 0) break;
        const nread: usize = @intCast(rc);
        var pos: usize = 0;
        while (pos < nread) {
            const d: *const linux.dirent64 = @ptrCast(@alignCast(&dent_buf[pos]));
            pos += d.reclen;
            const dname = mem.sliceTo(@as([*:0]const u8, @ptrCast(&d.name)), 0);
            const pid_u = parseUint(u32, dname) orelse continue;
            const pid: i32 = @intCast(pid_u);
            if (pid <= 0) continue;

            const comm = readProcComm(pid, &comm_buf) orelse continue;
            var match_idx: ?usize = null;
            for (bins.items[0..bins.len], 0..) |b, bi| {
                if (mem.eql(u8, comm, b)) {
                    match_idx = bi;
                    break;
                }
            }
            if (match_idx == null) {
                if (readProcCmdline(pid, &cmd_buf)) |cmd| {
                    const nul = mem.indexOfScalar(u8, cmd, 0) orelse cmd.len;
                    const argv0 = cmd[0..nul];
                    const slash = mem.lastIndexOfScalar(u8, argv0, '/');
                    const base = if (slash) |s| argv0[s + 1 ..] else argv0;
                    for (bins.items[0..bins.len], 0..) |b, bi| {
                        if (mem.eql(u8, base, b)) {
                            match_idx = bi;
                            break;
                        }
                    }
                }
            }
            const bi = match_idx orelse continue;
            var agg = &aggs[bi];
            if (agg.pid_len < agg.pids.len) {
                agg.pids[agg.pid_len] = pid;
                agg.pid_len += 1;
            }
            agg.rss_kb += readProcRssKb(pid);
            const up = readProcUptimeSec(pid, sys_uptime);
            if (up > agg.max_uptime) agg.max_uptime = up;
        }
    }

    var out_buf: [512]u8 = undefined;
    for (bins.items[0..bins.len], 0..) |b, bi| {
        const agg = &aggs[bi];
        if (agg.pid_len == 0) continue;
        var pos: usize = 0;
        const head = std.fmt.bufPrint(out_buf[pos..], "{s}\t", .{b}) catch continue;
        pos += head.len;
        for (agg.pids[0..agg.pid_len], 0..) |p, pi| {
            const pstr = std.fmt.bufPrint(out_buf[pos..], "{s}{d}", .{ if (pi > 0) " " else "", p }) catch break;
            pos += pstr.len;
        }
        const tail = std.fmt.bufPrint(out_buf[pos..], "\t{d}\t{d}\n", .{ agg.rss_kb, agg.max_uptime }) catch continue;
        pos += tail.len;
        writeAllFd(1, out_buf[0..pos]);
    }
    return 0;
}

fn cmdWaitSocket(args: []const []const u8) u8 {
    var sock_path: []const u8 = "";
    var timeout_ms: u64 = 2000;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (mem.eql(u8, args[i], "--timeout-ms") and i + 1 < args.len) {
            i += 1;
            timeout_ms = parseUint(u64, args[i]) orelse 2000;
        } else if (sock_path.len == 0 and args[i].len > 0 and args[i][0] != '-') {
            sock_path = args[i];
        }
    }
    if (sock_path.len == 0 or sock_path.len >= 256) return 1;
    var path_buf: [256]u8 = undefined;
    @memcpy(path_buf[0..sock_path.len], sock_path);
    path_buf[sock_path.len] = 0;
    const path_z: [*:0]const u8 = path_buf[0..sock_path.len :0];

    const start = nowMs();
    var step: u64 = 10;
    while (true) {
        if (statPathZ(path_z)) |st| {
            if ((st.mode & linux.S.IFMT) == linux.S.IFSOCK) return 0;
        }
        const elapsed = nowMs() - start;
        if (elapsed >= timeout_ms) return 1;
        const remain = timeout_ms - elapsed;
        sleepMs(if (step < remain) step else remain);
        if (step == 10) {
            step = 25;
        } else if (step == 25) {
            step = 50;
        }
    }
}

fn formatUtc8Timestamp(epoch_sec: i64, out: *[17]u8) void {
    const local_sec: i64 = epoch_sec + 8 * 3600;
    const z_days: i64 = @divFloor(local_sec, 86400);
    const sod: u64 = @intCast(@mod(local_sec, 86400));

    const z: i64 = z_days + 719468;
    const era: i64 = @divFloor(z, 146097);
    const doe: u64 = @intCast(z - era * 146097);
    const yoe: u64 = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    const y0: i64 = @as(i64, @intCast(yoe)) + era * 400;
    const doy: u64 = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const mp: u64 = (5 * doy + 2) / 153;
    const day: u8 = @intCast(doy - (153 * mp + 2) / 5 + 1);
    const month: u8 = @intCast(if (mp < 10) mp + 3 else mp - 9);
    const year_raw: i64 = y0 + (if (month <= 2) @as(i64, 1) else @as(i64, 0));
    const year: u32 = if (year_raw < 0) 0 else if (year_raw > 9999) 9999 else @intCast(year_raw);

    const hour: u8 = @intCast(sod / 3600);
    const minute: u8 = @intCast((sod % 3600) / 60);
    const second: u8 = @intCast(sod % 60);

    out[0] = @intCast('0' + (year / 1000) % 10);
    out[1] = @intCast('0' + (year / 100) % 10);
    out[2] = @intCast('0' + (year / 10) % 10);
    out[3] = @intCast('0' + year % 10);
    out[4] = @intCast('0' + month / 10);
    out[5] = @intCast('0' + month % 10);
    out[6] = @intCast('0' + day / 10);
    out[7] = @intCast('0' + day % 10);
    out[8] = ' ';
    out[9] = @intCast('0' + hour / 10);
    out[10] = @intCast('0' + hour % 10);
    out[11] = ':';
    out[12] = @intCast('0' + minute / 10);
    out[13] = @intCast('0' + minute % 10);
    out[14] = ':';
    out[15] = @intCast('0' + second / 10);
    out[16] = @intCast('0' + second % 10);
}

fn cmdLog() u8 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(linux.CLOCK.REALTIME, &ts);
    var ts_buf: [17]u8 = undefined;
    formatUtc8Timestamp(@intCast(ts.sec), &ts_buf);

    var buf: [4096]u8 = undefined;
    var pos: usize = 0;
    const open_bracket = "\xe3\x80\x90"; // 【
    const close_prefix = "\xe3\x80\x91: "; // 】: 
    @memcpy(buf[pos .. pos + open_bracket.len], open_bracket);
    pos += open_bracket.len;
    @memcpy(buf[pos .. pos + ts_buf.len], &ts_buf);
    pos += ts_buf.len;
    @memcpy(buf[pos .. pos + close_prefix.len], close_prefix);
    pos += close_prefix.len;

    const raw_argv = std.os.argv;
    var idx: usize = 2;
    while (idx < raw_argv.len) : (idx += 1) {
        const arg = mem.sliceTo(raw_argv[idx], 0);
        if (idx > 2) {
            if (pos >= buf.len) {
                writeAllFd(1, buf[0..pos]);
                pos = 0;
            }
            buf[pos] = ' ';
            pos += 1;
        }
        if (arg.len > buf.len - pos) {
            if (pos > 0) {
                writeAllFd(1, buf[0..pos]);
                pos = 0;
            }
            if (arg.len >= buf.len) {
                writeAllFd(1, arg);
                continue;
            }
        }
        @memcpy(buf[pos .. pos + arg.len], arg);
        pos += arg.len;
    }

    if (pos >= buf.len) {
        writeAllFd(1, buf[0..pos]);
        pos = 0;
    }
    buf[pos] = '\n';
    pos += 1;
    writeAllFd(1, buf[0..pos]);
    return 0;
}

test "parseProcNetTable tcp/udp and local4 wildcard precedence" {
    const sample_tcp =
        "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n" ++
        "   0: 0100007F:5B9F 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 12345 1 0\n" ++
        "   1: 0100007F:5B9F 0100007F:9999 01 00000000:00000000 00:00000000 00000000     0        0 12346 1 0\n";
    const sample_tcp6 =
        "  sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n" ++
        "   0: 00000000000000000000000000000000:5B9F 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 99999 1 0\n" ++
        "   1: 00000000000000000000000000000000:1EE9 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 88888 1 0\n";

    var ports: PortList = .{};
    parsePorts("23455|7913", &ports); // 0x5B9F = 23455, 0x1EE9 = 7913
    var out: [MAX_SOCKETS]SocketEntry = undefined;
    var len: usize = 0;
    parseProcNetTable(sample_tcp, true, &ports, .local4, &out, &len);
    parseProcNetTable(sample_tcp6, true, &ports, .local4, &out, &len);
    filterLocal4Precedence(&out, &len);

    // 23455 IPv6 wildcard (99999) should be shadowed by IPv4 127.0.0.1 (12345); 7913 wildcard (88888) remains.
    try std.testing.expectEqual(@as(usize, 2), len);
    try std.testing.expectEqual(@as(u16, 23455), out[0].port);
    try std.testing.expectEqual(@as(u64, 12345), out[0].inode);
    try std.testing.expectEqual(@as(u16, 7913), out[1].port);
    try std.testing.expectEqual(@as(u64, 88888), out[1].inode);
}

test "cmdline matching helpers" {
    const xray_cmd = "/koolshare/bin/xray\x00run\x00-c\x00/koolshare/ss/xray.json\x00";
    try std.testing.expect(cmdlineHasFlagPair(xray_cmd, "-c", "/koolshare/ss/xray.json"));
    try std.testing.expect(!cmdlineHasFlagPair(xray_cmd, "-c", "/tmp/other.json"));

    const ipt_cmd = "ipt2socks\x00-p\x0023456\x00-l\x003333\x00-b\x000.0.0.0\x00-B\x00::\x00-n\x0010000\x00-R\x00";
    const expected = [_][]const u8{ "-p", "23456", "-l", "3333", "-b", "0.0.0.0", "-B", "::", "-n", "10000", "-R" };
    try std.testing.expect(cmdlineEqualsArgs(ipt_cmd, &expected));
}

test "parsePorts and markUsedPortLine" {
    var pl: PortList = .{};
    parsePorts("53|7913, 23456 3333", &pl);
    try std.testing.expectEqual(@as(usize, 4), pl.len);
    try std.testing.expect(pl.contains(53));
    try std.testing.expect(pl.contains(7913));
    try std.testing.expect(pl.contains(23456));
    try std.testing.expect(pl.contains(3333));

    var used: [8192]u8 = [_]u8{0} ** 8192;
    markUsedPortLine("  0: 00000000:1EE9 00000000:0000 0A 00:00 00:00 00 0 0 100", &used);
    const bit = (@as(u8, 1) << @as(u3, @truncate(@as(u16, 7913))));
    try std.testing.expect((used[7913 >> 3] & bit) != 0);
}

test "parseVmRssKb and parseStatStartTimeTicks" {
    const sample_status =
        "Name:\txray\n" ++
        "VmSize:\t  123456 kB\n" ++
        "VmRSS:\t   51252 kB\n";
    try std.testing.expectEqual(@as(u64, 51252), parseVmRssKb(sample_status));

    const sample_stat = "7731 (xray (1)) S 1 7731 7731 0 -1 4194304 100 0 0 0 10 20 0 0 20 0 8 0 1234500 999 888";
    try std.testing.expectEqual(@as(?u64, 1234500), parseStatStartTimeTicks(sample_stat));
}

test "formatUtc8Timestamp covers epoch, leap day, rollover, and Y2038" {
    var buf: [17]u8 = undefined;

    formatUtc8Timestamp(0, &buf);
    try std.testing.expectEqualStrings("19700101 08:00:00", &buf);

    formatUtc8Timestamp(1709164800, &buf);
    try std.testing.expectEqualStrings("20240229 08:00:00", &buf);

    formatUtc8Timestamp(1709222399, &buf);
    try std.testing.expectEqualStrings("20240229 23:59:59", &buf);

    formatUtc8Timestamp(1709222400, &buf);
    try std.testing.expectEqualStrings("20240301 00:00:00", &buf);

    formatUtc8Timestamp(1797470979, &buf);
    try std.testing.expectEqualStrings("20261217 09:29:39", &buf);

    formatUtc8Timestamp(2147483647, &buf);
    try std.testing.expectEqualStrings("20380119 11:14:07", &buf);

    formatUtc8Timestamp(253402271999, &buf);
    try std.testing.expectEqualStrings("99991231 23:59:59", &buf);
}

test "parseWaitSpec and parsePortsTsvLine" {
    const s1 = parseWaitSpec("tcp4:1053") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(Proto.tcp4, s1.proto);
    try std.testing.expectEqual(@as(u16, 1053), s1.port);

    const s2 = parsePortsTsvLine("3333\tudp\t", 23456) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(Proto.udp, s2.proto);
    try std.testing.expectEqual(@as(u16, 3333), s2.port);

    try std.testing.expect(parsePortsTsvLine("23456\ttcp\t4", 23456) == null);
}
