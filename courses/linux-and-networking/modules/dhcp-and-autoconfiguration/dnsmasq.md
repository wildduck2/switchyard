---
id: dnsmasq
title: "dnsmasq"
summary: "Serve a small network's addresses and its names from one program: dnsmasq's DHCP range, options and reservations in a file of its own, checked with `--test` and the right `--conf-dir`; its lease file and its `log-dhcp` lines; the names of its clients in DNS, from their leases and from `/etc/hosts`; and which changes a reload applies and which take a restart."
minutes: 40
objectives:
  - Write a dnsmasq file with `dhcp-range`, `dhcp-option` and `dhcp-host`, and check it with `dnsmasq --test --conf-dir`
  - Read `/var/lib/misc/dnsmasq.leases` and the lines `log-dhcp` writes
  - Resolve the names of DHCP clients and of `/etc/hosts` under the LAN's domain with `domain`, `local` and `expand-hosts`
  - Say which changes `systemctl reload dnsmasq` applies, and give reservations a file that a reload rereads
sources:
  - title: "dnsmasq(8)"
    url: https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html
  - title: "dnsmasq(8), Debian"
    url: https://manpages.debian.org/unstable/dnsmasq-base/dnsmasq.8.en.html
  - title: "dnsmasq FAQ"
    url: https://thekelleys.org.uk/dnsmasq/docs/FAQ
resources:
  - title: "dnsmasq.conf.example"
    url: https://thekelleys.org.uk/gitweb/?p=dnsmasq.git;a=blob_plain;f=dnsmasq.conf.example
    kind: reference
    note: "The example file the package installs as `/etc/dnsmasq.conf`: every option, commented, with a line on when to use it."
  - title: "ArchWiki: dnsmasq"
    url: https://wiki.archlinux.org/title/Dnsmasq
    kind: guide
    note: "dnsmasq as a home network's DHCP and DNS server, with PXE boot and with NetworkManager."
---

## One program for a small network

Kea hands out addresses, and BIND answers names: two servers, two configurations, and a way for one to tell the other about each new lease, which *Dynamic updates and views* set up. **dnsmasq** does both in one program, for one small network: it lends addresses, and answers for the names of the machines it lent them to. It is what runs in most home routers, in libvirt's virtual networks and in OpenWrt. *A caching resolver* ran its DNS side; this lesson its DHCP side, and the names that come with it.

The package's unit is in the lab machine, stopped:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dhcp-lab lan

$ systemctl is-enabled dnsmasq; systemctl is-active dnsmasq; ls /etc/dnsmasq.d; grep -v "^#" /etc/dnsmasq.conf | grep -c .
disabled
inactive
README
0
```

**`/etc/dnsmasq.conf`** is all comments: an example of every option, as ISC's `kea-dhcp4.conf` is. Ubuntu's way is a file of your own in **`/etc/dnsmasq.d`**, which holds only a README. How the unit gets there:

```console runnable
$ grep -v "^#" /etc/default/dnsmasq | grep .; systemctl cat dnsmasq | grep -E "^(Exec|PIDFile|Type)"
CONFIG_DIR=/etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new
Type=forking
PIDFile=/run/dnsmasq/dnsmasq.pid
ExecStartPre=/usr/share/dnsmasq/systemd-helper checkconfig
ExecStart=/usr/share/dnsmasq/systemd-helper exec
ExecStartPost=/usr/share/dnsmasq/systemd-helper start-resolvconf
ExecStop=/usr/share/dnsmasq/systemd-helper stop-resolvconf
ExecReload=/bin/kill -HUP $MAINPID
```

**`CONFIG_DIR`**, in `/etc/default/dnsmasq`, is the directory the unit passes to dnsmasq, with the endings of files to skip there: the copies `dpkg` leaves when an upgrade meets a changed file. The unit runs a helper script three times: **`checkconfig`**, to check the configuration before starting, **`exec`**, to start dnsmasq, and **`start-resolvconf`**, to offer it to the machine as a DNS server. **`ExecReload`** sends the signal **HUP**, whose effect this lesson comes to.

## A configuration

```console runnable
$ sudo tee /etc/dnsmasq.d/lan.conf >/dev/null <<'EOF'
> # dnsmasq for lan0: addresses, and the names of the machines it gives them to
> interface=lan0
> bind-interfaces
> no-resolv
> domain=lan.test
> local=/lan.test/
> expand-hosts
>
> dhcp-range=192.168.10.100,192.168.10.149,255.255.255.0,1h
> dhcp-option=option:router,192.168.10.1
> dhcp-option=option:dns-server,192.168.10.1
> dhcp-host=52:54:00:00:10:01,pc1,192.168.10.10
> dhcp-authoritative
> log-dhcp
> EOF
```

One option a line, `name=value`, the names of `dnsmasq`'s long command-line options without their `--`.

- **`interface=lan0`**: serve `lan0`, for DHCP and DNS. dnsmasq adds the loopback interface, `lo`, by itself. **`bind-interfaces`** makes it listen on those interfaces' addresses only, rather than on every address at once, which would clash with the other DNS servers of the machine, as *A caching resolver* found.
- **`no-resolv`**: do not read `/etc/resolv.conf` for servers to forward to. The lab's LAN has none, and dnsmasq answers only for its own names.
- **`domain=lan.test`**: the LAN's DNS domain. dnsmasq adds it to the names its clients send, and sends it to them as option 15.
- **`local=/lan.test/`**: names under `lan.test` are answered from dnsmasq's own data only, and never forwarded.
- **`expand-hosts`**: the names in `/etc/hosts` without a dot get the domain too.
- **`dhcp-range`**: the pool, from `.100` to `.149`, with its mask and the lease's length, an hour. A range is what turns DHCP on: without one, dnsmasq serves DNS only.
- **`dhcp-option`**: an option to send, by name or by number: `option:router` is `3`. Without these two lines, dnsmasq sends its own address on the interface as router and DNS server anyway; they are written out here so that the file says it.
- **`dhcp-host`**: a reservation: the MAC, the name to give it, the address.
- **`dhcp-authoritative`**: this is the only server on the network. dnsmasq then NAKs requests for addresses it did not lend, at once, rather than leaving the client to wait.
- **`log-dhcp`**: log each exchange in full.

The names `dhcp-option` takes, with their numbers:

```console runnable
$ dnsmasq --help dhcp | head -n 12; dnsmasq --help dhcp | grep -c .
Known DHCP options:
  1 netmask
  2 time-offset
  3 router
  6 dns-server
  7 log-server
  9 lpr-server
 13 boot-file-size
 15 domain-name
 16 swap-server
 17 root-path
 18 extension-path
