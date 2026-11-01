---
id: sets-and-maps
title: "Sets and maps"
summary: "nftables' sets: anonymous ones written into a rule, and named ones whose elements change while the rules stay as they are, with `nft add element`, `nft delete element` and `nft get element`; their types, and `typeof`; intervals of addresses, merged with `auto-merge`; concatenations that match an address and a port together; elements that expire; maps that turn a key into a value, such as an address to translate to, and verdict maps that turn it into `accept`, `drop` or a jump; and sets that rules fill from the packets themselves."
minutes: 45
objectives:
  - Match many addresses or ports in one rule with an anonymous set, and with a named set whose elements change while the rules run
  - Write a set's type with `type` or `typeof`, and hold networks and ranges in an interval set
  - Match an address and a port together with a concatenation
  - Give elements a timeout, and fill a set from the packets themselves
  - Turn a key into a value with a map, and into a verdict with a verdict map
sources:
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
  - title: "nftables wiki: Sets"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Sets
  - title: "nftables wiki: Maps"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Maps
  - title: "nftables wiki: Verdict Maps (vmaps)"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Verdict_Maps_(vmaps)
resources:
  - title: "nftables wiki: Concatenations"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Concatenations
    kind: reference
    note: "Matching several fields at once, in sets, maps and verdict maps."
  - title: "nftables wiki: Updating sets from the packet path"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Updating_sets_from_the_packet_path
    kind: guide
    note: "Sets that rules fill as packets pass, the base of the rate limits in the last lesson of this module."
  - title: "nftables wiki: Element timeouts"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Element_timeouts
    kind: reference
    note: "A set's default timeout, an element's own, and how `nft` lists what is left of them."
---

## One rule, many values

Start the lab machine and its networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/fw-lab
```

A rule that should match several ports or addresses could be written once for each. A **set** says them once: braces in a rule hold an **anonymous set**, and the rule matches when the packet's value is any of them. One lookup in the set replaces a run of rules, and costs about the same for ten values as for ten thousand:

```console runnable
$ sudo nft add table inet filter

$ sudo nft add chain inet filter input '{ type filter hook input priority filter; }'

$ sudo nft add rule inet filter input ip saddr { 192.168.10.11, 192.168.10.12 } tcp dport { 22, 80 } counter

$ sudo nft list chain inet filter input
table inet filter {
	chain input {
		type filter hook input priority filter; policy accept;
		ip saddr { 192.168.10.11, 192.168.10.12 } tcp dport { 22, 80 } counter packets 0 bytes 0
	}
}
```

An anonymous set belongs to its rule: changing it means replacing the rule. Flush the chain for what comes next:

```console runnable
$ sudo nft flush chain inet filter input
```

## Named sets

A **named set** lives in a table, apart from the rules, and rules look it up with **`@name`**. Its elements change while the rules stay as they are, which is how a program such as `fail2ban` blocks an address: it adds an element, and touches no rule. Make a set of admins' addresses, and let only them reach the admin page:

```console runnable
$ sudo nft add set inet filter admins '{ type ipv4_addr; }'

$ sudo nft add rule inet filter input tcp dport 8080 ip saddr @admins accept

$ sudo nft add rule inet filter input tcp dport 8080 reject with tcp reset

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (7) Failed to connect to 192.168.10.1 port 8080 after 0 ms: Could not connect to server
```

The set is empty, so `pc1` is turned away. **`reject with tcp reset`** answers a TCP connection with a reset, which `curl` reports as a refused connection. **`nft add element`** adds `pc1`:

```console runnable
$ sudo nft add element inet filter admins '{ 192.168.10.11 }'

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11

$ sudo nft list set inet filter admins
table inet filter {
	set admins {
		type ipv4_addr
		elements = { 192.168.10.11 }
	}
}
```

**`nft get element`** asks whether a set holds a value, and errors when it does not; **`nft delete element`** takes one out:

```console runnable
$ sudo nft get element inet filter admins '{ 192.168.10.11 }'
table inet filter {
	set admins {
		type ipv4_addr
		elements = { 192.168.10.11 }
	}
}

$ sudo nft get element inet filter admins '{ 192.168.10.12 }'
Error: Could not process rule: No such file or directory
get element inet filter admins { 192.168.10.12 }
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

