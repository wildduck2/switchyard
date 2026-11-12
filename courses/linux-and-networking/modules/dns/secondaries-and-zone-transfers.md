---
id: secondaries-and-zone-transfers
title: "Secondaries and zone transfers"
summary: "A second server for `lab.test`, on the other node's lab machine: transfers refused by default and allowed to one address, a secondary that copies the zone, NOTIFY and the SOA's timers that keep it current, what it serves while its primary is down, a serial set too far ahead and the way back, incremental transfers from a journal, and transfers signed with a TSIG key."
minutes: 60
objectives:
  - Say why a zone has more than one server, and what its primary and its secondaries each hold
  - Allow a zone's transfers to one address with `allow-transfer`, and transfer a zone by hand with `dig AXFR`
  - Run a secondary zone with `primaries`, and read a transfer in both servers' journals
  - Say how NOTIFY, refresh, retry and expire keep a secondary current, and what it serves while its primary is down
  - Compare serial numbers as RFC 1982 does, and bring a serial set too far ahead back down
  - Send only what changed with `ixfr-from-differences`, and read a zone's journal with `named-journalprint`
  - Sign transfers with a TSIG key made by `tsig-keygen`
sources:
  - title: "RFC 5936: DNS Zone Transfer Protocol (AXFR)"
    url: https://www.rfc-editor.org/rfc/rfc5936
  - title: "RFC 1995: Incremental Zone Transfer in DNS"
    url: https://www.rfc-editor.org/rfc/rfc1995
  - title: "RFC 1996: A Mechanism for Prompt Notification of Zone Changes (DNS NOTIFY)"
    url: https://www.rfc-editor.org/rfc/rfc1996
  - title: "RFC 1982: Serial Number Arithmetic"
    url: https://www.rfc-editor.org/rfc/rfc1982
  - title: "RFC 1912: Common DNS Operational and Configuration Errors"
    url: https://www.rfc-editor.org/rfc/rfc1912
  - title: "RFC 8945: Secret Key Transaction Authentication for DNS (TSIG)"
    url: https://www.rfc-editor.org/rfc/rfc8945
  - title: "RFC 9103: DNS Zone Transfer over TLS"
    url: https://www.rfc-editor.org/rfc/rfc9103
  - title: "RFC 9432: DNS Catalog Zones"
    url: https://www.rfc-editor.org/rfc/rfc9432
  - title: "BIND 9 Administrator Reference Manual: Zone Transfers"
    url: https://bind9.readthedocs.io/en/stable/reference.html#zone-transfers
  - title: "BIND 9 Administrator Reference Manual: Incrementing and Changing the Serial Number"
    url: https://bind9.readthedocs.io/en/stable/chapter9.html#incrementing-and-changing-the-serial-number
  - title: "BIND 9 Administrator Reference Manual: tsig-keygen"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#tsig-keygen-tsig-key-generation-tool
  - title: "BIND 9 Administrator Reference Manual: named-journalprint"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#named-journalprint-print-zone-journal-in-human-readable-form
resources:
  - title: "Cloudflare: DNS zone transfers"
    url: https://developers.cloudflare.com/dns/zone-setups/zone-transfers/
    kind: reference
    note: "A provider's secondary and primary DNS: the same AXFR, IXFR, NOTIFY and TSIG, set up between your servers and theirs."
  - title: "RFC 2182: Selection and Operation of Secondary DNS Servers"
    url: https://www.rfc-editor.org/rfc/rfc2182
    kind: article
    note: "Short and plain: how many servers a zone needs, where to put them, and what goes wrong when they all share one network."
  - title: "DNS and BIND, 5th Edition (Cricket Liu, Paul Albitz)"
    url: https://www.oreilly.com/library/view/dns-and-bind/0596100574/
    kind: book
    note: "Chapters 4 and 10: primaries and secondaries, NOTIFY, IXFR and TSIG, with the reasons behind each setting."
---

## One server is not enough

A zone served by one machine is down whenever that machine is: a reboot, a full disk, a broken network card or its network's link. Every name in it stops resolving once resolvers' caches run out. RFC 2182 asks for at least two servers for every zone, better three, and not all in one building or one network. The parent's `NS` records list them all, and a resolver picks one, usually the quickest, and asks the next when it gets no answer.

Every one of them answers with `aa`, and a resolver cannot tell them apart. They differ in where the zone comes from. The **primary** has the zone as someone wrote it: a file, as in *Authoritative zones*, or a database, or the updates of the next lesson. A **secondary** has a copy, which it fetches from the primary over DNS itself, in a **zone transfer**, and fetches again whenever the zone changes. BIND's older names for them, *master* and *slave*, are still in older configurations, logs and the AppArmor profile, and named still reads them.

How a secondary keeps up, which this lesson builds one step at a time:

```figure zone-transfer
```

This lesson's sandbox has two nodes, each with its own terminal tab and its own lab machine: `lab1` at `10.200.1.2` on node 1, the primary, and `lab2` at `10.200.2.2` on node 2, the secondary. The two nodes route between the machines' networks. Each block says which node it runs on.

## Transfers are refused

On node 1, `dns-lab zones` loads the zones *Authoritative zones* wrote. A transfer of the whole zone is a query of type **`AXFR`**, which `dig` sends over TCP, since the answer can be any size:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dns-lab zones

$ dig @10.200.1.2 lab.test AXFR

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> @10.200.1.2 lab.test AXFR
; (1 server found)
;; global options: +cmd
; Transfer failed.

$ sudo journalctl -u named -b -o cat | grep denied
client @0xffffa3890000 10.200.1.2#36122 (lab.test): zone transfer 'lab.test/AXFR/IN' denied

$ named -C | grep -E '^.(allow-transfer|notify|notify-delay|transfers-out) '
	transfers-out 10;
	allow-transfer {none;};
	notify yes;
	notify-delay 5;
	notify no;

$ zcat /usr/share/doc/bind9/NEWS.Debian.gz | grep -A3 'zone transfer ACL'
  * Changes in default zone transfer ACL can break existing setups!

    The default for `allow-transfer {}` configuration directive has
    been changed from "allow by default" to "deny by default".
