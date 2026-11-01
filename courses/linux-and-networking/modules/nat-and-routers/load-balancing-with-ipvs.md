---
id: load-balancing-with-ipvs
title: "Load balancing with IPVS"
summary: "One service on the router's public address, shared between two web servers by IPVS, the load balancer in the Linux kernel: a virtual service and its real servers made with `ipvsadm`, in NAT mode, and the way their packets go through the director; the `rr`, `wrr` and `sh` schedulers, weights, and a server drained with weight 0; persistence, which keeps a client on one server; the connection table, the counters and the timeouts; what IPVS does with a server that is down; the table saved with `ipvsadm-save` and loaded at boot by Ubuntu's `ipvsadm` service; and direct routing and tunnelling, where the replies skip the director."
minutes: 45
objectives:
  - Put a virtual service on a router's address and share its connections between real servers with `ipvsadm`, in NAT mode
  - Choose a scheduler, `rr`, `wrr` or `sh`, set the servers' weights, and drain a server with weight 0
  - Keep a client on one server with persistence, and read IPVS's connection table and counters
  - Save the table, and load it at every boot with Ubuntu's `ipvsadm` service
sources:
  - title: "ipvsadm(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ipvsadm.8.html
  - title: "ipvsadm-save(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ipvsadm-save.8.html
  - title: "Linux kernel: IPVS Sysfs/Sysctl"
    url: https://docs.kernel.org/networking/ipvs-sysctl.html
  - title: "Linux Virtual Server: Virtual Server via NAT"
    url: https://www.linuxvirtualserver.org/VS-NAT.html
resources:
  - title: "Linux Virtual Server: Virtual Server via Direct Routing"
    url: https://www.linuxvirtualserver.org/VS-DRouting.html
    kind: guide
    note: "Direct routing, with the virtual address on the real servers and the ARP settings that keep them quiet about it."
  - title: "keepalived"
    url: https://www.keepalived.org/
    kind: tool
    note: "Health checks for IPVS's real servers, and a second director that takes the virtual address over when the first fails."
  - title: "ipvsadm-restore(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ipvsadm-restore.8.html
    kind: reference
    note: "The other half of `ipvsadm-save`: a table from its standard input."
---

## Two servers for one service

Start the lab machine and *Masquerading*'s networks:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/nat-lab
```

`web1` and `web2`, in the DMZ at `172.16.0.11` and `172.16.0.12`, run the same web site, and answer with their names. A PC on the LAN reaches both; the internet reaches neither, as it has no route to a private network:

```console runnable
$ sudo ip netns exec pc1 curl -s http://172.16.0.11/ | head -1; sudo ip netns exec pc1 curl -s http://172.16.0.12/ | head -1
web1 got GET / HTTP/1.1 from 192.168.10.11
web2 got GET / HTTP/1.1 from 192.168.10.11

$ sudo ip netns exec outside curl -sS -m 2 http://172.16.0.11/; echo "exit $?"
curl: (7) Failed to connect to 172.16.0.11 port 80 after 0 ms: Could not connect to server
exit 7
```

The site should be on the router's public address, and its visitors shared between the two servers, so that it carries twice the load and survives one of them failing. **IPVS**, the IP Virtual Server, is the load balancer in the Linux kernel. It takes connections to a **virtual service**, an address and a port, and gives each to one of the service's **real servers**. The machine that runs it is the **director**, and **`ipvsadm`** is its command, as `nft` is netfilter's.

## A virtual service

Make the service, on the router's public address, port 80, and give it the two servers:

```console runnable
$ sudo ipvsadm -A -t 198.51.100.2:80 -s rr

$ sudo ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.11:80 -m; sudo ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.12:80 -m

$ sudo ipvsadm -Ln
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port Scheduler Flags
  -> RemoteAddress:Port           Forward Weight ActiveConn InActConn
TCP  198.51.100.2:80 rr
  -> 172.16.0.11:80               Masq    1      0          0
  -> 172.16.0.12:80               Masq    1      0          0
