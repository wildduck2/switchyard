---
id: how-dhcp-works
title: "How DHCP works"
summary: "Watch a machine with no address get one: the four messages of a DHCP exchange, caught with `tcpdump` and read field by field, the options a lease carries, and the lease's life after that, renewed at T1, given back with a release, asked for again after a reboot, refused with a NAK, declined when the address is taken, and the options alone with an inform."
minutes: 50
objectives:
  - Say why a DHCP client sends from `0.0.0.0` to `255.255.255.255`, and on which ports
  - Capture discover, offer, request and acknowledge with `tcpdump`, and read the fields and options of each
  - Read a lease in `dhclient.leases`, and say when the client renews and when it rebinds
  - Release a lease, get it back with an INIT-REBOOT, and say when a server answers with a NAK
  - Say when a client sends a DHCPDECLINE and a DHCPINFORM, and what the server does with each
sources:
  - title: "RFC 2131: Dynamic Host Configuration Protocol"
    url: https://www.rfc-editor.org/rfc/rfc2131
  - title: "RFC 2132: DHCP Options and BOOTP Vendor Extensions"
    url: https://www.rfc-editor.org/rfc/rfc2132
  - title: "RFC 951: Bootstrap Protocol (BOOTP)"
    url: https://www.rfc-editor.org/rfc/rfc951
  - title: "RFC 4361: Node-specific Client Identifiers for DHCPv4"
    url: https://www.rfc-editor.org/rfc/rfc4361
  - title: "RFC 5227: IPv4 Address Conflict Detection"
    url: https://www.rfc-editor.org/rfc/rfc5227
  - title: "dhclient(8)"
    url: https://manpages.debian.org/unstable/isc-dhcp-client/dhclient.8.en.html
  - title: "dhclient.leases(5)"
    url: https://manpages.debian.org/unstable/isc-dhcp-client/dhclient.leases.5.en.html
  - title: "dhcpcd(8)"
    url: https://manpages.debian.org/unstable/dhcpcd-base/dhcpcd.8.en.html
  - title: "Kea Administrator Reference Manual: The DHCPv4 Server"
    url: https://kea.readthedocs.io/en/stable/arm/dhcp4-srv.html
resources:
  - title: "IANA: BOOTP and DHCP Parameters"
    url: https://www.iana.org/assignments/bootp-dhcp-parameters/bootp-dhcp-parameters.xhtml
    kind: reference
    note: "Every DHCPv4 option code and message type, with the RFC that defines it: 119, 121 and 145 from this lesson's captures among them."
  - title: "Wireshark wiki: DHCP"
    url: https://wiki.wireshark.org/DHCP
    kind: guide
    note: "Sample captures of whole exchanges to open in Wireshark, and the display filters for DHCP's fields."
---

## A machine with no address

A machine on an IPv4 network needs four facts before it can talk past its own cable: its address, with the mask that says which other addresses are on the same cable, the router that leads out, and the DNS servers that turn names into addresses. Earlier modules typed them in with `ip addr add` and `ip route add`, and *systemd-networkd* and *netplan* wrote them into files. On three machines that works. On three hundred, or on laptops that move from one network to another every day, it does not, and two machines given the same address by mistake cut each other off.

**DHCP**, the Dynamic Host Configuration Protocol, hands the facts out from one place. A **server** owns a **pool** of addresses and lends each machine that asks one of them for a while, a **lease**, together with the other facts, the **options**. A machine that keeps running asks again before its lease runs out; one that leaves gives the address back, or lets the lease run out, and the server lends the address to the next.

The machine that asks has a problem: it has no address to send from, and it does not know the server's. So it sends from **`0.0.0.0`**, the address that means *none*, to **`255.255.255.255`**, the **limited broadcast**, which every machine on the cable receives and no router passes on. Clients send from UDP port **68**, and servers listen on port **67**. The ports, and the shape of the messages, are those of DHCP's parent, **BOOTP**, the Bootstrap Protocol of 1985, which gave machines without disks an address and the name of a file to boot from. DHCP added leases and options to it in 1993, and its messages are still BOOTP messages, as `tcpdump` will say.

## The lab's LAN

The lab machine has a network of its own for this module. In the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dhcp-lab lan

$ ip -br addr show lan0
lan0             UP             192.168.10.1/24 fd00:10::1/64 fe80::5054:ff:fe00:10fe/64

$ sudo ip netns list
pc2 (id: 2)
pc1 (id: 1)
```

**`dhcp-lab`** builds this module's networks. **`lan`** makes a LAN: **`lan0`**, a bridge, as in *Bridges*, with the lab machine on it at `192.168.10.1/24`, where its DHCP servers will listen, and two clients plugged into it, the network namespaces **`pc1`** and **`pc2`**. To the network, each is a machine of its own: its own interfaces, addresses and routes, and one NIC, a veth pair whose other end is a port of `lan0`.

| Client | Its NIC | The NIC's MAC |
| --- | --- | --- |
| `pc1` | `enp1s0` | `52:54:00:00:10:01` |
| `pc2` | `enp2s0` | `52:54:00:00:10:02` |

MACs that start `52:54:00` are the ones QEMU gives virtual machines' NICs; the `0x02` bit of `0x52` marks the address *locally administered*, as *Ethernet and switching* showed. Each run of `dhcp-lab lan` makes the clients again: no address, no DHCP client running, and no lease remembered. `lan0` stays, as a server listening on it would lose it.

**`ip -n pc1`** runs `ip` in `pc1`, as `ip netns exec pc1 ip` does. What `pc1` has before DHCP:

```console runnable
$ sudo ip -n pc1 -br addr show enp1s0; sudo ip -n pc1 -4 route
enp1s0@if13      UP             fe80::5054:ff:fe00:1001/64

$ sudo ip netns exec pc1 ping -c 1 -W 1 192.168.10.1
ping: connect: Network is unreachable

$ sudo ls /etc/netns/pc1
dhcp
dhcpcd.conf
resolv.conf
```

The NIC is up with an IPv6 link-local address, which the kernel makes on its own from the MAC, and nothing for IPv4: no address and no route, so `ping` cannot even send. **`/etc/netns/pc1`** holds the files that make `pc1` a machine of its own past its network: for each file in it, `ip netns exec pc1` mounts that file over the same name in `/etc`, for the commands it runs and for no others. So `pc1` has its own `resolv.conf`, empty now, and its own configuration for the two DHCP clients this lesson runs, in `dhcp` and `dhcpcd.conf`. The clients write `pc1`'s DNS servers into `pc1`'s `resolv.conf`, and not into the lab machine's.

## A server

The server is **Kea**, from the Internet Systems Consortium, ISC, who also write BIND. *A DHCP server*, the next lesson, opens its configuration; this is the least it needs:

```console runnable
$ sudo tee /etc/kea/kea-dhcp4.conf >/dev/null <<'EOF'
> {
> "Dhcp4": {
>     "interfaces-config": { "interfaces": [ "lan0" ] },
>     "valid-lifetime": 120,
>     "renew-timer": 60,
>     "rebind-timer": 105,
>     "subnet4": [
>         {
>             "id": 1,
>             "subnet": "192.168.10.0/24",
>             "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
>             "option-data": [
>                 { "name": "routers", "data": "192.168.10.1" },
>                 { "name": "domain-name-servers", "data": "192.168.10.1" },
>                 { "name": "domain-name", "data": "lan.test" }
>             ]
>         }
>     ]
> }
> }
> EOF

