---
id: dhcpv6
title: "DHCPv6"
summary: "Lend IPv6 addresses, prefixes and settings from a server, with Kea's DHCPv6 server: the M and O flags that send hosts to it, the four messages, their ports and their multicast group in a capture, DUIDs and IAs, /128 leases beside the routes from the router advertisement, a reservation by DUID, a delegated prefix, and stateless DHCPv6 for the DNS settings beside SLAAC."
minutes: 45
objectives:
  - Set the M and O flags in `radvd.conf`, and say what each tells hosts to do
  - Configure Kea's DHCPv6 server for the link it is on, and run it
  - Read a DHCPv6 exchange in a capture, with its ports, its multicast group, the DUIDs and the IA
  - Get leases with `dhclient` and `dhcpcd`, read them on the client and on the server, reserve an address by DUID, and delegate a prefix
  - Run DHCPv6 stateless, beside SLAAC, for the DNS settings alone
sources:
  - title: "RFC 9915: Dynamic Host Configuration Protocol for IPv6 (DHCPv6)"
    url: https://www.rfc-editor.org/rfc/rfc9915
  - title: "RFC 4861: Neighbor Discovery for IP version 6"
    url: https://www.rfc-editor.org/rfc/rfc4861
  - title: "Kea ARM: The DHCPv6 Server"
    url: https://kea.readthedocs.io/en/stable/arm/dhcp6-srv.html
  - title: "dhclient(8)"
    url: https://manpages.debian.org/unstable/isc-dhcp-client/dhclient.8.en.html
  - title: "dhcpcd.conf(5)"
    url: https://manpages.debian.org/unstable/dhcpcd-base/dhcpcd.conf.5.en.html
resources:
  - title: "Kea ARM: IPv6 Subnet Selection"
    url: https://kea.readthedocs.io/en/stable/arm/dhcp6-srv.html#ipv6-subnet-selection
    kind: reference
    note: "Why a subnet for clients on the server's own link takes `interface`, and how relayed clients find theirs."
  - title: "dhcrelay(8)"
    url: https://manpages.debian.org/unstable/isc-dhcp-relay/dhcrelay.8.en.html
    kind: reference
    note: "`-6`, with `-l` for the clients' side and `-u` for the servers', relays DHCPv6."
  - title: "RFC 7084: Basic Requirements for IPv6 Customer Edge Routers"
    url: https://www.rfc-editor.org/rfc/rfc7084
    kind: reference
    note: "What a home router does with DHCPv6: an address on its WAN side, and a delegated prefix to number its LANs from."
---

## Addresses from a server

*SLAAC and router advertisements* had hosts make their own addresses, and no machine knew which host had which. **DHCPv6**, RFC 9915, brings the server of *How DHCP works* to IPv6: it lends addresses and keeps a record of them, gives known machines fixed ones, hands out settings, and lends whole prefixes to routers. Router advertisements tell hosts whether to use it, with two flags *IPv6 routing* showed in `rdisc6`:

- **M**, *managed*: get addresses from DHCPv6.
- **O**, *other*: get the other settings, such as the DNS servers, from DHCPv6.

Both are off by default. radvd sets them with **`AdvManagedFlag`** and **`AdvOtherConfigFlag`**.

## An advertisement with M and O

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dhcp-lab lan; ip -br -6 addr show lan0
lan0             UP             fd00:10::1/64 fe80::5054:ff:fe00:10fe/64
```

A `radvd.conf` that sends hosts to DHCPv6:

```console runnable
$ sudo tee /etc/radvd.conf >/dev/null <<'EOF'
> interface lan0
> {
>     AdvSendAdvert on;
>     MinRtrAdvInterval 3;
>     MaxRtrAdvInterval 10;
>     AdvManagedFlag on;
>     AdvOtherConfigFlag on;
>     prefix fd00:10::/64
>     {
>         AdvOnLink on;
>         AdvAutonomous off;
>     };
> };
> EOF
```

- **`AdvManagedFlag on`** and **`AdvOtherConfigFlag on`**: the M and O flags.
- **`AdvAutonomous off`**: hosts are not to make their own addresses in the prefix. It is still **on-link**: they reach its addresses directly.
- No `RDNSS` or `DNSSL`: the DNS settings are to come from DHCPv6.

```console runnable
$ sudo sysctl -w net.ipv6.conf.all.forwarding=1; sudo systemctl start radvd; sleep 1; systemctl is-active radvd
net.ipv6.conf.all.forwarding = 1
active

$ sleep 4; sudo ip netns exec pc1 rdisc6 enp1s0
Soliciting ff02::2 (ff02::2) on enp1s0...

Hop limit                 :           64 (      0x40)
Stateful address conf.    :          Yes
Stateful other conf.      :          Yes
Mobile home agent         :           No
Router preference         :       medium
Neighbor discovery proxy  :           No
Router lifetime           :           30 (0x0000001e) seconds
Reachable time            :  unspecified (0x00000000)
Retransmit time           :  unspecified (0x00000000)
 Prefix                   : fd00:10::/64
  On-link                 :          Yes
  Autonomous address conf.:           No
  Valid time              :        86400 (0x00015180) seconds
  Pref. time              :        14400 (0x00003840) seconds
 Source link-layer address: 52:54:00:00:10:FE
 from fe80::5054:ff:fe00:10fe

