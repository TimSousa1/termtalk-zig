const std = @import("std");
const io = std.io;
const net = std.net;
const posix = std.posix;

const MAX_CON: usize = 8;

const Peer = struct {
    fd: posix.socket_t,
    addr: net.Address,
};

const cmd = enum {help, exit, list, connect};

pub fn main() !void {
    const address = try net.Address.parseIp4("127.0.0.1", 44445);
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

    std.debug.print("listening on {}\n", .{address});

    var peers: [MAX_CON]Peer = undefined;

    var peer_filler: Peer = undefined;
    peer_filler.fd = 0;
    peer_filler.addr = try net.Address.parseIp4("0.0.0.0", 0);

    @memset(&peers, peer_filler);

    var n_peers: usize = 0;

    var fds: [MAX_CON+2]posix.pollfd = undefined;
    defer close_peers(&peers, n_peers);

    var fd_filler: posix.pollfd = undefined;
    fd_filler.fd = -1;
    fd_filler.events = 0;
    fd_filler.revents = 0;

    while (true) {

        // reset all
        @memset(&fds, fd_filler);

        // re-populate
        fds[0].fd = posix.STDIN_FILENO;
        fds[0].events = posix.POLL.IN;

        fds[1].fd = listener;
        fds[1].events = posix.POLL.IN;

        // populate pollfd
        for (2..n_peers+2) |i| {
            fds[i].fd = peers[i-2].fd;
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

                if (buf[0] == '/') {
                    const c = check_cmd(&buf) catch |err| {
                        std.debug.print("{}", .{err});
                        print_help_cmds() catch |e| {
                            std.debug.print("stdout error: {}\n", .{e});
                        };
                        continue;
                    };

                    switch (c) {
                        cmd.exit => {
                            std.debug.print("Exiting..\n", .{});
                            return;
                        },
                        cmd.list => print_peers(&peers, n_peers),
                        cmd.help => print_help_cmds() catch |err| {
                            std.debug.print("stdout error: {}\n", .{err});
                        },
                        cmd.connect => {
                            const addr_i = strchr(' ', &buf) catch |err| {
                                std.debug.print("{}\n", .{err});
                                continue;
                            };
                            const addr = buf[addr_i+1..]; // TODO: check size
                            connect(addr, &peers, &n_peers) catch |err| {
                                std.debug.print("{}\n", .{err});
                            };
                        }
                    }

                }

                std.debug.print("Read {} bytes from stdin!\n", .{b});
                send_to_peers(&buf, &peers, n_peers);

            }

            else if (i == 1) {
                // connection incoming
                var p: Peer = undefined;
                var cliend_addr_len: posix.socklen_t = @sizeOf(net.Address);

                p.fd = posix.accept(listener, &p.addr.any, &cliend_addr_len, 0) catch |err| {
                    std.debug.print("Error: {}\n", .{err});
                    continue;
                };

                var buf: [24+" connected.\n".len]u8 = [_]u8{0}**(24+" connected.\n".len);
                _ = std.fmt.bufPrint(&buf, "{} connected.\n", .{p.addr}) catch |err| {
                    // if the user wasn't warned, disconnect!
                    std.debug.print("Couldn't format buf: {}\n", .{err});
                    close(p.fd) catch |e| {
                        std.debug.print("Couldn't close {}: {}\n", .{p.addr, e});
                    };
                    continue;
                };
                io.getStdOut().writeAll(&buf) catch |err| {
                    // if the user wasn't warned, disconnect!
                    std.debug.print("Couldn't format buf: {}\n", .{err});
                    close(p.fd) catch |e| {
                        std.debug.print("Couldn't close {}: {}\n", .{p.addr, e});
                    };
                    continue;
                };
                std.debug.print("Connected {}\n", .{p.addr});
                add_sock(p, &peers, &n_peers) catch |err| {
                    std.debug.print("Got error from {}: {}\n", .{p.addr, err});
                };
            }

            else {
                // data incoming -- echo
                std.debug.print("data incoming from {}\n", .{fds[i]});
                var buf: [1024]u8 = [_]u8{0}**1024;
                const b = recv(fds[i].fd, &buf) catch |err| {
                    std.debug.print("Got error from {}: {}\n", .{fds[i].fd, err});
                    rm_sock(i-2, &peers, &n_peers) catch |e| {
                        std.debug.print("Couldn't remove socket {}: {}", .{fds[i].fd, e});
                    };
                    continue;
                };

                var msg: [1024+23]u8 = [_]u8{0}**(1024+23);
                _ = std.fmt.bufPrint(&msg, "{}: {s}", .{peers[i-2].addr, buf}) catch |err| {
                    std.debug.print("Error formatting message: {}\n", .{err});
                    continue;
                };
                std.io.getStdOut().writeAll(&msg) catch |err| {
                    std.debug.print("Error writing to stdout: {}\n", .{err});
                    continue;

                };
                std.debug.print("{}: {s} ({} bytes)\n", .{peers[i-2].addr, buf, b});
            }
        }
    }
}