```

- **`-A`** adds a virtual service; **`-t 198.51.100.2:80`** says it is TCP, at that address and port, and **`-u`** would make it UDP.
- **`-s rr`** is its **scheduler**, what picks the server for each new connection: **round robin**, each in turn.
- **`-a`** adds a real server to the service, **`-r 172.16.0.11:80`**, and **`-m`** says how its packets get there: **masquerading**, IPVS's name for NAT.
- **`-L`** lists the table and **`-n`** shows numbers, not names. **`Weight`** is each server's share, 1 unless set; **`ActiveConn`** counts its established connections and **`InActConn`** the others, most of them closed and waiting out `TIME_WAIT`.

The internet, four times:

```console runnable
$ for i in 1 2 3 4; do sudo ip netns exec outside curl -s http://198.51.100.2/ | head -1; done
web2 got GET / HTTP/1.1 from 198.51.100.10
web1 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10
web1 got GET / HTTP/1.1 from 198.51.100.10
```

Each connection went to the next server, and each server saw `outside`'s own address: IPVS changed only the destination.

## Through the director

`198.51.100.2` is the router's own address, so a packet to it is for the router: IPVS takes it on its way in, after routing has decided to deliver it locally, in netfilter's `input` hook. In NAT mode it rewrites the destination to the real server and sends the packet on, as `dnat` does. The real server's reply must come back the same way, for IPVS to give it the virtual address back as its source; a reply from `172.16.0.11` would mean nothing to a client that called `198.51.100.2`. So in NAT mode **the director is the real servers' default route**:

```console runnable
$ sudo ip -n web1 route show default; sudo ipvsadm -Lnc
default via 172.16.0.1 dev eth0
IPVS connection entries
pro expire state       source             virtual            destination
TCP 01:59  TIME_WAIT   198.51.100.10:40344 198.51.100.2:80    172.16.0.12:80
TCP 01:59  TIME_WAIT   198.51.100.10:40342 198.51.100.2:80    172.16.0.11:80
TCP 01:59  TIME_WAIT   198.51.100.10:40356 198.51.100.2:80    172.16.0.11:80
TCP 01:59  TIME_WAIT   198.51.100.10:40336 198.51.100.2:80    172.16.0.12:80
```

**`-c`** lists IPVS's own **connection table**, which it keeps apart from conntrack's: for each connection the client, the virtual service and the real server it was given, its state, and how long the entry has left. A connection's packets after the first go where the entry says, as conntrack's entries do for NAT. Each `curl` closed its connection at once, so each entry waits out two minutes of `TIME_WAIT`.

## Schedulers and weights

When one server is bigger than the other, **`wrr`**, weighted round robin, gives each a share in proportion to its **weight**. Change the service's scheduler, give `web1` three times `web2`'s share, and count eight connections:

```console runnable
$ sudo ipvsadm -E -t 198.51.100.2:80 -s wrr; sudo ipvsadm -e -t 198.51.100.2:80 -r 172.16.0.11:80 -m -w 3

$ for i in 1 2 3 4 5 6 7 8; do sudo ip netns exec outside curl -s http://198.51.100.2/ | head -n 1 | cut -d " " -f 1; done | sort | uniq -c
      6 web1
      2 web2
```

**`-E`** edits a service, as `-A` made it, and **`-e`** a real server, as `-a` added it; **`-w 3`** is the weight. `cut` keeps each answer's first word, the server's name, and `uniq -c` counts them. A weight of **0** sends a server no new connections, and leaves the ones it has, so it can be **drained** for maintenance, then taken out once they end:

```console runnable
$ sudo ipvsadm -e -t 198.51.100.2:80 -r 172.16.0.11:80 -m -w 0; for i in 1 2 3; do sudo ip netns exec outside curl -s http://198.51.100.2/ | head -1; done
web2 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10
```

**`sh`**, source hashing, picks the server from a hash of the client's address, so a client goes to the same server every time, while the list of servers stays the same:

```console runnable
$ sudo ipvsadm -E -t 198.51.100.2:80 -s sh; sudo ipvsadm -e -t 198.51.100.2:80 -r 172.16.0.11:80 -m -w 1

$ for i in 1 2 3 4; do sudo ip netns exec outside curl -s http://198.51.100.2/ | head -1; done
web2 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10
```

Each scheduler is a kernel module of its own, `ip_vs_rr`, `ip_vs_wrr` and the rest. Others pick by load: **`lc`**, least connections, and **`wlc`**, weighted least connections, which is what `ipvsadm` uses when `-s` is left out. The kernel that runs this sandbox has only `rr`, `wrr` and `sh`, built in, and refuses a service with any other with *Scheduler or persistence engine not found*; so here, every `-A` and `-E` names one of the three.

## Persistence

`sh` keeps a client on one server only while the servers stay as they are: add one, and many clients move. A shop that keeps each visitor's basket in its server's memory needs a client to stay where it started. **Persistence** remembers where it sent each client:

```console runnable
$ sudo ipvsadm -E -t 198.51.100.2:80 -s rr -p 60; for i in 1 2 3 4; do sudo ip netns exec outside curl -s http://198.51.100.2/ | head -1; done
web2 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10
web2 got GET / HTTP/1.1 from 198.51.100.10

