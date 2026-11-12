---
id: nftables
title: "nftables"
summary: "`nft` one command at a time: the six families, tables, base chains with a `policy` and regular ones to jump to, rules made of matches and statements, `nft -a` and the handles that `insert`, `replace` and `delete` take, `drop` against `reject` as a client sees them, comments, `flush` and `delete`; then files: `nft -f`, `nft -c` to check one, `define`, `flush ruleset` and why a file loads whole or not at all, saving the ruleset with `nft list ruleset`, and `/etc/nftables.conf` with `nftables.service` for the next boot."
minutes: 50
objectives:
  - Make tables, base chains with a policy, and regular chains with `nft add`
  - Write rules from matches and statements, and say why their order matters
  - List a ruleset with its handles, and insert, replace and delete one rule
  - Say what a client sees when a rule drops its connection and when one rejects it
  - Load a ruleset from a file atomically with `nft -f`, check one with `nft -c`, and save one with `nft list ruleset`
  - Load a ruleset at boot from `/etc/nftables.conf` with `nftables.service`
sources:
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
  - title: "nftables wiki: Simple rule management"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Simple_rule_management
  - title: "nftables wiki: Scripting"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Scripting
  - title: "nftables wiki: Atomic rule replacement"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Atomic_rule_replacement
resources:
  - title: "nftables wiki: Nftables families"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Nftables_families
    kind: reference
    note: "What each of the six families sees, and which hooks each one has."
  - title: "nftables wiki: Rejecting traffic"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Rejecting_traffic
    kind: reference
    note: "Every `reject with` form, and which ICMP or TCP answer each one sends."
  - title: "Ubuntu Server: Firewalls"
    url: https://documentation.ubuntu.com/server/how-to/security/firewalls/
    kind: guide
    note: "Ubuntu's own guide, with nftables, `ufw` and how they meet."
---

## Tables and families

Start the lab machine and its networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/fw-lab
```

A **table** holds chains, sets and the rest, and has a **family**, which says what it sees:

| Family | Sees |
|---|---|
| `ip` | IPv4 |
| `ip6` | IPv6 |
| `inet` | IPv4 and IPv6, in the same rules |
| `arp` | ARP |
| `bridge` | frames crossing a bridge |
| `netdev` | everything on one device, at `ingress` and `egress` |

A table's name means nothing to the kernel, and `inet filter` is only the usual one. **`nft add table`** makes one, and **`nft list tables`** lists them:

```console runnable
$ sudo nft add table inet filter

$ sudo nft list tables
table inet filter
```

## Chains

A **base chain** hooks into netfilter. Its braces and semicolons mean something to the shell, so they go in single quotes:

```console runnable
$ sudo nft add chain inet filter input '{ type filter hook input priority filter; policy accept; }'

$ sudo nft list table inet filter
table inet filter {
	chain input {
		type filter hook input priority filter; policy accept;
	}
}
```

The **`policy`** is what happens to a packet that gets to the end of the chain without a verdict: **`accept`**, the default, or **`drop`**. A **regular chain** has no hook, and sees only the packets a rule sends it with **`jump`**, after which they come back, or **`goto`**, after which they do not:

```console runnable
$ sudo nft add chain inet filter admin
```

## Rules

A rule is **matches**, which all must be true, then **statements**, which act. **`nft add rule`** adds one at the end of a chain:

```console runnable
$ sudo nft add rule inet filter input tcp dport 8080 ip saddr 192.168.10.11 accept

