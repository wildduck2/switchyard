---
id: the-client-side
title: "The client side"
summary: "Open up the machine's own side of a lookup: the lines of `/etc/resolv.conf` and the program that wrote them, systemd-resolved with its stub at `127.0.0.53`, its configuration and its four ways with `/etc/resolv.conf`, `resolvectl` to look names up, read the cache and watch every question, a domain sent to a server of its own, and which resolver answered."
minutes: 50
objectives:
  - Read the lines of `/etc/resolv.conf`, and tell from the file which program wrote it
  - Hand a machine's lookups to systemd-resolved, with a drop-in in `resolved.conf.d` and `/etc/resolv.conf` linked to its stub, and name its four `resolv.conf` modes
  - Look names up with `resolvectl query`, and tell an answer from the network, from the cache and from resolved itself
  - Send one domain's names to a server of their own with a link's DNS server and a routing domain
  - Watch the questions programs ask with `resolvectl monitor`, and read resolved's cache and statistics
sources:
  - title: "systemd-resolved.service(8)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html
  - title: "resolved.conf(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/resolved.conf.html
  - title: "resolvectl(1)"
    url: https://www.freedesktop.org/software/systemd/man/latest/resolvectl.html
  - title: "nss-resolve(8)"
    url: https://www.freedesktop.org/software/systemd/man/latest/nss-resolve.html
  - title: "resolv.conf(5)"
    url: https://man7.org/linux/man-pages/man5/resolv.conf.5.html
resources:
  - title: "Fedora Magazine: systemd-resolved, introduction to split DNS"
    url: https://fedoramagazine.org/systemd-resolved-introduction-to-split-dns/
    kind: article
    note: "How resolved picks a link's servers by domain, with a VPN's names as the example."
  - title: "ArchWiki: systemd-resolved"
    url: https://wiki.archlinux.org/title/Systemd-resolved
    kind: guide
    note: "The settings and modes on one page, with DNS over TLS, mDNS and LLMNR, which this lesson leaves out."
  - title: "systemd: resolved.conf drop-ins in Ubuntu, LP: #1668771"
    url: https://bugs.launchpad.net/ubuntu/+source/systemd/+bug/1668771
    kind: reference
    note: "The Ubuntu bug that `cache-no-negative.conf`, one of the package's two drop-ins, names."
---

## Two resolvers on one machine

*How DNS works* split a lookup between the stub resolver in the program, a recursive resolver and the authoritative servers, and *Name resolution failures*, in Network troubleshooting, broke the stub's path one part at a time: the `hosts:` line, `/etc/hosts`, `resolv.conf`'s servers, its search list and its timeouts. Ubuntu puts one more program on that path, **systemd-resolved**: a resolver service on the machine itself, which keeps a cache, sends each domain's names to the servers of the right network, and answers some names without asking anyone. In this module's lab machine it runs beside named:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dns-lab zones

$ systemctl is-active systemd-resolved named
active
active

$ grep '^hosts' /etc/nsswitch.conf
hosts:          files dns

$ ls -l /etc/resolv.conf; cat /etc/resolv.conf
-rw-r--r-- 1 root root 21 Oct 31 10:48 /etc/resolv.conf
nameserver 127.0.0.1
```

Both run, and programs use only one. The `hosts:` line sends a lookup to `/etc/hosts`, then to DNS, and DNS is the servers in `/etc/resolv.conf`: one, `127.0.0.1`, the machine's named. `/etc/resolv.conf` is a plain file, 21 bytes, which `dns-lab` wrote. resolved waits for questions on an address of its own, and nobody sends it any.

## resolv.conf, line by line

The C library reads the file at the first lookup, and again when it changes. Each line is a keyword and its values:

| Line | What it does |
|---|---|
| `nameserver ADDRESS` | A server to ask, up to three, in order; more are ignored |
| `search DOMAIN ...` | The domains a short name is tried in, in order |
| `domain DOMAIN` | The older form of a `search` with one domain. `search` and `domain` replace each other: the last one in the file wins |
| `options ndots:N` | Names with fewer dots than N get the search list first; 1 by default |
| `options timeout:N attempts:N` | Seconds to wait for each server, 5 by default, and rounds through the list, 2 by default |
| `options rotate` | Spread the questions over the servers instead of starting at the first |
| `options edns0` | Send EDNS, so that answers bigger than 512 bytes come back over UDP |
| `options trust-ad` | Keep the `ad` flag, *authenticated data*, in the answers: the server is trusted to have checked DNSSEC |
| `options no-aaaa` | Never ask for AAAA records |

*Name resolution failures* showed `search`, `ndots`, `timeout`, `attempts`, `rotate` and `no-aaaa` at work. Two environment variables change them for one program: **`LOCALDOMAIN`** replaces the search list, and **`RES_OPTIONS`** adds options. Nothing in the file says who wrote it, unless the writer says so in a comment. The ones systemd-resolved writes say so:

```console runnable
$ head -n 2 /run/systemd/resolve/stub-resolv.conf /run/systemd/resolve/resolv.conf /usr/lib/systemd/resolv.conf
==> /run/systemd/resolve/stub-resolv.conf <==
# This is /run/systemd/resolve/stub-resolv.conf managed by man:systemd-resolved(8).
# Do not edit.

