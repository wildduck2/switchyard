---
id: connection-tracking
title: "Connection tracking"
summary: "The connection table, changed: TFTP that a stateful firewall breaks and a conntrack helper mends, with an nftables `ct helper` object and the expectation it makes; timeouts for a whole namespace with sysctls and for some flows with a `ct timeout` object; DNS left untracked with `notrack`; a table filled until it drops packets, with `table full, dropping packet`, its `drop` and `early_drop` counters and its size at boot; and a stale entry that keeps a UDP stream on its old NAT target until `conntrack -D` removes it."
minutes: 50
sandbox: { addons: [linux-vm] }
objectives:
  - Say why a protocol that names its next connection in its packets breaks a stateful firewall, and assign a conntrack helper with an nftables `ct helper` object
  - Read a helper's expectations with `conntrack -E expect`, and assign helpers narrowly
  - Change conntrack's timeouts for a namespace with sysctls, and for some flows with a `ct timeout` object
  - Leave traffic untracked with `notrack`, and let it through a stateful firewall
  - Fill the table, read the kernel's message and the `drop` and `early_drop` counters, and size the table at boot
  - Delete a stale entry with `conntrack -D`, so that a changed NAT rule takes effect
sources:
  - title: "conntrack(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/conntrack.8.html
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
  - title: "Linux kernel: Netfilter conntrack sysfs variables"
    url: https://docs.kernel.org/networking/nf_conntrack-sysctl.html
  - title: "nftables wiki: Conntrack helpers"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Conntrack_helpers
  - title: "nftables wiki: Setting packet connection tracking metainformation"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Setting_packet_connection_tracking_metainformation
  - title: "RFC 1350: The TFTP Protocol (Revision 2)"
    url: https://www.rfc-editor.org/rfc/rfc1350.html
resources:
  - title: "Secure use of iptables and connection tracking helpers"
    url: https://home.regit.org/netfilter-en/secure-use-of-helpers/
    kind: article
    note: "Why a helper should be assigned only where it's needed, and what an attacker does with one that isn't."
  - title: "The conntrack-tools user manual"
    url: https://conntrack-tools.netfilter.org/manual.html
    kind: docs
    note: "`conntrack`, and `conntrackd`, which copies the table to a standby firewall so that its connections survive a failover."
---

## The table, changed

*Stateful filtering* read the connection table, and *Masquerading* watched NAT keep its translations in it. This lesson changes it: which protocols it can follow by itself and which need a helper, how long it keeps a flow, which flows it should not keep at all, what it does when it's full, and how to make it forget one flow. Its settings are the kernel's, for the whole machine, so the lesson runs in the virtual machine.

Open a shell in it, and give it a second network to talk to: a namespace `far`, at `10.140.0.2`, joined to the machine, at `10.140.0.1`, by a veth pair, as *Network namespaces* built them:

```console runnable
$ vm

$ sudo ip netns add far

$ sudo ip link add lab0 type veth peer name eth0 netns far

$ sudo ip addr add 10.140.0.1/24 dev lab0; sudo ip link set lab0 up

$ sudo ip -n far addr add 10.140.0.2/24 dev eth0; sudo ip -n far link set eth0 up; sudo ip -n far link set lo up
```

Then the machine's firewall, the stateful one *Stateful filtering* built: accept what belongs to a known connection, and from outside only SSH. Load it in one go, from a file read by **`nft -f`**, so that there's no moment when the policy drops and the rules that let your own connection in aren't there yet:

```console runnable
$ sudo nft -f - <<'EOF'
> table ip lab {
>     chain input {
>         type filter hook input priority filter; policy drop;
>         ct state established,related accept
>         iif "lo" accept
>         tcp dport 22 accept
>     }
> }
> EOF
```

The `vm` shell you are typing in, and every `vm run`, come in over SSH, to port 22; the last rule keeps them. If a mistake ever locks you out, `vm stop` in the node throws all of the machine's changes away.

## A protocol the table can't follow

TFTP, the *trivial* file transfer protocol that machines booting from the network use, is one the table can't follow. Run a server in `far`: **`in.tftpd`**, from the package `tftpd-hpa`, with **`--listen`** to run by itself rather than be started by a super-server for each request, and **`--secure`** to serve only what's in its directory:

```console runnable
$ sudo mkdir -p /srv/tftp; echo 'loaded by TFTP' | sudo tee /srv/tftp/hello.txt
loaded by TFTP

$ sudo ip netns exec far in.tftpd --listen --secure /srv/tftp
```

`curl` speaks TFTP. Fetch the file, giving up after five seconds, while `tcpdump` watches the first two UDP packets on `lab0`; it sees them before the firewall does. **`-q`** keeps its lines short, and `cut` keeps them to the addresses:

```console runnable
$ (sudo timeout 8 tcpdump -i lab0 -n -t -q -c 2 udp > dump.txt 2>/dev/null &); sleep 1; curl -s -m 5 tftp://10.140.0.2/hello.txt; echo "exit $?"; cut -d: -f1 dump.txt
exit 28
IP 10.140.0.1.56120 > 10.140.0.2.69
IP 10.140.0.2.33637 > 10.140.0.1.56120
```

