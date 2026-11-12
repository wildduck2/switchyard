---
id: stateful-filtering
title: "Stateful filtering"
summary: "Connection tracking: the table of flows netfilter keeps once a rule needs it, read with `conntrack -L` and its original and reply directions, `[UNREPLIED]` and `[ASSURED]`, its timeouts, `conntrack -E` for events as they happen and `conntrack -D` to forget a flow; `ct state` with `new`, `established`, `related` and `invalid`; then a host firewall that drops by default: the loopback, replies, ICMP and the ICMPv6 that IPv6 cannot work without, SSH and the web for all and the admin page for one, and a forward chain that lets the LAN reach the DMZ and nothing back."
minutes: 50
objectives:
  - Say what connection tracking records about a flow, and read its table with `conntrack -L` and its events with `conntrack -E`
  - Match a packet's place in its connection with `ct state`, and say what `new`, `established`, `related` and `invalid` mean
  - Build a default-drop firewall for a host that lets replies, the loopback and the needed ICMP and ICMPv6 through
  - Filter routed traffic so that one network starts connections to another and not the reverse
sources:
  - title: "conntrack(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/conntrack.8.html
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
  - title: "nftables wiki: Matching connection tracking stateful metainformation"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation
  - title: "nftables wiki: Simple ruleset for a server"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Simple_ruleset_for_a_server
resources:
  - title: "RFC 4890: Recommendations for Filtering ICMPv6 Messages in Firewalls"
    url: https://www.rfc-editor.org/rfc/rfc4890
    kind: spec
    note: "Which ICMPv6 types a firewall must let through for IPv6 to work, and which it may drop."
  - title: "The conntrack-tools user manual"
    url: https://conntrack-tools.netfilter.org/manual.html
    kind: guide
    note: "The `conntrack` command and `conntrackd`, which keeps two firewalls' tables in step."
  - title: "Linux kernel: Netfilter conntrack sysfs variables"
    url: https://docs.kernel.org/networking/nf_conntrack-sysctl.html
    kind: reference
    note: "Every `net.netfilter.nf_conntrack_*` setting: the table's size and each protocol's timeouts."
---

## A table of connections

Start the lab machine and its networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/fw-lab
```

A rule that looks at one packet at a time cannot tell a reply from a stranger's packet: both are a packet from port 80 to some high port. **Connection tracking**, *conntrack*, gives netfilter a memory. It keeps a table of every **flow**, a TCP connection, a UDP exchange or a ping, by its addresses, ports and protocol, and tells each packet's rules where it stands in its flow.

**`conntrack -L`** lists the table. Visit the web server, and list it:

```console runnable
$ sudo ip netns exec pc1 curl -s -o /dev/null http://192.168.10.1/

$ sudo conntrack -L
conntrack v1.4.9 (conntrack-tools): 0 flow entries have been shown.
```

The table is empty: a network namespace tracks connections only once a rule there needs it, as a `ct` match or NAT does. Make a table with one such rule, visit again, and list the flows `pc1` started, with **`-s`** for their source:

```console runnable
$ sudo nft add table inet filter

$ sudo nft add chain inet filter input '{ type filter hook input priority filter; }'

$ sudo nft add rule inet filter input ct state established,related accept

$ sudo ip netns exec pc1 curl -s -o /dev/null http://192.168.10.1/

$ sudo ip netns exec pc1 ping -c 1 172.16.0.10 > /dev/null

$ sudo conntrack -L -s 192.168.10.11
icmp     1 29 src=192.168.10.11 dst=172.16.0.10 type=8 code=0 id=335 src=172.16.0.10 dst=192.168.10.11 type=0 code=0 id=335 mark=0 use=1
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=192.168.10.1 sport=54420 dport=80 src=192.168.10.1 dst=192.168.10.11 sport=80 dport=54420 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 2 flow entries have been shown.
```

Each line is one flow:

- **`tcp 6`**: the protocol, by name and number.
- **`119`**: seconds until the entry goes, unless another packet comes; each packet sets it again.
- **`TIME_WAIT`**: the TCP state conntrack follows. The connection closed, and the entry waits two minutes for stray packets.
- The first **`src= dst= sport= dport=`** is the **original** direction, as the first packet went: from the port `pc1` picked for the connection to `lab1`'s port 80.
- The second is the **reply** direction, what a reply looks like: from 80 back to `pc1`'s port. A packet that fits it is a reply. NAT changes this half, as the next module shows.
- **`[ASSURED]`**: traffic went both ways, so the entry is kept even when the table fills up. **`[UNREPLIED]`** is its opposite: no reply has been seen yet.
- The ping is a flow too, with its ICMP type, `8` for a request, and the `0` it expects back, matched by its `id`. It was routed to `web`, and `lab1` tracked it all the same.

**`-p`**, **`-d`**, **`--dport`** and others filter the list too, and **`conntrack -C`** counts the entries. The table has a size, **`net.netfilter.nf_conntrack_max`**: when it is full, new connections are dropped, which a busy server may have to raise:

```console runnable
$ sudo conntrack -L -p tcp --dport 80
tcp      6 119 TIME_WAIT src=192.168.10.11 dst=192.168.10.1 sport=54420 dport=80 src=192.168.10.1 dst=192.168.10.11 sport=80 dport=54420 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.

