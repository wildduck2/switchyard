---
id: network-address-types
title: Network addresses
summary: "An address that carries its own mask, a network that refuses a stray host bit, operators that ask what sits inside what, an order that puts every network just before the hosts it holds, and the index that answers the question a B-tree cannot."
minutes: 35
objectives:
  - Store a host address in inet and a network in cidr, and say which input each one refuses
  - Take an address apart into its host, mask, network and broadcast
  - Test containment and overlap with the network operators
  - Do arithmetic on addresses and walk a range of them
  - Predict the order addresses sort in, and why text gets it wrong
  - Find the subnet a host belongs to, including the most specific one
  - Store hardware addresses in macaddr and macaddr8, and group them by vendor
  - Choose a B-tree or a GiST index for a containment query, and name the operator class
sources:
  - title: "PostgreSQL network address types"
    url: https://www.postgresql.org/docs/18/datatype-net-types.html
  - title: "PostgreSQL network address functions and operators"
    url: https://www.postgresql.org/docs/18/functions-net.html
  - title: "PostgreSQL GiST built-in operator classes"
    url: https://www.postgresql.org/docs/18/gist.html#GIST-BUILTIN-OPCLASSES
resources:
  - title: "MySQL miscellaneous functions"
    url: https://dev.mysql.com/doc/refman/8.4/en/miscellaneous-functions.html
    kind: reference
    note: "INET_ATON, INET6_ATON and the IS_IPV4 family, which are what MySQL has instead of an address type."
  - title: "RFC 4632: Classless Inter-domain Routing"
    url: https://www.rfc-editor.org/rfc/rfc4632.html
    kind: reference
    note: "The prefix notation that cidr is named after, and the longest-match rule a routing lookup follows."
---

## Four types, and what each one holds

```console runnable
$ psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname IN ('inet','cidr','macaddr','macaddr8') ORDER BY typname"
cidr|-1
inet|-1
macaddr|6
macaddr8|8

$ psql -tAc "SELECT pg_column_size('192.168.1.5'::inet), pg_column_size('192.168.1.0/24'::cidr), pg_column_size('2001:db8::1'::inet), pg_column_size('08:00:2b:01:02:03'::macaddr)"
10|10|22|6
```

PostgreSQL has two types for IP addresses and two for hardware addresses. A `typlen` of `-1` means variable length: `inet` and `cidr` hold either an IPv4 or an IPv6 address in the same column, so their size depends on which one. The ten bytes of an IPv4 value are a four-byte length header, one byte saying which family the address is, one byte for the mask length, and the four bytes of the address. An IPv6 value has sixteen address bytes instead of four, which makes twenty-two. `macaddr` is a fixed six bytes and `macaddr8` a fixed eight, with no header at all.

```console runnable
$ psql -q -c "CREATE TABLE sizes (a inet)" -c "INSERT INTO sizes VALUES ('192.168.1.5'),('2001:db8::1')"

$ psql -tAc "SELECT a, pg_column_size(a) FROM sizes"
192.168.1.5|7
2001:db8::1|19
```

Stored in a row, the same two addresses cost seven and nineteen bytes, because a short value on disk gets a one-byte header instead of four. Either way an address column is smaller than the text it replaces, `192.168.1.5` alone being eleven characters, and unlike text it can only hold an address.

## An address with a mask, and a network

```console runnable
$ psql -tAc "SELECT '192.168.1.5'::inet, '192.168.1.5/24'::inet, '192.168.1.0/24'::cidr, '192.168.1.0/24'::inet"
192.168.1.5|192.168.1.5/24|192.168.1.0/24|192.168.1.0/24
```

An `inet` value is a host address with an optional mask, written after a slash as the number of leading bits that name the network. `192.168.1.5/24` says two things at once: this host is `192.168.1.5`, and it sits on a network whose first twenty-four bits are `192.168.1`. Without a slash the mask is the full width, thirty-two bits for IPv4, and the output leaves it off.

A `cidr` value is a network and nothing else: the bits that name it, and how many there are. The fourth column shows that `inet` can hold a network too, written the same way, which is why the choice between the two is about what the column means, and about what each one refuses.

```console runnable
$ psql -tAc "SELECT '192.168.1.5/24'::cidr"
ERROR:  invalid cidr value: "192.168.1.5/24"
LINE 1: SELECT '192.168.1.5/24'::cidr
               ^
DETAIL:  Value has bits set to right of mask.
```

The mask says the network is the first twenty-four bits, and the last eight, the `5`, are set. As a network that is meaningless, so `cidr` refuses it, and the DETAIL line says exactly which rule was broken. This is the reason to use `cidr` for a column of networks: a typo that turns `10.1.5.0/24` into `10.1.5.1/24` is caught on the way in instead of being stored as a network nobody can match.