$ sudo ipvsadm -Lnc | grep -E "^pro|:0 "; sudo ipvsadm -Ln --persistent-conn
pro expire state       source             virtual            destination
TCP 00:59  ASSURED     198.51.100.10:0    198.51.100.2:80    172.16.0.12:80
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port            Weight    PersistConn ActiveConn InActConn
  -> RemoteAddress:Port
TCP  198.51.100.2:80 rr persistent 60
  -> 172.16.0.11:80               1         0           0          8
  -> 172.16.0.12:80               1         1           0          15
```

**`-p 60`** makes the service persistent for 60 seconds: the scheduler, round robin still, picks a server for a client's first connection, and every connection the client makes after goes to the same one, until 60 seconds pass with none. The choice is the **template** entry, the one with port **`0`** for the client, which counts down from 60 again at each new connection. **`--persistent-conn`** shows how many templates point at each server, in `PersistConn`.

## Counters, timeouts and the kernel's tables

```console runnable
$ sleep 3; sudo ipvsadm -Ln --stats
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port               Conns   InPkts  OutPkts  InBytes OutBytes
  -> RemoteAddress:Port
TCP  198.51.100.2:80                    23      161      115    10304    11431
  -> 172.16.0.11:80                      8       56       40     3584     3976
  -> 172.16.0.12:80                     15      105       75     6720     7455

$ sudo ipvsadm -L --timeout
Timeout (tcp tcpfin udp): 900 120 300
```

**`--stats`** counts each service's and each server's connections, packets and bytes since they were made, in and out; **`--rate`** shows the same per second, averaged over the last few seconds. The kernel adds both up in the background, every two seconds, so straight after the traffic they can lag behind it: hence the `sleep`. **`--timeout`** shows how long an idle entry lives: **900** seconds for an established TCP connection, **120** after a FIN, **300** for UDP; **`--set 900 120 300`** changes them. The kernel shows its tables in `/proc/net`, in hexadecimal:

```console runnable
$ cat /proc/net/ip_vs; sudo head -n 2 /proc/net/ip_vs_conn
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port Scheduler Flags
  -> RemoteAddress:Port Forward Weight ActiveConn InActConn
TCP  C6336402:0050 rr  persistent 60000 FFFFFFFF
  -> AC10000C:0050      Masq    1      0          15
  -> AC10000B:0050      Masq    1      0          8
Pro FromIP   FPrt ToIP     TPrt DestIP   DPrt State       Expires PEName PEData
TCP C633640A 9DFA C6336402 0050 AC10000C 0050 TIME_WAIT       115
```

`C6336402` is `198.51.100.2`, a byte to each pair of digits, `C6` 198, `33` 51, `64` 100, `02` 2, and `0050` is port 80. `ipvsadm -L` reads the same tables, and prints them for people.

## A server that is down

IPVS never asks whether its real servers answer: it gives connections to every server whose weight is above 0. Add one at an address nobody has, as a server that has crashed would be, with round robin and no persistence:

```console runnable
$ sudo ipvsadm -E -t 198.51.100.2:80 -s rr; sudo ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.13:80 -m

$ for i in 1 2 3; do sudo ip netns exec outside curl -sS -m 2 http://198.51.100.2/ 2>&1 | head -1; done
web1 got GET / HTTP/1.1 from 198.51.100.10
curl: (28) Connection timed out after 2003 milliseconds
web2 got GET / HTTP/1.1 from 198.51.100.10

$ sudo ipvsadm -d -t 198.51.100.2:80 -r 172.16.0.13:80; sudo ipvsadm -Ln
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port Scheduler Flags
  -> RemoteAddress:Port           Forward Weight ActiveConn InActConn
TCP  198.51.100.2:80 rr
  -> 172.16.0.11:80               Masq    1      0          9
  -> 172.16.0.12:80               Masq    1      0          16