```

named refused its own machine. **`named -C`** prints named's built-in defaults, the configuration it starts from before reading yours, and `allow-transfer`, the list of who may transfer a zone, is `none`. The package's NEWS file says it changed: BIND 9.20 made it so, and every older BIND gave its zones to anyone who asked. A transfer is every name in the zone in one answer, internal hosts included, and scans of the internet still find servers that give theirs away. `transfers-out` is how many transfers named serves at once. The second `notify`, `no`, is in the `_bind` view's defaults, the `CHAOS` class names of the caching resolver lesson, and not in `options`.

On node 2, `lab2` gets the world from `dns-lab world`, as every lesson's machine has. Its named finds `lab.test` as any resolver does, through `test.`'s delegation to `10.200.1.2`, and is refused a transfer as well:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dns-lab world

$ dig +short www.lab.test
lab1.lab.test.
10.200.1.2

$ dig @10.200.1.2 lab.test AXFR | tail -n 1
; Transfer failed.
```

## Letting the secondary in

`lab2` is to be `ns2.lab.test`. A server for the zone goes in the zone's `NS` records, with its address in the zone too, as `ns1` has. A line appended to the end of the file needs **`@`** for its owner: a line that starts with spaces takes the owner of the line before it, here `_imaps._tcp`. On node 1:

```console runnable node=1
$ printf '%s\n' '@       IN NS   ns2.lab.test.' 'ns2     IN A    10.200.2.2' | sudo tee -a /etc/bind/db.lab.test
@       IN NS   ns2.lab.test.
ns2     IN A    10.200.2.2

$ sudo sed -i 's/2026103101 ; serial/2026103102 ; serial/' /etc/bind/db.lab.test

$ named-checkzone lab.test /etc/bind/db.lab.test
zone lab.test/IN: loaded serial 2026103102
OK

$ sudo tee /etc/bind/named.conf.local >/dev/null <<'EOF'
> zone "lab.test" {
>     type primary;
>     file "/etc/bind/db.lab.test";
>     allow-transfer { 10.200.2.2; };
> };
> zone "200.10.in-addr.arpa" {
>     type primary;
>     file "/etc/bind/db.10.200";
> };
> EOF

$ named-checkconf && sudo rndc reload
server reload successful

$ sudo journalctl -u named -b -o cat | grep 'zone lab.test' | tail -n 3
zone lab.test/IN: loaded serial 2026103102
zone lab.test/IN: sending notifies (serial 2026103102)
zone lab.test/IN: sending notify to 10.200.2.2#53

$ dig @10.200.1.2 lab.test AXFR | tail -n 1
; Transfer failed.
```

**`allow-transfer { 10.200.2.2; };`** in the zone's statement lets that one address transfer `lab.test`, and still nobody else, `lab1` itself included. The braces hold an *address match list*, as `allow-query` and the others do: addresses, networks such as `10.200.0.0/16`, keys, and names of `acl` lists. **`rndc reload`** without a zone reads the configuration and every zone file again.

named loaded serial `2026103102` and sent a **NOTIFY** to `10.200.2.2`: a short message that says *this zone has changed*. It goes to every server in the zone's `NS` records except the one the SOA names as the primary, `ns1`, and itself. On node 2, the transfer works now, and the NOTIFY has arrived:

```console runnable node=2
$ dig @10.200.1.2 lab.test AXFR

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> @10.200.1.2 lab.test AXFR
; (1 server found)
;; global options: +cmd
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103102 3600 600 1209600 300
lab.test.		3600	IN	NS	ns1.lab.test.
lab.test.		3600	IN	NS	ns2.lab.test.
lab.test.		3600	IN	MX	10 mail.lab.test.
lab.test.		3600	IN	TXT	"v=spf1 mx -all"
_imaps._tcp.lab.test.	3600	IN	SRV	0 1 993 mail.lab.test.
lab1.lab.test.		3600	IN	A	10.200.1.2
lab1.lab.test.		3600	IN	AAAA	2001:db8:200:1::2
lab2.lab.test.		3600	IN	A	10.200.2.2
mail.lab.test.		3600	IN	A	10.200.1.2
ns1.lab.test.		3600	IN	A	10.200.1.2
ns2.lab.test.		3600	IN	A	10.200.2.2
www.lab.test.		3600	IN	CNAME	lab1.lab.test.
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103102 3600 600 1209600 300
;; Query time: 0 msec
;; SERVER: 10.200.1.2#53(10.200.1.2) (TCP)
;; WHEN: Sat Oct 31 12:06:43 UTC 2026
;; XFR size: 14 records (messages 1, bytes 413)

$ sudo journalctl -u named -b -o cat | grep notify
client @0xffff96680000 10.200.1.2#53112: received notify for zone 'lab.test': NOTAUTH
```

The whole zone, every name written in full: the SOA first, then every other record, and the SOA again to say the transfer is over. `(TCP)` on the `SERVER` line, and `XFR size` counts the records and the messages they came in; a large zone comes in many. `lab2`'s named turned the NOTIFY away with **`NOTAUTH`**: it does not serve `lab.test`, yet.

## A secondary

A secondary zone's statement says where the zone comes from instead of what file holds it: **`type secondary`**, and **`primaries`**, the addresses to transfer from. The `file` is where named keeps its copy, and a name without a `/` is in named's `directory`, `/var/cache/bind`, the one `named.conf.options` sets. On node 2:

```console runnable node=2
$ sudo tee -a /etc/bind/named.conf.local >/dev/null <<'EOF'
> zone "lab.test" {
>     type secondary;
>     primaries { 10.200.1.2; };
>     file "db.lab.test";
> };
> EOF

$ named-checkconf && sudo rndc reconfig

$ sudo journalctl -u named -b -o cat | grep 'lab.test' | tail -n 6
zone lab.test/IN: Transfer started.
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: connected using 10.200.1.2#53
zone lab.test/IN: transferred serial 2026103102
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: Transfer status: success
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: Transfer completed: 1 messages, 14 records, 385 bytes, 0.001 secs (385000 bytes/sec) (serial 2026103102)
zone lab.test/IN: sending notifies (serial 2026103102)

$ ls -l /var/cache/bind
total 8
-rw-r--r-- 1 bind bind  641 Oct 31 12:06 db.lab.test
-rw-r--r-- 1 bind bind 1129 Oct 31 12:06 managed-keys.bind.jnl

$ named-compilezone -f raw -F text -o - lab.test /var/cache/bind/db.lab.test 2>/dev/null | head -n 3
lab.test.				      3600 IN SOA	ns1.lab.test. hostmaster.lab.test. 2026103102 3600 600 1209600 300
lab.test.				      3600 IN NS	ns1.lab.test.
lab.test.				      3600 IN NS	ns2.lab.test.

$ dig +norecurse @10.200.2.2 www.lab.test | grep -E 'status|flags|^www|^lab1'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 396
;; flags: qr aa ra; QUERY: 1, ANSWER: 2, AUTHORITY: 2, ADDITIONAL: 3
; EDNS: version: 0, flags:; udp: 1232
www.lab.test.		3600	IN	CNAME	lab1.lab.test.
lab1.lab.test.		3600	IN	A	10.200.1.2

$ sudo rndc zonestatus lab.test
name: lab.test
type: secondary
files: db.lab.test
serial: 2026103102
nodes: 8
last loaded: Sat, 31 Oct 2026 12:06:45 GMT
next refresh: Sat, 31 Oct 2026 12:55:33 GMT
expires: Sat, 14 Nov 2026 12:06:45 GMT
secure: no
dynamic: no
reconfigurable via modzone: no
```

