---
id: a-caching-resolver
title: "A caching resolver"
summary: "Run the recursive resolver yourself: BIND's files on Ubuntu and every default it starts from, `named-checkconf` before each change, who may ask with `allow-recursion` and the ACLs, a running named controlled with `rndc`, and the other resolvers, Unbound and dnsmasq started beside it, PowerDNS, djbdns and Knot Resolver placed."
minutes: 55
objectives:
  - Read BIND's configuration on Ubuntu, from `named.conf` and its includes, and list its built-in defaults with `named -C`
  - Check a configuration with `named-checkconf` before named loads it, and read its errors
  - Say who may use a resolver with `allow-query`, `allow-recursion` and `allow-query-cache`, the built-in ACLs and an `acl` of your own, and why a resolver open to everyone is a danger
  - Control a running named with `rndc`, and tell `reconfig`, `reload` and a restart apart
  - Run Unbound and dnsmasq beside named, and say where Unbound, dnsmasq, PowerDNS, djbdns and Knot Resolver fit
sources:
  - title: "BIND 9 Administrator Reference Manual: Configuration Reference"
    url: https://bind9.readthedocs.io/en/stable/reference.html
  - title: "BIND 9 Administrator Reference Manual: named-checkconf"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#named-checkconf-named-configuration-file-syntax-checking-tool
  - title: "BIND 9 Administrator Reference Manual: rndc"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#rndc-name-server-control-utility
  - title: "unbound.conf(5)"
    url: https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html
  - title: "unbound-control(8)"
    url: https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html
  - title: "dnsmasq(8)"
    url: https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html
  - title: "RFC 6761: Special-Use Domain Names"
    url: https://www.rfc-editor.org/rfc/rfc6761
resources:
  - title: "CISA: DNS Amplification Attacks"
    url: https://www.cisa.gov/news-events/alerts/2013/03/29/dns-amplification-attacks
    kind: article
    note: "Why a resolver that answers anyone is used against third parties, and how to close one, BIND's and Unbound's settings included."
  - title: "Unbound documentation"
    url: https://unbound.docs.nlnetlabs.nl/en/latest/
    kind: docs
    note: "NLnet Labs' manual: getting started, the configuration, and running Unbound as a home or ISP resolver."
  - title: "PowerDNS Recursor documentation"
    url: https://doc.powerdns.com/recursor/
    kind: docs
    note: "The recursor that many ISPs run, with its Lua scripts for answers of their own."
  - title: "djbdns"
    url: https://cr.yp.to/djbdns.html
    kind: reference
    note: "Daniel J. Bernstein's DNS programs, `dnscache` and `tinydns`, each one job, from 1999."
  - title: "DNS and BIND, 5th edition (Cricket Liu and Paul Albitz)"
    url: https://www.oreilly.com/library/view/dns-and-bind/0596100574/
    kind: book
    note: "The long book on running BIND, resolvers and zones both; older than the defaults here, and still the deepest explanation of each option."
---

## A resolver of your own

Every lookup in this module so far went to the lab machine's **named**, the BIND 9 server, which walked down from the root, kept what it found, and answered from its cache. That is a **caching recursive resolver**: it answers for nobody's zone, and finds any name for the clients it serves. An internet provider runs one for its customers, a company for its offices, a home router for the house, and `1.1.1.1`, `8.8.8.8` and `9.9.9.9` are resolvers open to the whole internet. One of your own keeps the answers near the machines that ask, decides which root and which keys to trust, and can answer names of its own.

Two nameds run in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dns-lab world

$ ps -o user=,args= -C named
bind     /usr/sbin/named -f -u bind -c /etc/world/named.conf
bind     /usr/sbin/named -f -u bind

$ systemctl cat named | grep -E '^(Environment|Exec)'
EnvironmentFile=-/etc/default/named
ExecStart=/usr/sbin/named -f $OPTIONS
ExecReload=/usr/sbin/rndc reload
ExecStop=/usr/sbin/rndc stop

$ grep '^[A-Z]' /etc/default/named
RESOLVCONF=no
OPTIONS="-u bind"
```

The first is the world's, `dns-lab`'s internet in its network namespace, with a configuration of its own in `/etc/world`. The second is the machine's resolver, the unit **`named`** from the package `bind9`. **`-f`** keeps it in the foreground, for systemd; **`-u bind`**, from `/etc/default/named`, makes it give up root for the user `bind` once it has opened port 53. With no `-c`, it reads **`/etc/bind/named.conf`**. `RESOLVCONF=no`: the package does not hand the machine's `resolv.conf` to named.

## Its files

```console runnable
$ ls -l /etc/bind
total 20
-rw-r--r-- 1 root bind 455 Jul 10 20:52 named.conf
-rw-r--r-- 1 root bind  42 Jul 10 20:52 named.conf.local
-rw-r--r-- 1 root bind  43 Jul 10 20:52 named.conf.options
-rw-r--r-- 1 root bind 258 Oct 31 11:16 named.conf.root-hints
-rw-r----- 1 bind bind 100 Oct 31 09:53 rndc.key

$ grep -v '^//' /etc/bind/named.conf

include "/etc/bind/named.conf.options";
include "/etc/bind/named.conf.local";
include "/etc/bind/named.conf.root-hints";

$ cat /etc/bind/named.conf.options
options {
	directory "/var/cache/bind";
};

$ cat /etc/bind/named.conf.root-hints
// the lab's root server, in place of the internet's, and its key
zone "." {
	type hint;
	file "/etc/world/root.hints";
};
trust-anchors {
	. initial-key 257 3 13 "lInoTSiF3cjPqLR4u8zSbpa6i3/LNsldpg1IeCiv5OWNv/0eGWadzHaHapd0ZGaO53bw72S23M7mmjRxXfwYaw==";
};
```

`named.conf` holds nothing but three **`include`** lines, which read the other files in its place; Debian and Ubuntu split it so that a package update can change one file and leave yours alone.

Red Hat's family, Fedora, RHEL, Rocky and Alma, ships the same named in a package called `bind`, runs it as the user `named` rather than `bind`, and keeps it elsewhere. Its configuration is one file, **`/etc/named.conf`**, with the `options` block and the zones in it, and its `directory` is **`/var/named/`**, which holds the zone files too, the root hints among them as `named.ca`. The grammar, the statements and `rndc` are the same everywhere; only the paths move.

| File | What goes in it |
| --- | --- |
| `named.conf.options` | the **`options { };`** block: how the server behaves. The package's has one line, **`directory`**, where named keeps its files and resolves relative names: the cache dump, the statistics, the keys it learns |
| `named.conf.local` | the zones this server answers for, empty for a resolver; *Authoritative zones* fills it |
| `named.conf.root-hints` | where the walk starts. The package's own file is a **`zone "." { type hint; file "/usr/share/dns/root.hints"; };`**: the internet's root servers, from the package `dns-root-data`. `dns-lab` wrote this one, with the lab's root and the **`trust-anchors`** key the lab's root signs with |
| `rndc.key` | the secret `rndc` signs its commands with, readable by `bind` alone |

The grammar is one for all of them: a statement, a name or a value, a block in `{ }`, and a **`;`** after every statement, in the blocks too, the closing `};` included. Comments start with `//` or `#`, or sit between `/*` and `*/`.

