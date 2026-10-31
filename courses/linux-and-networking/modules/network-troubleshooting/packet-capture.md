---
id: packet-capture
title: "Packet capture"
summary: "Watch a client look a name up and fetch a page through a router, packet by packet, with `tcpdump`: live on one interface or all of them, then written to a file and read back. Read the ARP, DNS and TCP lines it prints, choose packets with capture filters, show their headers and bytes, and keep captures small with counts, snapshot lengths and rotating files, minding who owns the files `tcpdump` writes."
minutes: 60
objectives:
  - Capture with `tcpdump` on one interface or on all, and read its header lines and the counts it ends with
  - Read the ARP, DNS and TCP lines of a capture, and find the handshake, the request and the DNS question in it
  - Choose packets with capture filters, by host, network, port, protocol and TCP flags, joined with `and`, `or` and `not`
  - Write captures to files and read them back, and know who owns each file and why
  - Show more of each packet with `-e`, `-v`, `-A` and `-X`, and keep captures small with `-c`, `-s`, `-C` and `-W`
sources:
  - title: "tcpdump(1)"
    url: https://www.tcpdump.org/manpages/tcpdump.1.html
  - title: "pcap-filter(7)"
    url: https://www.tcpdump.org/manpages/pcap-filter.7.html
resources:
  - title: "RFC 1035: Domain names, implementation and specification"
    url: https://www.rfc-editor.org/rfc/rfc1035.html
    kind: reference
    note: "Section 4.1, the DNS message: the ID, the flags, and the four counts that `tcpdump` prints as `1/0/0`."
  - title: "RFC 9293: Transmission Control Protocol"
    url: https://www.rfc-editor.org/rfc/rfc9293.html
    kind: reference
    note: "The TCP header and its flags, and the handshake and close every capture in this lesson shows."
---

## Three machines

`ping` and `traceroute` say whether packets get there. A capture shows the packets themselves: what was sent, what came back, and in what order. **`tcpdump`** is the capture program on almost every Linux machine. This lesson watches it on three namespaces: `cl`, a client at `10.148.1.2`; `gw`, the router between it and the server's network, at `10.148.1.1` and `10.148.2.1`, which also answers DNS questions; and `srv`, a web server at `10.148.2.2`. As in *A troubleshooting method*, each has IPv6 off and fixed MAC addresses, so that only what you send crosses its links:

```console runnable
$ mkdir -p ~/lab/network-troubleshooting/capture; cd ~/lab/network-troubleshooting/capture

$ for n in cl gw srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n cl link add eth0 address 02:00:00:00:48:02 type veth peer name eth0 address 02:00:00:00:48:01 netns gw

$ sudo ip -n gw link add eth1 address 02:00:00:00:49:01 type veth peer name eth0 address 02:00:00:00:49:02 netns srv

$ sudo ip -n cl addr add 10.148.1.2/24 dev eth0; sudo ip -n gw addr add 10.148.1.1/24 dev eth0

$ sudo ip -n gw addr add 10.148.2.1/24 dev eth1; sudo ip -n srv addr add 10.148.2.2/24 dev eth0

$ for l in cl:eth0 gw:eth0 gw:eth1 srv:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done

$ sudo ip -n cl route add default via 10.148.1.1; sudo ip -n srv route add default via 10.148.2.1

$ sudo ip netns exec gw sysctl -w net.ipv4.ip_forward=1
net.ipv4.ip_forward = 1
```

`gw` answers DNS with the stand-in server of *A troubleshooting method*, which knows one name, `app.lab.test`:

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

`srv` serves a short page and a 3 MB file, for the captures that need many packets:

```console runnable
$ mkdir -p www; echo 'hello from srv' > www/index.html; head -c 3M /dev/zero > www/big.bin

$ sudo ip netns exec srv python3 -m http.server 8080 --bind 10.148.2.2 --directory www > web.log 2>&1 &
[1] 315743

$ sudo ip netns exec gw python3 dns.py 10.148.1.1 app.lab.test=10.148.2.2 > dns.log 2>&1 &
[2] 315757
```

And `cl` gets a `resolv.conf` and a `hosts` of its own, through the same kind of script as *A troubleshooting method*'s `desk.sh`:

```sh runnable
printf 'nameserver 10.148.1.1\noptions timeout:1 attempts:1\n' > resolv.conf
printf '127.0.0.1 localhost\n' > hosts
cat > cl.sh <<'EOF'
# cl.sh COMMAND...: runs COMMAND in the namespace cl, with this folder's
# resolv.conf and hosts mounted over the ones in /etc
cd "$(dirname "$0")" || exit 1
exec sudo ip netns exec cl sh -c 'mount --bind resolv.conf /etc/resolv.conf; mount --bind hosts /etc/hosts; exec "$@"' sh "$@"
EOF
```

## Who may capture

A capture reads every frame on an interface, other programs' traffic as well as yours, so it takes root, or the capability `CAP_NET_RAW`:

```console runnable
$ tcpdump -n -i eth0 -c 1
tcpdump: eth0: You don't have permission to perform this capture on that device
(Attempt to create packet socket failed - CAP_NET_RAW may be required)
```

With `sudo`, **`-D`** lists what `tcpdump` can capture on, here inside `gw`:

```console runnable
$ sudo ip netns exec gw tcpdump -D
1.eth0 [Up, Running, Connected]
2.eth1 [Up, Running, Connected]
3.any (Pseudo-device that captures on all interfaces) [Up, Running]
4.lo [Up, Running, Loopback]
5.tunl0 [none]
6.gre0 [none]
7.gretap0 [none]
8.erspan0 [none]
9.ip_vti0 [none]
10.ip6_vti0 [none]
11.sit0 [none]
12.ip6tnl0 [none]
13.ip6gre0 [none]
14.bluetooth-monitor (Bluetooth Linux Monitor) [Wireless]
15.usbmon2 (Raw USB traffic, bus number 2)
16.usbmon1 (Raw USB traffic, bus number 1)
17.usbmon0 (Raw USB traffic, all USB buses) [none]
18.nflog (Linux netfilter log (NFLOG) interface) [none]
19.nfqueue (Linux netfilter queue (NFQUEUE) interface) [none]
20.dbus-system (D-Bus system bus) [none]
21.dbus-session (D-Bus session bus) [none]
```

`gw`'s own interfaces come first, `eth0`, `eth1` and `lo`, with **`any`**, all of them at once. The tunnel devices every new namespace gets, from *A troubleshooting method*, follow, down, `[none]`. The rest are not network interfaces: `libpcap`, the library under `tcpdump`, can also capture USB, Bluetooth, the firewall's `nflog` and `nfqueue`, and D-Bus messages, and those belong to the whole machine, not to one namespace.

## Watching packets go by

Capture on `srv`'s `eth0` while `cl` pings it. The ping waits a second in the background, so that `tcpdump` is listening before it starts:

```console runnable
$ (sleep 1; sudo ip netns exec cl ping -c 2 10.148.2.2 > /dev/null) & sudo ip netns exec srv tcpdump -n -i eth0 -c 4 icmp
[3] 315826
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
02:12:05.704884 IP 10.148.1.2 > 10.148.2.2: ICMP echo request, id 53693, seq 1, length 64
02:12:05.704903 IP 10.148.2.2 > 10.148.1.2: ICMP echo reply, id 53693, seq 1, length 64
02:12:06.761468 IP 10.148.1.2 > 10.148.2.2: ICMP echo request, id 53693, seq 2, length 64
02:12:06.761481 IP 10.148.2.2 > 10.148.1.2: ICMP echo reply, id 53693, seq 2, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
[3]+  Done                       ( sleep 1; sudo ip netns exec cl ping -c 2 10.148.2.2 > /dev/null )
```

**`-i eth0`** is the interface; without it, `tcpdump` takes the first in its `-D` list. **`-n`** prints addresses and ports as numbers, where it would otherwise ask DNS for a name for each, which is slow, and on a broken network may never answer. **`-c 4`** stops after four packets; without it, `tcpdump` runs until Ctrl-C. The last word, **`icmp`**, is the filter: only packets that match it are captured.

Before the packets, two lines on standard error: a hint that `-v` shows more, and what it listens on, with the **link type**, `EN10MB`, which is Ethernet, and the **snapshot length**, the most it keeps of each packet, 262144 bytes, all of any packet here. Each packet is then one line: the time it was seen, to the microsecond; the protocol, `IP`; the source and destination; and what the packet is, an *echo request* with the ping's `id` and `seq` and its ICMP length. A ping's two halves are easy to pair: the reply carries the request's `id` and `seq`.

The three counts at the end: **captured**, the packets `tcpdump` got and printed; **received by filter**, the packets the kernel matched to the filter and kept for it, which can be more if `tcpdump` was stopped before it read them all; and **dropped by kernel**, packets lost because `tcpdump` fell behind and its buffer filled. Not `0` there means the capture has gaps.

## Every interface at once

On a router, what comes in on one side should go out on the other. **`-i any`** captures on every interface together, and each line says which, and which way:

```console runnable
$ (sleep 1; sudo ip netns exec cl ping -c 1 10.148.2.2 > /dev/null) & sudo ip netns exec gw tcpdump -n -i any -c 4 icmp
[3] 315849
tcpdump: WARNING: any: That device doesn't support promiscuous mode
(Promiscuous mode not supported on the "any" device)
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on any, link-type LINUX_SLL2 (Linux cooked v2), snapshot length 262144 bytes
02:12:07.895963 eth0  In  IP 10.148.1.2 > 10.148.2.2: ICMP echo request, id 53716, seq 1, length 64
02:12:07.895974 eth1  Out IP 10.148.1.2 > 10.148.2.2: ICMP echo request, id 53716, seq 1, length 64
02:12:07.895992 eth1  In  IP 10.148.2.2 > 10.148.1.2: ICMP echo reply, id 53716, seq 1, length 64
02:12:07.895995 eth0  Out IP 10.148.2.2 > 10.148.1.2: ICMP echo reply, id 53716, seq 1, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
[3]+  Done                       ( sleep 1; sudo ip netns exec cl ping -c 1 10.148.2.2 > /dev/null )
```

The request comes **`In`** on `eth0` and goes **`Out`** on `eth1`, microseconds later; the reply goes back the other way. A packet that comes in and never goes out was dropped by the router, and the side it is missing from says where to look. The link type is now **`LINUX_SLL2`**, a header Linux makes up that holds the interface and the direction, because interfaces of different kinds cannot share one real link header.

The warning is about **promiscuous mode**: by default, `tcpdump` asks the card for every frame on the wire, not only those addressed to it. `any` cannot do that, so it says so and goes on. **`-p`** stops it asking, and the warning goes away. On a switched network, promiscuous mode adds little: the switch sends each port only its own frames and broadcasts.

## Writing to a file

`tcpdump` can save the packets themselves, in the **pcap** format, instead of printing them; **`-w`** names the file, and **`-r`** reads one back. Capture on `gw`'s `eth0` while `cl` looks up `app.lab.test` and fetches the page. First, empty `cl`'s neighbour table, so that the capture starts with `cl` asking for `gw`'s MAC address:

```console runnable
$ sudo ip -n cl neigh flush all

$ sudo ip netns exec gw tcpdump --immediate-mode -n -i eth0 -w web.pcap 2> capture.log &
[3] 315884

$ sleep 1; sh cl.sh curl -s http://app.lab.test:8080/
hello from srv

$ sudo pkill -x tcpdump; wait $!
[3]+  Done                       sudo ip netns exec gw tcpdump --immediate-mode -n -i eth0 -w web.pcap 2> capture.log

$ cat capture.log
tcpdump: listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
18 packets captured
18 packets received by filter
0 packets dropped by kernel
```

`tcpdump` runs in the background, its messages in `capture.log`, and stops on `pkill`'s `SIGTERM`, as on Ctrl-C, writing out what it has and its counts. **`--immediate-mode`**, as in *A troubleshooting method*, has the kernel hand over each packet as it comes. Without it, packets wait in the kernel in blocks, for up to a second, and a capture stopped soon after the last packet can end with `0 packets captured` and `18 packets received by filter`: they were matched and never read. **`wait $!`** waits for the last command started in the background, `tcpdump`, to end, so that the file is complete before you read it; a bare `wait` would wait for the servers too, which never end. The file:

```console runnable
$ ls -l web.pcap
-rw-r--r-- 1 tcpdump tcpdump 1789 Oct 31 02:12 web.pcap
```

It belongs to the user **`tcpdump`**, not to you, and not to root. `tcpdump` opens the capture device and this file as root, gives the file to the user `tcpdump`, and then becomes that user for the rest of its run, so that a bug in the code that reads packets from the network cannot act as root. **`-Z`** picks the user, **`-Z root`** keeps root. Anyone may read the file, and you may delete it, since the folder is yours. Reading needs no root at all:

```console runnable
$ tcpdump -n -r web.pcap
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.411936 ARP, Request who-has 10.148.1.1 tell 10.148.1.2, length 28
02:12:09.411947 ARP, Reply 10.148.1.1 is-at 02:00:00:00:48:01, length 28
02:12:09.411951 IP 10.148.1.2.46777 > 10.148.1.1.53: 34143+ A? app.lab.test. (30)
02:12:09.411963 IP 10.148.1.2.46777 > 10.148.1.1.53: 25950+ AAAA? app.lab.test. (30)
02:12:09.412208 IP 10.148.1.1.53 > 10.148.1.2.46777: 34143* 1/0/0 A 10.148.2.2 (46)
02:12:09.412250 IP 10.148.1.1.53 > 10.148.1.2.46777: 25950* 0/0/0 (30)
02:12:09.412412 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [S], seq 3457466266, win 64240, options [mss 1460,sackOK,TS val 3485243615 ecr 0,nop,wscale 7], length 0
02:12:09.412435 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [S.], seq 919940793, ack 3457466267, win 65160, options [mss 1460,sackOK,TS val 647974181 ecr 3485243615,nop,wscale 7], length 0
02:12:09.412442 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [.], ack 1, win 502, options [nop,nop,TS val 3485243615 ecr 647974181], length 0
02:12:09.412494 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [P.], seq 1:82, ack 1, win 502, options [nop,nop,TS val 3485243615 ecr 647974181], length 81: HTTP: GET / HTTP/1.1
02:12:09.412503 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [.], ack 82, win 509, options [nop,nop,TS val 647974181 ecr 3485243615], length 0
02:12:09.414794 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [P.], seq 1:186, ack 82, win 509, options [nop,nop,TS val 647974184 ecr 3485243615], length 185: HTTP: HTTP/1.0 200 OK
02:12:09.414812 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [.], ack 186, win 501, options [nop,nop,TS val 3485243618 ecr 647974184], length 0
02:12:09.414831 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [P.], seq 186:201, ack 82, win 509, options [nop,nop,TS val 647974184 ecr 3485243618], length 15: HTTP
02:12:09.414835 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [.], ack 201, win 501, options [nop,nop,TS val 3485243618 ecr 647974184], length 0
02:12:09.414862 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [F.], seq 201, ack 82, win 509, options [nop,nop,TS val 647974184 ecr 3485243618], length 0
02:12:09.414898 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [F.], seq 82, ack 202, win 501, options [nop,nop,TS val 3485243618 ecr 647974184], length 0
02:12:09.414916 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [.], ack 83, win 509, options [nop,nop,TS val 647974184 ecr 3485243618], length 0
```

The first line, on standard error, comes with every `-r`: the file and its link type and snapshot length.

## Reading the lines

The whole fetch is there, in the order it happened.

**ARP.** `cl` had forgotten `gw`'s MAC address, so it asks the link, by broadcast, *who has 10.148.1.1, tell 10.148.1.2*, and `gw` answers that it is at `02:00:00:00:48:01`. `length 28` is the size of the ARP message.

**DNS.** An address with a port is written `address.port`: `cl`'s address with a port it picked for the lookup, asking `10.148.1.1.53`, `gw`'s DNS server. A question reads:

- **the number** first, the query ID, picked at random, which the answer repeats;
- **`+`**, *recursion desired*: the client asks the server to find the answer for it;
- **`A?`**, the type of record asked for, then the name, ending in the root's `.`;
- **`(30)`**, the size of the DNS message, in bytes.

`curl` asked for `A` and `AAAA` at once, from the same port. The answers come back with the same IDs. **`*`** says the answer is *authoritative*: the server answers for the name itself, from its own data. **`1/0/0`** counts the records in the answer, authority and additional sections, and the answer follows: `A 10.148.2.2`. The `AAAA` question got **`0/0/0`**: the name exists and has no IPv6 address. A name that did not exist would show `NXDomain`.

**TCP.** Each segment's flags are in **`Flags [...]`**:

| Flag | Name | Meaning |
|---|---|---|
| `S` | SYN | opens a connection, and gives the first sequence number |
| `.` | ACK | the `ack` number is valid: everything before it arrived |
| `P` | PSH | data to pass to the program at once |
| `F` | FIN | the sender has no more to send |
| `R` | RST | the connection is refused or torn down |

`[S.]` is SYN and ACK together. The **handshake** is the first three: `cl` sends `[S]` with its random first sequence number; `srv` answers `[S.]` with its own, and an `ack` one more than `cl`'s; and `cl` sends `[.]`. **`win`** is how much each side can take before the other must wait, and **`options`** carry what *TCP in depth and traffic control* took apart: the MSS, SACK, timestamps and window scaling.

After the handshake, `tcpdump` prints sequence numbers relative to the first, to keep them short; **`-S`** prints them whole. **`seq 1:82`** is bytes 1 to 81 of what `cl` sends, `length 81`, the request, and `tcpdump` recognises `HTTP: GET / HTTP/1.1` in it. `srv` acknowledges it with **`ack 82`**, the next byte it expects, then sends 185 bytes of headers, `HTTP/1.0 200 OK`, and 15 of page. Then the close: one side sends **`[F.]`**, the other sends its own, and the first acknowledges it. Either may go first: an HTTP/1.0 server closes the connection once it has answered, and `curl` closes once it has the whole page. The first `[F.]` says which did.

With the ARP and DNS before it, that is the order every connection to a name takes: the neighbour, the name, the handshake, the request, the answer, the close. A capture of a failure stops at the step that fails.

## Capture filters

The filter after the options is in **pcap-filter** syntax. It chooses packets with words like these:

| Filter | Matches |
|---|---|
| `host 10.148.1.2` | packets from or to that address; `src host` and `dst host` for one direction |
| `net 10.148.2.0/24` | packets from or to that network |
| `port 53` | TCP or UDP packets from or to port 53; `src port`, `dst port`, `portrange 8000-8100` |
| `tcp`, `udp`, `icmp`, `arp` | that protocol |
| `ether host 02:00:00:00:48:02` | frames from or to that MAC address |

**`and`**, **`or`** and **`not`** join them, with parentheses to group. Count what some of them match in `web.pcap`, with **`--count`**, which prints only how many packets matched:

```console runnable
$ tcpdump -n -r web.pcap --count
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
18 packets

$ tcpdump -n -r web.pcap --count 'src host 10.148.1.2 and tcp'
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
6 packets

$ tcpdump -n -r web.pcap --count 'net 10.148.2.0/24'
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12 packets

$ tcpdump -n -r web.pcap --count 'udp or arp'
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
6 packets

$ tcpdump -n -r web.pcap --count 'not port 53'
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
14 packets
```

Eighteen in all; the TCP segments `cl` sent, its half of the handshake, its request, its ACKs and its FIN; twelve to or from `srv`'s network, the TCP connection; six of UDP or ARP, the four DNS packets and the two ARP; and fourteen not DNS. Put a filter in single quotes: the shell gives its own meaning to the parentheses, `&` and `!` that filters use.

Filters can also look inside a header: **`tcp[tcpflags]`** is the byte of TCP flags, and **`tcp-syn`**, **`tcp-ack`**, **`tcp-fin`**, **`tcp-rst`** and **`tcp-push`** are its bits. **`&`** keeps the bits named, **`|`** joins them, and the comparison says what must be left:

```console runnable
$ tcpdump -n -r web.pcap 'tcp[tcpflags] & (tcp-syn|tcp-fin) != 0'
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.412412 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [S], seq 3457466266, win 64240, options [mss 1460,sackOK,TS val 3485243615 ecr 0,nop,wscale 7], length 0
02:12:09.412435 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [S.], seq 919940793, ack 3457466267, win 65160, options [mss 1460,sackOK,TS val 647974181 ecr 3485243615,nop,wscale 7], length 0
02:12:09.414862 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [F.], seq 201, ack 82, win 509, options [nop,nop,TS val 647974184 ecr 3485243618], length 0
02:12:09.414898 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [F.], seq 82, ack 202, win 501, options [nop,nop,TS val 3485243618 ecr 647974184], length 0

$ tcpdump -n -r web.pcap 'tcp[tcpflags] == tcp-syn'
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.412412 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [S], seq 3457466266, win 64240, options [mss 1460,sackOK,TS val 3485243615 ecr 0,nop,wscale 7], length 0
```