**`rndc reconfig`** reads the configuration and loads zones that are new in it, and a new secondary zone starts with a transfer. The journal tells it from both ends: the transfer started, connected to the primary, received serial `2026103102`, and completed, 14 records in one message. A secondary sends NOTIFYs of its own, to the other servers in the `NS` records, which is how a chain of secondaries passes a change along.

The copy in `/var/cache/bind`, the directory the AppArmor profile keeps for data named is *not the origin of*, is in raw format: the default for a secondary's file, since nobody edits it and named loads it faster. It is kept so that a restarted secondary has the zone at once, without waiting for a transfer. `named-compilezone -f raw` reads it back as text. `lab2` answers for `www.lab.test` with **`aa`** now, as the primary does, from its own copy.

`rndc zonestatus` has two times the primary's never had. **next refresh** is when the secondary will next ask the primary for its serial, and **expires** is when it will stop answering if it has not managed to by then. Both come from the SOA.

## NOTIFY, and the SOA's timers

A change on the primary: a new host, `git`, and the serial raised. On node 1:

```console runnable node=1
$ echo 'git     IN A    10.200.1.10' | sudo tee -a /etc/bind/db.lab.test >/dev/null

$ sudo sed -i 's/2026103102 ; serial/2026103103 ; serial/' /etc/bind/db.lab.test

$ named-checkzone -q lab.test /etc/bind/db.lab.test && sudo rndc reload lab.test
zone reload queued

$ sudo journalctl -u named -b -o cat | grep 'lab.test' | tail -n 5
zone lab.test/IN: sending notifies (serial 2026103103)
zone lab.test/IN: sending notify to 10.200.2.2#53
client @0xffffa3af1c00 10.200.2.2#44872 (lab.test): transfer of 'lab.test/IN': IXFR version not in journal, falling back to AXFR (serial 2026103102)
client @0xffffa3af1c00 10.200.2.2#44872 (lab.test): transfer of 'lab.test/IN': AXFR-style IXFR started (serial 2026103103)
client @0xffffa3af1c00 10.200.2.2#44872 (lab.test): transfer of 'lab.test/IN': AXFR-style IXFR ended: 1 messages, 15 records, 405 bytes, 0.001 secs (405000 bytes/sec) (serial 2026103103)

$ dig +nssearch lab.test
SOA ns1.lab.test. hostmaster.lab.test. 2026103103 3600 600 1209600 300 from server 10.200.2.2 in 0 ms.
SOA ns1.lab.test. hostmaster.lab.test. 2026103103 3600 600 1209600 300 from server 10.200.1.2 in 0 ms.
```

And on node 2:

```console runnable node=2
$ sudo journalctl -u named -b -o cat | grep 'lab.test' | tail -n 7
zone lab.test/IN: notify from 10.200.1.2#48407: serial 2026103103
zone lab.test/IN: Transfer started.
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: connected using 10.200.1.2#53
zone lab.test/IN: transferred serial 2026103103
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: Transfer status: success
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: Transfer completed: 1 messages, 15 records, 405 bytes, 0.001 secs (405000 bytes/sec) (serial 2026103103)
zone lab.test/IN: sending notifies (serial 2026103103)

$ dig +short git.lab.test
10.200.1.10

$ named -C | grep -E '(min|max)-(refresh|retry)-time'
	max-refresh-time 2419200; /* 4 weeks */
	max-retry-time 1209600; /* 2 weeks */
	min-refresh-time 300;
	min-retry-time 500;
```

The NOTIFY, RFC 1996, carried the new serial, which the secondary compared with its own, `2026103102`. Being higher, it made the secondary check the primary as a refresh does, its SOA first, and transfer. A NOTIFY only starts a check: a forged one makes a secondary ask its primary, and nothing more. It asked for an **IXFR**, an incremental transfer, *only what changed since `2026103102`*. The primary keeps no record of what changed between two versions of a file, so it answered with the whole zone in IXFR's form, an *AXFR-style IXFR*. Sending only the changes is the section after next.

**`dig +nssearch`** asks every server in the zone's `NS` records for its SOA: the quickest way to see whether they all have the same serial. It sometimes prints one server's answer twice; the serials are what to read.

A NOTIFY is one UDP message, and can be lost, or the secondary can be down when it comes. So a secondary also asks on its own, by the SOA's numbers:

- **refresh**, `3600`: an hour after each successful check, the secondary asks the primary for its SOA, and transfers if the serial is higher.
- **retry**, `600`: when that check fails, it tries again ten minutes later, and every ten minutes after.
- **expire**, `1209600`: when two weeks pass without a successful check, the secondary stops answering for the zone, with `SERVFAIL`, rather than serve data that old.

named holds refresh and retry between the limits `named -C` printed: a refresh of 60 seconds in an SOA is taken as 300, and a retry below 500 seconds as 500. It also takes a random part off each time, so that a thousand zones do not all ask at once, which is why the next refresh came sooner than an hour after the transfer.

## When the primary is down

On node 1, the primary goes away:

```console runnable node=1
$ sudo systemctl stop named
```

On node 2, `rndc refresh` asks the secondary to check now instead of waiting for its refresh time:

```console runnable node=2
$ sudo rndc refresh lab.test
zone refresh queued

$ sudo journalctl -u named -b -o cat | grep 'lab.test' | tail -n 2
received control channel command 'refresh lab.test'
zone lab.test/IN: refresh: failure trying primary 10.200.1.2#53 (source 0.0.0.0#0): connection refused

$ dig +norecurse @10.200.2.2 git.lab.test | grep -E 'status|flags|^git'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 25179
;; flags: qr aa ra; QUERY: 1, ANSWER: 1, AUTHORITY: 2, ADDITIONAL: 3
; EDNS: version: 0, flags:; udp: 1232
git.lab.test.		3600	IN	A	10.200.1.10

$ sudo rndc zonestatus lab.test | grep -E 'serial|refresh|expires'
serial: 2026103103
next refresh: Sat, 31 Oct 2026 12:14:30 GMT
expires: Sat, 14 Nov 2026 12:06:50 GMT
```