## Every default, in one list

Nearly everything named does comes from a default, and the options file sets only what differs. **`named -C`** prints the defaults it was built with:

```console runnable
$ named -C | head -n 6
# Built-in default values. This is NOT the run-time configuration!
options {
	answer-cookie true;
	automatic-interface-scan yes;
#	blackhole {none;};
	cookie-algorithm siphash24;

$ named -C | sed '/^view/,$d' | grep -E '^\s+(recursion|allow-query|allow-recursion|allow-query-cache|listen-on|listen-on-v6|dnssec-validation|max-cache-size|prefetch|qname-minimization|edns-udp-size|minimal-responses|servfail-ttl) ' | sed 's/^\s*//'
edns-udp-size 1232;
listen-on {any;};
listen-on-v6 {any;};
prefetch 2 9;
allow-query-cache { localnets; localhost; };
allow-recursion { localnets; localhost; };
dnssec-validation auto;
max-cache-size default;
minimal-responses no-auth-recursive;
qname-minimization relaxed;
recursion true;
servfail-ttl 1;
allow-query {any;};
```

Its first line says what it is: the built-in values, *not* the configuration named runs with. The ones that make it a resolver:

| Option | Default | What it does |
| --- | --- | --- |
| `recursion` | `true` | walk for names that are not in this server's zones; `no` makes it authoritative only |
| `allow-query` | `{any;}` | who may ask at all |
| `allow-recursion` | `{ localnets; localhost; }` | who gets a walk |
| `allow-query-cache` | `{ localnets; localhost; }` | who gets answers from the cache |
| `listen-on`, `listen-on-v6` | `{any;}` | the addresses to take questions on: every one the machine has, port 53 |
| `dnssec-validation` | `auto` | check signatures from the root down, with the built-in key or the one in `trust-anchors` |
| `max-cache-size` | `default` | the cache's limit: 90% of the machine's memory |
| `prefetch` | `2 9` | when a name is asked for with less than 2 seconds of its TTL left, look it up again before it runs out, for records whose TTL was at least 9 seconds |
| `qname-minimization` | `relaxed` | tell each server no more of the name than it needs, as *How DNS works* captured |
| `edns-udp-size` | `1232` | the largest UDP reply to ask for; bigger ones come over TCP |
| `minimal-responses` | `no-auth-recursive` | to a question that asks for recursion, leave the authority section out unless the answer needs it |
| `servfail-ttl` | `1` | keep a failed lookup's `SERVFAIL` for a second, so a broken zone is not walked for every question |

`max-cache-ttl` and `max-ncache-ttl`, the caps on how long answers are kept, were in *How DNS works*. The defaults after the `options` block, `view "_bind" chaos`, are for the `CHAOS` class names `version.bind` and `hostname.bind`, which *DNSSEC and hardening* asks.

## Checking before loading

**`named-checkconf`** reads the configuration as named would and says what is wrong with it, and with no file named, it reads `/etc/bind/named.conf` and everything it includes:

```console runnable
$ named-checkconf; echo "exit $?"
exit 0

$ named-checkconf -p
options {
	directory "/var/cache/bind";
};
trust-anchors {
	"." initial-key 257 3 13 "lInoTSiF3cjPqLR4u8zSbpa6i3/LNsldpg1IeCiv5OWNv/0eGWadzHaHapd0ZGaO53bw72S23M7mmjRxXfwYaw==";
};
zone "." {
	type hint;
	file "/etc/world/root.hints";
};
```

A good file prints nothing and exits `0`. **`-p`** prints what it read, the includes in place and the comments gone, in a form named prints back the same way. Three files that are not good:

```console runnable
$ printf '%s\n' 'options {' '  directory "/var/cache/bind";' '  allow-recursion { localhost; localnets }' '};' > bad.conf

$ named-checkconf bad.conf; echo "exit $?"
bad.conf:3: missing ';' before '}'
bad.conf:4: missing ';' before '}'
exit 1

$ printf '%s\n' 'options {' '  directory "/var/cache/bind";' '  allow-recursion { lab; };' '};' > bad.conf

$ named-checkconf bad.conf; echo "exit $?"
bad.conf:3: undefined ACL 'lab'
exit 1

$ printf '%s\n' 'options {' '  directory "/var/cache/bind";' '  recursoin yes;' '};' > bad.conf

$ named-checkconf bad.conf; echo "exit $?"; rm bad.conf
bad.conf:3: unknown option 'recursoin'
exit 1
```

Each error is a file name, a line and what is wrong, and the exit is `1`. A missing `;` is reported where the parser noticed it, at the next word, so the line given can be the one after the mistake: here the `}` that ends the list on line 3, then the `};` on line 4, which it read as one more statement without its `;`. A grammar error stops the check; an **undefined ACL** is found after the file parses, by the checks that follow. The misspelt option is the last kind, a word named does not know.

What a mistake does to a running named depends on how named is told to read it. A missing `;` after one option, and named told to read its configuration again with **`rndc reconfig`**, then restarted:

```console runnable
$ printf '%s\n' 'options {' '  directory "/var/cache/bind";' '  max-cache-ttl 3600' '};' | sudo tee /etc/bind/named.conf.options >/dev/null

$ sudo rndc reconfig; echo "exit $?"
rndc: 'reconfig' failed: failure
exit 1

$ systemctl is-active named; dig +short www.shop.test
active
shop.test.
10.53.0.80

$ sudo systemctl restart named
Job for named.service failed because the control process exited with error code.
See "systemctl status named.service" and "journalctl -xeu named.service" for details.

$ dig +short www.shop.test
;; communications error to 127.0.0.1#53: connection refused
;; communications error to 127.0.0.1#53: connection refused
;; communications error to 127.0.0.1#53: connection refused
;; no servers could be reached

$ until systemctl is-failed -q named; do sleep 0.2; done; systemctl is-active named
failed

$ systemctl show -p Restart,RestartUSec,StartLimitIntervalUSec,StartLimitBurst named
StartLimitIntervalUSec=10s
StartLimitBurst=5
Restart=on-failure
RestartUSec=100ms

$ sudo journalctl -u named -b -o cat | grep -E "missing|Scheduled restart|too quickly"
/etc/bind/named.conf.options:4: missing ';' before '}'
/etc/bind/named.conf.options:4: missing ';' before '}'
named.service: Scheduled restart job, restart counter is at 1.
/etc/bind/named.conf.options:4: missing ';' before '}'
named.service: Scheduled restart job, restart counter is at 2.
/etc/bind/named.conf.options:4: missing ';' before '}'
named.service: Scheduled restart job, restart counter is at 3.
/etc/bind/named.conf.options:4: missing ';' before '}'
named.service: Scheduled restart job, restart counter is at 4.
named.service: Start request repeated too quickly.
```

`rndc reconfig` refused the new file, and named went on with the configuration it had: it still answers. A restart has no old configuration to keep. named read the file, gave up, and the machine has no resolver: `dig` gets *connection refused*, from nothing listening on port 53.

systemd did not give up at once. The unit has **`Restart=on-failure`**, so systemd started named again a tenth of a second later, **`RestartUSec`**, and again, until **`StartLimitBurst`**, five starts within **`StartLimitIntervalUSec`**, ten seconds: the journal has named's own complaint about the file, once from the `reconfig` and once from each start, a *Scheduled restart* between the starts, and *repeated too quickly* at the end. The `until` loop waited for that end: `systemctl is-failed -q` exits `0` once the unit is `failed`. A start inside those ten seconds is refused too, *start of the service was attempted too often*, until **`systemctl reset-failed`** clears the count. With the `;` in place:

```console runnable
$ sudo sed -i 's/3600$/3600;/' /etc/bind/named.conf.options

$ sudo named-checkconf && sudo systemctl reset-failed named && sudo systemctl restart named; systemctl is-active named
active

$ dig +noall +answer ns.nic.test
ns.nic.test.		3600	IN	A	10.53.0.2

$ dig +noall +answer @10.53.0.2 ns.nic.test
ns.nic.test.		86400	IN	A	10.53.0.2
```

`test.`'s server gives the record a day, and the resolver keeps it for an hour, the `max-cache-ttl` just set. **`named-checkconf && `** in front of every restart or reload is the habit: the command after it runs only when the check passed.

## Who may ask

Three options decide who gets what, each a list of addresses:

| Option | Who it names |
| --- | --- |
| **`allow-query`** | who may ask anything at all |
| **`allow-recursion`** | who may make named walk for a name |
| **`allow-query-cache`** | who may have answers from the cache |

The last two lean on each other: with one of them set and the other not, both use the one that is set, and with neither set, both take `allow-query`'s list, when that one is set. An `allow-query { any; };` written to let the world reach a server's zones makes it walk for the world too.

A list holds addresses, networks like `10.200.0.0/16`, the names of ACLs, and **`!`** in front of an entry to refuse it; the first entry that matches decides. Four ACLs are built in: **`any`** and **`none`**; **`localhost`**, every address of the server's own, not only `127.0.0.1`; and **`localnets`**, every network the server has an address on. The `world` namespace is at `10.53.0.1`, on a network the machine has an address on, and named answers it:

```console runnable
$ ip -br addr show world
world@if11       UP             10.53.0.254/24 fe80::6c42:74ff:fe9a:5a70/64

$ sudo ip netns exec world dig @10.53.0.254 www.shop.test | grep -E 'status|flags|WARN'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 37516
;; flags: qr rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232

$ printf '%s\n' 'options {' '  directory "/var/cache/bind";' '  allow-recursion { localhost; };' '};' | sudo tee /etc/bind/named.conf.options >/dev/null

$ sudo named-checkconf && sudo rndc reconfig

$ sudo ip netns exec world dig @10.53.0.254 www.shop.test | grep -E 'status|flags|WARN'
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, id: 64310
;; flags: qr rd; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
;; WARNING: recursion requested but not available
; EDNS: version: 0, flags:; udp: 1232

$ sudo journalctl -u named -b -o cat | tail -n 1
client @0xffff759f0000 10.53.0.1#57260 (www.shop.test): query (cache) 'www.shop.test/A/IN' denied (allow-query-cache did not match)

$ dig +short @10.53.0.254 www.shop.test
shop.test.
10.53.0.80
```

**`REFUSED`**, with no `ra`, and `dig` says it asked for a walk it did not get. The journal says which list said no: `allow-query-cache`, which took `allow-recursion`'s value when only that was set. The last `dig` asks the same address from the machine itself, and is answered: `10.53.0.254` is the server's own address, so `localhost` takes it in.

An **`acl`** statement, outside `options`, names a list once, to use it in any number of options:

```console runnable
$ printf '%s\n' 'acl world { 10.53.0.0/24; };' '' 'options {' '  directory "/var/cache/bind";' '  allow-recursion { localhost; world; };' '};' | sudo tee /etc/bind/named.conf.options
acl world { 10.53.0.0/24; };

options {
  directory "/var/cache/bind";
  allow-recursion { localhost; world; };
};

$ sudo named-checkconf && sudo rndc reconfig

$ sudo ip netns exec world dig +short @10.53.0.254 www.shop.test
shop.test.
10.53.0.80
```

A resolver that walks for anyone, **`allow-recursion { any; };`** on a public address, is an **open resolver**, and open resolvers are the guns of **amplification attacks**: an attacker sends small questions with a victim's address as their source, for names with big answers, and the resolver sends the big answers to the victim, from thousands of resolvers at once. Name the networks you serve, as the defaults do, and on a public address leave the `localnets` out if the server's networks are not all yours.

Which addresses named takes questions on at all is **`listen-on`**, every one by default:

```console runnable
$ sudo ss -lunp 'sport = 53' | awk 'NR > 1 {print $4, $6}' | sed 's/,pid=[0-9]*,fd=[0-9]*//' | sort -u
10.200.1.2:53 users:(("named"))
10.53.0.254:53 users:(("named"))
127.0.0.1:53 users:(("named"))
127.0.0.53%lo:53 users:(("systemd-resolve"))
127.0.0.54:53 users:(("systemd-resolve"))
[::1]:53 users:(("named"))
[fe80::6c42:74ff:fe9a:5a70]%world:53 users:(("named"))
[fe80::eca8:11ff:fec9:f10f]%host0:53 users:(("named"))
```

