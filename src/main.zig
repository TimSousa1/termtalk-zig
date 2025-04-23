const std = @import("std");
const net = std.net;
const posix = std.posix;

const MAX_CON = 32;

pub fn main() !void {
    const address = try net.Address.parseIp4("127.0.0.1", 44444);
    const tpe: u32 = posix.SOCK.STREAM;
    const protocol = posix.IPPROTO.TCP;

    const listener = try posix.socket(address.any.family, tpe, protocol);
    defer posix.close(listener);

    try posix.setsockopt(listener, posix.SOL.SOCKET, posix.SO.REUSEADDR, &std.mem.toBytes(@as(c_int, 1)));
    try posix.bind(listener, &address.any, address.getOsSockLen());
    try posix.listen(listener, MAX_CON);

    while (true) {
        var client_addr: net.Address = undefined;
        var cliend_addr_len: posix.socklen_t = @sizeOf(net.Address);

        const socket = posix.accept(listener, &client_addr.any, &cliend_addr_len, 0) catch |err| {
            std.debug.print("Error: {}\n", .{err});
            continue;
        };

        defer posix.close(socket);
        defer std.debug.print("Closing {}\n\n", .{client_addr});

        std.debug.print("Connected {}\n", .{client_addr});

        write(socket, "see ya later aligator!") catch |err| {
            std.debug.print("Couldn't write to socket ({})", .{err});
        };

    }

}

fn write(sock: posix.socket_t, msg: []const u8) !void {
    var written: usize = 0;
    while (written < msg.len) {
        const b = try posix.write(sock, msg[written..]);
        if (b == 0) return error.Terminated;
        written += b;
    }
    std.debug.print("Wrote {} bytes\n", .{written});
}
