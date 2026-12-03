---
id: design-the-network
title: "Design the network"
summary: "The capstone's office, on the three lab machines: what it needs, what the machines have, an address plan cut from one block with `ipcalc`, the names in `office.test`, every flow the services need, and the plan written down in one file and checked before anything is built."
minutes: 45
objectives:
  - Take stock of the machines a network runs on, their interfaces, addresses, routes and disks, and how they reach one another
  - Cut an address block into subnets with `ipcalc`, and lay out the addresses inside a LAN
  - Choose the names a network needs and say which machine answers for each
  - List every flow the services need, as a firewall will allow it
  - Write the plan down and check it with Python's `ipaddress` before anything is built
sources:
  - title: "ipcalc(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ipcalc.1.html
  - title: "RFC 1918: Address Allocation for Private Internets"
    url: https://www.rfc-editor.org/rfc/rfc1918.html
  - title: "RFC 6761: Special-Use Domain Names"
    url: https://www.rfc-editor.org/rfc/rfc6761.html
  - title: "Python: ipaddress, IPv4/IPv6 manipulation library"
    url: https://docs.python.org/3/library/ipaddress.html
resources:
  - title: "RFC 4632: Classless Inter-domain Routing (CIDR)"
    url: https://www.rfc-editor.org/rfc/rfc4632.html
    kind: reference
    note: "Prefixes, aggregation and why an address block is a power of two in size, from the standard that replaced classes."
  - title: "RFC 1178: Choosing a Name for Your Computer"
    url: https://www.rfc-editor.org/rfc/rfc1178.html
    kind: guide
    note: "An old and still sound case for names that don't describe what a machine does today, and the trouble with ones that do."
---

## The office

This module builds one network from nothing, with what the course has taught: a small office, on the three lab machines. The office wants five things:

1. Its desks get addresses and names without anyone typing them, and reach the internet.
2. Its website, `www.office.test`, is served over HTTPS, from files kept on another machine, with its logs kept there too.
3. Its files and logs are backed up every night, and someone hears about it when a service stops answering.
4. Each machine lets in only the traffic the office needs, and the admins log in only with keys, through a VPN.
5. When something breaks, someone can find it.

Each lesson is one stage of that. This one plans it and builds nothing; *Build the network* gives the desks addresses, names and a way out; *Run the services* puts up the website, its files and its logs; *Secure it* adds the firewalls, the VPN and SSH; *Back it up and watch it* the backups and the checks; and *Fix it* breaks it, one fault at a time, for you to find. Each lesson starts from where the one before ended, made again by a script if the lab was reset in between.

This is where the plan ends up:

```figure office-network
```

## Three machines

