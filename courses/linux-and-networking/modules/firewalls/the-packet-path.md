---
id: the-packet-path
title: "The packet path"
summary: "Netfilter, the kernel's packet filter, and the five hooks a packet meets on its way through a machine: `prerouting`, `input`, `forward`, `output` and `postrouting`, counted with nftables on a LAN and a DMZ; base chains, their types and priorities, why one chain's `accept` does not end the next one's say, `nat` chains that see only a connection's first packet, mangling a TTL on the way through, the `ingress` hook of a single device, and a ruleset of its own in each network namespace."
minutes: 45
objectives:
  - Name netfilter's five hooks, and say which ones a packet for the machine, a packet it routes and a packet it sends pass through
  - Count packets at each hook with base chains in an `inet` table
  - Say how a chain's type and priority decide where and when it runs, and why an `accept` in one base chain does not stop the next
  - Say where filtering, NAT and mangling happen, and why a `nat` chain sees only a connection's first packet
  - Say why each network namespace has a ruleset of its own
sources:
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
  - title: "nftables wiki: Netfilter hooks"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks
  - title: "nftables wiki: Configuring chains"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Configuring_chains
resources:
  - title: "nftables wiki: Quick reference, nftables in 10 minutes"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Quick_reference-nftables_in_10_minutes
    kind: reference
    note: "Every statement and expression on one page, with the families, hooks and priorities this lesson uses."
  - title: "The netfilter.org project"
    url: https://www.netfilter.org/
    kind: docs
    note: "The project behind netfilter, nftables, iptables and conntrack, with its documentation and news."
  - title: "nftables wiki: Netfilter hooks, the packet flow diagram"
    url: https://wiki.nftables.org/wiki-nftables/index.php/File:Nf-hooks.png
    kind: reference
    note: "The full diagram of every family's hooks, the bridge and netdev ones among them."
---

## A machine between two networks

A firewall decides which packets a machine lets in, lets through and sends. On Linux the deciding is done by **netfilter**, a part of the kernel that calls the rules you load at fixed points on a packet's way, its **hooks**. You load the rules with **nftables**, the `nft` command, or with older front ends that this module comes to later.

These lessons need netfilter and nftables in the kernel. The lab machine runs on its node's kernel, which has them, and each lesson's tasks check before they start. Start the lab machine, and make this module's networks with `fw-lab`:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/fw-lab
```

`fw-lab` made two networks, each a bridge with the lab machine on it, `lab1`:

```console runnable
$ ip -br addr show lan0
lan0             UP             192.168.10.1/24 fd00:10::1/64 fe80::d494:2eff:feff:b3b4/64

$ ip -br addr show dmz0
dmz0             UP             172.16.0.1/24 fd00:16::1/64 fe80::d0c2:b5ff:feb0:afbb/64

$ ip netns list
web (id: 3)
pc2 (id: 2)
pc1 (id: 1)
```

- **`lan0`** is the LAN, `192.168.10.0/24`, with an IPv6 network beside it, `fd00:10::/64`. On it are two machines, each a network namespace: **`pc1`** at `192.168.10.11`, the admin's PC, and **`pc2`** at `192.168.10.12`, anyone else's.
- **`dmz0`** is the DMZ, `172.16.0.0/24`, where servers the LAN reaches sit apart from it. On it is **`web`**, at `172.16.0.10`.
- `lab1` is each network's `.1`, and the router between them: each namespace's default route points at it.

```console runnable
$ sudo ip netns exec pc1 ip -br addr show eth0
eth0@if14        UP             192.168.10.11/24 fd00:10::11/64 fe80::7484:20ff:fe32:6019/64

