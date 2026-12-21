//! Strict, read-only inventory for the fixed shunt pool. Unreadable owners
//! remain occupied. Never infer ownership from a program name or PID alone.
const std = @import("std");
const proc = @import("main.zig");
const mem = std.mem;
const Text = []const u8;
const first = 3341;
const last = 3399;
const incomplete = error.IncompleteScan;

const Identity = struct {
    pid: i32,
    start: u64,
    dev: u64,
    ino: u64,

    fn live(pid: i32) ?Identity {
        const before = proc.readProcStatInfo(pid) orelse return null;
        var path: [64]u8 = undefined;
        const name = std.fmt.bufPrintZ(&path, "/proc/{d}/exe", .{pid}) catch return null;
        const stat = proc.statPathZ(name.ptr) orelse return null;
        const after = proc.readProcStatInfo(pid) orelse return null;
        if (before.start_time != after.start_time or after.state == 'Z') return null;
        return .{ .pid = pid, .start = after.start_time, .dev = stat.dev, .ino = stat.ino };
    }

    fn expected(args: []const Text) !?Identity {
        if (args.len == 0) return null;
        if (args.len != 4 or !mem.eql(u8, args[0], "--owner") or !std.fs.path.isAbsolute(args[3])) return error.InvalidOwner;
        const pid = try std.fmt.parseInt(i32, args[1], 10);
        const start = try std.fmt.parseUnsigned(u64, args[2], 10);
        if (pid <= 1 or start == 0) return error.InvalidOwner;
        var path: [std.fs.max_path_bytes]u8 = undefined;
        const name = try std.fmt.bufPrintZ(&path, "{s}", .{args[3]});
        const stat = proc.statPathZ(name.ptr) orelse return error.InvalidOwner;
        return .{ .pid = pid, .start = start, .dev = stat.dev, .ino = stat.ino };
    }
};

const Socket = struct {
    port: u16,
    proto: Text,
    wildcard: bool,
    inode: u64,
    owner: ?Identity = null,
    shared: bool = false,

    fn owned(self: Socket, expected: ?Identity) bool {
        return !self.shared and self.owner != null and std.meta.eql(self.owner, expected);
    }
};

const Inventory = struct {
    rows: [512]Socket = undefined,
    len: usize = 0,
    // One bit per port, even if thousands of old connections are draining.
    draining: std.StaticBitSet(last - first + 1) = .initEmpty(),

    fn add(self: *Inventory, proto: Text, line: Text) !void {
        var it = mem.tokenizeAny(u8, line, " \r\t");
        _ = it.next() orelse return incomplete;
        const addr = it.next() orelse return incomplete;
        const colon = mem.lastIndexOfScalar(u8, addr, ':') orelse return incomplete;
        const port = try std.fmt.parseInt(u16, addr[colon + 1 ..], 16);
        const dedicated = port >= first and port <= last;
        if (!dedicated and port != 53 and port != 10085 and port != 23456 and
            !(port >= 3333 and port <= 3335) and !(port >= 7913 and port <= 7933)) return;
        const remote = it.next() orelse return incomplete;
        const state = it.next() orelse return incomplete;
        const listener = if (proto[0] == 't') mem.eql(u8, state, "0A") else mem.eql(u8, state, "07") and mem.endsWith(u8, remote, ":0000");
        if (!listener) {
            if (dedicated) self.draining.set(port - first);
            return;
        }
        for (0..5) |_| _ = it.next() orelse return incomplete;
        const inode = try std.fmt.parseInt(u64, it.next() orelse return incomplete, 10);
        if (self.len == self.rows.len) return incomplete;
        self.rows[self.len] = .{ .port = port, .proto = proto, .wildcard = mem.allEqual(u8, addr[0..colon], '0'), .inode = inode };
        self.len += 1;
    }

    fn readTable(self: *Inventory, comptime proto: Text, comptime path: Text) !void {
        const f = try std.fs.openFileAbsolute(path, .{});
        defer f.close();
        var buf: [8192]u8 = undefined;
        var reader = f.readerStreaming(&buf);
        const r = &reader.interface;
        const header = try r.takeDelimiter('\n') orelse return incomplete;
        if (mem.indexOf(u8, header, "local_address") == null) return incomplete;
        while (try r.takeDelimiter('\n')) |line| try self.add(proto, line);
    }

    fn owners(self: *Inventory) !void {
        if (self.len == 0) return;
        var root = try std.fs.openDirAbsolute("/proc", .{ .iterate = true });
        defer root.close();
        var entries = root.iterate();
        while (try entries.next()) |entry| {
            const pid = std.fmt.parseInt(i32, entry.name, 10) catch continue;
            if (pid <= 0) continue;
            var path: [64]u8 = undefined;
            var dir = root.openDir(try std.fmt.bufPrint(&path, "{d}/fd", .{pid}), .{ .iterate = true }) catch continue;
            defer dir.close();
            var it = dir.iterate();
            var identity: ?Identity = null;
            while (try it.next()) |fd| {
                var buf: [96]u8 = undefined;
                const target = dir.readLink(fd.name, &buf) catch continue;
                if (!mem.startsWith(u8, target, "socket:[") or !mem.endsWith(u8, target, "]")) continue;
                const inode = std.fmt.parseInt(u64, target[8 .. target.len - 1], 10) catch continue;
                for (self.rows[0..self.len]) |*row| {
                    if (inode == 0 or row.inode != inode) continue;
                    if (identity == null) identity = Identity.live(pid);
                    // Re-read the FD across the identity lookup. An exec or
                    // a replaced PID must not inherit another worker's claim.
                    var again: [96]u8 = undefined;
                    const link = dir.readLink(fd.name, &again) catch "";
                    if (identity == null or !mem.eql(u8, target, link) or !std.meta.eql(identity, Identity.live(pid)) or
                        (row.owner != null and !std.meta.eql(row.owner, identity))) row.shared = true;
                    row.owner = identity;
                }
            }
        }
    }
};

