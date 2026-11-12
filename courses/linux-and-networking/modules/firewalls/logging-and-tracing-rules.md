---
id: logging-and-tracing-rules
title: "Logging and tracing rules"
summary: "Seeing what a firewall does: counters in rules, a last rule that counts what the policy drops, and named counters that rules share and that are listed and reset by name; the `log` statement, why its lines go nowhere in a container, and `log group`, which hands packets to `ulogd2` or `tcpdump`; a limit on logging; `nft monitor`, which prints each change to the ruleset; and tracing, which follows one packet through every chain and rule it meets."
minutes: 45
objectives:
  - Count the packets a rule matches and the packets a policy drops, and reset the counts
  - Share a named counter between rules, and list and reset it by name
  - Log packets to a netlink log group, and read them with `ulogd2` or `tcpdump`
  - Limit how often a rule logs
  - Watch the ruleset change with `nft monitor`
  - Follow a packet through the ruleset with `meta nftrace set 1` and `nft monitor trace`
sources:
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
  - title: "nftables wiki: Counters"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Counters
  - title: "nftables wiki: Logging traffic"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Logging_traffic
  - title: "nftables wiki: Ruleset debug/tracing"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Ruleset_debug/tracing
resources:
  - title: "nftables wiki: Stateful objects"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Stateful_objects
    kind: reference
    note: "Named counters, quotas and limits, and maps that pick one by a packet's value."
  - title: "ulogd"
    url: https://www.netfilter.org/projects/ulogd/index.html
    kind: tool
    note: "The daemon that reads netlink log groups and writes them to files, databases or JSON."
  - title: "xtables-monitor(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/xtables-monitor.8.html
    kind: reference
    note: "The `iptables-nft` way to watch rule changes and trace packets marked by `-j TRACE`."
---

## Counting packets

Start the lab machine and its networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/fw-lab
```

A firewall that drops a connection says nothing about it: the other side only waits. The first way to see what a ruleset does is to count. A **`counter`** in a rule counts the packets and bytes that reach it and match. A rule that is only `counter` matches every packet, so as the last rule of a chain it counts what the policy is about to drop. A ruleset that lets in SSH and the web, and counts both:

```sh runnable
cat > fw.nft <<'EOF'
flush ruleset
table inet filter {
    chain input {
        type filter hook input priority filter; policy drop;
        ct state established,related accept
        iif lo accept
        meta l4proto ipv6-icmp accept
        tcp dport 22 accept
        tcp dport 80 counter accept
        counter
    }
}
EOF
```

`meta l4proto ipv6-icmp accept` lets in the ICMPv6 that IPv6 needs to find its neighbours. Load it, visit the web server from both PCs, and ping `lab1` twice from `pc1`:

```console runnable
$ sudo nft -f fw.nft

$ for pc in pc1 pc2; do sudo ip netns exec $pc curl -s -m 2 -o /dev/null http://192.168.10.1/; done

$ sudo ip netns exec pc1 ping -c 2 -i 0.2 -W 1 192.168.10.1 | tail -2 | head -1
2 packets transmitted, 0 received, 100% packet loss, time 204ms

$ sudo nft list chain inet filter input
table inet filter {
	chain input {
		type filter hook input priority filter; policy drop;
		ct state established,related accept
		iif "lo" accept
		meta l4proto ipv6-icmp accept
		tcp dport 22 accept
		tcp dport 80 counter packets 2 bytes 120 accept
		counter packets 2 bytes 168
	}
}
```

Two visits, and the web rule counted two packets: `ct state established,related accept` comes first, so only the first packet of each connection, the SYN, got as far as the counter. 60 bytes is a SYN's length, counted from its IP header. The last rule counted the two pings, 84 bytes each, which the policy then dropped. A counter's place in the chain decides what it counts.

**`nft reset rules`** prints a chain, table or ruleset with its counters, and sets them back to zero:

```console runnable
$ sudo nft reset rules chain inet filter input
table inet filter {
	chain input {
		type filter hook input priority filter; policy drop;
		ct state established,related accept
		iif "lo" accept
		meta l4proto ipv6-icmp accept
		tcp dport 22 accept
		tcp dport 80 counter packets 2 bytes 120 accept
		counter packets 2 bytes 168
	}
}
```

## Named counters

A counter in a rule belongs to the rule. A **named counter** lives in the table, like a named set: rules name it with **`counter name NAME`**, several rules can add to one, and it is listed and reset by its name. Count the new connections `pc1` makes to the admin page, and let them in:

```console runnable
$ sudo nft add counter inet filter admin

