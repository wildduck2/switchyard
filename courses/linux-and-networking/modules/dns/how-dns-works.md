---
id: how-dns-works
title: "How DNS works"
summary: "Follow one name from a program to its address: the stub resolver that asks, the recursive resolver that walks down from the root, and the authoritative servers that answer, walked by hand with `dig +norecurse`, watched with `tcpdump` and `dig +trace`, and cached, with the TTLs that count down and the answers that say no."
minutes: 50
objectives:
  - Say what the stub resolver, the recursive resolver and an authoritative server each do in a lookup
  - Walk a name down from the root by hand with `dig +norecurse`, and tell a referral from an answer
  - Read a reply's status, its flags `qr`, `aa`, `rd` and `ra`, and its four sections
  - Watch a recursive resolver's walk with `tcpdump` and `dig +trace`
  - Show an answer and a negative answer in the cache, their TTLs counting down, and empty the cache with `rndc flush`
sources:
  - title: "RFC 1034: Domain Names, Concepts and Facilities"
    url: https://www.rfc-editor.org/rfc/rfc1034
  - title: "RFC 1035: Domain Names, Implementation and Specification"
    url: https://www.rfc-editor.org/rfc/rfc1035
  - title: "RFC 2308: Negative Caching of DNS Queries"
    url: https://www.rfc-editor.org/rfc/rfc2308
  - title: "RFC 8109: Initializing a DNS Resolver with Priming Queries"
    url: https://www.rfc-editor.org/rfc/rfc8109
  - title: "RFC 9156: DNS Query Name Minimisation to Improve Privacy"
    url: https://www.rfc-editor.org/rfc/rfc9156
  - title: "BIND 9 Administrator Reference Manual: dig"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#dig-dns-lookup-utility
  - title: "BIND 9 Administrator Reference Manual: rndc"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#rndc-name-server-control-utility
resources:
  - title: "Julia Evans: A toy DNS resolver"
    url: https://jvns.ca/blog/2022/02/01/a-dns-resolver-in-80-lines-of-go/
    kind: guide
    note: "The same walk from the root, written as a short program, one referral at a time."
  - title: "root-servers.org"
    url: https://root-servers.org/
    kind: reference
    note: "The internet's 13 root server names, who runs each, and a map of the places that answer for them."
  - title: "IANA: Root Files"
    url: https://www.iana.org/domains/root/files
    kind: reference
    note: "The root hints file every resolver starts from, and the root zone itself."
---

## One name, three programs

A program that wants `www.shop.test`'s address does not walk the internet for it. Three kinds of program share the work:

- **The stub resolver** is a library in the program itself, glibc's for nearly everything on Linux. It reads `/etc/resolv.conf` for the address of one server, sends that server the whole question, and waits. *Name resolution failures*, in Network troubleshooting, followed it from `getaddrinfo` through the `hosts:` line; *The client side*, in this module, opens it up.
- **The recursive resolver** takes the question and finds the answer, however many servers that takes, then keeps it for the next program that asks. Your ISP's, your company's, or one on the machine itself.
- **The authoritative servers** each know one part of the names, a **zone**, and answer for it and nothing else. The root's servers know who has `test.`; `test.`'s know who has `shop.test`; `shop.test`'s know its names. Handing a part of the names to other servers is a **delegation**, made with **NS records**.

## The lab's internet

The lab machine has no way to the internet's root servers, so this module gives it a small internet of its own. In the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ getent hosts www.shop.test
```

Nothing: `getent hosts` asks the way any program does, and prints nothing when nothing answers. The machine's `/etc/resolv.conf` is empty, and with no `nameserver` line the stub asks the machine itself, where no DNS server runs yet. **`dns-lab`** makes the internet, starts the machine's own resolver, and points `/etc/resolv.conf` at it:

```console runnable
$ sudo /usr/local/lib/lab/dns-lab world

$ getent hosts www.shop.test
10.53.0.80      shop.test www.shop.test

$ cat /etc/resolv.conf
nameserver 127.0.0.1

$ systemctl is-active named world
active
active
```

Two `named`s, BIND's server, now run. **`named`** is the machine's resolver, on `127.0.0.1`, as the stock Ubuntu package configures it. **`world`** is the internet: one more `named`, in a network namespace also called `world`, which holds three addresses and answers on each as a separate server would:

```console runnable
$ sudo ip netns exec world ip -br addr show eth0
eth0@if12        UP             10.53.0.1/24 10.53.0.2/24 10.53.0.3/24 fe80::8835:a2ff:fef6:c26d/64

