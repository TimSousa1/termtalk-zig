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

        defer {
            close(socket) catch |err| std.debug.print("Error: {}", .{err});
        }

        defer std.debug.print("Closing {}\n\n", .{client_addr});

        // echo program
        std.debug.print("Connected {}\n", .{client_addr});


        var buf: [128]u8 = [_]u8{0}**128;
        const b = recv(socket, &buf) catch |err| {
            std.debug.print("Error: {}", .{err});
            continue;
        };

        buf[b-1] = 0;
        std.debug.print("Got msg: {s} ({} bytes)\n", .{buf, b});

        send(socket, &buf) catch |err| {
            std.debug.print("Couldn't write to socket ({})\n", .{err});
        };

    }

}


fn close(sock: posix.socket_t) !void {
        const ret = std.os.linux.close(sock);
        if (ret != 0) {
            return error.UnableToCloseSock;
        }
}

// sending and receiving data
fn send(sock: posix.socket_t, msg: []u8) !void {
    var written: usize = 0;
    while (written < msg.len) {
        const b = posix.write(sock, msg[written..]) catch |err| {
            return err;
        };
        if (b == 0) return error.Terminated;
        written += b;
    }
    std.debug.print("Wrote {} bytes\n", .{written});
}

// TODO: check if `posix.read` always retrieves all
// the bytes to be read
fn recv(sock: posix.socket_t, buf: []u8) !usize {
    const b = posix.read(sock, buf) catch |err| return err;
    if (b == 0) return error.Terminated;
    return b;
}
