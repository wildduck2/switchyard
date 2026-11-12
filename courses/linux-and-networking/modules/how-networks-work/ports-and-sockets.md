---
id: ports-and-sockets
title: "Ports and sockets"
summary: "Tell a port from a socket, read the names `/etc/services` gives to port numbers and look them up with `getent`, then listen on ports and find who owns each with `ss -tulpn`, `lsof` and `fuser`. See what the address a program listens on decides, how one port carries many connections, why two programs cannot listen on one port, and who may use the ports below 1024."
minutes: 40
objectives:
  - Tell a port, a socket and a connection apart, and name the five things that make a connection unique
  - Read `/etc/services`, look a port or a name up with `getent services`, and name the well-known ports
  - List listening sockets and their programs with `ss -tulpn`, `lsof -i` and `fuser`, and read what each column says
  - Say what listening on `0.0.0.0` and on `127.0.0.1` decide, and who may listen below port 1024
sources:
  - title: "services(5)"
    url: https://man7.org/linux/man-pages/man5/services.5.html
  - title: "getent(1)"
    url: https://man7.org/linux/man-pages/man1/getent.1.html
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "socket(7)"
    url: https://man7.org/linux/man-pages/man7/socket.7.html
  - title: "lsof(8)"
    url: https://man7.org/linux/man-pages/man8/lsof.8.html
  - title: "fuser(1)"
    url: https://man7.org/linux/man-pages/man1/fuser.1.html
  - title: "proc_pid_net(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_net.5.html
  - title: "IP Sysctl: ip_local_port_range and ip_unprivileged_port_start"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "RFC 6335: IANA Procedures for Service Names and Port Numbers"
    url: https://www.rfc-editor.org/rfc/rfc6335
resources:
  - title: "IANA Service Name and Transport Protocol Port Number Registry"
    url: https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.xhtml
    kind: reference
    note: "The registry `/etc/services` is a short copy of."
  - title: "capabilities(7): CAP_NET_BIND_SERVICE"
    url: https://man7.org/linux/man-pages/man7/capabilities.7.html
    kind: reference
    note: "The capability that lets a program bind a port below 1024 without being root."
---

## A port, a socket, a connection

A **port** is a 16-bit number, 0 to 65535, in a TCP or UDP header, as *TCP* and *UDP* showed: it says which program on a machine a packet is for. A **socket** is what a program holds to use the network: an object in the kernel, reached through a file descriptor like an open file, that the program **binds** to an address and a port, and then listens, connects, sends and receives on. A **connection**, in TCP, is two sockets joined, and the kernel tells one connection from every other by five things:

| | |
|---|---|
| protocol | TCP or UDP |
| local address and port | `10.0.0.2:7000` |
| remote address and port | `10.0.0.1:38856` |

Change any one and it is another connection, which is how one port on a server carries thousands at once.

## /etc/services

**`/etc/services`** gives names to port numbers, one line each: the name, the port and protocol, and other names for it:

```console runnable
$ mkdir -p ~/lab/how-networks-work/ports; cd ~/lab/how-networks-work/ports

$ grep -w -e '^ssh' -e '^domain' -e '^http' -e '^https' -e '^ntp' /etc/services
ssh		22/tcp				# SSH Remote Login Protocol
domain		53/tcp				# Domain Name Server
domain		53/udp
http		80/tcp		www		# WorldWideWeb HTTP
ntp		123/udp				# Network Time Protocol
https		443/tcp				# http protocol over TLS/SSL
https		443/udp				# HTTP/3
domain-s	853/tcp				# DNS over TLS [RFC7858]
domain-s	853/udp				# DNS over DTLS [RFC8094]
http-alt	8080/tcp	webcache	# WWW caching service
```

DNS's name is `domain`; `http` has the alias `www`. `grep -w` takes a `-` for the end of a word, so `domain-s`, DNS over TLS, and `http-alt`, HTTP's spare port, matched too. **`getent services`** looks a name or a port up the way programs do, through the sources `/etc/nsswitch.conf` names, and prints the first match; a port alone matches either protocol, and `getent` exits 2 for nothing found:

```console runnable
$ getent services ssh; getent services 53/udp; getent services 443
ssh                   22/tcp
domain                53/udp
https                 443/tcp

$ getent services 9999; echo "exit $?"
exit 2

$ grep -w services /etc/nsswitch.conf
services:       db files
```

`db files` is a database built from the file first, where one exists, and the file itself after. The file names ports; it does not open or close any. A program listens on whatever port it is told, and the name is only what `ss`, `nc` and others print for it. **Well-known** ports are 0 to 1023, **registered** ones 1024 to 49151, both handed out by IANA, and the rest **dynamic**, for anyone. These are the ones worth knowing by number:

```console runnable
$ ports="20 21 22 23 25 53 80 110 123 139 143 161 162 389 443 465 514 636 993 995"

$ for p in $ports; do getent services $p/tcp || getent services $p/udp; done
ftp-data              20/tcp
ftp                   21/tcp
ssh                   22/tcp
telnet                23/tcp
smtp                  25/tcp mail
domain                53/tcp
http                  80/tcp www
pop3                  110/tcp pop-3
ntp                   123/udp
netbios-ssn           139/tcp
imap2                 143/tcp imap
snmp                  161/tcp
snmp-trap             162/tcp snmptrap
ldap                  389/tcp
https                 443/tcp
submissions           465/tcp ssmtp smtps urd
shell                 514/tcp cmd syslog
ldaps                 636/tcp
imaps                 993/tcp
pop3s                 995/tcp
```

| Port | Name | What it is |
|---|---|---|
| 20, 21 | `ftp-data`, `ftp` | FTP: commands on 21, data on 20 in its oldest mode |
| 22 | `ssh` | SSH, and with it SFTP and `scp` |
| 23 | `telnet` | Telnet, a remote shell with nothing encrypted |
| 25 | `smtp` | mail between servers |
| 53 | `domain` | DNS, on UDP and TCP |
| 80 | `http` | HTTP |
| 110 | `pop3` | POP3, mail fetched by a client |
| 123 | `ntp` | NTP, time, on UDP |
| 139 | `netbios-ssn` | NetBIOS sessions, Windows file sharing over NetBIOS, as Samba serves it |
| 143 | `imap2` | IMAP, mail kept on the server |
| 161, 162 | `snmp`, `snmp-trap` | SNMP queries, and the traps devices send, on UDP |
| 389 | `ldap` | LDAP directories |
| 443 | `https` | HTTP over TLS, and HTTP/3 on UDP |
| 465 | `submissions` | mail sent by a client, over TLS |
| 514 | `shell`, and `syslog` on UDP | the old `rsh` on TCP; syslog on UDP |
| 636 | `ldaps` | LDAP over TLS |
| 993 | `imaps` | IMAP over TLS |
| 995 | `pop3s` | POP3 over TLS |

`syslog` is not in the output: 514/tcp answered first, as `shell`.

## Listening

Make the two hosts of the module, with `lo` up in `server`, and start four programs there: `nc` listening on TCP port 7000 on every address, `nc` on 7001 on the loopback address alone, `nc` on UDP 5353, and Python's small web server on 8080. **`-k`** keeps `nc` listening after a connection ends:

```console runnable
$ sudo ip netns add client; sudo ip netns add server

$ sudo ip -n client link add eth0 type veth peer eth0 netns server

$ sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0

$ sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up; sudo ip -n server link set lo up

$ sudo ip netns exec server nc -d -k -l 7000 > /dev/null &
[1] 24209

$ sudo ip netns exec server nc -d -k -l 127.0.0.1 7001 > /dev/null &
[2] 24223

$ sudo ip netns exec server nc -d -u -l 10.0.0.2 5353 > /dev/null &
[3] 24236

$ sudo ip netns exec server python3 -m http.server 8080 --bind 10.0.0.2 > /dev/null 2>&1 &
[4] 24249

$ sleep 1; sudo ip netns exec server ss -tulpn
Netid       State         Recv-Q        Send-Q               Local Address:Port               Peer Address:Port       Process
udp         UNCONN        0             0                         10.0.0.2:5353                    0.0.0.0:*           users:(("nc",pid=24243,fd=3))
tcp         LISTEN        0             1                        127.0.0.1:7001                    0.0.0.0:*           users:(("nc",pid=24230,fd=3))
tcp         LISTEN        0             5                         10.0.0.2:8080                    0.0.0.0:*           users:(("python3",pid=24256,fd=3))
tcp         LISTEN        0             1                          0.0.0.0:7000                    0.0.0.0:*           users:(("nc",pid=24216,fd=3))
```

