---
id: special-addresses
title: "Special addresses"
summary: "Some IPv4 ranges are set aside: private networks, the shared space between an ISP and its customers, loopback, link-local, documentation, multicast and broadcast. Learn each one, where it may appear and where it may not, how Linux treats it, and what the kernel does with a packet whose source address cannot be true."
minutes: 45
objectives:
  - Name the private, shared, loopback, link-local, documentation, multicast and reserved ranges, and say what each is for
  - Tell whether an address is private, and see why 172.32.0.1 is not
  - Bind a server to loopback, or to every address, and say who can reach it
  - Give a host a link-local address and reach a neighbour with it
  - Send to a network's broadcast address and to a multicast group, and say why hosts may ignore it
  - Say which source addresses the kernel drops as martians
sources:
  - title: "RFC 6890: Special-Purpose IP Address Registries"
    url: https://www.rfc-editor.org/rfc/rfc6890
  - title: "IANA IPv4 Special-Purpose Address Registry"
    url: https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry.xhtml
  - title: "RFC 1918: Address Allocation for Private Internets"
    url: https://www.rfc-editor.org/rfc/rfc1918
  - title: "RFC 6598: IANA-Reserved IPv4 Prefix for Shared Address Space"
    url: https://www.rfc-editor.org/rfc/rfc6598
  - title: "RFC 3927: Dynamic Configuration of IPv4 Link-Local Addresses"
    url: https://www.rfc-editor.org/rfc/rfc3927
  - title: "RFC 5737: IPv4 Address Blocks Reserved for Documentation"
    url: https://www.rfc-editor.org/rfc/rfc5737
  - title: "RFC 1122, section 3.2.1.3: Addressing"
    url: https://www.rfc-editor.org/rfc/rfc1122#page-29
  - title: "LPI 109.1: Fundamentals of internet protocols"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.1_Fundamentals_of_internet_protocols
  - title: "LPI 212.1: Configuring a router"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
  - title: "Python: ipaddress"
    url: https://docs.python.org/3/library/ipaddress.html
resources:
  - title: "IANA IPv4 Multicast Address Space Registry"
    url: https://www.iana.org/assignments/multicast-addresses/multicast-addresses.xhtml
    kind: reference
    note: "Every multicast group with a name, 224.0.0.1 for all hosts and 224.0.0.5 for OSPF among them."
---

## Addresses with a job

Most of the IPv4 space is for hosts on the internet, given out to networks by the regional registries. Some ranges are kept for a purpose, and IANA lists them in its **special-purpose address registry**, set up by RFC 6890. The ones a Linux administrator meets:

| Range | Name | What it is for |
|---|---|---|
| `0.0.0.0/8` | This network | `0.0.0.0` means this host, as a source before a host has an address, or as an address to listen on |
| `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16` | Private | Networks inside an organisation or a home, RFC 1918 |
| `100.64.0.0/10` | Shared address space | Between an ISP and its customers, behind the ISP's NAT, RFC 6598 |
| `127.0.0.0/8` | Loopback | The host itself |
| `169.254.0.0/16` | Link-local | One cable, with no router and no DHCP server, RFC 3927 |
| `192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24` | Documentation | Examples in books and manuals, never a real network, RFC 5737 |
| `198.18.0.0/15` | Benchmarking | Testing network devices in a lab |
| `224.0.0.0/4` | Multicast | Groups of receivers |
| `240.0.0.0/4` | Reserved | Kept for the future |
| `255.255.255.255/32` | Limited broadcast | Every host on this cable |

ipcalc names a few of them. Its last line, `Hosts/Net`, ends with the old class and, when it knows the range, a label. **`sed -n 's/A/B/p'`** prints only the lines where it replaced A with B, so it keeps the label and drops the rest; `printf '%-20s %s\n'` pads the address to 20 characters:

```console runnable
$ mkdir -p ~/lab/addressing/special; cd ~/lab/addressing/special

$ for a in 10.0.0.1/8 172.16.0.1/12 192.168.0.1/16 100.64.0.1/10 127.0.0.1/8 169.254.7.7/16 192.0.2.1/24 224.0.0.5/4 240.0.0.1/4 255.255.255.255/32; do printf '%-20s %s\n' $a "$(ipcalc -b $a | sed -n 's/^Hosts\/Net: *[0-9]* *//p')"; done
10.0.0.1/8           Class A, Private Internet
172.16.0.1/12        Class B, Private Internet
192.168.0.1/16       Class C, Private Internet
100.64.0.1/10        Class A
127.0.0.1/8          Class A, Loopback
169.254.7.7/16       Class B, APIPA
192.0.2.1/24         Class C
224.0.0.5/4          Class D, Multicast
240.0.0.1/4          Class E
255.255.255.255/32   Class invalid
```

