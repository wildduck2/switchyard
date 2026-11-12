---
id: testing-services-by-hand
title: "Testing services by hand"
summary: "Take the client out and talk to a service yourself: open a connection with `nc`, send a protocol's lines, read the raw answer, and end the session without hanging. Test a UDP service by asking it something, be the server with `nc -l` to see what a client sends, use `ncat` and `socat` for TLS and relays, and see what `telnet` changes on the way. Then `curl` and `wget`, every step shown, timed, pointed at a name DNS does not know yet, and their exit codes."
minutes: 60
objectives:
  - Send a protocol's requests by hand with `nc`, and end a session that a server keeps open
  - Test a UDP service by asking it a question, and say why a UDP port that *succeeds* proves nothing
  - Listen with `nc -l` to see exactly what a client sends
  - Use `ncat` and `socat` for TLS connections and to relay and show a conversation, and say what `telnet` changes in what you send
  - Read `curl -v`, time each step with `curl -w`, reach a site DNS does not know with `--resolve`, and tell failures apart by `curl`'s and `wget`'s exit codes
sources:
  - title: "nc(1), OpenBSD"
    url: https://man.openbsd.org/nc.1
  - title: "ncat(1)"
    url: https://nmap.org/book/ncat-man.html
  - title: "socat(1)"
    url: https://man7.org/linux/man-pages/man1/socat.1.html
  - title: "GNU inetutils: telnet invocation"
    url: https://www.gnu.org/software/inetutils/manual/html_node/telnet-invocation.html
  - title: "curl(1)"
    url: https://curl.se/docs/manpage.html
  - title: "GNU Wget manual"
    url: https://www.gnu.org/software/wget/manual/wget.html
resources:
  - title: "Everything curl"
    url: https://everything.curl.dev/
    kind: book
    note: "The curl project's own book: the command line, its options, verbose output, timings, name resolution tricks and TLS, one topic at a time."
  - title: "Everything curl: Exit status"
    url: https://everything.curl.dev/cmdline/exitcode.html
    kind: reference
    note: "Every exit code `curl` can return, with what each means. The ones worth knowing by heart are 6, 7, 22, 28 and 60."
  - title: "Ncat Users' Guide"
    url: https://nmap.org/ncat/guide/
    kind: guide
    note: "`ncat`'s modes one by one: connecting, listening, TLS, running commands, access control, and its broker and chat modes."
---

## Take the client out

When a program cannot use a service, the program is one of the suspects. *A troubleshooting method* stopped at the port: **`nc -z`** says whether a connection opens. This lesson goes one step further and speaks the service's protocol yourself, with a program that only opens a connection and moves bytes, so that what comes back is the service's answer and nothing else. If your request works and the program's does not, look at the program; if yours fails the same way, look at the service.

The lab is two namespaces on one link: `cl` at `10.154.1.2`, and `srv` at `10.154.1.1`, which runs everything:

| Port | Service |
|---|---|
| TCP 8080 | `web.py`, a web server with two sites, `shop.lab.test` and `api.lab.test`, told apart by name |
| TCP 8443 | the same sites over TLS, through `socat` |
| UDP 9999 | `status.py`, a status service that answers one word |
| UDP 53 | `dns.py`, a DNS server that knows `api.lab.test` but not yet `shop.lab.test`, the new site |

`srv`'s firewall drops TCP port 8082 and UDP port 9997, and rejects TCP port 8084. One script builds it all:

```console runnable
$ mkdir -p ~/lab/network-troubleshooting/by-hand; cd ~/lab/network-troubleshooting/by-hand
```

```sh runnable
cat > lab.sh <<'EOF'
# lab.sh: builds cl and srv on 10.154.1.0/24, and starts srv's firewall and
# services: web.py, a TLS front for it, status.py and dns.py
for n in cl srv; do
  sudo ip netns add $n
  sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
  sudo ip -n $n link set lo up
done
sudo ip netns exec srv sysctl -q -w net.ipv4.icmp_ratelimit=0
sudo ip -n cl link add eth0 type veth peer name eth0 netns srv
sudo ip -n cl addr add 10.154.1.2/24 dev eth0; sudo ip -n srv addr add 10.154.1.1/24 dev eth0
sudo ip -n cl link set eth0 up; sudo ip -n srv link set eth0 up
sudo ip netns exec srv nft -f fw.nft
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 30 \
  -subj /CN=shop.lab.test -addext subjectAltName=DNS:shop.lab.test 2> /dev/null
sudo setsid -f ip netns exec srv python3 web.py 10.154.1.1 < /dev/null > web.log 2>&1
sudo setsid -f ip netns exec srv socat OPENSSL-LISTEN:8443,bind=10.154.1.1,cert=cert.pem,key=key.pem,verify=0,fork,reuseaddr \
  TCP:10.154.1.1:8080 < /dev/null > tls.log 2>&1
sudo setsid -f ip netns exec srv python3 status.py 10.154.1.1 < /dev/null > status.log 2>&1
sudo setsid -f ip netns exec srv python3 dns.py 10.154.1.1 api.lab.test=10.154.1.1 < /dev/null > dns.log 2>&1
EOF
```

**`icmp_ratelimit=0`** lets `srv` send every ICMP error it has to: Linux limits how often it sends them, and the UDP tests below count on each one. `openssl req -x509` makes a certificate for `shop.lab.test`, signed by its own key, as a test server has; the module on TLS explains certificates. The TLS front, `socat`, comes back below. The web server is the next file: the site comes from the `Host` header, `/slow` takes 0.8 seconds, and it answers `HEAD` as well as `GET`:

```sh runnable
cat > web.py <<'EOF'
# web.py ADDRESS: a web server on port 8080 with two sites, chosen by the Host
# header. / is each site's home page and /slow a page that takes 0.8 seconds;
# every other path, and every other name, is 404 Not Found.
import sys, time
from http.server import BaseHTTPRequestHandler, HTTPServer

sites = {"shop.lab.test": "shop", "api.lab.test": "api"}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self):
        host = (self.headers.get("Host") or "").split(":")[0]
        site = sites.get(host)
        if site is None:
            code, body = 404, "no site called %s here\n" % (host or "(none)")
        elif self.path == "/":
            code, body = 200, "%s home\n" % site
        elif self.path == "/slow":
            time.sleep(0.8)
            code, body = 200, "%s slow page\n" % site
        else:
            code, body = 404, "%s has no %s\n" % (site, self.path)
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        return data

    def do_GET(self):
        self.wfile.write(self.answer())

    def do_HEAD(self):
        self.answer()

    def log_message(self, *args):
        pass


HTTPServer((sys.argv[1], 8080), Handler).serve_forever()
EOF
```

**`protocol_version = "HTTP/1.1"`** makes it keep each connection open after an answer, for the next request, as real web servers do; that matters below. The status service answers the word `status`:

```sh runnable
cat > status.py <<'EOF'
# status.py ADDRESS: a status service on UDP port 9999. It answers the word
# status with a line about its jobs, and anything else with "unknown command".
import socket, sys

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind((sys.argv[1], 9999))
while True:
    data, peer = s.recvfrom(512)
    if data.strip() == b"status":
        s.sendto(b"ok: 3 jobs queued, 2 workers\n", peer)
    else:
        s.sendto(b"unknown command\n", peer)
EOF
```

The DNS server is the one of *Packet capture*:

```sh runnable
cat > dns.py <<'EOF'
# dns.py ADDRESS NAME=IP...: a stand-in for a DNS server. It answers A questions
# for the names it is given, says a name it knows has no other records, and that
# every other name does not exist.
import socket, struct, sys

names = dict(arg.split("=") for arg in sys.argv[2:])
types = {1: "A", 28: "AAAA"}
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind((sys.argv[1], 53))
while True:
    query, peer = s.recvfrom(512)
    labels, i = [], 12
    while query[i]:
        labels.append(query[i + 1:i + 1 + query[i]].decode())
        i += 1 + query[i]
    name = ".".join(labels)
    qtype = struct.unpack(">H", query[i + 1:i + 3])[0]
    print(peer[0], "asks for", types.get(qtype, qtype), name, flush=True)
    answer = b""
    if name in names and qtype == 1:
        answer = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(names[name])
    flags = 0x8580 if name in names else 0x8583
    header = query[:2] + struct.pack(">HHHHH", flags, 1, 1 if answer else 0, 0, 0)
    s.sendto(header + query[12:i + 5] + answer, peer)
EOF
```

The firewall, and `cl.sh`, which runs a command in `cl` with this folder's `resolv.conf` and `hosts`, as in *Packet capture*, and also as you instead of root: **`setpriv`** switches to the user and group `sudo` came from, `SUDO_UID` and `SUDO_GID`, and `--reset-env` gives the command your own `HOME` and `PATH`. Clients need no privileges, and files they write are yours:

```sh runnable
cat > fw.nft <<'EOF'
# fw.nft: srv's firewall. It drops TCP port 8082 and UDP port 9997, and
# rejects TCP port 8084.
table inet fw {
  chain input {
    type filter hook input priority 0;
    tcp dport 8082 drop
    udp dport 9997 drop
    tcp dport 8084 reject with icmpx admin-prohibited
  }
}
EOF
printf 'nameserver 10.154.1.1\noptions timeout:1 attempts:1\n' > resolv.conf
printf '127.0.0.1 localhost\n' > hosts
cat > cl.sh <<'EOF'
# cl.sh COMMAND...: runs COMMAND in the namespace cl, with this folder's
# resolv.conf and hosts mounted over the ones in /etc, and as you, not root
cd "$(dirname "$0")" || exit 1
exec sudo ip netns exec cl sh -c 'mount --bind resolv.conf /etc/resolv.conf; mount --bind hosts /etc/hosts; exec setpriv --reuid="$SUDO_UID" --regid="$SUDO_GID" --init-groups --reset-env "$@"' sh "$@"
EOF
```

```console runnable
$ sh lab.sh

$ sh cl.sh id -un
learner

$ sh cl.sh getent hosts api.lab.test
10.154.1.1      api.lab.test
```

## A request by hand

**`nc`**, *netcat*, connects to an address and port, sends what it reads on its input, and prints what comes back. HTTP is lines of text, so a request is a few lines: the **request line**, a method, a path and the protocol's version; then **headers**, one per line, `Name: value`; then an empty line, which ends them. Each line ends with **`\r\n`**, a carriage return and a line feed, which `printf` writes:

```console runnable
$ printf 'GET / HTTP/1.0\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh nc 10.154.1.1 8080
HTTP/1.1 200 OK
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 03:11:56 GMT
Content-Type: text/plain
Content-Length: 10

shop home
```

The answer has the same shape: the **status line**, `HTTP/1.1 200 OK`, the version the server speaks, the status code and its reason; headers; an empty line; then the **body**, as many bytes as **`Content-Length`** says. **`Host`** is the header that picks the site: one server, at one address, holds many sites, and only the name in the request tells them apart. Without it, or with a name it does not serve:

```console runnable
$ printf 'GET / HTTP/1.0\r\n\r\n' | sh cl.sh nc 10.154.1.1 8080
HTTP/1.1 404 Not Found
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 03:11:56 GMT
Content-Type: text/plain
Content-Length: 27

no site called (none) here

$ printf 'GET / HTTP/1.0\r\nHost: www.lab.test\r\n\r\n' | sh cl.sh nc 10.154.1.1 8080 | tail -n 1
no site called www.lab.test here
```

A `404` with a body that says why is the server talking; a page that works in a browser and fails here was asked for with a different `Host`.

### The session that does not end

Those requests said `HTTP/1.0`, and the server closed the connection after its answer, which ended `nc`. In **HTTP/1.1**, a connection stays open after the answer, for the next request. Ask that way, and `nc` prints the page and then waits for more; **`timeout 3`** stops it, and its exit status, `124`, says it had to:

```console runnable
$ printf 'GET / HTTP/1.1\r\nHost: shop.lab.test\r\n\r\n' | timeout 3 sh cl.sh nc 10.154.1.1 8080; echo "exit $?"
HTTP/1.1 200 OK
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 03:11:56 GMT
Content-Type: text/plain
Content-Length: 10

shop home
exit 124
```

`nc` read the end of its input and kept the connection; the server waited for the next request on it. Either side has to say it is done. **`-N`** makes `nc` shut down its sending half when its input ends: the server reads *end of file*, knows no request is coming, and closes. **`-q 1`** makes `nc` quit a second after its input ends, whatever the server does. Or the request asks with **`Connection: close`**:

```console runnable
$ printf 'GET / HTTP/1.1\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh nc -N 10.154.1.1 8080 | head -n 1
HTTP/1.1 200 OK

$ printf 'GET / HTTP/1.1\r\nHost: api.lab.test\r\nConnection: close\r\n\r\n' | sh cl.sh nc 10.154.1.1 8080 | tail -n 1
api home
```

A script that pipes into `nc` and sometimes hangs is usually waiting here.

Typed by hand, `sh cl.sh nc 10.154.1.1 8080` connects and waits: each line you type is sent when you press Enter, **Ctrl-D** ends your input, and **Ctrl-C** ends `nc`. The terminal sends `\n` alone at each Enter. This server accepts that, and some servers insist on `\r\n`: **`-C`** sends `\r\n` at the end of each line. **`-v`** says what `nc` did before the data, and **`-w 2`** gives up on a connection that does not open in two seconds; without `-v`, `nc` fails without a word:

```console runnable
$ printf 'GET / HTTP/1.0\r\nHost: api.lab.test\r\n\r\n' | sh cl.sh nc -v -w 2 10.154.1.1 8080 | head -n 2
Connection to 10.154.1.1 8080 port [tcp/http-alt] succeeded!
HTTP/1.1 200 OK
Server: BaseHTTP/0.6 Python/3.14.4

$ sh cl.sh nc -w 2 10.154.1.1 8084; echo "exit $?"
exit 1

$ sh cl.sh nc -v -w 2 10.154.1.1 8084
nc: connect to 10.154.1.1 port 8084 (tcp) failed: No route to host
```

The three ways a connection fails, *refused*, *timed out* and *no route to host*, and what each says about where to look, are in *A troubleshooting method*.

## UDP: ask, and wait

UDP has no connection to open: a datagram goes out, and an answer comes back or does not. **`-u`** sends what `nc` reads as one datagram, and **`-w 1`** waits a second for an answer after its input ends; without `-w`, `nc -u` waits for more as long as you let it. Ask the status service:

```console runnable
$ echo status | sh cl.sh nc -u -w 1 10.154.1.1 9999
ok: 3 jobs queued, 2 workers

$ echo hello | sh cl.sh nc -u -w 1 10.154.1.1 9999
unknown command
```

Now **`-z`**, which with TCP proves a port open by opening a connection. With UDP there is nothing to open: `nc` sends a few bytes and waits. Silence counts as success; only an ICMP *port unreachable* from the host says the port is closed. Port 9999 has the service, 9998 nothing, and 9997 is dropped by the firewall:

```console runnable
$ for p in 9997 9998 9999; do sh cl.sh nc -zvu -w 1 10.154.1.1 $p; echo "$p: exit $?"; done
Connection to 10.154.1.1 9997 port [udp/*] succeeded!
9997: exit 0
9998: exit 1
Connection to 10.154.1.1 9999 port [udp/*] succeeded!
9999: exit 0
```

The closed port failed with no message, and the dropped port *succeeded*, the same as the open one: a firewall that drops looks like a service that does not answer what `nc` sent. And a closed port, for a plain `nc -u`, is just no answer, with exit status 0:

```console runnable
$ echo status | sh cl.sh nc -u -w 1 10.154.1.1 9998; echo "exit $?"
exit 0
```

So a UDP service is tested by asking it something it answers, as `status` above, or with its own client, `dig` for DNS. **`socat`**, below, does report the port unreachable. And every UDP test is at the mercy of the ICMP rate limit, which the lab turned off on `srv`.

## Being the server

**`nc -l`** listens instead of connecting: the other end of a test. *Ports and sockets* used it to hold ports open; here it answers two questions. The first: does traffic reach this port at all, before the real service exists? Listen on `srv`'s port 8084 and connect from `cl`:

```console runnable
$ sudo ip netns exec srv nc -d -l 8084 < /dev/null > got.txt &
[1] 339361

$ echo hello | sh cl.sh nc -v -N -w 2 10.154.1.1 8084
nc: connect to 10.154.1.1 port 8084 (tcp) failed: No route to host

$ sudo pkill -x nc; wait $!
[1]+  Terminated                 sudo ip netns exec srv nc -d -l 8084 < /dev/null > got.txt
```

Something listened, and the connection still failed: the firewall rejects before any program sees the packet. **`-d`** keeps `nc` from reading its input: a job in the background that reads the terminal is stopped by the shell. The same test on a port the firewall allows:

```console runnable
$ sudo ip netns exec srv nc -d -l 9000 < /dev/null > got.txt &
[1] 339406

$ echo hello | sh cl.sh nc -v -N 10.154.1.1 9000; wait $!; cat got.txt
Connection to 10.154.1.1 9000 port [tcp/*] succeeded!
[1]+  Done                       sudo ip netns exec srv nc -d -l 9000 < /dev/null > got.txt
hello
```

The second question: what exactly does a client send? Point it at a listener and read what arrives. Start the listener first, on your own machine's loopback, `127.0.0.1`; then `curl` posts a form to it. `nc` never answers, so `curl` gives up after two seconds, `-m 2`, and the request is in the file. **`cat -A`** shows each `\r` as `^M` and each line's end as `$`, and the `echo` after it ends the last line, which has no line end of its own:

```console runnable
$ nc -d -l 127.0.0.1 9001 > request.txt &
[1] 339437

$ curl -s -m 2 -d 'name=cl&size=3' http://127.0.0.1:9001/form; echo "curl: exit $?"; wait $!
[1]+  Done                       nc -d -l 127.0.0.1 9001 > request.txt
curl: exit 28

$ cat -A request.txt; echo
POST /form HTTP/1.1^M$
Host: 127.0.0.1:9001^M$
User-Agent: curl/8.18.0^M$
Accept: */*^M$
Content-Length: 14^M$
Content-Type: application/x-www-form-urlencoded^M$
^M$
name=cl&size=3
```

Every header `curl` adds is there, `User-Agent`, `Accept`, `Content-Length` and `Content-Type`, which a program's own log rarely shows, and the body after the empty line, exactly the bytes given, with no line end. `nc -l` takes one connection and exits when it closes; **`-k`** keeps it listening for the next one.

## ncat

**`ncat`** is the Nmap project's netcat: the same idea, with TLS, access rules and a way to run a program per connection. Its messages say a little more; and when its input ends, it shuts down its sending half itself, so an HTTP/1.1 request does not hang:

```console runnable
$ printf 'GET / HTTP/1.1\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh ncat -v 10.154.1.1 8080
Ncat: Version 7.98 ( https://nmap.org/ncat )
Ncat: Connected to 10.154.1.1:8080.
HTTP/1.1 200 OK
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 03:12:08 GMT
Content-Type: text/plain
Content-Length: 10

shop home
Ncat: 39 bytes sent, 148 bytes received in 0.01 seconds.

$ sh cl.sh ncat -v -w 2 10.154.1.1 8082 < /dev/null
Ncat: Version 7.98 ( https://nmap.org/ncat )
Ncat: TIMEOUT.
```

**`--ssl`** speaks TLS. Port 8443 is the TLS front: `socat` on `srv` takes TLS connections with `cert.pem` and passes what is inside to port 8080. `ncat -v` shows the certificate it was given:

```console runnable
$ printf 'GET / HTTP/1.0\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh ncat -v --ssl 10.154.1.1 8443
Ncat: Version 7.98 ( https://nmap.org/ncat )
Ncat: Subject: CN=shop.lab.test
Ncat: Issuer: CN=shop.lab.test
Ncat: SHA-1 fingerprint: E362 37A9 4B58 ACF2 A2E7 60CA C51B 0EE5 B980 DABF
Ncat: Certificate verification failed (self-signed certificate).
Ncat: SSL connection to 10.154.1.1:8443.
Ncat: SHA-1 fingerprint: E362 37A9 4B58 ACF2 A2E7 60CA C51B 0EE5 B980 DABF
HTTP/1.1 200 OK
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 03:12:10 GMT
Content-Type: text/plain
Content-Length: 10

shop home
Ncat: 39 bytes sent, 148 bytes received in 0.02 seconds.
```

It said the verification failed and carried on: `--ssl` encrypts, and checks nothing. **`--ssl-verify`** refuses a certificate it cannot verify. Checked against the machine's own list of trusted certificates, the lab's fails, and without `-v` all `ncat` says is *Input/output error*:

```console runnable
$ printf 'GET / HTTP/1.0\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh ncat --ssl-verify 10.154.1.1 8443; echo "exit $?"
Ncat: Input/output error.
exit 1
```

**`--ssl-trustfile`** names certificates to trust, here the lab's own. Then the name is checked, and an address is no name: **`--ssl-servername`** gives the name the certificate must be for:

```console runnable
$ printf 'GET / HTTP/1.0\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh ncat --ssl-verify --ssl-trustfile cert.pem 10.154.1.1 8443; echo "exit $?"
Ncat: Certificate verification error. QUITTING.
exit 2

$ printf 'GET / HTTP/1.0\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh ncat --ssl-verify --ssl-trustfile cert.pem --ssl-servername shop.lab.test 10.154.1.1 8443 | tail -n 1
shop home
```

**`ncat -l`** with **`--sh-exec`** runs a command for each connection, its output sent back: a test server in one line. **`-k`** keeps it listening:

```console runnable
$ ncat -l -k 127.0.0.1 9002 --sh-exec 'echo "hello $NCAT_REMOTE_ADDR, it is $(date +%H:%M)"' &
[1] 339584

$ ncat 127.0.0.1 9002 < /dev/null
hello 127.0.0.1, it is 03:12

$ kill $!
[1]+  Terminated                 ncat -l -k 127.0.0.1 9002 --sh-exec 'echo "hello $NCAT_REMOTE_ADDR, it is $(date +%H:%M)"'
```

`--sh-exec` and `--exec` give the program to whoever connects. Bind such a listener to `127.0.0.1`, as here, and stop it when the test is done.

## socat

**`socat`** connects two **addresses** and copies bytes both ways between them. An address is a type and its parameters, `TCP:10.154.1.1:8080`, and options after commas; **`-`** is standard input and output. A connection to the web server:

```console runnable
$ printf 'GET / HTTP/1.1\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh socat - TCP:10.154.1.1:8080 | tail -n 1
shop home
```

When its input ends, `socat` shuts down that direction and waits half a second for the other, so it does not hang either. Its errors name the system call that failed, and **`connect-timeout`** limits the wait:

```console runnable
$ sh cl.sh socat - TCP:10.154.1.1:8081 < /dev/null
2026/10/31 03:12:11 socat[339639] W connect(5, AF=2 10.154.1.1:8081, 16): Connection refused
2026/10/31 03:12:11 socat[339639] E TCP:10.154.1.1:8081: Connection refused

$ sh cl.sh socat - TCP:10.154.1.1:8082,connect-timeout=2 < /dev/null
2026/10/31 03:12:13 socat[339655] W connecting to AF=2 10.154.1.1:8082: Connection timed out
2026/10/31 03:12:13 socat[339655] E TCP:10.154.1.1:8082: Operation now in progress
```

With UDP, **`-T 1`** ends the session after a second without data. Ask the status service:

```console runnable
$ echo status | sh cl.sh socat -T 1 - UDP:10.154.1.1:9999
ok: 3 jobs queued, 2 workers
unknown command
```

Two answers to one question. UDP has no way to say *end of file*, and since version 1.8.1 `socat` sends an empty datagram when its input ends, in case the other side takes that as the end. This service took it as a command it does not know. The option **`shut-none`**, after the address, leaves the empty datagram out:

```console runnable
$ echo status | sh cl.sh socat -T 1 - UDP:10.154.1.1:9999,shut-none
ok: 3 jobs queued, 2 workers
```

Unlike `nc`, `socat` reports the *port unreachable* a closed port sends back, while a dropped port is still silence:

```console runnable
$ echo status | sh cl.sh socat -T 1 - UDP:10.154.1.1:9998; echo "exit $?"
2026/10/31 03:12:15 socat[339713] E read(5, 0xaaaaea04c000, 8192): Connection refused
exit 1

$ echo status | sh cl.sh socat -T 1 - UDP:10.154.1.1:9997; echo "exit $?"
exit 0
```

**`OPENSSL:`** is a TLS connection, and `socat` verifies by default, against the address you gave; **`cafile`** names the certificates to trust and **`commonname`** the name to check:

```console runnable
$ printf 'GET / HTTP/1.0\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh socat - OPENSSL:10.154.1.1:8443,cafile=cert.pem
2026/10/31 03:12:15 socat[339748] W OpenSSL: Warning: this implementation does not check CRLs
2026/10/31 03:12:15 socat[339748] W refusing to set empty SNI host name
2026/10/31 03:12:15 socat[339748] E certificate is valid but its commonName does not match hostname "10.154.1.1"

$ printf 'GET / HTTP/1.0\r\nHost: shop.lab.test\r\n\r\n' | sh cl.sh socat - OPENSSL:10.154.1.1:8443,cafile=cert.pem,commonname=shop.lab.test | tail -n 1
2026/10/31 03:12:16 socat[339768] W OpenSSL: Warning: this implementation does not check CRLs
shop home
```

The warning about CRLs, lists of revoked certificates, is printed every time; `verify=0` turns checking off. The TLS front in `lab.sh` is `socat` too: **`OPENSSL-LISTEN:8443`** takes TLS connections with the certificate and key, `verify=0` there means it asks clients for no certificate, **`fork`** handles each connection in a new process, and **`reuseaddr`** lets it listen again at once after a restart. The second address, `TCP:10.154.1.1:8080`, is where each connection goes on.

The same shape makes a **relay** that shows the traffic: listen on one port, pass each connection to the real server, and **`-v`** writes everything that passes, both ways, to standard error. Put one on `cl`'s loopback and point a client at it:

```console runnable
$ sh cl.sh socat -v TCP-LISTEN:8090,bind=127.0.0.1,fork,reuseaddr TCP:10.154.1.1:8080 < /dev/null 2> relay.log &
[1] 339781

$ sleep 1; sh cl.sh curl -s -H 'Host: shop.lab.test' http://127.0.0.1:8090/
shop home

$ pkill -f '^socat -v TCP-LISTEN'; wait $!; cat relay.log
[1]+  Exit 143                   sh cl.sh socat -v TCP-LISTEN:8090,bind=127.0.0.1,fork,reuseaddr TCP:10.154.1.1:8080 < /dev/null 2> relay.log
> 2026/10/31 03:12:17.374680  length=77 from=0 to=76
GET / HTTP/1.1\r
Host: shop.lab.test\r
User-Agent: curl/8.18.0\r
Accept: */*\r
\r
< 2026/10/31 03:12:17.375231  length=148 from=0 to=147
HTTP/1.1 200 OK\r
Server: BaseHTTP/0.6 Python/3.14.4\r
Date: Sat, 31 Oct 2026 03:12:17 GMT\r
Content-Type: text/plain\r
Content-Length: 10\r
\r
shop home
2026/10/31 03:12:17 socat[339789] W exiting on signal 15
```

`>` is a block sent toward the server and `<` one coming back, with the time, its length and where in the stream it starts; each `\r` is written out. A relay is how to read a conversation between a client you cannot change and a server you cannot see into, without `sudo` and without a capture.

## telnet

**`telnet`** is the oldest of these clients, and the one many guides still reach for. Piped into, it connects, sends, and prints what comes back:

```console runnable
$ { printf 'GET / HTTP/1.0\nHost: shop.lab.test\n\n'; sleep 1; } | sh cl.sh telnet 10.154.1.1 8080
Trying 10.154.1.1...
Connected to 10.154.1.1.
Escape character is '^]'.
HTTP/1.1 200 OK
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 03:12:17 GMT
Content-Type: text/plain
Content-Length: 10

shop home
Connection closed by foreign host.
```

`Trying`, `Connected` and `Connection closed by foreign host` are `telnet`'s own. The `sleep 1` keeps its input open until the answer is in: without it, `telnet` ends the session as soon as its input ends, and prints no answer. And the request has `\n` line ends, not `\r\n`, because `telnet` is a client for the TELNET protocol, not a plain one: it sends each line end as `\r\n`, and a `\r` alone as `\r` and a NUL byte. With `\r\n` in the input, the server would get `\r\0\r\n`. A listener shows what arrives:

```console runnable
$ nc -d -l 127.0.0.1 9005 > raw.bin &
[1] 339849

$ { printf 'AB\r\nCD\n'; sleep 0.5; } | telnet 127.0.0.1 9005 > /dev/null; wait $!; od -c raw.bin
Connection closed by foreign host.
[1]+  Done                       nc -d -l 127.0.0.1 9005 > raw.bin
0000000   A   B  \r  \0  \r  \n   C   D  \r  \n
0000012
```

So `telnet` is for text, typed by hand: a byte `0xff` in the data is a TELNET command to it, and binary data is changed on the way. Typed, **Ctrl-]** gives its `telnet>` prompt, where `quit` ends the session. It has no connect timeout of its own: on a dropped port it waits until the kernel stops resending the SYN, over two minutes. Its errors:

```console runnable
$ sh cl.sh telnet 10.154.1.1 8081 < /dev/null
Trying 10.154.1.1...
telnet: Unable to connect to remote host: Connection refused

$ sh cl.sh telnet shop.lab.test 8080 < /dev/null
Server lookup failure:  shop.lab.test:8080, Name or service not known
```

As a client for testing a port, `telnet` is harmless. As a way to log in it is not: TELNET sends everything, passwords too, as plain text, and a machine running a telnet server is a finding in a security review. Log in with SSH.

## curl, step by step

