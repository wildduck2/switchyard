---
id: reading-captures
title: "Reading captures"
summary: "Capture a client's lookups and fetches on both sides of a router, then read them with `tshark`, the terminal form of Wireshark: its columns, display filters on named fields, fields printed as columns, whole conversations followed as text, how long a server took to answer, and summaries. Then describe, cut, split and merge the files with `capinfos`, `editcap` and `mergecap`."
minutes: 60
objectives:
  - Read a capture file with `tshark` and its columns, and tell its display filters from `tcpdump`'s capture filters
  - Choose packets with display filters on named fields, joined with `&&`, `||` and `!`, and with `contains` and `matches`
  - Print chosen fields as columns or CSV with `-T fields`, and find a field's name with `-G fields`
  - Find each TCP conversation with `-z conv,tcp` and `tcp.stream`, follow one as text, and measure a server's answer with `http.time`
  - Summarise, cut, split and merge capture files with `-z`, `capinfos`, `editcap` and `mergecap`
sources:
  - title: "tshark(1)"
    url: https://www.wireshark.org/docs/man-pages/tshark.html
  - title: "wireshark-filter(4)"
    url: https://www.wireshark.org/docs/man-pages/wireshark-filter.html
  - title: "capinfos(1)"
    url: https://www.wireshark.org/docs/man-pages/capinfos.html
  - title: "editcap(1)"
    url: https://www.wireshark.org/docs/man-pages/editcap.html
  - title: "mergecap(1)"
    url: https://www.wireshark.org/docs/man-pages/mergecap.html
resources:
  - title: "Wireshark display filter reference"
    url: https://www.wireshark.org/docs/dfref/
    kind: reference
    note: "Every field `tshark` knows, protocol by protocol, with its type: the same list `tshark -G fields` prints."
  - title: "Wireshark User's Guide: Building display filter expressions"
    url: https://www.wireshark.org/docs/wsug_html_chunked/ChWorkBuildDisplayFilterSection.html
    kind: guide
    note: "The comparison operators, `contains` and `matches`, slices, functions, and how `!=` treats fields with several values."
---

## A capture to read

*Packet capture* wrote packets to a file with `tcpdump` and read them back one line each. A capture of a real problem is longer, and the question is usually narrower: which request got the error, how long the server took, which names did not resolve. **`tshark`** answers those. It is the terminal program of **Wireshark**: the same decoders, called *dissectors*, for thousands of protocols, and the same **display filters**, which choose packets by the names of their fields, `http.response.code` or `dns.qry.name`, after they are decoded. It reads the pcap files `tcpdump` writes.

The lab is the one of *Packet capture*, on new addresses: `cl` at `10.153.1.2`, the router `gw` at `10.153.1.1` and `10.153.2.1`, which also answers DNS questions, and `srv` at `10.153.2.2`. One script builds it:

```console runnable
$ mkdir -p ~/lab/network-troubleshooting/reading; cd ~/lab/network-troubleshooting/reading
```

```sh runnable
cat > lab.sh <<'EOF'
# lab.sh: builds cl, gw and srv as in Packet capture, on 10.153.1.0/24 and
# 10.153.2.0/24, and starts web.py on srv and dns.py on gw
for n in cl gw srv; do
  sudo ip netns add $n
  sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
  sudo ip -n $n link set lo up
done
sudo ip -n cl link add eth0 address 02:00:00:00:53:02 type veth peer name eth0 address 02:00:00:00:53:01 netns gw
sudo ip -n gw link add eth1 address 02:00:00:00:54:01 type veth peer name eth0 address 02:00:00:00:54:02 netns srv
sudo ip -n cl addr add 10.153.1.2/24 dev eth0; sudo ip -n gw addr add 10.153.1.1/24 dev eth0
sudo ip -n gw addr add 10.153.2.1/24 dev eth1; sudo ip -n srv addr add 10.153.2.2/24 dev eth0
for l in cl:eth0 gw:eth0 gw:eth1 srv:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
sudo ip -n cl route add default via 10.153.1.1; sudo ip -n srv route add default via 10.153.2.1
sudo ip netns exec gw sysctl -q -w net.ipv4.ip_forward=1
sudo setsid -f ip netns exec srv python3 web.py 10.153.2.2 < /dev/null > web.log 2>&1
sudo setsid -f ip netns exec gw python3 dns.py 10.153.1.1 app.lab.test=10.153.2.2 < /dev/null > dns.log 2>&1
EOF
```

**`setsid -f`** starts each server in a session of its own, detached from your shell: they are not your shell's jobs, so a bare `wait` later waits only for the captures. The servers are the next two files. `web.py` is a small web server, written with Python's `http.server` module: `/` is a page, `/report` a page that takes over a second to make, and anything else is *404 Not Found*:

```sh runnable
cat > web.py <<'EOF'
# web.py ADDRESS: a web server on port 8080. / is a page, /report a page that
# takes 1.2 seconds, and every other path is 404 Not Found.
import sys, time
from http.server import BaseHTTPRequestHandler, HTTPServer


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/report":
            time.sleep(1.2)
        pages = {"/": b"hello from srv\n", "/report": b"report ready\n"}
        body = pages.get(self.path, b"not here\n")
        self.send_response(200 if self.path in pages else 404)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


HTTPServer((sys.argv[1], 8080), Handler).serve_forever()
EOF
```

`dns.py` is the stand-in DNS server of *A troubleshooting method*, and `cl.sh` runs a command in `cl` with this folder's `resolv.conf` and `hosts`, as in *Packet capture*:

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
printf 'nameserver 10.153.1.1\noptions timeout:1 attempts:1\n' > resolv.conf
printf '127.0.0.1 localhost\n' > hosts
cat > cl.sh <<'EOF'
# cl.sh COMMAND...: runs COMMAND in the namespace cl, with this folder's
# resolv.conf and hosts mounted over the ones in /etc
cd "$(dirname "$0")" || exit 1
exec sudo ip netns exec cl sh -c 'mount --bind resolv.conf /etc/resolv.conf; mount --bind hosts /etc/hosts; exec "$@"' sh "$@"
EOF
```

Last, what `cl` does while the captures run: three pages, a port where nothing listens, a name that does not exist, and two pings:

```sh runnable
cat > fetch.sh <<'EOF'
# fetch.sh: what cl does while the captures run
sh cl.sh curl -s http://app.lab.test:8080/
sh cl.sh curl -s http://app.lab.test:8080/report
sh cl.sh curl -s http://app.lab.test:8080/missing
sh cl.sh curl -s http://10.153.2.2:8081/ || echo "curl: exit $?"
sh cl.sh getent hosts nope.lab.test || echo "getent: exit $?"
sudo ip netns exec cl ping -c 2 -i 0.2 10.153.2.2 > /dev/null
EOF
```

Build the lab, start a capture on each side of `gw`, `eth0` towards `cl` into `web.pcap` and `eth1` towards `srv` into `side.pcap`, and run `fetch.sh`:

```console runnable
$ sh lab.sh

$ sudo ip netns exec gw tcpdump --immediate-mode -n -i eth0 -w web.pcap 2> eth0.log &
[1] 324715

$ sudo ip netns exec gw tcpdump --immediate-mode -n -i eth1 -w side.pcap 2> eth1.log &
[2] 324728

$ sleep 1; sh fetch.sh
hello from srv
report ready
not here
curl: exit 7
getent: exit 2

$ sudo pkill -x tcpdump; wait
[1]-  Done                       sudo ip netns exec gw tcpdump --immediate-mode -n -i eth0 -w web.pcap 2> eth0.log

