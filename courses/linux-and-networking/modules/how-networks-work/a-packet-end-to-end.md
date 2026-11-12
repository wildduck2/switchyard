---
id: a-packet-end-to-end
title: "A packet end to end"
summary: "Follow one web request from a client, through a router, to a server, and read every step in one capture: the name looked up with DNS, the route chosen, the router's MAC address found with ARP, the TCP handshake, the HTTP request and its answer, and the close. Then see the same packets arrive on the other side of the router, changed where a router changes them."
minutes: 40
objectives:
  - Name, in order, what a host does to fetch `http://NAME/`, and which layer and protocol each step uses
  - Point at each step in a capture taken on the client, and on the server
  - Say which addresses change at a router and which do not
  - Find the step that fails when a request gets no answer
sources:
  - title: "RFC 1035: Domain Names, Implementation and Specification"
    url: https://www.rfc-editor.org/rfc/rfc1035
  - title: "RFC 9110: HTTP Semantics"
    url: https://www.rfc-editor.org/rfc/rfc9110
  - title: "RFC 9112: HTTP/1.1"
    url: https://www.rfc-editor.org/rfc/rfc9112
  - title: "resolv.conf(5)"
    url: https://man7.org/linux/man-pages/man5/resolv.conf.5.html
  - title: "ip-netns(8)"
    url: https://man7.org/linux/man-pages/man8/ip-netns.8.html
  - title: "curl(1)"
    url: https://curl.se/docs/manpage.html
  - title: "tshark(1)"
    url: https://www.wireshark.org/docs/man-pages/tshark.html
resources:
  - title: "What happens when..."
    url: https://github.com/alex/what-happens-when
    kind: article
    note: "The same question, from the key press to the page drawn, in far more detail."
---

## The plan

A program that fetches `http://www.lab.test/` has a name and needs a conversation. Between the two, its machine works through every layer of *Layers and encapsulation*:

| Step | What the client needs | How it finds out | Protocol |
|---|---|---|---|
| 1 | the address of `www.lab.test` | asks the DNS server `/etc/resolv.conf` names | DNS, over UDP |
| 2 | where to send packets for that address | its routing table: not on its network, so to the gateway | none: a lookup |
| 3 | the gateway's MAC address | asks the network | ARP |
| 4 | a connection to port 80 | the three-way handshake | TCP |
| 5 | the page | a request and an answer | HTTP |
| 6 | to finish | FINs both ways | TCP |

Step 3 comes first on the wire whenever the DNS server, too, is past the gateway or is the gateway, since even the question in step 1 needs a frame.

## Three hosts

The network of *IP and ICMP*, with fixed MAC addresses so that they read easily: `client`, a `router` between two networks, and `server`:

```console runnable
$ mkdir -p ~/lab/how-networks-work/packet; cd ~/lab/how-networks-work/packet

$ for n in client router server; do sudo ip netns add $n; done

$ sudo ip -n client link add eth0 address 02:00:00:00:01:01 type veth peer eth0 netns router address 02:00:00:00:01:fe

$ sudo ip -n server link add eth0 address 02:00:00:00:02:02 type veth peer eth1 netns router address 02:00:00:00:02:fe

$ sudo ip -n client addr add 10.0.1.1/24 dev eth0; sudo ip -n router addr add 10.0.1.254/24 dev eth0

$ sudo ip -n server addr add 10.0.2.2/24 dev eth0; sudo ip -n router addr add 10.0.2.254/24 dev eth1

$ sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up

$ sudo ip -n router link set eth0 up; sudo ip -n router link set eth1 up

$ sudo ip -n client route add default via 10.0.1.254; sudo ip -n server route add default via 10.0.2.254

$ sudo ip netns exec router sysctl -w net.ipv4.ip_forward=1
net.ipv4.ip_forward = 1
```

| Host | Interface | MAC | Address |
|---|---|---|---|
| `client` | `eth0` | `02:00:00:00:01:01` | 10.0.1.1 |
| `router` | `eth0` | `02:00:00:00:01:fe` | 10.0.1.254 |
| `router` | `eth1` | `02:00:00:00:02:fe` | 10.0.2.254 |
| `server` | `eth0` | `02:00:00:00:02:02` | 10.0.2.2 |

