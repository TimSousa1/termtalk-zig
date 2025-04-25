const std = @import("std");
const io = std.io;
const net = std.net;
const posix = std.posix;

const MAX_CON: usize = 8;

pub fn main() !void {
    const address = try net.Address.parseIp4("127.0.0.1", 44444);
    const tpe: u32 = posix.SOCK.STREAM;
    const protocol = posix.IPPROTO.TCP;

    const listener = try posix.socket(address.any.family, tpe, protocol);
    defer {
        close(listener) catch |err| {
            std.debug.print("Couldn't close listener! {}\n", .{err});
        };
    }

    try posix.setsockopt(listener, posix.SOL.SOCKET, posix.SO.REUSEADDR, &std.mem.toBytes(@as(c_int, 1)));
    try posix.bind(listener, &address.any, address.getOsSockLen());
    try posix.listen(listener, MAX_CON);

    var peers: [MAX_CON]posix.socket_t = [_]posix.socket_t{0}**MAX_CON;
    var n_peers: usize = 0;

    var fds: [MAX_CON+2]posix.pollfd = undefined;
    defer close_peers(&peers, n_peers);

    var filler: posix.pollfd = undefined;
    filler.fd = -1;
    filler.events = 0;
    filler.revents = 0;

    while (true) {

        // reset all
        @memset(&fds, filler);

        // re-populate
        fds[0].fd = posix.STDIN_FILENO;
        fds[0].events = posix.POLL.IN;

        fds[1].fd = listener;
        fds[1].events = posix.POLL.IN;

        // populate pollfd
        for (2..n_peers+2) |i| {
            fds[i].fd = peers[i-2];
            fds[i].events = posix.POLL.IN;
        }

        _ = posix.poll(&fds, 5) catch |err| {
            std.debug.print("poll error: {}", .{err});
            return; // exit
        };

        for (0..n_peers+2) |i| {
            if (fds[i].revents == 0) {
                continue;
            }
            else if (fds[i].revents != posix.POLL.IN) {
                if (i < 2) {
                    @panic("listener/stdin broke!");
                }
                if (i >= 2) {
                    std.debug.print("Removing {}!\n", .{fds[i]});
                    rm_sock(i, &peers, &n_peers) catch |err| {
                        std.debug.print("Error removing socket: {}", .{err});
                    };
                }
            }

            else if (i == 0) {
                var buf: [128]u8 = [_]u8{0}**128;
                const b = posix.read(posix.STDIN_FILENO, &buf) catch |err| {
                    std.debug.print("Error reading from stdin! Error: {}\n", .{err});
                    continue;
                };

                if (std.zig.c_builtins.__builtin_strcmp(&buf, "exit\n") == 0) {
                    std.debug.print("Exiting..\n", .{});
                    return;
                }

                std.debug.print("Read {} bytes from stdin!\n", .{b});
                print_socks(&peers, n_peers);
            }

            else if (i == 1) {
                // TODO: save address to array
                // connection incoming
                var client_addr: net.Address = undefined;
                var cliend_addr_len: posix.socklen_t = @sizeOf(net.Address);

                const socket = posix.accept(listener, &client_addr.any, &cliend_addr_len, 0) catch |err| {
                    std.debug.print("Error: {}\n", .{err});
                    continue;
                };

                std.debug.print("Connected {}\n", .{client_addr});
                add_sock(socket, &peers, &n_peers) catch |err| {
                    std.debug.print("Got error from {}: {}\n", .{client_addr, err});
                };
            }

            else {
                // data incoming -- echo
                std.debug.print("data incoming from {}\n", .{fds[i]});
                var buf: [128]u8 = [_]u8{0}**128;
                const b = recv(fds[i].fd, &buf) catch |err| {
                    std.debug.print("Got error from {}: {}\n", .{fds[i].fd, err});
                    rm_sock(i-2, &peers, &n_peers) catch |e| {
                        std.debug.print("Couldn't remove socket {}: {}", .{fds[i].fd, e});
                    };
                    continue;
                };

                // buf[b-1] = 0;
                std.debug.print("Got msg: {s} ({} bytes)\n", .{buf, b});

                send(fds[i].fd, &buf) catch |err| {
                    std.debug.print("Couldn't write to {}'s socket ({})\n", .{fds[i].fd, err});
                };
            }
        }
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

// WARNING: ignores all errors!
fn close_peers(socks: []posix.socket_t, nfds: usize) void {
    for (0..nfds) |i| {
        close(socks[i]) catch {};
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