==> /run/systemd/resolve/resolv.conf <==
# This is /run/systemd/resolve/resolv.conf managed by man:systemd-resolved(8).
# Do not edit.

==> /usr/lib/systemd/resolv.conf <==
# This file belongs to man:systemd-resolved(8). Do not edit.
#

$ grep -v '^#' /run/systemd/resolve/stub-resolv.conf

nameserver 127.0.0.53
options edns0 trust-ad
search .
```

Three files, none of them `/etc/resolv.conf`. NetworkManager writes `# Generated by NetworkManager` on its own copy, and the `resolvconf` package a line of its own. **`stub-resolv.conf`** sends every question to **`127.0.0.53`**, the address resolved listens on, its **stub**, with `edns0` and `trust-ad`, which the stub supports. **`search .`**, the root as the only domain, is no search list at all: resolved writes it so that the C library does not make one from the machine's own name, as it does when a file has neither `search` nor `domain`.

## What resolved makes of resolv.conf

**`resolvectl`** is resolved's command-line tool. **`resolvectl query`** asks resolved for a name, directly, without the C library, and **`resolvectl status`** prints resolved's global settings, then each network link's; the first part:

```console runnable
$ resolvectl query www.lab.test
www.lab.test: 2001:db8:200:1::2
              10.200.1.2
              (lab1.lab.test)

-- Information acquired via protocol DNS in 2.0ms.
-- Data is authenticated: no; Data was acquired via local or encrypted transport: no
-- Data from: network

$ resolvectl status | sed -n '/^Global/,/^$/p'
Global
         Protocols: -LLMNR -mDNS -DNSOverTLS DNSSEC=no/unsupported
  resolv.conf mode: foreign
Current DNS Server: 127.0.0.1
       DNS Servers: 127.0.0.1
```

resolved answered, with both addresses and, in brackets, the name the CNAME led to. **`Protocols`** lists what resolved may use besides DNS, each off with a `-`: **LLMNR** and **mDNS**, two ways of asking the machines on the local network for their names, and **DNS over TLS**, encrypted questions; **`DNSSEC=no/unsupported`** is the setting, no checking of signatures, then whether DNSSEC is in use, which with the setting off it is not. **`resolv.conf mode: foreign`** says `/etc/resolv.conf` is not one of resolved's files. resolved then takes the file as someone else's, and reads its servers from it as its own when it needs a server: **`DNS Servers: 127.0.0.1`** came from the file, and **`Current DNS Server`** is the one of them it asks now. Before its first question, `status` may show no servers at all. resolved names four modes, each by what `/etc/resolv.conf` is:

| Mode | `/etc/resolv.conf` is | Programs ask |
|---|---|---|
| **`stub`** | a link to `/run/systemd/resolve/stub-resolv.conf` | resolved at `127.0.0.53`, with resolved's search domains |
| **`static`** | a link to `/usr/lib/systemd/resolv.conf` | resolved at `127.0.0.53`, with no search domains; the file never changes |
| **`uplink`** | a link to `/run/systemd/resolve/resolv.conf` | the servers resolved itself asks, around resolved |
| **`foreign`** | anything else | whatever the file says; resolved reads it for its own servers |

An installed Ubuntu is in `stub`: the package makes the link when it is installed. The machine's file came from `dns-lab`.

## Handing it the lookups

resolved reads **`/etc/systemd/resolved.conf`**, and the **drop-ins**, `*.conf` files in a `resolved.conf.d` folder, after it, as `systemctl edit` does for units. The main file holds only commented lines, each a setting with its default:

```console runnable
$ grep '^#[A-Z]' /etc/systemd/resolved.conf
#DNS=
#FallbackDNS=
#Domains=
#DNSSEC=no
#DNSOverTLS=no
#MulticastDNS=no
#LLMNR=no
#Cache=yes
#CacheFromLocalhost=no
#DNSStubListener=yes
#DNSStubListenerExtra=
#ReadEtcHosts=yes
#ResolveUnicastSingleLabel=no
#StaleRetentionSec=0
#RefuseRecordTypes=

$ systemd-analyze cat-config systemd/resolved.conf | grep -E '^# /.*conf$|^[[A-Z]'
# /etc/systemd/resolved.conf
[Resolve]
# /usr/lib/systemd/resolved.conf.d/00-disable-mdns.conf
[Resolve]
MulticastDNS=no
# /usr/lib/systemd/resolved.conf.d/cache-no-negative.conf
[Resolve]
Cache=no-negative
```

| Setting | What it sets |
|---|---|
| `DNS=` | The global servers, asked for any name no link claims |
| `FallbackDNS=` | Servers for when no other is known; Ubuntu's package sets none |
| `Domains=` | The global search domains |
| `DNSSEC=`, `DNSOverTLS=` | Check signatures; encrypt the questions |
| `Cache=` | Keep answers: `yes`, `no`, or `no-negative`, which keeps no *no* |
| `CacheFromLocalhost=` | Keep answers from a server on `127.0.0.0/8` or `::1` too |
| `DNSStubListener=` | Listen on `127.0.0.53` and `127.0.0.54` |
| `ReadEtcHosts=` | Answer from `/etc/hosts` |
| `ResolveUnicastSingleLabel=` | Send a name with no dot, such as `www`, to DNS |

**`systemd-analyze cat-config`** prints a file and its drop-ins in the order they are read, each under a comment with its path: the main file, then the package's two drop-ins in `/usr/lib/systemd/resolved.conf.d`, mDNS off and no negative answers kept. A later line wins over an earlier one, and a drop-in in `/etc` with the same name as one in `/usr/lib` replaces it. A drop-in of your own gives resolved named as its server and `lab.test` as its search domain; resolved reads its configuration when it starts, so restart it. Then link `/etc/resolv.conf` to the stub file, as the package does:

```console runnable
$ sudo mkdir -p /etc/systemd/resolved.conf.d

$ printf '[Resolve]\nDNS=127.0.0.1\nDomains=lab.test\n' | sudo tee /etc/systemd/resolved.conf.d/lab.conf
[Resolve]
DNS=127.0.0.1
Domains=lab.test

$ sudo systemctl restart systemd-resolved

$ sudo ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

$ ls -l /etc/resolv.conf; grep -v '^#' /etc/resolv.conf
lrwxrwxrwx 1 root root 39 Oct 31 10:48 /etc/resolv.conf -> ../run/systemd/resolve/stub-resolv.conf

nameserver 127.0.0.53
options edns0 trust-ad
search lab.test

$ resolvectl status | sed -n '/^Global/,/^$/p'
Global
         Protocols: -LLMNR -mDNS -DNSOverTLS DNSSEC=no/unsupported
  resolv.conf mode: stub
       DNS Servers: 127.0.0.1
        DNS Domain: lab.test

$ getent ahostsv4 www
10.200.1.2      STREAM lab1.lab.test
10.200.1.2      DGRAM
10.200.1.2      RAW

$ dig www.lab.test | grep SERVER
;; SERVER: 127.0.0.53#53(127.0.0.53) (UDP)
```

The link is relative, `../run/...`, which works from `/etc` in a chroot or a container's tree as well. resolved wrote its search domain into the stub file, `search lab.test`, so the C library tries a short name in `lab.test`: `www` became `www.lab.test`, a CNAME to `lab1.lab.test`. `dig`'s `SERVER` line says it asked `127.0.0.53`, the stub; which server resolved asked in turn, `dig` cannot see. The path is now program, C library, resolved, named, and the lab's internet behind named.

## Asking resolved

**`resolvectl query`** asks resolved for a name's addresses, or a record type with **`-t`**; **`resolvectl service`** looks up an SRV record and the addresses of the host it names:

```console runnable
$ resolvectl query -t MX lab.test
lab.test IN MX 10 mail.lab.test

-- Information acquired via protocol DNS in 1.4ms.
-- Data is authenticated: no; Data was acquired via local or encrypted transport: no
-- Data from: network

$ resolvectl service _imaps._tcp.lab.test
_imaps._tcp.lab.test: mail.lab.test:993 [priority=0, weight=1]
                      10.200.1.2
                      (_imaps._tcp/lab.test)

-- Information acquired via protocol DNS in 1.5ms.
-- Data is authenticated: no; Data was acquired via local or encrypted transport: no
-- Data from: network

$ resolvectl query nothere.lab.test; echo "exit $?"
nothere.lab.test: Name 'nothere.lab.test' not found
exit 1

$ resolvectl query -t CAA lab.test; echo "exit $?"
lab.test: resolve call failed: Name 'lab.test' does not have any RR of the requested type
exit 1
```

