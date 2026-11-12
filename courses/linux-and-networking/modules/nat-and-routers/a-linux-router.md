---
id: a-linux-router
title: "A Linux router"
summary: "A whole router for a small network, built from the files a boot reads: the switches under `/proc/sys/net` for IPv4 and IPv6, forwarding, router advertisements and redirects among them, kept in `/etc/sysctl.d`; a firewall and NAT in `/etc/nftables.conf`, loaded by `nftables.service`, with interface names that work before the interfaces exist; DHCP, DNS for the LAN and its names, and IPv6 router advertisements from one `dnsmasq` file, with `bind-dynamic`; then the services enabled, the PCs configured by DHCP and SLAAC, and a reboot to prove that it all comes back."
minutes: 55
objectives:
  - Find and read the switches under `/proc/sys/net/ipv4` and `/proc/sys/net/ipv6`, and set the ones a router needs with `sysctl` and `/etc/sysctl.d`
  - Write a router's firewall and NAT in `/etc/nftables.conf` that loads at boot, and say why it matches interfaces by name
  - Serve a LAN DHCP, DNS and IPv6 router advertisements from one `dnsmasq` configuration that starts before its interface exists
  - Enable the router's services, check its clients, and prove the router with a reboot
sources:
  - title: "Linux kernel: IP Sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "sysctl.d(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sysctl.d.5.html
  - title: "sysctl(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/sysctl.8.html
  - title: "dnsmasq(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/dnsmasq.8.html
  - title: "nftables wiki: Classic perimetral firewall example"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Classic_perimetral_firewall_example
resources:
  - title: "Ubuntu Server documentation: Firewall"
    url: https://documentation.ubuntu.com/server/how-to/security/firewalls/
    kind: guide
    note: "Ubuntu's own firewall guide: ufw for a host, and masquerading for a router."
  - title: "RFC 7084: Basic Requirements for IPv6 Customer Edge Routers"
    url: https://www.rfc-editor.org/rfc/rfc7084
    kind: spec
    note: "What a home or office router must do for IPv6: take a prefix from the provider, advertise it on the LAN, and filter."
  - title: "nftables wiki: Simple ruleset for a home router"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Simple_ruleset_for_a_home_router
    kind: guide
    note: "A complete home router's ruleset, with NAT and the ICMPv6 a LAN needs."
---

## A router to set up

Start the lab machine and *Masquerading*'s networks, this time with **`router`**:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/nat-lab router
```

The same three networks, but the PCs have no addresses, and the machine forwards nothing:

```console runnable
$ sudo ip -n pc1 -br addr show dev enp1s0
enp1s0@if15      UP             fe80::5054:ff:fe00:1001/64

$ sysctl net.ipv4.ip_forward net.ipv6.conf.all.forwarding
net.ipv4.ip_forward = 0
net.ipv6.conf.all.forwarding = 0
```

`pc1` has only its **link-local** address, `fe80::`, which every IPv6 interface makes for itself; it waits for a DHCP server and a router's advertisements. Forwarding is off, as an Ubuntu machine starts. The lab's networks copy their IPv4 settings from the machine that runs this sandbox, which forwards, so `nat-lab router` put the kernel's default back, in `/usr/lib/sysctl.d/10-nat-lab.conf`, the next part's subject.

A router for this LAN needs five things: forwarding, a firewall, NAT for the LAN's private addresses, DHCP and DNS for its machines, and IPv6 router advertisements. Each lives in a file that the machine reads when it boots, and a reboot at the end proves the lot.

## The switches under /proc/sys/net

The kernel's network settings are files under **`/proc/sys/net`**, one directory for each part of the network code:

```console runnable
$ ls /proc/sys/net
bridge  core  ipv4  ipv6  mpls  netfilter  sctp  unix

$ ls /proc/sys/net/ipv4 | head -n 8; ls /proc/sys/net/ipv4 | wc -l
conf
fib_multipath_hash_fields
fib_multipath_hash_policy
fib_multipath_hash_seed
fib_multipath_use_neigh
fib_notify_on_flag_change
fwmark_reflect
icmp_echo_enable_probe
131
```

`ipv4` holds IPv4's settings for the whole machine, **`ip_forward`** among them, and `conf`, a directory for each interface:

```console runnable
$ ls /proc/sys/net/ipv4/conf /proc/sys/net/ipv6/conf
/proc/sys/net/ipv4/conf:
all  default  dmz0  erspan0  gre0  gretap0  host0  ip6_vti0  ip6gre0  ip6tnl0  ip_vti0  lan0  lo  outside  pc1  pc2  sit0  tunl0  wan0  web1  web2

/proc/sys/net/ipv6/conf:
all  default  dmz0  erspan0  gretap0  host0  ip6_vti0  ip6gre0  ip6tnl0  lan0  lo  outside  pc1  pc2  sit0  wan0  web1  web2

$ cat /proc/sys/net/ipv4/ip_forward /proc/sys/net/ipv6/conf/lan0/forwarding
0
0
```

Each interface's directory has the same files. **`all`** sets a switch for every interface at once, and **`default`** is what an interface made later starts with. IPv6 keeps forwarding in each interface's directory, with `all` turning it on everywhere; there is no `ipv6/ip_forward`. `host0` is the lab machine's own link to the node, and `pc1`, `outside` and the others are the router's ends of `nat-lab`'s cables, each named after the namespace at its other end. `gre0`, `sit0` and the other tunnel names are devices the kernel makes in every network namespace for each kind of tunnel it has loaded, down and unused. **`sysctl`** names the same files with dots, `net.ipv4.ip_forward` for `net/ipv4/ip_forward`, and reads several at once. The ones a router cares about:

```console runnable
$ sysctl net.ipv4.conf.all.rp_filter net.ipv4.conf.all.send_redirects net.ipv4.conf.all.accept_redirects net.ipv6.conf.wan0.accept_ra net.ipv6.conf.wan0.autoconf
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.all.send_redirects = 1
net.ipv4.conf.all.accept_redirects = 1
net.ipv6.conf.wan0.accept_ra = 1
net.ipv6.conf.wan0.autoconf = 1
```

- **`rp_filter`**, reverse path filtering, from *Routing between networks*: 2, *loose*, Ubuntu's default, drops a packet whose source the machine has no route back to at all.
- **`send_redirects`**: a router that forwards a packet out of the interface it came in on tells the sender of a better next hop with an ICMP redirect. On a router whose LAN has no other router, it has nothing to tell; many set it to 0.
- **`accept_redirects`**: whether the machine believes such a message. The kernel sets it to 0 for IPv4 when forwarding is turned on: a router keeps its own routes.
- **`accept_ra`** and **`autoconf`**: whether an interface takes IPv6 router advertisements and makes addresses from their prefixes. An interface that forwards ignores advertisements unless `accept_ra` is **2**, which a router needs on the interface where its provider advertises to it. Here `wan0` has its address set by hand, so 1 does no harm.

`sysctl -w` changes a setting until the next boot. **`/etc/sysctl.d`** keeps it: at every boot **`systemd-sysctl`** reads the files there and in `/usr/lib/sysctl.d`, sorted by their names whichever directory they are in, and later files win. A file of your own for the router:

```sh runnable
sudo tee /etc/sysctl.d/90-router.conf >/dev/null <<'EOF'
# the LAN's router: pass packets on between its networks, IPv4 and IPv6
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOF
```

```console runnable
$ sudo sysctl -p /etc/sysctl.d/90-router.conf
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1

$ ls /usr/lib/sysctl.d /etc/sysctl.d; cat /usr/lib/sysctl.d/10-nat-lab.conf
/etc/sysctl.d:
90-router.conf  README.sysctl

/usr/lib/sysctl.d:
10-coredump-debian.conf  50-pid-max.conf      55-console-messages.conf  55-kernel-hardening.conf  55-map-count.conf         55-ptrace.conf
10-nat-lab.conf          55-bufferbloat.conf  55-ipv6-privacy.conf      55-magic-sysrq.conf       55-network-security.conf  55-zeropage.conf
# nat-lab: the kernel's default, which a stock Ubuntu machine starts with
net.ipv4.ip_forward = 0

$ grep -rn "rp_filter" /etc/sysctl.d /usr/lib/sysctl.d
/usr/lib/sysctl.d/55-network-security.conf:4:net.ipv4.conf.default.rp_filter=2
/usr/lib/sysctl.d/55-network-security.conf:5:net.ipv4.conf.all.rp_filter=2
```

**`sysctl -p FILE`** applies one file now, and prints what it set. At boot, `10-nat-lab.conf` sets forwarding to 0 and `90-router.conf`, later by name, sets it to 1. Ubuntu keeps its own files in `/usr/lib/sysctl.d`, most of them numbered `55-`: **`55-network-security.conf`** is where `rp_filter = 2` comes from. `/etc/sysctl.d` is the administrator's, and a file there with the same name as one in `/usr/lib/sysctl.d` replaces it whole. Turning on `all.forwarding` set each interface's switch:

```console runnable
$ sysctl net.ipv6.conf.lan0.forwarding net.ipv4.conf.lan0.forwarding net.ipv4.conf.all.accept_redirects
net.ipv6.conf.lan0.forwarding = 1
net.ipv4.conf.lan0.forwarding = 1
net.ipv4.conf.all.accept_redirects = 0
```

And `accept_redirects` went to 0 with it.

## The firewall and NAT, at boot

**`nftables.service`** loads a ruleset at boot from **`/etc/nftables.conf`**. Ubuntu ships the file with empty chains, and the service off:

```console runnable
$ cat /etc/nftables.conf; systemctl is-enabled nftables; systemctl cat nftables | grep -E "^(Wants|Before|Exec|WantedBy)"
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
	chain input {
		type filter hook input priority filter;
	}
	chain forward {
		type filter hook forward priority filter;
	}
	chain output {
		type filter hook output priority filter;
	}
}
disabled
Wants=network-pre.target
Before=network-pre.target shutdown.target
ExecStart=/usr/sbin/nft -f /etc/nftables.conf
ExecReload=/usr/sbin/nft -f /etc/nftables.conf
ExecStop=/usr/sbin/nft flush ruleset
WantedBy=sysinit.target
```

**`ExecStart`** loads the file, **`ExecReload`** loads it again, and **`ExecStop`** flushes everything: stopping the service opens the firewall. **`Before=network-pre.target`** loads the rules before the network comes up, so no packet passes a machine with none. Write the router's:

```sh runnable
sudo tee /etc/nftables.conf >/dev/null <<'EOF'
#!/usr/sbin/nft -f
# the LAN's router: what may reach it, what it forwards, and the LAN's one address outside
flush ruleset

