---
id: wireguard-networks
title: "WireGuard networks"
summary: "From one tunnel to networks of them. Two sites joined by WireGuard, each end's allowed IPs holding the other's LAN, and the routes `wg-quick` makes from them; a hub with spokes, where every spoke has one peer and the hub forwards between them, and a laptop behind a NAT among the spokes, which the hub knows only by its key, keeps reachable with persistent keepalives, and saves into its file with `wg-quick save`; and a laptop that sends everything through the tunnel, with the firewall mark, routing table and rules `wg-quick` makes for it."
minutes: 50
objectives:
  - Join two sites' LANs with WireGuard, with each LAN in the other end's allowed IPs
  - Build a hub-and-spoke network, and say what it costs against a full mesh
  - Bring a peer behind a NAT into a network, and keep it reachable with persistent keepalives
  - Save a running interface's peers into its file with `wg-quick save`
  - Route everything through a tunnel with `AllowedIPs = 0.0.0.0/0`, and read the rules and table `wg-quick` makes for it
sources:
  - title: "wg(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/wg.8.html
  - title: "wg-quick(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/wg-quick.8.html
  - title: "ip-rule(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ip-rule.8.html
  - title: "conntrack(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/conntrack.8.html
resources:
  - title: "WireGuard: Routing & Network Namespace Integration"
    url: https://www.wireguard.com/netns/
    kind: guide
    note: "The ways to route everything through a tunnel, among them the firewall mark and rule that `wg-quick` uses, and why its own packets must not go into the tunnel."
  - title: "Pro Custodibus: WireGuard Hub and Spoke Configuration"
    url: https://www.procustodibus.com/blog/2020/11/wireguard-hub-and-spoke-config/
    kind: guide
    note: "A hub and its spokes, each file in full, with the allowed IPs on each side and what forwarding the hub needs."
  - title: "Ubuntu Server: WireGuard VPN peer-to-site"
    url: https://documentation.ubuntu.com/server/how-to/wireguard-vpn/peer-to-site/
    kind: guide
    note: "Ubuntu's own guide to a laptop reaching a home or office network through its router, with `wg-quick` and systemd-networkd."
---

## Two sites, one tunnel

*WireGuard* joined `lab1` to `lab2`. This lesson joins their LANs, `192.168.1.0/24` behind `lab1` and `192.168.2.0/24` behind `lab2`, the way two offices are joined, and then brings in a laptop. `vpn-lab laptop` on `lab2` adds it: the namespace `laptop`, at `192.168.2.20` on `lab2`'s LAN, with `lab2` masquerading the LAN out of `host0`, as a home or café router does:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab laptop
```

```figure wg-site-to-site
```

A site's LAN goes in its peer's **allowed IPs** on the other end. On `lab1`, `lab2` is `172.16.10.2` and all of `192.168.2.0/24`: packets for `pc2` go into the tunnel to `lab2`, and packets that come out of it from `pc2` are accepted. Each machine's file, with the keys of *WireGuard*:

```console runnable node=1
$ printf '%s\n' '[Interface]' 'PrivateKey = uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=' 'Address = 172.16.10.1/24' 'ListenPort = 51820' '' '[Peer]' 'PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=' 'AllowedIPs = 172.16.10.2/32, 192.168.2.0/24' 'Endpoint = 10.200.2.2:51820' | sudo tee /etc/wireguard/wg0.conf > /dev/null

$ sudo chmod 600 /etc/wireguard/wg0.conf

