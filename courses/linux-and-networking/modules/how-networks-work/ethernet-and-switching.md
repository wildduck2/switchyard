---
id: ethernet-and-switching
title: "Ethernet and switching"
summary: "Take an Ethernet frame apart: its MAC addresses, its type, its size and the MTU. Read a MAC address bit by bit, tell unicast from multicast and broadcast, and build a switch of three hosts out of a Linux bridge, to watch it learn where each address lives, flood what it does not know, and keep the rest to the ports it is for."
minutes: 45
objectives:
  - Name the fields of an Ethernet frame, which of them a capture shows, and the sizes a frame may have
  - Read a MAC address's two flag bits, and tell a unicast, multicast and broadcast address, and a maker's address from one set locally
  - Say what the MTU counts, and find it with `ip link` and with `ping -M do -s`
  - Explain how a switch learns which port each address is behind, floods what it does not know, and forgets, and read what it learned with `bridge fdb`
sources:
  - title: "IEEE 802.3: Ethernet"
    url: https://standards.ieee.org/ieee/802.3/10422/
  - title: "IEEE Registration Authority: Guidelines for use of EUI, OUI and CID"
    url: https://standards.ieee.org/wp-content/uploads/import/documents/tutorials/eui.pdf
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "bridge(8)"
    url: https://man7.org/linux/man-pages/man8/bridge.8.html
  - title: "veth(4)"
    url: https://man7.org/linux/man-pages/man4/veth.4.html
  - title: "ping(8)"
    url: https://man7.org/linux/man-pages/man8/ping.8.html
  - title: "pcap-filter(7)"
    url: https://www.tcpdump.org/manpages/pcap-filter.7.html
resources:
  - title: "IEEE OUI list"
    url: https://standards-oui.ieee.org/oui/oui.txt
    kind: reference
    note: "Every maker's three-byte prefix, to look up whose card a burnt-in MAC address belongs to."
---

## A frame on the wire

**Ethernet** is the link layer of nearly every wired network, and Wi-Fi hands frames of the same shape to the machine, so that to Linux a wireless card looks like an Ethernet one. A **frame** is what Ethernet sends: a header, a payload and a check, with a little before it that only the cards see:

```figure ethernet-frame
An Ethernet frame, field by field from left to right. The preamble and start delimiter, 8 bytes, which the network card sends and strips, so no capture shows them. The destination MAC address, 6 bytes, who the frame is for. The source MAC address, 6 bytes, who sent it. The EtherType, 2 bytes, what the payload is. The payload, 46 to 1500 bytes: an IP packet or an ARP message, padded to 46 when shorter. The frame check sequence, 4 bytes, a CRC-32 the receiving card checks and strips, so captures leave it out too. A bracket marks what tcpdump -e shows: the 14-byte header and the payload. Under the frame, a MAC address taken apart: 02:00:00:00:00:01, whose first byte 0x02 is 0000 0010 in bits; its lowest bit, 0, means one interface, and 1 means a group, as ff:ff:ff:ff:ff:ff, every interface, is; the bit beside it, 1, means the address was set locally, not burnt in by a maker, whose own addresses begin with the three bytes the IEEE gave it. Beside that, the EtherTypes this module meets: 0x0800 IPv4, 0x0806 ARP, 0x86dd IPv6 and 0x8100 a VLAN tag. And the sizes: 64 to 1518 bytes on the wire without the preamble, and an MTU of 1500, the largest payload.
```

- The **preamble** and **start frame delimiter**, 8 bytes of alternating bits, let the receiving card lock on to the signal. The card makes and strips them.
- The **destination** and **source MAC addresses**, 6 bytes each, say whom the frame is for and who sent it.
- The **EtherType**, 2 bytes, says what the payload is, as *Layers and encapsulation* read.
- The **payload**, 46 to 1500 bytes. A shorter one is padded to 46, which makes every frame at least 64 bytes: long enough, from the days when many hosts shared one cable, for a sender to still be sending when news of a collision with another frame came back.
- The **frame check sequence**, 4 bytes, a CRC-32 of the rest. The receiving card checks it and drops a frame that fails, and hands the rest up without it.

