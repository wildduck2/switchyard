---
id: authoritative-zones
title: "Authoritative zones"
summary: "Serve names of your own: a delegation with no server behind it, the zone file for `lab.test` written line by line, checked with `named-checkzone` and loaded into named as a primary, changed with `rndc reload` and its serial, a reverse zone for the lab's addresses beside named's own empty ones, the directives that shorten a zone, and `named-compilezone`'s forms of it."
minutes: 55
objectives:
  - Say what a lame delegation is, and find one with `dig` and named's journal
  - Write a forward zone file with `$TTL`, `@`, an SOA, relative and absolute names, and lines that take the owner before them
  - Check a zone with `named-checkzone`, and read its errors and its warnings
  - Load a zone into named with a `zone` statement of `type primary`, and change it with `rndc reload` and a raised serial
  - Write a reverse zone for an IPv4 network, and say which reverse zones named answers on its own
  - Shorten a zone with `$ORIGIN` and `$GENERATE`, and convert it between its forms with `named-compilezone`
sources:
  - title: "RFC 1035: Domain Names, Implementation and Specification, section 5: Master files"
    url: https://www.rfc-editor.org/rfc/rfc1035#section-5
  - title: "RFC 1912: Common DNS Operational and Configuration Errors"
    url: https://www.rfc-editor.org/rfc/rfc1912
  - title: "RFC 2308: Negative Caching of DNS Queries"
    url: https://www.rfc-editor.org/rfc/rfc2308
  - title: "RFC 6303: Locally Served DNS Zones"
    url: https://www.rfc-editor.org/rfc/rfc6303
  - title: "RFC 2317: Classless IN-ADDR.ARPA delegation"
    url: https://www.rfc-editor.org/rfc/rfc2317
  - title: "BIND 9 Administrator Reference Manual: Configuration Reference"
    url: https://bind9.readthedocs.io/en/stable/reference.html
  - title: "BIND 9 Administrator Reference Manual: named-checkzone"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#named-checkzone-zone-file-validation-tool
  - title: "BIND 9 Administrator Reference Manual: named-compilezone"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#named-compilezone-zone-file-converting-tool
resources:
  - title: "DNS for Rocket Scientists: zone files and resource records"
    url: https://www.zytrax.com/books/dns/ch8/
    kind: reference
    note: "Ron Aitchison's pages on each record type and directive, with the zone files of common setups beside them."
  - title: "IANA: Locally-Served DNS Zones"
    url: https://www.iana.org/assignments/locally-served-dns-zones/
    kind: reference
    note: "The registry of reverse zones and names that a resolver answers itself, the list behind named's automatic empty zones."
  - title: "Cloudflare Learning: What is a DNS zone?"
    url: https://www.cloudflare.com/learning/dns/glossary/dns-zone/
    kind: article
    note: "Zones, zone files and the SOA, from a provider that serves millions of them."
  - title: "Pro DNS and BIND 10 (Ron Aitchison)"
    url: https://link.springer.com/book/10.1007/978-1-4302-3049-0
    kind: book
    note: "Zone files and BIND's configuration for each kind of server, primary, secondary and resolver, explained from the protocol up."
---

## A delegation with nobody home

Since *How DNS works*, `test.`'s server has delegated **`lab.test`** to `ns1.lab.test`, `10.200.1.2`: the lab machine itself. The names under it that *Records* and *The client side* read came from `dns-lab zones`, which loads the zones this lesson writes. `dns-lab world` makes the internet alone, and puts named's files back as the package has them:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dns-lab world

$ dig +norecurse +noall +authority +additional @10.53.0.2 lab.test NS
lab.test.		86400	IN	NS	ns1.lab.test.
ns1.lab.test.		86400	IN	A	10.200.1.2

$ dig www.lab.test | grep -E 'status|flags'
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 64713
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232

$ dig +norecurse @10.200.1.2 www.lab.test | grep -E 'status|flags|^lab|^ns1'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 45603
;; flags: qr ra; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 2
; EDNS: version: 0, flags:; udp: 1232
lab.test.		86400	IN	NS	ns1.lab.test.
ns1.lab.test.		86400	IN	A	10.200.1.2

