---
id: dynamic-updates-and-views
title: "Dynamic updates and views"
summary: "Changes sent to named instead of written to a file: `nsupdate`, the journal that holds them, updates that depend on what is there, a dynamic zone frozen to edit by hand, and keys that may change only some names. Then views, which give lab1 and the world different answers from one server, and forwarders, which send one domain's questions to another server, with what DNSSEC makes of that."
minutes: 60
objectives:
  - Change a zone with `nsupdate`, and say where named keeps the change until it writes the zone file
  - Make an update depend on what the zone holds with `prereq`, and edit a dynamic zone by hand with `rndc freeze` and `rndc thaw`
  - Let a TSIG key update only some names and types with `update-policy`
  - Give inside and outside clients different answers and different service with `view` and `match-clients`
  - Send one domain's questions to another server with a `forward` zone, and say what `forward only` and `forward first` do when it is down
  - Say why a forwarded name under a signed parent fails validation, and exempt it with `validate-except`
sources:
  - title: "RFC 2136: Dynamic Updates in the Domain Name System (DNS UPDATE)"
    url: https://www.rfc-editor.org/rfc/rfc2136
  - title: "RFC 3007: Secure Domain Name System (DNS) Dynamic Update"
    url: https://www.rfc-editor.org/rfc/rfc3007
  - title: "BIND 9 Administrator Reference Manual: Dynamic Update"
    url: https://bind9.readthedocs.io/en/stable/chapter6.html#dynamic-update
  - title: "BIND 9 Administrator Reference Manual: The Journal File"
    url: https://bind9.readthedocs.io/en/stable/chapter6.html#the-journal-file
  - title: "BIND 9 Administrator Reference Manual: Dynamic Update Policies"
    url: https://bind9.readthedocs.io/en/stable/reference.html#dynamic-update-policies
  - title: "BIND 9 Administrator Reference Manual: nsupdate"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#nsupdate-dynamic-dns-update-utility
  - title: "BIND 9 Administrator Reference Manual: view Block Definition and Usage"
    url: https://bind9.readthedocs.io/en/stable/reference.html#view-block-definition-and-usage
  - title: "BIND 9 Administrator Reference Manual: Split DNS"
    url: https://bind9.readthedocs.io/en/stable/chapter6.html#split-dns
  - title: "BIND 9 Administrator Reference Manual: Forwarding"
    url: https://bind9.readthedocs.io/en/stable/reference.html#forwarding
  - title: "BIND 9 Administrator Reference Manual: validate-except"
    url: https://bind9.readthedocs.io/en/stable/reference.html#namedconf-statement-validate-except
resources:
  - title: "ISC Knowledgebase: Understanding views in BIND 9"
    url: https://kb.isc.org/docs/aa-00851
    kind: article
    note: "How named picks a view for each query, what each view keeps of its own, and the mistakes that make a client land in the wrong one."
  - title: "Kea Administrator Reference Manual: The DHCP-DDNS Server"
    url: https://kea.readthedocs.io/en/stable/arm/ddns.html
    kind: reference
    note: "The DHCP server that sends the updates this lesson sends by hand: one for each lease it gives out, signed with a TSIG key."
---

## Changes sent to the server

Every change to `lab.test` so far was an edit to its file and a reload. That works for the person who owns the file, on the machine that has it. A DHCP server that hands out an address wants the name to follow at once, an ACME client proving it owns a name writes a `TXT` record and takes it away a minute later, and Active Directory and Samba register every domain member's name: none of them can edit a file on the DNS server. They send the change to named instead, in a DNS message of its own, the **UPDATE** of RFC 2136, and named writes it into the zone.

**`nsupdate`** sends updates by hand. named accepts them only for a zone that allows them, and writes them to a journal beside the zone's file, so the zone has to be where named may write, `/var/lib/bind`, as the transfer journal of the last lesson was. **`update-policy local`** is the simplest way to allow them: only from this machine, signed with a key named makes at each start. On `lab1`:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dns-lab zones

$ sudo mv /etc/bind/db.lab.test /var/lib/bind/

$ sudo tee /etc/bind/named.conf.local >/dev/null <<'EOF'
> zone "lab.test" {
>     type primary;
>     file "/var/lib/bind/db.lab.test";
>     update-policy local;
> };
> zone "200.10.in-addr.arpa" {
>     type primary;
>     file "/etc/bind/db.10.200";
> };
> EOF

$ named-checkconf && sudo rndc reconfig

$ sudo rndc zonestatus lab.test | grep -E 'files|dynamic|frozen'
files: /var/lib/bind/db.lab.test
dynamic: yes
frozen: no

$ ls -l /run/named
total 8
-rw-r--r-- 1 bind bind   4 Oct 31 15:41 named.pid
-rw------- 1 bind bind 102 Oct 31 15:41 session.key
```

The zone is **dynamic** now. `session.key` is the key `update-policy local` trusts: a TSIG key named `local-ddns`, made again at every start and readable only by `bind`, and root. **`nsupdate -l`** reads it and sends to this machine, so it needs `sudo`:

```console runnable
$ nsupdate -l <<'EOF'
> update add db.lab.test. 3600 IN A 10.200.1.20
> send
> EOF
31-Oct-2026 15:41:28.258 open: //run/named/session.key: permission denied
can't read key from //run/named/session.key: permission denied

$ sudo nsupdate -l <<'EOF'
> update add db.lab.test. 3600 IN A 10.200.1.20
> send
> EOF

