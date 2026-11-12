---
id: port-forwarding-with-dnat
title: "Port forwarding with DNAT"
summary: "Making a server on a private network reachable from the internet through the router's one address: destination NAT in a `nat` chain on `prerouting` with `dnat to`, the translation in `conntrack -L --dst-nat`, the replies that must come back through the router, a `forward` chain that drops by default and lets in what was forwarded with `ct status dnat`, several ports to several machines with a map, hairpin NAT for the LAN's own machines that use the public address, an `output` chain for the router's own connections, `redirect` to a port on the router itself, and the `iptables` forms."
minutes: 50
objectives:
  - Forward a port on the router's public address to a server on the LAN with `dnat to`, and say why it goes on the `prerouting` hook
  - Say what the server sees as the client's address, and why its replies must go back through the router
  - Let forwarded connections through a `forward` chain that drops by default
  - Make the forwarded port work from the LAN and from the router itself, with hairpin NAT and an `output` chain
  - Send connections to a port on the router itself with `redirect`, and write DNAT and REDIRECT with `iptables`
sources:
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
  - title: "conntrack(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/conntrack.8.html
  - title: "iptables-extensions(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/iptables-extensions.8.html
  - title: "nftables wiki: Multiple NATs using nftables maps"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Multiple_NATs_using_nftables_maps
  - title: "RFC 5382: NAT Behavioral Requirements for TCP"
    url: https://www.rfc-editor.org/rfc/rfc5382
resources:
  - title: "nftables wiki: Performing Network Address Translation (NAT)"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)
    kind: guide
    note: "Source and destination NAT, `redirect`, and the hooks each one works on."
  - title: "RFC 4787: Network Address Translation (NAT) Behavioral Requirements for Unicast UDP"
    url: https://www.rfc-editor.org/rfc/rfc4787
    kind: spec
    note: "Hairpinning, section 6: a NAT should let two machines behind it reach each other by their outside addresses."
  - title: "netfilter: Linux 2.4 NAT HOWTO"
    url: https://www.netfilter.org/documentation/HOWTO/NAT-HOWTO.html
    kind: guide
    note: "The iptables era's guide to SNAT, DNAT and REDIRECT, still the shape of most port-forwarding guides."
---

## A server behind the router

Start the lab machine and *Masquerading*'s networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/nat-lab
```

`pc2`, at `192.168.10.12` on the LAN, runs a web server on port 80. `outside`, on the internet, cannot reach it: it has no route to the private network, and the router has nothing on port 8080 of its public address, `198.51.100.2`:

```console runnable
$ sudo ip netns exec outside curl -sS -m 2 http://192.168.10.12/; echo "exit $?"
curl: (7) Failed to connect to 192.168.10.12 port 80 after 0 ms: Could not connect to server
exit 7

$ sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8080/; echo "exit $?"
curl: (7) Failed to connect to 198.51.100.2 port 8080 after 0 ms: Could not connect to server
exit 7
```

**`-sS`** keeps `curl` quiet but for errors, and **`-m 2`** gives up after two seconds. Exit status 7 is *could not connect*: the first got *network unreachable* from `outside`'s own routing table, and the second a TCP reset from the router, as no program listens there.

## DNAT

**Destination NAT** rewrites a packet's destination. A rule that turns connections to the router's port 8080 into connections to `pc2`'s port 80 is a **port forward**:

```console runnable
$ sudo nft add table ip nat

$ sudo nft add chain ip nat prerouting '{ type nat hook prerouting priority dstnat; }'

$ sudo nft add rule ip nat prerouting iifname "wan0" tcp dport 8080 dnat to 192.168.10.12:80

$ sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8080/ | head -1
pc2 got GET / HTTP/1.1 from 198.51.100.10
```

- **`hook prerouting`**: as a packet comes in, before the routing decision. The destination must change before the router decides where the packet goes: changed there, `192.168.10.12` routes it out on `lan0`. Changed later, the router would already have taken it as its own.
- **`priority dstnat`**: -100, the place for destination NAT, before the filter chains at 0 on the same hook.
- **`iifname "wan0" tcp dport 8080`**: what comes in from the internet to TCP port 8080 of any address on the router.
- **`dnat to 192.168.10.12:80`**: the new destination address and port. Without the port, the port stays 8080.

`pc2`'s server saw **`198.51.100.10`**: DNAT leaves the source alone, so the server sees the real client, as its logs and its access rules need. In the connection table:

```console runnable
$ sudo conntrack -L --dst-nat
tcp      6 119 TIME_WAIT src=198.51.100.10 dst=198.51.100.2 sport=46432 dport=8080 src=192.168.10.12 dst=198.51.100.10 sport=80 dport=46432 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

**`--dst-nat`** lists the flows whose destination was translated. The original direction is what `outside` sent, to `198.51.100.2` port 8080; the reply direction is what comes back, from **`192.168.10.12` port 80**. When `pc2`'s reply arrives, the router matches it to the entry and changes its source back to `198.51.100.2:8080`, which is what `outside` expects. A `nat` chain sees only a connection's first packet, as for source NAT: the rest are translated from the entry. Side by side, *Masquerading*'s source NAT and this port forward:

```figure snat-dnat
```

## The replies come back through the router

The undoing happens only if the reply passes the router. `pc2` sends replies to `outside`, which is not on its network, by its default route, the router. Point that route at a router that is not there, `192.168.10.254`, and try again:

```console runnable
$ sudo ip -n pc2 route replace default via 192.168.10.254

$ sudo ip netns exec outside curl -sS -m 3 http://198.51.100.2:8080/ | head -1; sudo ip -n pc2 neigh show 192.168.10.254
curl: (28) Connection timed out after 3003 milliseconds
192.168.10.254 dev enp2s0 INCOMPLETE

$ sudo ip -n pc2 route replace default via 192.168.10.1
```

**`ip -n pc2`** runs `ip` in the namespace `pc2`, as `ip netns exec pc2 ip` does. The SYN reached `pc2`, which sent its SYN-ACK toward `192.168.10.254` and found no machine there: **`INCOMPLETE`** is a neighbour entry whose ARP request got no answer. A server whose default route points somewhere else, at a second router or a VPN, sends its replies past the NAT, untranslated, and the client drops what it never asked for. The forwarding router must be on the server's return path.

## Through a firewall

A router that forwards should drop by default what nobody asked for. A `forward` chain like *Stateful filtering*'s, which lets the LAN out and replies back:

```console runnable
$ sudo nft add table inet filter

$ sudo nft add chain inet filter forward '{ type filter hook forward priority filter; policy drop; }'

$ sudo nft add rule inet filter forward ct state established,related accept

$ sudo nft add rule inet filter forward iifname "lan0" oifname "wan0" accept

$ sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8080/; echo "exit $?"
curl: (28) Connection timed out after 2002 milliseconds
exit 28
```

The port forward stopped. The DNAT happened in `prerouting`, and the connection's first packet then met `forward`, coming in on `wan0`, `new`, and no rule accepted it. A rule must let it through, and it sees the packet after the translation, with `pc2`'s address and port:

```console runnable
$ sudo nft add rule inet filter forward iifname "wan0" oifname "lan0" ip daddr 192.168.10.12 tcp dport 80 accept

$ sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8080/ | head -1
pc2 got GET / HTTP/1.1 from 198.51.100.10
```

A rule written with the port the client used, 8080, would never match. **`ct status dnat`** is shorter, and covers every port forward at once: it matches a packet of a connection whose destination a `dnat` rule changed. Find the rule's handle and swap it:

```console runnable
$ sudo nft -a list chain inet filter forward
table inet filter {
	chain forward { # handle 1
		type filter hook forward priority filter; policy drop;
		ct state established,related accept # handle 2
		iifname "lan0" oifname "wan0" accept # handle 3
		iifname "wan0" oifname "lan0" ip daddr 192.168.10.12 tcp dport 80 accept # handle 4
	}
}

$ sudo nft delete rule inet filter forward handle 4; sudo nft add rule inet filter forward ct status dnat accept

$ sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8080/ | head -1
pc2 got GET / HTTP/1.1 from 198.51.100.10
```

