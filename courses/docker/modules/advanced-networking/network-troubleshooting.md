---
id: network-troubleshooting
title: Troubleshooting container networks
summary: "When a connection to a container fails, work through five questions from the inside out: is the process listening, does the name resolve, is there a route, does a rule drop or rewrite it, do packets arrive. Read sockets in /proc and with nsenter, test names the way applications resolve them, find the dropping rule with counters, conntrack and an nftables trace, read captures on a veth and on every interface at once, and repair what host network software does to Docker's interfaces."
minutes: 45
objectives:
  - "Diagnose a failing connection with five questions in a fixed order, and tell a reset, a timeout and \"Network unreachable\" apart"
  - Inspect a container's sockets, names and routes from the node with nsenter, /proc and a container sharing its namespace, including images with no tools
  - Find the rule that drops a packet with counters, the conntrack table and an nftables trace
  - Capture on a container's veth or on every interface at once, and read the handshake, NAT and SYN retransmissions
  - "Recognise and repair what host network software does to Docker's interfaces: forwarding off for one interface, a bridge without its address, a deleted bridge"
sources:
  - title: Networking overview
    url: https://docs.docker.com/engine/network/
  - title: "docker container run: --network container:"
    url: https://docs.docker.com/reference/cli/docker/container/run/#network
  - title: "Troubleshooting the Docker daemon: Networking"
    url: https://docs.docker.com/engine/daemon/troubleshoot/#networking
  - title: nicolaka/netshoot
    url: https://github.com/nicolaka/netshoot
resources:
  - title: "tcpdump(1)"
    url: https://www.tcpdump.org/manpages/tcpdump.1.html
    kind: reference
    note: "Capture options, filter expressions and the output format, including TCP flags."
  - title: "pcap-filter(7)"
    url: https://www.tcpdump.org/manpages/pcap-filter.7.html
    kind: reference
    note: "The filter language: hosts, ports, tcp[tcpflags] and why such expressions match IPv4 only."
  - title: "A tcpdump tutorial with examples (Daniel Miessler)"
    url: https://danielmiessler.com/p/tcpdump/
    kind: article
    note: "The filters and flags you will use most, with worked examples."
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
    kind: reference
    note: "Listing listening sockets with the addresses they are bound to and their owning process."
  - title: "nftables wiki: Ruleset debug/tracing"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Ruleset_debug/tracing
    kind: reference
    note: "Setting nftrace in a chain of your own and reading nft monitor trace."
  - title: "Linux kernel: IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
    kind: reference
    note: "ip_forward, the per-interface forwarding switches, tcp_syn_retries and tcp_syn_linear_timeouts."
---

This lesson runs on node1 and uses node2 (`172.19.0.4`) as a client on the same LAN. node1 is `172.19.0.3`, and the registry mirror both nodes pull through, at `172.19.0.2` port 5000, stands in for "somewhere outside". Everything was run on Docker 29.8.1 with kernel 6.12.

## Five questions, in order

"The container can't be reached" has many causes, from a server listening on the wrong address to a bridge that another program took away. Asking the same questions in the same order finds the cause quickly: each one rules a layer in or out, and the lower layers take seconds to check.

```diagram net-debug-ladder
Start with the process and work outwards; each step rules a layer in or out.
```

1. **Is the process listening, and on which address and port?**
2. **Does the name resolve**, to the address you expect, the way the application resolves it?
3. **Is there a route** from the client to that address, and back?
4. **Does a rule drop or rewrite the packets?** Counters, the conntrack table and a trace tell.
5. **Do packets arrive, and do replies leave?** A capture settles any argument.

The lab for the whole lesson: web publishing port 8080 on the default bridge, and two containers on a network of their own, app (a shell to test from) and api (another nginx):

```bash runnable
docker run -d --name web -p 8080:80 nginx:alpine
docker network create appnet
docker run -d --name app --network appnet alpine sleep 1d
docker run -d --name api --network appnet nginx:alpine
```

## 1. Is the process listening?

Start with what Docker says it set up:

```console runnable
$ docker ps --format 'table {{.Names}}\t{{.Networks}}\t{{.Ports}}'
NAMES     NETWORKS   PORTS
api       appnet     80/tcp
app       appnet
web       bridge     0.0.0.0:8080->80/tcp, [::]:8080->80/tcp
```

`--format 'table ...'` picks the columns: name, networks and ports. web's `0.0.0.0:8080->80/tcp, [::]:8080->80/tcp` reads "port 8080 on every IPv4 and every IPv6 address of the node, sent to port 80 of the container". api shows `80/tcp` with no arrow: the image declares port 80 (`EXPOSE`), and nothing publishes it. app shows nothing at all. `docker port` lists only the published ports, one line per host address:

```console runnable
$ docker port web
80/tcp -> 0.0.0.0:8080
80/tcp -> [::]:8080
```

That is Docker's side of it. Whether anything answers on port 80 inside the container is a separate question. A socket belongs to one network namespace, so `ss` or `netstat` on the node does not list the container's sockets; the tools have to run in the container's namespace.

### netstat, ss and /proc

nginx:alpine has BusyBox, whose `netstat` lists sockets:

```console runnable
$ docker exec web netstat -ltnp
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       PID/Program name
tcp        0      0 0.0.0.0:80              0.0.0.0:*               LISTEN      1/nginx: master pro
tcp        0      0 :::80                   :::*                    LISTEN      1/nginx: master pro
```

`-l` lists listening sockets only, `-t` TCP only, `-n` prints numbers instead of names, and `-p` adds the process, here PID 1, the nginx master process (the column is cut at 20 characters). `0.0.0.0:80` is port 80 on every IPv4 address of the container, `:::80` port 80 on every IPv6 address. The `Foreign Address` of a listening socket is always a wildcard: it waits for anyone.

From the node, without touching the container, `nsenter` runs the node's own `ss` inside the container's network namespace, with `sudo` because entering it is root's (the [[under-the-hood]] module covers namespaces):

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); echo $pid; sudo nsenter -t $pid -n ss -ltnp
87965
State  Recv-Q Send-Q Local Address:Port Peer Address:PortProcess
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*    users:(("nginx",pid=88052,fd=6),("nginx",pid=88051,fd=6),("nginx",pid=88050,fd=6),("nginx",pid=88049,fd=6),("nginx",pid=87965,fd=6))
LISTEN 0      511             [::]:80           [::]:*    users:(("nginx",pid=88052,fd=7),("nginx",pid=88051,fd=7),("nginx",pid=88050,fd=7),("nginx",pid=88049,fd=7),("nginx",pid=87965,fd=7))
```

`docker inspect -f '{{.State.Pid}}'` prints the container's main process as the node numbers it, 87965. `nsenter -t 87965 -n` enters that process's network namespace (`-n`, and only that one) and runs `ss` there. Everything else stays the node's, including the list of processes, which is why `ss -p` can name them: 87965 is the nginx master, and the other four are its worker processes, all holding the same listening sockets (`fd=6` for IPv4, `fd=7` for IPv6). The columns:

| Column | Here | Meaning |
|---|---|---|
| `State` | `LISTEN` | waiting for connections |
| `Recv-Q` | `0` | for a listening socket: connections that finished their handshake and wait for the program to accept them |
| `Send-Q` | `511` | for a listening socket: the most that may wait, the backlog the program asked for (nginx's default on Linux is 511) |
| `Local Address:Port` | `0.0.0.0:80`, `[::]:80` | where it listens |
| `Peer Address:Port` | `0.0.0.0:*` | anyone |
| `Process` | `users:(("nginx",pid=88052,fd=6),...)` | every process holding the socket, with its file descriptor number |

A `Recv-Q` that climbs towards `Send-Q` means the program stopped accepting: the kernel still completes the handshakes, and nobody picks the connections up.

On the node itself, port 8080 belongs to docker-proxy, one process per address family (*How publishing works* covers it), with its own backlog of 4096:

```console runnable
$ sudo ss -ltnp | grep -E 'State|8080'
State  Recv-Q Send-Q Local Address:Port  Peer Address:PortProcess
LISTEN 0      4096         0.0.0.0:8080       0.0.0.0:*    users:(("docker-proxy",pid=87979,fd=8))
LISTEN 0      4096            [::]:8080          [::]:*    users:(("docker-proxy",pid=87985,fd=8))
```

docker-proxy listens whether or not anything answers inside the container. It is part of publishing, not proof that the server is up.

The tool-free way is the kernel's own socket table. For any process, `/proc/<pid>/net/tcp` is the IPv4 TCP table of the namespace that process is in, so the node can read a container's without entering it:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); head -3 /proc/$pid/net/tcp
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 00000000:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 4606253 1 0000000009c2746c 100 0 0 10 0
```

One line per socket, in hexadecimal. `local_address` `00000000:0050` is address 0.0.0.0 and port 0x50, which is 80. `rem_address` is all zeros for a listening socket. `st` is the state: `0A` is LISTEN, in the kernel's numbering (`01` ESTABLISHED, `02` SYN_SENT, `03` SYN_RECV, `06` TIME_WAIT, `0A` LISTEN). `uid` 0 is the owner, root, and `inode` 4606253 identifies the socket. IPv6 sockets are in `/proc/<pid>/net/tcp6`.

### Images with no tools

Build an image that has nothing but a web server: BusyBox's binary, copied under the name `httpd` (BusyBox runs the tool it is named after), with the C library it needs:

```console runnable
$ cat ~/Dockerfile.bare; docker build -q -t bare - < ~/Dockerfile.bare >/dev/null; docker run -d --name bare -p 8081:80 bare >/dev/null; docker exec bare netstat -ltn; echo exit $?
FROM busybox:1.37 AS bb
FROM scratch
COPY --from=bb /lib /lib
COPY --from=bb /bin/busybox /bin/httpd
ENTRYPOINT ["/bin/httpd", "-f", "-p", "80", "-h", "/"]
OCI runtime exec failed: exec failed: unable to start container process: exec: "netstat": executable file not found in $PATH
exit 127
```

`docker build -q -t bare - < file` builds from a Dockerfile read on standard input, with no build context, which `COPY --from` does not need; `-q` prints only the image ID, thrown away here. `docker exec` runs a program from the container's own file system, and there is no `netstat` in it: "executable file not found in $PATH", exit status 127.

The second way in is a container that joins bare's network namespace and brings its own tools. The docs: "you can attach a container to another container's networking stack directly, using the `--network container:<name|id>` flag format" (from the docs). *Host, none and container networking* in [[networking]] covers the mode:

```console runnable
$ docker run --rm --network container:bare alpine netstat -ltn
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 :::80                   :::*                    LISTEN
```

This is alpine's `netstat`, in bare's namespace. There is one socket, `:::80`. The same from the node:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' bare); sudo nsenter -t $pid -n ss -ltnp; head -2 /proc/$pid/net/tcp
State  Recv-Q Send-Q Local Address:Port Peer Address:PortProcess
LISTEN 0      9                  *:80              *:*    users:(("httpd",pid=88399,fd=3))
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
```

`ss` shows `*:80`, and the IPv4 table in /proc has only its header line: BusyBox httpd opened a single IPv6 socket. It takes IPv4 connections too:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' bare); cat /proc/$pid/net/tcp6 | cut -c1-60; sysctl net.ipv6.bindv6only
  sl  local_address                         remote_address
   0: 00000000000000000000000000000000:0050 0000000000000000
net.ipv6.bindv6only = 0
```

`/proc/<pid>/net/tcp6` holds the socket (address all zeros, `::`, port `0050`). With `net.ipv6.bindv6only` at 0, an IPv6 socket bound to `::` also accepts IPv4 connections, which reach the program as IPv4-mapped addresses such as `::ffff:172.19.0.4`, unless the program sets the socket option `IPV6_V6ONLY`. nginx opened two sockets, one per family; BusyBox httpd one, for both.

