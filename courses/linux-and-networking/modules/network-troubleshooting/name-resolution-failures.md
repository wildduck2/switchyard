---
id: name-resolution-failures
title: "Name resolution failures"
summary: "Find where a name lookup goes wrong: what each DNS status means and what programs print for it, a name server that is silent or refuses, a stale line in `/etc/hosts`, a broken `hosts:` line in `/etc/nsswitch.conf`, a search list that picks the wrong host, and the lookups that work but take seconds."
minutes: 50
objectives:
  - Ask the whole lookup with `getent`, each source alone with `getent -s`, and DNS alone with `dig` and `host`, and find the fault where they disagree
  - Tell NXDOMAIN, NODATA, SERVFAIL and REFUSED apart in `dig`'s header, and say which message a program prints for each
  - Find a stale `/etc/hosts` entry and a broken `hosts:` line in `/etc/nsswitch.conf`
  - Explain how `search` and `ndots` in `/etc/resolv.conf` turn a short name into the questions sent, and when they pick the wrong host
  - Find what makes a lookup slow, a silent name server or an unanswered AAAA question, and fix it
sources:
  - title: "resolv.conf(5)"
    url: https://man7.org/linux/man-pages/man5/resolv.conf.5.html
  - title: "nsswitch.conf(5)"
    url: https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html
  - title: "hosts(5)"
    url: https://man7.org/linux/man-pages/man5/hosts.5.html
  - title: "getent(1)"
    url: https://man7.org/linux/man-pages/man1/getent.1.html
  - title: "getaddrinfo(3)"
    url: https://man7.org/linux/man-pages/man3/getaddrinfo.3.html
  - title: "BIND 9 manual pages: dig and host"
    url: https://bind9.readthedocs.io/en/latest/manpages.html
resources:
  - title: "RFC 2308: Negative Caching of DNS Queries"
    url: https://www.rfc-editor.org/rfc/rfc2308
    kind: reference
    note: "The RFC that names the two negative answers, NXDOMAIN for a name that does not exist and NODATA for a name with no record of the type asked, and says how long they may be cached."
  - title: "RFC 8499: DNS Terminology"
    url: https://www.rfc-editor.org/rfc/rfc8499
    kind: reference
    note: "What resolver, stub resolver, recursive and authoritative mean, with the response codes, in one place."
  - title: "IANA: DNS RCODEs"
    url: https://www.iana.org/assignments/dns-parameters/dns-parameters.xhtml
    kind: reference
    note: "The registry of DNS parameters: the RCODEs table lists every status `dig` can print, with the RFC that defines it."
---

## Where a lookup goes

A program that connects to a name calls `getaddrinfo` in the C library, and the library follows a path: the `hosts:` line of **`/etc/nsswitch.conf`** names the sources and their order, usually `files dns`; `files` is **`/etc/hosts`**; `dns` reads **`/etc/resolv.conf`** for the name servers, the search list and the options, and asks the servers. A name can go wrong at any step, and each tool below asks a different part of the path:

| Tool | Asks |
|---|---|
| `getent ahosts NAME` | The whole path, as programs do: `nsswitch.conf`, then each source in its order |
| `getent -s files hosts NAME` | `/etc/hosts` alone |
| `getent -s dns hosts NAME` | DNS alone, through the C library and `resolv.conf`, search list included |
| `dig NAME`, `host NAME` | DNS alone, with a client of their own: the servers in `resolv.conf`, and nothing else from the path |

The method is to ask the whole path, then the parts. When `getent` and `dig` disagree, the fault is in the part only one of them reads. *Hostnames and local names* showed `getent`, `/etc/hosts` and the order of the sources; this lesson breaks each part, and reads what the failure looks like.

## The lab

A client namespace, `cl`, at `10.156.1.2`, and one namespace, `srv`, that holds every server at an address of its own: the name server at `10.156.1.53`, a second one at `.54` that a firewall makes silent, a third address, `.55`, with nothing listening on port 53, and two web servers, the old one at `.9` and the new one at `.10`.

```console runnable
$ mkdir -p ~/lab/network-troubleshooting/names; cd ~/lab/network-troubleshooting/names
```

The name server reads its names from a file. It serves the domain `test`, and refuses every other name, as a server that is not a full resolver does:

```sh runnable
cat > dns.py <<'EOF'
# dns.py ADDRESS ZONE: a stand-in for a DNS server. It answers for the names
# under test from the file ZONE, lines of NAME TYPE VALUE: TYPE is A, AAAA or
# MX, SERVFAIL to fail every question for the name, or DROP to ignore its
# questions of type VALUE. Other names under test do not exist, NXDOMAIN, and
# it refuses names outside test, REFUSED. It prints each question and answer.
import socket, struct, sys

zone = {}
for line in open(sys.argv[2]):
    name, rtype, value = line.split()
    zone.setdefault(name, []).append((rtype, value))
types = {1: "A", 12: "PTR", 15: "MX", 28: "AAAA"}
rcodes = {0: "NOERROR", 2: "SERVFAIL", 3: "NXDOMAIN", 5: "REFUSED"}

def rdata(rtype, value):
    if rtype == "MX":
        return b"\0\x0a" + b"".join(bytes([len(label)]) + label.encode() for label in value.split(".")) + b"\0"
    return socket.inet_pton(socket.AF_INET if rtype == "A" else socket.AF_INET6, value)

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind((sys.argv[1], 53))
while True:
    query, peer = s.recvfrom(512)
    labels, i = [], 12
    while query[i]:
        labels.append(query[i + 1:i + 1 + query[i]].decode())
        i += 1 + query[i]
    name = ".".join(labels).lower()
    code = struct.unpack(">H", query[i + 1:i + 3])[0]
    qtype = types.get(code, str(code))
    records = zone.get(name, [])
    if ("DROP", qtype) in records:
        print(peer[0], "asks for", qtype, name + ": no answer", flush=True)
        continue
    if name.split(".")[-1] == "test":
        rcode = 2 if ("SERVFAIL", "-") in records else 0 if records else 3
    else:
        rcode = 5
    answers = [rdata(t, v) for t, v in records if t == qtype] if rcode == 0 else []
    print(peer[0], "asks for", qtype, name + ":", rcodes[rcode] + ",", len(answers), "answer" if len(answers) == 1 else "answers", flush=True)
    header = query[:2] + struct.pack(">HHHHH", 0x8180 | rcode, 1, len(answers), 0, 0)
    body = b"".join(b"\xc0\x0c" + struct.pack(">HHIH", code, 1, 60, len(a)) + a for a in answers)
    s.sendto(header + query[12:i + 5] + body, peer)
EOF
```

