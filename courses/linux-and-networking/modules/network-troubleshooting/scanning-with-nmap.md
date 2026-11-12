---
id: scanning-with-nmap
title: "Scanning with nmap"
summary: "Find which hosts on a network are up and which ports they offer with `nmap`: discovery and the probes it sends as you and as root, the six port states and the packet behind each, a host that ignores ping, TCP and UDP scans, `-sV` for what really listens behind a port, saved and grepable results, and what makes a scan slow."
minutes: 50
objectives:
  - Find the hosts that are up on a network with `nmap -sn`, say which probes it sends as you and as root, and find a host that ignores them with `-Pn`
  - Tell open, closed and filtered ports apart, and say from `--reason` which packet decided each state
  - Scan the ports you need with `-p`, `-F` and `--top-ports`, and UDP ports with `-sU`
  - Identify the service behind a port with `-sV`, and say why the `SERVICE` column alone does not
  - Save results with `-oN` and `-oG`, read them with `grep` and `awk`, and say what makes a scan slow and when `-T4`, `--max-retries` and `--min-rate` make it faster
sources:
  - title: "nmap(1)"
    url: https://nmap.org/book/man.html
  - title: "Nmap Reference Guide: Port Scanning Basics"
    url: https://nmap.org/book/man-port-scanning-basics.html
  - title: "Nmap Reference Guide: Host Discovery"
    url: https://nmap.org/book/man-host-discovery.html
  - title: "Nmap Reference Guide: Service and Version Detection"
    url: https://nmap.org/book/man-version-detection.html
  - title: "Nmap Reference Guide: Output"
    url: https://nmap.org/book/man-output.html
resources:
  - title: "Nmap Network Scanning"
    url: https://nmap.org/book/toc.html
    kind: book
    note: "The book by nmap's author, free online: host discovery, every scan type, version and OS detection, timing, and the output formats, with the reasons behind each."
  - title: "Legal Issues"
    url: https://nmap.org/book/legal-issues.html
    kind: guide
    note: "The chapter of the book on when scanning is allowed: permission, acceptable use policies, and what can go wrong when a scan is unwelcome."
  - title: "Grepable Output (-oG)"
    url: https://nmap.org/book/output-formats-grepable-output.html
    kind: reference
    note: "Every field of the one-line-per-host format, with the seven parts of a port entry."
---

## Ask first

*Testing services by hand* asked one port of one host: does it answer, and what does it say. **`nmap`** asks many at once: which addresses on a network are hosts, and which ports each one offers. It is how you find the server whose address nobody wrote down, the service that moved to another port, or the firewall that drops what it should reject.

A scan is also what an attacker does first, and it looks the same from the other end. Scan only networks that are yours, or that you have written permission to scan: on someone else's network, a scan can break its rules, set off its alarms, and in some places the law. The lab below is yours.

## The lab

You scan from the namespace `scan`, at `10.155.1.2`. Its router, `gw`, has the address `10.155.1.1` toward you and `10.155.2.1` on a bridge, and four hosts sit on that bridge:

| Host | Address | Services | Firewall |
|---|---|---|---|
| `web` | `10.155.2.10` | SSH 22, HTTP 80 | none |
| `shop` | `10.155.2.20` | HTTPS 443 | drops everything but ping and 443 |
| `db` | `10.155.2.30` | HTTP 8000, UDP 9999 | resets 3306, rejects 5432, drops 6379 and UDP 9998 |
| `files` | `10.155.2.40` | HTTP 8080 | drops ping and ports 80 and 443 |

`gw` also runs `dns.py`, the DNS server of *Packet capture*, which now answers the reverse questions as well: which name has the address `10.155.2.10`. One script builds it all:

```console runnable
$ mkdir -p ~/lab/network-troubleshooting/nmap; cd ~/lab/network-troubleshooting/nmap
```

```sh runnable
cat > lab.sh <<'EOF'
# lab.sh: builds the scanner scan, the router gw, and the hosts web, shop, db
# and files on gw's bridge, with their firewalls and services; gw runs dns.py
for n in scan gw web shop db files; do
  sudo ip netns add $n
  sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0
  sudo ip -n $n link set lo up
done
sudo ip -n scan link add eth0 type veth peer name eth0 netns gw
sudo ip -n scan addr add 10.155.1.2/24 dev eth0; sudo ip -n gw addr add 10.155.1.1/24 dev eth0
sudo ip -n scan link set eth0 up; sudo ip -n gw link set eth0 up
sudo ip -n scan route add default via 10.155.1.1
sudo ip netns exec gw sysctl -q -w net.ipv4.ip_forward=1
sudo ip -n gw link add br0 type bridge; sudo ip -n gw addr add 10.155.2.1/24 dev br0; sudo ip -n gw link set br0 up
i=1
for h in web shop db files; do
  sudo ip -n gw link add v-$h type veth peer name eth0 netns $h
  sudo ip -n gw link set v-$h master br0 up
  sudo ip -n $h addr add 10.155.2.${i}0/24 dev eth0; sudo ip -n $h link set eth0 up
  sudo ip -n $h route add default via 10.155.2.1
  i=$((i + 1))
done
for h in shop db files; do sudo ip netns exec $h nft -f fw-$h.nft; done
mkdir -p www; echo 'hello from the lab' > www/index.html
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 30 \
  -subj /CN=shop.lab.test -addext subjectAltName=DNS:shop.lab.test 2> /dev/null
sudo setsid -f ip netns exec gw python3 dns.py 10.155.1.1 gw.lab.test=10.155.2.1 web.lab.test=10.155.2.10 \
  shop.lab.test=10.155.2.20 db.lab.test=10.155.2.30 files.lab.test=10.155.2.40 < /dev/null > dns.log 2>&1
sudo setsid -f ip netns exec web python3 -m http.server 80 --bind 10.155.2.10 --directory www < /dev/null > /dev/null 2>&1
sudo setsid -f ip netns exec web ncat -l -k 10.155.2.10 22 --sh-exec 'echo SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13; sleep 5' \
  < /dev/null > /dev/null 2>&1
sudo setsid -f ip netns exec shop python3 -m http.server 8080 --bind 127.0.0.1 --directory www < /dev/null > /dev/null 2>&1
sudo setsid -f ip netns exec shop socat OPENSSL-LISTEN:443,bind=10.155.2.20,cert=cert.pem,key=key.pem,verify=0,fork,reuseaddr \
  TCP:127.0.0.1:8080 < /dev/null > /dev/null 2>&1
sudo setsid -f ip netns exec db python3 -m http.server 8000 --bind 10.155.2.30 --directory www < /dev/null > /dev/null 2>&1
sudo setsid -f ip netns exec db python3 status.py 10.155.2.30 < /dev/null > /dev/null 2>&1
sudo setsid -f ip netns exec files python3 -m http.server 8080 --bind 10.155.2.40 --directory www < /dev/null > /dev/null 2>&1
EOF
```

Every namespace gets **`icmp_ratelimit=0`**: Linux limits how often it sends ICMP errors, and a scan counts on each one, as the UDP tests of *Testing services by hand* did. The web servers are Python's own, `python3 -m http.server`, serving the folder `www`. SSH on `web` is not a real SSH server: `ncat` answers each connection with the first line an OpenSSH server sends, its *banner*, and that matters below. `shop`'s HTTPS is the `socat` TLS front of *Testing services by hand*, in front of a web server that listens only on `shop`'s loopback.

The DNS server answers `A` questions for the names it is given, and `PTR` questions, the reverse ones, for their addresses. A reverse question asks for the name `30.2.155.10.in-addr.arpa`: the address backwards, under `in-addr.arpa`, and the answer is a name:

```sh runnable
cat > dns.py <<'EOF'
# dns.py ADDRESS NAME=IP...: a stand-in for a DNS server. It answers A questions
# for the names it is given and PTR questions for their addresses, and says
# that every other name does not exist.
import socket, struct, sys

names = dict(arg.split("=") for arg in sys.argv[2:])
reverse = {".".join(reversed(ip.split("."))) + ".in-addr.arpa": name for name, ip in names.items()}
types = {1: "A", 12: "PTR", 28: "AAAA"}
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind((sys.argv[1], 53))
while True:
    query, peer = s.recvfrom(512)
    labels, i = [], 12
    while query[i]:
        labels.append(query[i + 1:i + 1 + query[i]].decode())
        i += 1 + query[i]
    name = ".".join(labels).lower()
    qtype = struct.unpack(">H", query[i + 1:i + 3])[0]
    print(peer[0], "asks for", types.get(qtype, qtype), name, flush=True)
    answer = b""
    if name in names and qtype == 1:
        answer = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(names[name])
    elif name in reverse and qtype == 12:
        rdata = b"".join(bytes([len(label)]) + label.encode() for label in reverse[name].split(".")) + b"\0"
        answer = b"\xc0\x0c" + struct.pack(">HHIH", 12, 1, 60, len(rdata)) + rdata
    flags = 0x8580 if name in names or name in reverse else 0x8583
    header = query[:2] + struct.pack(">HHHHH", flags, 1, 1 if answer else 0, 0, 0)
    s.sendto(header + query[12:i + 5] + answer, peer)
EOF
```

The status service on `db` is the one of *Testing services by hand*:

```sh runnable
cat > status.py <<'EOF'
# status.py ADDRESS: a status service on UDP port 9999. It answers the word
# status with a line about its jobs, and anything else with "unknown command".
import socket, sys

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind((sys.argv[1], 9999))
while True:
    data, peer = s.recvfrom(512)
    if data.strip() == b"status":
        s.sendto(b"ok: 3 jobs queued, 2 workers\n", peer)
    else:
        s.sendto(b"unknown command\n", peer)
EOF
```

The three firewalls. `shop`'s has the policy *drop* and lets in only what it names; `db`'s answers three ports three different ways, and `files`'s hides the host from the usual ways of finding it:

```sh runnable
cat > fw-shop.nft <<'EOF'
# fw-shop.nft: lets in ping and TCP port 443, and drops everything else
table inet fw {
  chain input {
    type filter hook input priority 0; policy drop;
    iif lo accept
    ct state established,related accept
    icmp type echo-request accept
    tcp dport 443 accept
  }
}
EOF
cat > fw-db.nft <<'EOF'
# fw-db.nft: answers TCP 3306 with a reset, rejects TCP 5432 with an ICMP
# error, and drops TCP 6379 and UDP 9998
table inet fw {
  chain input {
    type filter hook input priority 0;
    tcp dport 3306 reject with tcp reset
    tcp dport 5432 reject with icmpx admin-prohibited
    tcp dport 6379 drop
    udp dport 9998 drop
  }
}
EOF
cat > fw-files.nft <<'EOF'
# fw-files.nft: drops ping, ICMP timestamp requests, and TCP ports 80 and 443
table inet fw {
  chain input {
    type filter hook input priority 0;
    icmp type { echo-request, timestamp-request } drop
    tcp dport { 80, 443 } drop
  }
}
EOF
```

Last, `scan.sh`, which runs a command in `scan` the way `cl.sh` did in *Testing services by hand*: with this folder's `resolv.conf` and `hosts`, and as you. With `sudo` in front, `sudo` itself runs `scan.sh` as root, the inner `sudo` then records root as the user it came from, and the command runs as root. `nmap` does different things as you and as root, so both matter:

```sh runnable
printf 'nameserver 10.155.1.1\n' > resolv.conf
printf '127.0.0.1 localhost\n' > hosts
cat > scan.sh <<'EOF'
# scan.sh COMMAND...: runs COMMAND in the namespace scan, with this folder's
# resolv.conf and hosts mounted over the ones in /etc. It runs as you, and as
# root with sudo in front: sudo sh scan.sh COMMAND...
cd "$(dirname "$0")" || exit 1
exec sudo ip netns exec scan sh -c 'mount --bind resolv.conf /etc/resolv.conf; mount --bind hosts /etc/hosts; exec setpriv --reuid="$SUDO_UID" --regid="$SUDO_GID" --init-groups --reset-env "$@"' sh "$@"
EOF
```

```console runnable
$ sh lab.sh

$ sh scan.sh id -un
learner

$ sudo sh scan.sh id -un
root

$ sh scan.sh getent hosts db.lab.test
10.155.2.30     db.lab.test
```

## Which hosts are up

Before it scans ports, `nmap` finds out which addresses are hosts, its *host discovery*, and scans only those. **`-sL`**, the *list scan*, sends nothing to the targets at all: it lists the addresses and asks DNS for each one's name, a check that a range is the one you mean. `10.155.2.8/29` is the eight addresses from `.8` to `.15`:

```console runnable
$ sh scan.sh nmap -sL 10.155.2.8/29
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
Nmap scan report for 10.155.2.8
Nmap scan report for 10.155.2.9
Nmap scan report for web.lab.test (10.155.2.10)
Nmap scan report for 10.155.2.11
Nmap scan report for 10.155.2.12
Nmap scan report for 10.155.2.13
Nmap scan report for 10.155.2.14
Nmap scan report for 10.155.2.15
Nmap done: 8 IP addresses (0 hosts up) scanned in 3.51 seconds
```

`0 hosts up`, since nothing was sent to find out. The seconds are the names: `nmap`'s own resolver asked for one address at a time here, and waited half a second after each address that has no name.

**`-sn`**, *no port scan*, does discovery and stops there: which addresses answer. As you, on the whole bridge:

```console runnable
$ sh scan.sh nmap -sn 10.155.2.0/24
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
Nmap scan report for gw.lab.test (10.155.2.1)
Host is up (0.00037s latency).
Nmap scan report for web.lab.test (10.155.2.10)
Host is up (0.000013s latency).
Nmap scan report for shop.lab.test (10.155.2.20)
Host is up (0.00017s latency).
Nmap scan report for db.lab.test (10.155.2.30)
Host is up (0.000097s latency).
Nmap done: 256 IP addresses (4 hosts up) scanned in 3.02 seconds
```

Four hosts are up: `gw`'s address on the bridge and three of the four hosts. **`--packet-trace`** prints each packet `nmap` sends and receives, and **`-n`** turns off the reverse DNS questions, which would fill the trace with lines of their own:

```console runnable
$ sh scan.sh nmap -n -sn --packet-trace 10.155.2.10
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
CONN (0.0003s) TCP localhost > 10.155.2.10:80 => Operation now in progress
CONN (0.0003s) TCP localhost > 10.155.2.10:443 => Operation now in progress
CONN (0.0003s) TCP localhost > 10.155.2.10:80 => Connected
Nmap scan report for 10.155.2.10
Host is up (0.000022s latency).
Nmap done: 1 IP address (1 host up) scanned in 0.00 seconds
```

As you, `nmap` cannot make packets of its own. It asks the kernel to connect to ports 80 and 443, as any program does, and any answer proves a host: a connection that opens, as 80 did here, or a refusal. As root it builds its own probes and sends four:

```console runnable
$ sudo sh scan.sh nmap -n -sn --packet-trace 10.155.2.10
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
SENT (0.0220s) ICMP [10.155.1.2 > 10.155.2.10 Echo request (type=8/code=0) id=48465 seq=0] IP [ttl=46 id=19918 iplen=28 ]
SENT (0.0221s) TCP 10.155.1.2:53566 > 10.155.2.10:443 S ttl=44 id=15029 iplen=44  seq=4114496570 win=1024 <mss 1460>
SENT (0.0221s) TCP 10.155.1.2:53566 > 10.155.2.10:80 A ttl=37 id=10679 iplen=40  seq=0 win=1024
SENT (0.0221s) ICMP [10.155.1.2 > 10.155.2.10 Timestamp request (type=13/code=0) id=3186 seq=0 orig=0 recv=0 trans=0] IP [ttl=37 id=56622 iplen=40 ]
RCVD (0.0220s) ICMP [10.155.2.10 > 10.155.1.2 Echo reply (type=0/code=0) id=48465 seq=0] IP [ttl=63 id=36838 iplen=28 ]
Nmap scan report for 10.155.2.10
Host is up (0.000054s latency).
Nmap done: 1 IP address (1 host up) scanned in 0.07 seconds
```

An ICMP echo request, which is what `ping` sends; a TCP SYN to port 443; a TCP ACK to port 80, which a host answers with a reset whether the port is open or not, since it belongs to no connection; and an ICMP timestamp request. One answer of any of them is enough, here the echo reply. **`--reason`** says which answer proved each host:

```console runnable
$ sudo sh scan.sh nmap -sn --reason 10.155.2.0/24
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
Nmap scan report for gw.lab.test (10.155.2.1)
Host is up, received echo-reply ttl 64 (0.000025s latency).
Nmap scan report for web.lab.test (10.155.2.10)
Host is up, received echo-reply ttl 63 (0.000010s latency).
Nmap scan report for shop.lab.test (10.155.2.20)
Host is up, received echo-reply ttl 63 (0.000071s latency).
Nmap scan report for db.lab.test (10.155.2.30)
Host is up, received echo-reply ttl 63 (0.000083s latency).
Nmap done: 256 IP addresses (4 hosts up) scanned in 3.88 seconds
```

`files` is missing from both lists, and it is up: its firewall drops pings, timestamp requests and ports 80 and 443, which is every probe of both kinds. As you, the trace shows the two connections sent twice and never answered:

```console runnable
$ sh scan.sh nmap -n -sn --packet-trace 10.155.2.40
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
CONN (0.0005s) TCP localhost > 10.155.2.40:80 => Operation now in progress
CONN (0.0005s) TCP localhost > 10.155.2.40:443 => Operation now in progress
CONN (2.0070s) TCP localhost > 10.155.2.40:443 => Operation now in progress
CONN (2.0073s) TCP localhost > 10.155.2.40:80 => Operation now in progress
Note: Host seems down. If it is really up, but blocking our ping probes, try -Pn
Nmap done: 1 IP address (0 hosts up) scanned in 3.01 seconds
```

## A host that does not answer

A port scan starts with discovery too, and stops at it when nothing answers:

```console runnable
$ sh scan.sh nmap files.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
Note: Host seems down. If it is really up, but blocking our ping probes, try -Pn
Nmap done: 1 IP address (0 hosts up) scanned in 3.53 seconds
```

**`-Pn`** skips discovery and scans the target as if it were up:

```console runnable
$ sh scan.sh nmap -Pn files.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
Nmap scan report for files.lab.test (10.155.2.40)
Host is up (0.000049s latency).
Not shown: 997 closed tcp ports (conn-refused)
PORT     STATE    SERVICE
80/tcp   filtered http
443/tcp  filtered https
8080/tcp open     http-proxy

Nmap done: 1 IP address (1 host up) scanned in 1.73 seconds
```

Port 8080 is open. On one address `-Pn` is cheap. On a range it scans every address as a host, and each address with no host behind it costs the wait for answers that never come, port after port. Cheaper is to discover with probes the hosts do answer: **`-PS`** sends SYN probes to the ports you give it, and **`-PE`** an echo request, in place of the default four:

```console runnable
$ sudo sh scan.sh nmap -sn -PE -PS22,80,443,8080 --reason 10.155.2.0/24
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:39 +0000
Nmap scan report for gw.lab.test (10.155.2.1)
Host is up, received echo-reply ttl 64 (0.000026s latency).
Nmap scan report for web.lab.test (10.155.2.10)
Host is up, received echo-reply ttl 63 (0.000027s latency).
Nmap scan report for shop.lab.test (10.155.2.20)
Host is up, received echo-reply ttl 63 (0.00023s latency).
Nmap scan report for db.lab.test (10.155.2.30)
Host is up, received echo-reply ttl 63 (0.000099s latency).
Nmap scan report for files.lab.test (10.155.2.40)
Host is up, received reset ttl 63 (0.000055s latency).
Nmap done: 256 IP addresses (5 hosts up) scanned in 4.54 seconds
```

`files` is up now, `received reset`: its firewall lets the SYN to port 22 through, nothing listens there, and the reset of a closed port proves a host just as a SYN-ACK does. The other four answered the echo request first.

On the same link as the hosts, the firewall stops nothing. Before the kernel sends a packet to an address on its own link, it asks for that address's MAC address with ARP, and a host answers ARP whatever its firewall says: an `inet` table filters IP, and ARP is not IP. `nmap` as root uses that on its own link. From `gw`, on the bridge:

```console runnable
$ sudo ip netns exec gw nmap -n -sn 10.155.2.0/24
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for 10.155.2.10
Host is up (0.000015s latency).
MAC Address: B6:AE:7C:FE:70:B1 (Unknown)
Nmap scan report for 10.155.2.20
Host is up (0.000031s latency).
MAC Address: 86:12:E8:46:48:2B (Unknown)
Nmap scan report for 10.155.2.30
Host is up (0.000015s latency).
MAC Address: 36:4C:5F:9E:1E:AD (Unknown)
Nmap scan report for 10.155.2.40
Host is up (0.000083s latency).
MAC Address: 1E:00:14:5B:9A:65 (Unknown)
Nmap scan report for 10.155.2.1
Host is up.
Nmap done: 256 IP addresses (5 hosts up) scanned in 1.89 seconds

$ sudo ip netns exec gw nmap -n -sn --reason 10.155.2.40
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for 10.155.2.40
Host is up, received arp-response (0.000030s latency).
MAC Address: 1E:00:14:5B:9A:65 (Unknown)
Nmap done: 1 IP address (1 host up) scanned in 0.07 seconds
```

All four hosts, `files` among them, with `arp-response` as the reason and each one's MAC address, and last `gw`'s own address on the bridge, `Host is up.` with no latency since `nmap` asked nobody. The name in brackets after a MAC address is the maker of the network card, looked up from the first half of the address, and these virtual cards have none. **`-n`** here is not about speed: `gw` has none of this folder's files, and *Fast and slow* shows what `nmap` does when the name server it finds cannot answer.

## Ports and their states

Without options, `nmap` scans the 1,000 TCP ports found open most often, from the list in `/usr/share/nmap/nmap-services`. As you, then as root:

```console runnable
$ sh scan.sh nmap web.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for web.lab.test (10.155.2.10)
Host is up (0.000047s latency).
Not shown: 998 closed tcp ports (conn-refused)
PORT   STATE SERVICE
22/tcp open  ssh
80/tcp open  http

Nmap done: 1 IP address (1 host up) scanned in 0.53 seconds

$ sudo sh scan.sh nmap web.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for web.lab.test (10.155.2.10)
Host is up (0.0000020s latency).
Not shown: 998 closed tcp ports (reset)
PORT   STATE SERVICE
22/tcp open  ssh
80/tcp open  http

Nmap done: 1 IP address (1 host up) scanned in 0.61 seconds
```

The same answer, found two ways. As you, `nmap` makes a **connect scan**, `-sT`: it asks the kernel to connect to each port, a connection that opens is an open port, which it closes at once, and a refusal is a closed port, `conn-refused`. As root it makes a **SYN scan**, `-sS`: it sends the first packet of a handshake itself and reads the answer, a SYN-ACK for open and a reset for closed. It never sends the last packet of the handshake, so the server's program never sees a connection, and scanning is faster. Packets of its own making need root:

```console runnable
$ sh scan.sh nmap -sS web.lab.test
You requested a scan type which requires root privileges.
QUITTING!
```

`nmap` sorts every port into one of six states. `db`'s firewall makes three of them on four ports, and `--reason` gives the packet behind each:

```console runnable
$ sudo sh scan.sh nmap -p 22,3306,5432,6379,8000 --reason db.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for db.lab.test (10.155.2.30)
Host is up, received echo-reply ttl 63 (0.000081s latency).

PORT     STATE    SERVICE    REASON
22/tcp   closed   ssh        reset ttl 63
3306/tcp closed   mysql      reset ttl 63
5432/tcp filtered postgresql admin-prohibited ttl 63
6379/tcp filtered redis      no-response
8000/tcp open     http-alt   syn-ack ttl 63

Nmap done: 1 IP address (1 host up) scanned in 1.84 seconds
```

| State | What it means | What came back, as root |
|---|---|---|
| `open` | a program accepts connections on the port | `syn-ack` |
| `closed` | the host answered, and nothing listens | `reset` |
| `filtered` | something kept the probe from the port | nothing, `no-response`, or an ICMP error such as `admin-prohibited` |
| `unfiltered` | only the ACK scan, below: the probe reached the host | `reset` |
| `open\|filtered` | UDP, below: open, or dropped | nothing |
| `closed\|filtered` | only a rare scan of its own, the idle scan | |

Port 3306 is `closed`, and the firewall sent that reset: `reject with tcp reset` answers just as a host with nothing listening does. `closed` proves only that a reset came back. Ports 5432 and 6379 are both `filtered`: the firewall rejected one with an ICMP error, and dropped the other without a word, so `nmap` sent the SYN again and waited before it gave up. As you, the reasons are what `connect` returns:

```console runnable
$ sh scan.sh nmap -p 22,3306,5432,6379,8000 --reason db.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for db.lab.test (10.155.2.30)
Host is up, received conn-refused (0.000037s latency).

PORT     STATE    SERVICE    REASON
22/tcp   closed   ssh        conn-refused
3306/tcp closed   mysql      conn-refused
5432/tcp filtered postgresql host-unreach
6379/tcp filtered redis      no-response
8000/tcp open     http-alt   syn-ack

Nmap done: 1 IP address (1 host up) scanned in 1.72 seconds
```

The kernel turns each ICMP error into one of a few error codes for `connect`, and *administratively prohibited* becomes `EHOSTUNREACH`, *No route to host*: `nmap` says `host-unreach`, about one port of a host that is plainly up.

A firewall that drops by default, as `shop`'s does, makes a host slow to scan:

```console runnable
$ sudo sh scan.sh nmap --reason shop.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for shop.lab.test (10.155.2.20)
Host is up, received echo-reply ttl 63 (0.00020s latency).
Not shown: 999 filtered tcp ports (no-response)
PORT    STATE SERVICE REASON
443/tcp open  https   syn-ack ttl 63

Nmap done: 1 IP address (1 host up) scanned in 5.18 seconds
```

999 ports `filtered`, each one asked again and waited for, and seconds where `web` took a fraction of one. **`-sA`**, the *ACK scan*, maps such a firewall without asking what is open: a host answers an ACK with a reset, open port or closed, so a reset means the probe got through, `unfiltered`, and silence means `filtered`:

```console runnable
$ sudo sh scan.sh nmap -sA -p 22,443 shop.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for shop.lab.test (10.155.2.20)
Host is up (0.00012s latency).

PORT    STATE      SERVICE
22/tcp  filtered   ssh
443/tcp unfiltered https

Nmap done: 1 IP address (1 host up) scanned in 1.79 seconds
```

## Choosing ports

**`-p`** takes ports and ranges, `-p 22,80` or `-p 1-1024`, and **`-p-`** means all of them, 1 to 65535. **`-F`** scans the 100 most common instead of the 1,000, and **`--top-ports N`** the N most common:

```console runnable
$ sudo sh scan.sh nmap --top-ports 10 db.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for db.lab.test (10.155.2.30)
Host is up (0.000047s latency).

PORT     STATE  SERVICE
21/tcp   closed ftp
22/tcp   closed ssh
23/tcp   closed telnet
25/tcp   closed smtp
80/tcp   closed http
110/tcp  closed pop3
139/tcp  closed netbios-ssn
443/tcp  closed https
445/tcp  closed microsoft-ds
3389/tcp closed ms-wbt-server

Nmap done: 1 IP address (1 host up) scanned in 0.61 seconds

$ sudo sh scan.sh nmap -F db.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for db.lab.test (10.155.2.30)
Host is up (0.0000040s latency).
Not shown: 98 closed tcp ports (reset)
PORT     STATE    SERVICE
5432/tcp filtered postgresql
8000/tcp open     http-alt

Nmap done: 1 IP address (1 host up) scanned in 0.61 seconds
```

The ten most common ports are the old services: FTP, SSH, telnet, mail, the web, Windows file sharing and remote desktop. With `-F`, port 6379, the one the firewall drops, is not scanned at all: Redis is not among the 100. A service on a port no list holds is found only by scanning every port:

```console runnable
$ sudo sh scan.sh nmap -Pn -p- files.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for files.lab.test (10.155.2.40)
Host is up (0.0000010s latency).
Not shown: 65532 closed tcp ports (reset)
PORT     STATE    SERVICE
80/tcp   filtered http
443/tcp  filtered https
8080/tcp open     http-proxy

Nmap done: 1 IP address (1 host up) scanned in 1.95 seconds
```

65,535 ports in under two seconds, because a closed port answers at once with a reset. The same scan through a firewall that drops would wait on almost every port.

## UDP

**`-sU`** scans UDP. There is no handshake: `nmap` sends a datagram, empty for most ports, and reads what comes back:

```console runnable
$ sudo sh scan.sh nmap -sU -p 53,9997,9998,9999 --reason db.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for db.lab.test (10.155.2.30)
Host is up, received echo-reply ttl 63 (0.00020s latency).

PORT     STATE         SERVICE    REASON
53/udp   closed        domain     port-unreach ttl 63
9997/udp closed        palace-6   port-unreach ttl 63
9998/udp open|filtered distinct32 no-response
9999/udp open          distinct   udp-response ttl 63

Nmap done: 1 IP address (1 host up) scanned in 1.90 seconds
```

An ICMP *port unreachable* means `closed`, a datagram back means `open`, and silence means `open|filtered`: a service that ignores an empty datagram and a firewall that drops it look the same, as with `nc -zu` in *Testing services by hand*. `status.py` answers anything, so 9999 is `open`; 9998 is the dropped port. Each `open|filtered` port is asked again and waited for, so a UDP scan of many ports is slow, and slower again against a host that limits its ICMP errors, as Linux does unless told not to. A UDP scan writes its own packets, so it needs root. `-sS -sU` scans both protocols at once, and `T:` and `U:` say which ports are which:

```console runnable
$ sh scan.sh nmap -sU -p 9999 db.lab.test
You requested a scan type which requires root privileges.
QUITTING!

$ sudo sh scan.sh nmap -sS -sU -p T:8000,U:9998,9999 db.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for db.lab.test (10.155.2.30)
Host is up (0.00015s latency).

PORT     STATE         SERVICE
8000/tcp open          http-alt
9998/udp open|filtered distinct32
9999/udp open          distinct

Nmap done: 1 IP address (1 host up) scanned in 1.93 seconds
```

## What is behind a port

The `SERVICE` column is a lookup, not a finding: it is the name `nmap-services` gives the port number. 8000 is `http-alt` and 9999 `distinct` because of these lines, whatever listens there:

```console runnable
$ grep -E '\s(8000/tcp|9999/udp)\s' /usr/share/nmap/nmap-services
http-alt	8000/tcp	0.009710	# irdmi | A common alternative http port | iRDMI
distinct	9999/udp	0.000330
```

**`-sV`**, *version detection*, finds out. It connects to each open port, waits for a greeting, sends probes from `/usr/share/nmap/nmap-service-probes`, and matches the answers against that file's patterns:

```console runnable
$ sh scan.sh nmap -sV -p 22,80 web.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for web.lab.test (10.155.2.10)
Host is up (0.00013s latency).

PORT   STATE SERVICE VERSION
22/tcp open  ssh     OpenSSH 9.6p1 Ubuntu 3ubuntu13 (Ubuntu Linux; protocol 2.0)
80/tcp open  http    SimpleHTTPServer 0.6 (Python 3.14.4)
Service Info: OS: Linux; CPE: cpe:/o:linux:linux_kernel

Service detection performed. Please report any incorrect results at https://nmap.org/submit/ .
Nmap done: 1 IP address (1 host up) scanned in 6.75 seconds
```

Port 80 is Python's web server: it said so in its `Server` header. Port 22 says it is OpenSSH 9.6p1 on Ubuntu, and it is `ncat` printing one line. `-sV` reports what a service says about itself, and the first line an SSH server sends, its *banner*, is whatever the server chooses to send. The `Service Info` line comes from that same banner. Behind TLS, `nmap` makes the TLS connection and asks again inside it:

```console runnable
$ sh scan.sh nmap -sV -p 443 shop.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for shop.lab.test (10.155.2.20)
Host is up (0.000011s latency).

PORT    STATE SERVICE  VERSION
443/tcp open  ssl/http SimpleHTTPServer 0.6 (Python 3.14.4)

Service detection performed. Please report any incorrect results at https://nmap.org/submit/ .
Nmap done: 1 IP address (1 host up) scanned in 12.87 seconds

$ sh scan.sh nmap -sV -p 8000 db.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for db.lab.test (10.155.2.30)
Host is up (0.000059s latency).

PORT     STATE SERVICE VERSION
8000/tcp open  http    SimpleHTTPServer 0.6 (Python 3.14.4)

Service detection performed. Please report any incorrect results at https://nmap.org/submit/ .
Nmap done: 1 IP address (1 host up) scanned in 6.70 seconds
```

`ssl/http`: TLS, and HTTP inside it, from the web server behind the `socat` front. And port 8000, `http-alt` by its number, is the same Python web server. `-sV` works with `-sU` too, and can turn `open|filtered` into `open` when a probe gets an answer, but it tries each of its UDP probes on each port and waits for each one: more than a minute for one port here. For one UDP service you know, asking it by hand, as in *Testing services by hand*, is quicker.

## Saving results

**`-oN FILE`** saves the normal output, with a first line that records the command and when it ran:

```console runnable
$ sh scan.sh nmap -p 80 -oN web80.txt web.lab.test > /dev/null; cat web80.txt
# Nmap 7.98 scan initiated Sat Oct 31 07:40:52 2026 as: nmap -p 80 -oN web80.txt web.lab.test
Nmap scan report for web.lab.test (10.155.2.10)
Host is up (0.00012s latency).

PORT   STATE SERVICE
80/tcp open  http

# Nmap done at Sat Oct 31 07:40:52 2026 -- 1 IP address (1 host up) scanned in 0.52 seconds
```

**`-oG FILE`** writes the *grepable* format, one line per host, made for `grep` and `awk`. Each port is seven fields between slashes: number, state, protocol, owner, service, RPC information and version:

```console runnable
$ sudo sh scan.sh nmap -p 22,80,443,8000,8080 -oG ports.gnmap 10.155.2.0/24 > /dev/null; cat ports.gnmap
# Nmap 7.98 scan initiated Sat Oct 31 07:40:52 2026 as: nmap -p 22,80,443,8000,8080 -oG ports.gnmap 10.155.2.0/24
Host: 10.155.2.1 (gw.lab.test)	Status: Up
Host: 10.155.2.1 (gw.lab.test)	Ports: 22/closed/tcp//ssh///, 80/closed/tcp//http///, 443/closed/tcp//https///, 8000/closed/tcp//http-alt///, 8080/closed/tcp//http-proxy///
Host: 10.155.2.10 (web.lab.test)	Status: Up
Host: 10.155.2.10 (web.lab.test)	Ports: 22/open/tcp//ssh///, 80/open/tcp//http///, 443/closed/tcp//https///, 8000/closed/tcp//http-alt///, 8080/closed/tcp//http-proxy///
Host: 10.155.2.20 (shop.lab.test)	Status: Up
Host: 10.155.2.20 (shop.lab.test)	Ports: 22/filtered/tcp//ssh///, 80/filtered/tcp//http///, 443/open/tcp//https///, 8000/filtered/tcp//http-alt///, 8080/filtered/tcp//http-proxy///
Host: 10.155.2.30 (db.lab.test)	Status: Up
Host: 10.155.2.30 (db.lab.test)	Ports: 22/closed/tcp//ssh///, 80/closed/tcp//http///, 443/closed/tcp//https///, 8000/open/tcp//http-alt///, 8080/closed/tcp//http-proxy///
# Nmap done at Sat Oct 31 07:40:57 2026 -- 256 IP addresses (4 hosts up) scanned in 5.21 seconds

$ grep '/open/' ports.gnmap | awk '{print $2}'
10.155.2.10
10.155.2.20
10.155.2.30

$ awk '/Ports:/ { for (i = 5; i <= NF; i++) if ($i ~ /\/open\//) { split($i, f, "/"); print $2, f[1], f[5] } }' ports.gnmap
10.155.2.10 22 ssh
10.155.2.10 80 http
10.155.2.20 443 https
10.155.2.30 8000 http-alt
```

The first lists the hosts with an open port, and the second each open port of each host, with its service name. **`-oX`** writes XML, for programs, and **`-oA NAME`** all three at once, `NAME.nmap`, `NAME.gnmap` and `NAME.xml`; `-oG -` writes to the terminal. When only the open ports matter, **`--open`** shows only those, and only the hosts that have one:

```console runnable
$ sudo sh scan.sh nmap --open 10.155.2.0/24
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:40 +0000
Nmap scan report for web.lab.test (10.155.2.10)
Host is up (0.000016s latency).
Not shown: 998 closed tcp ports (reset)
PORT   STATE SERVICE
22/tcp open  ssh
80/tcp open  http

Nmap scan report for shop.lab.test (10.155.2.20)
Host is up (0.00011s latency).
Not shown: 999 filtered tcp ports (no-response)
Some closed ports may be reported as filtered due to --defeat-rst-ratelimit
PORT    STATE SERVICE
443/tcp open  https

Nmap scan report for db.lab.test (10.155.2.30)
Host is up (0.0000030s latency).
Not shown: 998 closed tcp ports (reset), 1 filtered tcp port (admin-prohibited)
Some closed ports may be reported as filtered due to --defeat-rst-ratelimit
PORT     STATE SERVICE
8000/tcp open  http-alt

Nmap done: 256 IP addresses (4 hosts up) scanned in 8.70 seconds
```

`--open` also turns on **`--defeat-rst-ratelimit`**: `nmap` stops slowing down for hosts that limit how many resets they send, and a closed port whose reset did not come in time may be counted as filtered. Hence the note under two of the hosts; the open ports are what `--open` is for.

## Fast and slow

Dropped ports cost the most. A probe that gets no answer is sent again, since the probe or its answer may have been lost, and `nmap` sends its probes only as fast as answers come back. **`-v`**, *verbose*, adds a count of the packets to the last lines:

```console runnable
$ sudo sh scan.sh nmap -v shop.lab.test | tail -n 2
Nmap done: 1 IP address (1 host up) scanned in 5.17 seconds
           Raw packets sent: 2005 (88.196KB) | Rcvd: 4 (160B)
```

Over 2,000 packets sent for 1,000 ports, and 4 back: each dropped port was asked twice. `nmap` allows up to 10 retries for a port, and on a network that seems to lose nothing it uses one. **`-T4`**, the *aggressive* timing, lowers the longest wait for an answer and the most retries, to 6: limits that help on a slow or lossy network, and change nothing here. **`--max-retries 0`** asks each port once, and **`--min-rate N`** sends at least N probes a second, whatever comes back. The last line of each scan gives its time:

```console runnable
$ sudo sh scan.sh nmap -T4 shop.lab.test | tail -n 1
Nmap done: 1 IP address (1 host up) scanned in 5.16 seconds

$ sudo sh scan.sh nmap --max-retries 0 shop.lab.test | tail -n 1
Nmap done: 1 IP address (1 host up) scanned in 2.92 seconds

$ sudo sh scan.sh nmap --min-rate 5000 shop.lab.test | tail -n 1
Nmap done: 1 IP address (1 host up) scanned in 1.12 seconds
```

No retries and a high rate can miss a port whose probe or answer was lost, so they suit a network that loses nothing, as here. **`--host-timeout`** gives up on a host that takes too long, and says so:

```console runnable
$ sudo sh scan.sh nmap --host-timeout 2s shop.lab.test
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:41 +0000
Nmap scan report for shop.lab.test (10.155.2.20)
Host is up (0.00014s latency).
Skipping host shop.lab.test (10.155.2.20) due to host timeout
Nmap done: 1 IP address (1 host up) scanned in 2.65 seconds
```

Then the names. For every host that is up, `nmap` asks DNS for its name, with a resolver of its own that sends many questions at once to the name servers in `/etc/resolv.conf`. `dns.log` shows those questions:

```console runnable
$ tail -n 3 dns.log
10.155.1.2 asks for A shop.lab.test
10.155.1.2 asks for AAAA shop.lab.test
10.155.1.2 asks for PTR 20.2.155.10.in-addr.arpa
```

When the name server cannot be reached at all, each question costs a few seconds. When its host answers but nothing listens on port 53, `nmap` 7.98 never finishes: it prints *Starting Nmap* and waits for ever, using a whole CPU. Stop `dns.py` and see, with `timeout` to end it after five seconds:

```console runnable
$ sudo pkill -f '^python3 dns\.py'

$ timeout 5 sh scan.sh nmap -sn 10.155.2.10; echo "exit $?"
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:41 +0000
exit 124

$ sh scan.sh nmap -n -sn 10.155.2.10
Starting Nmap 7.98 ( https://nmap.org ) at 2026-10-31 07:41 +0000
Nmap scan report for 10.155.2.10
Host is up (0.000028s latency).
Nmap done: 1 IP address (1 host up) scanned in 0.00 seconds
```

Exit 124 is `timeout`'s: it ended `nmap`. In a terminal, `Ctrl-C` does the same. **`-n`** skips the names and works, and **`--system-dns`** asks through the system's resolver, which gives up at once on a port that refuses and after its timeouts on a server that is silent. A namespace made with `ip netns add` keeps the machine's `/etc/resolv.conf`, and the name server it names, often an address on the machine's own loopback, is out of the namespace's reach: run `nmap` there with `-n`.

## Cleaning up

`ip netns pids` lists the processes in a namespace. Stop the servers that are left, `dns.py` is stopped already, and delete the namespaces:

```console runnable
$ for n in scan gw web shop db files; do sudo ip netns pids $n | xargs -r sudo kill; done

$ sudo ip -all netns delete
```

## Mistakes

- **Scanning a network that is not yours.** A scan looks like the start of an attack, and it can break a network's rules or the law. Ask first, in writing.
- **Taking *Host seems down* for down.** A firewall can drop every discovery probe. Use `-Pn` for one host, `-PS` with ports the hosts answer for a range, or ARP from the same link.
- **Reading `closed` as no firewall.** `reject with tcp reset` answers just as a closed port does.
- **Believing the `SERVICE` column.** It is the usual name of the port number. `-sV` asks the service, and even then reports what the service claims.
- **Scanning as you and missing what root sees.** Without root, `nmap` makes connect scans only: no SYN scan, no UDP, and fewer reasons.
- **Running `nmap` in a namespace without `-n`.** With a name server it cannot reach, `nmap` 7.98 can hang after *Starting Nmap*; `-n` or `--system-dns` avoids it.
- **`-Pn` on a whole range.** Every address is scanned as a host, and every empty one costs a wait on each port.
- **Reaching for `-T4` against a firewall that drops.** On a fast network its shorter waits change nothing; the time goes to the second probe of each port and to a slow pace. `--max-retries 0` and `--min-rate` change those.
- **Trusting `-F` or the default 1,000 ports to find everything.** A service on an uncommon port is found only with `-p-`.

## Check yourself

```quiz
id: ns-filtered
question: "As root, `nmap --reason` shows `6379/tcp filtered redis no-response` and `5432/tcp filtered postgresql admin-prohibited`. What is the difference between the two ports?"
options:
  - "6379 has no program listening, and 5432 has one that refused the connection"
  - text: "Something dropped the probes to 6379 without an answer, and rejected the probe to 5432 with an ICMP error"
    correct: true
  - "6379 is open and slow, and 5432 is closed"
  - "The host was down while `nmap` scanned 6379"
explain: "Both are `filtered`: the probe never reached a program. `no-response` means nothing came back after the retries, a drop; `admin-prohibited` is the ICMP error a `reject` rule sends."
```

```quiz
id: ns-closed
question: "`nmap` shows `3306/tcp closed mysql`, with the reason `reset`. Does that prove no firewall stands in front of port 3306?"
options:
  - "Yes: a firewall makes a port filtered"
  - text: "No: a rule such as `reject with tcp reset` sends the same reset as a host with nothing listening"
    correct: true
  - "Yes: a reset can only come from the host's TCP stack"
  - "No: closed always means a firewall"
explain: "`closed` says only that a reset came back. A host with nothing on the port sends one, and so does a firewall told to reject with a reset."
```

```quiz
id: ns-down
question: "`nmap 10.0.0.7` says `Note: Host seems down`, and you know a web server runs there on port 8080. What do you try?"
options:
  - "`nmap -sn 10.0.0.7`"
  - text: "`nmap -Pn 10.0.0.7`, to skip discovery and scan it anyway"
    correct: true
  - "`nmap -F 10.0.0.7`"
  - "Nothing: the host is down"
explain: "Discovery sends ping, a SYN to 443, an ACK to 80 and a timestamp request, or as you connections to 80 and 443. A firewall that drops them all hides the host from discovery, and `-Pn` skips it."
```

```quiz
id: ns-unprivileged
question: "Without root, what does `nmap -sn` send to each address?"
options:
  - "An ICMP echo request, like `ping`"
  - "ARP requests"
  - text: "Connections to ports 80 and 443, made by the kernel as for any program"
    correct: true
  - "Nothing: without root it only lists the addresses"
explain: "Without root, `nmap` cannot build packets, so it asks the kernel to connect. A connection or a refusal on either port proves a host. As root it sends an echo request, a SYN to 443, an ACK to 80 and a timestamp request, or ARP on its own link."
```

```quiz
id: ns-service
question: "`nmap` shows `8080/tcp open http-proxy`. What does `http-proxy` tell you about the program on the port?"
options:
  - "It is a web proxy"
  - "It answered an HTTP request"
  - text: "Nothing: it is the name `nmap-services` gives port 8080, and `-sV` would ask the program"
    correct: true
  - "It is a proxy that `nmap` could not get through"
explain: "The `SERVICE` column comes from the port number alone. `-sV` sends probes and reads the answers; even then it reports what the program says about itself."
```