65

$ dnsmasq --help dhcp | grep -E " (router|dns-server|domain-name|ntp-server|domain-search|classless-static-route)$"
  3 router
  6 dns-server
 15 domain-name
 42 ntp-server
119 domain-search
121 classless-static-route
```

64 options it knows by name; any other goes by its number.

## Checking it

**`dnsmasq --test`** reads the configuration and says whether it would start. With a mistake in the file, `dhcp-rang` for `dhcp-range`:

```console runnable
$ grep -n "conf-dir" /etc/dnsmasq.conf
678:#conf-dir=/etc/dnsmasq.d
681:#conf-dir=/etc/dnsmasq.d,.bak
684:#conf-dir=/etc/dnsmasq.d/,*.conf

$ sudo sed -i "s/^dhcp-range=/dhcp-rang=/" /etc/dnsmasq.d/lan.conf; dnsmasq --test; echo "exit $?"; dnsmasq --test --conf-dir=/etc/dnsmasq.d; echo "exit $?"
dnsmasq: syntax check OK.
exit 0

dnsmasq: bad option at line 9 of /etc/dnsmasq.d/lan.conf
exit 1
```

The first `--test` says OK: it read `/etc/dnsmasq.conf`, whose **`conf-dir`** lines are commented out, and never saw `lan.conf`. Only the unit names the directory, from `CONFIG_DIR`. **`--conf-dir=/etc/dnsmasq.d`** checks what the unit would start with, and finds the line. An option name dnsmasq does not know:

```console runnable
$ sudo sed -i "s/^dhcp-rang=/dhcp-range=/; s/option:router,/option:routr,/" /etc/dnsmasq.d/lan.conf; dnsmasq --test --conf-dir=/etc/dnsmasq.d; echo "exit $?"

dnsmasq: bad dhcp-option at line 10 of /etc/dnsmasq.d/lan.conf
exit 1

$ sudo sed -i "s/option:routr,/option:router,/" /etc/dnsmasq.d/lan.conf; dnsmasq --test --conf-dir=/etc/dnsmasq.d; echo "exit $?"
dnsmasq: syntax check OK.
exit 0
```

A start with the broken file, `dhcp-rang` once more, fails:

```console runnable
$ sudo sed -i "s/^dhcp-range=/dhcp-rang=/" /etc/dnsmasq.d/lan.conf; sudo systemctl start dnsmasq; systemctl is-active dnsmasq; sudo journalctl -u dnsmasq -b -o cat | tail -n 4
Job for dnsmasq.service failed because the control process exited with error code.
See "systemctl status dnsmasq.service" and "journalctl -xeu dnsmasq.service" for details.
failed
FAILED to start up
dnsmasq.service: Control process exited, code=exited, status=1/FAILURE
dnsmasq.service: Failed with result 'exit-code'.
Failed to start dnsmasq.service - dnsmasq - A lightweight DHCP and caching DNS server.