**`curl`** speaks HTTP for you, and **`-v`** shows each step. The new site is not in DNS:

```console runnable
$ sh cl.sh curl -sS http://shop.lab.test:8080/; echo "exit $?"
curl: (6) Could not resolve host: shop.lab.test
exit 6
```

**`--resolve NAME:PORT:ADDRESS`** puts an entry into `curl`'s own name cache, for this one command: the URL keeps the name, so the `Host` header and, for HTTPS, the certificate check use it, and nothing else on the machine changes. With `-v`:

```console runnable
$ sh cl.sh curl -v --resolve shop.lab.test:8080:10.154.1.1 http://shop.lab.test:8080/
* Added shop.lab.test:8080:10.154.1.1 to DNS cache
* Hostname shop.lab.test was found in DNS cache
*   Trying 10.154.1.1:8080...
* Established connection to shop.lab.test (10.154.1.1 port 8080) from 10.154.1.2 port 60838
* using HTTP/1.x
> GET / HTTP/1.1
> Host: shop.lab.test:8080
> User-Agent: curl/8.18.0
> Accept: */*
>
* Request completely sent off
< HTTP/1.1 200 OK
< Server: BaseHTTP/0.6 Python/3.14.4
< Date: Sat, 31 Oct 2026 03:12:20 GMT
< Content-Type: text/plain
< Content-Length: 10
<
shop home
* Connection #0 to host shop.lab.test:8080 left intact
```

Lines with **`*`** are `curl`'s notes: the cache entry, the address it tried, and the connection, with the local address and port it came from. **`>`** lines are the request it sent, **`<`** lines the response's status line and headers, and then the body. *Left intact* means it kept the connection for another request. `-v` writes to standard error, so `curl -v URL > page.txt` keeps the page and still shows the steps.

The other ways to reach a name at an address: **`-H 'Host: shop.lab.test'`** with the address in the URL changes only the header, which for plain HTTP is enough; **`--connect-to NAME:PORT:HOST:PORT`** connects somewhere else whatever the URL says. And **`-I`** sends `HEAD`, which asks for the headers alone; **`-i`** prints the headers with the body:

```console runnable
$ sh cl.sh curl -s -H 'Host: shop.lab.test' http://10.154.1.1:8080/
shop home

$ sh cl.sh curl -sI --resolve shop.lab.test:8080:10.154.1.1 http://shop.lab.test:8080/
HTTP/1.1 200 OK
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 03:12:20 GMT
Content-Type: text/plain
Content-Length: 10

$ sh cl.sh curl -si http://api.lab.test:8080/missing
HTTP/1.1 404 Not Found
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 03:12:20 GMT
Content-Type: text/plain
Content-Length: 20

api has no /missing
```

### Which step is slow

**`-w`** prints variables after the transfer. **`-o /dev/null`** throws the body away and **`-s`** the progress meter, so only what `-w` asks for prints. The status, the address and the size:

```console runnable
$ sh cl.sh curl -s -o /dev/null -w '%{http_code} from %{remote_ip}:%{remote_port}, %{size_download} bytes\n' http://api.lab.test:8080/
200 from 10.154.1.1:8080, 9 bytes
```

And the times, each in seconds from the start: **`time_namelookup`** when the name was resolved, **`time_connect`** when the TCP handshake was done, **`time_appconnect`** when the TLS handshake was, **`time_starttransfer`** when the first byte of the answer came, and **`time_total`**:

```console runnable
$ sh cl.sh curl -s -o /dev/null -w 'dns %{time_namelookup}  connect %{time_connect}  start %{time_starttransfer}  total %{time_total}\n' http://api.lab.test:8080/slow
dns 0.000399  connect 0.000459  start 0.801609  total 0.801631
```

Name and connection took well under a millisecond; then the 0.8 seconds between the request and the first byte are the server's. The difference between neighbouring times is one step: a slow lookup is DNS, a slow connect the network or a full listen queue, a slow first byte the program, a slow end after it a big or slow body. Over TLS, `time_appconnect` comes between; over plain HTTP it is 0. The same page, straight from the server and then through the TLS front:

```console runnable
$ sh cl.sh curl -s -o /dev/null -H 'Host: shop.lab.test' -w 'connect %{time_connect}  tls %{time_appconnect}  start %{time_starttransfer}  total %{time_total}\n' http://10.154.1.1:8080/
connect 0.000058  tls 0.000000  start 0.000293  total 0.000315

$ sh cl.sh curl -s -o /dev/null --cacert cert.pem --resolve shop.lab.test:8443:10.154.1.1 -w 'connect %{time_connect}  tls %{time_appconnect}  start %{time_starttransfer}  total %{time_total}\n' https://shop.lab.test:8443/
connect 0.000076  tls 0.003163  start 0.043755  total 0.043774
```

Straight from the server, the first byte came within a millisecond. Through the front, the handshake took a few milliseconds, and the first byte came some 40 ms after it. The server is the same, so those 40 ms are the front's, and the front is where to look next. That is the method in numbers: each step's time says where to look.

### What went wrong

`curl` exits with a number that says which step failed, and **`-sS`** keeps the progress meter away and the error message in. For a connection, `curl` 8 says *Could not connect to server* for every reason; **`-v`** has the line that gives it:

```console runnable
$ sh cl.sh curl -sS http://10.154.1.1:8081/; echo "exit $?"
curl: (7) Failed to connect to 10.154.1.1 port 8081 after 0 ms: Could not connect to server
exit 7

$ sh cl.sh curl -v http://10.154.1.1:8084/ 2>&1 | grep 'failed:'
* connect to 10.154.1.1 port 8084 from 10.154.1.2 port 48566 failed: No route to host

$ sh cl.sh curl -sS --connect-timeout 2 http://10.154.1.1:8082/; echo "exit $?"
curl: (28) Connection timed out after 2009 milliseconds
exit 28

$ sh cl.sh curl -sS -m 0.5 http://api.lab.test:8080/slow; echo "exit $?"
curl: (28) Operation timed out after 512 milliseconds with 0 bytes received
exit 28
```

**`--connect-timeout`** limits the connection, and **`-m`**, `--max-time`, the whole transfer; both end in 28. A `-w '%{http_code}'` on a connection that never opened prints `000`. An answer that is an error is still a success to `curl`, exit 0; **`-f`**, `--fail`, makes a status of 400 or more exit 22, and **`--fail-with-body`** does the same and still prints the body:

```console runnable
$ sh cl.sh curl -s -o /dev/null -w '%{http_code}\n' http://10.154.1.1:8081/
000

$ sh cl.sh curl -sS http://api.lab.test:8080/missing; echo "exit $?"
api has no /missing
exit 0

$ sh cl.sh curl -sSf http://api.lab.test:8080/missing; echo "exit $?"
curl: (22) The requested URL returned error: 404
exit 22
```

Over HTTPS the certificate is checked, and the self-signed one fails until you say to trust it. The name it is checked against is the URL's: with an address there, no certificate for a name can match:

```console runnable
$ sh cl.sh curl -sS --resolve shop.lab.test:8443:10.154.1.1 https://shop.lab.test:8443/; echo "exit $?"
curl: (60) SSL certificate OpenSSL verify result: self-signed certificate (18)
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
exit 60

$ sh cl.sh curl -sS --cacert cert.pem --resolve shop.lab.test:8443:10.154.1.1 https://shop.lab.test:8443/
shop home

$ sh cl.sh curl -sS --cacert cert.pem -H 'Host: shop.lab.test' https://10.154.1.1:8443/; echo "exit $?"
curl: (60) SSL: no alternative certificate subject name matches target ipv4 address '10.154.1.1'
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
exit 60
```

