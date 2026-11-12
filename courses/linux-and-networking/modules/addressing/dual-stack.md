---
id: dual-stack
title: "Dual stack"
summary: "Most networks run IPv4 and IPv6 at once. Run a server that takes both on one socket, see how a client sorts a name's addresses and why IPv6 usually comes first, change the order in /etc/gai.conf without breaking the rest of it, and watch curl's happy eyeballs save a connection when IPv6 is broken while other programs wait."
minutes: 45
objectives:
  - Run a server on IPv4, on IPv6 or on both, and tell which from `ss`
  - Recognise an IPv4 client on an IPv6 socket by its `::ffff:` address
  - List a name's addresses in the order a program tries them, with `getent ahosts`
  - Say which rules put IPv6 first, and when an IPv6 address drops to the end
  - Change the order in `/etc/gai.conf`, writing the whole table
  - Say what happy eyeballs does, and what a client without it does when IPv6 is broken
sources:
  - title: "RFC 6724: Default Address Selection for Internet Protocol Version 6"
    url: https://www.rfc-editor.org/rfc/rfc6724
  - title: "RFC 8305: Happy Eyeballs Version 2"
    url: https://www.rfc-editor.org/rfc/rfc8305
  - title: "RFC 4291, section 2.5.5.2: IPv4-Mapped IPv6 Address"
    url: https://www.rfc-editor.org/rfc/rfc4291#section-2.5.5.2
  - title: "gai.conf(5)"
    url: https://man7.org/linux/man-pages/man5/gai.conf.5.html
  - title: "getaddrinfo(3)"
    url: https://man7.org/linux/man-pages/man3/getaddrinfo.3.html
  - title: "ipv6(7): IPV6_V6ONLY"
    url: https://man7.org/linux/man-pages/man7/ipv6.7.html
  - title: "getent(1)"
    url: https://man7.org/linux/man-pages/man1/getent.1.html
  - title: "ip-netns(8)"
    url: https://man7.org/linux/man-pages/man8/ip-netns.8.html
  - title: "Linux kernel: ip-sysctl, tcp_syn_retries"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "curl: --happy-eyeballs-timeout-ms"
    url: https://curl.se/docs/manpage.html#--happy-eyeballs-timeout-ms
  - title: "LPI 109.1: Fundamentals of internet protocols"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.1_Fundamentals_of_internet_protocols
resources:
  - title: "Python: socket.create_server and has_dualstack_ipv6"
    url: https://docs.python.org/3/library/socket.html#socket.create_server
    kind: reference
    note: "How a Python server listens on IPv4 and IPv6 with one socket, as http.server does."
---

# Dual stack

Most networks now run IPv4 and IPv6 side by side, a **dual stack**: hosts have addresses of both kinds, and names have both, an A record and an AAAA record. A server has to listen on both, and a client has to choose, for every connection. This lesson runs a server and a client in network namespaces, both dual-stack, with names from a hosts file of the lesson's own.

## A client and a server

Make the folder, a page to serve, and the two hosts on one cable. Each gets three addresses: a private IPv4 one, a global IPv6 one from the documentation prefix, and a unique local one, from the `fd12:3456:789a::/48` of *IPv6 addresses*:

```console runnable
$ mkdir -p ~/lab/addressing/dual/site; cd ~/lab/addressing/dual

$ echo 'hello over both' > site/index.html

$ sudo ip netns add client; sudo ip netns add server

$ sudo ip -n client link add eth0 address 02:00:00:00:00:01 type veth peer eth0 netns server address 02:00:00:00:00:02

$ for n in client server; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done

$ sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0

$ sudo ip -n client addr add 2001:db8::1/64 dev eth0; sudo ip -n server addr add 2001:db8::2/64 dev eth0

$ sudo ip -n client addr add fd12:3456:789a:1::1/64 dev eth0; sudo ip -n server addr add fd12:3456:789a:1::2/64 dev eth0

$ while sudo ip -n client -6 addr show tentative | grep -q . || sudo ip -n server -6 addr show tentative | grep -q .; do sleep 0.1; done
```

## Listening on both

A server chooses the address it listens on, and the address chooses the family. Start one on `0.0.0.0`, every IPv4 address, and wait until it listens:

```console runnable
$ sudo ip netns exec server setsid -f python3 -m http.server 80 --bind 0.0.0.0 --directory site < /dev/null > web.log 2>&1

$ until sudo ip netns exec server ss -Htln | grep -q :80; do sleep 0.1; done

$ sudo ip netns exec server ss -tln
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    5                                          0.0.0.0:80                                      0.0.0.0:*
```

**`0.0.0.0:80`**. Try it over both families. An IPv6 address in a URL goes in square brackets, since its colons would otherwise be read as the start of a port, and the URL goes in quotes, since the shell treats brackets as a pattern:

```console runnable
$ sudo ip netns exec client curl -s http://10.0.0.2/
hello over both

$ sudo ip netns exec client curl -sS 'http://[2001:db8::2]/'
curl: (7) Failed to connect to 2001:db8::2 port 80 after 0 ms: Could not connect to server
```

IPv4 gets the page. IPv6 gets **`Could not connect to server`**: nothing listens on IPv6, and the server's kernel refused the connection. Stop the server, wait for the port to be free, and start it on **`::`**, every IPv6 address:

```console runnable
$ sudo ip netns pids server | xargs -r sudo kill; while sudo ip netns exec server ss -Htln | grep -q :80; do sleep 0.1; done

$ sudo ip netns exec server setsid -f python3 -m http.server 80 --bind :: --directory site < /dev/null > web.log 2>&1

$ until sudo ip netns exec server ss -Htln | grep -q :80; do sleep 0.1; done

$ sudo ip netns exec server ss -tln
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    5                                                *:80                                            *:*

$ sudo ip netns exec client curl -s http://10.0.0.2/; sudo ip netns exec client curl -s 'http://[2001:db8::2]/'
hello over both
hello over both

$ cat web.log
::ffff:10.0.0.1 - - [30/Oct/2026 16:38:50] "GET / HTTP/1.1" 200 -
2001:db8::1 - - [30/Oct/2026 16:38:50] "GET / HTTP/1.1" 200 -
```

**`*:80`**: one IPv6 socket that takes IPv4 connections as well. Both requests got the page. The log says who asked: `2001:db8::1` for the IPv6 one, and **`::ffff:10.0.0.1`** for the IPv4 one. That is an **IPv4-mapped address**, `::ffff:0:0/96` with the IPv4 address in its last 32 bits: the kernel hands an IPv4 connection to an IPv6 socket under that name. The client was IPv4 all the way, and the packets on the cable were IPv4.

Whether an IPv6 socket takes IPv4 too is the socket option **`IPV6_V6ONLY`**. A program that does not set it gets the default from the sysctl **`net.ipv6.bindv6only`**, 0, so both. `http.server` sets the option off itself. A socket with it on shows differently in `ss`; `socat` can make one, on port 81:

```console runnable
$ sudo ip netns exec server sysctl net.ipv6.bindv6only
net.ipv6.bindv6only = 0

$ sudo ip netns exec server setsid -f socat TCP6-LISTEN:81,ipv6only=1,fork SYSTEM:'echo only six' < /dev/null > /dev/null 2>&1

$ until sudo ip netns exec server ss -Htln | grep -q :81; do sleep 0.1; done

$ sudo ip netns exec server ss -tln
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    5                                             [::]:81                                         [::]:*
LISTEN               0                    5                                                *:80                                            *:*
```

**`[::]:81`**. curl's `telnet://` opens a plain TCP connection and prints what comes back:

```console runnable
$ sudo ip netns exec client curl -s 'telnet://[2001:db8::2]:81' < /dev/null
only six

$ sudo ip netns exec client curl -sS telnet://10.0.0.2:81 < /dev/null
curl: (7) Failed to connect to 10.0.0.2 port 81 after 0 ms: Could not connect to server
```

IPv6 gets the answer, and IPv4 is refused.

| `ss` shows | The socket | It takes |
|---|---|---|
| `0.0.0.0:80` | IPv4, every address | IPv4 |
| `[::]:81` | IPv6, every address, `IPV6_V6ONLY` on | IPv6 |
| `*:80` | IPv6, every address, `IPV6_V6ONLY` off | IPv6, and IPv4 as `::ffff:` addresses |

A server can also listen on `0.0.0.0` and on `[::]` with two sockets, and many do: then `ss` shows both lines.

## The order a client tries

A client looks a name up with **`getaddrinfo`**, the C library's call, which returns every address the name has, sorted in the order to try them. Most programs try them in that order. Give the client names to look up: a hosts file in the folder, with both families for `www.lab.test`, and a unique local address for `ula.lab.test`:

```sh runnable
cat > hosts <<'EOF'
127.0.0.1 localhost
::1 localhost
10.0.0.2 www.lab.test
2001:db8::2 www.lab.test
10.0.0.2 ula.lab.test
fd12:3456:789a:1::2 ula.lab.test
EOF
```

`ip netns exec` runs each command in a mount namespace of its own, so a file mounted over `/etc/hosts` inside it is seen by that command alone, and goes when it ends. This script mounts the folder's `hosts`, and its `gai.conf` if there is one, then runs the command it is given:

```sh runnable
cat > in-client <<'EOF'
#!/bin/sh
# in-client COMMAND...: runs COMMAND with ./hosts, and ./gai.conf if there is one, mounted over the files in /etc
mount --bind hosts /etc/hosts
if [ -f gai.conf ]; then mount --bind gai.conf /etc/gai.conf; fi
exec "$@"
EOF
chmod +x in-client
```