`nicolaka/netshoot` is an image built for the second way: according to its README, a network troubleshooting toolbox with tcpdump, dig, curl, iperf3, mtr, nmap and many more, used as `docker run --rm -it --network container:web nicolaka/netshoot`. This lesson uses the node's own tools instead. Docker Desktop's `docker debug` does the same job with a toolbox of its own; *Debugging apps in containers* in [[developer-workflows]] covers it.

### A server on the wrong address

The classic fault is a server that listens only on `127.0.0.1`. It works in development, where the client runs on the same machine, and fails in a container, where every client comes in through `eth0`. BusyBox's `httpd`, told to listen on `127.0.0.1:80`, with a folder holding one page:

```console runnable
$ docker run -d --name shop -p 8088:80 -v /home/learner/lab/shop:/www:ro busybox:1.37 httpd -f -p 127.0.0.1:80 -h /www >/dev/null; sleep 1; curl -sS localhost:8088; echo exit $?; ssh node2 'curl -sS node1:8088; echo exit $?'
curl: (56) Recv failure: Connection reset by peer
exit 56
curl: (7) Failed to connect to node1:8088 after 1 ms: Could not connect to server
exit 7
```

Two clients, two errors:

- From node1, `localhost:8088` reaches docker-proxy, which accepts the connection, fails to connect to the container, and closes the client's connection with a reset: curl's error 56, "Recv failure: Connection reset by peer".
- From node2, the DNAT rule sends the SYN straight to the container's `eth0` address, where nothing listens. The container's kernel answers with a reset at once, and curl reports error 7, "Could not connect to server", after 1 ms.

`netstat` inside the container shows why, and the container's command shows who asked for it (`{{.Path}}` is the program, `{{.Args}}` its arguments):

```console runnable
$ docker exec shop netstat -ltn; docker inspect -f '{{.Path}} {{.Args}}' shop
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 127.0.0.1:80            0.0.0.0:*               LISTEN
httpd [-f -p 127.0.0.1:80 -h /www]
```

In /proc, `0100007F` is 127.0.0.1 with its four bytes in reverse order: the kernel prints the 32-bit address as a number in the machine's byte order, which is little-endian here.

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' shop); head -2 /proc/$pid/net/tcp
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:0050 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 4608229 1 00000000652b8d19 100 0 0 10 0
```

The fix is in the application's configuration: listen on `0.0.0.0` or `::`, and let publishing decide who may reach it. The task *The shop that will not open* has you do it.

A server on the wrong port fails the same way. This one listens on 8000, and publishing sends 8089 to port 80:

```console runnable
$ docker run -d --name shop2 -p 8089:80 -v /home/learner/lab/shop:/www:ro busybox:1.37 httpd -f -p 8000 -h /www >/dev/null; sleep 1; ssh node2 'curl -sS node1:8089; echo exit $?'; docker port shop2; docker exec shop2 netstat -ltn
curl: (7) Failed to connect to node1:8089 after 1 ms: Could not connect to server
exit 7
80/tcp -> 0.0.0.0:8089
80/tcp -> [::]:8089
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 :::8000                 :::*                    LISTEN
```

`docker port` says port 80; `netstat` says 8000. A container that is not running fails with the same error again:

```console runnable
$ docker stop shop2 >/dev/null; docker ps -a --filter name=shop2 --format '{{.Names}} {{.Status}} [{{.Ports}}]'; ssh node2 'curl -sS node1:8089; echo exit $?'
shop2 Exited (137) Less than a second ago []
curl: (7) Failed to connect to node1:8089 after 0 ms: Could not connect to server
exit 7
```

Docker removes a stopped container's port mappings (the empty `[]`), and the DNAT rule and docker-proxy go with them, so node2's SYN reaches node1 itself, where nothing listens on 8089 either. (`Exited (137)` means `docker stop` had to kill it: BusyBox httpd, as PID 1, ignores the polite SIGTERM; *PID 1, init, and graceful shutdown* in [[production]] explains.) The error alone does not tell the three faults apart; `docker ps`, `docker port` and `netstat` do. Publishing the port the server really uses fixes the second one:

```console runnable
$ docker rm -f -v shop2 >/dev/null; docker run -d --name shop2 -p 8089:8000 -v /home/learner/lab/shop:/www:ro busybox:1.37 httpd -f -p 8000 -h /www >/dev/null; sleep 1; ssh node2 'curl -sS node1:8089'
shop is open
```

```task
id: fix-listen
title: The shop that will not open
goal: "Container **shop** serves `~/lab/shop` with BusyBox httpd and publishes port 8088, yet `curl localhost:8088` fails. Find out why and fix it, so that node1 and node2 both get the page at port 8088 of node1. Keep the name shop, the image and the directory."
hints:
  - "Work through the questions: start with what shop listens on."
  - "`docker inspect -f '{{.Config.Cmd}}' shop` shows how it was started."
setup: |
  mkdir -p /home/learner/lab/shop && echo 'shop is open' > /home/learner/lab/shop/index.html
  docker rm -f shop >/dev/null 2>&1
  docker run -d --name shop -p 8088:80 -v /home/learner/lab/shop:/www:ro busybox:1.37 httpd -f -p 127.0.0.1:80 -h /www >/dev/null
checks:
  - name: node1 gets the page
    run: curl -s --max-time 3 localhost:8088
    expect: shop is open
    within: 10
  - name: node2 gets the page
    node: 2
    run: curl -s --max-time 3 node1:8088
    expect: shop is open
    within: 10
  - name: shop still serves ~/lab/shop with busybox
    run: docker inspect -f '{{.Config.Image}} {{range .Mounts}}{{.Source}}{{end}}' shop
    match: 'busybox(:[0-9.]+)? /home/learner/lab/shop'
solution: |
  docker rm -f shop
  docker run -d --name shop -p 8088:80 -v /home/learner/lab/shop:/www:ro busybox:1.37 httpd -f -p 80 -h /www
```

```command
id: ns-listen
question: "From node1, list the listening TCP sockets in container web's network namespace, with the processes that own them, using the node's own ss."
accept:
  - nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -n ss -ltnp
  - sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -n ss -ltnp
pattern: '^(?:sudo )?nsenter -t \$\(docker (container )?inspect (-f|--format)[ =]([''"])\{\{ ?\.State\.Pid ?\}\}\3 web\) -n ss -(?![ltnp]*([ltnp])[ltnp]*\4)[ltnp]{4}$'
placeholder: nsenter -t …
```

## 2. Does the name resolve?

A client connects to an address, not a name. If the name resolves to the wrong address, or to none, every later question is about the wrong target. On a user-defined network, Docker's embedded DNS server at `127.0.0.11` answers with container names (*Inside the embedded DNS server* covers it in full). The quick test is `nslookup`, which alpine's BusyBox has:

```console runnable
$ docker exec app nslookup api
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:
Name:	api
Address: 172.18.0.3

Non-authoritative answer:
```

`Server: 127.0.0.11` and `Address: 127.0.0.11:53` are the server that answered and its port. `Non-authoritative answer` means the server is not the official source for the name, which is what every forwarding or caching server says. `Name: api`, `Address: 172.18.0.3` is the answer. BusyBox's `nslookup` asks for both an IPv4 (A) and an IPv6 (AAAA) record, and prints one block for each: the second block is empty because appnet has no IPv6 addresses.

A name that does not resolve looks almost the same:

```console runnable
$ docker exec app nslookup web; echo exit $?
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:

Non-authoritative answer:

exit 0
```

Two empty blocks, and exit status 0. web is on the default bridge, the embedded DNS server knows nothing about it, and BusyBox's `nslookup` still reports success. A script that tests `nslookup web && ...` would carry on. `getent` asks the way an application does, through the C library's resolver, and its exit status means something:

```console runnable
$ docker exec app getent hosts api; echo exit $?; docker exec app getent hosts web; echo exit $?
172.18.0.3        api  api
exit 0
exit 2
```

`getent hosts api` prints the address followed by the name, here twice; exit 0. For web it prints nothing and exits with 2, the status the getent(1) manual gives for "One or more supplied key could not be found in the database."

The resolver configuration says which server a container asks at all. *DNS, hostnames, and hosts entries* in [[networking]] covers every line; here, the `grep` keeps only the lines that matter:

```console runnable
$ docker exec app grep -E '^(nameserver|search|options)' /etc/resolv.conf; docker exec web grep -E '^(nameserver|search|options)' /etc/resolv.conf
nameserver 127.0.0.11
options ndots:0
nameserver 8.8.8.8
nameserver 8.8.4.4
options ndots:0
```

app, on a user-defined network, asks `127.0.0.11`. web, on the default bridge, has no embedded server: Docker copies the node's resolvers into it, but the node (itself a container here) uses `127.0.0.11`, a loopback address that means nothing in another namespace, so Docker fell back to Google's public servers `8.8.8.8` and `8.8.4.4`. A container on the default bridge cannot resolve container names at all, whatever you do to its DNS settings; move it to a user-defined network (*The default bridge network* in [[networking]] shows why).

Compare the answer with what Docker says the addresses are. `{{range .Containers}}` walks the network's endpoints, and `.IPv4Address` is each one's address with its prefix length:

```console runnable
$ docker network inspect -f '{{range .Containers}}{{.Name}}={{.IPv4Address}} {{end}}' appnet
app=172.18.0.2/16 api=172.18.0.3/16
```

`api=172.18.0.3/16` matches the DNS answer. `nsenter` with the node's `dig` asks the embedded server directly, from the node, inside app's namespace (the server listens only in the container's namespace, on its loopback address). `+short` prints the answer and nothing else:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' app); sudo nsenter -t $pid -n dig +short @127.0.0.11 api
172.18.0.3
```

### When /etc/hosts disagrees

The C library reads `/etc/hosts` before it asks any DNS server. `--add-host api=10.9.9.9` writes such a line into a third container's hosts file:

```console runnable
$ docker run -d --name app2 --network appnet --add-host api=10.9.9.9 alpine sleep 1d >/dev/null; docker exec app2 getent hosts api; docker exec app2 wget -q -T 3 -O /dev/null http://api/; echo exit $?; docker exec app2 grep -w api /etc/hosts
10.9.9.9          api  api
wget: download timed out
exit 1
10.9.9.9	api
```

`getent` returns `10.9.9.9`, `wget` tries to connect to it and gives up after 3 seconds (`-T 3`): no host has that address. The hosts file shows the line `--add-host` wrote (`grep -w` matches `api` as a whole word only). Now ask `nslookup`:

```console runnable
$ docker exec app2 nslookup api
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:

Non-authoritative answer:
Name:	api
Address: 172.18.0.3
```

`nslookup` says `172.18.0.3`. It talks to the DNS server directly and never reads `/etc/hosts`, so it can show the right answer while the application gets the wrong one. The blocks also came back in the other order this time: the server answers the two questions separately, and BusyBox prints them as they arrive. Test names with `getent` (or the application itself), and look at `/etc/hosts` when `getent` and `nslookup` disagree.

## 3. Is there a route?

A packet leaves a container through the route that matches its destination best. A container on a bridge network has two routes, printed by `ip route`:

```console runnable
$ docker exec app ip route
default via 172.18.0.1 dev eth0
172.18.0.0/16 dev eth0 scope link  src 172.18.0.2
```

- `default via 172.18.0.1 dev eth0` sends everything not matched by a more specific route to the network's gateway, which is the bridge on the node.
- `172.18.0.0/16 dev eth0 scope link src 172.18.0.2` is the network itself: these addresses are on the same link and are reached directly, with `172.18.0.2` as the source address. The kernel added it with the address.

`ip route get` shows which route the kernel would pick for one destination, without sending anything. This is the node's `ip`, run in app's namespace with `nsenter`:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' app); sudo nsenter -t $pid -n ip route get 172.19.0.2
172.19.0.2 via 172.18.0.1 dev eth0 src 172.18.0.2 uid 0
    cache