table inet filter {
  chain input {
    type filter hook input priority filter; policy drop;
    iif lo accept
    ct state established,related accept
    ct state invalid drop
    meta l4proto { icmp, ipv6-icmp } accept
    iifname "lan0" udp dport { 53, 67 } accept
    iifname "lan0" tcp dport { 22, 53 } accept
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid drop
    iifname "lan0" oifname "wan0" accept
  }
}

table ip nat {
  chain postrouting {
    type nat hook postrouting priority srcnat;
    oifname "wan0" masquerade
  }
}
EOF
```

- **`input`** drops by default and lets in the loopback, replies, ICMP and ICMPv6, which IPv6's neighbour discovery and router solicitations are, and from the LAN alone DNS on port 53, DHCP on UDP port 67, and SSH on 22.
- **`forward`** drops by default, lets replies through, and lets the LAN start connections to the internet, IPv4 and IPv6. Nothing from the internet starts a connection to the LAN, which matters for IPv6, where the PCs' addresses are reachable from outside.
- **`table ip nat`** masquerades the LAN's IPv4 as *Masquerading* did.

Every interface is matched by **`iifname`** and **`oifname`**, its name, not by **`iif`**, its index. `nft` looks an index up when it loads the rule, and at boot `lan0` may not exist yet. Check the file, load it, and see what `iif` does with an interface that is not there:

```console runnable
$ sudo nft -c -f /etc/nftables.conf; echo "exit $?"
exit 0