$ sudo sed -i "s/^dhcp-rang=/dhcp-range=/" /etc/dnsmasq.d/lan.conf; sudo systemctl start dnsmasq; systemctl is-active dnsmasq
active
```

The journal says only **`FAILED to start up`**; `dnsmasq --test --conf-dir` names the line.

## Starting it

What it runs as, and what it said:

```console runnable
$ ps -o user,args -C dnsmasq
USER     COMMAND
dnsmasq  /usr/sbin/dnsmasq -x /run/dnsmasq/dnsmasq.pid -u dnsmasq -r /run/dnsmasq/resolv.conf -7 /etc/dnsmasq.d,.dpkg-dist,.dpkg-old,.dpkg-new --local-service --trust-anchor=.,20326,8,2,E06D44B80B8F1D39A95C0B0D7C65D08458E880409BBC683457104237C7F8EC8D --trust-anchor=.,38696,8,2,683D2D0ACB8C9B712A1948B27F741219298D0A450D612C483AF444A4C0FB2B16

$ sudo journalctl -u dnsmasq -b -o cat
Starting dnsmasq.service - dnsmasq - A lightweight DHCP and caching DNS server...
started, version 2.92 cachesize 150
compile time options: IPv6 GNU-getopt DBus no-UBus i18n IDN2 DHCP DHCPv6 no-Lua TFTP conntrack ipset nftset auth DNSSEC loop-detect inotify dumpfile
warning: ignoring resolv-file flag because no-resolv is set
warning: no upstream servers configured
DHCP, IP range 192.168.10.100 -- 192.168.10.149, lease time 1h
DHCP, sockets bound exclusively to interface lan0
using only locally-known addresses for lan.test
read /etc/hosts - 14 names
Started dnsmasq.service - dnsmasq - A lightweight DHCP and caching DNS server.
Dropped protocol specifier '.dnsmasq' from 'lo.dnsmasq'. Using 'lo' (ifindex=1).
Failed to set DNS configuration: Link lo is loopback device.
```

The helper's options: **`-x`**, the PID file; **`-u dnsmasq`**, the user it becomes; **`-r`**, a `resolv.conf` of its own, which `no-resolv` makes it ignore, and the log says so; **`-7`**, `--conf-dir` by its short name; **`--local-service`**, answer DNS only from the networks of its own interfaces, which matters only when no `interface=` line says where to listen; and two **`--trust-anchor`**s, the DS records of the root's keys, used only when `dnssec` is turned on, as *DNSSEC and hardening* did for BIND. The log: version 2.92, with what it was built with; no upstream servers, as meant; the range and its lease time; DHCP **bound exclusively** to `lan0`; `lan.test` from its own data only; and `/etc/hosts`, read. The last two lines come from the `start-resolvconf` step, which registers dnsmasq as the DNS server of `lo` with `resolvconf`. Here that is systemd-resolved's, and resolved takes no DNS server for a loopback interface. dnsmasq runs regardless.

```console runnable
$ sudo ss -Hulpn | grep dnsmasq; sudo ss -Htlpn | grep dnsmasq
UNCONN 0      0          127.0.0.1:53 0.0.0.0:* users:(("dnsmasq",pid=214,fd=8))
UNCONN 0      0       192.168.10.1:53 0.0.0.0:* users:(("dnsmasq",pid=214,fd=6))
UNCONN 0      0       0.0.0.0%lan0:67 0.0.0.0:* users:(("dnsmasq",pid=214,fd=4))
UNCONN 0      0              [::1]:53    [::]:* users:(("dnsmasq",pid=214,fd=10))
LISTEN 0      32         127.0.0.1:53 0.0.0.0:* users:(("dnsmasq",pid=214,fd=9))
LISTEN 0      32      192.168.10.1:53 0.0.0.0:* users:(("dnsmasq",pid=214,fd=7))
LISTEN 0      32             [::1]:53    [::]:* users:(("dnsmasq",pid=214,fd=11))
```

DNS on port 53, UDP and TCP, on `lan0`'s address and the loopback's: `bind-interfaces` at work, beside resolved's `127.0.0.53`. DHCP on port 67, **`0.0.0.0%lan0`**: every address, but only packets that came in on `lan0`, where the broadcasts of clients with no address arrive.

## Leases

```console runnable
$ sudo ip netns exec pc1 dhclient -v enp1s0 2>&1 | grep -E "^DHCP|bound"
DHCPDISCOVER on enp1s0 to 255.255.255.255 port 67 interval 3 (xid=0xe0951a60)
DHCPOFFER of 192.168.10.10 from 192.168.10.1
DHCPREQUEST for 192.168.10.10 on enp1s0 to 255.255.255.255 port 67 (xid=0x601a95e0)
DHCPACK of 192.168.10.10 from 192.168.10.1 (xid=0xe0951a60)
bound to 192.168.10.10 -- renewal in 1768 seconds.

