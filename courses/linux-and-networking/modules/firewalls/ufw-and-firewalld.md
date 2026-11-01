---
id: ufw-and-firewalld
title: "ufw and firewalld"
summary: "Two firewall managers that write the rules for you: Ubuntu's `ufw`, with its default policies, `allow`, `deny` and `limit` rules, numbered status, application profiles, and the `iptables` chains and files behind it; and `firewalld`, the default on Fedora and Red Hat, with zones bound to interfaces and source addresses, services and ports, the runtime and the permanent configuration, rich rules, policies between zones, panic mode, and the nftables table it keeps; and why only one of them should run at a time."
minutes: 50
objectives:
  - Set `ufw`'s default policies, allow and limit traffic by port, address and application, and list, delete and reset its rules
  - Find the `iptables` rules and the files `ufw` writes
  - Put interfaces and source addresses in `firewalld` zones, and open services and ports in them
  - Tell `firewalld`'s runtime configuration from its permanent one, and keep a change with `--permanent` or `--runtime-to-permanent`
  - Write a rich rule, let traffic between zones through with a policy, and read the nftables table `firewalld` keeps
sources:
  - title: "ufw(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ufw.8.html
  - title: "Ubuntu Server: Firewalls"
    url: https://documentation.ubuntu.com/server/how-to/security/firewalls/
  - title: "firewall-cmd(1)"
    url: https://firewalld.org/documentation/man-pages/firewall-cmd.html
  - title: "firewalld: Zones"
    url: https://firewalld.org/documentation/zone/
resources:
  - title: "firewalld: Policies"
    url: https://firewalld.org/documentation/concepts.html
    kind: docs
    note: "How zones, policies, services and the runtime and permanent configurations fit together."
  - title: "firewalld.richlanguage(5)"
    url: https://firewalld.org/documentation/man-pages/firewalld.richlanguage.html
    kind: reference
    note: "Every element of a rich rule: family, source, destination, service, port, log, limit and action."
  - title: "ufw-framework(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ufw-framework.8.html
    kind: reference
    note: "The files under `/etc/ufw` and the chains `ufw` builds its rules in."
---

## ufw

Start the lab machine and its networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/fw-lab
```

Writing every rule by hand suits a router with many networks. A server that wants SSH and the web open and the rest shut does better with a **manager**: a program that takes short commands, writes the rules, and loads them at boot. **`ufw`**, the *uncomplicated firewall*, is Ubuntu's. It starts off:

```console runnable
$ sudo ufw status
Status: inactive

$ grep -E '^(IPV6|DEFAULT_)' /etc/default/ufw
IPV6=yes
DEFAULT_INPUT_POLICY="DROP"
DEFAULT_OUTPUT_POLICY="ACCEPT"
DEFAULT_FORWARD_POLICY="DROP"
DEFAULT_APPLICATION_POLICY="SKIP"
```

**`/etc/default/ufw`** holds its defaults: IPv6 too, incoming and routed traffic dropped, outgoing accepted. **`ufw default allow|deny|reject incoming|outgoing|routed`** changes them.

Enabling `ufw` drops every incoming connection no rule allows, so allow SSH first, the way you came in on a real server. **`ufw allow PORT/PROTOCOL`** makes one rule for IPv4 and one for IPv6:

```console runnable
$ sudo ufw allow 22/tcp
Rules updated
Rules updated (v6)

$ sudo ufw enable
Firewall is active and enabled on system startup
```

Over SSH, `ufw enable` asks first whether to go on, as it may cut the session; **`--force`** skips the question. The rules are in place at once and at every boot. **`status verbose`** shows them and the defaults:

```console runnable
$ sudo ufw status verbose
Status: active
Logging: on (low)
Default: deny (incoming), allow (outgoing), deny (routed)
New profiles: skip

To                         Action      From
--                         ------      ----
22/tcp                     ALLOW IN    Anywhere
22/tcp (v6)                ALLOW IN    Anywhere (v6)
```

## Rules

A rule can name a port, a service from `/etc/services`, a source and a destination. Open the web server to everyone, and the admin page to `pc1` alone:

```console runnable
$ sudo ufw allow 80/tcp
Rule added
Rule added (v6)