$ sudo systemctl start kea-dhcp4-server; systemctl is-active kea-dhcp4-server
active
```

The file is JSON. It serves **`lan0`**, and on it the subnet `192.168.10.0/24`, lending the hundred addresses from `.100` to `.199` with three options: the router, the DNS server and the DNS domain, all the lab machine. **`valid-lifetime`** is the length of a lease, in seconds: 120 here, two minutes, so that a lease's whole life fits in this lesson. Networks use hours or days. **`renew-timer`** and **`rebind-timer`** are the moments in it, 60 and 105 seconds, when the client asks for more time; this page comes to them below.

## Discover, offer, request, acknowledge

`tcpdump` captures in the background while `pc1` asks for a lease. **`-w dora.pcap`** writes the packets whole, to read as often as you like after; **`timeout 6`** ends the capture after six seconds, and **`2>/dev/null`** keeps its banner off the screen:

```console runnable
$ (sudo timeout 6 tcpdump -ni lan0 -w dora.pcap port 67 or port 68 2>/dev/null &); sleep 1; sudo ip netns exec pc1 dhclient -v enp1s0; sleep 5
Internet Systems Consortium DHCP Client 4.4.3-P1
Copyright 2004-2022 Internet Systems Consortium.
All rights reserved.
For info, please visit https://www.isc.org/software/dhcp/

Listening on LPF/enp1s0/52:54:00:00:10:01
Sending on   LPF/enp1s0/52:54:00:00:10:01
Sending on   Socket/fallback
xid: warning: no netdev with useable HWADDR found for seed's uniqueness enforcement
xid: rand init seed (0xa2ec1dde) built using gethostid
DHCPDISCOVER on enp1s0 to 255.255.255.255 port 67 interval 3 (xid=0x7a988036)
DHCPOFFER of 192.168.10.100 from 192.168.10.1
DHCPREQUEST for 192.168.10.100 on enp1s0 to 255.255.255.255 port 67 (xid=0x3680987a)
DHCPACK of 192.168.10.100 from 192.168.10.1 (xid=0x7a988036)
bound to 192.168.10.100 -- renewal in 51 seconds.
```

**`dhclient`** is ISC's DHCP client, from the package `isc-dhcp-client`, and the one LPI's objectives name. **`-v`** prints each step. It returns once it has a lease, and goes on running in the background to look after it.

- **`LPF`** is the Linux Packet Filter: `dhclient` sends and receives whole Ethernet frames on a packet socket, as `tcpdump` reads them. It has to: the kernel's UDP will not send from an address the interface does not have, nor hand it a reply sent to one. **`Socket/fallback`** is an ordinary UDP socket, for the messages it sends once it has an address.
- The two **`xid:`** lines are about the random number generator `dhclient` draws its transaction IDs from. It seeds it from a NIC's MAC as well as the host ID when it can, so that two machines do not draw the same numbers; it found no NIC to use, and seeded from the host ID alone. It is harmless.
- **`DHCPDISCOVER`**: is there a server? Broadcast, to port 67. **`interval 3`**: with no offer in three seconds, it asks again, waiting longer each time.
- **`DHCPOFFER of 192.168.10.100 from 192.168.10.1`**: Kea offers an address, the first free one in the pool.
- **`DHCPREQUEST for 192.168.10.100`**: *I take that one*. Still broadcast, for two reasons: `pc1` has no address to send from yet, and every server that made an offer has to learn which offer was taken, so that the others can put their addresses back.
- **`DHCPACK`**: the lease is `pc1`'s. **`bound`**: `pc1` has set the address, and will ask for more time in 51 seconds.

The four messages are known by their first letters, **DORA**. Each carries a transaction ID, the **xid**, that ties a reply to its question. `dhclient` prints the REQUEST's with its bytes the wrong way round, `0x3680987a` for `0x7a988036`; on the wire it is the same as the others', as the capture shows below.

```figure dhcp-dora
```

What the lease gave `pc1`:

```console runnable
$ sudo ip -n pc1 -br addr show enp1s0; sudo ip -n pc1 -4 route
enp1s0@if13      UP             192.168.10.100/24 fe80::5054:ff:fe00:1001/64
default via 192.168.10.1 dev enp1s0
192.168.10.0/24 dev enp1s0 proto kernel scope link src 192.168.10.100

$ sudo ip netns exec pc1 cat /etc/resolv.conf
domain lan.test
search lan.test
nameserver 192.168.10.1

$ sudo ip netns exec pc1 ping -c 1 -W 1 192.168.10.1 | head -n 2
PING 192.168.10.1 (192.168.10.1) 56(84) bytes of data.
64 bytes from 192.168.10.1: icmp_seq=1 ttl=64 time=0.087 ms
```

`dhclient` does not set any of it itself. It runs a script, **`dhclient-script`**, with the lease in variables, and the script sets the address with its mask, which brings the route to the subnet; adds a default route through the router option; and writes the DNS options into `resolv.conf`: `domain` and `search` from the domain name, `nameserver` from the DNS servers. On Ubuntu, hooks the script runs hand the DNS servers to systemd-resolved in place of the file; `pc1`'s copy of `/etc/dhcp`, in `/etc/netns/pc1`, has those two hooks taken out, which is why the file is written here. *DHCP clients* opens the script and its hooks.

## The messages, field by field

The capture, one line a packet:

```console runnable
$ tcpdump -nr dora.pcap
reading from file dora.pcap, link-type EN10MB (Ethernet), snapshot length 262144
17:05:35.728112 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300
17:05:35.729571 IP 192.168.10.1.67 > 192.168.10.100.68: BOOTP/DHCP, Reply, length 301
17:05:35.729760 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300
17:05:35.730725 IP 192.168.10.1.67 > 192.168.10.100.68: BOOTP/DHCP, Reply, length 301
```

Reading a file needs no `sudo`. **`BOOTP/DHCP, Request`** and **`Reply`** are BOOTP's two kinds of message: everything a client sends is a Request, everything a server sends a Reply, and which DHCP message each is sits in an option. The client's two go from `0.0.0.0` to the broadcast. The server's two go to **`192.168.10.100`**, the address `pc1` does not have yet: Kea also sends whole frames, addressed to `pc1`'s MAC, so they reach it. A client that cannot take a reply addressed to it before it has the address sets the **broadcast flag** in its messages, and the server then broadcasts its replies; `dhclient` does not.

**`-v`** decodes each message:

```console runnable
$ tcpdump -nv -r dora.pcap
reading from file dora.pcap, link-type EN10MB (Ethernet), snapshot length 262144
17:05:35.728112 IP (tos 0x10, ttl 128, id 0, offset 0, flags [none], proto UDP (17), length 328)
    0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300, xid 0x7a988036, Flags [none]
	  Client-Ethernet-Address 52:54:00:00:10:01
	  Vendor-rfc1048 Extensions
	    Magic Cookie 0x63825363
	    DHCP-Message (53), length 1: Discover
	    Hostname (12), length 3: "pc1"
	    Parameter-Request (55), length 13:
	      Subnet-Mask (1), BR (28), Time-Zone (2), Default-Gateway (3)
	      Domain-Name (15), Domain-Name-Server (6), Unknown (119), Hostname (12)
	      Netbios-Name-Server (44), Netbios-Scope (47), MTU (26), Classless-Static-Route (121)
	      NTP (42)