$ dig +short db.lab.test
10.200.1.20

$ dig +short lab.test SOA
ns1.lab.test. hostmaster.lab.test. 2026103102 3600 600 1209600 300

$ sudo journalctl -u named -b -o cat | tail -n 1
client @0xffff991c0000 ::1#43793/key local-ddns: updating zone 'lab.test/IN': adding an RR at 'db.lab.test' A 10.200.1.20
```

`nsupdate` reads commands, one a line, and **`send`** sends what came before it as one UPDATE. **`update add NAME TTL CLASS TYPE DATA`** adds a record; names are written in full, with the final dot. Silence is success: `nsupdate` prints only failures.

named raised the serial itself, from `2026103101` to `2026103102`: an update is a change to the zone like any other, and secondaries learn of it by the serial, with a NOTIFY. **`serial-update-method`** says how: `increment`, the default, adds one; `unixtime` and `date` set it to the time, or to a date and a count as people write it. The journal line names the client, `::1`, and the key it signed with, `local-ddns`.

```console runnable
$ ls -l /var/lib/bind
total 8
-rw-r--r-- 1 root bind 546 Oct 31 15:41 db.lab.test
-rw-r--r-- 1 bind bind 717 Oct 31 15:41 db.lab.test.jnl

$ grep -c '^db' /var/lib/bind/db.lab.test
0

$ sudo named-journalprint /var/lib/bind/db.lab.test.jnl
del lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300
add lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103102 3600 600 1209600 300
add db.lab.test.		3600	IN	A	10.200.1.20
```

The zone file has not changed: the update is in the **journal**, `db.lab.test.jnl`, which named writes at once. It writes the whole zone back to its file later, up to fifteen minutes later, so that a busy zone is not written out at every change. A named that stops or crashes reads the journal again at its next start, and loses nothing.

## Updates that depend on what is there

An update can carry **prerequisites**: conditions on the zone as it is, checked before any change, and the whole update is refused if one fails. **`prereq nxdomain NAME`** asks that the name not exist; `yxdomain` that it exist; `nxrrset` and `yxrrset` the same for one type at a name:

```console runnable
$ sudo nsupdate -l <<'EOF'
> prereq nxdomain db.lab.test.
> update add db.lab.test. 3600 IN A 10.200.1.21
> send
> EOF
update failed: YXDOMAIN

$ sudo nsupdate -l <<'EOF'
> prereq yxdomain db.lab.test.
> update delete db.lab.test. A 10.200.1.20
> update add db.lab.test. 3600 IN A 10.200.1.21
> send
> EOF

$ dig +short db.lab.test
10.200.1.21
```

**`YXDOMAIN`**, *the name exists*, refused the first, and nothing changed. The second moved `db` to a new address: the delete and the add in one UPDATE, applied together or not at all, so no client ever saw `db` with no address or with two. This is how a DHCP server avoids taking a name another machine holds: it adds only where the name does not exist yet, or where the name's `DHCID` record says it gave it before. **`update delete`** takes a name, a type and the data of the record to remove, or a name and a type for all of that type, or a name alone for everything at it.

## Editing a dynamic zone by hand

The zone file of a dynamic zone is not the zone: the newest changes are only in the journal. An edit to the file would start from an old version, and named, reading it at the next reload, would find a journal that no longer fits it. **`rndc freeze ZONE`** writes the journal into the file and stops updates; **`rndc thaw ZONE`** loads the file again and allows them:

```console runnable
$ sudo rndc freeze lab.test

$ cat /var/lib/bind/db.lab.test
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
			TXT	"v=spf1 mx -all"
_imaps._tcp.lab.test.	SRV	0 1 993 mail.lab.test.
db.lab.test.		A	10.200.1.21
lab1.lab.test.		A	10.200.1.2
			AAAA	2001:db8:200:1::2
lab2.lab.test.		A	10.200.2.2
mail.lab.test.		A	10.200.1.2
ns1.lab.test.		A	10.200.1.2
www.lab.test.		CNAME	lab1.lab.test.

$ sudo nsupdate -l <<'EOF'
> update delete db.lab.test. A
> send
> EOF
update failed: REFUSED
```

named wrote the file in its own form: every name in full, a blank owner for each record that has the one before it, the times explained, and every comment of the file *Authoritative zones* wrote gone. A file you keep comments in does not belong in a dynamic zone. While the zone is frozen, updates are refused. A hand edit now, and the serial raised by hand, since named raises it only for updates:

```console runnable
$ echo 'nas     IN A    10.200.1.30' | sudo tee -a /var/lib/bind/db.lab.test >/dev/null

$ sudo sed -i 's/2026103103 ; serial/2026103104 ; serial/' /var/lib/bind/db.lab.test

$ sudo rndc thaw lab.test
A zone reload and thaw was started.
Check the logs to see the result.

$ sudo journalctl -u named -b -o cat | tail -n 4
received control channel command 'thaw lab.test'
thawing zone 'lab.test/IN': success
zone lab.test/IN: journal file is out of date: removing journal file
zone lab.test/IN: loaded serial 2026103104

$ dig +short nas.lab.test
10.200.1.30

$ sudo rndc sync -clean lab.test

