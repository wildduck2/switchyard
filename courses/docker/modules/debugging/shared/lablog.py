#!/usr/bin/env python3
"""A logging plugin: dockerd calls it over a Unix socket, and it reads each
container's log entries from a FIFO. It prints every call and every entry.
usage: lablog.py SOCKET LOGFILE
env:   CAPS=none|docs|source  how to answer /LogDriver.Capabilities (source)
       STALL=N                wait N seconds before reading a FIFO (0)
       RAW=FILE               also save the raw bytes of each stream to FILE
       STORE=DIR              where it keeps each container's entries (/var/lib/lablog)
       NONL=1                 send lines back without the newline Docker removed
       DROP=Method            close the connection on the first call of Method"""
import base64, json, os, select, socketserver, struct, sys, threading, time
from http.server import BaseHTTPRequestHandler

SOCK, LOGFILE = sys.argv[1], sys.argv[2]
CAPS = os.environ.get("CAPS", "source")
STALL = float(os.environ.get("STALL", "0"))
RAW = os.environ.get("RAW")
NONL = os.environ.get("NONL") == "1"
STORE = os.environ.get("STORE", "/var/lib/lablog")
os.makedirs(STORE, exist_ok=True)
DROP = set(filter(None, os.environ.get("DROP", "").split(",")))
OWN_OPTS = {"lab-prefix"}
BUILTIN = {"mode", "max-buffer-size", "tag", "labels", "env", "labels-regex", "env-regex"}

lock = threading.Lock()
streams = {}    # FIFO path -> {"id", "thread", "stop"}
done = set()    # container IDs whose logging stopped
cond = threading.Condition()


def out(s):
    with lock, open(LOGFILE, "a") as f:
        f.write(s + "\n")


def show(b):
    s = b.decode("utf-8", "replace")
    return json.dumps(s) if len(b) <= 60 else "<%d bytes>" % len(b)


# protocol buffers, by hand
def varint(buf, i):
    n = shift = 0
    while True:
        b = buf[i]
        i += 1
        n |= (b & 0x7F) << shift
        shift += 7
        if not b & 0x80:
            return n, i


def fields(buf):
    i, res = 0, []
    while i < len(buf):
        key, i = varint(buf, i)
        num, wire = key >> 3, key & 7
        if wire == 0:
            v, i = varint(buf, i)
        elif wire == 2:
            n, i = varint(buf, i)
            v, i = buf[i:i + n], i + n
        else:
            raise ValueError("wire type %d" % wire)
        res.append((num, v))
    return res


def decode(msg):
    e = {"source": "", "time_nano": 0, "line": b"", "partial": False, "meta": None}
    for num, v in fields(msg):
        if num == 1:
            e["source"] = v.decode()
        elif num == 2:
            e["time_nano"] = v
        elif num == 3:
            e["line"] = v
        elif num == 4:
            e["partial"] = bool(v)
        elif num == 5:
            m = {"last": False, "id": "", "ordinal": 0}
            for n2, v2 in fields(v):
                if n2 == 1:
                    m["last"] = bool(v2)
                elif n2 == 2:
                    m["id"] = v2.decode()
                elif n2 == 3:
                    m["ordinal"] = v2
            e["meta"] = m
        else:
            e.setdefault("other", []).append(num)
    return e


def enc_varint(n):
    b = bytearray()
    while True:
        x = n & 0x7F
        n >>= 7
        if n:
            b.append(x | 0x80)
        else:
            b.append(x)
            return bytes(b)


def load(cid):
    try:
        with open(os.path.join(STORE, cid + ".jsonl")) as f:
            recs = [json.loads(l) for l in f]
    except FileNotFoundError:
        return []
    res = []
    for r in recs:
        line = base64.b64decode(r["line"])
        if r["whole"] and not NONL:
            line += b"\n"
        res.append((r["source"], r["time_nano"], line))
    return res


def encode(source, time_nano, line):
    s = source.encode()
    msg = b"\x0a" + enc_varint(len(s)) + s + b"\x10" + enc_varint(time_nano) + b"\x1a" + enc_varint(len(line)) + line
    return struct.pack(">I", len(msg)) + msg


def read_exact(fd, n, st):
    buf = b""
    while len(buf) < n:
        r, _, _ = select.select([fd], [], [], 0.2)
        if not r:
            if st["stop"].is_set():
                return None
            continue
        chunk = os.read(fd, n - len(buf))
        if not chunk:
            return None
        buf += chunk
    return buf