17:05:35.729571 IP (tos 0x10, ttl 128, id 0, offset 0, flags [DF], proto UDP (17), length 329)
    192.168.10.1.67 > 192.168.10.100.68: BOOTP/DHCP, Reply, length 301, xid 0x7a988036, Flags [none]
	  Your-IP 192.168.10.100
	  Client-Ethernet-Address 52:54:00:00:10:01
	  Vendor-rfc1048 Extensions
	    Magic Cookie 0x63825363
	    DHCP-Message (53), length 1: Offer
	    Subnet-Mask (1), length 4: 255.255.255.0
	    Default-Gateway (3), length 4: 192.168.10.1
	    Domain-Name-Server (6), length 4: 192.168.10.1
	    Hostname (12), length 3: "pc1"
	    Domain-Name (15), length 8: "lan.test"
	    Lease-Time (51), length 4: 120
	    Server-ID (54), length 4: 192.168.10.1
	    RN (58), length 4: 60
	    RB (59), length 4: 105
17:05:35.729760 IP (tos 0x10, ttl 128, id 0, offset 0, flags [none], proto UDP (17), length 328)
    0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300, xid 0x7a988036, Flags [none]
	  Client-Ethernet-Address 52:54:00:00:10:01
	  Vendor-rfc1048 Extensions
	    Magic Cookie 0x63825363
	    DHCP-Message (53), length 1: Request
	    Server-ID (54), length 4: 192.168.10.1
	    Requested-IP (50), length 4: 192.168.10.100
	    Hostname (12), length 3: "pc1"
	    Parameter-Request (55), length 13:
	      Subnet-Mask (1), BR (28), Time-Zone (2), Default-Gateway (3)
	      Domain-Name (15), Domain-Name-Server (6), Unknown (119), Hostname (12)
	      Netbios-Name-Server (44), Netbios-Scope (47), MTU (26), Classless-Static-Route (121)
	      NTP (42)
17:05:35.730725 IP (tos 0x10, ttl 128, id 0, offset 0, flags [DF], proto UDP (17), length 329)
    192.168.10.1.67 > 192.168.10.100.68: BOOTP/DHCP, Reply, length 301, xid 0x7a988036, Flags [none]
	  Your-IP 192.168.10.100
	  Client-Ethernet-Address 52:54:00:00:10:01
	  Vendor-rfc1048 Extensions
	    Magic Cookie 0x63825363
	    DHCP-Message (53), length 1: ACK
	    Subnet-Mask (1), length 4: 255.255.255.0
	    Default-Gateway (3), length 4: 192.168.10.1
	    Domain-Name-Server (6), length 4: 192.168.10.1
	    Hostname (12), length 3: "pc1"
	    Domain-Name (15), length 8: "lan.test"
	    Lease-Time (51), length 4: 120
	    Server-ID (54), length 4: 192.168.10.1
	    RN (58), length 4: 60
	    RB (59), length 4: 105
```

Every message starts with BOOTP's fixed fields, and `tcpdump` prints those that are not zero:

| Field | `tcpdump` | What it holds |
| --- | --- | --- |
| `xid` | `xid` | the transaction ID the client chose, the same in all four |
| `flags` | `Flags` | `[none]`, or `[Broadcast]` from a client that wants its replies broadcast |
| `ciaddr` | `Client-IP` | the client's address, when it has one and is using it |
| `yiaddr` | `Your-IP` | *your* address: the one the server lends |
| `siaddr` | `Server-IP` | the server to fetch a boot file from, for machines that boot over the network |
| `giaddr` | `Gateway-IP` | the relay agent that passed the message on, which *DHCP relays* shows |
| `chaddr` | `Client-Ethernet-Address` | the client's MAC: the server's main way to tell clients apart |

After them, the **magic cookie**, `0x63825363`, the bytes 99, 130, 83 and 99, says that options follow. Each option is a code, a length and a value:

| Code | `tcpdump` | In this exchange |
| --- | --- | --- |
| 53 | `DHCP-Message` | which DHCP message this is: `Discover`, `Offer`, `Request`, `ACK` |
| 12 | `Hostname` | the client's name, which Kea sends back |
| 55 | `Parameter-Request` | the options the client asks for, by code, 13 of them |
| 50 | `Requested-IP` | in the REQUEST, the address the client takes |
| 54 | `Server-ID` | the server's address; in the REQUEST, whose offer was taken |
| 1 | `Subnet-Mask` | the mask, `/24` |
| 3 | `Default-Gateway` | the router, from Kea's `routers` |
| 6 | `Domain-Name-Server` | the DNS servers |
| 15 | `Domain-Name` | the DNS domain, which `dhclient-script` makes the `search` line |
| 51 | `Lease-Time` | the lease's length, 120 seconds |
| 58 | `RN` | the **renewal time**, T1: 60 seconds |
| 59 | `RB` | the **rebinding time**, T2: 105 seconds |

`dhclient` asks for options Kea has nothing for, and gets nothing for them: the broadcast address (28), the time zone (2), NetBIOS (44, 47), the MTU (26), classless static routes (121), NTP servers (42), and 119, the DNS search list, which this `tcpdump` has no name for. A server sends only what it has and, mostly, what was asked for. The IP header tells one more thing: **`ttl 128`** and **`tos 0x10`**. `dhclient` writes the IP and UDP headers itself, since it sends whole frames, and puts its own values in them; the kernel would have put 64.

The same fields, as bytes:

```console runnable
$ tcpdump -nr dora.pcap -c 1 -X | head -n 4
reading from file dora.pcap, link-type EN10MB (Ethernet), snapshot length 262144
17:05:35.728112 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300
	0x0000:  4510 0148 0000 0000 8011 3996 0000 0000  E..H......9.....
	0x0010:  ffff ffff 0044 0043 0134 1360 0101 0600  .....D.C.4.`....
	0x0020:  7a98 8036 0000 0000 0000 0000 0000 0000  z..6............
```

