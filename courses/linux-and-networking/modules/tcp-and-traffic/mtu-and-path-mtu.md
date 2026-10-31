---
id: mtu-and-path-mtu
title: "MTU and path MTU"
summary: "Build a path with a smaller link in the middle and find its MTU with `tracepath` and `ping -M do`, read the MTU a host has learned in the route cache, and watch TCP learn it from an ICMP message. Then block that message with a firewall, see downloads hang while small requests work, and fix the black hole three ways: let the ICMP through, clamp the MSS on a router, and let TCP probe."
minutes: 45
objectives:
  - Say what the MTU and the MSS are, and how they relate, with and without TCP options
  - Find the smallest MTU on a path with `tracepath` and with `ping -M do -s`
  - Explain path MTU discovery, and read what a host has learned with `ip route get`
  - Recognise a path MTU black hole from its symptoms, and find the ICMP that is missing
  - Fix a black hole by letting ICMP through, by clamping the MSS with nftables, and with `tcp_mtu_probing`
sources:
  - title: "RFC 1191: Path MTU Discovery"
    url: https://www.rfc-editor.org/rfc/rfc1191.html
  - title: "RFC 8201: Path MTU Discovery for IP version 6"
    url: https://www.rfc-editor.org/rfc/rfc8201.html
  - title: "RFC 4821: Packetization Layer Path MTU Discovery"
    url: https://www.rfc-editor.org/rfc/rfc4821.html
  - title: "tracepath(8)"
    url: https://man7.org/linux/man-pages/man8/tracepath.8.html
  - title: "ping(8)"
    url: https://man7.org/linux/man-pages/man8/ping.8.html
resources:
  - title: "nftables wiki: Mangling packet headers"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Mangling_packet_headers
    kind: reference
    note: "The `tcp option maxseg size set rt mtu` rule, and others that change a packet on its way through."
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
    kind: reference
    note: "`tcp_mtu_probing`, `tcp_base_mss`, `ip_no_pmtu_disc` and `route.mtu_expires`."
---

## The largest packet

Every link has a **maximum transmission unit**, the **MTU**: the largest IP packet it carries in one frame, 1500 bytes on Ethernet. A tunnel, a VPN or a mobile network often has less, since it adds headers of its own to every packet. A packet larger than the next link's MTU cannot go on as it is. IPv4 lets a router cut it into **fragments**, unless the sender set the **Don't Fragment** bit, `DF`; then the router drops it and sends back an ICMP message, *fragmentation needed*, with the MTU it can take. IPv6 routers never fragment, and always send their ICMPv6 *packet too big*.

TCP sets `DF` on everything it sends, and keeps its segments small enough not to need fragments. The **maximum segment size**, the **MSS**, each side announces in its SYN is its own link's MTU less the IP and TCP headers, 1500 − 20 − 20 = 1460, and the timestamps take 12 more from every segment, which is why full segments carry 1448 bytes. Each side knows its own link. Neither knows the links between, and finding the smallest of those, the **path MTU**, is **path MTU discovery**.

## A path with a narrow link

Four namespaces in a row: `left`, the routers `r1` and `r2`, and `right`. The link between the routers has an MTU of 1400, set on both its ends with **`mtu`**, the way a tunnel would have:

```console runnable
$ mkdir -p ~/lab/tcp-and-traffic/mtu; cd ~/lab/tcp-and-traffic/mtu

$ for n in left r1 r2 right; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n left link add eth0 address 02:00:00:00:34:01 type veth peer name eth0 address 02:00:00:00:34:02 netns r1

$ sudo ip -n r1 link add eth1 address 02:00:00:00:34:03 mtu 1400 type veth peer name eth0 address 02:00:00:00:34:04 mtu 1400 netns r2

$ sudo ip -n r2 link add eth1 address 02:00:00:00:34:05 type veth peer name eth0 address 02:00:00:00:34:06 netns right
```

Addresses, routes, and forwarding on the two routers:

