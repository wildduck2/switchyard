---
id: intrusion-detection
title: Intrusion detection
summary: "Notice an intruder after the fact. AIDE records what every important file looks like and reports what changed since; Suricata reads the traffic on an interface and raises an alert when a packet matches a rule. Build an AIDE database, catch an added account, a cron job and a setuid shell with it, write Suricata rules, run it, read its alerts, and see where Snort and OpenVAS fit."
minutes: 55
objectives:
  - Say what host-based and network-based intrusion detection each see, and what neither prevents
  - Write an AIDE configuration, build its database with `aide --init`, check against it and update it
  - Read an AIDE report's summary, change lines and details, and its exit status
  - Write Suricata rules, test a configuration with `suricata -T`, run it on an interface, and read `fast.log` and `eve.json`
  - Control a running Suricata with `suricatasc`, and say what `suricatactl`, `suricata-update`, Snort and OpenVAS are for
sources:
  - title: "aide(1)"
    url: https://manpages.debian.org/unstable/aide/aide.1.en.html
  - title: "aide.conf(5)"
    url: https://manpages.debian.org/unstable/aide/aide.conf.5.en.html
  - title: "Suricata user guide: rules"
    url: https://docs.suricata.io/en/latest/rules/intro.html
  - title: "Suricata user guide: command line options"
    url: https://docs.suricata.io/en/latest/command-line-options.html
  - title: "Suricata user guide: interacting via the unix socket"
    url: https://docs.suricata.io/en/latest/unix-socket.html
  - title: "LPIC-2 objective 212.4"
    url: https://www.lpi.org/our-certifications/exam-202-objectives/
resources:
  - title: "Suricata user guide: eve JSON output"
    url: https://docs.suricata.io/en/latest/output/eve/eve-json-output.html
    kind: reference
    note: "Every event type and field Suricata writes."
  - title: "Snort 3"
    url: https://www.snort.org/
    kind: reference
    note: "The original open network IDS, whose rule language Suricata reads."
  - title: "Greenbone OpenVAS"
    url: https://greenbone.github.io/docs/latest/
    kind: docs
    note: "The open vulnerability scanner, and how to run it."
---

## After the fact

Everything else in this module tries to keep an intruder out. **Intrusion detection** assumes that one day it fails, and asks how you would find out. There are two places to look:

- **Host-based** detection watches the machine itself: which files changed, which programs ran. The audit system of the last lesson is one kind. **AIDE**, the Advanced Intrusion Detection Environment, is another: it records what every important file looks like, its size, owner, permissions and a hash of its contents, and later reports what's different. Tripwire, the commercial tool it was written to replace, works the same way.
- **Network-based** detection watches the traffic: every packet through an interface, matched against rules that describe attacks. **Suricata** and **Snort** are the two open ones.

Neither stops anything. They raise an alarm, and only someone reading it makes it worth having. An IDS that drops what it detects is an **intrusion prevention system**, IPS, which Suricata can also be.

Both run in the lab machine, which `lab stop` resets:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ aide --version 2>&1 | head -n 1
AIDE 0.19.2

$ suricata -V
This is Suricata version 8.0.3 RELEASE
```

## A database of the files

AIDE does what it's told in **`/etc/aide/aide.conf`**. Ubuntu's `aide-common` package would bring a long one and a daily job; this machine has only the program, so write a short one, which is the best way to see what a configuration is made of:

```console runnable
$ sudo mkdir -p /etc/aide /var/lib/aide

$ printf '%s\n' 'database_in=file:/var/lib/aide/aide.db' 'database_out=file:/var/lib/aide/aide.db.new' 'report_url=stdout' 'Watched = p+u+g+s+m+c+sha256' '/etc Watched' '/usr/sbin Watched' | sudo tee /etc/aide/aide.conf
database_in=file:/var/lib/aide/aide.db
database_out=file:/var/lib/aide/aide.db.new
report_url=stdout
Watched = p+u+g+s+m+c+sha256
/etc Watched
/usr/sbin Watched