**`-X`** prints each packet's bytes in hex, from the IP header on. `45` is IPv4 with a 20-byte header; `10` the type of service; `80` the TTL, 128; `11` the protocol, 17, UDP; `0000 0000` the source, `0.0.0.0`; `ffff ffff` the destination. The UDP header: ports `0044` and `0043`, 68 and 67, then the length and the checksum. Then BOOTP: **`01`**, a request; **`01`**, hardware type Ethernet; **`06`**, a hardware address six bytes long; **`00`**, no relays passed; and **`7a98 8036`**, the xid. The zeros after it are `secs`, `flags`, `ciaddr` and `yiaddr`.

## The lease

`dhclient` keeps the lease in a file:

```console runnable
$ cat /var/lib/dhcp/dhclient.leases
lease {
  interface "enp1s0";
  fixed-address 192.168.10.100;
  option subnet-mask 255.255.255.0;
  option dhcp-lease-time 120;
  option routers 192.168.10.1;
  option dhcp-message-type 5;
  option dhcp-server-identifier 192.168.10.1;
  option domain-name-servers 192.168.10.1;
  option dhcp-renewal-time 60;
  option dhcp-rebinding-time 105;
  option host-name "pc1";
  option domain-name "lan.test";
  renew 6 2026/10/31 17:06:26;
  rebind 6 2026/10/31 17:07:20;
  expire 6 2026/10/31 17:07:35;
}
```

**`fixed-address`** is the address, and the `option` lines are the ACK's options, by name: `dhcp-message-type 5` is an ACK. The last three lines are the lease's clock, each a day of the week, 0 for Sunday to 6 for Saturday, then the date and the time in UTC:

- **`renew`**, 17:06:26: at **T1** the client starts **renewing**. It sends a DHCPREQUEST straight to the server that lent the address, from the address, and the server's DHCPACK starts the lease over. Kea sent T1 as 60 seconds; `dhclient` picks a moment between three quarters of T1 and T1, so that machines that got their leases together do not all renew together, and picked 51.
- **`rebind`**, 17:07:20, 105 seconds in: at **T2**, with no answer yet, the client starts **rebinding**. It broadcasts the DHCPREQUEST, for any server that can extend the lease.
- **`expire`**, 17:07:35, 120 seconds in: with no answer at all, the client removes the address and starts again with a DISCOVER.

When a server sends no T1 and T2, RFC 2131 sets them to half the lease and seven eighths of it, as Kea's 60 and 105 are of 120. The file is in **`/var/lib/dhcp`**, which `ip netns exec` does not make `pc1`'s own as it does `/etc`; nor is `/run/dhclient.pid`, the file through which a new `dhclient` finds the one already running. In this module `dhclient` runs in `pc1` only; *DHCP clients* gives each namespace files of its own.

## Renewing

Wait for the renewal: `tcpdump -c 2` stops after two packets, up to a minute from now:

```console runnable
$ date; sudo tcpdump -ni lan0 -c 2 port 67 or port 68
Sat Oct 31 17:05:40 UTC 2026
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on lan0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
17:06:26.787384 IP 192.168.10.100.68 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300
17:06:26.790824 IP 192.168.10.1.67 > 192.168.10.100.68: BOOTP/DHCP, Reply, length 301
2 packets captured
2 packets received by filter
0 packets dropped by kernel

$ sudo journalctl -u kea-dhcp4-server -o cat | grep -E "LEASE_(OFFER|ALLOC)" | cut -c 1-200
2026-10-31 17:05:35.729 INFO  [kea-dhcp4.leases/193.281473807610176] DHCP4_LEASE_OFFER [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0x7a988036: lease 192.168.10.100 will be offered
2026-10-31 17:05:35.730 INFO  [kea-dhcp4.leases/193.281473790701888] DHCP4_LEASE_ALLOC [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0x7a988036: lease 192.168.10.100 has been allocated for 120 seco

$ grep -c "^lease" /var/lib/dhcp/dhclient.leases; tail -n 4 /var/lib/dhcp/dhclient.leases
2
  renew 6 2026/10/31 17:07:13;
  rebind 6 2026/10/31 17:08:11;
  expire 6 2026/10/31 17:08:26;
}
```

At 17:06:26, as the lease file said, from `192.168.10.100` to `192.168.10.1`: a REQUEST sent straight to the server, from the address it renews, and its ACK. The journal's `grep` shows the first two lines of Kea's log; a third, at 17:06:26, is the renewal. **`-o cat`** prints the messages without the journal's own prefix, and **`cut -c 1-200`** keeps the lines on the screen. Kea logs each lease it offers, **`DHCP4_LEASE_OFFER`**, and each it lends or extends, **`DHCP4_LEASE_ALLOC`**; **`hwtype=1`** is Ethernet, and **`tid`** is the xid. `dhclient` appended the extended lease to its file: two `lease` blocks now, and the last one counts. It cleans the file out when it starts.

`dhclient` is still running, to renew again at 17:07:13:

```console runnable
$ sudo ip netns exec pc1 ps -o pid,args -C dhclient
    PID COMMAND
    219 dhclient -v enp1s0
```

## Giving it back

**`-r`** releases the lease:

```console runnable
$ (sudo timeout 4 tcpdump -ni lan0 -w release.pcap port 67 or port 68 2>/dev/null &); sleep 1; sudo ip netns exec pc1 dhclient -v -r enp1s0 2>&1 | grep -E "DHCP|Killed"; sleep 4; tcpdump -nr release.pcap
Killed old client process
Internet Systems Consortium DHCP Client 4.4.3-P1
DHCPRELEASE of 192.168.10.100 on enp1s0 to 192.168.10.1 port 67 (xid=0xe7be480)
reading from file release.pcap, link-type EN10MB (Ethernet), snapshot length 262144
17:06:29.003672 IP 192.168.10.100.68 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300

$ sudo ip -n pc1 -br addr show enp1s0; sudo ip netns exec pc1 ps -o pid,args -C dhclient
enp1s0@if13      UP             fe80::5054:ff:fe00:1001/64
    PID COMMAND
```