```

To reach the mirror at `172.19.0.2`, app sends to `172.18.0.1` on `eth0`, from `172.18.0.2`. `uid 0` is the user the lookup was done for, and `cache` is a leftover of the old routing cache, printed by every lookup. On the node, every container address is on a bridge:

```console runnable
$ ip route get 172.18.0.3; ip route get 172.17.0.2
172.18.0.3 dev br-0fd447a206c6 src 172.18.0.1 uid 1000
    cache
172.17.0.2 dev docker0 src 172.17.0.1 uid 1000
    cache
```

`172.18.0.3 dev br-0fd447a206c6 src 172.18.0.1`: the node reaches api on appnet's bridge (named `br-` and the first 12 characters of the network ID) from the bridge's own address. web is on `docker0`. The node's whole table:

```console runnable
$ ip route
default via 172.19.0.1 dev eth0
172.17.0.0/16 dev docker0 proto kernel scope link src 172.17.0.1
172.18.0.0/16 dev br-0fd447a206c6 proto kernel scope link src 172.18.0.1
172.19.0.0/16 dev eth0 proto kernel scope link src 172.19.0.3
```

Three routes say `proto kernel`: the kernel added them when an address was set on an interface (`172.17.0.1/16` on docker0, `172.18.0.1/16` on the bridge, `172.19.0.3/16` on eth0). Docker adds no routes of its own; it adds addresses to bridges, and routes follow. That is also why the routes vanish when the address does, which the section on host software below shows.

Every Docker host picks its subnets from the same pools, so other machines have no route to a node's containers, and often the same subnet of their own. node2 is a Docker host too:

```console runnable
$ ssh node2 'ip route get 172.17.0.2; ip route'
172.17.0.2 dev docker0 src 172.17.0.1 uid 1000
    cache
default via 172.19.0.1 dev eth0
172.17.0.0/16 dev docker0 proto kernel scope link src 172.17.0.1 linkdown
172.19.0.0/16 dev eth0 proto kernel scope link src 172.19.0.4
```

node2 would send to `172.17.0.2` through its own `docker0`, which has no carrier (`linkdown`): no container is attached to it. That is why the rest of the lesson reaches web through a published port on node1's own address, never through `172.17.0.2`. Reaching container addresses from other machines takes routes on those machines and no NAT on the node; *How publishing works* does it in the task *Reach a container with no NAT*.

### No route, and a timeout

A network made with `--internal` has no gateway, so its containers get no default route:

```console runnable
$ docker network create --internal isolated >/dev/null; docker run -d --name inner --network isolated alpine sleep 1d >/dev/null; docker exec inner ip route; docker exec inner wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?
172.20.0.0/16 dev eth0 scope link  src 172.20.0.2
wget: can't connect to remote host (172.19.0.2): Network unreachable
exit 1
```

The only route is the network itself. `Network unreachable` comes at once: the kernel found no route and refused to send. That error always means the sender's own routing table. A packet that has a route and is dropped later fails differently:

```console runnable
$ docker exec app wget -q -T 3 -O /dev/null http://172.17.0.2/; echo exit $?
wget: download timed out
exit 1
```

app has a default route, so the packet to web's address (on another bridge) leaves, and nothing comes back: `wget` gives up after 3 seconds. A timeout means the packet went somewhere and something on the way dropped it or its reply, which is question 4.

## 4. Does a rule drop or rewrite?

When a route exists and packets still vanish, a rule dropped them, or NAT sent them somewhere else. iptables keeps a count for every rule, and a counter that grows while you test points at the rule.

### Counters

Why did app's packet to web vanish? Docker isolates networks from each other in the `raw` table: one rule per container drops packets for its address that arrive on any interface other than its own network's bridge. Zero the counters with `-Z`, try again, and list them with `-v`:

```console runnable
$ sudo iptables -t raw -Z PREROUTING; docker exec app wget -q -T 3 -O /dev/null http://172.17.0.2/; echo exit $?; sudo iptables -t raw -L PREROUTING -v -n
wget: download timed out
exit 1
Chain PREROUTING (policy ACCEPT 0 packets, 0 bytes)
 pkts bytes target     prot opt in     out     source               destination
    3   180 DROP       all  --  !docker0 *       0.0.0.0/0            172.17.0.2
    0     0 DROP       all  --  !br-0fd447a206c6 *       0.0.0.0/0            172.18.0.2
    0     0 DROP       all  --  !br-0fd447a206c6 *       0.0.0.0/0            172.18.0.3
    0     0 DROP       all  --  !docker0 *       0.0.0.0/0            172.17.0.3
    0     0 DROP       all  --  !docker0 *       0.0.0.0/0            172.17.0.4
    0     0 DROP       all  --  !docker0 *       0.0.0.0/0            172.17.0.5
    0     0 DROP       all  --  !br-0fd447a206c6 *       0.0.0.0/0            172.18.0.4
```

`-t raw -Z PREROUTING` resets the chain's counters to 0. After one failed attempt, the rule `DROP all -- !docker0 * 0.0.0.0/0 172.17.0.2` (anything arriving on an interface other than docker0, for 172.17.0.2) has counted 3 packets, 180 bytes: the SYN and two retransmissions, 60 bytes each. The other rules are the same for every other container on the node. The fix is not a firewall change but a network: `docker network connect bridge app` would give app an interface on docker0. *Filtering traffic to containers* explains every chain.

Rules you add yourself go in `DOCKER-USER`, the chain Docker never rewrites. Drop node2's TCP packets there and try both clients:

```console runnable
$ sudo iptables -I DOCKER-USER -s 172.19.0.4 -p tcp -j DROP; ssh node2 "curl -sS -o /dev/null --max-time 3 node1:8080; echo exit \$?"; curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 localhost:8080
curl: (28) Connection timed out after 3005 milliseconds
exit 28
200
```

`-I DOCKER-USER` inserts the rule at the top of the chain; `-s 172.19.0.4` matches node2's address and `-p tcp` TCP. node2 times out (curl's error 28 after 3 seconds, `--max-time 3`), while node1's own `localhost:8080` still answers 200: its packets come through docker-proxy and are never forwarded, so `FORWARD` and its `DOCKER-USER` chain never see them. The rule and its counter, with numbers to delete it by:

```console runnable
$ sudo iptables -L DOCKER-USER -v -n --line-numbers
Chain DOCKER-USER (1 references)
num   pkts bytes target     prot opt in     out     source               destination
1        3   180 DROP       tcp  --  *      *       172.19.0.4           0.0.0.0/0
```

`-L DOCKER-USER` lists the chain, `-v` adds the counters and interfaces, `-n` prints numbers instead of names (no slow DNS lookups), and `--line-numbers` adds the `num` column. The rule dropped 3 packets, 180 bytes. `(1 references)` means one rule jumps to the chain: `FORWARD`'s.

```command
id: user-rules
question: "List the rules in the DOCKER-USER chain with their packet counters, numeric addresses and rule numbers."
accept:
  - iptables -L DOCKER-USER -v -n --line-numbers