**`-a`** prints each rule's **handle**, the number `nft delete rule` takes. Only what a `dnat` rule chose gets in: a connection from the internet straight to a LAN address has no translation, and `policy drop` still takes it. Remove the filter table, which the rest of this lesson does without:

```console runnable
$ sudo nft delete table inet filter
```

## Several ports, several machines

Each forward can be a rule of its own, or one rule with a **map** from the port the client used to an address and a port, as *Sets and maps* built. Forward 8080 to `pc2`'s web server and 8081 to `web1`'s, in the DMZ:

```console runnable
$ sudo nft flush chain ip nat prerouting; sudo nft add rule ip nat prerouting iifname "wan0" dnat ip addr . port to tcp dport map '{ 8080 : 192.168.10.12 . 80, 8081 : 172.16.0.11 . 80 }'

$ sudo nft list chain ip nat prerouting
table ip nat {
	chain prerouting {
		type nat hook prerouting priority dstnat; policy accept;
		iifname "wan0" dnat ip to tcp dport map { 8080 : 192.168.10.12 . 80, 8081 : 172.16.0.11 . 80 }
	}
}

$ sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8081/ | head -1; sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8080/ | head -1
web1 got GET / HTTP/1.1 from 198.51.100.10
pc2 got GET / HTTP/1.1 from 198.51.100.10
```

**`dnat ip addr . port to`** says the map gives both an address and a port, joined by **`.`**; **`tcp dport map { ... }`** looks the client's destination port up. nftables lists the rule in a shorter form, `dnat ip to`. A port the map lacks, say 8082, matches nothing, and goes to the router as before.

## From the inside: hairpin NAT

Machines on the LAN often use the public address too: a name in DNS points at `198.51.100.2`, and a laptop uses it at home as it does away. `pc1` tries:

```console runnable
$ sudo ip netns exec pc1 curl -sS -m 2 http://198.51.100.2:8080/; echo "exit $?"
curl: (7) Failed to connect to 198.51.100.2 port 8080 after 0 ms: Could not connect to server
exit 7
```

Refused: `pc1`'s packet came in on `lan0`, so `iifname "wan0"` did not match, and the router took the connection to its own port 8080, where nothing listens. Match the public address rather than the interface:

```console runnable
$ sudo nft flush chain ip nat prerouting; sudo nft add rule ip nat prerouting ip daddr 198.51.100.2 tcp dport 8080 dnat to 192.168.10.12:80

$ sudo ip netns exec pc1 curl -sS -m 2 http://198.51.100.2:8080/; echo "exit $?"
curl: (28) Connection timed out after 2005 milliseconds
exit 28

$ sudo conntrack -L -p tcp -s 192.168.10.11
tcp      6 117 SYN_SENT src=192.168.10.11 dst=198.51.100.2 sport=58268 dport=8080 [UNREPLIED] src=192.168.10.12 dst=192.168.10.11 sport=80 dport=58268 mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

Now it hangs, and the entry shows why: it stayed **`[UNREPLIED]`**. The router translated `pc1`'s SYN and sent it to `pc2`, which answered `192.168.10.11`, a machine on its own network, straight over the switch. The SYN-ACK never passed the router, so nobody changed its source back, and `pc1` got a SYN-ACK from `192.168.10.12` for a connection it had opened to `198.51.100.2`, and threw it away.

**Hairpin NAT**, also called NAT loopback or NAT reflection, fixes it: the router also changes the source of such a connection to its own LAN address, so `pc2`'s replies come back to the router. The packets in question leave on `lan0`, come from the LAN, and were DNATed:

```console runnable
$ sudo nft add chain ip nat postrouting '{ type nat hook postrouting priority srcnat; }'

$ sudo nft add rule ip nat postrouting oifname "lan0" ip saddr 192.168.10.0/24 ct status dnat masquerade

$ sudo conntrack -F; sudo ip netns exec pc1 curl -sS -m 2 http://198.51.100.2:8080/ | head -1; sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8080/ | head -1
conntrack v1.4.9 (conntrack-tools): connection tracking table has been emptied.
pc2 got GET / HTTP/1.1 from 192.168.10.1
pc2 got GET / HTTP/1.1 from 198.51.100.10