```console runnable
$ psql -tAc "SELECT '192.168.1'::cidr, '10'::cidr, '2001:db8::/32'::cidr"
192.168.1.0/24|10.0.0.0/8|2001:db8::/32
```

`cidr` accepts an abbreviated input and fills it in. Three octets with no mask become a `/24`, and one octet becomes a `/8`, following the old classful rules for a missing mask. It is better not to rely on this: write the mask, and nobody reading the query has to know the rule.

```console runnable
$ psql -tAc "SELECT set_masklen('10.1.5.10'::inet, 24)::cidr, network(set_masklen('10.1.5.10'::inet, 24)), '10.1.5.10/24'::inet::cidr"
10.1.5.0/24|10.1.5.0/24|10.1.5.0/24
```

The input refuses host bits, but a cast does not: casting an `inet` to `cidr` clears them and keeps the network. All three columns arrive at the network `10.1.5.0/24` from the host `10.1.5.10` on it, by setting the mask and casting, by asking for the network, and by casting the written form. That cast is the usual way to turn the address of a machine into the subnet it is on.

```console runnable
$ psql -tAc "SELECT '192.168.1.300'::inet"
ERROR:  invalid input syntax for type inet: "192.168.1.300"
LINE 1: SELECT '192.168.1.300'::inet
               ^

$ psql -tAc "SELECT '192.168.1.5/33'::inet"
ERROR:  invalid input syntax for type inet: "192.168.1.5/33"
LINE 1: SELECT '192.168.1.5/33'::inet
               ^
```

An octet over 255 and a mask longer than thirty-two bits are both refused. A text column takes either without a word, and the first query that tries to make sense of the value finds out later.

## Taking an address apart

```console runnable
$ psql -tAc "SELECT host('192.168.1.5/24'::inet), masklen('192.168.1.5/24'::inet), netmask('192.168.1.5/24'::inet), network('192.168.1.5/24'::inet), broadcast('192.168.1.5/24'::inet), hostmask('192.168.1.5/24'::inet)"
192.168.1.5|24|255.255.255.0|192.168.1.0/24|192.168.1.255/24|0.0.0.255
```

Six functions, six answers about one value, in the order of the columns:

- `host` is the address alone, as text, with no mask.
- `masklen` is the mask as a number of bits.
- `netmask` is the same mask written as an address, the dotted form a network configuration file uses.
- `network` is the network the host is on, as a `cidr`.
- `broadcast` is the last address of that network, with every host bit set.
- `hostmask` is the inverse of the netmask, the bits that belong to the host.

```console runnable
$ psql -tAc "SELECT family('192.168.1.5'::inet), family('2001:db8::1'::inet), abbrev('192.168.1.5/24'::inet), abbrev('192.168.1.0/24'::cidr), text('192.168.1.5/24'::inet)"
4|6|192.168.1.5/24|192.168.1/24|192.168.1.5/24
```

`family` returns 4 or 6. `abbrev` gives the shortest display form: for an `inet` that leaves off a full-width mask, which this one is not, and for a `cidr` it drops the zero octets the mask already covers, so `192.168.1.0/24` shortens to `192.168.1/24`. `text` always writes the mask, which matters as soon as the value is compared as a string.

```console runnable
$ psql -tAc "SELECT '192.168.1.5'::inet = '192.168.1.5/24'::inet, host('192.168.1.5'::inet) = host('192.168.1.5/24'::inet), '192.168.1.5'::inet::text, host('192.168.1.5'::inet)"
f|t|192.168.1.5/32|192.168.1.5
```

The mask is part of the value. `192.168.1.5` and `192.168.1.5/24` are the same machine and two different `inet` values, so they are not equal, and a join on the column will not match one to the other. When the question is whether two values name the same host, compare `host()` of each, as the second column does. The third column is the other surprise: the cast to text writes the mask even when the input left it off, and `host()` is the function that gives the bare address.

```console runnable
$ psql -tAc "SELECT network('2001:db8::1/64'::inet), masklen('2001:db8::1'::inet), family('::ffff:192.168.1.5'::inet), '2001:DB8:0:0:0:0:0:1'::inet"
2001:db8::/64|128|6|2001:db8::1
```

IPv6 works the same way with a 128-bit width. The output is the canonical form, lower case with the longest run of zero groups folded into `::`, so two spellings of one address compare equal and display the same. An IPv4 address written in the IPv6 mapped form, `::ffff:192.168.1.5`, is an IPv6 value and reports family 6.

## Inside, around and across

```console runnable
$ psql -tAc "SELECT '192.168.1.5'::inet << '192.168.1.0/24'::inet, '192.168.1.0/24'::inet <<= '192.168.1.0/24'::inet, '192.168.1.0/24'::inet >> '192.168.1.5'::inet, '192.168.1.0/24'::inet && '192.168.1.128/25'::inet"
t|t|t|t
```