$ sudo journalctl -u named -b -o cat | grep lame
lame server resolving 'www.lab.test' (in 'lab.test'?): 10.200.1.2#53
lame server resolving 'ns1.lab.test' (in 'lab.test'?): 10.200.1.2#53
```

The walk went from the root to `test.`, which sent it to `10.200.1.2`, and asked there without `rd`, as resolvers ask. The server at `10.200.1.2` has no zone `lab.test`. Asked without recursion, it answered from its cache, with the referral it had just been given: no `aa`, no answer, and itself as the server to ask. The resolver, the same named, gave up with `SERVFAIL` and logged a **lame server**: a server that a delegation names and that does not answer for the zone. A **lame delegation** is one of the commonest failures of real zones: a zone moved to new servers while the parent still names the old ones, or a server that dropped a zone it was given. One of the two sides has to change, the parent's `NS` records or the server's zones. Here it is the server.

## The zone file

A zone's records live in a **zone file**, the *master file* of RFC 1035: one record per line, as `dig` prints them, with shorthand to save writing the same names again. On Ubuntu the zones a server is the primary for go in `/etc/bind`, beside its configuration, in files named `db.` and the zone, by habit. `tee` writes the file with `sudo`; the lines after the first are typed at the shell's `>` prompt, until the line `EOF`:

```console runnable
$ sudo tee /etc/bind/db.lab.test >/dev/null <<'EOF'
> $TTL 3600
> @       IN SOA  ns1.lab.test. hostmaster.lab.test. (
>                 2026103101 ; serial
>                 3600       ; refresh
>                 600        ; retry
>                 1209600    ; expire
>                 300 )      ; negative answers
>         IN NS   ns1.lab.test.
>         IN MX   10 mail.lab.test.
> ns1     IN A    10.200.1.2
> lab1    IN A    10.200.1.2
> mail    IN A    10.200.1.2
> www     IN CNAME lab1
> EOF

$ ls -l /etc/bind/db.lab.test
-rw-r--r-- 1 root bind 420 Oct 31 11:30 /etc/bind/db.lab.test
```

Line by line:

- **`$TTL 3600`**: a **directive**, starting with `$`. It sets the TTL of every record after it that gives none of its own: an hour.
- **`@`** is the **origin**, the zone's own name, `lab.test.`, which named takes from the `zone` statement that loads the file.
- **`IN`**, the class, Internet, the only one in use.
- The **SOA**, with the fields *Records* read with `+multiline`: the primary, the contact with its `@` written as a dot, then the serial, refresh, retry, expire and the TTL for *no*. **`( )`** lets a record go on over several lines, and **`;`** starts a comment, to the end of the line.
- A line that starts with spaces, or a tab, has no owner of its own: it takes the one before it. The `NS` and the `MX` are `lab.test.`'s.
- A name that ends in a dot is **absolute**, written in full. A name without one is **relative**, and the origin is added to it: `ns1` is `ns1.lab.test.`, and `lab1` in the CNAME's data is `lab1.lab.test.`. That holds in the data as well as at the start of a line, which is where the commonest mistake in zone files comes from: `mail.lab.test` without its dot is `mail.lab.test.lab.test.`.

## Checking it

**`named-checkzone`** reads a zone file as named would, given the zone's name for its origin:

```console runnable
$ named-checkzone lab.test /etc/bind/db.lab.test; echo "exit $?"
zone lab.test/IN: loaded serial 2026103101
OK
exit 0
```

**`named-compilezone`**, the same program under another name, writes the zone back out as named sees it, here with **`-o -`** to standard output, its own two lines going to standard error: each name in full, each TTL and class written in, the SOA on one line, and named's order instead of the file's:

```console runnable
$ named-compilezone -o - lab.test /etc/bind/db.lab.test
zone lab.test/IN: loaded serial 2026103101
lab.test.				      3600 IN SOA	ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300
lab.test.				      3600 IN NS	ns1.lab.test.
lab.test.				      3600 IN MX	10 mail.lab.test.
lab1.lab.test.				      3600 IN A		10.200.1.2
mail.lab.test.				      3600 IN A		10.200.1.2
ns1.lab.test.				      3600 IN A		10.200.1.2
www.lab.test.				      3600 IN CNAME	lab1.lab.test.
OK
```

Four mistakes, each in a copy in the home directory, and what `named-checkzone` makes of them:

```console runnable
$ cp /etc/bind/db.lab.test ~/db.try; sed -i 's/10 mail.lab.test./10 mail.lab.test/' ~/db.try

$ named-checkzone lab.test ~/db.try; echo "exit $?"
zone lab.test/IN: lab.test/MX 'mail.lab.test.lab.test' has no address records (A or AAAA)
zone lab.test/IN: loaded serial 2026103101
OK
exit 0

$ cp /etc/bind/db.lab.test ~/db.try; sed -i 's/^ns1 /nsx /' ~/db.try

$ named-checkzone lab.test ~/db.try; echo "exit $?"
zone lab.test/IN: NS 'ns1.lab.test' has no address records (A or AAAA)
zone lab.test/IN: not loaded due to errors.
exit 1

$ cp /etc/bind/db.lab.test ~/db.try; echo 'www     IN A    10.200.1.9' >> ~/db.try

