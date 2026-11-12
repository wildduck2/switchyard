---
id: iptables
title: "iptables"
summary: "`iptables`, the firewall command older than nftables that scripts, guides and tools still use: its two back ends, `iptables-nft`, which writes nftables tables, and `iptables-legacy`, which does not; its tables and upper-case built-in chains; appending, inserting, replacing and deleting rules, with `-m conntrack` and `-m multiport`; reading them with `-L -n -v` and `-S`; `ip6tables`, without which IPv6 stays open; the same rules seen with `nft`; `iptables-save` and `iptables-restore`, `iptables-apply`, which puts the old rules back unless you confirm the new ones; `iptables-translate`; and `xtables-monitor`, which watches the rules change."
minutes: 50
objectives:
  - Say what `iptables-nft` and `iptables-legacy` are, and which one `iptables` runs
  - Append, insert, replace, list and delete `iptables` rules in the `filter` table's chains, and set a chain's policy
  - Filter IPv6 as well with `ip6tables`
  - Read `iptables-nft`'s rules with `nft`, and turn `iptables` rules into nftables with `iptables-translate`
  - Save and restore rules with `iptables-save` and `iptables-restore`, and try new ones safely with `iptables-apply`
sources:
  - title: "iptables(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/iptables.8.html
  - title: "iptables-extensions(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/iptables-extensions.8.html
  - title: "xtables-nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/xtables-nft.8.html
  - title: "iptables-apply(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/iptables-apply.8.html
resources:
  - title: "nftables wiki: Moving from iptables to nftables"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Moving_from_iptables_to_nftables
    kind: guide
    note: "`iptables-translate` and `iptables-restore-translate`, and what they cannot translate."
  - title: "iptables-save(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/iptables-save.8.html
    kind: reference
    note: "The format `iptables-save` writes and `iptables-restore` reads."
  - title: "xtables-monitor(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/xtables-monitor.8.html
    kind: reference
    note: "Watching `iptables-nft`'s rules change, and tracing packets through them."
---

## Two iptables

Start the lab machine and its networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/fw-lab
```

**`iptables`** came before nftables, and a great deal still speaks it: guides, scripts, Docker, `ufw`. On a current system it comes in two versions, with the same commands and options:

- **`iptables-nft`** turns each rule into nftables rules, in tables it keeps for itself. Both commands then see the same rules.
- **`iptables-legacy`** writes the kernel's older interface, *x_tables*, which `nft` cannot see.

**`iptables -V`** says which one `iptables` is, and Debian's alternatives system says where the name points:

```console runnable
$ sudo iptables -V
iptables v1.8.11 (nf_tables)

$ readlink /etc/alternatives/iptables
/usr/sbin/iptables-nft
```

`(nf_tables)` is `iptables-nft`. Each command has its family of names, for IPv4 and for IPv6, and each points at one program, `xtables-nft-multi` or `xtables-legacy-multi`:

| IPv4 | IPv6 | What it does |
|---|---|---|
| `iptables`, `iptables-nft`, `iptables-legacy` | `ip6tables`, `ip6tables-nft`, `ip6tables-legacy` | rules, one at a time |
| `iptables-save`, `iptables-nft-save`, `iptables-legacy-save` | `ip6tables-save`, `ip6tables-nft-save`, `ip6tables-legacy-save` | print every rule as a file |
| `iptables-restore`, `iptables-nft-restore`, `iptables-legacy-restore` | `ip6tables-restore`, `ip6tables-nft-restore`, `ip6tables-legacy-restore` | load such a file |
| `iptables-translate`, `iptables-restore-translate` | `ip6tables-translate`, `ip6tables-restore-translate` | turn rules into `nft` |
| `iptables-apply` | `ip6tables-apply` | load a file, and undo it unless confirmed |

The plain names follow the alternative. **`xtables-monitor`** belongs to the `nft` side, and watches its rules change.

## Tables and chains

`iptables` has fixed **tables**, each with fixed **chains** named in capitals after netfilter's hooks:

| Table | Chains | For |
|---|---|---|
| `filter` | `INPUT`, `FORWARD`, `OUTPUT` | accepting and dropping, the default table |
| `nat` | `PREROUTING`, `INPUT`, `OUTPUT`, `POSTROUTING` | address translation |
| `mangle` | all five | changing packets |
| `raw` | `PREROUTING`, `OUTPUT` | before connection tracking |
| `security` | `INPUT`, `FORWARD`, `OUTPUT` | SELinux's marks |

**`-L`** lists a table's chains, `filter` unless **`-t`** names another. **`-n`** prints addresses as numbers instead of looking up their names, which can take long:

```console runnable
$ sudo iptables -L -n
Chain INPUT (policy ACCEPT)
target     prot opt source               destination

