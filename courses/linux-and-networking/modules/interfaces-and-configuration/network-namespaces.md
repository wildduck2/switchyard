---
id: network-namespaces
title: "Network namespaces"
summary: "Make network namespaces with `ip netns` and see what each holds of its own: interfaces, addresses, routes, sockets and settings. Run a server in one that the rest of the machine cannot reach, connect namespaces with veth pairs and a bridge into a small network of machines, move an interface from one to another, and give a namespace its own `/etc/hosts`."
minutes: 45
objectives:
  - Say what a network namespace holds of its own, and what every process in it shares
  - Make, list and delete named namespaces with `ip netns`, and run commands in one with `ip netns exec` and `ip -n`
  - Connect namespaces with veth pairs and a bridge, and move an interface from one namespace to another
  - Find the processes in a namespace, and the namespace of a process, with `ip netns pids`, `ip netns identify` and `lsns`
  - Give a namespace its own `resolv.conf` and `hosts` through `/etc/netns`
sources:
  - title: "ip-netns(8)"
    url: https://man7.org/linux/man-pages/man8/ip-netns.8.html
  - title: "network_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/network_namespaces.7.html
  - title: "namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
  - title: "unshare(1)"
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: "lsns(8)"
    url: https://man7.org/linux/man-pages/man8/lsns.8.html
  - title: "veth(4)"
    url: https://man7.org/linux/man-pages/man4/veth.4.html
resources:
  - title: "Introducing Linux Network Namespaces"
    url: https://blog.scottlowe.org/2013/09/04/introducing-linux-network-namespaces/
    kind: guide
    note: "A short walk through `ip netns`, veth pairs and moving interfaces, from before containers made namespaces everyday."
  - title: "ip-link(8): netns"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
    kind: reference
    note: "`ip link set DEV netns NAME`, and what moves with an interface and what it loses."
---

## A network stack of its own

A **network namespace** is a copy of the kernel's whole network stack: its own interfaces, addresses, routing tables, neighbour table, firewall rules, sockets and network settings under `/proc/sys/net`. Every process is in exactly one, and sees only that one's. A container is mostly a set of namespaces, a network namespace among them, as *Isolation from scratch* built by hand. *Interfaces with ip* used two as machines to change; this lesson looks at the namespaces themselves.

A process's namespace is a file under `/proc`, and its number is the namespace's identity:

```console runnable
$ readlink /proc/self/ns/net
net:[4026533787]
```

**`ip netns add NAME`** makes a namespace, and keeps it alive with a file in **`/run/netns`**, even with no process in it:

```console runnable
$ sudo ip netns add a

$ ip netns list
a

$ ls -l /run/netns
total 0
-r--r--r-- 1 root root 0 Oct 30 17:23 a

$ sudo ip netns exec a readlink /proc/self/ns/net
net:[4026533918]
```

The file `/run/netns/a` looks empty: it is the namespace itself, mounted there, as a mount keeps a filesystem. **`ip netns exec NAME COMMAND`** runs a command in it, which needs root, and `readlink` there gives another number than the shell's. Inside, there is a loopback, down, and the fallback tunnels *Interfaces with ip* met, and nothing else, not a route, not a socket:

```console runnable
$ sudo ip netns exec a ip -br addr
lo               DOWN
tunl0@NONE       DOWN
gre0@NONE        DOWN
gretap0@NONE     DOWN
erspan0@NONE     DOWN
ip_vti0@NONE     DOWN
ip6_vti0@NONE    DOWN
sit0@NONE        DOWN
ip6tnl0@NONE     DOWN
ip6gre0@NONE     DOWN

$ sudo ip netns exec a ip route

$ sudo ip netns exec a ss -Htuan
```

**`ip -n NAME`** is the short form of `ip netns exec NAME ip`. The settings are the namespace's too, each with its own starting value:

```console runnable
$ sudo ip netns exec a sysctl net.ipv4.ip_forward net.ipv4.ip_default_ttl
net.ipv4.ip_forward = 1
net.ipv4.ip_default_ttl = 64

$ sudo ip netns exec a sysctl -w net.ipv4.ip_default_ttl=32
net.ipv4.ip_default_ttl = 32

$ sysctl net.ipv4.ip_default_ttl
net.ipv4.ip_default_ttl = 64
```