$ sudo nft add rule inet filter input tcp dport 8080 drop
```

- The first rule matches a TCP packet for port 8080 from `pc1`, and accepts it.
- The second matches every other packet for port 8080, and drops it.

The chain is read from the top, and the **first verdict** ends it: `pc1`'s packets never reach the `drop`. `pc1` gets the admin page, `pc2` waits for an answer that never comes:

```console runnable
$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (28) Connection timed out after 2005 milliseconds
```

The matches a firewall uses most:

- **`ip saddr`**, **`ip daddr`**, and **`ip6 saddr`**, **`ip6 daddr`** for IPv6: an address or a network, such as `192.168.10.0/24`.
- **`tcp dport`**, **`tcp sport`**, **`udp dport`**: a port, a range such as `1024-65535`, or a service name from `/etc/services`, such as `ssh`. **`th dport`** matches the port of TCP or UDP.
- **`iifname`**, **`oifname`**: the interface a packet came in on or goes out of, such as `lan0`.
- **`meta l4proto`**: the protocol inside, such as `icmp` or `ipv6-icmp`, in either family.
- **`ct state`**: where the packet stands in its connection, which the next lesson uses.

And the statements: the verdicts **`accept`**, **`drop`**, **`reject`**, **`jump`**, **`goto`** and **`return`**, which goes back to the chain that jumped; and **`counter`** and **`log`**, which let the packet go on to the rest of the rule.

## Handles

Every rule has a **handle**, a number that names it in its chain. **`nft -a`** prints them, as comments:

```console runnable
$ sudo nft -a list chain inet filter input
table inet filter {
	chain input { # handle 1
		type filter hook input priority filter; policy accept;
		tcp dport 8080 ip saddr 192.168.10.11 accept # handle 3
		tcp dport 8080 drop # handle 4
	}
}
```

A handle stays with its rule until the rule is deleted, however the rules around it move. **`nft replace rule ... handle N`** puts a new rule in that rule's place. Replace the `drop` with **`reject`**, which answers the client instead of keeping quiet:

```console runnable
$ sudo nft replace rule inet filter input handle 4 tcp dport 8080 reject

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (7) Failed to connect to 192.168.10.1 port 8080 after 0 ms: Could not connect to server
```

## Drop or reject

What a client sees:

- **`drop`**: nothing. Its SYN goes unanswered, it sends it again, and it gives up after its own timeout: two seconds here, a minute or more for most programs.
- **`reject`**: an answer at once. In an `inet` table, plain `reject` sends ICMP *port unreachable*, which a client takes as *connection refused*, as if nothing listened there.

`nc -zv` shows the error a client gets: **`-z`** connects and closes, **`-v`** says how it went, and **`-w 2`** gives up after two seconds. **`reject with`** picks the answer: **`tcp reset`** answers a TCP connection with a reset, and **`icmpx admin-prohibited`** says a firewall refused it, which a client reports as *no route to host*:

```console runnable
$ sudo ip netns exec pc2 nc -zv -w 2 192.168.10.1 8080
nc: connect to 192.168.10.1 port 8080 (tcp) failed: Connection refused

$ sudo nft replace rule inet filter input handle 4 tcp dport 8080 reject with icmpx admin-prohibited

$ sudo ip netns exec pc2 nc -zv -w 2 192.168.10.1 8080
nc: connect to 192.168.10.1 port 8080 (tcp) failed: No route to host

$ sudo nft replace rule inet filter input handle 4 tcp dport 8080 drop

$ sudo ip netns exec pc2 nc -zv -w 2 192.168.10.1 8080
nc: connect to 192.168.10.1 port 8080 (tcp) timed out: Operation now in progress
```

A `reject` tells your own users at once that something is closed; a `drop` gives a scanner nothing, but leaves every client waiting. A common choice is `reject` on the LAN and `drop` for the internet.

## Inserting and deleting

**`nft add rule`** adds at the end, and **`nft insert rule`** at the top. With **`position N`**, `add` puts a rule after the rule with handle N, and `insert` before it. A **`comment`** stays with a rule and shows in every listing:

```console runnable
$ sudo nft insert rule inet filter input tcp dport 22 counter accept

$ sudo nft add rule inet filter input position 3 tcp dport 8080 ip saddr 192.168.10.12 counter comment '"watching pc2"'