Chain FORWARD (policy ACCEPT)
target     prot opt source               destination

Chain OUTPUT (policy ACCEPT)
target     prot opt source               destination
```

## Writing rules

**`-A CHAIN`** appends a rule. Its matches are options: **`-p`** a protocol, **`-s`** and **`-d`** a source and destination, **`-i`** and **`-o`** the interfaces in and out, and, after `-p tcp` or `-p udp`, **`--dport`** and **`--sport`**. **`-m NAME`** loads a match module with options of its own, such as **`conntrack`**'s `--ctstate` or **`multiport`**'s `--dports`, a list. **`-j`** jumps to a **target**: `ACCEPT`, `DROP`, `REJECT`, `LOG`, or a chain. **`-P`** sets a built-in chain's policy. The host firewall of the last lesson, in `iptables`:

```console runnable
$ sudo iptables -A INPUT -i lo -j ACCEPT

$ sudo iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

$ sudo iptables -A INPUT -p icmp -j ACCEPT

$ sudo iptables -A INPUT -p tcp -m multiport --dports 22,80 -j ACCEPT

$ sudo iptables -A INPUT -p tcp --dport 8080 -s 192.168.10.11 -j ACCEPT

$ sudo iptables -P INPUT DROP

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (28) Connection timed out after 2003 milliseconds
```

**`-v`** adds each rule's counters and interfaces, and **`--line-numbers`** numbers the rules, which is how `iptables` names them:

```console runnable
$ sudo iptables -L INPUT -n -v --line-numbers
Chain INPUT (policy DROP 2 packets, 120 bytes)
num   pkts bytes target     prot opt in     out     source               destination
1        0     0 ACCEPT     all  --  lo     *       0.0.0.0/0            0.0.0.0/0
2        6   393 ACCEPT     all  --  *      *       0.0.0.0/0            0.0.0.0/0            ctstate RELATED,ESTABLISHED
3        0     0 ACCEPT     icmp --  *      *       0.0.0.0/0            0.0.0.0/0
4        0     0 ACCEPT     tcp  --  *      *       0.0.0.0/0            0.0.0.0/0            multiport dports 22,80
5        1    60 ACCEPT     tcp  --  *      *       192.168.10.11        0.0.0.0/0            tcp dpt:8080
```

`pc2`'s two SYNs, the first and the one sent again, are the policy's 2 packets. **`-S`** prints the same rules as the options that would make them, which is easier to copy:

```console runnable
$ sudo iptables -S INPUT
-P INPUT DROP
-A INPUT -i lo -j ACCEPT
-A INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A INPUT -p icmp -j ACCEPT
-A INPUT -p tcp -m multiport --dports 22,80 -j ACCEPT
-A INPUT -s 192.168.10.11/32 -p tcp -m tcp --dport 8080 -j ACCEPT
```

## Changing rules

**`-I CHAIN N`** inserts a rule before rule N, the top if N is left out; **`-R CHAIN N`** replaces rule N; **`-D CHAIN N`** deletes it, and so does `-D` with the rule's own options. Reject `pc2` at the admin page rather than leave it waiting, then let the whole LAN in instead of `pc1` alone, and take the reject out again:

```console runnable
$ sudo iptables -I INPUT 5 -p tcp --dport 8080 -s 192.168.10.12 -j REJECT

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (7) Failed to connect to 192.168.10.1 port 8080 after 0 ms: Could not connect to server

$ sudo iptables -R INPUT 6 -p tcp --dport 8080 -s 192.168.10.0/24 -j ACCEPT

$ sudo iptables -D INPUT -p tcp --dport 8080 -s 192.168.10.12 -j REJECT