$ sudo conntrack -L -p tcp -s 192.168.10.11
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=198.51.100.2 sport=58278 dport=8080 src=192.168.10.12 dst=192.168.10.1 sport=80 dport=58278 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

Both work. The entry has both translations: the reply direction comes from `pc2`'s port 80 and goes to **`192.168.10.1`**, the router. The cost is that `pc2` sees the router, not `pc1`, for connections from the LAN; `outside` it still sees as itself, since **`ip saddr 192.168.10.0/24`** and **`ct status dnat`** limit the masquerade to the hairpin's packets. A network can avoid hairpin NAT with **split DNS**, a DNS server on the LAN that answers the server's name with its LAN address.

## From the router itself

The router's own programs use the address too:

```console runnable
$ curl -sS -m 2 http://198.51.100.2:8080/; echo "exit $?"
curl: (7) Failed to connect to 198.51.100.2 port 8080 after 0 ms: Could not connect to server
exit 7
```

A packet the machine itself sends never passes `prerouting`: it starts on the **`output`** hook. Destination NAT for it goes in a `nat` chain there:

```console runnable
$ sudo nft add chain ip nat output '{ type nat hook output priority dstnat; }'

$ sudo nft add rule ip nat output ip daddr 198.51.100.2 tcp dport 8080 dnat to 192.168.10.12:80

$ curl -sS -m 2 http://198.51.100.2:8080/ | head -1
pc2 got GET / HTTP/1.1 from 198.51.100.2

$ sudo nft list table ip nat
table ip nat {
	chain prerouting {
		type nat hook prerouting priority dstnat; policy accept;
		ip daddr 198.51.100.2 tcp dport 8080 dnat to 192.168.10.12:80
	}

	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "lan0" ip saddr 192.168.10.0/24 ct status dnat masquerade
	}

	chain output {
		type nat hook output priority dstnat; policy accept;
		ip daddr 198.51.100.2 tcp dport 8080 dnat to 192.168.10.12:80
	}
}
```

`pc2` saw the connection from `198.51.100.2`: the machine picked its source address for the destination it was asked for, its own public address, before the `output` chain changed the destination.

## redirect

**`redirect`** is DNAT to the router itself: the destination becomes the address of the interface the packet came in on, and the port the one named. It sends connections to a program on the router that they were not addressed to, as a **transparent proxy** wants: every web request from the LAN lands on the proxy, whatever server it was for. Start a stand-in for a proxy on port 8000, as a unit, give it a second to listen, and send the LAN's port 80 to it:

```console runnable
$ sudo systemd-run -q --unit=nat-proxy /usr/bin/python3 /usr/local/lib/lab/backend proxy 8000; sleep 1; sudo nft add rule ip nat prerouting iifname "lan0" tcp dport 80 redirect to :8000

$ sudo ip netns exec pc1 curl -sS -m 2 http://198.51.100.10/ | head -1; sudo ip netns exec pc1 curl -sS -m 2 http://172.16.0.11/ | head -1
proxy got GET / HTTP/1.1 from 192.168.10.11
proxy got GET / HTTP/1.1 from 192.168.10.11

$ sudo conntrack -L -p tcp --dport 80 -s 192.168.10.11
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=172.16.0.11 sport=45882 dport=80 src=192.168.10.1 dst=192.168.10.11 sport=8000 dport=45882 [ASSURED] mark=0 use=1
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=198.51.100.10 sport=56340 dport=80 src=192.168.10.1 dst=192.168.10.11 sport=8000 dport=56340 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 2 flow entries have been shown.
```

The `backend` program answers with its name, here `proxy`. Requests for `outside` and for `web1` both reached it, and the replies come from **`192.168.10.1` port 8000**, `lan0`'s address. A real proxy, such as Squid in *Caching proxies with Squid*, reads the original destination from the connection table to fetch the page from where the client meant to go. Stop it, and clear the ruleset:

```console runnable
$ sudo systemctl stop nat-proxy; sudo nft flush ruleset
```