fn strchr(char: u8, str: []u8) !usize {
    for (0.., str) |i, c| {
        if (c == char) return i;
    }
    return error.CharNotInString;
}

// WARNING: placeholder code: hasn't been checked for vulnerabilies
//   (contains many for sure)
fn check_cmd(command: []const u8) !cmd {
    const cmds: [4][]const u8 = .{"/exit", "/help", "/list", "/connect "};
    var eql: bool = false;
    var t: usize = 1;

    for (0.., cmds) |n, com| {
        for (0.., command) |i, c| {
            if (i >= com.len or i >= command.len) break;
            if (com[i] != c) {
                eql = false;
                break ;
            }
            eql = true;
        }
        if (eql) {
            t = n;
            break;
        }
    }

    switch (t) {
        0 => return cmd.exit,
        1 => return cmd.help,
        2 => return cmd.list,
        3 => return cmd.connect,
        else => return error.InvalidCommand,
    }

}


fn print_help_cmds() !void {
    io.getStdOut().writeAll("/help               print this message\n") catch |err| {
        return err;
    };
    io.getStdOut().writeAll("/exit               exit the program\n") catch |err| {
        return err;
    };
    io.getStdOut().writeAll("/list               list all connections\n") catch |err| {
        return err;
    };
    io.getStdOut().writeAll("/connect ip:port    connect to someone\n") catch |err| {
        return err;
    };
}


fn send_to_peers(msg: []const u8, peers: []Peer, n_peers: usize) void {
    for (0..n_peers) |i| {
        send(peers[i].fd, msg) catch |err| {
            std.debug.print("Couldn't send to {} -- {}\n", .{peers[i].addr, err});
        };
    }
}


fn print_peers(peers: []Peer, nfds: usize) void {
    io.getStdOut().writeAll("peers:\n") catch |err| {
        std.debug.print("Couldn't write to stdout! {}\n", .{err});
    };
    for (0..nfds) |i| {
        var buf: [24]u8 = [_]u8{0}**(24);
        _ = std.fmt.bufPrint(&buf, "{}\n", .{peers[i].addr}) catch |err| {
            std.debug.print("Error formatting message: {}\n", .{err});
            continue;
        };
        std.io.getStdOut().writeAll(&buf) catch |err| {
            std.debug.print("Error writing to stdout: {}\n", .{err});
            continue;

        };
    }
}

fn rm_sock(peer_idx: usize, peers: []Peer, n_peers: *usize) !void {
    if (n_peers.* == 0) {
        return error.NoSocksToClose;
    }
    close(peers[peer_idx].fd) catch |err| {
        return err;
    };
    peers[peer_idx] = peers[n_peers.*-1];
    n_peers.* -= 1;
}

fn add_sock(peer: Peer, peers: []Peer, n_peers: *usize) !void {
    if (n_peers.* >= MAX_CON) {
        return error.MaxConnectionsReached;
    }
    peers[n_peers.*] = peer;
    n_peers.* += 1;
}

// WARNING: ignores all errors!
fn close_peers(peers: []Peer, nfds: usize) void {
    for (0..nfds) |i| {
        close(peers[i].fd) catch {};
    }
}

fn close(sock: posix.socket_t) !void {
        const ret = std.os.linux.close(sock);
        if (ret != 0) {
            return error.UnableToCloseSock;
        }
}

fn connect(addr: []u8, peers: []Peer, n_peers: *usize) !void {
    const port_i = strchr(':', addr) catch {
        return error.AddressMalformed;
    };
    const port = std.mem.sliceTo(addr[port_i+1..], 0);
    const port_ = std.mem.trim(u8, port, "\n");
    std.debug.print("port: \"{s}\"\n", .{port_});
    const porti = std.fmt.parseInt(u16, port_, 10) catch { 
        return error.InvalidPort;
    };
    const ip = addr[0..port_i];

    var peer: Peer = undefined;
    peer.addr = try net.Address.parseIp4(ip, porti);

    const tpe: u32 = posix.SOCK.STREAM;
    const protocol = posix.IPPROTO.TCP;

    peer.fd = try posix.socket(peer.addr.any.family, tpe, protocol);
    try posix.connect(peer.fd, &peer.addr.any, peer.addr.getOsSockLen());

    try add_sock(peer, peers, n_peers);
}

// sending and receiving data
fn send(sock: posix.socket_t, msg: []const u8) !void {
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