$ sudo iptables -S INPUT | tail -2
-A INPUT -p tcp -m multiport --dports 22,80 -j ACCEPT
-A INPUT -s 192.168.10.0/24 -p tcp -m tcp --dport 8080 -j ACCEPT
```

Numbers move when rules come and go: the rule that was 5 became 6 under the insert, and went back to 5 when the reject went. A chain of your own is **`-N NAME`**, emptied with **`-F NAME`** and deleted with **`-X NAME`**; **`-F`** with no chain empties every chain in the table, and **`-Z`** sets the counters to 0. `-F` leaves the policies as they are, so a flush with `INPUT` at `DROP` drops everything.

## The same rules in nftables

`iptables-nft` keeps its rules in nftables tables named after its own, with chains named after its chains:

```console runnable
$ sudo nft list table ip filter
# Warning: table ip filter is managed by iptables-nft, do not touch!
table ip filter {
	chain INPUT {
		type filter hook input priority filter; policy drop;
		iifname "lo" counter packets 0 bytes 0 accept
		ct state related,established counter packets 6 bytes 393 accept
		ip protocol icmp counter packets 0 bytes 0 accept
		ip protocol tcp tcp dport { 22, 80 } counter packets 0 bytes 0 accept
		ip saddr 192.168.10.0/24 tcp dport 8080 counter packets 0 bytes 0 accept
	}
}
```

Each rule became its nftables twin, with a counter, as `iptables` keeps one for every rule. The warning means it: a rule changed with `nft` may be one `iptables` can no longer read back. A table `inet filter` of your own beside it is safe, with the last lesson's caution: a packet must pass both.

## IPv6: ip6tables

`iptables` filters IPv4 alone. Turn `pc2` away from SSH, and try its IPv6 address:

```console runnable
$ sudo iptables -I INPUT -s 192.168.10.12 -p tcp --dport 22 -j REJECT --reject-with tcp-reset

$ sudo ip netns exec pc2 nc -zv -w 2 192.168.10.1 22
nc: connect to 192.168.10.1 port 22 (tcp) failed: Connection refused

$ sudo ip netns exec pc2 nc -zv -w 2 fd00:10::1 22
Connection to fd00:10::1 22 port [tcp/ssh] succeeded!
```

**`--reject-with tcp-reset`** answers with a TCP reset. IPv6 has its own command, **`ip6tables`**, with the same options and its own rules; until it has some, IPv6 passes as if there were no firewall:

```console runnable
$ sudo ip6tables -I INPUT -s fd00:10::12 -p tcp --dport 22 -j REJECT --reject-with tcp-reset

$ sudo ip netns exec pc2 nc -zv -w 2 fd00:10::1 22
nc: connect to fd00:10::1 port 22 (tcp) failed: Connection refused

$ sudo ip6tables -S INPUT
-P INPUT ACCEPT
-A INPUT -s fd00:10::12/128 -p tcp -m tcp --dport 22 -j REJECT --reject-with tcp-reset
```

The rules of each are written twice, once in each command; an `inet` table writes them once for both.

## Saving and restoring

Rules live in the kernel and go at the next boot. **`iptables-save`** prints every table's rules in a format of its own, and **`iptables-restore`** loads it back; `grep -v '^#'` takes out its comments, which carry the date:

```console runnable
$ sudo iptables-save | grep -v '^#'
*filter
:INPUT DROP [2:120]
:FORWARD ACCEPT [0:0]
:OUTPUT ACCEPT [0:0]
-A INPUT -s 192.168.10.12/32 -p tcp -m tcp --dport 22 -j REJECT --reject-with tcp-reset
-A INPUT -i lo -j ACCEPT
-A INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
-A INPUT -p icmp -j ACCEPT
-A INPUT -p tcp -m multiport --dports 22,80 -j ACCEPT
-A INPUT -s 192.168.10.0/24 -p tcp -m tcp --dport 8080 -j ACCEPT
COMMIT
```

- **`*filter`** starts a table, and **`COMMIT`** ends it.
- **`:INPUT DROP [2:120]`** is a chain, its policy, and its counters in packets and bytes: `pc2`'s two SYNs from before.
- Then each rule, as `-S` prints it.

Save it to a file, flush the chain and open the policy, and restore it. **`iptables-restore -t`** tests a file without loading it, and loading replaces each table the file names, as one transaction:

```console runnable
$ sudo iptables-save > rules.v4

