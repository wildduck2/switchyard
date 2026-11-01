---
id: blocking-attacks
title: "Blocking attacks"
summary: "Slowing down floods and password guessing: `limit rate` and its burst, and `over` for what passes the rate; a limit for each address, kept in a dynamic set; `ct count`, which caps the connections an address holds open; `fail2ban`, which reads the logs, counts each address's failed logins, and bans it with a firewall rule for a while, with its jails, `jail.local`, `fail2ban-client` and `fail2ban-regex`; and OpenSSH's own penalties for addresses that fail."
minutes: 45
objectives:
  - Limit the rate of packets or new connections with `limit rate`, its burst and `over`
  - Give each source address a limit of its own with a dynamic set
  - Cap the connections an address holds open with `ct count`
  - Ban addresses that fail to log in over SSH with a `fail2ban` jail, and read, ban and unban with `fail2ban-client`
  - Test a `fail2ban` filter against a log line with `fail2ban-regex`
sources:
  - title: "nftables wiki: Rate limiting matchings"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Rate_limiting_matchings
  - title: "nftables wiki: Meters"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Meters
  - title: "jail.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/jail.conf.5.html
  - title: "fail2ban-client(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/fail2ban-client.1.html
resources:
  - title: "nftables wiki: Connlimits"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Connlimits
    kind: reference
    note: "`ct count`, for all connections or for each address."
  - title: "sshd_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sshd_config.5.html
    kind: reference
    note: "`PerSourcePenalties`, `PerSourceNetBlockSize` and `MaxStartups`, the server's own defences."
  - title: "fail2ban"
    url: https://github.com/fail2ban/fail2ban
    kind: tool
    note: "The project, with its filters and actions, and the wiki on writing a jail of your own."
---

## Floods and guesses

Start the lab machine and its networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/fw-lab
```

A server on a network meets two common nuisances. A **flood** sends packets or opens connections faster than the server can serve them, and its real users wait. A **guesser** tries one password after another over SSH, and needs only one right guess. A firewall cannot tell a guess from a login, but it can slow both down: it can limit how fast packets come, from everyone or from each address, and ban an address that has failed too often.

## Limiting a rate

**`limit rate N/second`**, or `/minute`, `/hour` and `/day`, matches packets up to that rate. It works as a bucket of tokens: each packet that matches takes one, the bucket fills again at the rate, and **`burst N packets`** is its size, how many may come at once when it is full. **`limit rate over`** matches the other packets, those beyond the rate, which makes a rule that drops them. Let in no more than two pings a second, after a burst of two:

```console runnable
$ sudo nft add table inet filter

$ sudo nft add chain inet filter input '{ type filter hook input priority filter; }'

$ sudo nft add rule inet filter input icmp type echo-request limit rate over 2/second burst 2 packets drop

$ sudo ip netns exec pc2 ping -c 10 -i 0.1 -W 1 192.168.10.1 | tail -2 | head -1
10 packets transmitted, 3 received, 70% packet loss, time 938ms
```

Ten pings in a second: the first two took the burst, another came through as the bucket filled again, and the rest were dropped. One limit like this is shared: a flood from one address uses up the rate, and everyone else's pings are dropped with it.

## One limit for each address

A limit can live inside a set's element, so each address gets a bucket of its own. A dynamic set, as in the sets lesson, with **`update @NAME { ip saddr limit rate over … }`**: the rule adds the address with its own limit, or finds it there, and matches when that address has gone over. Let each address open three new SSH connections a minute, and reset the rest:

```console runnable
$ sudo nft flush chain inet filter input

$ sudo nft add set inet filter ssh_rate '{ type ipv4_addr; flags dynamic, timeout; timeout 1m; }'

$ sudo nft add rule inet filter input tcp dport 22 ct state new update @ssh_rate '{ ip saddr limit rate over 3/minute burst 3 packets }' reject with tcp reset

$ for i in 1 2 3 4 5 6; do sudo ip netns exec pc2 nc -z -w 1 192.168.10.1 22 2>/dev/null; printf '%s ' $?; done; echo
0 0 0 1 1 1

