---
id: wireguard
title: "WireGuard"
summary: "A tunnel that encrypts: WireGuard, in the kernel, between two machines that know each other only by a public key. Key pairs made with `wg genkey` and `wg pubkey`; an interface made by hand with `ip link add type wireguard` and `wg set`, and read with `wg show`, before and after its first handshake; cryptokey routing, the allowed IPs that decide which peer a packet goes to and which packets a peer may send, and the errors when they don't fit; the handshake and the encrypted packets in a capture, and the 60 bytes they cost; and the same tunnel from a file in `/etc/wireguard`, brought up by `wg-quick` and at every boot by `wg-quick@wg0`."
minutes: 50
objectives:
  - Say what WireGuard adds to the tunnels before it, and what a peer's public key stands for
  - Make a key pair with `wg genkey` and `wg pubkey`, and keep the private key private
  - Join two machines with a WireGuard interface made by hand, and read `wg show` before and after the handshake
  - Explain cryptokey routing, and recognise a packet that no peer's allowed IPs fit
  - Bring up the same tunnel from `/etc/wireguard/wg0.conf` with `wg-quick`, and at boot with `wg-quick@wg0`
sources:
  - title: "wg(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/wg.8.html
  - title: "wg-quick(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/wg-quick.8.html
  - title: "WireGuard: Conceptual Overview and Quick Start"
    url: https://www.wireguard.com/quickstart/
  - title: "WireGuard: Next Generation Kernel Network Tunnel (the whitepaper)"
    url: https://www.wireguard.com/papers/wireguard.pdf
resources:
  - title: "WireGuard: Protocol & Cryptography"
    url: https://www.wireguard.com/protocol/
    kind: spec
    note: "The handshake's messages field by field, the timers that start a new one, and the fixed set of primitives: Curve25519, ChaCha20-Poly1305, BLAKE2s."
  - title: "Arch Wiki: WireGuard"
    url: https://wiki.archlinux.org/title/WireGuard
    kind: guide
    note: "Point-to-point, site-to-site and road-warrior configurations, with `wg-quick`, systemd-networkd and NetworkManager, and a long section on troubleshooting."
  - title: "WireGuard: Routing & Network Namespace Integration"
    url: https://www.wireguard.com/netns/
    kind: guide
    note: "How `wg-quick` routes everything through a tunnel with a firewall mark and a routing table of its own, and how an interface made in one network namespace sends from another."
---

## A tunnel that encrypts

The tunnels so far encrypt nothing and check no one: anyone on the network between reads what they carry, and anyone who can send a packet from one end's address can put packets into the other's networks. **WireGuard** is a tunnel that does both. Every packet it carries is encrypted, and carries proof that it came from the other end and was not changed on the way. It runs in the Linux kernel since 5.6, over UDP, and its design is small on purpose: one set of cryptographic primitives, Curve25519 for keys, ChaCha20-Poly1305 for the packets and BLAKE2s for hashing, with no choices to negotiate and so none to get wrong.

Each end, a **peer**, has a key pair. Its **public key** is its name: a peer is configured with the public keys of the peers it talks to, and accepts packets only from the holders of the matching private keys. There are no certificates and no accounts. The tools are `wg`, which sets an interface's keys and peers and shows them, and `wg-quick`, which brings an interface up from a file. Both are in the package `wireguard-tools`.

`vpn-lab` gives each machine its LAN and its guard routes, as in *IP tunnels*. Run it on both machines:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab
```

This lesson joins the machines themselves, `lab1` at `172.16.10.1` and `lab2` at `172.16.10.2`, inside the tunnel; *WireGuard networks* joins their LANs.

## Keys

**`wg genkey`** makes a private key: 32 random bytes, printed in base64. **`wg pubkey`** reads a private key on its input and prints the public key that goes with it:

```console runnable node=1
$ wg genkey
4KfGMUG8b9LwK40ECeTBUykrla3uF22cgm56fYuwjnU=

$ (umask 077; wg genkey > private.key)

$ wg pubkey < private.key
82bzRTiJ3hNsS5QiB5OWBf4pUVgobYFXx/fMZZau+Fg=