## A web server and a DNS server

The server gets a page, and Python's web server on port 80, with `lo` up first, as in *Layers and encapsulation*, so that the server starts listening at once:

```console runnable
$ mkdir -p www; echo 'hello from server' > www/index.html

$ sudo ip -n server link set lo up

$ sudo ip netns exec server python3 -m http.server 80 --bind 10.0.2.2 --directory www > /dev/null 2>&1 &
[1] 48143
```

The router answers DNS questions for its network, as a home router does. *UDP* showed that DNS is one datagram each way; this stand-in for a DNS server is short enough to read whole:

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

A DNS message is a 12-byte header, then the question, then the answers. The question's name is written as **labels**, each a length and that many bytes, `3www3lab4test0`, then 2 bytes of type, `1` for an address, `A`, or `28` for an IPv6 one, `AAAA`, and 2 of class, `1`, the internet. The reply starts with the question's own 2-byte ID, so the asker can match it, and flags: `0x8580` is a reply, authoritative, with no error, and `0x8583` the same with error 3, **NXDOMAIN**, no such name. The answer points back at the name in the question, `c0 0c`, byte 12, and gives type, class, a lifetime of 60 seconds, and the 4 bytes of the address. Start it on the router's address, and ask it directly with **`dig @SERVER NAME`**, which [[dns]] covers; **`+short`** prints only the answer:

```console runnable
$ sudo ip netns exec router python3 dns.py 10.0.1.254 www.lab.test=10.0.2.2 > dns.log 2>&1 &
[2] 48184

$ sudo ip netns exec client dig @10.0.1.254 www.lab.test +short
10.0.2.2

$ sudo ip netns exec client host nothing.lab.test 10.0.1.254
Using domain server:
Name: 10.0.1.254
Address: 10.0.1.254#53
Aliases:

Host nothing.lab.test not found: 3(NXDOMAIN)

$ cat dns.log
10.0.1.1 asks for A www.lab.test
10.0.1.1 asks for A nothing.lab.test
```

## The client's resolver

A program does not choose a DNS server: it asks the C library for an address, and the library reads **`/etc/nsswitch.conf`**, whose `hosts: files dns` says to look in `/etc/hosts` first and then ask DNS, and **`/etc/resolv.conf`**, whose `nameserver` lines say which servers. The namespaces share the machine's files, and the machine's `resolv.conf` names a server `client` cannot reach:

```console runnable
$ sudo ip netns exec client getent hosts www.lab.test; echo "exit $?"
exit 2
```

`ip netns exec` gives each command its own copy of the mount table, so a file mounted over `/etc/resolv.conf` inside it is seen by that command alone and is gone when it ends. On a machine of your own, `ip netns exec` does this by itself for any file in `/etc/netns/NAME/`; here the course leaves `/etc` alone, and a `resolv.conf` in the lab folder does the same:

```console runnable
$ echo 'nameserver 10.0.1.254' > resolv.conf

$ sudo ip netns exec client sh -c 'mount --bind resolv.conf /etc/resolv.conf; getent hosts www.lab.test'
10.0.2.2        www.lab.test
```

## Before the request

Ask `client`'s kernel which way it would send a packet to the server, as *The routing table* does:

```console runnable
$ sudo ip netns exec client ip route get 10.0.2.2
10.0.2.2 via 10.0.1.254 dev eth0 src 10.0.1.1 uid 0
    cache
```

**`via 10.0.1.254`**: 10.0.2.2 is not on `client`'s network, so the packet goes to the gateway, out of `eth0`, from 10.0.1.1. Empty every host's neighbour table, so that the capture starts from nothing, as a machine just switched on does, and capture on both ends; `not ip6` keeps IPv6's own housekeeping out:

```console runnable
$ for n in client router server; do sudo ip -n $n neigh flush all; done

$ sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w client.pcap 'not ip6' 2> client.log &
[3] 48348

$ sudo ip netns exec server tcpdump -i eth0 --immediate-mode -U -w server.pcap 'not ip6' 2> server.log &
[4] 48361

$ sleep 1; cat client.log server.log
tcpdump: listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
tcpdump: listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
```