The new `dhclient` found the running one through `/run/dhclient.pid` and stopped it, **`Killed old client process`**, then sent a **DHCPRELEASE** to the server, from the address, and removed it. One packet: a release gets no answer. Kea's lease file shows what the server did with it:

```console runnable
$ sudo cat /var/lib/kea/kea-leases4.csv
address,hwaddr,client_id,valid_lifetime,expire,subnet_id,fqdn_fwd,fqdn_rev,hostname,state,user_context,pool_id
192.168.10.100,52:54:00:00:10:01,,120,1793466455,1,0,0,pc1,0,,0
192.168.10.100,52:54:00:00:10:01,,120,1793466506,1,0,0,pc1,0,,0
192.168.10.100,52:54:00:00:10:01,,0,1793466386,1,0,0,pc1,3,,0
```

One row for each change to a lease, added at the end: Kea never edits a row, and the last one for an address is the lease as it stands. The lease, the renewal, and the release, with a `valid_lifetime` of **0** and a `state` of **3**, released; 0 is a lease in use. **`client_id`** is empty: `dhclient` sent no client identifier, option 61, so Kea knows `pc1` by its MAC. **`expire`** is a time in seconds since 1970, which `date -d @1793466506` turns into a date. *A DHCP server* reads the other columns.

## Coming back: INIT-REBOOT

After a release, the client has nothing to remember, and starts with a DISCOVER:

```console runnable
$ sudo ip netns exec pc1 dhclient -v enp1s0 2>&1 | grep -E "^DHCP|bound"
DHCPDISCOVER on enp1s0 to 255.255.255.255 port 67 interval 3 (xid=0xf2f6fc57)
DHCPOFFER of 192.168.10.100 from 192.168.10.1
DHCPREQUEST for 192.168.10.100 on enp1s0 to 255.255.255.255 port 67 (xid=0x57fcf6f2)
DHCPACK of 192.168.10.100 from 192.168.10.1 (xid=0xf2f6fc57)
bound to 192.168.10.100 -- renewal in 50 seconds.
```

A machine that is shut down, or a laptop that is closed, does not release: its lease is still good when it comes back. **`-x`** stops `dhclient` that way, without a release: it removes the address, and the lease stays in its file and in the server's. Started again, it asks for the address it remembers:

```console runnable
$ sudo ip netns exec pc1 dhclient -x; sudo ip -n pc1 -br addr show enp1s0
Killed old client process
enp1s0@if13      UP             fe80::5054:ff:fe00:1001/64

$ (sudo timeout 4 tcpdump -ni lan0 -w reboot.pcap port 67 or port 68 2>/dev/null &); sleep 1; sudo ip netns exec pc1 dhclient -v enp1s0 2>&1 | grep -E "^DHCP|bound"; sleep 4; tcpdump -nr reboot.pcap
DHCPREQUEST for 192.168.10.100 on enp1s0 to 255.255.255.255 port 67 (xid=0x33923b45)
DHCPACK of 192.168.10.100 from 192.168.10.1 (xid=0x453b9233)
bound to 192.168.10.100 -- renewal in 47 seconds.
reading from file reboot.pcap, link-type EN10MB (Ethernet), snapshot length 262144
17:06:35.229350 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300
17:06:35.230087 IP 192.168.10.1.67 > 192.168.10.100.68: BOOTP/DHCP, Reply, length 301

$ tcpdump -nv -r reboot.pcap -c 1 | grep -E "DHCP-Message|Server-ID|Requested-IP"
reading from file reboot.pcap, link-type EN10MB (Ethernet), snapshot length 262144
	    DHCP-Message (53), length 1: Request
	    Requested-IP (50), length 4: 192.168.10.100

$ sudo journalctl -u kea-dhcp4-server -o cat | grep INIT_REBOOT | tail -n 1 | cut -c 1-220
2026-10-31 17:06:35.229 INFO  [kea-dhcp4.leases/193.281473782247744] DHCP4_INIT_REBOOT [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0x453b9233: client is in INIT-REBOOT state and requests address 192.168.10.100
```

Two messages, not four. A client with a lease it has not seen expire is in **INIT-REBOOT**: it skips the DISCOVER, and broadcasts a REQUEST for the address, with a `Requested-IP` and no `Server-ID`, since it is not taking anyone's offer. It may be on another network now, and the request asks any server there: *is this address still right here?* The server that knows the lease says yes with an ACK.

A server that knows better says no, with a **DHCPNAK**. A laptop that remembers a lease from another network is the usual case; editing `pc1`'s lease file makes one:

```console runnable
$ sudo ip netns exec pc1 dhclient -x
Killed old client process

$ sudo sed -i "s/192.168.10.100;/192.168.99.7;/" /var/lib/dhcp/dhclient.leases; grep fixed-address /var/lib/dhcp/dhclient.leases
  fixed-address 192.168.99.7;

$ (sudo timeout 6 tcpdump -ni lan0 -w nak.pcap port 67 or port 68 2>/dev/null &); sleep 1; sudo ip netns exec pc1 dhclient -v enp1s0 2>&1 | grep -E "^DHCP|bound"; sleep 5; tcpdump -nr nak.pcap
DHCPREQUEST for 192.168.99.7 on enp1s0 to 255.255.255.255 port 67 (xid=0x474cc616)
DHCPNAK from 192.168.10.1 (xid=0x16c64c47)
DHCPDISCOVER on enp1s0 to 255.255.255.255 port 67 interval 3 (xid=0x656c656a)
DHCPOFFER of 192.168.10.100 from 192.168.10.1
DHCPREQUEST for 192.168.10.100 on enp1s0 to 255.255.255.255 port 67 (xid=0x6a656c65)
DHCPACK of 192.168.10.100 from 192.168.10.1 (xid=0x656c656a)
bound to 192.168.10.100 -- renewal in 48 seconds.
reading from file nak.pcap, link-type EN10MB (Ethernet), snapshot length 262144
17:06:41.376593 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300
17:06:41.377292 IP 192.168.10.1.67 > 255.255.255.255.68: BOOTP/DHCP, Reply, length 250
17:06:41.385332 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300
17:06:41.385972 IP 192.168.10.1.67 > 192.168.10.100.68: BOOTP/DHCP, Reply, length 301
17:06:41.386072 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300
17:06:41.386320 IP 192.168.10.1.67 > 192.168.10.100.68: BOOTP/DHCP, Reply, length 301

$ tcpdump -nv -r nak.pcap -c 2 | grep -E "DHCP-Message|Server-ID|Requested-IP|255.255.255.255.6"
reading from file nak.pcap, link-type EN10MB (Ethernet), snapshot length 262144
    0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:01, length 300, xid 0x16c64c47, Flags [none]
	    DHCP-Message (53), length 1: Request
	    Requested-IP (50), length 4: 192.168.99.7
    192.168.10.1.67 > 255.255.255.255.68: BOOTP/DHCP, Reply, length 250, xid 0x16c64c47, Flags [none]
	    DHCP-Message (53), length 1: NACK
	    Server-ID (54), length 4: 192.168.10.1

$ sudo journalctl -u kea-dhcp4-server -o cat | grep -E "NAK" | tail -n 2 | cut -c 1-220
2026-10-31 17:06:41.377 INFO  [kea-dhcp4.packets/193.281473790701888] DHCP4_PACKET_SEND [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0x16c64c47: trying to send packet DHCPNAK (type 6) from 192.168.10.1:67 to 255.255.
```