$ sudo iptables -F

$ sudo iptables -P INPUT ACCEPT

$ sudo iptables-restore -t < rules.v4 && echo good
good

$ sudo iptables-restore < rules.v4

$ sudo iptables -S INPUT | head -2
-P INPUT DROP
-A INPUT -s 192.168.10.12/32 -p tcp -m tcp --dport 22 -j REJECT --reject-with tcp-reset
```

`ip6tables-save` and `ip6tables-restore` do the same for IPv6. Nothing loads either at boot by itself: on Ubuntu the package **`iptables-persistent`** does, from **`/etc/iptables/rules.v4`** and **`/etc/iptables/rules.v6`**, and `sudo netfilter-persistent save` writes them.

## Trying rules safely

A rule that cuts your own SSH session is a long walk to the machine. **`iptables-apply FILE`** loads the file, asks whether you can still open connections, and, unless you answer `y` before its timeout, **`-t`**, puts the old rules back. A file that drops everything:

```console runnable
$ printf '%s\n' '*filter' ':INPUT DROP [0:0]' 'COMMIT' > lockout.v4

$ sudo iptables-apply -t 5 lockout.v4
Stopping fail2ban (via systemctl): fail2ban.service.
Applying new iptables rules from 'lockout.v4'... done.
Can you establish NEW connections to the machine? (y/N)
Timeout! Something happened (or did not). Better play it safe...
Reverting to old iptables rules... done.

$ sudo iptables -S INPUT | head -1
-P INPUT DROP
```

It stopped `fail2ban` first, which is installed here: its bans are rules too, and the file would replace them. Nothing was typed, as nothing could have been over a cut connection, and the old rules came back. With an answer, the new ones stay:

```console runnable
$ sudo iptables-apply rules.v4
Stopping fail2ban (via systemctl): fail2ban.service.
Applying new iptables rules from 'rules.v4'... done.
Can you establish NEW connections to the machine? (y/N) y
... then my job is done. See you next time.
Starting fail2ban (via systemctl): fail2ban.service.
```

After a confirmed change it starts `fail2ban` again, here though it was not running before; after a revert it leaves it stopped. The lab's terminal does not come in over the network, so the drop never cut it. `ip6tables-apply` is the same for IPv6.

## Translating to nftables

**`iptables-translate`** takes the options of one rule and prints its `nft` command; **`iptables-restore-translate -f FILE`** does a whole saved file:

```console runnable
$ sudo iptables-translate -A INPUT -p tcp --dport 8080 -s 192.168.10.11 -j ACCEPT
nft 'add rule ip filter INPUT ip saddr 192.168.10.11 tcp dport 8080 counter accept'

$ sudo ip6tables-translate -A INPUT -s fd00:10::12 -p tcp --dport 22 -j REJECT --reject-with tcp-reset
nft 'add rule ip6 filter INPUT ip6 saddr fd00:10::12 tcp dport 22 counter reject with tcp reset'

$ sudo iptables-restore-translate -f rules.v4 | grep 'add rule'
add rule ip filter INPUT ip saddr 192.168.10.12 tcp dport 22 counter reject with tcp reset
add rule ip filter INPUT iifname "lo" counter accept
add rule ip filter INPUT ct state related,established counter accept
add rule ip filter INPUT ip protocol icmp counter accept
add rule ip filter INPUT ip protocol tcp tcp dport { 22, 80 } counter accept
add rule ip filter INPUT ip saddr 192.168.10.0/24 tcp dport 8080 counter accept
```

They translate and change nothing, so they are how an old `iptables` script becomes an nftables file. What has no twin comes out as a comment, to be done by hand.

## Watching the rules change

**`xtables-monitor -e`** prints each change to `iptables-nft`'s rules as it happens, whoever makes it. Run it in the background for three seconds, its output in a file, while a rule goes in and out; **`stdbuf -oL`** makes it write each line at once, rather than when its buffer fills:

```console runnable
$ (sudo timeout 3 stdbuf -oL xtables-monitor -e < /dev/null > events.txt 2>&1 &); sleep 0.5; sudo iptables -A INPUT -p tcp --dport 9000 -j DROP; sudo iptables -D INPUT -p tcp --dport 9000 -j DROP; sleep 3