named on each of the machine's addresses, and systemd-resolved on its two, the stub and the proxy, which *The client side* used. `listen-on { 127.0.0.1; 10.200.1.2; };` would keep it to those two.

## rndc, the control channel

**`rndc`** sends commands to a running named, over TCP to port 953 on the loopback, each one signed with the key in `rndc.key`:

```console runnable
$ rndc status
rndc: error: open: /etc/bind/rndc.key: permission denied
rndc: could not load rndc configuration

$ sudo rndc status
version: BIND 9.20.24-1ubuntu0.3-Ubuntu (Stable Release) <id:>
running on lab1: Linux aarch64 6.12.76-linuxkit #1 SMP Sat Jul 11 11:18:11 UTC 2026
boot time: Sat, 31 Oct 2026 11:16:51 GMT
last configured: Sat, 31 Oct 2026 11:16:53 GMT
configuration file: /etc/bind/named.conf
CPUs found: 4
worker threads: 4
number of zones: 101 (100 automatic)
debug level: 0
xfers running: 0
xfers deferred: 0
xfers first refresh: 0
soa queries in progress: 0
query logging is OFF
response logging is OFF
memory profiling is UNSUPPORTED
recursive clients: 0/900/1000
recursive high-water: 1
tcp clients: 0/150
TCP high-water: 0
server is up and running

$ sudo ss -ltnp 'sport = 953' | cut -c1-92
State  Recv-Q Send-Q Local Address:Port Peer Address:PortProcess
LISTEN 0      5          127.0.0.1:953       0.0.0.0:*    users:(("named",pid=615,fd=101))
LISTEN 0      5              [::1]:953          [::]:*    users:(("named",pid=615,fd=102))
```

Without the key, no command: `rndc.key` is readable by `bind` alone, so `rndc` needs `sudo`. `status`, line by line:

| Line | What it says |
| --- | --- |
| `version` | the BIND release, and the `id` of its source |
| `running on` | the machine's name and its kernel |
| `boot time`, `last configured` | when named started, and when it last read its configuration |
| `configuration file` | the file it read |
| `CPUs found`, `worker threads` | one thread to answer questions on each CPU |
| `number of zones` | its zones, and in brackets the ones it makes on its own: the empty reverse zones of private and special addresses, which it answers itself rather than asking the internet's servers |
| `debug level` | how much it logs beyond the usual, `0` to `99`, set with `rndc trace` and `rndc notrace` |
| `xfers running`, `xfers deferred`, `xfers first refresh`, `soa queries in progress` | the zone transfers of *Secondaries and zone transfers* |
| `query logging`, `response logging` | whether each question, and each answer, is logged |
| `memory profiling` | a debugging feature this build has not got |
| `recursive clients` | the walks under way now, and two limits: where it starts dropping the oldest, and where it refuses new ones |
| `recursive high-water` | the most walks at once since it started |
| `tcp clients` | TCP connections open now, and the limit |
| `TCP high-water` | the most at once since it started |
| `server is up and running` | the last line, the one a script waits for |

The commands a resolver's day needs:

| Command | What it does |
| --- | --- |
| `rndc reconfig` | read the configuration again, and load only zones that are new |
| `rndc reload` | read the configuration again, and every zone file; `rndc reload ZONE`, one zone. It is the unit's `ExecReload`, what `systemctl reload named` runs |
| `rndc flush`, `rndc flushname NAME`, `rndc flushtree NAME` | empty the cache, or drop one name, or a name and every name under it |
| `rndc dumpdb -cache` | write the cache to `named_dump.db`, as *How DNS works* read it |
| `rndc stats` | add the counters to `named.stats` |
| `rndc querylog on`, `off` | log every question, or stop |
| `rndc stop` | save what needs saving and exit; the unit's `ExecStop` |

A restart starts a new named with an empty cache. `reconfig` and `reload` keep the cache, the walks under way and the port, and keep the old configuration if the new one fails.

named is older than `rndc`, and still answers the signals older scripts send it with **`kill`**. This machine runs two nameds, though: the world's servers are a named as well, so `pidof named` names both, and a signal meant for the unit's goes to the unit's **`MainPID`**:

```console runnable
$ pidof named; systemctl show -P MainPID named
218 195
218

$ ps -o pid,user,args -C named
    PID USER     COMMAND
    195 bind     /usr/sbin/named -f -u bind -c /etc/world/named.conf
    218 bind     /usr/sbin/named -f -u bind

$ sudo kill -HUP $(systemctl show -P MainPID named); sleep 1; sudo journalctl -u named -o cat --since "-2s" | grep -E "SIGHUP|succeeded|zones loaded"
received SIGHUP signal to reload zones
reloading configuration succeeded
reloading zones succeeded
all zones loaded

$ sudo rndc dumpdb -cache; sleep 0.5; sudo grep "^www.shop.test" /var/cache/bind/named_dump.db
www.shop.test.		3599	CNAME	shop.test.

$ sudo systemctl kill -s HUP named; sleep 1; sudo journalctl -u named -o cat --since "-2s" | grep SIGHUP
named.service: Sent signal SIGHUP to main process 218 (named) on client request.
received SIGHUP signal to reload zones

$ sudo kill $(systemctl show -P MainPID named); sleep 1; systemctl is-active named; sudo journalctl -u named -o cat --since "-2s" | tail -n 4
inactive
stopping command channel on ::1#953
shutting down
exiting
named.service: Deactivated successfully.

$ systemctl is-active world; dig +short www.shop.test
active
;; communications error to 127.0.0.1#53: connection refused
;; communications error to 127.0.0.1#53: connection refused
;; communications error to 127.0.0.1#53: connection refused
;; no servers could be reached

$ sudo systemctl start named; systemctl is-active named; dig +short www.shop.test
active
shop.test.
10.53.0.80
```