$ sudo ip netns exec pc1 nc -z -w 1 192.168.10.1 22 2>/dev/null; echo $?
0

$ sudo nft list set inet filter ssh_rate
table inet filter {
	set ssh_rate {
		type ipv4_addr
		size 65535
		flags dynamic,timeout
		timeout 1m
		elements = { 192.168.10.11 limit rate over 3/minute burst 3 packets expires 59s843ms,
			     192.168.10.12 limit rate over 3/minute burst 3 packets expires 59s714ms }
	}
}
```

`pc2`'s first three connections took its burst, and the next were reset. `pc1` has a bucket of its own, still full. **`ct state new`** applies the limit to new connections only, so a long SSH session is never cut. The set lists each address with its limit and when it expires; `timeout 1m` forgets an address that has been quiet for a minute, and its bucket with it. This is the same as `ufw limit` in the `ufw` lesson, which used `iptables`' `recent` match. `nft` used to call such a set a **meter**, and `nft list meters` still lists them.

## Counting connections

A rate counts how fast connections come. **`ct count over N`** counts how many an address holds open at once, from conntrack's table, and matches when there are more than `N`. In a dynamic set, the count is kept for each address. Let each address hold two connections to the admin page:

```console runnable
$ sudo nft flush ruleset

$ sudo nft add table inet filter

$ sudo nft add chain inet filter input '{ type filter hook input priority filter; }'

$ sudo nft add set inet filter conns '{ type ipv4_addr; flags dynamic; }'

$ sudo nft add rule inet filter input tcp dport 8080 ct state new add @conns '{ ip saddr ct count over 2 }' reject with tcp reset
```

Open two connections from `pc2` and leave them open: `nc` with nothing to send keeps a connection until `timeout` stops it twenty seconds later. Then try a third, and one from `pc1`:

```console runnable
$ (sudo timeout 20 ip netns exec pc2 nc 192.168.10.1 8080 < /dev/null > /dev/null 2>&1 &); (sudo timeout 20 ip netns exec pc2 nc 192.168.10.1 8080 < /dev/null > /dev/null 2>&1 &); sleep 1

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (7) Failed to connect to 192.168.10.1 port 8080 after 0 ms: Could not connect to server

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ sudo conntrack -L -p tcp --dport 8080 -s 192.168.10.12 2>/dev/null | wc -l
2

$ sudo pkill -x nc
```

`pc2` held two, so its third was reset; `pc1` held none. conntrack still lists `pc2`'s two, and none for the third, which never passed `input`. Without a set, `tcp dport 8080 ct state new ct count over 2 reject` would count every address's connections together.

## fail2ban

A rate limit slows a guesser, and a patient one stays under it. **`fail2ban`** works from the other end: it reads a service's log, counts each address's **failures**, such as failed logins, and when an address fails **`maxretry`** times within **`findtime`**, it **bans** it with a firewall rule for **`bantime`**. Its settings are **jails**, one for each service, each joining a **filter**, the patterns that find a failure in the log, with an **action**, what a ban does. Ubuntu's package turns on the `sshd` jail:

```console runnable
$ sudo nft flush ruleset

$ cat /etc/fail2ban/jail.d/defaults-debian.conf
[DEFAULT]
banaction = nftables
banaction_allports = nftables[type=allports]

[sshd]
backend = systemd
journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd
enabled = true
```

**`banaction = nftables`** bans with a table of `fail2ban`'s own. **`backend = systemd`** reads the log from the journal, the lines that **`journalmatch`** picks: those of `ssh.service` and the `sshd` program. Every jail's defaults are in **`/etc/fail2ban/jail.conf`**, which the package owns and an upgrade may replace. Your settings go in **`/etc/fail2ban/jail.local`** or a file in `jail.d`, read after it, which override it setting by setting. Ban an address for two minutes after three failures in ten, and never ban `pc1`:

```sh runnable
sudo tee /etc/fail2ban/jail.local > /dev/null <<'EOF'
[sshd]
maxretry = 3
findtime = 10m
bantime = 2m
ignoreip = 127.0.0.1/8 ::1 192.168.10.11
EOF
```

**`ignoreip`** lists addresses and networks that are never banned: the machine's own, and an admin's, so that a few mistyped passwords never lock them out. Start `fail2ban`, and wait until its server answers:

```console runnable
$ sudo systemctl start fail2ban