## The iptables forms

The same forward and redirect with **`iptables`**, in the `nat` table's **`PREROUTING`** chain:

```console runnable
$ sudo iptables -t nat -A PREROUTING -i wan0 -p tcp --dport 8080 -j DNAT --to-destination 192.168.10.12:80

$ sudo iptables -t nat -S PREROUTING
-P PREROUTING ACCEPT
-A PREROUTING -i wan0 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 192.168.10.12:80

$ sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2:8080/ | head -1
pc2 got GET / HTTP/1.1 from 198.51.100.10
```

**`-j DNAT --to-destination ADDRESS:PORT`** is `dnat to`. **`-S`** prints the rules as the commands that make them, and adds **`-m tcp`**, the match module that `--dport` belongs to. **`-j REDIRECT --to-ports 8000`** is `redirect to :8000`, and the `output` chain for the router's own connections is **`OUTPUT`**. With `iptables`, a forward through a `FORWARD` chain that drops by default needs **`-m conntrack --ctstate DNAT -j ACCEPT`**, the same test as `ct status dnat`. Clear the table, and leave the machine:

```console runnable
$ sudo iptables -t nat -F

$ exit
logout
```

```mistakes
- **DNAT on `postrouting`, or SNAT on `prerouting`.** nftables refuses `dnat` where the routing decision is already made, and the router would have routed the packet to itself.
- **A `forward` rule for the port the client used.** The filter sees the packet after the translation: `pc2`'s port 80, not the router's 8080. `ct status dnat accept` avoids the question.
- **A server that replies by another way.** If its default route is not the forwarding router, its replies go out untranslated and the client drops them.
- **`iifname "wan0"` and nothing else.** The LAN's own machines that use the public address reach the router's own port; match `ip daddr` and add hairpin NAT.
- **Hairpin NAT for everyone.** A masquerade on `lan0` without `ip saddr` and `ct status dnat` hides every client's address from the server.
- **Testing a forward from the router itself.** The router's own connections pass `output`, not `prerouting`; test from outside, or add an `output` chain.
- **Forwarding a port to a server with no firewall of its own.** Everything on the internet can now reach that port; keep the server patched, and forward only the port it needs.
```

```quiz
id: pf-prerouting
question: "Why does a `dnat` rule go on the `prerouting` hook?"
options:
  - text: "The routing decision must see the new destination, to send the packet out to the server rather than take it as the router's own"
    correct: true
  - "Because `prerouting` runs after the filter chains"
  - "So that the server sees the router's address"
  - "Because only `prerouting` has connection tracking"
explain: "`prerouting` comes before routing; with the destination changed there, the router forwards the packet to the LAN."
```

```quiz
id: pf-sees
question: "`iifname \"wan0\" tcp dport 8080 dnat to 192.168.10.12:80` forwards a connection from `198.51.100.10`. What source address does the server at `192.168.10.12` see?"
options:
  - text: "`198.51.100.10`, the client's own"
    correct: true
  - "`198.51.100.2`, the router's public address"
  - "`192.168.10.1`, the router's LAN address"
  - "`127.0.0.1`"
explain: "DNAT changes only the destination; the source stays the client's, unless a source NAT rule changes it too."
```

```quiz
id: pf-return
question: "A port forward to a LAN server works from nowhere: the server gets the SYN and the client never sees an answer. The server's default route points at a second router on the LAN. What is wrong?"
options:
  - text: "The server's replies leave by the second router, untranslated, so the client gets packets from an address it never connected to"
    correct: true
  - "The DNAT rule needs `iifname \"lan0\"`"
  - "The server needs a route to the router's public address"
  - "DNAT works only with TCP port 80"
explain: "Only the router that holds the connection's entry can undo the translation, so the replies must pass it."
```

```quiz
id: pf-forward
question: "`forward` drops by default. Which rule lets in what `dnat to 192.168.10.12:80` forwards from the router's port 8080?"
options:
  - text: "`ip daddr 192.168.10.12 tcp dport 80 accept`, or `ct status dnat accept`"
    correct: true
  - "`ip daddr 198.51.100.2 tcp dport 8080 accept`"
  - "`iifname \"lan0\" accept`"
  - "None: DNATed packets skip `forward`"