$ sudo conntrack -C
2

$ sysctl net.netfilter.nf_conntrack_max net.netfilter.nf_conntrack_tcp_timeout_established
net.netfilter.nf_conntrack_max = 65536
net.netfilter.nf_conntrack_tcp_timeout_established = 432000
```

An established TCP connection is kept five days after its last packet, 432000 seconds; a closed one two minutes.

## Events

**`conntrack -E`** prints each change to the table as it happens. Run it in the background for three seconds, under `timeout`, writing to a file, while `pc2` fetches the admin page; the parentheses keep the shell from announcing the background job. Then read the file:

```console runnable
$ (sudo timeout 3 conntrack -E -p tcp > events.txt 2>&1 &); sleep 0.5; sudo ip netns exec pc2 curl -s -o /dev/null http://192.168.10.1:8080/; sleep 3

$ cat events.txt
    [NEW] tcp      6 120 SYN_SENT src=192.168.10.12 dst=192.168.10.1 sport=44680 dport=8080 [UNREPLIED] src=192.168.10.1 dst=192.168.10.12 sport=8080 dport=44680
 [UPDATE] tcp      6 60 SYN_RECV src=192.168.10.12 dst=192.168.10.1 sport=44680 dport=8080 src=192.168.10.1 dst=192.168.10.12 sport=8080 dport=44680
 [UPDATE] tcp      6 432000 ESTABLISHED src=192.168.10.12 dst=192.168.10.1 sport=44680 dport=8080 src=192.168.10.1 dst=192.168.10.12 sport=8080 dport=44680 [ASSURED]
 [UPDATE] tcp      6 120 FIN_WAIT src=192.168.10.12 dst=192.168.10.1 sport=44680 dport=8080 src=192.168.10.1 dst=192.168.10.12 sport=8080 dport=44680 [ASSURED]
 [UPDATE] tcp      6 30 LAST_ACK src=192.168.10.12 dst=192.168.10.1 sport=44680 dport=8080 src=192.168.10.1 dst=192.168.10.12 sport=8080 dport=44680 [ASSURED]
 [UPDATE] tcp      6 120 TIME_WAIT src=192.168.10.12 dst=192.168.10.1 sport=44680 dport=8080 src=192.168.10.1 dst=192.168.10.12 sport=8080 dport=44680 [ASSURED]
conntrack v1.4.9 (conntrack-tools): 6 flow events have been shown.
```

The connection's whole life: the client's SYN made a **`[NEW]`** entry, `[UNREPLIED]`; the server's SYN-ACK moved it to `SYN_RECV`, and the client's ACK to `ESTABLISHED`, `[ASSURED]`; then the closing FINs, and `TIME_WAIT`. Each state has its own timeout.

**`conntrack -D`** deletes entries, with the same filters as `-L`. The next packet of a deleted flow is no longer part of a known connection, which matters when a new rule should cut off a connection already open:

```console runnable
$ sudo conntrack -D -s 192.168.10.12
tcp      6 116 TIME_WAIT src=192.168.10.12 dst=192.168.10.1 sport=44680 dport=8080 src=192.168.10.1 dst=192.168.10.12 sport=8080 dport=44680 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been deleted.
```

## ct state

**`ct state`** matches what conntrack decided about a packet:

- **`new`**: it starts a flow conntrack has not seen, such as a SYN.
- **`established`**: it belongs to a flow that has seen packets both ways, or is the reply that makes it so.
- **`related`**: it starts something a known flow caused, such as the ICMP *port unreachable* or *fragmentation needed* about a connection, or, with a helper, an FTP data connection.
- **`invalid`**: it fits no flow and can start none, such as a FIN for a connection conntrack does not know. A stray ACK is not one: with **`net.netfilter.nf_conntrack_tcp_loose`** at 1, the default, conntrack picks a connection up in the middle, and the first of its packets it sees is `new`, as the next packet of a deleted flow is.
- **`untracked`**: a rule at `raw` told conntrack to leave it alone, with `notrack`.

`ct state established,related accept`, early in a chain, lets every reply through with one rule, so the rules after it need only say which **new** connections are allowed.

## A host that drops by default

A firewall for a host lets in what it serves and nothing else. Write it as a file, starting with its own `flush ruleset`:

```sh runnable
cat > host.nft <<'EOF'
flush ruleset