$ cat eth0.log eth1.log
tcpdump: listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
61 packets captured
61 packets received by filter
0 packets dropped by kernel
tcpdump: listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
45 packets captured
45 packets received by filter
0 packets dropped by kernel
```

The three pages came back, the page that does not exist said so, `curl` could not connect to port 8081, exit status 7, and `getent` found no `nope.lab.test`, exit status 2.

## The packets, one line each

`tshark -r` reads a file, and needs no root:

```console runnable
$ tshark -r web.pcap
    1   0.000000 02:00:00:00:53:02 → Broadcast    ARP 42 Who has 10.153.1.1? Tell 10.153.1.2
    2   0.000015 02:00:00:00:53:01 → 02:00:00:00:53:02 ARP 42 10.153.1.1 is at 02:00:00:00:53:01
    3   0.000018   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x745c A app.lab.test
    4   0.000031   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x9241 AAAA app.lab.test
    5   0.000250   10.153.1.1 → 10.153.1.2   DNS 88 Standard query response 0x745c A app.lab.test A 10.153.2.2
    6   0.000306   10.153.1.1 → 10.153.1.2   DNS 72 Standard query response 0x9241 AAAA app.lab.test
    7   0.000475   10.153.1.2 → 10.153.2.2   TCP 74 53908 → 8080 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=1321958396 TSecr=0 WS=128
    8   0.000512   10.153.2.2 → 10.153.1.2   TCP 74 8080 → 53908 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=265030594 TSecr=1321958396 WS=128
    9   0.000526   10.153.1.2 → 10.153.2.2   TCP 66 53908 → 8080 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=1321958396 TSecr=265030594
   10   0.000584   10.153.1.2 → 10.153.2.2   HTTP 147 GET / HTTP/1.1
   11   0.000599   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53908 [ACK] Seq=1 Ack=82 Win=65152 Len=0 TSval=265030594 TSecr=1321958396
   12   0.000994   10.153.2.2 → 10.153.1.2   TCP 204 HTTP/1.0 200 OK
   13   0.001008   10.153.1.2 → 10.153.2.2   TCP 66 53908 → 8080 [ACK] Seq=82 Ack=139 Win=64128 Len=0 TSval=1321958396 TSecr=265030594
   14   0.001029   10.153.2.2 → 10.153.1.2   HTTP 81 HTTP/1.0 200 OK  (text/plain)
   15   0.001035   10.153.1.2 → 10.153.2.2   TCP 66 53908 → 8080 [ACK] Seq=82 Ack=154 Win=64128 Len=0 TSval=1321958396 TSecr=265030594
   16   0.001080   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53908 [FIN, ACK] Seq=154 Ack=82 Win=65152 Len=0 TSval=265030594 TSecr=1321958396
   17   0.001083   10.153.1.2 → 10.153.2.2   TCP 66 53908 → 8080 [FIN, ACK] Seq=82 Ack=154 Win=64128 Len=0 TSval=1321958396 TSecr=265030594
   18   0.001092   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53908 [ACK] Seq=155 Ack=83 Win=65152 Len=0 TSval=265030594 TSecr=1321958396
   19   0.001096   10.153.1.2 → 10.153.2.2   TCP 66 53908 → 8080 [ACK] Seq=83 Ack=155 Win=64128 Len=0 TSval=1321958396 TSecr=265030594
   20   0.016679   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x3bbc A app.lab.test
   21   0.016693   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0xb5bb AAAA app.lab.test
   22   0.016764   10.153.1.1 → 10.153.1.2   DNS 88 Standard query response 0x3bbc A app.lab.test A 10.153.2.2
   23   0.016785   10.153.1.1 → 10.153.1.2   DNS 72 Standard query response 0xb5bb AAAA app.lab.test
   24   0.016960   10.153.1.2 → 10.153.2.2   TCP 74 53920 → 8080 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=1321958412 TSecr=0 WS=128
   25   0.016978   10.153.2.2 → 10.153.1.2   TCP 74 8080 → 53920 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=265030610 TSecr=1321958412 WS=128
   26   0.016988   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=1321958412 TSecr=265030610
   27   0.017025   10.153.1.2 → 10.153.2.2   HTTP 153 GET /report HTTP/1.1
   28   0.017035   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [ACK] Seq=1 Ack=88 Win=65152 Len=0 TSval=265030610 TSecr=1321958412
   29   1.218857   10.153.2.2 → 10.153.1.2   TCP 204 HTTP/1.0 200 OK
   30   1.218920   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=88 Ack=139 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   31   1.218997   10.153.2.2 → 10.153.1.2   HTTP 79 HTTP/1.0 200 OK  (text/plain)
   32   1.219010   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=88 Ack=152 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   33   1.219149   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [FIN, ACK] Seq=152 Ack=88 Win=65152 Len=0 TSval=265031812 TSecr=1321959614
   34   1.219238   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [FIN, ACK] Seq=88 Ack=153 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   35   1.219303   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [ACK] Seq=153 Ack=89 Win=65152 Len=0 TSval=265031812 TSecr=1321959614
   36   1.244248   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0xfa2e A app.lab.test
   37   1.244275   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x972b AAAA app.lab.test
   38   1.244468   10.153.1.1 → 10.153.1.2   DNS 88 Standard query response 0xfa2e A app.lab.test A 10.153.2.2
   39   1.244507   10.153.1.1 → 10.153.1.2   DNS 72 Standard query response 0x972b AAAA app.lab.test
   40   1.244647   10.153.1.2 → 10.153.2.2   TCP 74 34084 → 8080 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=1321959640 TSecr=0 WS=128
   41   1.244684   10.153.2.2 → 10.153.1.2   TCP 74 8080 → 34084 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=265031838 TSecr=1321959640 WS=128
   42   1.244699   10.153.1.2 → 10.153.2.2   TCP 66 34084 → 8080 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=1321959640 TSecr=265031838
   43   1.244761   10.153.1.2 → 10.153.2.2   HTTP 154 GET /missing HTTP/1.1
   44   1.244780   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 34084 [ACK] Seq=1 Ack=89 Win=65152 Len=0 TSval=265031838 TSecr=1321959640
   45   1.245194   10.153.2.2 → 10.153.1.2   TCP 210 HTTP/1.0 404 Not Found
   46   1.245209   10.153.1.2 → 10.153.2.2   TCP 66 34084 → 8080 [ACK] Seq=89 Ack=145 Win=64128 Len=0 TSval=1321959640 TSecr=265031838
   47   1.245235   10.153.2.2 → 10.153.1.2   HTTP 75 HTTP/1.0 404 Not Found  (text/plain)
   48   1.245243   10.153.1.2 → 10.153.2.2   TCP 66 34084 → 8080 [ACK] Seq=89 Ack=154 Win=64128 Len=0 TSval=1321959640 TSecr=265031838
   49   1.245276   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 34084 [FIN, ACK] Seq=154 Ack=89 Win=65152 Len=0 TSval=265031838 TSecr=1321959640
   50   1.245318   10.153.1.2 → 10.153.2.2   TCP 66 34084 → 8080 [FIN, ACK] Seq=89 Ack=155 Win=64128 Len=0 TSval=1321959640 TSecr=265031838
   51   1.245343   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 34084 [ACK] Seq=155 Ack=90 Win=65152 Len=0 TSval=265031838 TSecr=1321959640
   52   1.258701   10.153.1.2 → 10.153.2.2   TCP 74 48752 → 8081 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=1321959654 TSecr=0 WS=128
   53   1.258732   10.153.2.2 → 10.153.1.2   TCP 54 8081 → 48752 [RST, ACK] Seq=1 Ack=1 Win=0 Len=0
   54   1.266157   10.153.1.2 → 10.153.1.1   DNS 73 Standard query 0x6df7 AAAA nope.lab.test
   55   1.266301   10.153.1.1 → 10.153.1.2   DNS 73 Standard query response 0x6df7 No such name AAAA nope.lab.test
   56   1.266347   10.153.1.2 → 10.153.1.1   DNS 73 Standard query 0x90ec A nope.lab.test
   57   1.266383   10.153.1.1 → 10.153.1.2   DNS 73 Standard query response 0x90ec No such name A nope.lab.test
   58   1.271085   10.153.1.2 → 10.153.2.2   ICMP 98 Echo (ping) request  id=0xf4b4, seq=1/256, ttl=64
   59   1.271120   10.153.2.2 → 10.153.1.2   ICMP 98 Echo (ping) reply    id=0xf4b4, seq=1/256, ttl=63 (request in 58)
   60   1.479809   10.153.1.2 → 10.153.2.2   ICMP 98 Echo (ping) request  id=0xf4b4, seq=2/512, ttl=64
   61   1.479878   10.153.2.2 → 10.153.1.2   ICMP 98 Echo (ping) reply    id=0xf4b4, seq=2/512, ttl=63 (request in 60)