$ sudo aide -c /etc/aide/aide.conf --config-check; echo "exit $?"
exit 0
```

- **`database_in`**: the database a check compares against. **`database_out`**: where `--init` and `--update` write a new one. They're different files on purpose: a new database is never used until you copy it into place.
- **`report_url`**: where the report goes, `stdout` here; it can also be a file or syslog.
- **`Watched = ...`**: a name for a set of **attributes**: `p` permissions, `u` owner, `g` group, `s` size, `m` modification time, `c` change time of the inode, and `sha256` the contents. Others are `i` inode, `n` link count, `a` access time, `acl`, `xattrs`, `selinux`, and other hashes. Predefined groups such as `R` and `L` combine common ones.
- **`/etc Watched`**: a **selection line**: everything whose path matches the regular expression `/etc`, so the whole tree, gets those attributes. `=/etc$` would select only the directory itself, and `!/etc/mtab$` leaves a path out.

`--config-check` reads the file and reports nothing, with status 0, when it's sound. Build the database:

```console runnable
$ sudo aide -c /etc/aide/aide.conf --init
Start timestamp: 2026-11-08 01:21:25 +0000 (AIDE 0.19.2)
AIDE successfully initialized database.
New AIDE database written to /var/lib/aide/aide.db.new

Number of entries:	1212

---------------------------------------------------
The attributes of the (uncompressed) database(s):
---------------------------------------------------

/var/lib/aide/aide.db.new
 SHA256    : 1Qn6+3tJ+/kqj1qUm1GIuD9U85opateQ
             jPo+9GSFBiQ=
 SHA512    : sY90Pzdm1brnxwN7ODvqmL700Fzhzwy6
             /CVeZlPvfT+Qxyh6V0K8Fo7WDq5Vuo3U
             GdHlTOVNQRYaV6wQp9phrg==
 STRIBOG256: QNosifZuN1ELIRB0CbbpsmiGgaWeuFQS
             1FuB/RTRLOw=
 STRIBOG512: Ja5UgfY9Kozzy2+D6YKQ7WjqOwHiRS65
             d/XukqEsYT31JGUBG4XlpXZRsNy5paKY
             sGmewkJTN8JgjcEwt2zZBg==
 SHA512/256: 0drEo4cSNv6QgsYse1xXfIU2f8RY3jRc
             kfP60Dr1hxo=
 SHA3-256  : h0zH4/3NOnNqvRLSm4HNND9K5SaEQ7Es
             rHcYUSCOBxI=
 SHA3-512  : IH5HuzlDZ3iW5741n7RIS+W0P8dcZmPq
             GW7+Fmly6YBRLxCNnFKc0z8kFBxLE/lK
             hyJJ6yD57/tmfVPB27Xl9w==


End timestamp: 2026-11-08 01:21:26 +0000 (run time: 0m 1s)

$ sudo cp /var/lib/aide/aide.db.new /var/lib/aide/aide.db

$ sudo aide -c /etc/aide/aide.conf --check | head -n 4
Start timestamp: 2026-11-08 01:21:26 +0000 (AIDE 0.19.2)
AIDE found NO differences between database and filesystem. Looks okay!!

Number of entries:	1212
```

The hashes after `--init` are of the database itself. Write them down somewhere the machine can't reach: a database an intruder rewrote would match their changes, and only a hash kept elsewhere shows that it was rewritten.

## Catching a change

Now be the intruder. Three changes that someone who got root might leave behind: an account with UID 0 under another name, a cron job that runs their program every minute, and a copy of a shell with the setuid bit, so that any account can become root again later:

```console runnable
$ echo 'toor:x:0:0:root:/root:/bin/bash' | sudo tee -a /etc/passwd
toor:x:0:0:root:/root:/bin/bash

$ echo '* * * * * root /var/tmp/.update' | sudo tee /etc/cron.d/sysupdate
* * * * * root /var/tmp/.update

$ sudo cp /usr/bin/bash /usr/sbin/.sh; sudo chmod 4755 /usr/sbin/.sh

$ sudo aide -c /etc/aide/aide.conf --check > aide-report.txt; echo "exit $?"
exit 5

$ sed -n '/^Summary/,/^Detailed/p' aide-report.txt
Summary:
  Total number of entries:	1214
  Added entries:		2
  Removed entries:		0
  Changed entries:		4

---------------------------------------------------
Added entries:
---------------------------------------------------

