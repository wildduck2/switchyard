---
id: build-the-network
title: "Build the network"
summary: "The plan made real on `gw`: the LAN's address in a networkd file, forwarding that lasts, dnsmasq handing out addresses and answering for `office.test`, the desks taking leases, masquerading out to the provider, and `www` and `ops` asking `gw` for names."
minutes: 50
objectives:
  - Give a router its LAN address in a file that outlasts a reboot
  - Turn forwarding on in a file of its own, and check it took
  - Run dnsmasq as one DHCP and DNS server for a LAN and a zone
  - Masquerade a LAN out of a router with nftables, and prove it from a desk
  - Point other machines at the office's DNS server, and test every name in the plan
sources:
  - title: "systemd.network(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html
  - title: "dnsmasq(8)"
    url: https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html
  - title: "nftables wiki: Performing Network Address Translation"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)
  - title: "sysctl.d(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/sysctl.d.html
resources:
  - title: "Ubuntu Server: Network configuration"
    url: https://documentation.ubuntu.com/server/explanation/networking/configuring-networks/
    kind: guide
    note: "How an Ubuntu server's network is configured, through netplan and the networkd files it writes, which this lesson writes by hand."
  - title: "dnsmasq: setup examples"
    url: https://thekelleys.org.uk/dnsmasq/docs/setup.html
    kind: guide
    note: "dnsmasq's own notes on running it as a LAN's DNS and DHCP server."
---

## Where it starts

The office as *Design the network* left it: the desks on `gw`'s switch, with nothing on it to answer them, and the plan's tables to build from. If the lab has been stopped since, `office-lab` makes the machines again; run it in each node's terminal, which is harmless if they are already as it leaves them:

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

This lesson is `gw`'s, for most of it, in node 1's terminal: the LAN's address, then routing, then DHCP and DNS, then the way out. At the end, `www` and `ops` start asking `gw` for names.

## The LAN's address

`gw` is `10.20.0.1` on `lan0`. `ip addr add` would do it now and lose it at the next boot; the machine's network is systemd-networkd's, as in *Making it last*, and a `.network` file is how an address outlasts a boot:

```console runnable node=1
$ sudo tee /etc/systemd/network/20-lan0.network >/dev/null <<'EOF'
> [Match]
> Name=lan0
>
> [Network]
> Address=10.20.0.1/24
> ConfigureWithoutCarrier=yes
> EOF
$ sudo networkctl reload
$ ip -br addr show lan0
lan0             UP             10.20.0.1/24 fe80::5054:ff:fe00:20fe/64
$ ip route show dev lan0
10.20.0.0/24 proto kernel scope link src 10.20.0.1
```

`ConfigureWithoutCarrier=yes` is for a bridge with no desks plugged in, which has no carrier: without it networkd waits for one before it configures anything. The connected route, `10.20.0.0/24 dev lan0`, comes with the address, and is narrower than `office-lab`'s `unreachable 10.20.0.0/22`, so it wins for the LAN while the rest of the block stays unreachable:

```console runnable node=1
$ ip route get 10.20.0.100
10.20.0.100 dev lan0 src 10.20.0.1 uid 1000
    cache
$ ip route get 10.20.3.1
10.20.3.1 via 10.200.1.1 dev host0 src 10.200.1.2 uid 1000
    cache
```

## Routing

`gw` is the desks' way to everything else, which makes it a router, and a Linux machine routes only with forwarding on:

```console runnable node=1
$ sysctl net.ipv4.ip_forward
net.ipv4.ip_forward = 0
$ grep -rh ip_forward /usr/lib/sysctl.d/ /etc/sysctl.d/ /etc/sysctl.conf
net.ipv4.ip_forward = 0
grep: /etc/sysctl.conf: No such file or directory
```

Off, and a file in `/usr/lib/sysctl.d` says so: the default a stock Ubuntu machine starts with. A file in `/etc/sysctl.d` overrides it, by being read later, and `sysctl -p FILE` applies it now:

```console runnable node=1
$ echo 'net.ipv4.ip_forward = 1' | sudo tee /etc/sysctl.d/90-router.conf
net.ipv4.ip_forward = 1
$ sudo sysctl -p /etc/sysctl.d/90-router.conf
net.ipv4.ip_forward = 1
$ systemd-analyze cat-config sysctl.d | grep ip_forward
net.ipv4.ip_forward = 0
net.ipv4.ip_forward = 1
```