$ sudo ip -n pc1 -6 addr show enp1s0; sudo ip -n pc1 -6 route
11: enp1s0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fe80::5054:ff:fe00:1001/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
fd00:10::/64 dev enp1s0 proto kernel metric 256 expires 86395sec pref medium
fe80::/64 dev enp1s0 proto kernel metric 256 pref medium
default via fe80::5054:ff:fe00:10fe dev enp1s0 proto ra metric 1024 expires 25sec hoplimit 64 pref medium
```

`Stateful address conf.` and `Stateful other conf.`, the M and O flags, are `Yes`, and the prefix is not for autonomous addresses. `pc1` took what the kernel takes from an advertisement: the on-link route for the prefix, and the default route. It has no address in the prefix: the kernel does nothing with M and O, and leaves them to a DHCPv6 client.

## Kea's DHCPv6 server

*A DHCP server* ran `kea-dhcp4`. Kea's DHCPv6 server is another program, `kea-dhcp6`, with its own file and its own unit:

```console runnable
$ systemctl is-active kea-dhcp6-server; systemctl cat kea-dhcp6-server | grep -E "^(ExecStart|User|Group)="
inactive
User=_kea
ExecStart=/usr/sbin/kea-dhcp6 -c /etc/kea/kea-dhcp6.conf
```

A file for `lan0`:

```console runnable
$ sudo tee /etc/kea/kea-dhcp6.conf >/dev/null <<'EOF'
> {
> "Dhcp6": {
>     "interfaces-config": { "interfaces": [ "lan0" ] },
>     "control-socket": { "socket-type": "unix", "socket-name": "kea6-ctrl-socket" },
>     "lease-database": { "type": "memfile", "lfc-interval": 3600 },
>
>     "preferred-lifetime": 3000,
>     "valid-lifetime": 4000,
>     "renew-timer": 1000,
>     "rebind-timer": 2000,
>
>     "option-data": [
>         { "name": "dns-servers", "data": "fd00:10::1" },
>         { "name": "domain-search", "data": "lan.test" }
>     ],
>
>     "subnet6": [
>         {
>             "id": 1,
>             "subnet": "fd00:10::/64",
>             "interface": "lan0",
>             "pools": [ { "pool": "fd00:10::100 - fd00:10::1ff" } ],
>             "pd-pools": [ { "prefix": "fd00:20::", "prefix-len": 48, "delegated-len": 56 } ],
>             "reservations": [
>                 { "duid": "00:03:00:01:52:54:00:00:10:02", "ip-addresses": [ "fd00:10::20" ], "hostname": "pc2" }
>             ]
>         }
>     ]
> }
> }
> EOF
```

`interfaces-config`, `control-socket` and `lease-database` are as in `kea-dhcp4.conf`. The rest:

- **`preferred-lifetime`** and **`valid-lifetime`**: an address's two lifetimes, as for a prefix in an advertisement: used for new connections for 3000 seconds, and kept for 4000.
- **`renew-timer`** and **`rebind-timer`**: T1 and T2, as in DHCPv4: when the client asks its server to extend the lease, and when it asks any server.
- **`dns-servers`** and **`domain-search`**: DHCPv6's own options, 23 and 24. DHCPv6 has no option for a router.
- **`interface`**: the subnet is on `lan0`. A DHCPv4 server tells which subnet a client is in from its own address on the interface the request came in on; a DHCPv6 server may have only a link-local address there, and its clients talk from theirs, so Kea is told. Without it, Kea does not answer the clients on `lan0` at all, and logs nothing about them.
- **`pools`**: the addresses to lend, from `fd00:10::100` to `fd00:10::1ff`.
- **`pd-pools`**: prefixes to delegate: `fd00:20::/48`, cut into `/56`s, 256 of them.
- **`reservations`**: `fd00:10::20` and a name, for the client with this **DUID**, below.

```console runnable
$ sudo kea-dhcp6 -t /etc/kea/kea-dhcp6.conf >/dev/null 2>&1; echo "exit $?"
exit 0

$ sudo systemctl start kea-dhcp6-server; sleep 1; systemctl is-active kea-dhcp6-server; sudo ss -6 -ulnp "sport = :547"
active
State  Recv-Q Send-Q                  Local Address:Port Peer Address:PortProcess
UNCONN 0      0      [fe80::5054:ff:fe00:10fe]%lan0:547          [::]:*    users:(("kea-dhcp6",pid=216,fd=14))
UNCONN 0      0                    [ff02::1:2]%lan0:547          [::]:*    users:(("kea-dhcp6",pid=216,fd=15))
```

`-t` tests the file, as for `kea-dhcp4`. Kea listens on UDP port **547**, at `lan0`'s link-local address and at **`ff02::1:2`**, the group of all DHCPv6 relay agents and servers, on `lan0`. Clients use port **546**.

## Solicit, advertise, request, reply

`dhclient`, from *How DHCP works*, does DHCPv6 with **`-6`**. It does not read router advertisements: it is run when the flags say so.

```console runnable
$ sudo sh -c "timeout 10 tcpdump -ni lan0 -w /tmp/v6.pcap udp port 546 or udp port 547 >/dev/null 2>&1 &"; sleep 1; sudo ip netns exec pc1 dhclient -6 -v enp1s0; sleep 9
Internet Systems Consortium DHCP Client 4.4.3-P1
Copyright 2004-2022 Internet Systems Consortium.
All rights reserved.
For info, please visit https://www.isc.org/software/dhcp/