$ until sudo fail2ban-client ping > /dev/null 2>&1; do sleep 0.2; done

$ sudo fail2ban-client status
Status
|- Number of jail:	1
`- Jail list:	sshd

$ sudo fail2ban-client status sshd
Status for the jail: sshd
|- Filter
|  |- Currently failed:	0
|  |- Total failed:	0
|  `- Journal matches:	_SYSTEMD_UNIT=ssh.service + _COMM=sshd
`- Actions
   |- Currently banned:	0
   |- Total banned:	0
   `- Banned IP list:
```

**`fail2ban-client`** talks to the server. **`status`** lists the jails, and **`status JAIL`** shows one: the failures it holds now and has seen in all, where it reads, and the addresses it has banned.

## A ban

Fail to log in from `pc2` three times. **`BatchMode=yes`** stops `ssh` from asking for a password, so each try fails at once, and `ghost` is no user on `lab1`. The other options keep `pc2`'s `ssh` from saving `lab1`'s host key and from warning about it:

```console runnable
$ for i in 1 2 3; do sudo ip netns exec pc2 ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR ghost@192.168.10.1 true; done
ghost@192.168.10.1: Permission denied (publickey,password).
ghost@192.168.10.1: Permission denied (publickey,password).
ghost@192.168.10.1: Permission denied (publickey,password).

$ sudo journalctl -u ssh --no-pager -o cat | tail -n 6
Invalid user ghost from 192.168.10.12 port 59212
Connection closed by invalid user ghost 192.168.10.12 port 59212 [preauth]
Invalid user ghost from 192.168.10.12 port 59224
Connection closed by invalid user ghost 192.168.10.12 port 59224 [preauth]
Invalid user ghost from 192.168.10.12 port 59232
Connection closed by invalid user ghost 192.168.10.12 port 59232 [preauth]

$ until sudo fail2ban-client get sshd banned | grep -q 192.168.10.12; do sleep 0.2; done

$ sudo grep -E 'Found|Ban' /var/log/fail2ban.log | cut -c 1-100
2026-11-01 09:19:27,726 fail2ban.filter         [595]: INFO    [sshd] Found 192.168.10.12 - 2026-11-
2026-11-01 09:19:27,727 fail2ban.filter         [595]: INFO    [sshd] Found 192.168.10.12 - 2026-11-
2026-11-01 09:19:28,050 fail2ban.filter         [595]: INFO    [sshd] Found 192.168.10.12 - 2026-11-
2026-11-01 09:19:28,323 fail2ban.actions        [595]: NOTICE  [sshd] Ban 192.168.10.12
```

`sshd` wrote an `Invalid user` line for each try. `fail2ban` takes a moment to read the journal and act, and the loop waits until the jail lists `pc2`. Its `sshd` filter found each line: **`/var/log/fail2ban.log`** says so, with `Found` and the address, and the third brought the `Ban`. The jail and the firewall:

```console runnable
$ sudo fail2ban-client status sshd
Status for the jail: sshd
|- Filter
|  |- Currently failed:	0
|  |- Total failed:	3
|  `- Journal matches:	_SYSTEMD_UNIT=ssh.service + _COMM=sshd
`- Actions
   |- Currently banned:	1
   |- Total banned:	1
   `- Banned IP list:	192.168.10.12

$ sudo nft list table inet f2b-table
table inet f2b-table {
	set addr-set-sshd {
		type ipv4_addr
		elements = { 192.168.10.12 }
	}

	chain f2b-chain {
		type filter hook input priority filter - 1; policy accept;
		tcp dport 22 ip saddr @addr-set-sshd reject with icmp port-unreachable
	}
}

$ sudo ip netns exec pc2 nc -zv -w 2 192.168.10.1 22
nc: connect to 192.168.10.1 port 22 (tcp) failed: Connection refused

$ sudo ip netns exec pc1 nc -zv -w 2 192.168.10.1 22
Connection to 192.168.10.1 22 port [tcp/ssh] succeeded!
```

