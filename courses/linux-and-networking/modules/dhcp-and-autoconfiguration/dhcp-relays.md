---
id: dhcp-relays
title: "DHCP relays"
summary: "Serve a second network from one DHCP server: see a client's broadcast stop at the router, run ISC's `dhcrelay` there to carry it on, give Kea a subnet for the far network, read `giaddr` and `hops` in a capture, have the relay add option 82 and choose a client's options by it with a Kea class, and run the relay as a systemd service."
minutes: 45
objectives:
  - Say why a client's DISCOVER does not cross a router, and what a relay agent does with it
  - Run `dhcrelay` with downstream and upstream interfaces, and read what it prints
  - Give Kea a subnet for each relayed network, and find in a capture the `giaddr` it chooses that subnet by
  - Have the relay add option 82, and give the clients behind one relay port their own options with a Kea client class
  - Run the relay as a systemd service, and say where a renewal goes
sources:
  - title: "RFC 2131: Dynamic Host Configuration Protocol"
    url: https://www.rfc-editor.org/rfc/rfc2131
  - title: "RFC 1542: Clarifications and Extensions for the Bootstrap Protocol"
    url: https://www.rfc-editor.org/rfc/rfc1542
  - title: "RFC 3046: DHCP Relay Agent Information Option"
    url: https://www.rfc-editor.org/rfc/rfc3046
  - title: "dhcrelay(8)"
    url: https://manpages.debian.org/unstable/isc-dhcp-relay/dhcrelay.8.en.html
  - title: "Kea ARM: The DHCPv4 Server"
    url: https://kea.readthedocs.io/en/stable/arm/dhcp4-srv.html
  - title: "Kea ARM: Client Classification"
    url: https://kea.readthedocs.io/en/stable/arm/classify.html
resources:
  - title: "Kea ARM: Using a Specific Relay Agent for a Subnet"
    url: https://kea.readthedocs.io/en/stable/arm/dhcp4-srv.html#using-a-specific-relay-agent-for-a-subnet
    kind: reference
    note: "The `relay` parameter of a subnet, for relays whose own address is not in the subnet they serve."
  - title: "dnsmasq(8)"
    url: https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html
    kind: reference
    note: "`--dhcp-relay`, dnsmasq's own relay, which can run beside its DNS server."
  - title: "systemd.network(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html
    kind: reference
    note: "`DHCPRelay=` and the `[DHCPRelay]` section, networkd's relay, added in systemd 261."
---

## Two networks and a router

*A DHCP server* served one network, `lan0`'s. Most DHCP servers serve many: one machine, or a pair, for all the networks of a building or a campus, with routers between them. `dhcp-lab far` adds a second network to the lab:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dhcp-lab far

$ ip -br -4 addr show lan0; ip route show 192.168.20.0/24
lan0             UP             192.168.10.1/24
192.168.20.0/24 via 192.168.10.254 dev lan0

$ sudo ip -n r1 -br -4 addr; sudo ip -n r1 route
lo               UNKNOWN        127.0.0.1/8
eth0@if15        UP             192.168.10.254/24
eth1@if11        UP             192.168.20.1/24
192.168.10.0/24 dev eth0 proto kernel scope link src 192.168.10.254
192.168.20.0/24 dev eth1 proto kernel scope link src 192.168.20.1

$ sudo ip netns exec r1 sysctl net.ipv4.ip_forward
net.ipv4.ip_forward = 1

$ sudo ip -n pc3 -br addr show enp3s0
enp3s0@if16      UP             fe80::5054:ff:fe00:2003/64
```

- **`r1`** is a namespace that routes: its **`eth0`** is on the LAN, as `192.168.10.254`, and its **`eth1`** on a second network, `192.168.20.0/24`, as `192.168.20.1`. `ip_forward` is on, so it passes packets from one network to the other.
- **`pc3`** is a namespace on the far network, with its NIC **`enp3s0`** and, for now, only the IPv6 link-local address every interface gives itself.
- The lab machine reaches the far network through `r1`, at `192.168.10.254`.

## A broadcast stops at the router

Kea, with the LAN's subnet only:

```console runnable
$ sudo tee /etc/kea/kea-dhcp4.conf >/dev/null <<'EOF'
> {
> "Dhcp4": {
>     "interfaces-config": { "interfaces": [ "lan0" ] },
>     "control-socket": { "socket-type": "unix", "socket-name": "kea4-ctrl-socket" },
>     "subnet4": [
>         {
>             "id": 1,
>             "subnet": "192.168.10.0/24",
>             "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
>             "option-data": [
>                 { "name": "routers", "data": "192.168.10.1" },
>                 { "name": "domain-name", "data": "lan.test" }
>             ]
>         }
>     ]
> }
> }
> EOF

$ sudo systemctl start kea-dhcp4-server; sleep 1; systemctl is-active kea-dhcp4-server
active
```

`pc3` asks, with `dhcpcd -1`, which gets one lease and exits, and `-t 10`, which gives up after ten seconds. Two `tcpdump`s in `r1` write what they see on each side of it to files in the lab machine's `/tmp`, and stop by themselves after 14 seconds:

```console runnable
$ sudo sh -c "ip netns exec r1 timeout 14 tcpdump -ni eth1 -w /tmp/eth1.pcap port 67 or port 68 >/dev/null 2>&1 &"; sudo sh -c "ip netns exec r1 timeout 14 tcpdump -ni eth0 -w /tmp/eth0.pcap port 67 or port 68 >/dev/null 2>&1 &"; sleep 2; sudo ip netns exec pc3 dhcpcd -4 -1 -t 10 enp3s0
dhcpcd-10.3.0 starting
network namespace: pc3
DUID 00:03:00:01:52:54:00:00:20:03
enp3s0: IAID 00:00:20:03
enp3s0: soliciting a DHCP lease
enp3s0: probing for an IPv4LL address
timed out
dhcpcd exited
```

No answer. **IPv4LL** is IPv4 link-local: with no server, dhcpcd looks for an address in `169.254.0.0/16` that it can pick for itself, as RFC 3927 lets it, and ran out of time first. The captures:

```console runnable
$ sleep 3; sudo tcpdump -n -r /tmp/eth1.pcap 2>/dev/null; sudo tcpdump -n -r /tmp/eth0.pcap 2>/dev/null | grep -c .
18:11:41.352571 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
18:11:46.056746 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
0