The change in `a` stayed in `a`: every packet sent from `a` now starts with a TTL of 32, and the rest of the machine's with 64. `ip_default_ttl` starts at the kernel's default, 64, in each new namespace. `ip_forward` and the other per-interface settings are copied from the kernel's first namespace, the one it booted with, which has forwarding on here: *Routing* turns it on and off where it matters.

## A socket is in its namespace

A server that listens on 127.0.0.1 in `a` listens on `a`'s loopback, which nothing outside `a` reaches. Bring it up, start a server in the background, and wait until it listens:

```console runnable
$ sudo ip -n a link set lo up

$ sudo ip netns exec a python3 -m http.server --bind 127.0.0.1 8123 > /dev/null 2>&1 &
[1] 12780

$ until sudo ip netns exec a ss -Hltn 'sport = :8123' | grep -q .; do sleep 0.2; done
```

The same address and port, from the sandbox's namespace and from `a`'s:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8123/ || echo "refused"
000
refused

$ sudo ip netns exec a curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8123/
200
```

The sandbox's 127.0.0.1 has nothing on 8123, and curl's connection is refused: it printed `000` for the code it never got, and exited with an error. In `a`, the server answered `200`. Two namespaces can each have a server on the same port without knowing of each other, which is how two containers both listen on port 80. **`ip netns pids NAME`** lists the processes in a namespace, and **`ip netns identify PID`** names the namespace of a process:

```console runnable
$ sudo ip netns pids a
12787

$ ps -o pid,args -p "$(sudo ip netns pids a)"
    PID COMMAND
  12787 python3 -m http.server --bind 127.0.0.1 8123

$ sudo ip netns identify "$(sudo ip netns pids a)"
a
```

The PID the shell gave for the job is sudo's, which runs in the sandbox's namespace; the server is a process sudo started, and only it is in `a`. `ip netns identify` prints nothing for a process in a namespace with no name, such as the shell's. Stop the server:

```console runnable
$ sudo ip netns pids a | xargs -r sudo kill; wait
[1]+  Terminated                 sudo ip netns exec a python3 -m http.server --bind 127.0.0.1 8123 > /dev/null 2>&1
```

`wait` waits for the job to end, and the shell reports it **`Terminated`**: ended by `SIGTERM`, signal 15, the one `kill` sends, which sudo passes on as the way its command ended. Deleting a namespace does not stop its processes. `ip netns delete` removes the name, and a namespace lives on while any process is in it, unreachable by name, with its server still listening on its port. Stop what runs in a namespace before deleting it.

## Connecting namespaces

A veth pair connects two namespaces, as *Interfaces with ip* made one. An interface made in one namespace can also be **moved** to another with **`ip link set dev NAME netns NS`**. Make a pair in `a`, and move one end to a new namespace `b`:

```console runnable
$ sudo ip -n a link add veth-a type veth peer veth-b

$ sudo ip -n a addr add 10.0.0.1/24 dev veth-b

$ sudo ip netns add b

$ sudo ip -n a link set dev veth-b netns b

$ sudo ip -n a -br link show veth-a
veth-a@if11      DOWN           b2:74:d5:ab:66:6e <BROADCAST,MULTICAST>

$ sudo ip -n b addr show dev veth-b
11: veth-b@if12: <BROADCAST,MULTICAST> mtu 1500 qdisc noop state DOWN group default qlen 1000
    link/ether 46:20:f9:f5:d4:b8 brd ff:ff:ff:ff:ff:ff link-netns a
```

`veth-b` is in `b` now, still joined to `veth-a`, with its name and MAC address, and without the address it had: an interface that moves loses its addresses and its routes, and arrives down. A network card moves the same way, and that is how a container is given a real card of its own. Give both ends addresses and bring them up:

```console runnable
$ sudo ip -n a addr add 10.0.0.1/24 dev veth-a; sudo ip -n a link set veth-a up

$ sudo ip -n b addr add 10.0.0.2/24 dev veth-b; sudo ip -n b link set veth-b up

$ sudo ip netns exec a ping -c 1 -W 2 10.0.0.2
PING 10.0.0.2 (10.0.0.2) 56(84) bytes of data.
64 bytes from 10.0.0.2: icmp_seq=1 ttl=64 time=0.087 ms