The first keeps every segment with SYN or FIN set: the opening and the close of each connection, a quick list of who connected to what. The second keeps segments whose flags are SYN and nothing else: the first packet of each new connection. On a busy server, `'tcp[tcpflags] == tcp-syn'` counts connection attempts, and the same with **`tcp-rst`** finds the refused ones.

A filter that matches nothing is not an error, and one `tcpdump` cannot read stops it at once:

```console runnable
$ tcpdump -n -r web.pcap 'port 80'; echo "exit $?"
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
exit 0

$ tcpdump -n -r web.pcap 'prot 53'; echo "exit $?"
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
tcpdump: can't parse filter expression: syntax error
exit 1
```

On a live capture, the filter runs in the kernel, compiled to a small program for the Berkeley Packet Filter, **BPF**: a packet that does not match is never copied to `tcpdump`. That makes a filtered capture on a busy link cheap, where an unfiltered one may drop packets.

## More of each packet

**`-e`** adds the link-level header, here the Ethernet source and destination, the ethertype and the frame's length:

```console runnable
$ tcpdump -n -e -r web.pcap -c 2
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.411936 02:00:00:00:48:02 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 10.148.1.1 tell 10.148.1.2, length 28
02:12:09.411947 02:00:00:00:48:01 > 02:00:00:00:48:02, ethertype ARP (0x0806), length 42: Reply 10.148.1.1 is-at 02:00:00:00:48:01, length 28
```

The request goes to **`ff:ff:ff:ff:ff:ff`**, the broadcast address, and the reply straight back to `cl`. `-c` works on reading too: two packets, then stop. **`-v`** decodes more of each header; for IP, the type of service, the TTL, the ID, the fragment offset and flags, the protocol and the total length:

```console runnable
$ tcpdump -n -v -r web.pcap -c 3
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.411936 ARP, Ethernet (len 6), IPv4 (len 4), Request who-has 10.148.1.1 tell 10.148.1.2, length 28
02:12:09.411947 ARP, Ethernet (len 6), IPv4 (len 4), Reply 10.148.1.1 is-at 02:00:00:00:48:01, length 28
02:12:09.411951 IP (tos 0x0, ttl 64, id 48623, offset 0, flags [DF], proto UDP (17), length 58)
    10.148.1.2.46777 > 10.148.1.1.53: 34143+ A? app.lab.test. (30)
```

`length 58` is the whole IP packet: 20 bytes of IP header, 8 of UDP and the 30 of DNS. **`-vv`** goes further, and checks the checksums:

```console runnable
$ tcpdump -n -vv -r web.pcap port 53
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.411951 IP (tos 0x0, ttl 64, id 48623, offset 0, flags [DF], proto UDP (17), length 58)
    10.148.1.2.46777 > 10.148.1.1.53: [bad udp cksum 0x1762 -> 0xf49e!] 34143+ A? app.lab.test. (30)
02:12:09.411963 IP (tos 0x0, ttl 64, id 48624, offset 0, flags [DF], proto UDP (17), length 58)
    10.148.1.2.46777 > 10.148.1.1.53: [bad udp cksum 0x1762 -> 0x1485!] 25950+ AAAA? app.lab.test. (30)
02:12:09.412208 IP (tos 0x0, ttl 64, id 46916, offset 0, flags [DF], proto UDP (17), length 74)
    10.148.1.1.53 > 10.148.1.2.46777: [bad udp cksum 0x1772 -> 0xa318!] 34143* q: A? app.lab.test. 1/0/0 app.lab.test. A 10.148.2.2 (46)
02:12:09.412250 IP (tos 0x0, ttl 64, id 46917, offset 0, flags [DF], proto UDP (17), length 58)
    10.148.1.1.53 > 10.148.1.2.46777: [bad udp cksum 0x1762 -> 0x9004!] 25950* q: AAAA? app.lab.test. 0/0/0 (30)
```

Every checksum is *bad*, and every lookup worked. Linux leaves the checksum of a packet it sends for the network card to fill in, **checksum offload**, and a veth pair never fills it in: the kernel at the other end knows the packet never left the machine. A capture sees the packet before the card would. *Bad checksum* on packets the capturing machine sent, or on a veth, is that; on packets that came from outside, through a real card, it is worth a look. `-vv` also prints the DNS question again in each answer, after **`q:`**.

**`-X`** prints each packet's bytes, in hexadecimal and as text, from the IP header on:

```console runnable
$ tcpdump -n -X -r web.pcap -c 1 port 53
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.411951 IP 10.148.1.2.46777 > 10.148.1.1.53: 34143+ A? app.lab.test. (30)
	0x0000:  4500 003a bdef 4000 4011 6599 0a94 0102  E..:..@.@.e.....
	0x0010:  0a94 0101 b6b9 0035 0026 1762 855f 0100  .......5.&.b._..
	0x0020:  0001 0000 0000 0000 0361 7070 036c 6162  .........app.lab
	0x0030:  0474 6573 7400 0001 0001                 .test.....
```

The first byte, **`45`**, is IP version 4 and a header of five 32-bit words, 20 bytes; `003a` is the length, 58; `40 11` is the TTL, 64, and the protocol, 17, UDP; then `0a94 0102` and `0a94 0101`, the addresses, `10.148.1.2` and `10.148.1.1`. The UDP header follows: `cl`'s port, then `0035`, 53, the length, `0026`, 38 bytes, and the checksum. The DNS message starts with the ID, then `0100`, the flags, with *recursion desired* set, and `0001`, one question; the name is stored as labels, each with its length first: `03` `app`, `03` `lab`, `04` `test`, then `00`, the end. The last four bytes are the type, `0001`, A, and the class, `0001`, Internet.

**`-A`** prints the bytes as text alone, which is what you want for a plain-text protocol like HTTP:

```console runnable
$ tcpdump -n -A -r web.pcap 'tcp port 8080 and tcp[tcpflags] & tcp-push != 0'
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.412494 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [P.], seq 3457466267:3457466348, ack 919940794, win 502, options [nop,nop,TS val 3485243615 ecr 647974181], length 81: HTTP: GET / HTTP/1.1
E....p@.@.M.
...
...........6..............
....&.M%GET / HTTP/1.1
Host: app.lab.test:8080
User-Agent: curl/8.18.0
Accept: */*


02:12:09.414794 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [P.], seq 1:186, ack 81, win 509, options [nop,nop,TS val 647974184 ecr 3485243615], length 185: HTTP: HTTP/1.0 200 OK
E...&.@.?...
...
.......6..................
&.M(....HTTP/1.0 200 OK
Server: SimpleHTTP/0.6 Python/3.14.4
Date: Sat, 31 Oct 2026 02:12:09 GMT
Content-type: text/html
Content-Length: 15
Last-Modified: Sat, 31 Oct 2026 02:12:01 GMT


02:12:09.414831 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [P.], seq 186:201, ack 81, win 509, options [nop,nop,TS val 647974184 ecr 3485243618], length 15: HTTP
E..C&.@.?...
...
.......6./s.........a.....
&.M(....hello from srv

```