The second named is the world's, `-c /etc/world/named.conf`, a process of the unit `world`. **`SIGHUP`** does what `rndc reload` does: named read its configuration and its zones again, and kept its cache, `www.shop.test` among it with its TTL running down. **`systemctl kill -s HUP named`** sends the signal to the unit's process without looking its number up, and the journal records who sent it. **`SIGTERM`**, `kill`'s default, does what `rndc stop` does: named shut down cleanly, and as it exited of its own accord, `Restart=on-failure` left it stopped, with no resolver on the machine until `systemctl start`. The world's named went on running. `rndc` is the one to reach for; a signal is for a named whose control channel does not answer, and `kill $(pidof named)` here would have stopped the world's servers too.

Logging every question costs a line per question, so it is off until asked for:

```console runnable
$ sudo rndc querylog on

$ dig +short mail.shop.test
10.53.0.25

$ sudo journalctl -u named -b -o cat | grep 'query:' | tail -n 1
client @0xffff75771c00 127.0.0.1#37280 (mail.shop.test): query: mail.shop.test IN A +E(0)K (127.0.0.1)

$ dig +tcp +dnssec +short mail.shop.test
10.53.0.25

$ sudo journalctl -u named -b -o cat | grep 'query:' | tail -n 1
client @0xffff75773800 127.0.0.1#36002 (mail.shop.test): query: mail.shop.test IN A +E(0)TDK (127.0.0.1)

$ sudo rndc querylog off
```

A question per line: the client's address and port, the name it asked for, the type and class, and its flags, then the address it came to. **`+`** is recursion asked for, **`E(0)`** EDNS, version 0, and **`K`** a DNS cookie sent with it; the second question, over TCP and asking for signatures, adds **`T`** for TCP and **`D`** for the DO bit, *DNSSEC OK*. The option **`querylog yes;`** in `options` turns it on too, and named reads it only when it starts:

```console runnable
$ printf '%s\n' 'options {' '  directory "/var/cache/bind";' '  querylog yes;' '};' | sudo tee /etc/bind/named.conf.options >/dev/null

$ sudo named-checkconf && sudo rndc reconfig; sudo rndc status | grep 'query logging'
query logging is OFF

$ sudo systemctl restart named; sudo rndc status | grep 'query logging'
query logging is ON
```

The counters, and dropping one name:

```console runnable
$ dig +short www.shop.test; dig +short -t MX shop.test
shop.test.
10.53.0.80
10 mail.shop.test.

$ sudo rndc stats

$ sudo grep -E '^\+\+ ' /var/cache/bind/named.stats | head -n 6
++ Incoming Requests ++
++ Incoming Queries ++
++ Outgoing Rcodes ++
++ Outgoing Queries ++
++ Name Server Statistics ++
++ Zone Maintenance Statistics ++

$ sudo sed -n '/^++ Incoming Queries/,/^++/p' /var/cache/bind/named.stats
++ Incoming Queries ++
                   1 A
                   1 MX
++ Outgoing Rcodes ++

$ sudo rndc flushname www.shop.test; sudo journalctl -u named -b -o cat | tail -n 1
flushing name 'www.shop.test' in all cache views succeeded
```

`named.stats` gets a dump of every counter at each `rndc stats`, from the time it started, each block headed `++`. **Incoming Queries** counts the questions by type, the two just asked since the restart. *Outgoing Queries*, below it, counts the ones named sent on its walks, and *Resolver Statistics* how they went.

## Unbound

**Unbound**, from NLnet Labs, is a recursive resolver and nothing else: no zones of its own beyond a few local names, validating DNSSEC from the start, small and fast. It is the resolver in OpenBSD's base system and FreeBSD's (`local-unbound`), and many providers' and homes'. The package is installed in the lab machine and not running:

```console runnable
$ systemctl is-active unbound; grep -v '^#' /etc/unbound/unbound.conf; ls /etc/unbound/unbound.conf.d
inactive
include-toplevel: "/etc/unbound/unbound.conf.d/*.conf"
remote-control.conf  root-auto-trust-anchor-file.conf

$ grep -v '#' /etc/unbound/unbound.conf.d/root-auto-trust-anchor-file.conf
server:
    auto-trust-anchor-file: "/var/lib/unbound/root.key"

$ sudo systemctl start unbound
Job for unbound.service failed because the control process exited with error code.
See "systemctl status unbound.service" and "journalctl -xeu unbound.service" for details.

$ sudo journalctl -u unbound -b -o cat | grep -E 'Updating|error' | head -n 3
Updating /var/lib/unbound/root.key from /usr/share/dns/root.key
[1793445416] unbound[1114:0] error: can't bind socket: Address already in use for ::1 port 53
[1793445416] unbound[1114:0] fatal error: could not open ports

$ systemctl show -p Restart unbound
Restart=on-failure

$ until systemctl is-failed -q unbound; do sleep 0.2; done; systemctl is-active unbound
failed

$ sudo systemctl reset-failed unbound; systemctl is-active unbound
inactive
```

Its configuration is sections, `server:` and `remote-control:` among them, each followed by `name: value` lines, and Ubuntu's file only includes the files in `unbound.conf.d`. Two things happened at the first start. The unit's helper copied the internet's root key, from the package `dns-root-data`, to **`/var/lib/unbound/root.key`**, the **`auto-trust-anchor-file`**: a key Unbound starts from and then follows through the root's key changes on its own, writing the new ones to the file. Then Unbound tried port 53 on its default addresses, the loopback's `::1` and `127.0.0.1`, which named has, and gave up. The unit has `Restart=on-failure`, as named's has: systemd tried five times and gave up, and `reset-failed` clears the count, so the next start is not refused.

Give it an address of its own, and the lab: its root, and its key, from the lab's root itself:

```console runnable
$ dig @10.53.0.1 +noall +answer . DNSKEY | sudo tee /etc/unbound/lab-root.key | cut -c1-50
.			86400	IN	DNSKEY	257 3 13 lInoTSiF3cjPqLR4u8zSb

$ printf '%s\n' 'server:' '  interface: 127.0.0.2' '  root-hints: /etc/world/root.hints' '  trust-anchor-file: /etc/unbound/lab-root.key' | sudo tee /etc/unbound/unbound.conf.d/lab.conf
server:
  interface: 127.0.0.2
  root-hints: /etc/world/root.hints
  trust-anchor-file: /etc/unbound/lab-root.key

$ sudo unbound-checkconf; echo "exit $?"
[1793445418] unbound-checkconf[1263:0] error: anchor cannot be with and without autotrust
[1793445418] unbound-checkconf[1263:0] error: failed to load trust anchor from /var/lib/unbound/root.key at line 1, skipping
[1793445418] unbound-checkconf[1263:0] error: anchor cannot be with and without autotrust
[1793445418] unbound-checkconf[1263:0] error: failed to load trust anchor from /var/lib/unbound/root.key at line 2, skipping
[1793445418] unbound-checkconf[1263:0] error: failed to read /var/lib/unbound/root.key
[1793445418] unbound-checkconf[1263:0] error: error reading auto-trust-anchor-file: /var/lib/unbound/root.key
[1793445418] unbound-checkconf[1263:0] error: validator: error in trustanchors config
[1793445418] unbound-checkconf[1263:0] error: validator: could not apply configuration settings.
[1793445418] unbound-checkconf[1263:0] fatal error: bad config during init for validator module
exit 1
```