The check failed, at once, since nothing listens on `lab1`'s port 53: `connection refused`. A primary whose machine is off fails more slowly, after named's timeouts. The secondary goes on answering, with `aa`, from its copy: this is what the second server is for. Its next refresh is now about the retry time away, and its expiry has not moved, since it counts from the last check that worked. Two weeks of a dead primary would make `lab2` answer `SERVFAIL` too. RFC 1912 suggests an expire of two to four weeks, long enough to fix a primary over a holiday.

On node 1, the primary comes back:

```console runnable node=1
$ sudo systemctl start named; systemctl is-active named
active
```

A starting named sends NOTIFYs for its zones too, so the secondary checks at once.

## A serial set too far ahead

Serials like `2026103103` are a date and a two-digit count, a habit, not a rule: named only compares them. A slip of one digit puts the zone a month ahead. On node 1, a new host, `ci`, and a serial for November instead of October:

```console runnable node=1
$ echo 'ci      IN A    10.200.1.11' | sudo tee -a /etc/bind/db.lab.test >/dev/null

$ sudo sed -i 's/2026103103 ; serial/2026113104 ; serial/' /etc/bind/db.lab.test

$ named-checkzone -q lab.test /etc/bind/db.lab.test && sudo rndc reload lab.test
zone reload queued

$ dig +nssearch lab.test | awk '{print $11, $4}' | sort -u
10.200.1.2 2026113104
10.200.2.2 2026113104
```

`awk` keeps each line's server and serial, and `sort -u` one line for each. Both servers have it, and every serial after it has to be higher still. Writing the date that was meant:

```console runnable node=1
$ sudo sed -i 's/2026113104 ; serial/2026103104 ; serial/' /etc/bind/db.lab.test

$ named-checkzone -q lab.test /etc/bind/db.lab.test && sudo rndc reload lab.test
zone reload queued

$ dig +nssearch lab.test | awk '{print $11, $4}' | sort -u
10.200.1.2 2026103104
10.200.2.2 2026113104
```

The primary loaded it, and the two servers disagree. On node 2:

```console runnable node=2
$ sudo journalctl -u named -b -o cat | grep 'lab.test' | tail -n 3
zone lab.test/IN: sending notifies (serial 2026113104)
client @0xffff96df1c00 10.200.1.2#58443: received notify for zone 'lab.test'
zone lab.test/IN: notify from 10.200.1.2#58443: zone is up to date
```

The secondary was notified and kept its copy, **`zone is up to date`**: the NOTIFY's serial is lower than its own, so it did not even ask. Every change on the primary from now on is lost on the secondary, until the primary's serial passes `2026113104` again.

Serials are compared as **RFC 1982** says. A serial is 32 bits, so it runs from `0` to `4294967295` and then wraps to `0`. A serial `B` is *higher* than `A` when `B - A`, wrapped to 32 bits, is between `1` and `2147483647`, half the circle: `1` is higher than `4294967295`, since it is two steps on from it. That is what makes the way back possible. Adding `2147483647` to the serial the secondaries hold gives a serial that is higher than theirs, and from which the one that was meant is higher again. On node 1:

```console runnable node=1
$ echo $(( (2026113104 + 2147483647) % 4294967296 ))
4173596751

$ sudo sed -i 's/2026103104 ; serial/4173596751 ; serial/' /etc/bind/db.lab.test

$ named-checkzone -q lab.test /etc/bind/db.lab.test && sudo rndc reload lab.test
zone reload queued

$ dig +nssearch lab.test | awk '{print $11, $4}' | sort -u
10.200.1.2 4173596751
10.200.2.2 4173596751

$ sudo sed -i 's/4173596751 ; serial/2026103104 ; serial/' /etc/bind/db.lab.test

$ named-checkzone -q lab.test /etc/bind/db.lab.test && sudo rndc reload lab.test
zone reload queued

$ dig +nssearch lab.test | awk '{print $11, $4}' | sort -u
10.200.1.2 2026103104
10.200.2.2 2026103104
```

Two steps, and the second only once *every* secondary has the first: one that missed it sees `2026103104` as lower than its `2026113104`, and is stuck again. This is the way the BIND manual gives. When you run every secondary yourself there is a shorter one: **`rndc retransfer ZONE`** on each makes it transfer the zone whatever the serials say. Neither is needed when the serial is raised from the highest one any server has, which `dig +nssearch` shows before each change.

## Sending only what changed

A whole zone for each change is nothing at fifteen records, and a lot at a million. For the primary to answer an IXFR with only the differences, it has to keep them: **`ixfr-from-differences yes`** makes named compare each new version of the file with the one it had, and write the differences to a **journal**, a file beside the zone's with `.jnl` added to its name. named runs as the user `bind`, which cannot write in `/etc/bind`. The zone moves to `/var/lib/bind`, the directory the AppArmor profile keeps for zones named writes to. On node 1:

```console runnable node=1
$ ls -ld /etc/bind /var/lib/bind
drwxr-sr-x 1 root bind  120 Oct 31 12:07 /etc/bind
drwxrwxr-x 2 root bind 4096 Oct 31 09:53 /var/lib/bind

$ sudo mv /etc/bind/db.lab.test /var/lib/bind/

$ sudo tee /etc/bind/named.conf.local >/dev/null <<'EOF'
> zone "lab.test" {
>     type primary;
>     file "/var/lib/bind/db.lab.test";
>     allow-transfer { 10.200.2.2; };
>     ixfr-from-differences yes;
> };
> zone "200.10.in-addr.arpa" {
>     type primary;
>     file "/etc/bind/db.10.200";
> };
> EOF

$ named-checkconf && sudo rndc reconfig

$ sudo rndc zonestatus lab.test | grep files
files: /var/lib/bind/db.lab.test
```

`rndc reconfig` reloads a zone whose statement changed. A change: `www` becomes an alias of `lab2`.