$ sudo ip netns exec world ss -Hulnp | tr -s " "
UNCONN 0 0 10.53.0.3:53 0.0.0.0:* users:(("named",pid=227,fd=70))
UNCONN 0 0 10.53.0.3:53 0.0.0.0:* users:(("named",pid=227,fd=69))
UNCONN 0 0 10.53.0.3:53 0.0.0.0:* users:(("named",pid=227,fd=71))
UNCONN 0 0 10.53.0.3:53 0.0.0.0:* users:(("named",pid=227,fd=68))
UNCONN 0 0 10.53.0.2:53 0.0.0.0:* users:(("named",pid=227,fd=62))
UNCONN 0 0 10.53.0.2:53 0.0.0.0:* users:(("named",pid=227,fd=63))
UNCONN 0 0 10.53.0.2:53 0.0.0.0:* users:(("named",pid=227,fd=61))
UNCONN 0 0 10.53.0.2:53 0.0.0.0:* users:(("named",pid=227,fd=60))
UNCONN 0 0 10.53.0.1:53 0.0.0.0:* users:(("named",pid=227,fd=51))
UNCONN 0 0 10.53.0.1:53 0.0.0.0:* users:(("named",pid=227,fd=50))
UNCONN 0 0 10.53.0.1:53 0.0.0.0:* users:(("named",pid=227,fd=49))
UNCONN 0 0 10.53.0.1:53 0.0.0.0:* users:(("named",pid=227,fd=48))

$ nproc
4
```

Port **53** on UDP, DNS's, on each address. Four sockets for each: named runs a worker thread for each CPU, here four, and gives each its own socket on every address, so the kernel spreads the queries over them. The three servers are:

| Address | Name | Answers for |
| --- | --- | --- |
| `10.53.0.1` | `a.root-servers.test` | the root, `.` |
| `10.53.0.2` | `ns.nic.test` | `test.` |
| `10.53.0.3` | `ns1.shop.test` | `shop.test` |

`test.` also delegates `lab.test` to the lab machine itself, `10.200.1.2`, which serves it from *Authoritative zones* on. Each run of `dns-lab` makes the world again, from nothing.

A resolver needs one fact to start: where the root's servers are. It is a file, the **root hints**:

```console runnable
$ cat /etc/world/root.hints
.                       3600000      NS    a.root-servers.test.
a.root-servers.test.     3600000      A     10.53.0.1

$ grep " A " /usr/share/dns/root.hints
A.ROOT-SERVERS.NET.      3600000      A     198.41.0.4
B.ROOT-SERVERS.NET.      3600000      A     170.247.170.2
C.ROOT-SERVERS.NET.      3600000      A     192.33.4.12
D.ROOT-SERVERS.NET.      3600000      A     199.7.91.13
E.ROOT-SERVERS.NET.      3600000      A     192.203.230.10
F.ROOT-SERVERS.NET.      3600000      A     192.5.5.241
G.ROOT-SERVERS.NET.      3600000      A     192.112.36.4
H.ROOT-SERVERS.NET.      3600000      A     198.97.190.53
I.ROOT-SERVERS.NET.      3600000      A     192.36.148.17
J.ROOT-SERVERS.NET.      3600000      A     192.58.128.30
K.ROOT-SERVERS.NET.      3600000      A     193.0.14.129
L.ROOT-SERVERS.NET.      3600000      A     199.7.83.42
M.ROOT-SERVERS.NET.      3600000      A     202.12.27.33
```

The lab's has one server; the internet's, which the `dns-root-data` package keeps in `/usr/share/dns`, has thirteen names, `A` to `M`, run by twelve organisations. Each address is **anycast**: the same address answers from many places around the world, and the network takes a query to the nearest. `dns-lab` gave the machine's named the lab's file in place of that one.

## Walking down by hand

Ask the root for `www.shop.test`, as a resolver would. **`+norecurse`** asks the server to answer from what it knows, and **`@10.53.0.1`** names the server, in place of the one in `/etc/resolv.conf`:

```console runnable
$ dig +norecurse @10.53.0.1 www.shop.test

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> +norecurse @10.53.0.1 www.shop.test
; (1 server found)
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 28746
;; flags: qr; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 2

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags:; udp: 1232
; COOKIE: 45f4b82654c4a310010000006ae5c2619e3db2b4a2e5cafa (good)
;; QUESTION SECTION:
;www.shop.test.			IN	A

;; AUTHORITY SECTION:
test.			86400	IN	NS	ns.nic.test.

;; ADDITIONAL SECTION:
ns.nic.test.		86400	IN	A	10.53.0.2