So a capture, which sees what the kernel sees, starts at the destination address and ends with the payload: 14 bytes of header, and 1514 bytes at most.

## Three hosts and a switch

A **switch** joins many hosts into one network: a frame that comes in on one port goes out of the port its destination is behind. Linux has one built in, the **bridge**, a virtual switch whose ports are interfaces. *Bridges* builds them in full; here one stands for every switch. Make four namespaces, three hosts and the switch, and a bridge `br0` in the switch:

```console runnable
$ mkdir -p ~/lab/how-networks-work/ethernet-and-switching; cd ~/lab/how-networks-work/ethernet-and-switching

$ for h in amira bilal lina switch; do sudo ip netns add $h; done

$ sudo ip -n switch link add br0 type bridge
```

Each host gets a cable to its own port on the switch: a veth pair with `eth0` in the host and `port1`, `port2` or `port3` in the switch. **`ip link set PORT master br0`** plugs a port into the bridge:

```console runnable
$ sudo ip -n amira link add eth0 address 02:00:00:00:00:01 type veth peer port1 netns switch

$ sudo ip -n bilal link add eth0 address 02:00:00:00:00:02 type veth peer port2 netns switch

$ sudo ip -n lina link add eth0 address 02:00:00:00:00:03 type veth peer port3 netns switch

$ for p in port1 port2 port3; do sudo ip -n switch link set $p master br0 up; done; sudo ip -n switch link set br0 up

$ n=1; for h in amira bilal lina; do sudo ip -n $h addr add 10.0.0.$n/24 dev eth0; sudo ip -n $h link set eth0 up; n=$((n + 1)); done
```

amira is `10.0.0.1`, bilal `10.0.0.2` and lina `10.0.0.3`, all on one network. The switch has no IP address: it forwards by MAC address, and needs none. **`ip link show`** prints what Ethernet knows of an interface:

```console runnable
$ sudo ip -n amira link show eth0
11: eth0@if12: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:01 brd ff:ff:ff:ff:ff:ff link-netns switch
```

`11:` is the interface's index in its namespace, high because every new namespace starts with a few tunnel devices of its own, and `@if12` is its other end's, in `switch`, which `link-netns` names. In the brackets, `BROADCAST` and `MULTICAST` say it can send to many at once, `UP` that it is turned on, and `LOWER_UP` that the cable is plugged in at both ends. **`mtu 1500`** is the largest payload it sends, which comes back below. `link/ether` is its MAC address, and `brd` the address it sends to when a frame is for everyone. **`bridge link`** lists the switch's ports:

```console runnable
$ sudo bridge -n switch link
12: port1@br0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
13: port2@br0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
14: port3@br0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
```

After the `@` this time is the bridge each port is plugged into, `br0`, and `master br0` says it again. Each is in state `forwarding`: passing frames. `priority` and `cost` are for the spanning tree protocol, which keeps switches joined in a loop from sending a frame round it for ever, and which this bridge has off.

## Reading a MAC address

A **MAC address** is 48 bits, written as six bytes in hexadecimal. The switch's ports were given none, so the kernel made theirs up:

```console runnable
$ sudo ip -n switch -br link show type veth
port1@if11       UP             62:d3:58:82:00:01 <BROADCAST,MULTICAST,UP,LOWER_UP>
port2@if11       UP             ce:38:26:6e:31:40 <BROADCAST,MULTICAST,UP,LOWER_UP>
port3@if11       UP             ae:41:12:f8:25:38 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

**`type veth`** keeps the veth interfaces. Random as they are, each first byte's second digit is `2`, `6`, `a` or `e`. The two lowest bits of the first byte are flags, and those four digits are the ones whose two lowest bits are `10`. **`python3 -c`** prints the first bytes this lesson meets in bits:

```console runnable
$ python3 -c 'for b in 0x02, 0x00, 0x01, 0x33, 0xff: print(f"{b:02x} {b:08b}")'
02 00000010
00 00000000
01 00000001
33 00110011
ff 11111111
```

- The lowest bit, the **I/G bit**, for individual or group: `0` is one interface, a **unicast** address, and `1` a **group**, a **multicast** address that any number of interfaces may listen to. `ff:ff:ff:ff:ff:ff`, all ones, is the **broadcast** address, every interface on the network. `33:33:...` is the start of every IPv6 multicast address, and `01:00:5e:...` of IPv4's.
- The next bit, the **U/L bit**, for universal or local: `0` is an address a maker burnt into a card, whose first three bytes are the **OUI**, the prefix the IEEE gave that maker, and the last three its serial number. `1` is an address someone set locally, as Linux does for a veth, and Docker, QEMU and these lessons do for theirs. No two makers' addresses clash; local ones are only meant to be unique on their own network.

So `02`, `00000010`, is a unicast address set locally, which is why every address in this module starts with it: it can belong to no maker. A first byte of `00` is a maker's unicast address, `01` and `33` start multicast addresses, and `ff` the broadcast one. The kernel draws random addresses with those two bits forced to unicast and local, which leaves the second digit one of the four.

## Watching the switch work

A switch starts out knowing nothing. Each frame teaches it one thing: its **source** address is behind the port it came in on. It keeps what it learns in its **forwarding database**, the FDB, and sends each frame out of the port its destination is behind. A frame for an address it has not learned yet, and every broadcast, it **floods**: out of every port but the one it came in on.

Watch from lina, who will be in none of the conversations. Start a capture there with no filter, and keep it running:

```console runnable
$ sudo ip netns exec lina tcpdump -i eth0 --immediate-mode -w lina.pcap 2> lina.log &
[1] 11093
```

**`bridge fdb show`** prints the forwarding database; `br br0` keeps that bridge's entries, and **`dynamic`** the ones it learned:

```console runnable
$ sudo bridge -n switch fdb show br br0 dynamic
02:00:00:00:00:01 dev port1 master br0
02:00:00:00:00:02 dev port2 master br0
02:00:00:00:00:03 dev port3 master br0
```

It knows all three already, though nobody has pinged anyone: each host said something the moment its link came up, which *Multicast* below reads. Without `dynamic` there are more entries, set when the ports were made: the ports' own addresses and the multicast groups the bridge listens to. Now amira pings bilal:

```console runnable
$ sudo ip netns exec amira ping -c 1 10.0.0.2
PING 10.0.0.2 (10.0.0.2) 56(84) bytes of data.
64 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=0.152 ms

--- 10.0.0.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.152/0.152/0.152/0.000 ms
```

Then make the switch forget, with **`fdb flush`**, and ping again at once:

```console runnable
$ sudo bridge -n switch fdb flush dev br0 dynamic; sudo ip netns exec amira ping -c 1 10.0.0.2
PING 10.0.0.2 (10.0.0.2) 56(84) bytes of data.
64 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=0.095 ms

--- 10.0.0.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.095/0.095/0.095/0.000 ms

$ sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec lina tcpdump -i eth0 --immediate-mode -w lina.pcap 2> lina.log
```

Then read what lina was sent. A filter works when reading a file as well: **`'not ip6'`** keeps all but IPv6:

```console runnable
$ tcpdump -r lina.pcap -nn -t -e 'not ip6'
reading from file lina.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:01 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 10.0.0.2 tell 10.0.0.1, length 28
02:00:00:00:00:01 > 02:00:00:00:00:02, ethertype IPv4 (0x0800), length 98: 10.0.0.1 > 10.0.0.2: ICMP echo request, id 11139, seq 1, length 64
```

Two frames, for two reasons:

- The first ping started with ARP: amira did not know bilal's MAC address, and asked everyone, to `ff:ff:ff:ff:ff:ff`. A broadcast is flooded, so lina got it. bilal's reply, the echo request and its reply each went to one address the switch knew, out of one port, and lina saw none of them.
- The second ping needed no ARP, since amira still knew bilal's address. But the switch had just forgotten where bilal was, so it flooded the echo request, and lina got it though it was addressed to bilal. lina's kernel dropped it: not its address. By then the request had taught the switch amira's port again, so bilal's reply went to amira alone, and taught it bilal's.

On a switched network, a host sees broadcasts, multicasts and the frames its switch has not learned the way for, and nothing else of the others' traffic. That is why a capture on your own machine shows only your own conversations. `length 42` is the ARP frame, 14 bytes of header and 28 of ARP: less than the 60 a real card would pad it to before adding its check. A veth sends it as it is.

## Multicast

What the hosts said when their links came up was IPv6, to **multicast** addresses: groups an interface joins, besides its own address. **`ip maddr`** lists the groups an interface listens to:

```console runnable
$ sudo ip -n lina maddr show dev eth0
11:	eth0
	link  33:33:00:00:00:01
	link  01:00:5e:00:00:01
	link  33:33:ff:00:00:03
	inet  224.0.0.1
	inet6 ff02::1:ff00:3
	inet6 ff02::1
	inet6 ff01::1
```

The `inet` and `inet6` lines are IP group addresses, and each `link` line the MAC address its frames go to. `224.0.0.1`, every IPv4 host on the network, goes to `01:00:5e:00:00:01`: `01:00:5e` and the last bits of the IP address. `ff02::1`, every IPv6 host, goes to `33:33:00:00:00:01`: `33:33` and the last four bytes. `ff02::1:ff00:3` is the group IPv6 asks for lina's own address in, which *IP and ICMP* comes back to. When its link came up, each host announced the groups it joined, to the switch and to anyone listening, and that is what taught the switch its port.

A plain switch floods multicast as it does broadcasts. One that listens in on those announcements learns which ports joined which group, and sends a group's frames to those ports alone.

## How long a switch remembers

A host may move to another port, or leave, so a learned entry lasts only while frames keep confirming it. **`ip -d link show`**, with `-d` for details, shows the bridge's **ageing time**:

```console runnable
$ sudo ip -n switch -d link show br0 | grep -o 'ageing_time [0-9]*'
ageing_time 30000
```

The unit is a hundredth of a second, so 300 seconds: an address not heard from in five minutes is forgotten, and its frames are flooded again until it speaks. A hardware switch's default is the same, from the standard.

## The MTU

The **MTU**, the maximum transmission unit, is the largest payload an interface sends in one frame: 1500 bytes on Ethernet unless set otherwise. It counts the payload alone, the IP packet: with Ethernet's 14-byte header, a full frame is 1514 bytes, and 1518 on the cable with the check. `ping -s` sets how many bytes of data an echo request carries, and **`-M do`** forbids splitting a packet that is too big, so it shows the limit. An ICMP header is 8 bytes and an IP header 20, so 1472 bytes of data is a 1500-byte packet:

```console runnable
$ sudo ip netns exec amira ping -c 1 -M do -s 1472 10.0.0.2
PING 10.0.0.2 (10.0.0.2) 1472(1500) bytes of data.
1480 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=0.049 ms

--- 10.0.0.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.049/0.049/0.049/0.000 ms

$ sudo ip netns exec amira ping -c 1 -M do -s 1473 10.0.0.2
PING 10.0.0.2 (10.0.0.2) 1473(1501) bytes of data.
ping: sendmsg: Message too long

--- 10.0.0.2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