The network operators read as arrows pointing at the larger side:

| Operator | True when |
| --- | --- |
| `a << b` | `a` is strictly inside `b` |
| `a <<= b` | `a` is inside `b` or equal to it |
| `a >> b` | `a` strictly contains `b` |
| `a >>= b` | `a` contains `b` or equals it |
| `a && b` | either one contains the other |

The second column is the reason both forms exist: a network is not strictly inside itself, so a query asking whether an address belongs to a network list that may hold the address itself as a `/32` wants `<<=`. The last column is overlap, `192.168.1.128/25` being the top half of `192.168.1.0/24`. Two networks either nest or do not touch at all, so for addresses overlap means containment in one direction or the other.

```console runnable
$ psql -tAc "SELECT '192.168.1.5'::inet << '2001:db8::/32'::inet, inet_same_family('192.168.1.5'::inet,'2001:db8::1'::inet)"
f|f
```

An IPv4 address is never inside an IPv6 network, and comparing across the families is not an error: it is false. `inet_same_family` asks the question directly.

## Arithmetic on addresses

```console runnable
$ psql -tAc "SELECT '192.168.1.5'::inet + 10, '192.168.1.5'::inet - 10, '192.168.1.15'::inet - '192.168.1.5'::inet, pg_typeof('192.168.1.15'::inet - '192.168.1.5'::inet)"
192.168.1.15|192.168.0.251|10|bigint
```

Adding a number to an address moves it along, carrying across the octets as a number would, so ten below `192.168.1.5` is `192.168.0.251`. Subtracting one address from another gives the distance between them as a `bigint`, which is how many addresses lie between two hosts.

```console runnable
$ psql -tAc "SELECT '192.168.1.0'::inet + g FROM generate_series(0,3) g"
192.168.1.0
192.168.1.1
192.168.1.2
192.168.1.3
```

`generate_series` does not take addresses, but it takes numbers, and adding each one to a starting address walks the range. This is the way to list every address of a small subnet, to find the free ones by an anti-join against the addresses in use.

```console runnable
$ psql -tAc "SELECT inet_merge('192.168.1.5/32'::inet,'192.168.2.5/32'::inet), set_masklen('192.168.1.5/24'::inet, 16), set_masklen('192.168.1.5/32'::cidr, 24)"
192.168.0.0/22|192.168.1.5/16|192.168.1.0/24
```

`inet_merge` gives the smallest network that holds both of its arguments: the two hosts differ in the third octet, `1` against `2`, and the smallest network that holds both is the `/22` starting at `192.168.0.0`. `set_masklen` changes the mask, and what it does to the host bits depends on the type: on an `inet` it keeps them, on a `cidr` it clears them, because a network cannot carry them.

## The order addresses sort in

```console runnable
$ psql -tAc "SELECT a FROM (VALUES ('192.168.1.5'::inet),('192.168.1.0/24'),('192.168.1.0/25'),('192.168.0.255'),('192.168.2.0'),('192.168.1.200')) v(a) ORDER BY a"
192.168.0.255
192.168.1.0/24
192.168.1.0/25
192.168.1.5
192.168.1.200
192.168.2.0
```

Addresses sort as numbers, and a network sorts immediately before the addresses inside it, the shorter mask first. `192.168.1.0/24` comes before `192.168.1.0/25`, which comes before `192.168.1.5` and `192.168.1.200`, both of which are in the `/24`. Sorting a mixed list of networks and hosts therefore gives an outline: every network followed by what it contains.

```console runnable
$ psql -tAc "SELECT a FROM (VALUES ('192.168.1.5/32'::inet),('192.168.1.0/24'),('10.0.0.1/32'),('2001:db8::1/128')) v(a) ORDER BY a"
10.0.0.1
192.168.1.0/24
192.168.1.5
2001:db8::1

$ psql -tAc "SELECT '192.168.1.5'::inet < '192.168.1.40'::inet, '192.168.1.5' < '192.168.1.40'"
t|f
```

Every IPv4 value sorts before every IPv6 one. The second query is the reason not to store addresses as text: as addresses, `.5` is less than `.40`, and as strings it is greater, because the character `5` comes after `4`. A text column sorts `192.168.1.40` before `192.168.1.5`, and a range query on it returns the wrong rows.

## Which subnet a host is in

```console runnable
$ psql -q -c "CREATE TABLE nets (name text, net cidr)" -c "INSERT INTO nets VALUES ('office','10.1.0.0/16'),('servers','10.1.5.0/24'),('db','10.1.5.128/25'),('vpn','10.8.0.0/16')"

$ psql -tAc "SELECT h.a, n.name FROM (VALUES ('10.1.5.200'::inet),('10.1.5.10'),('10.1.9.9'),('10.9.9.9')) h(a) LEFT JOIN nets n ON h.a << n.net ORDER BY h.a, masklen(n.net)"
10.1.5.10|office
10.1.5.10|servers
10.1.5.200|office
10.1.5.200|servers
10.1.5.200|db
10.1.9.9|office
10.9.9.9|
```