28 is `curl`'s *operation timed out*. Yet the request reached port 69, from port 56120, and an answer came back to 56120: **from port 33637**, not 69. TFTP's RFC has the server answer each request from a new port of its own, the transfer's *identifier*, and keep port 69 for requests. Read the table:

```console runnable
$ sudo conntrack -L -p udp -d 10.140.0.2
udp      17 28 src=10.140.0.1 dst=10.140.0.2 sport=56120 dport=69 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=69 dport=56120 mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

Conntrack expects the reply **from port 69**: that's the reply direction, the original turned around. A packet from 33637 matches no entry, so it is `new`, and the input chain's policy drops it; **`[UNREPLIED]`** says nothing has matched the reply direction yet. The same happens to FTP's data connections, to the voice streams of a SIP call, and to every protocol that says in its packets where its next connection will be. A rule can't read that; a helper can.

## Helpers

A **helper** is a kernel module that reads one protocol's packets for the address and port its next connection will use, and tells conntrack to **expect** that connection. When it arrives, it is **`related`** to the one that announced it, and `ct state established,related accept` lets it in. The kernel's helpers are the `nf_conntrack_` modules:

```console runnable
$ ls /lib/modules/$(uname -r)/kernel/net/netfilter | sed -n 's/^\(nf_conntrack_.*\)\.ko.*/\1/p'
nf_conntrack_amanda
nf_conntrack_broadcast
nf_conntrack_ftp
nf_conntrack_h323
nf_conntrack_irc
nf_conntrack_netbios_ns
nf_conntrack_netlink
nf_conntrack_pptp
nf_conntrack_sane
nf_conntrack_sip
nf_conntrack_snmp
nf_conntrack_tftp
```

Ten are helpers: for Amanda backups, FTP, H.323 and SIP calls, IRC's direct transfers, the NetBIOS name service, PPTP tunnels, SANE scanners, SNMP and TFTP. **`nf_conntrack_netlink`** is the interface the `conntrack` command talks to the kernel through, and **`nf_conntrack_broadcast`** is code that the NetBIOS and SNMP helpers share.

Loading a helper doesn't put it to work. Until Linux 4.7 a loaded helper watched its protocol's port on every connection by itself; the switch for that, **`nf_conntrack_helper`**, was turned off by default in 4.7 and removed in 6.0:

```console runnable
$ sysctl net.netfilter.nf_conntrack_helper
sysctl: cannot stat /proc/sys/net/netfilter/nf_conntrack_helper: No such file or directory
```

Now a rule gives a helper to the connections it chooses. In nftables the helper is an object in a table, a **`ct helper`**, with the helper's name as its **`type`** and its transport protocol. A rule's **`ct helper set`** gives it to a connection on the connection's first packet, while its entry is new: in a `prerouting` chain for connections that come in or pass through, and in an **`output`** chain for the ones this machine starts, which never pass `prerouting`:

```console runnable
$ sudo nft add ct helper ip lab tftp-69 '{ type "tftp" protocol udp; }'

$ sudo nft add chain ip lab output '{ type filter hook output priority filter; }'

$ sudo nft add rule ip lab output udp dport 69 ct helper set tftp-69

$ curl -s -m 5 tftp://10.140.0.2/hello.txt; echo "exit $?"
loaded by TFTP
exit 0
```

The table now holds the object and two chains:

```console runnable
$ sudo nft list table ip lab
table ip lab {
	ct helper tftp-69 {
		type "tftp" protocol udp
		l3proto ip
	}

	chain input {
		type filter hook input priority filter; policy drop;
		ct state established,related accept
		iif "lo" accept
		tcp dport 22 accept
	}

	chain output {
		type filter hook output priority filter; policy accept;
		udp dport 69 ct helper set "tftp-69"
	}
}
```

**`l3proto ip`** is the address family the helper works for, the table's. Adding the object loaded the helper's module, which nothing had asked for before:

```console runnable
$ ls /sys/module | grep '^nf_conntrack'
nf_conntrack
nf_conntrack_netlink
nf_conntrack_tftp
```

And the table of connections holds two entries for the download, where the failed one had one:

```console runnable
$ sudo conntrack -L -p udp 2>/dev/null | grep 10.140
udp      17 28 src=10.140.0.2 dst=10.140.0.1 sport=50396 dport=36481 src=10.140.0.1 dst=10.140.0.2 sport=36481 dport=50396 mark=0 use=1
udp      17 25 src=10.140.0.1 dst=10.140.0.2 sport=56120 dport=69 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=69 dport=56120 mark=0 use=1
udp      17 28 src=10.140.0.1 dst=10.140.0.2 sport=36481 dport=69 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=69 dport=36481 mark=0 helper=tftp use=2
```

Three lines, as the failed request's entry hasn't timed out yet: it's the one from port 56120, with no helper. The download's request, from port 36481, carries **`helper=tftp`**, and is still `[UNREPLIED]`: nothing ever answers from port 69. The other entry is the transfer, a flow of its own. Its original direction starts at the server, from port 50396, because the server's packet was its first; that packet was `related`, and the first rule accepted it. Its later packets, both ways, are `established`. The request's **`use=2`** counts what holds on to the entry: the table, and the transfer, which keeps a pointer to the request it was expected by, its *master*.

## Expectations

What the helper made between the two is an **expectation**: an entry in a second table, for a connection that hasn't started yet. **`conntrack -E expect`** prints them as they come and go; run it for three seconds while `curl` fetches the file again:

```console runnable
$ (sudo timeout 3 conntrack -E expect > expect.txt 2>&1 &); sleep 0.5; curl -s -o /dev/null tftp://10.140.0.2/hello.txt; sleep 3