```console runnable node=1
$ sudo sed -i 's/^www     IN CNAME lab1/www     IN CNAME lab2/; s/2026103104 ; serial/2026103105 ; serial/' /var/lib/bind/db.lab.test

$ named-checkzone -q lab.test /var/lib/bind/db.lab.test && sudo rndc reload lab.test
zone reload queued

$ sudo journalctl -u named -b -o cat | grep 'lab.test' | tail -n 2
client @0xffffaca05400 10.200.2.2#47088 (lab.test): transfer of 'lab.test/IN': IXFR started (serial 2026103104 -> 2026103105)
client @0xffffaca05400 10.200.2.2#47088 (lab.test): transfer of 'lab.test/IN': IXFR ended: 1 messages, 6 records, 238 bytes, 0.001 secs (238000 bytes/sec) (serial 2026103105)

$ ls -l /var/lib/bind
total 8
-rw-r--r-- 1 root bind 659 Oct 31 12:07 db.lab.test
-rw-r--r-- 1 bind bind 772 Oct 31 12:07 db.lab.test.jnl

$ sudo named-journalprint /var/lib/bind/db.lab.test.jnl
del lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103104 3600 600 1209600 300
del www.lab.test.		3600	IN	CNAME	lab1.lab.test.
add lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103105 3600 600 1209600 300
add www.lab.test.		3600	IN	CNAME	lab2.lab.test.
```

An **IXFR** this time, `2026103104 -> 2026103105`, six records where the whole zone is sixteen. **`named-journalprint`** shows what the journal holds: each change as the records it deleted and the records it added, the old SOA among the first and the new among the second. A version of the zone older than the journal's first, or a journal that was lost, gets the whole zone again, as before.

On node 2, `dig` asks for an IXFR as a secondary does, with the serial it has:

```console runnable node=2
$ dig +noall +answer @10.200.1.2 lab.test IXFR=2026103104
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103105 3600 600 1209600 300
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103104 3600 600 1209600 300
www.lab.test.		3600	IN	CNAME	lab1.lab.test.
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103105 3600 600 1209600 300
www.lab.test.		3600	IN	CNAME	lab2.lab.test.
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103105 3600 600 1209600 300

$ ls -l /var/cache/bind
total 16
-rw-r--r-- 1 bind bind  720 Oct 31 12:07 db.lab.test
-rw-r--r-- 1 bind bind  772 Oct 31 12:07 db.lab.test.jnl
-rw-r--r-- 1 bind bind  527 Oct 31 12:07 managed-keys.bind
-rw-r--r-- 1 bind bind 1129 Oct 31 12:06 managed-keys.bind.jnl
```

RFC 1995's form: the new SOA, then for each change the old SOA and the records to delete, the new SOA and the records to add, and the new SOA again at the end. The secondary keeps a journal of the changes it received too, beside its copy, so that it can answer IXFRs from secondaries of its own.

The journal adds a check. A file whose serial is lower than the journal's last is not a change named can write down, and named refuses to load it: with this zone at `2026103105`, a file with `2026103006` in it, a day's slip, is logged as `ixfr-from-differences: new serial (2026103006) out of range [2026103106 - 4173586752]` and `not loaded due to errors`, and the old zone goes on serving. The range is RFC 1982's half circle, from the next serial on.

## Signing transfers with TSIG

`allow-transfer { 10.200.2.2; }` trusts an address. Anything that gets that address, a container on the same host, a machine behind the same NAT, a mistake in the network, gets the zone, and the secondary has nothing that proves the zone came from its primary. **TSIG**, RFC 8945, signs each message with a secret both servers hold: a hash of the message and the secret, the key's name and the time. The receiver computes the same hash, and drops a message whose hash differs or whose time is more than five minutes from its own clock. The servers' clocks have to agree, which is NTP's work.

**`tsig-keygen`** makes a key, a random secret in a `key` statement, named as you name it:

```console runnable node=1
$ tsig-keygen lab-xfr
key "lab-xfr" {
	algorithm hmac-sha256;
	secret "KkaUwqWtvRwKemloqQ0sFnAqmVof30saSh+8Qhui+1Y=";
};
```

Your secret is a different one. Both servers need the same key, and on real servers it goes from one to the other over `ssh`, never by email or in a ticket. The two lab machines have no `ssh` between them, so this lesson types the same secret, the one above, on both: a secret printed in a lesson is no secret, and it does here only because nothing outside the lab can reach these servers.

The key goes in a file of its own, which only `root` and the group `bind` may read, so that a configuration shown to someone does not show the secret. **`install -m 640 -g bind`** writes the file with its mode and group at once, so it is never readable by others, not even for a moment. Then `named.conf.local` includes it, and `allow-transfer` names the key instead of the address. On node 1:

```console runnable node=1
$ sudo install -m 640 -g bind /dev/stdin /etc/bind/lab-xfr.key <<'EOF'
> key "lab-xfr" {
>     algorithm hmac-sha256;
>     secret "c1MspkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI=";
> };
> EOF

$ ls -l /etc/bind/lab-xfr.key
-rw-r----- 1 root bind 105 Oct 31 12:07 /etc/bind/lab-xfr.key

$ sudo sed -i '1i include "/etc/bind/lab-xfr.key";' /etc/bind/named.conf.local

$ sudo sed -i 's/allow-transfer { 10.200.2.2; };/allow-transfer { key lab-xfr; };/' /etc/bind/named.conf.local

$ head -n 6 /etc/bind/named.conf.local
include "/etc/bind/lab-xfr.key";
zone "lab.test" {
    type primary;
    file "/var/lib/bind/db.lab.test";
    allow-transfer { key lab-xfr; };
    ixfr-from-differences yes;

$ named-checkconf
/etc/bind/named.conf.local:1: open: /etc/bind/lab-xfr.key: permission denied

$ sudo named-checkconf && sudo rndc reconfig

$ dig @10.200.1.2 lab.test AXFR | tail -n 1
; Transfer failed.

$ sudo dig -k /etc/bind/lab-xfr.key @10.200.1.2 lab.test AXFR | grep -E 'SOA|TSIG'
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103105 3600 600 1209600 300
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103105 3600 600 1209600 300
lab-xfr.		0	ANY	TSIG	hmac-sha256. 1793448453 300 32 iDVKNti1M2WyZ0wS5axd0GthyXOLbTItEGUiMbrzKLg= 57097 NOERROR 0

$ dig -y hmac-sha256:lab-xfr:AAAApkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI= @10.200.1.2 lab.test AXFR | grep -E 'BADSIG|failed'
lab-xfr.		0	ANY	TSIG	hmac-sha256. 1793448453 300 0 64074 BADSIG 0
; Transfer failed.

$ sudo journalctl -u named -b -o cat | grep -E 'key lab-xfr|BADSIG' | tail -n 3
client @0xffffac0f5400 10.200.1.2#57209/key lab-xfr (lab.test): transfer of 'lab.test/IN': AXFR started: TSIG lab-xfr (serial 2026103105)
client @0xffffac0f5400 10.200.1.2#57209/key lab-xfr (lab.test): transfer of 'lab.test/IN': AXFR ended: 1 messages, 16 records, 532 bytes, 0.001 secs (532000 bytes/sec) (serial 2026103105)
client @0xffffac0f5400 10.200.1.2#57215: request has invalid signature: TSIG lab-xfr: tsig verify failure (BADSIG)
```

