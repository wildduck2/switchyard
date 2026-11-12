---
id: tcp
title: "TCP"
summary: "Open a TCP connection between two namespaces and read it packet by packet: the three-way handshake and the options it agrees, the sequence and acknowledgement numbers that count every byte, the window, the flags, the four-packet goodbye and the TIME-WAIT after it, and the reset a closed port answers with."
minutes: 45
objectives:
  - Say what TCP gives a program that IP does not, and what it costs
  - Read a three-way handshake in a capture, and the MSS, window scale, SACK and timestamp options it agrees
  - Follow sequence and acknowledgement numbers, relative and absolute, and count the bytes each side sent from them
  - Read TCP's flags, its header field by field, and the window
  - Explain a connection's close, TIME-WAIT, and the reset a closed port sends
sources:
  - title: "RFC 9293: Transmission Control Protocol (TCP)"
    url: https://www.rfc-editor.org/rfc/rfc9293
  - title: "RFC 7323: TCP Extensions for High Performance"
    url: https://www.rfc-editor.org/rfc/rfc7323
  - title: "RFC 2018: TCP Selective Acknowledgment Options"
    url: https://www.rfc-editor.org/rfc/rfc2018
  - title: "tcpdump(1)"
    url: https://www.tcpdump.org/manpages/tcpdump.1.html
  - title: "tshark(1)"
    url: https://www.wireshark.org/docs/man-pages/tshark.html
  - title: "nc(1), OpenBSD netcat"
    url: https://man.openbsd.org/nc.1
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
resources:
  - title: "Wireshark: TCP analysis"
    url: https://www.wireshark.org/docs/wsug_html_chunked/ChAdvTCPAnalysis.html
    kind: docs
    note: "What every bracketed line tshark adds to a TCP segment means: retransmissions, duplicate ACKs, window full and more."
---

## What TCP adds

IP delivers packets, one at a time, and promises nothing: a packet may be lost, arrive twice, or arrive after one sent later. **TCP**, the Transmission Control Protocol, builds on it what most programs want: a **connection**, a stream of bytes each way that arrives complete and in order. It numbers every byte it sends, the receiver says which bytes it has, and whatever is not acknowledged in time is sent again. A web page, an SSH session, a mail, a database query all ride on it.

Make two hosts, `client` at `10.0.0.1` and `server` at `10.0.0.2`, as *Layers and encapsulation* did:

```console runnable
$ mkdir -p ~/lab/how-networks-work/tcp; cd ~/lab/how-networks-work/tcp

$ sudo ip netns add client; sudo ip netns add server

$ sudo ip -n client link add eth0 address 02:00:00:00:00:01 type veth peer eth0 netns server address 02:00:00:00:00:02

$ sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0

$ sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up; sudo ip netns exec client ping -c 1 -q 10.0.0.2 > /dev/null
```

The ping, its output thrown away, lets ARP find the server's MAC address now, so that it stays out of the capture.

## A conversation

**`nc`**, netcat, connects a program's input and output to the network. **`nc -l`** listens instead: it waits for a connection on an address and port, and prints what arrives. Start a capture, and a listener on port 9000 in `server`. **`-d`** stops the listener reading the terminal, which a job in the background must not:

```console runnable
$ sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w tcp.pcap tcp 2> tcp.log &
[1] 16945

$ sudo ip netns exec server nc -d -l 10.0.0.2 9000 > got.txt &
[2] 16958

$ sudo ip netns exec server ss -tln
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    1                                         10.0.0.2:9000                                    0.0.0.0:*
```

**`ss -tln`** lists the TCP sockets that listen, which *Ports and sockets* reads in full: `nc` waits on `10.0.0.2:9000`. Now send it a line from `client`. **`-N`** has `nc` close its side of the connection when its input ends, and the `sleep` keeps the input open a second, so that the goodbye comes a second after the hello:

```console runnable
$ (echo hello; sleep 1) | sudo ip netns exec client nc -N 10.0.0.2 9000
[2]+  Done                       sudo ip netns exec server nc -d -l 10.0.0.2 9000 > got.txt

$ cat got.txt
hello
```

The listener got the line, and ended when the connection did. Here is all of it:

```console runnable
$ tcpdump -r tcp.pcap -nn
reading from file tcp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12:03:58.724674 IP 10.0.0.1.42314 > 10.0.0.2.9000: Flags [S], seq 635355749, win 64240, options [mss 1460,sackOK,TS val 657717029 ecr 0,nop,wscale 7], length 0
12:03:58.724757 IP 10.0.0.2.9000 > 10.0.0.1.42314: Flags [S.], seq 2460381271, ack 635355750, win 65160, options [mss 1460,sackOK,TS val 2867107714 ecr 657717029,nop,wscale 7], length 0
12:03:58.724793 IP 10.0.0.1.42314 > 10.0.0.2.9000: Flags [.], ack 1, win 502, options [nop,nop,TS val 657717030 ecr 2867107714], length 0
12:03:58.724886 IP 10.0.0.1.42314 > 10.0.0.2.9000: Flags [P.], seq 1:7, ack 1, win 502, options [nop,nop,TS val 657717030 ecr 2867107714], length 6
12:03:58.724892 IP 10.0.0.2.9000 > 10.0.0.1.42314: Flags [.], ack 7, win 510, options [nop,nop,TS val 2867107714 ecr 657717030], length 0
12:03:59.716517 IP 10.0.0.1.42314 > 10.0.0.2.9000: Flags [F.], seq 7, ack 1, win 502, options [nop,nop,TS val 657718021 ecr 2867107714], length 0
12:03:59.716662 IP 10.0.0.2.9000 > 10.0.0.1.42314: Flags [F.], seq 1, ack 8, win 510, options [nop,nop,TS val 2867108706 ecr 657718021], length 0
12:03:59.716682 IP 10.0.0.1.42314 > 10.0.0.2.9000: Flags [.], ack 2, win 502, options [nop,nop,TS val 657718022 ecr 2867108706], length 0
```

Eight segments, as TCP calls its packets, to carry six bytes. `10.0.0.1.42314` is the client's address and port: a program that connects gets a port the kernel picks, an **ephemeral port**, and the server's is the one it listens on. **`Flags`** are the bits that say what a segment is for:

| tcpdump | Flag | Means |
|---|---|---|
| `S` | SYN | synchronise: start a connection, and here is my first sequence number |
| `.` | ACK | the acknowledgement number is valid; set on every segment after the first |
| `P` | PSH | push: hand this to the program now, do not wait for more |
| `F` | FIN | finish: I have nothing more to send |
| `R` | RST | reset: this connection does not exist, or is over at once |
| `U`, `E`, `W` | URG, ECE, CWR | urgent data, and two for congestion signals from routers |

## The handshake

The first three segments are the **three-way handshake**, and no data moves until it is done:

1. The client sends **SYN**, `[S]`, with its first sequence number, `635355749`.
2. The server answers **SYN-ACK**, `[S.]`: its own first sequence number, `2460381271`, and `ack 635355750`, the client's number plus one: "I have your SYN, send me what comes next."
3. The client sends **ACK**, `[.]`, acknowledging the server's SYN the same way. Both ends are now `ESTABLISHED`.

Each side's first number, its **initial sequence number**, is chosen at random, so that a stray segment from an older connection, or one an attacker made up, is unlikely to fall inside the numbers in use. That is why tcpdump switches to **relative** numbers after the handshake: `ack 1` is the server's number plus one. **`-S`** prints them absolute:

```console runnable
$ tcpdump -r tcp.pcap -nn -S -c 5 | cut -d, -f1-3
reading from file tcp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12:03:58.724674 IP 10.0.0.1.42314 > 10.0.0.2.9000: Flags [S], seq 635355749, win 64240
12:03:58.724757 IP 10.0.0.2.9000 > 10.0.0.1.42314: Flags [S.], seq 2460381271, ack 635355750
12:03:58.724793 IP 10.0.0.1.42314 > 10.0.0.2.9000: Flags [.], ack 2460381272, win 502
12:03:58.724886 IP 10.0.0.1.42314 > 10.0.0.2.9000: Flags [P.], seq 635355750:635355756, ack 2460381272
12:03:58.724892 IP 10.0.0.2.9000 > 10.0.0.1.42314: Flags [.], ack 635355756, win 510
```