$ head -n 1 expect.txt
    [NEW] 300 proto=17 src=10.140.0.2 dst=10.140.0.1 sport=0 dport=32788 mask-src=255.255.255.255 mask-dst=255.255.255.255 sport=0 dport=65535 master-src=10.140.0.1 master-dst=10.140.0.2 sport=32788 dport=69 class=0 helper=tftp
```

Read it as the expected connection's first packet: UDP, **`proto=17`**, from `10.140.0.2` to `10.140.0.1` port 32788, for the next **300** seconds. The **`mask-`** fields say which parts must match: every bit of both addresses, every bit of the destination port, `65535`, and none of the source port, `0`, because that's the port the server is about to pick. The **`master-`** fields are the connection it came from, the request to port 69. The first packet that fits starts the related flow and uses the expectation up; the file's next line is its `[DESTROY]`. **`conntrack -L expect`** lists the ones still waiting, which on a quiet machine is none.

## Helpers, narrowly

An expectation is made from what's in a packet, and the packet was written by whoever sent it. An FTP client tells the server, in a `PORT` command, where to connect back to for the data, and the FTP helper reads it and lets that connection in. With the helper on every connection to port 21, anything that can send a `PORT` command through the firewall can open a way in, to an address and port it names, for whatever is at the other end. That's why helpers no longer assign themselves.

So give a helper to the servers that need it, as narrowly as a rule can say, by address as well as port, as the netfilter project's *Secure use of helpers* advises:

```text
udp dport 69 ip daddr 10.140.0.2 ct helper set "tftp-69"
```

Two more things about helpers:

- **They read plain text.** The FTP helper reads `PORT` and `EPRT` commands and the server's `227 Entering Passive Mode` replies. FTP over TLS hides them, and the helper sees nothing; an FTPS server needs its passive ports, a range set in the server, opened by a rule.
- **Behind NAT they must write too.** The address in a `PORT` command from behind a router is a private one. The NAT helpers, `nf_nat_ftp`, `nf_nat_tftp` and the rest, rewrite it as the packet passes.

## Timeouts

*Stateful filtering* read the TCP timeouts: five days for an established connection, two minutes in `TIME_WAIT`. The others:

```console runnable
$ sysctl net.netfilter.nf_conntrack_udp_timeout net.netfilter.nf_conntrack_udp_timeout_stream net.netfilter.nf_conntrack_icmp_timeout net.netfilter.nf_conntrack_generic_timeout
net.netfilter.nf_conntrack_udp_timeout = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 120
net.netfilter.nf_conntrack_icmp_timeout = 30
net.netfilter.nf_conntrack_generic_timeout = 600
```

A UDP flow is kept **30** seconds after its last packet, until it's a **stream**, answered and still busy two seconds after it started: then **120**. A ping is kept 30, and a protocol conntrack has no tracker for, **`generic`**, ten minutes. Each timeout counts from a flow's last packet, and each is the network namespace's own.

A sysctl changes the timeout for every flow of its kind in the namespace, from each one's next packet. Shorten UDP's and send one datagram, to a port where nothing listens:

```console runnable
$ sudo sysctl -w net.netfilter.nf_conntrack_udp_timeout=10
net.netfilter.nf_conntrack_udp_timeout = 10

$ echo x > /dev/udp/10.140.0.2/54; sudo conntrack -L -p udp --dport 54 2>/dev/null
udp      17 9 src=10.140.0.1 dst=10.140.0.2 sport=46937 dport=54 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=54 dport=46937 mark=0 use=1
```

Bash's **`/dev/udp/HOST/PORT`** sends a datagram without any program; `far` answers with an ICMP *port unreachable*, which is `related`, not a reply, so the flow stays `[UNREPLIED]`, with **9** seconds to go. Put the timeout back:

```console runnable
$ sudo sysctl -w net.netfilter.nf_conntrack_udp_timeout=30
net.netfilter.nf_conntrack_udp_timeout = 30
```

Some flows want their own timeouts. DNS is the usual case: a resolver starts a flow for every question, thousands a second on a busy one, and each is done with the answer. A **`ct timeout`** object is a timeout policy, a timeout for each **state** of one protocol; for UDP the states are **`unreplied`** and **`replied`**. A rule's **`ct timeout set`** gives it to a flow on its first packet, like a helper:

```console runnable
$ sudo nft add ct timeout ip lab dns-quick '{ protocol udp; policy = { unreplied : 5, replied : 5 }; }'

$ sudo nft add rule ip lab output udp dport 53 ct timeout set dns-quick