$ named-checkzone lab.test ~/db.try; echo "exit $?"
dns_master_load: /home/learner/db.try:14: www.lab.test: CNAME and other data
zone lab.test/IN: loading from master file /home/learner/db.try failed: CNAME and other data
zone lab.test/IN: not loaded due to errors.
exit 1

$ cp /etc/bind/db.lab.test ~/db.try; sed -i 's/^lab1    IN A    10.200.1.2/lab1    IN A    10.200.1.256/' ~/db.try

$ named-checkzone lab.test ~/db.try; echo "exit $?"
dns_rdata_fromtext: /home/learner/db.try:11: near '10.200.1.256': bad dotted quad
zone lab.test/IN: loading from master file /home/learner/db.try failed: bad dotted quad
zone lab.test/IN: not loaded due to errors.
exit 1

$ rm ~/db.try
```

- **The MX target without its dot** is the dangerous one: a warning, then `OK` and exit `0`. The zone loads, and mail for `@lab.test` goes to a name that does not exist. named warns only because the target is inside the zone and has no address there; a target outside it, or a PTR's, gets no warning at all. Read every line above the `OK`.
- **An NS with no address**: `ns1.lab.test` is inside the zone it serves, so the zone must hold its address, and the parent a copy of it, the **glue** of *How DNS works*, or nobody could find the server. named refuses the zone.
- **`CNAME and other data`**: a name with a CNAME is an alias and can hold nothing else, since a resolver that meets the CNAME follows it for every type. This is also why the zone's own name, which has its SOA and NS, can never be a CNAME.
- **`bad dotted quad`**: an IPv4 address with a byte over `255`. Every record's data is checked against its type, with the file's line number.

Three more that the lessons have met, and what each prints:

| Mistake | `named-checkzone` says | Loaded? |
| --- | --- | --- |
| no `$TTL`, and records without a TTL | `no TTL specified; using SOA MINTTL instead` | yes, with the SOA's last field as their TTL |
| a serial over 32 bits, `20261031011` | `near '20261031011': out of range` | no |
| one name and type with two TTLs on adjacent lines | `TTL set to prior TTL (60)` | yes, every record of the set with the first one's TTL |

## Serving it

The zone goes into named with a **`zone`** statement, in `named.conf.local`, the file the package keeps for yours:

```console runnable
$ sudo tee -a /etc/bind/named.conf.local <<'EOF'
> zone "lab.test" {
>   type primary;
>   file "/etc/bind/db.lab.test";
> };
> EOF
zone "lab.test" {
  type primary;
  file "/etc/bind/db.lab.test";
};

$ named-checkconf -z; echo "exit $?"
zone lab.test/IN: loaded serial 2026103101
exit 0

$ sudo rndc reconfig; sudo journalctl -u named -b -o cat | grep 'zone lab.test'
zone lab.test/IN: loaded serial 2026103101
```

**`type primary`**: this server has the zone's file, and the zone is edited here. Older configurations, and most of the internet's pages, say **`master`**, and named reads that too. **`file`** is the zone file; a name without a leading `/` is taken in `directory`, `/var/cache/bind`, so the whole path is clearer. **`named-checkconf -z`** checks the configuration and loads each zone it names, as named would; **`rndc reconfig`** loads the zones that are new, and keeps the cache.

```console runnable
$ dig www.lab.test | grep -E 'status|flags|^www|^lab1'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 8767
;; flags: qr aa rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
www.lab.test.		3600	IN	CNAME	lab1.lab.test.
lab1.lab.test.		3600	IN	A	10.200.1.2

$ dig +norecurse @10.200.1.2 nothere.lab.test | grep -E 'status|flags|SOA'
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 62902
;; flags: qr aa ra; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
lab.test.		300	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300