`cut -d, -f1-3` keeps each line up to its third comma. The two SYNs also carry **options**, by which the two ends agree how to talk:

- **`mss 1460`**, the maximum segment size: the most data this end will take in one segment, its MTU less 20 bytes of IP header and 20 of TCP header.
- **`sackOK`**, selective acknowledgement permitted: when segments go missing, the receiver may say which later ones it has, so that only the missing ones are sent again.
- **`TS val 657717029 ecr 0`**, timestamps: each end stamps its segments with a clock value, and echoes back (`ecr`) the last it received, which measures the round trip and tells old segments from new.
- **`wscale 7`**, window scale: multiply the window, below, by 2 to the 7, 128.
- **`nop`**, no operation: one byte of padding, so that the options end on a 4-byte boundary.

## Counting bytes

After the handshake, sequence numbers count bytes. The client's data segment says **`seq 1:7`**, `length 6`: bytes 1 to 6 of its stream, `hello` and a newline, and the next byte will be 7. The server's answer, **`ack 7`**, says it has everything before byte 7. An ACK acknowledges every byte before its number at once, so one ACK can cover many segments, and a segment whose bytes are not acknowledged in time is sent again; *Loss and retransmission* watches that happen.

A SYN and a FIN each count as one byte, though they carry none. So the client's FIN is `seq 7`, the server acknowledges it with `ack 8`, and the client's last ACK, `ack 2`, covers the server's FIN, after a SYN and no data. From the final numbers, either side's bytes can be counted: the ack the other side sent last, less 2.

## The header

tshark prints a segment's header field by field with **`-O tcp`**, which details TCP and summarises the layers below it. The first segment, the client's SYN:

```console runnable
$ tshark -r tcp.pcap -O tcp -c 1
Frame 1: Packet, 74 bytes on wire (592 bits), 74 bytes captured (592 bits)
Ethernet II, Src: 02:00:00:00:00:01 (02:00:00:00:00:01), Dst: 02:00:00:00:00:02 (02:00:00:00:00:02)
Internet Protocol Version 4, Src: 10.0.0.1, Dst: 10.0.0.2
Transmission Control Protocol, Src Port: 42314, Dst Port: 9000, Seq: 0, Len: 0
    Source Port: 42314
    Destination Port: 9000
    [Stream index: 0]
    [Stream Packet Number: 1]
    [Conversation completeness: Incomplete (0)]
        ..0. .... = RST: Absent
        ...0 .... = FIN: Absent
        .... 0... = Data: Absent
        .... .0.. = ACK: Absent
        .... ..0. = SYN-ACK: Absent
        .... ...0 = SYN: Absent
        [Completeness Flags: [ Null ]]
    [TCP Segment Len: 0]
    Sequence Number: 0    (relative sequence number)
    Sequence Number (raw): 635355749
    [Next Sequence Number: 1    (relative sequence number)]
    Acknowledgment Number: 0
    Acknowledgment number (raw): 0
    1010 .... = Header Length: 40 bytes (10)
    Flags: 0x002 (SYN)
        000. .... .... = Reserved: Not set
        ...0 .... .... = Accurate ECN: Not set
        .... 0... .... = Congestion Window Reduced: Not set
        .... .0.. .... = ECN-Echo: Not set
        .... ..0. .... = Urgent: Not set
        .... ...0 .... = Acknowledgment: Not set
        .... .... 0... = Push: Not set
        .... .... .0.. = Reset: Not set
        .... .... ..1. = Syn: Set
            [Expert Info (Chat/Sequence): Connection establish request (SYN): server port 9000]
                [Connection establish request (SYN): server port 9000]
                [Severity level: Chat]
                [Group: Sequence]
        .... .... ...0 = Fin: Not set
        [TCP Flags: ··········S·]
    Window: 64240
    [Calculated window size: 64240]
    Checksum: 0x1431 [unverified]
    [Checksum Status: Unverified]
    Urgent Pointer: 0
    Options: (20 bytes), Maximum segment size, SACK permitted, Timestamps, No-Operation (NOP), Window scale
        TCP Option - Maximum segment size: 1460 bytes
            Kind: Maximum Segment Size (2)
            Length: 4
            MSS Value: 1460
        TCP Option - SACK permitted
            Kind: SACK Permitted (4)
            Length: 2
        TCP Option - Timestamps: TSval 657717029, TSecr 0
            Kind: Time Stamp Option (8)
            Length: 10
            Timestamp value: 657717029
            Timestamp echo reply: 0
        TCP Option - No-Operation (NOP)
            Kind: No-Operation (1)
        TCP Option - Window scale: 7 (multiply by 128)
            Kind: Window Scale (3)
            Length: 3
            Shift count: 7
            [Multiplier: 128]
    [Timestamps]
        [Time since first frame in this TCP stream: 0.000000000 seconds]
        [Time since previous frame in this TCP stream: 0.000000000 seconds]
    [Client Contiguous Streams: 0]
    [Server Contiguous Streams: 1]
```