**`--cacert`** names a file of certificates to trust instead of the system's. **`-k`**, `--insecure`, skips the check, which tells you the rest works, and never fixes anything. The codes:

| Exit | Meaning | Look at |
|---|---|---|
| 6 | could not resolve the name | DNS, `/etc/hosts`, the name's spelling |
| 7 | could not connect: refused or no route | the port, the firewall, `-v` for which |
| 22 | the server answered 400 or more, with `-f` | the request, the server's log |
| 28 | timed out | a firewall that drops, a slow server, `-w` for which step |
| 60 | the certificate cannot be verified | the CA, the name in the URL, the clock |

## wget

**`wget`** downloads; for tests, its output says each step in words. **`-S`** prints the server's headers, **`-O /dev/null`** throws the page away, and **`--progress=dot`** shows the progress as dots, instead of a bar as wide as the terminal:

```console runnable
$ sh cl.sh wget -S --progress=dot -O /dev/null http://api.lab.test:8080/
--2026-10-31 03:12:25--  http://api.lab.test:8080/
Resolving api.lab.test (api.lab.test)... 10.154.1.1
Connecting to api.lab.test (api.lab.test)|10.154.1.1|:8080... connected.
HTTP request sent, awaiting response...
  HTTP/1.1 200 OK
  Server: BaseHTTP/0.6 Python/3.14.4
  Date: Sat, 31 Oct 2026 03:12:25 GMT
  Content-Type: text/plain
  Content-Length: 9
Length: 9 [text/plain]
Saving to: '/dev/null'

     0K                                                       100% 4.79M=0s

2026-10-31 03:12:25 (4.79 MB/s) - '/dev/null' saved [9/9]
```

**`--spider`** checks a page is there without downloading it. `wget` retries: 20 tries by default, though not after a refusal or a `404`, and with long timeouts, so a test gives **`-t 1`**, one try, and **`-T 2`**, two seconds for each wait. Its exit status says what kind of failure it was: **4** for the network, **5** for a certificate, **8** for an error answer from the server:

```console runnable
$ sh cl.sh wget --spider http://api.lab.test:8080/missing; echo "exit $?"
Spider mode enabled. Check if remote file exists.
--2026-10-31 03:12:26--  http://api.lab.test:8080/missing
Resolving api.lab.test (api.lab.test)... 10.154.1.1
Connecting to api.lab.test (api.lab.test)|10.154.1.1|:8080... connected.
HTTP request sent, awaiting response... 404 Not Found
Remote file does not exist -- broken link!!!

exit 8

$ sh cl.sh wget -t 1 -T 2 -O /dev/null http://10.154.1.1:8082/; echo "exit $?"
--2026-10-31 03:12:26--  http://10.154.1.1:8082/
Connecting to 10.154.1.1:8082... failed: Connection timed out.
Giving up.

exit 4

$ sh cl.sh wget -O /dev/null https://10.154.1.1:8443/; echo "exit $?"
--2026-10-31 03:12:28--  https://10.154.1.1:8443/
Connecting to 10.154.1.1:8443... connected.
ERROR: The certificate of '10.154.1.1' is not trusted.
ERROR: The certificate of '10.154.1.1' doesn't have a known issuer.
The certificate's owner does not match hostname '10.154.1.1'
exit 5
```

**`--ca-certificate=cert.pem`** trusts a certificate, as `curl --cacert` does, and `--no-check-certificate` skips the check. `wget` has no `--resolve`; `--header 'Host: …'` changes the header for plain HTTP.

**`wcurl`** is a short script that comes with `curl` and downloads files with the options a download wants. **`--dry-run`** prints the `curl` command it would run, one word to a line:

```console runnable
$ sh cl.sh wcurl --dry-run http://api.lab.test:8080/slow
curl
--fail
--globoff
--location
--proto-default
https
--remote-time
--retry
5
--no-clobber
--output
slow
http://api.lab.test:8080/slow
```

The file is named after the URL's last part, **`--no-clobber`** keeps an existing file and writes `slow.1` instead, **`--retry 5`** tries again after an error that may pass, a timeout or an answer such as `503`, waiting 1, 2, 4, 8 and then 16 seconds: half a minute before it fails. `curl` counts a name that does not resolve as a timeout too, so a typo in the name also takes half a minute. **`--fail`** keeps an error page from being saved as the file. **`--curl-options`** adds `curl` options of your own:

```console runnable
$ sh cl.sh wcurl --curl-options=--no-progress-meter http://api.lab.test:8080/slow; ls -l slow
-rw-r--r-- 1 learner learner 14 Oct 31 03:12 slow
```

## Which tool

| To | Use |
|---|---|
| send a text protocol's lines and see the raw answer | `printf … \| nc -N`, or `ncat` |
| test a UDP service | ask it something: `echo … \| nc -u -w 1`, or `socat -T 1 - UDP:…,shut-none` |
| see what a client sends | `nc -d -l PORT > file`, and point the client at it |
| speak TLS by hand | `ncat --ssl-verify`, `socat - OPENSSL:…` |
| watch a conversation pass | a `socat -v` relay |
| test HTTP, see each step, time it | `curl -v`, `curl -w` |
| reach a name DNS does not know | `curl --resolve` |
| download a file | `wcurl`, `wget` |

## Cleaning up

```console runnable
$ sudo pkill -f '^python3 (web|status|dns)\.py'; sudo pkill -f '^socat OPENSSL-LISTEN'

$ sudo ip -all netns delete
```

## Mistakes

- **Waiting on a connection the server keeps open.** An HTTP/1.1 request piped into `nc` prints the answer and hangs. Give `-N`, or `-q 1`, or ask with `Connection: close`.
- **Trusting `nc -zu`.** A UDP port that *succeeds* only sent no ICMP error back: open, dropped by a firewall, or a host that is not there at all. Ask the service something it answers.
- **Forgetting `-w` with `nc -u`.** Without it, `nc` waits for more datagrams after the answer, for as long as you let it.
- **Running a listener in the background without `-d` or `< /dev/null`.** It reads the terminal, and the shell stops it: `nc` waits forever, stopped.
- **Feeding `telnet` `\r\n`.** It sends each `\r` as `\r` and a NUL byte; give it `\n` and let it send `\r\n`, or use `nc`.
- **Testing HTTPS with `-H 'Host: …'` and an address.** `curl` checks the certificate against the URL's address, not the header. Use `--resolve`.
- **Fixing a certificate error with `-k`.** It shows that everything but the certificate works. The fix is the right CA file, the right name, or the right certificate on the server.
- **Reading exit 0 as a working page.** `curl` and `nc` succeed on a `404` or `500`; check the status with `-w '%{http_code}'`, or use `-f`.

## Check yourself

```quiz
id: hb-keepalive
question: "`printf 'GET / HTTP/1.1\\r\\nHost: shop.example\\r\\n\\r\\n' | nc 10.0.0.5 80` prints the page and then never returns. Why?"
options:
  - "The server is slow to send the rest of the page"
  - text: "In HTTP/1.1 the server keeps the connection open for another request, and `nc` waits for the connection to close"
    correct: true
  - "`nc` is waiting for more input from the pipe"
  - "The request needs `-C` to end its lines"
explain: "`nc` reads the end of its input and keeps the connection; the server waits for the next request. `-N` shuts down `nc`'s sending half so the server sees the end, `-q 1` makes `nc` quit a second after its input ends, and `Connection: close` asks the server to close after answering."
```