$ dig +trace +nodnssec www.lab.test | grep -E 'IN|Received'
.			86390	IN	NS	a.root-servers.test.
;; Received 104 bytes from 127.0.0.1#53(127.0.0.1) in 1 ms
test.			86400	IN	NS	ns.nic.test.
;; Received 106 bytes from 10.53.0.1#53(a.root-servers.test) in 0 ms
lab.test.		86400	IN	NS	ns1.lab.test.
;; Received 103 bytes from 10.53.0.2#53(ns.nic.test) in 0 ms
www.lab.test.		3600	IN	CNAME	lab1.lab.test.
lab1.lab.test.		3600	IN	A	10.200.1.2
lab.test.		3600	IN	NS	ns1.lab.test.
;; Received 138 bytes from 10.200.1.2#53(ns1.lab.test) in 0 ms
```

**`aa`**, *authoritative answer*: named answered from its own zone, not from its cache. A name the zone does not have gets `NXDOMAIN` with `aa`, and the zone's SOA in the authority section with the TTL of its last field, `300`, for the resolver that keeps the *no*. The delegation has a server behind it now: `dig +trace` walks down from the root and gets the answer from `ns1.lab.test` itself.

**`rndc zonestatus`** shows one zone as named holds it:

```console runnable
$ sudo rndc zonestatus lab.test
name: lab.test
type: primary
files: /etc/bind/db.lab.test
serial: 2026103101
nodes: 5
last loaded: Sat, 31 Oct 2026 11:30:58 GMT
secure: no
dynamic: no
reconfigurable via modzone: no
```

**`nodes`** counts the names in the zone: `lab.test` itself, `ns1`, `lab1`, `mail` and `www`. **`secure`** is whether it is signed, as *DNSSEC and hardening* signs it; **`dynamic`**, whether it takes changes from `nsupdate`, as in *Dynamic updates and views*; **`reconfigurable via modzone`**, whether it was added with `rndc addzone` instead of in the configuration.

## Changing a zone

A new machine, `lab2`, gets its name:

```console runnable
$ echo 'lab2    IN A    10.200.2.2' | sudo tee -a /etc/bind/db.lab.test
lab2    IN A    10.200.2.2

$ sudo rndc reload lab.test; sudo journalctl -u named -b -o cat | grep 'zone lab.test' | tail -n 2
zone reload queued
zone lab.test/IN: zone serial (2026103101) unchanged. zone may fail to transfer to secondaries.
zone lab.test/IN: loaded serial 2026103101

$ dig +short lab2.lab.test
10.200.2.2
```

**`rndc reload ZONE`** reads one zone's file again. The name answers, and named warns: the serial did not change. A secondary, the next lesson's, asks the primary for its serial and copies the zone only when the serial is higher than its own, so it would never see `lab2`. Every change raises the serial, and the date with two digits for the day's change is the usual form; some use the time in seconds, `date +%s`, or a plain count. The habit for every edit is the serial, then the check, then the reload only if the check passed:

```console runnable
$ sudo sed -i 's/2026103101 ; serial/2026103102 ; serial/' /etc/bind/db.lab.test

$ named-checkzone -q lab.test /etc/bind/db.lab.test && sudo rndc reload lab.test
zone reload queued

$ sudo journalctl -u named -b -o cat | grep 'zone lab.test' | tail -n 1
zone lab.test/IN: loaded serial 2026103102

$ sudo rndc reload lab.test
zone reload up-to-date
```

**`-q`** keeps `named-checkzone` quiet, its answer in its exit status alone. A reload of a file that has not changed since named read it is **`up-to-date`**, and nothing is read. `rndc reload` without a zone reads the configuration and every zone that changed.

A mistake that reaches a running named:

```console runnable
$ echo 'oops    IN A    10.200.2.300' | sudo tee -a /etc/bind/db.lab.test >/dev/null

$ sudo sed -i 's/2026103102 ; serial/2026103103 ; serial/' /etc/bind/db.lab.test

$ sudo rndc reload lab.test; echo "exit $?"
zone reload queued
exit 0

$ sudo journalctl -u named -b -o cat | grep 'zone lab.test' | tail -n 2
zone lab.test/IN: loading from master file /etc/bind/db.lab.test failed: bad dotted quad
zone lab.test/IN: not loaded due to errors.

$ dig +short lab.test SOA
ns1.lab.test. hostmaster.lab.test. 2026103102 3600 600 1209600 300
```

`rndc` said *queued* and exited `0`: it asked for the reload, and named does it after `rndc` has returned. The load failed, and named kept the zone it had, serial `2026103102`, `lab2` and all. Only the journal and the serial say so, which is why the check goes first. Without the bad line:

```console runnable
$ sudo sed -i '$d' /etc/bind/db.lab.test

$ named-checkzone -q lab.test /etc/bind/db.lab.test && sudo rndc reload lab.test
zone reload queued

$ dig +short lab.test SOA
ns1.lab.test. hostmaster.lab.test. 2026103103 3600 600 1209600 300
```

**`$d`** is `sed`'s *delete the last line*. `dns-lab zones`, which the next lessons start from, writes this zone with three records more, those *Records* read: a `TXT` at `@`, lab1's `AAAA`, and the `SRV` of `_imaps._tcp`.

## The reverse zone

*Records* found the names of addresses under `in-addr.arpa`, bytes reversed. Before the machine has a zone for them:

```console runnable
$ dig -x 10.200.2.2 | grep -E 'status|flags|SOA'
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 12991
;; flags: qr aa rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
10.IN-ADDR.ARPA.	86400	IN	SOA	10.IN-ADDR.ARPA. . 0 28800 7200 604800 86400

