---
id: layers-and-encapsulation
title: "Layers and encapsulation"
summary: "Build two hosts joined by a cable out of network namespaces and a veth pair, capture what crosses it with tcpdump, and see each protocol wrapped in the one below: HTTP in TCP, TCP, UDP and ICMP in IP, IP and ARP in Ethernet. Then tell from each header which protocol comes next."
minutes: 45
objectives:
  - Place Ethernet, ARP, IPv4, IPv6, ICMP, TCP, UDP and HTTP in the four layers of the Internet model, and match them to the OSI model's seven
  - Build two hosts joined by a cable with `ip netns` and a veth pair, and capture their traffic with `tcpdump -w`
  - Read a capture with `tcpdump -r`, its Ethernet headers with `-e` and its bytes with `-XX`, and name the header each byte belongs to
  - Tell from a header which protocol comes next, by its EtherType, its IP protocol number from `/etc/protocols`, or its port
  - Say what TCP, UDP and ICMP each give a program, and what they leave out
sources:
  - title: "RFC 1122: Requirements for Internet Hosts, Communication Layers"
    url: https://www.rfc-editor.org/rfc/rfc1122
  - title: "ip-netns(8)"
    url: https://man7.org/linux/man-pages/man8/ip-netns.8.html
  - title: "veth(4)"
    url: https://man7.org/linux/man-pages/man4/veth.4.html
  - title: "tcpdump(1)"
    url: https://www.tcpdump.org/manpages/tcpdump.1.html
  - title: "pcap-filter(7)"
    url: https://www.tcpdump.org/manpages/pcap-filter.7.html
  - title: "tshark(1)"
    url: https://www.wireshark.org/docs/man-pages/tshark.html
  - title: "protocols(5)"
    url: https://man7.org/linux/man-pages/man5/protocols.5.html
  - title: "IEEE 802 numbers: EtherTypes"
    url: https://www.iana.org/assignments/ieee-802-numbers/ieee-802-numbers.xhtml
resources:
  - title: "Beej's Guide to Network Programming"
    url: https://beej.us/guide/bgnet/
    kind: book
    note: "The same layers from a program's side: sockets, addresses and ports, with small C examples."
---

## Four layers

Fetching a web page from another computer takes several jobs at once. Something has to say which page, and in what form it comes back. Something has to deliver those words to the right program on the other host, all of them, in order. Something has to find a way to that host, through as many networks as lie between. And something has to put the bits on one cable, or one radio channel, to the next machine along. Each job has its own protocol, and each protocol uses the one below it, so they are drawn as a stack of **layers**. RFC 1122, the Internet's own description of itself, has four:

| Layer | Its job | Protocols in this module | OSI layer |
| --- | --- | --- | --- |
| Application | what two programs say to each other | HTTP, DNS, SSH | 7 |
| Transport | from a program on one host to a program on another, by port | TCP, UDP | 4 |
| Internet | from one host to another, across networks, by IP address | IPv4, IPv6, ICMP | 3 |
| Link | from one interface to the next on the same network, by MAC address | Ethernet, ARP | 2 |

The last column is the other model you will meet, the **OSI model**, which has seven layers: 1 physical, 2 data link, 3 network, 4 transport, 5 session, 6 presentation and 7 application. The Internet was never built to it, but its numbers are how network people talk: a *layer 2* switch forwards by MAC address, a *layer 3* router by IP address, and a *layer 7* load balancer reads the HTTP. OSI's layers 5 and 6 are folded into the application on the Internet, and its layer 1, the cable and the signal on it, is under Ethernet.

Two protocols sit between the lines. **ICMP**, the Internet's error and test messages, belongs to the Internet layer but travels inside IP, as if it were a transport. **ARP**, which finds the MAC address that goes with an IP address, is carried by Ethernet and serves IP. Both have lessons further on.

## Each layer wraps the one above

A layer does its job by putting a **header** in front of what the layer above hands it: the fields it needs, such as the addresses or the ports, and the rest untouched, as its **payload**. That is **encapsulation**. An HTTP request becomes a TCP **segment** when TCP puts its header on it, an IP **packet** when IP puts its own on that, and an Ethernet **frame** when Ethernet puts its own on the packet. The host at the other end takes them off in the reverse order, each layer reading its own header and handing the payload up:

```figure layers-and-packets
The four layers of TCP/IP on the left, top to bottom, and on the right the one HTTP request that client sends server, as each layer wraps it. Application: HTTP, DNS and SSH, what programs say to each other, OSI layer 7; the request is GET / HTTP/1.1, Host: 10.0.0.2, User-Agent: curl/8.18.0 and Accept: */*, 72 bytes. Transport: TCP and UDP, which program, by port, and with TCP every byte in order, OSI layer 4; TCP puts a 32-byte header in front, with the ports 33810 to 80, the sequence and acknowledgement numbers and the flags. Internet: IP and ICMP, which machine, by address, across networks, OSI layer 3; IPv4 puts a 20-byte header in front of that, from 10.0.0.1 to 10.0.0.2, protocol 6. Link: Ethernet and Wi-Fi, the next machine on this wire, by MAC address, OSI layers 2 and 1; Ethernet puts a 14-byte header in front of it all, to 02:00:00:00:00:02 from 02:00:00:00:00:01, type 0x0800, and the frame is 14 + 20 + 32 + 72 = 138 bytes. Each header names what it carries: EtherType 0x0800 is IPv4, protocol 6 is TCP, port 80 is HTTP. The sender wraps from the top down, and the receiver unwraps from the bottom up.
```

