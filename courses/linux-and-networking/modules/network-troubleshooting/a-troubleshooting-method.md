---
id: a-troubleshooting-method
title: "A troubleshooting method"
summary: "Build a small office of three namespaces, a desk, a router and a named application server, and learn one order of checks from the link up to the application, with the command for each and what its answer proves. Then break the path five ways, a cable, the way back, a firewall, a service on the wrong address and a wrong name, and find each by working up the layers instead of believing the first error."
minutes: 50
objectives:
  - Check a path in order, link, address, neighbour, route, reachability, name, port and application, with one command for each
  - Say what each check proves when it passes, and what it leaves open
  - Tell from `nc -zv` whether a port is open, refused or never answered
  - Find a fault whose first error message points at another layer
  - Keep notes of each check and what it proved while you work
sources:
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "ip-route(8)"
    url: https://man7.org/linux/man-pages/man8/ip-route.8.html
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "nc(1), OpenBSD"
    url: https://man.openbsd.org/nc.1
  - title: "curl(1)"
    url: https://curl.se/docs/manpage.html
resources:
  - title: "RFC 1122: Requirements for Internet Hosts, Communication Layers"
    url: https://www.rfc-editor.org/rfc/rfc1122.html
    kind: reference
    note: "What a host must do at each layer, including which ICMP errors it sends and when it stays silent."
---

## Work up the layers

When something does not work over a network, the first error you see is a symptom, and often from the wrong layer: a program says it cannot find a name when the cable is out, or that a connection timed out when a firewall threw it away. What finds the fault is a fixed order of checks, each one quick, each with a clear answer, and each proving that everything under it works:

```figure troubleshooting-method
```

| Check | Command | When it passes, it proves |
|---|---|---|
| Link | `ip -br link` | the interface is up, and something is plugged in at the other end |
| Address | `ip -br addr` | it has an address, and a prefix that says which hosts share its link |
| Neighbour | `ping` the gateway, then `ip neigh` | frames cross the link: the gateway answered ARP and the ping |
| Route | `ip route get ADDRESS` | the host knows where to send packets for the address, and from which source |
| Reachability | `ping ADDRESS`, `tracepath ADDRESS` | packets get there and replies get back; if not, how far they go |
| Name | `getent hosts NAME` | the name gives the address you expect, looked up the way programs look it up |
| Port | `nc -zv ADDRESS PORT` | something listens on the port, and a connection opens |
| Application | `curl -v URL` | the program answers, and what it says |

Going up, the first check that fails is where to look: everything under it is proven, and everything over it can wait. On a long path, start in the middle instead, with `ping`: if it works, the fault is above it, and if not, below it or along the path. Either way, write each check down with what it proved, so that you never run one twice, and whoever gets the problem next starts where you stopped.

## A small office

Three namespaces: `desk`, a workstation at `10.140.1.2`; `gw`, the router between its network and the servers', at `10.140.1.1` and `10.140.2.1`; and `app`, a server at `10.140.2.2`. As in [[tcp-and-traffic]], each has IPv6 off and fixed MAC addresses, so that nothing but what you send crosses its links:

```console runnable
$ mkdir -p ~/lab/network-troubleshooting/method; cd ~/lab/network-troubleshooting/method

$ for n in desk gw app; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n desk link add eth0 address 02:00:00:00:40:02 type veth peer name eth0 address 02:00:00:00:40:01 netns gw

$ sudo ip -n gw link add eth1 address 02:00:00:00:41:01 type veth peer name eth0 address 02:00:00:00:41:02 netns app

$ sudo ip -n desk addr add 10.140.1.2/24 dev eth0; sudo ip -n gw addr add 10.140.1.1/24 dev eth0

$ sudo ip -n gw addr add 10.140.2.1/24 dev eth1; sudo ip -n app addr add 10.140.2.2/24 dev eth0

$ for l in desk:eth0 gw:eth0 gw:eth1 app:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done

$ sudo ip -n desk route add default via 10.140.1.1; sudo ip -n app route add default via 10.140.2.1

$ sudo ip netns exec gw sysctl -w net.ipv4.ip_forward=1
net.ipv4.ip_forward = 1
```

`${l%:*}` is `l` up to its last `:`, the namespace, and `${l#*:}` what follows its first, the interface. `app` serves a page with Python's web server, on port 8080, and `gw` answers DNS questions with the stand-in DNS server of [[how-networks-work]], which knows one name, `app.lab.test`:

```sh runnable
cat > dns.py <<'EOF'
# dns.py ADDRESS NAME=IP...: a stand-in for a DNS server. It answers A questions
# for the names it is given, says a name it knows has no other records, and that
# every other name does not exist.
import socket, struct, sys

names = dict(arg.split("=") for arg in sys.argv[2:])
types = {1: "A", 28: "AAAA"}
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind((sys.argv[1], 53))
while True:
    query, peer = s.recvfrom(512)
    labels, i = [], 12
    while query[i]:
        labels.append(query[i + 1:i + 1 + query[i]].decode())
        i += 1 + query[i]
    name = ".".join(labels)
    qtype = struct.unpack(">H", query[i + 1:i + 3])[0]
    print(peer[0], "asks for", types.get(qtype, qtype), name, flush=True)
    answer = b""
    if name in names and qtype == 1:
        answer = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(names[name])
    flags = 0x8580 if name in names else 0x8583
    header = query[:2] + struct.pack(">HHHHH", flags, 1, 1 if answer else 0, 0, 0)
    s.sendto(header + query[12:i + 5] + answer, peer)
EOF
```

```console runnable
$ mkdir -p www; echo 'hello from app' > www/index.html

$ sudo ip netns exec app python3 -m http.server 8080 --bind 10.140.2.2 --directory www > web.log 2>&1 &
[1] 286004

$ sudo ip netns exec gw python3 dns.py 10.140.1.1 app.lab.test=10.140.2.2 > dns.log 2>&1 &
[2] 286017
```

A namespace shares the node's `/etc`, so `desk` needs a `resolv.conf` and a `hosts` of its own. `ip netns exec` runs each command in a mount namespace of its own, and a `mount --bind` inside it lasts for that command alone, as in [[how-networks-work]]. A short script does that for every command run on `desk`:

```sh runnable
printf 'nameserver 10.140.1.1\noptions timeout:1 attempts:1\n' > resolv.conf
printf '127.0.0.1 localhost\n' > hosts
cat > desk.sh <<'EOF'
# desk.sh COMMAND...: runs COMMAND in the namespace desk, with this folder's
# resolv.conf and hosts mounted over the ones in /etc
cd "$(dirname "$0")" || exit 1
exec sudo ip netns exec desk sh -c 'mount --bind resolv.conf /etc/resolv.conf; mount --bind hosts /etc/hosts; exec "$@"' sh "$@"
EOF
```

**`options timeout:1 attempts:1`** makes the resolver wait one second for an answer, once, where its defaults are five seconds, twice: a DNS server that does not answer fails fast. In `desk.sh`, the inner `sh -c` gets `sh` as its `$0` and the command as its arguments, and **`exec "$@"`** runs that command in its place.

## When it works

Fetch the page, then run every check once on the path while it works, to see what passing looks like:

```console runnable
$ sh desk.sh curl -s http://app.lab.test:8080/
hello from app

$ sudo ip -n desk -br link show eth0
eth0@if11        UP             02:00:00:00:40:02 <BROADCAST,MULTICAST,UP,LOWER_UP>

$ sudo ip -n desk -br addr show eth0
eth0@if11        UP             10.140.1.2/24
```

**`-br`**, brief, prints one line for each interface, and **`show eth0`** keeps to `eth0`: the others are `lo` and the fallback tunnels of *Interfaces with ip*. `eth0@if11` is the veth whose other end is interface 11 of the other namespace, `gw`'s `eth0`. For `link`, the state and the flags: **`UP`** in the flags means the interface was set up, and **`LOWER_UP`** that it has a carrier, a working link to the other end. For `addr`, the addresses with their prefixes. Next the neighbour, the route, and the far end:

```console runnable
$ sudo ip netns exec desk ping -c 1 -W 1 10.140.1.1
PING 10.140.1.1 (10.140.1.1) 56(84) bytes of data.
64 bytes from 10.140.1.1: icmp_seq=1 ttl=64 time=0.088 ms

--- 10.140.1.1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.088/0.088/0.088/0.000 ms

$ sudo ip -n desk neigh
10.140.1.1 dev eth0 lladdr 02:00:00:00:40:01 REACHABLE

$ sudo ip -n desk route get 10.140.2.2
10.140.2.2 via 10.140.1.1 dev eth0 src 10.140.1.2 uid 0
    cache

$ sudo ip netns exec desk ping -c 2 -W 1 10.140.2.2
PING 10.140.2.2 (10.140.2.2) 56(84) bytes of data.
64 bytes from 10.140.2.2: icmp_seq=1 ttl=63 time=0.093 ms
64 bytes from 10.140.2.2: icmp_seq=2 ttl=63 time=0.115 ms

--- 10.140.2.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1008ms
rtt min/avg/max/mdev = 0.093/0.104/0.115/0.011 ms
```