$ sudo systemctl enable --now nftables; sudo nft add rule inet filter input iif nosuch0 accept
Created symlink '/etc/systemd/system/sysinit.target.wants/nftables.service' → '/usr/lib/systemd/system/nftables.service'.
Error: Interface does not exist
add rule inet filter input iif nosuch0 accept
                               ^^^^^^^
```

**`-c`** checks a file without loading it. **`enable --now`** makes the service start at every boot, from `sysinit.target`, early, and starts it now. A file with `iif lan0` in it would fail to load at a boot where `lan0` comes up later, and the machine would start with no firewall at all.

## DHCP, DNS and advertisements from dnsmasq

*dnsmasq* made `dnsmasq` the LAN's DHCP and DNS server; on a router it also sends the IPv6 router advertisements, so one file serves the LAN:

```sh runnable
sudo tee /etc/dnsmasq.d/lan.conf >/dev/null <<'EOF'
# dnsmasq for the LAN on lan0: addresses, names, and the router's IPv6 advertisements
interface=lan0
bind-dynamic
no-resolv
server=198.51.100.10
domain=lan
local=/lan/
expand-hosts

dhcp-range=192.168.10.100,192.168.10.199,255.255.255.0,12h
dhcp-option=option:router,192.168.10.1
dhcp-option=option:dns-server,192.168.10.1