`ip netns exec` also mounts any file in `/etc/netns/NAME/` over its namesake in `/etc` by itself, which is how a namespace keeps its own files for good. **`getent ahosts`** prints what `getaddrinfo` returns, in its order:

```console runnable
$ sudo ip netns exec client ./in-client getent ahosts www.lab.test
2001:db8::2     STREAM www.lab.test
2001:db8::2     DGRAM
2001:db8::2     RAW
10.0.0.2        STREAM
10.0.0.2        DGRAM
10.0.0.2        RAW
```

Each address three times, once for each kind of socket: `STREAM` for TCP, `DGRAM` for UDP and `RAW`. **IPv6 first**. **`ahostsv4`** and **`ahostsv6`** ask for one family:

```console runnable
$ sudo ip netns exec client ./in-client getent ahostsv4 www.lab.test
10.0.0.2        STREAM www.lab.test
10.0.0.2        DGRAM
10.0.0.2        RAW
```

The order comes from RFC 6724's rules for sorting destinations, applied in turn until one decides:

1. **Avoid unusable destinations**: an address the host has no route to goes last.
2. **Prefer matching scope**: a destination whose scope, link-local or global, matches the source address the host would use.
3. Avoid destinations whose source address is deprecated, and 4, prefer home addresses, for mobile IPv6.
5. **Prefer matching label**: a source and a destination of the same kind, IPv4 with IPv4, IPv6 with IPv6.
6. **Prefer higher precedence**, from a table of prefixes.
7. to 10. Prefer native transport, a smaller scope, and the longest prefix shared with the source; otherwise keep the order.

Here the host has a source of each family, so 1, 2 and 5 do not decide, and precedence does. The C library's default table is in the comments of **`/etc/gai.conf`**:

```console runnable
$ grep '^#precedence' /etc/gai.conf
#precedence  ::1/128       50
#precedence  ::/0          40
#precedence  2002::/16     30
#precedence ::/96          20
#precedence ::ffff:0:0/96  10
#precedence ::ffff:0:0/96  100
```

The last line is not part of the table: it is the change the comments suggest for sites that prefer IPv4, below. `::/0`, any IPv6 address, has **40**; **`::ffff:0:0/96`**, which stands for every IPv4 address, has **10**. IPv6 wins. `::1/128` has 50, so `localhost` gives `::1` first. curl lists what it got, and tries IPv6:

```console runnable
$ sudo ip netns exec client ./in-client curl -sv http://www.lab.test/ 2>&1 | grep -E '^\* |^< HTTP'
* Host www.lab.test:80 was resolved.
* IPv6: 2001:db8::2
* IPv4: 10.0.0.2
*   Trying [2001:db8::2]:80...
* Established connection to www.lab.test (2001:db8::2 port 80) from 2001:db8::1 port 33012
* using HTTP/1.x
* Request completely sent off
* HTTP 1.0, assume close after body
< HTTP/1.0 200 OK
* shutting down connection #0
```

`IPv6: 2001:db8::2`, `IPv4: 10.0.0.2`, and **`Trying [2001:db8::2]:80...`**, which connects: `from 2001:db8::1`. curl picks its own order, as the next two sections show. `-4` and `-6` make curl use one family. `-w '%{remote_ip}\n'` prints the address it connected to:

```console runnable
$ sudo ip netns exec client ./in-client curl -s -4 -w '%{remote_ip}\n' http://www.lab.test/
hello over both
10.0.0.2

$ sudo ip netns exec client ./in-client curl -s -6 -w '%{remote_ip}\n' http://www.lab.test/
hello over both
2001:db8::2
```

## An address that cannot be used

Rule 1 comes before precedence. Take away the client's route to `2001:db8::/64`, so that it has no way to reach `2001:db8::2`:

```console runnable
$ sudo ip -n client -6 route del 2001:db8::/64 dev eth0

$ sudo ip -n client -6 route get 2001:db8::2
RTNETLINK answers: Network is unreachable

$ sudo ip netns exec client ./in-client getent ahosts www.lab.test
10.0.0.2        STREAM www.lab.test
10.0.0.2        DGRAM
10.0.0.2        RAW
2001:db8::2     STREAM
2001:db8::2     DGRAM
2001:db8::2     RAW
```

`Network is unreachable`, and **IPv4 first** now. To sort, `getaddrinfo` asks the kernel which source address it would use for each destination, and the kernel had none for `2001:db8::2`. A host with no IPv6 beyond link-local, which is common, puts IPv4 first the same way. curl does not go by this order:

```console runnable
$ sudo ip netns exec client ./in-client curl -sv http://www.lab.test/ 2>&1 | grep -E '^\* (IPv|  Trying|Immediate|Established)'
* IPv6: 2001:db8::2
* IPv4: 10.0.0.2
*   Trying [2001:db8::2]:80...
* Immediate connect fail for 2001:db8::2: Network is unreachable
*   Trying 10.0.0.2:80...
* Established connection to www.lab.test (10.0.0.2 port 80) from 10.0.0.1 port 58108
```