`192.168.99.7` does not belong on this network, and Kea answered with a NAK, broadcast, as there is no address to send it to; `tcpdump` calls it `NACK`. The NAK has no address and no options, only the server's ID. `dhclient` dropped the remembered lease and started over with a DISCOVER, and got an address that works here, all within ten milliseconds.

Kea sends a NAK to an INIT-REBOOT when it holds a lease for the client and the client asks for another address, as here, or for one outside the client's subnet. A client it holds no lease for gets no answer at all, unless the subnet is set **`"authoritative": true`**; such a client waits out its INIT-REBOOT, ten seconds with `dhclient`, before it starts over with a DISCOVER.

## Someone else has it: DECLINE

A server lends an address it believes free. If a machine set by hand uses an address from the pool, the server cannot know. `pc1` takes `192.168.10.101` by hand, the next free address in the pool:

```console runnable
$ sudo ip -n pc1 addr add 192.168.10.101/24 dev enp1s0; sudo ip -n pc1 -br addr show enp1s0
enp1s0@if13      UP             192.168.10.100/24 192.168.10.101/24 fe80::5054:ff:fe00:1001/64

$ sudo ip netns exec pc2 dhcpcd -4 enp2s0
dhcpcd-10.3.0 starting
network namespace: pc2
DUID 00:03:00:01:52:54:00:00:10:02
enp2s0: IAID 00:00:10:02
enp2s0: soliciting a DHCP lease
enp2s0: offered 192.168.10.101 from 192.168.10.1
enp2s0: probing address 192.168.10.101/24
enp2s0: 52:54:00:00:10:01(52:54:00:00:10:01) claims 192.168.10.101
enp2s0: DAD detected 192.168.10.101
enp2s0: soliciting a DHCP lease
enp2s0: offered 192.168.10.102 from 192.168.10.1
enp2s0: probing address 192.168.10.102/24
enp2s0: leased 192.168.10.102 for 120 seconds
enp2s0: adding route to 192.168.10.0/24
enp2s0: adding default route via 192.168.10.1
```

**`dhcpcd`** is the other DHCP client in Ubuntu, from the package `dhcpcd-base`; *DHCP clients* opens it, its DUID and its IAID. **`-4`** keeps it to IPv4. Before it uses an address, `dhcpcd` **probes** it, as RFC 5227 asks: it sends ARP requests for the address, from `0.0.0.0`, and listens. `pc1` answered, **`claims 192.168.10.101`**: the address is in use, **duplicate address detection** says. So `dhcpcd` sent the server a **DHCPDECLINE** for it, and started again; Kea offered the next, `.102`, which nobody answered for.

What Kea did with the address:

```console runnable
$ sudo grep 192.168.10.101 /var/lib/kea/kea-leases4.csv
192.168.10.101,52:54:00:00:10:02,ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02,120,1793466528,1,0,0,pc2,0,,0
192.168.10.101,,,86400,1793552808,1,0,0,,1,,0

$ sudo journalctl -u kea-dhcp4-server -o cat | grep -E "DECLINE_LEASE" | tail -n 1 | cut -c 1-220
2026-10-31 17:06:48.086 INFO  [kea-dhcp4.leases/193.281473799156032] DHCP4_DECLINE_LEASE Received DHCPDECLINE for addr 192.168.10.101 from client [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:
```

The first row is `pc2`'s lease, lent as the ACK went out. The second is the decline: `state` **1**, declined, with no client, and a lifetime of **86400** seconds, a day, Kea's **probation period**: for a day the address is lent to nobody, in case whoever has it keeps it. Then Kea tries it again. A client that declines takes no address from that offer, so `pc2`'s `client_id`, option 61, is the first in this module: `dhcpcd` sends one, made of `0xff`, an IAID and a DUID, as RFC 4361 says, where `dhclient` sent none.

`dhcpcd -k` releases, as `dhclient -r` does, and the probe's culprit gives its address back:

```console runnable
$ sudo ip netns exec pc2 dhcpcd -4 -k enp2s0; sudo ip -n pc2 -br addr show enp2s0
sending signal ALRM to pid 466
waiting for pid 466 to exit
enp2s0@if14      UP             fe80::5054:ff:fe00:1002/64

$ sudo ip -n pc1 addr del 192.168.10.101/24 dev enp1s0
```

## Only the options: INFORM

A machine whose address is set by hand can still get the rest from the server: it sends a **DHCPINFORM**, from its address, and the server answers with an ACK that lends nothing and carries the options. `dhcpcd -s` does that, with the address it is given:

```console runnable
$ (sudo timeout 12 tcpdump -ni lan0 -w inform.pcap port 67 or port 68 2>/dev/null &); sleep 1; sudo ip netns exec pc2 dhcpcd -4 -s 192.168.10.50/24 enp2s0; sleep 11; tcpdump -nv -r inform.pcap
dhcpcd-10.3.0 starting
network namespace: pc2
DUID 00:03:00:01:52:54:00:00:10:02
enp2s0: IAID 00:00:10:02
enp2s0: probing address 192.168.10.50/24
enp2s0: received approval for 192.168.10.50
enp2s0: adding route to 192.168.10.0/24
enp2s0: adding default route via 192.168.10.1
reading from file inform.pcap, link-type EN10MB (Ethernet), snapshot length 262144
17:07:02.583204 IP (tos 0x0, ttl 64, id 46620, offset 0, flags [none], proto UDP (17), length 328)
    192.168.10.50.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:10:02, length 300, xid 0x417d1dae, secs 4, Flags [none]
	  Client-IP 192.168.10.50
	  Client-Ethernet-Address 52:54:00:00:10:02
	  Vendor-rfc1048 Extensions
	    Magic Cookie 0x63825363
	    DHCP-Message (53), length 1: Inform
	    Parameter-Request (55), length 12:
	      Subnet-Mask (1), Classless-Static-Route (121), Default-Gateway (3), Domain-Name-Server (6)
	      Hostname (12), Domain-Name (15), MTU (26), BR (28)
	      Static-Route (33), NTP (42), Server-ID (54), Unknown (119)
	    MSZ (57), length 2: 1488
	    Client-ID (61), length 15: hardware-type 255, 00:00:10:02:00:03:00:01:52:54:00:00:10:02
	    Hostname (12), length 3: "pc2"
	    Unknown (145), length 1: 1
17:07:02.583746 IP (tos 0x10, ttl 128, id 0, offset 0, flags [DF], proto UDP (17), length 317)
    192.168.10.1.67 > 192.168.10.50.68: BOOTP/DHCP, Reply, length 289, xid 0x417d1dae, Flags [none]
	  Client-IP 192.168.10.50
	  Client-Ethernet-Address 52:54:00:00:10:02
	  Vendor-rfc1048 Extensions
	    Magic Cookie 0x63825363
	    DHCP-Message (53), length 1: ACK
	    Default-Gateway (3), length 4: 192.168.10.1
	    Domain-Name-Server (6), length 4: 192.168.10.1
	    Domain-Name (15), length 8: "lan.test"
	    Server-ID (54), length 4: 192.168.10.1
	    Client-ID (61), length 15: hardware-type 255, 00:00:10:02:00:03:00:01:52:54:00:00:10:02
```