`1472(1500)` is the data and the packet it makes. One byte more, and amira's own kernel refused to send it: `sendmsg`, the call that hands a packet to the kernel, failed with `Message too long`, since the packet would not fit its interface. Without `-M do`, IP would have cut it in two, which *IP and ICMP* shows.

**`ip -s link`** adds the interface's counters: frames and bytes received and sent, and the errors and drops, the first place to look when a link misbehaves:

```console runnable
$ sudo ip -n amira -s link show eth0
11: eth0@if12: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:01 brd ff:ff:ff:ff:ff:ff link-netns switch
    RX:  bytes packets errors dropped  missed   mcast
          3950      29      0       0       0       0
    TX:  bytes packets errors dropped carrier collsns
          2268      10      0       0       0       0
```

`RX` is what came in and `TX` what went out. `carrier` counts the times the cable was lost, and `collsns`, collisions, are from the days when every host on a cable shared it; a switch gives each port a cable of its own, and there are none.

## Cleaning up

Nothing runs in these namespaces now, so deleting them is enough:

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Expecting to capture the others' traffic on a switched network.** A switch sends a host the frames for it, the broadcasts and multicasts, and what it has not learned yet. To see two other hosts talk, capture on one of them, or on the switch.
- **Taking a MAC address's first three bytes for a maker every time.** Only when the U/L bit is `0`. `02`, `52:54:00` from QEMU and the random addresses of veths and containers were set locally, and belong to no maker.
- **Reading the MTU as the frame size.** The MTU counts the payload: 1500 bytes of IP packet make a 1514-byte frame in a capture, and 1518 on the cable.
- **Giving a switch an IP address so that it switches.** It forwards by MAC address, and needs none. An address on a bridge is for the host the bridge is on to use, which *Bridges* shows.
- **Counting a frame of 42 bytes as broken.** On a veth nothing pads it. A real card pads it to 60 after the capture point, and adds its 4-byte check.

## Check yourself

```quiz
id: es-ig
question: "A frame's destination is `01:00:5e:00:00:fb`. What kind of address is that?"
options:
  - text: "A multicast address: the lowest bit of its first byte, `01`, is set"
    correct: true
  - "A unicast address, set by a maker"
  - "The broadcast address"
  - "A unicast address set locally, because it starts with 0"
explain: "`01:00:5e` starts every IPv4 multicast MAC address. Broadcast is the one address with every bit set, `ff:ff:ff:ff:ff:ff`."
```

```quiz
id: es-ul
question: "Which of these MAC addresses was set locally, not burnt in by a maker?"
options:
  - text: "`5a:8e:21:0c:44:9d`"
    correct: true
  - "`00:1b:21:3a:4f:01`"
  - "`3c:22:fb:9a:10:02`"
  - "`f4:5c:89:b1:07:3e`"
explain: "`5a` is `01011010`: its second-lowest bit, U/L, is 1. The others' first bytes, `00`, `3c` and `f4`, have it 0, so their first three bytes name a maker."
```

```quiz
id: es-learn
question: "How does a switch learn which port a host is behind?"
options:
  - text: "From the source address of each frame that comes in on that port"
    correct: true
  - "From the destination address of each frame"
  - "It asks every port with an ARP request"
  - "An administrator writes each address in its table"
explain: "The source of a frame is behind the port it arrived on. Destinations it has not learned yet it floods, out of every other port."
```

```quiz
id: es-flood
question: "lina's capture shows an echo request from amira to bilal, addressed to bilal's MAC address. lina is on the same switch. How did it get there?"
options:
  - text: "The switch did not know which port bilal was behind, and flooded the frame out of every port"
    correct: true
  - "Every echo request is a broadcast"
  - "lina's interface asked for every frame, so the switch sent it a copy"
  - "amira sent it twice, once to each host"
explain: "Until the switch learns bilal's port again, frames for bilal go everywhere. lina's kernel drops them, since they are not for its address."
```