`systemd-analyze cat-config` prints every file in the order systemd-sysctl reads them at boot; the last value for a key wins, and the last is `90-router.conf`'s.

## DHCP and DNS from one server

dnsmasq is a DNS server and a DHCP server in one program, which suits an office: a desk that takes a lease gets its name in the zone with no one typing it. Its own lesson, *dnsmasq*, has the details; here is the office's whole configuration:

```console runnable node=1
$ sudo tee /etc/dnsmasq.d/office.conf >/dev/null <<'EOF'
> # the office's DHCP and DNS: the LAN's addresses, and the names in office.test
> interface=lan0
> interface=host0
> bind-interfaces
> no-resolv
> domain=office.test
> local=/office.test/
> expand-hosts
> dhcp-authoritative
> dhcp-range=lan0,10.20.0.100,10.20.0.199,12h
> dhcp-option=lan0,option:router,10.20.0.1
> dhcp-option=lan0,option:dns-server,10.20.0.1
> host-record=gw.office.test,10.20.0.1
> host-record=www.office.test,10.200.2.2
> host-record=ops.office.test,10.200.3.2
> EOF
$ sudo dnsmasq --test
dnsmasq: syntax check OK.
```

Line by line, from the plan:

- `interface=lan0` and `interface=host0`: answer the desks, and `www` and `ops` on the provider's network. dnsmasq adds the loopback by itself, for `gw`'s own questions. `bind-interfaces` binds each address on those interfaces rather than every address there is, so dnsmasq never answers on one the plan didn't name.
- `no-resolv`: dnsmasq forwards what it can't answer to the servers in `/etc/resolv.conf` by default; the office has no upstream server to give it, so it answers for its zone and nothing else.
- `domain=office.test` and `local=/office.test/`: the zone is `office.test`, and dnsmasq answers for it alone, never forwarding a question about it. `expand-hosts` puts the domain on the bare names from leases and `/etc/hosts`.
- `dhcp-authoritative`: dnsmasq is the LAN's only DHCP server, so it answers a desk asking for an address it doesn't know at once, rather than waiting for it to give up on another server.
- `dhcp-range`: the pool, `10.20.0.100` to `.199`, on `lan0` only, for 12 hours. The two `dhcp-option` lines tell each desk its router and its DNS server.
- the three `host-record` lines: the plan's names, each with its address, and its reverse.

Start it, enabled so it starts at boot, and see where it listens:

```console runnable node=1
$ sudo systemctl enable --now dnsmasq
Synchronizing state of dnsmasq.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable dnsmasq
Created symlink '/etc/systemd/system/multi-user.target.wants/dnsmasq.service' → '/usr/lib/systemd/system/dnsmasq.service'.
$ sudo ss -Hlnu | awk '{print $4}' | sort
0.0.0.0:67
10.20.0.1:53
10.200.1.2:53
127.0.0.1:53
127.0.0.53%lo:53
127.0.0.54:53
[::1]:53
[fe80::5054:ff:fe00:20fe]%lan0:53
[fe80::5ca7:1ff:fed3:2b9a]%host0:53
$ dig +short @127.0.0.1 www.office.test
10.200.2.2
$ dig +short @127.0.0.1 -x 10.20.0.1
gw.office.test.
```

DNS on `lo`, `lan0` and `host0`, and DHCP on port 67, which dnsmasq takes on every address and only uses on the interfaces named.

## The desks take leases

Plug in a desk, which is what running its DHCP client is. `-1` tries once, and gives up rather than retrying for ever:

```console runnable node=1
$ sudo ip netns exec pc1 dhclient -1 enp1s0
$ sudo ip netns exec pc2 dhclient -1 enp2s0
$ sudo ip -n pc1 -br addr show enp1s0
enp1s0@if13      UP             10.20.0.103/24 fe80::5054:ff:fe00:2001/64
$ sudo ip -n pc1 route
default via 10.20.0.1 dev enp1s0
10.20.0.0/24 dev enp1s0 proto kernel scope link src 10.20.0.103
$ cat /etc/netns/pc1/resolv.conf
domain office.test
search office.test
nameserver 10.20.0.1
```