It tries IPv6 first all the same. The attempt fails at once, **`Immediate connect fail for 2001:db8::2: Network is unreachable`**, so it goes on to IPv4 with no time lost. Put the route back:

```console runnable
$ sudo ip -n client -6 route add 2001:db8::/64 dev eth0

$ sudo ip netns exec client ./in-client getent ahosts www.lab.test
2001:db8::2     STREAM www.lab.test
2001:db8::2     DGRAM
2001:db8::2     RAW
10.0.0.2        STREAM
10.0.0.2        DGRAM
10.0.0.2        RAW
```

## Changing the order

To prefer IPv4 on purpose, give `::ffff:0:0/96` a precedence above the rest in `/etc/gai.conf`. Its comments say how: take the default table, and change the last line to 100. The script mounts the folder's `gai.conf` over the real one:

```sh runnable
cat > gai.conf <<'EOF'
precedence ::1/128       50
precedence ::/0          40
precedence 2002::/16     30
precedence ::/96         20
precedence ::ffff:0:0/96 100
EOF
```

```console runnable
$ sudo ip netns exec client ./in-client getent ahosts www.lab.test
10.0.0.2        STREAM www.lab.test
10.0.0.2        DGRAM
10.0.0.2        RAW
2001:db8::2     STREAM
2001:db8::2     DGRAM
2001:db8::2     RAW
```

**IPv4 first**. Programs that try addresses in `getaddrinfo`'s order follow it, and most do. `wget` is one. The `< /dev/null` is for wget: run under sudo from a terminal, it takes itself to be in the background, and writes what it says to a file named `wget-log` instead of the screen:

```console runnable
$ sudo ip netns exec client ./in-client wget -O /dev/null http://www.lab.test/ < /dev/null 2>&1 | grep Connecting
Connecting to www.lab.test (www.lab.test)|10.0.0.2|:80... connected.

$ sudo ip netns exec client ./in-client curl -s -o /dev/null -w '%{remote_ip}\n' http://www.lab.test/
2001:db8::2
```

wget connected to `10.0.0.2`, and curl to **`2001:db8::2`**. curl always starts with IPv6, whatever the order: `curl --help all` describes `--happy-eyeballs-timeout-ms` as `Time for IPv6 before IPv4`. To make curl use IPv4, give it `-4`. A program reads `/etc/gai.conf` the first time it looks up a name, and, unless the file has the line `reload yes`, keeps what it read: a program that is already running sees a change when it starts again.

**`getent hosts`**, which looks like the quicker check, does not use this order:

```console runnable
$ sudo ip netns exec client ./in-client getent hosts www.lab.test
2001:db8::2     www.lab.test
```

Still `2001:db8::2`. `getent hosts` asks for the name's IPv6 addresses, and for its IPv4 ones only if it has none, so it says nothing about the order a program tries. `ahosts` does.

The default table has an old flaw. Look up the name with a unique local address, with no `gai.conf`:

```console runnable
$ rm gai.conf

$ sudo ip netns exec client ./in-client getent ahosts ula.lab.test
fd12:3456:789a:1::2 STREAM ula.lab.test
fd12:3456:789a:1::2 DGRAM
fd12:3456:789a:1::2 RAW
10.0.0.2        STREAM
10.0.0.2        DGRAM
10.0.0.2        RAW
```

**`fd12:3456:789a:1::2` first.** The table comes from RFC 3484, which had no line for unique local addresses, so they count as `::/0` and beat IPv4. But a unique local address is private, and an IPv4 address often reaches further, through NAT. RFC 6724 replaced the table, and gave `fc00::/7` a precedence of 3, below IPv4's 35. Try adding just that line:

```console runnable
$ echo 'precedence fc00::/7 3' > gai.conf

$ sudo ip netns exec client ./in-client getent ahosts ula.lab.test
10.0.0.2        STREAM ula.lab.test
10.0.0.2        DGRAM
10.0.0.2        RAW
fd12:3456:789a:1::2 STREAM
fd12:3456:789a:1::2 DGRAM
fd12:3456:789a:1::2 RAW

$ sudo ip netns exec client ./in-client getent ahosts www.lab.test
10.0.0.2        STREAM www.lab.test
10.0.0.2        DGRAM
10.0.0.2        RAW
2001:db8::2     STREAM
2001:db8::2     DGRAM
2001:db8::2     RAW

$ sudo ip netns exec client ./in-client getent ahosts localhost
127.0.0.1       STREAM localhost
127.0.0.1       DGRAM
127.0.0.1       RAW
::1             STREAM
::1             DGRAM
::1             RAW
```

The unique local address went below IPv4, and so did everything else: `www.lab.test` and even `localhost` give IPv4 first. **A `precedence` line in `gai.conf` replaces the whole default table**, not one line of it, and the table had one line. `label` lines replace the label table the same way. Write the whole table you want, here RFC 6724's:

```sh runnable
cat > gai.conf <<'EOF'
precedence ::1/128       50
precedence ::/0          40
precedence ::ffff:0:0/96 35
precedence 2002::/16     30
precedence 2001::/32     5
precedence fc00::/7      3
precedence ::/96         1
precedence fec0::/10     1
precedence 3ffe::/16     1
EOF
```

```console runnable
$ for name in ula.lab.test www.lab.test localhost; do sudo ip netns exec client ./in-client getent ahosts $name | awk '$2 == "STREAM" {print $1}' | paste -sd ' '; done
10.0.0.2 fd12:3456:789a:1::2
2001:db8::2 10.0.0.2
::1 127.0.0.1

$ rm gai.conf
```

One line per name, its `STREAM` addresses in order: IPv4 before the unique local address, the global IPv6 address before IPv4, and `::1` first. `2001::/32` at 5 is Teredo, a tunnel through IPv4, and `2002::/16` at 30 is 6to4, another. `2001:db8::2` is not in `2001::/32`: that prefix holds the addresses that begin `2001:0000:`.

## When IPv6 is broken

The worst case for a dual-stack client is an IPv6 address that sorts first and never answers: the server lost its IPv6 address, or a router drops IPv6. Take the server's away:

```console runnable
$ sudo ip -n server addr del 2001:db8::2/64 dev eth0
```

The client still has a route to `2001:db8::/64`, so `2001:db8::2` still sorts first, and a connection to it gets no answer. Time curl. `time` is bash's, and prints how long the command took:

```console runnable
$ time sudo ip netns exec client ./in-client curl -sv http://www.lab.test/ 2>&1 | grep -E '^\*   Trying|^\* Established'
*   Trying [2001:db8::2]:80...
*   Trying 10.0.0.2:80...
* Established connection to www.lab.test (10.0.0.2 port 80) from 10.0.0.1 port 58134

real	0m0.222s
user	0m0.004s
sys	0m0.006s
```

`Trying [2001:db8::2]:80...`, then **`Trying 10.0.0.2:80...`**, and connected over IPv4, in about 0.2 seconds. This is **happy eyeballs**, RFC 8305: start the first address, and if it has not connected after a short wait, start the next one of the other family alongside it; the first to connect wins. curl's wait is 200 milliseconds, and **`--happy-eyeballs-timeout-ms`** changes it:

```console runnable
$ time sudo ip netns exec client ./in-client curl -s -o /dev/null --happy-eyeballs-timeout-ms 2000 http://www.lab.test/

real	0m2.020s
user	0m0.002s
sys	0m0.005s
```

Two seconds. Browsers, curl, and most modern libraries do this. A program that tries one address at a time waits for the first to fail. `wget` is one. Empty the client's neighbour table first, so that it has to ask for `2001:db8::2`'s MAC address again, as a client that never reached it would:

```console runnable
$ sudo ip -n client neigh flush dev eth0

$ time sudo ip netns exec client ./in-client wget -O /dev/null http://www.lab.test/ < /dev/null 2>&1 | grep Connecting
Connecting to www.lab.test (www.lab.test)|2001:db8::2|:80... failed: No route to host.
Connecting to www.lab.test (www.lab.test)|10.0.0.2|:80... connected.

real	0m3.118s
user	0m0.003s
sys	0m0.003s
```

The IPv6 attempt failed after about three seconds, the three Neighbor Solicitations `ip ntable` allows, a second apart, before the kernel reports `No route to host`, and only then did `wget` try IPv4. Over the internet, where the IPv6 packets are dropped further away, the first attempt waits for TCP's own timeout instead, which can be minutes. Turning IPv6 off hides this. Fixing the address or the route ends it.

## Cleaning up

```console runnable
$ sudo ip netns pids server | xargs -r sudo kill; sudo ip -all netns delete
```

## Mistakes

- **A server on `0.0.0.0` alone.** IPv4 clients work and IPv6 clients are refused, and a client that tries IPv6 first loses a moment on every connection. Listen on `::`, or on both.
- **Reading `[::]:22` as both families.** It is IPv6 alone. `*:22` takes both.
- **Matching IPv4 addresses on a dual-stack socket as plain IPv4.** The program sees `::ffff:10.0.0.1`, so a rule in it for `10.0.0.0/24` must be written for the mapped form, `::ffff:10.0.0.0/120`, or the program must say it understands both.
- **One `precedence` line in `gai.conf`.** It replaces the whole table, and changes the order for every address. Write the whole table.
- **Expecting a running program to see a new `gai.conf`.** It read the file at its first lookup. Restart it.
- **Testing a `gai.conf` with curl.** curl starts with IPv6 whatever the order. `getent ahosts` shows the order, and wget follows it.
- **Checking the order with `getent hosts`.** It prints the IPv6 addresses whenever there are any. `getent ahosts` shows the order.
- **An IPv6 address in a URL without brackets, or brackets without quotes.** `http://[2001:db8::2]:8080/`, in quotes.
- **`sudo wget` in a terminal, and nothing on the screen.** wget took itself to be in the background and wrote to `wget-log`, owned by root, in the current folder. Give it `< /dev/null`.
- **Turning IPv6 off because connections are slow.** The slowness is an IPv6 address that sorts first and does not work. Fix its address or its route, and programs without happy eyeballs stop waiting.