```console runnable
$ sudo ip -n left addr add 10.114.1.2/24 dev eth0; sudo ip -n r1 addr add 10.114.1.1/24 dev eth0; sudo ip -n r1 addr add 10.114.2.1/24 dev eth1

$ sudo ip -n r2 addr add 10.114.2.2/24 dev eth0; sudo ip -n r2 addr add 10.114.3.1/24 dev eth1; sudo ip -n right addr add 10.114.3.2/24 dev eth0

$ for n in left r1 r2 right; do sudo ip -n $n link set eth0 up; done; for n in r1 r2; do sudo ip -n $n link set eth1 up; sudo ip netns exec $n sysctl -q -w net.ipv4.ip_forward=1; done

$ sudo ip -n left route add default via 10.114.1.1; sudo ip -n right route add default via 10.114.3.1

$ sudo ip -n r1 route add 10.114.3.0/24 via 10.114.2.2; sudo ip -n r2 route add 10.114.1.0/24 via 10.114.2.1

$ sudo ip netns exec left ping -c 1 10.114.3.2 | grep ttl
64 bytes from 10.114.3.2: icmp_seq=1 ttl=62 time=0.152 ms

$ sudo ip -n r1 link show eth1
12: eth1@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1400 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:34:03 brd ff:ff:ff:ff:ff:ff link-netns r2
```

`left` and `right` both have 1500-byte links, and both will announce an MSS of 1460. Only the routers know there is less in between.

## Finding the path MTU

**`tracepath`** walks the path like `traceroute`, and also sends its probes as large as the first link allows with `DF` set, reporting each MTU it is told about:

```console runnable
$ sudo ip netns exec left tracepath -n 10.114.3.2
 1?: [LOCALHOST]                      pmtu 1500
 1:  10.114.1.1                                            0.051ms
 1:  10.114.1.1                                            0.007ms
 2:  10.114.1.1                                            0.008ms pmtu 1400
 2:  10.114.2.2                                            0.023ms
 3:  10.114.3.2                                            0.011ms reached
     Resume: pmtu 1400 hops 3 back 3
```

It started at 1500, its own link. `r1` could not send a 1500-byte probe on through `eth1`, said so with the MTU, and tracepath went on at 1400, all the way: **`pmtu 1400`**. `ping` can do the same by hand. **`-M do`** sets `DF`, and **`-s`** is the size of the data, to which IP and ICMP add 28 bytes, so 1472 makes a 1500-byte packet:

```console runnable
$ sudo ip -n left route flush cache; sudo ip netns exec left ping -c 1 -M do -s 1472 10.114.3.2
PING 10.114.3.2 (10.114.3.2) 1472(1500) bytes of data.
From 10.114.1.1 icmp_seq=1 Frag needed and DF set (mtu = 1400)

--- 10.114.3.2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms

$ sudo ip netns exec left ping -c 1 -M do -s 1472 10.114.3.2
PING 10.114.3.2 (10.114.3.2) 1472(1500) bytes of data.
ping: sendmsg: Message too long

--- 10.114.3.2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms

$ sudo ip netns exec left ping -c 1 -M do -s 1372 10.114.3.2 | grep ttl
1380 bytes from 10.114.3.2: icmp_seq=1 ttl=62 time=0.057 ms
```

The first ping went out, and `r1` answered with *fragmentation needed* and the MTU, 1400. The second never left: `left` had remembered the MTU and refused the packet itself, `Message too long`, the error `EMSGSIZE`. 1372 bytes of data, 1400 with the headers, got through. Where `left` remembers it is the **route cache**, an exception that `ip route get` shows beside the route:

```console runnable
$ sudo ip -n left route get 10.114.3.2
10.114.3.2 via 10.114.1.1 dev eth0 src 10.114.1.2 uid 0
    cache expires 598sec mtu 1400
```

It **`expires`** after ten minutes, `net.ipv4.route.mtu_expires`, so that a path that has grown again is used at full size; **`ip route flush cache`**, as above, forgets it at once.

## TCP finds it too