```

One visitor in three waited, and got nothing. **`-d`** deletes a real server, **`-D`** a whole service, and **`-C`** clears the table. Watching the servers is a program's job: **keepalived** or **ldirectord** connect to each real server every few seconds, set the weight of one that stops answering to 0, and put it back when it answers again. keepalived also runs a second director, which takes the virtual address over if the first one fails.

## The table at boot

IPVS's table lives in the kernel, and a reboot empties it. **`ipvsadm-save`** prints it as the options that make it, and **`ipvsadm-restore`** reads them back:

```console runnable
$ sudo ipvsadm-save -n
-A -t 198.51.100.2:80 -s rr
-a -t 198.51.100.2:80 -r 172.16.0.11:80 -m -w 1
-a -t 198.51.100.2:80 -r 172.16.0.12:80 -m -w 1
```

**`-n`** keeps the addresses as numbers, so that loading them needs no DNS. Ubuntu's `ipvsadm` package has a service that loads a saved table at boot, from **`/etc/ipvsadm.rules`**, but only when **`/etc/default/ipvsadm`** says so:

```console runnable
$ grep -v "^#" /etc/default/ipvsadm | grep .; systemctl cat ipvsadm | grep -E "^(Environment|Exec)"
AUTO="false"
DAEMON="none"
IFACE="eth0"
EnvironmentFile=-/etc/default/ipvsadm
ExecStartPre=/usr/libexec/ipvsadm/ipvsadm-load
ExecStart=/usr/libexec/ipvsadm/ipvsadm-start
ExecReload=/usr/libexec/ipvsadm/ipvsadm-load
ExecStop=/usr/libexec/ipvsadm/ipvsadm-stop
ExecStopPost=/usr/libexec/ipvsadm/ipvsadm-flush

$ grep -A 4 '"${AUTO}"' /usr/libexec/ipvsadm/ipvsadm-load
if [ "${AUTO}" = "true" ]; then

    if [ ! -f $IPVSADM_RULES ]; then
	echo "# $(basename $IPVSADM_RULES)" >$IPVSADM_RULES
    fi
```

With **`AUTO="true"`**, `ipvsadm-load` clears the table and reads the rules file into `ipvsadm -R`, which is `ipvsadm-restore`; with `false`, the default, it does nothing at all. **`ipvsadm-flush`**, after a stop, clears the table. `DAEMON` and `IFACE` are for IPVS's **sync daemon**, which sends a director's connection table to a standby director, so the standby can take its connections over; `none` runs none. Save the table, turn `AUTO` on, and enable the service:

```console runnable
$ sudo ipvsadm-save -n | sudo tee /etc/ipvsadm.rules >/dev/null; sudo sed -i 's/^AUTO="false"/AUTO="true"/' /etc/default/ipvsadm; grep "^AUTO" /etc/default/ipvsadm
AUTO="true"

$ sudo ipvsadm -C; sudo systemctl enable --now ipvsadm 2>&1 | tail -n 1; sudo ipvsadm -Ln
Created symlink '/etc/systemd/system/multi-user.target.wants/ipvsadm.service' → '/usr/lib/systemd/system/ipvsadm.service'.
IP Virtual Server version 1.2.1 (size=4096)
Prot LocalAddress:Port Scheduler Flags
  -> RemoteAddress:Port           Forward Weight ActiveConn InActConn
TCP  198.51.100.2:80 rr
  -> 172.16.0.11:80               Masq    1      0          9
  -> 172.16.0.12:80               Masq    1      0          16
