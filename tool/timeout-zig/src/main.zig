const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const mem = std.mem;
const posix = std.posix;
const linux = std.os.linux;

const version = build_options.version;
const DEFAULT_PATH = "/koolshare/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";

const EXIT_TIMEOUT: u8 = 124;
const EXIT_INTERNAL: u8 = 125;
const EXIT_CANNOT_INVOKE: u8 = 126;
const EXIT_NOT_FOUND: u8 = 127;

var wake_wr_fd: posix.fd_t = -1;
var forwarded_sig = std.atomic.Value(u8).init(0);

fn onSignal(sig: i32) callconv(.c) void {
    if (sig != linux.SIG.CHLD and sig > 0 and sig < 128) {
        _ = forwarded_sig.cmpxchgStrong(0, @intCast(sig), .acq_rel, .monotonic);
    }
    const fd = wake_wr_fd;
    if (fd >= 0) {
        const b = [1]u8{1};
        _ = linux.write(fd, &b, 1);
    }
}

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

fn printUsage() void {
    writeAllFd(
        1,
        "Usage: timeout-zig [OPTION] DURATION COMMAND [ARG]...\n" ++
            "Run COMMAND and kill it if still running after DURATION.\n\n" ++
            "Options:\n" ++
            "  -s, --signal=SIG        signal to send on timeout (default TERM)\n" ++
            "  -k, --kill-after=DUR    send KILL if still running after DUR\n" ++
            "  -t DUR                  BusyBox-style duration option\n" ++
            "      --foreground        do not create a separate process group\n" ++
            "      --preserve-status   exit with COMMAND status on timeout\n" ++
            "  -V, --version           show version\n" ++
            "  -h, --help              show help\n",
    );
}

fn parseSignal(raw: []const u8) ?u8 {
    if (raw.len == 0) return null;
    if (std.fmt.parseUnsigned(u8, raw, 10)) |num| {
        if (num >= 1 and num < 64) return num;
        return null;
    } else |_| {}

    var s = raw;
    if (s.len > 3 and
        std.ascii.toUpper(s[0]) == 'S' and
        std.ascii.toUpper(s[1]) == 'I' and
        std.ascii.toUpper(s[2]) == 'G')
    {
        s = s[3..];
    }

    const Entry = struct { name: []const u8, sig: u8 };
    const table = [_]Entry{
        .{ .name = "HUP", .sig = linux.SIG.HUP },
        .{ .name = "INT", .sig = linux.SIG.INT },
        .{ .name = "QUIT", .sig = linux.SIG.QUIT },
        .{ .name = "KILL", .sig = linux.SIG.KILL },
        .{ .name = "USR1", .sig = linux.SIG.USR1 },
        .{ .name = "USR2", .sig = linux.SIG.USR2 },
        .{ .name = "PIPE", .sig = linux.SIG.PIPE },
        .{ .name = "ALRM", .sig = linux.SIG.ALRM },
        .{ .name = "TERM", .sig = linux.SIG.TERM },
        .{ .name = "CONT", .sig = linux.SIG.CONT },
        .{ .name = "STOP", .sig = linux.SIG.STOP },
    };
    for (table) |e| {
        if (std.ascii.eqlIgnoreCase(s, e.name)) return e.sig;
    }
    return null;
}

/// Pure-integer duration parser returning milliseconds.
/// Supports decimals (e.g. "0.25", ".5", "1.5s") and suffixes: s, m, h, d.
/// Returns null on invalid input; returns 0 for "0" (disables timeout per GNU spec).
fn parseDurationMs(raw: []const u8) ?u64 {
    if (raw.len == 0) return null;

    var s = raw;
    var unit_ms: u64 = 1000;
    const last = s[s.len - 1];
    if (!std.ascii.isDigit(last) and last != '.') {
        unit_ms = switch (last) {
            's', 'S' => 1000,
            'm', 'M' => 60 * 1000,
            'h', 'H' => 3600 * 1000,
            'd', 'D' => 86400 * 1000,
            else => return null,
        };
        s = s[0 .. s.len - 1];
        if (s.len == 0) return null;
    }

    var whole: u64 = 0;
    var frac_num: u64 = 0;
    var frac_den: u64 = 1;
    var seen_dot = false;
    var seen_digit = false;

    for (s) |c| {
        if (c == '.') {
            if (seen_dot) return null;
            seen_dot = true;
            continue;
        }
        if (!std.ascii.isDigit(c)) return null;
        seen_digit = true;
        const d: u64 = c - '0';
        if (!seen_dot) {
            whole = std.math.mul(u64, whole, 10) catch return null;
            whole = std.math.add(u64, whole, d) catch return null;
        } else if (frac_den < 1_000_000_000) {
            frac_num = frac_num * 10 + d;
            frac_den *= 10;
        }
    }
    if (!seen_digit) return null;

    const whole_ms = std.math.mul(u64, whole, unit_ms) catch return null;
    const frac_scaled = std.math.mul(u64, frac_num, unit_ms) catch return null;
    const frac_ms = (frac_scaled + (frac_den / 2)) / frac_den;
    const total = std.math.add(u64, whole_ms, frac_ms) catch return null;
    if (total == 0 and (whole > 0 or frac_num > 0)) return 1;
    return total;
}