Each node's lab machine has a part. `lab1` is **gw**, the office's router, with the desks behind it; `lab2` is **www**, the web server; `lab3` is **ops**, which keeps the files, the logs and the backups. A script, `office-lab`, makes what the office has before anyone has configured anything: the desks plugged into a switch on `gw`, and two disks on `ops`. Boot each machine and run it, in each node's terminal:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab
```

```console runnable node=3
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab
```

A plan starts from what there is. On `gw`, the interfaces and what each has:

```console runnable node=1
$ ip -br link show up
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>
host0@if24       UP             5e:a7:01:d3:2b:9a <BROADCAST,MULTICAST,UP,LOWER_UP>
lan0             UP             52:54:00:00:20:fe <BROADCAST,MULTICAST,UP,LOWER_UP>
pc1@if11         UP             b2:67:af:95:2c:7c <BROADCAST,MULTICAST,UP,LOWER_UP>
pc2@if11         UP             26:4c:9f:e2:4a:5f <BROADCAST,MULTICAST,UP,LOWER_UP>
$ ip -br addr show up
lo               UNKNOWN        127.0.0.1/8 ::1/128
host0@if24       UP             10.200.1.2/24 fe80::5ca7:1ff:fed3:2b9a/64
lan0             UP             fe80::5054:ff:fe00:20fe/64
pc1@if11         UP             fe80::b067:afff:fe95:2c7c/64
pc2@if11         UP             fe80::244c:9fff:fee2:4a5f/64
$ ip route
default via 10.200.1.1 dev host0 proto static
unreachable 10.20.0.0/22
10.200.1.0/24 dev host0 proto kernel scope link src 10.200.1.2
```

`up` leaves out the links that are down, which the kernel makes in every network namespace once a tunnel's module is loaded, and no one configured. `host0` is the machine's one link to the world, the provider's network, `10.200.0.0/16`, with `gw` at `10.200.1.2` and the default route through the node at `.1`. `lan0` is a bridge, the office's switch, up and with no address: nothing on it can reach anything yet. `pc1` and `pc2` are the switch's ends of two cables, and the desks at their other ends are network namespaces:

```console runnable node=1
$ ip -br link show master lan0
pc1@if11         UP             b2:67:af:95:2c:7c <BROADCAST,MULTICAST,UP,LOWER_UP>
pc2@if11         UP             26:4c:9f:e2:4a:5f <BROADCAST,MULTICAST,UP,LOWER_UP>
$ sudo ip netns list
pc2 (id: 2)
pc1 (id: 1)
$ sudo ip -n pc1 -br link show up
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>
enp1s0@if13      UP             52:54:00:00:20:01 <BROADCAST,MULTICAST,UP,LOWER_UP>
$ sudo ip -n pc1 -br addr show up
lo               UNKNOWN        127.0.0.1/8 ::1/128
enp1s0@if13      UP             fe80::5054:ff:fe00:2001/64
```

Each desk has one NIC, `enp1s0` in `pc1`, up, with a MAC address of its own and nothing on it but the IPv6 address every link gets by itself, the `fe80::` one. A desk waits for a DHCP server, as a laptop plugged into an office's socket does.

The last route on `gw` comes from `office-lab`: `unreachable 10.20.0.0/22`, the office's block, which the plan below chooses. The provider's network carries no one's private addresses, and a packet for one of the office's, sent before its route is there, stops here, rather than leaving through the node. Every route the office adds later is narrower, and wins.

`www` and `ops` each have `host0` and no more:

```console runnable node=2
$ ip -br addr show up
lo               UNKNOWN        127.0.0.1/8 ::1/128
host0@if17       UP             10.200.2.2/24 fe80::1c5d:e6ff:fef2:c3e7/64
$ ip route
default via 10.200.2.1 dev host0 proto static
unreachable 10.20.0.0/22
10.200.2.0/24 dev host0 proto kernel scope link src 10.200.2.2
```

`ops` has two disks besides its own, each a `tmpfs` of its own, the way `file-lab` made them in *An NFS server*: an NFS server hands out a handle for each file, and the overlay the machine's own files are on cannot turn one back into the file. On one disk is the office's website as it is today, three files:

```console runnable node=3
$ findmnt -o TARGET,FSTYPE,SIZE /srv/export
TARGET      FSTYPE SIZE
/srv/export tmpfs   64M
$ findmnt -o TARGET,FSTYPE,SIZE /srv/backup
TARGET      FSTYPE SIZE
/srv/backup tmpfs   64M
$ ls -l /srv/export/www
total 12
-rw-r--r-- 1 root root 144 Nov  1 13:14 index.html
-rw-r--r-- 1 root root  24 Nov  1 13:14 robots.txt
-rw-r--r-- 1 root root 112 Nov  1 13:14 team.html
$ cat /srv/export/www/index.html
<!doctype html>
<title>The office</title>
<h1>The office</h1>
<p>Open Monday to Friday, nine to five. See <a href="team.html">the team</a>.</p>
```

The plan for the disks follows from what is on them: `/srv/export` is the one other machines read, and `/srv/backup` the one the backups go to, a disk of its own, so losing one disk doesn't lose both the files and their copies.

The three machines reach one another through the nodes. Each machine's `/etc/hosts` names the others, until the office has a DNS server:

```console runnable node=1
$ cat /etc/hosts
127.0.0.1 localhost
::1 localhost ip6-localhost ip6-loopback
10.200.1.2 lab1
10.200.2.2 lab2
10.200.3.2 lab3
$ ping -c 1 lab3
PING lab3 (10.200.3.2) 56(84) bytes of data.
64 bytes from lab3 (10.200.3.2): icmp_seq=1 ttl=62 time=0.208 ms