pattern: '^iptables -L DOCKER-USER (-v -n|-n -v|-vn|-nv) --line(-numbers)?$|^iptables -(nvL|vnL) DOCKER-USER --line(-numbers)?$'
placeholder: iptables -L …
```

### Connection tracking

The conntrack table holds every connection that passed through the node's NAT and filters: its addresses before and after NAT, and its state. A connection dropped in `FORWARD` leaves nothing there:

```console runnable
$ sudo conntrack -L -p tcp --orig-port-dst 8080 2>&1
conntrack v1.4.9 (conntrack-tools): 0 flow entries have been shown.
```

`-p tcp --orig-port-dst 8080` keeps the connections whose original destination port was 8080. None. The kernel creates a conntrack entry for the first packet when it arrives, but keeps it only if the packet leaves the node or is delivered: an entry is confirmed at the very end of the packet's path. A packet dropped in `FORWARD` never gets there, so a missing entry says the first packet never made it through.

### A trace

Counters say which rule matched; a trace shows every chain a packet went through, and the verdict at each. nftables traces packets that have the `nftrace` mark. iptables on the node is the nf_tables flavour (`iptables --version` prints `iptables v1.8.13 (nf_tables)`), which stores its rules in nftables, so the trace shows them too; matches and targets nftables has no native form for appear as `xt match` and `xt target`. Mark node2's SYNs in a table of your own, at a priority that runs before everything else, and watch:

```console runnable
$ sudo nft add table ip trace; sudo nft add chain ip trace pre '{ type filter hook prerouting priority raw - 1; }'; sudo nft add rule ip trace pre ip saddr 172.19.0.4 tcp dport 8080 tcp flags syn meta nftrace set 1; sudo nft monitor trace > ~/trace.txt & mp=$!; sleep 1; ssh node2 'curl -s -o /dev/null --max-time 2 node1:8080'; kill $mp; cat ~/trace.txt
trace id 0e83e0b1 ip trace pre packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 23818 ip length 60 tcp sport 39270 tcp dport 8080 tcp flags == syn tcp window 64240
trace id 0e83e0b1 ip trace pre rule ip saddr 172.19.0.4 tcp dport 8080 tcp flags syn meta nftrace set 1 (verdict continue)
trace id 0e83e0b1 ip trace pre policy accept
trace id 0e83e0b1 ip raw PREROUTING packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 23818 ip length 60 tcp sport 39270 tcp dport 8080 tcp flags == syn tcp window 64240
trace id 0e83e0b1 ip raw PREROUTING policy accept
trace id 0e83e0b1 ip nat PREROUTING packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 23818 ip length 60 tcp sport 39270 tcp dport 8080 tcp flags == syn tcp window 64240
trace id 0e83e0b1 ip nat PREROUTING rule xt match "addrtype" counter packets 12 bytes 720 jump DOCKER (verdict jump DOCKER)
trace id 0e83e0b1 ip nat DOCKER rule iifname != "docker0" tcp dport 8080 counter packets 3 bytes 180 xt target "DNAT" (verdict accept)
trace id 0e83e0b1 ip filter FORWARD packet: iif "eth0" oif "docker0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.17.0.2 ip dscp cs0 ip ecn not-ect ip ttl 63 ip id 23818 ip length 60 tcp sport 39270 tcp dport 80 tcp flags == syn tcp window 64240
trace id 0e83e0b1 ip filter FORWARD rule counter packets 50 bytes 4478 jump DOCKER-USER (verdict jump DOCKER-USER)
trace id 0e83e0b1 ip filter DOCKER-USER rule ip saddr 172.19.0.4 ip protocol tcp counter packets 3 bytes 180 drop (verdict drop)
trace id 6b141034 ip trace pre packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 23819 ip length 60 tcp sport 39270 tcp dport 8080 tcp flags == syn tcp window 64240
trace id 6b141034 ip trace pre rule ip saddr 172.19.0.4 tcp dport 8080 tcp flags syn meta nftrace set 1 (verdict continue)
trace id 6b141034 ip trace pre policy accept
trace id 6b141034 ip raw PREROUTING packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 23819 ip length 60 tcp sport 39270 tcp dport 8080 tcp flags == syn tcp window 64240
trace id 6b141034 ip raw PREROUTING policy accept
trace id 6b141034 ip nat PREROUTING packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 23819 ip length 60 tcp sport 39270 tcp dport 8080 tcp flags == syn tcp window 64240
trace id 6b141034 ip nat PREROUTING rule xt match "addrtype" counter packets 12 bytes 720 jump DOCKER (verdict jump DOCKER)
trace id 6b141034 ip nat DOCKER rule iifname != "docker0" tcp dport 8080 counter packets 3 bytes 180 xt target "DNAT" (verdict accept)
trace id 6b141034 ip filter FORWARD packet: iif "eth0" oif "docker0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.17.0.2 ip dscp cs0 ip ecn not-ect ip ttl 63 ip id 23819 ip length 60 tcp sport 39270 tcp dport 80 tcp flags == syn tcp window 64240
trace id 6b141034 ip filter FORWARD rule counter packets 50 bytes 4478 jump DOCKER-USER (verdict jump DOCKER-USER)
trace id 6b141034 ip filter DOCKER-USER rule ip saddr 172.19.0.4 ip protocol tcp counter packets 3 bytes 180 drop (verdict drop)
```

- `nft add table ip trace` makes a table for IPv4 named trace.
- `nft add chain ip trace pre '{ type filter hook prerouting priority raw - 1; }'` adds a base chain at the prerouting hook, at priority `raw - 1`, -301, one lower than the raw table's -300, so it runs first.
- `nft add rule ... ip saddr 172.19.0.4 tcp dport 8080 tcp flags syn meta nftrace set 1` marks only node2's SYNs to port 8080; a trace of every packet would be unreadable.
- `nft monitor trace` prints the trace events; it runs in the background, writing to a file, and `kill $mp` stops it after the request.

Every packet traced gets an `id`, and there are two: the SYN and its retransmission one second later (same source port 39270, `ip id` 23818 and then 23819). Each event line names the table and chain, and says one of three things:

| Event | Meaning |
|---|---|
| `packet: iif "eth0" ... ip saddr 172.19.0.4 ip daddr 172.19.0.3 ...` | the packet as it entered this chain, with every header field |
| `rule ... (verdict jump DOCKER)` | a rule that matched, and what it decided |
| `policy accept` | no rule decided, so the chain's policy did |

Read one id from top to bottom:

1. `ip trace pre`: the packet enters the lab chain from eth0, addressed to `172.19.0.3:8080`, with `ip ttl 64`. The rule sets the mark (`verdict continue`), the policy accepts.
2. `ip raw PREROUTING ... policy accept`: Docker's isolation rules look for container addresses, and this destination is still the node's own.
3. `ip nat PREROUTING rule xt match "addrtype" ... jump DOCKER`: the destination is a local address (the `addrtype` match from iptables-nft shows as `xt match`).
4. `ip nat DOCKER rule iifname != "docker0" tcp dport 8080 ... xt target "DNAT" (verdict accept)`: DNAT rewrites the destination.
5. `ip filter FORWARD packet: iif "eth0" oif "docker0" ... ip daddr 172.17.0.2 ... ip ttl 63 ... tcp dport 80`: the packet now goes to web's address and port 80, out through docker0. The TTL dropped by one when the node decided to forward it.
6. `ip filter FORWARD rule ... jump DOCKER-USER`, then `ip filter DOCKER-USER rule ip saddr 172.19.0.4 ip protocol tcp ... drop (verdict drop)`: your rule.

The counters printed in trace lines are those `nft` read when the monitor started, not live: both ids show `packets 3` for the drop rule. Delete the rule, try again, and the conntrack entry is there:

```console runnable
$ sudo iptables -D DOCKER-USER 1; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; sudo conntrack -L -p tcp --orig-port-dst 8080 2>&1
200
tcp      6 119 TIME_WAIT src=172.19.0.4 dst=172.19.0.3 sport=39276 dport=8080 src=172.17.0.2 dst=172.19.0.4 sport=80 dport=39276 [ASSURED] mark=0 use=1
conntrack v1.4.9 (conntrack-tools): 1 flow entries have been shown.
```

`iptables -D DOCKER-USER 1` deletes rule number 1. Then the request succeeds, and the entry reads:

| Field | Here | Meaning |
|---|---|---|
| `tcp 6` | | protocol and its number |
| `119` | | seconds until the entry expires |
| `TIME_WAIT` | | the TCP state: closed, and waiting for late packets |
| `src=172.19.0.4 dst=172.19.0.3 sport=39276 dport=8080` | | the original direction, as node2 sent it |
| `src=172.17.0.2 dst=172.19.0.4 sport=80 dport=39276` | | the reply direction, as web sends it: DNAT shows here |
| `[ASSURED]` | | traffic was seen both ways |
| `mark=0 use=1` | | the connection mark, and a reference count |

The same trace, with the rule gone:

```console runnable
$ sudo nft monitor trace > ~/trace.txt & mp=$!; sleep 1; ssh node2 'curl -s -o /dev/null --max-time 2 node1:8080'; kill $mp; cat ~/trace.txt
trace id f93c2aa8 ip trace pre packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 30080 ip length 60 tcp sport 39284 tcp dport 8080 tcp flags == syn tcp window 64240
trace id f93c2aa8 ip trace pre rule ip saddr 172.19.0.4 tcp dport 8080 tcp flags syn meta nftrace set 1 (verdict continue)
trace id f93c2aa8 ip trace pre policy accept
trace id f93c2aa8 ip raw PREROUTING packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 30080 ip length 60 tcp sport 39284 tcp dport 8080 tcp flags == syn tcp window 64240
trace id f93c2aa8 ip raw PREROUTING policy accept
trace id f93c2aa8 ip nat PREROUTING packet: iif "eth0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.19.0.3 ip dscp cs0 ip ecn not-ect ip ttl 64 ip id 30080 ip length 60 tcp sport 39284 tcp dport 8080 tcp flags == syn tcp window 64240
trace id f93c2aa8 ip nat PREROUTING rule xt match "addrtype" counter packets 15 bytes 900 jump DOCKER (verdict jump DOCKER)
trace id f93c2aa8 ip nat DOCKER rule iifname != "docker0" tcp dport 8080 counter packets 6 bytes 360 xt target "DNAT" (verdict accept)
trace id f93c2aa8 ip filter FORWARD packet: iif "eth0" oif "docker0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.17.0.2 ip dscp cs0 ip ecn not-ect ip ttl 63 ip id 30080 ip length 60 tcp sport 39284 tcp dport 80 tcp flags == syn tcp window 64240
trace id f93c2aa8 ip filter FORWARD rule counter packets 64 bytes 6446 jump DOCKER-USER (verdict jump DOCKER-USER)
trace id f93c2aa8 ip filter FORWARD rule counter packets 59 bytes 6146 jump DOCKER-FORWARD (verdict jump DOCKER-FORWARD)
trace id f93c2aa8 ip filter DOCKER-FORWARD rule counter packets 59 bytes 6146 jump DOCKER-CT (verdict jump DOCKER-CT)
trace id f93c2aa8 ip filter DOCKER-FORWARD rule counter packets 37 bytes 4706 jump DOCKER-INTERNAL (verdict jump DOCKER-INTERNAL)
trace id f93c2aa8 ip filter DOCKER-FORWARD rule counter packets 37 bytes 4706 jump DOCKER-BRIDGE (verdict jump DOCKER-BRIDGE)
trace id f93c2aa8 ip filter DOCKER-BRIDGE rule oifname "docker0" counter packets 7 bytes 420 jump DOCKER (verdict jump DOCKER)
trace id f93c2aa8 ip filter DOCKER rule ip daddr 172.17.0.2 iifname != "docker0" oifname "docker0" tcp dport 80 counter packets 1 bytes 60 accept (verdict accept)
trace id f93c2aa8 ip nat POSTROUTING packet: iif "eth0" oif "docker0" ether saddr d2:9b:47:e7:4f:46 ether daddr 22:29:85:91:70:21 ip saddr 172.19.0.4 ip daddr 172.17.0.2 ip dscp cs0 ip ecn not-ect ip ttl 63 ip id 30080 ip length 60 tcp sport 39284 tcp dport 80 tcp flags == syn tcp window 64240
trace id f93c2aa8 ip nat POSTROUTING policy accept
```

From `FORWARD` the packet now goes through `DOCKER-USER` (no rule matched, so it returns), `DOCKER-FORWARD`, `DOCKER-CT` (only for established connections), `DOCKER-INTERNAL` and `DOCKER-BRIDGE`, which sends traffic for docker0 to `DOCKER`. There, `ip daddr 172.17.0.2 iifname != "docker0" oifname "docker0" tcp dport 80 ... accept` is the rule publishing made. The last lines are `nat POSTROUTING`, which has nothing to do for it. Remove the trace table when you are done; it costs nothing, but a forgotten one confuses the next person:

```console runnable
$ sudo nft delete table ip trace
```

```quiz
id: no-conntrack
question: "node2's request to a port published on node1 times out, and `conntrack -L -p tcp --orig-port-dst 8080` on node1 shows 0 flow entries. What does the missing entry tell you?"
options:
  - text: "The first packet never made it through node1: something dropped it before the end of its path, so its entry was never confirmed"
    correct: true
  - text: "Published ports bypass connection tracking"
    why: "A successful request leaves an entry with the original and the DNAT'ed addresses, `[ASSURED]` once traffic went both ways."
  - text: "The packets never reached node1 at all"
    why: "That is possible, but the table cannot tell you: a packet dropped in FORWARD leaves no entry either. Counters or a capture on eth0 tell the two apart."
explain: "The kernel creates an entry for a connection's first packet when it arrives and confirms it only when the packet is delivered or leaves the node. A drop on the way, in FORWARD for example, throws the entry away with the packet."
```

## 5. Do packets arrive?

A capture is the final word: it shows what really crossed an interface, whatever the configuration says should happen. The question is where to capture. On the node every container has an interface of its own, the host end of its veth pair, and a capture there sees exactly that container's traffic.

### Finding a container's veth

```console runnable
$ docker exec web cat /sys/class/net/eth0/iflink; pid=$(docker inspect -f '{{.State.Pid}}' web); sudo nsenter -t $pid -n ip -o link show eth0
890
11: eth0@if890: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default \    link/ether c6:45:fb:55:22:5d brd ff:ff:ff:ff:ff:ff link-netnsid 0
```

Inside the container, `/sys/class/net/eth0/iflink` is the index of the interface at the other end of the pair: 890. The node's `ip` in the container's namespace says the same: `11: eth0@if890` is interface 11, named eth0, whose peer is interface 890, and `link-netnsid 0` says the peer lives in another namespace, the one this namespace knows as 0 (the node's). `-o` prints each interface on one line, with a `\` where the line would break. On the node, find interface 890:

```console runnable
$ idx=$(docker exec web cat /sys/class/net/eth0/iflink); ip -o link | awk -F': ' -v i=$idx '$1 == i {print $2}' | cut -d@ -f1
veth9d0247a
```

`ip -o link` starts every line with the index, a colon and a space, so `awk -F': '` splits on that: `$1` is the index and `$2` the name, `veth9d0247a@eth0` (the peer's name follows the `@`). `cut -d@ -f1` keeps the part before the `@`. `bridge link` lists every bridge port on the node:

```console runnable
$ bridge link
890: veth9d0247a@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master docker0 state forwarding priority 32 cost 2
892: veth2d24c8d@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-0fd447a206c6 state forwarding priority 32 cost 2
893: vethb44089d@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-0fd447a206c6 state forwarding priority 32 cost 2
894: veth82226d6@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master docker0 state forwarding priority 32 cost 2
895: vethf6ce33c@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master docker0 state forwarding priority 32 cost 2
898: veth4ff6114@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master docker0 state forwarding priority 32 cost 2
899: vethe1e807f@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-0fd447a206c6 state forwarding priority 32 cost 2
901: vethf13cb80@eth0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-6648cea2940d state forwarding priority 32 cost 2
```

One line per veth: its index, its name and its peer's name, the flags, `master` (the bridge it is plugged into), and the port's spanning-tree state, priority and cost (`forwarding`, 32 and 2, the defaults, since Docker's bridges do not run spanning tree). Three bridges here: docker0, appnet's `br-0fd447a206c6`, and `br-6648cea2940d` from the internal network. To list one bridge's ports, ask `ip` for the interfaces whose master it is:

```console runnable
$ ip -br link show master docker0
veth9d0247a@if11 UP             52:70:6e:f6:0e:34 <BROADCAST,MULTICAST,UP,LOWER_UP>
veth82226d6@if11 UP             9e:c6:08:f5:56:21 <BROADCAST,MULTICAST,UP,LOWER_UP>
vethf6ce33c@if11 UP             72:79:ad:ae:fc:bc <BROADCAST,MULTICAST,UP,LOWER_UP>
veth4ff6114@if11 UP             ea:81:3b:ec:81:8c <BROADCAST,MULTICAST,UP,LOWER_UP>
```

Every one is `@if11`. Interface numbers are per namespace, and each container's eth0 happened to get number 11 in its own, so the peer's number on the node side identifies nothing. Always go from the container to the node, with `iflink`, not the other way round.

```task
id: find-veth
title: Which veth is web's?
goal: "Container **web** runs on the default bridge next to other containers. Write the name of web's host-side veth interface, and nothing else, to `~/lab/veth.txt`."
hints:
  - "`/sys/class/net/eth0/iflink` inside the container is the index of its peer on the host."
  - "`ip -o link` starts each line with the interface index."