**`ss -tulpn`** is the one to remember: **`-t`** TCP, **`-u`** UDP, **`-l`** the sockets listening, **`-p`** the process holding each, and **`-n`** numbers, not names. `-p` needs `sudo` for sockets that are not yours. The columns:

- **`Netid`**: the protocol.
- **`State`**: `LISTEN` for TCP, `UNCONN` for UDP, which has nothing to accept.
- **`Recv-Q`** and **`Send-Q`**: on a listening socket, the connections waiting for the program to take them, and how many may wait: `nc` asks for 1, Python for 5. On a connection, the bytes not yet read and the bytes not yet acknowledged.
- **`Local Address:Port`**: what the socket is bound to. **`0.0.0.0`** is every IPv4 address the machine has, now and later; `[::]` is every IPv6 address, and `*` every address of both kinds.
- **`Peer Address:Port`**: `0.0.0.0:*` for a socket that waits for anyone.
- **`Process`**: the program, its PID, and the file descriptor that is the socket.

Without **`-n`**, `ss` prints names from `/etc/services` where it has them:

```console runnable
$ sudo ip netns exec server ss -tul
Netid            State             Recv-Q            Send-Q                         Local Address:Port                             Peer Address:Port
udp              UNCONN            0                 0                                   10.0.0.2:mdns                                  0.0.0.0:*
tcp              LISTEN            0                 1                                  127.0.0.1:7001                                  0.0.0.0:*
tcp              LISTEN            0                 5                                   10.0.0.2:http-alt                              0.0.0.0:*
tcp              LISTEN            0                 1                                    0.0.0.0:bbs                                   0.0.0.0:*
```

`mdns` is 5353, `bbs` 7000 and `http-alt` 8080. 7001 has no name, so it stays a number.

## Which address

The address a program binds decides who can reach it. From `client`, **`nc -z`** tries to connect and sends nothing, and **`-v`** says what happened; a range tries each port:

```console runnable
$ sudo ip netns exec client nc -z -v -w 1 10.0.0.2 7000-7002
Connection to 10.0.0.2 7000 port [tcp/bbs] succeeded!
nc: connect to 10.0.0.2 port 7001 (tcp) failed: Connection refused
nc: connect to 10.0.0.2 port 7002 (tcp) failed: Connection refused

$ sudo ip netns exec server nc -z -v -w 1 127.0.0.1 7001
Connection to 127.0.0.1 7001 port [tcp/*] succeeded!
```

7000 answers, since `0.0.0.0` includes 10.0.0.2. 7001 refuses, with the RST of *TCP*: nothing listens on 10.0.0.2 port 7001, only on 127.0.0.1, which no other machine can reach, and from `server` itself it answers. `tcp/*` is `nc`'s way of saying the port has no name. A database or an admin page that should serve only its own machine binds `127.0.0.1`; one bound to `0.0.0.0` serves every network the machine is on.

## Who owns a port

A filter after `ss`'s options narrows the list: **`sport = :8080`** is the sockets whose source, local, port is 8080. **`lsof -i :PORT`** lists the open files that are sockets on a port, with the user, and **`fuser -v PORT/tcp`** the processes using it:

```console runnable
$ sudo ip netns exec server ss -tlnp 'sport = :8080'
State          Recv-Q         Send-Q                 Local Address:Port                   Peer Address:Port         Process
LISTEN         0              5                           10.0.0.2:8080                        0.0.0.0:*             users:(("python3",pid=24256,fd=3))

$ sudo ip netns exec server lsof -i :8080
COMMAND   PID USER FD   TYPE   DEVICE SIZE/OFF NODE NAME
python3 24256 root 3u  IPv4 10289105      0t0  TCP 10.0.0.2:http-alt (LISTEN)

$ sudo ip netns exec server fuser -v 8080/tcp
                     USER        PID ACCESS COMMAND
8080/tcp:            root      24256 F.... python3
```