$ sudo nft insert rule inet filter input tcp dport 8080 ip saddr 192.168.10.11 ct state new counter name admin accept

$ sudo ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ sudo nft list counters
table inet filter {
	counter admin {
		packets 1 bytes 60
	}
}

$ sudo nft reset counter inet filter admin
table inet filter {
	counter admin {
		packets 1 bytes 60
	}
}

$ sudo nft list counter inet filter admin
table inet filter {
	counter admin {
		packets 0 bytes 0
	}
}
```

`ct state new` keeps the count to one packet per connection, as the rule is now first in the chain. **`nft list counters`** lists every named counter, and **`nft reset counter`** prints one and sets it to zero. A map can choose the counter by a packet's value, `counter name tcp dport map { 80 : "web", 8080 : "admin" }`, so one rule keeps a count for each port.

## Logging

The **`log`** statement writes a line for each packet it sees. It decides nothing: the packet goes on to the next rule, so a `log` rule goes before the rule that accepts or drops. **`prefix "TEXT"`** starts each line with text that says which rule wrote it, **`level`** gives it a syslog level, `warn` if none, and **`flags all`** adds TCP sequence numbers and options, IP options and the socket's user.

A plain `log` writes to the kernel's log, which `journalctl -k` reads. The kernel keeps those lines only for its first network namespace, the one a machine of its own runs in, unless the whole kernel is set otherwise with `net.netfilter.nf_log_all_netns`. This lab machine runs in a namespace of its own, so its plain `log` lines go nowhere. The other way works anywhere: **`log group N`** hands each packet to a program listening on netlink log group `N`, through the kernel's `nfnetlink_log`. With no program there, the packet is not logged at all.

**`ulogd2`** is such a program. Its file, `/etc/ulogd.conf`, has it listen on group 0 and write the lines to **`/var/log/ulog/syslogemu.log`**, in the same format the kernel's log would have. Start it, and log every packet to the admin page:

```console runnable
$ sudo systemctl start ulogd2

$ sudo cat /proc/net/netfilter/nfnetlink_log
    0    422     0 2 65531    100  1

$ sudo nft 'insert rule inet filter input tcp dport 8080 log prefix "admin: " group 0'
```

**`/proc/net/netfilter/nfnetlink_log`** lists the groups that have a listener, one line each: the group, the listener's netlink port, the packets waiting, the copy mode and how many bytes of each packet it copies, how long it waits to send a batch, in hundredths of a second, and a use count. Group 0 is `ulogd2`'s. The rule is quoted whole, so the shell keeps the prefix's quotes for `nft`. `pc2` is not let in to the admin page, so its try is logged and then dropped:

```console runnable
$ sudo ip netns exec pc2 curl -s -m 1 -o /dev/null http://192.168.10.1:8080/

$ sudo tail -n 1 /var/log/ulog/syslogemu.log
Nov  1 09:18:56 lab1 admin:  IN=lan0 OUT= MAC=d6:94:2e:ff:b3:b4:ce:dd:7c:84:5a:38:08:00 SRC=192.168.10.12 DST=192.168.10.1 LEN=60 TOS=00 PREC=0x00 TTL=64 ID=46400 DF PROTO=TCP SPT=32914 DPT=8080 SEQ=2951538854 ACK=0 WINDOW=64240 SYN URGP=0 MARK=0x0
```

After the date, the machine's name and the prefix, each field is one thing about the packet:

| Field | Meaning |
|---|---|
| `IN=lan0` | the interface it came in on |
| `OUT=` | the one it would leave by, none for a packet to this machine |
| `MAC=` | the link header: the destination's address, the source's, and the type, `08:00` for IPv4 |
| `SRC=`, `DST=` | the source and destination addresses |
| `LEN=` | the IP length, 60 for this SYN |
| `TOS=`, `PREC=` | the IP header's type of service and precedence bits |
| `TTL=`, `ID=` | the time to live and the IP identification |
| `DF` | *don't fragment* is set |
| `PROTO=TCP`, `SPT=`, `DPT=` | the protocol and the ports |
| `SEQ=`, `ACK=`, `WINDOW=` | the TCP sequence and acknowledgement numbers and the window |
| `SYN` | the TCP flags that are set |
| `URGP=` | the urgent pointer, which no one uses |

## Logging to tcpdump

Each group has one listener at most. **`tcpdump`** listens on one as the interface **`nflog:N`**, and decodes the packets as it would on a network. Log tries on port 9000 to group 1, and capture them, writing `tcpdump`'s output to a file while it runs in the background:

```console runnable
$ sudo nft 'insert rule inet filter input tcp dport 9000 log prefix "probe: " group 1'