explain: "`forward` comes after `prerouting`'s `dnat`, so it sees the server's address and port; `ct status dnat` matches any connection a `dnat` rule changed."
```

```quiz
id: pf-hairpin-iif
question: "A port forward is written `iifname \"wan0\" tcp dport 8080 dnat to 192.168.10.12:80`. A PC on the LAN connects to the router's public address, port 8080. What happens?"
options:
  - text: "The rule does not match, and the connection goes to the router's own port 8080"
    correct: true
  - "It reaches the server, as from the internet"
  - "The router drops it as a spoofed packet"
  - "It reaches the server, which sees the PC's address"
explain: "The PC's packet comes in on `lan0`; matching `ip daddr` with the public address catches it as well."
```

```quiz
id: pf-hairpin-masq
question: "With the DNAT matching the public address, a PC on the LAN gets no answer from the LAN server it was forwarded to, and its conntrack entry stays `[UNREPLIED]`. Why?"
options:
  - text: "The server answers the PC directly over the switch, so the reply never passes the router to have its source changed back"
    correct: true
  - "The server cannot route to the router's public address"
  - "The PC's packets are not forwarded at all"
  - "DNAT needs `ct state new`"
explain: "Hairpin NAT masquerades such connections on `lan0`, so the server answers the router, which undoes both translations."
```

```quiz
id: pf-output
question: "A port forward works from the internet and the LAN, but `curl http://198.51.100.2:8080/` on the router itself is refused. Why?"
options:
  - text: "The router's own packets start on the `output` hook and never pass `prerouting`; DNAT for them needs a `nat` chain on `output`"
    correct: true
  - "The router has no route to its own address"
  - "`curl` on the router uses IPv6"
  - "DNAT does not work on loopback traffic at all"
explain: "Locally made packets go `output` then `postrouting`; a `nat` chain of type `hook output` translates them."
```

```quiz
id: pf-redirect
question: "`iifname \"lan0\" tcp dport 80 redirect to :8000`. Where does a PC's connection to `198.51.100.10` port 80 go?"
options:
  - text: "To port 8000 on the router, at `lan0`'s address, where it came in"
    correct: true
  - "To `198.51.100.10` port 8000"
  - "To port 8000 on every machine on the LAN"
  - "Nowhere: `redirect` only works for the router's own connections"
explain: "`redirect` is DNAT to the machine itself, to the address of the interface the packet arrived on, which a transparent proxy listens on."
```

```task
id: pf-publish
title: A web server reachable from the internet
goal: |
  In the lab machine, with `nat-lab`'s networks, the router masquerades the LAN and its `forward` chain, in `inet filter`, drops by default. Make `pc2`'s web server, port 80 at `192.168.10.12`, reachable from the internet at the router's address, `198.51.100.2`, port 8080, keeping the `forward` chain's policy, and letting in from the internet nothing else.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/nat-lab; printf "%s\n" "table inet filter {" "chain forward {" "type filter hook forward priority filter; policy drop;" "ct state established,related accept" "iifname lan0 oifname wan0 accept" "}" "}" "table ip nat {" "chain postrouting {" "type nat hook postrouting priority srcnat;" "oifname wan0 masquerade" "}" "}" | nft -f -' >/dev/null 2>&1
hints:
  - 'A chain on `prerouting` in `ip nat`, `type nat hook prerouting priority dstnat`, with `iifname "wan0" tcp dport 8080 dnat to 192.168.10.12:80`.'
  - 'The `forward` chain sees the translated packet; `ct status dnat accept` lets the forward through.'
checks:
  - name: outside reaches pc2's web server at 198.51.100.2:8080
    run: |
      lab run 'ip netns exec outside curl -s -m 2 http://198.51.100.2:8080/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 198.51.100.10"
  - name: forward still drops by default
    run: |
      lab run 'nft list chain inet filter forward | grep -c "policy drop;"'
    expect: "1"
  - name: the LAN still reaches the internet
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://198.51.100.10/ | head -1'
    expect: "outside got GET / HTTP/1.1 from 198.51.100.2"