--- lab3 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.208/0.208/0.208/0.000 ms
```

`ttl=62` counts the routers on the way back: `ops` sent its answer with 64, and each router takes one off, so two, the node `ops` runs in and the node `gw` runs in. The provider routes between the machines and nothing more: it knows `10.200.0.0/16` and no address of the office's.

## One block, four subnets

The office has `10.20.0.0/22` to use, a private block (RFC 1918's `10.0.0.0/8`) that doesn't overlap the provider's. `ipcalc` says what that is:

```console runnable node=1
$ ipcalc -b 10.20.0.0/22
Address:   10.20.0.0
Netmask:   255.255.252.0 = 22
Wildcard:  0.0.3.255
=>
Network:   10.20.0.0/22
HostMin:   10.20.0.1
HostMax:   10.20.3.254
Broadcast: 10.20.3.255
Hosts/Net: 1022                  Class A, Private Internet
```

1,024 addresses, from `10.20.0.0` to `10.20.3.255`. The office needs a LAN for the desks, and a network for the VPN its admins come in by, and will want more later: a network for guests, servers that move in. Cut the block into four `/24`s:

```console runnable node=1
$ ipcalc -b 10.20.0.0/22 /24 | grep -E "^ [0-9]|^Network"
Network:   10.20.0.0/22
 1.
Network:   10.20.0.0/24
 2.
Network:   10.20.1.0/24
 3.
Network:   10.20.2.0/24
 4.
Network:   10.20.3.0/24
```

A `/24` is bigger than an office of a dozen desks needs, and that is the point: 254 hosts leaves room to grow, and a `/24` is read at a glance, its third number naming its subnet. `10.20.0.x` is the LAN and `10.20.3.x` the VPN, in any log line, with no arithmetic. A tight plan, with each subnet cut to fit, saves addresses the office has plenty of and costs every reader a calculation. The four:

| Subnet | For |
|---|---|
| `10.20.0.0/24` | the LAN, the desks, behind `gw` on `lan0` |
| `10.20.1.0/24` | spare: guests, later |
| `10.20.2.0/24` | spare: servers that move into the office, later |
| `10.20.3.0/24` | the admin VPN, WireGuard, with `gw` as its hub |

The block must not overlap any network the machines already reach. A block that does breaks something without an error: had the office picked `10.200.4.0/22`, every machine would already have a route for it, the provider's, and a packet for the LAN would go to the provider. `ip route get` says where a packet would go today:

```console runnable node=2
$ ip route get 10.200.4.1
10.200.4.1 via 10.200.2.1 dev host0 src 10.200.2.2 uid 1000
    cache