An address from the pool, a default route through `gw`, and `gw` as DNS server with `office.test` to search, all from the lease. dnsmasq's side is a line a lease in its lease file: the expiry as a Unix time, the MAC, the address and the name the desk sent:

```console runnable node=1
$ awk '{print $2, $3, $4}' /var/lib/misc/dnsmasq.leases | sort
52:54:00:00:20:01 10.20.0.103 pc1
52:54:00:00:20:02 10.20.0.104 pc2
$ dig +short @127.0.0.1 pc1.office.test
10.20.0.103
$ dig +short @127.0.0.1 pc2.office.test
10.20.0.104
```

The desks' names are in the zone, from their leases, with no one having typed them. A desk resolves the other by its bare name, through `search office.test`:

```console runnable node=1
$ sudo ip netns exec pc1 getent hosts pc2
10.20.0.104     pc2.office.test
$ sudo ip netns exec pc1 ping -c 1 -W 2 gw
PING gw.office.test (10.20.0.1) 56(84) bytes of data.
64 bytes from gw.office.test (10.20.0.1): icmp_seq=1 ttl=64 time=0.019 ms

--- gw.office.test ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.019/0.019/0.019/0.000 ms
```

## The way out

The desks reach `gw`. Can they reach past it? `www`, at `10.200.2.2`, is on the provider's network:

```console runnable node=1
$ sudo ip netns exec pc1 ping -c 1 -W 2 10.200.2.2
PING 10.200.2.2 (10.200.2.2) 56(84) bytes of data.

--- 10.200.2.2 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

Nothing comes back, and `gw` isn't what drops it. `pc1`'s ping leaves `gw` with its own source, `10.20.0.100` or another of the pool, and `www` has no route back to it:

```console runnable node=2
$ ip route get 10.20.0.100
RTNETLINK answers: No route to host
```

`unreachable`, the route `office-lab` gave every machine: the provider carries no one's private addresses, and neither would a real one. A router between a private LAN and the world gives the LAN's packets its own address on the way out, and takes it back on the way in: masquerading, as *Masquerading* did it, in `/etc/nftables.conf` so it is loaded at boot:

```console runnable node=1
$ sudo tee /etc/nftables.conf >/dev/null <<'EOF'
> #!/usr/sbin/nft -f
> flush ruleset
>
> table ip nat {
> 	chain postrouting {
> 		type nat hook postrouting priority srcnat; policy accept;
> 		oifname "host0" ip saddr 10.20.0.0/24 masquerade
> 	}
> }
> EOF
> #!/usr/sbin/nft -f
> flush ruleset
>
> table ip nat {
> chain postrouting {
>
.bash_logout               .hushlogin                 .openvscode-server/        .zprofile                  lab/
.bashrc                    .local/                    .profile                   .zshenv
.cache/                    .oh-my-zsh/                .sudo_as_admin_successful  .zshrc
> type nat hook postrouting priority srcnat; policy accept;
>
.bash_logout               .hushlogin                 .openvscode-server/        .zprofile                  lab/
.bashrc                    .local/                    .profile                   .zshenv
.cache/                    .oh-my-zsh/                .sudo_as_admin_successful  .zshrc
> oifname "host0" ip saddr 10.20.0.0/24 masquerade
> }
> }
> EOF
$ sudo nft -c -f /etc/nftables.conf && sudo systemctl enable --now nftables
Created symlink '/etc/systemd/system/sysinit.target.wants/nftables.service' → '/usr/lib/systemd/system/nftables.service'.
$ sudo nft list table ip nat
table ip nat {
	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "host0" ip saddr 10.20.0.0/24 masquerade
	}
}
```

`nft -c` checks the file without loading it, and `&&` loads it only if the check passed. The rule takes packets leaving through `host0` from the LAN, and nothing else: `gw`'s own packets keep their source. Try again:

```console runnable node=1
$ sudo ip netns exec pc1 ping -c 1 -W 2 10.200.2.2
PING 10.200.2.2 (10.200.2.2) 56(84) bytes of data.
64 bytes from 10.200.2.2: icmp_seq=1 ttl=61 time=0.112 ms