f++++++++++++++++++: /etc/cron.d/sysupdate
f++++++++++++++++++: /usr/sbin/.sh

---------------------------------------------------
Changed entries:
---------------------------------------------------

d > ... .c         : /etc
d < ... mc         : /etc/cron.d
f > ... mc  H      : /etc/passwd
d > ... mc         : /usr/sbin

---------------------------------------------------
Detailed information about changes:
```

All three are there. The **exit status** is a sum: 1 if files were added, 2 removed, 4 changed, so 5 is added and changed; a script or a cron job can act on it. Each line of a list starts with a summary of what changed:

- The first character is the file type: `f` file, `d` directory, `l` link.
- `+` everywhere means added, and `-` removed.
- Otherwise one place per attribute, in a fixed order: `>` or `<` for a size that grew or shrank and `=` for one that didn't, then a letter where an attribute changed, `.` where it was checked and is the same, and a space where it isn't checked. `m` and `c` are the times and `H` is the hash.

The detail section has the before and after of each one:

```console runnable
$ grep -A6 '^File: /etc/passwd$' aide-report.txt
File: /etc/passwd
 Size      : 1206                             | 1238
 Mtime     : 2026-11-08 01:21:21 +0000        | 2026-11-08 01:21:26 +0000
 Ctime     : 2026-11-08 01:21:21 +0000        | 2026-11-08 01:21:26 +0000
 SHA256    : S0zk7e3LNoB6TmZB2aokzwGGCYHzuFiH | 1qJBHwlUtRwfgB/vUZw2tGOKcHypYzez
             0irK7/uyd4k=                     | gtAXCyQCvHk=
```

AIDE says what changed, never why. The two directories changed because a file was added to each, and on a busy machine most changes are updates and edits someone meant to make. Reading a report means sorting the expected from the rest, which is why the database is updated after every planned change, so that the next report holds only surprises.

## Updating the database

Undo the intruder's changes, and check again:

```console runnable
$ sudo sed -i '/^toor:/d' /etc/passwd; sudo rm /etc/cron.d/sysupdate /usr/sbin/.sh

$ sudo aide -c /etc/aide/aide.conf --check > aide-report.txt; echo "exit $?"
exit 4

$ sed -n '/^Summary/,/^Detailed/p' aide-report.txt
Summary:
  Total number of entries:	1212
  Added entries:		0
  Removed entries:		0
  Changed entries:		4

---------------------------------------------------
Changed entries:
---------------------------------------------------

d > ... mc         : /etc
d < ... mc         : /etc/cron.d
f = ... mc  .      : /etc/passwd
d = ... mc         : /usr/sbin

---------------------------------------------------
Detailed information about changes:
```

The added files are gone, but `/etc/passwd` still counts as changed: its contents are the same again, and its times aren't. Once every change in a report is accounted for, **`--update`** checks and writes a new database in one pass, with the same report and the same exit status; copy it into place and the next check is clean:

```console runnable
$ sudo aide -c /etc/aide/aide.conf --update > /dev/null; echo "exit $?"
exit 4

$ sudo cp /var/lib/aide/aide.db.new /var/lib/aide/aide.db