The request and the response are readable; the lines of dots and letters before each are the IP and TCP headers, printed as text. The filter kept the segments with PSH set, the ones that carry data. Because it hid the SYNs, the first segment shown prints its numbers whole, and every later one, both ways, is relative to it: `tcpdump` counts from the first segment it shows of each connection. That is why `srv`'s answer says `ack 81` here and `ack 82` in the whole capture: here the count starts at the request's first byte, there at the SYN. A capture of HTTPS shows only the TLS handshake readable this way; the rest is encrypted.

## Time and numbers

**`-tttt`** prints the date with the time, which matters when you match a capture against logs; **`-ttt`** prints the time since the previous packet, which shows where a conversation waited:

```console runnable
$ tcpdump -n -tttt -r web.pcap -c 2
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
2026-10-31 02:12:09.411936 ARP, Request who-has 10.148.1.1 tell 10.148.1.2, length 28
2026-10-31 02:12:09.411947 ARP, Reply 10.148.1.1 is-at 02:00:00:00:48:01, length 28

$ tcpdump -n -ttt -r web.pcap 'tcp port 8080' 2> /dev/null | head -6
 00:00:00.000000 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [S], seq 3457466266, win 64240, options [mss 1460,sackOK,TS val 3485243615 ecr 0,nop,wscale 7], length 0
 00:00:00.000023 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [S.], seq 919940793, ack 3457466267, win 65160, options [mss 1460,sackOK,TS val 647974181 ecr 3485243615,nop,wscale 7], length 0
 00:00:00.000007 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [.], ack 1, win 502, options [nop,nop,TS val 3485243615 ecr 647974181], length 0
 00:00:00.000052 IP 10.148.1.2.52150 > 10.148.2.2.8080: Flags [P.], seq 1:82, ack 1, win 502, options [nop,nop,TS val 3485243615 ecr 647974181], length 81: HTTP: GET / HTTP/1.1
 00:00:00.000009 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [.], ack 82, win 509, options [nop,nop,TS val 647974181 ecr 3485243615], length 0
 00:00:00.002291 IP 10.148.2.2.8080 > 10.148.1.2.52150: Flags [P.], seq 1:186, ack 82, win 509, options [nop,nop,TS val 647974184 ecr 3485243615], length 185: HTTP: HTTP/1.0 200 OK
```

The handshake took microseconds, and `srv` took milliseconds to answer the request: time spent in the program, not on the network. The same reading on a slow service says whether the wait is in the handshake, the path, or the server. **`-#`** numbers the packets, so that you can talk about *packet 3* of a file:

```console runnable
$ tcpdump -n -# -r web.pcap -c 3
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
    1  02:12:09.411936 ARP, Request who-has 10.148.1.1 tell 10.148.1.2, length 28
    2  02:12:09.411947 ARP, Reply 10.148.1.1 is-at 02:00:00:00:48:01, length 28
    3  02:12:09.411951 IP 10.148.1.2.46777 > 10.148.1.1.53: 34143+ A? app.lab.test. (30)
```

## Keeping captures small

A capture of a busy link grows by megabytes a second. Three ways to keep it small: a filter, a count with `-c`, and a **snapshot length**, **`-s`**, which keeps only the first bytes of each packet. Headers are often all you need, and a short snapshot keeps passwords and page contents out of the file:

```console runnable
$ sudo ip netns exec gw tcpdump --immediate-mode -n -i eth0 -s 96 -w short.pcap tcp 2> /dev/null &
[3] 316138

$ sleep 1; sudo ip netns exec cl curl -s -o /dev/null http://10.148.2.2:8080/

$ sudo pkill -x tcpdump; wait $!
[3]+  Done                       sudo ip netns exec gw tcpdump --immediate-mode -n -i eth0 -s 96 -w short.pcap tcp 2> /dev/null

$ tcpdump -n -A -r short.pcap -c 1 'tcp[tcpflags] & tcp-push != 0'
reading from file short.pcap, link-type EN10MB (Ethernet), snapshot length 96
02:12:13.633335 IP 10.148.1.2.52162 > 10.148.2.2.8080: Flags [P.], seq 4199844735:4199844814, ack 3733572781, win 502, options [nop,nop,TS val 3485247836 ecr 647978402], length 79: HTTP: GET / HTTP/1.1
E.....@.@.G.
...
........T.................
...\&.].GET / HTTP/1.1
Host: 10.148.2
```

The file says `snapshot length 96`. Each packet kept 96 bytes: 14 of Ethernet, 20 of IP, 32 of TCP with its timestamps, and the first 30 of the request. `tcpdump` still knows each packet's full length, `length 79`, from the headers.

For a capture that runs for hours, **`-C`** starts a new file when the current one passes a size, in millions of bytes, and **`-W`** keeps that many files, overwriting the oldest: a ring that always holds the last few megabytes. Try it on the 3 MB file:

```console runnable
$ sudo ip netns exec gw tcpdump -n -i eth0 -C 1 -W 2 -w ring.pcap tcp
tcpdump: ring.pcap0: Permission denied
```

With `-C`, `tcpdump` becomes the user `tcpdump` before it opens even the first file, as its manual says, and that user may not write in your folder. Give the files to yourself instead, with **`-Z`** and your user name:

```console runnable
$ sudo ip netns exec gw tcpdump --immediate-mode -Z $USER -n -i eth0 -C 1 -W 2 -w ring.pcap tcp 2> capture.log &
[3] 316206

$ sleep 1; sudo ip netns exec cl curl -s -o /dev/null http://10.148.2.2:8080/big.bin

$ sudo pkill -x tcpdump; wait $!
[3]+  Done                       sudo ip netns exec gw tcpdump --immediate-mode -Z $USER -n -i eth0 -C 1 -W 2 -w ring.pcap tcp 2> capture.log

$ cat capture.log
tcpdump: listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
123 packets captured
143 packets received by filter
20 packets dropped by kernel

$ ls -l ring.pcap*
-rw-r--r-- 1 learner learner  783994 Oct 31 02:12 ring.pcap0
-rw-r--r-- 1 learner learner 1051880 Oct 31 02:12 ring.pcap1

$ tcpdump -n -r ring.pcap0 --count; tcpdump -n -r ring.pcap1 --count
reading from file ring.pcap0, link-type EN10MB (Ethernet), snapshot length 262144
25 packets
reading from file ring.pcap1, link-type EN10MB (Ethernet), snapshot length 262144
40 packets
```

With `-W 2`, the files are `ring.pcap0` and `ring.pcap1`, used in turn. More than 3 MB crossed, and the two files hold under 2 MB: the oldest packets were overwritten. *Captured* counts every packet written, overwritten or not. *Dropped by kernel* may not be `0` here: 3 MB cross the link in a moment, faster than `tcpdump` writes them out, and the kernel's buffer fills. **`-B`** gives it a bigger buffer, in KiB. Each file grows a little past the limit, because `tcpdump` checks the size before each packet. The files are yours now. The packets are large: an MSS of 1460 bytes, and veth hands over many segments joined into one, so a megabyte is only a few dozen packets here.