$ sudo nft -a list chain inet filter input
table inet filter {
	chain input { # handle 1
		type filter hook input priority filter; policy accept;
		tcp dport 22 counter packets 0 bytes 0 accept # handle 5
		tcp dport 8080 ip saddr 192.168.10.11 accept # handle 3
		tcp dport 8080 ip saddr 192.168.10.12 counter packets 0 bytes 0 comment "watching pc2" # handle 6
		tcp dport 8080 drop # handle 4
	}
}
```

A comment's text goes in double quotes inside nft, and those in single quotes for the shell. **`nft delete rule ... handle N`** deletes one rule; a rule has no other name, and a handle that no rule has is an error, with a caret under it:

```console runnable
$ sudo nft delete rule inet filter input handle 7
Error: Could not process rule: No such file or directory
delete rule inet filter input handle 7
                                     ^

$ sudo nft delete rule inet filter input handle 6
```

The rest go from the small to the large:

- **`nft flush chain`** empties a chain, which stays with its hook and its policy.
- **`nft delete chain`** deletes an empty chain that no rule jumps to.
- **`nft flush table`** empties every chain in a table, and **`nft delete table`** deletes the table and all in it.
- **`nft flush ruleset`** deletes every table there is.

```console runnable
$ sudo nft delete chain inet filter admin

$ sudo nft flush table inet filter

$ sudo nft list table inet filter
table inet filter {
	chain input {
		type filter hook input priority filter; policy accept;
	}
}

$ sudo nft flush ruleset

$ sudo nft list ruleset
```

## A ruleset in a file

A whole ruleset is easier to read and to keep as a file, in the same syntax `nft list` prints. **`define`** names a value that **`$name`** uses:

```sh runnable
cat > fw.nft <<'EOF'
#!/usr/sbin/nft -f
flush ruleset

define admin = 192.168.10.11

table inet filter {
  chain input {
    type filter hook input priority filter; policy accept;
    tcp dport 8080 ip saddr $admin accept
    tcp dport 8080 reject
  }
}
EOF
```

```console runnable
$ sudo nft -c -f fw.nft

$ sudo nft -f fw.nft

$ sudo nft list ruleset
table inet filter {
	chain input {
		type filter hook input priority filter; policy accept;
		tcp dport 8080 ip saddr 192.168.10.11 accept
		tcp dport 8080 reject
	}
}
```

- **`nft -c -f FILE`** checks the file, against the kernel too, and changes nothing; it is quiet when the file is good.
- **`nft -f FILE`** loads it as **one transaction**: all of it goes in at once, or, on any error, none of it does, so no packet ever meets half a ruleset.
- The **`flush ruleset`** at the top is part of the same transaction: the old ruleset goes and the new one comes in one step, and loading the file twice gives the same ruleset, not two copies.

A file with a typo shows the second point. Make one, check it, and load it anyway:

```console runnable
$ sed 's/reject/rejekt/' fw.nft > bad.nft

$ sudo nft -c -f bad.nft
bad.nft:10:26-26: Error: syntax error, unexpected newline
    tcp dport 8080 rejekt
                         ^

$ sudo nft -f bad.nft
bad.nft:10:26-26: Error: syntax error, unexpected newline
    tcp dport 8080 rejekt
                         ^

$ sudo nft list ruleset | grep 8080
		tcp dport 8080 ip saddr 192.168.10.11 accept
		tcp dport 8080 reject
```

The error names the file, line and columns. Its own `flush ruleset` went with the rest of the file, so the ruleset is the one from before. **`nft list ruleset`** prints a ruleset in the same syntax, so its output can be saved and loaded back; **`-s`** leaves out the counters' values:

```console runnable
$ sudo nft -s list ruleset > saved.nft

$ sudo nft flush ruleset

$ sudo nft -f saved.nft