**`-c`** sends that many pings, and **`-W 1`** waits at most a second for each reply. The neighbour table shows that the gateway's MAC address was learned, **`REACHABLE`**: frames go both ways on the link. **`ip route get`** asks the kernel which route it would use, as if it were sending: through `10.140.1.1`, out of `eth0`, from `10.140.1.2`. Then the name, the port, and the application:

```console runnable
$ sh desk.sh getent hosts app.lab.test
10.140.2.2      app.lab.test

$ sudo ip netns exec desk nc -zv -w 2 10.140.2.2 8080
Connection to 10.140.2.2 8080 port [tcp/http-alt] succeeded!

$ sh desk.sh curl -sS -o /dev/null -w '%{http_code} in %{time_total} s\n' http://app.lab.test:8080/
200 in 0.000874 s
```

**`getent hosts`** looks a name up the way programs do, through `/etc/nsswitch.conf`: `/etc/hosts`, then DNS. **`nc -z`** opens a connection and closes it without sending anything, **`-v`** says how it went, and **`-w 2`** gives up after two seconds. For `curl`, **`-sS`** hides the progress meter but shows errors, **`-o /dev/null`** throws the page away, and **`-w`** prints what it is given after the transfer, with variables: the HTTP status, and the seconds the whole transfer took. Start the notes with what a working path looks like:

```sh runnable
cat > notes.txt <<'EOF'
desk -> http://app.lab.test:8080/ works:
  link: desk eth0 UP, LOWER_UP; address 10.140.1.2/24
  neighbour: gw 10.140.1.1 answers ping, REACHABLE
  route: 10.140.2.2 via 10.140.1.1 dev eth0
  reachability: app answers ping
  name: app.lab.test is 10.140.2.2
  port: 8080 open; application: 200
EOF
```

## The cable

Unplug the cable at the router's end: set `gw`'s `eth0` down. Then try what a user would:

```console runnable
$ sudo ip -n gw link set eth0 down

$ sh desk.sh curl -sS http://app.lab.test:8080/
curl: (6) Could not resolve host: app.lab.test
```

The message is about the name, and nothing is wrong with the name. `curl` could not ask the DNS server, so the name was the first thing to fail. Start at the bottom:

```console runnable
$ sudo ip -n desk -br link show eth0
eth0@if11        DOWN           02:00:00:00:40:02 <NO-CARRIER,BROADCAST,MULTICAST,UP>
```

**`NO-CARRIER`**, and no `LOWER_UP`: `desk`'s own interface is up, but nothing answers at the other end of its cable. On a real machine this is the cable, the switch port, or the other end's interface. Plug it back in:

```console runnable
$ sudo ip -n gw link set eth0 up; sleep 1; sudo ip -n desk -br link show eth0
eth0@if11        UP             02:00:00:00:40:02 <BROADCAST,MULTICAST,UP,LOWER_UP>

$ sh desk.sh curl -sS http://app.lab.test:8080/
hello from app
```

## The way back

Take away `app`'s default route, and try again. **`--connect-timeout 3`** gives up on the connection after three seconds; without it, `curl` waits for as long as TCP keeps resending its SYN, over two minutes:

```console runnable
$ sudo ip -n app route del default

$ sh desk.sh curl -sS --connect-timeout 3 http://app.lab.test:8080/
curl: (28) Connection timed out after 3002 milliseconds
```

A timeout says only that nothing came back. Start in the middle, with `ping`, and then **`tracepath`**, which *Reachability* takes apart; **`-n`** prints addresses without looking up names, and **`-m 3`** stops after three hops:

```console runnable
$ sudo ip netns exec desk ping -c 2 -W 1 10.140.2.2
PING 10.140.2.2 (10.140.2.2) 56(84) bytes of data.

--- 10.140.2.2 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1060ms

$ sudo ip netns exec desk ping -c 1 -W 1 10.140.1.1
PING 10.140.1.1 (10.140.1.1) 56(84) bytes of data.
64 bytes from 10.140.1.1: icmp_seq=1 ttl=64 time=0.040 ms

--- 10.140.1.1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.040/0.040/0.040/0.000 ms

$ sudo ip netns exec desk tracepath -n -m 3 10.140.2.2
 1?: [LOCALHOST]                      pmtu 1500
 1:  10.140.1.1                                            0.055ms
 1:  10.140.1.1                                            0.005ms
 2:  no reply
 3:  no reply
     Too many hops: pmtu 1500
     Resume: pmtu 1500
```