const OwnerStatus = enum { unspecified, missing, start_mismatch, exe_mismatch, verified };

fn ownerStatus(expected: ?Identity) OwnerStatus {
    const id = expected orelse return .unspecified;
    const current = Identity.live(id.pid) orelse return .missing;
    if (current.start != id.start) return .start_mismatch;
    if (current.dev != id.dev or current.ino != id.ino) return .exe_mismatch;
    return .verified;
}

pub fn run(args: []const Text) !void {
    const expected = try Identity.expected(args);
    var inv = Inventory{};
    try inv.readTable("tcp4", "/proc/net/tcp");
    try inv.readTable("tcp6", "/proc/net/tcp6");
    try inv.readTable("udp4", "/proc/net/udp");
    try inv.readTable("udp6", "/proc/net/udp6");
    try inv.owners();
    const status = ownerStatus(expected);
    const valid = status == .verified;
    var buf: [1024]u8 = undefined;
    var writer = std.fs.File.stdout().writerStreaming(&buf);
    const out = &writer.interface;
    try out.print("{{\"ownerValid\":{},\"ownerStatus\":\"{s}\",\"rows\":[", .{ valid, @tagName(status) });
    for (inv.rows[0..inv.len], 0..) |row, i| {
        if (i != 0) try out.writeByte(',');
        const id = row.owner orelse Identity{ .pid = 0, .start = 0, .ino = 0, .dev = 0 };
        try out.print(
            "{{\"port\":{d},\"proto\":\"{s}\",\"wildcard\":{},\"inode\":\"{d}\",\"pid\":{d},\"start\":\"{d}\",\"exe\":\"{d}:{d}\",\"owned\":{}}}",
            .{ row.port, row.proto, row.wildcard, row.inode, id.pid, id.start, id.dev, id.ino, valid and row.owned(expected) },
        );
    }
    try out.writeAll("],\"draining\":[");
    var ports = inv.draining.iterator(.{});
    var comma = false;
    while (ports.next()) |index| {
        if (comma) try out.writeByte(',');
        try out.print("{d}", .{first + index});
        comma = true;
    }
    try out.writeAll("]}\n");
    try out.flush();
}

test "connected sockets drain, UDP wildcard and unrelated same PID are not reusable" {
    var inv = Inventory{};
    try inv.add("tcp4", "1: 0100007F:0D0D 0100007F:9123 01 0 0 0 0 0 77");
    try inv.add("udp6", "2: 00000000000000000000000000000000:0D47 0000:0000 07 0 0 0 0 0 123");
    try std.testing.expect(inv.draining.isSet(0));
    const a = Identity{ .pid = 13, .start = 42, .dev = 1, .ino = 11 };
    var row = inv.rows[0];
    row.owner = a;
    try std.testing.expect(row.port == 3399 and row.wildcard and row.owned(a));
    var reused = a;
    reused.start += 1;
    try std.testing.expect(!row.owned(reused));
    reused = a;
    reused.ino += 1;
    try std.testing.expect(!row.owned(reused));
    row.shared = true;
    try std.testing.expect(!row.owned(a));
}