You can see all of it on a real wire, between two hosts of your own.

## Two hosts and a cable

A **network namespace** is a network stack of its own, as *Namespaces* showed: its own interfaces, addresses, routes and ports. Two of them are two hosts, as far as networking can tell. **`ip netns add`** makes each and keeps it under `/run/netns`:

```console runnable
$ mkdir -p ~/lab/how-networks-work/layers-and-encapsulation; cd ~/lab/how-networks-work/layers-and-encapsulation

$ sudo ip netns add client; sudo ip netns add server; ip netns list
server
client
```

The cable is a **veth pair**: two virtual Ethernet interfaces, made together, where a frame sent into one comes out of the other, as veth(4) puts it. Make it with both ends named `eth0`, as on a real machine, and each end in its host. The obvious command fails:

```console runnable
$ sudo ip link add eth0 netns client type veth peer eth0 netns server
RTNETLINK answers: File exists
```

`ip link add` runs in the node, and the node has an `eth0` of its own: the name is checked where the command runs, before anything moves. So make the pair from inside `client`, where no `eth0` exists yet:

```console runnable
$ sudo ip -n client link add eth0 address 02:00:00:00:00:01 type veth peer eth0 netns server address 02:00:00:00:00:02
```

Word by word: **`-n client`** runs `ip` in the namespace `client`, short for `ip netns exec client ip`. `link add eth0` makes an interface named `eth0`, and `address` sets its MAC address. `type veth` makes it one end of a pair, and `peer eth0 netns server address 02:00:00:00:00:02` describes the other end: named `eth0` too, moved into `server`, with a MAC address of its own. A new interface gets a random MAC address; these two are set so that every capture in the module reads the same, and why they start with `02` is in *Ethernet and switching*.

An interface needs an IP address to speak IP, and starts down. **`ip addr add`** gives each end one, and **`ip link set ... up`** turns both on:

```console runnable
$ sudo ip -n client addr add 10.0.0.1/24 dev eth0

$ sudo ip -n server addr add 10.0.0.2/24 dev eth0

$ sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up

$ sudo ip -n client -br addr show eth0; sudo ip -n server -br addr show eth0
eth0@if11        UP             10.0.0.1/24 fe80::ff:fe00:1/64
eth0@if11        UP             10.0.0.2/24 fe80::ff:fe00:2/64
```

`-br` prints one brief line an interface. `eth0@if11` is the interface and, after the `@`, the index of its other end, here in the other namespace. Each end has the address you gave it, and an IPv6 address starting `fe80::` it gave itself, made from its MAC address, which *IP and ICMP* reads. The `/24` says that the first 24 bits are the network, so `client` knows that every address from `10.0.0.0` to `10.0.0.255` is on this cable. *Addresses and subnets* explains it.

Reading a namespace with `ip -n` needs `sudo` too: `ip` has to enter it first, and entering a namespace takes `CAP_SYS_ADMIN`. **`ip netns exec NAME COMMAND`** runs any program inside one. `ping`, run in `client`, reaches `server`:

```console runnable
$ sudo ip netns exec client ping -c 2 10.0.0.2
PING 10.0.0.2 (10.0.0.2) 56(84) bytes of data.
64 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=1.78 ms
64 bytes from 10.0.0.2: icmp_seq=2 ttl=64 time=0.132 ms

--- 10.0.0.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1001ms
rtt min/avg/max/mdev = 0.132/0.956/1.780/0.824 ms
```

## Capturing what crosses

Give `server` something to serve: a page, and Python's small web server, started in `server` on port 80 and left running in the background with `&`. A port below 1024 takes root in a new namespace, so it runs through `sudo` like the rest.

A new namespace has one more interface, **`lo`**, the loopback, over which a machine's programs talk to each other, and it starts down like `eth0`. Every machine has it up, and some programs count on it: before it listens, Python's web server looks up the name of the address it was given, and with `lo` down that lookup gets no answer and gives up only after ten seconds, so a request sent sooner is refused. Bring it up first:

```console runnable
$ mkdir -p site; echo 'hello from the server' > site/index.html

$ sudo ip -n server link set lo up

$ sudo ip netns exec server python3 -m http.server 80 --bind 10.0.0.2 --directory site > web.log 2>&1 &
[1] 47576
```

**`tcpdump`** captures the frames an interface sends and receives. **`-i eth0`** names the interface; run in `client`, that is `client`'s `eth0`, not the node's. **`-w FILE`** writes the frames to a file, in the **pcap** format that every capture tool reads, instead of printing them. The last word is a **filter**, in the language of pcap-filter(7): `'ip or arp'` keeps IPv4 and ARP, and leaves out the IPv6 messages each interface sends on its own when it comes up, which *IP and ICMP* reads. **`--immediate-mode`** has the kernel hand tcpdump each frame as it comes. Without it, the kernel saves frames up in blocks and hands a block over when it fills or a timer of about a second runs out, which is cheaper on a busy link; but a capture stopped before then loses its last block, and here the whole capture would fit in one. tcpdump reports on standard error, so that goes to a file of its own:

```console runnable
$ sudo ip netns exec client tcpdump -i eth0 --immediate-mode -w first.pcap 'ip or arp' 2> tcpdump.log &
[2] 47589

$ sudo ip -n client neigh flush all; sudo ip -n server neigh flush all
```

The `ping` before has already taught each host the other's MAC address. **`ip neigh flush all`** makes them forget it, so that the capture shows them finding it again. Now three kinds of traffic: one more ping, a web page with **`curl`**, and a UDP datagram with **`nc -u`** to port 9000, where nothing listens:

```console runnable
$ sudo ip netns exec client ping -c 1 10.0.0.2
PING 10.0.0.2 (10.0.0.2) 56(84) bytes of data.
64 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=0.072 ms

--- 10.0.0.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.072/0.072/0.072/0.000 ms

$ sudo ip netns exec client curl -s http://10.0.0.2/
hello from the server

$ echo hi | sudo ip netns exec client nc -u -w 1 10.0.0.2 9000
```

**`pkill -x tcpdump`** stops the capture: tcpdump writes what it still holds and its counts, and ends. **`wait %2`** waits for job 2, the capture, to be over before you read its file, and bash reports it `Done`:

```console runnable
$ sudo pkill -x tcpdump; wait %2; cat tcpdump.log
[2]+  Done                       sudo ip netns exec client tcpdump -i eth0 --immediate-mode -w first.pcap 'ip or arp' 2> tcpdump.log
tcpdump: listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
18 packets captured
18 packets received by filter
0 packets dropped by kernel
```

`link-type EN10MB` is Ethernet, whatever its speed: the name is from when Ethernet ran at 10 megabits. The **snapshot length** is how much of each frame tcpdump keeps, 262144 bytes, which is all of any frame. *Captured* counts the frames tcpdump wrote, and *received by filter* those the kernel matched; a capture stopped too soon, without `--immediate-mode`, shows fewer captured than received.

## Reading a capture

**`-r FILE`** reads a capture instead of an interface, and needs no `sudo`. **`-nn`** prints addresses and ports as numbers, instead of looking up their names, and **`-t`** leaves the time off each line:

```console runnable
$ tcpdump -r first.pcap -nn -t
reading from file first.pcap, link-type EN10MB (Ethernet), snapshot length 262144
ARP, Request who-has 10.0.0.2 tell 10.0.0.1, length 28
ARP, Reply 10.0.0.2 is-at 02:00:00:00:00:02, length 28
IP 10.0.0.1 > 10.0.0.2: ICMP echo request, id 47623, seq 1, length 64
IP 10.0.0.2 > 10.0.0.1: ICMP echo reply, id 47623, seq 1, length 64
IP 10.0.0.1.48678 > 10.0.0.2.80: Flags [S], seq 2167176073, win 64240, options [mss 1460,sackOK,TS val 667917970 ecr 0,nop,wscale 7], length 0
IP 10.0.0.2.80 > 10.0.0.1.48678: Flags [S.], seq 2190583880, ack 2167176074, win 65160, options [mss 1460,sackOK,TS val 2877308654 ecr 667917970,nop,wscale 7], length 0
IP 10.0.0.1.48678 > 10.0.0.2.80: Flags [.], ack 1, win 502, options [nop,nop,TS val 667917970 ecr 2877308654], length 0
IP 10.0.0.1.48678 > 10.0.0.2.80: Flags [P.], seq 1:73, ack 1, win 502, options [nop,nop,TS val 667917970 ecr 2877308654], length 72: HTTP: GET / HTTP/1.1
IP 10.0.0.2.80 > 10.0.0.1.48678: Flags [.], ack 73, win 509, options [nop,nop,TS val 2877308654 ecr 667917970], length 0
IP 10.0.0.2.80 > 10.0.0.1.48678: Flags [P.], seq 1:186, ack 73, win 509, options [nop,nop,TS val 2877308674 ecr 667917970], length 185: HTTP: HTTP/1.0 200 OK
IP 10.0.0.1.48678 > 10.0.0.2.80: Flags [.], ack 186, win 501, options [nop,nop,TS val 667917990 ecr 2877308674], length 0
IP 10.0.0.2.80 > 10.0.0.1.48678: Flags [P.], seq 186:208, ack 73, win 509, options [nop,nop,TS val 2877308674 ecr 667917990], length 22: HTTP
IP 10.0.0.1.48678 > 10.0.0.2.80: Flags [.], ack 208, win 501, options [nop,nop,TS val 667917990 ecr 2877308674], length 0
IP 10.0.0.2.80 > 10.0.0.1.48678: Flags [F.], seq 208, ack 73, win 509, options [nop,nop,TS val 2877308674 ecr 667917990], length 0
IP 10.0.0.1.48678 > 10.0.0.2.80: Flags [F.], seq 73, ack 209, win 501, options [nop,nop,TS val 667917990 ecr 2877308674], length 0
IP 10.0.0.2.80 > 10.0.0.1.48678: Flags [.], ack 74, win 509, options [nop,nop,TS val 2877308674 ecr 667917990], length 0
IP 10.0.0.1.45497 > 10.0.0.2.9000: UDP, length 3
IP 10.0.0.2 > 10.0.0.1: ICMP 10.0.0.2 udp port 9000 unreachable, length 39
```

One line a frame, each named by the highest layer tcpdump understood in it. In order:

- **ARP**: before `client` could send anything to `10.0.0.2`, it had to learn the MAC address behind it. It asked everyone on the cable, and `server` answered.
- **ICMP**: the ping, an echo request and its echo reply, from IP address to IP address. ICMP has no ports: nothing after the addresses but the message.
- **TCP**: `curl`'s connection, from port 48678, one the kernel picked for `curl`, to port 80. Three segments open it, flagged `S`, `S.` and `.`, before a fourth carries the 72 bytes of HTTP, `GET / HTTP/1.1`. The server's answer comes back in two, `HTTP/1.0 200 OK` and its headers in 185 bytes, then the page's 22, and four more, flagged `F.` and `.`, close the connection. *TCP* reads every field of these lines.
- **UDP**: the 3 bytes `hi` and a newline, in one datagram to port 9000, with no connection before it. `server` had no program on that port, so its kernel answered with ICMP: *port unreachable*. UDP itself said nothing; ICMP did.

**`-e`** adds the Ethernet header to each line. **`-c 4`** stops after four frames:

```console runnable
$ tcpdump -r first.pcap -nn -t -e -c 4
reading from file first.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:01 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 10.0.0.2 tell 10.0.0.1, length 28
02:00:00:00:00:02 > 02:00:00:00:00:01, ethertype ARP (0x0806), length 42: Reply 10.0.0.2 is-at 02:00:00:00:00:02, length 28
02:00:00:00:00:01 > 02:00:00:00:00:02, ethertype IPv4 (0x0800), length 98: 10.0.0.1 > 10.0.0.2: ICMP echo request, id 47623, seq 1, length 64
02:00:00:00:00:02 > 02:00:00:00:00:01, ethertype IPv4 (0x0800), length 98: 10.0.0.2 > 10.0.0.1: ICMP echo reply, id 47623, seq 1, length 64
```

Each frame names its source and destination MAC addresses, and its **EtherType**: what its payload is, `0x0806` for ARP and `0x0800` for IPv4. The ARP request went to `ff:ff:ff:ff:ff:ff`, every interface on the cable, since `client` did not know whom to ask; everything after it went to one address. `length 98` is the whole frame: 14 bytes of Ethernet header, 20 of IP header, 8 of ICMP header and the 56 bytes of data `ping` sends, as its first line said, `56(84)`: 56 of data, 84 with the IP and ICMP headers.

## The bytes, header by header

**`-XX`** prints every byte of a frame, in hexadecimal and, on the right, as text. The filter `'dst port 80 and greater 100'` keeps frames to port 80 of more than 100 bytes, which is the one that carries the request:

```console runnable
$ tcpdump -r first.pcap -nn -t -XX 'dst port 80 and greater 100'
reading from file first.pcap, link-type EN10MB (Ethernet), snapshot length 262144
IP 10.0.0.1.48678 > 10.0.0.2.80: Flags [P.], seq 2167176074:2167176146, ack 2190583881, win 502, options [nop,nop,TS val 667917970 ecr 2877308654], length 72: HTTP: GET / HTTP/1.1
	0x0000:  0200 0000 0002 0200 0000 0001 0800 4500  ..............E.
	0x0010:  007c 554d 4000 4006 d12c 0a00 0001 0a00  .|UM@.@..,......
	0x0020:  0002 be26 0050 812c 7b8a 8291 a849 8018  ...&.P.,{....I..
	0x0030:  01f6 1471 0000 0101 080a 27cf 9e92 ab80  ...q......'.....
	0x0040:  3eee 4745 5420 2f20 4854 5450 2f31 2e31  >.GET./.HTTP/1.1
	0x0050:  0d0a 486f 7374 3a20 3130 2e30 2e30 2e32  ..Host:.10.0.0.2
	0x0060:  0d0a 5573 6572 2d41 6765 6e74 3a20 6375  ..User-Agent:.cu
	0x0070:  726c 2f38 2e31 382e 300d 0a41 6363 6570  rl/8.18.0..Accep
	0x0080:  743a 202a 2f2a 0d0a 0d0a                 t:.*/*....
```

Each row is 16 bytes, and the number on the left is the offset of its first byte. Take them in order, each header telling you how to read the next:

- **Ethernet, bytes 0 to 13.** `0200 0000 0002` is the destination MAC address, `0200 0000 0001` the source, and `0800` the EtherType: IPv4 follows.
- **IPv4, from byte 14 (`0x000e`).** It starts `45`: version `4`, and a header length of `5` units of 4 bytes, so 20 bytes. Bytes 16 and 17 are the packet's total length, `007c`, 124: the IP header and all it carries. Byte 23 (`0x0017`) is `06`, the **protocol** number: TCP follows. The addresses close it, `0a00 0001` and `0a00 0002`, which are 10.0.0.1 and 10.0.0.2.
- **TCP, from byte 34 (`0x0022`).** `be26` is the source port, 48678, and `0050` the destination port, 80. Byte 46 (`0x002e`) starts `8`: a header length of 8 units of 4 bytes, 32 bytes, the 20 every TCP header has and 12 of options.
- **HTTP, from byte 66 (`0x0042`).** `4745 5420`, the text `GET `, and the rest of the request: lines ending in `0d0a`, a carriage return and a newline, and an empty line at the end.