setup: |
  docker rm -f web decoy1 decoy2 >/dev/null 2>&1
  docker run -d --name decoy1 alpine sleep 1d >/dev/null
  docker run -d --name web nginx:alpine >/dev/null
  docker run -d --name decoy2 alpine sleep 1d >/dev/null
checks:
  - name: ~/lab/veth.txt names web's veth
    run: |-
      idx=$(docker exec web cat /sys/class/net/eth0/iflink); want=$(ip -o link | awk -F': ' -v i=$idx '$1 == i {print $2}' | cut -d@ -f1); [ -n "$want" ] && [ "$(cat /home/learner/lab/veth.txt)" = "$want" ] && echo matches
    expect: matches
solution: |
  ip -o link | awk -F': ' -v i=$(docker exec web cat /sys/class/net/eth0/iflink) '$1 == i {print $2}' | cut -d@ -f1 > /home/learner/lab/veth.txt
```

### Reading a capture

Capture on web's veth while node2 makes one request:

```console runnable
$ v=$(ip -o link | awk -F': ' -v i=$(docker exec web cat /sys/class/net/eth0/iflink) '$1 == i {print $2}' | cut -d@ -f1); timeout 4 sudo tcpdump -ni $v tcp port 80 & sleep 1; ssh node2 'curl -s -o /dev/null node1:8080'; wait
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on veth9d0247a, link-type EN10MB (Ethernet), snapshot length 262144 bytes
00:46:20.945823 IP 172.19.0.4.34928 > 172.17.0.2.80: Flags [S], seq 3448534328, win 64240, options [mss 1460,sackOK,TS val 1473744053 ecr 0,nop,wscale 7], length 0
00:46:20.945853 IP 172.17.0.2.80 > 172.19.0.4.34928: Flags [S.], seq 2095623099, ack 3448534329, win 65160, options [mss 1460,sackOK,TS val 1268981378 ecr 1473744053,nop,wscale 7], length 0
00:46:20.945878 IP 172.19.0.4.34928 > 172.17.0.2.80: Flags [.], ack 1, win 502, options [nop,nop,TS val 1473744054 ecr 1268981378], length 0
00:46:20.945969 IP 172.19.0.4.34928 > 172.17.0.2.80: Flags [P.], seq 1:75, ack 1, win 502, options [nop,nop,TS val 1473744054 ecr 1268981378], length 74: HTTP: GET / HTTP/1.1
00:46:20.945971 IP 172.17.0.2.80 > 172.19.0.4.34928: Flags [.], ack 75, win 509, options [nop,nop,TS val 1268981378 ecr 1473744054], length 0
00:46:20.946487 IP 172.17.0.2.80 > 172.19.0.4.34928: Flags [P.], seq 1:239, ack 75, win 509, options [nop,nop,TS val 1268981378 ecr 1473744054], length 238: HTTP: HTTP/1.1 200 OK
00:46:20.946515 IP 172.19.0.4.34928 > 172.17.0.2.80: Flags [.], ack 239, win 501, options [nop,nop,TS val 1473744054 ecr 1268981378], length 0
00:46:20.946529 IP 172.17.0.2.80 > 172.19.0.4.34928: Flags [P.], seq 239:1135, ack 75, win 509, options [nop,nop,TS val 1268981378 ecr 1473744054], length 896: HTTP
00:46:20.946537 IP 172.19.0.4.34928 > 172.17.0.2.80: Flags [.], ack 1135, win 501, options [nop,nop,TS val 1473744054 ecr 1268981378], length 0
00:46:20.946620 IP 172.19.0.4.34928 > 172.17.0.2.80: Flags [F.], seq 75, ack 1135, win 501, options [nop,nop,TS val 1473744054 ecr 1268981378], length 0
00:46:20.946687 IP 172.17.0.2.80 > 172.19.0.4.34928: Flags [F.], seq 1135, ack 76, win 509, options [nop,nop,TS val 1268981378 ecr 1473744054], length 0
00:46:20.946743 IP 172.19.0.4.34928 > 172.17.0.2.80: Flags [.], ack 1136, win 501, options [nop,nop,TS val 1473744054 ecr 1268981378], length 0

12 packets captured
12 packets received by filter
0 packets dropped by kernel
```

- `timeout 4 tcpdump ... &` runs tcpdump in the background and stops it after 4 seconds; `sleep 1` gives it time to start; `wait` waits for it to finish and print its totals.
- `-n` prints addresses and ports as numbers, `-i` picks the interface, and `tcp port 80` is the filter: only TCP packets from or to port 80.
- `listening on veth9d0247a, link-type EN10MB (Ethernet), snapshot length 262144 bytes`: the interface, its framing (`EN10MB` is Ethernet, whatever the speed) and the most bytes kept of each packet.

Each line is one packet:

| Part | Example | Meaning |
|---|---|---|
| time | `00:46:20.945823` | when it was seen, to the microsecond |
| `IP` | | an IPv4 packet |
| source and destination | `172.19.0.4.34928 > 172.17.0.2.80` | address and port, joined by a dot |
| `Flags` | `[S]`, `[S.]`, `[P.]`, `[F.]`, `[R.]`, `[.]` | the TCP flags: `S` SYN, `P` push (data for the program), `F` FIN, `R` reset, and `.` ACK |
| `seq` | `seq 3448534328`, later `seq 1:75` | sequence numbers: absolute in the handshake, then relative to it (`-S` keeps them absolute) |
| `ack` | `ack 75` | the next byte expected from the other side |
| `win` | `win 64240` | the receive window, to be multiplied by 2 to the power of `wscale` from the handshake |
| `options` | `mss 1460,sackOK,TS val ... ecr ...,nop,wscale 7` | TCP options: largest segment, selective acknowledgment allowed, timestamps, padding, window scale |
| `length` | `length 74: HTTP: GET / HTTP/1.1` | bytes of data, with a one-line summary for protocols tcpdump knows |

The 12 packets are one complete HTTP request:

1. `[S]` from `172.19.0.4.34928`: node2's SYN. The source is node2's real address; DNAT on node1 changed only the destination, so web sees who connected.
2. `[S.]`: web accepts. 3. `[.]`: node2 acknowledges; the handshake is done.
4. `[P.] seq 1:75 ... length 74: HTTP: GET / HTTP/1.1`: curl's request, 74 bytes. 5. `[.] ack 75`: web has it.
6. `[P.] seq 1:239 ... length 238: HTTP: HTTP/1.1 200 OK`: the response headers. 7. node2 acknowledges.
8. `[P.] seq 239:1135 ... length 896`: the page itself. 9. node2 acknowledges.
10. `[F.]`: curl closes its side. 11. `[F.]`: web closes its side. 12. `[.]`: the last acknowledgment.

The last three lines count the packets tcpdump printed, the ones the filter kept, and the ones the kernel had to throw away because tcpdump read too slowly (0 is what you want).

### Every interface at once

`-i any` captures on every interface of the namespace. The filter `tcp[tcpflags] & tcp-syn != 0` keeps packets with the SYN flag set, the SYN and the SYN-ACK:

```console runnable
$ timeout 4 sudo tcpdump -ni any 'tcp[tcpflags] & tcp-syn != 0 and (port 8080 or port 80)' & sleep 1; ssh node2 'curl -s -o /dev/null node1:8080'; wait
tcpdump: WARNING: any: That device doesn't support promiscuous mode
(Promiscuous mode not supported on the "any" device)
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on any, link-type LINUX_SLL2 (Linux cooked v2), snapshot length 262144 bytes
00:46:24.990879 eth0  In  IP 172.19.0.4.34930 > 172.19.0.3.8080: Flags [S], seq 1238559497, win 64240, options [mss 1460,sackOK,TS val 1473748099 ecr 0,nop,wscale 7], length 0
00:46:24.990908 docker0 Out IP 172.19.0.4.34930 > 172.17.0.2.80: Flags [S], seq 1238559497, win 64240, options [mss 1460,sackOK,TS val 1473748099 ecr 0,nop,wscale 7], length 0
00:46:24.990911 veth9d0247a Out IP 172.19.0.4.34930 > 172.17.0.2.80: Flags [S], seq 1238559497, win 64240, options [mss 1460,sackOK,TS val 1473748099 ecr 0,nop,wscale 7], length 0
00:46:24.990925 veth9d0247a P   IP 172.17.0.2.80 > 172.19.0.4.34930: Flags [S.], seq 3541740743, ack 1238559498, win 65160, options [mss 1460,sackOK,TS val 1268985423 ecr 1473748099,nop,wscale 7], length 0
00:46:24.990928 docker0 In  IP 172.17.0.2.80 > 172.19.0.4.34930: Flags [S.], seq 3541740743, ack 1238559498, win 65160, options [mss 1460,sackOK,TS val 1268985423 ecr 1473748099,nop,wscale 7], length 0
00:46:24.990930 eth0  Out IP 172.19.0.3.8080 > 172.19.0.4.34930: Flags [S.], seq 3541740743, ack 1238559498, win 65160, options [mss 1460,sackOK,TS val 1268985423 ecr 1473748099,nop,wscale 7], length 0

6 packets captured
6 packets received by filter
0 packets dropped by kernel
```

The warnings say `any` cannot be put in promiscuous mode, which does not matter here, and the link type is `LINUX_SLL2`, "Linux cooked" framing: instead of Ethernet headers, each packet gets the interface name and a direction. The same two packets show up three times each:

| Interface | Direction | Packet | What happened |
|---|---|---|---|
| `eth0` | `In` | `172.19.0.4.34930 > 172.19.0.3.8080` | node2's SYN arrives at node1's address |
| `docker0` | `Out` | `172.19.0.4.34930 > 172.17.0.2.80` | after DNAT, routed into the bridge |
| `veth9d0247a` | `Out` | the same | the bridge sends it to web's port |
| `veth9d0247a` | `P` | `172.17.0.2.80 > 172.19.0.4.34930` | web's SYN-ACK comes out of the container |
| `docker0` | `In` | the same | it enters the node's routing |
| `eth0` | `Out` | `172.19.0.3.8080 > 172.19.0.4.34930` | NAT reversed: it leaves from node1's address |

`In` is a packet for this host, `Out` one the host sends, and `P` a packet for another host, as the veth sees it: the SYN-ACK is addressed to the bridge's MAC address, not the veth's (tcpdump's source, `print-sll.c`, maps the kernel's `PACKET_OTHERHOST` to `P`). One `-i any` capture shows the packet before and after NAT, which no single interface can.

The same capture with a request from node1 itself:

```console runnable
$ timeout 4 sudo tcpdump -ni any 'tcp[tcpflags] & tcp-syn != 0 and (port 8080 or port 80)' & sleep 1; curl -s -o /dev/null localhost:8080; wait
tcpdump: WARNING: any: That device doesn't support promiscuous mode
(Promiscuous mode not supported on the "any" device)
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on any, link-type LINUX_SLL2 (Linux cooked v2), snapshot length 262144 bytes
00:46:28.960438 docker0 Out IP 172.17.0.1.39724 > 172.17.0.2.80: Flags [S], seq 334006137, win 64240, options [mss 1460,sackOK,TS val 1685688036 ecr 0,nop,wscale 7], length 0
00:46:28.960443 veth9d0247a Out IP 172.17.0.1.39724 > 172.17.0.2.80: Flags [S], seq 334006137, win 64240, options [mss 1460,sackOK,TS val 1685688036 ecr 0,nop,wscale 7], length 0
00:46:28.960466 veth9d0247a P   IP 172.17.0.2.80 > 172.17.0.1.39724: Flags [S.], seq 582407372, ack 334006138, win 65160, options [mss 1460,sackOK,TS val 3545861855 ecr 1685688036,nop,wscale 7], length 0
00:46:28.960472 docker0 In  IP 172.17.0.2.80 > 172.17.0.1.39724: Flags [S.], seq 582407372, ack 334006138, win 65160, options [mss 1460,sackOK,TS val 3545861855 ecr 1685688036,nop,wscale 7], length 0