`lsof` prints the port's name, `http-alt`, unless given **`-P`**, and `F` under `fuser`'s `ACCESS` is an open file. That a socket is an open file shows in **`/proc/PID/fd`**, the program's file descriptors; **`pgrep -n -f 'm http[.]server'`** is the newest process whose command line matches, the server itself, and the brackets keep the pattern from matching `pgrep`'s own:

```console runnable
$ sudo ls -l /proc/$(pgrep -n -f 'm http[.]server')/fd
total 0
lrwx------ 1 root root 64 Oct 30 12:23 0 -> /dev/pts/0
l-wx------ 1 root root 64 Oct 30 12:23 1 -> /dev/null
l-wx------ 1 root root 64 Oct 30 12:23 2 -> /dev/null
lrwx------ 1 root root 64 Oct 30 12:23 3 -> 'socket:[10289105]'

$ sudo ip netns exec server cat /proc/net/tcp | head -n 4
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:1B59 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 10289061 1 ffff000039b60000 100 0 0 10 0
   1: 0200000A:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 10289105 1 ffff000039b65a00 100 0 0 10 0
   2: 00000000:1B58 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 10289461 1 ffff0000379a0900 100 0 0 10 0
```

Descriptor 3 is `socket:[` and a number: the socket's inode, the `DEVICE` of `lsof`, and the `inode` column of **`/proc/net/tcp`**, the kernel's own table of the TCP sockets in this namespace, which older tools read; the listening ones come first. Its addresses are hexadecimal: `0200000A:1F90` is 10.0.0.2 with its bytes in the machine's order, backwards here, and port `1F90`, 8080. `st` `0A`, 10, is `LISTEN`. `0.0.0.0` is `00000000`, and `0100007F` 127.0.0.1.

## One port, many connections

Connect twice from `client` to port 7000, and leave both open; **`-d`** keeps the client from reading the terminal:

```console runnable
$ sudo ip netns exec client nc -d 10.0.0.2 7000 &
[5] 24387

$ sudo ip netns exec client nc -d 10.0.0.2 7000 &
[6] 24401

$ sleep 1; sudo ip netns exec client ss -tn state established
Recv-Q                   Send-Q                                     Local Address:Port                                      Peer Address:Port
0                        0                                               10.0.0.1:34804                                         10.0.0.2:7000
0                        0                                               10.0.0.1:34788                                         10.0.0.2:7000

$ sudo ip netns exec server ss -tnp state established
Recv-Q            Send-Q                       Local Address:Port                       Peer Address:Port             Process
0                 0                                 10.0.0.2:7000                           10.0.0.1:34788             users:(("nc",pid=24216,fd=4))
0                 0                                 10.0.0.2:7000                           10.0.0.1:34804

$ sudo ip netns exec server ss -tln 'sport = :7000'
State                Recv-Q               Send-Q                               Local Address:Port                               Peer Address:Port
LISTEN               1                    1                                          0.0.0.0:7000                                    0.0.0.0:*
```

**`state established`** leaves out the TIME-WAIT that `nc -z` left behind. The two connections share four of their five things, and differ in the client's port, picked by its kernel; a state filter drops the `State` column, since every line has the same one. On `server` only one has a process: `nc` takes one connection at a time, and the other waits in the listening socket's queue, which is the `1` under `Recv-Q`. The kernel finished its handshake regardless; a program that never takes its connections fills the queue, and then new ones wait or fail.

## One port, one listener

Two programs cannot both listen on one address and port. A second listener on 7000 fails when it binds:

```console runnable
$ sudo ip netns exec server socat TCP-LISTEN:7000 -; echo "exit $?"
2026/10/30 12:23:07 socat[24460] E bind(5, {AF=2 0.0.0.0:7000}, 16): Address already in use
exit 1

$ sudo ip netns exec server python3 -c 'import socket; socket.socket().bind(("0.0.0.0", 7000))' 2>&1 | tail -n 1
OSError: [Errno 98] Address already in use
```

`Address already in use` is the error, `EADDRINUSE`, and the first thing to look for with `ss -tlnp 'sport = :PORT'` when a service will not start. There is one way round it, on purpose: two sockets that both set **`SO_REUSEPORT`**, owned by one user, may share a port, and the kernel spreads new connections between them. OpenBSD's `nc` sets it, so a second `nc -l` on 7000 does not fail:

```console runnable
$ sudo ip netns exec server nc -d -k -l 7000 > /dev/null &
[7] 24485

$ sleep 1; sudo ip netns exec server ss -tlnp 'sport = :7000'
State           Recv-Q          Send-Q                   Local Address:Port                   Peer Address:Port         Process
LISTEN          0               1                              0.0.0.0:7000                        0.0.0.0:*             users:(("nc",pid=24492,fd=3))
LISTEN          1               1                              0.0.0.0:7000                        0.0.0.0:*             users:(("nc",pid=24216,fd=3))
```

## Ports below 1024

A program that is not root may not bind a port below **`net.ipv4.ip_unprivileged_port_start`**, 1024 by default, unless it has the capability **`CAP_NET_BIND_SERVICE`**: only the administrator can put a service on a well-known port. The setting is per network namespace. **`sudo -u learner`** runs a command as `learner`, inside the namespace:

```console runnable
$ sudo ip netns exec server sysctl net.ipv4.ip_unprivileged_port_start
net.ipv4.ip_unprivileged_port_start = 1024

$ sudo ip netns exec server sudo -u learner nc -l 10.0.0.2 80
nc: Permission denied

$ sudo ip netns exec server sudo -u learner nc -d -l 10.0.0.2 1024 &
[8] 24544

$ sleep 1; sudo ip netns exec server lsof -i :1024
COMMAND   PID    USER FD   TYPE   DEVICE SIZE/OFF NODE NAME
nc      24554 learner 3u  IPv4 10292354      0t0  TCP 10.0.0.2:1024 (LISTEN)
```

Port 80 is refused, and 1024, the first port anyone may use, is not. Lower the line, in this namespace alone, and 80 is anyone's too:

```console runnable
$ sudo ip netns exec server sysctl -w net.ipv4.ip_unprivileged_port_start=80
net.ipv4.ip_unprivileged_port_start = 80

$ sudo ip netns exec server sudo -u learner nc -d -l 10.0.0.2 80 &
[9] 24590

$ sleep 1; sudo ip netns exec server lsof -i :80
COMMAND   PID    USER FD   TYPE   DEVICE SIZE/OFF NODE NAME
nc      24600 learner 3u  IPv4 10291926      0t0  TCP 10.0.0.2:http (LISTEN)

$ sudo pkill -u learner -x nc
[8]-  Terminated                 sudo ip netns exec server sudo -u learner nc -d -l 10.0.0.2 1024
[9]+  Terminated                 sudo ip netns exec server sudo -u learner nc -d -l 10.0.0.2 80
```

Docker sets it to 0 in its containers, so that a web server in one can listen on port 80 without being root. **`pkill -u learner -x nc`** stops only `learner`'s `nc`s.

## The client's port

A client's port is **ephemeral**: the kernel picks a free one from **`net.ipv4.ip_local_port_range`** when the program connects, or binds to port 0:

```console runnable
$ sudo ip netns exec client sysctl net.ipv4.ip_local_port_range
net.ipv4.ip_local_port_range = 32768	60999
```

32768 to 60999, which is where the client ports above came from. A machine that opens many connections to one server and port can run out of them, since each needs its own; `nc -p PORT` picks one by hand.

## Cleaning up

```console runnable
$ sudo pkill -x nc; sudo pkill -f 'm http[.]server'; wait
[2]   Terminated                 sudo ip netns exec server nc -d -k -l 127.0.0.1 7001 > /dev/null
[1]   Terminated                 sudo ip netns exec server nc -d -k -l 7000 > /dev/null
[3]   Terminated                 sudo ip netns exec server nc -d -u -l 10.0.0.2 5353 > /dev/null
[5]   Terminated                 sudo ip netns exec client nc -d 10.0.0.2 7000
[6]-  Terminated                 sudo ip netns exec client nc -d 10.0.0.2 7000
[7]+  Terminated                 sudo ip netns exec server nc -d -k -l 7000 > /dev/null
[4]+  Terminated                 sudo ip netns exec server python3 -m http.server 8080 --bind 10.0.0.2 > /dev/null 2>&1

$ sudo ip -all netns delete
```