$ sudo rndc status | grep 'number of zones'
number of zones: 102 (100 automatic)
```

`NXDOMAIN` with `aa`, from a zone `10.IN-ADDR.ARPA` that nobody wrote. RFC 6303 lists the reverse zones of the private and special addresses, `10.0.0.0/8`, `192.168.0.0/16`, `127.0.0.0/8`, the documentation networks and the rest: their names are nobody's on the internet, so asking its servers about them only loads the servers and tells them which addresses a network uses. named answers each itself, from an **automatic empty zone**, the `100 automatic` of `rndc status`, with an SOA of its own that names no server. A zone of your own under one of them wins for the names under it:

```console runnable
$ sudo tee /etc/bind/db.10.200 >/dev/null <<'EOF'
> $TTL 3600
> @       IN SOA  ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300
>         IN NS   ns1.lab.test.
> 2.1     IN PTR  lab1.lab.test.
> 2.2     IN PTR  lab2.lab.test.
> EOF

$ named-checkzone 200.10.in-addr.arpa /etc/bind/db.10.200
zone 200.10.in-addr.arpa/IN: loaded serial 2026103101
OK

$ sudo tee -a /etc/bind/named.conf.local >/dev/null <<'EOF'
> zone "200.10.in-addr.arpa" {
>   type primary;
>   file "/etc/bind/db.10.200";
> };
> EOF

$ named-checkconf -z && sudo rndc reconfig
zone lab.test/IN: loaded serial 2026103103
zone 200.10.in-addr.arpa/IN: loaded serial 2026103101

$ dig +short -x 10.200.2.2; host 10.200.1.2
lab2.lab.test.
2.1.200.10.in-addr.arpa domain name pointer lab1.lab.test.

$ dig -x 10.200.9.9 | grep SOA; dig -x 10.1.1.1 | grep SOA
200.10.in-addr.arpa.	300	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300
10.IN-ADDR.ARPA.	86400	IN	SOA	10.IN-ADDR.ARPA. . 0 28800 7200 604800 86400
```

The zone `200.10.in-addr.arpa` holds the names of `10.200.0.0/16`. Its owners are relative to that origin: `2.2` is `2.2.200.10.in-addr.arpa.`, the name of `10.200.2.2`. The PTRs' data are names in another zone, so they are written in full, with the dot. `10.200.9.9` has no PTR and gets this zone's *no*; `10.1.1.1`, outside it, still gets the empty zone's.

A PTR target without its dot gets no warning, since `lab2.lab.test.200.10.in-addr.arpa.` is a legal name, and `named-compilezone` shows what it becomes; **`-`** as the file reads the zone from standard input:

```console runnable
$ sed 's/lab2.lab.test./lab2.lab.test/' /etc/bind/db.10.200 | named-compilezone -o - 200.10.in-addr.arpa - | grep '^2.2'
zone 200.10.in-addr.arpa/IN: loaded serial 2026103101
OK
2.2.200.10.in-addr.arpa.		      3600 IN PTR	lab2.lab.test.200.10.in-addr.arpa.
```

On the internet the reverse zones follow who owns the addresses: the registries, RIPE NCC, ARIN, APNIC and the others, delegate the zones of the blocks they give providers, and a provider delegates a customer's zone, or keeps it and writes the PTRs the customer asks for. A block smaller than a `/24` has no byte boundary of its own to delegate at, and RFC 2317 gets around it with a CNAME for each address into a zone the customer serves. Nobody delegates `200.10.in-addr.arpa` in the lab, nor any zone under `10.in-addr.arpa` on the internet: only the clients of this resolver see these names, which is how a company's own resolvers serve its private addresses. IPv6's reverse zones work the same way under `ip6.arpa`, one hex digit to a label, and a `/64` is a zone of the first sixteen.

## Writing less

Three more directives save writing, and `named-compilezone` shows what each becomes:

```console runnable
$ printf '%s\n' '$TTL 3600' '@ IN SOA ns1.lab.test. hostmaster.lab.test. 1 3600 600 1209600 300' '  IN NS ns1.lab.test.' 'ns1 IN A 10.200.1.2' '$GENERATE 10-12 host$ IN A 10.200.1.$' '$ORIGIN dev.lab.test.' 'build IN A 10.200.1.40' > ~/db.more