```quiz
id: es-mtu
question: "An interface's MTU is 1500. How many bytes of data can `ping -M do -s N` send in one echo request, at most?"
options:
  - text: "1472: the 1500-byte packet less 20 of IP header and 8 of ICMP header"
    correct: true
  - "1500"
  - "1486: 1500 less the Ethernet header"
  - "1518"
explain: "The MTU is the largest IP packet. The Ethernet header is outside it; the IP and ICMP headers are inside."
```

```quiz
id: es-capture
question: "Why does no capture show a frame's preamble or its frame check sequence?"
options:
  - text: "The network card adds them when it sends and takes them off when it receives, and the kernel never sees them"
    correct: true
  - "tcpdump leaves them out unless it is given `-XX`"
  - "They exist only on Wi-Fi"
  - "The snapshot length is too short for them"
explain: "A capture sees what the kernel hands the card and what the card hands the kernel: from the destination address to the end of the payload."
```

```command
id: es-fdb-cmd
question: "Print the addresses the bridge `br0` has learned, and not those set by hand."
accept:
  - "bridge fdb show br br0 dynamic"
  - "sudo bridge fdb show br br0 dynamic"
pattern: '^(sudo )?bridge fdb (show|list|sh|ls) br br0 dynamic$'
explain: "`br br0` keeps that bridge's entries, and `dynamic` the ones it learned from the frames it saw."
```

## Practice

```task
id: es-kinds
title: Whose address is it
goal: |
  `~/lab/how-networks-work/ethernet-and-switching/macs.txt` lists seven MAC addresses. Write `kinds.txt` in the same folder: each address in the same order, a space, and its kind, one of `broadcast`, `multicast`, `local` for a unicast address set locally, or `global` for a unicast address a maker set.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/ethernet-and-switching; cd /home/learner/lab/how-networks-work/ethernet-and-switching || exit 1; rm -f kinds.txt
  printf '%s\n' ff:ff:ff:ff:ff:ff 52:54:00:12:34:56 00:1a:2b:3c:4d:5e 33:33:00:00:00:01 3c:22:fb:01:02:03 02:42:ac:11:00:02 01:00:5e:00:00:fb > macs.txt
hints:
  - 'Write the first byte of each in bits: the lowest bit says one interface or a group, the one beside it a maker''s address or a local one.'
  - 'Broadcast is the one address with every bit set. A group address is multicast, whatever its other bit.'
  - '`python3 -c ''print(f"{0x52:08b}")''` prints a byte in bits.'
checks:
  - name: kinds.txt names each address's kind, in order
    run: |
      cat /home/learner/lab/how-networks-work/ethernet-and-switching/kinds.txt 2>/dev/null || echo "no kinds.txt"
    expect: |
      ff:ff:ff:ff:ff:ff broadcast
      52:54:00:12:34:56 local
      00:1a:2b:3c:4d:5e global
      33:33:00:00:00:01 multicast
      3c:22:fb:01:02:03 global
      02:42:ac:11:00:02 local
      01:00:5e:00:00:fb multicast
solution: |
  cd ~/lab/how-networks-work/ethernet-and-switching && while read m; do b=$((0x${m%%:*})); if [ $m = ff:ff:ff:ff:ff:ff ]; then k=broadcast; elif [ $((b & 1)) = 1 ]; then k=multicast; elif [ $((b & 2)) = 2 ]; then k=local; else k=global; fi; echo "$m $k"; done < macs.txt > kinds.txt
```