A join on `<<` matches each host to every network it is inside. The networks nest, so a host can be in several: `10.1.5.200` is in the office `/16`, in the servers `/24` inside it, and in the db `/25` inside that. `10.9.9.9` is in none of them, and the left join keeps it with an empty name. The rows are ordered by mask length within each host, widest network first.

```console runnable
$ psql -tAc "SELECT h.a, (SELECT name FROM nets WHERE h.a << net ORDER BY masklen(net) DESC LIMIT 1) FROM (VALUES ('10.1.5.200'::inet),('10.1.5.10'),('10.1.9.9'),('10.9.9.9')) h(a) ORDER BY h.a"
10.1.5.10|servers
10.1.5.200|db
10.1.9.9|office
10.9.9.9|
```

Usually the question is the most specific network, which is what a router does with its table: of all the prefixes that match, the longest wins. Ordering the matches by `masklen` descending and keeping the first is that rule written in SQL, and each host now has one answer.

## Keeping the column honest

```console runnable
$ psql -q -c "CREATE TABLE devices (id int, addr inet CHECK (addr << '10.0.0.0/8' OR addr << '172.16.0.0/12' OR addr << '192.168.0.0/16'), mac macaddr)"

$ psql -c "INSERT INTO devices VALUES (1, '10.1.5.10', '08:00:2b:01:02:03')"
INSERT 0 1

$ psql -c "INSERT INTO devices VALUES (2, '8.8.8.8', '08:00:2b:0a:0b:0c')"
ERROR:  new row for relation "devices" violates check constraint "devices_addr_check"
DETAIL:  Failing row contains (2, 8.8.8.8, 08:00:2b:0a:0b:0c).
```

The type keeps out what is not an address, and a check constraint with the network operators keeps out the addresses the column should not hold. These three networks are the private ranges, so a public address is refused and the DETAIL line shows the row that broke the rule. The same constraint on a text column would need a regular expression and still could not say whether `172.31.0.1` is inside `172.16.0.0/12`.

## Hardware addresses

```console runnable
$ psql -tAc "SELECT '08:00:2b:01:02:03'::macaddr, '08-00-2b-01-02-03'::macaddr, '08002b:010203'::macaddr, '08002b010203'::macaddr"
08:00:2b:01:02:03|08:00:2b:01:02:03|08:00:2b:01:02:03|08:00:2b:01:02:03
```

A MAC address arrives in many spellings, with colons, with hyphens, in two halves or none, and `macaddr` accepts all of them and writes one. A column of them can be compared and joined without first agreeing on the punctuation.

```console runnable
$ psql -tAc "SELECT trunc('08:00:2b:01:02:03'::macaddr), '08:00:2b:01:02:03:04:05'::macaddr8, trunc('08:00:2b:01:02:03:04:05'::macaddr8), macaddr8_set7bit('08:00:2b:01:02:03:04:05'::macaddr8)"
08:00:2b:00:00:00|08:00:2b:01:02:03:04:05|08:00:2b:00:00:00:00:00|0a:00:2b:01:02:03:04:05

$ psql -tAc "SELECT '08:00:2b:01:02:03'::macaddr::macaddr8"
08:00:2b:ff:fe:01:02:03
```

The first three bytes of a hardware address identify the manufacturer, and `trunc` keeps those and zeroes the rest. `macaddr8` holds the eight-byte EUI-64 form, and `macaddr8_set7bit` sets the bit that IPv6 flips when it builds an interface identifier from one, which turns the leading `08` into `0a`. Casting a six-byte address to eight bytes inserts `ff:fe` in the middle, the standard way to widen one. The cast the other way works only when those two middle bytes are `ff:fe`.

```console runnable
$ psql -q -c "INSERT INTO devices VALUES (3, '192.168.1.7', '00:1a:2b:3c:4d:5e'),(4, '172.16.0.9', '08:00:2b:ff:00:01')"

$ psql -tAc "SELECT trunc(mac), count(*) FROM devices GROUP BY trunc(mac) ORDER BY trunc(mac)"
00:1a:2b:00:00:00|1
08:00:2b:00:00:00|2
```

Grouping by `trunc(mac)` counts the devices from each manufacturer. The refused row never arrived, so the table holds three devices and two of them share a vendor prefix.

## Which index answers which question