table inet filter {
  chain input {
    type filter hook input priority filter; policy drop;
    iif lo accept
    ct state established,related accept
    ct state invalid drop
    meta l4proto icmp accept
    meta l4proto ipv6-icmp accept
    tcp dport { 22, 80 } accept
    ip saddr 192.168.10.11 tcp dport 8080 accept
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
  }
  chain output {
    type filter hook output priority filter; policy accept;
  }
}
EOF
```

```console runnable
$ sudo nft -f host.nft
```

Line by line:

- **`policy drop`**: whatever no rule accepts is dropped, so a service started later stays closed until a rule opens it.
- **`iif lo accept`**: the loopback, the machine talking to itself, such as its resolver on `127.0.0.53`. **`iif`** matches the interface by its index, which is faster than **`iifname`**'s name and fine for `lo`, which always exists.
- **`ct state established,related accept`**: every reply, and the ICMP errors about connections.
- **`ct state invalid drop`**: what fits no connection.
- **`meta l4proto icmp accept`** and **`ipv6-icmp`**: pings, and the ICMP errors that, among other things, tell a sender to send smaller packets.
- **`tcp dport { 22, 80 } accept`**: SSH and the web, for new connections from anyone. The braces are a set, the next lesson's subject.
- The admin page, for `pc1` alone.
- **`forward`** drops everything: `lab1` stops routing.
- **`output`** accepts everything the machine sends. Its replies would pass anyway, as `established`.

Try each service from each PC:

```console runnable
$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1/ | head -1
lab1 got GET / HTTP/1.1 from 192.168.10.12

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (28) Connection timed out after 2002 milliseconds

$ sudo ip netns exec pc1 curl -sS -m 2 http://172.16.0.10/ | head -1
curl: (28) Connection timed out after 2002 milliseconds

$ curl -s http://127.0.0.1/ | head -1
lab1 got GET / HTTP/1.1 from 127.0.0.1
```

`pc2` meets the policy at the admin page, and `pc1` meets `forward`'s on its way to `web`. The machine still reaches itself.

## ICMPv6 is not optional

The table is `inet`, so its rules cover IPv6 too: `pc2` reaches SSH on `lab1`'s IPv6 address. **`ssh -o BatchMode=yes`** never asks for a password, so it stops at the login; reaching it is what counts:

```console runnable
$ sudo ip netns exec pc2 ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o LogLevel=ERROR nobody@fd00:10::1 true
nobody@fd00:10::1: Permission denied (publickey,password).
```

IPv6 has no ARP: a machine finds its neighbours' link addresses with ICMPv6 **neighbor solicitations** and **advertisements**, and learns its routers from **router advertisements**. Drop ICMPv6, and IPv6 stops as soon as the neighbours' cached addresses run out. Take out the ICMPv6 rule, have `pc2` forget its neighbours, and try again:

```console runnable
$ sudo nft -a list chain inet filter input | grep ipv6-icmp
		meta l4proto ipv6-icmp accept # handle 8

$ sudo nft delete rule inet filter input handle 8

$ sudo ip -n pc2 neigh flush all

$ sudo ip netns exec pc2 ssh -o BatchMode=yes -o ConnectTimeout=3 -o StrictHostKeyChecking=no -o LogLevel=ERROR nobody@fd00:10::1 true
ssh: connect to host fd00:10::1 port 22: Connection timed out
```

`pc2` asked who has `fd00:10::1`, and `lab1` dropped the question, so the SYN was never sent; port 22 is open all the while. A firewall can be stricter about ICMPv6, as RFC 4890 sets out, but neighbor discovery always has to pass. Put the rule back by loading the file again, and the address answers:

```console runnable
$ sudo nft -f host.nft