`named-checkconf` reads every file the configuration includes, and as `learner` it cannot read the key: run it with `sudo` from now on, as named itself reads the file as root before it drops to `bind`.

**`allow-transfer { key lab-xfr; }`** lets any address transfer the zone, as long as the request is signed with that key; `{ 10.200.2.2; key lab-xfr; }` would let either. Unsigned, the transfer fails. **`dig -k FILE`** signs with the key in a file, and the transfer ends with a **`TSIG`** record, the primary's signature over its answer: the key's name, the algorithm, the time and the hash. **`dig -y ALGORITHM:NAME:SECRET`** takes the secret on the command line, where `ps` and your shell's history show it; with a wrong secret the primary answers **`BADSIG`**, and logs the request as having an invalid signature. A secret that is not valid base64, a character dropped while copying it, is worse: `dig` prints `Couldn't create key` and sends the query unsigned, with a warning at the end.

The secondary is refused too, now. On node 2:

```console runnable node=2
$ sudo rndc retransfer lab.test

$ sudo journalctl -u named -b -o cat | grep 'lab.test' | tail -n 3
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: failed while receiving responses: REFUSED
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: Transfer status: REFUSED
0xffff956b0000: transfer of 'lab.test/IN' from 10.200.1.2#53: Transfer completed: 0 messages, 0 records, 0 bytes, 0.001 secs (0 bytes/sec) (serial 0)

$ sudo install -m 640 -g bind /dev/stdin /etc/bind/lab-xfr.key <<'EOF'
> key "lab-xfr" {
>     algorithm hmac-sha256;
>     secret "c1MspkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI=";
> };
> EOF

$ sudo sed -i '1i include "/etc/bind/lab-xfr.key";' /etc/bind/named.conf.local

$ sudo sed -i 's/primaries { 10.200.1.2; };/primaries { 10.200.1.2 key lab-xfr; };/' /etc/bind/named.conf.local

$ sudo named-checkconf && sudo rndc reconfig && sudo rndc retransfer lab.test

$ sudo journalctl -u named -b -o cat | grep 'lab.test' | tail -n 5
0xffff96630000: transfer of 'lab.test/IN' from 10.200.1.2#53: connected using 10.200.1.2#53 TSIG lab-xfr
zone lab.test/IN: transferred serial 2026103105: TSIG 'lab-xfr'
0xffff96630000: transfer of 'lab.test/IN' from 10.200.1.2#53: Transfer status: success
0xffff96630000: transfer of 'lab.test/IN' from 10.200.1.2#53: Transfer completed: 1 messages, 16 records, 504 bytes, 0.001 secs (504000 bytes/sec) (serial 2026103105)
zone lab.test/IN: sending notifies (serial 2026103105)

$ dig +short @10.200.2.2 www.lab.test
lab2.lab.test.
10.200.2.2
```

**`rndc retransfer`** transfers the whole zone whatever the serials say. Refused, the secondary kept serving its copy, with its expiry counting down. **`primaries { 10.200.1.2 key lab-xfr; }`** signs the secondary's requests to that primary, its SOA checks and its transfers, and the journal names the key on each line of the transfer.

The NOTIFYs are still unsigned: a secondary accepts them from its primaries' addresses, and a NOTIFY only makes it ask, signed, for the SOA. `allow-notify` takes other senders. A **`server`** statement signs everything named sends to one address, with `server 10.200.1.2 { keys { lab-xfr; }; };`.

## More servers, and the parent

The zone lists two servers now. Its parent does not know: on node 2, `test.`'s server still delegates `lab.test` to `ns1` alone:

```console runnable node=2
$ dig +norecurse +noall +authority +additional @10.53.0.2 lab.test NS
lab.test.		86400	IN	NS	ns1.lab.test.
ns1.lab.test.		86400	IN	A	10.200.1.2
```

A resolver that starts from the parent learns of `ns1` only, and of `ns2` once it has asked `lab.test` itself, whose `NS` records it then prefers to the parent's. If `ns1` is down, a resolver with nothing cached has no other server to try: the second server helps only once the parent names it too. For a real domain, the parent's records are the registrar's, and adding a server is two changes: the zone's `NS` records, and the list of name servers at the registrar, with an address for each that is inside the zone, as glue. The world's `test.` here is `dns-lab`'s, signed and made again each run, and this lesson leaves it alone.

Real setups go further than these two machines:

- A **hidden primary** is in no `NS` record: it holds the zone, takes the edits and transfers to the secondaries, and no resolver ever asks it. Its NOTIFYs go to addresses it is given, since the `NS` records do not name the servers it feeds, or name servers it should not notify:

  ```text
  zone "lab.test" {
      type primary;
      file "/var/lib/bind/db.lab.test";
      notify explicit;
      also-notify { 10.200.2.2 key lab-xfr; 10.200.3.2 key lab-xfr; };
      allow-transfer { key lab-xfr; };
  };
  ```

  **`notify explicit`** sends NOTIFYs only to **`also-notify`**'s list, signed here with the key.
- A secondary's **`primaries`** can list several, which it tries in turn, and secondaries can transfer from each other.
- **Catalog zones**, RFC 9432, are a zone whose records list other zones: a secondary given the catalog adds and removes secondary zones as the catalog changes, instead of an edit to every secondary's configuration for each new zone.
- **XoT**, transfers over TLS, RFC 9103, encrypts a transfer, which TSIG only signs; BIND takes a `tls` name in `primaries` and `allow-transfer`.

```console runnable node=2
$ exit
logout
```

```console runnable node=1
$ exit
logout
```

```mistakes
- **Adding a secondary to the zone's `NS` records and not to the parent's.** Resolvers that start from the parent never hear of it, and it is no help when the first server is down.
- **Lowering a serial on the primary.** The primary loads it and the secondaries keep their copies; every change after it is lost on them. Raise the serial from the highest any server has, which `dig +nssearch` shows.
- **Fixing a serial set too far ahead by writing the right one.** It is lower than the secondaries', and they stop copying. Add `2147483647`, wait for every secondary, then write the one you meant, or `rndc retransfer` on each secondary you run.
- **`ixfr-from-differences` with the zone in `/etc/bind`.** named cannot write the journal there, logs `create: permission denied`, and sends whole zones; put zones named writes to in `/var/lib/bind`.
- **A key file anyone can read.** The secret is the whole of TSIG's protection; `install -m 640 -g bind` writes it so from the start.
- **A secret copied with a character missing into `dig -y`.** `dig` sends the query unsigned and says so only in a warning at the end; read the end, or use `dig -k` with the key's file.
- **Running `named-checkconf` as `learner` after an include of a private file.** It fails on the file it cannot read; use `sudo`.
- **Taking `allow-transfer` for a firewall.** It covers transfers only; who may query the zone is `allow-query`, and both default to what `named -C` says.
```

```quiz
id: sz-default
question: "On BIND 9.20, a primary zone has no `allow-transfer` anywhere in the configuration. Who may transfer it?"
options:
  - text: "Nobody"
    correct: true
  - "Anyone who asks"
  - "The servers in the zone's `NS` records"
  - "Only the machine named runs on"