```console runnable
$ psql -q -c "CREATE TABLE hosts (id int, addr inet)" -c "INSERT INTO hosts SELECT g, ('10.' || (g / 65536) || '.' || ((g / 256) % 256) || '.' || (g % 256))::inet FROM generate_series(1,100000) g" -c "CREATE INDEX hosts_addr ON hosts (addr)" -c "VACUUM ANALYZE hosts"

$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM hosts WHERE addr << '10.0.5.0/24'::inet"
                                     QUERY PLAN                                      
-------------------------------------------------------------------------------------
 Aggregate
   ->  Index Only Scan using hosts_addr on hosts
         Index Cond: ((addr > '10.0.5.0/24'::inet) AND (addr <= '10.0.5.255'::inet))
         Filter: (addr << '10.0.5.0/24'::inet)
(4 rows)

$ psql -tAc "SELECT count(*) FROM hosts WHERE addr << '10.0.5.0/24'::inet"
256
```

A hundred thousand hosts with a plain B-tree index, and a question about which of them are inside one network. A B-tree knows nothing about `<<`, yet the plan uses it: because addresses sort with every network just before its contents, the hosts inside `10.0.5.0/24` form one contiguous run of the index, and the planner rewrites the containment as the range on the Index Cond line. The Filter line re-checks the original condition on each row the range returns. The `256` is the size of a `/24`.

```console runnable
$ psql -q -c "CREATE TABLE routes (net cidr, via text)" -c "INSERT INTO routes SELECT ('10.' || (g / 256) || '.' || (g % 256) || '.0/24')::cidr, 'gw' || (g % 4) FROM generate_series(0,65535) g" -c "CREATE INDEX routes_net_btree ON routes (net)" -c "VACUUM ANALYZE routes"

$ psql -c "EXPLAIN (COSTS OFF) SELECT * FROM routes WHERE net >> '10.1.5.200'::inet"
                  QUERY PLAN                   
-----------------------------------------------
 Seq Scan on routes
   Filter: ((net)::inet >> '10.1.5.200'::inet)
(2 rows)
```

The reverse question has no such range. With sixty-five thousand networks in the column, asking which of them contains one address is a routing lookup, and the networks that contain a given address are not one run of the sorted index, so the B-tree is no help and the plan reads every row.

```console runnable
$ psql -q -c "CREATE INDEX routes_net_gist ON routes USING gist (net inet_ops)" -c "VACUUM ANALYZE routes"

$ psql -c "EXPLAIN (COSTS OFF) SELECT * FROM routes WHERE net >> '10.1.5.200'::inet"
                    QUERY PLAN                     
---------------------------------------------------
 Index Scan using routes_net_gist on routes
   Index Cond: ((net)::inet >> '10.1.5.200'::inet)
(2 rows)

$ psql -tAc "SELECT * FROM routes WHERE net >> '10.1.5.200'::inet"
10.1.5.0/24|gw1
```

A GiST index built with the `inet_ops` operator class understands all the network operators, including `>>` and `&&`, and the lookup becomes an index scan. The `(net)::inet` in both plans is the `cidr` column being used as an `inet`, which is free: the two types share a layout.

The operator class has to be named. `inet_ops` is not the default GiST class for these types, so `USING gist (net)` on its own fails with no default operator class for access method gist in a database without extensions. In a database where the `btree_gist` extension is installed, as it is if you followed the exclusion constraint in [[data-types]], the same statement succeeds and silently builds the extension's `gist_inet_ops` class instead, which supports only the six comparison operators and answers none of the containment questions. SP-GiST also has an `inet_ops` class, and there it is the default.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT typeof('192.168.1.5'), '192.168.1.5' < '192.168.1.40';"
text|0
```

SQLite has no address type. An address is text, it sorts as text, and `.5` comes after `.40`. The usual workaround is to store an IPv4 address as the integer it is, computed by the application, which sorts and compares correctly but has to be converted back for display.

```console runnable
$ mysql learner -N -B -e "SELECT INET_ATON('192.168.1.5'), INET_NTOA(3232235781), HEX(INET6_ATON('2001:db8::1')), LENGTH(INET6_ATON('192.168.1.5'))"
3232235781	192.168.1.5	20010DB8000000000000000000000001	4

$ mysql learner -N -B -e "SELECT INET_ATON('192.168.1.300') IS NULL, IS_IPV4('192.168.1.5'), IS_IPV6('2001:db8::1'), IS_IPV4_COMPAT(INET6_ATON('::192.168.1.5'))"
1	1	1	1
```

MySQL has no address type either, but it has the conversions. `INET_ATON` turns an IPv4 address into the integer for an `INT UNSIGNED` column and `INET_NTOA` turns it back. `INET6_ATON` produces the binary form, four bytes for IPv4 and sixteen for IPv6, for a `VARBINARY(16)` column that holds both. An invalid address becomes `NULL` rather than an error, which is the first line of the second query, and the `IS_IPV4` functions test text before converting it. None of this gives a mask, a containment operator or a network type: a subnet query becomes a range between two integers the application computes.

```quiz
id: net-inet-or-cidr
question: Which column type refuses the value 10.1.5.1/24, and why?
options:
  - text: cidr, because a network value cannot have bits set to the right of its mask
    correct: true
  - inet, because a host address cannot carry a mask
  - Both, because 10.1.5.1 is not the first address of the network
  - Neither, because both types clear the host bits on input