$ ls -l private.key
-rw------- 1 learner learner 45 Nov  1 11:48 private.key
```

Each run of `wg genkey` makes a different key. Anyone with a private key is that peer, so it is made where it is used and never leaves the machine: **`umask 077`** makes a shell create files that only their owner can read, `-rw-------`, and the parentheses run it and `wg genkey` in a shell of their own, so that the umask lasts for that one file. The public key is safe to give to anyone, and the other end needs it. The file is 45 bytes, 44 of base64 and a newline.

The two machines have to name each other's public keys, and so do this lesson's commands, so from here on each machine uses a key printed here. A key that has been printed anywhere, as these have, is no secret: never use one for a real tunnel. Write each machine's private key to a file, and print its public key:

```console runnable node=1
$ (umask 077; echo 'uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=' > lab1.key)

$ wg pubkey < lab1.key
wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=
```

```console runnable node=2
$ (umask 077; echo 'iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k=' > lab2.key)

$ wg pubkey < lab2.key
l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=
```

## An interface by hand

A WireGuard interface is made like the other tunnels, with `ip link add`, and given its keys and peers with **`wg set`**:

```console runnable node=1
$ sudo ip link add wg0 type wireguard

$ sudo wg set wg0 listen-port 51820 private-key ./lab1.key peer l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM= allowed-ips 172.16.10.2/32 endpoint 10.200.2.2:51820

$ sudo ip addr add 172.16.10.1/24 dev wg0

$ sudo ip link set wg0 up
```

**`listen-port 51820`** is the UDP port this end receives on, WireGuard's usual one. **`private-key ./lab1.key`** reads the key from a file, never from the command line, where every user of the machine could read it in the list of processes. **`peer`** starts a peer, named by its public key, and its settings follow it: **`allowed-ips`**, the addresses inside the tunnel that belong to this peer, and **`endpoint`**, its address and port outside, where to send to. **`sudo wg`**, which is `wg show` for every interface, prints it:

```console runnable node=1
$ sudo wg
interface: wg0
  public key: wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=
  private key: (hidden)
  listening port: 51820

peer: l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=
  endpoint: 10.200.2.2:51820
  allowed ips: 172.16.10.2/32

$ ip -d link show wg0
20: wg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000
    link/none  promiscuity 0 allmulti 0 minmtu 0 maxmtu 2147483552
    wireguard addrgenmode none numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 65536 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
```

`wg` never prints a private key: `(hidden)`. The interface is `POINTOPOINT,NOARP`, with `link/none`: it carries IP packets, no frames and no link addresses, as IP-in-IP does. Its MTU is 1420, for the reason under *On the wire*. Nothing has gone to `lab2` yet: WireGuard sends nothing until it has a packet to carry. `lab2`'s end is the mirror image:

```console runnable node=2
$ sudo ip link add wg0 type wireguard

$ sudo wg set wg0 listen-port 51820 private-key ./lab2.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.1/32 endpoint 10.200.1.2:51820

$ sudo ip addr add 172.16.10.2/24 dev wg0

$ sudo ip link set wg0 up
```

Capture the first packets between the two ends while `lab1` pings `lab2` through the tunnel, to a file for later:

```console runnable node=1
$ (sudo timeout 4 tcpdump -n -i host0 -w wg.pcap udp port 51820 < /dev/null > /dev/null 2>&1 &); sleep 1; ping -c 2 172.16.10.2; sleep 2
PING 172.16.10.2 (172.16.10.2) 56(84) bytes of data.
64 bytes from 172.16.10.2: icmp_seq=1 ttl=64 time=0.909 ms
64 bytes from 172.16.10.2: icmp_seq=2 ttl=64 time=0.703 ms

--- 172.16.10.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1065ms
rtt min/avg/max/mdev = 0.703/0.806/0.909/0.103 ms

$ sudo wg
interface: wg0
  public key: wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=
  private key: (hidden)
  listening port: 51820

peer: l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=
  endpoint: 10.200.2.2:51820
  allowed ips: 172.16.10.2/32
  latest handshake: 4 seconds ago
  transfer: 348 B received, 404 B sent