$ named-compilezone -o - lab.test ~/db.more | grep -E '^(host|build)'
zone lab.test/IN: loaded serial 1
OK
build.dev.lab.test.			      3600 IN A		10.200.1.40
host10.lab.test.			      3600 IN A		10.200.1.10
host11.lab.test.			      3600 IN A		10.200.1.11
host12.lab.test.			      3600 IN A		10.200.1.12
```

| Directive | What it does |
| --- | --- |
| `$TTL 3600` | the TTL of the records after it that give none |
| `$ORIGIN dev.lab.test.` | the origin for the relative names after it: `build` is `build.dev.lab.test.` |
| `$INCLUDE FILE [ORIGIN]` | reads another file in its place, with its own origin if one is given, as `include` does in `named.conf` |
| `$GENERATE 10-12 host$ IN A 10.200.1.$` | one record for each number in the range, each `$` replaced by it: a block of hosts, or the PTRs of a block, in one line. BIND's own; other servers may not read it |

## A zone's other forms

`named-compilezone` writes a zone in other forms too:

```console runnable
$ named-compilezone -s relative -o - lab.test /etc/bind/db.lab.test | head -n 11
zone lab.test/IN: loaded serial 2026103103
OK
$TTL 3600	; 1 hour
lab.test.		IN SOA	ns1.lab.test. hostmaster.lab.test. (
				2026103103 ; serial
				3600       ; refresh (1 hour)
				600        ; retry (10 minutes)
				1209600    ; expire (2 weeks)
				300        ; minimum (5 minutes)
				)
			NS	ns1.lab.test.
			MX	10 mail.lab.test.
lab1.lab.test.		A	10.200.1.2

$ named-compilezone -F raw -o ~/db.raw lab.test /etc/bind/db.lab.test
zone lab.test/IN: loaded serial 2026103103
dump zone to /home/learner/db.raw...done
OK

$ file ~/db.raw; named-compilezone -f raw -F text -o - lab.test ~/db.raw | grep -c ' IN '
/home/learner/db.raw: Adobe Photoshop Color swatch, version 0, 2 colors; 1st RGB space (0), w 0x1, x 0x6ae5, y 0xd17f, z 0; 2nd RGB space (0), w 0, x 0, y 0, z 0
zone lab.test/IN: loaded serial 2026103103
OK
8

$ rm ~/db.more ~/db.raw
```

**`-s relative`** writes it nearer to what a person writes: a `$TTL` line, the TTL and class left out where they are the `$TTL`'s and `IN`, a blank owner for a name's second record, and a comment on each of the SOA's numbers. The names stay in full. **`-F raw`** writes BIND's binary form, which named loads without reading text, and which matters for zones of millions of records; `file` does not know it, and takes its first bytes for something else. **`-f raw`** reads one. `masterfile-format raw;` in a `zone` statement makes named read the file in that form.

Where the files go, by Ubuntu's convention, the AppArmor profile it ships for named says:

```console runnable
$ grep -A2 'should be read-only' /etc/apparmor.d/usr.sbin.named
  # /etc/bind should be read-only for bind
  # /var/lib/bind is for dynamically updated zone (and journal) files.
  # /var/cache/bind is for slave/stub data, since we're not the origin of it.
```

Zones you write, in `/etc/bind`, which named only reads; zones named changes itself, in `/var/lib/bind`, as *Dynamic updates and views* does; and the copies a secondary keeps, in `/var/cache/bind`, as the next lesson's do.

Red Hat's family keeps all three under **`/var/named/`**, its `directory`: the zones you write in `/var/named/` itself, the ones named changes in `/var/named/dynamic`, and a secondary's copies in `/var/named/slaves`. The zone statements name them the same way, and a relative `file` is taken in `/var/named/` there.

A new host, then, is five steps: its `A` (and `AAAA`) in the forward zone, its `PTR` in the reverse zone, both serials raised, both files checked, both zones reloaded.

```console runnable
$ exit
logout
```

```mistakes
- **A name in a record's data without its final dot.** The origin is added: `mail.lab.test` in `lab.test` is `mail.lab.test.lab.test.`. `named-checkzone` warns only for an MX or NS target inside the zone; read `named-compilezone -o -`.
- **Editing a zone without raising its serial.** This server answers the change, and its secondaries never copy it.
- **Taking `zone reload queued` for success.** The load happens after `rndc` returns; a failed one leaves the old zone serving. Check with `named-checkzone` first, and read the journal or the SOA after.
- **Reading only the `OK` of `named-checkzone`.** The warnings above it are zones that load and answer wrong.
- **A CNAME beside other records for the same name, or at the zone's own name.** An alias holds nothing else, and the zone's name has its SOA and NS.
- **An NS for a server inside the zone, without the server's address in the zone.** named refuses the zone; the parent needs the address as glue too.
- **A line that starts with a space by mistake.** It takes the owner of the line before it, and the name you meant is read as the next field.
- **A reverse zone whose owners are written in full without the dot.** `2.2.200.10.in-addr.arpa` in `200.10.in-addr.arpa` gets the origin added again; write `2.2`, or the name with its dot.
```

```quiz
id: az-lame
question: "`test.`'s server delegates `shop2.test` to `ns1.shop2.test`, and the server at that address has no zone `shop2.test`. What does a client of a resolver get for `www.shop2.test`?"
options:
  - text: "`SERVFAIL`"
    correct: true
  - "`NXDOMAIN`"
  - "`NOERROR` with no answer"
  - "The referral to `ns1.shop2.test`"