Each `tcpdump` writes to its log when it is listening.

## The request

**`curl -v`** fetches the page and says, on lines starting `*`, what it did, with `>` before what it sent and `<` before what it got:

```console runnable
$ sudo ip netns exec client sh -c 'mount --bind resolv.conf /etc/resolv.conf; curl -v http://www.lab.test/'
* Host www.lab.test:80 was resolved.
* IPv6: (none)
* IPv4: 10.0.2.2
*   Trying 10.0.2.2:80...
* Established connection to www.lab.test (10.0.2.2 port 80) from 10.0.1.1 port 41372
* using HTTP/1.x
> GET / HTTP/1.1
> Host: www.lab.test
> User-Agent: curl/8.18.0
> Accept: */*
>
* Request completely sent off
* HTTP 1.0, assume close after body
< HTTP/1.0 200 OK
< Server: SimpleHTTP/0.6 Python/3.14.4
< Date: Fri, 30 Oct 2026 14:55:48 GMT
< Content-type: text/html
< Content-Length: 18
< Last-Modified: Fri, 30 Oct 2026 14:55:15 GMT
<
hello from server
* shutting down connection #0

$ sudo pkill -x tcpdump; sleep 1
[3]-  Done                       sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w client.pcap 'not ip6' 2> client.log
[4]+  Done                       sudo ip netns exec server tcpdump -i eth0 --immediate-mode -U -w server.pcap 'not ip6' 2> server.log
```

That is the program's view: a name resolved, a connection made, a request and an answer. Now the wire's.

## The capture, on the client

**`tshark -r`** prints one line for each packet, with the highest protocol it recognized:

```console runnable
$ tshark -r client.pcap
    1   0.000000 02:00:00:00:01:01 → Broadcast    ARP 42 Who has 10.0.1.254? Tell 10.0.1.1
    2   0.000020 02:00:00:00:01:fe → 02:00:00:00:01:01 ARP 42 10.0.1.254 is at 02:00:00:00:01:fe
    3   0.000029     10.0.1.1 → 10.0.1.254   DNS 72 Standard query 0x0661 A www.lab.test
    4   0.000046     10.0.1.1 → 10.0.1.254   DNS 72 Standard query 0xbe7e AAAA www.lab.test
    5   0.000157   10.0.1.254 → 10.0.1.1     DNS 88 Standard query response 0x0661 A www.lab.test A 10.0.2.2
    6   0.000202   10.0.1.254 → 10.0.1.1     DNS 72 Standard query response 0xbe7e AAAA www.lab.test
    7   0.000409     10.0.1.1 → 10.0.2.2     TCP 74 41372 → 80 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=615914085 TSecr=0 WS=128
    8   0.000509     10.0.2.2 → 10.0.1.1     TCP 74 80 → 41372 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=3361403209 TSecr=615914085 WS=128
    9   0.000531     10.0.1.1 → 10.0.2.2     TCP 66 41372 → 80 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=615914085 TSecr=3361403209
   10   0.000637     10.0.1.1 → 10.0.2.2     HTTP 142 GET / HTTP/1.1
   11   0.000671     10.0.2.2 → 10.0.1.1     TCP 66 80 → 41372 [ACK] Seq=1 Ack=77 Win=65152 Len=0 TSval=3361403209 TSecr=615914085
   12   0.006200     10.0.2.2 → 10.0.1.1     TCP 251 HTTP/1.0 200 OK
   13   0.006217     10.0.1.1 → 10.0.2.2     TCP 66 41372 → 80 [ACK] Seq=77 Ack=186 Win=64128 Len=0 TSval=615914091 TSecr=3361403215
   14   0.006342     10.0.2.2 → 10.0.1.1     HTTP 84 HTTP/1.0 200 OK  (text/html)
   15   0.006355     10.0.1.1 → 10.0.2.2     TCP 66 41372 → 80 [ACK] Seq=77 Ack=204 Win=64128 Len=0 TSval=615914091 TSecr=3361403215
   16   0.006413     10.0.1.1 → 10.0.2.2     TCP 66 41372 → 80 [FIN, ACK] Seq=77 Ack=204 Win=64128 Len=0 TSval=615914091 TSecr=3361403215
   17   0.006508     10.0.2.2 → 10.0.1.1     TCP 66 80 → 41372 [FIN, ACK] Seq=204 Ack=78 Win=65152 Len=0 TSval=3361403215 TSecr=615914091
   18   0.006515     10.0.1.1 → 10.0.2.2     TCP 66 41372 → 80 [ACK] Seq=78 Ack=205 Win=64128 Len=0 TSval=615914091 TSecr=3361403215
```