A host that has learned a smaller path MTU to an address also announces a smaller MSS to it, so first make `left` forget what the pings taught it, or `right` would never send anything too large. Then serve 1 MB from `right`, and fetch it from `left`. `right` sends, so it is `right`'s segments that must fit; watch for the ICMP that tells it they do not, with a tcpdump that **`-c 1`** stops after one packet. **`--immediate-mode`** has it take each packet as it comes, rather than in batches, and with no `-i` it listens on the first interface that is up and not loopback, `eth0`:

```console runnable
$ sudo ip -n left route flush cache; head -c 1M /dev/zero > file.bin

$ sudo ip netns exec right tcpdump --immediate-mode -nn -c 1 icmp > icmp.txt 2> /dev/null &
[1] 216451

$ sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin &
[2] 216464

$ sleep 1; sudo ip netns exec left nc -d 10.114.3.2 9000 | wc -c
1048576
[2]+  Done                       sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin

$ cat icmp.txt
00:00:55.729178 IP 10.114.3.1 > 10.114.3.2: ICMP 10.114.1.2 unreachable - need to frag (mtu 1400), length 556
[1]+  Done                       sudo ip netns exec right tcpdump --immediate-mode -nn -c 1 icmp > icmp.txt 2> /dev/null

$ sudo ip -n right route get 10.114.1.2
10.114.1.2 via 10.114.3.1 dev eth0 src 10.114.3.2 uid 0
    cache expires 599sec mtu 1400
```

`right` sent full 1500-byte segments, as `left`'s MSS allowed; `r2` could not pass the first on, and told `right` so from its own address on that side, `10.114.3.1`: *need to frag*, with the MTU and the address the packet was for, and as much of the packet as fits in 576 bytes, so that `right` can tell which connection it was. `right` noted the MTU for `left`, resent what was lost in smaller segments, and the whole megabyte arrived. That is path MTU discovery working, and nobody notices it.

## A black hole

Now give `right` a firewall that drops every ICMP packet, "for security", as many do. Forget the MTU it learned, and fetch again, giving up after five seconds:

```console runnable
$ sudo ip -n right route flush cache

$ sudo ip netns exec right nft add table inet lab

$ sudo ip netns exec right nft add chain inet lab input '{ type filter hook input priority 0; }'

$ sudo ip netns exec right nft add rule inet lab input meta l4proto icmp drop

$ sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin &
[1] 216572

$ sleep 1; sudo ip netns exec left timeout 5 nc -d 10.114.3.2 9000 | wc -c
0

$ sudo ip netns exec right ss -tnio sport = :9000 | grep -oE '\b(timer|pmtu|retrans):[^ ]*'
timer:(on,1.283sec,4)
pmtu:1500
retrans:1/4
```

Nothing. The connection opened, since a handshake's packets are small, but every data segment was too large for the middle link; `r2` said so each time, and `right`'s firewall threw the message away. `right` resends the same 1500-byte segments, backing off, with **`pmtu:1500`** in `ss -i`: it never learns. This is a **path MTU black hole**, and its symptoms are always the same: the connection opens, small requests and answers work, and anything large hangs. SSH logs in and freezes on the first long listing; a web page's first bytes arrive and the rest never does.

```console runnable
$ sudo pkill -x nc; wait
[1]+  Terminated                 sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin
```

## Three fixes

The right fix is at the firewall: *fragmentation needed* is not an attack, and path MTU discovery cannot work without it. **`insert`** puts an accepting rule before the drop:

```console runnable
$ sudo ip netns exec right nft insert rule inet lab input icmp type destination-unreachable accept

$ sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin &
[1] 216654

$ sleep 1; sudo ip netns exec left timeout 5 nc -d 10.114.3.2 9000 | wc -c
1048576
[1]+  Done                       sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin
```

Often the firewall is somebody else's. The usual fix then is on the router at the narrow link, on your side: **MSS clamping**. The router rewrites the MSS in every SYN it forwards to what the route it sends it on can carry, so that the other end never sends a segment too large in the first place. Put `right`'s firewall back the way it was, forget the MTU again, and clamp on `r1`. The nftables rule takes the SYNs, **`tcp flags syn`**, and sets the MSS option from the route's MTU, **`rt mtu`**:

```console runnable
$ sudo ip netns exec right nft delete table inet lab; sudo ip -n right route flush cache

$ echo 'table inet lab { chain input { type filter hook input priority 0; meta l4proto icmp drop; }; }' > drop.nft

$ sudo ip netns exec right nft -f drop.nft

$ sudo ip netns exec r1 nft add table inet lab

$ sudo ip netns exec r1 nft add chain inet lab forward '{ type filter hook forward priority 0; }'

$ sudo ip netns exec r1 nft add rule inet lab forward tcp flags syn tcp option maxseg size set rt mtu
```

**`nft -f`** reads a whole table from a file, in the form `nft list ruleset` prints, which is shorter than three commands; on one line, a `;` after a block's closing `}` ends it, as a new line would. Fetch again, with a capture on `right` of the SYN as it arrives:

```console runnable
$ sudo ip netns exec right tcpdump --immediate-mode -nn -c 1 'tcp[tcpflags] == tcp-syn' > syn.txt 2> /dev/null &
[1] 216765

$ sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin &
[2] 216778

$ sleep 1; sudo ip netns exec left timeout 5 nc -d 10.114.3.2 9000 | wc -c
1048576
[2]+  Done                       sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin

$ cut -d, -f4- syn.txt
 options [mss 1360,sackOK,TS val 1740851240 ecr 0,nop,wscale 7], length 0
[1]+  Done                       sudo ip netns exec right tcpdump --immediate-mode -nn -c 1 'tcp[tcpflags] == tcp-syn' > syn.txt 2> /dev/null
```

`left` sent `mss 1460`; `right` received `mss 1360`, since `r1` sends towards `right` through `eth1`, MTU 1400. `right` never made a segment too large, and never needed the ICMP it drops. `rt mtu` is the smaller of two MTUs, less 40 bytes of IPv4 and TCP headers: that of the route the SYN leaves by, and that of the route back to where it came from. So `r1` writes 1360 into `right`'s answering SYN-ACK too, which leaves through `eth0`, MTU 1500, but comes from beyond `eth1`; and a router at the far end of the narrow link, `r2` here, would write 1360 into `left`'s SYN as well. Every home router, VPN gateway and tunnel endpoint does this, for this reason.

The third fix is on the sender alone, for when neither the firewall nor the router is yours: **`tcp_mtu_probing`**. At 1, TCP that keeps timing out on a connection suspects a black hole, drops its segment size to `tcp_base_mss`, 1024, and then probes upwards for what gets through. Take the clamp away and try it on `right`:

```console runnable
$ sudo ip netns exec r1 nft delete table inet lab; sudo ip -n right route flush cache

$ sudo ip netns exec right sysctl -w net.ipv4.tcp_mtu_probing=1
net.ipv4.tcp_mtu_probing = 1

$ sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin &
[1] 216850

$ sleep 1; time sudo ip netns exec left timeout 30 nc -d 10.114.3.2 9000 | wc -c
1048576

real	0m6.405s
user	0m0.007s
sys	0m0.009s
[1]+  Done                       sudo ip netns exec right nc -N -l 10.114.3.2 9000 < file.bin
```

bash's **`time`** says how long the whole pipeline took, `real`. It worked, after a few seconds of timeouts, which every new connection to that client pays again: a last resort, where the other two are fixes. 0, the default, never probes; 1 probes after a black hole is suspected; 2 always starts at `tcp_base_mss`.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Blocking all ICMP.** *Fragmentation needed*, and in IPv6 *packet too big*, are what path MTU discovery runs on. Without them, large transfers hang.
- **Reading a hang as a slow server.** A connection that opens, answers small requests and stalls on large ones is the path MTU until shown otherwise.
- **Testing with a small ping.** Default pings are 84 bytes and cross any link. Test with `ping -M do -s 1472`, and come down until it answers.
- **Forgetting the 28 bytes.** `ping -s` is the data size: the packet is 28 bytes more for IPv4, 48 for IPv6.
- **Forgetting the route cache.** A host remembers a learned MTU for ten minutes; after changing the path, `ip route flush cache` before testing again.
- **Clamping on the wrong side.** The MSS is rewritten in the SYNs a router forwards; clamp where they pass, on a router at the narrow link.