`Currently failed` is back to 0: the ban cleared `pc2`'s count, and `Total failed` keeps the three. The table **`inet f2b-table`** holds a set of banned addresses for each jail, and a chain at **`filter - 1`**, before a table of yours at `filter`, which rejects them on the jail's port alone. `pc2` is refused SSH and nothing else; `pc1` is let in. When `bantime` has passed, `fail2ban` deletes the address from the set. A ban is an element in a set, so `fail2ban` changes no rule, as the sets lesson said.

## Banning by hand

**`set JAIL unbanip ADDRESS`** lifts a ban, and **`set JAIL banip ADDRESS`** makes one. **`banned`** lists every jail's banned addresses, and **`get JAIL banned`** one jail's:

```console runnable
$ sudo fail2ban-client set sshd unbanip 192.168.10.12
1

$ sudo fail2ban-client set sshd banip 192.168.10.99
1

$ sudo fail2ban-client banned
[{'sshd': ['192.168.10.99']}]

$ sudo fail2ban-client set sshd unbanip 192.168.10.99
1
```

Each answers with how many addresses it changed. **`get JAIL SETTING`** reads a setting as the running jail has it, in seconds for times:

```console runnable
$ sudo fail2ban-client get sshd findtime
600

$ sudo fail2ban-client get sshd ignoreip
These IP addresses/networks are ignored:
|- 127.0.0.0/8
|- 192.168.10.11
`- ::1
```

`fail2ban` keeps its bans in a database, `/var/lib/fail2ban/fail2ban.sqlite3`, and puts back those still running when it starts again: restarting it lifts no ban, and `unbanip` does.

## Testing a filter

A jail that finds nothing bans nothing. **`fail2ban-regex LOG FILTER`** runs a filter over a log, or over one line given as text, and says what matched. Test the `sshd` filter on a line like the ones above:

```console runnable
$ fail2ban-regex 'Nov  1 08:00:00 lab1 sshd[100]: Invalid user ghost from 192.0.2.1 port 4000' sshd | tail -n 15
Failregex: 1 total
|-  #) [# of hits] regular expression
|   6) [1] ^[iI](?:llegal|nvalid) user <F-USER>.*?</F-USER> (?:from )?<HOST>(?: (?:port \d+|on \S+|\[preauth\])){0,3}\s*$
`-

Ignoreregex: 0 total

Date template hits:
|- [# of hits] date format
|  [1] {^LN-BEG}(?:DAY )?MON Day %k:Minute:Second(?:\.Microseconds)?(?: ExYear)?
`-

Lines: 1 lines, 0 ignored, 1 matched, 0 missed
[processed in 0.00 sec]
```

The filter's pattern numbered 6 matched, and `<HOST>` in it is where the address is taken from. The date template found the line's time, which `fail2ban` needs to count failures within `findtime`. Filters are in **`/etc/fail2ban/filter.d`**, a file each, and actions in **`/etc/fail2ban/action.d`**.

## Longer bans, and sshd's own

An address banned and back again can be banned for longer. **`bantime.increment = true`**, in `jail.local`'s `[DEFAULT]` or a jail, multiplies each ban of an address that was banned before. The **`recidive`** jail, in `jail.conf` and off unless enabled, reads `fail2ban`'s own log and bans for much longer an address that keeps being banned. `fail2ban` bans each address alone: guessing spread over many addresses, each under `maxretry`, gets past it, and an IPv6 network gives a single machine a great many addresses.

`sshd` has a defence of its own. **`PerSourcePenalties`** makes it refuse, for a while, addresses that have failed to log in, crashed it or never tried to log in:

```console runnable
$ sudo sshd -T | grep -i persourcepenalties
persourcepenalties crash:90 authfail:5 noauth:1 grace-exceeded:10 refuseconnection:10 max:600 min:15 max-sources4:65536 max-sources6:65536 overflow:permissive overflow6:permissive
```

Each kind of failure adds seconds to the address's penalty, `authfail:5` for a failed login. `sshd` refuses the address once its penalty reaches `min`, 15 seconds, and for no longer than `max`, 600. **`PerSourcePenaltyExemptList`** lists addresses it never penalises. The penalties live in `sshd`'s memory, for SSH alone; `fail2ban` keeps its bans across restarts and covers any service with a jail.

Stop `fail2ban`, which takes its table away with it:

```console runnable
$ sudo systemctl stop fail2ban