In order:

1. **ARP.** `client` needs to send the DNS question to 10.0.1.254, which is on its own network, so it needs that address's MAC, and broadcasts for it. The router answers.
2. **DNS.** The question goes to UDP port 53, from a port of `client`'s choosing, and the answer comes back: 10.0.2.2. The C library may also ask for an IPv6 address, `AAAA`, and get none.
3. **The route.** 10.0.2.2 is not on `client`'s network, and the routing table says `via 10.0.1.254`. No packet shows for this step: it happens in `client`'s kernel. There is no second ARP either: the router's MAC is already known from step 1.
4. **TCP.** `SYN`, `SYN, ACK`, `ACK`.
5. **HTTP.** `GET /`, and the answer, `200 OK`, which Python's server sends in two segments, its headers and then its body, each acknowledged.
6. **The close.** FINs both ways, each acknowledged. Either end may send the first: an HTTP/1.0 server closes the connection once its answer is sent, which is what curl's `assume close after body` meant, and curl closes its end as soon as it has the 18 bytes `Content-Length` promised. Here `client`'s FIN came first, by a tenth of a millisecond; run it again and the server's may.

The IP addresses on the SYN are `client`'s and `server`'s. The MAC addresses are not: **`-e`** shows them:

```console runnable
$ tcpdump -r client.pcap -nn -e -t 'tcp[tcpflags] == tcp-syn'
reading from file client.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:01:01 > 02:00:00:00:01:fe, ethertype IPv4 (0x0800), length 74: 10.0.1.1.41372 > 10.0.2.2.80: Flags [S], seq 775067170, win 64240, options [mss 1460,sackOK,TS val 615914085 ecr 0,nop,wscale 7], length 0
```

`02:00:00:00:01:fe` is the router's `eth0`. A frame only crosses one network; the packet inside it is addressed to the server, the frame to the next hop. **`-z follow,tcp,ascii,0`** prints the first TCP conversation's bytes as text, the HTTP request and answer as they crossed the wire, each part after the count of its bytes:

```console runnable
$ tshark -r client.pcap -q -z follow,tcp,ascii,0

===================================================================
Follow: tcp,ascii
Filter: tcp.stream eq 0
Node 0: 10.0.1.1:41372
Node 1: 10.0.2.2:80
76
GET / HTTP/1.1
Host: www.lab.test
User-Agent: curl/8.18.0
Accept: */*


	185
HTTP/1.0 200 OK
Server: SimpleHTTP/0.6 Python/3.14.4
Date: Fri, 30 Oct 2026 14:55:48 GMT
Content-type: text/html
Content-Length: 18
Last-Modified: Fri, 30 Oct 2026 14:55:15 GMT


	18
hello from server

===================================================================
```

## The capture, on the server

```console runnable
$ tcpdump -r server.pcap -nn -e -t -v -c 3
reading from file server.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:02:fe > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Ethernet (len 6), IPv4 (len 4), Request who-has 10.0.2.2 tell 10.0.2.254, length 28
02:00:00:00:02:02 > 02:00:00:00:02:fe, ethertype ARP (0x0806), length 42: Ethernet (len 6), IPv4 (len 4), Reply 10.0.2.2 is-at 02:00:00:00:02:02, length 28
02:00:00:00:02:fe > 02:00:00:00:02:02, ethertype IPv4 (0x0800), length 74: (tos 0x0, ttl 63, id 43346, offset 0, flags [DF], proto TCP (6), length 60)
    10.0.1.1.41372 > 10.0.2.2.80: Flags [S], cksum 0x1731 (incorrect -> 0x90b0), seq 775067170, win 64240, options [mss 1460,sackOK,TS val 615914085 ecr 0,nop,wscale 7], length 0
```