`dhcpcd` probed `192.168.10.50` first and found it free, **`received approval`**, set it, then sent the INFORM, its fourth second on the job, **`secs 4`**. The INFORM has **`Client-IP`**, `ciaddr`, the address it has, and no `Requested-IP`. It went out from `192.168.10.50` with **`ttl 64`**: with an address, `dhcpcd` sends through the kernel's UDP, which fills in the IP header. Three of its options are new: **`MSZ`**, 57, the largest DHCP message it takes, 1488 bytes; **`Client-ID`**, 61; and **145**, from RFC 6704: it can check a FORCERENEW, a server's message that tells a client to renew at once. The ACK has no `Your-IP`, no lease time and no T1 or T2: the options, and nothing lent. `dhcpcd -U` prints what it got, the variables it hands to its own scripts:

```console runnable
$ sudo ip netns exec pc2 dhcpcd -4 -U enp2s0
reason=INFORM
interface=enp2s0
protocol=dhcp
ip_address=192.168.10.50
subnet_mask=255.255.255.0
subnet_cidr=24
broadcast_address=192.168.10.255
network_number=0.0.0.0
routers=192.168.10.1
domain_name_servers=192.168.10.1
domain_name=lan.test
dhcp_message_type=5
dhcp_server_identifier=192.168.10.1
dhcp_client_identifier=ff0000100200030001525400001002
resolvconf=none

$ sudo ip netns exec pc2 dhcpcd -4 -x enp2s0
sending signal TERM to pid 538
waiting for pid 538 to exit
```

**`reason=INFORM`**, and no `dhcp_lease_time`. **`-x`** stops `dhcpcd`, without a release.

## The eight messages

| Type | Message | Sent by | What it says |
| --- | --- | --- | --- |
| 1 | DHCPDISCOVER | a client | is there a server? |
| 2 | DHCPOFFER | a server | this address, with these options |
| 3 | DHCPREQUEST | a client | I take that offer; or, extend my lease (renewing, to the server; rebinding, broadcast); or, is my remembered lease still good? (INIT-REBOOT) |
| 4 | DHCPDECLINE | a client | that address is in use |
| 5 | DHCPACK | a server | yes: the lease, or the options for an INFORM |
| 6 | DHCPNAK | a server | no: start over |
| 7 | DHCPRELEASE | a client | I give the address back |
| 8 | DHCPINFORM | a client with an address | the options only, please |

```mistakes
- **Filtering a capture by the client's address.** Its DISCOVER and REQUEST come from `0.0.0.0`. Filter on `port 67 or port 68`, or on its MAC, `ether host 52:54:00:00:10:01`.
- **Reading the broadcast REQUEST as a fault.** It is broadcast on purpose, so every server that made an offer hears which was taken.
- **Changing an option and expecting the clients to see it at once.** They get it at their next renewal, at T1. Shorten the lease a day before a change, as with a DNS TTL.
- **Setting an address by hand inside the pool.** The server lends it too; a client that probes declines it, and the address is lost for Kea's probation period, a day; a client that does not probe takes it, and both machines lose packets.
- **Waiting for an answer to a DHCPRELEASE.** None comes. Kea's lease file, with a lifetime of 0 and state 3, shows it arrived.
- **Two `dhclient`s with the default files, in two namespaces.** They share `/run/dhclient.pid` and `/var/lib/dhcp/dhclient.leases`: the second stops the first, and rewrites its leases.
- **`dhclient -x` to give an address back.** It stops the client and removes the address, but sends no release: the server holds the lease until it expires. `-r` releases.
```

```quiz
id: hdw-zero
question: "Why does a DHCPDISCOVER go from `0.0.0.0` to `255.255.255.255`?"
options:
  - text: "The client has no address to send from, and does not know the server's; the broadcast reaches every machine on the cable"
    correct: true
  - "`0.0.0.0` is the address of the DHCP server"
  - "So that routers pass it on to servers on other networks"
  - "DHCP works only with broadcasts, from the first message to the last"
explain: "`0.0.0.0` means no address, and the limited broadcast goes to every machine on the link and no further. Renewals, releases and informs go from the client's address, once it has one."
```

```quiz
id: hdw-request
question: "The client has an offer from `192.168.10.1`. Why is its DHCPREQUEST broadcast, and not sent to `192.168.10.1`?"
options:
  - text: "It still has no address, and every server that made an offer must hear which one was taken"
    correct: true
  - "Broadcasts are faster than packets sent to one address"
  - "The server only listens for broadcasts"
  - "It is not: the REQUEST goes to the server's address"
explain: "The `Server-ID` option in the REQUEST names the server whose offer it takes; the others see that theirs was not, and put their addresses back in the pool."
```

```quiz
id: hdw-t1t2
question: "A server lends an address for 3600 seconds and sends no T1 or T2. When does the client first ask to renew, and when does it start broadcasting its requests?"
options:
  - text: "At about 1800 seconds, to the server, and at 3150 seconds, to any server"
    correct: true
  - "At 3600 seconds, when the lease runs out"
  - "At 1800 seconds, broadcast, and at 3600 seconds, to the server"
  - "Never: without T1 and T2 the lease cannot be renewed"
explain: "RFC 2131 sets T1 to half the lease and T2 to seven eighths of it. At T1 the client renews with the server that lent the address; at T2 it rebinds, broadcasting, in case that server is gone."
```