**`Private Internet`** for the three RFC 1918 ranges, **`Loopback`**, **`APIPA`**, Microsoft's name for link-local, and **`Multicast`**. The shared space and the documentation ranges get only their old class: ipcalc 0.51 is older than RFC 6598 and does not know them. Python's `ipaddress` follows the IANA registry:

```console runnable
$ python3 -c 'import ipaddress as i, sys; [print(f"{a:16} private={i.ip_address(a).is_private!s:5} global={i.ip_address(a).is_global!s:5}") for a in sys.argv[1:]]' 10.1.2.3 172.31.0.1 172.32.0.1 100.64.0.1 127.0.0.1 169.254.7.7 192.0.2.1 224.0.0.5 240.0.0.1 8.8.8.8
10.1.2.3         private=True  global=False
172.31.0.1       private=True  global=False
172.32.0.1       private=False global=True
100.64.0.1       private=False global=False
127.0.0.1        private=True  global=False
169.254.7.7      private=True  global=False
192.0.2.1        private=True  global=False
224.0.0.5        private=False global=True
240.0.0.1        private=True  global=False
8.8.8.8          private=False global=True
```

The arguments after the program are its `sys.argv`, and `!s:5` prints True or False padded to five characters. Python's **`is_private`** is wider than RFC 1918: it is true for every range the registry marks as not reachable from the internet, loopback, link-local, documentation and reserved too. **`is_global`** is true for an address the internet can route, like `8.8.8.8`, a public DNS server. `100.64.0.1` is neither: the shared space is not private to one network, and not on the internet either. `224.0.0.5` comes out global only because multicast is not on Python's list; ask `is_multicast` for it.

## Private networks

The three private ranges are for networks that do not talk to the internet directly: any organisation may use them, so the same address can be in use in a million places, and no router on the internet carries them. A host with a private address reaches the internet through **NAT**, network address translation, at the edge of its network, which swaps the private source address for a public one; *Masquerading* builds it.

The middle range is the one that trips people up. A /12 covers 16 values of the second byte:

```console runnable
$ ipcalc -b 172.16.0.0/12 | sed -n '/^Network/,/^Broadcast/p'
Network:   172.16.0.0/12
HostMin:   172.16.0.1
HostMax:   172.31.255.254
Broadcast: 172.31.255.255
```

`sed -n '/A/,/B/p'` prints from the line that matches A to the line that matches B. The range runs from **`172.16.0.0`** to **`172.31.255.255`**: `172.31.0.1` was private above, and `172.32.0.1`, one more in the second byte, is an ordinary internet address, `private=False global=True`.

The **shared address space**, `100.64.0.0/10`, is for carrier-grade NAT: an ISP that has run out of public addresses gives its customers' routers addresses from it, and translates once more at its own edge. It is set apart from the private ranges so that it cannot clash with the private network behind the customer's router.

## Loopback

Every address in `127.0.0.0/8`, not only `127.0.0.1`, is the host itself. Build two namespaces on a cable:

```console runnable
$ sudo ip netns add a; sudo ip netns add b

$ sudo ip -n a link add eth0 address 02:00:00:00:00:0a type veth peer eth0 netns b address 02:00:00:00:00:0b

$ for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done

$ sudo ip -n a addr add 10.0.0.1/24 dev eth0; sudo ip -n b addr add 10.0.0.2/24 dev eth0

$ sudo ip -n a route get 127.9.9.9
local 127.9.9.9 dev lo src 127.0.0.1 uid 0
    cache <local>

$ sudo ip -n a route show table local | grep 'dev lo'
local 127.0.0.0/8 dev lo proto kernel scope host src 127.0.0.1
local 127.0.0.1 dev lo proto kernel scope host src 127.0.0.1
broadcast 127.255.255.255 dev lo proto kernel scope link src 127.0.0.1
```