$ ip route get 10.20.0.1
RTNETLINK answers: No route to host
```

`10.200.4.1` would leave through the node, in the provider's `10.200.0.0/16`. `10.20.0.1` is unreachable, as `office-lab`'s route says: nothing in the office's block is anywhere yet, which is what a free block looks like.

## Inside the LAN

A LAN needs a layout as much as a block does, so that an address says what it is:

| Addresses | For |
|---|---|
| `10.20.0.1` | `gw`, the router: the first address, where everyone looks for it |
| `10.20.0.2` to `.99` | fixed addresses, for what others must find: a printer, a NAS |
| `10.20.0.100` to `.199` | the DHCP pool, for the desks |
| `10.20.0.200` to `.254` | spare |

A DHCP pool is a range, not a subnet, and needn't start or end where a prefix does. `ipcalc` turns a range into the prefixes that cover it, which is the quickest proof:

```console runnable node=1
$ ipcalc 10.20.0.100 - 10.20.0.199
deaggregate 10.20.0.100 - 10.20.0.199
10.20.0.100/30
10.20.0.104/29
10.20.0.112/28
10.20.0.128/26
10.20.0.192/29
```

Five prefixes cover the 100 addresses, of four different sizes; nothing about DHCP needs them to be one. The VPN gets one address for each machine, at the number of its lab machine: `gw` `10.20.3.1`, `www` `10.20.3.2` and `ops` `10.20.3.3`, with the rest for the admins' laptops.

## Names

The office's names go in a zone of its own, `office.test`. `.test` is one of the names RFC 6761 keeps out of the public DNS for good, as `example.com` is kept for documentation, so nothing the office calls a machine can ever be someone else's on the internet. A real office would register a domain and use a name under it, such as `office.example.com`.

| Name | Address | Why that address |
|---|---|---|
| `gw.office.test` | `10.20.0.1` | the desks ask `gw` on the LAN |
| `www.office.test` | `10.200.2.2` | the website is on the provider's network, where anyone can reach it |
| `ops.office.test` | `10.200.3.2` | `www` reaches `ops` there |
| `pc1.office.test`, `pc2.office.test` | from DHCP | the desks' names come with their leases |

`gw` will answer for the zone, with `dnsmasq`, as DNS server and DHCP server at once, which is what puts each desk's name in the zone when it takes a lease. Today no machine knows any of these names, and the hosts files only know the lab's:

```console runnable node=2
$ getent hosts www.office.test; echo "exit $?"
exit 2
$ getent hosts lab3
10.200.3.2      lab3
```

`getent` asks what every program asks, through `/etc/nsswitch.conf`: `files`, then `dns`. Exit status 2 is "not found", and nothing printed.

## The traffic

Every service is a flow, from someone to something on a port, and the list of flows is the firewall each machine will have. Writing it now finds what the plan forgot:

| From | To | What | Why |
|---|---|---|---|
| the desks | anywhere | anything, forwarded by `gw` and masqueraded out `host0` | the desks reach the internet |
| the desks | `gw` | UDP 67, UDP and TCP 53 | DHCP and DNS |
| `www`, `ops` | `gw` | UDP and TCP 53 | they look names up in `office.test` |
| anyone | `www` | TCP 443, and 80 to send them to 443 | the website |
| `www` | `ops` | TCP 2049 | NFSv4, the website's files |
| `gw`, `www` | `ops` | TCP 514 | their logs |
| `ops` | `www` | TCP 443 | `ops` checks the website answers |
| `www`, `ops` | `gw` | UDP 51820 | the VPN, to its hub |
| the VPN | every machine | TCP 22 | the admins' SSH, through the VPN only |

What isn't in the table will be refused: SSH from the provider's network, NFS from anyone but `www`, DNS from the internet. And nothing listens for the network on any of the three yet, which is where a firewall should start:

```console runnable node=3
$ sudo ss -Hltnu | awk '{print $1, $5}'
udp 127.0.0.54:53
udp 127.0.0.53%lo:53
tcp 127.0.0.54:53
tcp 127.0.0.53%lo:53
```

systemd-resolved, on two loopback addresses, `127.0.0.53` and `127.0.0.54`, which no other machine can reach, and nothing else: the lab machine boots with every other service off, and the lessons start what they use.

## Write it down

A plan in someone's head is a plan nobody can check. Write it in one file on `gw`, one fact a line, in words a script can read as easily as a person:

```console runnable node=1
$ mkdir -p ~/office
$ cat > ~/office/plan.txt <<'EOF'
> # The office's network. One fact a line: what, then its values
> block     10.20.0.0/22
> subnet    lan     10.20.0.0/24
> subnet    guests  10.20.1.0/24
> subnet    servers 10.20.2.0/24
> subnet    vpn     10.20.3.0/24
> address   gw      10.20.0.1
> pool      lan     10.20.0.100 10.20.0.199
> address   gw-vpn  10.20.3.1
> address   www-vpn 10.20.3.2
> address   ops-vpn 10.20.3.3
> zone      office.test
> name      gw.office.test  10.20.0.1
> name      www.office.test 10.200.2.2
> name      ops.office.test 10.200.3.2
> provider  10.200.0.0/16
> EOF
$ grep -c . ~/office/plan.txt
16
```

Then check it, which is the reason for writing it so a script can read it. Python's `ipaddress` module knows what a network is, and each question a plan must answer is a line or two: every subnet inside the block, no two overlapping, the block clear of the provider's, the gateway and the pool inside the LAN, and each VPN address inside the VPN:

```console runnable node=1
$ cat > ~/office/check-plan.py <<'EOF'
> import ipaddress as ip, itertools, sys
> rows = [l.split() for l in open(sys.argv[1]) if l.strip() and not l.startswith("#")]
> block = ip.ip_network(next(r[1] for r in rows if r[0] == "block"))
> provider = ip.ip_network(next(r[1] for r in rows if r[0] == "provider"))
> subnets = {r[1]: ip.ip_network(r[2]) for r in rows if r[0] == "subnet"}
> addresses = {r[1]: ip.ip_address(r[2]) for r in rows if r[0] == "address"}
> pool = next(r for r in rows if r[0] == "pool")
> ok = True
> def check(what, good):
>     global ok
>     print("ok  " if good else "BAD ", what)
>     ok = ok and good
> check(f"the block, {block}, is clear of the provider's {provider}", not block.overlaps(provider))
> for name, net in subnets.items():
>     check(f"{name} {net} is inside the block", net.subnet_of(block))
> for (a, x), (b, y) in itertools.combinations(subnets.items(), 2):
>     check(f"{a} and {b} don't overlap", not x.overlaps(y))
> lan, vpn = subnets["lan"], subnets["vpn"]
> first, last = ip.ip_address(pool[2]), ip.ip_address(pool[3])
> check(f"gw {addresses['gw']} is in the LAN", addresses["gw"] in lan)
> check(f"the pool {first} to {last} is in the LAN, {int(last) - int(first) + 1} addresses", first in lan and last in lan)
> check("gw is not in the pool", not first <= addresses["gw"] <= last)
> for name in ("gw-vpn", "www-vpn", "ops-vpn"):
>     check(f"{name} {addresses[name]} is in the VPN", addresses[name] in vpn)
> sys.exit(0 if ok else 1)
> EOF
$ python3 ~/office/check-plan.py ~/office/plan.txt; echo "exit $?"
ok   the block, 10.20.0.0/22, is clear of the provider's 10.200.0.0/16
ok   lan 10.20.0.0/24 is inside the block
ok   guests 10.20.1.0/24 is inside the block
ok   servers 10.20.2.0/24 is inside the block
ok   vpn 10.20.3.0/24 is inside the block
ok   lan and guests don't overlap
ok   lan and servers don't overlap
ok   lan and vpn don't overlap
ok   guests and servers don't overlap
ok   guests and vpn don't overlap
ok   servers and vpn don't overlap
ok   gw 10.20.0.1 is in the LAN
ok   the pool 10.20.0.100 to 10.20.0.199 is in the LAN, 100 addresses
ok   gw is not in the pool
ok   gw-vpn 10.20.3.1 is in the VPN
ok   www-vpn 10.20.3.2 is in the VPN
ok   ops-vpn 10.20.3.3 is in the VPN
exit 0
```

Every line is `ok`, and the exit status is 0, which is what lets another script use the check. `ip_network` refuses a network written with host bits set, `10.20.0.1/24` for `10.20.0.0/24`, with a `ValueError`, so a typo in a prefix stops the check before any line prints. `subnet_of` and `overlaps` are the two questions every plan is made of; `in` asks whether an address is in a network, and addresses compare as numbers, which is all a range needs.

A check that has never failed proves nothing. Break a copy of the plan the way plans break, with the VPN moved somewhere that looks free, and run it again:

```console runnable node=1
$ sed 's|^subnet    vpn     10.20.3.0/24$|subnet    vpn     10.20.0.128/25|' ~/office/plan.txt > ~/office/plan-bad.txt
$ python3 ~/office/check-plan.py ~/office/plan-bad.txt; echo "exit $?"
ok   the block, 10.20.0.0/22, is clear of the provider's 10.200.0.0/16
ok   lan 10.20.0.0/24 is inside the block
ok   guests 10.20.1.0/24 is inside the block
ok   servers 10.20.2.0/24 is inside the block
ok   vpn 10.20.0.128/25 is inside the block
ok   lan and guests don't overlap
ok   lan and servers don't overlap
BAD  lan and vpn don't overlap
ok   guests and servers don't overlap
ok   guests and vpn don't overlap
ok   servers and vpn don't overlap
ok   gw 10.20.0.1 is in the LAN
ok   the pool 10.20.0.100 to 10.20.0.199 is in the LAN, 100 addresses
ok   gw is not in the pool
BAD  gw-vpn 10.20.3.1 is in the VPN
BAD  www-vpn 10.20.3.2 is in the VPN
BAD  ops-vpn 10.20.3.3 is in the VPN
exit 1
$ rm ~/office/plan-bad.txt
```

`10.20.0.128/25` is the top half of the LAN, with the upper part of the pool in it, and `ipcalc` would have printed it without a word: each subnet is fine by itself, and only the two together are wrong. The VPN's addresses are now outside the VPN too, which the check says for each of them. `~/office/plan.txt` is the plan the rest of the module builds, and stays on `gw` for the lessons after this one.

```mistakes
- **A block that overlaps a network the machines already reach.** Nothing fails when it's configured; packets for the overlap go where the older, broader route sends them. `ip route get` on each machine, before anything is built, shows whether the block is free.
- **Subnets cut exactly to today's size.** A `/26` for 40 desks is full at 62, and renumbering a LAN is days of work; a `/24` costs nothing in a private block.
- **The router somewhere other than an end of the subnet.** `.1`, or the last host, is where people look; a gateway at `.137` is a support call.
- **The DHCP pool over the fixed addresses.** A printer at `.150` and a pool of `.100` to `.199` give two machines one address, on whatever day the pool reaches it.
- **A made-up public domain for the office's names.** A name you don't own may belong to someone, now or later; use a domain you own, or `.test`, `.example`, `.invalid` or `home.arpa`, which no one ever will.
- **A plan with no list of flows.** The firewall is then written from what breaks, one complaint at a time, and ends up allowing whatever someone asked for.
- **A plan in prose only.** Nothing can check it, and it drifts from the machines; one fact a line can be checked by a script and read by a person.
- **A check that has only ever passed.** Break a copy on purpose; a check that never prints `BAD` may not be checking anything.
```

```quiz
id: dn-overlap
question: "The office could have taken `10.200.4.0/22`. Why is it a bad block on these machines, when `ipcalc` has nothing against it?"
options:
  - text: "Every machine already routes it, inside the provider's `10.200.0.0/16`, so packets for the LAN would go to the provider"
    correct: true
  - "It isn't a private block"
  - "A `/22` can't be cut into `/24`s"
  - "`.4.0` isn't a valid network address for a `/22`"