## Check yourself

```quiz
id: mt-mss
question: "A host's link has an MTU of 1400. What MSS does it announce in its SYN over IPv4?"
options:
  - "1400"
  - "1372"
  - text: "1360"
    correct: true
  - "1348"
explain: "MTU less 20 bytes of IP header and 20 of TCP header. 1348 is what each segment then carries when timestamps take 12 bytes more; 1372 is the largest `ping -s` for that MTU."
```

```quiz
id: mt-ping-size
question: "`ping -M do -s 1472` gets `Frag needed and DF set (mtu = 1420)` back. What is the largest `-s` that crosses the path?"
options:
  - "1420"
  - text: "1392"
    correct: true
  - "1380"
  - "1472"
explain: "The packet is the data plus 20 bytes of IP header and 8 of ICMP header: 1392 + 28 = 1420."
```

```quiz
id: mt-blackhole
question: "Users can log in over SSH to a server across a VPN, but the session freezes as soon as a command prints a long listing. Small commands work. What is the most likely cause?"
options:
  - "The server's SSH daemon runs out of memory on large outputs"
  - text: "A path MTU black hole: the large segments are dropped, and the ICMP that says so is blocked"
    correct: true
  - "The VPN loses 1% of packets"
  - "The client's receive window is too small"
explain: "Logging in uses small packets. The first full-sized segments are too large for the VPN's MTU; if *fragmentation needed* never reaches the server, it resends them for ever."
```

```quiz
id: mt-clamp-where
question: "Where does MSS clamping have to happen to protect downloads from servers you do not control?"
options:
  - "On the servers, with `tcp_mtu_probing`"
  - "On every client, with a smaller MTU on its interface"
  - text: "On a router at the narrow link, rewriting the MSS in the SYNs it forwards"
    correct: true
  - "On the server's firewall, by letting ICMP through"
explain: "The server sends segments as large as the client's SYN allows. A router that lowers that MSS on the way keeps the server's segments small, and the server never needs the ICMP."
```

```quiz
id: mt-cache
question: "`ip route get 10.0.9.9` shows `cache expires 412sec mtu 1280`. What does that mean?"
options:
  - "The route to 10.0.9.9 will be deleted in 412 seconds"
  - text: "This host was told the path to 10.0.9.9 takes 1280 bytes at most, and will forget that in 412 seconds"
    correct: true
  - "The interface's MTU is 1280"
  - "ARP for 10.0.9.9 expires in 412 seconds"
explain: "It is a route cache exception learned from an ICMP message, and it expires so that a path that grows again is used. `ip route flush cache` forgets it now."
```

```quiz
id: mt-probing
question: "Which is true of `tcp_mtu_probing = 1`?"
options:
  - "It makes path MTU discovery work through firewalls that drop ICMP, with no delay"
  - text: "After timeouts make TCP suspect a black hole, it lowers the segment size and probes upwards"
    correct: true
  - "It rewrites the MSS in the SYNs the host forwards"
  - "It turns off DF, so routers fragment instead"
explain: "Probing needs no ICMP, but it only starts after retransmission timeouts, so each affected connection stalls for seconds first. 2 starts every connection small."
```

```command
id: mt-tracepath-cmd
question: "Find the path MTU to `10.0.9.9`, hop by hop, without looking up names."
accept:
  - "tracepath -n 10.0.9.9"
pattern: '^(sudo )?tracepath (-n )?(-n )?10\.0\.9\.9( -n)?$'
explain: "`tracepath` reports the `pmtu` at each hop that lowers it, and sums it up in its `Resume` line."
```