**`local 127.9.9.9 dev lo`**: beside the routes for `127.0.0.1` itself and for the block's broadcast address, the local table has **`local 127.0.0.0/8 dev lo`**, one route for the whole block, and packets for any of it go out to `lo` and straight back in. That is also why `lo` must be up: with it down, nothing on the host could reach itself.

A server chooses which of its host's addresses it listens on. Start a web server in `b` that listens on `127.0.0.1` alone. `setsid -f` starts it in the background, in a session of its own, and the loop waits for its port, as in *Ports and sockets*:

```console runnable
$ sudo ip netns exec b setsid -f python3 -m http.server --bind 127.0.0.1 8080 --directory /tmp < /dev/null > /dev/null 2>&1

$ for i in $(seq 50); do sudo ip netns exec b ss -tln | grep -q :8080 && break; sleep 0.1; done

$ sudo ip netns exec b ss -tln
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    5                                        127.0.0.1:8080                                    0.0.0.0:*
```

**`127.0.0.1:8080`** in `Local Address:Port`. Only connections to that address reach it. `curl -w '%{http_code}\n'` prints the HTTP status of the answer, and `000` when there was none:

```console runnable
$ sudo ip netns exec b curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/
200

$ sudo ip netns exec b curl -s -o /dev/null -w '%{http_code}\n' http://10.0.0.2:8080/
000

$ sudo ip netns exec a curl -sS -o /dev/null -w '%{http_code}\n' http://10.0.0.2:8080/
curl: (7) Failed to connect to 10.0.0.2 port 8080 after 0 ms: Could not connect to server
000
```

`200` from `b` itself, by loopback. `000` from `b` to its own `eth0` address: the host is the same, but the address is not the one the server listens on. And from `a`, **`Could not connect to server`**: loopback is the way to keep a service, an admin page or a database, for the host alone. Start it again on **`0.0.0.0`**, which, as an address to listen on, means every address the host has:

```console runnable
$ sudo ip netns pids b | xargs -r sudo kill

$ sudo ip netns exec b setsid -f python3 -m http.server --bind 0.0.0.0 8080 --directory /tmp < /dev/null > /dev/null 2>&1

$ for i in $(seq 50); do sudo ip netns exec b ss -tln | grep -q :8080 && break; sleep 0.1; done

$ sudo ip netns exec b ss -tln
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    5                                          0.0.0.0:8080                                    0.0.0.0:*

$ sudo ip netns exec a curl -sS -o /dev/null -w '%{http_code}\n' http://10.0.0.2:8080/
200

$ sudo ip netns pids b | xargs -r sudo kill
```

**`0.0.0.0:8080`**, and `200` from `a`. `0.0.0.0` has other jobs too. As a destination it means this host, and Linux sends it to loopback; as a route, `0.0.0.0/0` is the default route; and as a source, it is what a host sends from before it has an address, as DHCP does in *How DHCP works*:

```console runnable
$ sudo ip netns exec a ping -c 1 0.0.0.0
PING 0.0.0.0 (127.0.0.1) 56(84) bytes of data.
64 bytes from 127.0.0.1: icmp_seq=1 ttl=64 time=0.015 ms

--- 0.0.0.0 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.015/0.015/0.015/0.000 ms
```

`PING 0.0.0.0 (127.0.0.1)`: ping was told `0.0.0.0` and the answer came from `127.0.0.1`.

## Link-local

When a host is told to get its address by DHCP and no DHCP server answers, it may give itself a **link-local** address from `169.254.0.0/16`. RFC 3927 says how: pick an address at random between `169.254.1.0` and `169.254.254.255`, the first and last /24 being kept, check with ARP that no one else has it, which *ARP and neighbor discovery* does with `arping -D`, and keep it. Hosts on the same cable can then talk; nothing else can, since routers do not forward link-local addresses. A `169.254` address on a machine that should have had a DHCP lease is a sign the DHCP server was not reached. On Linux, NetworkManager and `avahi-autoipd` do this; here, by hand:

```console runnable
$ sudo ip -n a addr add 169.254.20.1/16 dev eth0; sudo ip -n b addr add 169.254.20.2/16 dev eth0

$ sudo ip -n a route
10.0.0.0/24 dev eth0 proto kernel scope link src 10.0.0.1
169.254.0.0/16 dev eth0 proto kernel scope link src 169.254.20.1

$ sudo ip netns exec a ping -c 1 169.254.20.2
PING 169.254.20.2 (169.254.20.2) 56(84) bytes of data.
64 bytes from 169.254.20.2: icmp_seq=1 ttl=64 time=0.036 ms

--- 169.254.20.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.036/0.036/0.036/0.000 ms
```