4 packets captured
4 packets received by filter
0 packets dropped by kernel
```

Only two interfaces this time, and the source is `172.17.0.1`, docker0's address: the connection web sees is docker-proxy's, made from the node. The client's own connection to `localhost:8080` does not show at all, although `-i any` includes the loopback interface `lo`. It went over IPv6, to `::1`, and pcap-filter(7) warns that `tcp[...]`-style expressions apply to IPv4 only: "Note that tcp, udp and other upper-layer protocol types only apply to IPv4, not IPv6 (this will be fixed in the future)." Use plain filters such as `port 8080` when the address family is unknown.

### What the pattern tells you

When nothing listens, the container's kernel answers a SYN with a reset. Capture on shop's veth (the server bound to 127.0.0.1 from question 1):

```console runnable
$ v=$(ip -o link | awk -F': ' -v i=$(docker exec shop cat /sys/class/net/eth0/iflink) '$1 == i {print $2}' | cut -d@ -f1); timeout 4 sudo tcpdump -ni $v tcp port 80 & sleep 1; ssh node2 'curl -s -o /dev/null node1:8088'; wait
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on vethf6ce33c, link-type EN10MB (Ethernet), snapshot length 262144 bytes
00:46:33.213900 IP 172.19.0.4.59746 > 172.17.0.4.80: Flags [S], seq 4099770217, win 64240, options [mss 1460,sackOK,TS val 1473756321 ecr 0,nop,wscale 7], length 0
00:46:33.213926 IP 172.17.0.4.80 > 172.19.0.4.59746: Flags [R.], seq 0, ack 4099770218, win 0, length 0

2 packets captured
2 packets received by filter
0 packets dropped by kernel
```

`[S]` and at once `[R.]`, with `seq 0` and `win 0`: the packet arrived and was refused. When a rule drops the SYN, the client tries again. Drop node2's packets in `DOCKER-USER` once more and capture on node1's eth0; `-ttt` prints the time since the previous packet instead of the clock:

```console runnable
$ sudo iptables -I DOCKER-USER -s 172.19.0.4 -p tcp -j DROP; timeout 9 sudo tcpdump -ttt -ni eth0 tcp port 8080 & sleep 1; ssh node2 'curl -s -o /dev/null --max-time 6 node1:8080'; wait; sudo iptables -D DOCKER-USER 1
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
 00:00:00.000000 IP 172.19.0.4.45132 > 172.19.0.3.8080: Flags [S], seq 2827209816, win 64240, options [mss 1460,sackOK,TS val 1473760349 ecr 0,nop,wscale 7], length 0
 00:00:01.031310 IP 172.19.0.4.45132 > 172.19.0.3.8080: Flags [S], seq 2827209816, win 64240, options [mss 1460,sackOK,TS val 1473761381 ecr 0,nop,wscale 7], length 0
 00:00:01.024284 IP 172.19.0.4.45132 > 172.19.0.3.8080: Flags [S], seq 2827209816, win 64240, options [mss 1460,sackOK,TS val 1473762405 ecr 0,nop,wscale 7], length 0
 00:00:01.025453 IP 172.19.0.4.45132 > 172.19.0.3.8080: Flags [S], seq 2827209816, win 64240, options [mss 1460,sackOK,TS val 1473763430 ecr 0,nop,wscale 7], length 0
 00:00:01.022738 IP 172.19.0.4.45132 > 172.19.0.3.8080: Flags [S], seq 2827209816, win 64240, options [mss 1460,sackOK,TS val 1473764453 ecr 0,nop,wscale 7], length 0
 00:00:01.027399 IP 172.19.0.4.45132 > 172.19.0.3.8080: Flags [S], seq 2827209816, win 64240, options [mss 1460,sackOK,TS val 1473765480 ecr 0,nop,wscale 7], length 0

6 packets captured
6 packets received by filter
0 packets dropped by kernel
```

Six SYNs with the same sequence number, about one second apart, and no answer, until curl's `--max-time 6` ends the attempt. node2's kernel decides the spacing:

```console runnable
$ ssh node2 sysctl net.ipv4.tcp_syn_retries net.ipv4.tcp_syn_linear_timeouts
net.ipv4.tcp_syn_retries = 6
net.ipv4.tcp_syn_linear_timeouts = 4
```

`tcp_syn_retries` is how many times a SYN is sent again, 6, and `tcp_syn_linear_timeouts` how many of those wait the same time before the wait starts doubling. The kernel's ip-sysctl documentation: "With an initial RTO of 1 and tcp_syn_linear_timeouts = 4 we would expect SYN RTOs to be: 1, 1, 1, 1, 1, 2, 4, ... (4 linear timeouts, and the first exponential backoff using 2^0 * initial_RTO)." Five gaps of one second is what the capture shows.

| A capture shows | It means |
|---|---|
| `[S]`, `[S.]`, `[.]`, then data | The network works; look at the application |
| `[S]`, then `[R.]` at once | The packet arrived and nothing listens on that address and port |
| `[S]` again and again, no reply | Something drops the SYN, or the reply goes another way |
| `[S]` repeated while `[S.]` keeps arriving | The reply reaches the node and is not delivered; the next section shows a case |
| Nothing at all | The packet never gets here: a route, a rule earlier on the path, or a name that points elsewhere |

```quiz
id: syn-rst
question: "A capture in a container's namespace shows `[S]` to `172.17.0.2.80` answered immediately by `[R.]`. What is the most likely cause?"
options:
  - text: "No socket listens on 172.17.0.2 port 80: the server is down, on another port, or bound to 127.0.0.1"
    correct: true
  - text: "A firewall rule on the host drops the SYN"
    why: A dropped SYN gets no answer at all. The reset came from the container's own kernel.
  - text: "DNS resolved the wrong name"
    why: The packet reached the right address; DNS was fine.