Lines in square brackets, and the six under `Conversation completeness`, are tshark's own analysis, not bytes in the segment: the stream it belongs to, which steps of a conversation it has seen, and the next sequence number to expect. The rest is the header, 20 bytes and the options:

| Field | Size | Here |
|---|---|---|
| Source port, destination port | 2 bytes each | `42314`, `9000` |
| Sequence number | 4 bytes | relative `0`, raw `635355749` |
| Acknowledgement number | 4 bytes | `0`: no ACK flag yet, so it means nothing |
| Header length | 4 bits | `1010`, 10 words of 4 bytes: 40, the 20 of the header and 20 of options |
| Flags | 12 bits | `0x002`, SYN alone; the bits are printed one by one |
| Window | 2 bytes | `64240` |
| Checksum | 2 bytes | `0x1431`, over the header, the data, and the IP addresses |
| Urgent pointer | 2 bytes | `0`: no urgent data |
| Options | up to 40 bytes | MSS, SACK permitted, timestamps, a NOP and window scale, with the kind and length of each |

tshark leaves the checksum `[unverified]`: Linux leaves checksums for the network card to fill in, and on a veth, where there is no card, nobody does, since the receiver is the same kernel and trusts it. A capture on a real machine's sender shows the same, which *Link statistics* explains.

## The window

The **window** is how many more bytes the receiver has room for. A sender may have that many bytes out unacknowledged and no more, so a slow receiver slows the sender down: TCP's **flow control**. The SYN's `win 64240` is a plain number, since scaling starts only after the handshake. After it, `win 502` is in units of 128, as `wscale 7` agreed: 64256 bytes. A window of 0 says "stop, my buffer is full", and the sender waits until a new window opens. How fast a sender may go without overrunning the network between them is the separate matter of congestion control, which *Congestion control* compares.

## Closing

Each side closes its own direction. The client's input ended, so it sent **FIN**, `[F.]`: nothing more from me. The server's `nc` saw the end of the stream and exited, and closing its socket sent the server's FIN, which acknowledged the client's at the same time, `ack 8`. The client's last ACK, `ack 2`, finished it. Four steps, three segments here, since the server's ACK rode on its FIN.

A side that has sent its FIN can still receive: a **half-closed** connection, which is what `nc -N` makes when it has sent everything and waits for the answer. And the side that sent the first FIN does not forget the connection at once:

```console runnable
$ sudo ip netns exec client ss -tano
State                   Recv-Q               Send-Q                             Local Address:Port                              Peer Address:Port
TIME-WAIT               0                    0                                       10.0.0.1:42314                                 10.0.0.2:9000                timer:(timewait,58sec,0)
```

**`-a`** lists sockets in every state and **`-o`** their timers. **TIME-WAIT** lasts 60 seconds on Linux: long enough that any segment of this connection still wandering the network has died before the same two addresses and ports may make a new one, which would otherwise take it for its own. A busy client that opens many short connections collects thousands of these; they cost little, and they are not a fault.

## A closed port

Connect to a port nothing listens on. **`-z`** has `nc` connect and close at once, without sending anything, and **`-v`** says what happened:

```console runnable
$ sudo ip netns exec client nc -z -v -w 1 10.0.0.2 9001
nc: connect to 10.0.0.2 port 9001 (tcp) failed: Connection refused

$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec client tcpdump -i eth0 --immediate-mode -U -w tcp.pcap tcp 2> tcp.log

$ tcpdump -r tcp.pcap -nn 'port 9001'
reading from file tcp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12:04:01.539086 IP 10.0.0.1.43918 > 10.0.0.2.9001: Flags [S], seq 2396619149, win 64240, options [mss 1460,sackOK,TS val 657719844 ecr 0,nop,wscale 7], length 0
12:04:01.539106 IP 10.0.0.2.9001 > 10.0.0.1.43918: Flags [R.], seq 0, ack 2396619150, win 0, length 0
```

The server's kernel answered the SYN with **RST**, `[R.]`: there is no such connection. `Connection refused` is how a program hears of it. A firewall that drops the SYN instead sends nothing, and the client tries again and again, for about two minutes, before it says `Connection timed out`: refused means the host is there and the port closed, timed out means nobody answered at all.

## TCP's states

`ss` names the state each connection is in. The ones it shows most:

| State | Means |
|---|---|
| `LISTEN` | a server waits for connections |
| `SYN-SENT` | a client sent its SYN and waits for the SYN-ACK |
| `SYN-RECV` | a server answered a SYN and waits for the last ACK |
| `ESTAB` | the connection is open, and data moves |
| `FIN-WAIT-1`, `FIN-WAIT-2` | this side sent its FIN, and waits for its ACK, then for the other's FIN |
| `CLOSE-WAIT` | the other side sent its FIN, and this side's program has not closed yet |
| `LAST-ACK` | this side sent its FIN after the other's, and waits for the ACK |
| `TIME-WAIT` | this side closed first, and waits 60 seconds |

Many sockets stuck in `CLOSE-WAIT` mean a program that does not close its connections; many in `SYN-SENT` a server that does not answer.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Reading tcpdump's relative numbers as the real ones.** After the handshake, `seq 1:7` and `ack 1` count from each side's initial number. `-S` shows what is in the segment.
- **Forgetting that SYN and FIN count.** Each takes one sequence number, so a connection that carried 6 bytes ends with numbers 2 past them.
- **Reading a small window as small.** After the handshake the window is scaled: `win 502` with `wscale 7` is 64256 bytes.
- **Treating TIME-WAIT as a leak.** It is the closing side waiting out old segments, and it ends by itself after 60 seconds.
- **Reading `Connection refused` and `Connection timed out` as one.** Refused is an RST: the host answered, and nothing listens. Timed out is silence: no host, or a firewall dropping the SYN.

## Check yourself

```quiz
id: tc-handshake
question: "Which three segments open a TCP connection, in order?"
options:
  - text: "SYN from the client, SYN-ACK from the server, ACK from the client"
    correct: true
  - "SYN from the client, ACK from the server, FIN from the client"
  - "SYN from the client, SYN from the server, data from the client"
  - "ACK from the client, SYN-ACK from the server, SYN from the client"
explain: "Each side sends its SYN with its initial sequence number, and each acknowledges the other's. The server's SYN and ACK ride in one segment."
```

```quiz
id: tc-seq
question: "A client's segment says `seq 101:251`. What does the server's ACK for it say?"
options:
  - text: "`ack 251`"
    correct: true
  - "`ack 250`"
  - "`ack 150`"
  - "`ack 102`"
explain: "The segment carried bytes 101 to 250. An ACK names the next byte it expects, 251, and acknowledges everything before it."
```

```quiz
id: tc-random
question: "Why does each side start its sequence numbers at a random value?"
options:
  - text: "So that segments from an older connection, or forged ones, are unlikely to fit the numbers in use"
    correct: true
  - "So that both sides never use the same number"
  - "To encrypt the data"
  - "Because the numbers count time, not bytes"
explain: "A segment is accepted only if its numbers fall inside the window the receiver expects. A guessable start would make that easy to hit."
```

```quiz
id: tc-window
question: "After the handshake a segment says `win 300`, and the handshake agreed `wscale 7`. How many bytes may its receiver take?"
options:
  - text: "38400"
    correct: true
  - "300"
  - "2100"
  - "65535"
explain: "300 times 2 to the 7, 128. The window field has 16 bits, and the scale lets it name buffers far bigger than 64 KiB."
```