$ sudo nft list ruleset

$ exit
logout
```

```mistakes
- **One `limit` for everyone when each address needs its own.** A flood from one address uses up the rate for all; put the limit in a dynamic set's element.
- **`limit rate 3/minute drop`.** It drops the packets under the rate; `limit rate over 3/minute drop` drops those beyond it.
- **Limiting every packet of SSH rather than new connections.** A busy session goes over the rate and is cut; add `ct state new`.
- **Editing `/etc/fail2ban/jail.conf`.** An upgrade may replace it; put your settings in `jail.local` or `jail.d`.
- **No `ignoreip` for your own address.** A few mistyped passwords ban you from your own server.
- **Restarting `fail2ban` to lift a ban.** It puts the bans back from its database; use `fail2ban-client set JAIL unbanip`.
- **A jail whose filter never matches.** Test it with `fail2ban-regex` against the service's real log lines.
- **Trusting `fail2ban` to stop guessing spread over many addresses.** It counts each address alone; strong passwords, or keys and no passwords, still matter most.
```

```quiz
id: ba-over
question: "What does `limit rate over 10/second drop` drop?"
options:
  - text: "The packets beyond the rate: ten a second pass, and the rest are dropped"
    correct: true
  - "The first ten packets each second"
  - "Every packet, once the rate has been reached once"
  - "Nothing until the burst is full"
explain: "`limit rate` matches packets within the rate; `over` matches those beyond it."
```

```quiz
id: ba-burst
question: "A rule has `limit rate 1/minute burst 5 packets`, and has not matched for an hour. How many packets may match at once?"
options:
  - text: "Five: the bucket is full, and the burst is its size"
    correct: true
  - "One"
  - "Sixty, one for each minute"
  - "Six: the burst and one more"
explain: "Tokens come back at the rate up to the burst; a full bucket lets the burst through at once."
```

```quiz
id: ba-per-address
question: "Why put the limit inside a dynamic set's element, as in `update @ssh_rate { ip saddr limit rate over 3/minute }`?"
options:
  - text: "Each address gets a limit of its own, so one address going over does not stop the others"
    correct: true
  - "A limit outside a set does not work on SSH"
  - "Sets make the limit survive a reboot"
  - "It makes the limit count bytes rather than packets"
explain: "One `limit` in a rule is shared by every packet that reaches it; in a set's element, each address has its own bucket."
```

```quiz
id: ba-ct-count
question: "`add @conns { ip saddr ct count over 2 }` reject. An address holds two connections and opens a third. What happens?"
options:
  - text: "The third is rejected, and the two stay open"
    correct: true
  - "All three are closed"
  - "The oldest is closed so the third can open"
  - "The third waits until one of the two closes"
explain: "`ct count` counts the address's connections in conntrack's table and matches when there are more than two; the rule acts on the new one only."
```

```quiz
id: ba-findtime
question: "A jail has `maxretry = 3`, `findtime = 10m` and `bantime = 2m`. When is an address banned?"
options:
  - text: "When it fails three times within ten minutes; the ban lasts two minutes"
    correct: true
  - "After three failures in two minutes, for ten minutes"
  - "After ten failures, for three minutes"
  - "At its first failure, for ten minutes"
explain: "`maxretry` failures within `findtime` bring a ban that lasts `bantime`."
```

```quiz
id: ba-jail-local
question: "Where do you change the `sshd` jail's settings, and why there?"
options:
  - text: "In `/etc/fail2ban/jail.local` or `jail.d`: they override `jail.conf`, which the package owns and an upgrade may replace"
    correct: true
  - "In `/etc/fail2ban/jail.conf`, which `fail2ban` reads last"
  - "In `/etc/ssh/sshd_config`"
  - "With `fail2ban-client set`, which writes the files"