explain: "The server named by the delegation answers without `aa`, with no answer and at best a referral back to itself: a lame server. The resolver has nowhere else to ask, and tells its client `SERVFAIL`. `NXDOMAIN` would need an authoritative *no*."
```

```quiz
id: az-dot
question: "In the zone `lab.test`, the line `www IN CNAME lab1.lab.test` loads. Where does `www.lab.test` point?"
options:
  - text: "`lab1.lab.test.lab.test.`"
    correct: true
  - "`lab1.lab.test.`"
  - "Nowhere: the zone does not load"
  - "`lab1.`"
explain: "A name without its final dot is relative, and the origin is added to it, in the data as at the start of a line. Write `lab1.lab.test.`, or `lab1`."
```

```quiz
id: az-serial
question: "You add a record to a primary's zone file and run `rndc reload` without raising the serial. What happens?"
options:
  - text: "The primary answers with the new record, and its secondaries keep the old zone"
    correct: true
  - "named refuses to load the file"
  - "The primary and its secondaries all answer with the new record"
  - "The primary goes on answering from the old zone"
explain: "named loads the file and warns that the serial is unchanged. A secondary copies the zone only when the primary's serial is higher than its own, so it never sees the change."
```

```quiz
id: az-queued
question: "`rndc reload lab.test` prints `zone reload queued` and exits `0`, and the file has a bad address in it. What does a client asking for `lab.test`'s names get?"
options:
  - text: "The zone as it was before the edit"
    correct: true
  - "`SERVFAIL` for every name in the zone"
  - "The new zone without the bad line"
  - "`REFUSED`"
explain: "`rndc` only asked for the reload. named tried it, logged `not loaded due to errors`, and kept serving the zone it had."
```

```quiz
id: az-ncache
question: "The SOA of `lab.test` is `ns1.lab.test. hostmaster.lab.test. 2026103103 3600 600 1209600 300`, with a TTL of `3600`. For how long may a resolver keep `NXDOMAIN` for `nothere.lab.test`?"
options:
  - text: "300 seconds"
    correct: true
  - "3600 seconds"
  - "600 seconds"
  - "1209600 seconds"
explain: "RFC 2308: a negative answer is kept for the SOA's last field or the SOA's own TTL, whichever is lower. named sends the SOA with that TTL, `300`, in the authority section."
```

```quiz
id: az-empty
question: "A named with no zones of its own answers `dig -x 192.168.1.1` with `NXDOMAIN` and `aa`. Who said no?"
options:
  - text: "named itself, from an automatic empty zone for `168.192.in-addr.arpa`"
    correct: true
  - "The internet's servers for `in-addr.arpa`"
  - "The router that owns `192.168.1.1`"
  - "Nobody: `aa` means the answer came from the cache"
explain: "named serves the reverse zones of private and special addresses that RFC 6303 lists, empty, so that questions about them never leave the resolver."
```

```task
id: az-host
title: A new host
goal: |
  A new machine, `db1`, has the address `10.200.1.20`. Give it its name in `lab.test` and its PTR in `200.10.in-addr.arpa`, raise both zones' serials, and load both into the lab machine's named without restarting it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - 'The zone files are the ones `/etc/bind/named.conf.local` names.'
  - 'The PTR''s owner is relative to `200.10.in-addr.arpa`, and its target needs its final dot.'
  - '`named-checkzone -q ZONE FILE && rndc reload ZONE`, for each zone.'
checks:
  - name: db1 has its address
    run: |
      lab run 'for i in $(seq 30); do dig +short db1.lab.test | grep -q . && break; sleep 0.2; done; dig +short db1.lab.test'
    expect: "10.200.1.20"
  - name: the address has db1's name
    run: |
      lab run 'for i in $(seq 30); do dig +short -x 10.200.1.20 | grep -q . && break; sleep 0.2; done; dig +short -x 10.200.1.20'
    expect: "db1.lab.test."
  - name: both serials were raised
    run: |
      lab run 'for z in lab.test 200.10.in-addr.arpa; do dig +short $z SOA | awk "{print (\$3 > 2026103101)}"; done'
    expect: |
      1
      1
  - name: the zones kept their other names
    run: |
      lab run 'dig +short lab2.lab.test; dig +short -x 10.200.2.2'
    expect: |
      10.200.2.2
      lab2.lab.test.
  - name: named was not restarted
    run: |
      lab run 'journalctl -u named -b -o cat | grep -c "^starting BIND"'
    expect: "1"