## Check yourself

```quiz
id: dq-star
question: "`ss -tln` shows `*:443`. Who can connect?"
options:
  - text: "IPv4 and IPv6 clients: it is an IPv6 socket that takes IPv4 as well"
    correct: true
  - "IPv6 clients only"
  - "IPv4 clients only"
  - "Only clients on the same host"
explain: "`*` is an IPv6 socket on every address with IPV6_V6ONLY off. An IPv6-only one shows as `[::]`, an IPv4 one as `0.0.0.0`."
```

```quiz
id: dq-mapped
question: "A dual-stack server logs a request from `::ffff:192.0.2.7`. What was the client?"
options:
  - text: "An IPv4 client at 192.0.2.7"
    correct: true
  - "An IPv6 client with a privacy address"
  - "A client behind an IPv6-to-IPv4 tunnel"
  - "A client on the server's own host"
explain: "`::ffff:0:0/96` holds IPv4 addresses in IPv6 form. The kernel names an IPv4 connection that way when it hands it to an IPv6 socket."
```

```quiz
id: dq-first
question: "A name has `2001:db8::2` and `10.0.0.2`, and the host has addresses and routes for both families. Which does `getaddrinfo` put first, and why?"
options:
  - text: "The IPv6 one: `::/0` has precedence 40, IPv4's `::ffff:0:0/96` 10"
    correct: true
  - "The IPv4 one: IPv4 is always tried first"
  - "The IPv6 one: it is longer"
  - "Whichever comes first in the hosts file"
explain: "With a usable source of each family, the earlier rules tie, and the precedence table decides."
```

```quiz
id: dq-unusable
question: "A host has an IPv6 link-local address and no other IPv6. A name has an IPv6 and an IPv4 address. Which does `getaddrinfo` put first?"
options:
  - text: "The IPv4 one: the host has no route to the IPv6 one, and an unusable destination goes last"
    correct: true
  - "The IPv6 one: IPv6 has the higher precedence"
  - "The IPv6 one, reached through the link-local address"
  - "Neither: the lookup fails"
explain: "Rule 1, avoid unusable destinations, comes before precedence."
```

```quiz
id: dq-oneline
question: "`/etc/gai.conf` holds one line, `precedence fc00::/7 3`, and nothing else. What does it do?"
options:
  - text: "It replaces the whole default precedence table, so the order changes for every address"
    correct: true
  - "It changes the precedence of unique local addresses, and leaves the rest of the table as it was"
  - "Nothing until the line is uncommented"
  - "It turns unique local addresses off"
explain: "A precedence line in the file replaces the built-in table. Write the whole table you want."
```

```quiz
id: dq-curl
question: "`/etc/gai.conf` prefers IPv4, and `getent ahosts` lists a name's IPv4 address first. Over which family does `curl`, with no `-4` or `-6`, connect to it?"
options:
  - text: "IPv6, while it works: curl starts with IPv6 whatever the order"
    correct: true
  - "IPv4, as `getaddrinfo` returned it first"
  - "Both at once, keeping whichever answers first"
  - "Neither, until the file has `reload yes`"
explain: "curl gives IPv6 a head start of 200 ms, `--happy-eyeballs-timeout-ms`, and uses IPv4 when IPv6 fails or is slow. wget and Python follow the order."
```

```quiz
id: dq-happy
question: "With IPv6 broken, curl connects over IPv4 in 0.2 seconds and wget in 3. Why the difference?"
options:
  - text: "curl starts IPv4 alongside IPv6 if IPv6 has not connected after 200 ms; wget waits for IPv6 to fail"
    correct: true
  - "wget does not support IPv4"
  - "curl reads a different gai.conf"
  - "wget looks the name up three times"
explain: "That is happy eyeballs, RFC 8305. A client without it tries one address at a time."
```

```command
id: dq-ahosts6-cmd
question: "Print only the IPv6 addresses of `www.lab.test`, in the order `getaddrinfo` returns them, with `getent`."
accept:
  - "getent ahostsv6 www.lab.test"
pattern: '^(sudo )?getent ahostsv6 www\.lab\.test$'
explain: "`ahostsv6` asks getaddrinfo for IPv6 alone; `ahostsv4` for IPv4, and `ahosts` for both, sorted."
```

## Practice