$ sudo nft list tables
table inet filter
```

A saved ruleset has no `flush ruleset` line of its own: loaded twice, it adds its rules twice.

## At boot

The rules live in the kernel and are gone at the next boot. Ubuntu's **`nftables.service`** loads **`/etc/nftables.conf`**, which it ships with a table of empty chains:

```console runnable
$ cat /etc/nftables.conf
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
	chain input {
		type filter hook input priority filter;
	}
	chain forward {
		type filter hook forward priority filter;
	}
	chain output {
		type filter hook output priority filter;
	}
}

$ systemctl cat nftables.service | grep -E '^(Type|Exec)'
Type=oneshot
ExecStart=/usr/sbin/nft -f /etc/nftables.conf
ExecReload=/usr/sbin/nft -f /etc/nftables.conf
ExecStop=/usr/sbin/nft flush ruleset

$ systemctl is-enabled nftables
disabled
```

- It is a **oneshot**: it loads the file and is done, with nothing left running.
- **`reload`** loads the file again, so the file's `flush ruleset` is what keeps a reload from doubling it.
- **`stop`** runs **`nft flush ruleset`**, which deletes every table, those that `fail2ban`, `firewalld` or Docker made among them.

Put the file in place, enable the unit and start it, and its ruleset is what every boot starts with:

```console runnable
$ sudo cp fw.nft /etc/nftables.conf

$ sudo nft flush ruleset

$ sudo systemctl enable --now nftables
Created symlink '/etc/systemd/system/sysinit.target.wants/nftables.service' → '/usr/lib/systemd/system/nftables.service'.

$ sudo nft list ruleset | grep 8080
		tcp dport 8080 ip saddr 192.168.10.11 accept
		tcp dport 8080 reject

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (7) Failed to connect to 192.168.10.1 port 8080 after 0 ms: Could not connect to server
```

Change `/etc/nftables.conf`, check it with `nft -c -f`, and `sudo systemctl reload nftables` loads it. The lab machine starts fresh each time it boots, so the file is gone with it.

```console runnable
$ exit
logout
```

```mistakes
- **Leaving the braces unquoted.** `nft add chain inet filter input { type filter ...; }` gives the shell the semicolons; put the braces in single quotes.
- **Adding a rule after a rule that already decided.** The first verdict ends the chain; a rule below a match-all `drop` is never read.
- **`nft flush chain` on a chain whose policy is `drop`.** Its rules go and its policy stays, so it drops everything, SSH included.
- **Deleting a rule by its position.** Rules have no number of their own in a chain; `nft -a` shows their handles, and `delete` takes a handle.
- **A file without `flush ruleset` loaded twice.** Each load adds its rules again; start the file with `flush ruleset`, or with `destroy table` for its own tables.
- **`systemctl stop nftables` to stop one table.** It runs `nft flush ruleset`, which deletes every program's tables.
- **Choosing `drop` for your own LAN.** Clients hang until their timeout; `reject` tells them at once.
- **Not checking a file first.** `nft -c -f FILE` finds the error before `nft -f` does, with nothing changed.
```

```quiz
id: nf-quote
question: "Why is `sudo nft add chain inet filter input '{ type filter hook input priority filter; }'` quoted?"
options:
  - text: "The shell would take the semicolon as the end of the command, and the braces for its own"
    correct: true
  - "nft only reads quoted arguments"
  - "The quotes make the chain a base chain"
  - "Without quotes the chain is made in the `ip` family"
explain: "The quotes keep the shell's hands off `;` and `{ }`, so nft gets the whole chain definition."
```

```quiz
id: nf-policy
question: "A base chain has `policy drop;` and two rules, `tcp dport 22 accept` and `tcp dport 80 accept`. What happens to a packet for port 443?"
options:
  - text: "No rule gives it a verdict, so the policy drops it"
    correct: true
  - "It is accepted, since no rule drops it"
  - "nft refuses a chain without a rule for every port"
  - "It goes on to the next table, which accepts it"