$ (sudo timeout 3 tcpdump -n -i nflog:1 < /dev/null > nflog.txt 2>&1 &); sleep 1; sudo ip netns exec pc1 nc -z -w 1 192.168.10.1 9000; sleep 3

$ cat nflog.txt
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on nflog:1, link-type NFLOG (Linux netfilter log messages), snapshot length 262144 bytes
09:18:59.618821 IP 192.168.10.11.47382 > 192.168.10.1.9000: Flags [S], seq 3419173578, win 64240, options [mss 1460,sackOK,TS val 2210924407 ecr 0,nop,wscale 7], length 0

1 packet captured
1 packet received by filter
0 packets dropped by kernel
```

`timeout 3` stops `tcpdump` after three seconds, and the `sleep 3` waits for it. The line is the SYN of `pc1`'s try, which the policy dropped. `tcpdump -w FILE` would keep the packets themselves, for Wireshark.

## Logging less

A log rule matches every packet an attacker sends, and each one is a line on disk. **`limit rate N/second|minute|hour [burst N packets]`** matches at most that often, so a `limit` before `log` caps the lines. The `burst` is how many may pass at once before the rate applies. Log at most one ping a minute, after the first two:

```console runnable
$ sudo nft 'add rule inet filter input icmp type echo-request limit rate 1/minute burst 2 packets log prefix "ping: " group 0'

$ sudo ip netns exec pc2 ping -c 5 -i 0.2 -W 1 192.168.10.1 | tail -2 | head -1
5 packets transmitted, 0 received, 100% packet loss, time 827ms

$ sudo grep -c 'ping:' /var/log/ulog/syslogemu.log
2
```

Five pings, two lines. `ufw`'s log rules in the last lesson did the same with `iptables`' `-m limit --limit 3/min --limit-burst 10`.

## Watching the ruleset change

**`nft monitor`** prints each change to the ruleset as it happens, in the syntax that would make it, which shows what a program such as `fail2ban` or `firewalld` does to the rules. Watch while a rule is added and deleted again:

```console runnable
$ (sudo timeout 2 stdbuf -oL nft monitor < /dev/null > monitor.txt 2>&1 &); sleep 0.5; sudo nft add rule inet filter input tcp dport 443 accept; sudo nft delete rule inet filter input handle $(sudo nft -a list chain inet filter input | grep 'dport 443' | grep -o '[0-9]*$'); sleep 2

$ cat monitor.txt
add rule inet filter input tcp dport 443 accept
# new generation 8 by process 382015 (nft)
delete rule inet filter input handle 13
# new generation 9 by process 382026 (nft)
```

**`stdbuf -oL`** makes `nft` write each line as it comes, rather than when its buffer fills. Each change is followed by a comment: the ruleset's new **generation**, a number that goes up by one with each change, and the process that made it. **`nft monitor new rules`**, `destroy`, `sets` and the like narrow what it prints. `nft -a list` printed each rule's handle, and `grep -o` took the number from the end of the line.

## Following one packet

A counter says how many packets a rule matched, and a log line that one did. A **trace** says everything a packet met: every base chain in every table, each rule that matched it, and the verdict at the end. The kernel traces a packet once a rule sets **`meta nftrace set 1`** on it. To see the whole path, set it as early as possible, in a chain of its own at `prerouting` before every other: **`priority raw - 1`**, one less than `raw`'s -300. Trace `pc2`'s tries on the admin page:

```console runnable
$ sudo nft add table inet trace

$ sudo nft add chain inet trace pre '{ type filter hook prerouting priority raw - 1; }'

$ sudo nft add rule inet trace pre ip saddr 192.168.10.12 tcp dport 8080 meta nftrace set 1

$ (sudo timeout 3 stdbuf -oL nft monitor trace < /dev/null > trace.txt 2>&1 &); sleep 0.5; sudo ip netns exec pc2 nc -z -w 1 192.168.10.1 8080; sleep 3