;; Query time: 1 msec
;; SERVER: 10.53.0.1#53(10.53.0.1) (UDP)
;; WHEN: Sat Oct 31 10:26:41 UTC 2026
;; MSG SIZE  rcvd: 107
```

Every DNS message, question or reply, has this shape. Line by line:

- **`opcode: QUERY`**: an ordinary question. **`status: NOERROR`**: nothing went wrong, which is not the same as an answer. **`id: 33585`**: the number dig chose for the question, which the reply must carry back.
- **`flags: qr`**: **qr**, this is a reply. Missing here: **aa**, *authoritative answer*, which a server sets when the name is in a zone it serves; **rd**, *recursion desired*, which `+norecurse` left off; and **ra**, *recursion available*, which a resolver sets.
- **`QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 2`**: how many records each section holds.
- **`OPT PSEUDOSECTION`**: **EDNS**, the extension that lets a reply over UDP be larger than DNS's first limit of 512 bytes: up to **1232** here, the size that fits in one packet on nearly every path. **`COOKIE`** is a token the server and dig trade, so that each can tell a real reply or question from one sent with a forged address; `good` means the reply carried back the half dig sent. The OPT record counts as one of the 2 additional records.
- **`QUESTION SECTION`**: the question, sent back: the name, the class **`IN`**, internet, and the type **`A`**, an IPv4 address.
- **`AUTHORITY SECTION`**: no answer, but **`test. NS ns.nic.test.`**: *`test.` is `ns.nic.test`'s*. This is a **referral**: the root does not know `www.shop.test`, and says who knows more.
- **`ADDITIONAL SECTION`**: **`ns.nic.test. A 10.53.0.2`**, the address of the server it named. That name is inside `test.`, the zone it points to, so a resolver could not look it up without already knowing the answer: the parent sends the address along, as **glue**.
- **`86400`** on each record is its **TTL**, the seconds a resolver may keep it: a day.
- The last four lines are dig's own: how long the reply took, the server that sent it, when, and its size.

Follow the referral. **`+noall`** turns every section of dig's output off, and `+authority +additional` turn those two back on:

```console runnable
$ dig +norecurse +noall +authority +additional @10.53.0.2 www.shop.test
shop.test.		86400	IN	NS	ns1.shop.test.
ns1.shop.test.		86400	IN	A	10.53.0.3
```

Another referral, one level down: `shop.test` is `ns1.shop.test`'s, at `10.53.0.3`. Ask it:

```console runnable
$ dig +norecurse @10.53.0.3 www.shop.test

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> +norecurse @10.53.0.3 www.shop.test
; (1 server found)
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 42491
;; flags: qr aa; QUERY: 1, ANSWER: 2, AUTHORITY: 1, ADDITIONAL: 2

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags:; udp: 1232
; COOKIE: ceda1e763f8516df010000006ae5c26289213125c0163396 (good)
;; QUESTION SECTION:
;www.shop.test.			IN	A

;; ANSWER SECTION:
www.shop.test.		3600	IN	CNAME	shop.test.
shop.test.		3600	IN	A	10.53.0.80

;; AUTHORITY SECTION:
shop.test.		3600	IN	NS	ns1.shop.test.

;; ADDITIONAL SECTION:
ns1.shop.test.		3600	IN	A	10.53.0.3

;; Query time: 0 msec
;; SERVER: 10.53.0.3#53(10.53.0.3) (UDP)
;; WHEN: Sat Oct 31 10:26:42 UTC 2026
;; MSG SIZE  rcvd: 134
```

**`aa`**: this server serves the zone the name is in, and its word is final. The answer has two records: **`CNAME`**, *`www.shop.test` is another name for `shop.test`*, and `shop.test`'s address, **`10.53.0.80`**, which the server adds because it has it. The authority section names the zone's servers, and their TTLs are an hour, `3600`, as the zone's owner set them; the referrals' were the parents' copies, with the parents' TTLs.

A referral and an answer, side by side:

| | A referral | An answer |
| --- | --- | --- |
| `aa` | no | yes |
| ANSWER | 0 | the records |
| AUTHORITY | NS records of a zone below | the zone's own NS records, or its SOA for *no* |
| ADDITIONAL | glue, the servers' addresses | anything else useful |

## Asking for recursion

dig sets **rd** unless told not to. The root's server ignores it:

```console runnable
$ dig @10.53.0.1 www.shop.test | grep -E "flags|WARNING"
;; flags: qr rd; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 2
;; WARNING: recursion requested but not available
; EDNS: version: 0, flags:; udp: 1232
```

`rd` came back, as a reply copies it, but no **`ra`**: this server does not recurse, so the reply is the same referral, and dig warns. An authoritative server that also recursed for anyone would do the internet's lookups for strangers, and serve them from a cache they could fill. Now the machine's own resolver, the one `/etc/resolv.conf` names:

```console runnable
$ dig www.shop.test

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> www.shop.test
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 9954
;; flags: qr rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags:; udp: 1232
; COOKIE: 2b3abb642569df8f010000006ae5c26293304ead6038833c (good)
;; QUESTION SECTION:
;www.shop.test.			IN	A