$ sudo journalctl -u kea-dhcp4-server -o cat | grep -c 52:54:00:00:20:03
0
```

`eth1` saw `pc3`'s two DISCOVERs, five seconds apart; `eth0`, the LAN side, saw nothing, and Kea's log has nothing with `pc3`'s MAC. `r1` forwards packets addressed to a machine on another network; `255.255.255.255` is the **limited broadcast**, which, as *How DHCP works* said, goes to every machine on the link and no further. A router does not pass it on, and the DISCOVER ends at `r1`.

## A relay agent

A **relay agent** carries it: a program on the router, or on any machine of the far network, that takes clients' broadcasts and sends them on to a server, as ordinary unicast packets, and passes the server's answers back. BOOTP's RFC 1542 set out what a relay agent does, and DHCP's RFC 2131 kept it. Kea is a server, with no relay of its own; ISC's relay is **`dhcrelay`**, of ISC DHCP, in the package `isc-dhcp-relay`. It runs in `r1`:

```console runnable
$ sudo ip netns exec r1 dhcrelay -4 -id eth1 -iu eth0 192.168.10.1
Requesting: eth1 as upstream: N downstream: Y
Requesting: eth0 as upstream: Y downstream: N
Internet Systems Consortium DHCP Relay Agent 4.4.3-P1
Copyright 2004-2022 Internet Systems Consortium.
All rights reserved.
For info, please visit https://www.isc.org/software/dhcp/
Listening on LPF/eth0/52:54:00:00:10:fd
Sending on   LPF/eth0/52:54:00:00:10:fd
Listening on LPF/eth1/52:54:00:00:20:fe
Sending on   LPF/eth1/52:54:00:00:20:fe
Sending on   Socket/fallback
```

- **`-4`**: relay DHCPv4, the default; `-6` relays DHCPv6.
- **`-id eth1`**: a **downstream** interface, the side of the clients, where requests come in.
- **`-iu eth0`**: an **upstream** interface, the side of the servers, where their replies come in.
- **`192.168.10.1`**: the server. A relay can be given several, and sends each request to each of them.

The two `Requesting:` lines say what it made of that: `eth1` downstream only, `eth0` upstream only. Then ISC's banner, 4.4.3-P1, the last release of ISC DHCP. **`LPF`**, the Linux Packet Filter, is a packet socket on each interface, as `dhclient` had in *How DHCP works*: it sees the broadcasts of clients that have no address, and sends to clients that have none yet. **`Socket/fallback`** is an ordinary UDP socket, which sends by the routing table.

`dhcrelay` went to the background:

```console runnable
$ ps -o user,pid,args -C dhcrelay; sudo ip netns identify $(pgrep -x dhcrelay); cat /run/dhcrelay.pid
USER         PID COMMAND
root         290 dhcrelay -4 -id eth1 -iu eth0 192.168.10.1
r1
290
```

It runs as root, in `r1`, with its PID in `/run/dhcrelay.pid`.

## The server needs a subnet

`pc3` again:

```console runnable
$ sudo ip netns exec pc3 dhcpcd -4 -1 -t 10 enp3s0
dhcpcd-10.3.0 starting
network namespace: pc3
DUID 00:03:00:01:52:54:00:00:20:03
enp3s0: IAID 00:00:20:03
enp3s0: soliciting a DHCP lease
enp3s0: probing for an IPv4LL address
timed out
dhcpcd exited
```

Still nothing; but this time Kea heard of it. Its log, with the start of each line cut, and the client's MAC and transaction ID cut from the middle:

```console runnable
$ sudo journalctl -u kea-dhcp4-server -o cat | grep 52:54:00:00:20:03 | grep -v QUERY_LABEL | sed "s/^.*\] //; s/ \[hwtype.*tid=[0-9a-fx]*:/:/" | head -n 2
DHCP4_PACKET_RECEIVED: DHCPDISCOVER (type 1) received from 192.168.10.254 to 192.168.10.1 on interface lan0
DHCP4_PACKET_NAK_0001: failed to select a subnet for incoming packet, src 192.168.10.254, type DHCPDISCOVER
```

The DISCOVER came from the relay, `192.168.10.254`, to Kea's own address, and Kea dropped it: **`DHCP4_PACKET_NAK_0001`**, *failed to select a subnet*, which Kea's message reference explains as a packet from a subnet the server has no configuration for. A relayed message, the Kea manual says, is "accepted through any interface. The giaddr set by the relay agent is used to select the subnet." **`giaddr`**, the gateway address, is the field the relay writes its own address on the clients' network into, here `eth1`'s `192.168.20.1`; Kea's only subnet is `192.168.10.0/24`.

The relay says nothing about it. In the background it writes its start to the journal, and nothing about the messages it relays:

```console runnable
$ sudo journalctl -t dhcrelay -o cat | tail -n 3
Listening on LPF/eth1/52:54:00:00:20:fe
Sending on   LPF/eth1/52:54:00:00:20:fe
Sending on   Socket/fallback
```

## A subnet for the far network

A second subnet, in `subnet4`. Kea's packaged file has comments, which Python's `json` module refuses; this one has none, so `json` reads it, adds the subnet and writes it back, and `jq` shows it:

```console runnable
$ sudo python3 - <<'EOF'
> import json
> p = "/etc/kea/kea-dhcp4.conf"
> c = json.load(open(p))
> c["Dhcp4"]["subnet4"].append({
>     "id": 2,
>     "subnet": "192.168.20.0/24",
>     "pools": [{"pool": "192.168.20.100 - 192.168.20.199"}],
>     "option-data": [{"name": "routers", "data": "192.168.20.1"}, {"name": "domain-name", "data": "far.test"}],
> })
> json.dump(c, open(p, "w"), indent=4)
> EOF

$ sudo jq ".Dhcp4.subnet4[1]" /etc/kea/kea-dhcp4.conf
{
  "id": 2,
  "subnet": "192.168.20.0/24",
  "pools": [
    {
      "pool": "192.168.20.100 - 192.168.20.199"
    }
  ],
  "option-data": [
    {
      "name": "routers",
      "data": "192.168.20.1"
    },
    {
      "name": "domain-name",
      "data": "far.test"
    }
  ]
}
```

Its router is `r1`'s address on the far network, not Kea's. Kea checks the file, and reads it again, as *A DHCP server* did:

```console runnable
$ sudo kea-dhcp4 -t /etc/kea/kea-dhcp4.conf >/dev/null 2>&1; echo "exit $?"
exit 0