explain: inet stores a host with its mask and accepts it. cidr stores a network and refuses it, while a cast from inet to cidr clears the host bits instead of refusing.
```

```quiz
id: net-mask-in-equality
question: Why does a join between an inet column holding 192.168.1.5 and one holding 192.168.1.5/24 find no match?
options:
  - text: The mask is part of the value, so the two are different inet values even though they name the same host
    correct: true
  - Because inet cannot be compared with the equality operator
  - Because a value with a mask is stored as a cidr
  - Because the join needs an explicit cast to text first
explain: Comparing host() of each side compares the bare addresses. Casting to text would not help, since the cast writes /32 on the first value and /24 on the second.
```

```quiz
id: net-reverse-lookup-index
question: A table holds sixty-five thousand networks in a cidr column. Which index lets a query find the networks that contain one given address?
options:
  - text: A GiST index with the inet_ops operator class named
    correct: true
  - A B-tree index, because the planner rewrites the containment as a range
  - A GiST index with no operator class named
  - A hash index on the network column
explain: The B-tree rewrite works for addresses inside a network, which are one run of the sorted index. The networks containing an address are not, so only inet_ops answers it, and it must be named because it is not the GiST default.
```

```quiz
id: net-sort-order
question: In what order do 192.168.1.5, 192.168.1.0/25 and 192.168.1.0/24 sort as inet values?
options:
  - text: 192.168.1.0/24, then 192.168.1.0/25, then 192.168.1.5
    correct: true
  - 192.168.1.5, then 192.168.1.0/24, then 192.168.1.0/25
  - 192.168.1.0/25, then 192.168.1.0/24, then 192.168.1.5
  - The order is undefined because networks and hosts cannot be compared
explain: A network sorts just before the addresses inside it, the shorter mask first, which is what lets a B-tree answer a containment query as a range.
```

```mistakes
- **Storing addresses as text.** It accepts 192.168.1.300, sorts .40 before .5, and needs a regular expression for every subnet question.
- **Using inet for a column of networks.** It accepts a stray host bit; cidr refuses it.
- **Comparing inet values that carry different masks.** The mask is part of the value; compare host() when the question is the machine.
- **Using the cast to text to get the bare address.** It adds /32; host() is the function for that.
- **Using << when the list can hold the address itself.** A value is not strictly inside itself; <<= includes it.
- **Taking the first match as the subnet.** Networks nest; order by masklen descending for the most specific one.
- **Writing USING gist (addr) without an operator class.** It fails, or with btree_gist installed builds a class that knows no containment operator; name inet_ops.
- **Expecting a B-tree to answer which networks contain an address.** It answers the opposite question only.
- **Porting MySQL integer addresses as they are.** INET_ATON gives an integer with no mask; convert it to inet and write the networks as cidr.
```

## Practice

```task
id: network-the-address-and-the-network
title: The address, and the network
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `parts.txt`: one line, pipe separated, the host, mask length, netmask, network, broadcast and hostmask of `192.168.1.5/24` as an inet.
  - `refused.txt`: one line, the count of lines saying bits are set to the right of the mask, from casting the text `192.168.1.5/24` to cidr.
  - `equal.txt`: one line, pipe separated, whether `192.168.1.5` and `192.168.1.5/24` are equal as inet values, and whether their host parts are equal.
  - `order.txt`: six lines, the inet values `192.168.1.5`, `192.168.1.0/24`, `192.168.1.0/25`, `192.168.0.255`, `192.168.2.0` and `192.168.1.200` in sort order.