```

Before the first ping went, the two ends made a **handshake**, two messages that prove each holds its private key and agree on fresh keys for the packets. **`latest handshake`** says when, and **`transfer`** counts the bytes received from and sent to the peer, handshake included. WireGuard makes a new handshake every two minutes while packets flow, so that keys never live long, and none when nothing does.

## Cryptokey routing

A peer's allowed IPs work in both directions, and are what WireGuard calls **cryptokey routing**. Going out, a packet into `wg0` goes to the peer whose allowed IPs hold its destination, as a routing table picks a route: `172.16.10.2` is `lab2`'s, so it goes encrypted with `lab2`'s keys to `lab2`'s endpoint. Coming in, a packet that decrypts with a peer's keys is accepted only if its source is in that peer's allowed IPs. A peer can send only from the addresses it was given, so an address inside the tunnel is as good as the key behind it.

Give `lab2` the wrong allowed IPs on `lab1`, as a typo would:

```console runnable node=1
$ sudo wg set wg0 peer l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM= allowed-ips 172.16.10.20/32

$ ping -c 1 -W 1 172.16.10.2
PING 172.16.10.2 (172.16.10.2) 56(84) bytes of data.
From 172.16.10.1 icmp_seq=1 Destination Host Unreachable
ping: sendmsg: Required key not available

--- 172.16.10.2 ping statistics ---
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

`wg set` on an existing peer changes what it names and keeps the rest. The route `172.16.10.0/24 dev wg0`, from the address, sends the ping into `wg0`, and no peer's allowed IPs hold `172.16.10.2`: **`Required key not available`** is the error `wg0` gives a packet it has no peer for, and it answers the sender with an ICMP `Destination Host Unreachable` from `lab1`'s own address, as a router with no route would. Put it back:

```console runnable node=1
$ sudo wg set wg0 peer l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM= allowed-ips 172.16.10.2/32
```

The other direction: give `lab2` a second address in the tunnel, and ping `lab1` from it:

```console runnable node=2
$ sudo ip addr add 172.16.10.22/24 dev wg0

$ ping -c 2 -W 1 -I 172.16.10.22 172.16.10.1
PING 172.16.10.1 (172.16.10.1) from 172.16.10.22 : 56(84) bytes of data.

--- 172.16.10.1 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1064ms

$ sudo ip addr del 172.16.10.22/24 dev wg0
```

**`-I 172.16.10.22`** sends from that address. The packets reached `lab1`, decrypted with `lab2`'s keys, and `lab1` threw them away: `172.16.10.22` is not in `lab2`'s allowed IPs there. Nothing on either machine says why; `wg` counts the bytes, and that is all.

## On the wire

`wg.pcap` has the handshake and the pings. **`tshark`** knows WireGuard's messages:

```console runnable node=1
$ tshark -r wg.pcap
    1   0.000000   10.200.1.2 → 10.200.2.2   WireGuard 190 Handshake Initiation, sender=0x687DD0B9
    2   0.000398   10.200.2.2 → 10.200.1.2   WireGuard 134 Handshake Response, sender=0x1AFF6FFE, receiver=0x687DD0B9
    3   0.000541   10.200.1.2 → 10.200.2.2   WireGuard 170 Transport Data, receiver=0x1AFF6FFE, counter=0, datalen=96
    4   0.000653   10.200.2.2 → 10.200.1.2   WireGuard 170 Transport Data, receiver=0x687DD0B9, counter=0, datalen=96
    5   1.065091   10.200.1.2 → 10.200.2.2   WireGuard 170 Transport Data, receiver=0x1AFF6FFE, counter=1, datalen=96
    6   1.065449   10.200.2.2 → 10.200.1.2   WireGuard 170 Transport Data, receiver=0x687DD0B9, counter=1, datalen=96
```

`lab1` sent the **Handshake Initiation**, `lab2` the **Handshake Response**, and from then on each ping and each reply is a **Transport Data** message. `sender` and `receiver` are numbers each end picked for this session, `counter` numbers the packets, so that a packet sent twice is recognised and thrown away, and `datalen` is the encrypted packet's length. Nothing of the ping shows: no addresses inside, no ICMP. That is all anyone on the network between sees.

The costs, for an outer IPv4 packet: 20 bytes of IP header, 8 of UDP, 16 of WireGuard's header and 16 of the tag that proves the packet unchanged, 60 in all. Inner packets are padded to a multiple of 16 bytes, so the ping's 84 became 96. `wg0`'s MTU of 1420 leaves room for an outer IPv6 header, 20 bytes bigger, so that the same interface works over either.

## wg-quick