$ echo "{ \"command\": \"config-reload\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -c
{"arguments":{"hash":"6FC487D233AE7669E21DC386749B6B41D49791705873BEED4DF0B1D5874A20E6"},"result":0,"text":"Configuration successful."}
```

## The lease, on both sides

`pc3` asks again, with `dhcpcd` as a daemon this time, with `r1`'s two `tcpdump`s running:

```console runnable
$ sudo sh -c "ip netns exec r1 timeout 15 tcpdump -ni eth1 -w /tmp/eth1.pcap port 67 or port 68 >/dev/null 2>&1 &"; sudo sh -c "ip netns exec r1 timeout 15 tcpdump -ni eth0 -w /tmp/eth0.pcap port 67 or port 68 >/dev/null 2>&1 &"; sleep 2; sudo ip netns exec pc3 dhcpcd -4 enp3s0
dhcpcd-10.3.0 starting
network namespace: pc3
DUID 00:03:00:01:52:54:00:00:20:03
enp3s0: IAID 00:00:20:03
enp3s0: soliciting a DHCP lease
enp3s0: offered 192.168.20.100 from 192.168.10.1
enp3s0: probing address 192.168.20.100/24
enp3s0: leased 192.168.20.100 for 7200 seconds
enp3s0: adding route to 192.168.20.0/24
enp3s0: adding default route via 192.168.20.1
```

*Offered … from `192.168.10.1`*: from the server, not from the relay. The two sides, once the `tcpdump`s have stopped:

```console runnable
$ sleep 14; sudo tcpdump -n -r /tmp/eth1.pcap 2>/dev/null; echo; sudo tcpdump -n -r /tmp/eth0.pcap 2>/dev/null
18:12:06.332560 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
18:12:06.335220 IP 192.168.20.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 300
18:12:06.335550 IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
18:12:06.336459 IP 192.168.20.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 300

18:12:06.332832 IP 192.168.10.254.67 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
18:12:06.335083 IP 192.168.10.1.67 > 192.168.20.1.67: BOOTP/DHCP, Reply, length 300
18:12:06.335603 IP 192.168.10.254.67 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
18:12:06.336391 IP 192.168.10.1.67 > 192.168.20.1.67: BOOTP/DHCP, Reply, length 300
```

On `eth1`, the far side, `pc3`'s DISCOVER and REQUEST are broadcasts, as on the LAN, and the OFFER and ACK come from the relay, `192.168.20.1`, to the address being offered, `.100`. On `eth0`, the LAN side, the same four messages are unicasts between the relay and the server, both on port 67: the relay sends from `192.168.10.254`, its address on that side, and Kea answers to `192.168.20.1`. The fields, on the LAN side:

```console runnable
$ sudo tcpdump -nv -r /tmp/eth0.pcap 2>/dev/null | head -n 24
18:12:06.332832 IP (tos 0x0, ttl 64, id 16780, offset 0, flags [DF], proto UDP (17), length 328)
    192.168.10.254.67 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300, hops 1, xid 0x97ef7771, Flags [none]
	  Gateway-IP 192.168.20.1
	  Client-Ethernet-Address 52:54:00:00:20:03
	  Vendor-rfc1048 Extensions
	    Magic Cookie 0x63825363
	    DHCP-Message (53), length 1: Discover
	    Parameter-Request (55), length 12:
	      Subnet-Mask (1), Classless-Static-Route (121), Default-Gateway (3), Domain-Name-Server (6)
	      Hostname (12), Domain-Name (15), MTU (26), BR (28)
	      Static-Route (33), NTP (42), Server-ID (54), Unknown (119)
	    MSZ (57), length 2: 1488
	    Client-ID (61), length 15: hardware-type 255, 00:00:20:03:00:03:00:01:52:54:00:00:20:03
	    Hostname (12), length 3: "pc3"
	    Auto-Configure (116), length 1: Y
	    Unknown (145), length 1: 1
18:12:06.335083 IP (tos 0x10, ttl 128, id 0, offset 0, flags [DF], proto UDP (17), length 328)
    192.168.10.1.67 > 192.168.20.1.67: BOOTP/DHCP, Reply, length 300, hops 1, xid 0x97ef7771, Flags [none]
	  Your-IP 192.168.20.100
	  Gateway-IP 192.168.20.1
	  Client-Ethernet-Address 52:54:00:00:20:03
	  Vendor-rfc1048 Extensions
	    Magic Cookie 0x63825363
	    DHCP-Message (53), length 1: Offer
```

- **`hops 1`**: the relay added one to `hops`, which the client sent as 0. A relay drops a request whose `hops` has reached its **`-c`**, 10 by default, so that a loop of relays cannot pass one around for ever.
- **`Gateway-IP 192.168.20.1`**: the `giaddr`, which the client sent empty, as `0.0.0.0`.
- **`Client-Ethernet-Address`** and the options are the client's, as it sent them: the relay changed only `hops` and `giaddr`.
- Kea's OFFER has the same `xid`, `hops` and `Gateway-IP`, and `Your-IP` is the address it offers. RFC 2131 says where it goes: when `giaddr` is not zero, "the server sends any return messages to the 'DHCP server' port on the BOOTP relay agent whose address appears in 'giaddr'".

The OFFER on `eth1` is the same message, passed on:

```console runnable
$ sudo tcpdump -nv -r /tmp/eth1.pcap 2>/dev/null | sed -n "/Reply/,/Client-Ethernet/p" | head -n 4
    192.168.20.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 300, hops 1, xid 0x97ef7771, Flags [none]
	  Your-IP 192.168.20.100
	  Gateway-IP 192.168.20.1
	  Client-Ethernet-Address 52:54:00:00:20:03
```

The relay looks at `giaddr` to find the interface the client is on, the one with that address, and sends the reply there. `pc3` did not set the broadcast flag, `Flags [none]`, so it goes to the address offered and the client's MAC, as a reply on the LAN would.

Kea's log of it, and the lease:

```console runnable
$ sudo journalctl -u kea-dhcp4-server -o cat | grep 52:54:00:00:20:03 | grep -E "LEASE_OFFER|PACKET_SEND|LEASE_ALLOC" | sed "s/^.*\] //; s/ \[hwtype.*tid=[0-9a-fx]*:/:/"
DHCP4_LEASE_OFFER: lease 192.168.20.100 will be offered
DHCP4_PACKET_SEND: trying to send packet DHCPOFFER (type 2) from 192.168.10.1:67 to 192.168.20.1:67 on interface lan0
DHCP4_LEASE_ALLOC: lease 192.168.20.100 has been allocated for 7200 seconds
DHCP4_PACKET_SEND: trying to send packet DHCPACK (type 5) from 192.168.10.1:67 to 192.168.20.1:67 on interface lan0