$ head -n 7 trace.txt
trace id 9932898c inet trace pre packet: iif "lan0" ether saddr ce:dd:7c:84:5a:38 ether daddr d6:94:2e:ff:b3:b4 ip saddr 192.168.10.12 ip daddr 192.168.10.1 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 39536 ip protocol tcp ip length 60 tcp sport 45868 tcp dport 8080 tcp flags == syn tcp window 64240
trace id 9932898c inet trace pre rule ip saddr 192.168.10.12 tcp dport 8080 meta nftrace set 1 (verdict continue)
trace id 9932898c inet trace pre policy accept
trace id 9932898c inet filter input packet: iif "lan0" ether saddr ce:dd:7c:84:5a:38 ether daddr d6:94:2e:ff:b3:b4 ip saddr 192.168.10.12 ip daddr 192.168.10.1 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 39536 ip protocol tcp ip length 60 tcp sport 45868 tcp dport 8080 tcp flags == syn tcp window 64240
trace id 9932898c inet filter input rule tcp dport 8080 log prefix "admin: " group 0 (verdict continue)
trace id 9932898c inet filter input rule counter packets 8 bytes 600 (verdict continue)
trace id 9932898c inet filter input policy drop
```

Every line starts with **`trace id`** and a number that holds together one pass through one hook, then the table and chain. Each base chain begins with a **`packet:`** line, the packet's fields in `nft`'s syntax: the interface, the link addresses, the IP header and the TCP ports and flags. Then come the rules that matched, each with its verdict: the `log` rule and the counter said `continue`, and the input chain ended in **`policy drop`**. A rule that did not match is not printed. A packet that left by a rule's `drop` or `accept` would end with that rule and `(verdict drop)`.

The trace marks only what the rule picks, so a busy machine traces only the packets in question. Delete the trace table when done: every marked packet costs a message. For rules made with `iptables-nft`, `iptables -t raw -A PREROUTING … -j TRACE` marks the packets and **`xtables-monitor --trace`** prints the trace, and **`xtables-monitor --event`**, which the `iptables` lesson used, is that tool's `nft monitor`.

Clear the ruleset, and stop `ulogd2`:

```console runnable
$ sudo nft delete table inet trace

$ sudo nft flush ruleset

$ sudo systemctl stop ulogd2

$ exit
logout
```

```mistakes
- **Looking for a chain's policy drops in its rules' counters.** The policy counts nothing; a last rule of only `counter` counts what reaches it.
- **Reading a counter after `ct state established,related accept` as every packet.** Only each connection's first packet gets that far.
- **Putting `log` after the rule that drops.** A dropped packet goes no further; `log` decides nothing, so put it first.
- **Logging without a limit.** An attacker writes your disk full a line at a time; put `limit rate` before `log`.
- **Plain `log` in a container, expecting lines in the kernel's log.** The kernel keeps them for its first network namespace only; log to a group, with a listener.
- **Two programs on one log group.** A group has one listener at most; give each its own group.
- **Marking packets for a trace after the chain that drops them.** Set `nftrace` in a chain at `priority raw - 1`, before every other.
- **Leaving a trace rule in place.** Every marked packet costs a message; delete the trace table when done.
```

```quiz
id: lt-policy-count
question: "How do you count the packets that a chain's `policy drop` drops?"
options:
  - text: "End the chain with a rule that is only `counter`: every packet that reaches it is about to be dropped"
    correct: true
  - "Add `counter` to the chain's `policy` line"
  - "Read the policy's count from `nft list chain`"
  - "Add `log` to the chain's declaration"
explain: "A policy keeps no count. A rule of only `counter` matches every packet, and as the last rule it sees exactly those the policy is about to drop."
```

```quiz
id: lt-counter-place
question: "A chain starts with `ct state established,related accept`, and a later rule is `tcp dport 80 counter accept`. Ten visits to the web server later, how many packets has the counter counted?"
options:
  - text: "Ten: only the first packet of each connection gets past the `established` rule"
    correct: true
  - "Every packet of the ten connections"
  - "None: `established` accepts everything"
  - "Twenty: one each way for each connection"
explain: "After a connection's first packet, conntrack marks its packets `established`, and the first rule accepts them before they reach the counter."
```

```quiz
id: lt-named-counter
question: "What can a named counter do that a counter in a rule cannot?"
options:
  - text: "Be shared by several rules, and listed and reset by its name"
    correct: true
  - "Count bytes as well as packets"
  - "Count the packets a policy drops"
  - "Keep its count after `nft flush ruleset`"