```task
id: es-switch
title: A switch of your own
goal: |
  Build a switch: a namespace `sw` with a bridge `br0` in it, and two hosts, namespaces `h1` and `h2`. Join `h1`'s `eth0` to a port named `p1` and `h2`'s `eth0` to a port `p2`, both plugged into `br0`. Give `h1` the address `10.8.0.1/24` and `h2` `10.8.0.2/24`, and bring everything up, so that `h1` can ping `h2`.
setup: |
  for n in sw h1 h2; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done; true
hints:
  - '`sudo ip -n sw link add br0 type bridge` makes the bridge; it starts down, like every interface.'
  - '`sudo ip -n h1 link add eth0 type veth peer p1 netns sw` makes the cable, and `sudo ip -n sw link set p1 master br0 up` plugs it in.'
  - 'Each host''s `eth0` needs its address and `up`.'
checks:
  - name: p1 and p2 are ports of br0 in sw
    run: |
      sudo ip -n sw -o link show master br0 2>/dev/null | awk -F': ' '{print $2}' | cut -d@ -f1 | sort | paste -sd ' '
    expect: p1 p2
  - name: h1 reaches 10.8.0.2 through the switch
    run: |
      sudo ip netns exec h1 ping -c 1 -W 2 10.8.0.2 > /dev/null 2>&1 && echo "10.8.0.2 answers" || echo "10.8.0.2 does not answer"
    expect: 10.8.0.2 answers
  - name: the switch has learned each host behind its port
    run: |
      sudo ip netns exec h1 ping -c 1 -W 2 10.8.0.2 > /dev/null 2>&1
      for n in 1 2; do m=$(sudo ip -n h$n -br link show eth0 2>/dev/null | awk '{print $3}'); sudo bridge -n sw fdb show br br0 dynamic 2>/dev/null | grep -q "^$m dev p$n " && echo "h$n is behind p$n" || echo "h$n is not learned behind p$n"; done
    expect: |
      h1 is behind p1
      h2 is behind p2
solution: |
  for n in sw h1 h2; do sudo ip netns add $n; done; sudo ip -n sw link add br0 type bridge && sudo ip -n h1 link add eth0 type veth peer p1 netns sw && sudo ip -n h2 link add eth0 type veth peer p2 netns sw && for p in p1 p2; do sudo ip -n sw link set $p master br0 up; done; sudo ip -n sw link set br0 up; sudo ip -n h1 addr add 10.8.0.1/24 dev eth0; sudo ip -n h2 addr add 10.8.0.2/24 dev eth0; sudo ip -n h1 link set eth0 up; sudo ip -n h2 link set eth0 up
```

```task
id: es-largest
title: The largest ping
goal: |
  The namespaces `amira` and `bilal` are joined by a cable, at `10.0.0.1` and `10.0.0.2`, whose MTU is not 1500. Find the most data, in bytes, that `ping -M do -s N` from `amira` can send to `10.0.0.2` and get an answer for, and write that number to `~/lab/how-networks-work/ethernet-and-switching/largest.txt`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/ethernet-and-switching; rm -f /home/learner/lab/how-networks-work/ethernet-and-switching/largest.txt
  for n in amira bilal; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add amira; sudo ip netns add bilal
  sudo ip -n amira link add eth0 address 02:00:00:00:00:01 mtu 1380 type veth peer eth0 netns bilal address 02:00:00:00:00:02 mtu 1380
  sudo ip -n amira addr add 10.0.0.1/24 dev eth0; sudo ip -n bilal addr add 10.0.0.2/24 dev eth0
  sudo ip -n amira link set eth0 up; sudo ip -n bilal link set eth0 up
hints:
  - '`sudo ip -n amira link show eth0` names the MTU.'
  - 'The MTU is the largest IP packet; an echo request has 20 bytes of IP header and 8 of ICMP header in it.'
  - '`sudo ip netns exec amira ping -c 1 -M do -s N 10.0.0.2` tries one size.'
checks:
  - name: largest.txt has the most data one echo request can carry
    run: |
      cat /home/learner/lab/how-networks-work/ethernet-and-switching/largest.txt 2>/dev/null || echo "no largest.txt"
    expect: "1352"
solution: |
  echo 1352 > ~/lab/how-networks-work/ethernet-and-switching/largest.txt
```