```quiz
id: hb-udp-succeeded
question: "`nc -zvu -w 1 10.0.0.5 514` prints `succeeded!`. What does that prove?"
options:
  - "A syslog server listens on UDP port 514"
  - "The port is open and the firewall allows it"
  - text: "Only that no ICMP *port unreachable* came back: the port may be open, or dropped by a firewall"
    correct: true
  - "The host answered a datagram on that port"
explain: "UDP has no handshake. `nc -zu` sends a few bytes and counts silence as success; only an ICMP *port unreachable* says closed. Test a UDP service by asking it something it answers."
```

```quiz
id: hb-listen
question: "A program's requests to a web service fail, and its log shows only the URL. How do you see every header it sends, without `sudo` and without a capture?"
options:
  - "Run it with `strace`"
  - text: "Point it at `nc -d -l 127.0.0.1 9001 > request.txt` and read the file"
    correct: true
  - "`curl -v` the same URL"
  - "Read the server's access log"
explain: "A listener receives the request as the program sends it, headers and body. `nc` never answers, so the program gives up, and the request is in the file. `curl -v` shows what `curl` sends, not what the program does."
```

```quiz
id: hb-telnet
question: "`printf 'GET / HTTP/1.0\\r\\n\\r\\n' | telnet 10.0.0.5 80` gets `400 Bad request`, and the same `printf` into `nc` works. Why?"
options:
  - "`telnet` cannot connect to port 80"
  - text: "`telnet` speaks TELNET: it sends each `\\r` as `\\r` and a NUL byte, and each `\\n` as `\\r\\n`"
    correct: true
  - "`telnet` closes the connection before sending"
  - "The server refuses clients called `telnet`"
explain: "The server receives `\\r\\0\\r\\n` at each line end. Give `telnet` `\\n` line ends, or use a plain client such as `nc`."
```

```quiz
id: hb-curl-7
question: "`curl -sS http://10.0.0.5:8080/` says `curl: (7) Failed to connect … Could not connect to server`. How do you find out whether it was refused or had no route?"
options:
  - text: "Run it with `-v`: the line `connect to … failed:` gives the reason"
    correct: true
  - "Exit code 7 always means refused"
  - "Add `--connect-timeout 5`"
  - "Use `-f`"
explain: "`curl` 8 uses one message for every connection failure. `-v` prints `connect to 10.0.0.5 port 8080 from … failed: Connection refused`, or `No route to host`; `nc -zv` says the same."
```

```quiz
id: hb-timing
question: "`curl -w` prints `dns 0.0012  connect 0.0019  start 2.4120  total 2.4131`. Where did the time go?"
options:
  - "Resolving the name"
  - "The TCP handshake"
  - text: "Between the request and the first byte of the answer: the server took 2.4 seconds"
    correct: true
  - "Downloading a large body"
explain: "Each time counts from the start. Connect done at 0.0019, first byte at 2.4120: the wait was the server's. A slow body would show as a gap between `start` and `total`."
```

```quiz
id: hb-resolve
question: "`shop.example`, new, is not in DNS yet, and its server is `10.0.0.5`. Which command tests `https://shop.example/` there, with the certificate checked against the name, and no change to DNS or `/etc/hosts`?"
options:
  - "`curl -H 'Host: shop.example' https://10.0.0.5/`"
  - text: "`curl --resolve shop.example:443:10.0.0.5 https://shop.example/`"
    correct: true
  - "`curl -k https://10.0.0.5/`"
  - "`curl --connect-timeout 5 https://shop.example/`"
explain: "`--resolve` gives `curl` the address for the name, and the URL keeps the name, for the `Host` header and the certificate check. With the address in the URL, the certificate is checked against `10.0.0.5` and fails; `-k` checks nothing."
```

```command
id: hb-resolve-cmd
question: "With `curl`, fetch `http://shop.lab.test:8080/` from the server at `10.154.1.1`, by adding the name to `curl`'s own cache for this command."
accept:
  - "curl --resolve shop.lab.test:8080:10.154.1.1 http://shop.lab.test:8080/"
  - "curl http://shop.lab.test:8080/ --resolve shop.lab.test:8080:10.154.1.1"
  - "curl -s --resolve shop.lab.test:8080:10.154.1.1 http://shop.lab.test:8080/"
pattern: '^curl (?=(?:.* )?--resolve[ =]shop\.lab\.test:8080:10\.154\.1\.1(?: |$))(?=(?:.* )?http://shop\.lab\.test:8080/?(?: |$))(?:(?:-s|-sS|-v|--resolve[ =]shop\.lab\.test:8080:10\.154\.1\.1|http://shop\.lab\.test:8080/?)(?: |$)){2,3}$'
explain: "`--resolve NAME:PORT:ADDRESS` adds the entry for this one command. The URL keeps the name, so the `Host` header is `shop.lab.test`."
```

```command
id: hb-udp-cmd
question: "With `nc`, send the line `status` to UDP port 9999 of `10.154.1.1`, and wait one second for the answer."
accept:
  - "echo status | nc -u -w 1 10.154.1.1 9999"
  - "echo status | nc -w 1 -u 10.154.1.1 9999"
  - "printf 'status\\n' | nc -u -w 1 10.154.1.1 9999"
pattern: '^(?:echo status|printf ''status\\n'') \| nc (?:-u -w ?1|-w ?1 -u|-uw ?1) 10\.154\.1\.1 9999$'
explain: "`-u` sends the line as one datagram, and `-w 1` waits a second after the input ends; without it, `nc` waits for more as long as you let it."
```

```command
id: hb-listen-cmd
question: "Listen with `nc` on `127.0.0.1` port 9001, without reading your terminal, and write what arrives to `request.txt`."
accept:
  - "nc -d -l 127.0.0.1 9001 > request.txt"
  - "nc -l -d 127.0.0.1 9001 > request.txt"
  - "nc -dl 127.0.0.1 9001 > request.txt"
pattern: '^nc (?:-d -l|-l -d|-dl|-ld) 127\.0\.0\.1 9001 ?> ?request\.txt$'
explain: "`-l` listens, and `-d` keeps `nc` from reading its input, so it can run in the background. `nc -l` takes one connection and exits when it closes."
```

```command
id: hb-code-cmd
question: "With `curl`, print only the HTTP status code of `http://10.154.1.1:8080/`: no body, no progress meter."
accept:
  - "curl -s -o /dev/null -w '%{http_code}' http://10.154.1.1:8080/"
  - "curl -so /dev/null -w '%{http_code}\\n' http://10.154.1.1:8080/"
  - "curl -s -o /dev/null -w \"%{http_code}\" http://10.154.1.1:8080/"
pattern: '^curl (?=(?:.* )?-(?:s|so|sS)(?: |$| ?/dev/null))(?=(?:.* )?(?:-o ?|-so ?)/dev/null(?: |$))(?=(?:.* )?-w ?(?:''%\{http_code\}(?:\\n)?''|"%\{http_code\}(?:\\n)?")(?: |$))(?:(?:-s|-sS|-o ?/dev/null|-so ?/dev/null|-w ?(?:''%\{http_code\}(?:\\n)?''|"%\{http_code\}(?:\\n)?")|http://10\.154\.1\.1:8080/?)(?: |$)){3,4}$'
explain: "`-o /dev/null` throws the body away, `-s` the progress meter, and `-w '%{http_code}'` prints the status after the transfer: `000` if no answer came."
```

## Practice

```task
id: hb-vhost
title: The site DNS does not know
goal: |
  `srv`, at `10.154.11.1`, serves several sites on port 8080, told apart by name, and the new one, `stage.lab.test`, is not in DNS yet. From the namespace `cl`, save the page `/version` of `stage.lab.test` to `version.txt` in `~/lab/network-troubleshooting/tasks/vhost`: the page alone, without headers.