explain: "`ip route get 10.200.4.1` shows it leaving through the node. A block is only free if no route on any machine already covers it."
```

```quiz
id: dn-unreachable
question: "`ip route` on `www` shows `unreachable 10.20.0.0/22`. What is it for?"
options:
  - text: "A packet for one of the office's addresses, sent before its own route exists, stops on the machine instead of leaving through the node"
    correct: true
  - "It blocks the desks from reaching `www`"
  - "It reserves the block in the provider's routers"
  - "It makes `ip route get` fail for the block forever"
explain: "Any narrower route, such as the VPN's `10.20.3.0/24`, wins over it, so it only catches what nothing else routes."
```

```quiz
id: dn-slash24
question: "Why does the plan give the LAN a `/24` when a `/26` would hold the office's desks?"
options:
  - text: "The block has room to spare, a `/24` leaves room to grow, and an address's third number names its subnet at a glance"
    correct: true
  - "DHCP only works on a `/24`"
  - "A `/26` can't have a gateway"
  - "`dnsmasq` refuses ranges in a smaller subnet"
explain: "Tight subnets save addresses a private block has plenty of, and cost every reader a calculation."
```

```quiz
id: dn-pool
question: "`ipcalc 10.20.0.100 - 10.20.0.199` prints five prefixes. What does that say about the DHCP pool?"
options:
  - text: "Nothing is wrong: a pool is a range of addresses, and needn't line up with a prefix"
    correct: true
  - "The pool must be cut into five pools, one per prefix"
  - "The pool is too big for the LAN"
  - "The pool overlaps the gateway"