```

The table was cleared, and the service's start read it back from the file. Every boot does the same. A table changed later must be saved again: the file is what the next boot loads.

## Other ways to the real servers

NAT mode is one of three ways IPVS sends a connection to its real server, each a flag on `-a`:

- **`-m`**, masquerading: the director rewrites the destination, and the replies come back through it. The real servers can be anywhere the director routes to, and the port can change, `:80` to `:8080`, but every reply crosses the director, and a busy site's replies are most of its traffic.
- **`-g`**, gatewaying, or **direct routing**, `ipvsadm`'s default: the director changes only the frame's destination MAC address, so the real servers must be on the director's network. Each has the virtual address too, on its loopback interface, and replies to the client directly, from that address. To keep them from answering ARP for it, which would take the address from the director, they set **`arp_ignore`** to 1 and **`arp_announce`** to 2.
- **`-i`**, **tunnelling**: the director wraps each packet in IP-in-IP to the real server, which can be anywhere; the server unwraps it and replies directly, also from the virtual address it holds.

Leave the machine:

```console runnable
$ exit
logout
```

```mistakes
- **`ipvsadm -A` with no `-s`.** On an Ubuntu machine the service gets `wlc`; on this sandbox's kernel, which lacks it, the command fails. Name the scheduler.
- **NAT mode with real servers whose default route does not go through the director.** Their replies leave from their own addresses, and the clients drop them; every connection hangs.
- **A weight of 0 to stop a server at once.** Its open connections stay, and so do persistent clients: their templates still point at it, unless `net.ipv4.vs.expire_quiescent_template` is 1. Wait for them, or `-d` it.
- **Expecting IPVS to notice a server that is down.** It keeps sending it connections; health checks are keepalived's or ldirectord's job.
- **`/etc/ipvsadm.rules` saved, and `AUTO` left at `false`.** The service starts and loads nothing.
- **A table changed and not saved.** The next boot loads the old file.
- **`systemctl stop ipvsadm` to try something.** With `AUTO="true"`, its stop clears the whole table.
```

```quiz
id: ipvs-director
question: "In IPVS's words, what are the director, the virtual service and the real servers?"
options:
  - text: "The machine that runs IPVS, the address and port clients connect to, and the machines that take the connections"
    correct: true
  - "The DNS server, the name clients look up, and the addresses it returns"
  - "The router, its default route, and the machines behind it"
  - "The firewall, its rules, and the hosts they allow"
explain: "Clients connect to the virtual service on the director, and IPVS gives each connection to one of its real servers."
```

```quiz
id: ipvs-nat-route
question: "In NAT mode (`-m`), why must the real servers' default route go through the director?"
options:
  - text: "IPVS must see each reply to give it the virtual address back as its source"
    correct: true
  - "Otherwise the real servers cannot resolve names"
  - "The director must count the replies for `--stats`"
  - "NAT mode sends the requests through a tunnel"
explain: "A reply that skips the director comes from the real server's own address, which the client never called."
```

```quiz
id: ipvs-wrr
question: "A `wrr` service has two real servers, weight 3 and weight 1. Of eight new connections, how many go to the first?"
options:
  - text: "6"
    correct: true
  - "4"
  - "3"
  - "8"
explain: "Weighted round robin shares in proportion to the weights: 3 of every 4."
```

```quiz
id: ipvs-weight0
question: "`ipvsadm -e -t 198.51.100.2:80 -r 172.16.0.11:80 -m -w 0`. What happens to that server?"
options:
  - text: "It gets no new connections, and keeps the ones it has"
    correct: true
  - "It is removed from the service, and its connections dropped"
  - "Its open connections are moved to the other servers"
  - "It gets connections only when the others are down"
explain: "Weight 0 drains a server; `-d` removes it."
```

```quiz
id: ipvs-template
question: "With `-p 60`, `ipvsadm -Lnc` shows an entry from `198.51.100.10:0`. What is it?"
options:
  - text: "The persistence template: which real server that client goes to, until 60 seconds pass with no connection from it"
    correct: true
  - "A connection from port 0, which IPVS refuses"
  - "A connection that has not been given a server yet"
  - "The service's health check"
explain: "Port 0 marks the template that holds the client's server; each new connection starts its countdown again."
```

```quiz
id: ipvs-sh-persist
question: "Both `sh` and `-p` keep a client on one server. What does persistence do that `sh` does not?"
options:
  - text: "It remembers where it sent each client, so adding a server moves no one who has a template"
    correct: true
  - "It works for UDP"
  - "It shares connections in proportion to the weights"
  - "It checks that the server is up"
explain: "`sh` computes the server from a hash of the address and the server list; change the list, and many clients move."
```

```quiz
id: ipvs-down
question: "One of three real servers crashes. What does IPVS do on its own?"
options:
  - text: "Nothing: it keeps giving that server its share of new connections"
    correct: true
  - "Sets its weight to 0"
  - "Deletes it from the service"
  - "Moves its connections to the others"
explain: "IPVS does no health checks; keepalived or ldirectord change the table when a server stops answering."
```

```quiz
id: ipvs-boot
question: "On Ubuntu, what makes an IPVS table come back at boot?"
options:
  - text: "The table saved in `/etc/ipvsadm.rules`, `AUTO=\"true\"` in `/etc/default/ipvsadm`, and the `ipvsadm` service enabled"
    correct: true
  - "`ipvsadm-save` alone: the kernel reads its output at boot"
  - "The `ipvsadm` service enabled, with nothing else"
  - "A line in `/etc/sysctl.d`"