`wg set` and `ip` make an interface that lasts until the next boot. **`wg-quick`** brings one up from a file, **`/etc/wireguard/wg0.conf`** for `wg0`, with its addresses and routes. The file has the interface's settings in `[Interface]` and one `[Peer]` section for each peer, with the same names as `wg set`'s settings, plus `Address`:

```console runnable node=1
$ sudo ip link del wg0

$ printf '%s\n' '[Interface]' 'PrivateKey = uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=' 'Address = 172.16.10.1/24' 'ListenPort = 51820' '' '[Peer]' 'PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=' 'AllowedIPs = 172.16.10.2/32' 'Endpoint = 10.200.2.2:51820' | sudo tee /etc/wireguard/wg0.conf > /dev/null

$ sudo chmod 600 /etc/wireguard/wg0.conf

$ sudo wg-quick up wg0
[#] ip link add dev wg0 type wireguard
[#] wg setconf wg0 /dev/fd/63
[#] ip -4 address add 172.16.10.1/24 dev wg0
[#] ip link set mtu 1420 up dev wg0
```

The file holds the private key, so only root may read it. `wg-quick` prints each command it runs, `[#]`: it makes the interface, gives `wg setconf` the file without the lines `wg` doesn't know, `Address` among them, adds the address, and sets the MTU and brings it up. It would also add a route for every allowed IP outside the address's own network, which *WireGuard networks* uses. **`wg showconf wg0`** prints a running interface's settings in the same format, which is how one made by hand becomes a file:

```console runnable node=1
$ sudo wg showconf wg0
[Interface]
ListenPort = 51820
PrivateKey = uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=

[Peer]
PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=
AllowedIPs = 172.16.10.2/32
Endpoint = 10.200.2.2:51820

$ ping -c 1 172.16.10.2
PING 172.16.10.2 (172.16.10.2) 56(84) bytes of data.
64 bytes from 172.16.10.2: icmp_seq=1 ttl=64 time=0.898 ms

--- 172.16.10.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.898/0.898/0.898/0.000 ms
```

The new `wg0` has new session keys, and `lab2` took its handshake without being told: a peer is its public key, wherever and whenever it turns up. **`wg-quick down wg0`** takes it away again. At boot, the unit **`wg-quick@wg0`** runs `wg-quick up wg0`; enabling it with `--now` starts it too, so take the interface down first:

```console runnable node=1
$ sudo wg-quick down wg0
[#] ip link delete dev wg0

$ sudo systemctl enable --now wg-quick@wg0
Created symlink '/etc/systemd/system/multi-user.target.wants/wg-quick@wg0.service' → '/usr/lib/systemd/system/wg-quick@.service'.

$ systemctl is-active wg-quick@wg0
active

$ sudo wg show wg0 endpoints
l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=	10.200.2.2:51820
```

**`wg show wg0 endpoints`** prints one field for every peer, here its endpoint, as a script wants it; `latest-handshakes`, `allowed-ips` and `transfer` work the same way. `wg0` comes back at every boot now.

```mistakes
- **A private key on the command line, or readable by all.** `wg set` takes it from a file, and `/etc/wireguard`'s files are root's alone; a private key that leaks is the peer.
- **The peer's private key, or your own public key.** Each end names the other's public key. `wg pubkey` prints the one to give away.
- **Allowed IPs that don't hold the addresses.** Outgoing packets with no peer for them fail with `Required key not available`; incoming ones from a source outside the peer's allowed IPs vanish without a word.
- **The same allowed IPs on two peers.** A prefix belongs to one peer: setting it on a second takes it from the first.
- **Waiting for WireGuard to say something.** It answers nothing it can't decrypt and logs nothing by default: a tunnel with a wrong key looks like a tunnel to nowhere. `latest handshake` missing from `wg show` is the sign.
- **Closing the UDP port.** The listening end needs its port, 51820 here, open in its firewall.
- **Enabling `wg-quick@wg0` with the interface already up.** `wg-quick up` refuses an interface that exists; take it down first.
```

```quiz
id: wg-what
question: "What does WireGuard do that GRE and VXLAN don't?"
options:
  - text: "It encrypts every packet it carries, and accepts only packets proven to come from a peer it knows"
    correct: true
  - "It carries Ethernet frames between bridges"
  - "It runs over UDP"
  - "It needs no configuration on the other end"
explain: "GRE and VXLAN encrypt nothing and check no one. WireGuard encrypts and authenticates each packet with keys from its handshake; VXLAN runs over UDP too, and carries frames, which WireGuard doesn't."
```