explain: "`named -C` shows the built-in `allow-transfer {none;};`. Older BIND allowed every address, and Ubuntu's package NEWS warns that secondaries stop getting transfers after the upgrade."
```

```quiz
id: sz-notify
question: "The primary loads a higher serial and sends a NOTIFY to its secondary. What does the secondary do?"
options:
  - text: "Checks the primary's SOA, and transfers if the serial there is higher than its own"
    correct: true
  - "Transfers the zone, without asking, since the NOTIFY says it changed"
  - "Applies the changes the NOTIFY carries"
  - "Waits for its refresh time, then asks"
explain: "A NOTIFY only says *this zone has changed*, with the serial. The secondary checks the primary as a refresh does, SOA first, and transfers. BIND does not even ask when the NOTIFY's serial is not higher than its own, and logs `zone is up to date`."
```

```quiz
id: sz-expire
question: "A zone's SOA has refresh `3600`, retry `600` and expire `1209600`. The primary has been down for three days. What does a secondary answer for a name in the zone?"
options:
  - text: "The name's records, with `aa`, from its copy"
    correct: true
  - "`SERVFAIL`"
  - "`REFUSED`"
  - "The names as they were three days ago, without `aa`"
explain: "A secondary serves its copy until expire passes without a successful refresh: `1209600` seconds is two weeks. Its retries every ten minutes fail meanwhile, and only the expiry would make it answer `SERVFAIL`."
```

```quiz
id: sz-serial
question: "A secondary has serial `4294967290`. Which serial on the primary makes it transfer?"
options:
  - text: "`5`"
    correct: true
  - "`4294967200`"
  - "`2147483642`"
  - "None: `4294967295` is the highest serial there is"
explain: "RFC 1982: serials are 32 bits and wrap. `5 - 4294967290`, wrapped, is `11`, between `1` and `2147483647`, so `5` is higher. `4294967200` is lower, and `2147483642` is exactly half the circle away, which RFC 1982 leaves undefined."
```

```quiz
id: sz-ixfr
question: "A secondary asks a primary for an IXFR from serial `2026103104`. The primary's zone has no journal. What does it send?"
options:
  - text: "The whole zone, in an AXFR-style IXFR"
    correct: true
  - "Nothing: the transfer is refused"
  - "Only the new SOA"
  - "The records added since `2026103104`"
explain: "Without a journal the primary has no record of what changed, and logs `IXFR version not in journal, falling back to AXFR`. `ixfr-from-differences yes` makes it write one."
```

```quiz
id: sz-key-acl
question: "A zone has `allow-transfer { key lab-xfr; };`. Which request may transfer it?"
options:
  - text: "One signed with the key `lab-xfr`, from any address"
    correct: true
  - "One from an address in the zone's `NS` records"
  - "One signed with `lab-xfr`, from an address in the zone's `NS` records"
  - "Any request sent over TCP"
explain: "The list names only the key, so the signature is the whole test. `{ 10.200.2.2; key lab-xfr; }` would admit either, and an `acl` can require both."
```

```task
id: sz-primary
title: lab1 as a primary for lab2
goal: |
  `lab2`, at `10.200.2.2`, is to be the second server for both of `lab1`'s zones, `lab.test` and `200.10.in-addr.arpa`. On `lab1`, list `ns2.lab.test` as a name server of both zones, give it its address in `lab.test`, raise both serials, and let `10.200.2.2` transfer both zones and no other address. Load it all without restarting named. The checks transfer the zones from `lab2`, which they boot on node 2 if it is not running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - 'An appended record needs `@` for its owner, or it takes the owner of the line before it.'
  - '`allow-transfer { ADDRESS; };` goes in each `zone` statement in `/etc/bind/named.conf.local`.'
  - '`named-checkconf -z` checks the configuration and every zone it loads; `rndc reload` loads both.'
checks:
  - name: lab2 may transfer lab.test
    node: 2
    timeout: 120
    run: |
      lab run 'for i in $(seq 30); do dig @10.200.1.2 lab.test AXFR | grep -qw SOA && break; sleep 0.2; done; dig @10.200.1.2 lab.test AXFR | grep -cw SOA'
    expect: "2"
  - name: lab2 may transfer 200.10.in-addr.arpa
    node: 2
    timeout: 120
    run: |
      lab run 'dig @10.200.1.2 200.10.in-addr.arpa AXFR | grep -cw SOA'
    expect: "2"
  - name: lab1 itself may not
    run: |
      lab run 'dig @10.200.1.2 lab.test AXFR; dig @10.200.1.2 200.10.in-addr.arpa AXFR' | grep -c 'Transfer failed'
    expect: "2"
  - name: ns2 serves both zones
    run: |
      lab run 'for z in lab.test 200.10.in-addr.arpa; do dig +short @10.200.1.2 $z NS | sort | tr "\n" " "; echo; done'
    expect: |
      ns1.lab.test. ns2.lab.test.
      ns1.lab.test. ns2.lab.test.
  - name: ns2 has lab2's address
    run: |
      lab run 'dig +short @10.200.1.2 ns2.lab.test'
    expect: "10.200.2.2"
  - name: both serials were raised
    run: |
      lab run 'for z in lab.test 200.10.in-addr.arpa; do dig +short @10.200.1.2 $z SOA | awk "{print (\$3 > 2026103101)}"; done'
    expect: |
      1
      1
  - name: named was not restarted
    run: |
      lab run 'journalctl -u named -b -o cat | grep -c "^starting BIND"'
    expect: "1"
solution: |
  lab run 'printf "%s\n" "@       IN NS   ns2.lab.test." "ns2     IN A    10.200.2.2" >> /etc/bind/db.lab.test; echo "@       IN NS   ns2.lab.test." >> /etc/bind/db.10.200; sed -i "s/2026103101/2026103102/" /etc/bind/db.lab.test /etc/bind/db.10.200; sed -i "s|^\tfile .*|&\n\tallow-transfer { 10.200.2.2; };|" /etc/bind/named.conf.local; named-checkconf -z >/dev/null && rndc reload'
