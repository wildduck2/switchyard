# amqp.py: a small AMQP 0-9-1 client for the lab, standard library only.
#   amqp.py consume QUEUE [--prefetch N] [--max N] [--idle S] [--ack MODE] [--work S]
#                         [--offset SPEC] [--crash-after N] [--name NAME] [--ready FILE]
#   amqp.py publish EXCHANGE ROUTING_KEY BODY... [--confirm] [--mandatory] [--persistent]
# It speaks to localhost:5672 as guest/guest on the vhost /. A consumer prints one line per
# delivery; MODE is ack, requeue (basic.reject, requeue=true), reject (requeue=false) or none.
import socket, struct, sys, time

FRAME_END = b"\xce"


class Timestamp(int):
    pass


def shortstr(s):
    b = s.encode()
    return struct.pack(">B", len(b)) + b


def longstr(b):
    if isinstance(b, str):
        b = b.encode()
    return struct.pack(">I", len(b)) + b


def table(d):
    out = b""
    for k, v in d.items():
        out += shortstr(k)
        if isinstance(v, bool):
            out += b"t" + struct.pack(">B", int(v))
        elif isinstance(v, Timestamp):
            out += b"T" + struct.pack(">Q", int(v))
        elif isinstance(v, int):
            out += b"l" + struct.pack(">q", v)
        else:
            out += b"S" + longstr(str(v))
    return longstr(out)


class Reader:
    def __init__(self, data):
        self.d, self.i = data, 0

    def take(self, n):
        b = self.d[self.i:self.i + n]
        self.i += n
        return b

    def u(self, fmt):
        n = struct.calcsize(fmt)
        return struct.unpack(fmt, self.take(n))[0]

    def shortstr(self):
        return self.take(self.u(">B")).decode(errors="replace")

    def longstr(self):
        return self.take(self.u(">I"))

    def value(self):
        t = self.take(1)
        simple = {b"b": ">b", b"B": ">B", b"s": ">h", b"u": ">H", b"I": ">i", b"i": ">I",
                  b"l": ">q", b"L": ">Q", b"T": ">Q", b"f": ">f", b"d": ">d"}
        if t in simple:
            return self.u(simple[t])
        if t == b"t":
            return bool(self.u(">B"))
        if t == b"D":
            self.take(5)
            return None
        if t in (b"S", b"x"):
            return self.longstr().decode(errors="replace")
        if t == b"F":
            return self.table()
        if t == b"A":
            end = self.i + 4 + self.u(">I")
            items = []
            while self.i < end:
                items.append(self.value())
            return items
        return None

    def table(self):
        end = self.i + 4 + self.u(">I")
        d = {}
        while self.i < end:
            k = self.shortstr()
            d[k] = self.value()
        return d