Each answer ends with three lines: how long it took, over which protocol; whether it is **authenticated**, checked with DNSSEC, and whether it came over a **local or encrypted transport**, which no eavesdropper on the network could have changed; and where resolved found it, **`Data from:`**, here **`network`**, a server's answer. `resolvectl service` found the SRV record, then `mail.lab.test`'s address, in one call. The two kinds of *no* from *Records* come out as words, NXDOMAIN as `not found` and NODATA as `does not have any RR of the requested type`, both with exit status 1, unlike `dig`'s 0.

## Answers of its own

resolved answers some names without any server:

```console runnable
$ resolvectl query localhost _gateway lab1
localhost: 127.0.0.1                           -- link: lo
           ::1                                 -- link: lo

-- Information acquired via protocol DNS in 664us.
-- Data is authenticated: yes; Data was acquired via local or encrypted transport: yes
-- Data from: synthetic
_gateway: 10.200.1.1                           -- link: host0

-- Information acquired via protocol DNS in 1.8ms.
-- Data is authenticated: yes; Data was acquired via local or encrypted transport: yes
-- Data from: synthetic
lab1: 10.200.1.2

-- Information acquired via protocol DNS in 415us.
-- Data is authenticated: yes; Data was acquired via local or encrypted transport: yes
-- Data from: synthetic

$ grep lab /etc/hosts
10.200.1.2 lab1
10.200.2.2 lab2
10.200.3.2 lab3

$ resolvectl query 10.200.2.2
10.200.2.2: lab2

-- Information acquired via protocol DNS in 623us.
-- Data is authenticated: yes; Data was acquired via local or encrypted transport: yes
-- Data from: synthetic
```

**`synthetic`**: made by resolved, and trusted as such, `authenticated: yes`. `localhost` is always the loopback addresses; **`_gateway`** is the router of the default route, on `host0`; `lab1` is the machine's own name, and `lab2` an address in `/etc/hosts`, which resolved reads with `ReadEtcHosts=yes`, the way the `myhostname` and `files` sources of *Hostnames and local names* answer. **`-- link:`** names the network interface an address belongs to. A name with no dot is the other case resolved handles itself:

```console runnable
$ dig @127.0.0.53 www | grep -E 'status|flags'
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, id: 51733
;; flags: qr aa rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 65494

$ resolvectl query www
www: 2001:db8:200:1::2
     10.200.1.2
     (lab1.lab.test)

-- Information acquired via protocol DNS in 965us.
-- Data is authenticated: no; Data was acquired via local or encrypted transport: no
-- Data from: network
```

**`REFUSED`**: with `ResolveUnicastSingleLabel=no`, resolved sends no single-label name to a DNS server, since no server on the internet has an answer for one, and `dig` sends the name as it is typed. `resolvectl query www` goes through resolved's own search list, and asks `www.lab.test`; the C library had done the same with the stub file's `search` line for `getent`. `udp: 65494` is the size of the answers the stub accepts over UDP, nearly the most a UDP packet can carry.

## The cache

resolved keeps answers, except that the second time is no faster here:

```console runnable
$ resolvectl query lab1.lab.test | tail -n 1
-- Data from: network

$ resolvectl query lab1.lab.test | tail -n 1
-- Data from: network

$ sudo resolvectl statistics
Transactions
                       Current Transactions:  0
                         Total Transactions: 16

Cache
                         Current Cache Size:  0
                                 Cache Hits:  0
                               Cache Misses: 16

Failure Transactions
                             Total Timeouts:  0
         Total Timeouts (Stale Data Served):  0
                    Total Failure Responses:  0
Total Failure Responses (Stale Data Served):  0

DNSSEC Verdicts
                                     Secure:  0
                                   Insecure:  0
                                      Bogus:  0
                              Indeterminate:  0

$ sudo resolvectl show-cache
Scope protocol=dns DNSSEC=no DNSOverTLS=no
No entries.
```

An empty cache, every question a miss. **`CacheFromLocalhost=no`**, the default, keeps no answer from a server on the loopback addresses: a server on the machine itself is usually a cache of its own, as named is, and two caches on one machine only keep the same answers twice. **`resolvectl statistics`** counts the questions, a **transaction** for each, the cache's size, hits and misses, failures, and the DNSSEC verdicts; it and **`resolvectl show-cache`**, which lists what the cache holds by **scope**, the protocol and link the answers came from, are for root. Let resolved keep named's answers:

```console runnable
$ printf '[Resolve]\nCacheFromLocalhost=yes\n' | sudo tee /etc/systemd/resolved.conf.d/cache.conf
[Resolve]
CacheFromLocalhost=yes

$ sudo systemctl restart systemd-resolved

$ resolvectl query lab1.lab.test | tail -n 1
-- Data from: network

$ resolvectl query lab1.lab.test | tail -n 1
-- Data from: cache

$ sudo resolvectl show-cache
Scope protocol=dns DNSSEC=no DNSOverTLS=no
lab1.lab.test IN A 10.200.1.2
lab1.lab.test IN AAAA 2001:db8:200:1::2

$ resolvectl flush-caches

$ sudo resolvectl show-cache
Scope protocol=dns DNSSEC=no DNSOverTLS=no
No entries.
```

**`Data from: cache`** the second time. `resolvectl query` asks for both A and AAAA, and both were kept, for their TTLs. A restart empties the cache, and so does **`resolvectl flush-caches`**, which any user may run. With Ubuntu's `Cache=no-negative`, an NXDOMAIN or a NODATA is never kept: named keeps those, as *How DNS works* showed.

## Watching the questions

**`resolvectl monitor`** prints every question resolved is asked, and its answer, until it is stopped. Run it for three seconds in the background, as root, and look a name up meanwhile:

```console runnable
$ (sudo timeout 3 resolvectl monitor > mon.txt &); sleep 1; getent hosts mail.lab.test; sleep 3
10.200.1.2      mail.lab.test

$ cat mon.txt; rm mon.txt
→ Q: mail.lab.test IN AAAA
← S: success
← A: lab.test IN SOA ns1.lab.test hostmaster.lab.test 2026103101 3600 600 1209600 300

→ Q: mail.lab.test.lab.test IN AAAA
← S: NXDOMAIN
← A: lab.test IN SOA ns1.lab.test hostmaster.lab.test 2026103101 3600 600 1209600 300

→ Q: mail.lab.test IN A
← S: success
← A: mail.lab.test IN A 10.200.1.2
```

One `getent`, three questions: **`→ Q:`** the question, **`← S:`** its status, **`← A:`** what came back. `getent hosts` asks for an IPv6 address first. `mail.lab.test` has none, and the answer is NODATA, `success` with only the SOA. The C library takes a NODATA as a reason to try the search list too, and asked `mail.lab.test.lab.test`, NXDOMAIN; then it asked for IPv4, and got the address. Every program's lookups pass through resolved now, so this is where to watch them, without `tcpdump`.

## One domain, its own server

Each network link can have servers and domains of its own, as a VPN has for its company's names: resolved sends each name to the link whose domain it is under, and the rest to the global servers. Send `shop.test` straight to its own server, `10.53.0.3`, over the `world` link:

```console runnable
$ sudo resolvectl dns world 10.53.0.3

$ sudo resolvectl domain world '~shop.test'

$ resolvectl status world
Link 12 (world)
    Current Scopes: DNS
         Protocols: -DefaultRoute -LLMNR -mDNS -DNSOverTLS DNSSEC=no/unsupported
       DNS Servers: 10.53.0.3
        DNS Domain: ~shop.test
     Default Route: no

$ resolvectl query www.shop.test
www.shop.test: 10.53.0.80                      -- link: world
               (shop.test)

-- Information acquired via protocol DNS in 1.8ms.
-- Data is authenticated: no; Data was acquired via local or encrypted transport: no
-- Data from: cache network

$ resolvectl query lab2.lab.test | head -n 1
lab2.lab.test: 10.200.2.2

$ resolvectl dns; resolvectl domain
Global: 127.0.0.1
Link 2 (tunl0):
Link 3 (gre0):
Link 4 (gretap0):
Link 5 (erspan0):
Link 6 (ip_vti0):
Link 7 (ip6_vti0):
Link 8 (sit0):
Link 9 (ip6tnl0):
Link 10 (ip6gre0):
Link 11 (host0):
Link 12 (world): 10.53.0.3
Global: lab.test
Link 2 (tunl0):
Link 3 (gre0):
Link 4 (gretap0):
Link 5 (erspan0):
Link 6 (ip_vti0):
Link 7 (ip6_vti0):
Link 8 (sit0):
Link 9 (ip6tnl0):
Link 10 (ip6gre0):
Link 11 (host0):
Link 12 (world): ~shop.test
```