$ sudo nft delete element inet filter admins '{ 192.168.10.11 }'
```

**`nft list sets`** lists every set, and **`nft flush set`** empties one.

## Types

A set holds one **type** of value. The common ones:

| Type | Values | Matched by |
|---|---|---|
| `ipv4_addr` | IPv4 addresses | `ip saddr`, `ip daddr` |
| `ipv6_addr` | IPv6 addresses | `ip6 saddr`, `ip6 daddr` |
| `inet_service` | port numbers | `tcp dport`, `udp sport` and the like |
| `inet_proto` | protocols, `tcp` or `udp` | `meta l4proto` |
| `ether_addr` | link addresses | `ether saddr` |
| `ifname` | interface names | `iifname`, `oifname` |
| `mark` | packet marks | `meta mark` |

So an `inet` table that lets admins in over IPv4 and IPv6 needs two sets, one of each address type. **`nft describe`** says what type an expression has, and **`typeof`** names the type by the expression instead, which is easier to get right:

```console runnable
$ nft describe ip6 saddr
payload expression, datatype ipv6_addr (IPv6 address) (basetype integer), 128 bits

$ sudo nft add set inet filter admins6 '{ typeof ip6 saddr; }'

$ sudo nft add element inet filter admins6 '{ fd00:10::11 }'

$ sudo nft list set inet filter admins6
table inet filter {
	set admins6 {
		typeof ip6 saddr
		elements = { fd00:10::11 }
	}
}
```

A value of the wrong type is an error, before anything changes. `nft` read `fd00:10::11` as a host name, since it is no IPv4 address, and found no IPv4 address for it:

```console runnable
$ sudo nft add element inet filter admins '{ fd00:10::11 }'
Error: Could not resolve hostname: Address family for hostname not supported
add element inet filter admins { fd00:10::11 }
                                 ^^^^^^^^^^^
```

## Networks and ranges

A plain set holds single values. **`flags interval`** lets it hold networks, written as prefixes, and ranges with a `-`. **`nft get element`** then answers with the interval a value falls in:

```console runnable
$ sudo nft add set inet filter nets '{ type ipv4_addr; flags interval; }'

$ sudo nft add element inet filter nets '{ 192.168.10.0/24, 172.16.0.10-172.16.0.20 }'

$ sudo nft get element inet filter nets '{ 192.168.10.12 }'
table inet filter {
	set nets {
		type ipv4_addr
		flags interval
		elements = { 192.168.10.0/24 }
	}
}

$ sudo nft add element inet filter admins '{ 192.168.10.0/24 }'
Error: You must add 'flags interval' to your set declaration if you want to add prefix elements
add element inet filter admins { 192.168.10.0/24 }
                                 ^^^^^^^^^^^^^^^
```

Without the flag, a network is refused. Elements of an interval set may not overlap; **`auto-merge`** joins overlapping and adjacent ones instead, so two halves of a network become the whole:

```console runnable
$ sudo nft add set inet filter merged '{ type ipv4_addr; flags interval; auto-merge; }'

$ sudo nft add element inet filter merged '{ 192.168.10.0/25, 192.168.10.128/25 }'

$ sudo nft list set inet filter merged
table inet filter {
	set merged {
		type ipv4_addr
		flags interval
		auto-merge
		elements = { 192.168.10.0/24 }
	}
}
```

## An address and a port together

A **concatenation** joins several values with **`.`**, so one element says *this address, to this port*. The set's type joins the types the same way, and the rule joins the expressions in the same order. Let `pc1` reach the admin page and `pc2` the web server, and neither the other:

```console runnable
$ sudo nft flush chain inet filter input

$ sudo nft add set inet filter pairs '{ type ipv4_addr . inet_service; }'

$ sudo nft add element inet filter pairs '{ 192.168.10.11 . 8080, 192.168.10.12 . 80 }'

$ sudo nft add rule inet filter input ip saddr . tcp dport @pairs accept

$ sudo nft add rule inet filter input tcp dport { 80, 8080 } reject with tcp reset