`169.254.0.0/16 dev eth0 ... scope link`, a connected route like any other, beside the `10.0.0.0/24` one: an interface can hold addresses from several networks. One link-local address is well known: `169.254.169.254`, where cloud providers serve each virtual machine its own settings.

## Documentation and test ranges

Examples need addresses, and an example with a real address sends readers' test traffic to someone's real network. RFC 5737 keeps three /24s that no one is given: **`192.0.2.0/24`**, **`198.51.100.0/24`** and **`203.0.113.0/24`**, called TEST-NET-1 to 3. This course uses them, and the private ranges, for every address it does not need to be real. `198.18.0.0/15` is for benchmarking network equipment, and IPv6 has `2001:db8::/32`, as *IPv6 addresses* shows.

## Broadcast and multicast

A network's last address is its **broadcast address**: a packet to it goes to every host on the network. `ping -b` allows pinging one:

```console runnable
$ sudo ip netns exec b sysctl net.ipv4.icmp_echo_ignore_broadcasts
net.ipv4.icmp_echo_ignore_broadcasts = 1

$ sudo ip netns exec a ping -c 1 -W 1 -b 10.0.0.255
WARNING: pinging broadcast address
PING 10.0.0.255 (10.0.0.255) 56(84) bytes of data.

--- 10.0.0.255 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

**`WARNING: pinging broadcast address`**, and no answer: hosts ignore pings to broadcast and multicast addresses by default, since one ping answered by every host on a network is a way to flood someone with replies. **`net.ipv4.icmp_echo_ignore_broadcasts = 1`** is that rule, and each network namespace has its own. Turn it off in `b`:

```console runnable
$ sudo ip netns exec b sysctl -w net.ipv4.icmp_echo_ignore_broadcasts=0
net.ipv4.icmp_echo_ignore_broadcasts = 0

$ sudo ip netns exec a ping -c 1 -W 1 -b 10.0.0.255
WARNING: pinging broadcast address
PING 10.0.0.255 (10.0.0.255) 56(84) bytes of data.
64 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=0.052 ms

--- 10.0.0.255 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.052/0.052/0.052/0.000 ms

$ sudo ip netns exec a ping -c 1 -W 1 -b 255.255.255.255
ping: connect: Network is unreachable

$ sudo ip netns exec a ping -c 1 -W 1 -b -I eth0 255.255.255.255
WARNING: pinging broadcast address
PING 255.255.255.255 (255.255.255.255) from 10.0.0.1 eth0: 56(84) bytes of data.
64 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=0.021 ms

--- 255.255.255.255 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.021/0.021/0.021/0.000 ms
```

`64 bytes from 10.0.0.2`: the reply comes from `b`'s own address. **`255.255.255.255`**, the **limited broadcast** address, is every host on this cable, whatever the network, and no router passes it on. It matches none of `a`'s routes, since a /32 for it is in no table and `a` has no default route, so ping says **`Network is unreachable`** until **`-I eth0`** names the interface to send it from.

**Multicast** sends to a group: only hosts that joined the group take the packet. `224.0.0.0/4` holds the groups, and `224.0.0.0/24` the ones for the local network: `224.0.0.1` is every host, `224.0.0.2` every router, and routing protocols have their own, as OSPF has `224.0.0.5`. **`ip maddr`** lists the groups an interface has joined:

```console runnable
$ sudo ip -n b maddr show dev eth0
11:	eth0
	link  33:33:00:00:00:01
	link  01:00:5e:00:00:01
	link  33:33:ff:00:00:0b
	inet  224.0.0.1
	inet6 ff02::1:ff00:b
	inet6 ff02::1
	inet6 ff01::1

$ sudo ip netns exec a ping -c 1 -W 1 -I eth0 224.0.0.1
PING 224.0.0.1 (224.0.0.1) from 10.0.0.1 eth0: 56(84) bytes of data.
64 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=0.029 ms