enable-ra
dhcp-range=::,constructor:lan0,ra-only
EOF
```

- **`interface=lan0`**: serve the LAN, and the loopback, which dnsmasq adds itself; never `wan0`, where it would answer the internet.
- **`bind-dynamic`**: listen on `lan0`'s addresses alone, as `bind-interfaces` does, and also on interfaces and addresses that appear later. With `bind-interfaces`, dnsmasq refuses to start when `lan0` is not there yet, which this section's last command shows.
- **`no-resolv`** and **`server=198.51.100.10`**: send the names it does not know to the provider's DNS server, and read no `resolv.conf`.
- **`domain=lan`**, **`local=/lan/`** and **`expand-hosts`**: the LAN's machines get names under `lan`, from their DHCP leases, which are answered here and never sent on.
- **`dhcp-range=192.168.10.100,192.168.10.199,255.255.255.0,12h`**: a hundred addresses, leased for twelve hours, with the router as the gateway and DNS server.
- **`enable-ra`**: send IPv6 router advertisements.
- **`dhcp-range=::,constructor:lan0,ra-only`**: the prefix for the advertisements, **constructed** from `lan0`'s own address, `2001:db8:10::1/64`, so the file names no prefix. **`ra-only`** advertises it for SLAAC, as *SLAAC and router advertisements* did with `radvd`, and serves no DHCPv6. The advertisements name the router as the DNS server too.

Check it, enable it with the firewall, and see both running:

```console runnable
$ dnsmasq --test --conf-dir=/etc/dnsmasq.d
dnsmasq: syntax check OK.

$ sudo systemctl enable --now dnsmasq 2>&1 | tail -n 1; systemctl is-enabled nftables dnsmasq; systemctl is-active nftables dnsmasq
Created symlink '/etc/systemd/system/multi-user.target.wants/dnsmasq.service' → '/usr/lib/systemd/system/dnsmasq.service'.
enabled
enabled
active
active
```

`dnsmasq` is a service with a System V script as well, and `systemctl enable` first runs **`systemd-sysv-install`** for it, which the `tail` leaves out. What `bind-interfaces` would have done with a missing interface, in a dnsmasq of its own on a spare port, for at most five seconds:

```console runnable
$ sudo timeout 5 dnsmasq -k --conf-file=/dev/null --interface=nosuch0 --bind-interfaces --port=5353; echo "exit $?"

dnsmasq: unknown interface nosuch0
exit 2
```

**`-k`** keeps it in the foreground and **`--conf-file=/dev/null`** reads no file. It stopped at once. At boot, the router's DHCP and DNS would be gone until someone restarted it.

## The clients

`pc1` asks for an address with **`dhcpcd`**, as *DHCP clients* did:

```console runnable
$ sudo ip netns exec pc1 dhcpcd -4 enp1s0 2>&1 | grep -E "offered|leased"
enp1s0: offered 192.168.10.119 from 192.168.10.1
enp1s0: leased 192.168.10.119 for 43200 seconds