$ sudo ip netns exec pc2 dhcpcd -4 enp2s0 2>&1 | grep -E "offered|leased"
enp2s0: offered 192.168.10.120 from 192.168.10.1
enp2s0: leased 192.168.10.120 for 3600 seconds

$ sudo cat /var/lib/misc/dnsmasq.leases
1793471317 52:54:00:00:10:02 192.168.10.120 pc2 ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02
1793471313 52:54:00:00:10:01 192.168.10.10 pc1 *
```

`pc1` has its reservation. `pc2` has `.120`, not the pool's first address: dnsmasq picks a client's address from a hash of its MAC, so that the same machine tends to get the same address even when its lease has run out. **`dhcp-sequential-ip`** lends them in order instead.

The lease file is **`/var/lib/misc/dnsmasq.leases`**, one line a lease, rewritten as leases change: when it ends, in seconds since 1970; the MAC; the address; the name; and the client ID, **`*`** when the client sent none. `dhclient` sent none; `pc2`'s is the one `dhcpcd` builds from its DUID.

## The log

```console runnable
$ sudo journalctl -u dnsmasq -b -o cat | grep "52:54:00:00:10:02" | head -n 4
2380127911 DHCPDISCOVER(lan0) 52:54:00:00:10:02
2380127911 DHCPOFFER(lan0) 192.168.10.120 52:54:00:00:10:02
2380127911 DHCPREQUEST(lan0) 192.168.10.120 52:54:00:00:10:02
2380127911 DHCPACK(lan0) 192.168.10.120 52:54:00:00:10:02 pc2

$ sudo journalctl -u dnsmasq -b -o cat | grep -E "DHCP(REQUEST|ACK)\(lan0\)"
3767868000 DHCPREQUEST(lan0) 192.168.10.10 52:54:00:00:10:01
3767868000 DHCPACK(lan0) 192.168.10.10 52:54:00:00:10:01 pc1
2380127911 DHCPREQUEST(lan0) 192.168.10.120 52:54:00:00:10:02
2380127911 DHCPACK(lan0) 192.168.10.120 52:54:00:00:10:02 pc2
```

A line a message: the message, the interface in parentheses, the address and the MAC, and in the ACK the name. The number in front is the exchange's **xid**, in decimal: `pc1`'s `3767868000` is the `0xe0951a60` that `dhclient` printed. One `grep` for it finds a whole exchange.

**`log-dhcp`** adds the rest: the tags, the options asked for and the options sent. `pc2`'s exchange in full, from another run, without the lines that name the range:

```console runnable
$ sudo journalctl -u dnsmasq -b -o cat | grep -E "^[0-9]+ " | grep -v "available DHCP range"
1955917155 client provides name: pc2
1955917155 DHCPDISCOVER(lan0) 52:54:00:00:10:02
1955917155 tags: lan0
1955917155 DHCPOFFER(lan0) 192.168.10.120 52:54:00:00:10:02
1955917155 requested options: 1:netmask, 121:classless-static-route, 3:router,
1955917155 requested options: 6:dns-server, 12:hostname, 15:domain-name,
1955917155 requested options: 26:mtu, 28:broadcast, 33:static-route, 42:ntp-server,
1955917155 requested options: 54:server-identifier, 119:domain-search
1955917155 next server: 192.168.10.1
1955917155 sent size:  1 option: 53 message-type  2
1955917155 sent size:  4 option: 54 server-identifier  192.168.10.1
1955917155 sent size:  4 option: 51 lease-time  1h
1955917155 sent size:  4 option: 58 T1  30m
1955917155 sent size:  4 option: 59 T2  52m30s
1955917155 sent size:  4 option:  1 netmask  255.255.255.0
1955917155 sent size:  4 option: 28 broadcast  192.168.10.255
1955917155 sent size:  8 option: 15 domain-name  lan.test
1955917155 sent size:  4 option:  6 dns-server  192.168.10.1
1955917155 sent size:  4 option:  3 router  192.168.10.1
1955917155 client provides name: pc2
1955917155 DHCPREQUEST(lan0) 192.168.10.120 52:54:00:00:10:02
1955917155 tags: lan0
1955917155 DHCPACK(lan0) 192.168.10.120 52:54:00:00:10:02 pc2
1955917155 requested options: 1:netmask, 121:classless-static-route, 3:router,
1955917155 requested options: 6:dns-server, 12:hostname, 15:domain-name,
1955917155 requested options: 26:mtu, 28:broadcast, 33:static-route, 42:ntp-server,
1955917155 requested options: 54:server-identifier, 119:domain-search
1955917155 next server: 192.168.10.1
1955917155 sent size:  1 option: 53 message-type  5
1955917155 sent size:  4 option: 54 server-identifier  192.168.10.1
1955917155 sent size:  4 option: 51 lease-time  1h
1955917155 sent size:  4 option: 58 T1  30m
1955917155 sent size:  4 option: 59 T2  52m30s
1955917155 sent size:  4 option:  1 netmask  255.255.255.0
1955917155 sent size:  4 option: 28 broadcast  192.168.10.255
1955917155 sent size:  8 option: 15 domain-name  lan.test
1955917155 sent size:  3 option: 12 hostname  pc2
1955917155 sent size:  4 option:  6 dns-server  192.168.10.1
1955917155 sent size:  4 option:  3 router  192.168.10.1
```

What the lines say:

- **`client provides name`**: option 12, which becomes its DNS name below.
- **`tags`**: the labels dnsmasq put on the request. `lan0`, the interface it came in on, is always one; a `dhcp-host`, `dhcp-mac` or `dhcp-vendorclass` line can set others, and `dhcp-option=tag:NAME,…` sends an option only to requests with that tag.
- **`requested options`**: the client's option 55, with dnsmasq's names.
- **`next server`**: `siaddr`, the server a network-booting machine fetches its boot file from, which dnsmasq's TFTP server can be.
- **`sent`**: each option, with its size in bytes. dnsmasq worked out T1 and T2 itself, half and seven eighths of the hour, and sent the hostname back in the ACK only.

## The LAN's names

What `domain`, `local` and the leases give:

```console runnable
$ dig +short @192.168.10.1 pc1.lan.test; dig +short @192.168.10.1 pc2.lan.test; dig +short @192.168.10.1 -x 192.168.10.10
192.168.10.10
192.168.10.120
pc1.lan.test.