solution: |
  lab
  sudo nft add chain ip nat prerouting '{ type nat hook prerouting priority dstnat; }'
  sudo nft add rule ip nat prerouting iifname "wan0" tcp dport 8080 dnat to 192.168.10.12:80
  sudo nft add rule inet filter forward ct status dnat accept
```

```task
id: pf-hairpin
title: The public address from the LAN
goal: |
  In the lab machine, with `nat-lab`'s networks, the router forwards its port 8080 on `wan0` to `pc2`'s web server, `192.168.10.12` port 80, and masquerades the LAN. `pc1` must reach that server at the public address too, `http://198.51.100.2:8080/`, while the server goes on seeing the internet's clients by their own addresses.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/nat-lab; printf "%s\n" "table ip nat {" "chain prerouting {" "type nat hook prerouting priority dstnat;" "iifname wan0 tcp dport 8080 dnat to 192.168.10.12:80" "}" "chain postrouting {" "type nat hook postrouting priority srcnat;" "oifname wan0 masquerade" "}" "}" | nft -f -' >/dev/null 2>&1
hints:
  - '`pc1`''s packets come in on `lan0`: the DNAT must match `ip daddr 198.51.100.2` rather than `iifname "wan0"`.'
  - '`pc2` answers `pc1` directly unless the router masquerades those connections: `oifname "lan0" ip saddr 192.168.10.0/24 ct status dnat masquerade` on `postrouting`.'
checks:
  - name: pc1 reaches pc2's server at the public address
    run: |
      lab run 'ip netns exec pc1 curl -s -m 3 http://198.51.100.2:8080/ | head -1'
    match: "pc2 got GET / HTTP/1\\.1 from .*"
  - name: outside still reaches it, seen as itself
    run: |
      lab run 'ip netns exec outside curl -s -m 2 http://198.51.100.2:8080/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 198.51.100.10"
solution: |
  lab
  sudo nft flush chain ip nat prerouting
  sudo nft add rule ip nat prerouting ip daddr 198.51.100.2 tcp dport 8080 dnat to 192.168.10.12:80
  sudo nft add rule ip nat postrouting oifname "lan0" ip saddr 192.168.10.0/24 ct status dnat masquerade
```

```task
id: pf-proxy
title: Every web request to the proxy
goal: |
  In the lab machine, with `nat-lab`'s networks, a proxy runs on the router's port 8000. With `iptables`, send every TCP connection to port 80 that comes in from the LAN, on `lan0`, to that proxy, whatever server it was for. Connections from the internet must not reach it.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/nat-lab; systemd-run -q --unit=nat-proxy /usr/bin/python3 /usr/local/lib/lab/backend proxy 8000; for i in $(seq 50); do [ -n "$(ss -Hltn "sport = :8000")" ] && break; sleep 0.1; done' >/dev/null 2>&1
hints:
  - 'The `nat` table''s `PREROUTING` chain, for what comes in on `-i lan0` with `-p tcp --dport 80`.'
  - '`-j REDIRECT --to-ports 8000` sends it to the router''s own port 8000.'
checks:
  - name: a REDIRECT rule in the nat table
    run: |
      lab run 'iptables -t nat -S PREROUTING | grep -c -- "-i lan0 .*--dport 80 .*-j REDIRECT --to-ports 8000"'
    expect: "1"
  - name: pc1's requests to outside and to the DMZ reach the proxy
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://198.51.100.10/ | head -1; ip netns exec pc1 curl -s -m 2 http://172.16.0.11/ | head -1'
    expect: "proxy got GET / HTTP/1.1 from 192.168.10.11\nproxy got GET / HTTP/1.1 from 192.168.10.11"
  - name: the internet's requests do not
    run: |
      lab run 'ip netns exec outside curl -s -m 2 http://198.51.100.2/ | grep -c proxy'
    expect: "0"
solution: |
  lab
  sudo iptables -t nat -A PREROUTING -i lan0 -p tcp --dport 80 -j REDIRECT --to-ports 8000
```