## Cutting a capture down

`-r` with `-w` reads one file and writes another, keeping only what matches the filter, without root:

```console runnable
$ tcpdump -r web.pcap -w dns.pcap port 53
reading from file web.pcap, link-type EN10MB (Ethernet), snapshot length 262144

$ tcpdump -n -r dns.pcap
reading from file dns.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:12:09.411951 IP 10.148.1.2.46777 > 10.148.1.1.53: 34143+ A? app.lab.test. (30)
02:12:09.411963 IP 10.148.1.2.46777 > 10.148.1.1.53: 25950+ AAAA? app.lab.test. (30)
02:12:09.412208 IP 10.148.1.1.53 > 10.148.1.2.46777: 34143* 1/0/0 A 10.148.2.2 (46)
02:12:09.412250 IP 10.148.1.1.53 > 10.148.1.2.46777: 25950* 0/0/0 (30)
```

That is how to hand someone the part of a capture they need, and nothing else that crossed the link.

To filter a live capture's output further, pipe it, to `grep` say. Then `tcpdump` buffers twice: the kernel holds packets in blocks, since output to a pipe is not a terminal, and `tcpdump`'s own output waits for a full buffer before `grep` sees any of it. `--immediate-mode` takes the first away, and **`-l`**, line-buffered, the second:

```console runnable
$ (sleep 1; sudo ip netns exec cl ping -c 2 10.148.2.2 > /dev/null) & sudo ip netns exec gw tcpdump --immediate-mode -l -n -i eth0 -c 4 icmp 2> /dev/null | grep reply
[3] 316302
02:12:17.430229 IP 10.148.2.2 > 10.148.1.2: ICMP echo reply, id 54170, seq 1, length 64
02:12:18.476233 IP 10.148.2.2 > 10.148.1.2: ICMP echo reply, id 54170, seq 2, length 64
[3]+  Done                       ( sleep 1; sudo ip netns exec cl ping -c 2 10.148.2.2 > /dev/null )
```

A file being written has the same delay: until `tcpdump` stops, `-r` on it may find nothing, not even the file's header. **`-U`** writes each packet to the file as it comes.

## Cleaning up

```console runnable
$ sudo pkill -f '^python3 (-m http.server|dns.py)'; wait
[2]+  Terminated                 sudo ip netns exec gw python3 dns.py 10.148.1.1 app.lab.test=10.148.2.2 > dns.log 2>&1
[1]+  Terminated                 sudo ip netns exec srv python3 -m http.server 8080 --bind 10.148.2.2 --directory www > web.log 2>&1

$ sudo ip -all netns delete
```

## Mistakes

- **Leaving a filter unquoted.** `tcpdump -n tcp[tcpflags] & tcp-syn != 0` runs `tcpdump -n tcp[tcpflags]` in the background, because the shell reads `&` as its own. Quote the whole filter.
- **Reading `bad cksum` as damage.** Packets the capturing machine sends, and anything on a veth, carry checksums the card fills in later, or never. Only a bad checksum on a packet from outside means something.
- **Stopping a capture before the kernel hands it over.** Without `--immediate-mode`, a capture stopped soon after the last packet loses up to a second of them: *received by filter* is more than *captured*. Use `--immediate-mode`, or `-c`.
- **Reading a file while it is written.** Its packets wait in `tcpdump`'s buffer until it stops; use `-U` to write each at once.
- **Writing captures to `/tmp`.** The file belongs to the user `tcpdump`, and in `/tmp`, which lets only a file's owner delete it, you cannot remove it without `sudo`. With `-C`, or **`-G`**, which starts a new file every so many seconds, even your own folder fails with *Permission denied*; give `-Z $USER`.
- **Reading an `-i any` capture somewhere else.** The file stores interface numbers, and `tcpdump` turns them into names on the machine that reads it: it warns `interface names might be incorrect`, and prints `?` for numbers it does not know.
- **Capturing on the wrong side of a router.** A router's two interfaces see different packets; the one where a packet stops appearing is the clue. Capture on both, or on `any`.

## Check yourself

```quiz
id: pc-received
question: "A capture written with `-w` and stopped with `kill` ends with `0 packets captured`, `16 packets received by filter`, `0 packets dropped by kernel`. What happened?"
options:
  - "The filter matched nothing"
  - "The kernel's buffer filled, and the packets were lost"
  - text: "The kernel kept 16 matching packets in its buffer, and `tcpdump` was stopped before they were handed over"
    correct: true
  - "The file could not be written"
explain: "*Received by filter* counts what the kernel matched and kept; *captured*, what `tcpdump` read. Without `--immediate-mode`, packets wait in blocks, for up to a second, before `tcpdump` gets them. *Dropped by kernel* would count a full buffer."
```

```quiz
id: pc-syn-ack
question: "In a capture of a client connecting to a server, which line is the server's half of the handshake?"
options:
  - "`Flags [S], seq 3432790066, win 64240`"
  - text: "`Flags [S.], seq 2505900338, ack 3432790067, win 65160`"
    correct: true
  - "`Flags [.], ack 1, win 502`"
  - "`Flags [P.], seq 1:82, ack 1, win 502`"
explain: "`[S.]` is SYN and ACK: the server gives its own first sequence number and acknowledges the client's, one more than the client's `seq`. `[S]` is the client's opening, and `[.]` its acknowledgement."
```

```quiz
id: pc-nodata
question: "A DNS answer reads `3533* 0/0/0 (30)`, to the question `3533+ AAAA? app.lab.test. (30)`. What does it say?"
options:
  - "The server did not answer the question"
  - "The name `app.lab.test` does not exist"
  - "The server is not allowed to answer for the name"
  - text: "The name exists, and has no AAAA record: the server is authoritative, and its answer section is empty"
    correct: true
explain: "`*` marks an authoritative answer, and `0/0/0` counts the records in the answer, authority and additional sections. A name that did not exist would show `NXDomain`."
```

```quiz
id: pc-cksum
question: "`tcpdump -vv` on a server shows `[bad tcp cksum ...]` on every segment the server sends, and the connections work. Why?"
options:
  - text: "The network card fills in the checksums after `tcpdump` sees the packets: checksum offload"
    correct: true
  - "The packets are damaged on the way, and TCP sends them again"
  - "`tcpdump` computes checksums wrong for TCP"
  - "The snapshot length is too short to check them"
explain: "Linux leaves the checksums of outgoing packets to the card, and the capture is taken before the card. On packets arriving from outside, a bad checksum is worth a look."
```

```quiz
id: pc-ring
question: "`sudo tcpdump -i eth0 -w ~/caps/web.pcap` works, but `sudo tcpdump -i eth0 -C 10 -W 5 -w ~/caps/web.pcap` fails with `Permission denied`. Why?"
options:
  - "`-C` needs a size with a unit, such as `10M`"
  - "`-W` cannot be used without `-G`"
  - text: "With `-C`, `tcpdump` becomes the user `tcpdump` before it opens the first file, and that user cannot write in `~/caps`"
    correct: true
  - "`~` is not expanded under `sudo`"
explain: "Without `-C`, `tcpdump` opens the file as root and then gives it to the user `tcpdump`. With `-C` or `-G`, every file is opened after the change. `-Z $USER` makes the files yours."
```