;; ANSWER SECTION:
www.shop.test.		3598	IN	CNAME	shop.test.
shop.test.		3598	IN	A	10.53.0.80

;; Query time: 0 msec
;; SERVER: 127.0.0.1#53(127.0.0.1) (UDP)
;; WHEN: Sat Oct 31 10:26:42 UTC 2026
;; MSG SIZE  rcvd: 100
```

**`rd ra`** and no **`aa`**: the answer is right, found by a resolver that does not serve `shop.test`. **`SERVER: 127.0.0.1`** is the machine's named. The TTL is already below `3600`: `getent` asked for the same name a little earlier, and the resolver kept the answer, as *The cache* shows below. The authority section is empty: named leaves it out of the answers it finds by recursion, as its default `minimal-responses no-auth-recursive` says.

## Watching the resolver work

**`rndc`** controls a running named, and **`rndc flush`** empties its cache, so the next question starts from the root. Capture on `world`, the machine's side of the link to the world's servers, while the resolver looks the name up. The capture runs in the background for four seconds, in parentheses so that the shell does not report it as a job:

```console runnable
$ sudo rndc flush

$ (sudo timeout 4 tcpdump -ni world port 53 &); sleep 1; dig +short www.shop.test; sleep 4
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on world, link-type EN10MB (Ethernet), snapshot length 262144 bytes
shop.test.
10.53.0.80
10:26:43.782286 IP 10.53.0.254.57870 > 10.53.0.1.53: 2381 [1au] NS? . (40)
10:26:43.782340 IP 10.53.0.254.54499 > 10.53.0.1.53: 48372 [1au] NS? test. (45)
10:26:43.782455 IP 10.53.0.1.53 > 10.53.0.254.57870: 2381*- 2/0/2 NS a.root-servers.test., RRSIG (198)
10:26:43.782455 IP 10.53.0.1.53 > 10.53.0.254.54499: 48372- 0/3/2 (241)
10:26:43.782803 IP 10.53.0.254.36724 > 10.53.0.1.53: 11551% [1au] AAAA? ns.nic.test. (68)
10:26:43.782834 IP 10.53.0.254.42297 > 10.53.0.2.53: 40288 [1au] NS? shop.test. (50)
10:26:43.782942 IP 10.53.0.254.43538 > 10.53.0.1.53: 3580 [1au] DNSKEY? . (56)
10:26:43.782943 IP 10.53.0.1.53 > 10.53.0.254.36724: 11551- 0/3/2 (241)
10:26:43.782976 IP 10.53.0.2.53 > 10.53.0.254.42297: 40288- 0/3/2 (226)
10:26:43.783007 IP 10.53.0.1.53 > 10.53.0.254.43538: 3580*- 2/0/1 DNSKEY, RRSIG (229)
10:26:43.783048 IP 10.53.0.254.46240 > 10.53.0.2.53: 60489% [1au] AAAA? ns.nic.test. (52)
10:26:43.783138 IP 10.53.0.2.53 > 10.53.0.254.46240: 60489*- 0/4/1 (356)
10:26:43.783186 IP 10.53.0.254.35360 > 10.53.0.3.53: 16378 [1au] A? www.shop.test. (54)
10:26:43.783268 IP 10.53.0.3.53 > 10.53.0.254.35360: 16378*- 2/1/2 CNAME shop.test., A 10.53.0.80 (134)
10:26:43.783296 IP 10.53.0.254.34131 > 10.53.0.1.53: 45171% [1au] AAAA? ns1.shop.test. (70)
10:26:43.783352 IP 10.53.0.1.53 > 10.53.0.254.34131: 45171- 0/3/2 (250)
10:26:43.783409 IP 10.53.0.254.45894 > 10.53.0.2.53: 21509% [1au] AAAA? ns1.shop.test. (70)
10:26:43.783464 IP 10.53.0.2.53 > 10.53.0.254.45894: 21509- 0/3/2 (226)
10:26:43.783542 IP 10.53.0.254.48024 > 10.53.0.3.53: 55426% [1au] AAAA? ns1.shop.test. (70)
10:26:43.783596 IP 10.53.0.3.53 > 10.53.0.254.48024: 55426*- 0/1/1 (117)
10:26:43.783972 IP 10.53.0.254.41233 > 10.53.0.2.53: 50051 [1au] DS? shop.test. (66)
10:26:43.784027 IP 10.53.0.2.53 > 10.53.0.254.41233: 50051*- 0/4/1 (346)
10:26:43.784129 IP 10.53.0.254.51675 > 10.53.0.2.53: 48318 [1au] DNSKEY? test. (61)
10:26:43.784189 IP 10.53.0.2.53 > 10.53.0.254.51675: 48318*- 2/0/1 DNSKEY, RRSIG (241)
10:26:43.785261 IP 10.53.0.254.44946 > 10.53.0.3.53: 65186 [1au] A? shop.test. (66)
10:26:43.785320 IP 10.53.0.3.53 > 10.53.0.254.44946: 65186*- 1/1/2 A 10.53.0.80 (116)