$ sudo wg-quick up wg0
[#] ip link add dev wg0 type wireguard
[#] wg setconf wg0 /dev/fd/63
[#] ip -4 address add 172.16.10.1/24 dev wg0
[#] ip link set mtu 1420 up dev wg0
[#] ip -4 route add 192.168.2.0/24 dev wg0
```

```console runnable node=2
$ printf '%s\n' '[Interface]' 'PrivateKey = iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k=' 'Address = 172.16.10.2/24' 'ListenPort = 51820' '' '[Peer]' 'PublicKey = wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=' 'AllowedIPs = 172.16.10.1/32, 192.168.1.0/24' 'Endpoint = 10.200.1.2:51820' | sudo tee /etc/wireguard/wg0.conf > /dev/null

$ sudo chmod 600 /etc/wireguard/wg0.conf

$ sudo wg-quick up wg0
[#] ip link add dev wg0 type wireguard
[#] wg setconf wg0 /dev/fd/63
[#] ip -4 address add 172.16.10.2/24 dev wg0
[#] ip link set mtu 1420 up dev wg0
[#] ip -4 route add 192.168.1.0/24 dev wg0
```

`AllowedIPs` takes a list, separated by commas. The last line of each is new: **`wg-quick` adds a route for every allowed IP** that the interface's own address doesn't already route, so `192.168.2.0/24` goes into `wg0` on `lab1`, and the tunnel and the routes can't disagree. The route is more specific than `vpn-lab`'s `unreachable 192.168.0.0/16`, and wins:

```console runnable node=1
$ ip route
default via 10.200.1.1 dev host0 proto static
10.200.1.0/24 dev host0 proto kernel scope link src 10.200.1.2
unreachable 172.16.0.0/12
172.16.10.0/24 dev wg0 proto kernel scope link src 172.16.10.1
unreachable 192.168.0.0/16
192.168.1.0/24 dev lan0 proto kernel scope link src 192.168.1.1
192.168.2.0/24 dev wg0 scope link

$ sudo ip netns exec pc1 curl -s http://192.168.2.10/ | head -1
pc2 got GET / HTTP/1.1 from 192.168.1.10
```

`pc1` reached `pc2`, and `pc2` saw `pc1`'s own address: the two LANs are joined, as by the GRE tunnel of *IP tunnels*, and this time nothing crosses the network between unencrypted. `pc1`'s request left `lab1` encrypted for `lab2`, and `lab2` accepted it because `192.168.1.10` is in `lab1`'s allowed IPs there. A third site would be a third peer on each end, and a third LAN in its allowed IPs.

## A hub and its spokes

Joining every site to every other, a **full mesh**, takes a tunnel for each pair: 3 for three sites, 45 for ten, and each new site touches every other's file. A **hub and spokes** takes one per site: each spoke has a single peer, the hub, with everything in its allowed IPs, and the hub has every spoke as a peer and forwards between them. A packet from one spoke to another crosses the hub, decrypted and encrypted again there, and the hub is the network's one point of failure; the files stay small.

`lab1` is the hub, and `lab2` and the laptop are its spokes. The laptop is a **road warrior**, a peer with no fixed address: it is behind `lab2`'s NAT, so its packets reach `lab1` from `lab2`'s address, and nothing can reach it until it sends first. It gets `172.16.10.3` and its own key. On the hub, the laptop is a peer with an allowed IP and **no endpoint**, as `lab1` can't know where it will be:

```console runnable node=1
$ sudo wg set wg0 peer 51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM= allowed-ips 172.16.10.3/32
```

`lab2`, the other spoke, has to send packets for the laptop to the hub too. Its peer `lab1` gets the whole VPN, `172.16.10.0/24`, in place of `lab1`'s own address:

```console runnable node=2
$ sudo wg set wg0 peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.0/24,192.168.1.0/24
```

The laptop's interface lives in its namespace, made with `ip -n` and `ip netns exec`, with `lab1` as its one peer, and the VPN and `lab1`'s LAN as its allowed IPs:

```console runnable node=2
$ (umask 077; echo '6HdfefWGUN1iulXytaIDgzE4e9P/mU9zew0CGzPtcXQ=' > laptop.key)

$ sudo ip -n laptop link add wg0 type wireguard

$ sudo ip netns exec laptop wg set wg0 private-key ./laptop.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.0/24,192.168.1.0/24 endpoint 10.200.1.2:51820 persistent-keepalive 25

$ sudo ip -n laptop addr add 172.16.10.3/24 dev wg0

$ sudo ip -n laptop link set wg0 up

$ sudo ip -n laptop route add 192.168.1.0/24 dev wg0
```

No `listen-port`: the laptop sends first and never waits to be called, so any port will do, and the kernel picks one. **`persistent-keepalive 25`** sends an empty packet to the peer whenever 25 seconds pass with nothing sent, for the NAT's sake, below, and one as soon as the interface comes up, so the handshake is made at once. That is why the hub had to know the laptop first: a handshake from a key the hub doesn't know goes unanswered, and the laptop tries again only 5 seconds later.

The laptop pings `lab2`'s address in the VPN, and asks `pc1`:

```console runnable node=2
$ sudo ip netns exec laptop ping -c 2 172.16.10.2
PING 172.16.10.2 (172.16.10.2) 56(84) bytes of data.
64 bytes from 172.16.10.2: icmp_seq=1 ttl=63 time=1.17 ms
64 bytes from 172.16.10.2: icmp_seq=2 ttl=63 time=1.53 ms

--- 172.16.10.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1004ms
rtt min/avg/max/mdev = 1.169/1.351/1.534/0.182 ms

$ sudo ip netns exec laptop curl -s http://192.168.1.10/ | head -1
pc1 got GET / HTTP/1.1 from 172.16.10.3
```

`ttl=63`: one router on the way, the hub. The laptop and `lab2` are on the same LAN, and the ping still went to `lab1` and back, as everything between spokes does. `pc1` saw the laptop's VPN address. What the hub knows about its peers:

```console runnable node=1
$ sudo wg show wg0 endpoints
l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=	10.200.2.2:51820
51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=	10.200.2.2:35168
```

The laptop's endpoint is `lab2`'s address, with the port its NAT gave the laptop's packets: `lab1` learned it from the laptop's handshake. A peer's endpoint follows the last packet that authenticated from it, so a laptop that moves from one network to another keeps its tunnel, which WireGuard calls **roaming**. On `lab2`, the NAT's record of it:

```console runnable node=2
$ sudo conntrack -L -p udp -s 192.168.2.20
udp      17 29 src=192.168.2.20 dst=10.200.1.2 sport=35168 dport=51820 src=10.200.1.2 dst=10.200.2.2 sport=51820 dport=35168 mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.

$ sysctl net.netfilter.nf_conntrack_udp_timeout_stream
net.netfilter.nf_conntrack_udp_timeout_stream = 120
```

After `17`, UDP's protocol number, comes how many seconds the mapping has left. A UDP mapping that has seen traffic both ways lives 120 seconds after its last packet, and then the NAT forgets it: the hub's packets to that address and port would go nowhere until the laptop sent again. The keepalive every 25 seconds keeps it alive. A peer that is reachable directly needs none.

`wg set` changed the hub's running interface, not its file, and the laptop would be gone at the next `wg-quick up`. **`wg-quick save`** writes the running interface's peers back into its file:

```console runnable node=1
$ sudo wg-quick save wg0
[#] wg showconf wg0

$ sudo grep -A2 '51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=' /etc/wireguard/wg0.conf
PublicKey = 51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=
AllowedIPs = 172.16.10.3/32
Endpoint = 10.200.2.2:35168
```

It saved the laptop's endpoint too, as it was a moment ago: harmless, as the laptop's next handshake puts the right one in its place.

## Everything through the tunnel

A road warrior often wants **everything** to go through the tunnel, as on a café's network nothing else can be trusted: `AllowedIPs = 0.0.0.0/0`. A route for `0.0.0.0/0` into `wg0` would take WireGuard's own packets too, the encrypted ones for `10.200.1.2`, and send them into the tunnel they make, round and round. `wg-quick` avoids it with a mark. Take the hand-made interface away, and bring the laptop's up from a file with `wg-quick`, run in its namespace:

```console runnable node=2
$ sudo ip -n laptop link del wg0

$ (umask 077; printf '%s\n' '[Interface]' 'PrivateKey = 6HdfefWGUN1iulXytaIDgzE4e9P/mU9zew0CGzPtcXQ=' 'Address = 172.16.10.3/24' '' '[Peer]' 'PublicKey = wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=' 'AllowedIPs = 0.0.0.0/0' 'Endpoint = 10.200.1.2:51820' 'PersistentKeepalive = 25' > wg0.conf)

$ sudo ip netns exec laptop wg-quick up ./wg0.conf
[#] ip link add dev wg0 type wireguard
[#] wg setconf wg0 /dev/fd/63
[#] ip -4 address add 172.16.10.3/24 dev wg0
[#] ip link set mtu 1420 up dev wg0
[#] wg set wg0 fwmark 51820
[#] ip -4 rule add not fwmark 51820 table 51820
[#] ip -4 rule add table main suppress_prefixlength 0
[#] ip -4 route add 0.0.0.0/0 dev wg0 table 51820
[#] sysctl -q net.ipv4.conf.all.src_valid_mark=1
[#] nft -f /dev/fd/63
```

`wg-quick` takes a path as well as a name: the interface is named after the file, `wg0`. For `0.0.0.0/0` it did more than add a route:

- **`wg set wg0 fwmark 51820`** marks every encrypted packet `wg0` sends with the firewall mark 51820, `0xca6c`.
- **`ip rule add not fwmark 51820 table 51820`**: every packet without that mark is routed by the table 51820, which has one route, everything into `wg0`. WireGuard's own packets carry the mark, so they skip this rule and leave by the main table's default route, to the hub, as before.
- **`ip rule add table main suppress_prefixlength 0`** comes first, and asks the main table, but ignores any answer with a prefix length of 0, its default route: the LAN, `192.168.2.0/24`, stays on `eth0`, and everything else goes on to the next rule.
- `src_valid_mark` and an `nft` table make replies and checks of the source address take the mark into account.

The rules and their table:

```console runnable node=2
$ sudo ip netns exec laptop ip rule
0:	from all lookup local
32764:	from all lookup main suppress_prefixlength 0
32765:	not from all fwmark 0xca6c lookup 51820
32766:	from all lookup main
32767:	from all lookup default

$ sudo ip netns exec laptop ip route show table 51820
default dev wg0 scope link

$ sudo ip netns exec laptop ip route get 192.168.1.10
192.168.1.10 dev wg0 table 51820 src 172.16.10.3 uid 0
    cache

$ sudo ip netns exec laptop ip route get 192.168.2.10
192.168.2.10 dev eth0 src 192.168.2.20 uid 0
    cache

$ sudo ip netns exec laptop ip route get 10.200.1.2 mark 51820
10.200.1.2 via 192.168.2.1 dev eth0 src 192.168.2.20 mark 0xca6c uid 0
    cache
```

**`ip rule`** lists the rules in the order they are tried, by priority. `192.168.1.10` goes into `wg0` by table 51820; the laptop's own LAN goes out `eth0` by the main table; and a packet with the mark, as WireGuard's own, goes to the hub by the main table's default route. Everything else the laptop sends, to any address at all, goes to the hub encrypted, and the hub would have to masquerade it out of its own uplink to reach the internet; a `DNS =` line in `[Interface]` would make the laptop ask the VPN's resolver too. `wg-quick down` takes it all away again:

```console runnable node=2
$ sudo ip netns exec laptop curl -s http://192.168.1.10/ | head -1
pc1 got GET / HTTP/1.1 from 172.16.10.3

$ sudo ip netns exec laptop wg-quick down ./wg0.conf
[#] ip -4 rule delete table 51820
[#] ip -4 rule delete table main suppress_prefixlength 0
[#] ip link delete dev wg0
[#] nft -f /dev/fd/63
```

```mistakes
- **A LAN missing from the peer's allowed IPs.** Packets for it find no peer going out, and packets from it are dropped coming in. Each site's prefixes go on the other end's peer.
- **The same prefix on two peers.** A prefix belongs to one peer; on a hub, each spoke has its own, and setting a spoke's LAN on a second peer takes it from the first.
- **A spoke that only allows the hub's address.** Packets for the other spokes find no peer; a spoke's peer, the hub, holds the whole VPN and every other site behind it.
- **A hub that doesn't forward.** The hub routes between spokes: `net.ipv4.ip_forward` on, and a firewall that lets `wg0` to `wg0` through.
- **An endpoint for a road warrior.** The hub can't know where a laptop will be: leave its endpoint out, and let its handshake bring it.
- **No keepalive behind a NAT.** The NAT forgets a quiet UDP mapping, after 120 seconds here, and the hub can no longer reach the peer until it sends. `PersistentKeepalive = 25` on the peer behind the NAT.
- **Changing a `wg-quick` interface with `wg set`, and stopping there.** The file still has the old peers; `wg-quick save` writes the running ones into it.
- **A route for `0.0.0.0/0` into the tunnel by hand.** It takes the tunnel's own packets too. `wg-quick`'s firewall mark and rules keep them out.
```

```quiz
id: wn-site
question: "`lab1`'s LAN is `192.168.1.0/24`, `lab2`'s `192.168.2.0/24`. What does `lab1`'s `[Peer]` for `lab2` need in `AllowedIPs`, for `pc1` to reach `pc2`?"
options:
  - text: "`lab2`'s address in the VPN and `192.168.2.0/24`"
    correct: true
  - "`192.168.1.0/24`, `lab1`'s own LAN"
  - "`10.200.2.2/32`, `lab2`'s endpoint"
  - "Nothing more: `wg-quick` routes the LANs itself"
explain: "Allowed IPs on a peer are the addresses behind it. `192.168.2.0/24` on `lab1` sends packets for `pc2` to `lab2`, and `wg-quick` makes the route from it; `lab1`'s own LAN goes on `lab2`'s end."
```

```quiz
id: wn-routes
question: "What made the route `192.168.2.0/24 dev wg0` on `lab1`?"
options:
  - text: "`wg-quick`, which adds a route for each allowed IP that the interface's address doesn't already route"
    correct: true
  - "The kernel, from the peer's allowed IPs, as soon as `wg setconf` ran"
  - "`lab2`, which sent it in the handshake"
  - "`vpn-lab`"
explain: "`wg` sets keys and peers, and routes nothing. `wg-quick` runs `ip route add` for the allowed IPs, so that the routes match the peers; an interface made by hand needs its routes made by hand."
```

```quiz
id: wn-mesh
question: "Ten sites, each joined directly to every other. How many tunnels, and what does a hub and spokes need instead?"
options:
  - text: "45, a full mesh; a hub needs 9, one for each other site"
    correct: true
  - "10; a hub needs 10 as well"
  - "90; a hub needs 45"
  - "45; a hub needs 1"
explain: "Every pair of ten sites is 10 × 9 / 2 = 45. With one site as the hub, each of the other nine has one tunnel, to it, and traffic between spokes crosses the hub."
```

```quiz
id: wn-spoke
question: "A hub has two spokes, A and B. A's peer, the hub, has `AllowedIPs = 172.16.10.1/32`. A pings B's VPN address, `172.16.10.3`. What happens?"
options:
  - text: "The ping fails with `Required key not available`: no peer on A holds `172.16.10.3`"
    correct: true
  - "The hub forwards it to B"
  - "A sends it straight to B's endpoint"
  - "It works, as `172.16.10.3` is in A's own `/24`"
explain: "A spoke reaches everything through the hub, so the hub's allowed IPs on the spoke hold the whole VPN, `172.16.10.0/24`, and the other sites' LANs, not just the hub's own address."
```

```quiz
id: wn-endpoint
question: "Why does the hub's peer for the laptop have no `Endpoint`?"
options:
  - text: "The laptop's address and port change with the network it is on and the NAT in front of it; the hub learns them from its handshake"
    correct: true
  - "A peer with an endpoint can't roam"
  - "The laptop has no listening port"
  - "Endpoints are only for site-to-site tunnels"
explain: "WireGuard updates a peer's endpoint from every authenticated packet. The hub has nowhere to send first, and the laptop starts every conversation."
```

```quiz
id: wn-keepalive
question: "What does `PersistentKeepalive = 25` on the laptop, behind a NAT, do?"
options:
  - text: "Sends the hub a packet whenever 25 seconds pass with nothing sent, so the NAT keeps its mapping and the hub can still reach the laptop"
    correct: true
  - "Makes a new handshake every 25 seconds"
  - "Drops the tunnel after 25 seconds without traffic"
  - "Tells the NAT to keep UDP mappings for 25 seconds"
explain: "A NAT forgets a quiet UDP mapping, after 120 seconds on `lab2`. Without traffic from the laptop, packets from the hub would find no mapping and be dropped. The keepalive is the traffic."
```

```quiz
id: wn-save
question: "On a `wg-quick` interface, `sudo wg set wg0 peer KEY allowed-ips 172.16.10.3/32` added a peer. What happens to it at the next `wg-quick down wg0` and `up wg0`?"
options:
  - text: "It is gone, unless `wg-quick save wg0` wrote it into the file first"
    correct: true
  - "It stays, as `wg set` writes the file"
  - "It stays until the next reboot"
  - "`wg-quick up` refuses to start with a peer missing from the file"
explain: "`wg set` changes the running interface only. `wg-quick save` writes `wg showconf`'s peers back into `/etc/wireguard/wg0.conf`."
```

```quiz
id: wn-fwmark
question: "With `AllowedIPs = 0.0.0.0/0`, why don't WireGuard's own encrypted packets, to the hub's endpoint, go into `wg0`?"
options:
  - text: "`wg0` marks them with the firewall mark 51820, and the rule that sends everything to table 51820 skips packets with that mark"
    correct: true
  - "The kernel never routes a tunnel's packets into the tunnel"
  - "`wg-quick` adds a route for the endpoint's address through `eth0`"
  - "The `suppress_prefixlength 0` rule sends them to the main table"
explain: "`not fwmark 51820 table 51820` routes only unmarked packets into the tunnel. The marked ones fall through to the main table and its default route; `suppress_prefixlength 0` is what keeps the LAN's own routes."
```

```task
id: wn-join
title: Two LANs, one tunnel
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it: `gw2`, the second site's router, at `203.0.113.2`, with `pc2` behind it on `192.168.2.0/24`, and `lab1` at `203.0.113.1`. `gw2`'s WireGuard end is ready: `wg0` at `172.16.10.2/24`, listening on 51820, with the public key `l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=`, knowing `lab1` as `wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=` with the allowed IPs `172.16.10.1/32` and `192.168.1.0/24`, and routing `192.168.1.0/24` into `wg0`.

  Bring up `lab1`'s end with `wg-quick` from `/etc/wireguard/wg0.conf`, readable by root alone: private key `uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=`, address `172.16.10.1/24`, port 51820, and `gw2` as its peer, endpoint `203.0.113.2:51820`, with `gw2`'s VPN address and its LAN as allowed IPs, so that `pc1` reaches `pc2`'s web server.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && (umask 077 && printf "%s\n" iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k= > /run/vpn-gw2.key) && ip -n gw2 link add wg0 type wireguard && ip netns exec gw2 wg set wg0 listen-port 51820 private-key /run/vpn-gw2.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.1/32,192.168.1.0/24 && ip -n gw2 addr add 172.16.10.2/24 dev wg0 && ip -n gw2 link set wg0 up && ip -n gw2 route add 192.168.1.0/24 dev wg0'
hints:
  - '`AllowedIPs` takes a list: `172.16.10.2/32, 192.168.2.0/24`.'
  - '`printf ''%s\n'' LINE LINE ... | sudo tee /etc/wireguard/wg0.conf`, `sudo chmod 600` it, then `sudo wg-quick up wg0`.'
  - '`wg-quick` makes the route to `192.168.2.0/24` from the allowed IPs; `ip route` shows it.'
checks:
  - name: pc1 reaches pc2's web server, from its own address
    run: |
      lab run 'ip netns exec pc1 curl -s -m 15 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 192.168.1.10"
  - name: 192.168.2.0/24 is routed into wg0
    run: |
      lab run 'ip route show 192.168.2.0/24'
    expect: "192.168.2.0/24 dev wg0 scope link"
  - name: wg0 came from wg-quick and its file
    run: |
      lab run 'grep -c "^AllowedIPs.*192.168.2.0/24" /etc/wireguard/wg0.conf; stat -c "%a" /etc/wireguard/wg0.conf'
    expect: |
      1
      600
solution: |
  lab
  printf '%s\n' '[Interface]' 'PrivateKey = uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=' 'Address = 172.16.10.1/24' 'ListenPort = 51820' '' '[Peer]' 'PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=' 'AllowedIPs = 172.16.10.2/32, 192.168.2.0/24' 'Endpoint = 203.0.113.2:51820' | sudo tee /etc/wireguard/wg0.conf > /dev/null
  sudo chmod 600 /etc/wireguard/wg0.conf
  sudo wg-quick up wg0
```

```task
id: wn-hub
title: A road warrior on the hub
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it, and `lab1` the hub of a WireGuard network: its `wg0`, from `/etc/wireguard/wg0.conf` by `wg-quick`, at `172.16.10.1`, has the second site's router, `gw2`, at `172.16.10.2` as a spoke, with `pc2`'s LAN behind it. A laptop, the namespace `rw` on the bridge `wan0` at `203.0.113.3`, is ready to be a second spoke: its `wg0` is at `172.16.10.3`, with the public key `51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=`, and `lab1` as its peer, with the endpoint `203.0.113.1:51820` and everything in the VPN and both LANs as allowed IPs.

  Add the laptop to the hub as a peer with the allowed IPs `172.16.10.3/32` and no endpoint, so that it reaches `pc2` through the hub, and save the hub's peers into its file, so that the laptop is still there at the next `wg-quick up`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && (umask 077 && printf "%s\n" iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k= > /run/vpn-gw2.key && printf "%s\n" 6HdfefWGUN1iulXytaIDgzE4e9P/mU9zew0CGzPtcXQ= > /run/vpn-rw.key) && ip -n gw2 link add wg0 type wireguard && ip netns exec gw2 wg set wg0 listen-port 51820 private-key /run/vpn-gw2.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.0/24,192.168.1.0/24 && ip -n gw2 addr add 172.16.10.2/24 dev wg0 && ip -n gw2 link set wg0 up && ip -n gw2 route add 192.168.1.0/24 dev wg0'
  lab run '(umask 077 && printf "%s\n" "[Interface]" "PrivateKey = uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=" "Address = 172.16.10.1/24" "ListenPort = 51820" "" "[Peer]" "PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=" "AllowedIPs = 172.16.10.2/32, 192.168.2.0/24" "Endpoint = 203.0.113.2:51820" > /etc/wireguard/wg0.conf) && wg-quick up wg0 2>/dev/null'
  lab run 'ip netns add rw && ip link add rw type veth peer name eth0 netns rw && ip link set rw master wan0 up && ip -n rw link set lo up && ip -n rw link set eth0 up && ip -n rw addr add 203.0.113.3/24 dev eth0 && ip -n rw link add wg0 type wireguard && ip netns exec rw wg set wg0 private-key /run/vpn-rw.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.0/24,192.168.1.0/24,192.168.2.0/24 endpoint 203.0.113.1:51820 persistent-keepalive 25 && ip -n rw addr add 172.16.10.3/24 dev wg0 && ip -n rw link set wg0 up && ip -n rw route add 192.168.1.0/24 dev wg0 && ip -n rw route add 192.168.2.0/24 dev wg0'
hints:
  - '`sudo wg set wg0 peer KEY allowed-ips PREFIX` adds a peer to the running interface.'
  - '`gw2` already accepts the whole VPN from the hub, so the hub is the only end that needs the laptop.'
  - '`sudo wg-quick save wg0` writes the running peers into `/etc/wireguard/wg0.conf`.'
checks:
  - name: the laptop reaches pc2 through the hub, from its VPN address
    run: |
      lab run 'ip netns exec rw curl -s -m 15 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 172.16.10.3"
  - name: the hub learned the laptop's endpoint from its handshake
    run: |
      lab run 'wg show wg0 endpoints | grep "^51iuB6" | awk "{print \$2}" | cut -d: -f1'
    expect: "203.0.113.3"
  - name: the laptop is in the hub's file, with 172.16.10.3/32
    run: |
      lab run 'grep -A1 "^PublicKey = 51iuB6" /etc/wireguard/wg0.conf | grep -c "^AllowedIPs = 172.16.10.3/32"'
    expect: "1"
solution: |
  lab
  sudo wg set wg0 peer 51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM= allowed-ips 172.16.10.3/32
  sudo wg-quick save wg0
```

```task
id: wn-full
title: Everything through the hub
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it, and `lab1` the hub of a WireGuard network, at `172.16.10.1`, with two spokes: `gw2`, the second site's router, at `172.16.10.2` with `pc2`'s LAN behind it, and a laptop, `51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=`, at `172.16.10.3`. The laptop is the namespace `rw` on the bridge `wan0`, at `203.0.113.3`, with no WireGuard interface yet.

  Bring up the laptop's `wg0` with `wg-quick`, run in its namespace, from a file of your own named `wg0.conf`: private key `6HdfefWGUN1iulXytaIDgzE4e9P/mU9zew0CGzPtcXQ=`, address `172.16.10.3/24`, and the hub, `wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=` at `203.0.113.1:51820`, as its only peer, with everything as allowed IPs and a keepalive every 25 seconds. Every address the laptop sends to, but its own network's, should go through the tunnel.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && (umask 077 && printf "%s\n" iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k= > /run/vpn-gw2.key) && ip -n gw2 link add wg0 type wireguard && ip netns exec gw2 wg set wg0 listen-port 51820 private-key /run/vpn-gw2.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.0/24,192.168.1.0/24 && ip -n gw2 addr add 172.16.10.2/24 dev wg0 && ip -n gw2 link set wg0 up && ip -n gw2 route add 192.168.1.0/24 dev wg0'
  lab run '(umask 077 && printf "%s\n" "[Interface]" "PrivateKey = uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=" "Address = 172.16.10.1/24" "ListenPort = 51820" "" "[Peer]" "PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=" "AllowedIPs = 172.16.10.2/32, 192.168.2.0/24" "Endpoint = 203.0.113.2:51820" "" "[Peer]" "PublicKey = 51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=" "AllowedIPs = 172.16.10.3/32" > /etc/wireguard/wg0.conf) && wg-quick up wg0 2>/dev/null'
  lab run 'ip netns add rw && ip link add rw type veth peer name eth0 netns rw && ip link set rw master wan0 up && ip -n rw link set lo up && ip -n rw link set eth0 up && ip -n rw addr add 203.0.113.3/24 dev eth0'
hints:
  - '`AllowedIPs = 0.0.0.0/0` is everything; `PersistentKeepalive = 25` the keepalive.'
  - 'Write the file with `(umask 077; printf ''%s\n'' LINE LINE ... > wg0.conf)`, then `sudo ip netns exec rw wg-quick up ./wg0.conf`.'
  - '`sudo ip netns exec rw ip rule` shows the rules `wg-quick` made.'
checks:
  - name: the laptop reaches pc2 through the hub, from its VPN address
    run: |
      lab run 'ip netns exec rw curl -s -m 15 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 172.16.10.3"
  - name: an address on no route of the laptop's goes into wg0
    run: |
      lab run 'ip netns exec rw ip route get 198.51.100.7 | grep -o "dev wg0 table 51820"'
    expect: "dev wg0 table 51820"
  - name: the hub's endpoint goes out eth0, with the mark
    run: |
      lab run 'ip netns exec rw wg show wg0 fwmark; ip netns exec rw ip route get 203.0.113.1 mark 51820 | grep -o "dev eth0"'
    expect: |
      0xca6c
      dev eth0
solution: |
  lab
  (umask 077; printf '%s\n' '[Interface]' 'PrivateKey = 6HdfefWGUN1iulXytaIDgzE4e9P/mU9zew0CGzPtcXQ=' 'Address = 172.16.10.3/24' '' '[Peer]' 'PublicKey = wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=' 'AllowedIPs = 0.0.0.0/0' 'Endpoint = 203.0.113.1:51820' 'PersistentKeepalive = 25' > wg0.conf)
  sudo ip netns exec rw wg-quick up ./wg0.conf
```