$ ls -l /var/lib/bind
total 4
-rw-r--r-- 1 bind bind 595 Oct 31 15:41 db.lab.test
```

The thaw loaded the edited file, and threw the journal away: its changes were already in the file, and the new serial made it out of date. The next update starts a new one. **`rndc sync -clean`** writes the journal into the file without stopping updates, and removes the journal; plain `rndc sync` keeps it. The file belongs to `bind` now: named wrote it.

## Updates signed with a key

`update-policy local` allows updates from this machine only. A DHCP server or an ACME client elsewhere signs its updates with a TSIG key of its own, as the secondary signed its transfers in the last lesson, and **`update-policy`** says what each key may change, rule by rule. The key `ddns-lab` is to change only `A`, `AAAA` and `TXT` records, and only at names under `dyn.lab.test`. `tsig-keygen` makes a key with a random secret; one machine both sends and receives here, so it needs no copying:

```console runnable
$ tsig-keygen ddns-lab | sudo install -m 640 -g bind /dev/stdin /etc/bind/ddns-lab.key

$ sudo tee /etc/bind/named.conf.local >/dev/null <<'EOF'
> include "/etc/bind/ddns-lab.key";
> zone "lab.test" {
>     type primary;
>     file "/var/lib/bind/db.lab.test";
>     update-policy {
>         grant local-ddns zonesub any;
>         grant ddns-lab subdomain dyn.lab.test. A AAAA TXT;
>     };
> };
> zone "200.10.in-addr.arpa" {
>     type primary;
>     file "/etc/bind/db.10.200";
> };
> EOF

$ sudo named-checkconf && sudo rndc reconfig
```

Each **`grant`** is *who*, *which rule*, *which names*, *which types*. `local-ddns zonesub any` is what `update-policy local` stood for: the session key, every name in the zone, every type. `ddns-lab subdomain dyn.lab.test. A AAAA TXT`: the key `ddns-lab`, the name `dyn.lab.test` and every name under it, those three types. `deny` rules work the same way, and the first rule that matches decides. **`nsupdate -k FILE`** signs with a key from its file:

```console runnable
$ sudo nsupdate -k /etc/bind/ddns-lab.key <<'EOF'
> update add printer.dyn.lab.test. 300 IN A 10.200.1.40
> send
> EOF

$ sudo nsupdate -k /etc/bind/ddns-lab.key <<'EOF'
> update add www.lab.test. 300 IN A 10.200.1.41
> send
> EOF
update failed: REFUSED

$ sudo nsupdate -k /etc/bind/ddns-lab.key <<'EOF'
> update add printer.dyn.lab.test. 300 IN MX 10 mail.lab.test.
> send
> EOF
update failed: REFUSED

$ nsupdate <<'EOF'
> update add pc.dyn.lab.test. 300 IN A 10.200.1.42
> send
> EOF
update failed: REFUSED

$ sudo journalctl -u named -b -o cat | grep 'updat' | tail -n 4
client @0xffffa25c3800 10.200.1.2#56757/key ddns-lab: updating zone 'lab.test/IN': adding an RR at 'printer.dyn.lab.test' A 10.200.1.40
client @0xffffa25c3800 10.200.1.2#38503/key ddns-lab: updating zone 'lab.test/IN': update failed: rejected by secure update (REFUSED)
client @0xffff997c1c00 10.200.1.2#33360/key ddns-lab: updating zone 'lab.test/IN': update failed: rejected by secure update (REFUSED)
client @0xffff98f65400 10.200.1.2#52994: update 'lab.test/IN' denied

$ dig +short printer.dyn.lab.test
10.200.1.40
```

`www` is outside `dyn.lab.test`, `MX` is not in the list, and an unsigned update matches no rule: three refusals, each logged with the key it came with, or none. Without `-l`, `nsupdate` sends to the server the zone's SOA names as its primary, `ns1.lab.test`, at `10.200.1.2`, which is why the journal shows that address; **`server ADDRESS`** as its first command picks another.

Other rules match on who is asking rather than on names written in the rule. **`self`** lets a key change only the name that is the key's own name, and **`tcp-self`** lets a client change only the reverse name of the address its update came from, which is how Windows machines register themselves. **`allow-update { key ddns-lab; };`** is the older and coarser form, every name and type in the zone for that key, and an address in `allow-update` in place of a key trusts a source address, which anyone on the path can claim for a UDP message.

## Two answers from one server

`lab1` answers anyone who asks, and the same way. The world, on its side of `10.53.0.254`, sees every host in `lab.test`, internal ones included, and may use `lab1` as its resolver, since the default **`allow-recursion`** is `localnets` and `localhost`, and `10.53.0.0/24` is one of `lab1`'s networks. Asked from inside the world's namespace:

```console runnable
$ sudo ip netns exec world dig +norecurse @10.53.0.254 lab2.lab.test | grep -E 'status|flags|^lab2'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 14526
;; flags: qr aa ra; QUERY: 1, ANSWER: 1, AUTHORITY: 1, ADDITIONAL: 2
; EDNS: version: 0, flags:; udp: 1232
lab2.lab.test.		3600	IN	A	10.200.2.2

$ sudo ip netns exec world dig @10.53.0.254 www.shop.test | grep -E 'status|flags|^www'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 7636
;; flags: qr rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
www.shop.test.		3600	IN	CNAME	shop.test.
```

A **view** is a server of its own inside named: its own zones, its own options, its own cache. Each query goes to the first view whose **`match-clients`** list matches its source address, or its key. The usual pair is **split DNS**: an *inside* view with every name and a resolver for the inside clients, and an *outside* view for everyone else, with only the names the world should see, at the addresses it can reach, and no recursion.

The outside version of `lab.test` names `www` and `mail` at `10.53.0.254`, `lab1`'s address on the world's side, and `ns1` at the address `test.`'s delegation gives it:

```console runnable
$ sudo tee /etc/bind/db.lab.test.outside >/dev/null <<'EOF'
> $TTL 3600
> @       IN SOA  ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300
>         IN NS   ns1.lab.test.
>         IN MX   10 mail.lab.test.
> ns1     IN A    10.200.1.2
> mail    IN A    10.53.0.254
> www     IN A    10.53.0.254
> EOF