```

Each line is one packet, in columns: the **number** of the packet in the file, counted from 1; the **time** in seconds since the first packet; the **source** and **destination**, as IP addresses, or MAC addresses for a frame with no IP in it; the **protocol**, the highest layer `tshark` decoded; the **length** of the frame in bytes, the Ethernet header included; and the **info**, a summary written by that protocol's dissector.

The order is the one *Packet capture* took apart. ARP first: `cl` asks who has `10.153.1.1`, and `gw` answers; `tshark` writes the broadcast address as **`Broadcast`**. Then DNS: each **`Standard query`** has its ID in hexadecimal, the type and the name, and the **`Standard query response`** repeats the ID and adds the answer. Then the TCP handshake, `[SYN]`, `[SYN, ACK]`, `[ACK]`, with the flags spelled out. `tshark` starts each side's sequence numbers at 0, at the SYN, where `tcpdump` starts at 1 after it, and writes **`Len`**, the bytes of data each segment carries. `srv` sends its answer in two segments, the headers and the page. `tshark` puts the response together, **reassembles** it, and shows it as `HTTP` on the segment that completes it, with the type of the page, `(text/plain)`; the segment with the headers alone shows as `TCP`. Then the close, then the next lookup and fetch.

The connection to port 8081 is two packets: `[SYN]`, and `[RST, ACK]`, the refusal. The failed lookup is **`No such name`**, NXDOMAIN, for the `AAAA` question and then the `A`. The pings end the file, each reply marked with the request it answers.

**`-n`** turns off name resolution: `tshark` does not ask DNS about addresses unless told to, but it names the MAC addresses it knows. Here only `Broadcast` changes:

```console runnable
$ tshark -n -r web.pcap | head -3
    1   0.000000 02:00:00:00:53:02 → ff:ff:ff:ff:ff:ff ARP 42 Who has 10.153.1.1? Tell 10.153.1.2
    2   0.000015 02:00:00:00:53:01 → 02:00:00:00:53:02 ARP 42 10.153.1.1 is at 02:00:00:00:53:01
    3   0.000018   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x745c A app.lab.test
```

## Display filters

**`-Y`** applies a display filter. A display filter names fields, and every field belongs to a protocol: `http`, `dns`, `tcp`, `ip` and `eth` are fields themselves, true for every packet that has that protocol. The protocol alone:

```console runnable
$ tshark -r web.pcap -Y http
   10   0.000584   10.153.1.2 → 10.153.2.2   HTTP 147 GET / HTTP/1.1
   14   0.001029   10.153.2.2 → 10.153.1.2   HTTP 81 HTTP/1.0 200 OK  (text/plain)
   27   0.017025   10.153.1.2 → 10.153.2.2   HTTP 153 GET /report HTTP/1.1
   31   1.218997   10.153.2.2 → 10.153.1.2   HTTP 79 HTTP/1.0 200 OK  (text/plain)
   43   1.244761   10.153.1.2 → 10.153.2.2   HTTP 154 GET /missing HTTP/1.1
   47   1.245235   10.153.2.2 → 10.153.1.2   HTTP 75 HTTP/1.0 404 Not Found  (text/plain)
```

The three requests and their three responses. A field and a value:

```console runnable
$ tshark -r web.pcap -Y 'http.response.code == 404'
   47   1.245235   10.153.2.2 → 10.153.1.2   HTTP 75 HTTP/1.0 404 Not Found  (text/plain)

$ tshark -r web.pcap -Y 'tcp.flags.reset == 1'
   53   1.258732   10.153.2.2 → 10.153.1.2   TCP 54 8081 → 48752 [RST, ACK] Seq=1 Ack=1 Win=0 Len=0

$ tshark -r web.pcap -Y 'dns.flags.rcode == 3'
   55   1.266301   10.153.1.1 → 10.153.1.2   DNS 73 Standard query response 0x6df7 No such name AAAA nope.lab.test
   57   1.266383   10.153.1.1 → 10.153.1.2   DNS 73 Standard query response 0x90ec No such name A nope.lab.test
```

The *404* response; the reset that refused port 8081; and the two DNS answers with **rcode** 3, the DNS code for *no such name*. A name in a filter is a string, in double quotes, inside the shell's single quotes:

```console runnable
$ tshark -r web.pcap -Y 'dns.qry.name == "app.lab.test"'
    3   0.000018   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x745c A app.lab.test
    4   0.000031   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x9241 AAAA app.lab.test
    5   0.000250   10.153.1.1 → 10.153.1.2   DNS 88 Standard query response 0x745c A app.lab.test A 10.153.2.2
    6   0.000306   10.153.1.1 → 10.153.1.2   DNS 72 Standard query response 0x9241 AAAA app.lab.test
   20   0.016679   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x3bbc A app.lab.test
   21   0.016693   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0xb5bb AAAA app.lab.test
   22   0.016764   10.153.1.1 → 10.153.1.2   DNS 88 Standard query response 0x3bbc A app.lab.test A 10.153.2.2
   23   0.016785   10.153.1.1 → 10.153.1.2   DNS 72 Standard query response 0xb5bb AAAA app.lab.test
   36   1.244248   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0xfa2e A app.lab.test
   37   1.244275   10.153.1.2 → 10.153.1.1   DNS 72 Standard query 0x972b AAAA app.lab.test
   38   1.244468   10.153.1.1 → 10.153.1.2   DNS 88 Standard query response 0xfa2e A app.lab.test A 10.153.2.2
   39   1.244507   10.153.1.1 → 10.153.1.2   DNS 72 Standard query response 0x972b AAAA app.lab.test
```

Three lookups of `app.lab.test`, one for each fetch, since `curl` keeps no cache: twelve packets. The operators:

| Operator | Meaning |
|---|---|
| `==`, `!=` | equal, not equal; also `eq`, `ne` |
| `<`, `<=`, `>`, `>=` | less, greater; also `lt`, `le`, `gt`, `ge` |
| `contains` | the field holds this string or these bytes |
| `matches` | the field matches this regular expression, a Perl-style one |
| `&&`, `\|\|`, `!` | and, or, not; also `and`, `or`, `not` |

```console runnable
$ tshark -r web.pcap -Y 'http.request.uri contains "rep"'
   27   0.017025   10.153.1.2 → 10.153.2.2   HTTP 153 GET /report HTTP/1.1
   31   1.218997   10.153.2.2 → 10.153.1.2   HTTP 79 HTTP/1.0 200 OK  (text/plain)

$ tshark -r web.pcap -Y 'http.request.uri matches "^/(m|r)"'
   27   0.017025   10.153.1.2 → 10.153.2.2   HTTP 153 GET /report HTTP/1.1
   31   1.218997   10.153.2.2 → 10.153.1.2   HTTP 79 HTTP/1.0 200 OK  (text/plain)
   43   1.244761   10.153.1.2 → 10.153.2.2   HTTP 154 GET /missing HTTP/1.1
   47   1.245235   10.153.2.2 → 10.153.1.2   HTTP 75 HTTP/1.0 404 Not Found  (text/plain)

$ tshark -r web.pcap -Y 'ip.addr == 10.153.2.2 && tcp.port == 8080' | wc -l
37
```

`contains` found the request for `/report`. Its response came with it: `tshark` copies the request's URI into the response, so a filter on the URI finds both. `matches` found `/missing` and `/report`. **`ip.addr`** is either address, source or destination, as **`tcp.port`** is either port; `ip.src`, `ip.dst`, `tcp.srcport` and `tcp.dstport` pick one side.

A field with two values, like `ip.addr`, makes `!=` worth a second look:

```console runnable
$ tshark -r web.pcap -Y 'ip.addr != 10.153.2.2' | wc -l
16

$ tshark -r web.pcap -Y '!(ip.addr == 10.153.2.2)' | wc -l
18
```

**`ip.addr != 10.153.2.2`** keeps packets where *neither* address is `srv`'s: the DNS packets, sixteen. **`!(ip.addr == 10.153.2.2)`** keeps every packet that is not to or from `srv`, and that includes the two ARP packets, which have no `ip.addr` at all. A comparison is false for a packet that lacks the field, and `!` turns that false into true.

A display filter is not a capture filter. A field `tshark` does not know, or a filter in `tcpdump`'s syntax, stops it before it reads a packet:

```console runnable
$ tshark -r web.pcap -Y 'http.code == 404'; echo "exit $?"
tshark: "http.code" is not a valid protocol or protocol field.
    http.code == 404
    ^~~~~~~~~
exit 4

$ tshark -r web.pcap -Y 'port 53'; echo "exit $?"
tshark: "53" was unexpected in this context.
    port 53
         ^~
  Note: That read filter code looks like a valid capture filter;
        maybe you mixed them up?