$ sudo ufw allow from 192.168.10.11 to any port 8080 proto tcp
Rule added

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (28) Connection timed out after 2001 milliseconds
```

`from 192.168.10.11` is an IPv4 address, so that rule has no IPv6 twin. **`deny`** drops, **`reject`** answers, and **`limit`** allows a connection unless it is the sixth or later from its address in 30 seconds, which slows down password guessing. Replace the SSH rule with a limit, and open seven connections from `pc2` in a row:

```console runnable
$ sudo ufw limit 22/tcp
Rule updated
Rule updated (v6)

$ for i in 1 2 3 4 5 6 7; do sudo ip netns exec pc2 nc -z -w 1 192.168.10.1 22 2>/dev/null; printf '%s ' $?; done; echo
0 0 0 0 0 1 1
```

`nc -z` exits 0 when it connects, and `2>/dev/null` hides the line it writes about each connection. The sixth connection and the seventh were turned away, and the next would be too, until fewer than six of `pc2`'s attempts fall within the last 30 seconds. **`status numbered`** numbers the rules, and **`delete N`** deletes one; it asks first, and `--force` answers for it. Delete rule 5, which opened the web server over IPv6:

```console runnable
$ sudo ufw status numbered
Status: active

     To                         Action      From
     --                         ------      ----
[ 1] 22/tcp                     LIMIT IN    Anywhere
[ 2] 80/tcp                     ALLOW IN    Anywhere
[ 3] 8080/tcp                   ALLOW IN    192.168.10.11
[ 4] 22/tcp (v6)                LIMIT IN    Anywhere (v6)
[ 5] 80/tcp (v6)                ALLOW IN    Anywhere (v6)

$ sudo ufw --force delete 5
Rule deleted (v6)
```

**Application profiles** in `/etc/ufw/applications.d` name a program's ports, and packages ship them. **`ufw app list`** lists them, and `ufw allow OpenSSH` would open what the profile says:

```console runnable
$ sudo ufw app list
Available applications:
  Apache
  Apache Full
  Apache Secure
  Bind9
  Dovecot IMAP
  Dovecot POP3
  Dovecot Secure IMAP
  Dovecot Secure POP3
  Nginx Full
  Nginx HTTP
  Nginx HTTPS
  Nginx QUIC
  OpenSSH
  Postfix
  Postfix SMTPS
  Postfix Submission
  Samba
  Squid
  iperf3

$ sudo ufw app info OpenSSH
Profile: OpenSSH
Title: Secure shell server, an rshd replacement
Description: OpenSSH is a free implementation of the Secure Shell protocol.

Port:
  22/tcp
```

## What ufw writes

`ufw` is a front end for `iptables`. It keeps its rules in **`/etc/ufw/user.rules`** and **`/etc/ufw/user6.rules`**, each rule after a `### tuple` comment that says what it was made from:

```console runnable
$ sudo grep -E '^(### tuple|-A)' /etc/ufw/user.rules
### tuple ### limit tcp 22 0.0.0.0/0 any 0.0.0.0/0 in
-A ufw-user-input -p tcp --dport 22 -m conntrack --ctstate NEW -m recent --set
-A ufw-user-input -p tcp --dport 22 -m conntrack --ctstate NEW -m recent --update --seconds 30 --hitcount 6 -j ufw-user-limit
-A ufw-user-input -p tcp --dport 22 -j ufw-user-limit-accept
### tuple ### allow tcp 80 0.0.0.0/0 any 0.0.0.0/0 in
-A ufw-user-input -p tcp --dport 80 -j ACCEPT
### tuple ### allow tcp 8080 0.0.0.0/0 any 192.168.10.11 in
-A ufw-user-input -p tcp --dport 8080 -s 192.168.10.11 -j ACCEPT
-A ufw-after-logging-input -j LOG --log-prefix "[UFW BLOCK] " -m limit --limit 3/min --limit-burst 10
-A ufw-after-logging-forward -j LOG --log-prefix "[UFW BLOCK] " -m limit --limit 3/min --limit-burst 10
-A ufw-logging-deny -j LOG --log-prefix "[UFW BLOCK] " -m limit --limit 3/min --limit-burst 10
-A ufw-logging-allow -j LOG --log-prefix "[UFW ALLOW] " -m limit --limit 3/min --limit-burst 10
-A ufw-user-limit -m limit --limit 3/minute -j LOG --log-prefix "[UFW LIMIT BLOCK] "
-A ufw-user-limit -j REJECT
-A ufw-user-limit-accept -j ACCEPT
```