--- 10.0.0.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.087/0.087/0.087/0.000 ms
```

A veth pair is a cable between two machines. More than two need a switch, and the kernel's is a **bridge**: an interface that other interfaces are plugged into as ports, forwarding frames between them by MAC address, as *Ethernet and switching* described. *Virtual networks* comes back to bridges in full; three machines on one is a few commands. A namespace `sw` holds the bridge, and each machine's cable runs to it:

```console runnable
$ sudo ip netns add sw; sudo ip -n sw link add br0 type bridge; sudo ip -n sw link set br0 up

$ for h in 1 2 3; do sudo ip netns add h$h; sudo ip -n sw link add p$h type veth peer eth0 netns h$h; sudo ip -n sw link set p$h master br0 up; sudo ip -n h$h addr add 10.0.1.$h/24 dev eth0; sudo ip -n h$h link set eth0 up; done

$ sudo ip -n sw -br link show master br0
p1@if11          UP             2e:0b:79:e5:49:03 <BROADCAST,MULTICAST,UP,LOWER_UP>
p2@if11          UP             4e:73:db:36:b4:71 <BROADCAST,MULTICAST,UP,LOWER_UP>
p3@if11          UP             b6:63:7e:22:91:cc <BROADCAST,MULTICAST,UP,LOWER_UP>
```

**`master br0`** plugs a port into the bridge. Each `pN` is a port, with no address of its own, and its other end is `eth0` in `hN`. `show master br0` lists the bridge's ports. `h1` reaches `h3` through it:

```console runnable
$ sudo ip netns exec h1 ping -c 1 -W 2 10.0.1.3
PING 10.0.1.3 (10.0.1.3) 56(84) bytes of data.
64 bytes from 10.0.1.3: icmp_seq=1 ttl=64 time=0.060 ms

--- 10.0.1.3 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.060/0.060/0.060/0.000 ms
```

That is the whole of a lab network: a namespace for each machine, a bridge for each network, a veth for each cable. The routing and firewall modules build theirs this way, and so does Docker's default network, with its `docker0` bridge.

## Namespaces with no name

`ip netns` names namespaces; the kernel does not need names. **`unshare --net`** runs a command in a new namespace that has none, and the namespace ends when its last process does:

```console runnable
$ sudo unshare --net ip -br link show lo
lo               DOWN           00:00:00:00:00:00 <LOOPBACK>
```

A namespace with no name is not in `ip netns list`, and most are like that: a container's, a browser's sandbox, a service's with systemd's `PrivateNetwork=`. **`lsns -t net`** finds every network namespace that has a process in it or a file that keeps it, named or not:

```console runnable
$ sudo lsns -t net -o NS,TYPE,NPROCS,NSFS
        NS TYPE NPROCS NSFS
4026533787 net       7
4026533918 net       0 /run/netns/a
4026534046 net       0 /run/netns/b
4026534176 net       0 /run/netns/sw
4026534304 net       0 /run/netns/h1
4026534433 net       0 /run/netns/h2
4026534563 net       0 /run/netns/h3
```

The first is the sandbox's own, with every process of its terminal in it. The named ones have no process now, and live on through their files in `/run/netns`. `ip netns attach NAME PID` gives a name to the namespace of a running process, so `ip netns exec` can reach a container's. **`nsenter --net=/run/netns/NAME`** enters a namespace too, without the two things `ip netns exec` adds: it mounts a fresh `/sys`, so `/sys/class/net` lists the namespace's interfaces, and it puts the files in `/etc/netns/NAME` over the ones in `/etc`.

## A namespace's own /etc

A program in a namespace reads the same `/etc/resolv.conf` and `/etc/hosts` as every other, which may name servers it cannot reach from there. **`/etc/netns/NAME/`** holds files that `ip netns exec` mounts over `/etc`'s for that namespace alone. The sandbox's `/etc` stays as it is, so this part runs in the lab machine, which a stop throws away:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo ip netns add web

$ sudo mkdir -p /etc/netns/web

$ printf '%s\n' '127.0.0.1 localhost' '10.9.9.9 db.lab db' | sudo tee /etc/netns/web/hosts
127.0.0.1 localhost
10.9.9.9 db.lab db

$ sudo ip netns exec web getent hosts db
10.9.9.9        db.lab db

$ getent hosts db || echo "no db here"
no db here
```

