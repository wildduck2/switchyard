"""connect.py: open a tunnel through an HTTP proxy with CONNECT, Python's standard library only.

  python3 connect.py PROXY_HOST:PORT TARGET_HOST:PORT [LINE ...] [--user NAME:PASSWORD] [--idle S]

It sends the CONNECT request and prints the proxy's answer, its status line and headers. On a
2xx the connection is now a tunnel: it sends each LINE through it and prints the line that comes
back, and with --idle it waits up to S seconds to see whether the proxy closes the tunnel. Bound
it with timeout."""
import argparse
import base64
import select
import socket
import time


def say(text):
    print(text, flush=True)


def main():
    p = argparse.ArgumentParser(description="a small CONNECT client")
    p.add_argument("proxy", help="the proxy, HOST:PORT")
    p.add_argument("target", help="where the tunnel should go, HOST:PORT")
    p.add_argument("lines", nargs="*", help="lines to send through the tunnel")
    p.add_argument("--user", help="NAME:PASSWORD, sent as Proxy-Authorization: Basic")
    p.add_argument("--idle", type=float, default=0, help="seconds to wait after the lines")
    a = p.parse_args()

    host, _, port = a.proxy.rpartition(":")
    sock = socket.create_connection((host, int(port)), timeout=30)
    request = ["CONNECT %s HTTP/1.1" % a.target, "Host: %s" % a.target]
    if a.user:
        request.append("Proxy-Authorization: Basic " + base64.b64encode(a.user.encode()).decode())
    sock.sendall(("\r\n".join(request) + "\r\n\r\n").encode())

    buf = b""
    while b"\r\n\r\n" not in buf:
        data = sock.recv(65536)
        if not data:
            break
        buf += data
    head, _, buf = buf.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    for line in lines:
        say(line)
    parts = lines[0].split()
    if not (len(parts) > 1 and parts[1].startswith("2")):
        return 1

    for line in a.lines:
        say("-> " + line)
        sock.sendall(line.encode() + b"\n")
        while b"\n" not in buf:
            data = sock.recv(65536)
            if not data:
                say("the tunnel was closed, with no reply")
                return 1
            buf += data
        got, _, buf = buf.partition(b"\n")
        say("<- " + got.decode("utf-8", "replace"))

    if a.idle:
        start = time.monotonic()
        while time.monotonic() < start + a.idle:
            left = max(0, start + a.idle - time.monotonic())
            if select.select([sock], [], [], left)[0] and not sock.recv(65536):
                say("closed by the proxy after %.0f s" % (time.monotonic() - start))
                return 1
        say("still open after %.0f s" % a.idle)
    sock.close()
    return 0


raise SystemExit(main())