The router answers, and `app` does not. Ask from the router, which is on `app`'s own link:

```console runnable
$ sudo ip netns exec gw ping -c 1 -W 1 10.140.2.2
PING 10.140.2.2 (10.140.2.2) 56(84) bytes of data.
64 bytes from 10.140.2.2: icmp_seq=1 ttl=64 time=0.101 ms

--- 10.140.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.101/0.101/0.101/0.000 ms
```

`app` is up, and its link works. So do `desk`'s pings reach it at all? A capture on `app`'s `eth0` answers that, with **`tcpdump`**, which *Packet capture* takes apart; **`-c 2`** stops after two packets, and **`--immediate-mode`** has it take each packet as it comes. It writes to a file, read once it is done:

```console runnable
$ sudo ip netns exec app tcpdump --immediate-mode -n -i eth0 -c 2 icmp > icmp.txt 2> /dev/null &
[3] 286417

$ sleep 1; sudo ip netns exec desk ping -c 2 -W 1 10.140.2.2 > /dev/null
[3]+  Done                       sudo ip netns exec app tcpdump --immediate-mode -n -i eth0 -c 2 icmp > icmp.txt 2> /dev/null

$ cat icmp.txt
01:26:50.824543 IP 10.140.1.2 > 10.140.2.2: ICMP echo request, id 24293, seq 1, length 64
01:26:51.861944 IP 10.140.1.2 > 10.140.2.2: ICMP echo request, id 24293, seq 2, length 64
```

Two echo requests arrived, and no reply left. `app` has nowhere to send them:

```console runnable
$ sudo ip -n app route
10.140.2.0/24 dev eth0 proto kernel scope link src 10.140.2.2

$ sudo ip -n app route get 10.140.1.2
RTNETLINK answers: Network is unreachable
```

`app` knows its own link, and nothing past it. A path is two paths: every reply needs a route back, and a ping from one end cannot say which way failed. Asking from the far side of the router splits the path in two. Put the route back:

```console runnable
$ sudo ip -n app route add default via 10.140.2.1

$ sh desk.sh curl -sS --connect-timeout 3 http://app.lab.test:8080/
hello from app
```

## Refused, or never answered

With the path proven, the next layer is the port. Give `app` a firewall that drops whatever arrives for port 8080:

```console runnable
$ sudo ip netns exec app nft add table inet fw

$ sudo ip netns exec app nft add chain inet fw input '{ type filter hook input priority 0; }'

$ sudo ip netns exec app nft add rule inet fw input tcp dport 8080 drop

$ sudo ip netns exec desk ping -c 1 -W 1 10.140.2.2
PING 10.140.2.2 (10.140.2.2) 56(84) bytes of data.
64 bytes from 10.140.2.2: icmp_seq=1 ttl=63 time=0.059 ms

--- 10.140.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.059/0.059/0.059/0.000 ms

$ sudo ip netns exec desk nc -zv -w 2 10.140.2.2 8080
nc: connect to 10.140.2.2 port 8080 (tcp) timed out: Operation now in progress
```

`ping` works, and the connection **times out**: the SYN went, and nothing came back. Now make the rule answer instead, with a reset, the way a closed port does:

```console runnable
$ sudo ip netns exec app nft flush chain inet fw input

$ sudo ip netns exec app nft add rule inet fw input tcp dport 8080 reject with tcp reset

$ sudo ip netns exec desk nc -zv -w 2 10.140.2.2 8080
nc: connect to 10.140.2.2 port 8080 (tcp) failed: Connection refused

$ sudo ip netns exec app nft delete table inet fw
```

**Refused**: the host answered. The two words point at different places. *Refused* means `app`'s kernel sent a reset back, because nothing listens on that address and port, or a rule rejects it; *timed out* means the SYN or its answer was lost, to a firewall that drops, or to a path that is broken one way. For the first, look at the server's sockets. Restart the web server on the wrong address, as a program that listens on `localhost` by default would:

```console runnable
$ sudo pkill -f '^python3 -m http.server 8080'; wait %1
[1]-  Terminated                 sudo ip netns exec app python3 -m http.server 8080 --bind 10.140.2.2 --directory www > web.log 2>&1

$ sudo ip netns exec app python3 -m http.server 8080 --bind 127.0.0.1 --directory www > web.log 2>&1 &
[3] 286657

$ sleep 1; sudo ip netns exec desk nc -zv -w 2 10.140.2.2 8080
nc: connect to 10.140.2.2 port 8080 (tcp) failed: Connection refused

$ sudo ip netns exec app ss -ltn
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               0                    5                                        127.0.0.1:8080                                    0.0.0.0:*
```