**`interface`** is Unbound's `listen-on`, **`root-hints`** the file to start the walk from, and **`trust-anchor-file`** a key to check the root's signatures with, the root's DNSKEY record as `dig` printed it. **`unbound-checkconf`** is Unbound's `named-checkconf`, and it refuses: `.` now has two keys, a fixed one and one that follows the internet's root, and Unbound takes one kind for a zone, not both. The lab's root is not the internet's, so the internet's key goes:

```console runnable
$ sudo rm /etc/unbound/unbound.conf.d/root-auto-trust-anchor-file.conf

$ sudo unbound-checkconf; echo "exit $?"
unbound-checkconf: no errors in /etc/unbound/unbound.conf
exit 0

$ sudo systemctl start unbound; systemctl is-active unbound
active

$ dig @127.0.0.2 www.shop.test | grep -E 'status|flags|SOA'
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 47931
;; flags: qr aa rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
test.			10800	IN	SOA	localhost. nobody.invalid. 1 3600 1200 604800 10800
```

It runs, and every `.test` name is `NXDOMAIN`, with `aa`: Unbound answered as the authority itself, without asking anyone. The SOA, `localhost. nobody.invalid.`, is one of its own. RFC 6761 reserves `test.` for testing, never to be delegated on the internet, and Unbound answers a list of such names itself, as **local zones**:

```console runnable
$ sudo unbound-control list_local_zones | grep -E '^(test|invalid|onion|localhost)\.'
test. static
onion. static
invalid. static
localhost. redirect

$ printf '%s\n' '  local-zone: "test." nodefault' | sudo tee -a /etc/unbound/unbound.conf.d/lab.conf
  local-zone: "test." nodefault

$ sudo unbound-checkconf && sudo systemctl restart unbound
unbound-checkconf: no errors in /etc/unbound/unbound.conf

$ dig @127.0.0.2 www.shop.test | grep -E 'status|flags|^www|^shop'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 1522
;; flags: qr rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
www.shop.test.		3600	IN	CNAME	shop.test.
shop.test.		3600	IN	A	10.53.0.80

$ dig @127.0.0.2 ns.nic.test | grep -E 'status|flags|^ns'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 46275
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
ns.nic.test.		86400	IN	A	10.53.0.2
```

**`static`** answers *no* for every name under the zone; **`nodefault`** takes `test.` off the list, and Unbound walks for it, from the lab's root. `ns.nic.test` has **`ad`**: `test.` is signed, and Unbound checked it against the key it was given. `www.shop.test` has none: `shop.test` is not signed, and the walk found `test.`'s signed proof that it has no DS, so the answer is good and *insecure*, as *DNSSEC and hardening* explains.

**`unbound-control`** is its `rndc`, over a socket that Ubuntu's `remote-control.conf` puts at `/run/unbound.ctl`, owned by `root` and the group `unbound`:

```console runnable
$ unbound-control status; echo "exit $?"
[1793445419] unbound-control[1414:0] error: connect: Permission denied for /run/unbound.ctl
exit 1

$ sudo unbound-control status
version: 1.24.2
verbosity: 1
threads: 1
modules: 2 [ validator iterator ]
uptime: 1 seconds
options: reuseport control(namedpipe)
unbound (pid 1379) is running...

$ sudo unbound-control lookup www.shop.test
The following name servers are used for lookup of www.shop.test.
;rrset 86399 1 0 2 0
shop.test.	86399	IN	NS	ns1.shop.test.
;rrset 86399 1 1 11 5
shop.test.	86399	IN	NSEC	test. NS RRSIG NSEC
shop.test.	86399	IN	RRSIG	NSEC 13 2 86400 20261130101645 20261031101645 40933 test. rHg7WDp318Eyu1spB1+IMmJwrJBOgHCXD1viW8VAPzlqZCpQ3rWur0M7AwA22cDztr9AtGy9rlP09w14Iy/XAQ== ;{id = 40933}
;rrset 3599 1 0 8 0
ns1.shop.test.	3599	IN	A	10.53.0.3
Delegation with 1 names, of which 0 can be examined to query further addresses.
It provides 1 IP addresses.
10.53.0.3       	rto 124 msec, ttl 899, ping 0 var 31 rtt 124, tA 0, tAAAA 0, tother 0, EDNS 0 probed.

$ sudo unbound-control flush_zone shop.test
ok removed 6 rrsets, 3 messages and 1 key entries

$ sudo unbound-control stats_noreset | grep -E '^total\.num\.(queries|cachehits|cachemiss)='
total.num.queries=2
total.num.cachehits=0
total.num.cachemiss=2
```

`status` shows its **modules**, the validator before the iterator: each answer the iterator finds is checked on its way out. **`lookup`** shows the servers it would ask for a name, and what it knows of each: `rto`, the time it gives one to answer before trying another, and `rtt`, how long they took. **`flush_zone`** is `rndc flushtree`, and says what it dropped. **`stats_noreset`** prints the counters, `stats` the same and sets them back to `0`.

```console runnable
$ sudo systemctl stop unbound
```

## dnsmasq

**dnsmasq** is a small DNS forwarder and a DHCP server in one program: it hands out addresses, answers the names of the machines it gave them to and of `/etc/hosts`, and sends every other question to a resolver upstream, keeping the answers for a while. It does not walk from the root. It is the DNS of most home routers, of libvirt's networks and OpenWrt, and *dnsmasq*, in *DHCP and address autoconfiguration*, runs it for a network. Started as it comes:

```console runnable
$ sudo systemctl start dnsmasq
Job for dnsmasq.service failed because the control process exited with error code.
See "systemctl status dnsmasq.service" and "journalctl -xeu dnsmasq.service" for details.

$ sudo journalctl -u dnsmasq -b -o cat | grep -m 1 'port 53'
dnsmasq: failed to create listening socket for port 53: Address already in use
```