exit 4
```

The second even says what happened. In display filters, that is `udp.port == 53`. A filter that matches nothing prints nothing, and exits 0:

```console runnable
$ tshark -r web.pcap -Y 'http.response.code == 500'; echo "exit $?"
exit 0
```

## Fields as columns

**`-T fields`** prints, instead of the summary, the fields named with **`-e`**, separated by tabs, one line for each packet:

```console runnable
$ tshark -r web.pcap -Y http.request -T fields -e frame.number -e ip.src -e http.request.method -e http.request.uri
10	10.153.1.2	GET	/
27	10.153.1.2	GET	/report
43	10.153.1.2	GET	/missing
```

That is input for `sort`, `uniq` and `awk`. **`-E`** sets how the fields are printed: **`header=y`** adds a line of field names, **`separator=,`** puts commas between them, and **`quote=d`** puts double quotes around each value. The CSV a spreadsheet reads:

```console runnable
$ tshark -r web.pcap -Y http.request -T fields -E header=y -E separator=, -e ip.src -e http.request.method -e http.request.uri
ip.src,http.request.method,http.request.uri
10.153.1.2,GET,/
10.153.1.2,GET,/report
10.153.1.2,GET,/missing
```

A field with two values prints both, with commas; **`-E occurrence=f`** keeps the first, `l` the last:

```console runnable
$ tshark -r web.pcap -Y 'tcp.stream eq 0' -T fields -e frame.number -e ip.addr | head -3
7	10.153.1.2,10.153.2.2
8	10.153.2.2,10.153.1.2
9	10.153.1.2,10.153.2.2