$ echo x > /dev/udp/10.140.0.2/53; echo x > /dev/udp/10.140.0.2/54; sudo conntrack -L -p udp --dport 53 2>/dev/null; sudo conntrack -L -p udp --dport 54 2>/dev/null
udp      17 4 src=10.140.0.1 dst=10.140.0.2 sport=46081 dport=53 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=53 dport=46081 mark=0 use=1
udp      17 8 src=10.140.0.1 dst=10.140.0.2 sport=46937 dport=54 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=54 dport=46937 mark=0 use=1
udp      17 29 src=10.140.0.1 dst=10.140.0.2 sport=52385 dport=54 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=54 dport=52385 mark=0 use=1
```

The flow to port 53 has five seconds, and the new flow to 54 the sysctl's 30. The other flow to 54 is the one sent before, with seconds left of the 10 it was given: putting the sysctl back changed nothing for it, as it has had no packet since. The object is the machine's to choose by any match a rule can make: a port, an address, an interface.

## Not tracking at all

Shorter is not the cheapest. A **`notrack`** rule tells conntrack to leave a packet alone: no entry, no lookup, nothing to fill the table. It must run before conntrack does, at priority **`raw`**, -300, where conntrack's own hooks are at -200, and it's needed in both directions, since an answer to an untracked question would make an entry of its own. Put a DNS server in `far`, a few lines of Python that send back whatever they're sent, and ask it something with **`nc -u`**:

```console runnable
$ (sudo ip netns exec far python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("10.140.0.2", 53)); [s.sendto(*s.recvfrom(512)) for _ in iter(int, 1)]' &)

$ until sudo ip netns exec far ss -Hlun | grep -q ':53 '; do sleep 0.2; done

$ echo ping | nc -u -w 1 10.140.0.2 53
ping
```

The **`until`** loop waits for **`ss`** to show the server's socket: Python takes a moment to start, and a question sent before it has bound port 53 gets a *port unreachable* instead of an answer. The answer is `established`, and gets in. Now leave both directions untracked, questions going out and answers coming in:

```console runnable
$ sudo nft add chain ip lab raw-out '{ type filter hook output priority raw; }'

$ sudo nft add chain ip lab raw-pre '{ type filter hook prerouting priority raw; }'

$ sudo nft add rule ip lab raw-out udp dport 53 notrack

$ sudo nft add rule ip lab raw-pre udp sport 53 notrack

$ echo ping | nc -u -w 1 10.140.0.2 53; echo "exit $?"
exit 0
```

The question went out and the answer came back, and the input chain dropped it: it's **`untracked`**, neither `established` nor `related`, and the policy drops the rest. A stateful firewall has to say, by itself, what to do with untracked packets:

```console runnable
$ sudo nft add rule ip lab input udp sport 53 ct state untracked accept

$ echo ping | nc -u -w 1 10.140.0.2 53
ping

$ sudo conntrack -L -p udp --dport 53 2>/dev/null | wc -l
0
```

The answers get in, and the table holds nothing for them; the `ct timeout` rule has nothing left to set, as there's no entry. What it costs: for this traffic the firewall is no longer stateful. Any packet from port 53 is accepted, an answer or not, and NAT, which keeps its translations in entries, can't apply to it. A DNS server or resolver taking more flows than the table can hold is where `notrack` belongs.

## When the table is full

The table's size, its hash table's and how full it is:

```console runnable
$ sysctl net.netfilter.nf_conntrack_max net.netfilter.nf_conntrack_buckets net.netfilter.nf_conntrack_count
net.netfilter.nf_conntrack_max = 7680
net.netfilter.nf_conntrack_buckets = 7680
net.netfilter.nf_conntrack_count = 18
```

**`nf_conntrack_buckets`** is the size of the hash table the entries are found by, chosen from the machine's memory at boot: a bucket for every 128 KiB on a machine of up to 1 GiB, as this one is, 65536 on a bigger one and 262144 over 4 GiB, and never under 1024. **`nf_conntrack_max`** is how many entries there may be, the bucket count by default; each entry is in the hash twice, once by each direction, so a full table has two in a bucket on average. **`nf_conntrack_count`** is how many there are now, as `conntrack -C` says: the SSH connection you're typing in, and this lesson's flows that haven't timed out yet. The buckets can only be changed in the machine's first namespace, and the maximum is for all of them.

Make the table small and fill it, first with UDP flows nobody answers: two hundred datagrams to two hundred ports, counting the ones that fail:

```console runnable
$ sudo sysctl -w net.netfilter.nf_conntrack_max=64
net.netfilter.nf_conntrack_max = 64

$ n=0; for p in $(seq 3000 3199); do echo x 2> /dev/null > /dev/udp/10.140.0.2/$p || n=$((n + 1)); done; echo "$n refused"; sudo conntrack -C
138 refused
65
```

The table filled, and 138 of the 200 datagrams never left. A packet the firewall drops on its way out fails the program's send with *Operation not permitted*, `EPERM`, which `echo` would have printed 138 times without **`2> /dev/null`**; `n` counts them instead. The table held 18 entries when it was read, which left room for 46. After that, a new flow needed an old one thrown out, and a full table evicts only an entry it can lose: one not yet **`[ASSURED]`**, which *Stateful filtering* saw a TCP connection become once established and a UDP flow become once it's a stream, or a TCP connection already closing. Every unanswered flow here can be lost, and still most packets were dropped: the kernel looks for one only in eight buckets, the new entry's and the seven after it, and with 64 entries in 7680 buckets it seldom finds one there. `conntrack -C` says the table is full, give or take one: the count also takes in an entry being made for a packet on its way, before the kernel has decided whether there's room for it. **`conntrack -S`** gives the counters, a line for each of the machine's two CPUs:

```console runnable
$ sudo conntrack -S
cpu=0   	found=0 invalid=0 insert=0 insert_failed=0 drop=138 early_drop=16 error=0 search_restart=0 clash_resolve=0 chaintoolong=0
cpu=1   	found=0 invalid=0 insert=0 insert_failed=0 drop=0 early_drop=0 error=0 search_restart=0 clash_resolve=0 chaintoolong=0
```

**`drop`** counts the packets refused for want of room, the 138, and **`early_drop`** the entries thrown out to make some, 16: with the 46 that fitted, the 62 datagrams that went. The loop ran on the first CPU, and the second counted nothing. Now fill the table with connections that matter. A web server in `far`, a wait for its socket as for the DNS server's, and a script that opens 80 connections to it, waits a third of a second for each, says how many it got, and keeps them open for a minute:

```console runnable
$ (sudo ip netns exec far python3 -m http.server -b 10.140.0.2 8080 > /dev/null 2>&1 &)