**`resolvectl dns LINK SERVER`** gives a link its servers, and **`resolvectl domain LINK DOMAIN`** its domains. A domain with **`~`** in front is a **routing domain** only: names under it go to the link's servers, and it is not a search domain, so `www` is never tried as `www.shop.test`. Without the `~`, it is both. **`Current Scopes: DNS`** says the link now takes DNS questions. **`Default Route: no`** says it takes only the names under its domains: a VPN link with `yes` would get every name no other link claims as well. `www.shop.test` went over `world`, `-- link: world`, to shop's server; **`cache network`** says part of the answer came from each: the CNAME from the server, with `shop.test`'s address in the same reply, which resolved kept and then took from its cache. `lab2.lab.test` has no link: the global server, named. The links from `tunl0` to `ip6gre0` are the kernel's tunnel devices, which every network namespace has once their modules are loaded, with nothing set.

`resolvectl dns` and `resolvectl domain` with no arguments list every link's. What they set lasts until the link goes away, or **`resolvectl revert LINK`**. The programs that manage links set the same from their configuration: NetworkManager from a connection's `ipv4.dns` and `ipv4.dns-search`, networkd from a `.network` file's `DNS=` and `Domains=`, which netplan writes from `nameservers:`, as *Netplan* showed. resolved has a second stub besides `127.0.0.53`:

```console runnable
$ dig @127.0.0.54 www.shop.test | grep -E 'flags|SERVER'
;; flags: qr aa rd; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 65494
;; SERVER: 127.0.0.54#53(127.0.0.54) (UDP)

$ dig @127.0.0.53 www.shop.test | grep -E 'flags|SERVER'
;; flags: qr rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 65494
;; SERVER: 127.0.0.53#53(127.0.0.53) (UDP)

$ sudo ss -lunp 'sport = 53' | grep -E 'Local|resolve'
State  Recv-Q Send-Q                     Local Address:Port Peer Address:PortProcess
UNCONN 0      0                             127.0.0.54:53        0.0.0.0:*    users:(("systemd-resolve",pid=611,fd=19))
UNCONN 0      0                          127.0.0.53%lo:53        0.0.0.0:*    users:(("systemd-resolve",pid=611,fd=17))
```

**`127.0.0.54`** is the **proxy stub**: it picks the server as resolved does, by link and domain, and hands back that server's own reply, here shop's, `aa` with no `ra`, from the zone's authoritative server. `127.0.0.53` answers as a resolver, `ra`, from its cache when it can. The proxy is for programs that want a server's real replies, such as one that checks DNSSEC itself. `ss` shows both on resolved's process, `127.0.0.53` bound to `lo` alone. Any other DNS server on the machine must leave those two addresses free, as named does, which listens on its own addresses and `127.0.0.1`; one that takes port 53 on every address needs `DNSStubListener=no`, or to be told to listen on fewer, as *A caching resolver* does for dnsmasq. Take `world`'s settings back off:

```console runnable
$ sudo resolvectl revert world

$ resolvectl status world
Link 12 (world)
    Current Scopes: none
         Protocols: -DefaultRoute -LLMNR -mDNS -DNSOverTLS DNSSEC=no/unsupported
     Default Route: no
```

## Beyond the loopback

`127.0.0.53` is on the machine's loopback, which no other network namespace shares. A program in the `world` namespace reads the same `/etc/resolv.conf`:

```console runnable
$ sudo ip netns exec world dig +tries=1 +timeout=1 www.lab.test; echo "exit $?"
;; communications error to 127.0.0.53#53: connection refused

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> +tries=1 +timeout=1 www.lab.test
;; global options: +cmd
;; no servers could be reached
exit 9

$ sudo ip netns exec world dig +short @10.53.0.254 www.lab.test
lab1.lab.test.
10.200.1.2

$ grep -v '^#' /run/systemd/resolve/resolv.conf

nameserver 127.0.0.1
search lab.test
```

**`connection refused`** at once: the namespace's own `127.0.0.53` has nothing on it, and `dig` gives up with exit status 9, *no reply from server*. named also listens on `10.53.0.254`, the machine's end of the `world` link, and answers there. A container is in the same place: Docker sees the stub in the host's `/etc/resolv.conf`, and gives its containers the servers in **`/run/systemd/resolve/resolv.conf`** instead, the uplink file, which lists the servers resolved asks; kubelet's `--resolv-conf` is pointed there for the same reason. A server on the loopback, as here, is no use in a container either, and Docker then gives it public servers of its own.

## Asking resolved without the stub

The stub costs a DNS packet over the loopback and back. **`nss-resolve`**, the `resolve` source on the `hosts:` line, asks resolved directly instead, the way `resolvectl` does, and gives every program what resolved knows, its synthetic names and per-link routing included:

```console runnable
$ dpkg-query -W libnss-resolve
dpkg-query: no packages found matching libnss-resolve

$ exit
logout
```