`0x8180` is the header's flags: an answer, to a question that asked for recursion, from a server that offers it. The status goes in the last four bits. The names:

```sh runnable
cat > zone <<'EOF'
web.lab.test A 10.156.1.10
db.lab.test A 10.156.1.20
lab.test MX mail.lab.test
mail.lab.test A 10.156.1.25
queue.lab.test SERVFAIL -
slow6.lab.test A 10.156.1.10
slow6.lab.test DROP AAAA
web.corp.test A 10.156.1.9
EOF
```

`lab.test` itself has a mail server and no address; `queue.lab.test` fails, as a name does when the servers for it are down; `slow6.lab.test` has an address, and its AAAA questions go unanswered; `web.corp.test`, in another domain, is the old web server. The network:

```sh runnable
cat > lab.sh <<'EOF'
# lab.sh: builds the client cl and the server srv, which holds the name
# servers and the web servers at their addresses
for n in cl srv; do
  sudo ip netns add $n
  sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0
  sudo ip -n $n link set lo up
done
sudo ip -n cl link add eth0 type veth peer name eth0 netns srv
sudo ip -n cl addr add 10.156.1.2/24 dev eth0
for a in 9 10 20 53 54 55; do sudo ip -n srv addr add 10.156.1.$a/24 dev eth0; done
sudo ip -n cl link set eth0 up; sudo ip -n srv link set eth0 up
printf 'table inet fw {\n  chain input {\n    type filter hook input priority 0;\n    ip daddr 10.156.1.54 udp dport 53 drop\n  }\n}\n' | sudo ip netns exec srv nft -f -
mkdir -p old new; echo 'web: the old server, retired in September' > old/index.html; echo 'web: the new server' > new/index.html
sudo setsid -f ip netns exec srv python3 dns.py 10.156.1.53 zone < /dev/null > dns.log 2>&1
sudo setsid -f ip netns exec srv python3 -m http.server 80 --bind 10.156.1.9 --directory old < /dev/null > /dev/null 2>&1
sudo setsid -f ip netns exec srv python3 -m http.server 80 --bind 10.156.1.10 --directory new < /dev/null > /dev/null 2>&1
i=0; until [ "$(sudo ip netns exec srv ss -Hltun | wc -l)" -ge 3 ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
EOF
```

The last line waits, five seconds at most, until the three servers listen.

Last, the client's three files and `cl.sh`, which runs a command in `cl` with them mounted over the ones in `/etc`, as you, the way `scan.sh` did in *Scanning with nmap*. Every change below is to these files in the folder, and the machine's own stay as they are. The `nsswitch.conf` has the lines for accounts and groups too, which `cl.sh` needs to run the command as you:

```sh runnable
printf 'nameserver 10.156.1.53\n' > resolv.conf
printf '127.0.0.1 localhost\n' > hosts
printf 'passwd: files\ngroup: files\nhosts: files dns\n' > nsswitch.conf
cat > cl.sh <<'EOF'
# cl.sh COMMAND...: runs COMMAND in the namespace cl, as you, with this
# folder's resolv.conf, hosts and nsswitch.conf mounted over the ones in /etc
cd "$(dirname "$0")" || exit 1
exec sudo ip netns exec cl sh -c 'for f in resolv.conf hosts nsswitch.conf; do mount --bind $f /etc/$f; done; exec setpriv --reuid="$SUDO_UID" --regid="$SUDO_GID" --init-groups --reset-env "$@"' sh "$@"
EOF
```

```console runnable
$ sh lab.sh

$ sh cl.sh getent ahosts web.lab.test
10.156.1.10     STREAM web.lab.test
10.156.1.10     DGRAM
10.156.1.10     RAW

$ sh cl.sh curl -s http://web.lab.test/
web: the new server
```

## What the server answered

`dig` prints the whole answer, and its header says how it went:

```console runnable
$ sh cl.sh dig web.lab.test

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> web.lab.test
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 64552
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 0

;; QUESTION SECTION:
;web.lab.test.			IN	A

;; ANSWER SECTION:
web.lab.test.		60	IN	A	10.156.1.10

;; Query time: 0 msec
;; SERVER: 10.156.1.53#53(10.156.1.53) (UDP)
;; WHEN: Sat Oct 31 08:01:40 UTC 2026
;; MSG SIZE  rcvd: 46
```

The line with **`status:`** is the answer's *response code*, here **`NOERROR`**. `flags` are the header's flags: `qr`, an answer; `rd`, recursion was asked for; `ra`, the server offers it. Then the count of records in each section: one answer. Each answer line is the name, the time in seconds a resolver may keep it, `60`, the class `IN`, the type `A` and the address. `SERVER` says which server answered, the first one in `/etc/resolv.conf`, and over which protocol. `host` gives the same answer in a line, and with `-t A` it asks for one type alone:

```console runnable
$ sh cl.sh host -t A web.lab.test
web.lab.test has address 10.156.1.10

$ sh cl.sh host -t A nosuch.lab.test
Host nosuch.lab.test not found: 3(NXDOMAIN)

$ sh cl.sh host -t A lab.test
lab.test has no A record

$ sh cl.sh host -t A queue.lab.test
Host queue.lab.test not found: 2(SERVFAIL)

$ sh cl.sh host -t A example.org
Host example.org not found: 5(REFUSED)

$ sh cl.sh dig +noall +answer lab.test MX
lab.test.		60	IN	MX	10 mail.lab.test.
```

| Status | Means | Look at |
|---|---|---|
| `NOERROR`, with answers | Found | |
| `NOERROR`, no answer: *NODATA* | The name exists, and has no record of the type asked: `lab.test` has a mail server and no address | Ask for other types; the record may be missing |
| `NXDOMAIN` | The name does not exist | The spelling, the domain, and whether the record was ever made |
| `SERVFAIL` | The server could not find out: the servers for the name are down, or the answer failed a check | The server, and the servers behind it |
| `REFUSED` | The server will not answer this question, for this client or for this name | Whether `resolv.conf` names the right server |