$ for pc in pc1 pc2; do for port in 80 8080; do printf '%s to %s: ' $pc $port; sudo ip netns exec $pc curl -s -m 2 -o /dev/null -w '%{http_code}\n' http://192.168.10.1:$port/; done; done
pc1 to 80: 000
pc1 to 8080: 200
pc2 to 80: 200
pc2 to 8080: 000
```

**`-w '%{http_code}\n'`** makes `curl` print only the reply's status: `200` is a page, and `000` no reply at all. Each machine got exactly its own pair.

## Elements that expire

**`flags timeout`** lets elements expire, after the set's **`timeout`** or after one an element gives itself. A set of blocked addresses that forgets each one after ten seconds:

```console runnable
$ sudo nft add set inet filter blocked '{ type ipv4_addr; flags timeout; timeout 10s; }'

$ sudo nft insert rule inet filter input ip saddr @blocked drop

$ sudo nft add element inet filter blocked '{ 192.168.10.12 }'

$ sudo nft list set inet filter blocked
table inet filter {
	set blocked {
		type ipv4_addr
		timeout 10s
		elements = { 192.168.10.12 expires 9s853ms }
	}
}

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1/ | head -1
curl: (28) Connection timed out after 2004 milliseconds

$ sleep 10

$ sudo ip netns exec pc2 curl -sS -m 2 http://192.168.10.1/ | head -1
lab1 got GET / HTTP/1.1 from 192.168.10.12
```

**`nft insert rule`** put the drop first in the chain, before the rules that accept. `expires` counts down what is left. An element can carry its own, longer or shorter: `'{ 192.168.10.12 timeout 1h }'`.

## Maps

A **map** turns a key into a value: its type is the key's, a colon, and the value's. The value can go where a rule needs one, such as the address of a **`dnat`**, which rewrites a packet's destination. Send `pc2`'s visits to `lab1`'s web server on to `web`, and leave `pc1`'s alone. A failed lookup ends the rule without a match, so `pc1`'s packets pass unchanged. Flush the `input` chain first, so that `pairs` lets everyone in:

```console runnable
$ sudo nft flush chain inet filter input

$ sudo nft add chain inet filter nat '{ type nat hook prerouting priority dstnat; }'

$ sudo nft add rule inet filter nat tcp dport 80 dnat ip to ip saddr map { 192.168.10.12 : 172.16.0.10 }

$ for pc in pc1 pc2; do sudo ip netns exec $pc curl -s -m 2 http://192.168.10.1/ | head -1; done
lab1 got GET / HTTP/1.1 from 192.168.10.11
web got GET / HTTP/1.1 from 192.168.10.12
```

`pc1`'s address is not a key in the map, so its visit reached `lab1`; `pc2`'s went on to `web`, through `lab1`, though it asked for `lab1`'s address. The next module, on NAT, does this properly.

A **verdict map** turns a key into a verdict: `accept`, `drop`, or a **`jump`** to a chain. One rule then does what a list of rules would, by interface, address or port. Clear the ruleset, and filter by port with a named verdict map, **`vmap @name`**:

```console runnable
$ sudo nft flush ruleset

$ sudo nft add table inet filter

$ sudo nft add chain inet filter input '{ type filter hook input priority filter; }'

$ sudo nft add map inet filter ports '{ type inet_service : verdict; }'

$ sudo nft add element inet filter ports '{ 22 : accept, 80 : accept, 8080 : drop }'

$ sudo nft add rule inet filter input tcp dport vmap @ports

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
curl: (28) Connection timed out after 2002 milliseconds

$ sudo nft delete element inet filter ports '{ 8080 }'

$ sudo nft add element inet filter ports '{ 8080 : accept }'

$ sudo ip netns exec pc1 curl -sS -m 2 http://192.168.10.1:8080/ | head -1
admin got GET / HTTP/1.1 from 192.168.10.11
```

A key already in a map is not replaced by `add element`: delete it, then add it with its new verdict. A port the map does not have, such as 53, finds nothing, and the packet goes on to the next rule.

## Sets the rules fill

A rule can add to a set itself: **`add @name { expression }`** puts the packet's value in, and **`update @name { expression }`** does the same and starts its timeout again. A set the packet path writes to is declared with **`flags dynamic`**: `nft` takes a plain `add` without it, but refuses an element that carries a limit or a count of its own, as those in this module's last lesson do. A set of the addresses that visited the web server in the last minute; the rule is inserted at the top, since the verdict map's `accept` for port 80 would end the chain before it:

```console runnable
$ sudo nft add set inet filter visitors '{ type ipv4_addr; flags dynamic, timeout; timeout 1m; }'

