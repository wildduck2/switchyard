---
id: udp
title: "UDP"
summary: "Send and receive UDP datagrams with `nc -u` and `socat`, read the eight bytes of a UDP header, and see everything UDP leaves to the program: no connection, no answer from a closed port, no second try for a datagram lost on the way, and fragments for one too big. Then count datagrams with `nstat`, and see who uses UDP and why."
minutes: 35
objectives:
  - Send and receive datagrams with `nc -u` and `socat`, and say why `nc -u -l` hears only its first sender
  - Read a UDP header's four fields in a capture
  - Show that UDP keeps each message whole, and does not confirm, repeat, order or pace what it sends
  - Read UDP's counters with `nstat`, and name the services that run on UDP
sources:
  - title: "RFC 768: User Datagram Protocol"
    url: https://www.rfc-editor.org/rfc/rfc768
  - title: "RFC 8085: UDP Usage Guidelines"
    url: https://www.rfc-editor.org/rfc/rfc8085
  - title: "udp(7)"
    url: https://man7.org/linux/man-pages/man7/udp.7.html
  - title: "nc(1), OpenBSD netcat"
    url: https://man.openbsd.org/nc.1
  - title: "socat(1)"
    url: https://man7.org/linux/man-pages/man1/socat.1.html
  - title: "tc-netem(8)"
    url: https://man7.org/linux/man-pages/man8/tc-netem.8.html
  - title: "nstat(8)"
    url: https://man7.org/linux/man-pages/man8/nstat.8.html
resources:
  - title: "RFC 9000: QUIC"
    url: https://www.rfc-editor.org/rfc/rfc9000
    kind: spec
    note: "The transport under HTTP/3: TCP's reliability and order, and TLS, built on UDP by the program itself."
---

## Datagrams

**UDP**, the User Datagram Protocol, is the thinnest layer that can sit on IP: it adds ports, so that a datagram reaches a program and not just a machine, and a checksum, and nothing else. A program hands it a message, a **datagram**, and UDP sends it as one IP packet, with no connection before it and no word after. Its header is 8 bytes:

| Bytes | Field | What it says |
|---|---|---|
| 0–1 | source port | where an answer should go |
| 2–3 | destination port | which program the datagram is for |
| 4–5 | length | header and data, in bytes |
| 6–7 | checksum | over the header, the data and the IP addresses |

Make the two hosts of the module again:

```console runnable
$ mkdir -p ~/lab/how-networks-work/udp; cd ~/lab/how-networks-work/udp

$ sudo ip netns add client; sudo ip netns add server

$ sudo ip -n client link add eth0 address 02:00:00:00:00:01 type veth peer eth0 netns server address 02:00:00:00:00:02

$ sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0

$ sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up; sudo ip netns exec client ping -c 1 -q 10.0.0.2 > /dev/null
```

## nc -u

**`-u`** has `nc` use UDP. Capture UDP and ICMP, and start a receiver on port 5000; `-d` keeps it from reading the terminal, as in *TCP*:

```console runnable
$ sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w udp.pcap 'udp or icmp' 2> udp.log &
[1] 20142

$ sudo ip netns exec server nc -d -u -l 10.0.0.2 5000 > nc.txt &
[2] 20156

$ sudo ip netns exec server ss -uln
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
UNCONN               0                    0                                         10.0.0.2:5000                                    0.0.0.0:*
```

**`ss -uln`** lists UDP sockets, in state **`UNCONN`**: unconnected, ready for datagrams from anyone. UDP has no `LISTEN`, since there is nothing to accept. Send two lines, each from its own `nc`. **`-w 1`** has the sender give up a second after its input ends, since nothing will ever tell it the conversation is over:

```console runnable
$ echo hello | sudo ip netns exec client nc -u -w 1 10.0.0.2 5000

$ echo again | sudo ip netns exec client nc -u -w 1 10.0.0.2 5000

$ cat nc.txt
hello
```

The second never arrived, and its sender said nothing. Ask `ss` again, with **`-a`** for sockets in every state:

```console runnable
$ sudo ip netns exec server ss -uan
State               Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
ESTAB               0                    0                                         10.0.0.2:5000                                   10.0.0.1:58710
```

`nc -u -l` **connects** its socket to the first sender, so that its answers have somewhere to go. A connected UDP socket takes datagrams from that one address and port alone, and the second `nc` came from a new port, picked at random like every ephemeral port. To the kernel, nothing listened for it:

```console runnable
$ tcpdump -r udp.pcap -nn -v
reading from file udp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12:12:23.929350 IP (tos 0x0, ttl 64, id 48138, offset 0, flags [DF], proto UDP (17), length 34)
    10.0.0.1.58710 > 10.0.0.2.5000: UDP, length 6
12:12:25.060393 IP (tos 0x0, ttl 64, id 4161, offset 0, flags [DF], proto UDP (17), length 34)
    10.0.0.1.58254 > 10.0.0.2.5000: UDP, length 6
12:12:25.060431 IP (tos 0xc0, ttl 64, id 29708, offset 0, flags [none], proto ICMP (1), length 62)
    10.0.0.2 > 10.0.0.1: ICMP 10.0.0.2 udp port 5000 unreachable, length 42
	IP (tos 0x0, ttl 64, id 4161, offset 0, flags [DF], proto UDP (17), length 34)
    10.0.0.1.58254 > 10.0.0.2.5000: UDP, length 6
```

The server's kernel answered the second datagram with ICMP **port unreachable**, the one destination unreachable message that comes from the destination itself, as *IP and ICMP* listed. It reached the client, and the client's `nc` paid it no attention: a UDP program hears of it only if it asks.

## The header

**`-x`** prints the first datagram from the IP header on:

```console runnable
$ tcpdump -r udp.pcap -nn -x -c 1
reading from file udp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12:12:23.929350 IP 10.0.0.1.58710 > 10.0.0.2.5000: UDP, length 6
	0x0000:  4500 0022 bc0a 4000 4011 6abe 0a00 0001
	0x0010:  0a00 0002 e556 1388 000e 1422 6865 6c6c
	0x0020:  6f0a
```

The IP header is the first 20 bytes, with `11`, 17, at byte 9: UDP. The UDP header is the next 8: **`e556`**, the source port 58710; **`1388`**, the destination port 5000; **`000e`**, the length, 14, the 8 of the header and the 6 of the data; and **`1422`**, the checksum, or the start of one: as in *TCP*, the kernel leaves the sum over the data to the network card, and the field holds only the part over the addresses, the protocol and the length, which is why it is the same for every 6-byte datagram between these two hosts. Then the data: `68 65 6c 6c 6f 0a`, `hello` and a newline. That is all of it: 34 bytes of IP packet for 6 of message.

## socat

**`socat`** joins any two endpoints, each written as `TYPE:OPTIONS`. `UDP-RECV:6000` receives datagrams on port 6000 from anyone, without connecting, and `-u` copies one way only, from the first to the second, here `STDOUT`. Stop the `nc` receiver and start this one:

```console runnable
$ sudo pkill -x nc
[2]+  Terminated                 sudo ip netns exec server nc -d -u -l 10.0.0.2 5000 > nc.txt

$ sudo ip netns exec server socat -u UDP-RECV:6000,bind=10.0.0.2 STDOUT > s.txt 2> socat.log &
[2] 20270

$ printf 'one\n' | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:6000

$ printf 'two\n' | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:6000

$ cat s.txt
one
two
```

`bind=10.0.0.2` is the address to receive on, and `2> socat.log` keeps the receiver's notices, such as the one it prints when it is stopped, out of the terminal; `-` on the sender is its standard input. Both arrived, from two ports. **`UDP-SENDTO`** sends each block it reads from its input as one datagram. Two lines written at once are one block:

```console runnable
$ printf 'a\nb\n' | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:6000

$ tcpdump -r udp.pcap -nn 'port 6000'
reading from file udp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12:12:26.212625 IP 10.0.0.1.50164 > 10.0.0.2.6000: UDP, length 4
12:12:26.866170 IP 10.0.0.1.42717 > 10.0.0.2.6000: UDP, length 4
12:12:27.663459 IP 10.0.0.1.45855 > 10.0.0.2.6000: UDP, length 4
```

Three datagrams of 4 bytes. UDP keeps a message's edges: one send is one datagram, and the receiver reads it whole or not at all. TCP keeps none; *TCP*'s stream of bytes may arrive in any number of pieces, and a program on it marks where its messages end itself.

## What UDP does not do

UDP sends and forgets. A datagram to a port nothing listens on goes all the same, and the sender is told nothing:

```console runnable
$ echo hi | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:6001; echo "exit $?"
exit 0
```

A datagram lost on the way is lost for good. **`tc qdisc add ... netem`** makes an interface behave like a bad network, here losing half of what `client` sends at random; *Loss and retransmission* uses it on TCP. Send twenty numbered datagrams through it:

```console runnable
$ sudo ip netns exec client tc qdisc add dev eth0 root netem loss 50%

$ : > s.txt; for i in $(seq 1 20); do echo $i | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:6000; done

$ tr '\n' ' ' < s.txt; echo
4 6 7 10 13 15 16 17 18 20

$ sudo ip netns exec client tc qdisc del dev eth0 root
```

`: > s.txt` empties the file first. netem picks at random, so your numbers differ. Every number missing was dropped on the way out, and neither end knows: the sender sent twenty, the receiver got what it got. Nothing was sent again, and nothing slowed down. UDP also keeps no order: datagrams that take different paths arrive as they come.

A datagram bigger than the MTU is sent anyway, cut into IP fragments, as *IP and ICMP* showed for ping:

```console runnable
$ head -c 3000 /dev/zero | tr '\0' x | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:6000

$ tcpdump -r udp.pcap -nn -v 'ip[6:2] & 0x3fff != 0'
reading from file udp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12:12:40.007409 IP (tos 0x0, ttl 64, id 41145, offset 0, flags [+], proto UDP (17), length 1500)
    10.0.0.1.52522 > 10.0.0.2.6000: UDP, length 3000
12:12:40.007455 IP (tos 0x0, ttl 64, id 41145, offset 1480, flags [+], proto UDP (17), length 1500)
    10.0.0.1 > 10.0.0.2: ip-proto-17
12:12:40.007469 IP (tos 0x0, ttl 64, id 41145, offset 2960, flags [none], proto UDP (17), length 68)
    10.0.0.1 > 10.0.0.2: ip-proto-17
```

`head -c 3000 /dev/zero | tr '\0' x` makes 3000 `x`s. **`ip[6:2] & 0x3fff != 0`** is byte 6 and 7 of the IP header, flags and offset, with the more fragments bit or an offset set: a fragment. The first carries the UDP header, `length 3000`; the other two only data. On a network that loses packets, the more fragments a datagram has, the likelier one is lost, and with it the whole datagram, so programs on UDP keep their datagrams under the MTU: DNS answers, for one, under about 1232 bytes.

All of that, a program that needs it does itself: a DNS client asks again when no answer comes, and QUIC, under HTTP/3, builds TCP's order, repeats and pacing on UDP in its own code.

## Counting datagrams

The kernel counts what UDP did in each network namespace. **`nstat`** prints the counters named, or all of them with none named; **`-a`** gives their totals, **`-s`** leaves its history file alone, and **`-z`** shows those still at 0:

```console runnable
$ sudo ip netns exec server nstat -asz UdpInDatagrams UdpNoPorts UdpInErrors UdpRcvbufErrors
#kernel
UdpInDatagrams                  15                 0.0
UdpNoPorts                      2                  0.0
UdpInErrors                     0                  0.0
UdpRcvbufErrors                 0                  0.0
```

`UdpInDatagrams` is the datagrams delivered to a program, and `UdpNoPorts` those for a port nothing listened on: `again` and `hi`. **`UdpRcvbufErrors`** counts datagrams that arrived while the receiving program's buffer was full, dropped by the receiver's own kernel: the first counter to read when a UDP service loses messages on a machine that is not keeping up. The second column is a rate, which `-a` leaves at 0. The same numbers are in `/proc/net/snmp`, which `nstat` reads.

## Who uses UDP

| Service | Port | Why UDP |
|---|---|---|
| DNS | 53 | one small question, one small answer; asking again is cheaper than a connection |
| DHCP | 67 and 68 | a host with no address yet cannot open a connection, so it broadcasts |
| NTP | 123 | a time stamp that arrives late is worse than none |
| SNMP | 161, and 162 for traps | small queries to many devices |
| syslog | 514 | log lines sent and forgotten |
| QUIC, HTTP/3 | 443 | its own reliability and encryption, without TCP's handshake |
| WireGuard | 51820 | a tunnel carries TCP inside it, which does its own repeating |
| Voice and video | many | a lost packet is a moment of noise; waiting for it again is worse |