explain: "A named counter is an object in the table: rules add to it with `counter name NAME`, and `nft list counters` and `nft reset counter` take it by name."
```

```quiz
id: lt-log-continues
question: "A rule `tcp dport 22 log prefix \"ssh: \"` matches a packet. What happens to the packet next?"
options:
  - text: "It goes on to the next rule: `log` writes a line and decides nothing"
    correct: true
  - "It is accepted"
  - "It is dropped"
  - "It is sent to user space, and waits for a verdict"
explain: "`log` is a statement that continues; a trace prints it with `(verdict continue)`."
```

```quiz
id: lt-no-listener
question: "A rule logs with `log group 2`, and no program listens on group 2. What is logged?"
options:
  - text: "Nothing: `log group` hands packets to the group's listener, and there is none"
    correct: true
  - "The lines go to the kernel's log instead"
  - "The lines wait in the kernel until a program listens"
  - "The rule drops the packets"
explain: "`nfnetlink_log` delivers each packet to the program on its group, such as `ulogd2` or `tcpdump -i nflog:2`; with none, it is not logged."
```

```quiz
id: lt-limit
question: "`limit rate 1/minute burst 2 packets log` sees five pings in a second. How many are logged?"
options:
  - text: "Two: the burst lets two pass at once, and the rate allows one more a minute later"
    correct: true
  - "One"
  - "Five"
  - "None: the burst must pass first"
explain: "The burst is how many may match at once; after that, the rate decides."
```

```quiz
id: lt-monitor
question: "What does `nft monitor` print?"
options:
  - text: "Each change to the ruleset as it happens, with the ruleset's new generation and the process that made it"
    correct: true
  - "Each packet that matches a rule"
  - "The counters of every rule, once a second"
  - "The packets marked with `nftrace`"
explain: "`nft monitor` prints changes to the rules, sets and tables; `nft monitor trace` is the one for packets."
```

```quiz
id: lt-nftrace
question: "Why put the rule that sets `meta nftrace set 1` in a `prerouting` chain at `priority raw - 1`?"
options:
  - text: "It runs before every other chain, so the trace shows the packet's whole path"
    correct: true
  - "Tracing works only at that priority"
  - "It makes the trace drop the packet"
  - "`raw` chains skip conntrack, which tracing needs"
explain: "The kernel traces a packet from the moment a rule marks it; a mark set late misses the chains before it."
```

```task
id: lt-count-drops
title: Count what the policy drops
goal: |
  In the lab machine, with `fw-lab`'s networks, the table `inet filter` already has an `input` chain that lets in SSH and the web server and drops the rest. Count the packets its policy drops, and only those, in a named counter `dropped` in the same table. What the chain lets in and drops must not change.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; printf "%s\n" "table inet filter {" "chain input {" "type filter hook input priority filter; policy drop;" "ct state established,related accept" "iif lo accept" "meta l4proto ipv6-icmp accept" "tcp dport { 22, 80 } accept" "}" "}" | nft -f -' >/dev/null 2>&1
hints:
  - '`sudo nft add counter inet filter dropped` makes the counter.'
  - 'A rule that is only `counter name dropped`, at the end of the chain, sees every packet the policy is about to drop.'
  - '`sudo nft list counter inet filter dropped` shows the count.'
checks:
  - name: accepted packets are not counted
    run: |
      lab run 'nft reset counter inet filter dropped >/dev/null 2>&1; ip netns exec pc1 curl -s -m 2 -o /dev/null http://192.168.10.1/; ip netns exec pc1 nc -z -w 2 192.168.10.1 22 2>/dev/null; nft list counter inet filter dropped 2>/dev/null | grep -o "packets [0-9]*"'
    expect: "packets 0"
  - name: dropped packets are counted
    run: |
      lab run 'nft reset counter inet filter dropped >/dev/null 2>&1; ip netns exec pc1 ping -c 3 -i 0.2 -W 1 192.168.10.1 >/dev/null; nft list counter inet filter dropped 2>/dev/null | grep -o "packets [0-9]*"'
    match: "^packets [3-9]$"
  - name: the chain lets in and drops what it did
    run: |
      lab run 'ip netns exec pc1 curl -s -m 2 http://192.168.10.1/ | head -1; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin'
    expect: "lab1 got GET / HTTP/1.1 from 192.168.10.11\n0"
solution: |
  lab
  sudo nft add counter inet filter dropped
  sudo nft add rule inet filter input counter name dropped