```quiz
id: tc-rst
question: "A client's SYN to port 9001 is answered with `[R.]`. What does the client's program see?"
options:
  - text: "Connection refused: the host is there, and nothing listens on the port"
    correct: true
  - "Connection timed out"
  - "No route to host"
  - "A connection that opens and closes at once"
explain: "An RST to a SYN is a refusal. A timeout is the silence of a missing host, or of a firewall that drops the SYN."
```

```quiz
id: tc-timewait
question: "Which side of a connection ends up in TIME-WAIT?"
options:
  - text: "The side that sent the first FIN"
    correct: true
  - "The server, always"
  - "The side that received the first FIN"
  - "Both sides, for 60 seconds each"
explain: "The side that closes first waits; the other goes through CLOSE-WAIT and LAST-ACK and is done when its FIN is acknowledged."
```

```command
id: tc-abs-cmd
question: "Read `tcp.pcap` with tcpdump, printing port numbers, and sequence numbers as the segments carry them instead of relative ones."
accept:
  - "tcpdump -r tcp.pcap -nn -S"
  - "tcpdump -nn -S -r tcp.pcap"
pattern: '^tcpdump( -r tcp\.pcap| -nn| -S| -n)+$'
explain: "`-S` prints absolute sequence and acknowledgement numbers, and `-nn` keeps addresses and ports as numbers."
```

## Practice

```task
id: tc-open
title: The open port
goal: |
  `server`, at `10.0.0.2`, listens on one TCP port from 7001 to 7010. From `client`, find which, and write its number to `~/lab/how-networks-work/tcp/open.txt`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/tcp; rm -f /home/learner/lab/how-networks-work/tcp/open.txt
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 type veth peer eth0 netns server
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up
  sudo setsid -f ip netns exec server nc -d -k -l 10.0.0.2 7007 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec server ss -Htln 'sport = :7007' | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
hints:
  - 'A closed port answers a SYN with RST, which `nc` reports as `Connection refused`.'
  - '`nc -z -v -w 1 10.0.0.2 PORT` tries one port without sending anything.'
  - '`for p in $(seq 7001 7010); do sudo ip netns exec client nc -z -w 1 10.0.0.2 $p && echo $p; done` tries them all.'
checks:
  - name: open.txt names the port server listens on
    run: |
      cat /home/learner/lab/how-networks-work/tcp/open.txt 2>/dev/null || echo "no open.txt"
    expect: "7007"
solution: |
  for p in $(seq 7001 7010); do sudo ip netns exec client nc -z -w 1 10.0.0.2 $p 2> /dev/null && echo $p; done > ~/lab/how-networks-work/tcp/open.txt
```

```task
id: tc-isn
title: The first number
goal: |
  `server`, at `10.0.0.2`, listens on TCP port 7000. Capture, on `client`'s `eth0`, a connection from `client` to it, into `~/lab/how-networks-work/tcp/hs.pcap`. Then write the client's initial sequence number, as its SYN carries it, not tcpdump's relative one, to `isn.txt` in the same folder.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/tcp; rm -f /home/learner/lab/how-networks-work/tcp/hs.pcap /home/learner/lab/how-networks-work/tcp/isn.txt
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 type veth peer eth0 netns server
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up
  sudo setsid -f ip netns exec server nc -d -k -l 10.0.0.2 7000 < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec server ss -Htln 'sport = :7000' | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
hints:
  - 'Start `sudo ip netns exec client tcpdump -i eth0 --immediate-mode -w hs.pcap tcp &`, connect with `nc -z`, then `sudo pkill -x tcpdump`.'
  - '`tcpdump -r hs.pcap -nn -S` prints the numbers as the segments carry them.'
  - 'The client''s SYN is the segment with `Flags [S]`, and its number is after `seq`.'
checks:
  - name: hs.pcap holds a SYN from client to port 7000
    run: |
      tshark -r /home/learner/lab/how-networks-work/tcp/hs.pcap -Y 'ip.src == 10.0.0.1 && tcp.dstport == 7000 && tcp.flags.syn == 1 && tcp.flags.ack == 0' 2>/dev/null | grep -q . && echo "a SYN to port 7000" || echo "no SYN to port 7000 in hs.pcap"
    expect: a SYN to port 7000
  - name: isn.txt has that SYN's sequence number
    run: |
      D=/home/learner/lab/how-networks-work/tcp
      want=$(tshark -r $D/hs.pcap -Y 'ip.src == 10.0.0.1 && tcp.dstport == 7000 && tcp.flags.syn == 1 && tcp.flags.ack == 0' -T fields -e tcp.seq_raw 2>/dev/null | head -n 1)
      [ -n "$want" ] || { echo "no SYN to read"; exit 0; }
      [ "$(tr -d ' \n' < $D/isn.txt 2>/dev/null)" = "$want" ] && echo "the number matches" || echo "isn.txt does not have $want"
    expect: the number matches
solution: |
  cd ~/lab/how-networks-work/tcp; sudo ip netns exec client tcpdump -i eth0 --immediate-mode -w hs.pcap tcp 2> /dev/null & sleep 1; sudo ip netns exec client nc -z 10.0.0.2 7000; sleep 1; sudo pkill -x tcpdump; wait $!; tcpdump -r hs.pcap -nn -S 'tcp[tcpflags] == tcp-syn' 2> /dev/null | grep -o 'seq [0-9]*' | cut -d' ' -f2 > isn.txt
```