$ named-checkzone lab.test /etc/bind/db.lab.test.outside
zone lab.test/IN: loaded serial 2026103101
OK

$ sudo tee /etc/bind/named.conf.local >/dev/null <<'EOF'
> include "/etc/bind/ddns-lab.key";
> acl inside { localhost; 10.200.0.0/16; };
> view "inside" {
>     match-clients { inside; };
>     zone "lab.test" {
>         type primary;
>         file "/var/lib/bind/db.lab.test";
>         update-policy {
>             grant local-ddns zonesub any;
>             grant ddns-lab subdomain dyn.lab.test. A AAAA TXT;
>         };
>     };
>     zone "200.10.in-addr.arpa" {
>         type primary;
>         file "/etc/bind/db.10.200";
>     };
> };
> view "outside" {
>     match-clients { any; };
>     recursion no;
>     zone "lab.test" {
>         type primary;
>         file "/etc/bind/db.lab.test.outside";
>     };
> };
> EOF

$ sudo named-checkconf
/etc/bind/named.conf.root-hints:2: when using 'view' statements, all zones must be in views
```

An **`acl`** names an address match list once, for use anywhere one is taken. **`localhost`** in it is every address of this machine, `10.53.0.254` too, so `lab1` asking itself on any of its addresses lands in `inside`; `localnets` would have let the world in, since `10.53.0.0/24` is one of its networks.

Once there is one view, every zone must be in one, and `named.conf` still reads `named.conf.root-hints`, with the lab's root as a `hint` zone, outside them all. On a stock Ubuntu the same error names `named.conf.default-zones`, which holds the internet's root hints and the zones for `localhost` and its reverse. The include moves into the view that resolves:

```console runnable
$ sudo sed -i '/root-hints/d' /etc/bind/named.conf

$ sudo sed -i '/^    match-clients { inside; };/a\    include "/etc/bind/named.conf.root-hints";' /etc/bind/named.conf.local

$ sudo named-checkconf && sudo rndc reconfig

$ sudo journalctl -u named -b -o cat | grep -E 'IN/(inside|outside): loaded'
zone 200.10.in-addr.arpa/IN/inside: loaded serial 2026103101
zone lab.test/IN/inside: loaded serial 2026103105
zone lab.test/IN/outside: loaded serial 2026103101
```

Each zone now has its view after its class in the journal, and the outside `lab.test` and the inside one are two zones with one name. Asked from `lab1` and from the world:

```console runnable
$ dig +short www.lab.test
lab1.lab.test.
10.200.1.2

$ sudo ip netns exec world dig +short @10.53.0.254 www.lab.test
10.53.0.254

$ sudo ip netns exec world dig +norecurse @10.53.0.254 lab2.lab.test | grep -E 'status|flags'
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 25300
;; flags: qr aa; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232

$ sudo ip netns exec world dig @10.53.0.254 www.shop.test | grep -E 'status|flags|WARN'
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, id: 36963
;; flags: qr rd; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
;; WARNING: recursion requested but not available
; EDNS: version: 0, flags:; udp: 1232

$ dig +short www.shop.test
shop.test.
10.53.0.80
```

`www` is `lab1` inside and `10.53.0.254` outside; `lab2` does not exist for the world, with `aa`, and the world's request for recursion is `REFUSED`, with no `ra`. `lab1` still resolves for itself.

A zone in two views is two zones, and `rndc` asks which, with the class and the view after the zone's name. Updates go to the view their sender matches:

```console runnable
$ sudo rndc zonestatus lab.test
rndc: 'zonestatus' failed: multiple
zone 'lab.test' was found in multiple views

$ sudo rndc zonestatus lab.test IN outside | head -n 3
name: lab.test
type: primary
files: /etc/bind/db.lab.test.outside

$ sudo nsupdate -l <<'EOF'
> update add backup.lab.test. 3600 IN A 10.200.1.31
> send
> EOF

$ dig +short backup.lab.test
10.200.1.31

