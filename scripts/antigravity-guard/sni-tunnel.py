#!/usr/bin/python3
"""Transparent TLS passthrough for Google API hosts, via Gozar's SOCKS VPN."""
import os
import select
import socket
import socketserver

LISTEN_HOST = "127.0.0.1"
LISTEN_PORT = int(os.environ.get("GOZAR_TUNNEL_PORT", "443"))
SOCKS_HOST = "127.0.0.1"
SOCKS_PORT = int(os.environ.get("GOZAR_SOCKS_PORT", "1080"))


def recv_exact(sock, count):
    chunks = []
    while count > 0:
        data = sock.recv(count)
        if not data:
            raise ConnectionError("short read")
        chunks.append(data)
        count -= len(data)
    return b"".join(chunks)


def socks_connect(host, port):
    sock = socket.create_connection((SOCKS_HOST, SOCKS_PORT), timeout=10)
    sock.settimeout(None)
    sock.sendall(b"\x05\x01\x00")
    if recv_exact(sock, 2) != b"\x05\x00":
        raise ConnectionError("SOCKS greeting rejected")
    name = host.encode("ascii")
    if len(name) > 255:
        raise ConnectionError("host too long")
    sock.sendall(b"\x05\x01\x00\x03" + bytes([len(name)]) + name + port.to_bytes(2, "big"))
    head = recv_exact(sock, 4)
    if head[1] != 0:
        raise ConnectionError(f"SOCKS connect failed: {head[1]}")
    atyp = head[3]
    if atyp == 1:
        recv_exact(sock, 4 + 2)
    elif atyp == 3:
        recv_exact(sock, recv_exact(sock, 1)[0] + 2)
    elif atyp == 4:
        recv_exact(sock, 16 + 2)
    else:
        raise ConnectionError(f"bad SOCKS address type: {atyp}")
    return sock


def parse_sni(record):
    if len(record) < 9 or record[0] != 0x16 or record[5] != 0x01:
        return None
    end = 9 + int.from_bytes(record[6:9], "big")
    if len(record) < end:
        return None
    body = record[9:end]
    pos = 2 + 32
    if pos >= len(body):
        return None
    pos += 1 + body[pos]
    if pos + 2 > len(body):
        return None
    pos += 2 + int.from_bytes(body[pos:pos + 2], "big")
    if pos >= len(body):
        return None
    pos += 1 + body[pos]
    if pos + 2 > len(body):
        return None
    ext_end = min(len(body), pos + 2 + int.from_bytes(body[pos:pos + 2], "big"))
    pos += 2
    while pos + 4 <= ext_end:
        kind = int.from_bytes(body[pos:pos + 2], "big")
        length = int.from_bytes(body[pos + 2:pos + 4], "big")
        pos += 4
        if pos + length > ext_end:
            return None
        if kind == 0:
            data = body[pos:pos + length]
            if len(data) >= 5:
                nlen = int.from_bytes(data[3:5], "big")
                if 5 + nlen <= len(data):
                    return data[5:5 + nlen].decode("ascii", "ignore")
        pos += length
    return None


def read_hello(sock):
    head = recv_exact(sock, 5)
    if head[0] != 0x16:
        raise ConnectionError("not TLS handshake")
    length = int.from_bytes(head[3:5], "big")
    if length > 65535:
        raise ConnectionError("TLS record too large")
    return head + recv_exact(sock, length)


def relay(left, right):
    sockets = [left, right]
    while True:
        readable, _, _ = select.select(sockets, [], [])
        for source in readable:
            data = source.recv(65536)
            if not data:
                return
            (right if source is left else left).sendall(data)


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        outbound = None
        try:
            hello = read_hello(self.request)
            host = parse_sni(hello)
            if not host:
                raise ConnectionError("no SNI")
            outbound = socks_connect(host, 443)
            outbound.sendall(hello)
            relay(self.request, outbound)
        except Exception as error:
            print(error, flush=True)
        finally:
            for sock in (self.request, outbound):
                if sock is not None:
                    try:
                        sock.close()
                    except OSError:
                        pass


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    with Server((LISTEN_HOST, LISTEN_PORT), Handler) as server:
        server.serve_forever()