Inside `web`, `db` is 10.9.9.9; outside, there is no `db`. A file that `/etc/netns/web` does not have, `/etc/passwd` say, is the ordinary one. A program in `web` that opens `/etc/hosts` gets the namespace's file: the mount is in a mount namespace that `ip netns exec` makes for the command, so nothing else on the machine sees it.

```console runnable
$ exit
logout
```

## Cleaning up

```console runnable
$ sudo ip -all netns delete

$ lab stop
```

`ip -all netns delete` deletes every named namespace, and with them the veth pairs and the bridge, since a virtual interface goes with its namespace. A real card would go back to the machine's first namespace instead.

## Mistakes

- **Deleting a namespace with a server still in it.** The name goes, and the namespace and its server live on, out of sight of `ip netns`. `ip netns pids` first, and stop what runs.
- **Expecting a moved interface to keep its address.** It arrives down and with no address. Add them in its new namespace.
- **Forgetting the loopback.** A new namespace's `lo` is down, and a server bound to 127.0.0.1 there cannot be reached even from inside.
- **Testing from the wrong namespace.** `curl 127.0.0.1:8123` in the machine's namespace is not the server in `a`. `ip netns exec a curl`.
- **Reading `ip netns list` as every namespace.** It lists the named ones. `lsns -t net` lists every one a process or a file keeps.
- **Editing `/etc/hosts` for one namespace.** Every namespace reads it. `/etc/netns/NAME/hosts`, read through `ip netns exec`.
- **Taking `kill` of the job's PID as the server's.** Under `sudo`, the job is sudo; the server is its child. `ip netns pids` gives the processes in the namespace.

## Check yourself

```quiz
id: ns-holds
question: "Which of these does a network namespace not have its own copy of?"
options:
  - text: "The files under `/etc`"
    correct: true
  - "Its routing table"
  - "Its listening sockets"
  - "The settings under `/proc/sys/net`"
explain: "A network namespace holds the network stack: interfaces, addresses, routes, neighbours, firewall rules, sockets and network settings. Files are the mount namespace's; `ip netns exec` mounts `/etc/netns/NAME` over `/etc` for its command, and that is all."
```

```quiz
id: ns-delete
question: "A server runs in the namespace `api`, and `sudo ip netns delete api` succeeds. What happens to the server?"
options:
  - text: "It goes on running and listening, in a namespace that no longer has a name"
    correct: true
  - "The kernel kills it with the namespace"
  - "It moves to the machine's first namespace"
  - "It loses its socket and exits"
explain: "`ip netns delete` removes the file in `/run/netns`. The namespace lives while any process is in it. `ip netns pids api` before, and stop them."
```

```quiz
id: ns-move
question: "`sudo ip link set dev veth1 netns blue` moves an interface that had `10.0.0.5/24` and was up. What does it have in `blue`?"
options:
  - text: "Its name and MAC address, no IP address, and it is down"
    correct: true
  - "Everything, its address and state included"
  - "Its address, and it is down"
  - "A new name chosen by the kernel"
explain: "Addresses and routes belong to the old namespace's stack. The interface arrives down, with its name, its MAC address and its peer."
```

```quiz
id: ns-same-port
question: "Two namespaces each run a web server on port 8080 bound to 0.0.0.0. What happens?"
options:
  - text: "Both work: each socket is in its own namespace"
    correct: true
  - "The second fails with Address already in use"
  - "Both fail until one moves to another port"
  - "The kernel shares the port between them"
explain: "Ports are per namespace, which is why each container can listen on 80. Only within one namespace do two sockets collide."
```

```quiz
id: ns-list
question: "`ip netns list` is empty, and three containers run on the machine. Where is each container's network namespace?"
options:
  - text: "In the kernel, with no name: `lsns -t net` shows them by their processes"
    correct: true
  - "Nowhere: containers share the machine's network namespace"
  - "In `/var/run/docker/netns`, which `ip netns list` always reads"
  - "They exist only while someone runs `ip netns exec` in them"
explain: "`ip netns list` reads `/run/netns`. A namespace needs a process or a file to live, not a name. `ip netns attach NAME PID` gives one a name."
```