--- 224.0.0.1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.029/0.029/0.029/0.000 ms
```

`inet  224.0.0.1`: every IPv4 interface joins it. The `link` lines are the Ethernet addresses that the groups map to, `01:00:5e:00:00:01` for `224.0.0.1`, and the `inet6` lines are IPv6's groups, for *IPv6 addresses*. The ping is answered by `b`, now that it answers broadcast pings, which covers multicast ones too.

The last block, **`240.0.0.0/4`**, was kept for future use and never given out. Linux lets you assign it like any address, Python calls it `is_reserved`, and most routers and operating systems drop it, so it is of no use on a real network.

## Martians

Some source addresses cannot be true on a packet that comes in from a cable: loopback, since a loopback packet never leaves the host; multicast, since a group cannot send; and `0.0.0.0`. The kernel drops packets with such sources as **martians**, from another planet. `ip route get ... from ADDRESS iif eth0` asks what the kernel would do with a packet from ADDRESS arriving on `eth0`:

```console runnable
$ sudo ip -n a route get 10.0.0.1 from 127.0.0.1 iif eth0
RTNETLINK answers: Invalid argument

$ sudo ip -n a route get 10.0.0.1 from 224.0.0.1 iif eth0
RTNETLINK answers: Invalid argument

$ sudo ip -n a route get 10.0.0.1 from 10.0.0.2 iif eth0
local 10.0.0.1 from 10.0.0.2 dev lo
    cache <local> iif eth0
```

**`Invalid argument`** for the first two: the kernel will not route them. The third is ordinary, `local 10.0.0.1`, delivered to the host. `net.ipv4.conf.eth0.log_martians`, off by default, makes the kernel log each martian it drops.

## Cleaning up

```console runnable
$ sudo ip -all netns delete
```

## Mistakes

- **Taking 172.0.0.0/8 for private.** Only `172.16.0.0` to `172.31.255.255` is. `172.32.0.1` is on the internet.
- **Using 100.64.0.0/10 for a private network.** It is for ISPs' NAT, and a customer's router may already be on it.
- **Thinking only 127.0.0.1 is loopback.** All of `127.0.0.0/8` is.
- **Binding a server to 127.0.0.1 and testing it from another host.** Only the host itself can reach it. `0.0.0.0` listens on every address.
- **Reading a 169.254 address as a network setting.** It means no DHCP server answered.
- **Using a real address in an example.** Use `192.0.2.0/24`, `198.51.100.0/24` or `203.0.113.0/24`.
- **Expecting every host to answer a broadcast ping.** Linux ignores them unless `icmp_echo_ignore_broadcasts` is 0.

## Check yourself

```quiz
id: sa-172
question: "Which of these addresses is not private?"
options:
  - text: "172.32.0.1"
    correct: true
  - "172.16.0.1"
  - "172.31.255.1"
  - "10.200.0.1"
explain: "172.16.0.0/12 runs from 172.16.0.0 to 172.31.255.255."
```

```quiz
id: sa-shared
question: "What is 100.64.0.0/10 for?"
options:
  - text: "Addresses between an ISP and its customers' routers, behind the ISP's NAT"
    correct: true
  - "A fourth private range for any organisation"
  - "Examples in documentation"
  - "Link-local addresses on networks with no DHCP"
explain: "RFC 6598's shared address space, for carrier-grade NAT. It is kept apart from the private ranges so that it cannot clash with the network behind a customer's router."
```

```quiz
id: sa-dhcp-failed
question: "A laptop that should have got its address by DHCP has 169.254.33.7/16. What happened?"
options:
  - text: "No DHCP server answered, and it gave itself a link-local address"
    correct: true
  - "The DHCP server gave it a private address"
  - "Its ISP put it behind carrier-grade NAT"
  - "It is configured as a router"
explain: "169.254.0.0/16 is link-local. A host picks one when DHCP fails, and can reach only its own cable with it."
```

```quiz
id: sa-bind
question: "A server listens on 127.0.0.1:8080. Who can connect to it?"
options:
  - text: "Only programs on the same host"
    correct: true
  - "Any host on the same network"
  - "Any host, through the host's public address"
  - "Nobody, since 127.0.0.1 is not a real address"
explain: "Connections to 127.0.0.1 never leave the host. To listen on every address, bind to 0.0.0.0."
```

```quiz
id: sa-doc
question: "Which address should a manual use in its examples?"
options:
  - text: "203.0.113.10"
    correct: true
  - "8.8.8.10"
  - "100.64.0.10"
  - "240.0.0.10"