class Conn:
    def __init__(self):
        self.s = socket.create_connection(("localhost", 5672), timeout=10)
        self.buf = b""
        self.s.sendall(b"AMQP\x00\x00\x09\x01")
        self.expect(0, 10, 10)                                   # connection.start
        self.method(0, 10, 11, table({}) + shortstr("PLAIN") +
                    longstr("\x00guest\x00guest") + shortstr("en_US"))
        r = self.expect(0, 10, 30)                               # connection.tune
        chmax, self.frame_max = r.u(">H"), r.u(">I")
        self.method(0, 10, 31, struct.pack(">HIH", chmax, self.frame_max, 0))
        self.method(0, 10, 40, shortstr("/") + shortstr("") + b"\x00")
        self.expect(0, 10, 41)                                   # connection.open-ok
        self.method(1, 20, 10, shortstr(""))
        self.expect(1, 20, 11)                                   # channel.open-ok

    def recv(self, n):
        while len(self.buf) < n:
            chunk = self.s.recv(65536)
            if not chunk:
                raise EOFError("the server closed the connection")
            self.buf += chunk
        b, self.buf = self.buf[:n], self.buf[n:]
        return b

    def frame(self):
        ftype, ch, size = struct.unpack(">BHI", self.recv(7))
        payload = self.recv(size)
        self.recv(1)
        return ftype, ch, payload

    def send(self, ftype, ch, payload):
        self.s.sendall(struct.pack(">BHI", ftype, ch, len(payload)) + payload + FRAME_END)

    def method(self, ch, cls, mth, args=b""):
        self.send(1, ch, struct.pack(">HH", cls, mth) + args)

    def next_method(self):
        while True:
            ftype, ch, p = self.frame()
            if ftype == 8:                                       # heartbeat
                continue
            if not ftype == 1:
                continue
            cls, mth = struct.unpack(">HH", p[:4])
            r = Reader(p[4:])
            if (cls, mth) == (10, 50):                           # connection.close
                code, text = r.u(">H"), r.shortstr()
                self.method(0, 10, 51)
                print("error: connection closed by the server: %d %s" % (code, text), flush=True)
                sys.exit(1)
            if (cls, mth) == (20, 40):                           # channel.close
                code, text = r.u(">H"), r.shortstr()
                self.method(1, 20, 41)
                print("error: channel closed by the server: %d %s" % (code, text), flush=True)
                sys.exit(1)
            return cls, mth, r

    def expect(self, ch, cls, mth):
        while True:
            c, m, r = self.next_method()
            if (c, m) == (cls, mth):
                return r

    def content(self):
        ftype, ch, p = self.frame()                              # the content header frame
        r = Reader(p)
        r.u(">H"); r.u(">H")
        size, flags = r.u(">Q"), r.u(">H")
        headers = {}
        if flags & 0x8000:
            r.shortstr()                                         # content-type
        if flags & 0x4000:
            r.shortstr()                                         # content-encoding
        if flags & 0x2000:
            headers = r.table()
        body = b""
        while len(body) < size:
            body += self.frame()[2]
        return headers, body.decode(errors="replace")

    def close(self):
        self.method(0, 10, 50, struct.pack(">H", 200) + shortstr("bye") + struct.pack(">HH", 0, 0))
        try:
            while True:
                c, m, r = self.next_method()
                if (c, m) == (10, 51):
                    break
                if (c, m) == (60, 50):
                    returned(r, self)
        except (EOFError, OSError):
            pass
        self.s.close()


def returned(r, conn):
    code, text = r.u(">H"), r.shortstr()
    r.shortstr(); r.shortstr()
    headers, body = conn.content()
    print("returned %d %s %s" % (code, text, body), flush=True)


def options(args, flags, valued):
    pos, opt = [], {}
    i = 0
    while i < len(args):
        a = args[i]
        if a in flags:
            opt[a] = True
        elif a in valued:
            i += 1
            opt[a] = args[i]
        else:
            pos.append(a)
        i += 1
    return pos, opt


def offset_spec(s):
    if s.isdigit():
        return int(s)
    if s.startswith("ts:"):
        return Timestamp(int(s[3:]))
    return s