dnsmasq takes port 53 on every address at once, and named has it. **`listen-address`** gives it one, and **`bind-interfaces`** opens only that one; **`no-resolv`** stops it reading `/etc/resolv.conf` for its upstream, and **`server`** names one:

```console runnable
$ printf '%s\n' 'listen-address=127.0.0.3' 'bind-interfaces' 'no-resolv' 'server=127.0.0.1' | sudo tee /etc/dnsmasq.d/lab.conf
listen-address=127.0.0.3
bind-interfaces
no-resolv
server=127.0.0.1

$ sudo systemctl start dnsmasq; systemctl is-active dnsmasq
active

$ dig @127.0.0.3 www.shop.test | grep -E 'status|flags|^www|^shop'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 43967
;; flags: qr rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
; EDNS: version: 0, flags:; udp: 1232
www.shop.test.		3600	IN	CNAME	shop.test.
shop.test.		3594	IN	A	10.53.0.80

$ dig +short @127.0.0.3 lab2
10.200.2.2

$ sudo journalctl -u dnsmasq -b -o cat | grep -E 'nameserver|/etc/hosts'
using nameserver 127.0.0.1#53
read /etc/hosts - 7 names

$ sudo systemctl stop dnsmasq
```

`www.shop.test` came from named, and `lab2` from `/etc/hosts`, which dnsmasq read when it started: a name without a dot, answered from a file, a thing named does not do.

## The rest of the family

Three more, not installed here, that you will meet:

```console runnable
$ command -v pdns_recursor pdns_server kresd dnscache tinydns; echo "exit $?"
exit 1
```

| Program | What it is | Where you meet it |
| --- | --- | --- |
| BIND 9, `named` | recursive and authoritative in one server, with nearly every feature DNS has | the oldest of them, from ISC; many companies', providers' and registries' servers |
| Unbound | recursive and validating only | OpenBSD, FreeBSD, providers, home resolvers like Pi-hole's upstream |
| dnsmasq | forwarder, cache and DHCP for one network | home routers, libvirt, OpenWrt, Pi-hole, whose `FTL` is built from it |
| **PowerDNS Recursor**, `pdns_recursor` | a recursive resolver, with Lua scripts that change answers | providers that filter or rewrite answers for millions of customers |
| **PowerDNS Authoritative**, `pdns_server` | an authoritative server whose zones live in a database, MySQL or PostgreSQL, or in BIND's files | hosting companies, with zones edited through its HTTP API |
| **djbdns**: `dnscache`, `tinydns` | Daniel J. Bernstein's 1999 programs, one job each: a cache, and an authoritative server from one data file | older systems; its split of the two jobs is now the usual advice |
| **Knot Resolver**, `kresd` | CZ.NIC's recursive resolver, built from modules and set up in Lua or YAML | CZ.NIC's Turris routers, and providers that want its modules |
| systemd-resolved | a stub that caches and forwards, and never walks | Ubuntu and most other distributions' desktops and servers, as *The client side* ran it |

The one split that holds across them all: a recursive resolver serves your clients and walks for them; an authoritative server serves your zones to everyone. BIND does both in one program, and the advice since djbdns is to run them apart, so that a mistake in one does not reach the other.

```console runnable
$ exit
logout
```

```mistakes
- **Restarting named after an edit without `named-checkconf`.** A restart with a broken file leaves the machine without a resolver. Check first, `named-checkconf && rndc reconfig`.
- **Starting named again right after it failed, and getting *attempted too often*.** systemd's own restarts used up the five starts. `systemctl reset-failed named`, then start it.
- **Looking for the mistake on the line `named-checkconf` gives.** A missing `;` is reported at the next word, often the next line.
- **`allow-recursion { any; };` on an address the internet reaches.** An open resolver, used for amplification attacks on others. Name the networks you serve.
- **Taking `localhost` in an ACL for `127.0.0.1`.** It is every address of the server's own.
- **`rndc` without `sudo`.** `rndc.key` is readable by `bind` alone, and `rndc` cannot sign its command.
- **`kill $(pidof named)` on a machine with more than one named.** It signals all of them. Send it to the unit's `MainPID`, or with `systemctl kill`, or better, use `rndc`.
- **`querylog yes;` and `rndc reconfig`, and no questions in the journal.** named reads `querylog` only when it starts. Use `rndc querylog on`.
- **A `trust-anchor-file` for the root beside Ubuntu's `auto-trust-anchor-file`.** Unbound takes one kind of key for a zone and refuses to start; keep one of them.
- **Starting Unbound or dnsmasq beside named, and both on port 53.** Give each an address of its own, `interface:` and `listen-address=` with `bind-interfaces`.
- **An Unbound that says `NXDOMAIN` for a lab or company name under `test.`, `home.arpa.` or another special name.** It answers those itself; `local-zone: "NAME" nodefault`, or a `stub-zone` or `forward-zone` for it.
```

```quiz
id: cr-localhost
question: "named has `allow-recursion { localhost; };`, and a program on the server asks it at `10.200.1.2`, the server's own address on its network. Does it get a walk?"
options:
  - text: "Yes: `localhost` is every address of the server's own"
    correct: true
  - "No: `localhost` is `127.0.0.1` only"
  - "No: questions to `10.200.1.2` come under `localnets`"
  - "Only if `allow-query` names `10.200.1.2`"
explain: "The built-in `localhost` ACL holds each address the server has, and `localnets` each network it has an address on. A question from the server itself to any of its addresses comes from one of them."
```

```quiz
id: cr-reconfig
question: "You write a mistake into `named.conf.options` and run `rndc reconfig`. What does a client asking named see?"
options:
  - text: "Answers as before: named keeps the configuration it had and logs why the new one failed"
    correct: true
  - "Nothing: named stops"
  - "`SERVFAIL` until the file is fixed"
  - "Answers with an empty cache"
explain: "`rndc reconfig` and `rndc reload` keep the running configuration when the new one fails, and `rndc` exits with an error. A restart has nothing to keep, and leaves no named running."
```

```quiz
id: cr-refused
question: "A client gets `status: REFUSED` and `WARNING: recursion requested but not available` from your resolver. Which part of named's configuration said no?"
options:
  - text: "Its `allow-recursion` and `allow-query-cache` lists, which do not take in the client's address"
    correct: true
  - "`listen-on`, which does not name the address it asked"
  - "`recursion no;` in the zone"
  - "`dnssec-validation`, which failed for the name"
explain: "An address named does not listen on gets no reply at all. A reply with no `ra` and `REFUSED` is named declining to walk or to answer from its cache for that client, and the journal says which list did not match."
```