`ss -ltn` lists the **listening** TCP sockets, with numbers: `127.0.0.1:8080`, so only `app` itself can connect. A server that listens on `0.0.0.0` takes connections on every address it has. Put it back on its own:

```console runnable
$ sudo pkill -f '^python3 -m http.server 8080'; wait %3
[3]+  Terminated                 sudo ip netns exec app python3 -m http.server 8080 --bind 127.0.0.1 --directory www > web.log 2>&1

$ sudo ip netns exec app python3 -m http.server 8080 --bind 10.140.2.2 --directory www > web.log 2>&1 &
[3] 286714

$ sleep 1; sudo ip netns exec desk nc -zv -w 2 10.140.2.2 8080
Connection to 10.140.2.2 8080 port [tcp/http-alt] succeeded!
```

## The right address for the wrong name

Last, a stale line in `desk`'s `hosts`, from when the server had another address:

```console runnable
$ echo '10.140.2.9 app.lab.test' >> hosts

$ sh desk.sh curl -sS --connect-timeout 5 http://app.lab.test:8080/
curl: (7) Failed to connect to app.lab.test port 8080 after 3055 ms: Could not connect to server
```

`curl` gave up after about three seconds, and does not say why. `nc` does, and names the address it tried:

```console runnable
$ sh desk.sh nc -zv -w 5 app.lab.test 8080
nc: connect to app.lab.test (10.140.2.9) port 8080 (tcp) failed: No route to host
```

**No route to host**: `desk` sent the SYN to the router, the router asked the server's link for `10.140.2.9` with ARP three times, heard nothing, and sent back an ICMP *host unreachable*. And `10.140.2.9` is not `app`'s address. Everything up to the route works for `10.140.2.2`; the question is where the name got the other one:

```console runnable
$ sh desk.sh getent hosts app.lab.test
10.140.2.9      app.lab.test

$ sudo ip netns exec desk dig @10.140.1.1 +short app.lab.test
10.140.2.2
```

The DNS server says `10.140.2.2`, and programs on `desk` use `10.140.2.9`. **`dig`** asks a DNS server, and nothing else; `getent` follows `/etc/nsswitch.conf`, whose `hosts:` line puts `files`, `/etc/hosts`, before `dns`. When the two disagree, the difference is on the machine itself, and *Name resolution failures* goes through every way that happens. Remove the line:

```console runnable
$ sed -i '/^10.140.2.9 /d' hosts

$ sh desk.sh curl -sS --connect-timeout 5 http://app.lab.test:8080/
hello from app
```

## Writing it down

The notes for the five faults, as you would keep them while you work, each with what failed first, what each check proved, and what the cause was:

```sh runnable
cat >> notes.txt <<'EOF'
1. curl: could not resolve host. link: desk eth0 NO-CARRIER. Cause: gw eth0 down.
2. curl: connect timed out. ping gw ok, ping app no reply; tracepath stops after gw;
   gw pings app ok; tcpdump on app: requests in, no replies. Cause: app had no
   default route.
3. ping app ok; nc 8080: timed out, then refused. Cause: app's firewall dropped, then
   rejected, port 8080.
4. nc 8080: refused, no firewall. ss -ltn on app: 127.0.0.1:8080. Cause: the web
   server listened on localhost.
5. curl: could not connect, after 3 s; nc: no route to host, to 10.140.2.9.
   getent: 10.140.2.9; dig @gw: 10.140.2.2. Cause: a stale line in desk's hosts.
EOF
```

```console runnable
$ wc -l notes.txt
17 notes.txt
```

Each line says what was proven as well as what was found. A note that says only *fixed the route* is no help the next time the same symptom has another cause.

## Cleaning up

```console runnable
$ sudo pkill -f '^python3 (-m http.server|dns.py)'; wait
[2]-  Terminated                 sudo ip netns exec gw python3 dns.py 10.140.1.1 app.lab.test=10.140.2.2 > dns.log 2>&1
[3]+  Terminated                 sudo ip netns exec app python3 -m http.server 8080 --bind 10.140.2.2 --directory www > web.log 2>&1

$ sudo ip -all netns delete
```

## Mistakes