explain: "`ipcalc` lists the prefixes that cover the range exactly. A DHCP server takes a first and a last address."
```

```quiz
id: dn-test
question: "Why is the office's zone `office.test` rather than, say, `office.lan`?"
options:
  - text: "`.test` is reserved by RFC 6761 and will never be delegated in the public DNS; `.lan` is not reserved, and could be"
    correct: true
  - "Names under `.lan` can't be used with DHCP"
  - "`dnsmasq` only serves zones under `.test`"
  - "`.lan` is already a public top-level domain"
explain: "A real office would use a domain it owns; for a lab, `.test` is one nobody can ever own."
```

```quiz
id: dn-www-address
question: "Why does `www.office.test` have `www`'s provider address, `10.200.2.2`, and not one in the office's block?"
options:
  - text: "`www` is on the provider's network, where anyone, the desks included, reaches it; it has no address in the office's block"
    correct: true
  - "`dnsmasq` can't serve addresses from `10.20.0.0/22`"
  - "The LAN is full"
  - "HTTPS needs a public address"
explain: "A name's address is wherever the machine answers. Only `gw` has a foot in the LAN."
```

```quiz
id: dn-flows
question: "The traffic table says `www` to `ops`, TCP 2049. What does that one line decide later?"
options:
  - text: "The rule on `ops` that lets NFS in from `www`, and from nobody else"
    correct: true
  - "The port `ops`'s web server listens on"
  - "That `ops` mounts the website from `www`"
  - "The VPN's port"