```quiz
id: wg-keys
question: "`lab1` and `lab2` each ran `wg genkey`. What goes in `lab1`'s configuration for its peer `lab2`?"
options:
  - text: "`lab2`'s public key, which `wg pubkey` printed on `lab2`"
    correct: true
  - "`lab2`'s private key"
  - "`lab1`'s public key"
  - "A key both machines share"
explain: "A peer is named by its public key. Each private key stays on its machine; `lab1` uses its own private key and `lab2`'s public key, and `lab2` the other way round."
```

```quiz
id: wg-cli-key
question: "Why does `wg set` take `private-key` as a file, not as the key itself?"
options:
  - text: "A command's arguments are visible to every user of the machine in the list of processes"
    correct: true
  - "The key is too long for a command line"
  - "`wg` encrypts the file before reading it"
  - "The file is what `wg-quick` reads at boot"
explain: "`ps` shows every process's arguments to everyone. A file only root can read keeps the key between root and the kernel."
```

```quiz
id: wg-out
question: "`wg0` has two peers, A with allowed IPs `172.16.10.2/32` and B with `192.168.2.0/24`. A packet for `192.168.2.10` goes into `wg0`. What happens?"
options:
  - text: "It is encrypted for B and sent to B's endpoint"
    correct: true
  - "It is sent to both peers, and the right one answers"
  - "It is sent to A, the first peer"
  - "It fails with `Required key not available`"
explain: "Going out, allowed IPs work as a routing table inside `wg0`: the peer whose prefixes hold the destination gets the packet. `Required key not available` is for a destination no peer holds."
```

```quiz
id: wg-in
question: "`lab2`'s allowed IPs on `lab1` are `172.16.10.2/32`. `lab2` sends `lab1` a packet from `172.16.10.22` through the tunnel. What does `lab1` do?"
options:
  - text: "It decrypts it, finds the source outside `lab2`'s allowed IPs, and drops it without a word"
    correct: true
  - "It accepts it, as it decrypted with `lab2`'s keys"
  - "It answers with an ICMP *administratively prohibited*"
  - "It drops it before decrypting, as the outer source is wrong"
explain: "Coming in, allowed IPs say which sources a peer may use. The packet is `lab2`'s, but its inner source is not one `lab2` was given, so it is thrown away, and nothing is logged."
```

```quiz
id: wg-handshake
question: "`wg show` on a freshly made interface lists its peer with no `latest handshake` line. What does that mean?"
options:
  - text: "No handshake with that peer has happened yet: nothing has needed to go through the tunnel, or the peer never answered"
    correct: true
  - "The peer's public key is wrong"
  - "The interface is down"
  - "The handshake happened more than two minutes ago"
explain: "WireGuard makes a handshake when it first has a packet for a peer. A line that never appears after traffic means the other end never answered: a wrong key, a wrong endpoint or a closed port."
```

```quiz
id: wg-mtu
question: "Why is a WireGuard interface's MTU 1420 on a 1500-byte link?"
options:
  - text: "WireGuard's outer headers take 60 bytes over IPv4 and 80 over IPv6, and 1420 fits under either"
    correct: true
  - "WireGuard pads every packet to 1420 bytes"
  - "ChaCha20 works on blocks of 1420 bytes"
  - "The kernel keeps 80 bytes for the handshake"
explain: "Outer IP, UDP's 8 bytes, WireGuard's 16-byte header and its 16-byte tag. Over IPv4 that is 60, and 1440 would fit; 1420 leaves room for IPv6's 40-byte header."
```

```quiz
id: wg-quick-file
question: "What does `wg-quick up wg0` read, and what does it add that `wg set` can't?"
options:
  - text: "`/etc/wireguard/wg0.conf`; it adds the interface's address, its MTU and routes for the allowed IPs, which are `ip`'s job, not `wg`'s"
    correct: true
  - "`/etc/wireguard/wg0.key`; it adds the private key"
  - "`/etc/wireguard/wg0.conf`; it adds encryption, which `wg set` leaves off"
  - "The systemd unit `wg-quick@wg0`; it adds a handshake at boot"
explain: "`wg` sets keys, peers and ports. `wg-quick` makes the interface, hands `wg setconf` the file's WireGuard lines, and runs `ip` for `Address`, the MTU and the routes."
```