- **Believing the first error.** A message names the layer that noticed, not the one that failed: an unplugged cable shows up as a name that cannot be found.
- **Skipping layers.** Restarting a service while its route is missing costs the restart and finds nothing. Each check under the failing one is quick; run them.
- **Testing one way.** A ping from one end cannot say which way failed. Ask from the far side of each router, and capture on the far end.
- **Reading a timeout as a refusal.** *Refused* means the host answered; *timed out* means something was dropped or lost. They point at different places.
- **Checking a name with `dig` alone.** `dig` asks DNS and skips `/etc/hosts`; programs do not. `getent hosts` sees what they see.
- **Keeping no notes.** Without them, the same checks run again, and the next person starts from nothing.

## Check yourself

```quiz
id: tm-first-error
question: "`curl` says `Could not resolve host`, and `ip -br link` shows `eth0` with `NO-CARRIER`. What do you fix first?"
options:
  - "The DNS server's records"
  - "The name in `/etc/hosts`"
  - text: "The link: until it has a carrier, nothing above it can work"
    correct: true
  - "The route to the DNS server"
explain: "The lowest check that fails is where to look. Without a link, the DNS question never left, so the name failed first and got the blame."
```

```quiz
id: tm-way-back
question: "From a client, `ping` gets replies from the gateway but none from a server behind it. From the gateway, the server answers. What is the most likely fault?"
options:
  - "The client's link"
  - "The client's default route"
  - text: "The server has no route back to the client's network, or something on the way back drops the replies"
    correct: true
  - "The server's interface is down"
explain: "The gateway proves the server and its link are up, and the client proves its own side reaches the gateway. What is left is the server's way back towards the client."
```

```quiz
id: tm-refused
question: "`nc -zv -w 2 10.0.0.5 22` prints `Connection refused`. What does that prove?"
options:
  - "A firewall on the way drops the port"
  - text: "10.0.0.5 is reachable, and it answered with a reset: nothing listens there on port 22, or a rule rejects it"
    correct: true
  - "The route to 10.0.0.5 is missing"
  - "The connection opened, then closed"
explain: "A refusal comes from the far host's kernel, so the path works both ways. A firewall that drops makes the connection time out instead."
```

```quiz
id: tm-timeout
question: "`ping 10.0.0.5` gets replies, and `nc -zv -w 2 10.0.0.5 443` times out. Where is the fault most likely?"
options:
  - "In the routing, since the connection never opened"
  - "In the service, which refused the connection"
  - "In DNS"
  - text: "In a firewall that drops traffic for port 443 on the way or on the host"
    correct: true
explain: "The ping proves the path for ICMP. A SYN that gets no answer at all, neither SYN-ACK nor reset, was thrown away, which is what a dropping firewall rule does."
```

```quiz
id: tm-localhost
question: "On the server, `ss -ltn` shows `127.0.0.1:8080`. What does that mean for clients on other machines?"
options:
  - text: "They are refused: only the server itself can connect to that socket"
    correct: true
  - "They connect, since 127.0.0.1 stands for all addresses"
  - "They time out"
  - "They connect over IPv6 instead"
explain: "A socket bound to 127.0.0.1 takes connections to that address only. A connection to the server's own address finds no socket and is reset. `0.0.0.0` means every address."
```

```quiz
id: tm-getent-dig
question: "`getent hosts db.example` prints `10.0.0.9`, and `dig +short db.example` prints `10.0.0.7`. Where does the `10.0.0.9` most likely come from?"
options:
  - "A DNS cache that is out of date"
  - text: "`/etc/hosts`, which `getent` reads before DNS and `dig` never reads"
    correct: true
  - "A second DNS server"
  - "The search domain in `resolv.conf`"
explain: "`dig` asks DNS alone. `getent` follows the `hosts:` line of `/etc/nsswitch.conf`, usually `files dns`: a line in `/etc/hosts` wins."
```

```command
id: tm-route-get-cmd
question: "Ask the kernel which route, gateway and source address it would use to send to `10.0.5.5`."
accept:
  - "ip route get 10.0.5.5"
  - "ip r get 10.0.5.5"
pattern: '^(sudo )?ip (route|ro|r) get 10\.0\.5\.5$'
explain: "`ip route get` looks the address up as the kernel would for a packet it sends, and prints the route it picks, with `via`, `dev` and `src`."
```