explain: A reset is the kernel saying "nobody here on that port and address".
```

### Packet contents

`-A` prints each packet's content as text, which is how a plain-HTTP request can be read on the wire. The filter `tcp[tcpflags] & tcp-push != 0` keeps the packets with the push flag, the ones carrying data, and this capture runs in web's namespace, on its eth0:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); timeout 4 sudo nsenter -t $pid -n tcpdump -nA -i eth0 'tcp port 80 and tcp[tcpflags] & tcp-push != 0' & sleep 1; ssh node2 'curl -s -o /dev/null node1:8080'; wait
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
00:46:46.485341 IP 172.19.0.4.60338 > 172.17.0.2.80: Flags [P.], seq 1589413521:1589413595, ack 2449460481, win 502, options [nop,nop,TS val 1473769593 ecr 1269006916], length 74: HTTP: GET / HTTP/1.1
E..~.c@.?.`............P^...........X......
W..yK..DGET / HTTP/1.1
Host: node1:8080
User-Agent: curl/8.22.0
Accept: */*


00:46:46.486358 IP 172.17.0.2.80 > 172.19.0.4.60338: Flags [P.], seq 1:239, ack 74, win 509, options [nop,nop,TS val 1269006918 ecr 1473769593], length 238: HTTP: HTTP/1.1 200 OK
E.."_5@.@..v.........P......^.......Y?.....
K..FW..yHTTP/1.1 200 OK
Server: nginx/1.31.6
Date: Thu, 01 Oct 2026 00:46:46 GMT
Content-Type: text/html
Content-Length: 896
Last-Modified: Tue, 15 Sep 2026 14:18:52 GMT
Connection: keep-alive
ETag: "6aa953cc-380"
Accept-Ranges: bytes


00:46:46.486415 IP 172.17.0.2.80 > 172.19.0.4.60338: Flags [P.], seq 239:1135, ack 74, win 509, options [nop,nop,TS val 1269006918 ecr 1473769594], length 896: HTTP
E..._6@.@............P......^.......[......
K..FW..z<!DOCTYPE html>
<html>
<head>
<title>Welcome to nginx!</title>
<style>
html { color-scheme: light dark; }
body { width: 35em; margin: 0 auto;
font-family: Tahoma, Verdana, Arial, sans-serif; }
</style>
</head>
<body>
<h1>Welcome to nginx!</h1>
<p>If you see this page, nginx is successfully installed and working.
Further configuration is required for the web server, reverse proxy,
API gateway, load balancer, content cache, or other features.</p>

<p>For online documentation and support please refer to
<a href="https://nginx.org/">nginx.org</a>.<br/>
To engage with the community please visit
<a href="https://community.nginx.org/">community.nginx.org</a>.<br/>
For enterprise grade support, professional services, additional
security features and capabilities please refer to
<a href="https://f5.com/nginx">f5.com/nginx</a>.</p>

<p><em>Thank you for using nginx.</em></p>
</body>
</html>


3 packets captured
3 packets received by filter
0 packets dropped by kernel
```

The first line under each packet is its IP and TCP headers, printed as text (dots for unprintable bytes). Then the data: the request with `Host: node1:8080`, the name and port the client used, and `User-Agent: curl/8.22.0`; the response headers, `Server: nginx/1.31.6` and `Content-Length: 896`, the length of the third packet; and the page. Encrypted traffic shows nothing readable, but its handshake still does.

`-w` writes the raw packets to a file instead of printing them, for Wireshark or a later look, and `-r` reads a file back:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); mkdir -p /home/learner/lab; timeout 4 sudo nsenter -t $pid -n tcpdump -ni eth0 -w /home/learner/lab/web.pcap tcp port 80 & sleep 1; ssh node2 'curl -s -o /dev/null node1:8080'; wait; ls -l /home/learner/lab/web.pcap; sudo tcpdump -nr /home/learner/lab/web.pcap | head -n 3
tcpdump: listening on eth0, link-type EN10MB (Ethernet), snapshot length 262144 bytes
12 packets captured
12 packets received by filter
0 packets dropped by kernel
-rw-r--r-- 1 tcpdump tcpdump 2232 Oct  1 00:46 /home/learner/lab/web.pcap
reading from file /home/learner/lab/web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
00:46:50.693458 IP 172.19.0.4.49206 > 172.17.0.2.80: Flags [S], seq 2254493741, win 64240, options [mss 1460,sackOK,TS val 1473773801 ecr 0,nop,wscale 7], length 0
00:46:50.693487 IP 172.17.0.2.80 > 172.19.0.4.49206: Flags [S.], seq 2473090393, ack 2254493742, win 65160, options [mss 1460,sackOK,TS val 1269011125 ecr 1473773801,nop,wscale 7], length 0
00:46:50.693512 IP 172.19.0.4.49206 > 172.17.0.2.80: Flags [.], ack 1, win 502, options [nop,nop,TS val 1473773801 ecr 1269011125], length 0
```

With `-w`, tcpdump prints only its totals. The file holds the 12 packets in 2232 bytes and belongs to `tcpdump`: Ubuntu's tcpdump switches from root to its own `tcpdump` account before it opens the file. `tcpdump -nr` prints the packets as if they were live, after a line naming the file's link type and snapshot length.

```task
id: capture
title: Capture a handshake
goal: "Container **web** publishes port 8080. Capture web's traffic on port 80 from inside its network namespace into `~/lab/web.pcap`, while making at least one request to it, so the file holds the TCP handshake."
hints:
  - "`sudo nsenter -t <pid> -n tcpdump -ni eth0 -c 5 -w ~/lab/web.pcap port 80 &` captures in the background."
  - "Then make a request with curl and `wait` for tcpdump to finish."
setup: |
  docker rm -f web >/dev/null 2>&1
  docker run -d --name web -p 8080:80 nginx:alpine >/dev/null
checks:
  - name: ~/lab/web.pcap holds a SYN to web on port 80
    run: sudo tcpdump -r /home/learner/lab/web.pcap -nn "dst host $(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web) and dst port 80 and tcp[tcpflags] & tcp-syn != 0" 2>/dev/null | wc -l
    match: '[1-9][0-9]*'
  - name: and web's SYN-ACK back
    run: sudo tcpdump -r /home/learner/lab/web.pcap -nn "src port 80 and tcp[tcpflags] & (tcp-syn|tcp-ack) == (tcp-syn|tcp-ack)" 2>/dev/null | wc -l
    match: '[1-9][0-9]*'
solution: |
  sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -n tcpdump -ni eth0 -c 5 -w /home/learner/lab/web.pcap port 80 &
  sleep 1; curl -s -o /dev/null localhost:8080; wait
```

## When the host's network software interferes

Docker sets up its interfaces, addresses and rules, and assumes nobody else touches them. The docs' troubleshooting page lists the cases where something else does: "If a Docker network, such as the `docker0` bridge or a custom network, randomly disappears or otherwise appears to be working incorrectly, it could be because another service is interfering with or modifying Docker interfaces. Tools that manage networking interfaces on the host are known to sometimes also inappropriately modify Docker interfaces." (from the docs). The effects can be reproduced by hand, which shows what to look for.

### Forwarding off for one interface

From the docs: "Beginning with systemd version 220, the forwarding setting for a given network (`net.ipv4.conf.<interface>.forwarding`) defaults to off. This setting prevents IP forwarding." Linux has one forwarding switch per interface, as well as the global one:

```console runnable
$ sysctl net.ipv4.ip_forward net.ipv4.conf.all.forwarding net.ipv4.conf.default.forwarding net.ipv4.conf.eth0.forwarding net.ipv4.conf.docker0.forwarding
net.ipv4.ip_forward = 1
net.ipv4.conf.all.forwarding = 1
net.ipv4.conf.default.forwarding = 1
net.ipv4.conf.eth0.forwarding = 1
net.ipv4.conf.docker0.forwarding = 1
```

- `net.ipv4.ip_forward` is the global switch; writing it is the same as writing `net.ipv4.conf.all.forwarding`.
- `net.ipv4.conf.default.forwarding` is the value new interfaces get.
- `net.ipv4.conf.<interface>.forwarding` is each interface's own, and a packet is forwarded only if it is on for the interface the packet arrived on.

Turn it off for eth0 only, as systemd-networkd would for an interface it manages:

```console runnable
$ sudo sysctl -w net.ipv4.conf.eth0.forwarding=0; sysctl net.ipv4.ip_forward; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?; ssh node2 "curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 node1:8080"; curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 localhost:8080
net.ipv4.conf.eth0.forwarding = 0
net.ipv4.ip_forward = 1
wget: download timed out
exit 1
000
200
```

The global switch still says 1. app cannot reach the mirror, node2 gets no answer from web (`000` is curl's `%{http_code}` when no response came), and `localhost:8080` on node1 still works: docker-proxy connects from the node itself, and nothing is forwarded. Where the packets stop:

```console runnable
$ timeout 5 sudo tcpdump -ni any 'tcp[tcpflags] & tcp-syn != 0 and port 5000' & sleep 1; docker exec app wget -q -T 2 -O /dev/null http://172.19.0.2:5000/v2/; wait
tcpdump: WARNING: any: That device doesn't support promiscuous mode
(Promiscuous mode not supported on the "any" device)
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on any, link-type LINUX_SLL2 (Linux cooked v2), snapshot length 262144 bytes
00:47:23.653629 veth2d24c8d P   IP 172.18.0.2.47858 > 172.19.0.2.5000: Flags [S], seq 1297051024, win 64240, options [mss 1460,sackOK,TS val 1968059082 ecr 0,nop,wscale 7], length 0
wget: download timed out
00:47:23.653646 br-0fd447a206c6 In  IP 172.18.0.2.47858 > 172.19.0.2.5000: Flags [S], seq 1297051024, win 64240, options [mss 1460,sackOK,TS val 1968059082 ecr 0,nop,wscale 7], length 0
00:47:23.653662 eth0  Out IP 172.19.0.3.47858 > 172.19.0.2.5000: Flags [S], seq 1297051024, win 64240, options [mss 1460,sackOK,TS val 1968059082 ecr 0,nop,wscale 7], length 0
00:47:23.653710 eth0  In  IP 172.19.0.2.5000 > 172.19.0.3.47858: Flags [S.], seq 1015987557, ack 1297051025, win 65160, options [mss 1460,sackOK,TS val 2529108276 ecr 1968059082,nop,wscale 7], length 0
00:47:24.611120 eth0  In  IP 172.19.0.2.5000 > 172.19.0.3.43620: Flags [S.], seq 3220744931, ack 819403313, win 65160, options [mss 1460,sackOK,TS val 2529109234 ecr 1968051885,nop,wscale 7], length 0
00:47:24.678691 veth2d24c8d P   IP 172.18.0.2.47858 > 172.19.0.2.5000: Flags [S], seq 1297051024, win 64240, options [mss 1460,sackOK,TS val 1968060107 ecr 0,nop,wscale 7], length 0
00:47:24.678697 br-0fd447a206c6 In  IP 172.18.0.2.47858 > 172.19.0.2.5000: Flags [S], seq 1297051024, win 64240, options [mss 1460,sackOK,TS val 1968060107 ecr 0,nop,wscale 7], length 0
00:47:24.678712 eth0  Out IP 172.19.0.3.47858 > 172.19.0.2.5000: Flags [S], seq 1297051024, win 64240, options [mss 1460,sackOK,TS val 1968060107 ecr 0,nop,wscale 7], length 0
00:47:24.678712 eth0  In  IP 172.19.0.2.5000 > 172.19.0.3.47858: Flags [S.], seq 1015987557, ack 1297051025, win 65160, options [mss 1460,sackOK,TS val 2529109301 ecr 1968059082,nop,wscale 7], length 0
00:47:24.678736 eth0  In  IP 172.19.0.2.5000 > 172.19.0.3.47858: Flags [S.], seq 1015987557, ack 1297051025, win 65160, options [mss 1460,sackOK,TS val 2529109301 ecr 1968059082,nop,wscale 7], length 0

10 packets captured
11 packets received by filter
0 packets dropped by kernel
```

- `veth2d24c8d P` and `br-0fd447a206c6 In`: app's SYN comes out of the container and into the bridge.
- `eth0 Out IP 172.19.0.3.47858 > 172.19.0.2.5000`: it is forwarded and masqueraded to node1's address. The bridge has forwarding on, so this direction works.
- `eth0 In IP 172.19.0.2.5000 > 172.19.0.3.47858 ... [S.]`: the mirror's SYN-ACK arrives on eth0, and goes nowhere: no `br-` or `veth` line follows it.
- app's SYN goes out again a second later, and the mirror answers again; it also keeps resending its SYN-ACK, both for this connection and for an earlier one (port 43620, from the previous test).

`wget: download timed out` is printed in the middle because wget wrote it at once, while tcpdump's lines, going to a file rather than a terminal, were buffered until it exited. The global switches do not repair it:

```console runnable
$ sudo sysctl -w net.ipv4.ip_forward=1 net.ipv4.conf.all.forwarding=1; sysctl net.ipv4.conf.eth0.forwarding; docker info 2>&1 | grep -ci warning
net.ipv4.ip_forward = 1
net.ipv4.conf.all.forwarding = 1
net.ipv4.conf.eth0.forwarding = 0
0
```

Writing 1 where 1 already is changes nothing: the kernel copies `all.forwarding` to every interface only when the value changes (from the kernel source, `devinet_sysctl_forward` in `net/ipv4/devinet.c`). And Docker does not notice: `docker info` prints no warnings (`grep -ci` counts the matching lines, 0). Its only forwarding check reads the global switch, `info.IPv4ForwardingDisabled = !readProcBool("/proc/sys/net/ipv4/ip_forward")` (from the source, `pkg/sysinfo/sysinfo_linux.go`), and only then warns "WARNING: IPv4 forwarding is disabled". Turning the interface's switch back on fixes it:

```console runnable
$ sudo sysctl -w net.ipv4.conf.eth0.forwarding=1; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached
net.ipv4.conf.eth0.forwarding = 1
reached
```

On a systemd host, the docs' fix is to let systemd-networkd keep forwarding on, in the interface's `.network` file under `/usr/lib/systemd/network/` (their example is `80-container-host0.network`), in the `[Network]` section:

```ini
[Network]
...
IPForward=kernel
# OR
IPForward=true
```

### A bridge that loses its address

A network tool that "manages" docker0 may remove the address Docker gave it:

```console runnable
$ ip -4 -br addr show docker0; sudo ip addr flush dev docker0; ip -4 -br addr show docker0; ip route | grep docker0; docker network inspect -f '{{range .IPAM.Config}}{{.Gateway}}{{end}}' bridge
docker0          UP             172.17.0.1/16
172.17.0.1
```

`ip addr flush dev docker0` removes every address from the bridge. The second `ip -4 -br addr` prints nothing, `ip route | grep docker0` prints nothing (the `proto kernel` route went with the address), and Docker still says the network's gateway is `172.17.0.1`. Everything on the default bridge breaks:

```console runnable
$ curl -sS -o /dev/null --max-time 3 localhost:8080; echo exit $?; ssh node2 'curl -sS -o /dev/null --max-time 3 node1:8080; echo exit $?'; docker exec web ping -c 1 -W 1 172.17.0.1; echo exit $?
curl: (28) Operation timed out after 3001 milliseconds with 0 bytes received
exit 28
curl: (28) Connection timed out after 3000 milliseconds
exit 28
PING 172.17.0.1 (172.17.0.1): 56 data bytes

--- 172.17.0.1 ping statistics ---
1 packets transmitted, 0 packets received, 100% packet loss
exit 1
```

- `localhost:8080`: docker-proxy accepts the connection, then cannot reach web, so curl waits until `--max-time 3`: "Operation timed out after 3001 milliseconds with 0 bytes received".
- node2: "Connection timed out", no handshake at all: with no route for 172.17.0.0/16, the node sends packets for web towards its default gateway.
- web cannot reach its own gateway: the address is gone.

Starting a container on the bridge works, and repairs nothing:

```console runnable
$ docker run --rm alpine true; echo exit $?; ip -4 -br addr show docker0
exit 0
```

A daemon restart does: the daemon sets up every network again from its stored configuration. The restart also stopped every container, since none has a restart policy:

```console runnable
$ sudo sandbox-dockerd restart; ip -4 -br addr show docker0; docker ps --format '{{.Names}} {{.Status}}' | sort
docker0          DOWN           172.17.0.1/16
```

docker0 has `172.17.0.1/16` again (`DOWN`: no container is attached yet), and `docker ps` prints nothing. Start the containers again:

```console runnable
$ docker start web shop >/dev/null; sleep 1; curl -s -o /dev/null -w '%{http_code}\n' --max-time 3 localhost:8080
200
```

### A bridge that disappears

Deleting appnet's bridge is what a network manager that "cleans up" unknown bridges does:

```console runnable
$ br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' appnet); echo $br; docker start app api >/dev/null; sudo ip link delete $br; ip -br link show type bridge; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?; docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}}{{end}}' appnet
br-0fd447a206c6
docker0          UP             da:c4:fc:66:ff:bf <BROADCAST,MULTICAST,UP,LOWER_UP>
br-6648cea2940d  DOWN           be:b3:34:6b:03:a4 <NO-CARRIER,BROADCAST,MULTICAST,UP>
wget: download timed out
exit 1
appnet 172.18.0.0/16
```

`{{printf "%.12s" .Id}}` prints the first 12 characters of the network ID, which, after `br-`, is the bridge's name. After `ip link delete`, only docker0 and the internal network's bridge are left, app times out, and Docker still lists appnet with its subnet. A restart creates the bridge again, for every network Docker knows:

```console runnable
$ sudo sandbox-dockerd restart; ip -br link show type bridge; docker start app api >/dev/null; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached
docker0          DOWN           da:c4:fc:66:ff:bf <NO-CARRIER,BROADCAST,MULTICAST,UP>
br-6648cea2940d  DOWN           be:b3:34:6b:03:a4 <NO-CARRIER,BROADCAST,MULTICAST,UP>
br-0fd447a206c6  DOWN           da:b8:00:b7:81:45 <NO-CARRIER,BROADCAST,MULTICAST,UP>
reached
```

`br-0fd447a206c6` is back (`DOWN NO-CARRIER` until a container is attached), and app reaches the mirror once started. Until that restart, Docker cannot attach anything to the network. Delete the bridge again:

```console runnable
$ br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' appnet); sudo ip link delete $br; docker exec app ip link show eth0; docker run -d --name app3 --network appnet alpine sleep 1d; echo exit $?
11: eth0@if922: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    link/ether 02:2d:4e:96:ac:d2 brd ff:ff:ff:ff:ff:ff
495bbf748ea4fcf969318f344883ef407fbf3ba1703d6eebbb31f4dc8ce20d75
docker: Error response from daemon: failed to set up container networking: failed to create endpoint app3 on network appnet: adding interface veth3e7f14b to bridge br-0fd447a206c6 failed: Device does not exist

Run 'docker run --help' for more information
exit 125
```

app's eth0 still exists, `UP` and `LOWER_UP`: the veth pair is intact, its node end simply has no bridge any more. (`M-DOWN` is BusyBox's `ip`, which looks for the peer in the container's own namespace and does not find it; *The default bridge network* in [[networking]] explains.) A new container fails: `docker run -d` printed its ID, because the container was created before networking was set up, then "adding interface veth3e7f14b to bridge br-0fd447a206c6 failed: Device does not exist", exit status 125. The container is left behind:

```console runnable
$ docker ps -a --filter name=app3 --format '{{.Names}} {{.Status}}'
app3 Created
```

A restart, and all three start:

```console runnable
$ sudo sandbox-dockerd restart; docker start app api app3 >/dev/null; docker exec app3 wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached
reached
```

A bridge that is set down has the same effect, with no change Docker would see:

```console runnable
$ br=br-$(docker network inspect -f '{{printf "%.12s" .Id}}' appnet); sudo ip link set $br down; ip -br link show $br; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/; echo exit $?; sudo ip link set $br up; docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached
br-0fd447a206c6  DOWN           da:b8:00:b7:81:45 <BROADCAST,MULTICAST>
wget: download timed out
exit 1
reached
```

`ip link set ... down` turns the bridge off; `<BROADCAST,MULTICAST>` has no `UP` any more. app times out, and `up` brings it back with no restart: the bridge kept its address and ports. Adding a flushed address back by hand works the same way; the task *The gateway that went missing* has you do it.

### Keeping network tools away from Docker's interfaces

The docs list the fixes for the common tools. None of them can be run here, since the nodes have no systemd and no NetworkManager.

If `netscript` is installed, consider removing it; on Debian:

```bash
sudo apt-get remove netscript-2.4
```

With NetworkManager, create `/etc/network/interfaces.d/20-docker0` containing the following line. The docs: "this example configuration only "un-manages" the default `docker0` bridge, not custom networks."

```plaintext
iface docker0 inet manual
```

Then restart NetworkManager and check that docker0 shows as `unmanaged`:

```bash
systemctl restart NetworkManager
nmcli device
```

With systemd-networkd, create `/etc/systemd/network/docker.network`, which matches docker0, every user-defined network's bridge and every veth:

```ini
# Ensure that the Docker interfaces are un-managed

[Match]
Name=docker0 br-* veth*

[Link]
Unmanaged=yes
```

Then restart systemd-networkd and Docker, and check with `networkctl` that they are `unmanaged`:

```bash
sudo systemctl restart systemd-networkd
sudo systemctl restart docker
networkctl
```

On hosts where Netplan configures the network through cloud-init, Netplan can override the network manager's settings. The docs' starting point for `/etc/netplan/50-cloud-init.yml` lets it manage only interfaces whose names start with `en`, which Docker's never do:

```yaml
network:
  ethernets:
    all:
      dhcp4: true
      dhcp6: true
      match:
        # edit this filter to match whatever makes sense for your system
        name: en*
  renderer: networkd
  version: 2
```

Then `sudo netplan apply`, restart Docker, and check with `networkctl`. The docs warn: "Incorrect configuration can lead to network connectivity issues."

```quiz
id: unreachable
question: "`wget` in a container fails at once with `can't connect to remote host (172.19.0.2): Network unreachable`. Where is the problem?"
options:
  - text: "In the container's own routing table: no route matches the destination"
    correct: true
  - text: "A firewall rule on the node drops the packets"
    why: "A dropped packet gets no answer, so the client waits and times out. \"Network unreachable\" comes before anything is sent."
  - text: "Nothing listens on port 5000 of 172.19.0.2"
    why: "That gives a reset and \"Connection refused\", after the SYN reached the server."
explain: "The kernel refused to send because it found no route; a container on an `--internal` network, with no default route, fails exactly like this. Check `ip route` in the container first."
```

```quiz
id: nslookup-hosts
question: "In a container, `getent hosts api` prints `10.9.9.9` while `nslookup api` prints `172.18.0.3`. Which address does the application connect to?"
options:
  - text: "10.9.9.9: the C library reads /etc/hosts before asking DNS, and nslookup skips /etc/hosts"
    correct: true
  - text: "172.18.0.3: the embedded DNS server always wins on a user-defined network"
    why: "The embedded server is only asked if /etc/hosts has no answer. A line from `--add-host` comes first."
  - text: "Either one, at random"
    why: "The order is fixed by the resolver configuration: files first, then DNS."
explain: "Test names the way the application resolves them, with `getent`, and read /etc/hosts when it disagrees with nslookup."
```

```quiz
id: iface-switch
question: "Containers on a node cannot reach anything outside it and other machines cannot reach published ports, but `curl localhost:<port>` on the node works. `sysctl net.ipv4.ip_forward` says 1. What should you check next?"
options:
  - text: "The per-interface switches, `net.ipv4.conf.<interface>.forwarding`, for the interface traffic arrives on"
    correct: true
  - text: "Nothing more: with ip_forward at 1, forwarding is on"
    why: "A packet is forwarded only if forwarding is on for the interface it arrived on, and a network manager can switch that off for one interface."
  - text: "docker-proxy, which must be broken"
    why: "docker-proxy is what still works: localhost goes through it, with no forwarding at all."
explain: "Writing ip_forward=1 again does not repair an interface that was switched off; write the interface's own switch, or keep the network manager from changing it."
```

```task
id: iface-forwarding
title: Forwarding, but not everywhere
goal: "On node1, container **app** cannot reach the registry mirror at `172.19.0.2:5000`, and node2 cannot reach **web**'s port 8080, yet `curl localhost:8080` on node1 works and `net.ipv4.ip_forward` is 1. Find the cause and fix it without restarting the daemon."
hints:
  - "Localhost goes through docker-proxy; node2's requests and app's traffic are forwarded. What is different about forwarded packets?"
  - "`sysctl -a 2>/dev/null | grep 'forwarding'` lists every forwarding switch, global and per interface."
setup: |
  docker rm -f -v web app >/dev/null 2>&1
  docker network rm appnet >/dev/null 2>&1
  sudo iptables -F DOCKER-USER 2>/dev/null
  docker run -d --name web -p 8080:80 nginx:alpine >/dev/null
  docker network create appnet >/dev/null
  docker run -d --name app --network appnet alpine sleep 1d >/dev/null
  sysctl -qw net.ipv4.conf.eth0.forwarding=0
checks:
  - name: app reaches the mirror
    run: docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached
    expect: reached
  - name: node2 gets web's page on port 8080
    node: 2
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 node1:8080
    expect: "200"
solution: |
  sudo sysctl -w net.ipv4.conf.eth0.forwarding=1
```

```task
id: lost-gateway
title: The gateway that went missing
goal: "Container **app** on network **appnet** cannot reach the registry mirror at `172.19.0.2:5000`. Docker's view of the network has not changed, but something on the node has. Find what and repair it, keeping the network and the container (the same IDs)."
hints:
  - "Compare what `docker network inspect appnet` says the gateway is with what the bridge on the node really has."
  - "The bridge is `br-` followed by the first 12 characters of the network ID; `ip -br addr show dev <bridge>` shows its addresses."
setup: |
  docker rm -f -v app >/dev/null 2>&1
  docker network rm appnet >/dev/null 2>&1
  mkdir -p /home/learner/lab
  docker network create --subnet 10.70.0.0/24 appnet >/dev/null
  docker run -d --name app --network appnet alpine sleep 1d >/dev/null
  docker network inspect -f '{{.Id}}' appnet > /home/learner/lab/.appnet-id
  docker inspect -f '{{.Id}}' app > /home/learner/lab/.app-id
  sudo ip addr flush dev br-$(cut -c1-12 /home/learner/lab/.appnet-id)
checks:
  - name: app reaches the mirror
    run: docker exec app wget -q -T 3 -O /dev/null http://172.19.0.2:5000/v2/ && echo reached
    expect: reached
    within: 10
  - name: appnet and app are the same network and container
    run: '[ "$(docker network inspect -f "{{.Id}}" appnet)" = "$(cat /home/learner/lab/.appnet-id)" ] && [ "$(docker inspect -f "{{.Id}}" app)" = "$(cat /home/learner/lab/.app-id)" ] && echo same'
    expect: same
solution: |
  sudo ip addr add 10.70.0.1/24 dev br-$(docker network inspect -f '{{printf "%.12s" .Id}}' appnet)
```

```mistakes Common mistakes
- **Starting at the firewall.** Most failures are lower: a process on the wrong address or port, or a name that resolves elsewhere. Those take seconds to check.
- **Installing tools into the container you are debugging.** Use `nsenter` from the node or a container with `--network container:`, and leave it as it was.
- **Trusting nslookup's exit status.** BusyBox's `nslookup` exits 0 for a name that does not exist, and it never reads /etc/hosts. Use `getent hosts`.
- **Reading curl's error without the handshake.** A reset means something answered; a timeout means something dropped; "Network unreachable" means the sender has no route. Three different layers.
- **Testing a published port only from the node.** `localhost` goes through docker-proxy and skips forwarding, `FORWARD` and `DOCKER-USER`; a rule or switch that breaks every other client does not affect it. Test from another machine too.
- **Capturing on one interface and concluding "nothing arrives".** `-i any` on the node shows a forwarded packet once per interface it crosses, before and after NAT; a single interface shows one stage.
- **Filtering with `tcp[...]` and missing IPv6.** Such expressions match IPv4 only; `localhost` is often `::1`.
- **Fixing ip_forward when one interface is off.** The per-interface switch decides for packets arriving there, and rewriting the global one does not reset it.
- **Leaving a trace table or a DOCKER-USER test rule behind.** Delete what you added when you are done.
```