Listening on Socket/enp1s0
Sending on   Socket/enp1s0
xid: warning: no netdev with useable HWADDR found for seed's uniqueness enforcement
xid: rand init seed (0xa2ec37a1) built using gethostid
Created duid "\000\001\000\0012x\362 RT\000\000\020\001".
PRC: Soliciting for leases (INIT).
XMT: Forming Solicit, 0 ms elapsed.
XMT:  X-- IA_NA 00:00:10:01
XMT:  | X-- Request renew in  +3600
XMT:  | X-- Request rebind in +5400
XMT: Solicit on enp1s0, interval 1090ms.
RCV: Advertise message on enp1s0 from fe80::5054:ff:fe00:10fe.
RCV:  X-- IA_NA 00:00:10:01
RCV:  | X-- starts 1793471905
RCV:  | X-- t1 - renew  +1000
RCV:  | X-- t2 - rebind +2000
RCV:  | X-- [Options]
RCV:  | | X-- IAADDR fd00:10::100
RCV:  | | | X-- Preferred lifetime 3000.
RCV:  | | | X-- Max lifetime 4000.
RCV:  X-- Server ID: 00:01:00:01:32:78:f2:1e:ae:2c:68:86:66:e8
RCV:  Advertisement recorded.
PRC: Selecting best advertised lease.
PRC: Considering best lease.
PRC:  X-- Initial candidate 00:01:00:01:32:78:f2:1e:ae:2c:68:86:66:e8 (s: 10105, p: 0).
XMT: Forming Request, 0 ms elapsed.
XMT:  X-- IA_NA 00:00:10:01
XMT:  | X-- Requested renew  +3600
XMT:  | X-- Requested rebind +5400
XMT:  | | X-- IAADDR fd00:10::100
XMT:  | | | X-- Preferred lifetime +7200
XMT:  | | | X-- Max lifetime +7500
XMT:  V IA_NA appended.
XMT: Request on enp1s0, interval 1010ms.
RCV: Reply message on enp1s0 from fe80::5054:ff:fe00:10fe.
RCV:  X-- IA_NA 00:00:10:01
RCV:  | X-- starts 1793471906
RCV:  | X-- t1 - renew  +1000
RCV:  | X-- t2 - rebind +2000
RCV:  | X-- [Options]
RCV:  | | X-- IAADDR fd00:10::100
RCV:  | | | X-- Preferred lifetime 3000.
RCV:  | | | X-- Max lifetime 4000.
RCV:  X-- Server ID: 00:01:00:01:32:78:f2:1e:ae:2c:68:86:66:e8
PRC: Bound to lease 00:01:00:01:32:78:f2:1e:ae:2c:68:86:66:e8.
```

- **`Created duid`**: a DHCPv6 client is known by its **DUID**, its DHCP unique identifier, made once and kept, here in dhclient's lease file. dhclient prints it as a C string, with octal escapes; the capture shows it plainly.
- The two **`xid:`** lines, as in *How DHCP works*.
- **`Solicit`**: to find servers. It carries an **IA_NA**, an *identity association for non-temporary addresses*, with its **IAID**, `00:00:10:01`, made from the last four bytes of the MAC: a client has an IA for each interface, and the addresses a server lends it go in the IA. dhclient suggests a T1 and a T2.
- **`Advertise`**: the server's offer: in the IA, the address `fd00:10::100`, with its preferred and valid lifetimes, and Kea's T1 and T2; and the **Server ID**, the server's own DUID.
- **`Request`**, with the lifetimes dhclient would like, and **`Reply`**, with the server's, which stand. dhclient is **`Bound`**.

```console runnable
$ sudo tcpdump -n -r /tmp/v6.pcap 2>/dev/null
18:38:25.016144 IP6 fe80::5054:ff:fe00:1001.546 > ff02::1:2.547: dhcp6 solicit
18:38:25.018058 IP6 fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1001.546: dhcp6 advertise
18:38:26.110134 IP6 fe80::5054:ff:fe00:1001.546 > ff02::1:2.547: dhcp6 request
18:38:26.114008 IP6 fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1001.546: dhcp6 reply
```

The client sends from its link-local address and port 546 to `ff02::1:2` and port 547, and the server answers to the client's link-local address. Four messages, as DHCPv4's DISCOVER, OFFER, REQUEST and ACK; IPv6 has no broadcast, and the client has an address to be answered at from the start.

```console runnable
$ sudo tcpdump -nv -r /tmp/v6.pcap 2>/dev/null | head -n 12
18:38:25.016144 IP6 (flowlabel 0x920b4, hlim 1, next-header UDP (17), payload length 64) fe80::5054:ff:fe00:1001.546 > ff02::1:2.547: [bad udp cksum 0x5d2d -> 0x261c!] dhcp6 solicit (xid=10bc5c (client-ID hwaddr/time type 1 time 846787104 525400001001) (option-request DNS-server DNS-search-list Client-FQDN SNTP-servers) (elapsed-time 0) (IA_NA IAID:4097 T1:3600 T2:5400))
18:38:25.018058 IP6 (flowlabel 0x09fc8, hlim 64, next-header UDP (17), payload length 126) fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1001.546: [bad udp cksum 0xbd38 -> 0xe0cb!] dhcp6 advertise (xid=10bc5c (client-ID hwaddr/time type 1 time 846787104 525400001001) (server-ID hwaddr/time type 1 time 846787102 ae2c688666e8) (IA_NA IAID:4097 T1:1000 T2:2000 (IA_ADDR fd00:10::100 pltime:3000 vltime:4000)) (DNS-server fd00:10::1) (DNS-search-list lan.test.))
18:38:26.110134 IP6 (flowlabel 0x920b4, hlim 1, next-header UDP (17), payload length 110) fe80::5054:ff:fe00:1001.546 > ff02::1:2.547: [bad udp cksum 0x5d5b -> 0x96ee!] dhcp6 request (xid=626ee1 (client-ID hwaddr/time type 1 time 846787104 525400001001) (server-ID hwaddr/time type 1 time 846787102 ae2c688666e8) (option-request DNS-server DNS-search-list Client-FQDN SNTP-servers) (elapsed-time 0) (IA_NA IAID:4097 T1:3600 T2:5400 (IA_ADDR fd00:10::100 pltime:7200 vltime:7500)))
18:38:26.114008 IP6 (flowlabel 0x09fc8, hlim 64, next-header UDP (17), payload length 126) fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1001.546: [bad udp cksum 0xbd38 -> 0x28f5!] dhcp6 reply (xid=626ee1 (client-ID hwaddr/time type 1 time 846787104 525400001001) (server-ID hwaddr/time type 1 time 846787102 ae2c688666e8) (IA_NA IAID:4097 T1:1000 T2:2000 (IA_ADDR fd00:10::100 pltime:3000 vltime:4000)) (DNS-server fd00:10::1) (DNS-search-list lan.test.))
```

- **`hlim 1`**: the client's messages are for its own link.
- **`bad udp cksum`**: checksum offload, on a veth, as *Packet capture* showed.
- **`xid`**: the transaction ID. The request starts a transaction of its own.
- **`client-ID hwaddr/time type 1 time 846787104 525400001001`**: the DUID, a **DUID-LLT**: a hardware type, 1 for Ethernet, the time it was made, in seconds since the start of 2000, and a MAC.
- **`option-request`**: the options dhclient asks for. **`elapsed-time`**: how long it has been trying, in hundredths of a second.
- **`IA_NA IAID:4097 T1:3600 T2:5400`**: 4097 is `0x1001`, the IAID.
- In the answers: **`server-ID`**, Kea's DUID, a DUID-LLT with a MAC of the lab machine's; **`IA_ADDR fd00:10::100 pltime:3000 vltime:4000`**; and the options.
- The **request** carries the server ID of the offer it takes, and goes to the group again, so every server sees it; the ones it does not name drop it.

## The lease, on the client

```console runnable
$ sudo ip -n pc1 -6 addr show enp1s0; sudo ip -n pc1 -6 route
11: enp1s0@if13: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fd00:10::100/128 scope global dynamic
       valid_lft 3991sec preferred_lft 2991sec
    inet6 fe80::5054:ff:fe00:1001/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
fd00:10::100 dev enp1s0 proto kernel metric 256 expires 3990sec pref medium
fd00:10::/64 dev enp1s0 proto kernel metric 256 expires 86398sec pref medium
fe80::/64 dev enp1s0 proto kernel metric 256 pref medium
default via fe80::5054:ff:fe00:10fe dev enp1s0 proto ra metric 1024 expires 28sec hoplimit 64 pref medium
```

- **`fd00:10::100/128`**: a DHCPv6 lease is an address, with no prefix length. The kernel adds a route for it alone.
- **`fd00:10::/64`** on-link and the default route came from the advertisement: DHCPv6 has no option for a router, and hosts learn their routers from advertisements.
- **`valid_lft`** and **`preferred_lft`**: the lease's lifetimes, counting down.

```console runnable
$ sudo ip netns exec pc1 cat /etc/resolv.conf
search lan.test.
nameserver fd00:10::1

$ cat /var/lib/dhcp/dhclient6.leases
default-duid "\000\001\000\0012x\362 RT\000\000\020\001";
lease6 {
  interface "enp1s0";
  ia-na 00:00:10:01 {
    starts 1793471906;
    renew 1000;
    rebind 2000;
    iaaddr fd00:10::100 {
      starts 1793471906;
      preferred-life 3000;
      max-life 4000;
    }
  }
  option dhcp6.client-id 0:1:0:1:32:78:f2:20:52:54:0:0:10:1;
  option dhcp6.server-id 0:1:0:1:32:78:f2:1e:ae:2c:68:86:66:e8;
  option dhcp6.name-servers fd00:10::1;
  option dhcp6.domain-search "lan.test.";
}
```

dhclient's script wrote `pc1`'s `resolv.conf` from the options. Its lease file has:

- **`default-duid`**: the DUID, kept for the next run.
- **`ia-na`**, with its IAID; **`starts`**, in seconds since 1970; and **`renew`** and **`rebind`**, T1 and T2.
- **`iaaddr`**, with **`preferred-life`** and **`max-life`**, the valid lifetime.
- The two DUIDs, and the options.

## The lease, on the server

```console runnable
$ sudo head -n 1 /var/lib/kea/kea-leases6.csv | tr , "\n" | cat -n | head -n 21; sudo tail -n 1 /var/lib/kea/kea-leases6.csv
     1	address
     2	duid
     3	valid_lifetime
     4	expire
     5	subnet_id
     6	pref_lifetime
     7	lease_type
     8	iaid
     9	prefix_len
    10	fqdn_fwd
    11	fqdn_rev
    12	hostname
    13	hwaddr
    14	state
    15	user_context
    16	hwtype
    17	hwaddr_source
    18	pool_id