$ cat /etc/netns/pc1/resolv.conf
# Generated by dhcpcd from enp1s0.dhcp
# /etc/resolv.conf.head can replace this line
domain lan
nameserver 192.168.10.1
# /etc/resolv.conf.tail can replace this line
```

**`-4`** asks for IPv4 alone; the kernel does IPv6 from the advertisements. `nat-lab` gave each PC a `resolv.conf` of its own in **`/etc/netns/pc1`**, which `ip netns exec` puts over the machine's, and `dhcpcd` wrote the router there as its DNS server. The internet, by name, through NAT and the firewall:

```console runnable
$ sudo ip netns exec pc1 curl -s http://www.example.com/ | head -1; sudo ip netns exec pc1 getent hosts pc1.lan
outside got GET / HTTP/1.1 from 198.51.100.2
192.168.10.119  pc1.lan
```

`www.example.com` was answered by `outside`'s DNS server, through the router's dnsmasq; `pc1.lan` by the router itself, from the lease. IPv6:

```console runnable
$ sudo ip -n pc1 -6 addr show dev enp1s0 scope global; sudo ip -n pc1 -6 route show default
11: enp1s0@if15: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000 link-netnsid 0
    inet6 2001:db8:10:0:5054:ff:fe00:1001/64 scope global dynamic mngtmpaddr proto kernel_ra
       valid_lft forever preferred_lft forever
default via fe80::d494:2eff:feff:b3b4 dev enp1s0 proto ra metric 1024 expires 1795sec hoplimit 64 pref medium

$ sudo ip netns exec pc1 ping -6 -c 1 -W 2 2001:db8:100::10 | tail -n 2; sudo ip netns exec outside ping -6 -c 1 -W 2 2001:db8:10:0:5054:ff:fe00:1001 | tail -n 2
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.061/0.061/0.061/0.000 ms
1 packets transmitted, 0 received, 100% packet loss, time 0ms

```

`pc1` made **`2001:db8:10:0:5054:ff:fe00:1001`** from the advertised prefix and its MAC address, **`proto kernel_ra`**, and its default route points at the router's link-local address, **`proto ra`**. It reaches `outside`; `outside`'s ping to it is new traffic from `wan0`, and `forward` drops it.

## The reboot

A router is built when it comes back by itself. Reboot the lab machine from inside it. The session ends with it:

```console runnable
$ sudo systemctl reboot

Broadcast message from root@lab1 on pts/2 (Sun 2026-11-01 10:26:33 UTC):

The system will reboot now!

$ lab
Ubuntu 26.04 LTS
```

systemd told every terminal logged in to the machine with a **broadcast message**, as `wall` does, and the session ended with the machine; `lab` booted it again from the same files. `nat-lab`'s networks did not come back: a script made them, in the machine's memory, where a real router's cables and switches would still be plugged in. Before putting them back, the router's own state:

```console runnable
$ sysctl net.ipv4.ip_forward net.ipv6.conf.all.forwarding; systemctl is-active nftables dnsmasq; sudo nft list ruleset | grep -c "policy drop"; ip -br link show type bridge | wc -l
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
active
active
2
0
```

Forwarding is on from `90-router.conf`, the ruleset loaded with its two `policy drop` chains though no bridge exists yet, and dnsmasq started with nothing to serve. Plug the networks back in, and ask again:

```console runnable
$ sudo /usr/local/lib/lab/nat-lab router; sudo ip netns exec pc1 dhcpcd -4 enp1s0 2>&1 | grep leased; sudo ip netns exec pc1 curl -s http://www.example.com/ | head -1
enp1s0: leased 192.168.10.119 for 43200 seconds
outside got GET / HTTP/1.1 from 198.51.100.2
```

dnsmasq found `lan0` when it appeared, as `bind-dynamic` promised, and `pc1` got the same address, which dnsmasq keeps for its MAC in `/var/lib/misc/dnsmasq.leases`. Leave the machine:

```console runnable
$ exit
logout
```

```mistakes
- **`sysctl -w` and nothing in `/etc/sysctl.d`.** The router works until its first reboot.
- **`iif lan0` in `/etc/nftables.conf`.** At a boot where `lan0` comes up later, the whole file fails to load and the machine runs with no firewall; `iifname` matches by name.
- **`bind-interfaces` on a router whose LAN interface comes up late.** dnsmasq refuses to start; `bind-dynamic` waits for the interface.
- **`interface=` missing.** dnsmasq answers DNS and DHCP on every interface, the internet's side included.
- **Forwarding on and `accept_ra` left at 1 where the provider advertises.** A forwarding interface ignores advertisements; the router loses its own default route. Set `accept_ra` to 2 there.
- **A `forward` chain that lets the LAN out and forgets IPv6.** In an `inet` table one rule covers both; in an `ip` table, IPv6 has no rules at all.
- **`systemctl stop nftables` to try something.** Its `ExecStop` flushes the whole ruleset, the NAT and the filter.
- **Testing after `enable` without a reboot.** A unit that starts now can still fail at boot, before its interface exists; reboot to know.
```

```quiz
id: rt-proc
question: "Which file is the IPv4 forwarding switch that `sysctl net.ipv4.ip_forward` reads?"
options:
  - text: "`/proc/sys/net/ipv4/ip_forward`"
    correct: true
  - "`/etc/sysctl.d/ip_forward`"
  - "`/proc/net/ipv4/forward`"
  - "`/sys/class/net/ip_forward`"