explain: "The policy is the verdict for a packet that reaches the end of the chain."
```

```quiz
id: nf-order
question: "A chain has `tcp dport 8080 drop`, then `tcp dport 8080 ip saddr 192.168.10.11 accept`. Does `192.168.10.11` reach port 8080?"
options:
  - text: "No: the first rule drops its packets, and the accept is never read"
    correct: true
  - "Yes: the more exact rule wins"
  - "Yes: accept rules are read first"
  - "Only when the chain's policy is `accept`"
explain: "Rules are read from the top, and the first verdict ends the chain."
```

```quiz
id: nf-handle
question: "How do you delete one rule from a chain?"
options:
  - text: "Find its handle with `nft -a list chain`, then `nft delete rule FAMILY TABLE CHAIN handle N`"
    correct: true
  - "`nft delete rule FAMILY TABLE CHAIN 3`, for the third rule"
  - "Repeat the rule with `nft delete rule` and its text"
  - "`nft flush chain`, then add back the others"
explain: "A rule is named by its handle, which `-a` prints as a comment; it stays the same however the other rules move."
```

```quiz
id: nf-reject-client
question: "A rule rejects port 8080 with plain `reject` in an `inet` table. What does `nc -zv host 8080` report?"
options:
  - text: "`Connection refused`, at once"
    correct: true
  - "`timed out`, after its timeout"
  - "`succeeded`"
  - "`No route to host`"
explain: "Plain `reject` sends ICMP port unreachable, which the client takes as a refused connection; `drop` would leave it waiting, and `icmpx admin-prohibited` gives `No route to host`."
```

```quiz
id: nf-atomic
question: "`fw.nft` starts with `flush ruleset` and has a typo on its last line. What does `sudo nft -f fw.nft` leave loaded?"
options:
  - text: "The ruleset from before: the file is one transaction, its `flush ruleset` with it"
    correct: true
  - "Nothing: the flush ran before the typo"
  - "Every line before the typo"
  - "The file's rules without the bad one"
explain: "nft loads a file all at once or not at all, so a bad file changes nothing."
```

```quiz
id: nf-check
question: "Which command tells you whether `/etc/nftables.conf` would load, without loading it?"
options:
  - text: "`sudo nft -c -f /etc/nftables.conf`"
    correct: true
  - "`sudo nft -f /etc/nftables.conf --dry`"
  - "`sudo systemctl reload nftables`"
  - "`nft list ruleset /etc/nftables.conf`"
explain: "`-c` checks the file, against the running kernel too, and commits nothing."
```

```quiz
id: nf-service-stop
question: "fail2ban keeps its bans in a table of its own. What does `sudo systemctl stop nftables` do to them?"
options:
  - text: "Deletes them: the unit's stop runs `nft flush ruleset`, which deletes every table"
    correct: true
  - "Nothing: it only deletes `/etc/nftables.conf`'s tables"
  - "Saves them to `/etc/nftables.conf`"
  - "Pauses them until the next start"
explain: "`ExecStop=/usr/sbin/nft flush ruleset` empties the whole ruleset, whoever loaded it."
```

```task
id: nf-admin-only
title: An admin page for the admin
goal: |
  In the lab machine, with `fw-lab`'s networks, let only `pc1`, at `192.168.10.11`, reach the admin page on port 8080. Everyone else must be refused at once, not left waiting; the web server on port 80 stays open to all.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'A table and an `input` chain first: `sudo nft add table inet filter`, then the chain in single quotes.'
  - 'An `accept` for `pc1`''s address and port 8080, then a rule for port 8080 for everyone else.'
  - '`reject` answers at once; `drop` keeps quiet.'
checks:
  - name: pc1 reaches the admin page
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1'
    expect: "admin got GET / HTTP/1.1 from 192.168.10.11"
  - name: pc2 is refused at once
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 -o /dev/null http://192.168.10.1:8080/; echo $?'
    expect: "7"
  - name: port 80 is open to pc2
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1/ | head -1'
    expect: "lab1 got GET / HTTP/1.1 from 192.168.10.12"