```

```task
id: lt-log-group
title: Log new connections to a group
goal: |
  In the lab machine, with `fw-lab`'s networks, log each new connection to the admin page on port 8080 to netlink log group 2, with the prefix `admin: `, for a program listening there. Log only the first packet of each connection, and nothing on other ports, and let the connections through.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'An `input` chain in a table such as `inet filter`, with no policy given, lets everything in.'
  - '`ct state new` matches a connection''s first packet.'
  - 'Quote the whole rule so the shell keeps the prefix''s quotes: `sudo nft ''add rule inet filter input tcp dport 8080 ct state new log prefix "admin: " group 2''`'
checks:
  - name: a rule logs to group 2 with the prefix
    run: |
      lab run 'nft list ruleset | grep -c "log prefix \"admin: \" group 2"'
    expect: "1"
  - name: a visit to the admin page logs one packet, and a visit to the web server none
    run: |
      lab run 'rm -f /run/lt.txt; (timeout 10 tcpdump -n -i nflog:2 > /run/lt.txt 2>/dev/null &); for i in $(seq 50); do grep -qE "^ *2 " /proc/net/netfilter/nfnetlink_log && break; sleep 0.1; done; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | head -1; ip netns exec pc1 curl -s -m 2 http://192.168.10.1/ | head -1; for i in $(seq 30); do grep -q Flags /run/lt.txt 2>/dev/null && break; sleep 0.1; done; sleep 1; pkill -INT -x tcpdump; for i in $(seq 50); do pgrep -x tcpdump >/dev/null || break; sleep 0.1; done; grep -c Flags /run/lt.txt'
    expect: "admin got GET / HTTP/1.1 from 192.168.10.11\nlab1 got GET / HTTP/1.1 from 192.168.10.11\n1"
solution: |
  lab
  sudo nft add table inet filter
  sudo nft add chain inet filter input '{ type filter hook input priority filter; }'
  sudo nft 'add rule inet filter input tcp dport 8080 ct state new log prefix "admin: " group 2'
```

```task
id: lt-trace
title: Find the rule that drops
goal: |
  In the lab machine, with `fw-lab`'s networks, `pc2`, at `192.168.10.12`, cannot reach the web server on `lab1`'s port 80, and `pc1` can. Trace `pc2`'s packets to find the rule that drops them, and delete that one rule: the other rules stay. Leave no tracing behind.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab; printf "%s\n" "table inet filter {" "chain input {" "type filter hook input priority filter;" "ct state established,related accept" "jump screen" "}" "chain screen {" "tcp dport 8080 ip saddr != 192.168.10.11 drop" "udp dport 53 drop" "ip saddr 192.168.10.12/30 tcp dport 80 drop" "tcp dport 9000 drop" "}" "}" | nft -f -' >/dev/null 2>&1
hints:
  - 'A chain at `type filter hook prerouting priority raw - 1` with `ip saddr 192.168.10.12 tcp dport 80 meta nftrace set 1` marks the packets.'
  - '`nft monitor trace`, run in the background with its output in a file while `pc2` tries, shows the rule with `(verdict drop)`.'
  - '`sudo nft -a list chain inet filter screen` shows each rule''s handle, and `sudo nft delete table inet trace` removes the tracing.'
checks:
  - name: pc2 reaches the web server
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1/ | head -1'
    expect: "lab1 got GET / HTTP/1.1 from 192.168.10.12"
  - name: the other rules stay
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin; nft list chain inet filter screen | grep -c drop'
    expect: "0\n3"
  - name: no tracing is left
    run: |
      lab run 'nft list ruleset | grep -c nftrace'
    expect: "0"
solution: |
  lab
  sudo nft add table inet trace
  sudo nft add chain inet trace pre '{ type filter hook prerouting priority raw - 1; }'
  sudo nft add rule inet trace pre ip saddr 192.168.10.12 tcp dport 80 meta nftrace set 1
  (sudo timeout 3 stdbuf -oL nft monitor trace < /dev/null > trace.txt 2>&1 &); sleep 0.5; sudo ip netns exec pc2 curl -s -m 1 -o /dev/null http://192.168.10.1/; sleep 3
  grep 'verdict drop' trace.txt
  sudo nft delete rule inet filter screen handle $(sudo nft -a list chain inet filter screen | grep '192.168.10.12/30' | grep -o '[0-9]*$')
  sudo nft delete table inet trace
```