$ cat events.txt
 EVENT: iptables -t filter -A INPUT -p tcp -m tcp --dport 9000 -j DROP
NEWGEN: GENID=19 PID=376279 NAME=iptables
 EVENT: iptables -t filter -D INPUT -p tcp -m tcp --dport 9000 -j DROP
NEWGEN: GENID=20 PID=376283 NAME=iptables
```

Each **`EVENT`** is a rule, as `iptables` would write it, and each **`NEWGEN`** the new generation of the ruleset that the change made, with the process that made it. When something else, such as Docker, changes the rules under you, this shows what and who. **`xtables-monitor -t`** traces packets instead, the subject of the logging lesson.

## iptables-legacy

`iptables-legacy` writes x_tables, a different part of the kernel, where `nft` does not look. Its rules still apply. Drop `pc1` at the web server with it:

```console runnable
$ sudo iptables-legacy -A INPUT -s 192.168.10.11 -p tcp --dport 80 -j DROP

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1/ | head -1
curl: (28) Connection timed out after 2012 milliseconds

$ sudo nft list ruleset | grep -c 192.168.10.11
# Warning: table ip6 filter is managed by iptables-nft, do not touch!
# Warning: table ip filter is managed by iptables-nft, do not touch!
0

$ sudo iptables -S INPUT | tail -2
# Warning: iptables-legacy tables present, use iptables-legacy to see them
-A INPUT -p tcp -m multiport --dports 22,80 -j ACCEPT
-A INPUT -s 192.168.10.0/24 -p tcp -m tcp --dport 8080 -j ACCEPT
```

`nft` warns, on its error output, that `iptables-nft` owns two of its tables, and `grep` finds no rule about `pc1`; `iptables-nft` warns that something else is there. The rule is seen only with the command that wrote it:

```console runnable
$ sudo iptables-legacy -S INPUT
-P INPUT ACCEPT
-A INPUT -s 192.168.10.11/32 -p tcp -m tcp --dport 80 -j DROP

$ sudo iptables-legacy -F INPUT

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1/ | head -1
lab1 got GET / HTTP/1.1 from 192.168.10.11
```

Two programs that each use a different one are a firewall nobody sees whole. When `nft` shows nothing and packets still disappear, look with `iptables-legacy -S` and `iptables-legacy-save`. The empty legacy table stays until the machine boots again, and so does the warning:

```console runnable
$ exit
logout
```

```mistakes
- **Forgetting `ip6tables`.** `iptables` rules are IPv4 alone; IPv6 passes them as if they were not there.
- **`iptables -F` with the policy at `DROP`.** The rules go and the policy stays, so everything is dropped, SSH included.
- **`iptables -L` without `-n`.** It looks up every address's name, and hangs when DNS does not answer.
- **Deleting by a number read before an insert.** Numbers move as rules come and go; list them again with `--line-numbers`, or delete by the rule's options.
- **Editing `iptables-nft`'s tables with `nft`.** `iptables` may no longer read them back; leave its tables to it, and put your own in a table of your own.
- **Mixing `iptables-legacy` and `iptables-nft`.** Both apply, and neither shows the other's rules; `nft` shows only one half.
- **Expecting rules to survive a boot.** Save them with `iptables-save` to the files `iptables-persistent` loads.
- **Testing a remote ruleset without a way back.** `iptables-apply` puts the old rules back unless you confirm.
```

```quiz
id: ipt-which
question: "`iptables -V` prints `iptables v1.8.11 (nf_tables)`. Where do the rules it writes go?"
options:
  - text: "Into nftables tables, which `nft list ruleset` shows"
    correct: true
  - "Into x_tables, which `nft` cannot see"
  - "Into a file under `/etc/iptables`"
  - "Into both nftables and x_tables"
explain: "`(nf_tables)` is `iptables-nft`, which turns each rule into nftables rules in tables named after its own."
```

```quiz
id: ipt-insert
question: "Which command puts a rule at the top of `INPUT`?"
options:
  - text: "`iptables -I INPUT -p tcp --dport 22 -j ACCEPT`"
    correct: true
  - "`iptables -A INPUT 1 -p tcp --dport 22 -j ACCEPT`"
  - "`iptables -R INPUT -p tcp --dport 22 -j ACCEPT`"
  - "`iptables -P INPUT -p tcp --dport 22 -j ACCEPT`"