fd00:10::100,00:01:00:01:32:78:f2:20:52:54:00:00:10:01,4000,1793475906,1,3000,0,4097,128,0,0,,52:54:00:00:10:01,0,,1,2,0
```

Kea's DHCPv6 lease file, a column for each field:

- **`address`** and **`duid`**; **`valid_lifetime`**, and **`expire`**, in seconds since 1970; **`subnet_id`**; **`pref_lifetime`**.
- **`lease_type`**: 0, an address; a delegated prefix has 2.
- **`iaid`**, 4097; **`prefix_len`**, 128.
- **`fqdn_fwd`**, **`fqdn_rev`** and **`hostname`**: for updates to DNS, as in DHCPv4's file.
- **`hwaddr`**, **`hwtype`** and **`hwaddr_source`**: the client's MAC, its hardware type, 1 for Ethernet, and where Kea found it, 2 for the DUID. DHCPv6 messages have no field for a MAC; Kea reads one out of a DUID-LLT or a DUID-LL, or out of a link-local address made by EUI-64.
- **`state`**: 0, a lease in use. **`user_context`**: empty. **`pool_id`**: 0, the first pool.

```console runnable
$ sudo journalctl -u kea-dhcp6-server -o cat | grep -E "DHCP6_(PACKET_RECEIVED|PACKET_SEND|LEASE_ALLOC|PD_LEASE_ALLOC)" | sed "s/^.*\] //; s/ duid=\[[^]]*\],//; s/ tid=0x[0-9a-f]*:/:/" | head -n 8
DHCP6_PACKET_RECEIVED [no hwaddr info],: SOLICIT (type 1) received from fe80::5054:ff:fe00:1001 to ff02::1:2 on interface lan0
DHCP6_PACKET_SEND [no hwaddr info],: trying to send packet ADVERTISE (type 2) from [ff02::1:2]:547 to [fe80::5054:ff:fe00:1001]:546 on interface lan0
DHCP6_PACKET_RECEIVED [no hwaddr info],: REQUEST (type 3) received from fe80::5054:ff:fe00:1001 to ff02::1:2 on interface lan0
DHCP6_LEASE_ALLOC [no hwaddr info],: lease for address fd00:10::100 and iaid=4097 has been allocated for 4000 seconds
DHCP6_PACKET_SEND [no hwaddr info],: trying to send packet REPLY (type 7) from [ff02::1:2]:547 to [fe80::5054:ff:fe00:1001]:546 on interface lan0
```

The `sed` takes out the DUID and the transaction ID. **`[no hwaddr info]`**: a DHCPv6 message has no field for the client's MAC, as DHCPv4's has. The `PACKET_SEND` lines name `ff02::1:2`, the address the request came to; the capture shows the answer leaving from `lan0`'s link-local address.

## Release, and a delegated prefix

```console runnable
$ sudo sh -c "timeout 8 tcpdump -ni lan0 -w /tmp/pd.pcap udp port 546 or udp port 547 >/dev/null 2>&1 &"; sleep 1; sudo ip netns exec pc1 dhclient -6 -r -v enp1s0 2>&1 | grep -E "XMT|RCV|Release"; sudo ip netns exec pc1 dhclient -6 -N -P -v enp1s0 2>&1 | grep -E "XMT|RCV|Bound|PREFIX|ADDR"; sleep 7; sudo tcpdump -n -r /tmp/pd.pcap 2>/dev/null | cut -d" " -f2-
XMT: Forming Release, 0 ms elapsed.
XMT:  X-- IA_NA 00:00:10:01
XMT:  | X-- Release Address fd00:10::100
XMT:  V IA_NA appended.
XMT: Release on enp1s0, interval 950ms.
xid: warning: no netdev with useable HWADDR found for seed's uniqueness enforcement
XMT: Forming Solicit, 0 ms elapsed.
XMT:  X-- IA_NA 00:00:10:01
XMT:  | X-- Request renew in  +3600
XMT:  | X-- Request rebind in +5400
XMT:  | X-- Request address fd00:10::100.
XMT:  | | X-- Request preferred in +7200
XMT:  | | X-- Request valid in     +10800
XMT:  X-- IA_PD 00:00:10:01
XMT:  | X-- Request renew in  +3600
XMT:  | X-- Request rebind in +5400
XMT: Solicit on enp1s0, interval 1050ms.
RCV: Advertise message on enp1s0 from fe80::5054:ff:fe00:10fe.
RCV:  X-- IA_NA 00:00:10:01
RCV:  | X-- starts 1793471917
RCV:  | X-- t1 - renew  +1000
RCV:  | X-- t2 - rebind +2000
RCV:  | X-- [Options]
RCV:  | | X-- IAADDR fd00:10::100
RCV:  | | | X-- Preferred lifetime 3000.
RCV:  | | | X-- Max lifetime 4000.
RCV:  X-- IA_PD 00:00:10:01
RCV:  | X-- starts 1793471917
RCV:  | X-- t1 - renew  +1000
RCV:  | X-- t2 - rebind +2000
RCV:  | X-- [Options]
RCV:  | | X-- IAPREFIX fd00:20::/56
RCV:  | | | X-- Preferred lifetime 3000.
RCV:  | | | X-- Max lifetime 4000.
RCV:  X-- Server ID: 00:01:00:01:32:78:f2:1e:ae:2c:68:86:66:e8
RCV:  Advertisement recorded.
XMT: Forming Request, 0 ms elapsed.
XMT:  X-- IA_NA 00:00:10:01
XMT:  | X-- Requested renew  +3600
XMT:  | X-- Requested rebind +5400
XMT:  | | X-- IAADDR fd00:10::100
XMT:  | | | X-- Preferred lifetime +7200
XMT:  | | | X-- Max lifetime +7500
XMT:  V IA_NA appended.
XMT:  X-- IA_PD 00:00:10:01
XMT:  | X-- Requested renew  +3600
XMT:  | X-- Requested rebind +5400
XMT:  | | X-- IAPREFIX fd00:20::/56
XMT:  | | | X-- Preferred lifetime +7200
XMT:  | | | X-- Max lifetime +7500
XMT:  V IA_PD appended.
XMT: Request on enp1s0, interval 950ms.
RCV: Reply message on enp1s0 from fe80::5054:ff:fe00:10fe.
RCV:  X-- IA_NA 00:00:10:01
RCV:  | X-- starts 1793471918
RCV:  | X-- t1 - renew  +1000
RCV:  | X-- t2 - rebind +2000
RCV:  | X-- [Options]
RCV:  | | X-- IAADDR fd00:10::100
RCV:  | | | X-- Preferred lifetime 3000.
RCV:  | | | X-- Max lifetime 4000.
RCV:  X-- IA_PD 00:00:10:01
RCV:  | X-- starts 1793471918
RCV:  | X-- t1 - renew  +1000
RCV:  | X-- t2 - rebind +2000
RCV:  | X-- [Options]
RCV:  | | X-- IAPREFIX fd00:20::/56
RCV:  | | | X-- Preferred lifetime 3000.
RCV:  | | | X-- Max lifetime 4000.
RCV:  X-- Server ID: 00:01:00:01:32:78:f2:1e:ae:2c:68:86:66:e8
PRC: Bound to lease 00:01:00:01:32:78:f2:1e:ae:2c:68:86:66:e8.
IP6 fe80::5054:ff:fe00:1001.546 > ff02::1:2.547: dhcp6 release
IP6 fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1001.546: dhcp6 reply
IP6 fe80::5054:ff:fe00:1001.546 > ff02::1:2.547: dhcp6 solicit
IP6 fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1001.546: dhcp6 advertise
IP6 fe80::5054:ff:fe00:1001.546 > ff02::1:2.547: dhcp6 request
IP6 fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1001.546: dhcp6 reply
```

- **`-r`**: give the lease back, with a **Release**, which the server answers with a Reply.
- **`-N -P`**: ask for an address, `-N`, and for a prefix, `-P`, in an **IA_PD**, an identity association for prefix delegation. The Solicit asks for the address the lease file still names.
- The answer: the address again, and **`IAPREFIX fd00:20::/56`**, the first `/56` of the `pd-pool`.

A delegated prefix is for a router: a home router asks its ISP's server for one on its WAN side, and numbers its LANs from it, a `/64` each; a `/56` holds 256. dhclient only records it:

```console runnable
$ grep -E "ia-|iaaddr|iaprefix|starts|max-life|preferred-life" /var/lib/dhcp/dhclient6.leases | tail -n 12
  ia-na 00:00:10:01 {
    starts 1793471918;
    iaaddr fd00:10::100 {
      starts 1793471918;
      preferred-life 3000;
      max-life 4000;
  ia-pd 00:00:10:01 {
    starts 1793471918;
    iaprefix fd00:20::/56 {
      starts 1793471918;
      preferred-life 3000;
      max-life 4000;

$ sudo journalctl -u kea-dhcp6-server -o cat | grep -E "DHCP6_(LEASE_ALLOC|PD_LEASE_ALLOC|RELEASE)" | sed "s/^.*\] //; s/ duid=\[[^]]*\],//; s/ tid=0x[0-9a-f]*:/:/" | tail -n 4
DHCP6_RELEASE_NA [no hwaddr info],: binding for address fd00:10::100 and iaid=4097 was released properly
DHCP6_RELEASE_NA_EXPIRED [no hwaddr info],: binding for address fd00:10::100 and iaid=4097 expired on release
DHCP6_LEASE_ALLOC [no hwaddr info],: lease for address fd00:10::100 and iaid=4097 has been allocated for 4000 seconds
DHCP6_PD_LEASE_ALLOC [no hwaddr info],: lease for prefix fd00:20::/56 and iaid=4097 has been allocated for 4000 seconds
```

**`expired on release`**: Kea keeps a released lease in its file, expired, rather than deleting it. As for the prefix, dhcpcd can do the rest: `ia_pd`, in `dhcpcd.conf`, asks for a prefix and gives a `/64` of it to each interface named.

## dhcpcd follows the flags

`dhcpcd` reads router advertisements, and does what their flags say. `pc2`, with the lab's `dhcpcd.conf`, which sends a DUID of its own, `00:03:00:01:52:54:00:00:10:02`:

```console runnable
$ sudo sh -c "timeout 12 tcpdump -ni lan0 -w /tmp/pc2.pcap udp port 546 or udp port 547 >/dev/null 2>&1 &"; sleep 1; sudo ip netns exec pc2 dhcpcd -6 enp2s0 2>&1; sleep 11; sudo tcpdump -n -r /tmp/pc2.pcap 2>/dev/null | cut -d" " -f2-
dhcpcd-10.3.0 starting
network namespace: pc2
DUID 00:03:00:01:52:54:00:00:10:02
enp2s0: IAID 00:00:10:02
enp2s0: soliciting an IPv6 router
enp2s0: Router Advertisement from fe80::5054:ff:fe00:10fe
enp2s0: no global addresses for default route
enp2s0: adding route to fd00:10::/64
enp2s0: soliciting a DHCPv6 lease
enp2s0: ADV fd00:10::20/128 from fe80::5054:ff:fe00:10fe (0)
enp2s0: REPLY6 received from fe80::5054:ff:fe00:10fe
enp2s0: adding address fd00:10::20/128
enp2s0: renew in 1000, rebind in 2000, expire in 4000 seconds
enp2s0: adding default route via fe80::5054:ff:fe00:10fe
IP6 fe80::5054:ff:fe00:1002.546 > ff02::1:2.547: dhcp6 solicit
IP6 fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1002.546: dhcp6 advertise
IP6 fe80::5054:ff:fe00:1002.546 > ff02::1:2.547: dhcp6 request
IP6 fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1002.546: dhcp6 reply
```

- dhcpcd solicits a router, finds the M flag in its advertisement, and **solicits a DHCPv6 lease**. **`no global addresses for default route`**: it adds the default route once it has an address.
- **`ADV fd00:10::20/128`**: the reservation. The DUID is a **DUID-LL**, type 3: a hardware type and a MAC, without a time. **`(0)`**: the advertisement's preference, from 0 to 255, which a server may send so that clients choose it over others; Kea sends none here, which counts as 0.
- The same four messages as dhclient's.

```console runnable
$ sudo ip -n pc2 -6 addr show enp2s0; sudo ip netns exec pc2 cat /etc/resolv.conf; sudo ip netns exec pc2 dhcpcd -6 -U enp2s0 | grep -E "^dhcp6_(ia_na|name_servers|domain_search|server_id|fqdn)"
11: enp2s0@if14: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fd00:10::20/128 scope global dynamic noprefixroute
       valid_lft 3988sec preferred_lft 2988sec
    inet6 fe80::5054:ff:fe00:1002/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
# Generated by dhcpcd from enp2s0.dhcp6
# /etc/resolv.conf.head can replace this line
search lan.test
nameserver fd00:10::1
# /etc/resolv.conf.tail can replace this line
dhcp6_server_id=000100013278f21eae2c688666e8
dhcp6_ia_na1_iaid=00001002
dhcp6_ia_na1_t1=1000
dhcp6_ia_na1_t2=2000
dhcp6_ia_na1_ia_addr1=fd00:10::20
dhcp6_ia_na1_ia_addr1_pltime=3000
dhcp6_ia_na1_ia_addr1_vltime=4000
dhcp6_name_servers=fd00:10::1
dhcp6_domain_search=lan.test
dhcp6_fqdn_flags=NO
dhcp6_fqdn=pc2
```

- **`fd00:10::20/128`**, `noprefixroute`: dhcpcd adds the routes itself.
- `resolv.conf`, *generated by dhcpcd from enp2s0.dhcp6*.
- **`-U`** prints what dhcpcd knows, as variables: the server's DUID, the IA, its address and lifetimes, and the options. **`dhcp6_fqdn=pc2`**: the reservation's name, in the FQDN option, which dhcpcd sends with its `hostname`. Its flags, **`N`** and **`O`**: the server will not update DNS with it, overriding what the client asked.

```console runnable
$ sudo ip netns exec pc2 dhcpcd -6 -x enp2s0 2>&1; sudo ip netns exec pc1 dhclient -6 -r enp1s0; echo done
sending signal TERM to pid 366
waiting for pid 366 to exit
Killed old client process
done
```

`-x` stops dhcpcd, and `persistent`, in its `dhcpcd.conf`, leaves the address, as *DHCP clients* showed; `-k` would give it back. `dhclient -r` releases `pc1`'s lease, and stops the dhclient that holds it.

## Stateless DHCPv6

M off and O on: hosts make their own addresses, with SLAAC, and ask DHCPv6 for the rest. The server then lends nothing and keeps no record: **stateless DHCPv6**.

```console runnable
$ sudo sed -i -e "s/AdvManagedFlag on;/AdvManagedFlag off;/" -e "s/AdvAutonomous off;/AdvAutonomous on;/" /etc/radvd.conf; sudo systemctl reload radvd; sleep 5; sudo ip netns exec pc2 rdisc6 enp2s0 | grep -E "Stateful|Autonomous"
Stateful address conf.    :           No
Stateful other conf.      :          Yes
  Autonomous address conf.:          Yes

$ sudo sh -c "timeout 12 tcpdump -ni lan0 -w /tmp/sl.pcap udp port 546 or udp port 547 >/dev/null 2>&1 &"; sleep 1; sudo ip netns exec pc2 dhcpcd -6 enp2s0 2>&1; sleep 11; sudo tcpdump -n -r /tmp/sl.pcap 2>/dev/null | cut -d" " -f2-
dhcpcd-10.3.0 starting
network namespace: pc2
DUID 00:03:00:01:52:54:00:00:10:02
enp2s0: IAID 00:00:10:02
enp2s0: soliciting an IPv6 router
enp2s0: Router Advertisement from fe80::5054:ff:fe00:10fe
enp2s0: adding address fd00:10::cb08:7138:c2d3:3c4a/64
enp2s0: adding route to fd00:10::/64
enp2s0: requesting DHCPv6 information
enp2s0: REPLY6 received from fe80::5054:ff:fe00:10fe
enp2s0: refresh in 86400 seconds
enp2s0: changing route to fd00:10::/64
enp2s0: changing route to fd00:10::/64
timed out
IP6 fe80::5054:ff:fe00:1002.546 > ff02::1:2.547: dhcp6 inf-req
IP6 fe80::5054:ff:fe00:10fe.547 > fe80::5054:ff:fe00:1002.546: dhcp6 reply
```

- dhcpcd makes its own address, as in *SLAAC and router advertisements*, then **`requesting DHCPv6 information`**: an **INFORMATION-REQUEST**, `inf-req` in the capture, two messages, and no IA.
- **`refresh in 86400 seconds`**: with no lease to renew, it asks again in a day, the default, unless the server sends an information refresh time.
- **`changing route`**: dhcpcd updates the route it added for the prefix.
- **`timed out`**: dhcpcd waits in the foreground, for 30 seconds unless `-t` says otherwise, then carries on in the background. Stateless, it waits the whole 30 seconds, though the address and the settings came at once.

```console runnable
$ sudo ip -n pc2 -6 addr show enp2s0; sudo ip netns exec pc2 cat /etc/resolv.conf
11: enp2s0@if14: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 fd00:10::cb08:7138:c2d3:3c4a/64 scope global dynamic mngtmpaddr noprefixroute
       valid_lft 86397sec preferred_lft 14397sec
    inet6 fd00:10::20/128 scope global dynamic noprefixroute
       valid_lft 3936sec preferred_lft 2936sec
    inet6 fe80::5054:ff:fe00:1002/64 scope link proto kernel_ll
       valid_lft forever preferred_lft forever
# Generated by dhcpcd from enp2s0.dhcp6
# /etc/resolv.conf.head can replace this line
search lan.test
nameserver fd00:10::1
# /etc/resolv.conf.tail can replace this line

$ sudo journalctl -u kea-dhcp6-server -o cat | grep -E "DHCP6_PACKET_RECEIVED|DHCP6_PACKET_SEND" | sed "s/^.*\] //; s/ duid=\[[^]]*\],//; s/ tid=0x[0-9a-f]*:/:/" | tail -n 2
DHCP6_PACKET_RECEIVED [no hwaddr info],: INFORMATION_REQUEST (type 11) received from fe80::5054:ff:fe00:1002 to ff02::1:2 on interface lan0
DHCP6_PACKET_SEND [no hwaddr info],: trying to send packet REPLY (type 7) from [ff02::1:2]:547 to [fe80::5054:ff:fe00:1002]:546 on interface lan0

$ sudo ip netns exec pc2 dhcpcd -6 -x enp2s0 2>&1; sudo systemctl stop kea-dhcp6-server radvd; echo done
sending signal TERM to pid 484
waiting for pid 484 to exit
done
```

The new address is a `/64`, from the advertisement; the `/128` is the reservation from before, which `persistent` left. The DNS settings come from DHCPv6, and Kea logged an `INFORMATION_REQUEST`.

## Relaying DHCPv6

A DHCPv6 client's messages, for its own link, stop at the router, as DHCPv4's broadcasts do in *DHCP relays*. `dhcrelay -6` relays them, as in `dhcrelay -6 -l lan0 -u wan0`:

- **`-l`**: a *lower* interface, on the clients' side. The relay puts its first address there that is not link-local in each message it passes on, as the **link address**, and the server picks the subnet by it, as a DHCPv4 server does by `giaddr`.
- **`-u`**: an *upper* interface, on the servers' side. With no address, the relay sends to `ff02::1:2` there; `ADDRESS%wan0` sends to a server's own address.

```mistakes
- **Setting the M flag with no DHCPv6 server on the link.** Hosts that follow the flag wait for a lease; with `AdvAutonomous off` as well, they get no address in the prefix at all.
- **Expecting a default route from DHCPv6.** It has no option for one. A router advertisement, with a router lifetime above 0, gives it, so radvd runs beside a DHCPv6 server.
- **Leaving `interface` out of a subnet on the server's own link.** Kea does not know the subnet is there, and does not answer its clients; at its default log level, it logs nothing about them.
- **Starting Kea while the interface's link-local address is still tentative.** For a second or so after a link comes up, duplicate address detection holds the address; Kea, started then, opens no socket, logs `DHCPSRV_NO_SOCKETS_OPEN`, and answers no one until it restarts. `service-sockets-max-retries`, in `interfaces-config`, has it try again.
- **Reading a /128 lease as the network's size.** The prefix length, and which addresses are on the link, come from the advertisement's prefix, `AdvOnLink`.
- **Expecting `dhclient` to follow the flags.** It does what its options say; dhcpcd, networkd and NetworkManager read the advertisement.
- **Reserving by a MAC the DUID does not hold.** A DUID-LLT holds the MAC of the interface the client saw when it made it, which may be another; a reservation by `duid` matches what the client sends.
```

```quiz
id: v6-flags
question: "`rdisc6` shows `Stateful address conf.: Yes`, `Stateful other conf.: Yes`, and the prefix with `Autonomous address conf.: No`. No DHCPv6 client runs on the host. What does the host have?"
options:
  - text: "A link-local address, the on-link route for the prefix and the default route, and no address in the prefix"
    correct: true
  - "An address in the prefix, made by SLAAC"
  - "An address in the prefix, from DHCPv6"
  - "No routes at all"
explain: "The kernel takes the routes from the advertisement and does nothing with M and O: a DHCPv6 client acts on them."
```

```quiz
id: v6-route
question: "`pc1` has `fd00:10::100/128` from Kea. Where does its default route come from?"
options:
  - text: "From the router advertisement"
    correct: true
  - "From DHCPv6's router option"
  - "From the server ID in the Reply"
  - "From the /128 route"
explain: "DHCPv6 has no option for a router. Hosts learn their routers from advertisements alone."
```

```quiz
id: v6-duid
question: "Kea is to give `pc2` the same address every time. What does a reservation match a DHCPv6 client by?"
options:
  - text: "Its DUID, as the client sends it"
    correct: true
  - "Its link-local address"
  - "Its IAID alone"
  - "The `chaddr` field"
explain: "A DHCPv6 client is known by its DUID; the IAID tells its IAs apart. DHCPv6 messages have no `chaddr`."
```

```quiz
id: v6-infonly
question: "The advertisement has M off, O on, and an autonomous prefix. What does dhcpcd do?"
options:
  - text: "Makes its own address with SLAAC, and sends an INFORMATION-REQUEST for the DNS settings"
    correct: true
  - "Solicits an address from DHCPv6"
  - "Makes its own address and asks nothing else"
  - "Waits for an advertisement with M on"
explain: "O on its own is stateless DHCPv6: two messages, no IA, no lease."
```

```quiz
id: v6-pd
question: "A home router gets `IAPREFIX 2001:db8:42::/56` from its ISP. What is it for?"
options:
  - text: "Numbering the router's LANs, a /64 each, up to 256 of them"
    correct: true
  - "The router's own address on its WAN side"
  - "The ISP's DNS servers"
  - "Nothing, until the router asks for an IA_NA"
explain: "A delegated prefix is lent to a router, to number the networks behind it."
```

```task
id: v6-serve
title: Addresses from Kea
goal: |
  In the lab machine, radvd tells the hosts on `lan0` to get their addresses and their other settings from DHCPv6, and Kea's DHCPv6 server is not running. Run it as a service, lending addresses from `fd00:10::100` to `fd00:10::1ff` in `fd00:10::/64` on `lan0`, with `fd00:10::1` as the DNS server. Then get `pc1` a lease, with `dhclient`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/radvd.conf' <<'EOF'
  interface lan0
  {
      AdvSendAdvert on;
      MinRtrAdvInterval 3;
      MaxRtrAdvInterval 10;
      AdvManagedFlag on;
      AdvOtherConfigFlag on;
      prefix fd00:10::/64
      {
          AdvAutonomous off;
      };
  };
  EOF
  lab run 'for i in $(seq 1 40); do t=$(ip -6 addr show tentative; ip -n pc1 -6 addr show tentative; ip -n pc2 -6 addr show tentative); [ -z "$t" ] && break; sleep 0.25; done'
  lab run 'sysctl -q -w net.ipv6.conf.all.forwarding=1; systemctl start radvd' >/dev/null 2>&1
hints:
  - '`/etc/kea/kea-dhcp6.conf` takes a `Dhcp6` object, as `kea-dhcp4.conf` takes `Dhcp4`, with a `subnet6` list.'
  - 'The subnet needs `"interface": "lan0"`: its clients talk from link-local addresses, and without it Kea does not answer them.'
  - '`sudo kea-dhcp6 -t /etc/kea/kea-dhcp6.conf` tests the file; `sudo ip netns exec pc1 dhclient -6 enp1s0` gets the lease.'
checks:
  - name: Kea's DHCPv6 server runs
    run: |
      lab run 'systemctl is-active kea-dhcp6-server'
    expect: active
  - name: pc1 has a lease from the pool
    run: |
      lab run 'for i in $(seq 1 40); do ip -n pc1 -6 addr show enp1s0 scope global | grep -q "inet6 fd00:10::1[0-9a-f][0-9a-f]/128" && break; sleep 0.5; done; ip -n pc1 -6 addr show enp1s0 scope global' | grep -Eo 'inet6 fd00:10::1[0-9a-f]{2}/128' | head -n 1 | sed 's/.*/an address from the pool/'
    expect: an address from the pool
  - name: Kea's lease file has it
    run: |
      lab run 'cut -d, -f1 /var/lib/kea/kea-leases6.csv' | grep -E '^fd00:10::1[0-9a-f]{2}$' | head -n 1 | sed 's/.*/a lease from the pool/'
    expect: a lease from the pool
  - name: pc1 uses fd00:10::1 for DNS
    run: |
      lab run 'ip netns exec pc1 cat /etc/resolv.conf' | grep -E '^nameserver'
    expect: nameserver fd00:10::1
solution: |
  lab run 'cat > /etc/kea/kea-dhcp6.conf' <<'EOF'
  {
  "Dhcp6": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "lease-database": { "type": "memfile" },
      "option-data": [ { "name": "dns-servers", "data": "fd00:10::1" } ],
      "subnet6": [
          {
              "id": 1,
              "subnet": "fd00:10::/64",
              "interface": "lan0",
              "pools": [ { "pool": "fd00:10::100 - fd00:10::1ff" } ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp6-server; ip netns exec pc1 dhclient -6 enp1s0'
```

```task
id: v6-reserve
title: The same address for pc2
goal: |
  In the lab machine, Kea's DHCPv6 server lends addresses on `lan0` from `fd00:10::100` to `fd00:10::1ff`. Have it give `pc2` the address `fd00:10::20` every time, matched by the DUID `pc2`'s `dhcpcd` sends. Then get `pc2` a lease with `dhcpcd`, in IPv6 mode.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/radvd.conf' <<'EOF'
  interface lan0
  {
      AdvSendAdvert on;
      MinRtrAdvInterval 3;
      MaxRtrAdvInterval 10;
      AdvManagedFlag on;
      AdvOtherConfigFlag on;
      prefix fd00:10::/64
      {
          AdvAutonomous off;
      };
  };
  EOF
  lab run 'cat > /etc/kea/kea-dhcp6.conf' <<'EOF'
  {
  "Dhcp6": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "lease-database": { "type": "memfile" },
      "option-data": [ { "name": "dns-servers", "data": "fd00:10::1" } ],
      "subnet6": [
          {
              "id": 1,
              "subnet": "fd00:10::/64",
              "interface": "lan0",
              "pools": [ { "pool": "fd00:10::100 - fd00:10::1ff" } ]
          }
      ]
  }
  }
  EOF
  lab run 'for i in $(seq 1 40); do t=$(ip -6 addr show tentative; ip -n pc1 -6 addr show tentative; ip -n pc2 -6 addr show tentative); [ -z "$t" ] && break; sleep 0.25; done'
  lab run 'sysctl -q -w net.ipv6.conf.all.forwarding=1; systemctl start radvd kea-dhcp6-server' >/dev/null 2>&1
hints:
  - '`pc2`''s `dhcpcd.conf`, `/etc/netns/pc2/dhcpcd.conf` in the lab machine, sets the DUID it sends, with `duid`; dhcpcd also prints it when it starts.'
  - 'A subnet''s `reservations` list takes objects such as `{ "duid": "…", "ip-addresses": [ "…" ] }`.'
  - 'Kea reads its file again when it restarts. `sudo ip netns exec pc2 dhcpcd -6 enp2s0` gets the lease.'
checks:
  - name: Kea's DHCPv6 server runs
    run: |
      lab run 'systemctl is-active kea-dhcp6-server'
    expect: active
  - name: pc2 has fd00:10::20
    run: |
      lab run 'for i in $(seq 1 40); do ip -n pc2 -6 addr show enp2s0 scope global | grep -q "inet6 fd00:10::20/128" && break; sleep 0.5; done; ip -n pc2 -6 addr show enp2s0 scope global' | grep -o 'inet6 fd00:10::20/128'
    expect: inet6 fd00:10::20/128
  - name: Kea lent it to pc2's DUID
    run: |
      lab run 'grep "^fd00:10::20," /var/lib/kea/kea-leases6.csv' | cut -d, -f2 | sort -u
    expect: 00:03:00:01:52:54:00:00:10:02
solution: |
  lab run 'cat > /etc/kea/kea-dhcp6.conf' <<'EOF'
  {
  "Dhcp6": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "lease-database": { "type": "memfile" },
      "option-data": [ { "name": "dns-servers", "data": "fd00:10::1" } ],
      "subnet6": [
          {
              "id": 1,
              "subnet": "fd00:10::/64",
              "interface": "lan0",
              "pools": [ { "pool": "fd00:10::100 - fd00:10::1ff" } ],
              "reservations": [ { "duid": "00:03:00:01:52:54:00:00:10:02", "ip-addresses": [ "fd00:10::20" ] } ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl restart kea-dhcp6-server; ip netns exec pc2 dhcpcd -6 enp2s0' >/dev/null 2>&1
```

```task
id: v6-stateless
title: Stateless
goal: |
  In the lab machine, radvd sends the hosts on `lan0` to Kea's DHCPv6 server for their addresses and their other settings. Change its advertisements so that hosts make their own addresses in `fd00:10::/64`, with SLAAC, and get their DNS settings from DHCPv6, and no addresses. Keep radvd running. Then start `dhcpcd`, in IPv6 mode, on `pc2`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/radvd.conf' <<'EOF'
  interface lan0
  {
      AdvSendAdvert on;
      MinRtrAdvInterval 3;
      MaxRtrAdvInterval 10;
      AdvManagedFlag on;
      AdvOtherConfigFlag on;
      prefix fd00:10::/64
      {
          AdvAutonomous off;
      };
  };
  EOF
  lab run 'cat > /etc/kea/kea-dhcp6.conf' <<'EOF'
  {
  "Dhcp6": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "lease-database": { "type": "memfile" },
      "option-data": [
          { "name": "dns-servers", "data": "fd00:10::1" },
          { "name": "domain-search", "data": "lan.test" }
      ],
      "subnet6": [
          {
              "id": 1,
              "subnet": "fd00:10::/64",
              "interface": "lan0",
              "pools": [ { "pool": "fd00:10::100 - fd00:10::1ff" } ]
          }
      ]
  }
  }
  EOF
  lab run 'for i in $(seq 1 40); do t=$(ip -6 addr show tentative; ip -n pc1 -6 addr show tentative; ip -n pc2 -6 addr show tentative); [ -z "$t" ] && break; sleep 0.25; done'
  lab run 'sysctl -q -w net.ipv6.conf.all.forwarding=1; systemctl start radvd kea-dhcp6-server' >/dev/null 2>&1
hints:
  - '`AdvManagedFlag` is the M flag, and `AdvOtherConfigFlag` the O flag. `AdvAutonomous`, in the prefix block, lets hosts make their own addresses.'
  - '`sudo systemctl reload radvd` tests the file and has radvd read it again.'
  - '`sudo ip netns exec pc2 dhcpcd -6 enp2s0` starts dhcpcd. Stateless, it waits 30 seconds in the foreground before it goes on in the background.'
checks:
  - name: radvd runs
    run: |
      lab run 'systemctl is-active radvd'
    expect: active
  - name: the advertisement says SLAAC for addresses and DHCPv6 for the rest
    run: |
      lab run 'ip netns exec pc1 rdisc6 -1 enp1s0' | grep -E '^ *(Stateful address|Stateful other|Autonomous address)' | sed 's/  */ /g; s/^ //; s/ $//'
    expect: |
      Stateful address conf. : No
      Stateful other conf. : Yes
      Autonomous address conf.: Yes
  - name: pc2 made its own address, and has no lease
    run: |
      lab run 'for i in $(seq 1 40); do ip -n pc2 -6 addr show enp2s0 scope global | grep -q "inet6 fd00:10::.*/64" && break; sleep 0.5; done; ip -n pc2 -6 addr show enp2s0 scope global' | grep -Eo 'inet6 fd00:10::[0-9a-f:]+/(64|128)' | sed -E 's#.*/64$#an address it made#; s#.*/128$#a lease#' | sort -u
    expect: an address it made
  - name: pc2's DNS settings came from DHCPv6
    run: |
      lab run 'for i in $(seq 1 40); do ip netns exec pc2 grep -q "^nameserver" /etc/resolv.conf && break; sleep 0.5; done; ip netns exec pc2 cat /etc/resolv.conf' | grep -E '^(# Generated|nameserver)'
    expect: |
      # Generated by dhcpcd from enp2s0.dhcp6
      nameserver fd00:10::1
solution: |
  lab run 'sed -i -e "s/AdvManagedFlag on;/AdvManagedFlag off;/" -e "s/AdvAutonomous off;/AdvAutonomous on;/" /etc/radvd.conf; systemctl reload radvd'
  lab run 'ip netns exec pc2 dhcpcd -6 enp2s0' >/dev/null 2>&1
```