fn nowMs() i64 {
    const ts = posix.clock_gettime(.MONOTONIC) catch return 0;
    return @as(i64, ts.sec) * 1000 + @divTrunc(ts.nsec, std.time.ns_per_ms);
}

fn installSigHandler(sig: u8, handler: *const fn (i32) callconv(.c) void) void {
    const act = posix.Sigaction{
        .handler = .{ .handler = handler },
        .mask = posix.sigemptyset(),
        .flags = linux.SA.RESTART,
    };
    posix.sigaction(sig, &act, null);
}

fn resetSigHandler(sig: u8) void {
    const act = posix.Sigaction{
        .handler = .{ .handler = posix.SIG.DFL },
        .mask = posix.sigemptyset(),
        .flags = 0,
    };
    posix.sigaction(sig, &act, null);
}

fn setPgid(pid: linux.pid_t, pgid: linux.pid_t) void {
    _ = linux.syscall2(.setpgid, @bitCast(@as(isize, pid)), @bitCast(@as(isize, pgid)));
}

fn getPathEnv() []const u8 {
    for (std.os.environ) |entry| {
        const slice = mem.sliceTo(entry, 0);
        if (mem.startsWith(u8, slice, "PATH=")) {
            return slice[5..];
        }
    }
    return DEFAULT_PATH;
}

fn execvpDirect(cmd_z: [*:0]const u8, argv_ptr: [*:null]const ?[*:0]const u8, envp_ptr: [*:null]const ?[*:0]const u8) noreturn {
    const cmd = mem.sliceTo(cmd_z, 0);
    if (cmd.len == 0) linux.exit_group(EXIT_NOT_FOUND);

    if (mem.indexOfScalar(u8, cmd, '/') != null) {
        const rc = linux.execve(cmd_z, argv_ptr, envp_ptr);
        const err = linux.E.init(rc);
        linux.exit_group(if (err == .NOENT) EXIT_NOT_FOUND else EXIT_CANNOT_INVOKE);
    }

    const path_env = getPathEnv();
    var path_buf: [4096]u8 = undefined;
    var saw_access = false;

    var start: usize = 0;
    while (start <= path_env.len) {
        const sep = mem.indexOfScalarPos(u8, path_env, start, ':') orelse path_env.len;
        const dir = path_env[start..sep];
        start = sep + 1;

        const prefix = if (dir.len == 0) "." else dir;
        const need_slash = prefix[prefix.len - 1] != '/';
        const total = prefix.len + (if (need_slash) @as(usize, 1) else 0) + cmd.len;
        if (total + 1 <= path_buf.len) {
            @memcpy(path_buf[0..prefix.len], prefix);
            var pos = prefix.len;
            if (need_slash) {
                path_buf[pos] = '/';
                pos += 1;
            }
            @memcpy(path_buf[pos..][0..cmd.len], cmd);
            path_buf[pos + cmd.len] = 0;
            const cand: [*:0]const u8 = path_buf[0 .. pos + cmd.len :0];
            const rc = linux.execve(cand, argv_ptr, envp_ptr);
            const err = linux.E.init(rc);
            if (err == .ACCES or err == .NOEXEC or err == .PERM or err == .ISDIR) {
                saw_access = true;
            }
        }
        if (sep == path_env.len) break;
    }

    linux.exit_group(if (saw_access) EXIT_CANNOT_INVOKE else EXIT_NOT_FOUND);
}

fn sendSignalTarget(pid: linux.pid_t, foreground: bool, sig: u8) void {
    const target: linux.pid_t = if (foreground) pid else -pid;
    _ = linux.kill(target, sig);
}

fn waitNoHang(pid: linux.pid_t, status: *u32) isize {
    const rc = linux.waitpid(pid, status, linux.W.NOHANG);
    return @bitCast(rc);
}

fn drainPipe(fd: posix.fd_t) void {
    var buf: [64]u8 = undefined;
    while (true) {
        const rc = linux.read(fd, &buf, buf.len);
        const signed: isize = @bitCast(rc);
        if (signed <= 0) break;
    }
}