folder: /home/learner/lab/more-data-types/net-parts
setup: |
  mkdir -p /home/learner/lab/more-data-types/net-parts
  rm -f /home/learner/lab/more-data-types/net-parts/*.txt
hints:
  - 'The six accessors are host, masklen, netmask, network, broadcast and hostmask.'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed.'
  - 'A VALUES list with the first value cast to inet gives the whole column that type.'
checks:
  - name: One address, six answers
    run: cd /home/learner/lab/more-data-types/net-parts && test -s parts.txt && cat parts.txt
    expect: "192.168.1.5|24|255.255.255.0|192.168.1.0/24|192.168.1.255/24|0.0.0.255"
  - name: The network refused its stray host bit
    run: cd /home/learner/lab/more-data-types/net-parts && test -s refused.txt && cat refused.txt
    expect: "1"
  - name: The same machine, two different values
    run: cd /home/learner/lab/more-data-types/net-parts && test -s equal.txt && cat equal.txt
    expect: "f|t"
  - name: Every network just before what it holds
    run: cd /home/learner/lab/more-data-types/net-parts && test -s order.txt && cat order.txt
    expect: |
      192.168.0.255
      192.168.1.0/24
      192.168.1.0/25
      192.168.1.5
      192.168.1.200
      192.168.2.0
solution: |
  cd ~/lab/more-data-types/net-parts
  psql -tAc "SELECT host('192.168.1.5/24'::inet), masklen('192.168.1.5/24'::inet), netmask('192.168.1.5/24'::inet), network('192.168.1.5/24'::inet), broadcast('192.168.1.5/24'::inet), hostmask('192.168.1.5/24'::inet)" > parts.txt
  psql -tAc "SELECT '192.168.1.5/24'::cidr" 2>&1 | grep -c 'bits set to right of mask' > refused.txt
  psql -tAc "SELECT '192.168.1.5'::inet = '192.168.1.5/24'::inet, host('192.168.1.5'::inet) = host('192.168.1.5/24'::inet)" > equal.txt
  psql -tAc "SELECT a FROM (VALUES ('192.168.1.5'::inet),('192.168.1.0/24'),('192.168.1.0/25'),('192.168.0.255'),('192.168.2.0'),('192.168.1.200')) v(a) ORDER BY a" > order.txt
  cat parts.txt refused.txt equal.txt order.txt
```

```task
id: network-the-subnet-each-host-is-in
title: The subnet each host is in
goal: |
  The button below empties the working folder, drops the tables if they are there, and creates `nets (name text, net cidr)` holding `office` at `10.1.0.0/16`, `servers` at `10.1.5.0/24`, `db` at `10.1.5.128/25` and `vpn` at `10.8.0.0/16`.

  The hosts are `10.1.5.200`, `10.1.5.10`, `10.1.9.9` and `10.9.9.9`. Write four files, as bare lines with no headers:

  - `every.txt`: one line per host and network it is inside, pipe separated, the host and the network name, ordered by host and then by mask length. A host inside no network appears once with an empty name.
  - `longest.txt`: four lines, one per host in address order, pipe separated, the host and the name of the most specific network it is inside, empty if none.
  - `guarded.txt`: create `devices (id int, addr inet, mac macaddr)` with a check that the address is inside `10.0.0.0/8`, `172.16.0.0/12` or `192.168.0.0/16`. One line, the count of lines saying a check constraint was violated, from inserting `(2, '8.8.8.8', '08:00:2b:0a:0b:0c')`.
  - `vendors.txt`: after inserting `(1, '10.1.5.10', '08:00:2b:01:02:03')`, `(3, '192.168.1.7', '00:1a:2b:3c:4d:5e')` and `(4, '172.16.0.9', '08:00:2b:ff:00:01')`, one line per manufacturer prefix in order, pipe separated, the prefix and the number of devices with it.
folder: /home/learner/lab/more-data-types/net-subnets
setup: |
  mkdir -p /home/learner/lab/more-data-types/net-subnets
  rm -f /home/learner/lab/more-data-types/net-subnets/*.txt
  psql -q -c "DROP TABLE IF EXISTS nets, devices CASCADE" \
    -c "CREATE TABLE nets (name text, net cidr)" \
    -c "INSERT INTO nets VALUES ('office','10.1.0.0/16'),('servers','10.1.5.0/24'),('db','10.1.5.128/25'),('vpn','10.8.0.0/16')"
hints:
  - 'A LEFT JOIN on h.a << n.net keeps the host that is in no network.'
  - 'A scalar subquery ordered by masklen(net) DESC with LIMIT 1 picks the most specific match.'
  - 'trunc on a macaddr keeps the manufacturer prefix and zeroes the rest.'
checks:
  - name: Every network a host is inside
    run: cd /home/learner/lab/more-data-types/net-subnets && test -s every.txt && cat every.txt
    expect: |
      10.1.5.10|office
      10.1.5.10|servers
      10.1.5.200|office
      10.1.5.200|servers
      10.1.5.200|db
      10.1.9.9|office
      10.9.9.9|
  - name: The longest prefix wins
    run: cd /home/learner/lab/more-data-types/net-subnets && test -s longest.txt && cat longest.txt
    expect: |
      10.1.5.10|servers
      10.1.5.200|db
      10.1.9.9|office
      10.9.9.9|
  - name: The public address was refused
    run: cd /home/learner/lab/more-data-types/net-subnets && test -s guarded.txt && cat guarded.txt
    expect: "1"
  - name: Three devices, two vendors
    run: cd /home/learner/lab/more-data-types/net-subnets && test -s vendors.txt && cat vendors.txt
    expect: |
      00:1a:2b:00:00:00|1
      08:00:2b:00:00:00|2
solution: |
  cd ~/lab/more-data-types/net-subnets
  psql -tAc "SELECT h.a, n.name FROM (VALUES ('10.1.5.200'::inet),('10.1.5.10'),('10.1.9.9'),('10.9.9.9')) h(a) LEFT JOIN nets n ON h.a << n.net ORDER BY h.a, masklen(n.net)" > every.txt
  psql -tAc "SELECT h.a, (SELECT name FROM nets WHERE h.a << net ORDER BY masklen(net) DESC LIMIT 1) FROM (VALUES ('10.1.5.200'::inet),('10.1.5.10'),('10.1.9.9'),('10.9.9.9')) h(a) ORDER BY h.a" > longest.txt
  psql -q -c "CREATE TABLE devices (id int, addr inet CHECK (addr << '10.0.0.0/8' OR addr << '172.16.0.0/12' OR addr << '192.168.0.0/16'), mac macaddr)"
  psql -c "INSERT INTO devices VALUES (2, '8.8.8.8', '08:00:2b:0a:0b:0c')" 2>&1 | grep -c 'violates check constraint' > guarded.txt
  psql -q -c "INSERT INTO devices VALUES (1, '10.1.5.10', '08:00:2b:01:02:03'),(3, '192.168.1.7', '00:1a:2b:3c:4d:5e'),(4, '172.16.0.9', '08:00:2b:ff:00:01')"
  psql -tAc "SELECT trunc(mac), count(*) FROM devices GROUP BY trunc(mac) ORDER BY trunc(mac)" > vendors.txt
  cat every.txt longest.txt guarded.txt vendors.txt
```

```task
id: network-the-index-for-the-reverse-question
title: The index for the reverse question
goal: |
  The button below empties the working folder, drops the table if it is there, and creates `routes (net cidr, via text)` holding the 65536 networks from `10.0.0.0/24` to `10.255.255.0/24`, with a B-tree index on `net`.

  Write four files:

  - `before.txt`: one line, the count of lines mentioning a sequential scan in the plan for selecting every route whose network contains `10.1.5.200`.
  - `class.txt`: create a GiST index named `routes_net_gist` on `net` that answers that query. One line, the name of the operator class the index was built with.
  - `after.txt`: one line, the count of lines mentioning `routes_net_gist` in the plan for the same query.
  - `via.txt`: one line, pipe separated, the network and gateway that query returns.
folder: /home/learner/lab/more-data-types/net-index
setup: |
  mkdir -p /home/learner/lab/more-data-types/net-index
  rm -f /home/learner/lab/more-data-types/net-index/*.txt
  psql -q -c "DROP TABLE IF EXISTS routes CASCADE" \
    -c "CREATE TABLE routes (net cidr, via text)" \
    -c "INSERT INTO routes SELECT ('10.' || (g / 256) || '.' || (g % 256) || '.0/24')::cidr, 'gw' || (g % 4) FROM generate_series(0,65535) g" \
    -c "CREATE INDEX routes_net_btree ON routes (net)" \
    -c "VACUUM ANALYZE routes"
hints:
  - 'The operator for a network that contains an address is >>.'
  - 'The GiST class that knows the network operators is not the default, so it has to be written after the column.'
  - 'pg_index.indclass holds the operator class of each indexed column, and pg_opclass has its name.'
checks:
  - name: The B-tree cannot answer it
    run: cd /home/learner/lab/more-data-types/net-index && test -s before.txt && cat before.txt
    expect: "1"
  - name: The index uses the class that knows the network operators
    run: cd /home/learner/lab/more-data-types/net-index && test -s class.txt && cat class.txt
    expect: "inet_ops"
  - name: The plan uses the new index
    run: cd /home/learner/lab/more-data-types/net-index && test -s after.txt && cat after.txt
    expect: "1"
  - name: One route contains the address
    run: cd /home/learner/lab/more-data-types/net-index && test -s via.txt && cat via.txt
    expect: "10.1.5.0/24|gw1"
solution: |
  cd ~/lab/more-data-types/net-index
  psql -c "EXPLAIN (COSTS OFF) SELECT * FROM routes WHERE net >> '10.1.5.200'::inet" | grep -c 'Seq Scan' > before.txt
  psql -q -c "CREATE INDEX routes_net_gist ON routes USING gist (net inet_ops)" -c "VACUUM ANALYZE routes"
  psql -tAc "SELECT opcname FROM pg_index i JOIN pg_opclass c ON c.oid = i.indclass[0] WHERE indexrelid = 'routes_net_gist'::regclass" > class.txt
  psql -c "EXPLAIN (COSTS OFF) SELECT * FROM routes WHERE net >> '10.1.5.200'::inet" | grep -c routes_net_gist > after.txt
  psql -tAc "SELECT * FROM routes WHERE net >> '10.1.5.200'::inet" > via.txt
  cat before.txt class.txt after.txt via.txt
```