The server's network saw none of the DNS and none of `client`'s ARP. Its first frame is the router's own ARP, `tell 10.0.2.254`, for the server's MAC; the router did for the second network what `client` did for the first. Then the same SYN, with three things changed by the router: the source MAC, now the router's `eth1`, `02:00:00:00:02:fe`; the destination MAC, now the server's; and the **TTL**, 63, one less than `client` sent, with the IP checksum redone to match. `cksum ... (incorrect -> ...)` is the TCP checksum that *TCP* showed left for a network card, which no veth has. The IP addresses and the TCP ports, and everything in the segment, are as `client` sent them. Routers forward packets and rewrite frames; NAT, which *Connection tracking* covers, is what changes addresses.

## When a step fails

Each step has its own way to fail, and its own place to look:

| Step | It fails as | Look with |
|---|---|---|
| DNS | `Could not resolve host`, `getent` exits 2 | `getent hosts NAME`, `dig @SERVER NAME`, `/etc/resolv.conf` |
| The route | `Network is unreachable` at once | `ip route get ADDRESS` |
| ARP | `No route to host` after about 3 seconds | `ip neigh`: `FAILED` or `INCOMPLETE` |
| TCP | `Connection refused` at once; or a wait, then `timed out` | `ss -tln` on the server; a capture on both ends |
| HTTP | a status code other than 200 | `curl -v` |

A capture on both ends splits the path in two: a SYN that leaves `client` and never reaches `server` was lost between them, and one that arrives and draws no answer, or whose answer never gets back, is the server's or the way back's. [[network-troubleshooting]] follows this method through a whole module.

## Cleaning up

```console runnable
$ sudo pkill -f 'm http[.]server'; sudo pkill -f 'dns[.]py'; wait
[1]-  Terminated                 sudo ip netns exec server python3 -m http.server 80 --bind 10.0.2.2 --directory www > /dev/null 2>&1
[2]+  Terminated                 sudo ip netns exec router python3 dns.py 10.0.1.254 www.lab.test=10.0.2.2 > dns.log 2>&1

$ sudo ip -all netns delete
```

## Mistakes

- **Expecting the server's MAC address on the client's frames.** A frame goes only to the next hop; past a router, the client never learns the server's MAC.
- **Blaming the network for a name that does not resolve.** `Could not resolve host` means step 1 failed, before any packet went to the server: look at `resolv.conf` and the DNS server first.
- **Capturing on one end only.** A request that leaves and gets no answer looks the same from the client whether it was lost on the way there or on the way back.
- **Forgetting the way back.** A server with no route to the client's network gets the SYN and cannot answer it.
- **Thinking a router changes the IP addresses.** It changes the frame and the TTL. Only NAT rewrites addresses.

## Check yourself

```quiz
id: ep-first
question: "`client`'s caches are empty, and its DNS server is its gateway. What is the first frame it sends to fetch `http://www.lab.test/`?"
options:
  - text: "An ARP request for the gateway's MAC address, since even the DNS question needs a frame"
    correct: true
  - "A DNS question"
  - "A TCP SYN to the web server"
  - "An HTTP GET"
explain: "Every packet to another host on the network needs that host's MAC address first."
```

```quiz
id: ep-dstmac
question: "In the capture on `client`, what is the destination MAC address of the SYN to 10.0.2.2, which is on another network?"
options:
  - text: "The router's: `client` sends every packet for another network to its gateway"
    correct: true
  - "The server's"
  - "The broadcast address, ff:ff:ff:ff:ff:ff"
  - "`client`'s own"
explain: "The IP destination is the server, and the frame's destination is the next hop."
```

```quiz
id: ep-changed
question: "The same SYN is captured on `client` and on `server`, with a router between. What differs?"
options:
  - text: "Both MAC addresses, the TTL, and the IP header's checksum"
    correct: true
  - "The IP addresses"
  - "The TCP ports"
  - "Nothing"