## Mistakes

- **Reading `/etc/services` as what is open.** It only names ports. `ss -tulpn` shows what is listening.
- **Binding `127.0.0.1` and expecting other machines to connect.** They get `Connection refused`. Bind `0.0.0.0`, or the one address they reach, and bind `127.0.0.1` for what must stay local.
- **Running `ss -tlnp` without `sudo`.** The `Process` column stays empty for sockets of other users; the sockets themselves still show.
- **Taking a port for a program.** Port 22 is usually SSH, and can be anything; `ss -tlnp` and `lsof -i` say what it really is.
- **Expecting a second `nc -l` on a busy port to fail.** OpenBSD's `nc` sets `SO_REUSEPORT`, so two share it. Most servers do not, and fail with `Address already in use`.

## Check yourself

```quiz
id: ps-socket
question: "What is the difference between a port and a socket?"
options:
  - text: "A port is a number in a TCP or UDP header; a socket is the kernel object a program holds, through a file descriptor, bound to an address and a port"
    correct: true
  - "They are two names for the same thing"
  - "A socket is a port on a switch"
  - "A port is the program, and a socket its process ID"
explain: "`ss -p` and `/proc/PID/fd` show the socket as a program's file descriptor."
```

```quiz
id: ps-any
question: "`ss -tln` shows `LISTEN ... 0.0.0.0:5432`. Who can connect to port 5432?"
options:
  - text: "Anyone who can reach any of the machine's IPv4 addresses, the loopback one included"
    correct: true
  - "Only programs on the same machine"
  - "Nobody: 0.0.0.0 is no address"
  - "Only the machine whose address is 0.0.0.0"
explain: "`0.0.0.0` binds every address. A firewall may still stand in the way, but the program accepts from all of them."
```

```quiz
id: ps-edit
question: "An administrator deletes the `ssh` line from `/etc/services`. What happens to the SSH server listening on port 22?"
options:
  - text: "Nothing: it keeps listening, and `ss -tl` prints `22` where it printed `ssh`"
    correct: true
  - "It stops at once"
  - "It cannot start again"
  - "Port 22 is closed by the firewall"
explain: "The file names ports for printing and looking up. Whether a port is open depends on what binds it."
```

```quiz
id: ps-priv
question: "`learner` runs a web server on port 443 and gets `Permission denied`. Why, and what would let it bind without running as root?"
options:
  - text: "Ports below `net.ipv4.ip_unprivileged_port_start`, 1024 by default, need root or `CAP_NET_BIND_SERVICE`; giving the program that capability, or lowering the setting, lets it bind"
    correct: true
  - "Port 443 is reserved for the kernel"
  - "Another program owns 443"
  - "`learner` has no network access"
explain: "A port in use gives `Address already in use`, not `Permission denied`."
```

```quiz
id: ps-many
question: "A web server on port 443 has 2000 open connections. How does the kernel tell them apart?"
options:
  - text: "By the client's address and port: each connection's five things, protocol, local address and port, remote address and port, differ in at least one"
    correct: true
  - "Each connection gets its own server port"
  - "By the order the packets arrive in"
  - "By the process ID of the client"
explain: "The server's side is the same for all 2000; the remote side differs."
```

```quiz
id: ps-backlog
question: "`ss -tln` shows a listening socket with `Recv-Q` 128 and `Send-Q` 128. What does that say?"
options:
  - text: "128 finished connections are waiting for the program to accept them, and the queue is full: the program is not keeping up"
    correct: true
  - "128 bytes are waiting to be read"
  - "128 clients are sending data at the same time"
  - "The socket is healthy and idle"
explain: "On a listening socket, `Recv-Q` is the queue and `Send-Q` its limit."
```

```command
id: ps-ss-cmd
question: "List every TCP and UDP socket that is listening, with numbers, and the process holding each."
accept:
  - "ss -tulpn"
  - "ss -tunlp"
  - "ss -lntup"
  - "ss -plunt"
  - "ss -tlpun"
  - "sudo ss -tulpn"
pattern: '^(sudo )?ss -[tulpn]{5}$'
explain: "`-t` TCP, `-u` UDP, `-l` listening, `-p` the process, `-n` numbers. With `sudo`, it shows every user's processes."
```