```task
id: ds-both
title: A server for both families
goal: |
  In the namespace `server`, a web server on port 8080 serves `~/lab/addressing/dual/site`, but on IPv4 alone, so `client` reaches it at `10.0.0.2` and not at `2001:db8::2`. Stop it, and start it again with `python3 -m http.server`, serving the same folder on port 8080, so that `client` reaches it over both.
setup: |
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  mkdir -p /home/learner/lab/addressing/dual/site; echo 'the dual site' > /home/learner/lab/addressing/dual/site/index.html
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 type veth peer eth0 netns server
  for n in client server; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0
  sudo ip -n client addr add 2001:db8::1/64 dev eth0 nodad; sudo ip -n server addr add 2001:db8::2/64 dev eth0 nodad
  sudo ip netns exec server setsid -f python3 -m http.server 8080 --bind 0.0.0.0 --directory /home/learner/lab/addressing/dual/site < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do sudo ip netns exec server ss -Htln | grep -q :8080 && break; sleep 0.1; done
hints:
  - '`sudo ip netns pids server | xargs -r sudo kill` stops it. Wait until `ss -Htln` in `server` no longer shows port 8080 before you start the new one.'
  - '`--bind ::` listens on every IPv6 address, and http.server takes IPv4 on the same socket.'
  - '`sudo ip netns exec server setsid -f python3 -m http.server 8080 --bind :: --directory ~/lab/addressing/dual/site < /dev/null > /dev/null 2>&1`.'
checks:
  - name: client gets the page over IPv4
    run: |
      for i in $(seq 50); do sudo ip netns exec server ss -Htln | grep -q :8080 && break; sleep 0.1; done
      sudo ip netns exec client curl -s -m 5 http://10.0.0.2:8080/ || echo "no answer on 10.0.0.2:8080"
    expect: the dual site
  - name: client gets the page over IPv6
    run: |
      sudo ip netns exec client curl -s -m 5 'http://[2001:db8::2]:8080/' || echo "no answer on [2001:db8::2]:8080"
    expect: the dual site
solution: |
  sudo ip netns pids server | xargs -r sudo kill; while sudo ip netns exec server ss -Htln | grep -q :8080; do sleep 0.1; done; sudo ip netns exec server setsid -f python3 -m http.server 8080 --bind :: --directory ~/lab/addressing/dual/site < /dev/null > /dev/null 2>&1
```

```task
id: ds-ula
title: Unique local addresses after IPv4
goal: |
  In the namespace `client`, with the hosts file in `~/lab/addressing/dual`, `ula.lab.test` gives its unique local address before its IPv4 one, which RFC 6724 says it should not. Write `~/lab/addressing/dual/gai.conf` so that, mounted over `/etc/gai.conf` in `client`, `getent ahosts` gives:

  - `10.0.0.2` first for `ula.lab.test`
  - `2001:db8::2` first for `www.lab.test`
  - `::1` first for `localhost`

  The checks mount it as `in-client` does: `cd ~/lab/addressing/dual; sudo ip netns exec client ./in-client getent ahosts ula.lab.test`.
setup: |
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  d=/home/learner/lab/addressing/dual; mkdir -p $d; rm -f $d/gai.conf
  printf '%s\n' '127.0.0.1 localhost' '::1 localhost' '10.0.0.2 www.lab.test' '2001:db8::2 www.lab.test' '10.0.0.2 ula.lab.test' 'fd12:3456:789a:1::2 ula.lab.test' > $d/hosts
  printf '%s\n' '#!/bin/sh' '# in-client COMMAND...: runs COMMAND with ./hosts, and ./gai.conf if there is one, mounted over the files in /etc' 'mount --bind hosts /etc/hosts' 'if [ -f gai.conf ]; then mount --bind gai.conf /etc/gai.conf; fi' 'exec "$@"' > $d/in-client; chmod +x $d/in-client
  sudo ip netns add client; sudo ip -n client link add eth0 type dummy
  sudo ip -n client link set lo up; sudo ip -n client link set eth0 up
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n client addr add 2001:db8::1/64 dev eth0 nodad; sudo ip -n client addr add fd12:3456:789a:1::1/64 dev eth0 nodad
hints:
  - 'RFC 6724 gives `fc00::/7` a precedence of 3 and IPv4, `::ffff:0:0/96`, 35, so a unique local address goes after IPv4 and a global one, under `::/0` at 40, before it.'
  - 'A single `precedence` line replaces the whole default table. Write all of RFC 6724''s: `::1/128` 50, `::/0` 40, `::ffff:0:0/96` 35, `2002::/16` 30, `2001::/32` 5, `fc00::/7` 3, `::/96` 1, `fec0::/10` 1, `3ffe::/16` 1.'
  - 'One way: `printf ''precedence %s\n'' ''::1/128 50'' ''::/0 40'' ''::ffff:0:0/96 35'' ''2002::/16 30'' ''2001::/32 5'' ''fc00::/7 3'' ''::/96 1'' ''fec0::/10 1'' ''3ffe::/16 1'' > gai.conf`.'
checks:
  - name: there is a gai.conf
    run: |
      [ -f /home/learner/lab/addressing/dual/gai.conf ] && echo "there is a gai.conf" || echo "no gai.conf in ~/lab/addressing/dual"
    expect: there is a gai.conf
  - name: ula.lab.test gives 10.0.0.2 first
    run: |
      cd /home/learner/lab/addressing/dual; sudo ip netns exec client ./in-client getent ahosts ula.lab.test | awk '$2 == "STREAM" {print $1; exit}'
    expect: 10.0.0.2
  - name: www.lab.test gives 2001:db8::2 first
    run: |
      cd /home/learner/lab/addressing/dual; sudo ip netns exec client ./in-client getent ahosts www.lab.test | awk '$2 == "STREAM" {print $1; exit}'
    expect: 2001:db8::2
  - name: localhost gives ::1 first
    run: |
      cd /home/learner/lab/addressing/dual; sudo ip netns exec client ./in-client getent ahosts localhost | awk '$2 == "STREAM" {print $1; exit}'
    expect: ::1
solution: |
  cd ~/lab/addressing/dual; printf 'precedence %s\n' '::1/128 50' '::/0 40' '::ffff:0:0/96 35' '2002::/16 30' '2001::/32 5' 'fc00::/7 3' '::/96 1' 'fec0::/10 1' '3ffe::/16 1' > gai.conf
```