```quiz
id: pc-any
question: "On a router, `tcpdump -n -i any icmp` shows `eth0 In IP 10.0.1.5 > 10.0.2.9: ICMP echo request`, and no other line for it. What does it tell you?"
options:
  - "The router forwarded the request, and `10.0.2.9` did not answer"
  - text: "The request reached the router and never left it: the router dropped it, or has nowhere to send it"
    correct: true
  - "The host `10.0.2.9` is down"
  - "`-i any` misses outgoing packets"
explain: "A forwarded packet shows twice on `any`, `In` on one interface and `Out` on another. Missing the `Out`, look at the router's routes and firewall."
```

```command
id: pc-port-cmd
question: "Capture 20 packets of TCP port 443 on `eth1`, printing addresses and ports as numbers."
accept:
  - "tcpdump -n -i eth1 -c 20 tcp port 443"
  - "sudo tcpdump -n -i eth1 -c 20 'tcp port 443'"
  - "tcpdump -i eth1 -n -c 20 port 443"
pattern: '^(sudo )?tcpdump (?=(?:.* )?-n )(?=(?:.* )?-i ?eth1 )(?=(?:.* )?-c ?20 )(?:(?:-n|-i ?eth1|-c ?20) ){3}(?:''(?:tcp )?port 443''|(?:tcp )?port 443)$'
explain: "`-i` picks the interface, `-c 20` stops after twenty, `-n` prints numbers, and the filter, `tcp port 443` or `port 443`, comes last."
```

```command
id: pc-read-dns-cmd
question: "Read `web.pcap` and print only its DNS packets, port 53, as numbers."
accept:
  - "tcpdump -n -r web.pcap port 53"
  - "tcpdump -r web.pcap -n 'port 53'"
  - "tcpdump -n -r web.pcap udp port 53"
pattern: '^tcpdump (?=(?:.* )?-n )(?=(?:.* )?-r ?web\.pcap )(?:(?:-n|-r ?web\.pcap) ){2}(?:''(?:udp |tcp )?port 53''|(?:udp |tcp )?port 53)$'
explain: "`-r` reads the file instead of an interface, and needs no root; the filter works on files as on live captures."
```

```command
id: pc-syn-cmd
question: "Read `web.pcap` and print, as numbers, only TCP segments whose flags are SYN alone: the first packet of each connection."
accept:
  - "tcpdump -n -r web.pcap 'tcp[tcpflags] == tcp-syn'"
  - "tcpdump -r web.pcap -n 'tcp[tcpflags] = tcp-syn'"
pattern: '^tcpdump (?=(?:.* )?-n )(?=(?:.* )?-r ?web\.pcap )(?:(?:-n|-r ?web\.pcap) ){2}(?:''tcp\[(?:tcpflags|13)\] ?==? ?(?:tcp-syn|2)''|"tcp\[(?:tcpflags|13)\] ?==? ?(?:tcp-syn|2)")$'
explain: "`tcp[tcpflags]` is the byte of flags; comparing it with `tcp-syn` keeps segments with SYN and nothing else. Quote it: the shell would take the brackets for a file pattern."
```

```command
id: pc-ring-cmd
question: "Capture on `eth0` into a ring of 5 files of 100 million bytes each, named from `ring.pcap`, owned by the user `learner`."
accept:
  - "sudo tcpdump -i eth0 -C 100 -W 5 -Z learner -w ring.pcap"
  - "sudo tcpdump -Z learner -i eth0 -W 5 -C 100 -w ring.pcap"
  - "sudo tcpdump -n -w ring.pcap -Z learner -W 5 -C 100 -i eth0"
pattern: '^sudo tcpdump (?=(?:.* )?-i ?eth0(?: |$))(?=(?:.* )?-C ?100(?: |$))(?=(?:.* )?-W ?5(?: |$))(?=(?:.* )?-Z ?learner(?: |$))(?=(?:.* )?-w ?ring\.pcap(?: |$))(?:(?:-n|-i ?eth0|-C ?100|-W ?5|-Z ?learner|-w ?ring\.pcap)(?: |$)){5,6}$'
explain: "`-C 100` starts a new file after 100 million bytes, `-W 5` keeps five and overwrites the oldest, and `-Z learner` opens the files as `learner`, who can write in their own folder."
```

## Practice

```task
id: pc-save-dns
title: Only the lookups
goal: |
  `cl` pings `ns`, `10.149.1.1`, five times a second, and `ns` answers DNS questions. In `~/lab/network-troubleshooting/tasks/save-dns`, `cl.sh` runs a command in `cl` with that folder's `resolv.conf`. Write a capture to `dns.pcap` in that folder that holds `cl` looking up `shop.lab.test`, the question and the answer, and no packet that is not DNS.
setup: |
  for n in cl ns; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in cl ns; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n cl link add eth0 type veth peer name eth0 netns ns
  sudo ip -n cl addr add 10.149.1.2/24 dev eth0; sudo ip -n ns addr add 10.149.1.1/24 dev eth0
  sudo ip -n cl link set eth0 up; sudo ip -n ns link set eth0 up
  D=/home/learner/lab/network-troubleshooting/tasks/save-dns; mkdir -p $D; cd $D || exit 1; rm -f dns.pcap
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
  printf 'nameserver 10.149.1.1\noptions timeout:1 attempts:1\n' > resolv.conf; printf '127.0.0.1 localhost\n' > hosts
  cat > cl.sh <<'EOF'
  cd "$(dirname "$0")" || exit 1
  exec sudo ip netns exec cl sh -c 'mount --bind resolv.conf /etc/resolv.conf; mount --bind hosts /etc/hosts; exec "$@"' sh "$@"
  EOF
  sudo setsid -f ip netns exec ns python3 dns.py 10.149.1.1 shop.lab.test=10.149.2.2 < /dev/null > /dev/null 2>&1
  sudo setsid -f ip netns exec cl ping -q -i 0.2 10.149.1.1 < /dev/null > /dev/null 2>&1
hints:
  - 'Capture in `cl` or `ns`, on `eth0`, in the background, with `-w dns.pcap` and a filter that keeps DNS alone. Look the name up with `sh cl.sh getent hosts shop.lab.test` while it runs.'
  - 'Stop `tcpdump` with `sudo pkill -x tcpdump`, and `wait $!` for it, so that it writes out what it has. `--immediate-mode` makes sure nothing is left in the kernel.'
  - '`sudo ip netns exec cl tcpdump --immediate-mode -n -i eth0 -w dns.pcap port 53 &`, then `sleep 1; sh cl.sh getent hosts shop.lab.test`, then `sudo pkill -x tcpdump; wait $!`.'
checks:
  - name: dns.pcap holds the lookup and nothing else
    run: |
      f=/home/learner/lab/network-troubleshooting/tasks/save-dns/dns.pcap
      q=$(tcpdump -n -r $f 'udp dst port 53' 2>/dev/null | grep -c 'A? shop\.lab\.test\.')
      a=$(tcpdump -n -r $f 'udp src port 53' 2>/dev/null | grep -c ' A 10\.149\.2\.2 ')
      o=$(tcpdump -n -r $f 'not port 53' 2>/dev/null | wc -l)
      [ "$q" -gt 0 ] && q=yes || q=no; [ "$a" -gt 0 ] && a=yes || a=no
      echo "question: $q, answer: $a, other packets: $o"
    expect: "question: yes, answer: yes, other packets: 0"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/save-dns
  sudo ip netns exec cl tcpdump --immediate-mode -n -i eth0 -w dns.pcap port 53 2> /dev/null &
  sleep 1; sh cl.sh getent hosts shop.lab.test
  sudo pkill -x tcpdump; wait $!
```