explain: "`sysctl` names are paths under `/proc/sys` with dots for slashes."
```

```quiz
id: rt-all-default
question: "In `/proc/sys/net/ipv6/conf`, what is the difference between `all` and `default`?"
options:
  - text: "`all` sets a switch on every interface now; `default` is what interfaces made later start with"
    correct: true
  - "`all` is for IPv4 and `default` for IPv6"
  - "`default` overrides `all`"
  - "They are two names for the same settings"
explain: "Writing `all/forwarding` turns forwarding on everywhere at once; `default` only seeds new interfaces."
```

```quiz
id: rt-accept-ra
question: "A router turns IPv6 forwarding on, and loses the default route its provider advertised on `wan0`. What setting brings it back?"
options:
  - text: "`net.ipv6.conf.wan0.accept_ra = 2`"
    correct: true
  - "`net.ipv6.conf.wan0.forwarding = 0`"
  - "`net.ipv6.conf.all.autoconf = 1`"
  - "`net.ipv4.conf.wan0.accept_redirects = 1`"
explain: "A forwarding interface ignores router advertisements unless `accept_ra` is 2."
```

```quiz
id: rt-sysctl-order
question: "`/usr/lib/sysctl.d/10-lab.conf` sets `net.ipv4.ip_forward = 0` and `/etc/sysctl.d/90-router.conf` sets it to 1. What does the machine boot with?"
options:
  - text: "1: the files are read in order of their names, and the later one wins"
    correct: true
  - "0: `/usr/lib` overrides `/etc`"
  - "0: the lower number wins"
  - "Whichever the kernel had before"
explain: "systemd-sysctl sorts every file by name across the directories; a file in `/etc` overrides only one of the same name in `/usr/lib`."
```

```quiz
id: rt-iifname
question: "Why does a router's `/etc/nftables.conf` match `iifname \"lan0\"` rather than `iif lan0`?"
options:
  - text: "`iif` is looked up when the file loads, and fails if `lan0` does not exist yet at boot; `iifname` compares the name for each packet"
    correct: true
  - "`iif` matches only IPv4"
  - "`iifname` is faster"
  - "`iif` works only in `ip` tables"
explain: "With `iif`, a missing interface makes the whole file fail to load, and the machine boots with no firewall."
```

```quiz
id: rt-stop
question: "What does `systemctl stop nftables` do to the machine's rules?"
options:
  - text: "Flushes the whole ruleset, as its `ExecStop` runs `nft flush ruleset`"
    correct: true
  - "Nothing: the rules stay in the kernel"
  - "Loads `/etc/nftables.conf` again"
  - "Drops every packet until it starts"
explain: "Stopping the service leaves the machine with no rules at all, NAT included."
```

```quiz
id: rt-bind-dynamic
question: "dnsmasq on a router fails at boot with *unknown interface lan0*, and starts fine by hand later. What fixes it?"
options:
  - text: "`bind-dynamic` instead of `bind-interfaces`, so it binds to `lan0` when it appears"
    correct: true
  - "`interface=*`"
  - "Removing `interface=lan0`"
  - "`no-resolv`"
explain: "`bind-interfaces` needs the interface when dnsmasq starts; `bind-dynamic` follows interfaces as they come and go."
```

```quiz
id: rt-constructor
question: "What does `dhcp-range=::,constructor:lan0,ra-only` with `enable-ra` make dnsmasq do?"
options:
  - text: "Advertise the prefix of `lan0`'s own IPv6 address for SLAAC, and serve no DHCPv6"
    correct: true
  - "Lease IPv6 addresses from the whole of `::`"
  - "Take a prefix from the provider on `lan0`"
  - "Turn IPv6 off on `lan0`"