*Ports and sockets* reads the list of well-known ports.

## Cleaning up

```console runnable
$ sudo pkill -x tcpdump; sudo pkill -x socat; wait
[1]-  Done                       sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w udp.pcap 'udp or icmp' 2> udp.log

$ sudo ip -all netns delete
```

## Mistakes

- **Taking a UDP sender's success for delivery.** `socat` and `nc` exit 0 whether or not anything listened, and whether or not the datagram arrived. Only an answer proves it got there.
- **Using `nc -u -l` for many senders.** It connects to the first and refuses the rest with port unreachable. `socat UDP-RECV` takes datagrams from anyone.
- **Looking for UDP in `ss -tln`.** `-t` is TCP. UDP sockets are `-u`, and the ones waiting for datagrams are `UNCONN`, not `LISTEN`.
- **Expecting a UDP receiver to read a stream.** Each datagram is read whole, as it was sent, and a receive buffer too small for one cuts it short.
- **Sending datagrams bigger than the MTU without need.** They go as fragments, and the loss of any one loses the whole datagram.

## Check yourself

```quiz
id: ud-header
question: "A UDP header's length field says 14. How many bytes of data does the datagram carry?"
options:
  - text: "6"
    correct: true
  - "14"
  - "22"
  - "34"
explain: "The length counts the 8-byte header and the data: 14 less 8."
```

```quiz
id: ud-closed
question: "A program sends a UDP datagram to a port nothing listens on. What does the program see?"
options:
  - text: "Nothing, unless it asks: the send succeeds, and the ICMP port unreachable that comes back is reported only to a socket that is connected and reads again"
    correct: true
  - "Connection refused, at once"
  - "A timeout after two minutes"
  - "An RST"
explain: "There is no handshake to refuse. The destination's kernel sends ICMP port unreachable, which most UDP programs never look at."
```

```quiz
id: ud-boundaries
question: "A program sends three UDP datagrams of 100, 200 and 300 bytes, and all three arrive. How does the receiver read them?"
options:
  - text: "As three messages of 100, 200 and 300 bytes, one per read, in whatever order they arrived"
    correct: true
  - "As 600 bytes in one read"
  - "In pieces of whatever size the receiver asks for"
  - "Always in the order they were sent"
explain: "UDP keeps each datagram whole. It does not keep their order, though on one cable they usually keep it."
```

```quiz
id: ud-nc
question: "`nc -u -l 5000` got a datagram from one host, then ignores a second sender, who gets ICMP port unreachable. Why?"
options:
  - text: "`nc -u -l` connects its socket to the first sender, and a connected UDP socket takes datagrams from that peer alone"
    correct: true
  - "UDP allows one sender per port"
  - "The second datagram was lost"
  - "The firewall blocks the second sender"
explain: "`ss -uan` shows the socket as ESTAB, with the first sender as its peer. `socat UDP-RECV` receives without connecting."
```

```quiz
id: ud-why
question: "Why does DNS use UDP for most questions?"
options:
  - text: "A question and its answer fit in a datagram each, and asking again when no answer comes is cheaper than opening a connection"
    correct: true
  - "UDP is encrypted"
  - "UDP never loses packets on a local network"
  - "TCP cannot carry DNS"
explain: "DNS falls back to TCP for answers too big for a datagram, and for zone transfers."
```

```command
id: ud-ss-cmd
question: "List the UDP sockets waiting for datagrams, with numbers for addresses and ports."
accept:
  - "ss -uln"
  - "ss -lun"
  - "ss -nlu"
  - "ss -unl"
  - "ss -lnu"
  - "ss -nul"
pattern: '^ss -[uln]{3}$'
explain: "`-u` is UDP, `-l` the sockets waiting, and `-n` keeps numbers as numbers. They show as UNCONN."
```

## Practice