$ sudo ip netns exec pc1 cat /etc/resolv.conf; sudo ip netns exec pc1 dig +search +short pc2
domain lan.test
search lan.test
nameserver 192.168.10.1
192.168.10.120

$ dig @192.168.10.1 pc2.lan.test | grep -E "status|flags|^pc2"
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 856
;; flags: qr aa rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
pc2.lan.test.		0	IN	A	192.168.10.120
```

Each client's name, from option 12 or from its `dhcp-host` line, is a name under `lan.test`, forward and reverse, for as long as its lease lasts. From `pc1`, with the `search` line its lease wrote, **`dig +search`** finds `pc2` by its short name. The answer is **`aa`**, dnsmasq's own, with a TTL of **0**, its default for names from leases, `/etc/hosts` and its configuration: a lease can end at any moment, so resolvers are told not to keep the answer. **`local-ttl`** sets another.

The names it does not have:

```console runnable
$ dig @192.168.10.1 nothing.lan.test | grep -E "status"; dig @192.168.10.1 www.example.com | grep -E "status"
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 56606
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, id: 6213
```

**`NXDOMAIN`** under `lan.test`, which is dnsmasq's to answer for, by `local=`. **`REFUSED`** for the rest: with no upstream server, dnsmasq has nowhere to send it. A `server=` line, or no `no-resolv`, gives it somewhere.

## /etc/hosts, and what a reload rereads

A machine set by hand, which DHCP never hears of, goes in `/etc/hosts`:

```console runnable
$ echo "192.168.10.30 printer" | sudo tee -a /etc/hosts; dig +short @192.168.10.1 printer.lan.test
192.168.10.30 printer

$ sudo systemctl reload dnsmasq; sleep 1; dig +short @192.168.10.1 printer.lan.test; sudo journalctl -u dnsmasq -b -o cat | tail -n 3
192.168.10.30
Reloading dnsmasq.service - dnsmasq - A lightweight DHCP and caching DNS server...
read /etc/hosts - 16 names
Reloaded dnsmasq.service - dnsmasq - A lightweight DHCP and caching DNS server.
```

Nothing, until the reload: dnsmasq reads `/etc/hosts` when it starts and when it gets HUP. **`read /etc/hosts - 16 names`**, two more than before: `printer`, and with `expand-hosts`, `printer.lan.test`.

A reservation for `pc2`, added to `lan.conf`, and a reload:

```console runnable
$ echo "dhcp-host=52:54:00:00:10:02,pc2,192.168.10.20" | sudo tee -a /etc/dnsmasq.d/lan.conf; sudo systemctl reload dnsmasq; sudo ip netns exec pc2 dhcpcd -4 -n enp2s0; sleep 8; sudo ip -n pc2 -br -4 addr show enp2s0
dhcp-host=52:54:00:00:10:02,pc2,192.168.10.20
sending signal HUP to pid 268
enp2s0@if14      UP             192.168.10.120/24

$ sudo systemctl restart dnsmasq; sudo ip netns exec pc2 dhcpcd -4 -n enp2s0; sleep 8; sudo ip -n pc2 -br -4 addr show enp2s0
sending signal HUP to pid 268
enp2s0@if14      UP             192.168.10.20/24