$ until sudo ip netns exec far ss -Hltn | grep -q ':8080 '; do sleep 0.2; done

$ tee hold.py > /dev/null <<'EOF'
> import os, socket, time
> held, lost = [], 0
> for i in range(80):
>     try:
>         held.append(socket.create_connection(("10.140.0.2", 8080), timeout=0.3))
>     except OSError:
>         lost += 1
> print(len(held), "connected,", lost, "timed out", flush=True)
> if os.fork() == 0:
>     time.sleep(60)
> EOF

$ python3 hold.py
6 connected, 74 timed out
```

**`os.fork()`** leaves a child holding the connections while the prompt comes back. A connection got in only when its first packet, the SYN, found an unanswered UDP flow to evict in those eight buckets; the others' SYNs were dropped, and a SYN is sent again only after a second, by when the script had given up. The kernel says so:

```console runnable
$ sudo dmesg --notime | grep -m 1 'table full'
nf_conntrack: nf_conntrack: table full, dropping packet

$ sudo conntrack -S
cpu=0   	found=0 invalid=0 insert=0 insert_failed=0 drop=159 early_drop=17 error=0 search_restart=0 clash_resolve=0 chaintoolong=0
cpu=1   	found=0 invalid=0 insert=0 insert_failed=0 drop=55 early_drop=5 error=0 search_restart=0 clash_resolve=0 chaintoolong=0
```

Added up over the two CPUs, **`drop`** is 214, 76 more than before: a SYN for each of the 74 connections that timed out, and two packets something else on the machine sent while the table was full. `early_drop` is 22, six more, one for each connection that got in. The message is printed a few times a second at most, however many are dropped, so the counter is the measure. Once the established connections fill the table, nothing in it can be evicted, and every new connection is refused. What helps depends on what filled the table. Normal load wants a larger `nf_conntrack_max`, at a few hundred bytes of memory an entry, with the buckets raised to match. A flood of short flows wants shorter timeouts for them, or `notrack`. Put the size back to its default, the bucket count:

```console runnable
$ sudo sysctl -w net.netfilter.nf_conntrack_max=$(sysctl -n net.netfilter.nf_conntrack_buckets)
net.netfilter.nf_conntrack_max = 7680
```

## Sizing it at boot

The settings go in a file in `/etc/sysctl.d`, as ever, with the catch *Congestion control* met with BBR's: they exist only while `nf_conntrack` is loaded. At boot, `systemd-sysctl` reads `/etc/sysctl.d` before any firewall has loaded it, finds no `net.netfilter` to write to, and logs an error, and the machine starts with the defaults. Load the module first, from **`/etc/modules-load.d`**, which `systemd-modules-load` reads before `systemd-sysctl` runs:

```text
# /etc/modules-load.d/conntrack.conf
nf_conntrack

# /etc/sysctl.d/90-conntrack.conf
net.netfilter.nf_conntrack_max = 262144
```

The buckets can be set at boot too, as the module's option **`hashsize`**, in a file in `/etc/modprobe.d`: `options nf_conntrack hashsize=262144`.

## A stale entry

*Masquerading* found that a `nat` chain sees only a connection's first packet. A UDP flow that never stops, a stream of log lines or a phone's calls, keeps its first packet's translation as long as it flows. Two listeners in `far`, on ports 7001 and 7002, write what they get to two files; a `nat` rule in the machine's `output` sends port 9999 to 7001; and a sender writes a line to port 9999 every second, from one socket, for five minutes:

```console runnable
$ (sudo ip netns exec far nc -klu 7001 > got-7001.txt &); (sudo ip netns exec far nc -klu 7002 > got-7002.txt &)

$ sudo nft add chain ip lab nat-out '{ type nat hook output priority dstnat; }'

$ sudo nft add rule ip lab nat-out udp dport 9999 dnat to 10.140.0.2:7001

$ (bash -c 'exec 3> /dev/udp/10.140.0.2/9999; for i in $(seq 300); do echo tick >&3; sleep 1; done' &)

$ sleep 3; wc -l got-7001.txt got-7002.txt
 4 got-7001.txt
 0 got-7002.txt
 4 total
```

Move the target to 7002, as an administrator would when the old collector goes away:

```console runnable
$ sudo nft flush chain ip lab nat-out; sudo nft add rule ip lab nat-out udp dport 9999 dnat to 10.140.0.2:7002