```task
id: ud-anyone
title: A receiver for everyone
goal: |
  Start a UDP receiver in `server` on `10.0.0.2` port 5300 that appends every datagram it gets, from any sender, to `~/lab/how-networks-work/udp/got.txt`, and keeps running.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/udp; rm -f /home/learner/lab/how-networks-work/udp/got.txt
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 type veth peer eth0 netns server
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up
hints:
  - '`nc -u -l` hears only its first sender.'
  - '`socat -u UDP-RECV:PORT,bind=ADDRESS STDOUT` receives from anyone, and `>>` appends.'
  - 'Run it with `sudo ip netns exec server`, and `&` to keep it in the background.'
checks:
  - name: a datagram from client reaches got.txt
    run: |
      f=/home/learner/lab/how-networks-work/udp/got.txt
      echo first-sender | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:5300 2>/dev/null
      i=0; until grep -q first-sender $f 2>/dev/null; do i=$((i + 1)); [ $i -gt 20 ] && break; sleep 0.1; done
      grep -q first-sender $f 2>/dev/null && echo "first-sender arrived" || echo "nothing arrived in got.txt"
    expect: first-sender arrived
  - name: a datagram from a second sender arrives too
    run: |
      f=/home/learner/lab/how-networks-work/udp/got.txt
      echo second-sender | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:5300 2>/dev/null
      i=0; until grep -q second-sender $f 2>/dev/null; do i=$((i + 1)); [ $i -gt 20 ] && break; sleep 0.1; done
      grep -q second-sender $f 2>/dev/null && echo "second-sender arrived" || echo "the second sender's datagram did not arrive"
    expect: second-sender arrived
solution: |
  sudo ip netns exec server socat -u UDP-RECV:5300,bind=10.0.0.2 STDOUT >> ~/lab/how-networks-work/udp/got.txt &
```

```task
id: ud-noports
title: Datagrams for nobody
goal: |
  Some UDP datagrams have reached the namespace `server` for ports nothing listens on. Write how many to `~/lab/how-networks-work/udp/noports.txt`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/udp; rm -f /home/learner/lab/how-networks-work/udp/noports.txt
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 type veth peer eth0 netns server
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up
  for p in 4001 4002 4003 4004 4005 4006 4007; do echo x | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:$p 2>/dev/null; done
  i=0; until sudo ip netns exec server nstat -asz UdpNoPorts | grep -q 'UdpNoPorts *7 '; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
hints:
  - 'The kernel counts them for each network namespace.'
  - '`nstat -asz` prints the kernel''s counters, UDP''s among them, run in the namespace with `sudo ip netns exec server`.'
  - 'Or read the `Udp:` lines of `/proc/net/snmp` in it.'
checks:
  - name: noports.txt has the count
    run: |
      cat /home/learner/lab/how-networks-work/udp/noports.txt 2>/dev/null || echo "no noports.txt"
    expect: "7"
solution: |
  sudo ip netns exec server nstat -asz UdpNoPorts | awk '$1 == "UdpNoPorts" {print $2}' > ~/lab/how-networks-work/udp/noports.txt
```

```task
id: ud-big
title: One big datagram
goal: |
  Capture, on `client`'s `eth0`, into `~/lab/how-networks-work/udp/big.pcap`, one UDP datagram from `client` to `10.0.0.2` port 6000 that carries exactly 2000 bytes of data.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/udp; rm -f /home/learner/lab/how-networks-work/udp/big.pcap
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 type veth peer eth0 netns server
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up
hints:
  - '`head -c 2000 /dev/zero` writes 2000 bytes, and `socat - UDP-SENDTO:10.0.0.2:6000` sends what it reads as one datagram.'
  - 'Start `sudo ip netns exec client tcpdump -i eth0 --immediate-mode -w big.pcap udp &` first, and `sudo pkill -x tcpdump` after.'
  - 'A UDP header''s length counts its own 8 bytes too.'
checks:
  - name: big.pcap holds a datagram of 2000 bytes of data to port 6000
    run: |
      tshark -r /home/learner/lab/how-networks-work/udp/big.pcap -Y 'ip.src == 10.0.0.1 && udp.dstport == 6000' -T fields -e udp.length 2>/dev/null | grep -qx 2008 && echo "a datagram of 2000 bytes" || echo "no datagram of 2000 bytes to port 6000 in big.pcap"
    expect: a datagram of 2000 bytes
solution: |
  cd ~/lab/how-networks-work/udp; sudo ip netns exec client tcpdump -i eth0 --immediate-mode -w big.pcap udp 2> /dev/null & sleep 1; head -c 2000 /dev/zero | sudo ip netns exec client socat - UDP-SENDTO:10.0.0.2:6000; sleep 1; sudo pkill -x tcpdump; wait $!
```