$ sudo aide -c /etc/aide/aide.conf --check | head -n 2
Start timestamp: 2026-11-08 01:21:28 +0000 (AIDE 0.19.2)
AIDE found NO differences between database and filesystem. Looks okay!!
```

An intruder with root can change the database and the `aide` program as easily as anything else. A database worth trusting is kept read-only and off the machine, on read-only media or another host, along with a copy of the program, and checks run from there. On Ubuntu, `aide-common` adds `aideinit`, which builds the first database, and a daily job that checks and mails the report.

## Rules for packets

Suricata reads packets from an interface, puts them back together into flows and the protocols inside them, HTTP, DNS, TLS and the rest, and matches its **rules** against all of it. A rule is one line:

```console runnable
$ printf '%s\n' 'alert tcp any any -> any 7777 (msg:"LOCAL connection attempt to port 7777"; flow:to_server; flags:S; classtype:attempted-recon; sid:1000001; rev:1;)' 'alert http any any -> any any (msg:"LOCAL passwd file requested"; http.uri; content:"/etc/passwd"; classtype:web-application-attack; sid:1000002; rev:1;)' | sudo tee /etc/suricata/rules/local.rules
alert tcp any any -> any 7777 (msg:"LOCAL connection attempt to port 7777"; flow:to_server; flags:S; classtype:attempted-recon; sid:1000001; rev:1;)
alert http any any -> any any (msg:"LOCAL passwd file requested"; http.uri; content:"/etc/passwd"; classtype:web-application-attack; sid:1000002; rev:1;)
```

Before the parentheses is the **header**:

- **Action**: `alert` raises an alert; `pass` stops matching for the packet; `drop` and `reject` block it, which only work when Suricata runs as an IPS.
- **Protocol**: `tcp`, `udp`, `icmp`, `ip`, or an application protocol such as `http`, `dns` or `tls`, which Suricata recognises on any port.
- **Source, direction, destination**: addresses and ports, `any`, lists in brackets, `!` for not, and variables such as `$HOME_NET` and `$EXTERNAL_NET`, which `suricata.yaml` defines. `->` is one way, `<>` both.

Inside the parentheses are **options**, each ending with `;`:

- **`msg`**: the alert's text.
- **`flow:to_server`** and **`flags:S`**: a packet from the client, with only SYN set: the first packet of a connection.
- **`http.uri; content:"/etc/passwd"`**: `http.uri` is a **sticky buffer**: the `content` after it is looked for in the request's path, after Suricata has normalised it, not anywhere in the packet.
- **`classtype`**: a category from `classification.config`, which sets the alert's priority.
- **`sid`** and **`rev`**: the rule's number, and its revision. Local rules use numbers from 1000000 up, to stay clear of published rule sets.

The rules people run are mostly published sets: Emerging Threats Open has tens of thousands, and `suricata-update` downloads and merges them into `/var/lib/suricata/rules/suricata.rules`, the file `suricata.yaml` loads. This machine has no internet, so swap that file for the local one:

```console runnable
$ grep -n -A1 -E '^(default-rule-path|rule-files):' /etc/suricata/suricata.yaml
2308:default-rule-path: /var/lib/suricata/rules
2309-
2310:rule-files:
2311-  - suricata.rules

$ sudo sed -i 's|^  - suricata.rules$|  - /etc/suricata/rules/local.rules|' /etc/suricata/suricata.yaml

$ sudo suricata -T -c /etc/suricata/suricata.yaml
i: suricata: This is Suricata version 8.0.3 RELEASE running in SYSTEM mode
i: suricata: Configuration provided was successfully loaded. Exiting.
```

**`-T`** loads the configuration and every rule, reports problems and exits: run it after every change, since a rule with a mistake in it is skipped, not fatal.

## Running it

A real deployment watches the interface the traffic arrives on, or a switch port that copies it. Here, watch the loopback interface, and make traffic to it. `--af-packet` reads packets with the kernel's packet sockets, and `-D` makes it a daemon:

```console runnable
$ sudo suricata -c /etc/suricata/suricata.yaml --af-packet=lo -D
i: suricata: This is Suricata version 8.0.3 RELEASE running in SYSTEM mode

$ timeout 60 sh -c 'until grep -q "Engine started" /var/log/suricata/suricata.log; do sleep 0.5; done'