solution: |
  lab
  sudo nft add table inet filter
  sudo nft add chain inet filter input '{ type filter hook input priority filter; }'
  sudo nft add rule inet filter input tcp dport 8080 ip saddr 192.168.10.11 accept
  sudo nft add rule inet filter input tcp dport 8080 reject
```

```task
id: nf-one-rule
title: One rule too many
goal: |
  In the lab machine, with `fw-lab`'s networks, the table `inet filter` has four rules on `input`, one of which drops the web server on port 80 for everyone. Delete that rule, and only that rule: the other three stay as they are.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; printf "%s\n" "table inet filter {" "chain input {" "type filter hook input priority filter;" "tcp dport 22 accept" "tcp dport 8080 ip saddr 192.168.10.11 accept" "tcp dport 80 drop" "tcp dport 8080 reject" "}" "}" | nft -f -' >/dev/null 2>&1
hints:
  - '`sudo nft -a list chain inet filter input` shows each rule''s handle.'
  - '`sudo nft delete rule inet filter input handle N` deletes the one with handle N.'
  - 'Only the `drop` for port 80 goes.'
checks:
  - name: pc2 reaches the web server
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1/ | head -1'
    expect: "lab1 got GET / HTTP/1.1 from 192.168.10.12"
  - name: the other three rules stay, in their order
    run: |
      lab run 'nft list chain inet filter input | grep -E "dport" | tr -s "\t" " " | tr "\n" ";"'
    expect: " tcp dport 22 accept; tcp dport 8080 ip saddr 192.168.10.11 accept; tcp dport 8080 reject;"
  - name: pc2 is still kept from the admin page
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 -o /dev/null http://192.168.10.1:8080/; echo $?'
    expect: "7"
solution: |
  lab
  sudo nft -a list chain inet filter input
  sudo nft delete rule inet filter input handle 4
```

```task
id: nf-at-boot
title: Rules for the next boot
goal: |
  In the lab machine, with `fw-lab`'s networks, make `/etc/nftables.conf` a ruleset that refuses port 8080 to everyone but `pc1`, at `192.168.10.11`, and have `nftables.service` load it at every boot, and now. Reloading the unit must not add the rules a second time.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'Write the file in nft''s own syntax: a `table inet filter` with an `input` chain and two rules.'
  - 'A first line of `flush ruleset` keeps a reload from adding the rules again.'
  - '`sudo nft -c -f /etc/nftables.conf` checks it; `sudo systemctl enable --now nftables` loads it now and at boot.'
checks:
  - name: nftables.service is enabled
    run: |
      lab run 'systemctl is-enabled nftables'
    expect: "enabled"
  - name: the file's ruleset refuses pc2 and lets pc1 in
    run: |
      lab run 'nft flush ruleset; systemctl restart nftables; ip netns exec pc2 curl -s -m 2 -o /dev/null http://192.168.10.1:8080/; echo $?; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1'
    expect: "7\nadmin got GET / HTTP/1.1 from 192.168.10.11"
  - name: a reload adds nothing
    run: |
      lab run 'a=$(nft list ruleset | wc -l); systemctl reload nftables; systemctl reload nftables; b=$(nft list ruleset | wc -l); [ "$a" = "$b" ] && echo same || echo "$a lines, then $b"'
    expect: "same"
solution: |
  lab
  printf '%s\n' 'flush ruleset' 'table inet filter {' '  chain input {' '    type filter hook input priority filter;' '    tcp dport 8080 ip saddr 192.168.10.11 accept' '    tcp dport 8080 reject' '  }' '}' | sudo tee /etc/nftables.conf > /dev/null
  sudo nft -c -f /etc/nftables.conf
  sudo systemctl enable --now nftables
```