26 packets captured
26 packets received by filter
0 packets dropped by kernel
```

dig's two lines came first, though its question started the walk: tcpdump gets packets from the kernel in batches, up to a second late, unless it is given `--immediate-mode`. tcpdump's notation for DNS: a question is the **id**, then its flags, then **`[1au]`**, one record in the additional section, the OPT record, then the type with a **`?`** and the name. A reply is the id, then **`*`** for `aa` and **`-`** for no `ra`, then **`2/0/2`**, the records in the answer, authority and additional sections, then the first answers. **`%`** is a flag the man page leaves out: tshark reads it in the same packets as **CD**, *checking disabled*, which asks the server not to check DNSSEC signatures. The bytes in parentheses are the DNS message's size.

The queries come from **`10.53.0.254`**, the machine's address on the link, and none has `+`, `rd`: a resolver asks each server only for what it knows. Thirteen questions, in three milliseconds:

- **`NS? .`** to the root: **priming**. The hints file may be old, so the resolver first asks one of its servers for the root's NS records as they are today. `*`: the root is authoritative for itself.
- **`NS? test.`** to the root: where you asked for `www.shop.test` in full, the resolver asks the root only about `test.`, as much of the name as the root needs. This is **QNAME minimisation**, and named does it by default: the root learns that someone looks for something in `test.`, not what. The reply, `0/3/2`, is the referral, with two DNSSEC records beside the NS.
- **`AAAA?`** for `ns.nic.test`, twice, and for `ns1.shop.test`, three times: the IPv6 addresses of the servers it was sent to, as the glue had only IPv4. A server above the name refers on, `0/3/2`; the zone's own server says, with `*` and no answer, that there is none.
- **`NS? shop.test.`** to `ns.nic.test`, and then **`A? www.shop.test.`** to `ns1.shop.test`: the referral down and the answer, `*`, `2/1/2`, the CNAME and the address.
- **`DNSKEY?`** and **`DS?`**: the root and `test.` are signed, and the resolver checks the chain from the root's key to `shop.test`, which is not signed. *DNSSEC and hardening* reads these.
- **`A? shop.test.`** at the end: the CNAME's target, asked again on its own.

The walk itself, without the extra questions:

```figure dns-lookup
```

The same lookup again, with the answer now in the cache:

```console runnable
$ (sudo timeout 4 tcpdump -ni world port 53 &); sleep 1; dig +short www.shop.test; sleep 4
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on world, link-type EN10MB (Ethernet), snapshot length 262144 bytes
shop.test.
10.53.0.80

0 packets captured
0 packets received by filter
0 packets dropped by kernel
```

Not one packet: the resolver answered from memory.

### `dig +trace`

**`+trace`** makes dig do the walk itself, from the root down, and print each step:

```console runnable
$ dig +trace +nodnssec www.shop.test

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> +trace +nodnssec www.shop.test
;; global options: +cmd
.			86390	IN	NS	a.root-servers.test.
;; Received 104 bytes from 127.0.0.1#53(127.0.0.1) in 0 ms

test.			86400	IN	NS	ns.nic.test.
;; Received 107 bytes from 10.53.0.1#53(a.root-servers.test) in 0 ms

shop.test.		86400	IN	NS	ns1.shop.test.
;; Received 104 bytes from 10.53.0.2#53(ns.nic.test) in 1 ms

www.shop.test.		3600	IN	CNAME	shop.test.
shop.test.		3600	IN	A	10.53.0.80
shop.test.		3600	IN	NS	ns1.shop.test.
;; Received 134 bytes from 10.53.0.3#53(ns1.shop.test) in 0 ms
```

Four blocks, one for each server, each ending with the server it came from. dig asks the machine's resolver for one thing only, the root's servers, in the first block; then it asks each server itself, with recursion off, as you did by hand. **`+nodnssec`** leaves out the signatures, which `+trace` asks for by default. As dig does not use the resolver's cache past the first step, `+trace` shows the zones as their servers have them now, which is how it finds a delegation that is broken while a cached answer still works.

## The cache

An answer from the cache carries the TTL it has left:

```console runnable
$ dig +noall +answer +stats www.shop.test
www.shop.test.		3590	IN	CNAME	shop.test.
shop.test.		3590	IN	A	10.53.0.80
;; Query time: 1 msec
;; SERVER: 127.0.0.1#53(127.0.0.1) (UDP)
;; WHEN: Sat Oct 31 10:26:53 UTC 2026
;; MSG SIZE  rcvd: 100