## Practice

```task
id: ps-owner
title: Who is listening
goal: |
  One program is listening on a TCP port in the namespace `server`. Write the port's number to `~/lab/how-networks-work/ports/port.txt`, and the program's name to `~/lab/how-networks-work/ports/prog.txt`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/ports; rm -f /home/learner/lab/how-networks-work/ports/port.txt /home/learner/lab/how-networks-work/ports/prog.txt
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add server; sudo ip -n server link set lo up
  sudo setsid -f ip netns exec server socat -u TCP-LISTEN:4242,reuseaddr,fork /dev/null < /dev/null > /dev/null 2>&1
  i=0; until sudo ip netns exec server ss -Htln 'sport = :4242' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 50 ] && break; sleep 0.1; done
hints:
  - '`ss -tlnp` lists the TCP sockets listening, with their programs.'
  - 'Run it in the namespace, with `sudo ip netns exec server`.'
  - 'The program is the name in `users:(("...",`.'
checks:
  - name: port.txt has the port
    run: |
      cat /home/learner/lab/how-networks-work/ports/port.txt 2>/dev/null || echo "no port.txt"
    expect: "4242"
  - name: prog.txt has the program
    run: |
      cat /home/learner/lab/how-networks-work/ports/prog.txt 2>/dev/null || echo "no prog.txt"
    expect: socat
solution: |
  cd ~/lab/how-networks-work/ports; echo 4242 > port.txt; sudo ip netns exec server ss -Htlnp | sed 's/.*users:(("\([^"]*\)".*/\1/' > prog.txt
```

```task
id: ps-local
title: For this machine only
goal: |
  Start a program in `server` that listens on TCP port 8443 for connections from `server` itself, through the loopback address, and refuses `client`, which reaches `server` at `10.0.0.2`. Keep it running.
setup: |
  for n in client server; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add client; sudo ip netns add server
  sudo ip -n client link add eth0 type veth peer eth0 netns server
  sudo ip -n client addr add 10.0.0.1/24 dev eth0; sudo ip -n server addr add 10.0.0.2/24 dev eth0
  sudo ip -n client link set eth0 up; sudo ip -n server link set eth0 up; sudo ip -n server link set lo up
hints:
  - 'The address a program binds decides who can reach it.'
  - '`nc -l ADDRESS PORT` listens on one address, and `-k` keeps it listening.'
  - 'Run it with `sudo ip netns exec server`, and `&` to keep it in the background.'
checks:
  - name: something listens on 127.0.0.1:8443 alone
    run: |
      i=0; until sudo ip netns exec server ss -Htln 'sport = :8443' | grep -q LISTEN; do i=$((i + 1)); [ $i -gt 20 ] && break; sleep 0.1; done
      sudo ip netns exec server ss -Htln 'sport = :8443' | awk '{print $4}'
    expect: "127.0.0.1:8443"
  - name: client is refused
    run: |
      sudo ip netns exec client nc -z -w 1 10.0.0.2 8443 2>/dev/null && echo "client connected" || echo "client refused"
    expect: client refused
solution: |
  sudo ip netns exec server nc -d -k -l 127.0.0.1 8443 > /dev/null &
```

```task
id: ps-names
title: Names for numbers
goal: |
  Write the names `/etc/services` gives to TCP ports 25, 110 and 143, the first name of each, one per line in that order, to `~/lab/how-networks-work/ports/names.txt`.
setup: |
  mkdir -p /home/learner/lab/how-networks-work/ports; rm -f /home/learner/lab/how-networks-work/ports/names.txt
hints:
  - '`getent services PORT/tcp` prints the line for a port.'
  - 'The name is its first word; `awk ''{print $1}''` prints it.'
  - 'Do not guess: one of them is not the name you know it by.'
checks:
  - name: names.txt has the three names
    run: |
      cat /home/learner/lab/how-networks-work/ports/names.txt 2>/dev/null || echo "no names.txt"
    expect: "smtp\npop3\nimap2"
solution: |
  for p in 25 110 143; do getent services $p/tcp | awk '{print $1}'; done > ~/lab/how-networks-work/ports/names.txt
```