```command
id: mt-clamp-cmd
question: "Add a rule to the chain `forward` of the table `inet fw` that sets the MSS of every forwarded SYN from the route's MTU."
accept:
  - "nft add rule inet fw forward tcp flags syn tcp option maxseg size set rt mtu"
pattern: '^(sudo )?nft add rule inet fw forward tcp flags (syn|& syn == syn|& \(syn\|rst\) == syn) tcp option maxseg size set rt mtu$'
explain: "`rt mtu` is the smaller MTU of the route the packet leaves by and the route back to its sender, less the headers. A fixed number, `set 1360`, works too, and is what you write when the route does not know."
```

## Practice

```task
id: mt-find
title: How large can it be
goal: |
  The namespace `pa` reaches `10.117.3.2` through two routers, one of whose links is narrower than Ethernet. Find the path MTU from `pa` to `10.117.3.2`, and write it, as a number of bytes, to `~/lab/tcp-and-traffic/mtu/pmtu.txt`. Then write to `~/lab/tcp-and-traffic/mtu/size.txt` the largest size of data, `ping -s`, that a ping from `pa` with Don't Fragment set gets across.
setup: |
  mkdir -p /home/learner/lab/tcp-and-traffic/mtu; rm -f /home/learner/lab/tcp-and-traffic/mtu/pmtu.txt /home/learner/lab/tcp-and-traffic/mtu/size.txt
  for n in pa pr1 pr2 pb; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in pa pr1 pr2 pb; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n pa link add eth0 type veth peer name eth0 netns pr1
  sudo ip -n pr1 link add eth1 mtu 1380 type veth peer name eth0 mtu 1380 netns pr2
  sudo ip -n pr2 link add eth1 type veth peer name eth0 netns pb
  sudo ip -n pa addr add 10.117.1.2/24 dev eth0; sudo ip -n pr1 addr add 10.117.1.1/24 dev eth0; sudo ip -n pr1 addr add 10.117.2.1/24 dev eth1
  sudo ip -n pr2 addr add 10.117.2.2/24 dev eth0; sudo ip -n pr2 addr add 10.117.3.1/24 dev eth1; sudo ip -n pb addr add 10.117.3.2/24 dev eth0
  for n in pa pr1 pr2 pb; do sudo ip -n $n link set eth0 up; done; for n in pr1 pr2; do sudo ip -n $n link set eth1 up; sudo ip netns exec $n sysctl -q -w net.ipv4.ip_forward=1; done
  sudo ip -n pa route add default via 10.117.1.1; sudo ip -n pb route add default via 10.117.3.1
  sudo ip -n pr1 route add 10.117.3.0/24 via 10.117.2.2; sudo ip -n pr2 route add 10.117.1.0/24 via 10.117.2.1
hints:
  - '`tracepath -n` reports the path MTU in its last line, `Resume: pmtu ...`.'
  - 'Run it in `pa`: `sudo ip netns exec pa tracepath -n 10.117.3.2`.'
  - 'A ping''s packet is its `-s` plus 28 bytes of IP and ICMP header.'
checks:
  - name: pmtu.txt has the path MTU
    run: |
      cat /home/learner/lab/tcp-and-traffic/mtu/pmtu.txt 2>/dev/null || echo "no pmtu.txt"
    expect: "1380"
  - name: size.txt has the largest ping data that crosses
    run: |
      cat /home/learner/lab/tcp-and-traffic/mtu/size.txt 2>/dev/null || echo "no size.txt"
    expect: "1352"
solution: |
  sudo ip netns exec pa tracepath -n 10.117.3.2 | grep -o 'Resume: pmtu [0-9]*' | grep -o '[0-9]*$' > ~/lab/tcp-and-traffic/mtu/pmtu.txt
  echo $(( $(cat ~/lab/tcp-and-traffic/mtu/pmtu.txt) - 28 )) > ~/lab/tcp-and-traffic/mtu/size.txt
```