explain: "A router rewrites the frame and lowers the TTL; the IP addresses and the TCP segment stay as they were, unless NAT is in the way."
```

```quiz
id: ep-arp-server
question: "Who sends the ARP request for the server's MAC address?"
options:
  - text: "The router, on the server's network, when it has the first packet to forward to the server"
    correct: true
  - "`client`, before the SYN"
  - "The DNS server"
  - "Nobody: the server announces it"
explain: "ARP never crosses a router. `client` asked for the router's MAC; the router asks for the server's."
```

```quiz
id: ep-resolve
question: "`curl http://www.lab.test/` says `Could not resolve host`. Which step failed?"
options:
  - text: "The first, turning the name into an address: no packet went to the web server at all"
    correct: true
  - "The TCP handshake"
  - "ARP for the server"
  - "The HTTP request"
explain: "Look at `/etc/resolv.conf`, `getent hosts`, and `dig @SERVER NAME` for an answer."
```

```quiz
id: ep-oneend
question: "A capture on `client` shows SYNs to the server going out and never an answer. A capture on the server shows the SYNs arriving and SYN, ACKs leaving. Where is the problem?"
options:
  - text: "On the way back: between the server and `client`, a route or a router, the answers are lost"
    correct: true
  - "On `client`'s network card"
  - "Nothing listens on the server"
  - "DNS"
explain: "The server answers, so it listens; the answers do not arrive, so the way back is broken. A server with no route to `client`'s network would not send them at all."
```

```command
id: ep-route-cmd
question: "Ask the kernel which route, gateway and interface it would use for a packet to 10.0.2.2."
accept:
  - "ip route get 10.0.2.2"
  - "ip r get 10.0.2.2"
  - "ip ro get 10.0.2.2"
  - "ip r g 10.0.2.2"
pattern: '^ip (route|ro|r) (get|g) 10\.0\.2\.2$'
explain: "`ip route get` asks the kernel the question it asks itself for every packet, and prints the answer: `via`, `dev` and `src`."
```

## Practice

```task
id: ep-return
title: No way back
goal: |
  `client` cannot fetch `http://10.0.2.2/` from the web server on `server`. Find the step that fails and fix it, without changing `client` or `router`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/packet/www; echo 'hello from server' > /home/learner/lab/how-networks-work/packet/www/index.html
  for n in client router server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in client router server; do sudo ip netns add $n; done
  sudo ip -n client link add eth0 type veth peer eth0 netns router; sudo ip -n server link add eth0 type veth peer eth1 netns router
  sudo ip -n client addr add 10.0.1.1/24 dev eth0; sudo ip -n router addr add 10.0.1.254/24 dev eth0
  sudo ip -n server addr add 10.0.2.2/24 dev eth0; sudo ip -n router addr add 10.0.2.254/24 dev eth1
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up; sudo ip -n router link set eth0 up; sudo ip -n router link set eth1 up
  sudo ip -n client route add default via 10.0.1.254; sudo ip netns exec router sysctl -q -w net.ipv4.ip_forward=1; sudo ip -n server link set lo up
  sudo setsid -f ip netns exec server python3 -m http.server 80 --bind 10.0.2.2 --directory /home/learner/lab/how-networks-work/packet/www < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec server ss -Htln 'sport = :80' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
hints:
  - 'Capture on `server` while `client` tries: `sudo ip netns exec server tcpdump -i eth0 -nn` in one terminal, `curl` in another.'
  - 'The SYNs arrive. Where would the server send its answer to 10.0.1.1? Ask it with `ip route get`.'
  - '`sudo ip -n server route add default via GATEWAY`.'