14 + 20 + 32 + 72 = 138 bytes, the frame. No header says which application protocol follows TCP: tcpdump guessed HTTP from port 80. **`tshark`**, the command-line form of Wireshark, decodes every layer by name. Run with **`-V`**, it prints each field; the lines that start without a space are one a layer:

```console runnable
$ tshark -r first.pcap -Y http.request -V | grep -E '^[A-Z]'
Frame 8: Packet, 138 bytes on wire (1104 bits), 138 bytes captured (1104 bits)
Ethernet II, Src: 02:00:00:00:00:01 (02:00:00:00:00:01), Dst: 02:00:00:00:00:02 (02:00:00:00:00:02)
Internet Protocol Version 4, Src: 10.0.0.1, Dst: 10.0.0.2
Transmission Control Protocol, Src Port: 48678, Dst Port: 80, Seq: 1, Ack: 1, Len: 72
Hypertext Transfer Protocol
```

**`-Y`** is a *display* filter, in Wireshark's own language, which knows the fields of every protocol it decodes: `http.request` keeps the frames that carry an HTTP request. `Frame` is not a layer: it is what tshark knows about the frame itself, its size and when it came. Without `-V`, tshark prints a line a frame, and its **Protocol** column is the highest layer it decoded:

```console runnable
$ tshark -r first.pcap
    1   0.000000 02:00:00:00:00:01 → Broadcast    ARP 42 Who has 10.0.0.2? Tell 10.0.0.1
    2   0.000023 02:00:00:00:00:02 → 02:00:00:00:00:01 ARP 42 10.0.0.2 is at 02:00:00:00:00:02
    3   0.000033     10.0.0.1 → 10.0.0.2     ICMP 98 Echo (ping) request  id=0xba07, seq=1/256, ttl=64
    4   0.000045     10.0.0.2 → 10.0.0.1     ICMP 98 Echo (ping) reply    id=0xba07, seq=1/256, ttl=64 (request in 3)
    5   0.156337     10.0.0.1 → 10.0.0.2     TCP 74 48678 → 80 [SYN] Seq=0 Win=64240 Len=0 MSS=1460 SACK_PERM TSval=667917970 TSecr=0 WS=128
    6   0.156382     10.0.0.2 → 10.0.0.1     TCP 74 80 → 48678 [SYN, ACK] Seq=0 Ack=1 Win=65160 Len=0 MSS=1460 SACK_PERM TSval=2877308654 TSecr=667917970 WS=128
    7   0.156396     10.0.0.1 → 10.0.0.2     TCP 66 48678 → 80 [ACK] Seq=1 Ack=1 Win=64256 Len=0 TSval=667917970 TSecr=2877308654
    8   0.156469     10.0.0.1 → 10.0.0.2     HTTP 138 GET / HTTP/1.1
    9   0.156482     10.0.0.2 → 10.0.0.1     TCP 66 80 → 48678 [ACK] Seq=1 Ack=73 Win=65152 Len=0 TSval=2877308654 TSecr=667917970
   10   0.176255     10.0.0.2 → 10.0.0.1     TCP 251 HTTP/1.0 200 OK
   11   0.176283     10.0.0.1 → 10.0.0.2     TCP 66 48678 → 80 [ACK] Seq=73 Ack=186 Win=64128 Len=0 TSval=667917990 TSecr=2877308674
   12   0.176319     10.0.0.2 → 10.0.0.1     HTTP 88 HTTP/1.0 200 OK  (text/html)
   13   0.176329     10.0.0.1 → 10.0.0.2     TCP 66 48678 → 80 [ACK] Seq=73 Ack=208 Win=64128 Len=0 TSval=667917990 TSecr=2877308674
   14   0.176374     10.0.0.2 → 10.0.0.1     TCP 66 80 → 48678 [FIN, ACK] Seq=208 Ack=73 Win=65152 Len=0 TSval=2877308674 TSecr=667917990
   15   0.176393     10.0.0.1 → 10.0.0.2     TCP 66 48678 → 80 [FIN, ACK] Seq=73 Ack=209 Win=64128 Len=0 TSval=667917990 TSecr=2877308674
   16   0.176412     10.0.0.2 → 10.0.0.1     TCP 66 80 → 48678 [ACK] Seq=209 Ack=74 Win=65152 Len=0 TSval=2877308674 TSecr=667917990
   17   0.280743     10.0.0.1 → 10.0.0.2     UDP 45 45497 → 9000 Len=3
   18   0.280765     10.0.0.2 → 10.0.0.1     ICMP 73 Destination unreachable (Port unreachable)
```

The columns are the frame's number, its time in seconds after the first, its source and destination, the protocol, the frame's length, and a summary. Where a frame has IP, tshark names the IP addresses; where it has only Ethernet, as ARP does, the MAC addresses, and `Broadcast` for all of them. Frame 10 says `TCP` though it carries HTTP: the server's answer came in two segments, and tshark puts them back together and names the whole answer at the last one, frame 12. Frame 17 is the UDP datagram, 45 bytes: 14 of Ethernet, 20 of IP, 8 of UDP header and the 3 bytes of `hi`.

## Which protocol comes next

Every header but the last says what its payload is, so that the receiving host knows which part of itself to hand it to. Ethernet's **EtherType** names the protocol it carries: `0x0800` for IPv4, `0x0806` for ARP and `0x86dd` for IPv6. IP's **protocol** field, called *next header* in IPv6, names the next one, and the numbers are in **`/etc/protocols`**:

```console runnable
$ grep -E '^(icmp|tcp|udp|ipv6-icmp)\s' /etc/protocols
icmp	1	ICMP		# internet control message protocol
tcp	6	TCP		# transmission control protocol
udp	17	UDP		# user datagram protocol
ipv6-icmp 58	IPv6-ICMP	# ICMP for IPv6

$ getent protocols 17
udp                   17 UDP
```

The columns are the name, the number and other names. `getent protocols` looks a number or a name up. ICMP for IPv6, ICMPv6, has a number of its own, 58. A TCP or UDP header names no protocol at all, only a **port**: which program, not which protocol, though a well-known port says the protocol by custom, 80 for HTTP and 53 for DNS. *Ports and sockets* reads the list.

## What TCP, UDP and ICMP give you

The three protocols IP carries most are very different deals for a program:

| | TCP | UDP | ICMP |
| --- | --- | --- | --- |
| Before the data | a connection, opened with three segments | nothing | nothing |
| What a program sends | a stream of bytes, with no edges | datagrams, each a message on its own | the kernel sends it, not a program |
| Lost data | noticed and sent again | lost | lost |
| Order | the bytes arrive in the order sent | as they come | as they come |
| Too fast for the receiver or the network | slows down | does not | does not |
| Addressed to | a port | a port | a host: no ports, a type and a code instead |
| Used by | HTTP, SSH, SMTP, IMAP | DNS, NTP, DHCP, syslog, HTTP/3 | `ping`, `traceroute`, error reports |

**TCP** is for when every byte matters and in order: it does the work of acknowledging, resending and pacing, and costs a round trip before the first byte. **UDP** is for when a lost message is cheaper than a late one, as for a DNS query asked again or a voice call, or when the program wants to do that work itself, as HTTP/3 does over UDP. **ICMP** is how the network reports trouble, like the *port unreachable* above, and how `ping` tests a path. *TCP*, *UDP* and *IP and ICMP* take each apart.

## Cleaning up

A namespace lives while something holds it: deleting its name leaves the web server running inside, unseen. **`ip netns pids`** lists the processes in a namespace, so end them first, then delete both namespaces, and the veth pair goes with them:

```console runnable
$ sudo ip netns pids server
47583

$ sudo kill $(sudo ip netns pids server); sudo ip -all netns delete; ip netns list
[1]+  Terminated                 sudo ip netns exec server python3 -m http.server 80 --bind 10.0.0.2 --directory site > web.log 2>&1
```

bash reports job 1, the server, `Terminated`: it ended on `SIGTERM`, the signal `kill` sends. **`-all`** deletes every namespace `ip netns` knows, and `ip netns list` prints none.

## Mistakes

- **Capturing in the wrong place.** `sudo tcpdump -i eth0` in the node captures the node's `eth0`. To capture a namespace's interface, run tcpdump inside it, with `ip netns exec`.
- **Making a veth end with a name the node already has.** `ip link add eth0 ...` in the node fails with `File exists`. Make the pair from inside a namespace, with `ip -n`, or give it another name and move it.
- **Stopping a capture the moment the traffic ends.** Without `--immediate-mode`, the frames of the last second or so are still in the kernel's block, and are lost: `0 packets captured` with `19 packets received by filter`.
- **Reading a capture while tcpdump still writes it.** tcpdump holds frames in memory and writes them in batches: stop it, and wait for it, before `-r`.
- **Leaving out `-nn`.** tcpdump then looks each address and port up, shows `http` for 80, and waits on DNS for addresses that have no name.
- **Looking for a port in ICMP.** ICMP has none. *Port unreachable* is an ICMP message about a UDP port, and it carries the start of the datagram it is about.
- **Expecting the OSI model on the wire.** There is no session or presentation header in a capture. The OSI numbers are names for the layers, not more of them.

## Check yourself

```quiz
id: lae-layer
question: "Which layer of the Internet model does IP work at, and which OSI layer number goes with it?"
options:
  - text: "The internet layer, OSI layer 3"
    correct: true
  - "The link layer, OSI layer 2"
  - "The transport layer, OSI layer 4"
  - "The internet layer, OSI layer 4"
explain: "IP moves packets from host to host across networks, by IP address. Routers work there too, which is why a router is called a layer 3 device."
```

```quiz
id: lae-wrap
question: "In a frame that carries an HTTP request, in which order do the headers come, from the first byte on the wire?"
options:
  - text: "Ethernet, IP, TCP, then the HTTP request"
    correct: true
  - "HTTP, TCP, IP, Ethernet"
  - "IP, Ethernet, TCP, HTTP"
  - "Ethernet, TCP, IP, HTTP"
explain: "Each layer puts its header in front of what the layer above handed it, so the lowest layer's header is first, and the receiving host takes them off in that order."
```

```quiz
id: lae-next
question: "How does a host that receives a frame know that its payload is an IPv4 packet, and the packet's payload a TCP segment?"
options:
  - text: "The Ethernet header's EtherType is 0x0800, and the IPv4 header's protocol field is 6"
    correct: true
  - "It tries each protocol in turn until one fits"
  - "From the port numbers, which every layer carries"
  - "From the MAC address, which says what the other host runs"
explain: "Every header but the last names what comes after it. TCP and UDP name no protocol, only a port, which is why tcpdump guessed HTTP from port 80."
```