$ tail -n 3 /var/log/suricata/suricata.log
[445 - Suricata-Main] 2026-11-08 01:21:29 Info: runmodes: lo: creating 4 threads
[451 - W#01-lo] 2026-11-08 01:21:29 Info: ioctl: lo: MTU 65536
[445 - Suricata-Main] 2026-11-08 01:21:30 Notice: threads: Threads created -> W: 4 FM: 1 FR: 1   Engine started.
```

`Engine started` is the line to wait for, here after four worker threads were made to read `lo`. Now a connection attempt to port 7777, where nothing listens, and a web request for a path with `/etc/passwd` in it, from a small web server on port 8080:

```console runnable
$ nc -z -w 1 127.0.0.1 7777; echo "exit $?"
exit 1

$ python3 -m http.server 8080 --bind 127.0.0.1 --directory /tmp > /dev/null 2>&1 &
[1] 498

$ timeout 5 sh -c 'until ss -tln | grep -q ":8080 "; do sleep 0.2; done'; curl -s -o /dev/null -w '%{http_code}\n' --path-as-is http://127.0.0.1:8080/../../etc/passwd
404

$ timeout 30 sh -c 'until [ "$(grep -c LOCAL /var/log/suricata/fast.log)" -ge 2 ]; do sleep 0.5; done'; cat /var/log/suricata/fast.log
11/08/2026-01:21:30.677527  [**] [1:1000001:1] LOCAL connection attempt to port 7777 [**] [Classification: Attempted Information Leak] [Priority: 2] {TCP} 127.0.0.1:60252 -> 127.0.0.1:7777
11/08/2026-01:21:31.006339  [**] [1:1000002:1] LOCAL passwd file requested [**] [Classification: Web Application Attack] [Priority: 1] {TCP} 127.0.0.1:47388 -> 127.0.0.1:8080
```

The connection was refused and the request got a 404, and both raised alerts anyway: Suricata matched what was sent, not whether it worked. `--path-as-is` stops `curl` cleaning up the `..` itself, and the rule matched because Suricata cleaned it up before looking. **`fast.log`** has one line per alert: the time, `[GENERATOR:SID:REV]`, the message, the classification and priority, and the addresses. **`eve.json`** has every event as a JSON object, alerts and much more, which is what log collectors read:

```console runnable
$ jq -r .event_type /var/log/suricata/eve.json | sort | uniq -c
      2 alert
      1 fileinfo
      1 http

$ jq -c 'select(.event_type == "alert") | {src_ip, dest_ip, dest_port, sid: .alert.signature_id, severity: .alert.severity}' /var/log/suricata/eve.json
{"src_ip":"127.0.0.1","dest_ip":"127.0.0.1","dest_port":7777,"sid":1000001,"severity":2}
{"src_ip":"127.0.0.1","dest_ip":"127.0.0.1","dest_port":8080,"sid":1000002,"severity":1}

$ jq -c 'select(.event_type == "http") | .http | {hostname, url, http_method, status}' /var/log/suricata/eve.json
{"hostname":"127.0.0.1","url":"/../../etc/passwd","http_method":"GET","status":404}
```

An `http` event for every request, alert or not, and a `fileinfo` event for every file a response carried, here the 404 page, make a log of the traffic in their own right.

## Controlling it while it runs

**`suricatasc`** talks to a running Suricata over its Unix socket. Add a rule for pings, and reload the rules without stopping it:

```console runnable
$ echo 'alert icmp any any -> any any (msg:"LOCAL ping"; itype:8; sid:1000003; rev:1;)' | sudo tee -a /etc/suricata/rules/local.rules
alert icmp any any -> any any (msg:"LOCAL ping"; itype:8; sid:1000003; rev:1;)

$ sudo suricatasc -c reload-rules
{"message":"done","return":"OK"}

$ sudo suricatasc -c ruleset-stats
{"message":[{"id":0,"rules_loaded":3,"rules_failed":0,"rules_skipped":0}],"return":"OK"}

$ ping -c 1 -q 127.0.0.1 > /dev/null; timeout 30 sh -c 'until grep -q "LOCAL ping" /var/log/suricata/fast.log; do sleep 0.5; done'; grep -c 'LOCAL ping' /var/log/suricata/fast.log
1
```

Other commands are `uptime`, `iface-list`, `iface-stat lo`, `dump-counters` and `shutdown`. **`suricatactl`** is a separate tool for Suricata's file store, where it can save files it sees crossing the network; `suricatactl filestore prune --age 7d` deletes those older than a week. Stop it, and the web server:

```console runnable
$ sudo suricatasc -c shutdown
{"message":"Closing Suricata","return":"OK"}

$ kill %1
[1]+  Terminated                 python3 -m http.server 8080 --bind 127.0.0.1 --directory /tmp > /dev/null 2>&1
```

As a service, `suricata.service` starts it with `--af-packet` on the interfaces `suricata.yaml` lists. As an IPS, Suricata sits in the path of the traffic: with `-q 0` it reads packets from a netfilter queue that a firewall rule sends them to, and its `drop` rules decide which go on. Getting that wrong cuts a machine off, which is why most sites start with alerts only.

## Snort and OpenVAS

**Snort** came first, in 1998, and its rule language is the one Suricata reads: most Snort rules work in Suricata unchanged. Snort 3 is a rewrite of it. The two are interchangeable for most purposes; Suricata was built multi-threaded from the start, and adds the application-layer logging seen in `eve.json`.

**OpenVAS**, from Greenbone, is a different kind of tool: a **vulnerability scanner**. Where an IDS waits and watches, OpenVAS connects to every service on the hosts it's pointed at, works out what's running and in which version, and reports the known vulnerabilities and weak settings it finds, from a feed of tens of thousands of tests. It's `nmap`, from the first lesson of the module, taken much further, and it belongs with the tools that look for risk before an intruder does. Like any scan, it's for machines you're allowed to test.

Leave the lab machine:

```console runnable
$ exit
logout
```

```quiz
id: id-host-network
question: "An intruder adds a cron job over an encrypted SSH session. Which would notice?"
options:
  - text: "AIDE, at its next check, since a file was added; Suricata sees only encrypted traffic"
    correct: true
  - text: "Suricata, from the SSH traffic"
  - text: "Both at once"
  - text: "Neither"
explain: "Host-based detection sees the machine's files; network-based sees packets, and can't read inside encryption."
```

```quiz
id: id-aide-db-files
question: "Why does AIDE write `aide.db.new` instead of updating `aide.db`?"
options:
  - text: "So that a new database is used only once you've copied it into place, after reading the report"
    correct: true
  - text: "aide.db is read-only by design"
  - text: "Two files make it faster"
  - text: "aide.db.new is a backup"
explain: "database_out and database_in are separate; an update you haven't checked never becomes the baseline."
```

```quiz
id: id-aide-exit
question: "`aide --check` exits with status 6. What did it find?"
options:
  - text: "Removed and changed files: 2 plus 4"
    correct: true
  - text: "Six changed files"
  - text: "Added and removed files"
  - text: "An error in the configuration"
explain: "1 added, 2 removed, 4 changed, summed."
```

```quiz
id: id-aide-undo
question: "After a file in /etc is changed and changed back to the same contents, why does AIDE still report it?"
options:
  - text: "Its modification and change times differ from the database's"
    correct: true
  - text: "AIDE never forgets a change"
  - text: "The hash is of the old contents"
  - text: "Its inode number is part of every check"
explain: "The attributes include m and c; --update records the new ones once the change is accounted for."
```

```quiz
id: id-aide-trust
question: "Why keep AIDE's database, and a copy of the program, off the machine?"
options:
  - text: "An intruder with root could rewrite the database to match their changes, or replace aide"
    correct: true
  - text: "The database is too big"
  - text: "AIDE can't read local files"
  - text: "To share it between machines"
explain: "A check is only as trustworthy as the baseline; keep its hash, or the database itself, where the machine can't write."
```

```quiz
id: id-rule-header
question: "In `alert tcp $EXTERNAL_NET any -> $HOME_NET 22 (...)`, what is `$HOME_NET`?"
options:
  - text: "A variable from suricata.yaml: the networks being protected"
    correct: true
  - text: "The machine's own address"
  - text: "An environment variable of the shell"
  - text: "The interface Suricata reads"
explain: "address-groups in suricata.yaml define HOME_NET and EXTERNAL_NET, and rules refer to them."
```

```quiz
id: id-sticky
question: "What does `http.uri; content:\"/etc/passwd\";` match that `content:\"/etc/passwd\";` alone doesn't?"
options:
  - text: "Only the request's path, normalised, so that `/a/../etc/passwd` matches and a body mentioning it doesn't"
    correct: true
  - text: "Only GET requests"
  - text: "Only responses"
  - text: "The same, faster"
explain: "http.uri is a sticky buffer: the content after it is looked for in that part of the request, after decoding."
```

```quiz
id: id-refused
question: "A connection to a closed port raised an alert. Why, when nothing was reached?"
options:
  - text: "Suricata matches what was sent, the SYN, not whether the connection worked"
    correct: true
  - text: "The port was really open"
  - text: "The alert came from the RST"
  - text: "Suricata opens the port itself"
explain: "Alerts describe traffic; whether an attack succeeded is for whoever reads them to find out."
```

```quiz
id: id-openvas
question: "What does OpenVAS do that Suricata doesn't?"
options:
  - text: "It connects to hosts' services and reports known vulnerabilities and weak settings"
    correct: true
  - text: "It drops attack traffic"
  - text: "It records file hashes"
  - text: "It reads Snort rules"
explain: "A vulnerability scanner looks for risk actively; an IDS watches traffic passively."
```

## The commands

| Command | What it does |
| --- | --- |
| `aide -c CONF --config-check` | Checks a configuration |
| `aide -c CONF --init` | Builds a database, to `database_out` |
| `aide -c CONF --check` | Reports what changed since `database_in`; exit 1 added, 2 removed, 4 changed |
| `aide -c CONF --update` | Checks and writes a new database |
| `NAME = p+u+g+s+m+c+sha256`, `/path NAME`, `!/path` | Attribute groups and selection lines in `aide.conf` |
| `suricata -T -c YAML` | Tests a configuration and its rules |
| `suricata -c YAML --af-packet=IFACE -D` | Runs it on an interface, as a daemon |
| `/var/log/suricata/fast.log`, `eve.json` | One line per alert; every event as JSON |
| `suricatasc -c reload-rules`, `ruleset-stats`, `shutdown` | Controls a running Suricata |
| `suricatactl filestore prune` | Prunes the files Suricata stored |
| `suricata-update` | Downloads and merges published rule sets |

```mistakes
- **Using `aide.db.new` without reading the report.** Whatever changed becomes the baseline, an intruder's changes included.
- **Keeping the only database on the machine it checks.** Root can rewrite it.
- **Never updating the database.** Every report fills with planned changes, and nobody reads them.
- **Skipping `suricata -T`.** A rule with a mistake is skipped with a warning, and the alert never comes.
- **Local rules with low sids.** They clash with published sets; use 1000000 and up.
- **Expecting an alert to mean an attack worked.** It means traffic matched; finding out what happened is the next step.
- **Turning on `drop` rules before running them as alerts.** A wrong rule cuts the machine off.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: id-baseline
title: A baseline for AIDE
goal: |
  In the lab machine, `/etc/aide/aide.conf` is written, watching `/etc` and `/usr/sbin`, but AIDE has no database yet. Build the database and put it where the configuration's `database_in` says, so that `aide -c /etc/aide/aide.conf --check` runs and finds nothing.
setup: |
  lab stop
  lab run "mkdir -p /etc/aide /var/lib/aide && printf '%s\n' 'database_in=file:/var/lib/aide/aide.db' 'database_out=file:/var/lib/aide/aide.db.new' 'report_url=stdout' 'Watched = p+u+g+s+m+c+sha256' '/etc Watched' '/usr/sbin Watched' > /etc/aide/aide.conf"
hints:
  - '`aide -c /etc/aide/aide.conf --init` writes `database_out`.'
  - 'Copy it to the `database_in` path.'
checks:
  - name: a check finds nothing, then finds a new file in /usr/sbin
    run: |
      lab run 'aide -c /etc/aide/aide.conf --check > /dev/null 2>&1; echo $?; touch /usr/sbin/zz-check; aide -c /etc/aide/aide.conf --check 2>&1 | grep -c "^f+*: /usr/sbin/zz-check$"; rm -f /usr/sbin/zz-check'
    expect: |
      0
      1
solution: |
  lab run 'aide -c /etc/aide/aide.conf --init > /dev/null && cp /var/lib/aide/aide.db.new /var/lib/aide/aide.db'
```

```task
id: id-intruder
title: What changed since the baseline
goal: |
  In the lab machine, AIDE's database was built when the machine was clean, from `/etc/aide/aide.conf`. Since then someone has made three changes to give themselves a way back in. Find them with AIDE, undo all three, and update AIDE's database so that the next check finds nothing.
setup: |
  lab stop
  lab run "mkdir -p /etc/aide /var/lib/aide && printf '%s\n' 'database_in=file:/var/lib/aide/aide.db' 'database_out=file:/var/lib/aide/aide.db.new' 'report_url=stdout' 'Watched = p+u+g+s+m+c+sha256' '/etc Watched' '/usr/sbin Watched' > /etc/aide/aide.conf && aide -c /etc/aide/aide.conf --init > /dev/null && cp /var/lib/aide/aide.db.new /var/lib/aide/aide.db"
  lab run "echo 'sysop:x:0:0:root:/root:/bin/bash' >> /etc/passwd && echo '*/5 * * * * root /var/tmp/.sync' > /etc/cron.d/logsync && cp /usr/bin/bash /usr/sbin/.netd && chmod 4755 /usr/sbin/.netd"
hints:
  - '`aide -c /etc/aide/aide.conf --check` lists added and changed entries; read the details of the changed files.'
  - 'Look for an account with UID 0, a new file in `/etc/cron.d`, and a new setuid file.'
  - '`--update` writes `aide.db.new`, which then goes in place of `aide.db`.'
checks:
  - name: root is the only account with UID 0
    run: |
      lab run 'awk -F: "\$3 == 0 { print \$1 }" /etc/passwd'
    expect: root
  - name: the cron job and the setuid shell are gone
    run: lab run 'ls /etc/cron.d | grep -c logsync; find /usr/sbin -perm -4000 -name ".*" | wc -l'
    expect: |
      0
      0
  - name: a check finds nothing
    run: lab run 'aide -c /etc/aide/aide.conf --check > /dev/null 2>&1; echo $?'
    expect: "0"
solution: |
  lab run 'aide -c /etc/aide/aide.conf --check | sed -n "/^Added/,/^Detailed/p"'
  lab run 'sed -i "/^sysop:/d" /etc/passwd; rm /etc/cron.d/logsync /usr/sbin/.netd'
  lab run 'aide -c /etc/aide/aide.conf --update > /dev/null; cp /var/lib/aide/aide.db.new /var/lib/aide/aide.db'
```

```task
id: id-telnet-rule
title: An alert for a second telnet port
goal: |
  In the lab machine, write a Suricata rule in `/etc/suricata/rules/local.rules` that raises an alert for a TCP connection attempt to port 2323, a port often probed for telnet, with sid `1000010`, a message starting `LOCAL`, and the classtype `attempted-recon`. Then run Suricata as a daemon on the loopback interface, `lo`, with that rule loaded, and leave it running.
setup: |
  lab stop
hints:
  - 'The rule for port 7777 in the lesson is the pattern: `alert tcp any any -> any 2323 (msg:"..."; flow:to_server; flags:S; classtype:attempted-recon; sid:1000010; rev:1;)`.'
  - '`suricata -T -c /etc/suricata/suricata.yaml -S /etc/suricata/rules/local.rules` tests it; `-S` loads that file alone.'
  - '`--af-packet=lo -D` runs it on the loopback interface as a daemon.'
checks:
  - name: Suricata is running on lo
    run: lab run 'suricatasc -c iface-list 2>&1 | jq -c .message.ifaces'
    expect: '["lo"]'
  - name: a connection to port 2323 raises the alert, classified as attempted recon
    run: |
      lab run 'nc -z -w 1 127.0.0.1 2323; timeout 30 sh -c "until grep -q 1:1000010: /var/log/suricata/fast.log; do sleep 0.5; done"; grep -m1 1:1000010: /var/log/suricata/fast.log | grep -o -e "Classification: [A-Za-z ]*" -e "-> 127.0.0.1:2323"'
    expect: |
      Classification: Attempted Information Leak
      -> 127.0.0.1:2323
solution: |
  lab run 'printf "%s\n" "alert tcp any any -> any 2323 (msg:\"LOCAL telnet attempt on 2323\"; flow:to_server; flags:S; classtype:attempted-recon; sid:1000010; rev:1;)" > /etc/suricata/rules/local.rules'
  lab run 'suricata -T -c /etc/suricata/suricata.yaml -S /etc/suricata/rules/local.rules'
  lab run 'suricata -c /etc/suricata/suricata.yaml -S /etc/suricata/rules/local.rules --af-packet=lo -D > /dev/null 2>&1'
  lab run 'timeout 60 sh -c "until grep -q \"Engine started\" /var/log/suricata/suricata.log; do sleep 0.5; done"'
```