def consume(path, cid, st):
    if STALL:
        time.sleep(STALL)
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
    raw = open(RAW, "wb") if RAW else None
    short = os.path.basename(path)[:12]
    while True:
        head = read_exact(fd, 4, st)
        if head is None:
            break
        (size,) = struct.unpack(">I", head)
        msg = read_exact(fd, size, st)
        if msg is None:
            break
        if raw:
            raw.write(head + msg)
            raw.flush()
        e = decode(msg)
        line = "  entry %s size=%d source=%s time_nano=%d line=%s" % (short, size, e["source"], e["time_nano"], show(e["line"]))
        if e["partial"]:
            line += " partial=true"
        if e["meta"]:
            line += " meta=" + json.dumps(e["meta"], sort_keys=True)
        if e.get("other"):
            line += " other-fields=%s" % e["other"]
        out(line)
        whole = not e["partial"] or (e["meta"] or {}).get("last")
        rec = {"source": e["source"], "time_nano": e["time_nano"], "line": base64.b64encode(e["line"]).decode(), "whole": bool(whole)}
        with cond:
            with open(os.path.join(STORE, cid + ".jsonl"), "a") as f:
                f.write(json.dumps(rec) + "\n")
            cond.notify_all()
    os.close(fd)
    if raw:
        raw.close()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, obj):
        body = json.dumps(obj).encode()
        out("  -> " + json.dumps(obj))
        self.send_response(200)
        self.send_header("Content-Type", "application/vnd.docker.plugins.v1+json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0) or 0)
        raw = self.rfile.read(n) if n else b""
        req = json.loads(raw) if raw.strip() else None
        out("[%s] POST %s" % (time.strftime("%H:%M:%S"), self.path))
        method = self.path.split(".")[-1]
        if method in DROP:
            DROP.discard(method)
            out("  (dropped without an answer)")
            self.close_connection = True
            return
        if req is None and self.path != "/LogDriver.Capabilities":
            out("  empty body, Content-Length: %s" % self.headers.get("Content-Length"))
        if self.path == "/Plugin.Activate":
            out("  Accept: %s" % self.headers.get("Accept"))
            return self.reply({"Implements": ["LogDriver"]})
        if self.path == "/LogDriver.Capabilities":
            out("  body: %s" % (raw.decode() or "(empty)"))
            if CAPS == "docs":
                return self.reply({"ReadLogs": True})
            if CAPS == "source":
                return self.reply({"Cap": {"ReadLogs": True}})
            return self.reply({})
        if self.path == "/LogDriver.StartLogging":
            if req is None:
                return self.reply({"Err": "no File in the request"})
            out(json.dumps(req, indent=2, sort_keys=True))
            info = req.get("Info") or {}
            bad = sorted(k for k in (info.get("Config") or {}) if k not in OWN_OPTS | BUILTIN and not k.startswith("cache-"))
            if bad:
                return self.reply({"Err": "unknown log opt '%s' for lablog" % bad[0]})
            st = {"id": info.get("ContainerID"), "stop": threading.Event()}
            st["thread"] = threading.Thread(target=consume, args=(req["File"], st["id"], st), daemon=True)
            streams[req["File"]] = st
            with cond:
                done.discard(st["id"])
            st["thread"].start()
            return self.reply({"Err": ""})
        if self.path == "/LogDriver.StopLogging":
            if req is None:
                return self.reply({"Err": "no File in the request"})
            out("  body: " + json.dumps(req))
            st = streams.pop(req["File"], None)
            if st:
                st["stop"].set()
                st["thread"].join(10)
                with cond:
                    done.add(st["id"])
                    cond.notify_all()
            return self.reply({"Err": ""})
        if self.path == "/LogDriver.ReadLogs":
            if req is None:
                self.send_response(500)
                self.end_headers()
                return
            cfg = req.get("Config")
            out("  body: " + json.dumps({"Config": cfg, "Info.ContainerID": (req.get("Info") or {}).get("ContainerID", "")[:12], "keys": sorted(req)}))
            cid = (req.get("Info") or {}).get("ContainerID")
            self.send_response(200)
            self.send_header("Content-Type", "application/x-json-stream")
            self.end_headers()
            with cond:
                entries = load(cid)
            pos = len(entries)
            tail = cfg.get("Tail", -1) if cfg else -1
            if tail >= 0:
                entries = entries[len(entries) - tail:] if tail else []
            sent = 0
            for e in entries:
                self.wfile.write(encode(*e))
                sent += 1
            self.wfile.flush()
            if cfg and cfg.get("Follow"):
                try:
                    while True:
                        with cond:
                            while len(load(cid)) <= pos and cid not in done:
                                cond.wait(1)
                            new = load(cid)[pos:]
                            pos += len(new)
                            finished = cid in done
                        for e in new:
                            self.wfile.write(encode(*e))
                            sent += 1
                        self.wfile.flush()
                        if finished:
                            break
                except (BrokenPipeError, ConnectionResetError):
                    pass
            out("  -> %d entries" % sent)
            return
        out("  unknown call")
        self.send_response(404)
        self.end_headers()


class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


if os.path.exists(SOCK):
    os.remove(SOCK)
os.makedirs(os.path.dirname(SOCK), exist_ok=True)
Server(SOCK, Handler).serve_forever()