explain: "192.0.2.0/24, 198.51.100.0/24 and 203.0.113.0/24 are kept for documentation and never given to a network."
```

```quiz
id: sa-martian
question: "A packet arrives on eth0 with the source address 127.0.0.1. What does the kernel do?"
options:
  - text: "Drops it as a martian"
    correct: true
  - "Delivers it to the program on 127.0.0.1"
  - "Forwards it to lo"
  - "Answers it from 127.0.0.1"
explain: "A loopback packet never leaves the host it came from, so one arriving on a cable cannot be true."
```

```quiz
id: sa-limited
question: "Why did `ping -b 255.255.255.255` say `Network is unreachable` until `-I eth0` was added?"
options:
  - text: "No route matched it, and -I named the interface to send it from"
    correct: true
  - "255.255.255.255 is a martian"
  - "Broadcast pings are forbidden"
  - "The host ignores broadcasts"
explain: "The limited broadcast address is for one cable, but the kernel still needs to know which. With no default route, no route matched it."
```

```command
id: sa-maddr-cmd
question: "List the multicast groups that the interface `eth0` has joined."
accept:
  - "ip maddr show dev eth0"
  - "ip maddress show dev eth0"
  - "ip maddr dev eth0"
pattern: '^(sudo )?ip (maddr|maddress) ((show|list|ls|s) )?dev eth0$'
explain: "`ip maddr` prints each interface's groups: the IPv4 and IPv6 ones, and the Ethernet addresses they map to."
```

## Practice

```task
id: sa-kinds
title: What kind of address
goal: |
  Write `~/lab/addressing/special/kinds.txt`, one line for each of these addresses: the address, a space, and its kind, one of `private`, `shared`, `loopback`, `link-local`, `documentation`, `multicast` or `public`.

  `172.20.1.1`, `172.40.1.1`, `100.100.1.1`, `127.5.5.5`, `169.254.3.3`, `198.51.100.7`, `239.1.1.1`, `192.168.200.1`
setup: |
  mkdir -p /home/learner/lab/addressing/special; rm -f /home/learner/lab/addressing/special/kinds.txt
hints:
  - 'The private ranges are 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16. A /12 from 172.16 ends at 172.31.'
  - 'Shared is 100.64.0.0/10, from 100.64 to 100.127. Multicast is 224.0.0.0 to 239.255.255.255.'
  - 'Write the lines with `printf ''%s\n'' ''172.20.1.1 private'' ... > kinds.txt`.'
checks:
  - name: every address has its kind
    run: |
      f=/home/learner/lab/addressing/special/kinds.txt; [ -f $f ] || { echo "no kinds.txt"; exit 0; }
      python3 -I - $f <<'EOF'
      import sys
      want = {"172.20.1.1": "private", "172.40.1.1": "public", "100.100.1.1": "shared", "127.5.5.5": "loopback",
              "169.254.3.3": "link-local", "198.51.100.7": "documentation", "239.1.1.1": "multicast", "192.168.200.1": "private"}
      got = {}
      for line in open(sys.argv[1]):
          parts = line.split()
          if len(parts) == 2:
              got[parts[0]] = parts[1]
      for a, k in want.items():
          if a not in got:
              sys.exit(print(f"no line for {a}"))
          if got[a] != k:
              sys.exit(print(f"{a} is not {got[a]}"))
      print("all eight are right")
      EOF
    expect: all eight are right
solution: |
  cd ~/lab/addressing/special; printf '%s\n' '172.20.1.1 private' '172.40.1.1 public' '100.100.1.1 shared' '127.5.5.5 loopback' '169.254.3.3 link-local' '198.51.100.7 documentation' '239.1.1.1 multicast' '192.168.200.1 private' > kinds.txt
```

```task
id: sa-loopback
title: For this host only
goal: |
  In the namespace `srv`, a web server on port 8080 serves an admin page from `~/lab/addressing/special/admin`, and listens on every address, so `cl`, at `10.0.0.1`, reaches it at `10.0.0.2`. Stop it, and start it again with `python3 -m http.server`, serving the same directory on port 8080, but listening on loopback alone, so that `srv` reaches it and `cl` does not.