$ sudo ip netns exec pc2 ssh -o BatchMode=yes -o ConnectTimeout=3 -o StrictHostKeyChecking=no -o LogLevel=ERROR nobody@fd00:10::1 true
nobody@fd00:10::1: Permission denied (publickey,password).
```

## Through the machine, one way

A `forward` chain filters routed traffic the same way: replies through, and only the new connections allowed. Let the LAN reach `web` on port 80, and nothing reach the LAN from the DMZ. The rules go before the policy's drop, at the chain's end:

```console runnable
$ sudo nft add rule inet filter forward ct state established,related accept

$ sudo nft add rule inet filter forward iifname lan0 oifname dmz0 tcp dport 80 accept

$ sudo ip netns exec pc1 curl -sS -m 2 http://172.16.0.10/ | head -1
web got GET / HTTP/1.1 from 192.168.10.11

$ sudo ip netns exec web ping -c 1 -W 2 192.168.10.11 | tail -2
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo conntrack -L -p tcp -d 172.16.0.10
tcp      6 117 TIME_WAIT src=192.168.10.11 dst=172.16.0.10 sport=55192 dport=80 src=172.16.0.10 dst=192.168.10.11 sport=80 dport=55192 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

`pc1`'s connection was **new** going in, from `lan0` to `dmz0`, and its replies were **established**. `web`'s ping was new and came from `dmz0`, so no rule took it: a server broken into in the DMZ cannot use `lab1` to reach the LAN. It left no entry either, as conntrack keeps a flow only once its first packet has passed every hook. Clear the ruleset:

```console runnable
$ sudo nft flush ruleset

$ exit
logout
```

```mistakes
- **`policy drop` before the SSH rule, over SSH.** The next packet of your own session is dropped; load the whole ruleset at once from a file, with the SSH rule and `established` in it.
- **No `ct state established,related accept`.** Replies to the machine's own connections, its DNS lookups among them, are dropped as new.
- **Forgetting `iif lo`.** Programs on the machine that talk over `127.0.0.1`, its resolver among them, stop working.
- **Dropping all ICMPv6.** Neighbor discovery is ICMPv6; IPv6 stops once the neighbour caches empty.
- **Dropping all ICMP.** The *fragmentation needed* errors stop, and connections that send large packets hang.
- **Writing the `forward` rules on `input`.** Routed traffic never passes `input`.
- **Expecting a new drop rule to cut off an open connection.** Its packets are `established`, accepted above; `conntrack -D` makes them start again as new.
- **Reading an empty `conntrack -L` as no traffic.** A namespace tracks only once a rule needs it; until then the table stays empty.
```

```quiz
id: sf-reply
question: "In `conntrack -L`, a line has `src=192.168.10.11 dst=192.168.10.1 sport=57344 dport=80` and then `src=192.168.10.1 dst=192.168.10.11 sport=80 dport=57344`. What is the second half?"
options:
  - text: "The reply direction: what a reply to the connection looks like"
    correct: true
  - "A second connection, from the server"
  - "The NAT table's copy"
  - "The connection after it closed"
explain: "Each entry has the original direction, as the first packet went, and the reply direction; a packet that fits the reply direction is a reply."
```

```quiz
id: sf-unreplied
question: "A flow in `conntrack -L` shows `[UNREPLIED]`. What does that say?"
options:
  - text: "Packets went one way only: nothing answered yet"
    correct: true
  - "The firewall rejected the flow"
  - "The flow is closed and waiting to go"
  - "The flow is kept when the table is full"
explain: "`[UNREPLIED]` is a flow with no reply seen; `[ASSURED]`, its opposite, is one that saw traffic both ways."
```

```quiz
id: sf-empty
question: "In a fresh network namespace with no rules, `conntrack -L` lists nothing, though connections come and go. Why?"
options:
  - text: "The namespace tracks connections only once a rule needs it, such as a `ct state` match"
    correct: true
  - "conntrack only lists closed flows"
  - "`conntrack -L` needs `-p tcp`"
  - "Connections to local addresses are never tracked"
explain: "The kernel starts tracking in a namespace when something there asks for it: a `ct` expression, NAT, or an iptables `conntrack` match."
```