$ sudo ip netns exec world dig +short @10.53.0.254 backup.lab.test
```

`nsupdate -l` sends from `::1`, which `localhost` matches, so `backup` is in the inside zone and not the outside one. Two views cannot both write one file, so a dynamic zone in two views needs two files, and two sets of updates; named refuses a configuration that tries, with `writeable file ... already in use`.

Order matters: a query goes to the *first* view that matches, so a view with `match-clients { any; }` goes last. Besides the client's address and key, **`match-destinations`** matches the address the query was sent to: the world's own named, which `dns-lab` wrote, gives each of its three addresses a view of its own that way:

```console runnable
$ grep '^view' /etc/world/named.conf
view root { match-destinations { 10.53.0.1; }; zone "." { type primary; file "/etc/world/db.root.signed"; }; };
view test { match-destinations { 10.53.0.2; }; zone "test" { type primary; file "/etc/world/db.test.signed"; }; };
view shop { match-destinations { 10.53.0.3; }; zone "shop.test" { type primary; file "/etc/world/db.shop"; }; };
```

A secondary of a zone in views transfers each view's version with a key of its own, and each view's `match-clients` names the key, since every transfer would come from the secondary's one address. Every view also has a cache of its own, so a resolver with three views keeps three caches.

## Forwarders

The office's machines are in `corp.test`, on a small server the office runs, which `test.` does not delegate to: a dnsmasq answering for them on `127.0.0.1` port `5300`, standing in here for a machine of its own. `systemd-run` starts it as a unit, `corp-dns`, that goes away when it stops:

```console runnable
$ sudo systemd-run --unit=corp-dns dnsmasq --keep-in-foreground --conf-file=/dev/null --port=5300 --listen-address=127.0.0.1 --bind-interfaces --no-resolv --no-hosts --local=/corp.test/ --host-record=git.corp.test,10.200.1.50 --host-record=wiki.corp.test,10.200.1.51
Running as unit: corp-dns.service; invocation ID: e79749fb75064bf2aefd376c0c8d0f6e

$ dig +short -p 5300 @127.0.0.1 git.corp.test
10.200.1.50

$ dig git.corp.test | grep -E 'status|flags'
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 27942
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
```

named walked from the root, and `test.`'s server said there is no `corp.test`, signed, with `ad`. A **`forward` zone** sends every question for a domain to the servers in its **`forwarders`**, with recursion asked for, and takes their answer instead of walking; `port` after an address picks another port. It goes in the inside view, after the root hints:

```console runnable
$ sudo sed -i '/^    include "\/etc\/bind\/named.conf.root-hints";/a\    zone "corp.test" { type forward; forward only; forwarders { 127.0.0.1 port 5300; }; };' /etc/bind/named.conf.local

$ sudo named-checkconf && sudo rndc reconfig

$ dig git.corp.test | grep -E 'status|flags'
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 42759
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
```

Still `NXDOMAIN`: the answer from before the change is in the cache, for as long as `test.`'s SOA allows a *no*, and a new zone in the configuration does not clear it. **`rndc flushtree NAME`** drops every cached answer at and under a name:

```console runnable
$ sudo rndc flushtree corp.test

$ dig git.corp.test | grep -E 'status|flags|^git'
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 49520
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232

$ sudo journalctl -u named -b -o cat | tail -n 2
deadlock found resolving 'git.corp.test/DS/IN': 127.0.0.1#5300
broken trust chain resolving 'git.corp.test/A/IN': 127.0.0.1#5300

$ dig +cd git.corp.test | grep -E 'status|flags|^git'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 42469
;; flags: qr rd ra cd; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
git.corp.test.		0	IN	A	10.200.1.50
```

`SERVFAIL`, and the journal says why: **`broken trust chain`**. named validates every answer, forwarded ones too. `test.` is signed, and its signed answer is that `corp.test` does not exist, so an answer for a name under it can be neither proved nor shown to be unsigned on purpose: it is bogus. **`dig +cd`**, *checking disabled*, asks named to skip validation, and the answer is there, which shows it is validation that fails and not the forwarder. Its TTL is `0`, dnsmasq's default for its own names, so named keeps it for no time.

**`validate-except`** lists names named does not validate under. In the inside view:

```console runnable
$ sudo sed -i '/^    match-clients { inside; };/a\    validate-except { "corp.test"; };' /etc/bind/named.conf.local

$ sudo named-checkconf && sudo rndc reconfig

$ dig git.corp.test | grep -E 'status|flags|^git'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 2957
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
git.corp.test.		0	IN	A	10.200.1.50

$ sudo rndc nta -d
corp.test/inside: permanent

$ sudo sed -n '/^view "inside"/,/^};/p' /etc/bind/named.conf.local
view "inside" {
    match-clients { inside; };
    validate-except { "corp.test"; };
    include "/etc/bind/named.conf.root-hints";
    zone "corp.test" { type forward; forward only; forwarders { 127.0.0.1 port 5300; }; };
    zone "lab.test" {
        type primary;
        file "/var/lib/bind/db.lab.test";
        update-policy {
            grant local-ddns zonesub any;
            grant ddns-lab subdomain dyn.lab.test. A AAAA TXT;
        };
    };
    zone "200.10.in-addr.arpa" {
        type primary;
        file "/etc/bind/db.10.200";
    };
};
```

Answered, without `ad`: unvalidated. **`rndc nta -d`** lists *negative trust anchors*, the names under which validation is off; `validate-except` makes permanent ones, and `rndc nta NAME` adds one for an hour, for a domain whose signatures broke. The cleaner fix is a domain that is yours to delegate: `corp.example.com` with an `NS` record in its parent and no `DS` is provably unsigned, and validates as insecure with no exception. A home network's names belong under `home.arpa`, RFC 8375, which the real root delegates unsigned for that reason.

With **`forward only`**, named never walks for the domain: when the forwarders do not answer, the answer is `SERVFAIL`. **`forward first`** tries the forwarders and walks when they fail, here to `test.`'s `NXDOMAIN`:

```console runnable
$ sudo systemctl stop corp-dns

$ sudo rndc flushtree corp.test

$ dig git.corp.test | grep -E 'status|flags'
;; ->>HEADER<<- opcode: QUERY, status: SERVFAIL, id: 39536
;; flags: qr rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232