def consume(args):
    pos, opt = options(args, [], ["--prefetch", "--max", "--idle", "--ack", "--work",
                                  "--offset", "--crash-after", "--name", "--ready"])
    queue = pos[0]
    prefetch = int(opt.get("--prefetch", "10"))
    most = int(opt.get("--max", "0"))
    idle = float(opt.get("--idle", "5"))
    mode = opt.get("--ack", "ack")
    work = float(opt.get("--work", "0"))
    crash = int(opt.get("--crash-after", "0"))
    name = opt.get("--name", "")
    conn = Conn()
    conn.method(1, 60, 10, struct.pack(">IHB", 0, prefetch, 0))     # basic.qos, per consumer
    conn.expect(1, 60, 11)
    cargs = {}
    if "--offset" in opt:
        cargs["x-stream-offset"] = offset_spec(opt["--offset"])
    conn.method(1, 60, 20, struct.pack(">H", 0) + shortstr(queue) + shortstr(name) +
                b"\x00" + table(cargs))                              # basic.consume, manual ack
    conn.expect(1, 60, 21)
    if "--ready" in opt:
        open(opt["--ready"], "w").close()                          # consume-ok: the broker has the subscription
    conn.s.settimeout(idle)
    n = 0
    try:
        while True:
            c, m, r = conn.next_method()
            if not (c, m) == (60, 60):                               # basic.deliver
                continue
            r.shortstr()
            tag, redelivered = r.u(">Q"), bool(r.u(">B"))
            r.shortstr(); r.shortstr()
            headers, body = conn.content()
            n += 1
            line = []
            if name:
                line.append("consumer=" + name)
            line.append("delivery=%d" % tag)
            line.append("redelivered=" + str(redelivered).lower())
            if "x-stream-offset" in headers:
                line.append("offset=%s" % headers["x-stream-offset"])
            if "x-delivery-count" in headers:
                line.append("x-delivery-count=%s" % headers["x-delivery-count"])
            line.append("body=" + body)
            print(" ".join(line), flush=True)
            if crash and n >= crash:
                conn.s.close()                                       # no acks, no close: a crash
                sys.exit(0)
            if work:
                time.sleep(work)
            if mode == "ack":
                conn.method(1, 60, 80, struct.pack(">QB", tag, 0))  # basic.ack
            elif mode == "requeue":
                conn.method(1, 60, 90, struct.pack(">QB", tag, 1))  # basic.reject, requeue
            elif mode == "reject":
                conn.method(1, 60, 90, struct.pack(">QB", tag, 0))  # basic.reject, no requeue
            if most and n >= most:
                break
    except socket.timeout:
        pass
    conn.s.settimeout(10)
    conn.close()
    print("%d delivered" % n, file=sys.stderr)


def publish(args):
    pos, opt = options(args, ["--confirm", "--mandatory", "--persistent"], [])
    exchange, key, bodies = pos[0], pos[1], pos[2:]
    if exchange == "amq.default":
        exchange = ""
    conn = Conn()
    if "--confirm" in opt:
        conn.method(1, 85, 10, b"\x00")                              # confirm.select
        conn.expect(1, 85, 11)
    bits = 1 if "--mandatory" in opt else 0
    for body in bodies:
        b = body.encode()
        conn.method(1, 60, 40, struct.pack(">H", 0) + shortstr(exchange) + shortstr(key) +
                    struct.pack(">B", bits))                         # basic.publish
        if "--persistent" in opt:
            props = struct.pack(">H", 0x1000) + struct.pack(">B", 2)
        else:
            props = struct.pack(">H", 0)
        conn.send(2, 1, struct.pack(">HHQ", 60, 0, len(b)) + props)
        step = conn.frame_max - 8
        for i in range(0, len(b), step):
            conn.send(3, 1, b[i:i + step])
    if "--confirm" in opt:
        pending = set(range(1, len(bodies) + 1))
        while pending:
            c, m, r = conn.next_method()
            if (c, m) == (60, 50):
                returned(r, conn)
                continue
            if (c, m) in ((60, 80), (60, 120)):                     # basic.ack, basic.nack
                tag, multiple = r.u(">Q"), r.u(">B") & 1
                done = [t for t in pending if t == tag or (multiple and t < tag)]
                for t in sorted(done):
                    word = "ack" if m == 80 else "nack"
                    print("%s %d %s" % (word, t, bodies[t - 1]), flush=True)
                    pending.discard(t)
    conn.close()


if __name__ == "__main__":
    if len(sys.argv) < 3 or sys.argv[1] not in ("consume", "publish"):
        print(__doc__ or "usage: amqp.py consume QUEUE ... | publish EXCHANGE KEY BODY...")
        sys.exit(2)
    try:
        (consume if sys.argv[1] == "consume" else publish)(sys.argv[2:])
    except (ConnectionRefusedError, EOFError) as e:
        print("error: %s" % e, flush=True)
        sys.exit(1)