explain: "`-I` inserts, at the top without a number; `-A` appends, `-R N` replaces rule N, and `-P` sets a policy."
```

```quiz
id: ipt-flush-policy
question: "`INPUT`'s policy is `DROP`, and you run `iptables -F`. What happens to new SSH connections?"
options:
  - text: "They are dropped: the rules are gone and the policy stays"
    correct: true
  - "They are accepted: `-F` sets the policies back to `ACCEPT`"
  - "Nothing changes: `-F` only zeroes the counters"
  - "They are rejected"
explain: "`-F` empties the chains and leaves their policies; open the policy first with `-P INPUT ACCEPT`."
```

```quiz
id: ipt-v6
question: "A server's `iptables` rules allow only SSH. What do they do to a connection to port 3306 over IPv6?"
options:
  - text: "Nothing: `iptables` filters IPv4 alone, and IPv6 needs `ip6tables`"
    correct: true
  - "They drop it, as the policy covers both"
  - "They reject it"
  - "IPv6 is off whenever `iptables` has rules"
explain: "`iptables` and `ip6tables` keep separate rules; an `inet` table in nftables covers both at once."
```

```quiz
id: ipt-save-format
question: "In `iptables-save`'s output, what is `:INPUT DROP [4:240]`?"
options:
  - text: "The chain `INPUT`, its policy, and its counters in packets and bytes"
    correct: true
  - "A rule that drops 4 packets"
  - "A rule at position 4"
  - "The table's name and size"
explain: "Each chain line is the chain, its policy and its counters; the rules follow, and `COMMIT` ends the table."
```

```quiz
id: ipt-apply
question: "What does `iptables-apply -t 30 rules.v4` do if nobody answers its question?"
options:
  - text: "It puts the old rules back after 30 seconds"
    correct: true
  - "It keeps the new rules"
  - "It waits until someone answers"
  - "It saves the new rules to `/etc/iptables/rules.v4`"
explain: "It loads the file, and unless you confirm in time, as you cannot over a connection the rules cut, it restores the old rules."
```

```quiz
id: ipt-translate
question: "What does `iptables-translate -A INPUT -p tcp --dport 22 -j ACCEPT` do?"
options:
  - text: "It prints the `nft` command for that rule, and changes nothing"
    correct: true
  - "It adds the rule as nftables"
  - "It moves every `iptables` rule into nftables"
  - "It adds the rule with `iptables-legacy`"
explain: "`iptables-translate` only prints; `iptables-restore-translate -f FILE` does the same for a saved file."
```

```quiz
id: ipt-legacy-hidden
question: "Packets to port 80 are dropped, `nft list ruleset` shows no rule that would, and `iptables -S` ends with *iptables-legacy tables present*. Where is the rule?"
options:
  - text: "In x_tables: `iptables-legacy -S` shows it"
    correct: true
  - "In a table `nft` hides from non-root users"
  - "In `/etc/iptables/rules.v4`, which is not loaded"
  - "In `ip6tables`"
explain: "`iptables-legacy` writes a part of the kernel `nft` does not see; its rules still apply."
```

```task
id: ipt-v6-hole
title: Close the IPv6 hole
goal: |
  In the lab machine, with `fw-lab`'s networks, an `iptables` rule turns `pc2`, at `192.168.10.12`, away from SSH on port 22. `pc2` still gets in over IPv6, from `fd00:10::12` to `fd00:10::1`. Close that, with `ip6tables`, and leave SSH open to `pc1` over both.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; iptables -A INPUT -s 192.168.10.12 -p tcp --dport 22 -j REJECT --reject-with tcp-reset' >/dev/null 2>&1
hints:
  - '`ip6tables` takes the same options as `iptables`, with IPv6 addresses.'
  - '`sudo ip6tables -A INPUT -s fd00:10::12 -p tcp --dport 22 -j REJECT --reject-with tcp-reset`'