$ sudo cat /var/lib/misc/dnsmasq.leases; dig +short @192.168.10.1 pc2.lan.test
1793471333 52:54:00:00:10:02 192.168.10.20 pc2 ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02
1793471313 52:54:00:00:10:01 192.168.10.10 pc1 *
192.168.10.20
```

`sending signal HUP to pid 268` is not dnsmasq's: it is **`dhcpcd -n`** telling the `dhcpcd` that runs in `pc2` to ask again, as in *A DHCP server*. The reload did nothing for the reservation: HUP rereads `/etc/hosts` and a few files of data, and not the configuration. The restart read `lan.conf` again, and the leases file, so `pc1`'s lease survived it. To change reservations without a restart, keep them in a **`dhcp-hostsfile`**, one reservation a line, in `dhcp-host`'s words without `dhcp-host=`, which HUP does reread:

```console runnable
$ sudo sed -i "/^dhcp-host=52:54:00:00:10:02/d" /etc/dnsmasq.d/lan.conf; echo "dhcp-hostsfile=/etc/dnsmasq-hosts" | sudo tee -a /etc/dnsmasq.d/lan.conf; echo "52:54:00:00:10:02,pc2,192.168.10.21" | sudo tee /etc/dnsmasq-hosts; sudo systemctl restart dnsmasq
dhcp-hostsfile=/etc/dnsmasq-hosts
52:54:00:00:10:02,pc2,192.168.10.21