```quiz
id: lae-unreach
question: "A UDP datagram is sent to a port where no program listens. What comes back, if anything?"
options:
  - text: "An ICMP port unreachable message, from the other host's kernel"
    correct: true
  - "A UDP datagram that says the port is closed"
  - "Nothing ever: UDP gives no answers"
  - "A TCP reset"
explain: "UDP has no way to report anything. The kernel sends an ICMP message instead, which carries the start of the datagram it is about. A firewall may drop either, and then nothing comes back."
```

```quiz
id: lae-tcp-udp
question: "Which of these does TCP do for a program, and UDP does not?"
options:
  - text: "Sends lost data again, and hands the bytes over in the order they were sent"
    correct: true
  - "Delivers to a port"
  - "Finds the MAC address of the next host"
  - "Encrypts the data"
explain: "Both deliver to a port, ARP finds MAC addresses, and neither encrypts: TLS does that, above TCP."
```

```quiz
id: lae-length
question: "`tcpdump -e` shows a frame as `length 98`, carrying an ICMP echo request. `ping` said it sends 56 bytes of data. Where are the other 42?"
options:
  - text: "14 bytes of Ethernet header, 20 of IP header and 8 of ICMP header"
    correct: true
  - "In the checksum at the end of the frame"
  - "In the ARP request that came before it"
  - "In padding, which Ethernet adds to every frame"
explain: "`ping`'s own line, `56(84) bytes of data`, counts the IP and ICMP headers, 84 bytes; Ethernet adds 14 more."
```

```command
id: lae-read-cmd
question: "Print the frames in `web.pcap` with their Ethernet headers, addresses and ports as numbers."
accept:
  - "tcpdump -r web.pcap -nn -e"
  - "tcpdump -nn -e -r web.pcap"
  - "tcpdump -e -nn -r web.pcap"
  - "tcpdump -nne -r web.pcap"
pattern: '^(sudo )?tcpdump( -(r web\.pcap|nn|e|nne|enn)){3}$|^(sudo )?tcpdump( -(r web\.pcap|nne|enn)){2}$'
explain: "`-r` reads the file, `-nn` keeps addresses and ports as numbers, and `-e` adds the MAC addresses and EtherType."
```

## Practice

```task
id: lae-pair
title: Two hosts on a cable
goal: |
  Make two network namespaces, `left` and `right`, joined by a veth pair whose two ends are each named `eth0`. Give `left`'s end the address `10.9.0.1/24` and `right`'s `10.9.0.2/24`, and bring both up, so that `left` can ping `10.9.0.2`.
setup: |
  for n in left right; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done; true
hints:
  - '`sudo ip netns add NAME` makes a namespace.'
  - 'The node has an `eth0`, so make the pair from inside `left`: `sudo ip -n left link add eth0 type veth peer eth0 netns right`.'
  - '`sudo ip -n left addr add 10.9.0.1/24 dev eth0` gives an address, and `sudo ip -n left link set eth0 up` brings it up.'
checks:
  - name: left and right are there
    run: |
      for n in left right; do ip netns list | awk '{print $1}' | grep -qx $n && echo "$n is there" || echo "no namespace $n"; done
    expect: |
      left is there
      right is there
  - name: each eth0 has its address
    run: |
      for n in left right; do sudo ip -n $n -o -4 addr show dev eth0 2>/dev/null | awk -v n=$n '{print n, $2, $4}' | grep . || echo "$n: no eth0 with an IPv4 address"; done
    expect: |
      left eth0 10.9.0.1/24
      right eth0 10.9.0.2/24
  - name: left reaches 10.9.0.2
    run: |
      sudo ip netns exec left ping -c 1 -W 2 10.9.0.2 > /dev/null 2>&1 && echo "10.9.0.2 answers" || echo "10.9.0.2 does not answer"
    expect: 10.9.0.2 answers
solution: |
  sudo ip netns add left && sudo ip netns add right && sudo ip -n left link add eth0 type veth peer eth0 netns right && sudo ip -n left addr add 10.9.0.1/24 dev eth0 && sudo ip -n right addr add 10.9.0.2/24 dev eth0 && sudo ip -n left link set eth0 up && sudo ip -n right link set eth0 up
```