```task
id: wg-hand
title: A WireGuard tunnel to the second site
goal: |
  This task runs on `lab1` alone, with the second site in it: `vpn-lab far` has made `gw2`, the second site's router, at `203.0.113.2`, with `lab1` at `203.0.113.1`. `gw2` has a WireGuard interface, `wg0`, at `172.16.10.2/24`, listening on port 51820, with the public key `l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=`. It knows `lab1` as the public key `wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=`, with the allowed IPs `172.16.10.1/32`, and `lab1`'s private key is in `/etc/wireguard/lab1.key`.

  Make `lab1`'s end by hand: an interface `wg0` that listens on port 51820 with that private key, at `172.16.10.1/24`, with `gw2` as its peer, allowed IPs `172.16.10.2/32` and endpoint `203.0.113.2:51820`, so that `lab1` pings `172.16.10.2` through it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && (umask 077 && printf "%s\n" uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY= > /etc/wireguard/lab1.key && printf "%s\n" iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k= > /run/vpn-gw2.key) && ip -n gw2 link add wg0 type wireguard && ip netns exec gw2 wg set wg0 listen-port 51820 private-key /run/vpn-gw2.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.1/32 && ip -n gw2 addr add 172.16.10.2/24 dev wg0 && ip -n gw2 link set wg0 up'
hints:
  - '`sudo ip link add wg0 type wireguard`, then `sudo wg set wg0 listen-port PORT private-key FILE peer KEY allowed-ips PREFIX endpoint ADDRESS:PORT`.'
  - 'The address and the link: `sudo ip addr add 172.16.10.1/24 dev wg0` and `sudo ip link set wg0 up`.'
  - '`sudo wg` shows a `latest handshake` once a packet has gone through.'
checks:
  - name: lab1 pings gw2 through the tunnel
    run: |
      lab run 'ping -c 1 -W 2 172.16.10.2 >/dev/null && ip route get 172.16.10.2 | grep -o "dev wg0"'
    expect: "dev wg0"
  - name: wg0 has made a handshake with gw2
    run: |
      lab run 'wg show wg0 latest-handshakes | awk "{print (\$2 > 0)}"'
    expect: "1"
  - name: gw2's endpoint is 203.0.113.2:51820, and wg0 listens on 51820
    run: |
      lab run 'wg show wg0 endpoints | awk "{print \$2}"; wg show wg0 listen-port'
    expect: |
      203.0.113.2:51820
      51820
solution: |
  lab
  sudo ip link add wg0 type wireguard
  sudo wg set wg0 listen-port 51820 private-key /etc/wireguard/lab1.key peer l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM= allowed-ips 172.16.10.2/32 endpoint 203.0.113.2:51820
  sudo ip addr add 172.16.10.1/24 dev wg0
  sudo ip link set wg0 up
```

```task
id: wg-allowed
title: A peer with the wrong addresses
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it, and a WireGuard tunnel between `lab1`'s `wg0`, at `172.16.10.1`, and `gw2`'s, at `172.16.10.2`. `ping 172.16.10.2` on `lab1` fails with `Required key not available`: someone gave `gw2`'s peer on `lab1` the wrong allowed IPs.

  Give `gw2`'s peer, `l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=`, the allowed IPs `172.16.10.2/32` on `lab1`, without making the interface again.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && (umask 077 && printf "%s\n" uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY= > /etc/wireguard/lab1.key && printf "%s\n" iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k= > /run/vpn-gw2.key) && ip -n gw2 link add wg0 type wireguard && ip netns exec gw2 wg set wg0 listen-port 51820 private-key /run/vpn-gw2.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.1/32 && ip -n gw2 addr add 172.16.10.2/24 dev wg0 && ip -n gw2 link set wg0 up && ip link add wg0 type wireguard && wg set wg0 listen-port 51820 private-key /etc/wireguard/lab1.key peer l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM= allowed-ips 172.16.10.20/32 endpoint 203.0.113.2:51820 && ip addr add 172.16.10.1/24 dev wg0 && ip link set wg0 up'
hints:
  - '`sudo wg show wg0 allowed-ips` prints each peer with its allowed IPs.'
  - '`sudo wg set wg0 peer KEY allowed-ips PREFIX` replaces a peer''s allowed IPs and keeps the rest of it.'
checks:
  - name: lab1 pings gw2 through the tunnel
    run: |
      lab run 'ping -c 1 -W 2 172.16.10.2 >/dev/null && echo reached'
    expect: "reached"
  - name: gw2's allowed IPs are 172.16.10.2/32
    run: |
      lab run 'wg show wg0 allowed-ips | awk "{print \$2}"'
    expect: "172.16.10.2/32"
  - name: wg0 is the interface the setup made, with its endpoint
    run: |
      lab run 'wg show wg0 endpoints | awk "{print \$2}"'
    expect: "203.0.113.2:51820"
solution: |
  lab
  sudo wg set wg0 peer l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM= allowed-ips 172.16.10.2/32
```