--- 10.200.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.112/0.112/0.112/0.000 ms
```

`ttl=61`: three routers on the way back, the node `www` runs in, the node `gw` runs in, and `gw`. On `www`, the packet came from `gw`'s address, and the answer goes back there, where conntrack turns it back into `pc1`'s:

```console runnable node=1
$ sudo conntrack -L -p icmp -d 10.200.2.2 2>/dev/null | grep -o 'src=[0-9.]* dst=[0-9.]*' | sort -u
src=10.20.0.103 dst=10.200.2.2
src=10.200.2.2 dst=10.200.1.2
```

Two pairs: the original direction, `pc1` to `www`, and the reply's, `www` to `gw`'s `10.200.1.2`, which is where the translation is.

## `www` and `ops` ask `gw`

`www` and `ops` don't know the office's names yet: their resolver has no server. `gw` answers on `host0`, and the plan says they ask it. `/etc/resolv.conf` is a plain file in these machines, as in *The client side*:

```console runnable node=2
$ printf '%s\n' 'nameserver 10.200.1.2' 'search office.test' | sudo tee /etc/resolv.conf
nameserver 10.200.1.2
search office.test
$ getent hosts ops
10.200.3.2      ops.office.test
$ getent hosts www.office.test
10.200.2.2      www.office.test
```

```console runnable node=3
$ printf '%s\n' 'nameserver 10.200.1.2' 'search office.test' | sudo tee /etc/resolv.conf
nameserver 10.200.1.2
search office.test
$ getent hosts www
10.200.2.2      www.office.test
$ dig +short pc1.office.test
10.20.0.103
```

`ops` finds `pc1` by the name its lease put in the zone. And `gw` asks itself, through dnsmasq on `127.0.0.1`:

```console runnable node=1
$ printf '%s\n' 'nameserver 127.0.0.1' 'search office.test' | sudo tee /etc/resolv.conf
nameserver 127.0.0.1
search office.test
$ getent hosts ops
10.200.3.2      ops.office.test
```

## Every name in the plan

The plan's `name` lines say what every name should answer, so a loop can test each one against the server, the same way `check-plan.py` tested the addresses. A stopped lab machine starts again from nothing, `~/office` with it, so the three lines go to the loop here as they are in the plan, name then address:

```console runnable node=1
$ while read -r name want; do got=$(dig +short @10.20.0.1 "$name"); [ "$got" = "$want" ] && echo "ok   $name $got" || echo "BAD  $name wants $want, gets ${got:-nothing}"; done <<'EOF'
> gw.office.test  10.20.0.1
> www.office.test 10.200.2.2
> ops.office.test 10.200.3.2
> EOF
ok   gw.office.test 10.20.0.1
ok   www.office.test 10.200.2.2
ok   ops.office.test 10.200.3.2
```

Three `ok` lines. A name that answered nothing would print `gets nothing`, and one that answered the wrong address would print both, which is the line to read first when a desk can't reach something by name.

The network is built: addresses, names and a way out, each in a file that a boot reads. *Run the services* puts the office's website on it.

```mistakes
- **An address added with `ip addr add` on a router.** It works until the next boot; a `.network` file, or netplan's YAML, is the configuration.
- **A bridge with no desks that never gets its address.** networkd waits for a carrier before configuring a link; a bridge with nothing plugged in has none, unless `ConfigureWithoutCarrier=yes`.
- **Forwarding on with `sysctl -w` only.** Gone at the next boot; a file in `/etc/sysctl.d` lasts, and `systemd-analyze cat-config sysctl.d` shows which file wins.
- **dnsmasq on every address.** Without `interface=` and `bind-interfaces` it answers on every interface, the provider's included, and fights any other DNS server on the machine for port 53.
- **A DHCP option that names the wrong router.** The desks take whatever they are given; `ip -n pc1 route` after a lease shows what they took.
- **Masquerading without the source in the rule.** `oifname "host0" masquerade` alone rewrites the router's own packets too, harmless here and confusing in a capture.
- **Testing NAT from the router.** `gw`'s own packets already have `gw`'s address; only a desk behind it shows whether the LAN gets out.
- **Hand-editing `/etc/resolv.conf` on a machine where something writes it.** Here it is a plain file; where it's a link to systemd-resolved's stub, configure resolved instead, as *The client side* did.
```

```quiz
id: bn-carrier
question: "Without `ConfigureWithoutCarrier=yes`, what would networkd do with `lan0` before any desk was plugged in?"
options:
  - text: "Wait for a carrier, and give `lan0` no address until it had one"
    correct: true
  - "Give it the address and no route"
  - "Refuse the file as invalid"
  - "Delete the bridge"