`limit` is the `recent` match: it remembers each address's new connections, and sends the sixth in 30 seconds to `ufw-user-limit`, which rejects it. The rules go into chains named `ufw-…`, which `ufw` hooks into `INPUT`, `FORWARD` and `OUTPUT`:

```console runnable
$ sudo iptables -S INPUT
-P INPUT DROP
-A INPUT -j ufw-before-logging-input
-A INPUT -j ufw-before-input
-A INPUT -j ufw-after-input
-A INPUT -j ufw-after-logging-input
-A INPUT -j ufw-reject-input
-A INPUT -j ufw-track-input

$ sudo iptables -S | grep -c '^-N ufw'
32
```

`iptables -S` lists rules the way `iptables-save` writes them, and `-N` lines are the chains it makes: 32 of `ufw`'s own. `ufw-before-input` comes from **`/etc/ufw/before.rules`**, which `ufw` ships with the loopback, replies, ICMP and DHCP allowed, and **`ufw-user-input`** holds your rules. It is `iptables-nft`, so `nft list ruleset` shows the same rules in the tables `ip filter` and `ip6 filter`. **`ufw disable`** stops it, and **`ufw reset`** deletes your rules, keeping a copy of each file:

```console runnable
$ sudo ufw disable
Firewall stopped and disabled on system startup

$ sudo ufw --force reset | head -2
Backing up 'user.rules' to '/etc/ufw/user.rules.20261101_091833'
Backing up 'before.rules' to '/etc/ufw/before.rules.20261101_091833'

$ sudo nft list tables
table ip filter
table ip6 filter

$ sudo iptables -S INPUT
-P INPUT ACCEPT
-A INPUT -j ufw-before-logging-input
-A INPUT -j ufw-before-input
-A INPUT -j ufw-after-input
-A INPUT -j ufw-after-logging-input
-A INPUT -j ufw-reject-input
-A INPUT -j ufw-track-input
```

`ufw disable` set the policies to `ACCEPT` and emptied its chains, but left the tables, the chains and the jumps to them behind. Clear them before another manager starts:

```console runnable
$ sudo nft flush ruleset
```

## firewalld

**`firewalld`** is the manager on Fedora, Red Hat and their kin, and it is in Ubuntu too. It runs as a daemon and is driven with **`firewall-cmd`**. It writes nftables rules into a table of its own. Run one manager at a time: two each believe their rules are the whole firewall, and the last lesson showed how a second table can drop what the first accepts. Start it:

```console runnable
$ sudo systemctl start firewalld

$ sudo firewall-cmd --state
running

$ sudo firewall-cmd --get-default-zone
public
```

`firewalld` sorts traffic into **zones**. Each interface and source address belongs to one, and a packet takes the zone of its source address if one claims it, of its interface if not, and the **default zone** last. A zone says which services and ports it lets in. **`--list-all`** shows one:

```console runnable
$ sudo firewall-cmd --list-all
public (default, active)
  target: default
  ingress-priority: 0
  egress-priority: 0
  icmp-block-inversion: no
  interfaces:
  sources:
  services: dhcpv6-client ssh
  ports:
  protocols:
  forward: yes
  masquerade: no
  forward-ports:
  source-ports:
  icmp-blocks:
  rich rules:
```

**`target`** is what happens to a packet the zone does not let in: `default` rejects it, and `ACCEPT`, `DROP` and `%%REJECT%%` say so outright. The two priorities order zones that could both claim a packet. **`interfaces`** and **`sources`** are what the zone claims: none yet, so every packet takes the default zone. **`services`**, **`ports`** and **`protocols`** are what it lets in; **`forward`** lets traffic through between its own interfaces, **`masquerade`** hides routed traffic behind the machine's address, which the next module is about, and **`forward-ports`** sends a port on to another. The ICMP lines block ICMP types, and **`rich rules`** are the subject of a section below.

`public` lets in SSH and the replies a DHCPv6 client waits for, and rejects everything else with an ICMP *administratively prohibited*, which `curl` reports as a failed connection:

```console runnable
$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1/ | head -1
curl: (7) Failed to connect to 192.168.10.1 port 80 after 0 ms: Could not connect to server
```

## Runtime and permanent