explain: "`constructor:` builds the range from the interface's address, and `ra-only` sends router advertisements alone."
```

```task
id: rt-forwarding
title: Forwarding that survives a reboot
goal: |
  In the lab machine, with `nat-lab router`'s networks, make the machine forward IPv4 and IPv6 now and at every boot. Leave the files in `/usr/lib/sysctl.d` as they are. The check reboots the lab machine.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/nat-lab router' >/dev/null 2>&1
hints:
  - '`net.ipv4.ip_forward` and `net.ipv6.conf.all.forwarding`.'
  - 'A file of your own in `/etc/sysctl.d`, with a name that sorts after `10-nat-lab.conf`, and `sudo sysctl -p` on it.'
checks:
  - name: the machine forwards now
    run: |
      lab run 'sysctl -n net.ipv4.ip_forward net.ipv6.conf.all.forwarding'
    expect: "1\n1"
  - name: and after a reboot
    run: |
      lab run 'systemctl reboot' >/dev/null 2>&1; lab run 'sysctl -n net.ipv4.ip_forward net.ipv6.conf.all.forwarding'
    expect: "1\n1"
solution: |
  lab
  printf '%s\n' 'net.ipv4.ip_forward = 1' 'net.ipv6.conf.all.forwarding = 1' > router.conf
  sudo cp router.conf /etc/sysctl.d/90-router.conf
  sudo sysctl -p /etc/sysctl.d/90-router.conf
```

```task
id: rt-firewall
title: The router's firewall at boot
goal: |
  In the lab machine, with `nat-lab router`'s networks, the machine forwards, and `pc1` has `192.168.10.11` by hand. Give the router a ruleset that loads at every boot: masquerade what the LAN sends out on `wan0`, drop by default what reaches the router itself and what it forwards, and let the LAN out, replies back in, and ICMP and ICMPv6 to the router. The check reboots the lab machine, and plugs the networks back in.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/nat-lab router; printf "%s\n" "net.ipv4.ip_forward = 1" "net.ipv6.conf.all.forwarding = 1" > /etc/sysctl.d/90-router.conf; sysctl -q -p /etc/sysctl.d/90-router.conf; ip -n pc1 addr add 192.168.10.11/24 dev enp1s0; ip -n pc1 route add default via 192.168.10.1; systemd-run -q --unit=nat-proxy /usr/bin/python3 /usr/local/lib/lab/backend proxy 8000; for i in $(seq 50); do [ -n "$(ss -Hltn "sport = :8000")" ] && break; sleep 0.1; done' >/dev/null 2>&1
hints:
  - 'Ubuntu''s `nftables.service` loads `/etc/nftables.conf` at boot once it is enabled.'
  - 'An `inet filter` table with `input` and `forward` chains on `policy drop`, and an `ip nat` table with `oifname "wan0" masquerade`.'
  - 'Match the interfaces by `iifname` and `oifname`: at boot, `lan0` and `wan0` do not exist yet.'
checks:
  - name: nftables starts at boot
    run: |
      lab run 'systemctl is-enabled nftables'
    expect: "enabled"
  - name: the internet cannot reach the program on the router's port 8000
    run: |
      lab run 'ip netns exec outside curl -s -m 2 http://198.51.100.2:8000/ | head -1; echo end'
    expect: "end"
  - name: after a reboot, the rules drop by default and masquerade the LAN
    run: |
      lab run 'systemctl reboot' >/dev/null 2>&1; lab run 'nft list ruleset | grep -cE "hook (input|forward) priority filter; policy drop;"; /usr/local/lib/lab/nat-lab router >/dev/null 2>&1; ip -n pc1 addr add 192.168.10.11/24 dev enp1s0; ip -n pc1 route add default via 192.168.10.1; ip netns exec pc1 curl -s -m 2 http://198.51.100.10/ | head -1; ip netns exec pc1 ping -c 1 -W 2 192.168.10.1 > /dev/null && echo ping'
    expect: "2\noutside got GET / HTTP/1.1 from 198.51.100.2\nping"