$ dig +noall +answer www.shop.test
www.shop.test.		3585	IN	CNAME	shop.test.
shop.test.		3585	IN	A	10.53.0.80
```

`3590`, then five seconds later `3585`: the resolver counts each record's TTL down from `3600`, and asks again once it reaches 0. A TTL is how long a change takes to reach everyone: change `shop.test`'s address, and resolvers that have it keep the old one for up to an hour.

**`rndc dumpdb -cache`** writes the whole cache to a file, `named_dump.db`, in named's directory, `/var/cache/bind`. Its first record for each name starts a line; the rest are indented under it, and comments start with `;`:

```console runnable
$ sudo rndc dumpdb -cache

$ sudo grep -E "^[^;\$[:space:]]" /var/cache/bind/named_dump.db
.			86385	IN NS	a.root-servers.test.
test.			86395	SOA	ns.nic.test. hostmaster.nic.test. (
lab.test.		86395	NSEC	ns.nic.test. NS RRSIG NSEC
nic.test.		10795	\-NS	;-$NXRRSET
ns.nic.test.		10785	\-AAAA	;-$NXRRSET
root-servers.test.	10795	\-NS	;-$NXRRSET
a.root-servers.test.	10795	\-AAAA	;-$NXRRSET
shop.test.		86385	NS	ns1.shop.test.
ns1.shop.test.		295	\-AAAA	;-$NXRRSET
www.shop.test.		3585	CNAME	shop.test.
```

Everything the walk learned, not just the answer: the root's servers, `test.`'s, `shop.test`'s, and the CNAME. `shop.test`'s address is in the file too, indented under its NS line, after a comment, `; answer`, that says where named got it; `ns1.shop.test`'s address has `; glue`, as named trusts a copy from a parent less than an answer from the zone itself. A type with **`\-`** before it is a **negative entry**, **`NXRRSET`**: *this name has no record of this type*, here the AAAA records the servers lacked. The resolver remembers a *no* as it remembers a *yes*.

### Remembering no

A name that does not exist:

```console runnable
$ dig nothere.shop.test

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> nothere.shop.test
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 60381
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags:; udp: 1232
; COOKIE: 0d3e2f4cdb8f66ce010000006ae5c2732afe348475ebff39 (good)
;; QUESTION SECTION:
;nothere.shop.test.		IN	A

;; AUTHORITY SECTION:
shop.test.		300	IN	SOA	ns1.shop.test. hostmaster.shop.test. 2026103101 7200 3600 1209600 300

;; Query time: 1 msec
;; SERVER: 127.0.0.1#53(127.0.0.1) (UDP)
;; WHEN: Sat Oct 31 10:26:59 UTC 2026
;; MSG SIZE  rcvd: 125

$ dig +noall +authority nothere.shop.test
shop.test.		296	IN	SOA	ns1.shop.test. hostmaster.shop.test. 2026103101 7200 3600 1209600 300
```

**`NXDOMAIN`**: no such name, in any type. The proof is the zone's **SOA** record in the authority section, and its TTL says how long to believe the *no*: the smaller of the SOA record's own TTL and its last field, here **300** seconds, five minutes. Four seconds on, `296`. *Records* reads the SOA's other fields.

A zone's owner sets that last field, and a resolver also caps what it keeps. named's limits, from its built-in defaults, which **`named -C`** prints:

```console runnable
$ named -C | grep -E "max-n?cache-ttl"
	max-cache-ttl 604800; /* 1 week */
	max-ncache-ttl 10800; /* 3 hours */
```

**`max-cache-ttl`**: no record is kept longer than a week, whatever its TTL. **`max-ncache-ttl`**: no *no* longer than three hours. `test.`'s SOA asks for a day, `86400`, which is why the negative entries under `test.` in the dump started from `10800`.

`rndc flush` throws the whole cache away, and the next lookup walks again:

```console runnable
$ sudo rndc flush

$ dig +noall +stats www.shop.test | grep "Query time"
;; Query time: 3 msec

$ dig +noall +stats www.shop.test | grep "Query time"
;; Query time: 0 msec
```

Three milliseconds for a walk among servers on the same machine; on the internet a walk takes tens to hundreds, and a cached answer still takes none. A real resolver rarely asks the root at all: the NS records of `com.` and the other top-level zones are kept for two days, and nearly every lookup starts below them.

## Names outside the lab

```console runnable
$ dig www.example.com

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> www.example.com
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 33331
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags:; udp: 1232
; COOKIE: 0cbfa648dfb37281010000006ae5c278168282d5efb3bdba (good)
;; QUESTION SECTION:
;www.example.com.		IN	A

;; AUTHORITY SECTION:
.			10800	IN	SOA	a.root-servers.test. hostmaster.nic.test. 2026103100 1800 900 604800 86400

;; Query time: 3 msec
;; SERVER: 127.0.0.1#53(127.0.0.1) (UDP)
;; WHEN: Sat Oct 31 10:27:04 UTC 2026
;; MSG SIZE  rcvd: 141
```

`NXDOMAIN`, with the lab root's SOA: in this internet there is no `com.`, and the root says so. **`ad`**, *authenticated data*: the resolver checked the root's signed proof that `com.` does not exist, against the key `dns-lab` gave it. The machine trusts the root it was given, and only that one: which root a resolver starts from decides every answer below it.

The journal has each `rndc` command, and the key the resolver trusted when it started:

```console runnable
$ sudo journalctl -u named -b --no-pager -o cat | grep -E "flush|trusted|dumpdb"
managed-keys-zone: Initializing automatic trust anchor management for zone '.'; DNSKEY ID 10219 is now trusted, waiving the normal 30-day waiting period.
received control channel command 'flush'
flushing caches in all views succeeded
received control channel command 'dumpdb -cache'
dumpdb started: -cache
dumpdb complete
received control channel command 'flush'
flushing caches in all views succeeded
```

```mistakes
- **Reading `status: NOERROR` as an answer.** A referral is `NOERROR` too, with an empty answer section. Look at `ANSWER:` and `aa`.
- **Asking an authoritative server with recursion and expecting an answer.** It sends the referral and `recursion requested but not available`. Ask a resolver, or walk with `+norecurse`.
- **`dig @server` and believing it is what programs see.** It asks that server; programs ask the one in `/etc/resolv.conf`, through the stub. `getent hosts` asks as they do.
- **A changed record, and an old answer that will not go.** Resolvers keep it for its TTL. Lower the TTL a day before a change, or `rndc flush` the resolvers you run.
- **Forgetting that *no* is cached.** A name looked up before it existed stays `NXDOMAIN` for the SOA's last field, up to three hours in BIND.
- **`dig +trace` to see what a resolver has.** It walks without the resolver's cache, so it shows the servers as they are now, not what the resolver remembers.
```

```quiz
id: hdw-who
question: "A program on a laptop looks up `www.shop.test`. Which program walks from the root down to the answer?"
options:
  - text: "The recursive resolver that `/etc/resolv.conf` names"
    correct: true
  - "The stub resolver in the program"
  - "The root servers, which pass the question on"
  - "`ns1.shop.test`, the zone's server"
explain: "The stub sends the whole question to one server and waits. The recursive resolver asks the root, then `test.`'s servers, then `shop.test`'s, each with recursion off, and keeps the answer."
```

```quiz
id: hdw-referral
question: "A reply has `flags: qr`, `status: NOERROR`, `ANSWER: 0`, and an NS record in its authority section. What is it?"
options:
  - text: "A referral: the server does not have the name, and names the servers of a zone below that know more"
    correct: true
  - "An error: the name does not exist"
  - "An authoritative answer that the name has no address"
  - "A reply from a resolver that is still looking"
explain: "No `aa` and no answer, with the NS records of a zone further down the name, and usually their addresses as glue: the next step of the walk."
```

```quiz
id: hdw-glue
question: "The root's referral for `test.` names `ns.nic.test` and adds `ns.nic.test A 10.53.0.2`. Why must the root send that address?"
options:
  - text: "`ns.nic.test` is inside `test.`, so finding its address would mean asking `test.`'s server, which is the server you are trying to find"
    correct: true
  - "Every reply must have an additional section"
  - "The root serves `ns.nic.test`'s zone"
  - "To save the resolver one question; it could ask elsewhere"
explain: "That address is glue: the parent zone holds a copy of the address of a server named inside the child, as there is no other way in."
```

```quiz
id: hdw-ttl
question: "A record has a TTL of 3600, and a resolver got it 1000 seconds ago. The zone's owner changes it now. How long can the resolver's clients still get the old value?"
options:
  - text: "Up to 2600 seconds more"
    correct: true
  - "Not at all: the zone's server tells the resolvers"
  - "Up to 3600 seconds more"
  - "Until the resolver restarts, whatever the TTL"
explain: "The resolver counts the TTL down from when it got the record, and asks again when it reaches 0. Nothing tells it of the change."
```

```quiz
id: hdw-negative
question: "`dig nothere.shop.test` says `NXDOMAIN`, with `shop.test. 300 IN SOA ... 2026103101 7200 3600 1209600 300`. What does the 300 at the start of that line say?"
options:
  - text: "How many seconds the resolver keeps the *no*: the smaller of the SOA record's TTL and its last field"
    correct: true
  - "How many names the zone has"
  - "How often the zone's servers check for changes"
  - "How long the resolver waited for the reply"
explain: "A negative answer is cached as a positive one is. RFC 2308 gives it the SOA's TTL capped by the SOA's last field, and BIND caps it again at `max-ncache-ttl`, three hours."
```

```task
id: hdw-walk
title: Walk it yourself
goal: |
  In the lab machine, find the address of `mail.shop.test` by walking down from the lab's root server at `10.53.0.1` yourself, asking each server with recursion off, and not through the machine's resolver. Write the address, and on a second line the address of the server whose answer had `aa`, to `/home/learner/lab/dns/how-dns-works/walk.txt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab world'
  rm -rf /home/learner/lab/dns/how-dns-works; mkdir -p /home/learner/lab/dns/how-dns-works
hints:
  - '`dig +norecurse @10.53.0.1 mail.shop.test` asks the root, which refers you on.'
  - 'Each referral names the next server in the authority section, and its address in the additional section.'
  - 'The resolver must not look the name up: `dig mail.shop.test` without `@` asks it, and so does `getent`.'
checks:
  - name: walk.txt has the address and the server
    run: |
      sed 's/[[:space:]]*$//' /home/learner/lab/dns/how-dns-works/walk.txt
    expect: |
      10.53.0.25
      10.53.0.3
  - name: the machine's resolver did not look it up
    run: |
      lab run 'rm -f /var/cache/bind/named_dump.db; rndc dumpdb -cache; i=0; until tail -n 1 /var/cache/bind/named_dump.db 2>/dev/null | grep -q "Dump complete" || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done; if grep -q "^mail\.shop\.test" /var/cache/bind/named_dump.db; then echo "looked up by the resolver"; else echo "walked by hand"; fi'
    expect: walked by hand
solution: |
  lab run 'dig +norecurse @10.53.0.1 mail.shop.test; dig +norecurse @10.53.0.2 mail.shop.test; dig +norecurse @10.53.0.3 mail.shop.test'
  printf '%s\n' 10.53.0.25 10.53.0.3 > /home/learner/lab/dns/how-dns-works/walk.txt
```

```task
id: hdw-flush
title: Forget everything
goal: |
  The lab machine's resolver has looked up several names of `shop.test`, and keeps them. Empty its cache with `rndc`, while it keeps running: named must not be restarted.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab world; dig +short www.shop.test; dig +short mail.shop.test; dig +short shop.test MX' > /dev/null
hints:
  - '`sudo rndc dumpdb -cache` writes the cache to `/var/cache/bind/named_dump.db`, to see what it holds.'
  - 'A restart empties the cache too, and is what this task does not want.'
  - '`rndc flush` empties the cache of a running named.'
checks:
  - name: the cache was flushed
    run: |
      lab run 'journalctl -u named -b -o cat | grep -c "^flushing caches in all views succeeded"' | sed 's/^[1-9][0-9]*$/flushed/'
    expect: flushed
  - name: named was not restarted
    run: |
      lab run 'journalctl -u named -b -o cat | grep -c "^starting BIND"'
    expect: "1"
  - name: www.shop.test is not in the cache
    run: |
      lab run 'rm -f /var/cache/bind/named_dump.db; rndc dumpdb -cache; i=0; until tail -n 1 /var/cache/bind/named_dump.db 2>/dev/null | grep -q "Dump complete" || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done; if grep -q "^www\.shop\.test" /var/cache/bind/named_dump.db; then echo "still cached"; else echo "not cached"; fi'
    expect: not cached
solution: |
  lab run 'rndc flush'
```

```task
id: hdw-no
title: How long is no
goal: |
  The lab machine's resolver keeps a *no* for a while. Find how many seconds it keeps the answer that `nothere.shop.test` does not exist, and the answer that `nothere.test` does not exist, when it has just got them. Write the two numbers, in that order, one per line, to `/home/learner/lab/dns/how-dns-works/no.txt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab world'
  rm -rf /home/learner/lab/dns/how-dns-works; mkdir -p /home/learner/lab/dns/how-dns-works
hints:
  - 'The authority section of an `NXDOMAIN` holds the zone''s SOA, with the TTL the resolver gives the *no*.'
  - 'The first lookup shows the full number; one a few seconds later shows it counting down.'
  - '`named -C | grep max-ncache-ttl` shows named''s cap.'
checks:
  - name: no.txt has the two TTLs
    run: |
      sed 's/[[:space:]]*$//' /home/learner/lab/dns/how-dns-works/no.txt
    expect: |
      300
      10800
solution: |
  lab run 'dig +noall +authority nothere.shop.test; dig +noall +authority nothere.test'
  printf '%s\n' 300 10800 > /home/learner/lab/dns/how-dns-works/no.txt
```