`firewalld` keeps two configurations. The **runtime** one is what runs; a plain `firewall-cmd` change goes there, works at once, and is lost when `firewalld` restarts or reloads. The **permanent** one is in files, read at start; **`--permanent`** changes it, and nothing runs it until **`--reload`**. Open the web server at runtime, and reload:

```console runnable
$ sudo firewall-cmd --add-service=http
success

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1/ | head -1
lab1 got GET / HTTP/1.1 from 192.168.10.12

$ sudo firewall-cmd --reload
success

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1/ | head -1
curl: (7) Failed to connect to 192.168.10.1 port 80 after 0 ms: Could not connect to server
```

The reload threw the runtime change away. Make it permanent, and reload to run it:

```console runnable
$ sudo firewall-cmd --permanent --add-service=http
success

$ sudo firewall-cmd --reload
success

$ sudo firewall-cmd --list-services
dhcpv6-client http ssh
```

A **service** is a name for ports, in `/usr/lib/firewalld/services`; **`--info-service`** shows one, and **`--add-port=8080/tcp`** opens a port with no service:

```console runnable
$ sudo firewall-cmd --info-service=http
http
  ports: 80/tcp
  protocols:
  source-ports:
  modules:
  destination:
  includes:
  helpers:
```

## A zone for the admin

A zone of your own, holding `pc1`'s address, lets the admin in where others are not. Zones come with the package, such as `home`, `work`, `internal` and `dmz`, but `home` and `internal` let in Samba's client, whose NetBIOS helper this lab's kernel does not have: `firewalld` fails to load them here. A new zone is **`--new-zone`**, always `--permanent`:

```console runnable
$ sudo firewall-cmd --permanent --new-zone=admin
success

$ sudo firewall-cmd --permanent --zone=admin --add-source=192.168.10.11
success

$ sudo firewall-cmd --permanent --zone=admin --add-service=ssh
success

$ sudo firewall-cmd --permanent --zone=admin --add-port=8080/tcp
success

$ sudo firewall-cmd --reload
success

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (7) Failed to connect to 192.168.10.1 port 8080 after 0 ms: Could not connect to server

$ sudo firewall-cmd --get-active-zones
admin
  sources: 192.168.10.11
public (default)
```

`pc1`'s packets took the `admin` zone by their source address, and `pc2`'s fell through to `public`. The permanent configuration is in **`/etc/firewalld`**, a file per zone you made or changed, beside the shipped ones in `/usr/lib/firewalld`, which it overrides:

```console runnable
$ sudo ls /etc/firewalld/zones
admin.xml  admin.xml.old  public.xml

$ sudo cat /etc/firewalld/zones/admin.xml
<?xml version="1.0" encoding="utf-8"?>
<zone>
  <service name="ssh"/>
  <port port="8080" protocol="tcp"/>
  <source address="192.168.10.11"/>
</zone>
```

`public.xml` is there because `http` was added to `public` for good, and `admin.xml.old` is `admin.xml` as it was before its last change. Each element is one setting: a service, a port, a source.

## Rich rules

A **rich rule** says more than a service can: a family, a source, a destination, a service or port, logging, a limit, and an action. Turn `pc2` away from SSH, which `public` allows:

```console runnable
$ sudo firewall-cmd --add-rich-rule='rule family="ipv4" source address="192.168.10.12" service name="ssh" reject'
success

$ sudo ip netns exec pc2 nc -zv -w 2 192.168.10.1 22
nc: connect to 192.168.10.1 port 22 (tcp) failed: Connection refused

$ sudo firewall-cmd --list-rich-rules
rule family="ipv4" source address="192.168.10.12" service name="ssh" reject
```

That was a runtime change. **`--runtime-to-permanent`** copies the whole runtime configuration to the permanent one, which keeps what you tried once it works.

## Between zones

Zones say what comes **in** to the machine. What it **routes** from one zone to another is a **policy**'s, and with no policy, routed traffic is rejected too: `pc2` cannot reach `web` through `lab1`:

```console runnable
$ sudo ip netns exec pc2 curl -sS -m 2 http://172.16.0.10/ | head -1
curl: (7) Failed to connect to 172.16.0.10 port 80 after 0 ms: Could not connect to server
```

A policy names its **ingress** zones, where traffic comes from, and its **egress** zones, where it goes, and lets services through as a zone lets them in. Put `dmz0` in the `dmz` zone, at runtime, and keep it, with the rich rule from before, by `--runtime-to-permanent`:

```console runnable
$ sudo firewall-cmd --zone=dmz --change-interface=dmz0
success

$ sudo firewall-cmd --runtime-to-permanent
success
```

Then let `public` reach the web servers in `dmz`:

```console runnable
$ sudo firewall-cmd --permanent --new-policy=lan-to-dmz
success

$ sudo firewall-cmd --permanent --policy=lan-to-dmz --add-ingress-zone=public
success

$ sudo firewall-cmd --permanent --policy=lan-to-dmz --add-egress-zone=dmz
success

$ sudo firewall-cmd --permanent --policy=lan-to-dmz --add-service=http
success

$ sudo firewall-cmd --reload
success

$ for pc in pc1 pc2; do printf '%s: ' $pc; sudo ip netns exec $pc curl -sS -m 2 http://172.16.0.10/ 2>&1 | head -1; done
pc1: curl: (7) Failed to connect to 172.16.0.10 port 80 after 0 ms: Could not connect to server
pc2: web got GET / HTTP/1.1 from 192.168.10.12

$ sudo firewall-cmd --get-active-zones
admin
  sources: 192.168.10.11
dmz
  interfaces: dmz0
public (default)

$ sudo firewall-cmd --get-policies
allow-host-ipv6 lan-to-dmz
```

`pc2`, in `public` as the default zone, reached `web`. `pc1` did not: its address puts it in `admin`, which the policy does not name. A policy covers traffic one way, from its ingress zones to its egress zones, and the replies come back as part of the connection. **`--info-policy=NAME`** shows one. `firewalld` ships one policy of its own, **`allow-host-ipv6`**, which lets in the ICMPv6 that IPv6 needs.

## What firewalld writes

`firewalld` keeps everything in one nftables table, **`inet firewalld`**, rebuilt on each reload. Its `input` chain sends each packet to the chains of its zone:

```console runnable
$ sudo nft list chain inet firewalld filter_INPUT
table inet firewalld {
	chain filter_INPUT {
		type filter hook input priority filter + 10; policy accept;
		ct state { established, related } accept
		ct status dnat accept
		iifname "lo" accept
		ct state invalid drop
		jump filter_INPUT_POLICIES
		reject with icmpx admin-prohibited
	}
}
```

Its chains sit at `filter + 10`, after any table of yours at `filter`. Do not change its table with `nft`: the next reload rebuilds it. Its own settings are in **`/etc/firewalld/firewalld.conf`**; this lab's sets **`IPv6_rpfilter=no`**, as the kernel lacks the `fib` lookup in `inet` tables that the reverse-path check uses:

```console runnable
$ sudo grep '^IPv6_rpfilter' /etc/firewalld/firewalld.conf
IPv6_rpfilter=no
```

**Panic mode** drops every packet in and out, for when a machine is under attack:

```console runnable
$ sudo firewall-cmd --panic-on
success

$ sudo ip netns exec pc1 ping -c 1 -W 1 192.168.10.1 | tail -2 | head -1
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo firewall-cmd --panic-off
success
```

Stop `firewalld`, which takes its table away with it:

```console runnable
$ sudo systemctl stop firewalld

$ sudo nft list ruleset

$ exit
logout
```

```mistakes
- **`ufw enable` before `ufw allow ssh`, over SSH.** Incoming connections are dropped from then on; allow SSH first.
- **Running `ufw` and `firewalld` at once.** Each writes its own rules, and a packet must pass both.
- **A `ufw` rule with an IPv4 source, expecting IPv6 to follow.** Only rules without an address get a `(v6)` twin.
- **Deleting `ufw` rules by an old number.** The numbers move after each delete; run `ufw status numbered` again.
- **A `firewall-cmd` change without `--permanent`.** It is gone at the next reload or boot; add `--permanent`, or run `--runtime-to-permanent`.
- **`--permanent` without `--reload`.** The files change and the running rules do not.
- **Expecting a zone's services to cover routed traffic.** Zones are for traffic to the machine; traffic between zones needs a policy.
- **Editing `ufw`'s or `firewalld`'s rules with `nft` or `iptables`.** The manager rewrites them at its next change.
```