```

```task
id: sz-secondary
title: lab2 as a secondary
node: 2
goal: |
  Make `lab2` a secondary for both of `lab1`'s zones, `lab.test` and `200.10.in-addr.arpa`, transferring them from `10.200.1.2` and keeping its copies in `/var/cache/bind`. `lab1` has to let `lab2` transfer them: do the task before this one on node 1 first, and again if `lab1` has been reset since.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab world'
hints:
  - 'A secondary zone''s statement has `type secondary;`, `primaries { ADDRESS; };` and a `file`; a name without a `/` is in `/var/cache/bind`.'
  - '`rndc reconfig` loads zones that are new in the configuration.'
  - '`rndc zonestatus ZONE` says whether a zone is a secondary and which serial it has.'
checks:
  - name: lab1 lets lab2 transfer lab.test (if not, do the task before this one on node 1)
    run: |
      lab run 'dig @10.200.1.2 lab.test AXFR | grep -cw SOA'
    expect: "2"
  - name: lab1 lets lab2 transfer 200.10.in-addr.arpa (if not, do the task before this one on node 1)
    run: |
      lab run 'dig @10.200.1.2 200.10.in-addr.arpa AXFR | grep -cw SOA'
    expect: "2"
  - name: lab2 answers for lab.test with aa
    run: |
      lab run 'for i in $(seq 30); do dig +norecurse @10.200.2.2 www.lab.test | grep -q "flags: qr aa" && break; sleep 0.2; done; dig +norecurse @10.200.2.2 www.lab.test | grep -c "flags: qr aa"'
    expect: "1"
  - name: lab2 answers for the reverse zone with aa
    run: |
      lab run 'dig +norecurse @10.200.2.2 -x 10.200.2.2 | grep -cE "flags: qr aa|IN.PTR.lab2.lab.test.$"'
    expect: "2"
  - name: both zones are secondaries with lab1's serials
    run: |
      lab run 'for z in lab.test 200.10.in-addr.arpa; do t=$(rndc zonestatus $z | sed -n "s/^type: //p"); a=$(dig +short @10.200.1.2 $z SOA | cut -d" " -f3); b=$(rndc zonestatus $z | sed -n "s/^serial: //p"); [ -n "$a" ] && [ "$a" = "$b" ] && echo "$t same" || echo "$t $b, lab1 has $a"; done'
    expect: |
      secondary same
      secondary same
  - name: the copies are in /var/cache/bind
    run: |
      lab run 'for z in lab.test 200.10.in-addr.arpa; do f=$(rndc zonestatus $z | sed -n "s/^files: //p"); case $f in /*) ;; *) f=/var/cache/bind/$f ;; esac; [ -s "$f" ] && dirname "$f"; done'
    expect: |
      /var/cache/bind
      /var/cache/bind
solution: |
  lab run 'printf "%s\n" "zone \"lab.test\" {" "    type secondary;" "    primaries { 10.200.1.2; };" "    file \"db.lab.test\";" "};" "zone \"200.10.in-addr.arpa\" {" "    type secondary;" "    primaries { 10.200.1.2; };" "    file \"db.10.200\";" "};" >> /etc/bind/named.conf.local; named-checkconf && rndc reconfig'
```

```task
id: sz-tsig
title: Transfers by key
goal: |
  On `lab1`, let requests signed with the TSIG key `lab-xfr`, algorithm `hmac-sha256` and secret `c1MspkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI=`, transfer `lab.test` from any address, and nothing else transfer it. Keep the key in a file of its own in `/etc/bind`, which only `root` and the group `bind` may read. Load it without restarting named. The checks transfer the zone from `lab2` too, which they boot on node 2 if it is not running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - 'A `key` statement in a file of its own, `include`d from `named.conf.local`; `install -m 640 -g bind` writes the file with the right mode at once.'
  - '`allow-transfer { key NAME; };` in the zone''s statement.'
  - '`dig -k FILE @10.200.1.2 lab.test AXFR` tries it signed; `named-checkconf` needs `sudo` once the key file is private.'
checks:
  - name: a signed request from lab2 may transfer lab.test
    node: 2
    timeout: 120
    run: |
      lab run 'for i in $(seq 30); do dig -y hmac-sha256:lab-xfr:c1MspkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI= @10.200.1.2 lab.test AXFR 2>&1 | grep -qw SOA && break; sleep 0.2; done; dig -y hmac-sha256:lab-xfr:c1MspkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI= @10.200.1.2 lab.test AXFR 2>&1 | grep -cw SOA'
    expect: "2"
  - name: a signed request from lab1 may too
    run: |
      lab run 'dig -y hmac-sha256:lab-xfr:c1MspkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI= @10.200.1.2 lab.test AXFR 2>&1 | grep -cw SOA'
    expect: "2"
  - name: an unsigned request from lab2 may not
    node: 2
    run: |
      lab run 'dig @10.200.1.2 lab.test AXFR | tail -n 1'
    expect: "; Transfer failed."
  - name: an unsigned request from lab1 may not
    run: |
      lab run 'dig @10.200.1.2 lab.test AXFR | tail -n 1'
    expect: "; Transfer failed."
  - name: the secret is in a file of its own that others cannot read
    run: |
      lab run 'n=0; for f in $(grep -rl "c1MspkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI=" /etc/bind); do n=$((n + 1)); case $f in */named.conf*) echo "in $f" ;; esac; [ "$(stat -c %G "$f")" = bind ] || echo "$f is not in the group bind"; [ $(( $(stat -c %a "$f") % 10 )) = 0 ] || echo "$f is readable by others"; done; [ $n -gt 0 ] && echo "$n private"'
    expect: "1 private"
  - name: named was not restarted
    run: |
      lab run 'journalctl -u named -b -o cat | grep -c "^starting BIND"'
    expect: "1"
solution: |
  lab run 'printf "%s\n" "key \"lab-xfr\" {" "    algorithm hmac-sha256;" "    secret \"c1MspkoV/WnNkWIN2VGcL0nQKVf5zZ781IW+mhoiwEI=\";" "};" | install -m 640 -g bind /dev/stdin /etc/bind/lab-xfr.key; sed -i "1i include \"/etc/bind/lab-xfr.key\";" /etc/bind/named.conf.local; sed -i "s|^\tfile \"/etc/bind/db.lab.test\";|&\n\tallow-transfer { key lab-xfr; };|" /etc/bind/named.conf.local; named-checkconf && rndc reconfig'
```