Not installed. The package **`libnss-resolve`** adds it, and its line, which *Hostnames and local names* showed, is `hosts: files resolve [!UNAVAIL=return] dns`: resolved first, and the files and DNS only when resolved is not running. Ubuntu leaves it out, and sends programs to the stub through `dns`. The next lessons run `dns-lab`, which writes `/etc/resolv.conf` as a plain file again, so named answers programs directly from there on.

```mistakes
- **Editing `/etc/resolv.conf` when it is resolved's link.** The lines go into a file in `/run` that resolved writes over at its next change. Configure resolved, in a drop-in or through the program that manages the link.
- **Changing `resolved.conf` and not restarting resolved.** It reads its configuration when it starts.
- **Reading `SERVER: 127.0.0.53` as the server that answered.** It is resolved. `resolvectl query`, `resolvectl status` and `resolvectl monitor` say which link and server it asked.
- **`Domains=corp.example` for a link when only its servers should get those names.** Short names are tried in it too. Write `~corp.example`.
- **Expecting resolved to cache a local server's answers.** `CacheFromLocalhost=no` is the default.
- **Pointing a container or a network namespace at `127.0.0.53`.** Each has a loopback of its own. Give it the servers in `/run/systemd/resolve/resolv.conf`, on addresses it can reach.
- **Taking `dig www` as a test of a short name.** `dig` sends it as typed, and resolved refuses a name with no dot. Use `dig +search`, `getent` or `resolvectl query`.
```

```quiz
id: cs-mode
question: "`/etc/resolv.conf` is a link to `/run/systemd/resolve/resolv.conf`. Where do programs send their DNS questions?"
options:
  - text: "To the servers resolved itself asks, around resolved and its cache"
    correct: true
  - "To resolved at `127.0.0.53`"
  - "To resolved at `127.0.0.54`"
  - "Nowhere: resolved refuses to run in that mode"
explain: "That is the `uplink` mode. The stub file, `stub-resolv.conf`, names `127.0.0.53`; the uplink file lists resolved's own servers, for programs that cannot reach the stub."
```

```quiz
id: cs-foreign
question: "`resolvectl status` says `resolv.conf mode: foreign`, and no `resolved.conf` names a server. Where does resolved find servers to ask?"
options:
  - text: "In `/etc/resolv.conf`, which it reads as someone else's file"
    correct: true
  - "Nowhere: it answers only synthetic names"
  - "In its `FallbackDNS=` list, always"
  - "From `127.0.0.53`"
explain: "In foreign mode resolved is a reader of the file, not its writer, and takes its `nameserver` lines as servers of its own, reading them when it first needs a server."
```

```quiz
id: cs-tilde
question: "A VPN's link has `DNS Domain: ~corp.example` and `Default Route: no`. Which names go to its servers?"
options:
  - text: "Names under `corp.example`, and no others"
    correct: true
  - "Every name, `corp.example`'s first"
  - "Short names, tried as `NAME.corp.example`"
  - "None until the domain loses its `~`"
explain: "`~` makes it a routing domain alone: it picks the link for names under it, and is not added to the search list. With `Default Route: no`, no other name goes to the link."
```

```quiz
id: cs-local
question: "resolved's only server is named on `127.0.0.1`, and `resolvectl query` says `Data from: network` for the same name twice in a row. Why?"
options:
  - text: "`CacheFromLocalhost=no`: resolved keeps no answer from a server on the loopback"
    correct: true
  - "Ubuntu's `Cache=no-negative` turns the cache off"
  - "`resolvectl query` never reads the cache"
  - "named sends a TTL of 0"
explain: "A server on the machine is usually a cache already, so resolved does not keep its answers twice. `CacheFromLocalhost=yes` changes that; `no-negative` only keeps out the *no*s."
```

```quiz
id: cs-single
question: "With `search lab.test` in the stub file, `getent hosts www` finds `www.lab.test`, and `dig @127.0.0.53 www` gets `REFUSED`. Why?"
options:
  - text: "The C library applied the search list before asking; `dig` sent `www` as it is, and resolved sends no name without a dot to DNS"
    correct: true
  - "`dig` cannot ask `127.0.0.53`"
  - "`getent` reads `/etc/hosts` only"
  - "resolved refuses every question from `dig`"
explain: "`ResolveUnicastSingleLabel=no` is the default. `dig +search www` uses the search list, as `getent` does."
```