$ sleep 3; wc -l got-7001.txt got-7002.txt
 7 got-7001.txt
 0 got-7002.txt
 7 total
```

The rule says 7002, and the lines still go to 7001. The entry says why:

```console runnable
$ sudo conntrack -L -p udp --dport 9999
udp      17 29 src=10.140.0.1 dst=10.140.0.2 sport=33384 dport=9999 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=7001 dport=33384 mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

The reply direction expects answers **from 7001**: the translation was made on the flow's first packet, and lives in its entry, which every line refreshes, so it never times out. Delete it. **`--reply-port-src 7001`** picks exactly the flows translated to the old port, whatever they were sent to:

```console runnable
$ sudo conntrack -D -p udp --reply-port-src 7001
udp      17 29 src=10.140.0.1 dst=10.140.0.2 sport=33384 dport=9999 [UNREPLIED] src=10.140.0.2 dst=10.140.0.1 sport=7001 dport=33384 mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been deleted.

$ sleep 3; wc -l got-7001.txt got-7002.txt
 8 got-7001.txt
 3 got-7002.txt
11 total
```

The next line was a first packet again, met the new rule, and went to 7002. `--dport 9999`, the long name **`--orig-port-dst`**, would have picked the flow by where it was sent instead. `conntrack -F` would have worked too, and on a NAT router taken every open connection's translation with it.

## Cleaning up

```console runnable
$ pkill -f 'udp/10.140.0.2/9999'

$ sudo ip netns pids far | sudo xargs kill

$ sudo ip netns del far

$ exit
logout

$ vm stop
```

**`pkill -f`** stops the sender first, matching the text of its command line: it's yours, and it would go on for its five minutes, printing `Network is unreachable` each second once `far` is gone. Killing `far`'s processes stops the TFTP, DNS, web and listening servers, and deleting it takes its end of the veth pair, and so the pair. `vm stop` throws away the rest: the table `lab`, the modules and the settings.

## Check yourself

```quiz
id: ct-tftp
question: "A machine's firewall accepts `ct state established,related` and drops the rest. A TFTP download from it times out, although the request reaches the server and the server answers. Why?"
options:
  - text: "The server answers from a new port, so the answer matches no entry, is `new`, and is dropped"
    correct: true
  - text: "TFTP uses TCP, and the firewall only tracks UDP"
  - text: "The request was `invalid`"
  - text: "Conntrack doesn't track UDP"
explain: "Conntrack expects the reply from port 69. A helper reads the request and expects the answer from any port."
```

```quiz
id: ct-expect
question: "What is a conntrack expectation?"
options:
  - text: "A note, made by a helper from a packet's contents, that a connection is coming between two addresses to a port; the connection that matches it is `related`"
    correct: true
  - text: "An entry waiting for its first reply"
  - text: "A firewall rule a helper adds to nftables"
  - text: "The time a flow has left before it's removed"
explain: "`conntrack -E expect` shows them made and used up; `conntrack -L expect` lists the ones waiting."
```

```quiz
id: ct-assign
question: "On a recent kernel, `nf_conntrack_ftp` is loaded, and active FTP through the firewall still fails. What's missing?"
options:
  - text: "A rule that gives the FTP control connections the helper, with `ct helper set` and a `ct helper` object of type \"ftp\""
    correct: true
  - text: "`net.netfilter.nf_conntrack_helper` set to 1"
  - text: "`nf_nat_ftp`"
  - text: "A rule accepting `ct state new`"
explain: "Helpers stopped assigning themselves in 4.7, and the switch that brought it back was removed in 6.0."
```

```quiz
id: ct-ftps
question: "Why can't the FTP helper help a client through a firewall to an FTPS server, FTP over TLS?"
options:
  - text: "The commands that name the data connection's port are encrypted, so it can't read them"
    correct: true
  - text: "FTPS uses UDP"
  - text: "TLS connections are never tracked"
  - text: "The helper refuses port 990"
explain: "The server's passive port range has to be opened by a rule instead."
```

```quiz
id: ct-timeout
question: "An output chain has `udp dport 53 ct timeout set dns-quick`, an object with `unreplied : 5, replied : 5`. What changes?"
options:
  - text: "DNS flows this machine starts are kept 5 seconds after their last packet; other UDP flows keep the sysctl's timeouts"
    correct: true
  - text: "Every UDP flow is kept 5 seconds"
  - text: "DNS questions time out after 5 seconds"
  - text: "DNS flows already in the table get 5 seconds"
explain: "The object is given to a flow on its first packet, like a helper."
```

```quiz
id: ct-notrack
question: "Rules at priority `raw` mark a DNS server's packets `notrack`, in both directions, and DNS through the server's stateful firewall stops working. Why?"
options:
  - text: "Its packets are `untracked`, neither `new` nor `established`, and the firewall needs a rule that accepts them"
    correct: true
  - text: "`notrack` drops packets"
  - text: "Priority `raw` runs after the filter chain"
  - text: "Untracked packets can't be routed"
explain: "And for that traffic the firewall is now stateless."
```