```quiz
id: ns-udp
question: "`nmap -sU` shows `9998/udp open|filtered`. What happened?"
options:
  - "A datagram came back from the port"
  - "An ICMP port unreachable came back"
  - text: "Nothing came back: an open service that ignored the empty datagram, or a firewall that dropped it"
    correct: true
  - "The host is down"
explain: "UDP has no handshake. An answer means open, an ICMP port unreachable closed, and silence can be either an open port or a dropped one."
```

```quiz
id: ns-hang
question: "In a network namespace, `sudo ip netns exec lab nmap -sn 10.0.0.0/24` prints `Starting Nmap` and then nothing, for minutes, using a whole CPU. What is the likely cause?"
options:
  - "The scan of 256 addresses is slow"
  - text: "Reverse DNS: the namespace cannot reach the name server in `/etc/resolv.conf`; `-n` skips it"
    correct: true
  - "`-sn` needs `-Pn` in a namespace"
  - "The namespace has no default route"
explain: "Without its own `resolv.conf`, the namespace has the machine's name server, which it usually cannot reach. `nmap` 7.98's resolver waits for ever when that address answers with *port unreachable*. `-n` skips the names; `--system-dns` uses the system's resolver."
```

```quiz
id: ns-slow
question: "A SYN scan of a host whose firewall drops all but one port takes 5 seconds on a fast network, and with `-T4` it takes 5 seconds too. Which change makes it faster?"
options:
  - "`-T4 --max-retries 6`"
  - text: "`--max-retries 0` or `--min-rate 5000`: no second probe to each dropped port, or a pace that does not wait for answers"
    correct: true
  - "`-sT`, the connect scan"
  - "`-Pn`, to skip discovery"
explain: "Each dropped port is asked again after no answer, and `nmap` paces its probes by the answers that come back. `-T4` shortens waits that are already short here. `--max-retries 0` sends one probe a port, and `--min-rate` sets a pace of its own; both can miss a port whose packets were lost."
```

```quiz
id: ns-arp
question: "From a router on the hosts' own link, `sudo nmap -sn` finds a host that drops every ping and every TCP probe. How?"
options:
  - text: "It asks for each address with ARP, which the host answers whatever its IP firewall says"
    correct: true
  - "Routers can see through firewalls"
  - "It falls back to `-Pn` on its own link"
  - "It uses the router's ARP cache only"
explain: "On its own link, root `nmap` sends ARP requests, and the kernel of every host there answers for its address. An `inet` firewall table filters IP, not ARP."
```

```command
id: ns-sn-cmd
question: "With `nmap`, find which hosts are up on `10.155.2.0/24`, without scanning their ports and without reverse DNS."
accept:
  - "nmap -sn -n 10.155.2.0/24"
  - "nmap -n -sn 10.155.2.0/24"
  - "sudo nmap -n -sn 10.155.2.0/24"
pattern: '^(?:sudo )?nmap (?:-sn -n|-n -sn) 10\.155\.2\.0/24$'
explain: "`-sn` stops after host discovery, and `-n` leaves out the reverse DNS questions for the hosts that are up."
```

```command
id: ns-pn-cmd
question: "Scan TCP port 8080 of `10.155.2.40`, a host that drops every discovery probe, without host discovery."
accept:
  - "nmap -Pn -p 8080 10.155.2.40"
  - "nmap -p 8080 -Pn 10.155.2.40"
  - "nmap -Pn -p8080 10.155.2.40"
pattern: '^(?:sudo )?nmap (?:-n )?(?:-Pn (?:-n )?-p ?8080|-p ?8080 (?:-n )?-Pn)(?: -n)? 10\.155\.2\.40$'
explain: "`-Pn` treats the host as up and scans it, and `-p 8080` scans that one port."
```

```command
id: ns-udp-cmd
question: "As root, scan UDP ports 53 and 9999 of `db.lab.test`, with the reason for each port's state."
accept:
  - "sudo nmap -sU -p 53,9999 --reason db.lab.test"
  - "sudo nmap -sU --reason -p 53,9999 db.lab.test"
  - "sudo nmap --reason -sU -p53,9999 db.lab.test"
pattern: '^sudo nmap (?=(?:.* )?-sU )(?=(?:.* )?-p ?53,9999 )(?=(?:.* )?--reason )(?:(?:-sU|-p ?53,9999|--reason|-n) ){3,4}db\.lab\.test$'
explain: "`-sU` scans UDP and needs root; `--reason` adds the packet behind each state: `udp-response`, `port-unreach`, or `no-response`."
```

```command
id: ns-sv-cmd
question: "Find out which program listens on TCP port 443 of `10.155.2.20` by asking it, not from the port's usual name."
accept:
  - "nmap -sV -p 443 10.155.2.20"
  - "nmap -p 443 -sV 10.155.2.20"
  - "nmap -sV -p443 10.155.2.20"
pattern: '^(?:sudo )?nmap (?:-n )?(?:-sV (?:-n )?-p ?443|-p ?443 (?:-n )?-sV)(?: -n)? 10\.155\.2\.20$'
explain: "`-sV` sends probes to the open port and matches the answers; on 443 it makes the TLS connection first and asks again inside it."
```

## Practice

```task
id: ns-hidden
title: Every host
goal: |
  Four hosts sit behind the router `hd-gw` on `10.155.12.0/24`, and some of them ignore ping. Find all four, and write their addresses, one per line, to `up.txt` in `~/lab/network-troubleshooting/tasks/hidden`: the hosts only, not `hd-gw`'s own `10.155.12.1`. You can scan from `hd-scan`, at `10.155.11.2`, or from `hd-gw` itself. There is no name server here: scan with `-n`.
setup: |
  for n in hd-scan hd-gw hd-a hd-b hd-c hd-d; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/hidden; mkdir -p $D; cd $D || exit 1; rm -f up.txt
  for n in hd-scan hd-gw hd-a hd-b hd-c hd-d; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0; sudo ip -n $n link set lo up; done
  sudo ip -n hd-scan link add eth0 type veth peer name eth0 netns hd-gw
  sudo ip -n hd-scan addr add 10.155.11.2/24 dev eth0; sudo ip -n hd-gw addr add 10.155.11.1/24 dev eth0
  sudo ip -n hd-scan link set eth0 up; sudo ip -n hd-gw link set eth0 up; sudo ip -n hd-scan route add default via 10.155.11.1
  sudo ip netns exec hd-gw sysctl -q -w net.ipv4.ip_forward=1
  sudo ip -n hd-gw link add br0 type bridge; sudo ip -n hd-gw addr add 10.155.12.1/24 dev br0; sudo ip -n hd-gw link set br0 up
  for h in a:11 b:23 c:37 d:52; do
    sudo ip -n hd-gw link add v-${h%:*} type veth peer name eth0 netns hd-${h%:*}; sudo ip -n hd-gw link set v-${h%:*} master br0 up
    sudo ip -n hd-${h%:*} addr add 10.155.12.${h#*:}/24 dev eth0; sudo ip -n hd-${h%:*} link set eth0 up; sudo ip -n hd-${h%:*} route add default via 10.155.12.1
  done
  printf 'table inet fw {\n  chain input {\n    type filter hook input priority 0;\n    icmp type { echo-request, timestamp-request } drop\n    tcp dport { 80, 443 } drop\n  }\n}\n' | sudo ip netns exec hd-c nft -f -
  printf 'table inet fw {\n  chain input {\n    type filter hook input priority 0; policy drop;\n    iif lo accept\n    ct state established,related accept\n    tcp dport 3389 accept\n  }\n}\n' | sudo ip netns exec hd-d nft -f -
  sudo setsid -f ip netns exec hd-c ncat -l -k 10.155.12.37 22 --sh-exec 'echo SSH-2.0-OpenSSH_9.6p1; sleep 2' < /dev/null > /dev/null 2>&1
hints:
  - '`sudo ip netns exec hd-scan nmap -n -sn 10.155.12.0/24` finds only the hosts that answer ping or ports 80 and 443. The others drop those probes.'
  - 'Discovery with other ports, such as `-PS22,3389`, finds hosts that answer those. Or scan from `hd-gw`, on the hosts'' own link: root `nmap` asks there with ARP, which every host answers.'
  - '`cd ~/lab/network-troubleshooting/tasks/hidden; sudo ip netns exec hd-gw nmap -n -sn -oG - 10.155.12.0/24 | awk ''/Status: Up/ {print $2}'' | grep -vx 10.155.12.1 > up.txt`.'
checks:
  - name: up.txt lists the four hosts, and nothing else
    run: |
      f=/home/learner/lab/network-troubleshooting/tasks/hidden/up.txt
      [ -f "$f" ] || { echo "no up.txt"; exit 0; }
      tr -d ' \t\r' < "$f" | grep . | sort -t . -k 4,4n | paste -sd ' '
    expect: "10.155.12.11 10.155.12.23 10.155.12.37 10.155.12.52"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/hidden
  sudo ip netns exec hd-gw nmap -n -sn -oG - 10.155.12.0/24 | awk '/Status: Up/ {print $2}' | grep -vx 10.155.12.1 > up.txt
```