$ sudo tail -n 1 /var/lib/kea/kea-leases4.csv | cut -d, -f1-9
192.168.20.100,52:54:00:00:20:03,ff:00:00:20:03:00:03:00:01:52:54:00:00:20:03,7200,1793477526,2,0,0,pc3
```

The lease file's sixth column, **`subnet_id`**, is `2`: the far subnet, chosen by `giaddr`. 7200 seconds is Kea's default `valid-lifetime`, since this file sets none. What `pc3` got:

```console runnable
$ sudo ip netns exec pc3 dhcpcd -4 -U enp3s0 | grep -E "^(ip_address|routers|domain_name|dhcp_server_identifier)="; sudo ip -n pc3 route
ip_address=192.168.20.100
routers=192.168.20.1
domain_name=far.test
dhcp_server_identifier=192.168.10.1
default via 192.168.20.1 dev enp3s0 proto dhcp src 192.168.20.100 metric 1011
192.168.20.0/24 dev enp3s0 proto dhcp scope link src 192.168.20.100 metric 1011
```

`dhcp_server_identifier` is Kea's address. To the client, the server is `192.168.10.1`, and the relay is not in its lease at all.

## What the relay does

**`-d`** keeps `dhcrelay` in the foreground, with a line for each thing it does; `timeout 10` stops it. The background relay first, and `pc3`'s lease with it, released with `dhcpcd -k`:

```console runnable
$ sudo ip netns exec r1 pkill -x dhcrelay; sudo ip netns exec pc3 dhcpcd -4 -k enp3s0 >/dev/null 2>&1; sleep 1

$ sudo sh -c "ip netns exec r1 timeout 10 dhcrelay -4 -d -id eth1 -iu eth0 192.168.10.1 > /tmp/relay.txt 2>&1 &"; sleep 2; sudo ip netns exec pc3 dhcpcd -4 -1 -t 15 enp3s0 >/dev/null 2>&1; sleep 8; sed -n "/Socket/,\$p" /tmp/relay.txt
Sending on   Socket/fallback
Forwarded BOOTREQUEST for 52:54:00:00:20:03 to 192.168.10.1
BOOTREPLY giaddr: 192.168.20.1

Forwarded BOOTREPLY for 52:54:00:00:20:03 to 192.168.20.100
Forwarded BOOTREQUEST for 52:54:00:00:20:03 to 192.168.10.1
BOOTREPLY giaddr: 192.168.20.1

Forwarded BOOTREPLY for 52:54:00:00:20:03 to 192.168.20.100
```

One `BOOTREQUEST` and one `BOOTREPLY` for the DISCOVER and OFFER, and again for the REQUEST and ACK: the relay works in BOOTP's terms, and does not look at which DHCP message it carries. What it does, for each:

- A **request**, from a downstream interface: if `giaddr` is `0.0.0.0`, it writes in the address of the interface it came in on; it adds one to `hops`; and it sends the request to each server on its command line.
- A **reply**, from an upstream interface: it finds the interface whose address is the reply's `giaddr`, and sends the reply there, to the client.

## Relay agent information

**`giaddr`** tells the server which network a client is on. **Relay agent information**, option **82**, from RFC 3046, can say more: which port of a switch, or which interface of the relay, the request came in on, in its **Circuit ID** sub-option, 1; and which subscriber or device, in its **Remote ID** sub-option, 2. **`-a`** makes `dhcrelay` add it, with the interface's name as the circuit ID; it sends no remote ID unless told to:

```console runnable
$ sudo ip netns exec r1 dhcrelay -4 -q -a -id eth1 -iu eth0 192.168.10.1
Requesting: eth1 as upstream: N downstream: Y
Requesting: eth0 as upstream: Y downstream: N

$ sudo sh -c "ip netns exec r1 timeout 8 tcpdump -ni eth0 -w /tmp/e0.pcap port 67 >/dev/null 2>&1 &"; sudo sh -c "ip netns exec r1 timeout 8 tcpdump -ni eth1 -w /tmp/e1.pcap port 67 or port 68 >/dev/null 2>&1 &"; sleep 2; sudo ip netns exec pc3 dhcpcd -4 enp3s0 >/dev/null 2>&1; sleep 7

$ sudo tcpdump -nv -r /tmp/e0.pcap 2>/dev/null | grep -E "BOOTP|Agent-Information|Circuit-ID"; echo; sudo tcpdump -nv -r /tmp/e1.pcap 2>/dev/null | grep -E "BOOTP|Agent-Information|Circuit-ID"
    192.168.10.254.67 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 301, hops 1, xid 0x30ba98bc, Flags [none]
	    Agent-Information (82), length 6:
	      Circuit-ID SubOption 1, length 4: eth1
    192.168.10.1.67 > 192.168.20.1.67: BOOTP/DHCP, Reply, length 308, hops 1, xid 0x30ba98bc, Flags [none]
	    Agent-Information (82), length 6:
	      Circuit-ID SubOption 1, length 4: eth1

    0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300, xid 0x30ba98bc, Flags [none]
    192.168.20.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 300, hops 1, xid 0x30ba98bc, Flags [none]
```

On `eth0`, the relayed DISCOVER has option 82, with `eth1` as its circuit ID, and Kea's OFFER has it too: a server copies the option into its reply, as RFC 3046 asks. On `eth1`, neither has it: the relay takes it out of the reply before passing it on, and the client never sees it. **`-m`** says what to do with a request that already has an option 82, from a relay before this one: `append`, `replace`, `forward` or `discard`. **`-D`** drops replies whose option 82 is not the one this relay would add.

## A class for a relay port

Kea can choose a client's options by its option 82. A **client class**, in `client-classes` under `Dhcp4`, has a **`name`**, a **`test`**, an expression Kea works out for each message, and options of its own for the clients that pass the test. **`relay4[1].hex`** is sub-option 1 of option 82, the circuit ID, as text, and an empty string when the message has none. A class for the clients that come in through `eth1`:

```console runnable
$ sudo python3 - <<'EOF'
> import json
> p = "/etc/kea/kea-dhcp4.conf"
> c = json.load(open(p))
> c["Dhcp4"]["client-classes"] = [{
>     "name": "port-eth1",
>     "test": "relay4[1].hex == 'eth1'",
>     "option-data": [{"name": "domain-name", "data": "port1.far.test"}],
> }]
> json.dump(c, open(p, "w"), indent=4)
> EOF

$ sudo jq -c ".Dhcp4[\"client-classes\"]" /etc/kea/kea-dhcp4.conf
[{"name":"port-eth1","test":"relay4[1].hex == 'eth1'","option-data":[{"name":"domain-name","data":"port1.far.test"}]}]

$ echo "{ \"command\": \"config-reload\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -r .text
Configuration successful.
```

`dhcpcd -n` makes the running `dhcpcd` ask again now; it says, on its standard error, which it signalled. A few seconds later, its lease:

```console runnable
$ sudo ip netns exec pc3 dhcpcd -4 -n enp3s0 >/dev/null; sleep 3; sudo ip netns exec pc3 dhcpcd -4 -U enp3s0 | grep -E "^(routers|domain_name)="
sending signal HUP to pid 505
routers=192.168.20.1
domain_name=far.test
```

Still `far.test`. The class matched, but the subnet has a `domain-name` too, and the subnet's wins. The Kea manual sets the order: "Options defined in classes override any global options, and in turn are overridden by options defined for an individual subnet, shared network, pool, or reservation." The subnet keeps only its router:

```console runnable
$ sudo python3 - <<'EOF'
> import json
> p = "/etc/kea/kea-dhcp4.conf"
> c = json.load(open(p))
> s = c["Dhcp4"]["subnet4"][1]
> s["option-data"] = [o for o in s["option-data"] if o["name"] == "routers"]
> json.dump(c, open(p, "w"), indent=4)
> EOF

