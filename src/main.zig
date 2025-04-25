const std = @import("std");
const net = std.net;
const posix = std.posix;

const MAX_CON: usize = 32;

pub fn main() !void {
    const address = try net.Address.parseIp4("127.0.0.1", 44444);
    const tpe: u32 = posix.SOCK.STREAM;
    const protocol = posix.IPPROTO.TCP;

    const listener = try posix.socket(address.any.family, tpe, protocol);
    defer posix.close(listener);

    try posix.setsockopt(listener, posix.SOL.SOCKET, posix.SO.REUSEADDR, &std.mem.toBytes(@as(c_int, 1)));
    try posix.bind(listener, &address.any, address.getOsSockLen());
    try posix.listen(listener, MAX_CON);

    var peers: [8]posix.socket_t = [_]posix.socket_t{0}**8;
    var nfds: usize = 0;

    while (true) {
        // connection incoming
        var client_addr: net.Address = undefined;
        var cliend_addr_len: posix.socklen_t = @sizeOf(net.Address);

        const socket = posix.accept(listener, &client_addr.any, &cliend_addr_len, 0) catch |err| {
            std.debug.print("Error: {}\n", .{err});
            continue;
        };

        std.debug.print("Connected {}\n", .{client_addr});
        add_sock(socket, &peers, &nfds) catch |err| {
            std.debug.print("Got error from {}: {}\n", .{client_addr, err});
        };

        print_socks(&peers, nfds);

        // data incoming -- echo
        var buf: [128]u8 = [_]u8{0}**128;
        const b = recv(socket, &buf) catch |err| {
            std.debug.print("Got error from {}: {}\n", .{client_addr, err});
            continue;
        };

        buf[b-1] = 0;
        std.debug.print("Got msg: {s} ({} bytes)\n", .{buf, b});

        send(socket, &buf) catch |err| {
            std.debug.print("Couldn't write to {}'s socket ({})\n", .{client_addr, err});
        };

        rm_sock(nfds-1, &peers, &nfds) catch |err| {
            std.debug.print("Error removing socket {}: {}", .{socket, err});
        };
        print_socks(&peers, nfds);

    }

}

fn print_socks(socks: []posix.socket_t, nfds: usize) void {
    std.debug.print("sockets:", .{});
    for (0..nfds) |i| {
        std.debug.print(" {}", .{socks[i]});
    }
    std.debug.print("\n", .{});
}

fn rm_sock(sock_idx: usize, socks: []posix.socket_t, nfds: *usize) !void {
    if (nfds.* == 0) {
        return error.NoSocksToClose;
    }
    close(socks[sock_idx]) catch |err| {
        return err;
    };
    socks[sock_idx] = socks[nfds.*-1];
    nfds.* -= 1;
}

fn add_sock(sock: posix.socket_t, socks: []posix.socket_t, nfds: *usize) !void {
    if (nfds.* >= MAX_CON) {
        return error.MaxConnectionsReached;
    }
    socks[nfds.*] = sock;
    nfds.* += 1;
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