```quiz
id: uf-allow-first
question: "On a server you reach over SSH, why run `ufw allow 22/tcp` before `ufw enable`?"
options:
  - text: "Enabling drops every incoming connection no rule allows, and new SSH connections would be among them"
    correct: true
  - "`ufw enable` fails when no rules exist"
  - "`ufw allow` does nothing once `ufw` is enabled"
  - "SSH is allowed by default only before enabling"
explain: "The default incoming policy is to drop; a rule for SSH has to be in place when it starts."
```

```quiz
id: uf-limit
question: "What does `ufw limit 22/tcp` do?"
options:
  - text: "Allows SSH, but refuses an address its sixth new connection within 30 seconds"
    correct: true
  - "Allows six SSH sessions at a time in total"
  - "Slows SSH traffic to a fixed rate"
  - "Allows SSH from the local network only"
explain: "It is `iptables`' `recent` match: each address's new connections are remembered, and too many in 30 seconds are rejected."
```

```quiz
id: uf-files
question: "Where does `ufw` keep the rules you add?"
options:
  - text: "In `/etc/ufw/user.rules` and `/etc/ufw/user6.rules`"
    correct: true
  - "In `/etc/default/ufw`"
  - "In `/etc/nftables.conf`"
  - "Only in the kernel"
explain: "`/etc/default/ufw` holds the defaults; your rules are in the user rules files, loaded into the `ufw-user-input` chain and the like."
```

```quiz
id: fd-zone-pick
question: "`192.168.10.11` is a source in the zone `admin`, and the interface it comes in on is in `public`. Which zone's rules apply to its packets?"
options:
  - text: "`admin`: a source address's zone comes before the interface's"
    correct: true
  - "`public`: the interface's zone always wins"
  - "Both, one after the other"
  - "The default zone"
explain: "`firewalld` picks the zone of a packet's source address if one claims it, then its interface's, then the default zone."
```

```quiz
id: fd-reload
question: "You run `firewall-cmd --add-port=8080/tcp`, then `firewall-cmd --reload`. Is port 8080 open?"
options:
  - text: "No: the change was runtime only, and the reload loaded the permanent configuration"
    correct: true
  - "Yes: a reload keeps runtime changes"
  - "Yes, until the next boot"
  - "No: `--add-port` needs a zone"
explain: "Without `--permanent` a change lives only in the runtime configuration; `--runtime-to-permanent` would have kept it."
```

```quiz
id: fd-permanent
question: "You run `firewall-cmd --permanent --add-service=http`. When does it take effect?"
options:
  - text: "After `firewall-cmd --reload`, or when `firewalld` starts next"
    correct: true
  - "At once, and at every boot"
  - "Only at the next boot"
  - "Never, until it is also added without `--permanent`"
explain: "`--permanent` changes the files; the running rules come from them at a reload or a start."
```

```quiz
id: fd-policy
question: "`pc1`'s interface is in `public` and a server's in `dmz`. What lets `pc1` reach the server's web page through the machine?"
options:
  - text: "A policy with `public` as its ingress zone, `dmz` as its egress zone, and `http` allowed"
    correct: true
  - "Adding `http` to the `dmz` zone"
  - "Adding `http` to the `public` zone"
  - "Nothing: `forward: yes` already allows it"
explain: "Zones filter traffic to the machine; traffic between zones is a policy's, and is rejected without one."
```

```quiz
id: fd-table
question: "Where does `firewalld` keep its rules in the kernel?"
options:
  - text: "In the nftables table `inet firewalld`, rebuilt at every reload"
    correct: true
  - "In `iptables`' `filter` table"
  - "In the table `inet filter`"
  - "In `/etc/firewalld`"
explain: "`/etc/firewalld` holds the permanent configuration; the kernel's rules are in its own table, `inet firewalld`."
```