```quiz
id: ns-etc
question: "A command run with `sudo ip netns exec web cat /etc/resolv.conf` prints a file that `cat /etc/resolv.conf` does not. Where does it come from?"
options:
  - text: "`/etc/netns/web/resolv.conf`, which `ip netns exec` mounts over `/etc/resolv.conf` for that command"
    correct: true
  - "The namespace's own copy of `/etc`, made when it was created"
  - "`/run/netns/web`, which holds the namespace's files"
  - "A DNS server inside the namespace"
explain: "`ip netns exec` makes a mount namespace for the command and mounts each file of `/etc/netns/NAME` over its namesake in `/etc`."
```

```command
id: ns-exec-cmd
question: "Show the routing table of the namespace `blue`."
accept:
  - "sudo ip netns exec blue ip route"
  - "sudo ip -n blue route"
  - "sudo ip -n blue route show"
pattern: '^(sudo )?(ip netns exec blue ip (r|ro|rou|rout|route)( show| list)?|ip (-n|-netns) blue (r|ro|rou|rout|route)( show| list)?)$'
explain: "`ip netns exec blue` runs any command in `blue`, and `ip -n blue` is the short form for `ip` itself."
```

```command
id: ns-pids-cmd
question: "List the PIDs of the processes in the namespace `api`."
accept:
  - "sudo ip netns pids api"
  - "ip netns pids api"
pattern: '^(sudo )?ip netns pids api$'
explain: "`ip netns pids` compares each process's namespace with the named one."
```

## Practice

```task
id: ns-pair
title: Two machines and a cable
goal: |
  Make two namespaces, `web` and `db`, joined by a veth pair whose end in `web` is called `eth0` with `10.50.0.1/24`, and whose end in `db` is called `eth0` with `10.50.0.2/24`, so that `web` reaches `db` and `db` reaches `web`.
setup: |
  for n in web db; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null || :; done
hints:
  - '`sudo ip netns add web; sudo ip netns add db`.'
  - '`sudo ip -n web link add eth0 type veth peer eth0 netns db` makes the pair with an end in each.'
  - 'Then an address on each end, and `up` on both.'
checks:
  - name: web and db are namespaces
    run: |
      for n in web db; do [ -e /run/netns/$n ] && echo "$n is there" || echo "no $n"; done
    expect: |
      web is there
      db is there
  - name: web reaches 10.50.0.2
    run: |
      sudo ip netns exec web ping -c 1 -w 5 10.50.0.2 > /dev/null 2>&1 && echo "10.50.0.2 answers" || echo "10.50.0.2 does not answer"
    expect: 10.50.0.2 answers
  - name: db reaches 10.50.0.1
    run: |
      sudo ip netns exec db ping -c 1 -w 5 10.50.0.1 > /dev/null 2>&1 && echo "10.50.0.1 answers" || echo "10.50.0.1 does not answer"
    expect: 10.50.0.1 answers
  - name: each end is eth0, with its address
    run: |
      for n in web db; do printf '%s ' $n; sudo ip -n $n -4 -o addr show dev eth0 2>/dev/null | awk '{print $2, $4}' | grep . || echo "no eth0 address"; done
    expect: |
      web eth0 10.50.0.1/24
      db eth0 10.50.0.2/24
solution: |
  sudo ip netns add web; sudo ip netns add db; sudo ip -n web link add eth0 type veth peer eth0 netns db; sudo ip -n web addr add 10.50.0.1/24 dev eth0; sudo ip -n db addr add 10.50.0.2/24 dev eth0; sudo ip -n web link set eth0 up; sudo ip -n db link set eth0 up
```