$ tshark -r web.pcap -Y 'tcp.stream eq 0' -T fields -E occurrence=f -e frame.number -e ip.addr | head -3
7	10.153.1.2
8	10.153.2.2
9	10.153.1.2
```

## One packet in full

**`-O`** prints the full decoding of the protocols named, and one line for each of the others. The *404* response:

```console runnable
$ tshark -r web.pcap -Y 'http.response.code == 404' -O http
Frame 47: Packet, 75 bytes on wire (600 bits), 75 bytes captured (600 bits)
Ethernet II, Src: 02:00:00:00:53:01 (02:00:00:00:53:01), Dst: 02:00:00:00:53:02 (02:00:00:00:53:02)
Internet Protocol Version 4, Src: 10.153.2.2, Dst: 10.153.1.2
Transmission Control Protocol, Src Port: 8080, Dst Port: 34084, Seq: 145, Ack: 89, Len: 9
[2 Reassembled TCP Segments (153 bytes): #45(144), #47(9)]
Hypertext Transfer Protocol
    HTTP/1.0 404 Not Found\r\n
        Response Version: HTTP/1.0
        Status Code: 404
        [Status Code Description: Not Found]
        Response Phrase: Not Found
    Server: BaseHTTP/0.6 Python/3.14.4\r\n
    Date: Sat, 31 Oct 2026 02:31:07 GMT\r\n
    Content-Type: text/plain\r\n
    Content-Length: 9\r\n
        [Content length: 9]
    \r\n
    [Request in frame: 43]
    [Time since request: 474.000 microseconds]
    [Request URI: /missing]
    [Full request URI: http://app.lab.test:8080/missing]
    File Data: 9 bytes
Line-based text data: text/plain (1 lines)
```

The first four lines are the frame, Ethernet, IP and TCP, a line each. The TCP line says this segment's data starts at byte 145, and the next line, **`2 Reassembled TCP Segments`**, which two frames, and how many bytes from each, made the response: the headers and the 9 bytes of `not here`. Under `Hypertext Transfer Protocol`, each header line is shown as sent, with its `\r\n`, and decoded below it. The lines in brackets are not in the packet: `tshark` worked them out. **`Request in frame`** is the request this answers, **`Time since request`** how long the server took, and **`Request URI`** what was asked for. **`-V`** prints every protocol in full, a hundred lines or more for one packet, and **`-x`** adds the bytes, in hexadecimal and as text, like `tcpdump -X`.

Each line of the decoding is a field, and `-T fields` can print any of them. The field names are in **`tshark -G fields`**, one line for each of the hundreds of thousands it knows: a letter, the name you see, the name for filters, its type, and its protocol. Find the one behind *Time since request*:

```console runnable
$ tshark -G fields | grep -c .
272812

$ tshark -G fields | grep 'Time since request'
F	Time since request	ctdb.time	FT_RELATIVE_TIME	ctdb		0x0
F	Time since request	http.time	FT_RELATIVE_TIME	http		0x0	Time since the request was sent
F	Time since request	http2.time	FT_RELATIVE_TIME	http2		0x0	Time since the request was sent
F	Time since request in ms	oran_fh_cus.ackNackId.time-since-request	FT_UINT32	oran_fh_cus	BASE_DEC	0x0	Time between request and response
```

`http.time`, in seconds. On every response:

```console runnable
$ tshark -r web.pcap -Y http.response -T fields -e frame.number -e http.response.code -e http.time -e http.request.uri
14	200	0.000445000	/
31	200	1.201972000	/report
47	404	0.000474000	/missing
```

`/report` took over a second, the others a millisecond or less. That is a server that is slow, not a network: the request reached it at once, and the answer left it late. A filter on the field finds every slow answer in a capture of thousands:

```console runnable
$ tshark -r web.pcap -Y 'http.time > 1'
   31   1.218997   10.153.2.2 → 10.153.1.2   HTTP 79 HTTP/1.0 200 OK  (text/plain)
```

DNS has the same field, **`dns.time`**, on each answer:

```console runnable
$ tshark -r web.pcap -Y 'dns.flags.response == 1' -T fields -e dns.qry.name -e dns.qry.type -e dns.flags.rcode -e dns.a -e dns.time
app.lab.test	1	0	10.153.2.2	0.000232000
app.lab.test	28	0		0.000275000
app.lab.test	1	0	10.153.2.2	0.000085000
app.lab.test	28	0		0.000092000
app.lab.test	1	0	10.153.2.2	0.000220000
app.lab.test	28	0		0.000232000
nope.lab.test	28	3		0.000144000
nope.lab.test	1	3		0.000036000
```

Type 1 is `A` and 28 `AAAA`; rcode 0 is *no error*. The `AAAA` answers for `app.lab.test` have no address, the *no data* of *Packet capture*.

## Conversations and streams

**`-z`** asks for a statistic, and **`-q`** leaves out the packets, so that only the statistic prints. **`-z conv,tcp`** lists the TCP conversations:

```console runnable
$ tshark -r web.pcap -q -z conv,tcp
================================================================================
TCP Conversations
Filter:<No Filter>
                                                           |       <-      | |       ->      | |     Total     |    Relative    |   Duration   |
                                                           | Frames  Bytes | | Frames  Bytes | | Frames  Bytes |      Start     |              |
10.153.1.2:53908           <-> 10.153.2.2:8080                  6 557 bytes       7 551 bytes      13 1108 bytes     0.000475000         0.0006
10.153.1.2:53920           <-> 10.153.2.2:8080                  6 555 bytes       6 491 bytes      12 1046 bytes     0.016960000         1.2023
10.153.1.2:34084           <-> 10.153.2.2:8080                  6 557 bytes       6 492 bytes      12 1049 bytes     1.244647000         0.0007
10.153.1.2:48752           <-> 10.153.2.2:8081                  1 54 bytes        1 74 bytes        2 128 bytes     1.258701000         0.0000
================================================================================
```

One line for each connection: the two ends, then the frames and bytes each way. The arrows are from the first end's view: **`->`** is what it sent, and **`<-`** what came back to it. Then the totals, **`Relative Start`**, when the conversation began, in seconds from the first packet, and **`Duration`**. The connection that lasted over a second is `/report`; the one to port 8081 was two frames. **`-z conv,ip`** does the same for pairs of addresses, and **`-z conv,udp`** for UDP.

`tshark` numbers each TCP connection as it first appears, from 0, in the field **`tcp.stream`**: here 0 is `/`, 1 `/report`, 2 `/missing` and 3 the refused one. A filter on it keeps one whole conversation, the handshake and the close included:

```console runnable
$ tshark -r web.pcap -Y 'tcp.stream eq 1'
   24   0.016960   10.153.1.2 → 10.153.2.2   TCP 74 53920 → 8080 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=1321958412 TSecr=0 WS=128
   25   0.016978   10.153.2.2 → 10.153.1.2   TCP 74 8080 → 53920 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=265030610 TSecr=1321958412 WS=128
   26   0.016988   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=1321958412 TSecr=265030610
   27   0.017025   10.153.1.2 → 10.153.2.2   HTTP 153 GET /report HTTP/1.1
   28   0.017035   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [ACK] Seq=1 Ack=88 Win=65152 Len=0 TSval=265030610 TSecr=1321958412
   29   1.218857   10.153.2.2 → 10.153.1.2   TCP 204 HTTP/1.0 200 OK
   30   1.218920   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=88 Ack=139 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   31   1.218997   10.153.2.2 → 10.153.1.2   HTTP 79 HTTP/1.0 200 OK  (text/plain)
   32   1.219010   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=88 Ack=152 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   33   1.219149   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [FIN, ACK] Seq=152 Ack=88 Win=65152 Len=0 TSval=265031812 TSecr=1321959614
   34   1.219238   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [FIN, ACK] Seq=88 Ack=153 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   35   1.219303   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [ACK] Seq=153 Ack=89 Win=65152 Len=0 TSval=265031812 TSecr=1321959614
```

**`-z follow,tcp,ascii,1`** prints the data of stream 1 as text, the way the two programs saw it, with the headers of every packet gone:

```console runnable
$ tshark -r web.pcap -q -z follow,tcp,ascii,1

===================================================================
Follow: tcp,ascii
Filter: tcp.stream eq 1
Node 0: 10.153.1.2:53920
Node 1: 10.153.2.2:8080
87
GET /report HTTP/1.1
Host: app.lab.test:8080
User-Agent: curl/8.18.0
Accept: */*


	138
HTTP/1.0 200 OK
Server: BaseHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 02:31:07 GMT
Content-Type: text/plain
Content-Length: 13


	13
report ready

===================================================================
```

**`Node 0`** is the end that sent first. Each block of data starts with its size in bytes; the blocks from node 1 are indented by a tab. `hex` in place of `ascii` prints bytes, and `udp`, `tls` or `http` in place of `tcp` follow those.

To see where a conversation waited, **`-t d`** prints the time since the packet before, instead of since the first. Before in the file: **`-t dd`** counts from the packet shown before, which differs when the filter hides packets in between. The packets of stream 1 came one after another, so here the two agree:

```console runnable
$ tshark -r web.pcap -t d -Y 'tcp.stream eq 1'
   24   0.000175   10.153.1.2 → 10.153.2.2   TCP 74 53920 → 8080 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=1321958412 TSecr=0 WS=128
   25   0.000018   10.153.2.2 → 10.153.1.2   TCP 74 8080 → 53920 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=265030610 TSecr=1321958412 WS=128
   26   0.000010   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=1321958412 TSecr=265030610
   27   0.000037   10.153.1.2 → 10.153.2.2   HTTP 153 GET /report HTTP/1.1
   28   0.000010   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [ACK] Seq=1 Ack=88 Win=65152 Len=0 TSval=265030610 TSecr=1321958412
   29   1.201822   10.153.2.2 → 10.153.1.2   TCP 204 HTTP/1.0 200 OK
   30   0.000063   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=88 Ack=139 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   31   0.000077   10.153.2.2 → 10.153.1.2   HTTP 79 HTTP/1.0 200 OK  (text/plain)
   32   0.000013   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=88 Ack=152 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   33   0.000139   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [FIN, ACK] Seq=152 Ack=88 Win=65152 Len=0 TSval=265031812 TSecr=1321959614
   34   0.000089   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [FIN, ACK] Seq=88 Ack=153 Win=64128 Len=0 TSval=1321959614 TSecr=265031812
   35   0.000065   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [ACK] Seq=153 Ack=89 Win=65152 Len=0 TSval=265031812 TSecr=1321959614
```

The handshake and the request take microseconds; then nothing, for over a second, until the response. **`-t ad`** prints the date and time of each packet, for matching a capture against logs.

**`-c`** behaves differently here from `tcpdump`: it counts the packets read, whether the filter shows them or not:

```console runnable
$ tshark -r web.pcap -Y http.request -c 5

$ tshark -r web.pcap -Y http.request -c 12
   10   0.000584   10.153.1.2 → 10.153.2.2   HTTP 147 GET / HTTP/1.1
```

The first five packets hold no request, so nothing prints; the first twelve hold one. **`-a packets:N`**, *autostop*, counts the other way, the packets shown, so this stops after the first request:

```console runnable
$ tshark -r web.pcap -Y http.request -a packets:1
   10   0.000584   10.153.1.2 → 10.153.2.2   HTTP 147 GET / HTTP/1.1
```

So when reading a file, **`-c`** says how much of it to read, and **`-a packets:`** how many matches to print.

## Summaries

A long capture is easier to start from a summary. **`-z io,phs`** is the protocol hierarchy, every protocol in the file, each under the one that carries it, with its frames and bytes:

```console runnable
$ tshark -r web.pcap -q -z io,phs

===================================================================
Protocol Hierarchy Statistics
Filter:

frame                                    frames:61 bytes:5011
  eth                                    frames:61 bytes:5011
    arp                                  frames:2 bytes:84
    ip                                   frames:59 bytes:4927
      udp                                frames:16 bytes:1204
        dns                              frames:16 bytes:1204
      tcp                                frames:39 bytes:3331
        http                             frames:6 bytes:689
          data-text-lines                frames:3 bytes:235
      icmp                               frames:4 bytes:392
===================================================================
```

`data-text-lines` is the text of the pages, inside HTTP. **`-z http,tree`** counts requests by method and responses by status:

```console runnable
$ tshark -r web.pcap -q -z http,tree

=======================================================================================================================================
HTTP / Packet Counter:
Packet Type             Count         Average       Min Val       Max Val       Rate (ms)     Percent       Burst Rate    Burst Start
---------------------------------------------------------------------------------------------------------------------------------------
Total HTTP Packets      6                                                       0.0048        100%          0.0300        0.000
 HTTP Response Packets  3                                                       0.0024        50.00%        0.0200        1.219
  2xx: Success          2                                                       0.0016        66.67%        0.0100        0.000
   200 OK               2                                                       0.0016        100.00%       0.0100        0.000
  4xx: Client Error     1                                                       0.0008        33.33%        0.0100        1.245
   404 Not Found        1                                                       0.0008        100.00%       0.0100        1.245
  ???: broken           0                                                       0.0000        0.00%         -             -
  5xx: Server Error     0                                                       0.0000        0.00%         -             -
  3xx: Redirection      0                                                       0.0000        0.00%         -             -
  1xx: Informational    0                                                       0.0000        0.00%         -             -
 HTTP Request Packets   3                                                       0.0024        50.00%        0.0200        0.000
  GET                   3                                                       0.0024        100.00%       0.0200        0.000
 Other HTTP Packets     0                                                       0.0000        0.00%         -             -

---------------------------------------------------------------------------------------------------------------------------------------
```

**`-z expert`** lists what the dissectors found worth a note, from *chats*, the normal events of a connection, up to *warnings* and *errors*:

```console runnable
$ tshark -r web.pcap -q -z expert

Warns (1)
=============
   Frequency      Group           Protocol  Summary
           1   Sequence                TCP  Connection reset (RST)

Notes (6)
=============
   Frequency      Group           Protocol  Summary
           3   Sequence                TCP  This frame initiates the connection closing
           3   Sequence                TCP  This frame undergoes the connection closing

Chats (13)
=============
   Frequency      Group           Protocol  Summary
           3   Sequence                TCP  Connection establish request (SYN): server port 8080
           3   Sequence                TCP  Connection establish acknowledge (SYN+ACK): server port 8080
           6   Sequence                TCP  Connection finish (FIN)
           1   Sequence                TCP  Connection establish request (SYN): server port 8081
```

The one warning is the reset. On a real capture, this is where retransmissions, lost segments and zero windows appear first. And **`-z io,stat,1`** counts frames and bytes in each second:

```console runnable
$ tshark -r web.pcap -q -z io,stat,1

=============================
| IO Statistics             |
|                           |
| Duration: 1.479878 secs   |
| Interval: 1 secs          |
|                           |
| Col  1: Frames and bytes  |
|---------------------------|
|          |1               |
| Interval | Frames | Bytes |
|---------------------------|
|  0 <> 1  |     28 |  2233 |
|  1 <> Dur|     33 |  2778 |
=============================
```

## The files themselves

**`capinfos`** describes a capture file without decoding it: its format, link type, snapshot length, number of packets, size, first and last packet times, rates, hashes, and whether its packets are in time order:

```console runnable
$ capinfos web.pcap
File name:           web.pcap
File type:           Wireshark/tcpdump/... - pcap
File encapsulation:  Ethernet
File timestamp precision:  microseconds (6)
Packet size limit:   file hdr: 262144 bytes
Number of packets:   61
File size:           6011 bytes
Data size:           5011 bytes
Capture duration:    1.479878 second
Earliest packet time: 2026-10-31 02:31:05.825671
Latest packet time:   2026-10-31 02:31:07.305549
Data byte rate:      3386 bytes/s
Data bit rate:       27 kbps
Average packet size: 82.15 bytes
Average packet rate: 41 packets/s
SHA256:              c3b49af68a70ce81e65d6eb090b50f42f91b609a22c6099ae8346b6327c7a75e
SHA1:                7d7f12cd0b3763e281a8014b58e10a60c2fe8be6
Strict time order:   True
Number of interfaces in file: 1
Interface #0 info:
                     Encapsulation = Ethernet (1 - ether)
                     Capture length = 262144
                     Time precision = microseconds (6)
                     Time ticks per second = 1000000
                     Number of stat entries = 0
                     Number of packets = 61
```

**`Strict time order: True`** means each packet is later than the one before it, which a merge, below, can break. Options pick lines: **`-c`** the packet count, **`-u`** the duration, and **`-T`** prints them as a table, a line of names and a row of values for each file:

```console runnable
$ capinfos -T -c -u web.pcap side.pcap
File name	Number of packets	Capture duration (seconds)
web.pcap	61	1.479878
File name	Number of packets	Capture duration (seconds)
side.pcap	45	1.479385
```

**`editcap`** copies a file and changes it on the way. Packet numbers after the file names are removed; with **`-r`**, they are the ones kept:

```console runnable
$ editcap -r web.pcap first.pcap 1-10; capinfos -c first.pcap
File name:           first.pcap
Number of packets:   10

$ editcap web.pcap nodns.pcap 3-6; capinfos -c nodns.pcap
File name:           nodns.pcap
Number of packets:   57
```

The first ten packets, the first fetch's ARP, DNS, handshake and request; and the file without its first four DNS packets. **`-c`** splits a file every so many packets, and names each part with a number and the time of its first packet:

```console runnable
$ editcap -c 20 web.pcap part.pcap; ls part_*
part_00000_20261031023105.pcap  part_00001_20261031023105.pcap  part_00002_20261031023107.pcap  part_00003_20261031023107.pcap
```

**`-A`** and **`-B`** keep the packets at or after, and before, a time, given as a date or as seconds since 1970. Keep everything from the slow response on, with its time from `tshark`:

```console runnable
$ t=$(tshark -r web.pcap -Y 'http.time > 1' -T fields -e frame.time_epoch); echo $t
1793413867.044668000

$ editcap -A $t web.pcap late.pcap; tshark -r late.pcap | head -3
    1   0.000000   10.153.2.2 → 10.153.1.2   TCP 79 8080 → 53920 [PSH, ACK] Seq=1 Ack=1 Win=509 Len=13 TSval=265031812 TSecr=1321959614
    2   0.000013   10.153.1.2 → 10.153.2.2   TCP 66 53920 → 8080 [ACK] Seq=1 Ack=14 Win=501 Len=0 TSval=1321959614 TSecr=265031812
    3   0.000152   10.153.2.2 → 10.153.1.2   TCP 66 8080 → 53920 [FIN, ACK] Seq=14 Ack=1 Win=509 Len=0 TSval=265031812 TSecr=1321959614
```

The new file starts at the last packet of the response, its 13 bytes of text: `tshark` puts an HTTP message, and its `http.time`, on the packet that completes it. With no handshake in the file, `tshark` counts the sequence numbers from this packet, so `Seq=1` again, and the windows are raw values, `Win=509`: the handshake that said how to scale them is not in the file.

`tshark` writes files too: **`-w`** with `-Y` saves the packets the filter shows. One conversation, to give to someone:

```console runnable
$ tshark -r web.pcap -Y 'tcp.stream eq 1' -w report.pcap; capinfos -c report.pcap
File name:           report.pcap
Number of packets:   12
```

## Both sides of the router

**`mergecap`** joins capture files into one, **`-w`**, ordering the packets by time. The two captures of `gw`, together:

```console runnable
$ mergecap -w both.pcap web.pcap side.pcap; capinfos -c both.pcap
File name:           both.pcap
Number of packets:   106

$ tshark -r both.pcap -Y 'tcp.stream eq 0' | head -6
    7   0.000475   10.153.1.2 → 10.153.2.2   TCP 74 53908 → 8080 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=1321958396 TSecr=0 WS=128
   10   0.000503   10.153.1.2 → 10.153.2.2   TCP 74 [TCP Retransmission] 53908 → 8080 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=1321958396 TSecr=0 WS=128
   11   0.000510   10.153.2.2 → 10.153.1.2   TCP 74 8080 → 53908 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=265030594 TSecr=1321958396 WS=128
   12   0.000512   10.153.2.2 → 10.153.1.2   TCP 74 [TCP Retransmission] 8080 → 53908 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=265030594 TSecr=1321958396 WS=128
   13   0.000526   10.153.1.2 → 10.153.2.2   TCP 66 53908 → 8080 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=1321958396 TSecr=265030594
   14   0.000527   10.153.1.2 → 10.153.2.2   TCP 66 [TCP Dup ACK 13#1] 53908 → 8080 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=1321958396 TSecr=265030594
```

Every packet between `cl` and `srv` is there twice: once as it came in on one side, once as it went out on the other. `tshark` follows the connection through the whole file, whichever side a packet was captured on, so it calls each second copy a **`TCP Retransmission`** or a **`Dup ACK`**: it has seen that segment already. Fields tell the copies apart:

```console runnable
$ tshark -r both.pcap -Y 'tcp.stream eq 0' -T fields -e frame.number -e eth.src -e eth.dst -e ip.ttl | head -4
7	02:00:00:00:53:02	02:00:00:00:53:01	64
10	02:00:00:00:54:01	02:00:00:00:54:02	63
11	02:00:00:00:54:02	02:00:00:00:54:01	64
12	02:00:00:00:53:01	02:00:00:00:53:02	63
```

Each copy carries the MAC addresses of its own link: `cl`'s and `gw`'s on `eth0`, `gw`'s other one and `srv`'s on `eth1`. The copy that left `gw` has a TTL one less, 63: `gw` forwarded it. The SYN came in on `eth0` and left on `eth1`; the SYN-ACK went the other way. Merged sides show how long the router took, and which packets went in and never came out: a packet with one copy was dropped, or sent somewhere else. **`-a`** joins the files one after the other instead, and the time order is gone:

```console runnable
$ mergecap -a -w cat.pcap web.pcap side.pcap; capinfos cat.pcap | grep 'Strict time order'
Strict time order:   False
```

## Capturing with tshark

`tshark` captures too, with **`-i`**, and with a capture filter after the options, as `tcpdump` takes one, or after **`-f`**. Inside `gw`, as root:

```console runnable
$ (sleep 1; sudo ip netns exec cl ping -c 1 10.153.2.2 > /dev/null) & sudo ip netns exec gw tshark -n -i eth0 -c 2 icmp
[1] 325336
Running as user "root" and group "root". This could be dangerous.
Capturing on 'eth0'
    1 0.000000000   10.153.1.2 → 10.153.2.2   ICMP 98 Echo (ping) request  id=0xf6fb, seq=1/256, ttl=64
    2 0.000146875   10.153.2.2 → 10.153.1.2   ICMP 98 Echo (ping) reply    id=0xf6fb, seq=1/256, ttl=63 (request in 1)
2 packets captured
[1]+  Done                       ( sleep 1; sudo ip netns exec cl ping -c 1 10.153.2.2 > /dev/null )
```

It warns that it runs as root: its dissectors are a great deal of code, and they read whatever arrives. `tshark` starts a small program, **`dumpcap`**, to capture, and a desktop install can give `dumpcap` alone the capabilities to capture, for the members of the group `wireshark`, so that `tshark` and Wireshark run as you. On a server, capture with `tcpdump`, which is smaller and everywhere, and read the file with `tshark` as yourself.

## Cleaning up

```console runnable
$ sudo pkill -f '^python3 (web.py|dns.py)'

$ sudo ip -all netns delete
```

## Mistakes

- **A capture filter in `-Y`.** `-Y 'port 53'` fails: display filters name fields, `udp.port == 53`. A capture filter goes after the options when capturing, or after `-f`.
- **Expecting `-c` to count matches.** With `-r`, `-c 10` reads ten packets and shows those of them the filter keeps, maybe none. `-a packets:10` stops after ten shown.
- **`!=` on a field some packets lack.** `ip.addr != 10.0.0.5` leaves out every packet with no IP header, ARP among them; `!(ip.addr == 10.0.0.5)` keeps them.
- **Reading merged sides as retransmissions.** A merge of two interfaces of one router holds every forwarded packet twice; `tshark` calls the copies retransmissions. Tell them apart by `eth.src` or `ip.ttl`.
- **Forgetting `-q` with `-z`.** Without it, `tshark` prints every packet before the statistic.
- **Running `tshark` as root to read a file.** Reading needs only permission to read the file. Root gives a bug in a dissector, fed by a crafted packet, the whole machine.
- **Taking a slow `http.time` for a slow network.** It is measured where the capture was made, from the request to the response: on the server's side of the network, it is the server's time alone.

## Check yourself

```quiz
id: rd-capture-syntax
question: "`tshark -r web.pcap -Y 'host 10.0.0.5'` stops with an error. What filter does what was meant?"
options:
  - "`-Y 'ip host 10.0.0.5'`"
  - text: "`-Y 'ip.addr == 10.0.0.5'`"
    correct: true
  - "`-Y 'host == 10.0.0.5'`"
  - "`-Y 'addr 10.0.0.5'`"
explain: "`-Y` takes a display filter, which names fields: `ip.addr` is either address of the IP header. `host 10.0.0.5` is capture-filter syntax, for `tcpdump`, or `tshark` capturing with `-f`."
```

```quiz
id: rd-count
question: "A capture's first HTTP request is packet 40. What does `tshark -r web.pcap -Y http.request -c 20` print?"
options:
  - "The first 20 requests"
  - "The requests among packets 20 and on"
  - text: "Nothing: `-c 20` reads 20 packets, and none of them is a request"
    correct: true
  - "An error: `-c` cannot be used with `-r`"
explain: "When reading a file, `-c` counts the packets read, including the ones the display filter hides. `-a packets:20` would count the packets shown."
```

```quiz
id: rd-not-equal
question: "In a capture of ARP and IP packets, which filter also shows the ARP packets?"
options:
  - "`ip.addr != 10.0.0.5`"
  - text: "`!(ip.addr == 10.0.0.5)`"
    correct: true
  - "`ip.src != 10.0.0.5 && ip.dst != 10.0.0.5`"
  - "`ip.addr ne 10.0.0.5`"
explain: "A comparison with a field a packet does not have is false, so every `!=` form leaves ARP out. `!(...)` turns the false of `ip.addr == 10.0.0.5` into true."
```

```quiz
id: rd-http-time
question: "`tshark -r web.pcap -Y http.response -T fields -e http.time` prints `0.000512` for most answers and `2.408113` for one. The capture was made on the server. What does that say?"
options:
  - "The network lost packets of that response"
  - text: "The server took over two seconds to answer that request"
    correct: true
  - "The client took two seconds to send the request"
  - "That response was retransmitted"
explain: "`http.time` is the time from the request to its response, where the capture was made. On the server, the network is not in it: the program was slow. `-z follow` on its stream shows what was asked."
```

```quiz
id: rd-merge
question: "Captures from a router's two interfaces, merged with `mergecap`, show every TCP segment twice, the second marked `TCP Retransmission`. What happened?"
options:
  - "The router sends every packet twice"
  - "The clocks of the two captures were different"
  - text: "Each forwarded packet was captured once on the way in and once on the way out, and `tshark` takes the copies for retransmissions"
    correct: true
  - "`mergecap` copied the packets twice"
explain: "The copies differ in their MAC addresses and in TTL, one less on the way out. `tshark`'s TCP analysis does not ask where each copy was seen."
```

```quiz
id: rd-stream
question: "What is `tcp.stream`?"
options:
  - "The bytes of data a TCP segment carries"
  - text: "The number `tshark` gives each TCP connection in a capture, from 0, in the order they appear"
    correct: true
  - "The sequence number of the first byte"
  - "The TCP port of the server"
explain: "`tshark` works it out; it is not in the packet. `-Y 'tcp.stream eq N'` keeps one whole connection, and `-z follow,tcp,ascii,N` prints its data."
```

```command
id: rd-404-cmd
question: "Show the packets of `web.pcap` that are HTTP responses with status 404."
accept:
  - "tshark -r web.pcap -Y 'http.response.code == 404'"
  - "tshark -r web.pcap -Y \"http.response.code == 404\""
  - "tshark -Y 'http.response.code eq 404' -r web.pcap"
pattern: '^tshark (?=(?:.* )?-r ?web\.pcap(?: |$))(?=(?:.* )?-Y)(?:(?:-n|-r ?web\.pcap|-Y ?(?:''http\.response\.code ?(?:==|eq) ?404''|"http\.response\.code ?(?:==|eq) ?404"))(?: |$)){2,3}$'
explain: "`-Y` takes a display filter: the field `http.response.code`, compared with `==` or `eq`. Quote it, so that the shell passes it as one word."
```

```command
id: rd-uri-cmd
question: "From `web.pcap`, print only the URI of each HTTP request, one per line."
accept:
  - "tshark -r web.pcap -Y http.request -T fields -e http.request.uri"
  - "tshark -r web.pcap -T fields -e http.request.uri -Y http.request"
  - "tshark -r web.pcap -Y 'http.request' -T fields -e http.request.uri"
pattern: '^tshark (?=(?:.* )?-r ?web\.pcap(?: |$))(?=(?:.* )?-Y ?(?:''http\.request''|"http\.request"|http\.request)(?: |$))(?=(?:.* )?-T ?fields(?: |$))(?=(?:.* )?-e ?http\.request\.uri(?: |$))(?:(?:-n|-r ?web\.pcap|-Y ?(?:''http\.request''|"http\.request"|http\.request)|-T ?fields|-e ?http\.request\.uri)(?: |$)){4,5}$'
explain: "`-Y http.request` keeps the requests, and `-T fields -e http.request.uri` prints that one field for each. Without the filter, every other packet would print an empty line."
```

```command
id: rd-follow-cmd
question: "Print the data of TCP stream 2 of `web.pcap` as text, and nothing else."
accept:
  - "tshark -r web.pcap -q -z follow,tcp,ascii,2"
  - "tshark -q -r web.pcap -z follow,tcp,ascii,2"
pattern: '^tshark (?=(?:.* )?-r ?web\.pcap(?: |$))(?=(?:.* )?-q(?: |$))(?=(?:.* )?-z ?follow,tcp,ascii,2(?: |$))(?:(?:-n|-r ?web\.pcap|-q|-z ?follow,tcp,ascii,2)(?: |$)){3,4}$'
explain: "`-z follow,tcp,ascii,2` follows stream 2 as text, and `-q` leaves out the packet lines that would print before it."
```

```command
id: rd-merge-cmd
question: "Join `in.pcap` and `out.pcap` into `both.pcap`, the packets in time order."
accept:
  - "mergecap -w both.pcap in.pcap out.pcap"
  - "mergecap -w both.pcap out.pcap in.pcap"
pattern: '^mergecap -w ?both\.pcap (?:in\.pcap out\.pcap|out\.pcap in\.pcap)$'
explain: "`mergecap` orders the packets by time whatever the order of the files. `-a` would put one file after the other."
```

## Practice

```task
id: rd-slow
title: The slow one
goal: |
  `~/lab/network-troubleshooting/tasks/slow/day.pcap` holds a client's fetches from a web server, one connection each, and one of them waited over a second for its answer. Write that whole connection, from its first packet to its last, and nothing else, to `slow.pcap` in the same folder.
setup: |
  for n in cl srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/slow; mkdir -p $D; cd $D || exit 1; rm -f slow.pcap
  md5sum -c --status .day.md5 2>/dev/null && exit 0
  rm -f day.pcap capture.log
  for n in cl srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n cl link add eth0 type veth peer name eth0 netns srv
  sudo ip -n cl addr add 10.153.11.2/24 dev eth0; sudo ip -n srv addr add 10.153.11.1/24 dev eth0
  sudo ip -n cl link set eth0 up; sudo ip -n srv link set eth0 up
  cat > web.py <<'EOF'
  import sys, time
  from http.server import BaseHTTPRequestHandler, HTTPServer


  class Handler(BaseHTTPRequestHandler):
      def do_GET(self):
          if self.path == "/report":
              time.sleep(1.2)
          body = ("page " + self.path + "\n").encode()
          self.send_response(200)
          self.send_header("Content-Length", str(len(body)))
          self.end_headers()
          self.wfile.write(body)

      def log_message(self, *args):
          pass


  HTTPServer((sys.argv[1], 8080), Handler).serve_forever()
  EOF
  sudo setsid -f ip netns exec srv python3 web.py 10.153.11.1 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec srv ss -Htln 'sport = :8080' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns exec srv tcpdump --immediate-mode -n -i eth0 -w day.pcap 2> capture.log &
  i=0; until grep -q listening capture.log; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  for p in / /items /about /report /items /about; do sudo ip netns exec cl curl -s -o /dev/null http://10.153.11.1:8080$p; done
  sudo pkill -x tcpdump; wait
  for n in cl srv; do sudo ip netns pids $n | xargs -r sudo kill -9; sudo ip netns delete $n; done
  rm -f web.py capture.log; md5sum day.pcap > .day.md5
hints:
  - '`tshark -r day.pcap -Y ''http.time > 1''` finds the slow answer. Its connection''s number is in the field `tcp.stream`: add `-T fields -e tcp.stream`.'
  - '`-Y ''tcp.stream eq N''` keeps every packet of connection N, and `-w slow.pcap` writes what the filter keeps.'
  - '`cd ~/lab/network-troubleshooting/tasks/slow; tshark -r day.pcap -Y ''tcp.stream eq 3'' -w slow.pcap`.'
checks:
  - name: slow.pcap holds the whole connection for /report, and nothing else
    run: |
      cd /home/learner/lab/network-troubleshooting/tasks/slow || exit 1
      s=$(tshark -r day.pcap -Y 'http.request.uri == "/report"' -T fields -e tcp.stream 2>/dev/null | head -1)
      want=$(tshark -r day.pcap -Y "tcp.stream eq $s" 2>/dev/null | wc -l)
      n=$(tshark -r slow.pcap 2>/dev/null | wc -l)
      streams=$(tshark -r slow.pcap -T fields -e tcp.stream 2>/dev/null | sort -u | wc -l)
      uri=$(tshark -r slow.pcap -Y http.request -T fields -e http.request.uri 2>/dev/null)
      [ "$n" -eq "$want" ] && whole=yes || whole=no
      echo "streams: $streams, request: ${uri:-none}, whole: $whole"
    expect: "streams: 1, request: /report, whole: yes"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/slow
  tshark -r day.pcap -Y 'tcp.stream eq 3' -w slow.pcap
```

```task
id: rd-sides
title: Both sides, one port
goal: |
  In `~/lab/network-troubleshooting/tasks/sides`, `in.pcap` and `out.pcap` were captured on the two interfaces of a router while a client fetched a page through it, looked a name up and pinged. Write `web.pcap` there: the packets of both files that are to or from TCP port 8080, and no others, in time order.
setup: |
  for n in cl gw srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/sides; mkdir -p $D; cd $D || exit 1; rm -f web.pcap
  md5sum -c --status .captures.md5 2>/dev/null && exit 0
  mkdir -p www; rm -f in.pcap out.pcap in.log out.log
  for n in cl gw srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n cl link add eth0 type veth peer name eth0 netns gw
  sudo ip -n gw link add eth1 type veth peer name eth0 netns srv
  sudo ip -n cl addr add 10.153.21.2/24 dev eth0; sudo ip -n gw addr add 10.153.21.1/24 dev eth0
  sudo ip -n gw addr add 10.153.22.1/24 dev eth1; sudo ip -n srv addr add 10.153.22.2/24 dev eth0
  for l in cl:eth0 gw:eth0 gw:eth1 srv:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n cl route add default via 10.153.21.1; sudo ip -n srv route add default via 10.153.22.1
  sudo ip netns exec gw sysctl -q -w net.ipv4.ip_forward=1
  echo 'hello from srv' > www/index.html
  sudo setsid -f ip netns exec srv python3 -m http.server 8080 --bind 10.153.22.2 --directory $D/www < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec srv ss -Htln 'sport = :8080' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns exec gw tcpdump --immediate-mode -n -i eth0 -w in.pcap 2> in.log &
  sudo ip netns exec gw tcpdump --immediate-mode -n -i eth1 -w out.pcap 2> out.log &
  i=0; until grep -q listening in.log && grep -q listening out.log; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns exec cl curl -s -o /dev/null http://10.153.22.2:8080/
  sudo ip netns exec cl dig +tries=1 +time=1 @10.153.22.2 www.lab.test > /dev/null 2>&1
  sudo ip netns exec cl ping -c 3 -i 0.2 10.153.22.2 > /dev/null
  sudo ip netns exec cl curl -s -o /dev/null http://10.153.22.2:8080/
  sudo pkill -x tcpdump; wait
  for n in cl gw srv; do sudo ip netns pids $n | xargs -r sudo kill -9; sudo ip netns delete $n; done
  rm -rf www in.log out.log; md5sum in.pcap out.pcap > .captures.md5
hints:
  - '`mergecap -w` joins files and orders their packets by time; `tshark -r FILE -Y FILTER -w NEW` keeps what a display filter shows.'
  - 'Merge first, into a file of your own, then filter that with `tcp.port == 8080`.'
  - '`cd ~/lab/network-troubleshooting/tasks/sides; mergecap -w all.pcap in.pcap out.pcap; tshark -r all.pcap -Y ''tcp.port == 8080'' -w web.pcap`.'
checks:
  - name: web.pcap holds both sides' port 8080 packets, alone and in time order
    run: |
      cd /home/learner/lab/network-troubleshooting/tasks/sides || exit 1
      a=$(tshark -r in.pcap -Y 'tcp.port == 8080' 2>/dev/null | wc -l)
      b=$(tshark -r out.pcap -Y 'tcp.port == 8080' 2>/dev/null | wc -l)
      n=$(tshark -r web.pcap 2>/dev/null | wc -l)
      o=$(tshark -r web.pcap -Y '!(tcp.port == 8080)' 2>/dev/null | wc -l)
      t=$(capinfos web.pcap 2>/dev/null | awk '/Strict time order/ {print $NF}')
      [ "$n" -eq $((a + b)) ] && all=yes || all=no
      echo "both sides: $all, others: $o, in order: ${t:-no file}"
    expect: "both sides: yes, others: 0, in order: True"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/sides
  mergecap -w all.pcap in.pcap out.pcap
  tshark -r all.pcap -Y 'tcp.port == 8080' -w web.pcap
```

```task
id: rd-failed
title: The names that failed
goal: |
  `~/lab/network-troubleshooting/tasks/names/lookups.pcap` holds a client's DNS lookups, some of names that do not exist. Write `failed.txt` in the same folder: each name whose lookup got *no such name*, once, one per line, sorted.
setup: |
  for n in cl ns; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/names; mkdir -p $D; cd $D || exit 1; rm -f failed.txt
  md5sum -c --status .lookups.md5 2>/dev/null && exit 0
  rm -f lookups.pcap capture.log
  for n in cl ns; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n cl link add eth0 type veth peer name eth0 netns ns
  sudo ip -n cl addr add 10.153.31.2/24 dev eth0; sudo ip -n ns addr add 10.153.31.1/24 dev eth0
  sudo ip -n cl link set eth0 up; sudo ip -n ns link set eth0 up
  cat > dns.py <<'EOF'
  import socket, struct, sys

  names = dict(arg.split("=") for arg in sys.argv[2:])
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
      answer = b""
      if name in names and qtype == 1:
          answer = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(names[name])
      flags = 0x8580 if name in names else 0x8583
      header = query[:2] + struct.pack(">HHHHH", flags, 1, 1 if answer else 0, 0, 0)
      s.sendto(header + query[12:i + 5] + answer, peer)
  EOF
  printf 'nameserver 10.153.31.1\noptions timeout:1 attempts:1\n' > resolv.conf; printf '127.0.0.1 localhost\n' > hosts
  sudo setsid -f ip netns exec ns python3 dns.py 10.153.31.1 app.lab.test=10.153.32.2 db.lab.test=10.153.32.3 cache.lab.test=10.153.32.4 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec ns ss -Hlun 'sport = :53' | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns exec ns tcpdump --immediate-mode -n -i eth0 -w lookups.pcap port 53 2> capture.log &
  i=0; until grep -q listening capture.log; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  for h in app.lab.test old.lab.test db.lab.test cache.lab.test nope.lab.test old.lab.test app.lab.test; do
    sudo ip netns exec cl sh -c 'mount --bind resolv.conf /etc/resolv.conf; mount --bind hosts /etc/hosts; getent hosts "$1"' sh $h > /dev/null
  done
  sudo pkill -x tcpdump; wait
  for n in cl ns; do sudo ip netns pids $n | xargs -r sudo kill -9; sudo ip netns delete $n; done
  rm -f dns.py resolv.conf hosts capture.log; md5sum lookups.pcap > .lookups.md5
hints:
  - 'An answer that says *no such name* has the field `dns.flags.rcode` equal to 3, and the name asked for in `dns.qry.name`.'
  - 'Print that field for those answers with `-T fields -e dns.qry.name`. Each name was asked for twice, `AAAA` and `A`, and one of them more than once: `sort -u`.'
  - '`cd ~/lab/network-troubleshooting/tasks/names; tshark -r lookups.pcap -Y ''dns.flags.rcode == 3'' -T fields -e dns.qry.name | sort -u > failed.txt`.'
checks:
  - name: failed.txt lists each name that does not exist, once
    run: |
      cat /home/learner/lab/network-troubleshooting/tasks/names/failed.txt
    expect: |
      nope.lab.test
      old.lab.test
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/names
  tshark -r lookups.pcap -Y 'dns.flags.rcode == 3' -T fields -e dns.qry.name | sort -u > failed.txt
```