$ sudo jq -c ".Dhcp4.subnet4[1][\"option-data\"]" /etc/kea/kea-dhcp4.conf
[{"name":"routers","data":"192.168.20.1"}]

$ echo "{ \"command\": \"config-reload\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -r .text
Configuration successful.

$ sudo ip netns exec pc3 dhcpcd -4 -n enp3s0 >/dev/null; sleep 3; sudo ip netns exec pc3 dhcpcd -4 -U enp3s0 | grep -E "^(routers|domain_name)="
sending signal HUP to pid 505
routers=192.168.20.1
domain_name=port1.far.test
```

`port1.far.test`. A relay without `-a` adds no option 82, the class does not match, and the subnet now has no domain to give:

```console runnable
$ sudo ip netns exec r1 pkill -x dhcrelay; sleep 1; sudo ip netns exec r1 dhcrelay -4 -q -id eth1 -iu eth0 192.168.10.1
Requesting: eth1 as upstream: N downstream: Y
Requesting: eth0 as upstream: Y downstream: N

$ sudo ip netns exec pc3 dhcpcd -4 -n enp3s0 >/dev/null; sleep 3; sudo ip netns exec pc3 dhcpcd -4 -U enp3s0 | grep -E "^(routers|domain_name)="
sending signal HUP to pid 505
routers=192.168.20.1
```

No `domain_name` at all. For the far network's other clients to get `far.test` again, it can go where a class beats it: in the global `option-data`, under `Dhcp4`, which subnet 1's own `lan.test` still beats on the LAN.

The order is not the same for everything: "lease lifetimes and DHCPv4 field values defined at class scope override any values defined globally, in a subnet scope, or in a shared-network scope."

## Renewals go straight to the server

Short leases, to see a renewal: 60 seconds, renewed at 20.

```console runnable
$ sudo python3 - <<'EOF'
> import json
> p = "/etc/kea/kea-dhcp4.conf"
> c = json.load(open(p))
> s = c["Dhcp4"]["subnet4"][1]
> s["valid-lifetime"] = 60
> s["renew-timer"] = 20
> s["rebind-timer"] = 45
> json.dump(c, open(p, "w"), indent=4)
> EOF

$ echo "{ \"command\": \"config-reload\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -r .text
Configuration successful.
```

A new lease, and 30 seconds of both sides, which takes in T1:

```console runnable
$ sudo ip netns exec pc3 dhcpcd -4 -k enp3s0 >/dev/null 2>&1; sudo sh -c "ip netns exec r1 timeout 30 tcpdump -ni eth1 -w /tmp/eth1.pcap port 67 or port 68 >/dev/null 2>&1 &"; sudo sh -c "ip netns exec r1 timeout 30 tcpdump -ni eth0 -w /tmp/eth0.pcap port 67 or port 68 >/dev/null 2>&1 &"; sleep 2; sudo ip netns exec pc3 dhcpcd -4 enp3s0 2>&1 | grep leased; sleep 28
enp3s0: leased 192.168.20.100 for 60 seconds

$ sudo tcpdump -n -r /tmp/eth1.pcap 2>/dev/null | cut -d" " -f2-; echo; sudo tcpdump -n -r /tmp/eth0.pcap 2>/dev/null | cut -d" " -f2-
IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
IP 192.168.20.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 302
IP 0.0.0.0.68 > 255.255.255.255.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
IP 192.168.20.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 302
IP 192.168.20.100.68 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
IP 192.168.10.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 302
IP 192.168.20.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 302

IP 192.168.10.254.67 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
IP 192.168.10.1.67 > 192.168.20.1.67: BOOTP/DHCP, Reply, length 302
IP 192.168.10.254.67 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
IP 192.168.10.1.67 > 192.168.20.1.67: BOOTP/DHCP, Reply, length 302
IP 192.168.20.100.68 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
IP 192.168.10.254.67 > 192.168.10.1.67: BOOTP/DHCP, Request from 52:54:00:00:20:03, length 300
IP 192.168.10.1.67 > 192.168.20.100.68: BOOTP/DHCP, Reply, length 302
IP 192.168.10.1.67 > 192.168.20.1.67: BOOTP/DHCP, Reply, length 302
```

The first four lines on each side are the lease, as before. At T1, `pc3` sent its REQUEST from its own address to the server's, `192.168.20.100` to `192.168.10.1`: a renewal goes straight to the server, as *How DHCP works* said, and `r1` routes it like any other packet, so on `eth0` it is still from `192.168.20.100`. Kea answered it straight back, to `192.168.20.100`, port 68.

There is a second REQUEST on `eth0`, from the relay, `192.168.10.254`, and a second ACK, to the relay, which passed it on to `pc3`. `dhcrelay`'s packet socket on `eth1` takes the DHCP packets that arrive there, and the unicast REQUEST arrived there on its way through `r1`: the relay sent a copy too. Kea answered both:

```console runnable
$ sudo journalctl -u kea-dhcp4-server -o cat | grep 52:54:00:00:20:03 | grep -E "PACKET_RECEIVED|PACKET_SEND" | sed "s/^.*tid=[0-9a-fx]*: //" | tail -n 4
DHCPREQUEST (type 3) received from 192.168.20.100 to 192.168.10.1 on interface lan0
DHCPREQUEST (type 3) received from 192.168.10.254 to 192.168.10.1 on interface lan0
trying to send packet DHCPACK (type 5) from 192.168.10.1:67 to 192.168.20.100:68 on interface lan0
trying to send packet DHCPACK (type 5) from 192.168.10.1:67 to 192.168.20.1:67 on interface lan0
```

`pc3` got the same ACK twice.

## Up and down

With the roles the other way round:

```console runnable
$ sudo ip netns exec pc3 dhcpcd -4 -k enp3s0 >/dev/null 2>&1; sudo ip netns exec r1 pkill -x dhcrelay; sleep 1; sudo ip netns exec r1 dhcrelay -4 -q -id eth0 -iu eth1 192.168.10.1
Requesting: eth0 as upstream: N downstream: Y
Requesting: eth1 as upstream: Y downstream: N

$ sudo ip netns exec pc3 dhcpcd -4 -1 -t 10 enp3s0 2>&1 | tail -n 2
enp3s0: probing for an IPv4LL address
timed out
```

The relay now takes requests only on `eth0`, where there is no client of the far network, and only replies on `eth1`, where `pc3`'s broadcasts arrive: it relays none of them. **`-i`** makes an interface both upstream and downstream:

```console runnable
$ sudo ip netns exec r1 pkill -x dhcrelay; sleep 1; sudo ip netns exec r1 dhcrelay -4 -q -i eth0 -i eth1 192.168.10.1
Requesting: eth0 as upstream: Y downstream: Y
Requesting: eth1 as upstream: Y downstream: Y