explain: "Each row is a rule on the machine at the 'to' end; whatever isn't a row is what the firewall refuses."
```

```quiz
id: dn-check-fails
question: "The plan's check prints `ok` for every line. Why break a copy of the plan and run it again?"
options:
  - text: "To see the check fail on a real mistake: a check that has never printed `BAD` may not be checking anything"
    correct: true
  - "Because `python3` caches the first result"
  - "To make the plan's file read-only"
  - "Because `ipaddress` only reports overlaps the second time"
explain: "The overlap in the copy, the VPN on top of the LAN, is one `ipcalc` would have printed without complaint: each subnet is fine alone."
```

## Tasks

These plans are for a second office, in another building, with a block of its own. The checks read your files the way `check-plan.py` reads the office's.

```task
id: dn-branch
title: Cut a branch's block
goal: |
  The branch office has `10.30.0.0/23`. On `lab1`, as `learner`, write `~/branch/subnets.txt` with three lines, each a name and a network with one or more spaces between: `lan` for up to 200 desks, `guests` for up to 50 phones and `vpn` for up to 10 admins. Every network inside the block, none overlapping another.
setup: |
  lab stop
hints:
  - 'A `/24` holds 254 hosts, a `/26` 62 and a `/28` 14.'
  - '`ipcalc -b 10.30.0.0/23 /24` lists the two `/24`s; the second can be cut again with `ipcalc -b 10.30.1.0/24 /26`.'
  - 'A line is `lan 10.30.0.0/24`: the name, then the network, with its host bits zero.'
checks:
  - name: three networks, with the names asked for
    timeout: 120
    run: |
      lab run 'cut -d " " -f 1 /home/learner/branch/subnets.txt | sort | paste -sd " "'
    expect: "guests lan vpn"
  - name: each inside 10.30.0.0/23, none overlapping another, each big enough
    run: |
      lab run 'python3 -' <<'EOF'
      import ipaddress as ip, itertools
      rows = [l.split() for l in open("/home/learner/branch/subnets.txt") if l.strip()]
      nets = {r[0]: ip.ip_network(r[1]) for r in rows}
      block = ip.ip_network("10.30.0.0/23")
      need = {"lan": 200, "guests": 50, "vpn": 10}
      print("inside:", all(n.subnet_of(block) for n in nets.values()))
      print("apart:", not any(x.overlaps(y) for x, y in itertools.combinations(nets.values(), 2)))
      print("big enough:", all(nets[k].num_addresses - 2 >= need[k] for k in need))
      EOF
    expect: |
      inside: True
      apart: True
      big enough: True
solution: |
  lab
  mkdir -p ~/branch
  printf '%s\n' 'lan 10.30.0.0/24' 'guests 10.30.1.0/26' 'vpn 10.30.1.64/28' > ~/branch/subnets.txt
```

```task
id: dn-layout
title: Lay out the branch's LAN
goal: |
  The branch's LAN is `10.30.0.0/24`. On `lab1`, as `learner`, write `~/branch/lan.txt` with three lines: `gateway` and one address, `fixed` and a first and a last address, and `pool` and a first and a last address. The gateway is the LAN's first host address; the fixed range comes after it with room for at least 40; the pool after the fixed range with at least 150; every address a host in the LAN.
setup: |
  lab stop
hints:
  - 'The first host of `10.30.0.0/24` is `10.30.0.1`; `.0` is the network and `.255` the broadcast.'
  - '`fixed 10.30.0.10 10.30.0.59` is 50 addresses, after the gateway.'
  - 'A pool of `10.30.0.100` to `10.30.0.254` is 155 addresses.'
checks:
  - name: the gateway is the LAN's first host
    timeout: 120
    run: |
      lab run 'awk "\$1 == \"gateway\" {print \$2}" /home/learner/branch/lan.txt'
    expect: "10.30.0.1"
  - name: the ranges are in order, apart, hosts in the LAN, and big enough
    run: |
      lab run 'python3 -' <<'EOF'
      import ipaddress as ip
      r = {l.split()[0]: [ip.ip_address(a) for a in l.split()[1:]] for l in open("/home/learner/branch/lan.txt") if l.strip()}
      hosts = set(ip.ip_network("10.30.0.0/24").hosts())
      (g,), (f1, f2), (p1, p2) = r["gateway"], r["fixed"], r["pool"]
      print("hosts:", all(a in hosts for a in (g, f1, f2, p1, p2)))
      print("in order:", g < f1 <= f2 < p1 <= p2)
      print("fixed:", int(f2) - int(f1) + 1 >= 40)
      print("pool:", int(p2) - int(p1) + 1 >= 150)
      EOF
    expect: |
      hosts: True
      in order: True
      fixed: True
      pool: True