```task
id: lae-sizes
title: Four headers
goal: |
  `~/lab/how-networks-work/layers-and-encapsulation/web.pcap` holds one HTTP request and its connection. Write to `sizes.txt` in that folder, one a line, the size in bytes of the four parts of the frame that carries the request: its Ethernet header, its IP header, its TCP header and the HTTP request itself.
setup: |
  D=/home/learner/lab/how-networks-work/layers-and-encapsulation
  mkdir -p $D/site; cd $D || exit 1; rm -f sizes.txt
  # a capture made before is kept while it still holds its request: a new one would differ in every timestamp
  tshark -r web.pcap -Y http.request 2>/dev/null | grep -q GET && exit 0
  rm -f web.pcap; echo 'hello from the server' > site/index.html
  for n in wc ws; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add wc; sudo ip netns add ws
  sudo ip -n wc link add eth0 type veth peer eth0 netns ws
  sudo ip -n wc addr add 10.0.0.1/24 dev eth0; sudo ip -n ws addr add 10.0.0.2/24 dev eth0
  sudo ip -n wc link set eth0 up; sudo ip -n ws link set eth0 up; sudo ip -n ws link set lo up
  log=$(mktemp)
  sudo ip netns exec ws python3 -m http.server 80 --bind 10.0.0.2 --directory site > /dev/null 2>&1 &
  sudo ip netns exec wc tcpdump -i eth0 --immediate-mode -U -w web.pcap 'tcp port 80' > /dev/null 2> $log &
  i=0; until grep -q listening $log && sudo ip netns exec ws ss -Htln 'sport = :80' | grep -q .; do i=$((i + 1)); [ $i -gt 100 ] && break; sleep 0.1; done
  sudo ip netns exec wc curl -s -o /dev/null http://10.0.0.2/
  i=0; until [ "$(tcpdump -r web.pcap 2>/dev/null | wc -l)" -ge 6 ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns pids wc | xargs -r sudo kill
  i=0; while [ -n "$(sudo ip netns pids wc)" ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns pids ws | xargs -r sudo kill -9
  sudo ip netns delete wc; sudo ip netns delete ws; rm -f $log
hints:
  - '`tcpdump -r web.pcap -nn -t -XX ''greater 100''` prints the bytes of the frames over 100 bytes; an Ethernet header is always the same size.'
  - 'The second hex digit of the IP header, and the first of byte 12 of the TCP header, count units of 4 bytes.'
  - '`tshark -r web.pcap -Y http.request -V` names each header''s length, and `[TCP Segment Len: ...]` the size of what TCP carries.'
checks:
  - name: sizes.txt has the four sizes, in order
    run: |
      D=/home/learner/lab/how-networks-work/layers-and-encapsulation
      [ -f $D/sizes.txt ] || { echo "no sizes.txt"; exit 0; }
      want=$(tshark -r $D/web.pcap -Y http.request -T fields -e ip.hdr_len -e tcp.hdr_len -e tcp.len 2>/dev/null | awk '{print 14; print $1; print $2; print $3}')
      [ -n "$want" ] || { echo "web.pcap has no HTTP request: prepare the task again"; exit 0; }
      [ "$(tr -d ' \t' < $D/sizes.txt)" = "$want" ] && echo "the four sizes are right" || { echo "sizes.txt has:"; cat $D/sizes.txt; }
    expect: the four sizes are right
solution: |
  cd ~/lab/how-networks-work/layers-and-encapsulation && tshark -r web.pcap -Y http.request -T fields -e ip.hdr_len -e tcp.hdr_len -e tcp.len | awk '{print 14; print $1; print $2; print $3}' > sizes.txt
```

```task
id: lae-echo
title: A ping, and nothing else
goal: |
  The namespaces `client` and `server` are joined by a cable, at `10.0.0.1` and `10.0.0.2`. Capture on `server`'s `eth0`, into `~/lab/how-networks-work/layers-and-encapsulation/echo.pcap`, a `ping -c 3` from `client` to `10.0.0.2`: its three echo requests and three replies, and no other frame. Stop the capture when it is done.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/layers-and-encapsulation; rm -f /home/learner/lab/how-networks-work/layers-and-encapsulation/echo.pcap
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 address 02:00:00:00:00:01 type veth peer eth0 netns server address 02:00:00:00:00:02
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up
hints:
  - 'Run tcpdump inside `server` with `sudo ip netns exec server`, write with `-w`, and end the line with `&` so that it runs while you ping.'
  - 'Without a filter, the capture holds ARP and the IPv6 messages each interface sends on its own. The filter `icmp` keeps ICMP for IPv4 alone.'
  - 'Add `--immediate-mode`, or the last frames may still be in the kernel when you stop it. `sudo pkill -x tcpdump` stops it, and `wait $!` waits for the last job you started in the background.'
checks:
  - name: echo.pcap holds the three requests and three replies, and nothing else
    run: |
      f=/home/learner/lab/how-networks-work/layers-and-encapsulation/echo.pcap; [ -f $f ] || { echo "no echo.pcap"; exit 0; }
      tcpdump -r $f -nn -t 2>/dev/null | sed -E 's/, id [0-9]+//; s/, length [0-9]+$//'
    expect: |
      IP 10.0.0.1 > 10.0.0.2: ICMP echo request, seq 1
      IP 10.0.0.2 > 10.0.0.1: ICMP echo reply, seq 1
      IP 10.0.0.1 > 10.0.0.2: ICMP echo request, seq 2
      IP 10.0.0.2 > 10.0.0.1: ICMP echo reply, seq 2
      IP 10.0.0.1 > 10.0.0.2: ICMP echo request, seq 3
      IP 10.0.0.2 > 10.0.0.1: ICMP echo reply, seq 3
  - name: the capture has stopped
    run: |
      pgrep -a -x tcpdump | grep -q 'echo[.]pcap' && echo "a tcpdump still writes echo.pcap" || echo "no capture writes echo.pcap"
    expect: no capture writes echo.pcap
solution: |
  cd ~/lab/how-networks-work/layers-and-encapsulation; sudo ip netns exec server tcpdump -i eth0 --immediate-mode -w echo.pcap icmp 2> /dev/null & sleep 1; sudo ip netns exec client ping -c 3 10.0.0.2 > /dev/null; sudo pkill -x tcpdump; wait $!
```