```quiz
id: ct-full
question: "The table is at `nf_conntrack_max`, and every entry is an established TCP connection. What happens to the next new connection's first packet?"
options:
  - text: "It's dropped, `drop` counts it, and the kernel logs `table full, dropping packet`"
    correct: true
  - text: "The oldest established connection is evicted to make room"
  - text: "It's accepted without an entry"
  - text: "The table grows"
explain: "Only an entry the kernel can lose, one not `[ASSURED]` or a TCP connection closing, is evicted, and `early_drop` counts those."
```

```quiz
id: ct-boot
question: "`/etc/sysctl.d/90-ct.conf` sets `net.netfilter.nf_conntrack_max = 262144`, and after a reboot the maximum is the default. Why, most likely?"
options:
  - text: "`nf_conntrack` wasn't loaded when `sysctl.d` was read; it needs a line in `/etc/modules-load.d`"
    correct: true
  - text: "`sysctl.d` isn't read at boot"
  - text: "The maximum can't be over the bucket count"
  - text: "It must be set in every namespace"
explain: "The `net.netfilter` settings exist only while the module is loaded, and `systemd-modules-load` runs before `systemd-sysctl`."
```

```quiz
id: ct-stale
question: "A `dnat` rule for a stream of UDP log lines is changed to a new collector, and the lines keep going to the old one. Why, and what fixes it?"
options:
  - text: "The translation is in the flow's entry, made on its first packet and refreshed by every line; delete the entry with `conntrack -D`"
    correct: true
  - text: "nftables caches rules; reload it"
  - text: "UDP ignores NAT; use TCP"
  - text: "The old collector answers; stop it"
explain: "`--reply-port-src` or `--reply-src` picks the flows translated to the old target."
```

## The commands

| Command | What it does |
| --- | --- |
| `conntrack -L -p udp --dport N`, `-d ADDR` | Lists the flows that match |
| `conntrack -L expect`, `conntrack -E expect` | Lists the expectations, or prints them as they come and go |
| `conntrack -D -p udp --reply-port-src N` | Deletes the flows translated to port N |
| `conntrack -C`, `conntrack -S` | Counts the entries; the counters for each CPU, such as `drop` and `early_drop` |
| `nft add ct helper T NAME '{ type "tftp" protocol udp; }'` | A helper object; `ct helper set NAME` in a rule gives it to a flow |
| `nft add ct timeout T NAME '{ protocol udp; policy = { ... }; }'` | A timeout policy; `ct timeout set NAME` gives it to a flow |
| `notrack`, in a chain at priority `raw` | Leaves a packet untracked; `ct state untracked` matches it |
| `sysctl net.netfilter.nf_conntrack_max`, `_buckets`, `_count` | The table's size, its hash table's, and how full it is |
| `sysctl net.netfilter.nf_conntrack_udp_timeout` and the rest | The timeouts, for each protocol and state |
| `/etc/modules-load.d/`, `/etc/sysctl.d/` | `nf_conntrack` loaded at boot, before its settings are applied |

```mistakes
- **Expecting a loaded helper to work.** It does nothing until a rule gives it to a connection with `ct helper set`.
- **Giving a helper every connection to its port.** It trusts what the packets say; give it the servers that need it.
- **Setting the helper in `prerouting` for connections the machine starts.** They pass `output`.
- **Leaving one direction tracked.** The answer to an untracked question makes an entry of its own, and it is `new`.
- **Forgetting `untracked` in a stateful firewall.** Untracked packets are neither `established` nor `new`, and the policy drops them.
- **Raising `nf_conntrack_max` in `sysctl.d` alone.** At boot the module isn't loaded yet, and the line fails.
- **Expecting a new NAT rule to move a flow already going.** Delete its entry.
- **Flushing the whole table to fix one flow.** `conntrack -F` takes every translation with it; delete by a filter.
```

## Practice

Run these in the virtual machine. Each setup stops it first, so that the first check boots it. Make the change in a `vm` shell with `sudo`, or from the node with `vm run`, which runs a command as root in the machine.

```task
id: ct-helper
title: TFTP through a stateful firewall
goal: |
  In the virtual machine, a TFTP server in the network namespace `far`, at `10.140.0.2`, serves `boot.txt`, and the machine's firewall, the nftables table `ip lab`, accepts only what belongs to a known connection, and SSH: `curl -s -m 5 tftp://10.140.0.2/boot.txt` times out.

  Make it work with a conntrack helper, not by accepting more, so that the input chain's policy stays `drop`.
setup: |
  vm stop
  vm run 'ip netns add far && ip link add lab0 type veth peer name eth0 netns far && ip addr add 10.140.0.1/24 dev lab0 && ip link set lab0 up && ip -n far addr add 10.140.0.2/24 dev eth0 && ip -n far link set eth0 up && ip -n far link set lo up && mkdir -p /srv/tftp && echo pxe ready > /srv/tftp/boot.txt && ip netns exec far in.tftpd --listen --secure /srv/tftp && nft "add table ip lab; add chain ip lab input { type filter hook input priority filter; policy drop; }; add rule ip lab input ct state established,related accept; add rule ip lab input iif lo accept; add rule ip lab input tcp dport 22 accept"'
hints:
  - 'Watch with `tcpdump -i lab0 -n udp`: which port does the answer come from?'
  - 'A `ct helper` object of type `"tftp"`, and a rule that sets it for `udp dport 69` on the connection''s first packet.'
  - 'The machine starts the connection, so the rule goes in an `output` chain: `nft add ct helper ip lab NAME ''{ type "tftp" protocol udp; }''`, then `... udp dport 69 ct helper set NAME`.'