```task
id: mt-clamp
title: Not your firewall
goal: |
  Downloads from the server `cs`, `10.118.3.2`, to the client `cc` hang after the connection opens. The server's firewall drops every ICMP packet, and the server is not yours to change. Its traffic reaches `cc` through the routers `cr2` and `cr1`, and `cr1` is yours. Make downloads to `cc` work by changing `cr1` alone.
setup: |
  for n in cc cr1 cr2 cs; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in cc cr1 cr2 cs; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n cc link add eth0 type veth peer name eth0 netns cr1
  sudo ip -n cr1 link add eth1 mtu 1400 type veth peer name eth0 mtu 1400 netns cr2
  sudo ip -n cr2 link add eth1 type veth peer name eth0 netns cs
  sudo ip -n cc addr add 10.118.1.2/24 dev eth0; sudo ip -n cr1 addr add 10.118.1.1/24 dev eth0; sudo ip -n cr1 addr add 10.118.2.1/24 dev eth1
  sudo ip -n cr2 addr add 10.118.2.2/24 dev eth0; sudo ip -n cr2 addr add 10.118.3.1/24 dev eth1; sudo ip -n cs addr add 10.118.3.2/24 dev eth0
  for n in cc cr1 cr2 cs; do sudo ip -n $n link set eth0 up; done; for n in cr1 cr2; do sudo ip -n $n link set eth1 up; sudo ip netns exec $n sysctl -q -w net.ipv4.ip_forward=1; done
  sudo ip -n cc route add default via 10.118.1.1; sudo ip -n cs route add default via 10.118.3.1
  sudo ip -n cr1 route add 10.118.3.0/24 via 10.118.2.2; sudo ip -n cr2 route add 10.118.1.0/24 via 10.118.2.1
  echo 'table inet guard { chain input { type filter hook input priority 0; meta l4proto icmp drop; }; }' | sudo ip netns exec cs nft -f -
hints:
  - 'The server sends segments as large as the client''s SYN says it may: the MSS.'
  - 'A router can lower the MSS in the SYNs it forwards, with an nftables rule in a `forward` chain.'
  - 'In `cr1`: a table, a chain `{ type filter hook forward priority 0; }`, and the rule `tcp flags syn tcp option maxseg size set rt mtu`.'
checks:
  - name: a 512 KB download from cs reaches cc, with cc, cr2 and cs as they were
    run: |
      sudo ip -n cs route flush cache; sudo ip -n cc route flush cache
      sudo ip netns pids cs | xargs -r sudo kill -9
      sudo setsid -f ip netns exec cs timeout 15 sh -c 'head -c 524288 /dev/zero | nc -N -l 10.118.3.2 9300' < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec cs ss -Htln 'sport = :9300' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      n=$(sudo ip netns exec cc timeout 6 nc -d 10.118.3.2 9300 | wc -c)
      b=""
      [ "$(sudo ip netns exec cs nft list ruleset | grep -vE '^[[:space:]]*(table |chain |type |\}|$)' | tr -d '\t' | paste -sd ';')" = "meta l4proto icmp drop" ] || b="$b cs's firewall,"
      [ "$(sudo ip netns exec cs sysctl -n net.ipv4.tcp_mtu_probing)" = 0 ] || b="$b cs's tcp_mtu_probing,"
      for h in cc cr2; do [ -z "$(sudo ip netns exec $h nft list ruleset)" ] || b="$b $h's firewall,"; done
      for x in cc:eth0:1500 cr2:eth0:1400 cr2:eth1:1500 cs:eth0:1500; do h=${x%%:*}; d=${x#*:}; d=${d%:*}; sudo ip -n $h -o link show $d | grep -q " mtu ${x##*:} " || b="$b $h's $d MTU,"; done
      for h in cc cr2 cs; do sudo ip -n $h route show table all | grep -qE ' (mtu|advmss) ' && b="$b $h's routes,"; sudo tc -n $h qdisc show | grep -qv ' noqueue ' && b="$b $h's qdiscs,"; done
      [ -z "$b" ] && s="cc, cr2 and cs as they were" || s="changed outside cr1:${b%,}"
      echo "received $n bytes, $s"
    expect: "received 524288 bytes, cc, cr2 and cs as they were"
solution: |
  sudo ip netns exec cr1 nft add table inet lab
  sudo ip netns exec cr1 nft add chain inet lab forward '{ type filter hook forward priority 0; }'
  sudo ip netns exec cr1 nft add rule inet lab forward tcp flags syn tcp option maxseg size set rt mtu
```