```task
id: tc-bytes
title: Who said how much
goal: |
  `~/lab/how-networks-work/tcp/conv.pcap` holds one TCP connection, from `10.0.9.1` to port 7100 on `10.0.9.2`, from its handshake to its close. Write to `bytes.txt` in that folder how many bytes of data the client sent, and on the next line how many the server sent.
setup: |
  D=/home/learner/lab/how-networks-work/tcp
  mkdir -p $D; cd $D || exit 1; rm -f bytes.txt
  # a capture made before is kept while it still holds both FINs: a new one would differ in every number
  [ "$(tshark -r conv.pcap -Y 'tcp.flags.fin == 1' 2>/dev/null | wc -l)" -ge 2 ] && exit 0
  rm -f conv.pcap
  for n in bc bs; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add bc; sudo ip netns add bs
  sudo ip -n bc link add eth0 type veth peer eth0 netns bs
  sudo ip -n bc addr add 10.0.9.1/24 dev eth0; sudo ip -n bs addr add 10.0.9.2/24 dev eth0
  sudo ip -n bc link set eth0 up; sudo ip -n bs link set eth0 up
  log=$(mktemp)
  sudo ip netns exec bs python3 -c 'import socket; s = socket.create_server(("10.0.9.2", 7100)); c, _ = s.accept(); c.recv(4096); c.sendall(b"x" * 1234); c.close()' > /dev/null 2>&1 &
  sudo ip netns exec bc tcpdump -i eth0 --immediate-mode -U -w conv.pcap 'tcp port 7100' > /dev/null 2> $log &
  i=0; until grep -q listening $log && sudo ip netns exec bs ss -Htln 'sport = :7100' | grep -q .; do i=$((i + 1)); [ $i -gt 100 ] && break; sleep 0.1; done
  head -c 77 /dev/zero | sudo ip netns exec bc nc 10.0.9.2 7100 > /dev/null
  i=0; until [ "$(tcpdump -r conv.pcap 'tcp[tcpflags] & tcp-fin != 0' 2>/dev/null | wc -l)" -ge 2 ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns pids bc | xargs -r sudo kill
  i=0; while [ -n "$(sudo ip netns pids bc)" ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  sudo ip netns pids bs | xargs -r sudo kill -9
  sudo ip netns delete bc; sudo ip netns delete bs; rm -f $log
hints:
  - '`tcpdump -r conv.pcap -nn` names the `length` of what each segment carries.'
  - 'Or read the numbers: the `ack` a side sends last counts every byte it received, plus one for the SYN and one for the FIN.'
  - '`tshark -r conv.pcap -q -z conv,tcp` sums frames, headers and all, so it is not the answer.'
checks:
  - name: bytes.txt has the client's bytes, then the server's
    run: |
      cat /home/learner/lab/how-networks-work/tcp/bytes.txt 2>/dev/null || echo "no bytes.txt"
    expect: |
      77
      1234
solution: |
  cd ~/lab/how-networks-work/tcp && for s in 10.0.9.1 10.0.9.2; do tshark -r conv.pcap -Y "ip.src == $s" -T fields -e tcp.len | awk '{n += $1} END {print n}'; done > bytes.txt
```