checks:
  - name: pc2 cannot reach SSH over IPv4 or IPv6
    run: |
      lab run 'for a in 192.168.10.1 fd00:10::1; do ip netns exec pc2 nc -z -w 2 $a 22 && echo "$a open" || echo "$a closed"; done'
    expect: "192.168.10.1 closed\nfd00:10::1 closed"
  - name: pc1 reaches SSH over both
    run: |
      lab run 'for a in 192.168.10.1 fd00:10::1; do ip netns exec pc1 nc -z -w 2 $a 22 && echo "$a open" || echo "$a closed"; done'
    expect: "192.168.10.1 open\nfd00:10::1 open"
  - name: the IPv6 rule is an ip6tables rule
    run: |
      lab run 'ip6tables -S INPUT | grep -c "fd00:10::12"'
    match: "^[1-9]"
solution: |
  lab
  sudo ip6tables -A INPUT -s fd00:10::12 -p tcp --dport 22 -j REJECT --reject-with tcp-reset
```

```task
id: ipt-persist
title: Rules that survive a boot
goal: |
  In the lab machine, with `fw-lab`'s networks, `iptables` and `ip6tables` rules turn `pc2` away from the admin page on port 8080 and from SSH over IPv6. Save them where Ubuntu's `iptables-persistent` loads them at boot, `/etc/iptables/rules.v4` and `/etc/iptables/rules.v6`, in the format `iptables-restore` and `ip6tables-restore` read.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; iptables -A INPUT -s 192.168.10.12 -p tcp --dport 8080 -j REJECT --reject-with tcp-reset; ip6tables -A INPUT -s fd00:10::12 -p tcp --dport 22 -j REJECT --reject-with tcp-reset' >/dev/null 2>&1
hints:
  - '`iptables-save` prints the rules in the format `iptables-restore` reads.'
  - 'The directory may not exist yet: `sudo mkdir -p /etc/iptables`.'
  - 'A redirect after `sudo` runs as you: `sudo iptables-save | sudo tee /etc/iptables/rules.v4 > /dev/null`.'
checks:
  - name: both files load
    run: |
      lab run 'iptables-restore -t < /etc/iptables/rules.v4 && echo v4 good; ip6tables-restore -t < /etc/iptables/rules.v6 && echo v6 good'
    expect: "v4 good\nv6 good"
  - name: loaded where no rules are, the files bring both rules back
    run: |
      lab run 'ip netns del ipt-check 2>/dev/null; ip netns add ipt-check; ip netns exec ipt-check iptables-restore < /etc/iptables/rules.v4 && ip netns exec ipt-check iptables -S INPUT | grep -c -E "^-A INPUT -s 192\.168\.10\.12/32 .*--dport 8080 .*-j REJECT"; ip netns exec ipt-check ip6tables-restore < /etc/iptables/rules.v6 && ip netns exec ipt-check ip6tables -S INPUT | grep -c -E "^-A INPUT -s fd00:10::12/128 .*--dport 22 .*-j REJECT"; ip netns del ipt-check'
    expect: "1\n1"
solution: |
  lab
  sudo mkdir -p /etc/iptables
  sudo iptables-save | sudo tee /etc/iptables/rules.v4 > /dev/null
  sudo ip6tables-save | sudo tee /etc/iptables/rules.v6 > /dev/null
```

```task
id: ipt-hidden-rule
title: The rule nft does not show
goal: |
  In the lab machine, with `fw-lab`'s networks, `pc1`, at `192.168.10.11`, cannot reach the web server on `lab1`'s port 80, and `sudo nft list ruleset` shows nothing that would stop it. Find the rule that does, and delete that one rule alone: the other rules beside it stay.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; iptables-legacy -A INPUT -p tcp --dport 9000 -j DROP; iptables-legacy -A INPUT -s 192.168.10.11 -p tcp --dport 80 -j DROP' >/dev/null 2>&1
hints:
  - '`sudo iptables -S` ends with a warning about where else rules are.'
  - '`sudo iptables-legacy -S INPUT` lists them, and `-D` deletes one by its options or its number.'
checks:
  - name: pc1 reaches the web server
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://192.168.10.1/ | head -1'
    expect: "lab1 got GET / HTTP/1.1 from 192.168.10.11"
  - name: the other rule is still there
    run: |
      lab run 'iptables-legacy -S INPUT | grep -c "dport 9000"'
    expect: "1"
solution: |
  lab
  sudo iptables-legacy -D INPUT -s 192.168.10.11 -p tcp --dport 80 -j DROP
```