```task
id: wg-boot
title: A WireGuard tunnel that comes back
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it, and `gw2`'s end of a WireGuard tunnel ready: `wg0` at `172.16.10.2/24`, listening on port 51820 at `203.0.113.2`, with the public key `l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=`, and knowing `lab1` as `wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=` with the allowed IPs `172.16.10.1/32`. `lab1`'s private key is `uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=`.

  Write `/etc/wireguard/wg0.conf` on `lab1`, readable by root alone, for an interface at `172.16.10.1/24` that listens on 51820, with `gw2` as its peer, allowed IPs `172.16.10.2/32` and endpoint `203.0.113.2:51820`, and make `wg-quick@wg0` bring it up at every boot. The checks reboot `lab1`, make the second site again, and ping `gw2` through the tunnel.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && (umask 077 && printf "%s\n" iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k= > /run/vpn-gw2.key) && ip -n gw2 link add wg0 type wireguard && ip netns exec gw2 wg set wg0 listen-port 51820 private-key /run/vpn-gw2.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.1/32 && ip -n gw2 addr add 172.16.10.2/24 dev wg0 && ip -n gw2 link set wg0 up'
hints:
  - '`[Interface]` takes `PrivateKey`, `Address` and `ListenPort`; `[Peer]` takes `PublicKey`, `AllowedIPs` and `Endpoint`.'
  - '`printf ''%s\n'' LINE LINE ... | sudo tee /etc/wireguard/wg0.conf` writes it; `sudo chmod 600` it.'
  - '`sudo systemctl enable --now wg-quick@wg0` brings it up now and at every boot.'
checks:
  - name: after a reboot, lab1 pings gw2 through wg0
    timeout: 180
    run: |
      lab run 'systemctl reboot' >/dev/null 2>&1; lab run '/usr/local/lib/lab/vpn-lab far >/dev/null 2>&1; (umask 077 && printf "%s\n" iGKKDGffxzN111NTp4g6xjbU61mDz2BsGKlrS8ang0k= > /run/vpn-gw2.key) && ip -n gw2 link add wg0 type wireguard && ip netns exec gw2 wg set wg0 listen-port 51820 private-key /run/vpn-gw2.key peer wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU= allowed-ips 172.16.10.1/32 && ip -n gw2 addr add 172.16.10.2/24 dev wg0 && ip -n gw2 link set wg0 up; ping -c 1 -W 2 172.16.10.2 >/dev/null && ip route get 172.16.10.2 | grep -o "dev wg0"'
    expect: "dev wg0"
  - name: wg-quick@wg0 is enabled and active
    run: |
      lab run 'systemctl is-enabled wg-quick@wg0; systemctl is-active wg-quick@wg0'
    expect: |
      enabled
      active
  - name: wg0.conf is root's alone
    run: |
      lab run 'stat -c "%a %U" /etc/wireguard/wg0.conf'
    expect: "600 root"
solution: |
  lab
  printf '%s\n' '[Interface]' 'PrivateKey = uIJusubwa7TRYvzDi4ld9YxabKL4rYzs76Usebs+CVY=' 'Address = 172.16.10.1/24' 'ListenPort = 51820' '' '[Peer]' 'PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=' 'AllowedIPs = 172.16.10.2/32' 'Endpoint = 203.0.113.2:51820' | sudo tee /etc/wireguard/wg0.conf > /dev/null
  sudo chmod 600 /etc/wireguard/wg0.conf
  sudo systemctl enable --now wg-quick@wg0
```