explain: "A bridge has a carrier only when a port is up; networkd configures a link once it has one, unless told not to wait."
```

```quiz
id: bn-sysctl-order
question: "`/usr/lib/sysctl.d/10-office-lab.conf` sets `ip_forward = 0` and `/etc/sysctl.d/90-router.conf` sets it to 1. Which wins at boot, and why?"
options:
  - text: "1: systemd-sysctl reads the files in order of their names, and the last value for a key wins"
    correct: true
  - "0: `/usr/lib` overrides `/etc`"
  - "Neither: two files for one key are an error"
  - "Whichever was written last"
explain: "`systemd-analyze cat-config sysctl.d` prints them in the order they are read. A file in `/etc` with the same name as one in `/usr/lib` replaces it outright."
```

```quiz
id: bn-no-resolv
question: "What does `no-resolv` do in the office's dnsmasq?"
options:
  - text: "Stops dnsmasq forwarding questions to the servers in `/etc/resolv.conf`, so it answers only what it knows"
    correct: true
  - "Stops the desks from writing a `resolv.conf`"
  - "Turns off reverse lookups"
  - "Makes dnsmasq ignore `/etc/hosts`"
explain: "Without it, dnsmasq would forward to `127.0.0.1`, itself, once `gw`'s `resolv.conf` names it."
```

```quiz
id: bn-names-from-leases
question: "`dig pc1.office.test` answers on `gw` though nobody wrote `pc1` anywhere. Where did the name come from?"
options:
  - text: "From `pc1`'s lease: the desk sent its name, dnsmasq recorded it, and `domain=office.test` puts it in the zone"
    correct: true
  - "From `/etc/hosts` on `gw`"
  - "From a reverse lookup of the address"
  - "From the `host-record` lines"
explain: "That is the point of one program doing both jobs: a lease is also a name."
```

```quiz
id: bn-why-unreachable
question: "Before the masquerade rule, `pc1`'s ping to `www` went unanswered. Where did the reply stop?"
options:
  - text: "On `www`, whose only route for the LAN's addresses is `unreachable`, so it couldn't answer `pc1`'s source"
    correct: true
  - "On `gw`, which wasn't forwarding"
  - "On `pc1`, which had no default route"
  - "On the node `www` runs in"
explain: "`ip route get 10.20.0.100` on `www` says unreachable. Masquerading gives the packet `gw`'s address, which `www` can answer."
```

```quiz
id: bn-oifname
question: "Why does the masquerade rule say `oifname \"host0\" ip saddr 10.20.0.0/24` and not just `masquerade`?"
options:
  - text: "So only the LAN's packets leaving towards the provider are translated, and nothing else `gw` sends"
    correct: true
  - "Because nftables refuses a bare masquerade"
  - "So that DNS replies to the desks are translated"
  - "Because masquerade only works on one interface at a time"
explain: "A rule that says exactly what it means is also one that's easy to read in a year's time."
```

```quiz
id: bn-conntrack
question: "conntrack shows `src=10.200.2.2 dst=10.200.1.2` for the reply direction of `pc1`'s ping. What does that say?"
options:
  - text: "`www` answered `gw`'s address, and `gw` translates that back to `pc1`'s for the last hop"
    correct: true
  - "`www` pinged `gw` by itself"
  - "The reply went to the node `gw` runs in"
  - "Masquerading failed and `gw` answered for `pc1`"
explain: "A conntrack entry keeps both directions; where they differ is where the NAT is."
```

```quiz
id: bn-test-names
question: "Why test every name in the plan with a script, when `dig` by hand worked for each?"
options:
  - text: "The script runs the same test every time the configuration changes, and says which name is wrong"
    correct: true
  - "`dig` by hand caches answers"
  - "dnsmasq answers scripts differently"
  - "Because `getent` can't read the plan"