$ echo "52:54:00:00:10:02,pc2,192.168.10.22" | sudo tee /etc/dnsmasq-hosts; sudo systemctl reload dnsmasq; sudo ip netns exec pc2 dhcpcd -4 -n enp2s0; sleep 8; sudo ip -n pc2 -br -4 addr show enp2s0
52:54:00:00:10:02,pc2,192.168.10.22
sending signal HUP to pid 268
enp2s0@if14      UP             192.168.10.22/24
```

One restart to add the `dhcp-hostsfile` line, and from then on a reload is enough: `.22`, from a file changed while dnsmasq ran. **`dhcp-optsfile`** does the same for options.

A release takes the lease out of the file. **`dhcpcd -k`** sends the running `dhcpcd` the signal ALRM, which makes it release and exit:

```console runnable
$ sudo ip netns exec pc2 dhcpcd -4 -k enp2s0; sleep 1; sudo cat /var/lib/misc/dnsmasq.leases; sudo journalctl -u dnsmasq -b -o cat | grep DHCPRELEASE
sending signal ALRM to pid 268
waiting for pid 268 to exit
1793471313 52:54:00:00:10:01 192.168.10.10 pc1 *
2786171960 DHCPRELEASE(lan0) 192.168.10.22 52:54:00:00:10:02
```

| Change | What applies it |
| --- | --- |
| `/etc/hosts`, `addn-hosts` files | `systemctl reload dnsmasq` |
| `dhcp-hostsfile`, `dhcp-optsfile` files | `systemctl reload dnsmasq` |
| `/etc/dnsmasq.conf`, `/etc/dnsmasq.d/*` | `systemctl restart dnsmasq` |

```mistakes
- **`dnsmasq --test` on Ubuntu, with the configuration in `/etc/dnsmasq.d`.** It reads `/etc/dnsmasq.conf` only, and says OK. `dnsmasq --test --conf-dir=/etc/dnsmasq.d` checks what the unit starts with.
- **`systemctl reload dnsmasq` after changing its configuration.** HUP rereads `/etc/hosts` and the data files; a change to `dnsmasq.conf` or `dnsmasq.d` takes a restart.
- **Leaving out `bind-interfaces` on a machine with other DNS servers.** dnsmasq takes port 53 on every address at once, and fails to start, or another server does.
- **Expecting dnsmasq to resolve the Internet's names with `no-resolv` and no `server=`.** It answers `REFUSED` for every name it does not hold.
- **Expecting addresses in order.** dnsmasq picks from a hash of the MAC; `dhcp-sequential-ip` lends them in order.
- **Looking for a client's name before it has a lease.** dnsmasq knows a DHCP client's name from its request, for as long as its lease lasts.
```

```quiz
id: dsq-test
question: "On Ubuntu, `/etc/dnsmasq.d/lan.conf` has a mistake, and `dnsmasq --test` says `syntax check OK.` Why?"
options:
  - text: "Without `--conf-dir=/etc/dnsmasq.d`, it reads only `/etc/dnsmasq.conf`, which does not name the directory"
    correct: true
  - "`--test` checks only the DNS options"
  - "The mistake is only found when a client asks"
  - "`--test` needs `sudo` to read the files"
explain: "The unit passes the directory with `-7`, from `CONFIG_DIR` in `/etc/default/dnsmasq`. Its `checkconfig` step catches the mistake before every start, but says only `FAILED to start up`."
```

```quiz
id: dsq-reload
question: "Which of these does `systemctl reload dnsmasq` apply?"
options:
  - text: "A new line in `/etc/hosts`, or in the file `dhcp-hostsfile` names"
    correct: true
  - "A new `dhcp-host=` line in `/etc/dnsmasq.d/lan.conf`"
  - "A new `dhcp-range=` line"
  - "All of them"
explain: "The reload sends HUP, which rereads `/etc/hosts`, `addn-hosts`, `dhcp-hostsfile` and `dhcp-optsfile`. The configuration is read only at start."
```

```quiz
id: dsq-names
question: "`pc2` got a lease from dnsmasq, which has `domain=lan.test`. Where does the answer to `pc2.lan.test` come from?"
options:
  - text: "From the name `pc2` sent in its request, option 12, and the lease it got"
    correct: true
  - "From `/etc/hosts` on the lab machine"
  - "From a zone file dnsmasq writes for `lan.test`"
  - "From the DNS server upstream"
explain: "dnsmasq answers for its clients' names, forward and reverse, while their leases last, with a TTL of 0. A `dhcp-host` line can give the name instead."
```

```quiz
id: dsq-refused
question: "dnsmasq has `no-resolv` and no `server=` lines. What does it answer for `www.example.com`?"
options:
  - text: "`REFUSED`"
    correct: true
  - "`NXDOMAIN`"
  - "The address, from the root servers"
  - "Nothing: the query times out"
explain: "dnsmasq is a forwarder: it has no upstream server to send the name to. Under `local=/lan.test/` it would answer `NXDOMAIN` for a name it does not hold."
```

```quiz
id: dsq-leasefile
question: "A line of `/var/lib/misc/dnsmasq.leases` is `1793471313 52:54:00:00:10:01 192.168.10.10 pc1 *`. What is `1793471313`?"
options:
  - text: "When the lease ends, in seconds since 1970"
    correct: true
  - "When the lease started"
  - "The xid of the exchange that made it"
  - "The lease's length, in seconds"
explain: "The columns are the end of the lease, the MAC, the address, the name and the client ID, `*` when the client sent none. `date -d @1793471313` turns the first into a date."
```

```task
id: dsq-office
title: An office network
goal: |
  In the lab machine, serve `lan0` with dnsmasq: addresses from `192.168.10.50` to `192.168.10.99`, leases of 30 minutes, the lab machine as router and DNS server, and the DNS domain `office.test`, under which dnsmasq answers for its clients' names itself. Put the configuration in a file of its own in `/etc/dnsmasq.d`. Then get `pc2` a lease, so that `pc2.office.test` resolves to its address at `192.168.10.1`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
hints:
  - '`interface=lan0` and `bind-interfaces`; `domain=office.test` and `local=/office.test/`.'
  - '`dhcp-range=FIRST,LAST,MASK,30m`; `dhcp-option=option:router,…` and `option:dns-server`.'
  - '`dnsmasq --test --conf-dir=/etc/dnsmasq.d` checks the file; then start the unit, and `sudo ip netns exec pc2 dhcpcd -4 enp2s0`.'
checks:
  - name: dnsmasq runs, with its configuration in /etc/dnsmasq.d
    run: |
      lab run 'systemctl is-active dnsmasq; grep -lsr "^dhcp-range=" /etc/dnsmasq.d | grep -c .' | sed '2s/^[1-9][0-9]*$/a file in dnsmasq.d/'
    expect: |
      active
      a file in dnsmasq.d
  - name: pc2 has an address from the range
    run: |
      lab run 'ip -n pc2 -4 -br addr show enp2s0' | grep -Eo '192\.168\.10\.([5-9][0-9])/24' | head -n 1 | sed 's/.*/an address from the range/'
    expect: an address from the range
  - name: pc2's lease is 30 minutes, in office.test
    run: |
      lab run 'ip netns exec pc2 dhcpcd -4 -U enp2s0' | grep -E '^(dhcp_lease_time|domain_name)=' | sort
    expect: |
      dhcp_lease_time=1800
      domain_name=office.test
  - name: pc2.office.test is pc2's address
    run: |
      lab run 'a=$(ip -n pc2 -4 -br addr show enp2s0 | grep -o "192\.168\.10\.[0-9]*" | head -n 1); n=$(dig +short @192.168.10.1 pc2.office.test); if [ -n "$a" ] && [ "$a" = "$n" ]; then echo "the name is the address"; else echo "pc2 has $a, the name gives $n"; fi'
    expect: the name is the address
solution: |
  lab run 'printf "%s\n" interface=lan0 bind-interfaces no-resolv domain=office.test local=/office.test/ dhcp-range=192.168.10.50,192.168.10.99,255.255.255.0,30m dhcp-option=option:router,192.168.10.1 dhcp-option=option:dns-server,192.168.10.1 > /etc/dnsmasq.d/office.conf'
  lab run 'systemctl start dnsmasq; ip netns exec pc2 dhcpcd -4 enp2s0' >/dev/null 2>&1