```task
id: ds-v6
title: Give the client IPv6
goal: |
  The namespace `client` has IPv4 alone, at `10.0.0.1/24`, so it reaches `www.lab.test` over IPv4, though the server, `10.0.0.2` and `2001:db8::2/64`, has both. Give `client`'s `eth0` an IPv6 address of its own in the server's network, `2001:db8::/64`, so that curl, run as `in-client` runs it, connects to `www.lab.test` on port 8080 over IPv6.
setup: |
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  d=/home/learner/lab/addressing/dual; mkdir -p $d/site; echo 'the dual site' > $d/site/index.html; rm -f $d/gai.conf
  printf '%s\n' '127.0.0.1 localhost' '::1 localhost' '10.0.0.2 www.lab.test' '2001:db8::2 www.lab.test' '10.0.0.2 ula.lab.test' 'fd12:3456:789a:1::2 ula.lab.test' > $d/hosts
  printf '%s\n' '#!/bin/sh' '# in-client COMMAND...: runs COMMAND with ./hosts, and ./gai.conf if there is one, mounted over the files in /etc' 'mount --bind hosts /etc/hosts' 'if [ -f gai.conf ]; then mount --bind gai.conf /etc/gai.conf; fi' 'exec "$@"' > $d/in-client; chmod +x $d/in-client
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 type veth peer eth0 netns server
  for n in client server; do sudo ip -n $n link set lo up; sudo ip -n $n link set eth0 up; done
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0; sudo ip -n server addr add 2001:db8::2/64 dev eth0 nodad
  sudo ip netns exec server setsid -f python3 -m http.server 8080 --bind :: --directory $d/site < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do sudo ip netns exec server ss -Htln | grep -q :8080 && break; sleep 0.1; done
hints:
  - 'Without an IPv6 address in `2001:db8::/64`, `client` has no route to `2001:db8::2`, so curl''s IPv6 attempt fails at once, and it uses IPv4.'
  - 'Any address in `2001:db8::/64` but the server''s will do. The server has `::2`, and a taken one fails duplicate address detection.'
  - '`sudo ip -n client addr add 2001:db8::1/64 dev eth0`. Wait a second for duplicate address detection before you try curl.'
checks:
  - name: client's eth0 has a working address in 2001:db8::/64
    run: |
      for i in $(seq 30); do sudo ip -n client -6 addr show dev eth0 tentative | grep -q . || break; sleep 0.1; done
      sudo ip -n client -6 -o addr show dev eth0 scope global | python3 -I -c '
      import ipaddress, sys
      lines = [l.split() for l in sys.stdin if l.strip()]
      failed = [l[3] for l in lines if "dadfailed" in l]
      ours = [l[3] for l in lines if ipaddress.ip_interface(l[3]).network == ipaddress.ip_network("2001:db8::/64")]
      if failed:
          print(failed[0], "failed duplicate address detection")
      elif not ours:
          print("no address in 2001:db8::/64 on eth0")
      else:
          print("an address in 2001:db8::/64")'
    expect: an address in 2001:db8::/64
  - name: curl to www.lab.test connects over IPv6
    run: |
      cd /home/learner/lab/addressing/dual; sudo ip netns exec client ./in-client curl -s -m 5 -o /dev/null -w '%{remote_ip}\n' http://www.lab.test:8080/
    expect: 2001:db8::2
solution: |
  sudo ip -n client addr add 2001:db8::1/64 dev eth0; while sudo ip -n client -6 addr show tentative | grep -q .; do sleep 0.1; done
```