explain: "The plan is the source of truth, and the check says whether the server agrees with it."
```

## Tasks

Each task starts on `gw` as `office-lab` makes it, with the desks plugged in and nothing configured.

```task
id: bn-dhcp
title: Give the desks addresses
goal: |
  On `lab1`, make `gw` the LAN's DHCP server: `10.20.0.1/24` on `lan0` in a networkd file that lasts, and dnsmasq, enabled, handing out the plan's pool, `10.20.0.100` to `10.20.0.199`, with `gw` as the desks' router. Then plug in `pc1`: run its DHCP client, as `sudo ip netns exec pc1 dhclient -1 enp1s0`.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab desks
hints:
  - 'A file in `/etc/systemd/network` with `[Match]` `Name=lan0` and `[Network]` `Address=10.20.0.1/24`, `ConfigureWithoutCarrier=yes`, then `sudo networkctl reload`.'
  - 'In `/etc/dnsmasq.d/office.conf`: `interface=lan0`, `bind-interfaces`, `dhcp-range=lan0,10.20.0.100,10.20.0.199,12h` and `dhcp-option=lan0,option:router,10.20.0.1`.'
  - '`sudo systemctl enable --now dnsmasq`, then the desk''s `dhclient`.'
checks:
  - name: lan0's address is in a networkd file
    timeout: 120
    run: |
      lab run 'grep -lsx "Address=10.20.0.1/24" /etc/systemd/network/*.network | wc -l'
    expect: "1"
  - name: dnsmasq is enabled and running
    run: |
      lab run 'systemctl is-enabled dnsmasq; systemctl is-active dnsmasq'
    expect: |
      enabled
      active
  - name: pc1 has an address from the pool, and gw as its router
    run: |
      lab run 'ip -n pc1 -4 -o addr show enp1s0 | awk "{print \$4}" | grep -cE "^10\.20\.0\.1[0-9][0-9]/24$"; ip -n pc1 route show default'
    match: '1\ndefault via 10\.20\.0\.1 dev enp1s0.*'
solution: |
  lab
  printf '%s\n' '[Match]' 'Name=lan0' '' '[Network]' 'Address=10.20.0.1/24' 'ConfigureWithoutCarrier=yes' | sudo tee /etc/systemd/network/20-lan0.network
  sudo networkctl reload
  printf '%s\n' 'interface=lan0' 'bind-interfaces' 'dhcp-authoritative' 'dhcp-range=lan0,10.20.0.100,10.20.0.199,12h' 'dhcp-option=lan0,option:router,10.20.0.1' | sudo tee /etc/dnsmasq.d/office.conf
  sudo systemctl enable --now dnsmasq
  sudo ip netns exec pc1 dhclient -1 enp1s0
```

```task
id: bn-zone
title: Answer for office.test
goal: |
  On `lab1`, `gw` already hands out the LAN's addresses. Make its dnsmasq the office's DNS server too: it answers for `office.test` and forwards nothing, with `gw.office.test` at `10.20.0.1`, `www.office.test` at `10.200.2.2` and `ops.office.test` at `10.200.3.2`, the desks' names from their leases, and the desks told to ask `10.20.0.1`. Then plug in `pc1` and `pc2` again so they get the new options.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab desks
  lab run 'printf "%s\n" "[Match]" "Name=lan0" "" "[Network]" "Address=10.20.0.1/24" "ConfigureWithoutCarrier=yes" > /etc/systemd/network/20-lan0.network && networkctl reload'
  lab run 'printf "%s\n" "interface=lan0" "bind-interfaces" "dhcp-authoritative" "dhcp-range=lan0,10.20.0.100,10.20.0.199,12h" "dhcp-option=lan0,option:router,10.20.0.1" > /etc/dnsmasq.d/office.conf && systemctl enable -q --now dnsmasq'
hints:
  - '`domain=office.test`, `local=/office.test/` and `expand-hosts` make the zone and put the desks'' names in it; `no-resolv` stops the forwarding.'
  - '`host-record=www.office.test,10.200.2.2` is one name; `dhcp-option=lan0,option:dns-server,10.20.0.1` tells the desks where to ask.'
  - 'After `sudo systemctl restart dnsmasq`, run each desk''s `dhclient -r` and then `dhclient -1` again.'