`+noall +answer` prints the answer section alone. `+short` prints only the data, and that hides the status:

```console runnable
$ for n in web.lab.test lab.test nosuch.lab.test queue.lab.test; do echo "$n: [$(sh cl.sh dig +short $n)]"; done
web.lab.test: [10.156.1.10]
lab.test: []
nosuch.lab.test: []
queue.lab.test: []

$ sh cl.sh dig +short queue.lab.test; echo "exit $?"
exit 0
```

Nothing for three different statuses, and exit status 0: `dig` got an answer, whatever it said. In a failure, run `dig` without `+short`.

## What programs say

Programs do not print the DNS status. They get an error from `getaddrinfo`, and print its text:

```console runnable
$ for n in web.lab.test lab.test nosuch.lab.test queue.lab.test example.org; do sh cl.sh ping -c 1 -W 1 $n 2>&1 | head -n 1; done
PING web.lab.test (10.156.1.10) 56(84) bytes of data.
ping: lab.test: No address associated with hostname
ping: nosuch.lab.test: Name or service not known
ping: queue.lab.test: Temporary failure in name resolution
ping: example.org: Temporary failure in name resolution

$ for n in web.lab.test lab.test nosuch.lab.test queue.lab.test example.org; do sh cl.sh curl -sS http://$n/; done
web: the new server
curl: (6) Could not resolve host: lab.test
curl: (6) Could not resolve host: nosuch.lab.test
curl: (6) Could not resolve host: queue.lab.test
curl: (6) Could not resolve host: example.org

$ for n in web.lab.test lab.test nosuch.lab.test queue.lab.test example.org; do sh cl.sh getent ahosts $n > /dev/null; echo "$n: $?"; done
web.lab.test: 0
lab.test: 2
nosuch.lab.test: 2
queue.lab.test: 2
example.org: 2
```

| A program says | `getaddrinfo` error | From |
|---|---|---|
| `Name or service not known` | `EAI_NONAME` | NXDOMAIN, or no source had the name |
| `No address associated with hostname` | `EAI_NODATA` | NODATA: the name exists, with no address |
| `Temporary failure in name resolution` | `EAI_AGAIN` | SERVFAIL, REFUSED, or no server answered |
| `System error` | `EAI_SYSTEM` | Something else failed, such as a source in `nsswitch.conf` that cannot be loaded, below |

`ping` passes the error's text on, and that tells *does not exist* from *could not find out*. `curl` says `Could not resolve host` for all four, and `getent` exits with 2 for all four. *Temporary failure* is the one to read twice: the name may well exist, and the fault is the server or the way to it.

## /etc/hosts comes first

The machine was moved, and an old line in `/etc/hosts` still points at its old address:

```console runnable
$ printf '10.156.1.9 web.lab.test web\n' >> hosts

$ sh cl.sh curl -s http://web.lab.test/
web: the old server, retired in September

$ sh cl.sh getent ahosts web.lab.test
10.156.1.9      STREAM web.lab.test
10.156.1.9      DGRAM
10.156.1.9      RAW

$ sh cl.sh dig +short web.lab.test
10.156.1.10
```

The program and `getent` say `.9`, and DNS says `.10`. The part only `getent` reads is the files, and asking each source alone says which one answered:

```console runnable
$ sh cl.sh getent -s files hosts web.lab.test
10.156.1.9      web.lab.test web

$ sh cl.sh getent -s dns hosts web.lab.test
10.156.1.10     web.lab.test

$ grep -n 'web\.lab\.test' hosts
2:10.156.1.9 web.lab.test web
```

`hosts: files dns` asks the file first, and a name found there never goes to DNS: the stale line wins, with no error anywhere. A second line for the same name does not help, since a program connects to the first address:

```console runnable
$ printf '10.156.1.10 web.lab.test\n' >> hosts

$ sh cl.sh getent ahostsv4 web.lab.test
10.156.1.9      STREAM web.lab.test
10.156.1.9      DGRAM
10.156.1.9      RAW
10.156.1.10     STREAM
10.156.1.10     DGRAM
10.156.1.10     RAW

$ sh cl.sh curl -s http://web.lab.test/
web: the old server, retired in September
```

`multi on` in `/etc/host.conf` returns every line for the name, in the file's order, and `curl` takes the first. Delete both lines, and the name goes to DNS again:

```console runnable
$ sed -i '/web\.lab\.test/d' hosts

$ sh cl.sh curl -s http://web.lab.test/
web: the new server
```

## The hosts: line

`nsswitch.conf` decides whether DNS is asked at all. Without `dns` on the `hosts:` line, every name not in `/etc/hosts` fails, while `dig` still works:

```console runnable
$ printf 'passwd: files\ngroup: files\nhosts: files\n' > nsswitch.conf

$ sh cl.sh ping -c 1 -W 1 web.lab.test
ping: web.lab.test: Name or service not known

$ sh cl.sh dig +short web.lab.test
10.156.1.10

$ sh cl.sh getent -s dns hosts web.lab.test
10.156.1.10     web.lab.test
```

`Name or service not known`, the message of a name that does not exist, for a name DNS has. `dig` never reads `nsswitch.conf`, and `getent -s dns` asks DNS whatever the line says: when both find the name and programs do not, the `hosts:` line is the fault. Each word on the line is the name of a library, `libnss_NAME`, and a misspelled one cannot be loaded:

```console runnable
$ printf 'passwd: files\ngroup: files\nhosts: files dsn\n' > nsswitch.conf

$ sh cl.sh ping -c 1 -W 1 web.lab.test
ping: web.lab.test: System error

$ printf 'passwd: files\ngroup: files\nhosts: files dns\n' > nsswitch.conf
```

`System error`, with nothing about which source. A name that fails only in programs, with a message that is not about DNS, sends you to the `hosts:` line.

## The search list

A short name such as `web` is not a full name, and the resolver makes full names of it from the **`search`** line of `resolv.conf`, trying each domain in turn. Two domains, the old one first, as a machine that moved between networks may have:

```console runnable
$ printf 'nameserver 10.156.1.53\nsearch corp.test lab.test\n' > resolv.conf

$ sh cl.sh curl -s http://web/
web: the old server, retired in September

$ sh cl.sh getent ahosts web | head -n 1
10.156.1.9      STREAM web.corp.test

$ tail -n 1 dns.log
10.156.1.2 asks for A web.corp.test: NOERROR, 1 answer
```

The old server. `web.corp.test` exists, so the first domain wins and `lab.test` is never tried. A name that the first domain does not have goes on to the next:

```console runnable
$ sh cl.sh getent ahosts db | head -n 1
10.156.1.20     STREAM db.lab.test

$ tail -n 2 dns.log
10.156.1.2 asks for A db.corp.test: NXDOMAIN, 0 answers
10.156.1.2 asks for A db.lab.test: NOERROR, 1 answer

$ sh cl.sh getent ahosts nosuch; echo "exit $?"
exit 2

$ tail -n 4 dns.log
10.156.1.2 asks for A nosuch.corp.test: NXDOMAIN, 0 answers
10.156.1.2 asks for A nosuch.lab.test: NXDOMAIN, 0 answers
10.156.1.2 asks for A nosuch: REFUSED, 0 answers
10.156.1.2 asks for A nosuch: REFUSED, 0 answers
```

`dns.log` shows the questions `getent` sent, an `A` question for each name it tried: the client has no IPv6 address, so `getaddrinfo` asks for IPv4 alone. A name found nowhere costs a question for each domain, and one more for the name as it was typed, `nosuch`, here refused twice, once for each of the two attempts. `dig` leaves the search list out unless told with `+search`:

```console runnable
$ sh cl.sh dig +short web; echo "exit $?"
exit 0

$ sh cl.sh dig +short +search web
10.156.1.9
```

When the search list is tried first is set by **`ndots`**, 1 by default: a name with fewer dots than `ndots` gets the search list first, and a name with that many or more is tried as it is first. `web.lab.test` has two dots and went straight to DNS above. Kubernetes sets `ndots:5` in its pods, so that short service names work, and every ordinary name pays for it:

```console runnable
$ printf 'nameserver 10.156.1.53\nsearch corp.test lab.test\noptions ndots:5\n' > resolv.conf

$ sh cl.sh getent ahosts web.lab.test > /dev/null; tail -n 3 dns.log
10.156.1.2 asks for A web.lab.test.corp.test: NXDOMAIN, 0 answers
10.156.1.2 asks for A web.lab.test.lab.test: NXDOMAIN, 0 answers
10.156.1.2 asks for A web.lab.test: NOERROR, 1 answer
```

Two questions for names that do not exist before the real one. A name that ends with a dot is *absolute*: it is the full name, and the search list is never tried:

```console runnable
$ sh cl.sh getent ahosts web.lab.test. > /dev/null; tail -n 1 dns.log
10.156.1.2 asks for A web.lab.test: NOERROR, 1 answer

$ printf 'nameserver 10.156.1.53\n' > resolv.conf
```

## Slow lookups

A lookup that works and takes seconds makes every connection slow, and nothing prints an error. The first cause is a name server that does not answer. `resolv.conf` can list up to three, and the resolver asks them in order, waiting **`timeout`** seconds, 5 by default, for each, and goes through the list **`attempts`** times, 2 by default. A silent server first, and the working one second:

```console runnable
$ printf 'nameserver 10.156.1.54\nnameserver 10.156.1.53\n' > resolv.conf

$ time sh cl.sh getent ahosts web.lab.test
10.156.1.10     STREAM web.lab.test
10.156.1.10     DGRAM
10.156.1.10     RAW

real	0m5.021s
user	0m0.003s
sys	0m0.004s

$ sh cl.sh dig +tries=1 web.lab.test
;; communications error to 10.156.1.54#53: timed out

; <<>> DiG 9.20.24-1ubuntu0.3-Ubuntu <<>> +tries=1 web.lab.test
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 6732
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 0

;; QUESTION SECTION:
;web.lab.test.			IN	A

;; ANSWER SECTION:
web.lab.test.		60	IN	A	10.156.1.10

;; Query time: 0 msec
;; SERVER: 10.156.1.53#53(10.156.1.53) (UDP)
;; WHEN: Sat Oct 31 08:01:58 UTC 2026
;; MSG SIZE  rcvd: 46
```

Five seconds, and then the answer from the second server. `dig` names the server that failed: `timed out`, on `10.156.1.54`. `dig` tries each server three times unless told otherwise, so `+tries=1` keeps its wait to one timeout. A server whose host answers with *port unreachable* costs nothing, since the error comes back at once:

```console runnable
$ printf 'nameserver 10.156.1.55\nnameserver 10.156.1.53\n' > resolv.conf

$ time sh cl.sh getent ahosts web.lab.test
10.156.1.10     STREAM web.lab.test
10.156.1.10     DGRAM
10.156.1.10     RAW

real	0m0.007s
user	0m0.004s
sys	0m0.000s
```

The wait is for each question, and a short name with a search list asks several:

```console runnable
$ printf 'nameserver 10.156.1.54\nnameserver 10.156.1.53\nsearch corp.test lab.test\n' > resolv.conf

$ time sh cl.sh getent ahostsv4 db
10.156.1.20     STREAM db.lab.test
10.156.1.20     DGRAM
10.156.1.20     RAW

real	0m10.031s
user	0m0.000s
sys	0m0.009s
```

Ten seconds: `db.corp.test` and `db.lab.test`, five each. With only the silent server, a lookup fails after both attempts, ten seconds, with *Temporary failure in name resolution*. The fix is to take the dead server out of the list. **`options timeout:1`** makes the wait shorter until then, and `options rotate`, which spreads the questions over the servers, is no fix: some lookups still start at the silent one.

```console runnable
$ printf 'nameserver 10.156.1.54\nnameserver 10.156.1.53\noptions timeout:1\n' > resolv.conf

$ time sh cl.sh getent ahosts web.lab.test
10.156.1.10     STREAM web.lab.test
10.156.1.10     DGRAM
10.156.1.10     RAW

real	0m1.022s
user	0m0.005s
sys	0m0.005s
```

The second cause is one question that goes unanswered. `getaddrinfo` in a program such as `curl` asks for the `A` and the `AAAA` record together, and waits for both. A server or a firewall that drops `AAAA` questions makes every lookup wait:

```console runnable
$ printf 'nameserver 10.156.1.53\n' > resolv.conf

$ time sh cl.sh curl -s http://slow6.lab.test/
web: the new server

real	0m15.040s
user	0m0.001s
sys	0m0.009s

$ tail -n 6 dns.log
10.156.1.2 asks for A slow6.lab.test: NOERROR, 1 answer
10.156.1.2 asks for AAAA slow6.lab.test: no answer
10.156.1.2 asks for A slow6.lab.test: NOERROR, 1 answer
10.156.1.2 asks for AAAA slow6.lab.test: no answer
10.156.1.2 asks for A slow6.lab.test: NOERROR, 1 answer
10.156.1.2 asks for AAAA slow6.lab.test: no answer

$ time sh cl.sh curl -4 -s http://slow6.lab.test/
web: the new server

real	0m0.018s
user	0m0.002s
sys	0m0.006s
```

Fifteen seconds, then the page. Three rounds of the two questions: the `A` question was answered each time, the resolver waited five seconds for the `AAAA` answer and asked both again, and after the third round it gave up on `AAAA` and used the address it had. `curl -4` asks for IPv4 alone. **`options no-aaaa`** stops the resolver asking `AAAA` at all, which the manual page offers to rule `AAAA` questions in or out as the cause:

```console runnable
$ printf 'nameserver 10.156.1.53\noptions no-aaaa\n' > resolv.conf

$ time sh cl.sh curl -s http://slow6.lab.test/
web: the new server

real	0m0.019s
user	0m0.002s
sys	0m0.005s

$ printf 'nameserver 10.156.1.53\n' > resolv.conf
```

Fast, so the `AAAA` questions are the cause, and the fix belongs to the server that drops them: a server must answer every question, with NODATA when it has no such record.

## Cleaning up

```console runnable
$ for n in cl srv; do sudo ip netns pids $n | xargs -r sudo kill; done

$ sudo ip -all netns delete
```

## Mistakes

- **Testing a name with `dig` alone.** `dig` asks DNS, and programs ask `nsswitch.conf`. Ask `getent ahosts` as well, and compare.
- **Reading `dig +short`'s empty output as *does not exist*.** It is empty for NXDOMAIN, NODATA, SERVFAIL and REFUSED alike; run `dig` without `+short` and read `status:`.
- **Reading *Temporary failure in name resolution* as a missing name.** It means the server failed, refused or did not answer. A missing name says *Name or service not known*.
- **Forgetting `/etc/hosts`.** A stale line there wins over DNS with no error; `getent -s files hosts NAME` shows it.
- **Leaving `dns` off the `hosts:` line, or misspelling a source.** Programs fail and `dig` works; the message is *Name or service not known* or *System error*.
- **Putting a domain first in `search` that has the same short names.** `web` becomes the first domain's `web`; use full names, or order the list.
- **Living with a dead name server in `resolv.conf`.** Every lookup waits `timeout` seconds for it, and a short name with a search list waits once for each domain.
- **Blaming the network for a five-second delay on every connection.** Time the lookup alone with `getent`, and look for an unanswered question in a capture or the server's log.

## Check yourself

```quiz
id: nr-nxdomain
question: "`dig shop.lab.test` shows `status: NXDOMAIN`. What does the server say?"
options:
  - "The name exists, with no address"
  - text: "The name does not exist"
    correct: true
  - "The server could not reach the servers for the name"
  - "The server will not answer you"
explain: "NXDOMAIN is the server's answer that no such name exists. A name with no record of the type asked is NOERROR with an empty answer section, NODATA; SERVFAIL and REFUSED are the server failing or declining."
```

```quiz
id: nr-nodata
question: "`dig lab.test` shows `status: NOERROR` and `ANSWER: 0`. What does it mean?"
options:
  - "The lookup failed"
  - text: "The name exists, and has no record of the type asked, here `A`"
    correct: true
  - "The name does not exist"
  - "The answer was too large for UDP"
explain: "NODATA: the name exists, perhaps with an MX record or an AAAA record, and has no `A` record. `ping` says *No address associated with hostname* for it."
```

```quiz
id: nr-short
question: "`dig +short queue.lab.test` prints nothing and exits with 0. What do you know?"
options:
  - "The name does not exist"
  - "The name exists with no address"
  - text: "Only that an answer came back with no data: it could be NXDOMAIN, NODATA, SERVFAIL or REFUSED"
    correct: true
  - "The server is down"
explain: "`+short` prints the records alone, and the exit status says an answer came back. Run `dig` without `+short` and read the `status:` in the header."
```

```quiz
id: nr-temporary
question: "`curl` cannot reach `api.lab.test`, and `ping api.lab.test` says `Temporary failure in name resolution`. Which is the likely cause?"
options:
  - "`api.lab.test` was deleted from DNS"
  - text: "The name server failed, refused, or did not answer: the name may well exist"
    correct: true
  - "`/etc/hosts` has a wrong address for it"
  - "The web server on `api.lab.test` is down"
explain: "`EAI_AGAIN`, *Temporary failure*, comes from SERVFAIL, REFUSED or no answer. A name that does not exist gives *Name or service not known*, and a wrong `/etc/hosts` line gives no error at all."
```

```quiz
id: nr-hosts
question: "`getent ahosts web.lab.test` says `10.156.1.9`, and `dig +short web.lab.test` says `10.156.1.10`. Where is the `.9` from?"
options:
  - "A second name server"
  - text: "A line in `/etc/hosts`, which `getent` reads first and `dig` never reads"
    correct: true
  - "The search list"
  - "A cached old answer in `dig`"
explain: "`hosts: files dns` asks `/etc/hosts` first. `getent -s files hosts web.lab.test` shows the line, and `getent -s dns hosts web.lab.test` what DNS says."
```

```quiz
id: nr-switch
question: "Every program says `System error` for every name that is not in `/etc/hosts`, and `dig` answers them all. What do you look at first?"
options:
  - "The name server's log"
  - "`/etc/resolv.conf`"
  - text: "The `hosts:` line of `/etc/nsswitch.conf`: a source there that cannot be loaded, such as a misspelling"
    correct: true
  - "The firewall"
explain: "`dig` never reads `nsswitch.conf`, so a fault there breaks programs and not `dig`. A source with no library behind it, such as `dsn`, makes `getaddrinfo` return `EAI_SYSTEM`, *System error*."
```