$ sudo ip netns exec pc1 ip route
default via 192.168.10.1 dev eth0
192.168.10.0/24 dev eth0 proto kernel scope link src 192.168.10.11
```

`lab1` runs services for the rules to protect. **`ss -Hltn`** lists its TCP listeners, without a header:

```console runnable
$ ss -Hltn
LISTEN                0                      128                                          0.0.0.0:22                                   0.0.0.0:*
LISTEN                0                      4096                                      127.0.0.54:53                                   0.0.0.0:*
LISTEN                0                      5                                            0.0.0.0:80                                   0.0.0.0:*
LISTEN                0                      4096                                   127.0.0.53%lo:53                                   0.0.0.0:*
LISTEN                0                      5                                            0.0.0.0:8080                                 0.0.0.0:*
LISTEN                0                      128                                             [::]:22                                      [::]:*
```

- Port **22** is `sshd`, on IPv4 and IPv6.
- Port **80** is a web server for everyone, the unit `fw-http`, and port **8080** an admin page, `fw-admin`, that only `pc1` should reach. Both answer with their name and the request they got, so a reply says which server answered and which address asked.
- Port **53** on `127.0.0.53` and `127.0.0.54` is `systemd-resolved`, the machine's own resolver, which only the machine reaches.

With no rules yet, everyone reaches everything. `curl -s` prints only the page, and `head -1` its first line:

```console runnable
$ sudo ip netns exec pc1 curl -s http://192.168.10.1/ | head -1
lab1 got GET / HTTP/1.1 from 192.168.10.11

$ sudo ip netns exec pc2 curl -s http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.12

$ sudo ip netns exec pc1 curl -s http://172.16.0.10/ | head -1
web got GET / HTTP/1.1 from 192.168.10.11
```

The last one went through `lab1`: `web` saw `pc1`'s address, as `lab1` only routed the packets.

## Netfilter's hooks

A packet meets netfilter's hooks in a fixed order, which depends only on where it is going:

```figure netfilter-hooks
```

- **`prerouting`** sees every packet that arrives on any interface, before the kernel has decided where it goes.
- Then the **routing decision**: a packet for one of the machine's own addresses goes to **`input`**, and on to the program listening; a packet for anyone else goes to **`forward`**, if the machine routes.
- **`output`** sees every packet a program on the machine sends, after its own routing decision.
- **`postrouting`** sees every packet that leaves, forwarded or sent, just before it goes out of an interface.

So a packet **for** the machine passes `prerouting` and `input`; one it **routes** passes `prerouting`, `forward` and `postrouting`; one it **sends** passes `output` and `postrouting`.

With nothing loaded, every hook lets every packet on. **`nft list ruleset`** prints everything loaded, here nothing:

```console runnable
$ sudo nft list ruleset
```

## Counting at each hook

nftables rules live in **chains**, and chains in **tables**. A **base chain** is one hooked into netfilter, with three settings:

- **`type`**: what the chain may do. **`filter`** chains accept and drop, at any hook.
- **`hook`**: where it runs.
- **`priority`**: when it runs, among chains on the same hook. `filter` is 0, the usual place.

A table's **family** says which packets it sees: **`inet`** both IPv4 and IPv6, `ip` IPv4 only, `ip6` IPv6 only. The next lesson writes them one command at a time; here a file holds a table with a chain on each hook, whose one rule counts IPv4 ICMP, the packets of `ping`:

```sh runnable
cat > path.nft <<'EOF'
table inet path {
  chain prerouting {
    type filter hook prerouting priority filter;
    ip protocol icmp counter
  }
  chain input {
    type filter hook input priority filter;
    ip protocol icmp counter
  }
  chain forward {
    type filter hook forward priority filter;
    ip protocol icmp counter
  }
  chain output {
    type filter hook output priority filter;
    ip protocol icmp counter
  }
  chain postrouting {
    type filter hook postrouting priority filter;
    ip protocol icmp counter
  }
}
EOF
```

```console runnable
$ sudo nft -f path.nft
```

**`nft -f FILE`** loads a file. A rule is **matches** and then **statements**: `ip protocol icmp` matches ICMP, and `counter` counts each packet that got that far, and its bytes. Ping `lab1` three times from `pc1`, and read the counters; `grep` keeps each chain's name and its counter:

```console runnable
$ sudo ip netns exec pc1 ping -c 3 192.168.10.1 | tail -2
3 packets transmitted, 3 received, 0% packet loss, time 2046ms
rtt min/avg/max/mdev = 0.064/0.103/0.142/0.031 ms