```task
id: ns-hand
title: Hand over an interface
goal: |
  The namespace `host` has a veth pair, `uplink` with `10.60.0.1/24` and its peer `spare`, both in `host`. Move `spare` into the namespace `router`, which exists, call it `eth0` there, and give it `10.60.0.254/24`, so that `host` reaches 10.60.0.254.
setup: |
  for n in host router; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  sudo ip netns add host; sudo ip netns add router
  sudo ip -n host link add uplink type veth peer spare
  sudo ip -n host addr add 10.60.0.1/24 dev uplink; sudo ip -n host link set uplink up
hints:
  - '`sudo ip -n host link set dev spare netns router` moves it.'
  - 'In `router`, `sudo ip -n router link set dev spare name eth0` renames it while it is down.'
  - 'Then `sudo ip -n router addr add 10.60.0.254/24 dev eth0` and `up`.'
checks:
  - name: host reaches 10.60.0.254
    run: |
      sudo ip netns exec host ping -c 1 -w 5 10.60.0.254 > /dev/null 2>&1 && echo "10.60.0.254 answers" || echo "10.60.0.254 does not answer"
    expect: 10.60.0.254 answers
  - name: spare is no longer in host
    run: |
      sudo ip -n host link show spare > /dev/null 2>&1 && echo "spare is still in host" || echo "spare has gone"
    expect: spare has gone
  - name: router's eth0 is uplink's peer, with 10.60.0.254/24
    run: |
      sudo ip -n router -4 -o addr show dev eth0 2>/dev/null | awk '{print $2, $4}' | grep . || echo "no eth0 address in router"
      [ -n "$(sudo ip -n router -j link show eth0 2>/dev/null | jq -r '.[0].ifindex')" ] && [ "$(sudo ip -n host -j link show uplink 2>/dev/null | jq -r '.[0].link_index')" = "$(sudo ip -n router -j link show eth0 2>/dev/null | jq -r '.[0].ifindex')" ] && echo "uplink's peer is router's eth0" || echo "uplink's peer is not router's eth0"
    expect: |
      eth0 10.60.0.254/24
      uplink's peer is router's eth0
solution: |
  sudo ip -n host link set dev spare netns router; sudo ip -n router link set dev spare name eth0; sudo ip -n router addr add 10.60.0.254/24 dev eth0; sudo ip -n router link set eth0 up
```

```task
id: ns-stop
title: The server on 8080
goal: |
  Three namespaces, `n1`, `n2` and `n3`, run web servers. One of them listens on port 8080, and must be stopped. The server on port 8081 must go on running, and every namespace must stay.
setup: |
  sudo pkill -9 -f '^python3 -m [h]ttp\.server --bind 127\.0\.0\.1 808[01]$'
  for i in $(seq 1 50); do pgrep -f '^python3 -m [h]ttp\.server --bind 127\.0\.0\.1 808[01]$' > /dev/null || break; sleep 0.1; done
  for n in n1 n2 n3; do sudo ip netns pids $n 2>/dev/null | xargs -r sudo kill -9; sudo ip netns delete $n 2>/dev/null; done
  for n in n1 n2 n3; do sudo ip netns add $n; sudo ip -n $n link set lo up; done
  sudo ip netns exec n2 setsid python3 -m http.server --bind 127.0.0.1 8080 < /dev/null > /dev/null 2>&1 &
  sudo ip netns exec n3 setsid python3 -m http.server --bind 127.0.0.1 8081 < /dev/null > /dev/null 2>&1 &
  for i in $(seq 1 50); do sudo ip netns exec n2 ss -Hltn 'sport = :8080' | grep -q . && sudo ip netns exec n3 ss -Hltn 'sport = :8081' | grep -q . && break; sleep 0.2; done
hints:
  - '`sudo ip netns exec n1 ss -ltnp`, for each namespace, shows what listens and its PID.'
  - '`sudo ip netns pids NAME` lists the processes in a namespace.'
  - 'Kill the process that listens on 8080 with `sudo kill PID`. Deleting its namespace would leave it running.'
  - 'Deleted `n2` already? Its server still runs, in a namespace with no name that `ip netns pids` cannot reach; `pgrep -af http.server` finds it.'
checks:
  - name: nothing listens on 8080, in any namespace
    run: |
      for i in $(seq 1 10); do pgrep -f '^python3 -m [h]ttp\.server( .*)? 8080$' > /dev/null || break; sleep 0.2; done
      pgrep -f '^python3 -m [h]ttp\.server( .*)? 8080$' > /dev/null && echo "a server on 8080 runs" || echo "no server on 8080"
    expect: no server on 8080
  - name: the server on 8081 still answers
    run: |
      sudo ip netns exec n3 curl -s -o /dev/null -w '%{http_code}\n' --max-time 5 http://127.0.0.1:8081/ | grep -x 200 || echo "8081 does not answer"
    expect: "200"
  - name: n1, n2 and n3 are all there
    run: |
      ip netns list | awk '{print $1}' | grep -x -E 'n1|n2|n3' | sort | paste -sd ' '
    expect: n1 n2 n3
solution: |
  sudo ip netns pids n2 | xargs -r sudo kill
```