```quiz
id: nr-search-order
question: "`resolv.conf` has `search corp.test lab.test`. `curl http://web/` reaches the wrong server, and `curl http://web.lab.test/` the right one. Why?"
options:
  - text: "`web.corp.test` exists, and `corp.test` is tried first"
    correct: true
  - "`web` is in `/etc/hosts`"
  - "`ndots` is too high"
  - "The search list is tried last"
explain: "`web` has no dot, fewer than `ndots:1`, so the search list is tried first, in order, and the first name that exists wins. Order the list, or use the full name."
```

```quiz
id: nr-ndots
question: "With `search corp.test lab.test` and `options ndots:5`, how many questions does a lookup of `web.lab.test` send, if each asks for `A` alone?"
options:
  - "One"
  - "Two"
  - text: "Three: `web.lab.test.corp.test`, `web.lab.test.lab.test`, then `web.lab.test`"
    correct: true
  - "Five"
explain: "`web.lab.test` has two dots, fewer than five, so each search domain is tried first, and the name as it is last. `web.lab.test.`, with a dot at the end, is absolute and asks once."
```

```quiz
id: nr-dead-server
question: "Every lookup on a machine works, and each one takes five seconds. `dig +tries=1 web.lab.test` prints `communications error to 10.0.0.53#53: timed out` and then the answer. What is the fix?"
options:
  - "Add `options rotate`"
  - text: "Take `10.0.0.53`, which does not answer, out of `resolv.conf`, or put a working server first"
    correct: true
  - "Add `options ndots:5`"
  - "Use `dig` in place of `getent`"
explain: "The resolver asks the servers in order and waits `timeout`, five seconds, for each that is silent. `rotate` only spreads the wait over some lookups; `timeout:1` shortens it until the server is fixed."
```

```quiz
id: nr-aaaa
question: "`curl http://slow6.lab.test/` takes fifteen seconds before it connects, and `curl -4` connects at once. The server's log shows `AAAA` questions with no answer. What happens?"
options:
  - "The server's IPv6 address is unreachable"
  - text: "`getaddrinfo` asks for `A` and `AAAA` together and waits for both; the `AAAA` question goes unanswered until the timeouts are over"
    correct: true
  - "`curl` tries IPv6 first and falls back after 15 seconds"
  - "The `A` record is missing"
explain: "With `-4`, only `A` is asked. `options no-aaaa` in `resolv.conf` shows the same; the fix is a server that answers every question, with NODATA when it has no `AAAA` record."
```

```command
id: nr-mx-cmd
question: "With `dig`, ask the name server in `/etc/resolv.conf` for the MX record of `lab.test`."
accept:
  - "dig lab.test MX"
  - "dig MX lab.test"
  - "dig -t MX lab.test"
pattern: '^dig (?:(?:-t ?)?(?:MX|mx) lab\.test|lab\.test (?:-t ?)?(?:MX|mx))$'
explain: "The type follows the name, or comes before it, or after `-t`; `dig` asks for `A` when no type is given."
```

```command
id: nr-files-cmd
question: "With `getent`, look `web.lab.test` up in `/etc/hosts` alone, without DNS."
accept:
  - "getent -s files hosts web.lab.test"
  - "getent -s files ahosts web.lab.test"
  - "getent -s files ahostsv4 web.lab.test"
pattern: '^getent -s ?files (?:hosts|ahosts|ahostsv4) web\.lab\.test$'
explain: "`-s files` asks that one source, whatever the `hosts:` line of `nsswitch.conf` says."
```

```command
id: nr-absolute-cmd
question: "With `getent ahosts`, look up `web.lab.test` as an absolute name, so that no search domain is ever tried."
accept:
  - "getent ahosts web.lab.test."
pattern: '^getent ahosts web\.lab\.test\.$'
explain: "A name that ends with a dot is the full name, and the resolver asks it once, as it is."
```

```command
id: nr-type-cmd
question: "With `host`, ask for the A record of `lab.test` alone."
accept:
  - "host -t A lab.test"
  - "host -t a lab.test"
pattern: '^host -t ?(?:A|a) lab\.test$'
explain: "Without `-t`, `host` asks for the `A`, `AAAA` and `MX` records; `-t A` asks for one type, and says *has no A record* when the answer is NODATA."
```

## Practice

```task
id: nr-stale
title: The old address
goal: |
  On the client `st-cl`, `curl http://api.lab.test/` reaches the old API server, though DNS moved `api.lab.test` to the new one. The client's `resolv.conf`, `hosts` and `nsswitch.conf` are in `~/lab/network-troubleshooting/tasks/stale`, and `sh cl.sh COMMAND` there runs a command on the client with them. Fix the client's files so that `api.lab.test` reaches the new server, and keep the other names in its `hosts` working.