explain: "`jail.local` and `jail.d` are read after `jail.conf`, setting by setting; `fail2ban-client set` changes only the running server."
```

```quiz
id: ba-ignoreip
question: "What does `ignoreip = 127.0.0.1/8 ::1 192.168.10.11` do?"
options:
  - text: "Those addresses are never banned, however often they fail"
    correct: true
  - "Those addresses are banned at once"
  - "`fail2ban` reads no log lines from them, and counts them as successes"
  - "Only those addresses may log in"
explain: "Failures from them are not counted towards a ban; an admin's address belongs there."
```

```quiz
id: ba-unban
question: "An address was banned by mistake. How do you lift the ban?"
options:
  - text: "`fail2ban-client set sshd unbanip ADDRESS`"
    correct: true
  - "Restart `fail2ban`"
  - "`nft flush ruleset`, which `fail2ban` will not rebuild"
  - "Wait for `findtime` to pass"
explain: "A restart puts running bans back from the database, and flushing the ruleset loses `fail2ban`'s table until it restarts; `unbanip` lifts the one ban."
```

```task
id: ba-ssh-rate
title: Three SSH connections a minute
goal: |
  In the lab machine, with `fw-lab`'s networks, let each address open at most three new SSH connections to `lab1` a minute, and refuse the rest. Keep each address's limit in a dynamic set, `ssh_rate`, in the table `inet filter`, so that one address going over does not stop another. Connections already open must never be cut.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'The set: `type ipv4_addr; flags dynamic, timeout; timeout 1m;`'
  - '`tcp dport 22 ct state new update @ssh_rate { ip saddr limit rate over 3/minute burst 3 packets }`, then `reject` or `drop`.'
  - 'Quote the braces for the shell: `''{ ip saddr limit rate over 3/minute burst 3 packets }''`'
checks:
  - name: pc2 gets three connections, and no more a second later
    run: |
      lab run 'nft flush set inet filter ssh_rate 2>/dev/null; for i in 1 2 3 4 5; do ip netns exec pc2 nc -z -w 1 192.168.10.1 22 2>/dev/null; printf "%s " $?; done; sleep 1.5; ip netns exec pc2 nc -z -w 1 192.168.10.1 22 2>/dev/null; echo $?'
    expect: "0 0 0 1 1 1"
  - name: pc1 has a limit of its own
    run: |
      lab run 'ip netns exec pc1 nc -z -w 1 192.168.10.1 22 2>/dev/null && echo pc1 open'
    expect: "pc1 open"
  - name: the set holds each address with its limit
    run: |
      lab run 'nft list set inet filter ssh_rate | grep -c "limit rate over 3/minute"'
    match: "^[12]$"
solution: |
  lab
  sudo nft add table inet filter
  sudo nft add chain inet filter input '{ type filter hook input priority filter; }'
  sudo nft add set inet filter ssh_rate '{ type ipv4_addr; flags dynamic, timeout; timeout 1m; }'
  sudo nft add rule inet filter input tcp dport 22 ct state new update @ssh_rate '{ ip saddr limit rate over 3/minute burst 3 packets }' reject with tcp reset
```

```task
id: ba-conn-cap
title: Two connections at a time
goal: |
  In the lab machine, with `fw-lab`'s networks, let each address hold at most two connections to the admin page on port 8080 at once, and refuse a third. Count each address apart, so that one address holding two does not stop another.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'A dynamic set of IPv4 addresses: `type ipv4_addr; flags dynamic;`'
  - '`tcp dport 8080 ct state new add @conns { ip saddr ct count over 2 }`, then `reject with tcp reset`.'