$ sudo ip netns exec pc3 dhcpcd -4 -1 -t 15 enp3s0 2>&1 | grep -E "leased|timed out"
enp3s0: leased 192.168.20.100 for 60 seconds
```

With no interface named at all, `dhcrelay` listens on every interface that can broadcast.

## As a service

The options, as `dhcrelay -h` lists them:

```console runnable
$ dhcrelay -h 2>&1 | head -n 9
Usage: dhcrelay [-4] [-d] [-q] [-a] [-D]
                     [-A <length>] [-c <hops>] [-p <port>]
                     [-pf <pid-file>] [--no-pid]
                     [-m append|replace|forward|discard]
                     [-i interface0 [ ... -i interfaceN]
                     [-iu interface0 [ ... -iu interfaceN]
                     [-id interface0 [ ... -id interfaceN]
                     [-U interface] [-g <ip-address>]
                     server0 [ ... serverN]
```

The package runs the relay as **`isc-dhcp-relay.service`**, with its settings in `/etc/default/isc-dhcp-relay`, as shell variables:

```console runnable
$ grep -v "^#" /etc/default/isc-dhcp-relay | grep .; systemctl is-enabled isc-dhcp-relay; systemctl is-active isc-dhcp-relay
SERVERS=""
INTERFACES=""
OPTIONS=""
disabled
inactive

$ systemctl cat isc-dhcp-relay
# /usr/lib/systemd/system/isc-dhcp-relay.service
[Unit]
Description=ISC DHCP IPv4 relay
Documentation=man:dhcrelay(8)
Wants=network-online.target
After=network-online.target
After=time-sync.target
ConditionPathExists=/etc/default/isc-dhcp-relay

[Service]
EnvironmentFile=/etc/default/isc-dhcp-relay
ExecStart=/bin/sh -ec '\
    for I in $INTERFACES; do IFCMD="$IFCMD -i $I"; done; \
    exec /usr/sbin/dhcrelay -d -4 $OPTIONS $IFCMD $SERVERS'

[Install]
WantedBy=multi-user.target
```

The unit reads the file, turns each name in **`INTERFACES`** into an `-i`, and runs `dhcrelay` with **`-d`**, in the foreground, as systemd wants a service, with **`OPTIONS`** and the servers in **`SERVERS`**. As shipped, the file names no server:

```console runnable
$ sudo ip netns exec r1 pkill -x dhcrelay

$ sudo systemctl start isc-dhcp-relay; sleep 1; systemctl is-active isc-dhcp-relay; sudo journalctl -u isc-dhcp-relay -o cat | grep -E "No servers|Main process"
failed
No servers specified.
isc-dhcp-relay.service: Main process exited, code=exited, status=1/FAILURE
No servers specified.
```

`dhcrelay` stopped at once. The message is in the journal twice: once from what it printed, which systemd keeps, and once from what it sent to syslog.

The unit would also run `dhcrelay` in the lab machine's own network, where `r1`'s `eth0` and `eth1` are not. systemd's **`NetworkNamespacePath=`** runs a service in the network namespace at a path, here `/run/netns/r1`, the one `ip netns` made. A drop-in adds it to the packaged unit, as *Overrides and drop-ins* showed; on a real router, the relay needs none:

```console runnable
$ sudo tee /etc/default/isc-dhcp-relay >/dev/null <<'EOF'
> SERVERS="192.168.10.1"
> INTERFACES="eth0 eth1"
> OPTIONS="-a"
> EOF

$ sudo mkdir -p /etc/systemd/system/isc-dhcp-relay.service.d

$ sudo tee /etc/systemd/system/isc-dhcp-relay.service.d/r1.conf >/dev/null <<'EOF'
> [Service]
> NetworkNamespacePath=/run/netns/r1
> EOF

$ sudo systemctl daemon-reload; sudo systemctl start isc-dhcp-relay; sleep 1; systemctl is-active isc-dhcp-relay
active

$ systemctl status isc-dhcp-relay --no-pager | sed -n "1,4p"
● isc-dhcp-relay.service - ISC DHCP IPv4 relay
     Loaded: loaded (/usr/lib/systemd/system/isc-dhcp-relay.service; disabled; preset: enabled)
    Drop-In: /etc/systemd/system/isc-dhcp-relay.service.d
             └─r1.conf

$ ps -o user,pid,args -C dhcrelay; sudo ip netns identify $(pgrep -x dhcrelay)
USER         PID COMMAND
root         324 /usr/sbin/dhcrelay -d -4 -a -i eth0 -i eth1 192.168.10.1
r1
```

`systemctl enable` would start it at every boot, once the network is up; here, `dhcp-lab` makes `r1`, so it stays a start by hand. A lease through it:

```console runnable
$ sudo ip netns exec pc3 dhcpcd -4 -1 -t 15 enp3s0 2>&1 | grep -E "leased|timed out"
enp3s0: leased 192.168.20.100 for 51 seconds
```

51 seconds where the subnet says 60: when this was captured, the last lease was nine seconds old. Kea 3.0 reuses a lease that was given or renewed less than a quarter of its lifetime ago, its **`cache-threshold`**, and gives the time the lease has left, so that a client that asks again and again does not make it write a new lease every time. A request more than 15 seconds after the last lease gets 60 seconds. With `-d`, the relay's lines are in the journal:

```console runnable
$ sudo journalctl -u isc-dhcp-relay -o cat | grep -E "Adding|Forwarded|giaddr"
Adding 9-byte relay agent option
Forwarded BOOTREQUEST for 52:54:00:00:20:03 to 192.168.10.1
BOOTREPLY giaddr: 192.168.20.1
Forwarded BOOTREPLY for 52:54:00:00:20:03 to 192.168.20.100

$ sudo systemctl stop isc-dhcp-relay; sudo systemctl stop kea-dhcp4-server; echo done
done
```

## Other relays

- **Routers**: a router is where a relay usually runs, and most have one built in; on Cisco's, an interface's `ip helper-address` is the server to relay to.
- **dnsmasq**: `--dhcp-relay=LOCAL,SERVER` relays the DHCP requests that arrive on the interface with the address `LOCAL` to the server at `SERVER`.
- **systemd-networkd**: `DHCPRelay=` in `[Network]`, and a `[DHCPRelay]` section, added in systemd 261. The lab machine has 259, without them:

```console runnable
$ systemctl --version | head -n 1
systemd 259 (259.5-0ubuntu3.4)
```

- **Kea**, for a relay whose `giaddr` is not in the subnet it serves: a subnet's **`"relay": { "ip-addresses": [ … ] }`** lists the relay addresses it is chosen by.
- **DHCPv6**: `dhcrelay -6` relays DHCPv6, with `-l` for its lower interfaces, the clients' side, and `-u` for its upper ones; *DHCPv6* comes to it.

```mistakes
- **A relay, and no subnet for its network on the server.** Kea drops the requests, and logs `DHCP4_PACKET_NAK_0001`; the relay, in the background, says nothing.
- **Swapping `-id` and `-iu`.** The relay takes requests where there are no clients and only replies where they are, and the clients time out.
- **Running the relay on the server's machine.** The clients' broadcasts never get past the router; the relay goes on the router, or on a machine of the clients' network.
- **A class option that the subnet sets too.** The subnet's wins. The class's goes through only where nothing more specific sets one.
- **A class on option 82, and a relay without `-a`.** No option 82, and the class never matches.
- **Starting `isc-dhcp-relay` with the file as shipped.** `SERVERS` is empty, and the unit fails with `No servers specified.`
- **Looking for the relay in a renewal.** A renewal goes from the client to the server identifier, by routing; a capture of only the relay's traffic, or a firewall that lets only the relay's through, misses it.
```

```quiz
id: rly-router
question: "`r1` routes between the LAN and the far network, with `ip_forward` on. `pc3`, on the far network, sends a DHCPDISCOVER. Why does Kea, on the LAN, never see it?"
options:
  - text: "It goes to `255.255.255.255`, the limited broadcast, which a router does not pass on"
    correct: true
  - "`r1` has no route to the LAN"
  - "Kea listens only for unicasts"
  - "`pc3` has no default route yet"
explain: "A router forwards packets addressed to a machine on another network; the limited broadcast is addressed to the link it is sent on. A relay agent on the far network takes it and sends it on, as a unicast, to the server."
```

```quiz
id: rly-giaddr
question: "With a relay in `r1`, Kea logs `DHCP4_PACKET_NAK_0001: failed to select a subnet for incoming packet, src 192.168.10.254`. Kea has a subnet for `192.168.10.0/24`. Why does it fail?"
options:
  - text: "Kea chooses the subnet of a relayed message by its `giaddr`, the relay's address on the clients' network, and has no subnet for that"
    correct: true
  - "The relay's source port is 67, not 68"
  - "`192.168.10.254` is outside the pool"
  - "Kea needs `-a` from the relay"
explain: "The packet's source is the relay's address on the server's side; `giaddr` is its address on the clients' side, `192.168.20.1`. Kea needs a subnet that holds it."
```

```quiz
id: rly-reply
question: "Where does Kea send its DHCPOFFER to a relayed DISCOVER whose `giaddr` is `192.168.20.1`?"
options:
  - text: "To `192.168.20.1`, port 67, the relay, which passes it on to the client"
    correct: true
  - "To `255.255.255.255`, port 68"
  - "To the address it offers, port 68"
  - "Back to the packet's source address, port 68"
explain: "RFC 2131: when `giaddr` is not zero, the server sends its replies to the DHCP server port of the relay at that address. The relay finds the interface with that address and sends the reply to the client there."
```

```quiz
id: rly-renew
question: "At T1, a capture of the server's network shows `pc3`'s REQUEST twice: once from `192.168.20.100` and once from `192.168.10.254`. Why twice?"
options:
  - text: "`pc3` sent it to the server's address, and `r1` routed it; `dhcrelay`'s packet socket on `eth1` saw it on its way and relayed a copy"
    correct: true
  - "`pc3` sent one to the server and one to the relay"
  - "Kea asked for it again"
  - "The relay was started twice"
explain: "A renewal goes from the client's address to the server identifier, as a unicast that routers pass on. The relay takes the DHCP packets that arrive on its downstream interface, and that one did. Kea answered both, and `pc3` got the same ACK twice."
```

```quiz
id: rly-precedence
question: "A Kea class with the test `relay4[1].hex == 'eth1'` sets `domain-name` to `port1.far.test`. The far subnet sets `domain-name` to `far.test`, and the relay adds option 82. What domain does `pc3` get?"
options:
  - text: "`far.test`: a subnet's option beats a class's"
    correct: true
  - "`port1.far.test`: the class is the more specific"
  - "Both, in one option"
  - "Neither: Kea refuses the configuration"
explain: "Options come, first to last, from the reservation, the pool, the subnet, the shared network, the classes, and the global `option-data`. A class's option goes through where the subnet sets none, or over a global one."
```

```task
id: rly-start
title: A relay for the far network
goal: |
  In the lab machine, Kea serves both networks of `dhcp-lab far`: `192.168.10.0/24` on `lan0`, and `192.168.20.0/24`, with addresses from `.100` to `.199`, for the clients behind `r1`. Nothing carries their messages to it. Run a relay agent in `r1` that passes requests from `r1`'s `eth1` to Kea at `192.168.10.1`, and get `pc3` a lease through it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab far'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "control-socket": { "socket-type": "unix", "socket-name": "kea4-ctrl-socket" },
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [
                  { "name": "routers", "data": "192.168.10.1" },
                  { "name": "domain-name", "data": "lan.test" }
              ]
          },
          {
              "id": 2,
              "subnet": "192.168.20.0/24",
              "pools": [ { "pool": "192.168.20.100 - 192.168.20.199" } ],
              "option-data": [
                  { "name": "routers", "data": "192.168.20.1" },
                  { "name": "domain-name", "data": "far.test" }
              ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server' >/dev/null 2>&1
hints:
  - '`sudo ip netns exec r1 dhcrelay -4 …` runs the relay in `r1`. `-id` names the interface the clients are on, `-iu` the one toward the server, and the server''s address comes last.'
  - '`sudo ip netns exec pc3 dhcpcd -4 enp3s0` asks for the lease. A `dhcpcd` started before the relay waits longer and longer between tries: `dhcpcd -4 -n enp3s0` makes it ask now.'
checks:
  - name: a relay agent runs in r1
    run: |
      lab run 'for p in $(pgrep -x dhcrelay); do ip netns identify $p; done' | sort -u
    expect: r1
  - name: pc3 has an address from the far pool
    run: |
      lab run 'ip -n pc3 -4 -br addr show enp3s0' | grep -Eo '192\.168\.20\.1[0-9][0-9]/24' | head -n 1 | sed 's/.*/an address from the far pool/'
    expect: an address from the far pool
  - name: Kea lent it from the far subnet
    run: |
      lab run 'grep ",52:54:00:00:20:03," /var/lib/kea/kea-leases4.csv | tail -n 1 | cut -d, -f6'
    expect: "2"
solution: |
  lab run 'ip netns exec r1 dhcrelay -4 -q -id eth1 -iu eth0 192.168.10.1; ip netns exec pc3 dhcpcd -4 enp3s0' >/dev/null 2>&1
```

```task
id: rly-subnet
title: A subnet for the far network
goal: |
  In the lab machine, a relay in `r1` passes `pc3`'s requests to Kea, and Kea drops them: its configuration has no subnet for the network they come from. Add one to `/etc/kea/kea-dhcp4.conf`: `192.168.20.0/24`, with addresses from `.100` to `.199`, `192.168.20.1` as the router and `far.test` as the DNS domain. Have Kea read the file again without restarting it, and get `pc3` a lease.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab far'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "control-socket": { "socket-type": "unix", "socket-name": "kea4-ctrl-socket" },
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [
                  { "name": "routers", "data": "192.168.10.1" },
                  { "name": "domain-name", "data": "lan.test" }
              ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server; ip netns exec r1 dhcrelay -4 -q -id eth1 -iu eth0 192.168.10.1' >/dev/null 2>&1
hints:
  - 'The new subnet goes in the `subnet4` list, beside the first, with an `id` of its own. Python''s `json` module edits the file without breaking its JSON, and `kea-dhcp4 -t` checks it.'
  - '`config-reload`, sent to `/run/kea/kea4-ctrl-socket` with `socat`, makes Kea read the file again.'
  - '`sudo ip netns exec pc3 dhcpcd -4 enp3s0` asks for the lease; `dhcpcd -4 -n enp3s0` makes a running one ask now.'
checks:
  - name: pc3 has an address from the far pool
    run: |
      lab run 'ip -n pc3 -4 -br addr show enp3s0' | grep -Eo '192\.168\.20\.1[0-9][0-9]/24' | head -n 1 | sed 's/.*/an address from the far pool/'
    expect: an address from the far pool
  - name: pc3's router and domain
    run: |
      lab run 'ip netns exec pc3 dhcpcd -4 -U enp3s0' | grep -E '^(routers|domain_name)=' | sort
    expect: |
      domain_name=far.test
      routers=192.168.20.1
  - name: Kea runs, and was not restarted
    run: |
      lab run 'systemctl is-active kea-dhcp4-server; journalctl -u kea-dhcp4-server -b -o cat | grep -c DHCP4_STARTED'
    expect: |
      active
      1
solution: |
  lab run 'python3 -' <<'EOF'
  import json
  p = "/etc/kea/kea-dhcp4.conf"
  c = json.load(open(p))
  c["Dhcp4"]["subnet4"].append({"id": 2, "subnet": "192.168.20.0/24", "pools": [{"pool": "192.168.20.100 - 192.168.20.199"}], "option-data": [{"name": "routers", "data": "192.168.20.1"}, {"name": "domain-name", "data": "far.test"}]})
  json.dump(c, open(p, "w"), indent=4)
  EOF
  lab run 'echo "{ \"command\": \"config-reload\" }" | socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket' >/dev/null
  lab run 'ip netns exec pc3 dhcpcd -4 enp3s0' >/dev/null 2>&1
```

```task
id: rly-class
title: A domain by relay port
goal: |
  In the lab machine, Kea lends `pc3` an address through the relay in `r1`, with the far network's domain, `far.test`. Clients that come in through `r1`'s `eth1` are to be told `port1.far.test` instead, and Kea is to know them by the relay agent information the relay adds, not by their subnet: have the relay add it, and give Kea a client class that matches it and sets the domain. The far network's other clients keep `far.test`, and the LAN keeps `lan.test`. Then get `pc3` a new lease.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab far'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "control-socket": { "socket-type": "unix", "socket-name": "kea4-ctrl-socket" },
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [
                  { "name": "routers", "data": "192.168.10.1" },
                  { "name": "domain-name", "data": "lan.test" }
              ]
          },
          {
              "id": 2,
              "subnet": "192.168.20.0/24",
              "pools": [ { "pool": "192.168.20.100 - 192.168.20.199" } ],
              "option-data": [
                  { "name": "routers", "data": "192.168.20.1" },
                  { "name": "domain-name", "data": "far.test" }
              ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server; ip netns exec r1 dhcrelay -4 -q -id eth1 -iu eth0 192.168.10.1; ip netns exec pc3 dhcpcd -4 enp3s0' >/dev/null 2>&1
hints:
  - '`-a` makes `dhcrelay` add option 82, with the interface''s name as the circuit ID. Stop the running one first, with `pkill -x dhcrelay` in `r1`.'
  - 'A class goes in `client-classes`, under `Dhcp4`: a `name`, a `test` such as `relay4[1].hex == ''eth1''`, and its own `option-data`.'
  - 'A subnet''s option beats a class''s. `far.test` can move up to the global `option-data`, under `Dhcp4`, which a class beats, and which the first subnet''s own `lan.test` still beats.'
checks:
  - name: pc3 is told port1.far.test
    run: |
      lab run 'ip netns exec pc3 dhcpcd -4 -U enp3s0' | grep '^domain_name='
    expect: domain_name=port1.far.test
  - name: a class reads the relay agent information
    run: |
      lab run 'jq -r ".Dhcp4[\"client-classes\"][]?.test" /etc/kea/kea-dhcp4.conf' | grep -c 'relay4\[' | sed 's/^[1-9][0-9]*$/a class on option 82/'
    expect: a class on option 82
  - name: far.test and lan.test are still in the configuration
    run: |
      lab run 'jq -r ".. | objects | select(.name? == \"domain-name\") | .data" /etc/kea/kea-dhcp4.conf' | sort -u | grep -Ex 'far\.test|lan\.test'
    expect: |
      far.test
      lan.test
solution: |
  lab run 'python3 -' <<'EOF'
  import json
  p = "/etc/kea/kea-dhcp4.conf"
  c = json.load(open(p))
  s = c["Dhcp4"]["subnet4"][1]
  s["option-data"] = [o for o in s["option-data"] if o["name"] == "routers"]
  c["Dhcp4"]["option-data"] = [{"name": "domain-name", "data": "far.test"}]
  c["Dhcp4"]["client-classes"] = [{"name": "port-eth1", "test": "relay4[1].hex == 'eth1'", "option-data": [{"name": "domain-name", "data": "port1.far.test"}]}]
  json.dump(c, open(p, "w"), indent=4)
  EOF
  lab run 'echo "{ \"command\": \"config-reload\" }" | socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket' >/dev/null
  lab run 'ip netns exec r1 pkill -x dhcrelay; while pgrep -x dhcrelay >/dev/null; do sleep 0.2; done; ip netns exec r1 dhcrelay -4 -q -a -id eth1 -iu eth0 192.168.10.1' >/dev/null 2>&1
  lab run 'ip netns exec pc3 dhcpcd -4 -k enp3s0; ip netns exec pc3 dhcpcd -4 enp3s0' >/dev/null 2>&1
```