setup: |
  for n in st-cl st-srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/stale; mkdir -p $D; cd $D || exit 1
  for n in st-cl st-srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0; sudo ip -n $n link set lo up; done
  sudo ip -n st-cl link add eth0 type veth peer name eth0 netns st-srv
  sudo ip -n st-cl addr add 10.156.11.2/24 dev eth0
  for a in 9 10 53; do sudo ip -n st-srv addr add 10.156.11.$a/24 dev eth0; done
  sudo ip -n st-cl link set eth0 up; sudo ip -n st-srv link set eth0 up
  cat > dns.py <<'EOF'
  import socket, struct, sys
  zone = dict(line.split() for line in open(sys.argv[2]))
  s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
  s.bind((sys.argv[1], 53))
  while True:
      query, peer = s.recvfrom(512)
      labels, i = [], 12
      while query[i]:
          labels.append(query[i + 1:i + 1 + query[i]].decode())
          i += 1 + query[i]
      name = ".".join(labels).lower()
      code = struct.unpack(">H", query[i + 1:i + 3])[0]
      rcode = (0 if name in zone else 3) if name.split(".")[-1] == "test" else 5
      answer = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(zone[name]) if rcode == 0 and code == 1 else b""
      s.sendto(query[:2] + struct.pack(">HHHHH", 0x8180 | rcode, 1, 1 if answer else 0, 0, 0) + query[12:i + 5] + answer, peer)
  EOF
  cat > page.py <<'EOF'
  import sys
  from http.server import BaseHTTPRequestHandler, HTTPServer
  class Handler(BaseHTTPRequestHandler):
      def do_GET(self):
          data = sys.argv[2].encode() + b"\n"
          self.send_response(200)
          self.send_header("Content-Length", str(len(data)))
          self.end_headers()
          self.wfile.write(data)
      def log_message(self, *args):
          pass
  HTTPServer((sys.argv[1], 80), Handler).serve_forever()
  EOF
  printf 'api.lab.test 10.156.11.10\nci.lab.test 10.156.11.40\n' > zone
  sudo setsid -f ip netns exec st-srv python3 dns.py 10.156.11.53 zone < /dev/null > /dev/null 2>&1
  sudo setsid -f ip netns exec st-srv python3 page.py 10.156.11.9 'api: the old server, switched off on Monday' < /dev/null > /dev/null 2>&1
  sudo setsid -f ip netns exec st-srv python3 page.py 10.156.11.10 'api: version 2, 41 routes' < /dev/null > /dev/null 2>&1
  i=0; until [ "$(sudo ip netns exec st-srv ss -Hltun | wc -l)" -ge 3 ]; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  rm -f dns.py page.py zone
  printf 'nameserver 10.156.11.53\n' > resolv.conf
  printf '127.0.0.1 localhost\n10.156.11.20 backup.lab.test backup\n10.156.11.9 api.lab.test api\n10.156.11.30 build.lab.test build\n' > hosts
  printf 'passwd: files\ngroup: files\nhosts: files dns\n' > nsswitch.conf
  cat > cl.sh <<'EOF'
  # cl.sh COMMAND...: runs COMMAND in the namespace st-cl, as you, with this
  # folder's resolv.conf, hosts and nsswitch.conf mounted over the ones in /etc
  cd "$(dirname "$0")" || exit 1
  exec sudo ip netns exec st-cl sh -c 'for f in resolv.conf hosts nsswitch.conf; do mount --bind $f /etc/$f; done; exec setpriv --reuid="$SUDO_UID" --regid="$SUDO_GID" --init-groups --reset-env "$@"' sh "$@"
  EOF
hints:
  - 'Compare the whole lookup with DNS alone: `sh cl.sh getent ahosts api.lab.test` and `sh cl.sh dig +short api.lab.test`.'
  - '`sh cl.sh getent -s files hosts api.lab.test` shows that the address comes from the `hosts` file, which is asked before DNS.'
  - '`cd ~/lab/network-troubleshooting/tasks/stale; sed -i ''/api\.lab\.test/d'' hosts` deletes the stale line and keeps the others.'
checks:
  - name: api.lab.test reaches the new server, and backup and build still come from hosts
    run: |
      cd /home/learner/lab/network-troubleshooting/tasks/stale || exit 0
      sudo ip netns exec st-cl sh -c 'for f in resolv.conf hosts nsswitch.conf; do mount --bind $f /etc/$f || exit 0; done; p=$(curl -s -m 5 http://api.lab.test/); b=$(getent -s files hosts backup.lab.test | cut -d " " -f 1); u=$(getent -s files hosts build.lab.test | cut -d " " -f 1); echo "$p; backup $b; build $u"'
    expect: "api: version 2, 41 routes; backup 10.156.11.20; build 10.156.11.30"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/stale
  sed -i '/api\.lab\.test/d' hosts
```

```task
id: nr-slow
title: Five seconds a name
goal: |
  Every name lookup on the client `sl-cl` works, and each one takes five seconds or more. Its `resolv.conf`, `hosts` and `nsswitch.conf` are in `~/lab/network-troubleshooting/tasks/slow`, and `sh cl.sh COMMAND` there runs a command on the client with them. Find why, and fix its `resolv.conf` so that lookups take well under a second, and short names such as `files` still resolve.
setup: |
  for n in sl-cl sl-srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/slow; mkdir -p $D; cd $D || exit 1
  for n in sl-cl sl-srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0; sudo ip -n $n link set lo up; done
  sudo ip -n sl-cl link add eth0 type veth peer name eth0 netns sl-srv
  sudo ip -n sl-cl addr add 10.156.21.2/24 dev eth0
  for a in 53 54; do sudo ip -n sl-srv addr add 10.156.21.$a/24 dev eth0; done
  sudo ip -n sl-cl link set eth0 up; sudo ip -n sl-srv link set eth0 up
  printf 'table inet fw {\n  chain input {\n    type filter hook input priority 0;\n    ip daddr 10.156.21.54 udp dport 53 drop\n  }\n}\n' | sudo ip netns exec sl-srv nft -f -
  cat > dns.py <<'EOF'
  import socket, struct, sys
  zone = dict(line.split() for line in open(sys.argv[2]))
  s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
  s.bind((sys.argv[1], 53))
  while True:
      query, peer = s.recvfrom(512)
      labels, i = [], 12
      while query[i]:
          labels.append(query[i + 1:i + 1 + query[i]].decode())
          i += 1 + query[i]
      name = ".".join(labels).lower()
      code = struct.unpack(">H", query[i + 1:i + 3])[0]
      rcode = (0 if name in zone else 3) if name.split(".")[-1] == "test" else 5
      answer = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(zone[name]) if rcode == 0 and code == 1 else b""
      s.sendto(query[:2] + struct.pack(">HHHHH", 0x8180 | rcode, 1, 1 if answer else 0, 0, 0) + query[12:i + 5] + answer, peer)
  EOF
  printf 'files.lab.test 10.156.21.40\nci.lab.test 10.156.21.41\n' > zone
  sudo setsid -f ip netns exec sl-srv python3 dns.py 10.156.21.53 zone < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec sl-srv ss -Hlun | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  rm -f dns.py zone
  printf 'nameserver 10.156.21.54\nnameserver 10.156.21.53\nsearch lab.test\n' > resolv.conf
  printf '127.0.0.1 localhost\n' > hosts
  printf 'passwd: files\ngroup: files\nhosts: files dns\n' > nsswitch.conf
  cat > cl.sh <<'EOF'
  # cl.sh COMMAND...: runs COMMAND in the namespace sl-cl, as you, with this
  # folder's resolv.conf, hosts and nsswitch.conf mounted over the ones in /etc
  cd "$(dirname "$0")" || exit 1
  exec sudo ip netns exec sl-cl sh -c 'for f in resolv.conf hosts nsswitch.conf; do mount --bind $f /etc/$f; done; exec setpriv --reuid="$SUDO_UID" --regid="$SUDO_GID" --init-groups --reset-env "$@"' sh "$@"
  EOF