checks:
  - name: client gets the page
    run: |
      sudo ip netns exec client curl -s -m 3 http://10.0.2.2/ || echo "no answer from 10.0.2.2"
    expect: hello from server
  - name: server reaches client's own address
    run: |
      sudo ip netns exec server ping -c 1 -W 2 10.0.1.1 > /dev/null 2>&1 && echo "10.0.1.1 answers" || echo "server has no way to 10.0.1.1"
    expect: 10.0.1.1 answers
  - name: client and router are as they were
    run: |
      sudo ip -n client route show default | awk '{print $1, $2, $3}'; sudo ip netns exec router sysctl -n net.ipv4.ip_forward
    expect: "default via 10.0.1.254\n1"
solution: |
  sudo ip -n server route add default via 10.0.2.254
```

```task
id: ep-mac
title: The next hop
goal: |
  `client` sends packets to `server`, at 10.0.2.2, on another network. Write the destination MAC address of the frames that carry them out of `client`'s `eth0` to `~/lab/how-networks-work/packet/mac.txt`, in the form `02:00:00:00:00:00`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/packet; rm -f /home/learner/lab/how-networks-work/packet/mac.txt
  for n in client router server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in client router server; do sudo ip netns add $n; done
  sudo ip -n client link add eth0 address 02:00:00:00:01:01 type veth peer eth0 netns router address 02:00:00:00:01:fe
  sudo ip -n server link add eth0 address 02:00:00:00:02:02 type veth peer eth1 netns router address 02:00:00:00:02:fe
  sudo ip -n client addr add 10.0.1.1/24 dev eth0; sudo ip -n router addr add 10.0.1.254/24 dev eth0
  sudo ip -n server addr add 10.0.2.2/24 dev eth0; sudo ip -n router addr add 10.0.2.254/24 dev eth1
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up; sudo ip -n router link set eth0 up; sudo ip -n router link set eth1 up
  sudo ip -n client route add default via 10.0.1.254; sudo ip -n server route add default via 10.0.2.254
  sudo ip netns exec router sysctl -q -w net.ipv4.ip_forward=1
hints:
  - 'A frame goes to the next hop, not to the packet''s destination.'
  - '`sudo ip netns exec client ip route get 10.0.2.2` names the next hop.'
  - 'After a `ping`, `sudo ip -n client neigh` shows the MAC address `client` learned for it; or capture with `tcpdump -e`.'
checks:
  - name: mac.txt has the next hop's MAC address
    run: |
      cat /home/learner/lab/how-networks-work/packet/mac.txt 2>/dev/null || echo "no mac.txt"
    expect: "02:00:00:00:01:fe"
solution: |
  sudo ip netns exec client ping -c 1 -W 1 10.0.2.2 > /dev/null; sudo ip -n client neigh show 10.0.1.254 | awk '{print $5}' > ~/lab/how-networks-work/packet/mac.txt
```

```task
id: ep-mail
title: Ask the DNS server
goal: |
  The DNS server on `router`, at 10.0.1.254, knows a name the lesson did not use: `mail.lab.test`. Ask it from `client`, and write the address it gives to `~/lab/how-networks-work/packet/mail.txt`.
setup: |
  D=/home/learner/lab/how-networks-work/packet; mkdir -p $D; rm -f $D/mail.txt
  cat > $D/dns.py <<'EOF'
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
  for n in client router; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add router
  sudo ip -n client link add eth0 type veth peer eth0 netns router
  sudo ip -n client addr add 10.0.1.1/24 dev eth0; sudo ip -n router addr add 10.0.1.254/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n router link set eth0 up
  sudo setsid -f ip netns exec router python3 $D/dns.py 10.0.1.254 www.lab.test=10.0.2.2 mail.lab.test=10.0.2.25 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec router ss -Huln 'sport = :53' | grep -q 10.0.1.254; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
hints:
  - '`dig @SERVER NAME` asks one DNS server directly, and `+short` prints only the answer.'
  - 'Run it in `client`, with `sudo ip netns exec client`.'
checks:
  - name: mail.txt has the address
    run: |
      cat /home/learner/lab/how-networks-work/packet/mail.txt 2>/dev/null || echo "no mail.txt"
    expect: "10.0.2.25"
solution: |
  sudo ip netns exec client dig @10.0.1.254 mail.lab.test +short > ~/lab/how-networks-work/packet/mail.txt
```