checks:
  - name: the file arrives, by the tftp helper, and the input policy is still drop
    run: |
      vm run 'curl -s -m 5 tftp://10.140.0.2/boot.txt; conntrack -L -p udp --dport 69 2>/dev/null | grep -o "helper=tftp" | sort -u; nft list chain ip lab input | grep -o "policy drop"'
    expect: |
      pxe ready
      helper=tftp
      policy drop
    timeout: 300
solution: |
  vm run 'nft add ct helper ip lab tftp-69 "{ type \"tftp\" protocol udp; }" && nft add chain ip lab output "{ type filter hook output priority filter; }" && nft add rule ip lab output udp dport 69 ct helper set tftp-69'
```

```task
id: ct-max
title: A bigger table, for good
goal: |
  The virtual machine is to become a busy router. Make its connection table hold 262144 entries, and keep an established TCP connection one day, 86400 seconds, after its last packet rather than five: both from a file in `/etc/sysctl.d`, so that they hold after a reboot.

  The check reboots it.
setup: |
  vm stop
  vm run 'rm -f /etc/sysctl.d/90-conntrack.conf /etc/modules-load.d/conntrack.conf'
hints:
  - '`net.netfilter.nf_conntrack_max` and `net.netfilter.nf_conntrack_tcp_timeout_established`.'
  - 'Both exist only while `nf_conntrack` is loaded, and at boot nothing has loaded it when `/etc/sysctl.d` is read.'
  - 'A line `nf_conntrack` in a file in `/etc/modules-load.d`.'
checks:
  - name: after a reboot, the table holds 262144 and keeps established connections a day
    run: |
      vm reboot && vm run 'sysctl -n net.netfilter.nf_conntrack_max net.netfilter.nf_conntrack_tcp_timeout_established'
    expect: |
      262144
      86400
    timeout: 300
solution: |
  vm run "echo nf_conntrack > /etc/modules-load.d/conntrack.conf && printf '%s\n' 'net.netfilter.nf_conntrack_max = 262144' 'net.netfilter.nf_conntrack_tcp_timeout_established = 86400' > /etc/sysctl.d/90-conntrack.conf && modprobe nf_conntrack && sysctl -p /etc/sysctl.d/90-conntrack.conf"
```

```task
id: ct-flush
title: A stream on its old target
goal: |
  In the virtual machine, `ct-ticker.service` sends a line every second to UDP port 5000 on the loopback, from one socket, and the nftables table `ip relay` sends port 5000 on to a collector. The collector was `127.0.0.1:5001`, which appends what it gets to `/var/tmp/5001.log`, and the rule has just been changed to the new one, `127.0.0.1:5002`, which appends to `/var/tmp/5002.log`. The lines still go to 5001.

  Make them go to 5002, without restarting the sender or changing the rule.
setup: |
  vm stop
  vm run "printf '%s\n' '#!/usr/bin/python3' 'import socket, sys' 'port = int(sys.argv[1])' 's = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)' 's.bind((\"127.0.0.1\", port))' 'with open(\"/var/tmp/%d.log\" % port, \"ab\", 0) as f:' '    while True:' '        f.write(s.recv(512))' > /usr/local/bin/udp-log && printf '%s\n' '#!/bin/bash' 'exec 3> /dev/udp/127.0.0.1/5000' 'while sleep 1; do echo tick >&3; done' > /usr/local/bin/ticker && chmod 755 /usr/local/bin/udp-log /usr/local/bin/ticker && rm -f /var/tmp/5001.log /var/tmp/5002.log"
  vm run 'nft "add table ip relay; add chain ip relay collector { type nat hook output priority dstnat; }; add rule ip relay collector udp dport 5000 dnat to 127.0.0.1:5001" && systemd-run -q --unit ct-5001 /usr/local/bin/udp-log 5001 && systemd-run -q --unit ct-5002 /usr/local/bin/udp-log 5002 && systemd-run -q --unit ct-ticker /usr/local/bin/ticker && i=0 && until [ -s /var/tmp/5001.log ] || [ $i -ge 20 ]; do sleep 1; i=$((i+1)); done && nft flush chain ip relay collector && nft add rule ip relay collector udp dport 5000 dnat to 127.0.0.1:5002'
hints:
  - '`conntrack -L -p udp --dport 5000`: where does the reply direction expect answers from?'
  - 'A `nat` rule sees only a flow''s first packet, and a flow refreshed every second never times out.'
  - '`conntrack -D` takes the same filters as `-L`; `--reply-port-src 5001` picks the flows translated to 5001.'
checks:
  - name: the lines reach 5002, and the rule and the sender are as they were
    run: |
      vm run 'i=0; until [ -s /var/tmp/5002.log ] || [ $i -ge 10 ]; do sleep 1; i=$((i+1)); done; head -n 1 /var/tmp/5002.log; nft list chain ip relay collector | grep -o "dnat to 127.0.0.1:5002"; systemctl is-active ct-ticker'
    expect: |
      tick
      dnat to 127.0.0.1:5002
      active
    timeout: 300
solution: |
  vm run 'conntrack -L -p udp --dport 5000'
  vm run 'conntrack -D -p udp --reply-port-src 5001'
```