solution: |
  lab
  printf '%s\n' 'flush ruleset' 'table inet filter {' 'chain input {' 'type filter hook input priority filter; policy drop;' 'iif lo accept' 'ct state established,related accept' 'meta l4proto { icmp, ipv6-icmp } accept' '}' 'chain forward {' 'type filter hook forward priority filter; policy drop;' 'ct state established,related accept' 'iifname "lan0" oifname "wan0" accept' '}' '}' 'table ip nat {' 'chain postrouting {' 'type nat hook postrouting priority srcnat;' 'oifname "wan0" masquerade' '}' '}' > router.nft
  sudo cp router.nft /etc/nftables.conf
  sudo systemctl enable --now nftables
```

```task
id: rt-dnsmasq
title: The LAN's addresses and names
goal: |
  In the lab machine, with `nat-lab router`'s networks, the machine forwards and masquerades the LAN at every boot. Serve the LAN on `lan0` from dnsmasq, at every boot: IPv4 addresses from `192.168.10.100` to `192.168.10.199` with the router, `192.168.10.1`, as their gateway and DNS server; names it does not know sent to `198.51.100.10`; and IPv6 router advertisements of `lan0`'s prefix for SLAAC. Nothing for `wan0`. The check reboots the lab machine, plugs the networks back in, and runs `dhcpcd` in `pc1`.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/nat-lab router; printf "%s\n" "net.ipv4.ip_forward = 1" "net.ipv6.conf.all.forwarding = 1" > /etc/sysctl.d/90-router.conf; sysctl -q -p /etc/sysctl.d/90-router.conf; printf "%s\n" "flush ruleset" "table ip nat {" "chain postrouting {" "type nat hook postrouting priority srcnat;" "oifname wan0 masquerade" "}" "}" > /etc/nftables.conf; systemctl enable --now nftables; rm -f /etc/dnsmasq.d/*.conf /var/lib/misc/dnsmasq.leases' >/dev/null 2>&1
hints:
  - 'A file of your own in `/etc/dnsmasq.d`, with `interface=lan0`, and `bind-dynamic`: at boot, `lan0` does not exist yet.'
  - '`no-resolv` and `server=198.51.100.10`; `dhcp-range=192.168.10.100,192.168.10.199,12h` and the `router` and `dns-server` options.'
  - '`enable-ra` and `dhcp-range=::,constructor:lan0,ra-only`; then `sudo systemctl enable --now dnsmasq`.'
checks:
  - name: dnsmasq starts at boot
    run: |
      lab run 'systemctl is-enabled dnsmasq'
    expect: "enabled"
  - name: after a reboot, pc1 gets an address in the range and reaches www.example.com by name
    run: |
      lab run 'systemctl reboot' >/dev/null 2>&1; lab run '/usr/local/lib/lab/nat-lab router >/dev/null 2>&1; ip netns exec pc1 timeout 20 dhcpcd -4 -1 enp1s0 >/dev/null 2>&1; ip -n pc1 -4 -o addr show dev enp1s0 | awk "{print \$4}"; ip netns exec pc1 curl -s -m 3 http://www.example.com/ | head -1'
    match: "192\\.168\\.10\\.1[0-9][0-9]/24\noutside got GET / HTTP/1\\.1 from 198\\.51\\.100\\.2"
  - name: pc1 makes a global IPv6 address from the advertisements
    run: |
      lab run 'for i in $(seq 100); do ip -n pc1 -6 addr show dev enp1s0 scope global | grep -q 2001:db8:10: && break; sleep 0.1; done; ip -n pc1 -6 -o addr show dev enp1s0 scope global | grep -c "2001:db8:10:0:5054:ff:fe00:1001/64"'
    expect: "1"
  - name: nothing serves wan0
    run: |
      lab run 'ip netns exec outside dig +short +time=2 +tries=1 @198.51.100.2 www.example.com | grep -c "^198"'
    expect: "0"
solution: |
  lab
  printf '%s\n' 'interface=lan0' 'bind-dynamic' 'no-resolv' 'server=198.51.100.10' 'dhcp-range=192.168.10.100,192.168.10.199,12h' 'dhcp-option=option:router,192.168.10.1' 'dhcp-option=option:dns-server,192.168.10.1' 'enable-ra' 'dhcp-range=::,constructor:lan0,ra-only' > lan.conf
  sudo cp lan.conf /etc/dnsmasq.d/lan.conf
  sudo systemctl enable --now dnsmasq
```