pub fn main() u8 {
    const argv = std.os.argv;
    var sig: u8 = linux.SIG.TERM;
    var kill_after_ms: u64 = 0;
    var duration_ms: ?u64 = null;
    var foreground = false;
    var preserve_status = false;

    var i: usize = 1;
    while (i < argv.len) {
        const arg = mem.sliceTo(argv[i], 0);
        if (mem.eql(u8, arg, "--")) {
            i += 1;
            break;
        }
        if (mem.eql(u8, arg, "--version") or mem.eql(u8, arg, "-V") or mem.eql(u8, arg, "-v")) {
            writeAllFd(1, version ++ "\n");
            return 0;
        }
        if (mem.eql(u8, arg, "--help") or mem.eql(u8, arg, "-h")) {
            printUsage();
            return 0;
        }
        if (mem.eql(u8, arg, "--foreground")) {
            foreground = true;
            i += 1;
            continue;
        }
        if (mem.eql(u8, arg, "--preserve-status")) {
            preserve_status = true;
            i += 1;
            continue;
        }
        if (mem.eql(u8, arg, "-s") or mem.eql(u8, arg, "--signal")) {
            i += 1;
            if (i >= argv.len) return EXIT_INTERNAL;
            sig = parseSignal(mem.sliceTo(argv[i], 0)) orelse return EXIT_INTERNAL;
            i += 1;
            continue;
        }
        if (mem.startsWith(u8, arg, "--signal=")) {
            sig = parseSignal(arg["--signal=".len..]) orelse return EXIT_INTERNAL;
            i += 1;
            continue;
        }
        if (mem.startsWith(u8, arg, "-s") and arg.len > 2) {
            sig = parseSignal(arg[2..]) orelse return EXIT_INTERNAL;
            i += 1;
            continue;
        }
        if (mem.eql(u8, arg, "-k") or mem.eql(u8, arg, "--kill-after")) {
            i += 1;
            if (i >= argv.len) return EXIT_INTERNAL;
            kill_after_ms = parseDurationMs(mem.sliceTo(argv[i], 0)) orelse return EXIT_INTERNAL;
            i += 1;
            continue;
        }
        if (mem.startsWith(u8, arg, "--kill-after=")) {
            kill_after_ms = parseDurationMs(arg["--kill-after=".len..]) orelse return EXIT_INTERNAL;
            i += 1;
            continue;
        }
        if (mem.startsWith(u8, arg, "-k") and arg.len > 2) {
            kill_after_ms = parseDurationMs(arg[2..]) orelse return EXIT_INTERNAL;
            i += 1;
            continue;
        }
        if (mem.eql(u8, arg, "-t")) {
            i += 1;
            if (i >= argv.len) return EXIT_INTERNAL;
            duration_ms = parseDurationMs(mem.sliceTo(argv[i], 0)) orelse return EXIT_INTERNAL;
            i += 1;
            continue;
        }
        if (mem.startsWith(u8, arg, "-t") and arg.len > 2) {
            duration_ms = parseDurationMs(arg[2..]) orelse return EXIT_INTERNAL;
            i += 1;
            continue;
        }
        if (arg.len > 0 and arg[0] == '-') {
            return EXIT_INTERNAL;
        }
        break;
    }

    if (duration_ms == null) {
        if (i >= argv.len) return EXIT_INTERNAL;
        duration_ms = parseDurationMs(mem.sliceTo(argv[i], 0)) orelse return EXIT_INTERNAL;
        i += 1;
    }
    if (i >= argv.len) return EXIT_INTERNAL;

    const dur_ms = duration_ms.?;

    // Self-pipe for race-free immediate wakeup on SIGCHLD and forwarded signals
    const pipe_fds = posix.pipe2(.{ .NONBLOCK = true, .CLOEXEC = true }) catch return EXIT_INTERNAL;
    defer posix.close(pipe_fds[0]);
    defer posix.close(pipe_fds[1]);
    wake_wr_fd = pipe_fds[1];

    installSigHandler(linux.SIG.CHLD, onSignal);
    installSigHandler(linux.SIG.TERM, onSignal);
    installSigHandler(linux.SIG.INT, onSignal);
    installSigHandler(linux.SIG.HUP, onSignal);
    installSigHandler(linux.SIG.ALRM, onSignal);

    const pid = posix.fork() catch return EXIT_INTERNAL;
    if (pid == 0) {
        if (!foreground) setPgid(0, 0);
        resetSigHandler(linux.SIG.CHLD);
        resetSigHandler(linux.SIG.TERM);
        resetSigHandler(linux.SIG.INT);
        resetSigHandler(linux.SIG.HUP);
        resetSigHandler(linux.SIG.ALRM);
        // Build null-terminated argv slice pointing directly into os.argv[i..]
        const child_argv: [*:null]const ?[*:0]const u8 = @ptrCast(argv.ptr + i);
        const child_envp: [*:null]const ?[*:0]const u8 = @ptrCast(std.os.environ.ptr);
        execvpDirect(argv[i], child_argv, child_envp);
    }

    if (!foreground) setPgid(pid, pid);

    const deadline: i64 = if (dur_ms > 0) nowMs() + @as(i64, @intCast(@min(dur_ms, @as(u64, std.math.maxInt(i64) / 2)))) else 0;
    var kill_deadline: i64 = 0;
    var timed_out = false;
    var sent_kill = false;
    var status: u32 = 0;

    while (true) {
        const r = waitNoHang(pid, &status);
        if (r == pid) break;
        if (r < 0) {
            const err = linux.E.init(@bitCast(r));
            if (err != .INTR) break;
            continue;
        }

        const fsig = forwarded_sig.swap(0, .acq_rel);
        if (fsig != 0) {
            sendSignalTarget(pid, foreground, fsig);
        }

        const now = nowMs();
        if (deadline > 0 and !timed_out and now >= deadline) {
            timed_out = true;
            sendSignalTarget(pid, foreground, sig);
            if (sig == linux.SIG.KILL) sent_kill = true;
            if (kill_after_ms > 0 and !sent_kill) {
                kill_deadline = now + @as(i64, @intCast(@min(kill_after_ms, @as(u64, std.math.maxInt(i64) / 2))));
            }
        }
        if (timed_out and kill_deadline > 0 and !sent_kill and now >= kill_deadline) {
            sent_kill = true;
            sendSignalTarget(pid, foreground, linux.SIG.KILL);
        }

        var poll_ms: i32 = -1;
        if (!timed_out and deadline > 0) {
            const left = deadline - now;
            poll_ms = if (left <= 0) 0 else @intCast(@min(left, std.math.maxInt(i32)));
        } else if (timed_out and kill_deadline > 0 and !sent_kill) {
            const left = kill_deadline - now;
            poll_ms = if (left <= 0) 0 else @intCast(@min(left, std.math.maxInt(i32)));
        }

        var pfds = [1]posix.pollfd{.{
            .fd = pipe_fds[0],
            .events = posix.POLL.IN,
            .revents = 0,
        }};
        _ = posix.poll(&pfds, poll_ms) catch {};
        if ((pfds[0].revents & posix.POLL.IN) != 0) {
            drainPipe(pipe_fds[0]);
        }
    }

    if (timed_out) {
        if (sent_kill and !preserve_status) return 128 + linux.SIG.KILL;
        if (!preserve_status) return EXIT_TIMEOUT;
    }

    if (linux.W.IFEXITED(status)) return linux.W.EXITSTATUS(status);
    if (linux.W.IFSIGNALED(status)) return @truncate(128 +% linux.W.TERMSIG(status));
    return EXIT_INTERNAL;
}