setup: |
  for n in srv cl a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  mkdir -p /home/learner/lab/addressing/special/admin; echo 'admin page' > /home/learner/lab/addressing/special/admin/index.html
  sudo ip netns add srv; sudo ip netns add cl
  sudo ip -n cl link add eth0 type veth peer eth0 netns srv
  sudo ip -n cl addr add 10.0.0.1/24 dev eth0; sudo ip -n srv addr add 10.0.0.2/24 dev eth0
  for n in srv cl; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
  sudo ip netns exec srv setsid -f python3 -m http.server --bind 0.0.0.0 8080 --directory /home/learner/lab/addressing/special/admin < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do sudo ip netns exec srv ss -Htln | grep -q :8080 && break; sleep 0.1; done
hints:
  - '`sudo ip netns pids srv | xargs -r sudo kill` stops what runs in `srv`.'
  - '`--bind ADDRESS` chooses the address it listens on. Loopback is `127.0.0.1`.'
  - 'Start it as the setup did: `sudo ip netns exec srv setsid -f python3 -m http.server --bind 127.0.0.1 8080 --directory ~/lab/addressing/special/admin < /dev/null > /dev/null 2>&1`.'
checks:
  - name: something in srv listens on port 8080, on loopback alone
    run: |
      for i in $(seq 50); do sudo ip netns exec srv ss -Htln | grep -q :8080 && break; sleep 0.1; done
      sudo ip netns exec srv ss -Htln 'sport = :8080' | awk '{print $4}' | paste -sd ' ' | grep . || echo "nothing listens on 8080"
    expect: 127.0.0.1:8080
  - name: srv gets the admin page
    run: |
      sudo ip netns exec srv curl -s -m 5 http://127.0.0.1:8080/ || echo "no answer on 127.0.0.1:8080"
    expect: admin page
  - name: cl does not
    run: |
      sudo ip netns exec cl curl -s -m 5 -o /dev/null http://10.0.0.2:8080/ && echo "cl reaches it" || echo "cl does not reach it"
    expect: cl does not reach it
solution: |
  sudo ip netns pids srv | xargs -r sudo kill; while sudo ip netns exec srv ss -Htln | grep -q :8080; do sleep 0.1; done; sudo ip netns exec srv setsid -f python3 -m http.server --bind 127.0.0.1 8080 --directory ~/lab/addressing/special/admin < /dev/null > /dev/null 2>&1
```

```task
id: sa-linklocal
title: No DHCP on this cable
goal: |
  The namespace `a` gave itself the link-local address `169.254.20.1/16`. Its neighbour, `b`, has no address on `eth0`. Give `b` one IPv4 address that RFC 3927 lets a host pick for itself, with the same prefix, so that `a` reaches `b`.
setup: |
  for n in srv cl a b; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add a; sudo ip netns add b
  sudo ip -n a link add eth0 type veth peer eth0 netns b
  sudo ip -n a addr add 169.254.20.1/16 dev eth0
  for n in a b; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
hints:
  - 'Link-local is 169.254.0.0/16, but RFC 3927 keeps its first and last /24 for later use.'
  - 'Any address from 169.254.1.0 to 169.254.254.255 that `a` does not have will do.'
  - '`sudo ip -n b addr add 169.254.77.7/16 dev eth0`.'
checks:
  - name: b's eth0 has one IPv4 address, a link-local one a host may pick, with a /16
    run: |
      sudo ip -n b -4 -o addr show dev eth0 | awk '{print $4}' | python3 -I -c '
      import ipaddress as i, sys
      v = sys.stdin.read().split()
      if len(v) != 1:
          sys.exit(print(f"{len(v)} IPv4 addresses on eth0"))
      a = i.ip_interface(v[0])
      if a.network.prefixlen != 16:
          sys.exit(print(f"/{a.network.prefixlen} is not the prefix of a"))
      if not i.ip_address("169.254.1.0") <= a.ip <= i.ip_address("169.254.254.255"):
          sys.exit(print(f"{a.ip} is not an address a host may pick for itself"))
      if str(a.ip) == "169.254.20.1":
          sys.exit(print("169.254.20.1 is the address of a"))
      print("b has a link-local address")'
    expect: b has a link-local address
  - name: a reaches b
    run: |
      b=$(sudo ip -n b -4 -o addr show dev eth0 | awk '{print $4}' | cut -d/ -f1 | head -n 1); [ -n "$b" ] || { echo "b has no address"; exit 0; }
      sudo ip netns exec a ping -c 1 -w 5 $b > /dev/null 2>&1 && echo "a reaches b" || echo "a does not reach b"
    expect: a reaches b
solution: |
  sudo ip -n b addr add 169.254.77.7/16 dev eth0
```