```quiz
id: cr-open
question: "Why is a recursive resolver that answers everyone on the internet a danger to others?"
options:
  - text: "Questions with a forged source address make it send large answers to a victim, an amplification attack"
    correct: true
  - "Anyone can change the zones it answers for"
  - "Its cache fills, and named stops"
  - "It shows everyone the names its own clients asked for"
explain: "UDP lets a question carry any source address. Small questions for names with big answers become a flood at the victim, from every open resolver the attacker uses."
```

```quiz
id: cr-which
question: "A small office wants one program that hands its machines their addresses, answers each machine's name, and sends every other question on to the provider's resolver. Which fits?"
options:
  - text: "dnsmasq"
    correct: true
  - "Unbound"
  - "PowerDNS Authoritative"
  - "djbdns's `tinydns`"
explain: "dnsmasq is a DHCP server and a forwarding cache in one, and answers the names of the machines it gave leases to. Unbound walks from the root and has no DHCP; `tinydns` and PowerDNS Authoritative answer only for zones."
```

```quiz
id: cr-unbound
question: "A fresh Unbound answers `NXDOMAIN`, with `aa`, for every name under `test.`, and named on the same machine finds them. Why?"
options:
  - text: "Unbound answers `test.`, a name RFC 6761 reserves, as a local zone of its own, and asks nobody"
    correct: true
  - "Unbound cannot reach the root servers"
  - "Unbound's DNSSEC check failed"
  - "Unbound refuses names with fewer than three labels"
explain: "`unbound-control list_local_zones` lists `test. static`. `local-zone: \"test.\" nodefault` takes it off, and Unbound walks for the names as it does for any other."
```

```task
id: cr-lab2
title: A resolver for the lab
goal: |
  This sandbox has two machines, `lab1` on this node and `lab2` on the second. `lab2` is to use `lab1`'s named as its resolver, and named refuses it. In `lab1`'s named, name the lab's addresses, `10.200.0.0/16`, in an ACL called `lab`, and give the machines in it a walk. The server's own addresses and its local networks must still get one.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab world'
hints:
  - 'Ask from `lab2` to see it refused: `lab run ''dig @10.200.1.2 www.shop.test''` on the second node.'
  - 'An `acl NAME { ...; };` statement goes outside the `options` block, in the same file.'
  - '`allow-recursion` takes a list; the defaults are `localnets` and `localhost`.'
  - '`named-checkconf && rndc reconfig` loads it without a restart.'
checks:
  - name: lab2 gets answers from lab1
    node: 2
    run: |
      lab run 'dig +short +tries=2 +timeout=3 @10.200.1.2 www.shop.test'
    expect: |
      shop.test.
      10.53.0.80
    timeout: 180
  - name: the lab's addresses are in an ACL called lab
    run: |
      lab run 'named-checkconf -p | sed -n "/^acl \"lab\"/,/^};/p" | tr -d "\t"'
    expect: |
      acl "lab" {
      10.200.0.0/16;
      };
  - name: the server and its networks still get a walk
    run: |
      lab run 'dig +short mail.shop.test; ip netns exec world dig +short @10.53.0.254 mail.shop.test'
    expect: |
      10.53.0.25
      10.53.0.25
solution: |
  lab run 'printf "%s\n" "acl lab { 10.200.0.0/16; };" "" "options {" "  directory \"/var/cache/bind\";" "  allow-recursion { lab; localhost; localnets; };" "};" > /etc/bind/named.conf.options; named-checkconf && rndc reconfig'
```

```task
id: cr-fix
title: named will not start
goal: |
  Someone changed the lab machine's `named.conf.options`, and named no longer starts. Find what is wrong, fix it, and start named. Every setting they put in the file must still be in force: questions logged, nothing kept for more than an hour, and the strict form of query name minimisation.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab world; printf "%s\n" "options {" "  directory \"/var/cache/bind\";" "  querylog yes;" "  max-cache-ttl 3600" "  qname-minimisation strict;" "};" > /etc/bind/named.conf.options; systemctl restart named 2>/dev/null; true'
hints:
  - '`named-checkconf` says what is wrong, and where; run it again after each fix.'
  - 'A missing `;` is reported at the next word.'
  - '`named -C` lists every option named knows, spelt as named spells it.'
  - 'A start refused as *attempted too often* needs `systemctl reset-failed named` first.'
checks:
  - name: named runs, with a clean configuration
    run: |
      lab run 'systemctl is-active named; named-checkconf && echo clean'
    expect: |
      active
      clean
  - name: questions are logged
    run: |
      lab run 'rndc status | grep "query logging"'
    expect: "query logging is ON"
  - name: nothing is kept for more than an hour
    run: |
      lab run 'rndc flush; dig +noall +answer ns.nic.test | awk "{print \$2}"'
    expect: "3600"
  - name: query name minimisation is strict
    run: |
      lab run 'named-checkconf -p | grep -o "qname-minimization strict"'
    expect: "qname-minimization strict"
solution: |
  lab run 'sed -i "s/3600$/3600;/; s/qname-minimisation/qname-minimization/" /etc/bind/named.conf.options; named-checkconf && systemctl reset-failed named && systemctl restart named'
```

```task
id: cr-ncache
title: A shorter no
goal: |
  The lab machine's resolver keeps the answer that a name does not exist for up to three hours, and for `test.`'s names it keeps it that long. Make it keep a *no* for at most a minute, without restarting named.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab world'
hints:
  - '*How DNS works* found the cap with `named -C | grep ncache`.'
  - 'The option goes in the `options` block of `/etc/bind/named.conf.options`.'
  - '`rndc` reads the configuration again in a running named.'
checks:
  - name: a no is kept for a minute
    run: |
      lab run 'rndc flush; dig +noall +authority nothere.test | awk "{print \$2}"; dig +noall +authority nothere.shop.test | awk "{print \$2}"'
    expect: |
      60
      60
  - name: named was not restarted
    run: |
      lab run 'journalctl -u named -b -o cat | grep -c "^starting BIND"'
    expect: "1"
solution: |
  lab run 'printf "%s\n" "options {" "  directory \"/var/cache/bind\";" "  max-ncache-ttl 60;" "};" > /etc/bind/named.conf.options; named-checkconf && rndc reconfig'
```