```task
id: uf-server
title: A server behind ufw
goal: |
  In the lab machine, with `fw-lab`'s networks, turn `ufw` on so that it drops incoming connections by default, and allows SSH on port 22 and the web server on port 80 from anyone, over IPv4 and IPv6, and the admin page on port 8080 from `pc1`, at `192.168.10.11`, alone.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - '`sudo ufw allow 22/tcp` and `sudo ufw allow 80/tcp` make a rule for each family.'
  - '`sudo ufw allow from 192.168.10.11 to any port 8080 proto tcp`'
  - '`sudo ufw enable` turns it on; over SSH it asks first, and `--force` answers for it.'
checks:
  - name: ufw is on
    run: |
      lab run 'ufw status | head -1'
    expect: "Status: active"
  - name: SSH and the web are open to pc2, over IPv4 and IPv6
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1/ | head -1; for a in 192.168.10.1 fd00:10::1; do ip netns exec pc2 nc -z -w 2 $a 22 && echo "$a ssh open"; done'
    expect: "lab1 got GET / HTTP/1.1 from 192.168.10.12\n192.168.10.1 ssh open\nfd00:10::1 ssh open"
  - name: the admin page is pc1's alone, and other ports are closed
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1; ip netns exec pc2 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin; systemd-run -q --unit=fw-extra /usr/bin/python3 /usr/local/lib/lab/backend extra 9090; for i in $(seq 50); do [ -n "$(ss -Hltn "sport = :9090")" ] && break; sleep 0.1; done; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:9090/ | grep -c extra; systemctl stop fw-extra'
    expect: "admin got GET / HTTP/1.1 from 192.168.10.11\n0\n0"
solution: |
  lab
  sudo ufw allow 22/tcp
  sudo ufw allow 80/tcp
  sudo ufw allow from 192.168.10.11 to any port 8080 proto tcp
  sudo ufw --force enable
```

```task
id: fd-admin-zone
title: A zone for the admin
goal: |
  In the lab machine, with `fw-lab`'s networks and `firewalld` running, give `pc1`, at `192.168.10.11`, a zone of its own, `admin`, that lets in SSH and the admin page on port 8080. `pc2` must still be turned away from the admin page, and the zone must survive a reload of `firewalld`.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; systemctl start firewalld' >/dev/null 2>&1
hints:
  - 'A new zone is made with `--permanent --new-zone=admin`, then `firewall-cmd --reload`.'
  - '`--zone=admin --add-source=192.168.10.11` puts `pc1` in it.'
  - '`--add-service=ssh` and `--add-port=8080/tcp`, each with `--permanent --zone=admin`.'
checks:
  - name: the zone admin holds pc1's address
    run: |
      lab run 'firewall-cmd --permanent --zone=admin --list-sources 2>&1'
    expect: "192.168.10.11"
  - name: after a reload, pc1 gets the admin page and SSH, and pc2 does not get the page
    run: |
      lab run 'firewall-cmd --reload >/dev/null; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1; ip netns exec pc1 nc -z -w 2 192.168.10.1 22 && echo ssh; ip netns exec pc2 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin'
    expect: "admin got GET / HTTP/1.1 from 192.168.10.11\nssh\n0"
solution: |
  lab
  sudo firewall-cmd --permanent --new-zone=admin
  sudo firewall-cmd --permanent --zone=admin --add-source=192.168.10.11
  sudo firewall-cmd --permanent --zone=admin --add-service=ssh
  sudo firewall-cmd --permanent --zone=admin --add-port=8080/tcp
  sudo firewall-cmd --reload
```

```task
id: fd-rich-ban
title: Turn one address away for good
goal: |
  In the lab machine, with `fw-lab`'s networks and `firewalld` running, turn `pc2`, at `192.168.10.12`, away from SSH on port 22 with a rich rule, leaving SSH open to `pc1`. The rule must still be there after `firewalld` reloads.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; systemctl start firewalld' >/dev/null 2>&1
hints:
  - 'A rich rule: `rule family="ipv4" source address="192.168.10.12" service name="ssh" reject`'
  - '`--add-rich-rule=''...''` adds it; with `--permanent` and a `--reload`, or `--runtime-to-permanent` after, it stays.'
checks:
  - name: after a reload, pc2 cannot reach SSH and pc1 can
    run: |
      lab run 'firewall-cmd --reload >/dev/null; ip netns exec pc2 nc -z -w 2 192.168.10.1 22 && echo "pc2 open" || echo "pc2 closed"; ip netns exec pc1 nc -z -w 2 192.168.10.1 22 && echo "pc1 open" || echo "pc1 closed"'
    expect: "pc2 closed\npc1 open"
  - name: the rule is a rich rule for pc2's address
    run: |
      lab run 'firewall-cmd --permanent --list-rich-rules | grep -c 192.168.10.12'
    expect: "1"
solution: |
  lab
  sudo firewall-cmd --permanent --add-rich-rule='rule family="ipv4" source address="192.168.10.12" service name="ssh" reject'
  sudo firewall-cmd --reload
```