```command
id: tm-nc-cmd
question: "Test whether a TCP connection opens to port 443 of `10.0.0.7`, sending no data, saying how it went, and giving up after 2 seconds."
accept:
  - "nc -zv -w 2 10.0.0.7 443"
  - "nc -vz -w 2 10.0.0.7 443"
  - "nc -zv -w2 10.0.0.7 443"
pattern: '^nc (-zv|-vz|-z -v|-v -z) -w ?2 10\.0\.0\.7 443$|^nc -w ?2 (-zv|-vz|-z -v|-v -z) 10\.0\.0\.7 443$'
explain: "`-z` opens the connection and closes it, `-v` prints the result, and `-w 2` is the time limit."
```

```command
id: tm-brief-cmd
question: "Show every interface's state and flags, one line each."
accept:
  - "ip -br link"
  - "ip -brief link"
  - "ip -br link show"
pattern: '^(sudo )?ip (-br|-brief) (link|l|li|lin)( show)?$'
explain: "`-br` keeps one line per interface. `LOWER_UP` in the flags means it has a carrier; `NO-CARRIER` means nothing answers at the other end."
```

```command
id: tm-listen-cmd
question: "List the listening TCP sockets, with addresses and ports as numbers."
accept:
  - "ss -ltn"
  - "ss -tln"
  - "ss -lnt"
pattern: '^(sudo )?ss -(?=[ltn]*l)(?=[ltn]*t)(?=[ltn]*n)[ltn]{3}$'
explain: "`-l` listening, `-t` TCP, `-n` numbers. The local address says which addresses the server takes connections on."
```

## Practice

```task
id: tm-forward
title: Past the router
goal: |
  From `pc1`, `http://10.141.2.2:8080/` gets no answer. The server `web1` is up, and nothing on it is wrong; `pc1` reaches it through the router `r1`. Find where the path breaks, and fix it, so that `pc1` gets the page.
setup: |
  for n in pc1 r1 web1; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in pc1 r1 web1; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n pc1 link add eth0 type veth peer name eth0 netns r1
  sudo ip -n r1 link add eth1 type veth peer name eth0 netns web1
  sudo ip -n pc1 addr add 10.141.1.2/24 dev eth0; sudo ip -n r1 addr add 10.141.1.1/24 dev eth0
  sudo ip -n r1 addr add 10.141.2.1/24 dev eth1; sudo ip -n web1 addr add 10.141.2.2/24 dev eth0
  for l in pc1:eth0 r1:eth0 r1:eth1 web1:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n pc1 route add default via 10.141.1.1; sudo ip -n web1 route add default via 10.141.2.1
  sudo ip netns exec r1 sysctl -q -w net.ipv4.ip_forward=0
  D=/home/learner/lab/network-troubleshooting/tasks/web1; mkdir -p $D; echo 'hello from web1' > $D/index.html
  sudo setsid -f ip netns exec web1 python3 -m http.server 8080 --bind 10.141.2.2 --directory $D < /dev/null > /dev/null 2>&1
hints:
  - 'Work up from `pc1`: `ping` the router, `10.141.1.1`, then the server.'
  - 'From `r1`, `web1` answers. Does `r1` pass packets on? `sudo ip netns exec r1 sysctl net.ipv4.ip_forward`.'
  - '`sudo ip netns exec r1 sysctl -w net.ipv4.ip_forward=1`.'
checks:
  - name: pc1 gets the page from web1
    run: |
      i=0; until sudo ip netns exec web1 ss -Htln 'sport = :8080' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo ip netns exec pc1 curl -s -m 3 http://10.141.2.2:8080/ || echo "no answer"
    expect: "hello from web1"
solution: |
  sudo ip netns exec r1 sysctl -w net.ipv4.ip_forward=1
```

```task
id: tm-two-faults
title: Two faults on one server
goal: |
  `pc2` cannot fetch `http://10.142.2.2:8080/` from `web2`, through the router `r2`. Two things are wrong, both on `web2`. Find and fix both, so that `pc2` gets the page, with `web2` still serving `~/lab/network-troubleshooting/tasks/web2` on port 8080.
setup: |
  for n in pc2 r2 web2; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in pc2 r2 web2; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n pc2 link add eth0 type veth peer name eth0 netns r2
  sudo ip -n r2 link add eth1 type veth peer name eth0 netns web2
  sudo ip -n pc2 addr add 10.142.1.2/24 dev eth0; sudo ip -n r2 addr add 10.142.1.1/24 dev eth0
  sudo ip -n r2 addr add 10.142.2.1/24 dev eth1; sudo ip -n web2 addr add 10.142.2.2/24 dev eth0
  for l in pc2:eth0 r2:eth0 r2:eth1 web2:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n pc2 route add default via 10.142.1.1; sudo ip netns exec r2 sysctl -q -w net.ipv4.ip_forward=1
  D=/home/learner/lab/network-troubleshooting/tasks/web2; mkdir -p $D; echo 'hello from web2' > $D/index.html
  sudo setsid -f ip netns exec web2 python3 -m http.server 8080 --bind 127.0.0.1 --directory $D < /dev/null > /dev/null 2>&1