$ sudo journalctl -u named -b -o cat | tail -n 1
connection refused resolving 'git.corp.test/A/IN': 127.0.0.1#5300
```

`forward only` suits a name that exists only on the forwarders, as `corp.test` does: walking can only find that it does not. `forward first` suits a resolver that would rather use an upstream cache, and can do without it.

`forwarders` and `forward` in `options`, or in a view, send *every* question there, a resolver that never walks itself:

```text
options {
    forwarders { 192.0.2.53; 192.0.2.54; };
    forward only;
};
```

The upstream, a company's central resolvers or a provider's, does the walking and the caching for all its clients, and this server keeps a cache of its own in front of it. It still validates what it gets back, and it fails when they do. A zone with **`forwarders { };`**, empty, is the exception: named walks for that domain itself.

```console runnable
$ exit
logout
```

```mistakes
- **A dynamic zone in `/etc/bind`.** named cannot create the journal there: the update fails with `SERVFAIL`, and the journal says `create: permission denied`. Dynamic zones go in `/var/lib/bind`.
- **Editing a dynamic zone's file while named runs it.** The newest changes are only in the journal, and the edit starts from an old version. `rndc freeze`, edit, raise the serial, `rndc thaw`.
- **Expecting an update in the zone file at once.** It is in the `.jnl` journal, and in the file up to fifteen minutes later; `rndc sync` writes it now.
- **`allow-update` with an address.** A UDP message's source address is easy to forge; sign updates with a key, and give each key only the names it needs with `update-policy`.
- **A zone outside every view once there are views.** named will not load the configuration: `when using 'view' statements, all zones must be in views`. Ubuntu's `named.conf.default-zones` include goes into the views that resolve.
- **A catch-all view first.** Queries go to the first view whose `match-clients` matches, so `any` goes last.
- **`localnets` for the inside.** It is every network the machine has an address on, the outside ones too.
- **A new `forward` zone and a cached `NXDOMAIN`.** The answer from before stays until it expires; `rndc flushtree` the domain.
- **Forwarding a name its signed parent says does not exist.** Every answer is bogus and the client gets `SERVFAIL`; `dig +cd` shows the answer is there. Delegate it, use a name under `home.arpa`, or add `validate-except`.
```

```quiz
id: dv-journal
question: "`nsupdate` has just added a record to a dynamic zone, and `dig` finds it. Where is it on disk?"
options:
  - text: "In the zone's journal, the file with `.jnl` added; named writes it into the zone file later"
    correct: true
  - "In the zone file, which named rewrites at each update"
  - "Nowhere: it is in memory until `rndc sync`"
  - "In `/run/named/session.key`"
explain: "named writes each update to the journal at once, so a restart replays it, and dumps the whole zone to its file up to fifteen minutes later. `rndc sync` does it now, and `rndc freeze` does it before a hand edit."
```

```quiz
id: dv-prereq
question: "`db.lab.test` exists. An update holds `prereq nxdomain db.lab.test.`, then `update add db.lab.test. 3600 IN A 10.200.1.21`, then `update add web.lab.test. 3600 IN A 10.200.1.22`. What changes?"
options:
  - text: "Nothing: the update is refused with `YXDOMAIN`"
    correct: true
  - "`web` is added, and `db` is left as it was"
  - "Both records are added"
  - "`db` gets a second address"
explain: "Prerequisites are checked before any change, and an update is applied whole or not at all. One failed prerequisite refuses all of it."
```

```quiz
id: dv-policy
question: "A zone has `update-policy { grant ddns-lab subdomain dyn.lab.test. A AAAA TXT; };`. Which update, signed with `ddns-lab`, is allowed?"
options:
  - text: "A `TXT` record at `_acme-challenge.dyn.lab.test`"
    correct: true
  - "An `A` record at `dyn2.lab.test`"
  - "A `CNAME` at `pc.dyn.lab.test`"
  - "An `A` record at `www.lab.test`"
explain: "`subdomain dyn.lab.test.` covers that name and every name under it, and the list allows only `A`, `AAAA` and `TXT`. `dyn2.lab.test` is not under `dyn.lab.test`; a name only looks like it."
```

```quiz
id: dv-view-order
question: "named has `view \"outside\" { match-clients { any; }; ... };` first and `view \"inside\" { match-clients { 10.200.0.0/16; }; ... };` second. Which view answers a query from `10.200.1.5`?"
options:
  - text: "outside"
    correct: true
  - "inside, since its list is more specific"
  - "Both, and the client gets two answers"
  - "Neither: named refuses the configuration"
explain: "A query goes to the first view, in the order of the configuration, whose `match-clients` and `match-destinations` match it. `any` matches everything, so nothing reaches `inside`. The catch-all goes last."
```

```quiz
id: dv-forward-first
question: "A zone has `type forward; forward first; forwarders { 10.0.0.53; };` and `10.0.0.53` is down. What happens to a query for a name in it?"
options:
  - text: "named walks from the root for it, as if there were no forward zone"
    correct: true
  - "`SERVFAIL`"
  - "`REFUSED`"
  - "named waits until the forwarder comes back"
explain: "`forward first` tries the forwarders and falls back to resolving itself. `forward only` would answer `SERVFAIL`."
```

```quiz
id: dv-validate
question: "A resolver forwards `corp.test` to an internal server. `dig git.corp.test` gets `SERVFAIL`, and `dig +cd git.corp.test` gets the address. What is wrong?"
options:
  - text: "Validation: `test.` is signed and says `corp.test` does not exist, so the answer is bogus"
    correct: true
  - "The internal server is down"
  - "The forward zone is missing `forward only`"
  - "The answer's TTL is 0"