checks:
  - name: the plan's three names
    timeout: 120
    run: |
      lab run 'for n in gw www ops; do dig +short @10.20.0.1 $n.office.test; done'
    expect: |
      10.20.0.1
      10.200.2.2
      10.200.3.2
  - name: the desks' names, from their leases
    run: |
      lab run 'for n in pc1 pc2; do a=$(dig +short @10.20.0.1 $n.office.test); ip -n $n -4 -o addr | grep -qF " $a/24 " && echo "$n ok"; done'
    expect: |
      pc1 ok
      pc2 ok
  - name: the desks ask gw, in office.test
    run: |
      lab run 'grep -hE "^(nameserver|search)" /etc/netns/pc1/resolv.conf /etc/netns/pc2/resolv.conf | sort -u'
    expect: |
      nameserver 10.20.0.1
      search office.test
  - name: nothing forwarded
    run: |
      lab run 'dig +short +time=2 +tries=1 @10.20.0.1 example.com | grep -c . ; dig +time=2 +tries=1 @10.20.0.1 example.com | grep -o "status: [A-Z]*"'
    expect: |
      0
      status: REFUSED
solution: |
  lab
  printf '%s\n' 'no-resolv' 'domain=office.test' 'local=/office.test/' 'expand-hosts' 'dhcp-option=lan0,option:dns-server,10.20.0.1' 'host-record=gw.office.test,10.20.0.1' 'host-record=www.office.test,10.200.2.2' 'host-record=ops.office.test,10.200.3.2' | sudo tee -a /etc/dnsmasq.d/office.conf
  sudo systemctl restart dnsmasq
  sudo ip netns exec pc1 dhclient -r enp1s0; sudo ip netns exec pc1 dhclient -1 enp1s0
  sudo ip netns exec pc2 dhclient -r enp2s0; sudo ip netns exec pc2 dhclient -1 enp2s0
```

```task
id: bn-out
title: Let the LAN out
goal: |
  On `lab1`, `gw` gives the desks addresses and names. Let them out: forwarding on in a file in `/etc/sysctl.d`, and the LAN masqueraded out of `host0` in `/etc/nftables.conf`, with nftables enabled so it's loaded at boot. `pc1` then reaches `10.200.1.1`, the node `gw` runs in, which has no route to the LAN either.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab built
  lab run 'rm -f /etc/sysctl.d/90-router.conf && sysctl -qw net.ipv4.ip_forward=0 && systemctl disable -q --now nftables && nft flush ruleset && : > /etc/nftables.conf'
hints:
  - '`echo ''net.ipv4.ip_forward = 1'' | sudo tee /etc/sysctl.d/90-router.conf`, then `sudo sysctl -p` on that file.'
  - 'A `table ip nat` with a `postrouting` chain, `type nat hook postrouting priority srcnat`, and the rule `oifname "host0" ip saddr 10.20.0.0/24 masquerade`.'
  - '`sudo systemctl enable --now nftables` loads `/etc/nftables.conf` and loads it again at every boot.'
checks:
  - name: forwarding is on, from a file in /etc/sysctl.d
    timeout: 120
    run: |
      lab run 'sysctl -n net.ipv4.ip_forward; grep -lsE "^ *net\.ipv4\.ip_forward *= *1" /etc/sysctl.d/*.conf | wc -l'
    expect: |
      1
      1
  - name: nftables is enabled, and its file masquerades the LAN
    run: |
      lab run 'systemctl is-enabled nftables; nft -c -f /etc/nftables.conf && grep -c masquerade /etc/nftables.conf'
    expect: |
      enabled
      1
  - name: pc1 reaches 10.200.1.1, masqueraded
    run: |
      lab run 'ip netns exec pc1 ping -c 1 -W 2 10.200.1.1 >/dev/null && echo reached'
    expect: "reached"
solution: |
  lab
  echo 'net.ipv4.ip_forward = 1' | sudo tee /etc/sysctl.d/90-router.conf
  sudo sysctl -p /etc/sysctl.d/90-router.conf
  printf '%s\n' '#!/usr/sbin/nft -f' 'flush ruleset' 'table ip nat {' '  chain postrouting {' '    type nat hook postrouting priority srcnat; policy accept;' '    oifname "host0" ip saddr 10.20.0.0/24 masquerade' '  }' '}' | sudo tee /etc/nftables.conf
  sudo systemctl enable --now nftables
```