```task
id: cs-stub
title: Through resolved
goal: |
  In the lab machine, make programs look names up through systemd-resolved: `/etc/resolv.conf` must be resolved's stub file, resolved must ask the machine's named at `127.0.0.1`, and short names must be tried in `lab.test`. It must all still hold after resolved restarts.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - '`resolvectl status` names the mode of `/etc/resolv.conf`; the stub file is `/run/systemd/resolve/stub-resolv.conf`.'
  - '`resolvectl dns` sets a link''s servers until resolved restarts. The global ones come from a file in `/etc/systemd/resolved.conf.d`.'
  - 'A drop-in has a `[Resolve]` section, with `DNS=` and `Domains=`.'
checks:
  - name: /etc/resolv.conf is resolved's stub
    run: |
      lab run 'resolvectl status | grep "resolv.conf mode" | sed "s/^ *//"'
    expect: "resolv.conf mode: stub"
  - name: resolved keeps named and lab.test over a restart
    run: |
      lab run 'systemctl restart systemd-resolved; resolvectl dns | head -n 1; resolvectl domain | head -n 1'
    expect: |
      Global: 127.0.0.1
      Global: lab.test
  - name: a short name is found through resolved
    run: |
      lab run 'grep "^nameserver" /etc/resolv.conf; getent ahostsv4 www | head -n 1 | tr -s " "'
    expect: |
      nameserver 127.0.0.53
      10.200.1.2 STREAM lab1.lab.test
solution: |
  lab run 'mkdir -p /etc/systemd/resolved.conf.d; printf "[Resolve]\nDNS=127.0.0.1\nDomains=lab.test\n" > /etc/systemd/resolved.conf.d/lab.conf; systemctl restart systemd-resolved; ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf'
```

```task
id: cs-split
title: Shop's own server
goal: |
  The lab machine looks names up through systemd-resolved, and resolved asks named. Send the names under `shop.test`, and no others, straight to `shop.test`'s own server, `10.53.0.3`, over the `world` link. Short names must not be tried in `shop.test`, and `lab.test`'s names still go to named.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones; mkdir -p /etc/systemd/resolved.conf.d; printf "[Resolve]\nDNS=127.0.0.1\nDomains=lab.test\n" > /etc/systemd/resolved.conf.d/lab.conf; systemctl restart systemd-resolved; ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf'
hints:
  - '`resolvectl dns LINK SERVER` gives a link a server of its own.'
  - '`resolvectl domain LINK DOMAIN` gives it a domain; which form is only for routing, and not a search domain?'
  - '`resolvectl query NAME` ends the address line with `-- link: NAME` when a link''s server answered.'
checks:
  - name: shop.test's names go over world
    run: |
      lab run 'resolvectl query --cache=no mail.shop.test | head -n 1 | tr -s " "'
    expect: "mail.shop.test: 10.53.0.25 -- link: world"
  - name: world routes shop.test alone, and no short names
    run: |
      lab run 'resolvectl domain world | sed "s/.*: //"; resolvectl status world | grep "Default Route" | sed "s/^ *//"'
    expect: |
      ~shop.test
      Default Route: no
  - name: lab.test's names still go to named
    run: |
      lab run 'resolvectl query --cache=no lab2.lab.test | head -n 1 | tr -s " "'
    expect: "lab2.lab.test: 10.200.2.2"
solution: |
  lab run 'resolvectl dns world 10.53.0.3; resolvectl domain world "~shop.test"'
```

```task
id: cs-cache
title: Keep what named says
goal: |
  The lab machine looks names up through systemd-resolved, and resolved asks named, and keeps none of its answers. Make resolved answer a name it has just looked up from its cache, and keep it that way after resolved restarts. named stays the server resolved asks.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones; mkdir -p /etc/systemd/resolved.conf.d; printf "[Resolve]\nDNS=127.0.0.1\nDomains=lab.test\n" > /etc/systemd/resolved.conf.d/lab.conf; systemctl restart systemd-resolved; ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf'
hints:
  - '`sudo resolvectl statistics` counts the cache''s hits and misses.'
  - '`grep "^#[A-Z]" /etc/systemd/resolved.conf` lists the settings, with their defaults.'
  - 'One setting is about servers on the loopback.'
checks:
  - name: a second lookup comes from the cache, after a restart
    run: |
      lab run 'systemctl restart systemd-resolved; resolvectl query lab1.lab.test > /dev/null; resolvectl query lab1.lab.test | tail -n 1'
    expect: "-- Data from: cache"
  - name: named still answers resolved
    run: |
      lab run 'resolvectl query --cache=no www.lab.test | tail -n 1; resolvectl status | grep -c "DNS Servers: .*\(127.0.0.1\|10.200.1.2\)"'
    expect: |
      -- Data from: network
      1
solution: |
  lab run 'printf "[Resolve]\nCacheFromLocalhost=yes\n" > /etc/systemd/resolved.conf.d/cache.conf; systemctl restart systemd-resolved'
```