solution: |
  lab
  mkdir -p ~/branch
  printf '%s\n' 'gateway 10.30.0.1' 'fixed 10.30.0.10 10.30.0.59' 'pool 10.30.0.100 10.30.0.254' > ~/branch/lan.txt
```

```task
id: dn-fix
title: Mend a plan that fails its check
goal: |
  `~/office/draft.txt` on `lab1` is a plan in `plan.txt`'s format, and `~/office/check-plan.py` is the check from this lesson. The draft fails it. Change the draft so that the check passes, keeping its block, `10.20.0.0/22`, and its LAN, `10.20.0.0/24`.
setup: |
  lab stop
  lab run 'mkdir -p /home/learner/office && cat > /home/learner/office/draft.txt' <<'EOF'
  # a draft
  block     10.20.0.0/22
  subnet    lan     10.20.0.0/24
  subnet    guests  10.20.1.0/24
  subnet    vpn     10.20.0.192/26
  address   gw      10.20.0.1
  pool      lan     10.20.0.100 10.20.1.99
  address   gw-vpn  10.20.0.193
  address   www-vpn 10.20.0.194
  address   ops-vpn 10.20.0.195
  provider  10.200.0.0/16
  EOF
  lab run 'cat > /home/learner/office/check-plan.py' <<'EOF'
  import ipaddress as ip, itertools, sys
  rows = [l.split() for l in open(sys.argv[1]) if l.strip() and not l.startswith("#")]
  block = ip.ip_network(next(r[1] for r in rows if r[0] == "block"))
  provider = ip.ip_network(next(r[1] for r in rows if r[0] == "provider"))
  subnets = {r[1]: ip.ip_network(r[2]) for r in rows if r[0] == "subnet"}
  addresses = {r[1]: ip.ip_address(r[2]) for r in rows if r[0] == "address"}
  pool = next(r for r in rows if r[0] == "pool")
  ok = True
  def check(what, good):
      global ok
      print("ok  " if good else "BAD ", what)
      ok = ok and good
  check(f"the block, {block}, is clear of the provider's {provider}", not block.overlaps(provider))
  for name, net in subnets.items():
      check(f"{name} {net} is inside the block", net.subnet_of(block))
  for (a, x), (b, y) in itertools.combinations(subnets.items(), 2):
      check(f"{a} and {b} don't overlap", not x.overlaps(y))
  lan, vpn = subnets["lan"], subnets["vpn"]
  first, last = ip.ip_address(pool[2]), ip.ip_address(pool[3])
  check(f"gw {addresses['gw']} is in the LAN", addresses["gw"] in lan)
  check(f"the pool {first} to {last} is in the LAN, {int(last) - int(first) + 1} addresses", first in lan and last in lan)
  check("gw is not in the pool", not first <= addresses["gw"] <= last)
  for name in ("gw-vpn", "www-vpn", "ops-vpn"):
      check(f"{name} {addresses[name]} is in the VPN", addresses[name] in vpn)
  sys.exit(0 if ok else 1)
  EOF
  lab run 'chown -R learner:learner /home/learner/office'
hints:
  - 'Run `python3 ~/office/check-plan.py ~/office/draft.txt` and read the `BAD` lines.'
  - 'The VPN needs a subnet of its own, outside the LAN: `10.20.3.0/24` is free in the block, and the three VPN addresses move with it.'
  - 'The pool must end inside the LAN: `10.20.0.199`, say.'
checks:
  - name: the check passes on the draft
    timeout: 120
    run: |
      lab run 'su learner -c "cd && python3 office/check-plan.py office/draft.txt > /dev/null; echo exit \$?"'
    expect: "exit 0"
  - name: the block and the LAN are as they were
    run: |
      lab run 'grep -E "^(block|subnet +lan) " /home/learner/office/draft.txt | tr -s " "'
    expect: |
      block 10.20.0.0/22
      subnet lan 10.20.0.0/24
solution: |
  lab
  sed -i -e 's|10.20.0.192/26$|10.20.3.0/24|' -e 's|10.20.0.193$|10.20.3.1|' -e 's|10.20.0.194$|10.20.3.2|' -e 's|10.20.0.195$|10.20.3.3|' -e 's|10.20.1.99$|10.20.0.199|' ~/office/draft.txt
  python3 ~/office/check-plan.py ~/office/draft.txt
```