explain: "`+cd` turns validation off for the query, and the answer comes back, so the forwarder works. The fix is a delegation from the parent, a name under `home.arpa`, or `validate-except`."
```

```task
id: dv-ddns
title: Updates from a DHCP server
goal: |
  A DHCP server is to register its clients in `lab.test` with the TSIG key `dhcp-lab`, algorithm `hmac-sha256`, secret `pZ3mTq7Lw9VbXc2KfR8sNd4HyJ6gA1eU0oIiE5tYrWk=`. On `lab1`, let updates signed with that key add and delete `A`, `AAAA` and `TXT` records at `hosts.lab.test` and the names under it, and nothing else; refuse unsigned updates. Keep the key in a file of its own in `/etc/bind` that only `root` and the group `bind` may read. Then add `pc1.hosts.lab.test`, `A` `10.200.1.101`, with `nsupdate`. Do not restart named.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - 'The zone has to be where named may write, `/var/lib/bind`, for its journal.'
  - '`update-policy { grant KEY subdomain NAME. TYPES; };` in the zone''s statement, and the key in a file `include`d from `named.conf.local`.'
  - '`nsupdate -k FILE` signs with the key in FILE; `rndc reconfig` loads a zone whose statement changed.'
checks:
  - name: pc1.hosts.lab.test is 10.200.1.101
    run: |
      lab run 'dig +short @10.200.1.2 pc1.hosts.lab.test'
    expect: "10.200.1.101"
  - name: the key may add and delete an A record under hosts.lab.test
    run: |
      lab run 'printf "%s\n" "update add check.hosts.lab.test. 60 IN A 10.200.1.199" send | nsupdate -y hmac-sha256:dhcp-lab:pZ3mTq7Lw9VbXc2KfR8sNd4HyJ6gA1eU0oIiE5tYrWk= && a=$(dig +short @10.200.1.2 check.hosts.lab.test) && printf "%s\n" "update delete check.hosts.lab.test. A" send | nsupdate -y hmac-sha256:dhcp-lab:pZ3mTq7Lw9VbXc2KfR8sNd4HyJ6gA1eU0oIiE5tYrWk= && [ -z "$(dig +short @10.200.1.2 check.hosts.lab.test)" ] && echo "added $a, then deleted"'
    expect: "added 10.200.1.199, then deleted"
  - name: the key may not change a name outside hosts.lab.test
    run: |
      lab run 'printf "%s\n" "update add check.lab.test. 60 IN A 10.200.1.199" send | nsupdate -y hmac-sha256:dhcp-lab:pZ3mTq7Lw9VbXc2KfR8sNd4HyJ6gA1eU0oIiE5tYrWk= 2>&1'
    expect: "update failed: REFUSED"
  - name: the key may not add an MX record under hosts.lab.test
    run: |
      lab run 'printf "%s\n" "update add check.hosts.lab.test. 60 IN MX 10 mail.lab.test." send | nsupdate -y hmac-sha256:dhcp-lab:pZ3mTq7Lw9VbXc2KfR8sNd4HyJ6gA1eU0oIiE5tYrWk= 2>&1'
    expect: "update failed: REFUSED"
  - name: an unsigned update is refused
    run: |
      lab run 'printf "%s\n" "server 10.200.1.2" "update add check.hosts.lab.test. 60 IN A 10.200.1.199" send | nsupdate 2>&1'
    expect: "update failed: REFUSED"
  - name: the secret is in a file of its own that others cannot read
    run: |
      lab run 'n=0; for f in $(grep -rl "pZ3mTq7Lw9VbXc2KfR8sNd4HyJ6gA1eU0oIiE5tYrWk=" /etc/bind); do n=$((n + 1)); case $f in */named.conf*) echo "in $f" ;; esac; [ "$(stat -c %G "$f")" = bind ] || echo "$f is not in the group bind"; [ $(( $(stat -c %a "$f") % 10 )) = 0 ] || echo "$f is readable by others"; done; [ $n -gt 0 ] && echo "$n private"'
    expect: "1 private"
  - name: named was not restarted
    run: |
      lab run 'journalctl -u named -b -o cat | grep -c "^starting BIND"'
    expect: "1"
solution: |
  lab run 'mv /etc/bind/db.lab.test /var/lib/bind/; printf "%s\n" "key \"dhcp-lab\" {" "    algorithm hmac-sha256;" "    secret \"pZ3mTq7Lw9VbXc2KfR8sNd4HyJ6gA1eU0oIiE5tYrWk=\";" "};" | install -m 640 -g bind /dev/stdin /etc/bind/dhcp-lab.key; sed -i "1i include \"/etc/bind/dhcp-lab.key\";" /etc/bind/named.conf.local; sed -i "s|\"/etc/bind/db.lab.test\";|\"/var/lib/bind/db.lab.test\";\n\tupdate-policy { grant dhcp-lab subdomain hosts.lab.test. A AAAA TXT; };|" /etc/bind/named.conf.local; named-checkconf && rndc reconfig && sleep 1 && printf "%s\n" "update add pc1.hosts.lab.test. 3600 IN A 10.200.1.101" send | nsupdate -k /etc/bind/dhcp-lab.key'