solution: |
  lab run 'echo "db1     IN A    10.200.1.20" >> /etc/bind/db.lab.test; echo "20.1    IN PTR  db1.lab.test." >> /etc/bind/db.10.200; sed -i "s/2026103101/2026103102/" /etc/bind/db.lab.test /etc/bind/db.10.200; named-checkzone -q lab.test /etc/bind/db.lab.test && named-checkzone -q 200.10.in-addr.arpa /etc/bind/db.10.200 && rndc reload lab.test && rndc reload 200.10.in-addr.arpa'
```

```task
id: az-fix
title: The zone that did not load
goal: |
  Someone edited the `lab.test` zone, raised its serial and reloaded it, and named went on serving the old one: the new host `api`, at `10.200.1.30`, does not answer. Find what is wrong in the file, fix it, and load it, so that `api` answers, `www` stays the alias of `lab1` it was, and mail for `@lab.test` goes to `mail.lab.test`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones; for i in $(seq 50); do dig +short lab.test SOA | grep -q 2026103101 && break; sleep 0.2; done; f=/etc/bind/db.lab.test; sed -i "s/2026103101/2026103102/; s/10 mail.lab.test./10 mail.lab.test/" $f; printf "%s\n" "api     IN A    10.200.1.30" "www     IN A    10.200.1.9" >> $f; rndc reload lab.test >/dev/null'
hints:
  - '`named-checkzone lab.test /etc/bind/db.lab.test` reads the file as named does; run it again after each fix, and read the lines above its `OK`.'
  - 'A name has a CNAME or other records, never both.'
  - 'A name without its final dot gets the zone''s name added.'
checks:
  - name: api answers
    run: |
      lab run 'for i in $(seq 30); do dig +short api.lab.test | grep -q . && break; sleep 0.2; done; dig +short api.lab.test'
    expect: "10.200.1.30"
  - name: www is still lab1's alias
    run: |
      lab run 'dig +short www.lab.test'
    expect: |
      lab1.lab.test.
      10.200.1.2
  - name: mail goes to mail.lab.test
    run: |
      lab run 'dig +short lab.test MX'
    expect: "10 mail.lab.test."
  - name: the serial is the raised one or higher
    run: |
      lab run 'dig +short lab.test SOA | awk "{print (\$3 >= 2026103102)}"'
    expect: "1"
solution: |
  lab run 'f=/etc/bind/db.lab.test; sed -i "/^www     IN A/d; s/10 mail.lab.test$/10 mail.lab.test./" $f; named-checkzone -q lab.test $f && rndc reload lab.test'
```

```task
id: az-reverse6
title: lab1's IPv6 name
goal: |
  `lab1.lab.test` has the IPv6 address `2001:db8:200:1::2`, and `dig -x 2001:db8:200:1::2` gets no name. Serve the reverse zone of the network `2001:db8:200:1::/64` from the lab machine's named, with lab1's PTR in it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - '`dig -x 2001:db8:200:1::2 +noall +question` writes the name the PTR needs.'
  - 'A `/64` is the address''s first sixteen hex digits: the zone''s name is those, reversed, under `ip6.arpa`, and the PTR''s owner the other sixteen.'
  - 'The zone needs an SOA and an NS, as `/etc/bind/db.10.200` has, and a `zone` statement in `named.conf.local`.'
checks:
  - name: lab1's IPv6 address has its name
    run: |
      lab run 'for i in $(seq 30); do dig +short -x 2001:db8:200:1::2 | grep -q . && break; sleep 0.2; done; dig +short -x 2001:db8:200:1::2'
    expect: "lab1.lab.test."
  - name: the zone is the /64's, served as a primary
    run: |
      lab run 'rndc zonestatus 1.0.0.0.0.0.2.0.8.b.d.0.1.0.0.2.ip6.arpa | sed -n "1,2p"'
    expect: |
      name: 1.0.0.0.0.0.2.0.8.b.d.0.1.0.0.2.ip6.arpa
      type: primary
  - name: the other zones still answer
    run: |
      lab run 'dig +short -x 10.200.2.2; dig +short lab1.lab.test AAAA'
    expect: |
      lab2.lab.test.
      2001:db8:200:1::2
solution: |
  lab run 'z=1.0.0.0.0.0.2.0.8.b.d.0.1.0.0.2.ip6.arpa; printf "%s\n" "\$TTL 3600" "@ IN SOA ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300" "  IN NS ns1.lab.test." "2.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0 IN PTR lab1.lab.test." > /etc/bind/db.2001-db8-200-1; printf "%s\n" "zone \"$z\" {" "  type primary;" "  file \"/etc/bind/db.2001-db8-200-1\";" "};" >> /etc/bind/named.conf.local; named-checkconf -z >/dev/null && rndc reconfig'
```