test "parseDurationMs parses integers, decimals, and units" {
    try std.testing.expectEqual(@as(?u64, 0), parseDurationMs("0"));
    try std.testing.expectEqual(@as(?u64, 5000), parseDurationMs("5"));
    try std.testing.expectEqual(@as(?u64, 5000), parseDurationMs("5s"));
    try std.testing.expectEqual(@as(?u64, 250), parseDurationMs("0.25"));
    try std.testing.expectEqual(@as(?u64, 500), parseDurationMs(".5s"));
    try std.testing.expectEqual(@as(?u64, 90_000), parseDurationMs("1.5m"));
    try std.testing.expectEqual(@as(?u64, 3_600_000), parseDurationMs("1h"));
    try std.testing.expectEqual(@as(?u64, 86_400_000), parseDurationMs("1d"));
    try std.testing.expectEqual(@as(?u64, null), parseDurationMs(""));
    try std.testing.expectEqual(@as(?u64, null), parseDurationMs("-1"));
    try std.testing.expectEqual(@as(?u64, null), parseDurationMs("abc"));
    try std.testing.expectEqual(@as(?u64, null), parseDurationMs("1.2.3"));
}

test "parseSignal parses names and numbers" {
    try std.testing.expectEqual(@as(?u8, linux.SIG.TERM), parseSignal("TERM"));
    try std.testing.expectEqual(@as(?u8, linux.SIG.TERM), parseSignal("sigterm"));
    try std.testing.expectEqual(@as(?u8, linux.SIG.KILL), parseSignal("9"));
    try std.testing.expectEqual(@as(?u8, linux.SIG.INT), parseSignal("INT"));
    try std.testing.expectEqual(@as(?u8, null), parseSignal("0"));
    try std.testing.expectEqual(@as(?u8, null), parseSignal("NOPE"));
}
