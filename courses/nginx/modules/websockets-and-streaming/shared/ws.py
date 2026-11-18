"""ws.py: a small WebSocket client (RFC 6455), Python's standard library only.

  python3 ws.py URL [MESSAGE ...] [--every S] [--idle S] [--ping S] [--key KEY]

It sends the opening handshake, prints the status line of the answer and the headers that
matter, and checks Sec-WebSocket-Accept against the key. On a 101 it sends each MESSAGE as a
text frame, S seconds apart with --every, and prints each reply. --idle then waits up to S
seconds with nothing to send, or only a ping every S seconds with --ping, and says if the other
end closes the connection. Last it sends a close frame. Bound it with timeout."""
import argparse
import base64
import hashlib
import os
import select
import socket
import struct
import time
from urllib.parse import urlsplit

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
SHOWN = ("upgrade", "connection", "sec-websocket-accept", "x-app")


def say(text):
    print(text, flush=True)


class Peer:
    """the connection, and the bytes read from it that are not used yet"""

    def __init__(self, sock):
        self.sock, self.buf = sock, b""

    def more(self):
        data = self.sock.recv(65536)
        if not data:
            raise EOFError
        self.buf += data

    def line(self):
        while b"\r\n" not in self.buf:
            self.more()
        line, _, self.buf = self.buf.partition(b"\r\n")
        return line.decode("latin-1")

    def read(self, n):
        while len(self.buf) < n:
            self.more()
        data, self.buf = self.buf[:n], self.buf[n:]
        return data

    def waiting(self, seconds):
        """whether bytes arrive within the seconds"""
        return bool(self.buf) or bool(select.select([self.sock], [], [], seconds)[0])

    def frame(self):
        """the next frame from the server, as (opcode, payload); a server does not mask"""
        b0, b1 = self.read(2)
        n = b1 & 0x7F
        if n == 126:
            n = struct.unpack(">H", self.read(2))[0]
        elif n == 127:
            n = struct.unpack(">Q", self.read(8))[0]
        return b0 & 0x0F, self.read(n)

    def send(self, opcode, payload):
        """one frame to the server: FIN set, and masked with a random key, as a client must"""
        mask = os.urandom(4)
        n = len(payload)
        if n < 126:
            head = struct.pack(">BB", 0x80 | opcode, 0x80 | n)
        elif n < 65536:
            head = struct.pack(">BBH", 0x80 | opcode, 0x80 | 126, n)
        else:
            head = struct.pack(">BBQ", 0x80 | opcode, 0x80 | 127, n)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(head + mask + masked)


def code(data):
    """the status code at the start of a close frame"""
    return struct.unpack(">H", data[:2])[0] if len(data) >= 2 else "no code"


def reply(peer):
    """the text of the next data frame, or None when the other end closes"""
    while True:
        try:
            opcode, data = peer.frame()
        except EOFError:
            say("closed by the other end, with no close frame")
            return None
        if opcode == 8:
            say("closed by the other end with %s" % code(data))
            return None
        if opcode in (1, 2):
            return data.decode("utf-8", "replace")


def main():
    p = argparse.ArgumentParser(description="a small WebSocket client")
    p.add_argument("url", help="ws://HOST[:PORT]/PATH")
    p.add_argument("messages", nargs="*", help="text messages to send")
    p.add_argument("--every", type=float, default=0, help="seconds between two messages")
    p.add_argument("--idle", type=float, default=0, help="seconds to wait after the messages")
    p.add_argument("--ping", type=float, default=0, help="while waiting, a ping this often")
    p.add_argument("--key", default=base64.b64encode(os.urandom(16)).decode())
    a = p.parse_args()

    u = urlsplit(a.url)
    target = (u.path or "/") + ("?" + u.query if u.query else "")
    request = [
        "GET %s HTTP/1.1" % target,
        "Host: %s" % u.netloc,
        "Upgrade: websocket",
        "Connection: Upgrade",
        "Sec-WebSocket-Key: %s" % a.key,
        "Sec-WebSocket-Version: 13",
    ]
    peer = Peer(socket.create_connection((u.hostname, u.port or 80), timeout=30))
    peer.sock.sendall(("\r\n".join(request) + "\r\n\r\n").encode())

    status = peer.line()
    say(status)
    headers = {}
    while True:
        line = peer.line()
        if not line:
            break
        name, _, value = line.partition(":")
        name, value = name.strip(), value.strip()
        headers[name.lower()] = value
        if name.lower() == "sec-websocket-accept":
            good = base64.b64encode(hashlib.sha1((a.key + GUID).encode()).digest()).decode()
            value += " (matches the key)" if value == good else " (does not match the key)"
        if name.lower() in SHOWN:
            say("%s: %s" % (name, value))

    upgraded = status.split()[1:2] == ["101"]
    if not upgraded:
        body = peer.read(int(headers.get("content-length", "0")))
        if body:
            say(body.decode("utf-8", "replace").rstrip("\n"))
        return 1

    for i, message in enumerate(a.messages):
        if i and a.every:
            time.sleep(a.every)
        say("-> " + message)
        peer.send(1, message.encode())
        text = reply(peer)
        if text is None:
            return 1
        say("<- " + text)

    if a.idle:
        start = time.monotonic()
        end = start + a.idle
        ping = start + a.ping if a.ping else end
        pongs = 0
        while time.monotonic() < end:
            if not peer.waiting(max(0, min(end, ping) - time.monotonic())):
                if a.ping and time.monotonic() >= ping:
                    peer.send(9, b"are you there")
                    ping += a.ping
                continue
            try:
                opcode, data = peer.frame()
            except EOFError:
                say("closed by the other end after %.0f s, with no close frame" % (time.monotonic() - start))
                return 1
            if opcode == 8:
                say("closed by the other end after %.0f s, with %s" % (time.monotonic() - start, code(data)))
                return 1
            if opcode == 10:
                pongs += 1
        if a.ping:
            say("still open after %.0f s, %d pings answered" % (a.idle, pongs))
        else:
            say("still open after %.0f s" % a.idle)

    peer.send(8, struct.pack(">H", 1000))
    while True:
        try:
            opcode, data = peer.frame()
        except EOFError:
            say("closed, with no close frame back")
            return 0
        if opcode == 8:
            say("closed: %s" % code(data))
            return 0


raise SystemExit(main())