explain: "With `AUTO` left at `false`, the service loads nothing, whatever the rules file holds."
```

```task
id: lb-wrr
title: Two servers, two to one
goal: |
  In the lab machine, with `nat-lab`'s networks, share TCP connections to the router's public address, `198.51.100.2`, port 80, between `web1`, `172.16.0.11` port 80, and `web2`, `172.16.0.12` port 80, in NAT mode, so that `web1` gets two new connections for each one `web2` gets, in turn.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/nat-lab' >/dev/null 2>&1
hints:
  - '`ipvsadm -A` makes the virtual service; `-s wrr` shares in proportion to the servers'' weights.'
  - '`ipvsadm -a` adds each real server, with `-m` for NAT and `-w` for its weight.'
checks:
  - name: a weighted round robin service on 198.51.100.2 port 80
    run: |
      lab run 'ipvsadm-save -n | grep -c -- "^-A -t 198.51.100.2:80 -s wrr"'
    expect: "1"
  - name: six connections from the internet, four to web1 and two to web2
    run: |
      lab run 'for i in 1 2 3 4 5 6; do ip netns exec outside curl -s -m 2 http://198.51.100.2/ | head -n 1 | cut -d " " -f 1; done | sort | uniq -c | awk "{print \$2, \$1}"'
    expect: "web1 4\nweb2 2"
solution: |
  lab
  sudo ipvsadm -A -t 198.51.100.2:80 -s wrr
  sudo ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.11:80 -m -w 2
  sudo ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.12:80 -m -w 1
```

```task
id: lb-persist
title: A client stays where it started
goal: |
  In the lab machine, with `nat-lab`'s networks, a round robin service on `198.51.100.2` port 80 shares connections between `web1` and `web2`. Make each client's connections go to the server its first one went to, until ten minutes pass with none from it, keeping round robin for new clients.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/nat-lab; ipvsadm -A -t 198.51.100.2:80 -s rr; ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.11:80 -m; ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.12:80 -m' >/dev/null 2>&1
hints:
  - 'Persistence is an option of the service, in seconds; `ipvsadm -E` changes a service.'
  - '`-E` sets the scheduler again too: name `rr`.'
checks:
  - name: the service is round robin, persistent for 600 seconds
    run: |
      lab run 'ipvsadm-save -n | grep -c -- "^-A -t 198.51.100.2:80 -s rr -p 600"'
    expect: "1"
  - name: four connections from the internet all reach the same server
    run: |
      lab run 'for i in 1 2 3 4; do ip netns exec outside curl -s -m 2 http://198.51.100.2/ | head -n 1 | cut -d " " -f 1; done | sort -u | grep -c "^web"'
    expect: "1"
solution: |
  lab
  sudo ipvsadm -E -t 198.51.100.2:80 -s rr -p 600
```

```task
id: lb-boot
title: The table at every boot
goal: |
  In the lab machine, with `nat-lab`'s networks, a round robin service on `198.51.100.2` port 80 shares connections between `web1` and `web2`, in the kernel's table alone. Make the same table come back at every boot, with Ubuntu's `ipvsadm` service. The check reboots the lab machine.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/nat-lab; ipvsadm -A -t 198.51.100.2:80 -s rr; ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.11:80 -m; ipvsadm -a -t 198.51.100.2:80 -r 172.16.0.12:80 -m' >/dev/null 2>&1
hints:
  - '`ipvsadm-save -n` prints the table; the service loads it from `/etc/ipvsadm.rules`.'
  - 'It does so only with `AUTO="true"` in `/etc/default/ipvsadm`.'
checks:
  - name: the ipvsadm service starts at boot
    run: |
      lab run 'systemctl is-enabled ipvsadm'
    expect: "enabled"
  - name: after a reboot, the table is back
    run: |
      lab run 'systemctl reboot' >/dev/null 2>&1; lab run 'ipvsadm-save -n | sort'
    expect: "-A -t 198.51.100.2:80 -s rr\n-a -t 198.51.100.2:80 -r 172.16.0.11:80 -m -w 1\n-a -t 198.51.100.2:80 -r 172.16.0.12:80 -m -w 1"
solution: |
  lab
  sudo ipvsadm-save -n | sudo tee /etc/ipvsadm.rules
  sudo sed -i 's/^AUTO="false"/AUTO="true"/' /etc/default/ipvsadm
  sudo systemctl enable ipvsadm
```