```

```task
id: dsq-printer
title: The printer's address
goal: |
  In the lab machine, dnsmasq serves `lan0`, and `pc1` has a lease from its pool. `pc1` is the office printer: it must get `192.168.10.30` from now on, and be found as `printer.lan.test`. dnsmasq keeps its reservations in a file of their own; use it, and do not restart dnsmasq. Then get `pc1` onto its address.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/dnsmasq.d/lan.conf' <<'EOF'
  interface=lan0
  bind-interfaces
  no-resolv
  domain=lan.test
  local=/lan.test/
  dhcp-range=192.168.10.100,192.168.10.149,255.255.255.0,1h
  dhcp-option=option:router,192.168.10.1
  dhcp-option=option:dns-server,192.168.10.1
  dhcp-hostsfile=/etc/dnsmasq-hosts
  dhcp-authoritative
  EOF
  lab run ': > /etc/dnsmasq-hosts; systemctl start dnsmasq; ip netns exec pc1 dhclient enp1s0' >/dev/null 2>&1
hints:
  - 'The file is the one `dhcp-hostsfile` names. A line is `MAC,NAME,ADDRESS`; `pc1`''s MAC is `52:54:00:00:10:01`.'
  - '`sudo systemctl reload dnsmasq` rereads that file.'
  - '`pc1` keeps its address until it renews. `dhclient -r enp1s0`, then `dhclient enp1s0`, in `pc1`, gets a new lease now.'
checks:
  - name: pc1 has 192.168.10.30
    run: |
      lab run 'ip -n pc1 -4 -br addr show enp1s0' | grep -o '192\.168\.10\.30/24'
    expect: 192.168.10.30/24
  - name: printer.lan.test is 192.168.10.30
    run: |
      lab run 'dig +short @192.168.10.1 printer.lan.test'
    expect: 192.168.10.30
  - name: the reservation is in the hosts file
    run: |
      lab run 'grep -ci "52:54:00:00:10:01" /etc/dnsmasq-hosts' | sed 's/^[1-9][0-9]*$/in the file/'
    expect: in the file
  - name: dnsmasq was not restarted
    run: |
      lab run 'journalctl -u dnsmasq -b -o cat | grep -c "^started, version"'
    expect: "1"
solution: |
  lab run 'echo 52:54:00:00:10:01,printer,192.168.10.30 > /etc/dnsmasq-hosts; systemctl reload dnsmasq'
  lab run 'ip netns exec pc1 dhclient -r enp1s0; ip netns exec pc1 dhclient enp1s0' >/dev/null 2>&1
```

```task
id: dsq-broken
title: dnsmasq will not start
goal: |
  In the lab machine, dnsmasq fails to start with its file `/etc/dnsmasq.d/lan.conf`. Fix the file, keeping what it means to say: addresses from `.100` to `.149`, and `192.0.2.53` as the DNS server. Start dnsmasq, and get `pc2` a lease from it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/dnsmasq.d/lan.conf' <<'EOF'
  interface=lan0
  bind-interfaces
  no-resolv
  dhcp-rnage=192.168.10.100,192.168.10.149,255.255.255.0,1h
  dhcp-option=option:dns-servr,192.0.2.53
  EOF
  lab run 'systemctl start dnsmasq' >/dev/null 2>&1 || true
hints:
  - '`sudo journalctl -u dnsmasq` says only that it failed. `dnsmasq --test --conf-dir=/etc/dnsmasq.d` names the line.'
  - 'There is more than one mistake. `dnsmasq --help dhcp` lists the option names.'
  - 'Then `sudo systemctl start dnsmasq`, and `sudo ip netns exec pc2 dhcpcd -4 enp2s0`.'
checks:
  - name: dnsmasq runs
    run: |
      lab run 'systemctl is-active dnsmasq'
    expect: active
  - name: pc2 has an address from the range
    run: |
      lab run 'ip -n pc2 -4 -br addr show enp2s0' | grep -Eo '192\.168\.10\.1([0-3][0-9]|4[0-9])/24' | head -n 1 | sed 's/.*/an address from the range/'
    expect: an address from the range
  - name: pc2 was given 192.0.2.53 as its DNS server
    run: |
      lab run 'ip netns exec pc2 dhcpcd -4 -U enp2s0' | grep '^domain_name_servers='
    expect: domain_name_servers=192.0.2.53
solution: |
  lab run 'sed -i "s/^dhcp-rnage=/dhcp-range=/; s/option:dns-servr,/option:dns-server,/" /etc/dnsmasq.d/lan.conf; systemctl start dnsmasq; ip netns exec pc2 dhcpcd -4 enp2s0 >/dev/null 2>&1'
```