```task
id: ns-moved
title: The service that moved
goal: |
  The inventory web service on `mv-srv`, at `10.155.21.1`, moved to a new TCP port, and nobody wrote down which. Find it from the namespace `mv-scan`, and save its page `/` to `page.txt` in `~/lab/network-troubleshooting/tasks/moved`: the page alone, without headers. There is no name server here: scan with `-n`.
setup: |
  for n in mv-scan mv-srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/moved; mkdir -p $D; cd $D || exit 1; rm -f page.txt
  for n in mv-scan mv-srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n mv-scan link add eth0 type veth peer name eth0 netns mv-srv
  sudo ip -n mv-scan addr add 10.155.21.2/24 dev eth0; sudo ip -n mv-srv addr add 10.155.21.1/24 dev eth0
  sudo ip -n mv-scan link set eth0 up; sudo ip -n mv-srv link set eth0 up
  cat > inventory.py <<'EOF'
  import sys
  from http.server import BaseHTTPRequestHandler, HTTPServer
  class Handler(BaseHTTPRequestHandler):
      def do_GET(self):
          data = b"inventory: 12 items, last count 2026-10-30\n" if self.path == "/" else b"no such page\n"
          self.send_response(200 if self.path == "/" else 404)
          self.send_header("Content-Length", str(len(data)))
          self.end_headers()
          self.wfile.write(data)
      def log_message(self, *args):
          pass
  HTTPServer((sys.argv[1], int(sys.argv[2])), Handler).serve_forever()
  EOF
  sudo setsid -f ip netns exec mv-srv python3 inventory.py 10.155.21.1 24180 < /dev/null > /dev/null 2>&1
  sudo setsid -f ip netns exec mv-srv ncat -l -k 10.155.21.1 21022 --sh-exec 'echo SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13; sleep 2' < /dev/null > /dev/null 2>&1
  sudo setsid -f ip netns exec mv-srv ncat -l -k 10.155.21.1 26021 --sh-exec 'echo "220 (vsFTPd 3.0.5)"; sleep 2' < /dev/null > /dev/null 2>&1
  i=0; until [ "$(sudo ip netns exec mv-srv ss -Htln | wc -l)" -ge 3 ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  rm -f inventory.py
hints:
  - 'The default scan covers the 1,000 most common ports, and the new port is not among them: `-p-` scans all 65,535.'
  - 'More than one port is open. `-sV` asks each one what it is; the web service says `http`.'
  - '`cd ~/lab/network-troubleshooting/tasks/moved; sudo ip netns exec mv-scan nmap -n -p- -sV 10.155.21.1` shows the ports; then `sudo ip netns exec mv-scan curl -s http://10.155.21.1:PORT/ > page.txt` with the `http` one.'
checks:
  - name: page.txt holds the inventory page, alone
    run: |
      cat /home/learner/lab/network-troubleshooting/tasks/moved/page.txt
    expect: "inventory: 12 items, last count 2026-10-30"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/moved
  p=$(sudo ip netns exec mv-scan nmap -n -p- -sV -oG - 10.155.21.1 | grep -o '[0-9]*/open/tcp//http/' | cut -d / -f 1)
  sudo ip netns exec mv-scan curl -s http://10.155.21.1:$p/ > page.txt
```

```task
id: ns-dropped
title: The ports the firewall drops
goal: |
  The firewall on `dr-srv`, at `10.155.31.1`, stops some of the TCP ports from 1 to 1024: it drops some without an answer, and rejects others. Scan from the namespace `dr-scan`, and write the ports it *drops*, in increasing order and separated by commas, such as `7,9,13`, to `dropped.txt` in `~/lab/network-troubleshooting/tasks/dropped`. There is no name server here: scan with `-n`.
setup: |
  for n in dr-scan dr-srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/dropped; mkdir -p $D; cd $D || exit 1; rm -f dropped.txt
  for n in dr-scan dr-srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0; sudo ip -n $n link set lo up; done
  sudo ip -n dr-scan link add eth0 type veth peer name eth0 netns dr-srv
  sudo ip -n dr-scan addr add 10.155.31.2/24 dev eth0; sudo ip -n dr-srv addr add 10.155.31.1/24 dev eth0
  sudo ip -n dr-scan link set eth0 up; sudo ip -n dr-srv link set eth0 up
  printf 'table inet fw {\n  chain input {\n    type filter hook input priority 0;\n    tcp dport { 23, 135, 445 } drop\n    tcp dport { 25, 139 } reject with icmpx admin-prohibited\n    tcp dport 111 reject with tcp reset\n  }\n}\n' | sudo ip netns exec dr-srv nft -f -
  sudo setsid -f ip netns exec dr-srv ncat -l -k 10.155.31.1 22 --sh-exec 'echo SSH-2.0-OpenSSH_9.6p1; sleep 2' < /dev/null > /dev/null 2>&1
  sudo setsid -f ip netns exec dr-srv ncat -l -k 10.155.31.1 80 --sh-exec 'printf "HTTP/1.0 200 OK\r\n\r\nok\n"' < /dev/null > /dev/null 2>&1
hints:
  - 'A dropped port and a rejected one are both `filtered`. `--reason` tells them apart: `no-response` for a drop, an ICMP error such as `admin-prohibited` for a reject.'
  - '`sudo ip netns exec dr-scan nmap -n -p 1-1024 --reason 10.155.31.1` lists each filtered port with its reason; `awk` picks the lines whose fourth field is `no-response`.'
  - '`cd ~/lab/network-troubleshooting/tasks/dropped; sudo ip netns exec dr-scan nmap -n -p 1-1024 --reason 10.155.31.1 | awk ''$4 == "no-response" {print $1}'' | cut -d / -f 1 | paste -sd , > dropped.txt`.'
checks:
  - name: dropped.txt lists the dropped ports, and only those
    run: |
      f=/home/learner/lab/network-troubleshooting/tasks/dropped/dropped.txt
      [ -f "$f" ] || { echo "no dropped.txt"; exit 0; }
      tr -d ' \t\r\n' < "$f"
    expect: "23,135,445"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/dropped
  sudo ip netns exec dr-scan nmap -n -p 1-1024 --reason 10.155.31.1 | awk '$4 == "no-response" {print $1}' | cut -d / -f 1 | paste -sd , > dropped.txt
```