hints:
  - '`ping` `web2` from `pc2`, then from `r2`. What does `sudo ip -n web2 route` lack?'
  - 'Once the path works, `nc -zv -w 2 10.142.2.2 8080` from `pc2` is refused. `sudo ip netns exec web2 ss -ltnp` shows the address the server listens on.'
  - 'Add `web2`''s default route through `10.142.2.1`, stop the server, `sudo ip netns pids web2 | xargs -r sudo kill`, and start it again with `--bind 10.142.2.2`, in the background.'
checks:
  - name: pc2 gets the page from web2
    run: |
      i=0; until sudo ip netns exec web2 ss -Htln 'sport = :8080' | grep -v ' 127\.0\.0\.1:' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      sudo ip netns exec pc2 curl -s -m 3 http://10.142.2.2:8080/ || echo "no answer"
    expect: "hello from web2"
solution: |
  sudo ip -n web2 route add default via 10.142.2.1
  sudo ip netns pids web2 | xargs -r sudo kill
  sudo setsid -f ip netns exec web2 python3 -m http.server 8080 --bind 10.142.2.2 --directory /home/learner/lab/network-troubleshooting/tasks/web2 < /dev/null > /dev/null 2>&1
```

```task
id: tm-one-rule
title: One rule too many
goal: |
  `web3` keeps its firewall in the table `inet fw`. Since a change yesterday, `pc3` cannot open `http://10.143.2.2:8080/`, though `ping` still works. Make it work, keeping every other rule of `web3`'s firewall as it is.
setup: |
  for n in pc3 r3 web3; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in pc3 r3 web3; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n pc3 link add eth0 type veth peer name eth0 netns r3
  sudo ip -n r3 link add eth1 type veth peer name eth0 netns web3
  sudo ip -n pc3 addr add 10.143.1.2/24 dev eth0; sudo ip -n r3 addr add 10.143.1.1/24 dev eth0
  sudo ip -n r3 addr add 10.143.2.1/24 dev eth1; sudo ip -n web3 addr add 10.143.2.2/24 dev eth0
  for l in pc3:eth0 r3:eth0 r3:eth1 web3:eth0; do sudo ip -n ${l%:*} link set ${l#*:} up; done
  sudo ip -n pc3 route add default via 10.143.1.1; sudo ip -n web3 route add default via 10.143.2.1
  sudo ip netns exec r3 sysctl -q -w net.ipv4.ip_forward=1
  echo 'table inet fw { chain input { type filter hook input priority 0; tcp dport 23 drop; tcp dport 8000-8099 drop; tcp dport 9000 reject with tcp reset; }; }' | sudo ip netns exec web3 nft -f -
  D=/home/learner/lab/network-troubleshooting/tasks/web3; mkdir -p $D; echo 'hello from web3' > $D/index.html
  sudo setsid -f ip netns exec web3 python3 -m http.server 8080 --bind 10.143.2.2 --directory $D < /dev/null > /dev/null 2>&1
hints:
  - 'From `pc3`, `nc -zv -w 2 10.143.2.2 8080` times out rather than being refused: something drops the SYN.'
  - '`sudo ip netns exec web3 nft -a list ruleset` lists the rules with their handles. Which one covers port 8080?'
  - '`sudo ip netns exec web3 nft delete rule inet fw input handle N` deletes the rule with handle N.'
checks:
  - name: pc3 gets the page, and web3 keeps its rules for ports 23 and 9000
    run: |
      i=0; until sudo ip netns exec web3 ss -Htln 'sport = :8080' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 0.1; done
      p=$(sudo ip netns exec pc3 curl -s -m 3 http://10.143.2.2:8080/ || echo "no answer")
      k=$(sudo ip netns exec web3 nft list chain inet fw input 2>/dev/null | grep -cE 'tcp dport (23 drop|9000 reject with tcp reset)')
      echo "$p, rules kept: $k"
    expect: "hello from web3, rules kept: 2"
solution: |
  h=$(sudo ip netns exec web3 nft -a list chain inet fw input | awk '/8000-8099/ {print $NF}')
  sudo ip netns exec web3 nft delete rule inet fw input handle $h
```