hints:
  - '`time sh cl.sh getent ahosts files` shows the wait. `cat resolv.conf` shows which servers are asked, in order.'
  - '`sh cl.sh dig +tries=1 files.lab.test` names the server that does not answer before it gets the answer from the next one.'
  - '`cd ~/lab/network-troubleshooting/tasks/slow; sed -i ''/10\.156\.21\.54/d'' resolv.conf` takes the silent server out of the list.'
checks:
  - name: files and ci resolve, each in well under a second
    run: |
      cd /home/learner/lab/network-troubleshooting/tasks/slow || exit 0
      sudo ip netns exec sl-cl sh -c 'for f in resolv.conf hosts nsswitch.conf; do mount --bind $f /etc/$f || exit 0; done; for n in files ci; do s=$(date +%s%N); a=$(getent ahostsv4 $n | awk "NR == 1 {print \$1}"); e=$(date +%s%N); ms=$(( (e - s) / 1000000 )); if [ -z "$a" ]; then echo "$n not found"; elif [ $ms -lt 1000 ]; then echo "$n $a fast"; else echo "$n $a after $ms ms"; fi; done' | paste -sd , -
    expect: "files 10.156.21.40 fast,ci 10.156.21.41 fast"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/slow
  sed -i '/10\.156\.21\.54/d' resolv.conf
```

```task
id: nr-search
title: The wrong web
goal: |
  On the client `sr-cl`, the short name `web` reaches `web.corp.test`, the old intranet, and should mean `web.lab.test`. Names that only `corp.test` has, such as `mail`, must still resolve by their short names, and `db` must stay `db.lab.test`. The client's `resolv.conf`, `hosts` and `nsswitch.conf` are in `~/lab/network-troubleshooting/tasks/search`, and `sh cl.sh COMMAND` there runs a command on the client with them. Fix its `resolv.conf`.
setup: |
  for n in sr-cl sr-srv; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  D=/home/learner/lab/network-troubleshooting/tasks/search; mkdir -p $D; cd $D || exit 1
  for n in sr-cl sr-srv; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.icmp_ratelimit=0; sudo ip -n $n link set lo up; done
  sudo ip -n sr-cl link add eth0 type veth peer name eth0 netns sr-srv
  sudo ip -n sr-cl addr add 10.156.31.2/24 dev eth0; sudo ip -n sr-srv addr add 10.156.31.53/24 dev eth0
  sudo ip -n sr-cl link set eth0 up; sudo ip -n sr-srv link set eth0 up
  cat > dns.py <<'EOF'
  import socket, struct, sys
  zone = dict(line.split() for line in open(sys.argv[2]))
  s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
  s.bind((sys.argv[1], 53))
  while True:
      query, peer = s.recvfrom(512)
      labels, i = [], 12
      while query[i]:
          labels.append(query[i + 1:i + 1 + query[i]].decode())
          i += 1 + query[i]
      name = ".".join(labels).lower()
      code = struct.unpack(">H", query[i + 1:i + 3])[0]
      rcode = (0 if name in zone else 3) if name.split(".")[-1] == "test" else 5
      answer = b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton(zone[name]) if rcode == 0 and code == 1 else b""
      s.sendto(query[:2] + struct.pack(">HHHHH", 0x8180 | rcode, 1, 1 if answer else 0, 0, 0) + query[12:i + 5] + answer, peer)
  EOF
  printf 'web.lab.test 10.156.31.10\ndb.lab.test 10.156.31.20\nweb.corp.test 10.156.31.9\nmail.corp.test 10.156.31.25\n' > zone
  sudo setsid -f ip netns exec sr-srv python3 dns.py 10.156.31.53 zone < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec sr-srv ss -Hlun | grep -q .; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
  rm -f dns.py zone
  printf 'nameserver 10.156.31.53\nsearch corp.test lab.test\n' > resolv.conf
  printf '127.0.0.1 localhost\n' > hosts
  printf 'passwd: files\ngroup: files\nhosts: files dns\n' > nsswitch.conf
  cat > cl.sh <<'EOF'
  # cl.sh COMMAND...: runs COMMAND in the namespace sr-cl, as you, with this
  # folder's resolv.conf, hosts and nsswitch.conf mounted over the ones in /etc
  cd "$(dirname "$0")" || exit 1
  exec sudo ip netns exec sr-cl sh -c 'for f in resolv.conf hosts nsswitch.conf; do mount --bind $f /etc/$f; done; exec setpriv --reuid="$SUDO_UID" --regid="$SUDO_GID" --init-groups --reset-env "$@"' sh "$@"
  EOF
hints:
  - '`sh cl.sh getent ahosts web` shows which full name `web` became, and `cat resolv.conf` the search list it came from.'
  - 'The search domains are tried in order, and the first name that exists wins. `mail` exists only in `corp.test`, so both domains stay.'
  - '`cd ~/lab/network-troubleshooting/tasks/search; sed -i ''s/^search .*/search lab.test corp.test/'' resolv.conf`.'
checks:
  - name: web and db are lab.test's, and mail is corp.test's
    run: |
      cd /home/learner/lab/network-troubleshooting/tasks/search || exit 0
      sudo ip netns exec sr-cl sh -c 'for f in resolv.conf hosts nsswitch.conf; do mount --bind $f /etc/$f || exit 0; done; for n in web db mail; do echo "$n $(getent ahostsv4 $n | awk "NR == 1 {print \$1}")"; done' | paste -sd , -
    expect: "web 10.156.31.10,db 10.156.31.20,mail 10.156.31.25"
solution: |
  cd /home/learner/lab/network-troubleshooting/tasks/search
  sed -i 's/^search .*/search lab.test corp.test/' resolv.conf
```