checks:
  - name: with two open, pc2's third is refused and pc1 gets the page
    run: |
      lab run 'pkill -x nc; for n in 1 2; do (timeout 15 ip netns exec pc2 nc 192.168.10.1 8080 < /dev/null > /dev/null 2>&1 &); done; for i in $(seq 50); do [ "$(conntrack -L -p tcp --dport 8080 -s 192.168.10.12 --state ESTABLISHED 2>/dev/null | wc -l)" -ge 2 ] && break; sleep 0.1; done; ip netns exec pc2 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1; pkill -x nc'
    expect: "0\nadmin got GET / HTTP/1.1 from 192.168.10.11"
  - name: with none open, pc2 gets the page
    run: |
      lab run 'for i in $(seq 50); do pgrep -x nc >/dev/null || break; sleep 0.1; done; for i in $(seq 50); do [ "$(conntrack -L -p tcp --dport 8080 -s 192.168.10.12 --state ESTABLISHED 2>/dev/null | wc -l)" -eq 0 ] && break; sleep 0.1; done; ip netns exec pc2 curl -s -m 2 http://192.168.10.1:8080/ | head -1'
    expect: "admin got GET / HTTP/1.1 from 192.168.10.12"
solution: |
  lab
  sudo nft add table inet filter
  sudo nft add chain inet filter input '{ type filter hook input priority filter; }'
  sudo nft add set inet filter conns '{ type ipv4_addr; flags dynamic; }'
  sudo nft add rule inet filter input tcp dport 8080 ct state new add @conns '{ ip saddr ct count over 2 }' reject with tcp reset
```

```task
id: ba-fail2ban
title: Ban SSH guessers
goal: |
  In the lab machine, with `fw-lab`'s networks, turn `fail2ban` on, now and at every boot, with an `sshd` jail that bans an address for ten minutes once it has failed to log in three times within five minutes. `pc1`, at `192.168.10.11`, must never be banned. Leave `/etc/fail2ban/jail.conf` as the package shipped it.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; systemctl disable --now fail2ban; rm -f /etc/fail2ban/jail.local /var/lib/fail2ban/fail2ban.sqlite3' >/dev/null 2>&1
hints:
  - 'Write the settings under `[sshd]` in `/etc/fail2ban/jail.local`: `maxretry`, `findtime`, `bantime` and `ignoreip`.'
  - '`sudo systemctl enable --now fail2ban` starts it and starts it at boot; `sudo fail2ban-client reload` rereads the files.'
  - '`sudo fail2ban-client get sshd findtime` shows what the running jail has, in seconds.'
checks:
  - name: fail2ban runs, and starts at boot
    run: |
      lab run 'systemctl is-active fail2ban; systemctl is-enabled fail2ban'
    expect: "active\nenabled"
  - name: the jail has the settings
    run: |
      lab run 'for i in $(seq 50); do fail2ban-client ping >/dev/null 2>&1 && break; sleep 0.2; done; fail2ban-client get sshd maxretry; fail2ban-client get sshd findtime; fail2ban-client get sshd bantime; fail2ban-client get sshd ignoreip | grep -c 192.168.10.11'
    expect: "3\n300\n600\n1"
  - name: three failures from pc2 ban it, and pc1 is let in
    run: |
      lab run 'fail2ban-client set sshd unbanip 192.168.10.12 >/dev/null 2>&1; for i in 1 2 3; do ip netns exec pc2 ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=3 ghost@192.168.10.1 true 2>/dev/null; done; for i in $(seq 100); do fail2ban-client get sshd banned | grep -q 192.168.10.12 && break; sleep 0.1; done; fail2ban-client get sshd banned | grep -c 192.168.10.12; ip netns exec pc2 nc -z -w 2 192.168.10.1 22 2>/dev/null || echo "pc2 refused"; ip netns exec pc1 nc -z -w 2 192.168.10.1 22 2>/dev/null && echo "pc1 open"; fail2ban-client set sshd unbanip 192.168.10.12 >/dev/null'
    expect: "1\npc2 refused\npc1 open"
  - name: jail.conf is the package's
    run: |
      lab run 'dpkg --verify fail2ban 2>&1 | grep -c jail.conf'
    expect: "0"
solution: |
  lab
  printf '%s\n' '[sshd]' 'maxretry = 3' 'findtime = 5m' 'bantime = 10m' 'ignoreip = 127.0.0.1/8 ::1 192.168.10.11' | sudo tee /etc/fail2ban/jail.local
  sudo systemctl enable --now fail2ban
```