setup: |
  for n in cl srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/vhost; mkdir -p $D; cd $D || exit 1; rm -f version.txt
  for n in cl srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n cl link add eth0 type veth peer name eth0 netns srv
  sudo ip -n cl addr add 10.154.11.2/24 dev eth0; sudo ip -n srv addr add 10.154.11.1/24 dev eth0
  sudo ip -n cl link set eth0 up; sudo ip -n srv link set eth0 up
  cat > sites.py <<'EOF'
  import sys
  from http.server import BaseHTTPRequestHandler, HTTPServer
  pages = {("www.lab.test", "/"): "www home\n", ("www.lab.test", "/version"): "www 2.3.9\n",
           ("stage.lab.test", "/"): "stage home\n", ("stage.lab.test", "/version"): "stage 2.4.1-rc2\n"}
  class Handler(BaseHTTPRequestHandler):
      protocol_version = "HTTP/1.1"
      def do_GET(self):
          host = (self.headers.get("Host") or "").split(":")[0]
          body = pages.get((host, self.path))
          code = 200 if body else 404
          data = (body or "no page %s on %s\n" % (self.path, host or "(none)")).encode()
          self.send_response(code)
          self.send_header("Content-Length", str(len(data)))
          self.end_headers()
          self.wfile.write(data)
      def log_message(self, *args):
          pass
  HTTPServer((sys.argv[1], 8080), Handler).serve_forever()
  EOF
  sudo setsid -f ip netns exec srv python3 sites.py 10.154.11.1 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec srv ss -Htln 'sport = :8080' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  rm -f sites.py
hints:
  - 'The server picks the site by the `Host` header. From `cl`, `sudo ip netns exec cl curl -s http://10.154.11.1:8080/version` asks with the address as the name, and gets *no page*.'
  - '`curl --resolve stage.lab.test:8080:10.154.11.1` gives `curl` the address of the name for one command, and the URL keeps the name. `-H ''Host: stage.lab.test''` with the address in the URL works too. Leave out `-i` and `-v` from what goes into the file.'
  - '`cd ~/lab/network-troubleshooting/tasks/vhost; sudo ip netns exec cl curl -s --resolve stage.lab.test:8080:10.154.11.1 http://stage.lab.test:8080/version > version.txt`.'
checks:
  - name: version.txt holds stage.lab.test's /version page, alone
    run: |
      cat /home/learner/lab/network-troubleshooting/tasks/vhost/version.txt
    expect: "stage 2.4.1-rc2"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/vhost
  sudo ip netns exec cl curl -s --resolve stage.lab.test:8080:10.154.11.1 http://stage.lab.test:8080/version > version.txt
```

```task
id: hb-udp
title: The port that answers
goal: |
  A status service on `srv`, at `10.154.21.1`, listens on one of the UDP ports 7000 to 7009, and answers the line `status`. Find it from the namespace `cl`, ask it, and save its answer to `answer.txt` in `~/lab/network-troubleshooting/tasks/udp`.
setup: |
  for n in cl srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/udp; mkdir -p $D; cd $D || exit 1; rm -f answer.txt
  for n in cl srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip netns exec srv sysctl -q -w net.ipv4.icmp_ratelimit=0
  sudo ip -n cl link add eth0 type veth peer name eth0 netns srv
  sudo ip -n cl addr add 10.154.21.2/24 dev eth0; sudo ip -n srv addr add 10.154.21.1/24 dev eth0
  sudo ip -n cl link set eth0 up; sudo ip -n srv link set eth0 up
  printf 'table inet fw {\n  chain input {\n    type filter hook input priority 0;\n    udp dport { 7001-7005, 7007-7009 } drop\n  }\n}\n' | sudo ip netns exec srv nft -f -
  cat > jobs.py <<'EOF'
  import socket, sys
  s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
  s.bind((sys.argv[1], 7006))
  while True:
      data, peer = s.recvfrom(512)
      s.sendto(b"ok: 12 jobs queued, oldest 41 s\n" if data.strip() == b"status" else b"unknown command\n", peer)
  EOF
  sudo setsid -f ip netns exec srv python3 jobs.py 10.154.21.1 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec srv ss -Hlun 'sport = :7006' | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  rm -f jobs.py
hints:
  - '`nc -zvu` cannot tell an open UDP port from a dropped one: both *succeed*. Ask each port instead, and only the service answers.'
  - '`echo status | sudo ip netns exec cl nc -u -w 1 10.154.21.1 PORT` asks one port and waits a second. A loop over `$(seq 7000 7009)` asks them all; its output is the one answer.'
  - '`cd ~/lab/network-troubleshooting/tasks/udp; for p in $(seq 7000 7009); do echo status | sudo ip netns exec cl nc -u -w 1 10.154.21.1 $p; done > answer.txt`.'
checks:
  - name: answer.txt holds the status service's answer
    run: |
      cat /home/learner/lab/network-troubleshooting/tasks/udp/answer.txt
    expect: "ok: 12 jobs queued, oldest 41 s"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/udp
  for p in $(seq 7000 7009); do echo status | sudo ip netns exec cl nc -u -w 1 10.154.21.1 $p; done > answer.txt
```

```task
id: hb-client
title: What the client sends
goal: |
  `report.sh`, in `~/lab/network-troubleshooting/tasks/client`, sends a report to the URL it is given. Find out exactly what it sends: give it a URL on your own machine, with the path `/report`, that a listener of yours receives, and save the whole request, headers and body, to `request.txt` in the same folder.
setup: |
  D=/home/learner/lab/network-troubleshooting/tasks/client; mkdir -p $D; cd $D || exit 1; rm -f request.txt
  cat > report.sh <<'EOF'
  # report.sh URL: sends this machine's disk report to URL
  curl -s -m 2 -H 'X-Report-Id: 4471' --json '{"disk": 91}' "$1" > /dev/null
  EOF
hints:
  - 'A listener receives the request as the client sends it: start `nc -d -l 127.0.0.1 9000 > request.txt` in the background, then run `sh report.sh http://127.0.0.1:9000/report`.'
  - '`nc` never answers, so the client gives up after two seconds, closes the connection, and `nc` exits. `wait $!` waits for it; then read `request.txt`.'
  - '`cd ~/lab/network-troubleshooting/tasks/client; nc -d -l 127.0.0.1 9000 > request.txt &`, then `sh report.sh http://127.0.0.1:9000/report; wait $!`.'
checks:
  - name: request.txt holds the whole request report.sh sent to /report
    run: |
      f=/home/learner/lab/network-troubleshooting/tasks/client/request.txt
      [ -f "$f" ] || { echo "no request.txt"; exit 0; }
      t=$(tr -d '\r' < "$f")
      first=$(printf '%s\n' "$t" | head -n 1)
      id=no; printf '%s\n' "$t" | grep -qx 'X-Report-Id: 4471' && id=yes
      agent=no; printf '%s\n' "$t" | grep -q '^User-Agent: curl/' && agent=yes
      type=no; printf '%s\n' "$t" | grep -qx 'Content-Type: application/json' && type=yes
      body=no; [ "$(printf '%s\n' "$t" | tail -n 1)" = '{"disk": 91}' ] && body=yes
      echo "request line: $first; id: $id, agent: $agent, type: $type, body: $body"
    expect: "request line: POST /report HTTP/1.1; id: yes, agent: yes, type: yes, body: yes"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/client
  nc -d -l 127.0.0.1 9000 > request.txt &
  sleep 1; sh report.sh http://127.0.0.1:9000/report; wait $!
```