```quiz
id: sf-states
question: "Which `ct state` is the first SYN of a connection the machine has not seen?"
options:
  - text: "`new`"
    correct: true
  - "`established`"
  - "`related`"
  - "`invalid`"
explain: "`new` starts a flow; the reply makes it `established`; `related` starts something a known flow caused; `invalid` fits no flow."
```

```quiz
id: sf-related
question: "Which packet is `related` rather than `established`?"
options:
  - text: "An ICMP *port unreachable* about a UDP packet the machine sent"
    correct: true
  - "The server's SYN-ACK"
  - "A second request on the same HTTP connection"
  - "A SYN from a new client"
explain: "An ICMP error belongs to no flow of its own, but is about a known one, so conntrack calls it `related`."
```

```quiz
id: sf-lo
question: "A host's `input` chain has `policy drop` and accepts only `established,related` and port 22. Which breaks?"
options:
  - text: "Programs on the host that talk to each other over `127.0.0.1`, such as its own resolver"
    correct: true
  - "Its outgoing DNS lookups to a remote server"
  - "SSH logins to it"
  - "Nothing"
explain: "A new connection to a local port over `lo` meets the `input` chain like any other; `iif lo accept` lets the machine talk to itself."
```

```quiz
id: sf-icmpv6
question: "A firewall drops all ICMPv6 on `input`. What stops working on IPv6?"
options:
  - text: "Finding neighbours: neighbor solicitations and advertisements are ICMPv6, so nothing reaches the machine once caches expire"
    correct: true
  - "Only ping"
  - "Nothing: IPv6 uses ARP like IPv4"
  - "Only DNS over IPv6"
explain: "IPv6 has no ARP; neighbor discovery and router advertisements are ICMPv6, which a firewall must let through."
```

```quiz
id: sf-forward-oneway
question: "`forward` has `policy drop`, `ct state established,related accept` and `iifname lan0 oifname dmz0 tcp dport 80 accept`. Can `web` in the DMZ open a connection to a PC on the LAN?"
options:
  - text: "No: its first packet is `new` and comes in on `dmz0`, which no rule accepts"
    correct: true
  - "Yes: replies are accepted"
  - "Yes, on port 80"
  - "Only if the PC connected to it first, at any time"
explain: "Only replies to connections the LAN started are `established`; anything `web` starts is new, from the wrong side."
```

```task
id: sf-host
title: A host closed by default
goal: |
  In the lab machine, with `fw-lab`'s networks, give `lab1` a firewall whose `input` chain drops by default. Let in: the machine's own loopback traffic, replies to its connections, ping, SSH and the web server on port 80 from anyone, and the admin page on port 8080 from `pc1`, at `192.168.10.11`, alone. IPv6 must keep working, and the table must be of the family that sees it.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'A table `inet` sees both IPv4 and IPv6; its `input` chain gets `policy drop`.'
  - '`iif lo accept`, `ct state established,related accept`, then the ICMP, ICMPv6 and port rules.'
  - 'Written as a file with `flush ruleset` first and loaded with `sudo nft -f`, it goes in all at once.'
checks:
  - name: input drops by default
    run: |
      lab run 'nft list ruleset | grep -c "hook input priority filter; policy drop;"'
    expect: "1"
  - name: SSH and the web are open, over IPv4 and IPv6
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1/ | head -1; ip -n pc2 neigh flush all; ip netns exec pc2 nc -z -w 3 fd00:10::1 22 && echo ssh6 open'
    expect: "lab1 got GET / HTTP/1.1 from 192.168.10.12\nssh6 open"
  - name: the admin page is pc1's alone, and anything else is dropped
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1; ip netns exec pc2 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin; systemd-run -q --unit=fw-extra /usr/bin/python3 /usr/local/lib/lab/backend extra 9090; for i in $(seq 50); do [ -n "$(ss -Hltn "sport = :9090")" ] && break; sleep 0.1; done; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:9090/ | grep -c extra; systemctl stop fw-extra'
    expect: "admin got GET / HTTP/1.1 from 192.168.10.11\n0\n0"
  - name: ping, replies and the loopback work
    run: |
      lab run 'ip netns exec pc2 ping -c 1 -W 2 192.168.10.1 >/dev/null && echo ping; curl -s -m 2 http://127.0.0.1/ | head -1; curl -s -m 2 http://172.16.0.10/ | head -1'
    expect: "ping\nlab1 got GET / HTTP/1.1 from 127.0.0.1\nweb got GET / HTTP/1.1 from 172.16.0.1"
solution: |
  lab
  printf '%s\n' 'flush ruleset' 'table inet filter {' 'chain input {' 'type filter hook input priority filter; policy drop;' 'iif lo accept' 'ct state established,related accept' 'ct state invalid drop' 'meta l4proto { icmp, ipv6-icmp } accept' 'tcp dport { 22, 80 } accept' 'ip saddr 192.168.10.11 tcp dport 8080 accept' '}' '}' > host.nft
  sudo nft -f host.nft
```