```

```task
id: dv-views
title: Inside and outside
goal: |
  Split `lab1`'s named in two. Clients in `10.200.0.0/16`, and `lab1` itself, keep everything they have now: both zones as they are, and recursion. Every other client, the world among them, gets an outside `lab.test` with only its SOA, an `NS` record for `ns1.lab.test`, `ns1` at `10.200.1.2`, and `www` as an `A` record for `10.53.0.254`, and no recursion.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - 'Two `view` statements, inside first, each with `match-clients`; `localhost` matches all of `lab1`''s own addresses.'
  - 'Once there are views every zone must be in one, the lab''s root hints in `named.conf.root-hints` too.'
  - 'From the world: `sudo ip netns exec world dig @10.53.0.254 NAME`.'
checks:
  - name: the world gets www at 10.53.0.254
    run: |
      lab run 'ip netns exec world dig +short @10.53.0.254 www.lab.test'
    expect: "10.53.0.254"
  - name: the world gets no lab2
    run: |
      lab run 'ip netns exec world dig +norecurse @10.53.0.254 lab2.lab.test | grep -o "status: [A-Z]*"'
    expect: "status: NXDOMAIN"
  - name: the world gets ns1 at 10.200.1.2
    run: |
      lab run 'ip netns exec world dig +short @10.53.0.254 ns1.lab.test'
    expect: "10.200.1.2"
  - name: the world may not use lab1 as its resolver
    run: |
      lab run 'ip netns exec world dig @10.53.0.254 www.shop.test | grep -o "status: [A-Z]*"'
    expect: "status: REFUSED"
  - name: lab1 still gets www as lab1
    run: |
      lab run 'dig +short @10.200.1.2 www.lab.test'
    expect: |
      lab1.lab.test.
      10.200.1.2
  - name: lab1 still gets lab2 and its reverse name
    run: |
      lab run 'dig +short @127.0.0.1 lab2.lab.test; dig +short @10.200.1.2 -x 10.200.2.2'
    expect: |
      10.200.2.2
      lab2.lab.test.
  - name: lab1 still resolves other names
    run: |
      lab run 'dig +short @127.0.0.1 www.shop.test | tail -n 1'
    expect: "10.53.0.80"
solution: |
  lab run 'printf "%s\n" "\$TTL 3600" "@ IN SOA ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300" "  IN NS ns1.lab.test." "ns1 IN A 10.200.1.2" "www IN A 10.53.0.254" > /etc/bind/db.lab.test.outside; sed -i "/root-hints/d" /etc/bind/named.conf; printf "%s\n" "view \"inside\" {" "    match-clients { localhost; 10.200.0.0/16; };" "    include \"/etc/bind/named.conf.root-hints\";" "    zone \"lab.test\" { type primary; file \"/etc/bind/db.lab.test\"; };" "    zone \"200.10.in-addr.arpa\" { type primary; file \"/etc/bind/db.10.200\"; };" "};" "view \"outside\" {" "    match-clients { any; };" "    recursion no;" "    zone \"lab.test\" { type primary; file \"/etc/bind/db.lab.test.outside\"; };" "};" > /etc/bind/named.conf.local; named-checkconf && rndc reconfig'
```

```task
id: dv-forward
title: The office's names
goal: |
  The office's names are under `corp.test`, on a dnsmasq the setup started on `lab1` at `127.0.0.1` port `5300`, as the unit `corp-dns`; `test.` does not delegate `corp.test`. Make `lab1`'s named send every question under `corp.test` to it, and only to it, so that `dig git.corp.test` on `lab1` gets `10.200.1.50`. Validation must stay on for every other name.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
  lab run 'systemd-run -q --unit=corp-dns dnsmasq --keep-in-foreground --conf-file=/dev/null --port=5300 --listen-address=127.0.0.1 --bind-interfaces --no-resolv --no-hosts --log-queries --log-facility=- --local=/corp.test/ --host-record=git.corp.test,10.200.1.50 --host-record=wiki.corp.test,10.200.1.51'
hints:
  - 'A `zone` of `type forward`, with `forward only` and `forwarders { ADDRESS port PORT; };`.'
  - 'A `SERVFAIL` that `dig +cd` turns into an answer is validation: `test.` is signed and says `corp.test` does not exist. `validate-except` names a domain not to validate under.'
  - 'A cached `NXDOMAIN` from before outlives the change: `rndc flushtree corp.test`.'
checks:
  - name: git.corp.test is 10.200.1.50
    run: |
      lab run 'dig +short @127.0.0.1 git.corp.test'
    expect: "10.200.1.50"
  - name: wiki.corp.test is 10.200.1.51
    run: |
      lab run 'dig +short @127.0.0.1 wiki.corp.test'
    expect: "10.200.1.51"
  - name: named asked the office's server
    run: |
      lab run 'rndc flushtree corp.test; dig +short @127.0.0.1 wiki.corp.test >/dev/null; journalctl -u corp-dns -o cat | grep -c "query\[A\] wiki.corp.test from 127.0.0.1" | sed "s/^[1-9][0-9]*$/asked/"'
    expect: "asked"
  - name: other names are still validated
    run: |
      lab run 'dig @127.0.0.1 test. SOA | grep -c "flags: qr rd ra ad"'
    expect: "1"
solution: |
  lab run 'printf "%s\n" "zone \"corp.test\" { type forward; forward only; forwarders { 127.0.0.1 port 5300; }; };" >> /etc/bind/named.conf.local; sed -i "s|^};|    validate-except { \"corp.test\"; };\n};|" /etc/bind/named.conf.options; named-checkconf && rndc reconfig && rndc flushtree corp.test'
```