$ sudo nft insert rule inet filter input tcp dport 80 ct state new update @visitors { ip saddr }

$ for pc in pc1 pc2; do sudo ip netns exec $pc curl -s -o /dev/null http://192.168.10.1/; done

$ sudo nft list set inet filter visitors
table inet filter {
	set visitors {
		type ipv4_addr
		size 65535
		flags dynamic,timeout
		timeout 1m
		elements = { 192.168.10.11 expires 59s842ms,
			     192.168.10.12 expires 59s849ms }
	}
}
```

`ct state new` adds an address once per connection, not once per packet. A dynamic set has a **`size`**, the most elements it holds. The last lesson of this module puts a limit inside such a set, and so counts each address apart.

## Sets in a file

`nft list` prints sets and maps in the table they belong to, the same way a file declares them:

```console runnable
$ sudo nft list table inet filter | head -12
table inet filter {
	map ports {
		type inet_service : verdict
		elements = { 22 : accept,
			     80 : accept,
			     8080 : accept }
	}

	set visitors {
		type ipv4_addr
		size 65535
		flags dynamic,timeout
```

A file loaded with `nft -f` adds its elements to a set already there and removes none, unless the file starts with `flush ruleset`, which the last lesson's files did. Clear the ruleset:

```console runnable
$ sudo nft flush ruleset

$ exit
logout
```

```mistakes
- **Using an anonymous set for a list that changes.** Its elements belong to the rule; a named set changes without touching the rules.
- **A network in a set without `flags interval`.** `nft` refuses the prefix; declare the set with the flag.
- **An IPv6 address in an `ipv4_addr` set.** A set holds one type; an `inet` table needs a set of each address type.
- **Joining a concatenation in the wrong order.** The rule's `ip saddr . tcp dport` must follow the set's `ipv4_addr . inet_service`.
- **`add element` to change a map's value.** A key already there keeps its value; delete it, then add it.
- **Reading a failed map lookup as a drop.** It ends the rule without a match, and the packet goes on to the next rule.
- **Expecting `nft -f` to remove elements a file no longer lists.** It adds; start the file with `flush ruleset` to make it the whole truth.
- **Filling a set per packet when per connection was meant.** Without `ct state new`, every packet updates the set.
```

```quiz
id: sm-named-why
question: "Why does `fail2ban` block addresses by adding them to a named set, rather than by adding a rule for each?"
options:
  - text: "A named set's elements change while the rules stay as they are, and one lookup covers every address"
    correct: true
  - "Rules cannot match source addresses"
  - "Named sets survive a reboot without a file"
  - "Anonymous sets hold only ports"
explain: "Elements are added and deleted with `nft add element` and `nft delete element`; the rule that looks the set up never changes."
```

```quiz
id: sm-get-element
question: "What does `nft get element inet filter admins '{ 192.168.10.12 }'` do when the set does not hold that address?"
options:
  - text: "It exits with an error, as there is no such element"
    correct: true
  - "It adds the address"
  - "It prints the set, empty"
  - "It prints nothing and exits 0"
explain: "`get element` asks whether a set holds a value; a value it does not hold is an error."
```

```quiz
id: sm-interval
question: "`nft add element inet filter blocked '{ 10.0.0.0/8 }'` fails with *You must add 'flags interval'*. What is wrong?"
options:
  - text: "The set was declared without `flags interval`, so it holds single values only"
    correct: true
  - "Prefixes must be written as ranges"
  - "The set's type must be `ipv4_net`"
  - "`10.0.0.0/8` is not a valid network"
explain: "An interval set, declared with `flags interval`, holds prefixes and ranges; a plain one holds single values."
```

```quiz
id: sm-auto-merge
question: "An interval set with `auto-merge` is given `192.168.10.0/25` and `192.168.10.128/25`. What does it hold?"
options:
  - text: "`192.168.10.0/24`"
    correct: true
  - "The two halves, as given"
  - "Nothing: the elements overlap"
  - "`192.168.10.128/25` only"
explain: "`auto-merge` joins adjacent and overlapping elements into one interval."
```

```quiz
id: sm-concat
question: "A set has the type `ipv4_addr . inet_service` and the element `192.168.10.11 . 8080`. Which rule looks it up?"
options:
  - text: "`ip saddr . tcp dport @pairs accept`"
    correct: true
  - "`tcp dport . ip saddr @pairs accept`"
  - "`ip saddr @pairs tcp dport @pairs accept`"
  - "`ip saddr, tcp dport @pairs accept`"
explain: "A concatenation joins the expressions with `.` in the order of the set's type."
```

```quiz
id: sm-expires
question: "A set is declared with `flags timeout; timeout 10s;`, and an element is added without a timeout of its own. What happens to it?"
options:
  - text: "It is deleted ten seconds after it was added"
    correct: true
  - "It stays until the set is flushed"
  - "It is deleted ten seconds after its last match"
  - "It is refused: each element needs a timeout"
explain: "Elements take the set's timeout unless they carry their own; `nft list set` shows what is left as `expires`."
```

```quiz
id: sm-vmap-miss
question: "A rule is `tcp dport vmap { 22 : accept, 80 : accept }`, and a packet comes to port 53. What happens?"
options:
  - text: "The lookup finds nothing, and the packet goes on to the next rule"
    correct: true
  - "The packet is dropped"
  - "The packet is accepted"
  - "`nft` refused the rule, as 53 is missing"
explain: "A key a map does not hold ends the rule without a match, like any match that fails."
```

```quiz
id: sm-update
question: "A rule does `update @visitors { ip saddr }`. What is the difference from `add @visitors { ip saddr }`?"
options:
  - text: "`update` also starts the element's timeout again when it is already there; `add` leaves it"
    correct: true
  - "`update` changes the rule, `add` the set"
  - "`add` needs `flags dynamic`, `update` does not"
  - "None: they are the same statement"
explain: "Both put the packet's value in the set; `update` refreshes the timeout of one already there."
```

```task
id: sm-blocklist
title: A block list
goal: |
  In the lab machine, with `fw-lab`'s networks, make a named set `blocked` of IPv4 addresses in the table `inet filter`, and a rule in an `input` chain there that drops every packet from an address in it. Put `pc2`, at `192.168.10.12`, in it. Blocking another address later must need no change to the rules.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - '`sudo nft add set inet filter blocked ''{ type ipv4_addr; }''` makes the set, once the table and an `input` base chain exist.'
  - '`ip saddr @blocked drop` looks the set up.'
  - '`sudo nft add element inet filter blocked ''{ 192.168.10.12 }''` puts `pc2` in.'
checks:
  - name: the set holds pc2
    run: |
      lab run 'nft list set inet filter blocked 2>/dev/null | grep -c "192.168.10.12"'
    expect: "1"
  - name: pc2 is dropped and pc1 is not
    run: |
      lab run 'ip netns exec pc2 curl -s -m 2 http://192.168.10.1/ | grep -c lab1; ip netns exec pc1 curl -s -m 2 http://192.168.10.1/ | head -1'
    expect: "0\nlab1 got GET / HTTP/1.1 from 192.168.10.11"
  - name: an address added to the set is blocked at once
    run: |
      lab run 'nft add element inet filter blocked "{ 192.168.10.11 }"; ip netns exec pc1 curl -s -m 2 http://192.168.10.1/ | grep -c lab1; nft delete element inet filter blocked "{ 192.168.10.11 }"; ip netns exec pc1 curl -s -m 2 http://192.168.10.1/ | grep -c lab1'
    expect: "0\n1"
solution: |
  lab
  sudo nft add table inet filter
  sudo nft add chain inet filter input '{ type filter hook input priority filter; }'
  sudo nft add set inet filter blocked '{ type ipv4_addr; }'
  sudo nft add rule inet filter input ip saddr @blocked drop
  sudo nft add element inet filter blocked '{ 192.168.10.12 }'
```

```task
id: sm-pairs
title: Each PC its own port
goal: |
  In the lab machine, with `fw-lab`'s networks, let `pc1`, at `192.168.10.11`, reach the admin page on port 8080 and not the web server on port 80, and `pc2`, at `192.168.10.12`, the web server and not the admin page. Keep the allowed pairs of address and port in one named set, `pairs`, in the table `inet filter`, looked up by one rule. Other ports, such as SSH's 22, stay open to both.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'The set''s type is a concatenation: `type ipv4_addr . inet_service`.'
  - '`ip saddr . tcp dport @pairs accept`, then a rule that rejects or drops ports 80 and 8080 for everyone else.'
  - 'An element is written `192.168.10.11 . 8080`.'
checks:
  - name: each PC reaches its own port and not the other
    run: |
      lab run 'for c in "pc1 80" "pc1 8080" "pc2 80" "pc2 8080"; do set -- $c; ip netns exec $1 curl -s -m 2 http://192.168.10.1:$2/ | grep -c got; done | paste -sd " " -'
    expect: "0 1 1 0"
  - name: SSH is open to both
    run: |
      lab run 'for pc in pc1 pc2; do ip netns exec $pc nc -z -w 2 192.168.10.1 22 && echo "$pc ssh"; done'
    expect: "pc1 ssh\npc2 ssh"
  - name: the rule looks the pairs up in the set pairs
    run: |
      lab run 'nft add element inet filter pairs "{ 192.168.10.11 . 80 }"; ip netns exec pc1 curl -s -m 2 http://192.168.10.1/ | grep -c got; nft delete element inet filter pairs "{ 192.168.10.11 . 80 }"'
    expect: "1"
solution: |
  lab
  sudo nft add table inet filter
  sudo nft add chain inet filter input '{ type filter hook input priority filter; }'
  sudo nft add set inet filter pairs '{ type ipv4_addr . inet_service; }'
  sudo nft add element inet filter pairs '{ 192.168.10.11 . 8080, 192.168.10.12 . 80 }'
  sudo nft add rule inet filter input ip saddr . tcp dport @pairs accept
  sudo nft add rule inet filter input tcp dport '{ 80, 8080 }' reject with tcp reset
```

```task
id: sm-port-map
title: Ports in a verdict map
goal: |
  In the lab machine, with `fw-lab`'s networks, make one rule in an `input` chain of the table `inet filter` decide by destination port with a named verdict map, `ports`: SSH on 22 and the web server on 80 accepted, and the admin page on 8080 dropped. Changing a port's verdict later must need only a change to the map.
setup: |
  lab stop
  lab run 'nft list tables >/dev/null 2>&1' || { echo "This task needs nftables in the node's kernel, which this node lacks" >&2; exit 1; }
  lab run '/usr/local/lib/lab/fw-lab' >/dev/null 2>&1
hints:
  - 'A verdict map''s type ends in `: verdict`: `type inet_service : verdict`.'
  - 'Its elements are `22 : accept, 80 : accept, 8080 : drop`.'
  - '`tcp dport vmap @ports` is the rule.'
checks:
  - name: ports is a verdict map of ports
    run: |
      lab run 'nft list map inet filter ports 2>/dev/null | grep -cE "(type inet_service|typeof tcp dport) : verdict"'
    expect: "1"
  - name: SSH and the web are open, the admin page is not
    run: |
      lab run 'ip netns exec pc1 nc -z -w 2 192.168.10.1 22 && echo ssh; ip netns exec pc2 curl -s -m 2 http://192.168.10.1/ | head -1; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin'
    expect: "ssh\nlab1 got GET / HTTP/1.1 from 192.168.10.12\n0"
  - name: a change to the map changes the verdict
    run: |
      lab run 'nft delete element inet filter ports "{ 8080 }"; nft add element inet filter ports "{ 8080 : accept }"; ip netns exec pc1 curl -s -m 2 http://192.168.10.1:8080/ | grep -c admin'
    expect: "1"
solution: |
  lab
  sudo nft add table inet filter
  sudo nft add chain inet filter input '{ type filter hook input priority filter; }'
  sudo nft add map inet filter ports '{ type inet_service : verdict; }'
  sudo nft add element inet filter ports '{ 22 : accept, 80 : accept, 8080 : drop }'
  sudo nft add rule inet filter input tcp dport vmap @ports
```