```task
id: mt-probe
title: The sender helps itself
goal: |
  The server `ms`, `10.119.3.2`, sends files to `mc` across a narrow link, and every ICMP message on the way is lost before it reaches `ms`. You control `ms` alone, and must not touch its firewall. Make TCP on `ms` find the black hole by itself and lower its segment size, so that a 512 KB transfer to `mc` completes.
setup: |
  for n in mc mr1 mr2 ms; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in mc mr1 mr2 ms; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n mc link add eth0 type veth peer name eth0 netns mr1
  sudo ip -n mr1 link add eth1 mtu 1400 type veth peer name eth0 mtu 1400 netns mr2
  sudo ip -n mr2 link add eth1 type veth peer name eth0 netns ms
  sudo ip -n mc addr add 10.119.1.2/24 dev eth0; sudo ip -n mr1 addr add 10.119.1.1/24 dev eth0; sudo ip -n mr1 addr add 10.119.2.1/24 dev eth1
  sudo ip -n mr2 addr add 10.119.2.2/24 dev eth0; sudo ip -n mr2 addr add 10.119.3.1/24 dev eth1; sudo ip -n ms addr add 10.119.3.2/24 dev eth0
  for n in mc mr1 mr2 ms; do sudo ip -n $n link set eth0 up; done; for n in mr1 mr2; do sudo ip -n $n link set eth1 up; sudo ip netns exec $n sysctl -q -w net.ipv4.ip_forward=1; done
  sudo ip -n mc route add default via 10.119.1.1; sudo ip -n ms route add default via 10.119.3.1
  sudo ip -n mr1 route add 10.119.3.0/24 via 10.119.2.2; sudo ip -n mr2 route add 10.119.1.0/24 via 10.119.2.1
  echo 'table inet guard { chain input { type filter hook input priority 0; meta l4proto icmp drop; }; }' | sudo ip netns exec ms nft -f -
hints:
  - 'Without the ICMP, path MTU discovery never learns; TCP can still find a black hole from its own timeouts.'
  - 'That is `net.ipv4.tcp_mtu_probing`, per namespace.'
  - '`sudo ip netns exec ms sysctl -w net.ipv4.tcp_mtu_probing=1`.'
checks:
  - name: ms probes for black holes
    run: |
      v=$(sudo ip netns exec ms sysctl -n net.ipv4.tcp_mtu_probing 2>&1); [ "$v" = 1 ] || [ "$v" = 2 ] && echo probes || echo "tcp_mtu_probing is $v"
    expect: probes
  - name: a 512 KB transfer from ms reaches mc, and ms's firewall is unchanged
    run: |
      sudo ip -n ms route flush cache; sudo ip -n mc route flush cache
      sudo ip netns pids ms | xargs -r sudo kill -9
      sudo setsid -f ip netns exec ms timeout 25 sh -c 'head -c 524288 /dev/zero | nc -N -l 10.119.3.2 9400' < /dev/null > /dev/null 2>&1
      i=0; until sudo ip netns exec ms ss -Htln 'sport = :9400' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      n=$(sudo ip netns exec mc timeout 20 nc -d 10.119.3.2 9400 | wc -c)
      g=$(sudo ip netns exec ms nft list chain inet guard input 2>/dev/null | grep -c 'meta l4proto icmp drop')
      echo "received $n bytes, guard rule: $g"
    expect: "received 524288 bytes, guard rule: 1"
solution: |
  sudo ip netns exec ms sysctl -w net.ipv4.tcp_mtu_probing=1
```