```task
id: pc-wrong-way
title: The answers go the other way
goal: |
  `cl` cannot fetch `http://10.151.2.2:8080/` from `srv`, through the router `gw`, and `srv`'s web server is running. `srv` has a second link, to `bk`, its backup network, and its default route goes that way, which must stay as it is. Find out with a capture where `srv`'s answers go, and fix `srv`'s routing so that `cl` gets the page.
setup: |
  for n in cl gw srv bk; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in cl gw srv bk; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=0; sudo ip -n $n link set lo up; done
  sudo ip -n cl link add eth0 type veth peer name eth0 netns gw
  sudo ip -n gw link add eth1 type veth peer name eth0 netns srv
  sudo ip -n srv link add eth1 type veth peer name eth0 netns bk
  sudo ip -n cl addr add 10.151.1.2/24 dev eth0; sudo ip -n gw addr add 10.151.1.1/24 dev eth0; sudo ip -n gw addr add 10.151.2.1/24 dev eth1
  sudo ip -n srv addr add 10.151.2.2/24 dev eth0; sudo ip -n srv addr add 10.151.3.2/24 dev eth1; sudo ip -n bk addr add 10.151.3.1/24 dev eth0
  for l in cl:eth0 gw:eth0 gw:eth1 srv:eth0 srv:eth1 bk:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n cl route add default via 10.151.1.1; sudo ip -n srv route add default via 10.151.3.1
  sudo ip netns exec gw sysctl -q -w net.ipv4.ip_forward=1; sudo ip netns exec bk sysctl -q -w net.ipv4.ip_forward=0
  D=/home/learner/lab/network-troubleshooting/tasks/wrong-way; mkdir -p $D; echo 'hello from srv' > $D/index.html
  sudo setsid -f ip netns exec srv python3 -m http.server 8080 --bind 10.151.2.2 --directory $D < /dev/null > /dev/null 2>&1
hints:
  - 'Capture on every interface of `srv` while `cl` tries: `sudo ip netns exec srv tcpdump -n -p -i any -c 4 tcp port 8080` in one command, `sudo ip netns exec cl curl -s -m 3 http://10.151.2.2:8080/` in the background or another terminal. Which interface does the `[S.]` leave by?'
  - '`sudo ip -n srv route get 10.151.1.2` says how `srv` sends to `cl`. It needs a route for `cl`''s network through `gw`, `10.151.2.1`, which wins over the default because it is longer.'
  - '`sudo ip -n srv route add 10.151.1.0/24 via 10.151.2.1`.'
checks:
  - name: cl gets the page, and srv's default route still goes to bk
    run: |
      i=0; until sudo ip netns exec srv ss -Htln 'sport = :8080' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo ip netns exec cl curl -s -m 3 http://10.151.2.2:8080/ || echo "no answer"
      sudo ip -n srv route show default
    expect: |
      hello from srv
      default via 10.151.3.1 dev eth1
solution: |
  sudo ip -n srv route add 10.151.1.0/24 via 10.151.2.1
```

```task
id: pc-unexpected
title: Answers nobody takes
goal: |
  In `~/lab/network-troubleshooting/tasks/unexpected`, `cl.sh` runs a command in `cl`, which asks the DNS server at `10.152.1.53`, on `ns`. Every lookup times out, yet `dns.log` there shows the server getting every question. Find out from a capture why, and fix it, without touching `hosts`, so that `sh cl.sh getent hosts shop.lab.test` works.
setup: |
  for n in cl ns; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in cl ns; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n cl link add eth0 type veth peer name eth0 netns ns
  sudo ip -n cl addr add 10.152.1.2/24 dev eth0; sudo ip -n ns addr add 10.152.1.1/24 dev eth0; sudo ip -n ns addr add 10.152.1.53/24 dev eth0
  sudo ip -n cl link set eth0 up; sudo ip -n ns link set eth0 up
  D=/home/learner/lab/network-troubleshooting/tasks/unexpected; mkdir -p $D; cd $D || exit 1
  cat > dns.py <<'EOF'
  # dns.py ADDRESS NAME=IP...: answers A questions for the names it is given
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
  printf 'nameserver 10.152.1.53\noptions timeout:1 attempts:1\n' > resolv.conf; printf '127.0.0.1 localhost\n' > hosts
  cat > cl.sh <<'EOF'
  cd "$(dirname "$0")" || exit 1
  exec sudo ip netns exec cl sh -c 'mount --bind resolv.conf /etc/resolv.conf; mount --bind hosts /etc/hosts; exec "$@"' sh "$@"
  EOF
  rm -f dns.log; : > dns.log
  sudo setsid -f sh -c 'exec ip netns exec ns python3 dns.py 0.0.0.0 shop.lab.test=10.152.2.2 api.lab.test=10.152.2.3 > dns.log 2>&1' < /dev/null > /dev/null 2>&1
hints:
  - 'Capture on `ns` while `cl` asks: `sudo ip netns exec ns tcpdump -n -i eth0 -c 4 port 53` in one command, `sh cl.sh getent hosts shop.lab.test` in the background or another terminal. Compare the address each question goes to with the one each answer comes from.'
  - 'A resolver takes an answer only from the address it asked. The server''s socket listens on `0.0.0.0`, every address, and answers from the one the kernel picks: `sudo ip -n ns addr show eth0`.'
  - 'Either ask the address that answers, `nameserver 10.152.1.1` in `resolv.conf`, or stop the server, `sudo ip netns pids ns | xargs -r sudo kill`, and start it again bound to the address it is asked at: `sudo ip netns exec ns python3 dns.py 10.152.1.53 shop.lab.test=10.152.2.2 api.lab.test=10.152.2.3 > dns.log 2>&1 &`.'
checks:
  - name: cl looks names up, and hosts is untouched
    run: |
      i=0; until sudo ip netns exec ns ss -Hlun 'sport = :53' | grep -q .; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      cd /home/learner/lab/network-troubleshooting/tasks/unexpected || exit 1
      sh cl.sh getent hosts shop.lab.test api.lab.test | awk '{print $1, $2}'
      grep -q 'lab\.test' hosts && echo "hosts: changed" || echo "hosts: untouched"
    expect: |
      10.152.2.2 shop.lab.test
      10.152.2.3 api.lab.test
      hosts: untouched
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/unexpected
  printf 'nameserver 10.152.1.1\noptions timeout:1 attempts:1\n' > resolv.conf
```