$ sudo nft list table inet path | grep -E 'chain|counter'
	chain prerouting {
		ip protocol icmp counter packets 3 bytes 252
	chain input {
		ip protocol icmp counter packets 3 bytes 252
	chain forward {
		ip protocol icmp counter packets 0 bytes 0
	chain output {
		ip protocol icmp counter packets 3 bytes 252
	chain postrouting {
		ip protocol icmp counter packets 3 bytes 252
```

- The three **echo requests** came in through `prerouting` and, being for `lab1`, went to `input`.
- `lab1`'s three **echo replies** went out through `output` and `postrouting`.
- Nothing was routed, so `forward` saw nothing. Each packet is 84 bytes: a 20-byte IP header, 8 bytes of ICMP and 56 of data.

**`nft reset rules`** sets a table's or a chain's counters back to 0; it prints the rules as they were, which `> /dev/null` throws away. Now ping `web`, through `lab1`:

```console runnable
$ sudo nft reset rules table inet path > /dev/null

$ sudo ip netns exec pc1 ping -c 2 172.16.0.10 | tail -2
2 packets transmitted, 2 received, 0% packet loss, time 1056ms
rtt min/avg/max/mdev = 0.109/0.127/0.145/0.018 ms

$ sudo nft list table inet path | grep -E 'chain|counter'
	chain prerouting {
		ip protocol icmp counter packets 4 bytes 336
	chain input {
		ip protocol icmp counter packets 0 bytes 0
	chain forward {
		ip protocol icmp counter packets 4 bytes 336
	chain output {
		ip protocol icmp counter packets 0 bytes 0
	chain postrouting {
		ip protocol icmp counter packets 4 bytes 336
```

Four packets, two requests and two replies, each **routed** both ways: in through `prerouting`, through `forward`, out through `postrouting`. None of them was for `lab1` or from it, so `input` and `output` saw none. Last, `lab1` pings `pc1` itself:

```console runnable
$ sudo nft reset rules table inet path > /dev/null

$ ping -c 1 192.168.10.11 | tail -2
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.016/0.016/0.016/0.000 ms

$ sudo nft list table inet path | grep -E 'chain|counter'
	chain prerouting {
		ip protocol icmp counter packets 1 bytes 84
	chain input {
		ip protocol icmp counter packets 1 bytes 84
	chain forward {
		ip protocol icmp counter packets 0 bytes 0
	chain output {
		ip protocol icmp counter packets 1 bytes 84
	chain postrouting {
		ip protocol icmp counter packets 1 bytes 84
```

The request went `output`, `postrouting`; the reply came back `prerouting`, `input`. A rule for traffic to the machine goes on `input`, for traffic through it on `forward`, and for traffic from it on `output`.

## What a bridge switches

`pc1` and `pc2` are on the same bridge, `lan0`. Ping one from the other:

```console runnable
$ sudo nft reset rules table inet path > /dev/null

$ sudo ip netns exec pc1 ping -c 1 192.168.10.12 | tail -2
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.047/0.047/0.047/0.000 ms

$ sudo nft list table inet path | grep -E 'chain|counter'
	chain prerouting {
		ip protocol icmp counter packets 0 bytes 0
	chain input {
		ip protocol icmp counter packets 0 bytes 0
	chain forward {
		ip protocol icmp counter packets 0 bytes 0
	chain output {
		ip protocol icmp counter packets 0 bytes 0
	chain postrouting {
		ip protocol icmp counter packets 0 bytes 0

$ sysctl net.bridge.bridge-nf-call-iptables net.bridge.bridge-nf-call-ip6tables
net.bridge.bridge-nf-call-iptables = 0
net.bridge.bridge-nf-call-ip6tables = 0
```

No hook saw the ping. The bridge passed the frames from one port to the other, as a switch does, and nothing was routed. That holds unless the kernel module **`br_netfilter`** is loaded: it sends what bridges switch through the IP hooks too, as `forward` packets that come in and go out on the bridge, so a `forward` rule of a router's also judges traffic between two machines on one of its LANs. Docker and Kubernetes load it, for the rules of their own bridges. Its switches, **`net.bridge.bridge-nf-call-iptables`** and **`net.bridge.bridge-nf-call-ip6tables`**, belong to each network namespace; this lab machine's kernel has the module, and `fw-lab` turned them off, so that `lab1` behaves as a router without it does.

## Priorities

Several base chains can share a hook, from the same table or from different ones; they run in order of **priority**, the lowest number first. The priorities have names:

| Name | Number | What runs there |
|---|---|---|
| `raw` | -300 | before connection tracking, which runs at -200 |
| `mangle` | -150 | chains that change packets |
| `dstnat` | -100 | destination NAT, in `prerouting` |
| `filter` | 0 | filtering |
| `security` | 50 | SELinux's marks |
| `srcnat` | 100 | source NAT, in `postrouting` |

`nft -y` prints the numbers instead of the names. A rule's **verdict** ends its chain: **`accept`** lets the packet go on, **`drop`** throws it away. But `accept` ends only **its own** chain: the next base chain on the hook still sees the packet, and can drop it, while a `drop` is final. Two tables show it, one that accepts the admin page at `filter` and one that drops it at `filter + 10`:

```console runnable
$ sudo nft add table inet a

$ sudo nft add chain inet a input '{ type filter hook input priority filter; }'

$ sudo nft add rule inet a input tcp dport 8080 accept

$ sudo nft add table inet b

$ sudo nft add chain inet b input '{ type filter hook input priority filter + 10; }'

$ sudo nft add rule inet b input tcp dport 8080 drop

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (28) Connection timed out after 2004 milliseconds
```

`curl -sS` stays quiet but shows errors, and `-m 2` gives up after two seconds. Table `a`'s `accept` did not save the packet: table `b`'s chain ran next, and dropped it. Any table may hold the last word, which matters when two programs each load a firewall, as later lessons show. Delete both tables with **`nft delete table`**:

```console runnable
$ sudo nft delete table inet a

$ sudo nft delete table inet b
```

## Where NAT and mangling happen

A chain's type says what it may do:

- **`filter`** chains accept and drop, at any hook.
- **`nat`** chains change addresses: destination NAT, such as forwarding a port to another machine, in `prerouting` at `dstnat`, and source NAT, such as giving a LAN one public address, in `postrouting` at `srcnat`. A `nat` chain sees only the **first packet of each connection**: the kernel remembers what it decided, and translates the rest of the connection's packets the same way without asking again.
- **`route`** chains, in `output` only, route a packet again when a rule changed something that routing looks at, such as a mark.

A `nat` chain with a port forward shows the first-packet rule. Connections to port 8081 go to the admin page on 8080, and a counter for port 80 sits in the `nat` chain and in a `filter` chain beside it:

```console runnable
$ sudo nft add chain inet path nat '{ type nat hook prerouting priority dstnat; }'

$ sudo nft add rule inet path nat tcp dport 8081 dnat ip to 192.168.10.1:8080

$ sudo nft add rule inet path nat tcp dport 80 counter

$ sudo nft add rule inet path prerouting tcp dport 80 counter

$ sudo ip netns exec pc1 curl -s http://192.168.10.1:8081/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ for i in 1 2 3; do sudo ip netns exec pc1 curl -s -o /dev/null http://192.168.10.1/; done

$ sudo nft list table inet path | grep 'dport 80 '
		tcp dport 80 counter packets 21 bytes 1344
		tcp dport 80 counter packets 3 bytes 180
```

`dnat ip to` rewrote the destination port of `pc1`'s connection, and the admin page answered on 8081. Three connections to port 80 were 21 packets on their way in, which the `filter` chain's counter, the first line, saw; the `nat` chain's counter saw 3, one for each connection's first packet. The next module, *NAT and Linux routers*, builds on this.

**Mangling** is changing a packet's header on its way: its TTL, its DSCP, or a **mark** that the kernel keeps beside the packet for routing and later rules. It is done in a `filter` chain, often at `mangle`. A packet's **TTL** goes down by one at each router, before `forward`; set it there, for packets from `web`, and `pc1`'s pings come back with it:

```console runnable
$ sudo nft add rule inet path forward ip saddr 172.16.0.10 ip ttl set 7

$ sudo ip netns exec pc1 ping -c 1 172.16.0.10 | head -2
PING 172.16.0.10 (172.16.0.10) 56(84) bytes of data.
64 bytes from 172.16.0.10: icmp_seq=1 ttl=7 time=0.051 ms
```

`web` sent its reply with a TTL of 64, `lab1` took it to 63 as it routed it, and the rule in `forward` set it to 7, which is what `pc1` saw.

## Before the hooks: ingress

The `netdev` family has a hook of its own, **`ingress`**, on one device: it sees what arrives on that interface before `prerouting`, ARP and every other protocol among it, which suits dropping floods as early as possible. **`egress`** is its twin for what leaves. Its chain names its device:

```console runnable
$ sudo nft add table netdev edge

$ sudo nft add chain netdev edge lan0 '{ type filter hook ingress device "lan0" priority filter; }'

$ sudo nft add rule netdev edge lan0 counter

$ sudo ip netns exec pc2 ping -c 2 192.168.10.1 > /dev/null

$ sudo nft list chain netdev edge lan0
table netdev edge {
	chain lan0 {
		type filter hook ingress device "lan0" priority filter; policy accept;
		counter packets 2 bytes 168
	}
}

$ sudo nft delete table netdev edge
```

Two packets, the two echo requests, of 84 bytes each, as in `prerouting`: the kernel has read the 14-byte Ethernet header off the frame before the hook, so the count starts at the IP header. No ARP passed, as `pc2` and `lab1` still knew each other's link addresses from `pc2`'s visit to the admin page; one more line, `meta protocol arp counter`, would count it when it did.

## A ruleset in each namespace

Netfilter belongs to a **network namespace**: each has its own hooks and its own ruleset. `pc1` is a namespace of its own, so `lab1`'s rules are not its rules:

```console runnable
$ sudo ip netns exec pc1 nft list ruleset

$ sudo nft list tables
table inet path
```

`pc1`'s ruleset is empty: its packets meet `lab1`'s rules when they reach `lab1`, not before. The lab machine is a namespace of its node too, so nothing loaded here touches the node. Delete the table:

```console runnable
$ sudo nft delete table inet path

$ sudo nft list ruleset

$ exit
logout
```

```mistakes
- **Filtering routed traffic on `input`.** `input` sees only packets for the machine itself; what it routes passes `forward`.
- **Expecting `accept` to be final.** It ends its own chain; a later base chain on the same hook, in any table, can still drop the packet.
- **Forgetting the family.** A table of family `ip` sees no IPv6 at all; `inet` sees both.
- **Counting a connection in a `nat` chain as its packets.** A `nat` chain sees only each connection's first packet.
- **Setting a TTL in `prerouting` and expecting it on arrival.** A router lowers the TTL after `prerouting`; set it in `forward` or `postrouting` for the value to arrive.
- **Reading another namespace's rules from this one.** Each network namespace has its own ruleset; `ip netns exec NAME nft list ruleset` reads that namespace's.
- **Two firewalls loaded at once, each in its own table.** Both run, in priority order; one's `accept` does not stop the other's `drop`.
- **Writing a chain at an unknown priority.** Without a named priority, a number decides the order; `nft -y` shows the numbers in force.
```

```quiz
id: pp-for-the-machine
question: "`pc1` connects to the web server on `lab1`. Which hooks on `lab1` does the first packet pass?"
options:
  - text: "`prerouting`, then `input`"
    correct: true
  - "`prerouting`, `forward`, `postrouting`"
  - "`input` only"
  - "`output`, then `postrouting`"
explain: "Every arriving packet passes `prerouting`; the routing decision then sends a packet for one of the machine's own addresses to `input`."
```

```quiz
id: pp-routed
question: "`pc1` pings `web`, and `lab1` routes the packets. Which hook on `lab1` do they pass that a ping of `lab1` itself does not?"
options:
  - text: "`forward`"
    correct: true
  - "`input`"
  - "`output`"
  - "`ingress`"
explain: "A routed packet goes `prerouting`, `forward`, `postrouting`; it never reaches `input` or `output`, which are for the machine's own traffic."
```

```quiz
id: pp-sent
question: "Where does a rule go that should stop `lab1`'s own programs from connecting out to port 25?"
options:
  - text: "A chain on the `output` hook"
    correct: true
  - "A chain on the `input` hook"
  - "A chain on the `forward` hook"
  - "A chain on the `prerouting` hook"
explain: "Packets a local program sends pass `output`, then `postrouting`; `output` is where the machine's own outgoing traffic is filtered."
```

```quiz
id: pp-accept-not-final
question: "Table `a` has an `input` chain at priority `filter` that accepts port 22. Table `b` has one at `filter + 10` that drops everything. What happens to an SSH packet for the machine?"
options:
  - text: "It is dropped: `a`'s accept ends `a`'s chain, and `b`'s runs next"
    correct: true
  - "It is accepted: the first accept wins"
  - "It is accepted, since `a` was loaded first"
  - "nft refuses to load two chains on one hook"
explain: "Each base chain gives its own verdict; an `accept` lets the packet on to the next chain on the hook, and a `drop` anywhere is final."
```

```quiz
id: pp-priority-order
question: "Two chains are on `prerouting`, one at priority `mangle` and one at `dstnat`. Which runs first?"
options:
  - text: "The `mangle` chain, at -150, before `dstnat` at -100"
    correct: true
  - "The `dstnat` chain, as NAT comes first"
  - "Whichever was loaded first"
  - "Both at once"
explain: "Chains on a hook run from the lowest priority number up: `raw` -300, `mangle` -150, `dstnat` -100, `filter` 0, `security` 50, `srcnat` 100."
```

```quiz
id: pp-nat-first
question: "A counter in a `nat` chain counts 5 while one in a `filter` chain on the same hook counts 60, for the same traffic. Why?"
options:
  - text: "A `nat` chain sees only the first packet of each connection: 5 connections of 60 packets"
    correct: true
  - "The `nat` chain dropped the rest"
  - "The `nat` chain runs at a lower priority and misses packets"
  - "Counters in `nat` chains count bytes, not packets"
explain: "The kernel records the translation for the connection, and its later packets follow it without the `nat` chain."
```

```quiz
id: pp-ttl-where
question: "Where must a rule set a forwarded packet's TTL to 9 for the next machine to receive 9?"
options:
  - text: "In `forward` or `postrouting`, after the router has lowered the TTL"
    correct: true
  - "In `prerouting`, before routing"
  - "In `input`"
  - "Anywhere: the TTL is not changed by routing"
explain: "The kernel lowers a routed packet's TTL by one after `prerouting` and before `forward`, so a value set in `prerouting` arrives one lower."
```

```quiz
id: pp-namespace
question: "`lab1` has a ruleset that drops everything from `192.168.10.12`. What does `sudo ip netns exec pc2 nft list ruleset` print?"
options:
  - text: "Nothing: `pc2` is a network namespace with a ruleset of its own, which is empty"
    correct: true
  - "`lab1`'s ruleset"
  - "Only the rules that match `192.168.10.12`"
  - "An error: namespaces have no ruleset"
explain: "Netfilter's hooks and rules belong to a network namespace; `pc2`'s packets meet `lab1`'s rules when they reach `lab1`."
```

```task
id: pp-count-forward
title: Count what lab1 routes
goal: |
  In the lab machine, with `fw-lab`'s networks, make a table `inet count` with a chain on the hook that sees only the packets `lab1` routes, and one rule in it that counts every packet. Pings between `pc1` and `web` must add to its count; pings between `pc1` and `lab1` itself must not.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'Routed packets pass `forward`, and only routed packets do.'
  - '`sudo nft add table inet count`, then `sudo nft add chain inet count NAME ''{ type filter hook HOOK priority filter; }''`.'
  - 'A rule of the one word `counter` counts every packet.'
checks:
  - name: the table has a chain on forward
    run: |
      lab run 'nft list table inet count 2>/dev/null | grep -c "hook forward"'
    expect: "1"
  - name: routed packets are counted
    run: |
      lab run 'n() { nft list table inet count 2>/dev/null | grep -o "packets [0-9]*" | { s=0; while read _ p; do s=$((s + p)); done; echo $s; }; }; a=$(n); ip netns exec pc1 ping -c 2 -W 1 172.16.0.10 >/dev/null; b=$(n); echo $((b - a))'
    expect: "4"
  - name: lab1's own traffic is not
    run: |
      lab run 'n() { nft list table inet count 2>/dev/null | grep -o "packets [0-9]*" | { s=0; while read _ p; do s=$((s + p)); done; echo $s; }; }; a=$(n); ip netns exec pc1 ping -c 2 -W 1 192.168.10.1 >/dev/null; ping -c 2 -W 1 192.168.10.11 >/dev/null; b=$(n); echo $((b - a))'
    expect: "0"
solution: |
  lab
  sudo nft add table inet count
  sudo nft add chain inet count forward '{ type filter hook forward priority filter; }'
  sudo nft add rule inet count forward counter
```

```task
id: pp-ttl
title: A TTL that arrives
goal: |
  In the lab machine, with `fw-lab`'s networks, make the packets that `web`, at `172.16.0.10`, sends to the LAN arrive with a TTL of 9. Packets the other way, and `lab1`'s own, keep theirs.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - '`ip ttl set 9` sets the TTL; `ip saddr 172.16.0.10` matches `web`''s packets.'
  - '`lab1` lowers a routed packet''s TTL after `prerouting`: set it later than that.'
  - 'A chain on `forward` or `postrouting`, in a table of your own, is the place.'
checks:
  - name: web's replies reach pc1 with a TTL of 9
    run: |
      lab run 'ip netns exec pc1 ping -c 1 -W 1 172.16.0.10 | grep -o "ttl=[0-9]*"'
    expect: "ttl=9"
  - name: pc1's replies reach web unchanged
    run: |
      lab run 'ip netns exec web ping -c 1 -W 1 192.168.10.11 | grep -o "ttl=[0-9]*"'
    expect: "ttl=63"
  - name: lab1's own replies are unchanged
    run: |
      lab run 'ip netns exec pc1 ping -c 1 -W 1 192.168.10.1 | grep -o "ttl=[0-9]*"'
    expect: "ttl=64"
solution: |
  lab
  sudo nft add table inet ttl
  sudo nft add chain inet ttl forward '{ type filter hook forward priority mangle; }'
  sudo nft add rule inet ttl forward ip saddr 172.16.0.10 ip ttl set 9
```

```task
id: pp-last-word
title: The last word
goal: |
  In the lab machine, with `fw-lab`'s networks, a table `inet open` accepts everything for port 8080 on `input`. Without changing `open`, make `pc2`, at `192.168.10.12`, unable to reach port 8080 on `lab1`, while `pc1` still can.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; nft add table inet open; nft add chain inet open input "{ type filter hook input priority filter; }"; nft add rule inet open input tcp dport 8080 accept' >/dev/null 2>&1
hints:
  - 'An `accept` ends only its own chain: another base chain on `input` still sees the packet.'
  - 'A table of your own with an `input` chain, at any priority, can drop what `open` accepts.'
  - '`ip saddr 192.168.10.12 tcp dport 8080 drop` is the rule.'
checks:
  - name: pc2 cannot reach the admin page
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin'
    expect: "0"
  - name: pc1 still can
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1'
    expect: "admin got GET / HTTP/1.1 from 192.168.10.11"
  - name: open is unchanged
    run: |
      lab run 'nft -s list table inet open 2>/dev/null | tr -s "\t\n" "  "'
    expect: "table inet open { chain input { type filter hook input priority filter; policy accept; tcp dport 8080 accept } } "
solution: |
  lab
  sudo nft add table inet guard
  sudo nft add chain inet guard input '{ type filter hook input priority filter + 10; }'
  sudo nft add rule inet guard input ip saddr 192.168.10.12 tcp dport 8080 drop
```