```quiz
id: hdw-reboot
question: "A laptop wakes up with a lease it has not seen expire. What does it send first?"
options:
  - text: "A DHCPREQUEST for the remembered address, broadcast, with no `Server-ID`"
    correct: true
  - "A DHCPDISCOVER, as every client starts with"
  - "A DHCPREQUEST sent straight to the server that lent the address"
  - "A DHCPINFORM, to check the options"
explain: "That is INIT-REBOOT: two messages, REQUEST and ACK, in place of four. A server that knows the address is wrong for that network answers with a NAK, and the client starts over with a DISCOVER."
```

```quiz
id: hdw-decline
question: "`dhcpcd` is offered `192.168.10.101`, and another machine answers its ARP probe for that address. What happens next?"
options:
  - text: "`dhcpcd` sends a DHCPDECLINE and starts over; Kea keeps the address from everyone for its probation period, a day by default"
    correct: true
  - "`dhcpcd` takes the address anyway, as the server lent it"
  - "The server sends a DHCPNAK to the other machine"
  - "`dhcpcd` sends a DHCPRELEASE, and the server offers the same address again"
explain: "The declined address could still be in use when the server would lend it next, so Kea lends it to nobody for `decline-probation-period`, 86400 seconds unless set."
```

```task
id: hdw-lease
title: A lease for pc2
goal: |
  In the lab machine, `pc2` has no address. Get it a lease from the lab machine's DHCP server, which already runs, and find out how long the lease is and when, by the server's word, `pc2` should renew it, in seconds. Write the two numbers, the lease's length first, one per line, to `/home/learner/lab/dhcp/how-dhcp-works/times.txt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "valid-lifetime": 900,
      "renew-timer": 300,
      "rebind-timer": 600,
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [
                  { "name": "routers", "data": "192.168.10.1" },
                  { "name": "domain-name-servers", "data": "192.168.10.1" },
                  { "name": "domain-name", "data": "corp.test" }
              ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server'
  rm -rf /home/learner/lab/dhcp/how-dhcp-works; mkdir -p /home/learner/lab/dhcp/how-dhcp-works
hints:
  - '`sudo ip netns exec pc2 dhcpcd -4 enp2s0` gets `pc2` a lease; `dhclient -v enp2s0` does too.'
  - 'The ACK carries the lease time, option 51, and the renewal time, T1, option 58.'
  - '`dhcpcd -4 -U enp2s0` prints them as `dhcp_lease_time` and `dhcp_renewal_time`; `dhclient` writes them to its lease file.'
checks:
  - name: pc2 has an address from the pool
    run: |
      lab run 'ip -n pc2 -4 -br addr show enp2s0' | grep -Eo '192\.168\.10\.1[0-9]{2}/24' | head -n 1 | sed 's/.*/an address from the pool/'
    expect: an address from the pool
  - name: times.txt has the lease time and T1
    run: |
      sed 's/[[:space:]]*$//' /home/learner/lab/dhcp/how-dhcp-works/times.txt
    expect: |
      900
      300
solution: |
  lab run 'ip netns exec pc2 dhcpcd -4 enp2s0 >/dev/null 2>&1; ip netns exec pc2 dhcpcd -4 -U enp2s0 | grep -E "dhcp_lease_time|dhcp_renewal_time"'
  printf '%s\n' 900 300 > /home/learner/lab/dhcp/how-dhcp-works/times.txt
```

```task
id: hdw-dora
title: Catch all four
goal: |
  In the lab machine, `pc1` has no address. Capture it getting a lease from the lab machine's DHCP server, from the DISCOVER to the ACK, into `/home/learner/lab/dhcp/how-dhcp-works/dora.pcap`, and leave `pc1` with its lease.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "valid-lifetime": 3600,
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [ { "name": "routers", "data": "192.168.10.1" } ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server'
  rm -rf /home/learner/lab/dhcp/how-dhcp-works; mkdir -p /home/learner/lab/dhcp/how-dhcp-works
hints:
  - '`tcpdump -w FILE` writes the packets to a file; start it before the client, on `lan0`, in the background.'
  - 'Filter on `port 67 or port 68`; the client has no address to filter on.'
  - '`sudo ip netns exec pc1 dhclient -v enp1s0` gets the lease. Read the capture back with `tcpdump -nv -r FILE`.'
checks:
  - name: dora.pcap holds a DISCOVER, an OFFER, a REQUEST and an ACK, in that order
    run: |
      lab run 'tcpdump -nv -r /home/learner/lab/dhcp/how-dhcp-works/dora.pcap 2>/dev/null' | grep -o 'DHCP-Message (53), length 1: [A-Za-z]*' | awk '{print $NF}' | tr '\n' ' ' | grep -o 'Discover Offer Request ACK'
    expect: Discover Offer Request ACK
  - name: pc1 has an address from the pool
    run: |
      lab run 'ip -n pc1 -4 -br addr show enp1s0' | grep -Eo '192\.168\.10\.1[0-9]{2}/24' | head -n 1 | sed 's/.*/an address from the pool/'
    expect: an address from the pool
solution: |
  lab run '(timeout 8 tcpdump -ni lan0 -w /home/learner/lab/dhcp/how-dhcp-works/dora.pcap port 67 or port 68 >/dev/null 2>&1 &); sleep 1; ip netns exec pc1 dhclient enp1s0 >/dev/null 2>&1; sleep 8'
```

```task
id: hdw-release
title: Give it back
goal: |
  In the lab machine, `pc1` has a lease from the lab machine's DHCP server, and is leaving the network. Give its lease back to the server, so that the server can lend the address again at once, and leave `pc1` with no IPv4 address and no DHCP client running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "valid-lifetime": 3600,
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [ { "name": "routers", "data": "192.168.10.1" } ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server; ip netns exec pc1 dhclient enp1s0' >/dev/null 2>&1
hints:
  - 'A client that just stops, or an address taken off by hand, leaves the lease with the server until it expires.'
  - '`dhclient -r` sends a DHCPRELEASE, removes the address and stops the running `dhclient`.'
  - 'Kea''s `/var/lib/kea/kea-leases4.csv` shows a released lease as a last row with a lifetime of 0.'
checks:
  - name: the server has the lease back
    run: |
      lab run 'grep 52:54:00:00:10:01 /var/lib/kea/kea-leases4.csv | tail -n 1' | cut -d, -f 4 | sed 's/^0$/given back/'
    expect: given back
  - name: pc1 has no IPv4 address
    run: |
      lab run 'ip -n pc1 -4 -br addr show enp1s0' | grep -c 192.168.10
    expect: "0"
  - name: no DHCP client runs
    run: |
      lab run 'pgrep -c -x "dhclient|dhcpcd"'
    expect: "0"
solution: |
  lab run 'ip netns exec pc1 dhclient -r enp1s0'
```