```task
id: sf-oneway
title: The LAN reaches the DMZ, not the reverse
goal: |
  In the lab machine, with `fw-lab`'s networks, make `lab1` route only what the LAN starts toward the DMZ's web server: a `forward` chain that drops by default, lets the LAN on `lan0` open connections to port 80 on the DMZ on `dmz0`, and lets their replies back. Nothing the DMZ starts may reach the LAN, and the LAN may reach no other port in the DMZ.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; systemd-run -q --unit=fw-web2 -p NetworkNamespacePath=/run/netns/web /usr/bin/python3 /usr/local/lib/lab/backend web 8000; for i in $(seq 50); do [ -n "$(ip netns exec web ss -Hltn "sport = :8000")" ] && break; sleep 0.1; done' >/dev/null 2>&1
hints:
  - 'A chain on `forward` with `policy drop` in an `inet` table of your own.'
  - '`ct state established,related accept` lets replies through both ways.'
  - '`iifname lan0 oifname dmz0 tcp dport 80 accept` lets the LAN start connections to the web.'
checks:
  - name: forward drops by default
    run: |
      lab run 'nft list ruleset | grep -c "hook forward priority filter; policy drop;"'
    expect: "1"
  - name: pc1 reaches the DMZ's web server
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://172.16.0.10/ | head -1'
    expect: "web got GET / HTTP/1.1 from 192.168.10.11"
  - name: no other port in the DMZ, and nothing from the DMZ
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://172.16.0.10:8000/ | grep -c web; ip netns exec web ping -c 1 -W 2 192.168.10.11 >/dev/null && echo reached || echo not reached'
    expect: "0\nnot reached"
solution: |
  lab
  sudo nft add table inet filter
  sudo nft add chain inet filter forward '{ type filter hook forward priority filter; policy drop; }'
  sudo nft add rule inet filter forward ct state established,related accept
  sudo nft add rule inet filter forward iifname lan0 oifname dmz0 tcp dport 80 accept
```

```task
id: sf-cut-off
title: Cut off a connection already open
goal: |
  In the lab machine, with `fw-lab`'s networks, `pc2`, at `192.168.10.12`, holds a connection open to the admin page on port 8080, which the ruleset in `inet filter` lets through as `established`. Add a rule that keeps `pc2` from port 8080, and make the open connection stop working too, without stopping the admin page.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; printf "%s\n" "table inet filter {" "chain input {" "type filter hook input priority filter;" "ct state established,related accept" "}" "}" | nft -f -; systemd-run -q --unit=fw-hold ip netns exec pc2 sh -c "while :; do printf \"GET / HTTP/1.1\r\nHost: lab1\r\n\r\n\"; sleep 1; done | nc 192.168.10.1 8080 > /run/fw-hold.out"; for i in $(seq 50); do [ -s /run/fw-hold.out ] && break; sleep 0.1; done' >/dev/null 2>&1
hints:
  - 'A rule after `established` never sees the open connection''s packets: put the drop before it, or delete the connection''s conntrack entry.'
  - '`sudo nft insert rule inet filter input ip saddr 192.168.10.12 tcp dport 8080 drop` puts it first.'
  - '`sudo conntrack -D -s 192.168.10.12` deletes `pc2`''s entries, so its next packet is no longer `established`.'
checks:
  - name: pc2 cannot open a new connection
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin'
    expect: "0"
  - name: the open connection gets no more answers
    run: |
      lab run 'a=$(grep -c "admin got" /run/fw-hold.out); sleep 3; b=$(grep -c "admin got" /run/fw-hold.out); [ "$a" = "$b" ] && echo stopped || echo "still answered"'
    expect: "stopped"
  - name: pc1 still reaches the admin page
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1'
    expect: "admin got GET / HTTP/1.1 from 192.168.10.11"
solution: |
  lab
  sudo nft insert rule inet filter input ip saddr 192.168.10.12 tcp dport 8080 drop
  sudo conntrack -D -s 192.168.10.12
```
