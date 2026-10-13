---
id: host-and-none
title: Host, none and container networking
summary: Three network modes skip the usual bridge. `host` puts the container in the host's own network namespace, `none` gives it a namespace with nothing but loopback, and `container:NAME` puts it in another container's namespace. See each one from the inside, what it shares and what it does not, which flags it refuses, and how Compose writes it.
minutes: 30
objectives:
  - Show that a `--network host` container shares the host's network namespace, and what it still keeps to itself (hostname, processes, files)
  - Predict what happens to `-p`, `-P`, `--ip`, `--sysctl` and port conflicts in host mode
  - Run a container with `--network none`, read its loopback-only namespace, and move it onto a network later
  - Share one container's network namespace with another through `--network container:NAME`, and handle restarts of the first
  - Write `network_mode` in Compose for host, none and another service
sources:
  - title: Host network driver
    url: https://docs.docker.com/engine/network/drivers/host/
  - title: None network driver
    url: https://docs.docker.com/engine/network/drivers/none/
  - title: "Networking overview: container networks"
    url: https://docs.docker.com/engine/network/#container-networks
  - title: "docker container run: --uts"
    url: https://docs.docker.com/reference/cli/docker/container/run/#uts
resources:
  - title: "docker container run: --network"
    url: https://docs.docker.com/reference/cli/docker/container/run/#network
    kind: reference
    note: "Every value --network accepts, including container:NAME to share another container's network."
  - title: "Compose file reference: network_mode"
    url: https://docs.docker.com/reference/compose-file/services/#network_mode
    kind: reference
    note: "host, none, service:{name} and container:{name}, and why network_mode and networks cannot be used together."
  - title: "Network drivers"
    url: https://docs.docker.com/engine/network/drivers/
    kind: docs
    note: "The overview of all drivers, including overlay, ipvlan and macvlan for multi-host and LAN setups."
  - title: "network_namespaces(7) manual page"
    url: https://man7.org/linux/man-pages/man7/network_namespaces.7.html
    kind: reference
    note: "The kernel feature behind it all: host mode joins the host's namespace instead of creating one."
---

## Three networks that are always there

Every Docker Engine starts with three networks, and you cannot add or remove any of them:

```console runnable
$ docker network ls
NETWORK ID     NAME      DRIVER    SCOPE
03b9b839a661   bridge    bridge    local
a0d781bacec2   host      host      local
20a3e27cac1a   none      null      local
$ docker network inspect host --format '{{.Name}} {{.Driver}} {{.Scope}} {{json .IPAM.Config}} {{.Internal}}'
host host local null false
$ docker network inspect none --format '{{.Name}} {{.Driver}} {{.Scope}} {{json .IPAM.Config}}'
none null local null
```

- `bridge` is the default bridge network, the one a container joins when you name none.
- `host` uses the `host` driver and `none` the `null` driver. Both are `local` (they exist on this Engine only), and neither has any IPAM configuration (`null`): Docker hands out no addresses on them.

A fourth mode, `container:<name|id>`, is not a network at all. It is the last part of this lesson.

The "host" in this sandbox is the node: a Docker Engine that itself runs in a container, with the hostname `node1`, `eth0` at `172.19.0.3` and the `docker0` bridge. Everything below that says "the host" means that node.

## --network host: the host's network namespace

"If you use the `host` network mode for a container, that container's network stack isn't isolated from the Docker host (the container shares the host's networking namespace), and the container doesn't get its own IP-address allocated" (from the docs). Every network namespace has an inode number, and `/proc/self/ns/net` names the one a process is in:

```console runnable
$ readlink /proc/self/ns/net
net:[4026533106]
$ docker run --rm --network host alpine:3.22 readlink /proc/self/ns/net
net:[4026533106]
$ docker run --rm alpine:3.22 readlink /proc/self/ns/net
net:[4026533243]
```

The host-mode container is in namespace `4026533106`, the node's own. The default container got a new one, `4026533243`. So the host-mode container sees exactly the node's interfaces and addresses:

```console runnable
$ ip -o link | awk -F': ' '{print $2}' | sort | tr '\n' ' '; echo
docker0 erspan0@NONE eth0@if125 gre0@NONE gretap0@NONE ip6_vti0@NONE ip6gre0@NONE ip6tnl0@NONE ip_vti0@NONE lo sit0@NONE tunl0@NONE
$ docker run --rm --network host alpine:3.22 sh -c "ip -o link | awk -F': ' '{print \$2}' | sort | tr '\\n' ' '; echo"
docker0 erspan0@NONE eth0@if125 gre0@NONE gretap0@NONE ip6_vti0@NONE ip6gre0@NONE ip6tnl0@NONE ip_vti0@NONE lo sit0@NONE tunl0@NONE
$ ip -o -4 addr | awk '{print $2, $4}'
lo 127.0.0.1/8
eth0 172.19.0.3/16
docker0 172.17.0.1/16
$ docker run --rm --network host alpine:3.22 sh -c "ip -o -4 addr | awk '{print \$2, \$4}'"
lo 127.0.0.1/8
eth0 172.19.0.3/16
docker0 172.17.0.1/16
$ docker run --rm alpine:3.22 sh -c "ip -o -4 addr | awk '{print \$2, \$4}'"
lo 127.0.0.1/8
eth0 172.17.0.2/16
```

- `ip -o link` prints one line per interface; `awk -F': '` keeps the name. The lists are identical: `docker0`, the node's `eth0` (its `@if125` is the other end of its link, in the machine's Docker), `lo`, and the tunnel devices the kernel adds to every namespace (`tunl0`, `gre0`, `sit0` and so on, all down).
- `ip -o -4 addr` prints one IPv4 address per line. The host-mode container has `172.19.0.3` and `172.17.0.1`, the node's addresses. The default container has its own `eth0`, `172.17.0.2`.

### A server on the host's port

```console runnable
$ docker run -d --name hostnet --network host httpd:alpine
870878acf080df2119d84dc5ca0a87b73b66be44c7d00470ec602dd1562e0d29
$ curl -s localhost:80
<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
<html>
<head>
<title>It works! Apache httpd</title>
</head>
<body>
<p>It works!</p>
</body>
</html>
$ sudo ss -tlnp | grep ':80 '
LISTEN 0      511                *:80               *:*    users:(("httpd",pid=124418,fd=4),("httpd",pid=124417,fd=4),("httpd",pid=124416,fd=4),("httpd",pid=124397,fd=4))
$ docker top hostnet -o pid,comm
PID                 COMMAND
124397              httpd
124416              httpd
124417              httpd
124418              httpd
```

- httpd listens on port 80, and that is the node's port 80: `curl localhost:80` on the node gets the page, with no `-p` anywhere.
- `ss -tlnp` lists listening TCP sockets (`-t` TCP, `-l` listening, `-n` numbers instead of names) with the processes holding them (`-p`). It runs with `sudo` because the httpd processes are not the learner's, and `ss` names other users' processes only for root. `*:80` is port 80 on every address, held by four `httpd` processes: `124397`, `124416`, `124417` and `124418`. `511` is the backlog, the queue of connections waiting to be accepted.
- `docker top` shows the container's processes with the node's process IDs, the same four: `124397` is the first httpd, the parent that opened the socket, and the other three are its workers, which share it.

Docker's own view of it:

```console runnable
$ docker inspect -f '{{.HostConfig.NetworkMode}}' hostnet
host
$ docker inspect -f '{{json .NetworkSettings.Networks}}' hostnet | jq .
{
  "host": {
    "IPAMConfig": null,
    "Links": null,
    "Aliases": null,
    "DriverOpts": null,
    "GwPriority": 0,
    "NetworkID": "a0d781bacec2932cb46dd0a583a67294f48b5533c69c09c1e793e930592e227c",
    "EndpointID": "83f97dd6dbff0383b40f6db4b187cd6432abe616b43e8169c49d42cfa3ff67d2",
    "Gateway": "",
    "IPAddress": "",
    "MacAddress": "",
    "IPPrefixLen": 0,
    "IPv6Gateway": "",
    "GlobalIPv6Address": "",
    "GlobalIPv6PrefixLen": 0,
    "DNSNames": null
  }
}
$ docker inspect -f '{{json .NetworkSettings.Ports}}' hostnet
{}
$ docker port hostnet; echo "lines: $(docker port hostnet | wc -l)"
lines: 0
```

- `NetworkMode` is `host`.
- The container has one endpoint, on the `host` network (its `NetworkID` starts with `a0d781bacec2`, the ID from `docker network ls`). Every address field is empty: no `IPAddress`, no `Gateway`, no `MacAddress`, no `DNSNames`. There is nothing to give; the interfaces belong to the host.
- `Ports` is empty and `docker port` prints nothing: no port is published, because none needs to be.

The docs' step 3 says to "verify that no new interface was created". A bridge container, by contrast, adds a `veth` interface on the host:

```console runnable
$ ip -br link | awk '{print $1}' | sort | tr '\n' ' '; echo
docker0 erspan0@NONE eth0@if125 gre0@NONE gretap0@NONE ip6_vti0@NONE ip6gre0@NONE ip6tnl0@NONE ip_vti0@NONE lo sit0@NONE tunl0@NONE
$ docker run -d --name web httpd:alpine >/dev/null; ip -br link | awk '{print $1}' | sort | tr '\n' ' '; echo
docker0 erspan0@NONE eth0@if125 gre0@NONE gretap0@NONE ip6_vti0@NONE ip6gre0@NONE ip6tnl0@NONE ip_vti0@NONE lo sit0@NONE tunl0@NONE veth0d25de0@if11
$ docker rm -f web >/dev/null
```

With `hostnet` running, the node's list is the same as before. Starting `web` on the default bridge added `veth0d25de0`, the host end of its virtual cable.

### What host mode saves

"It doesn't require network address translation (NAT), and no "userland-proxy" is created for each port" (from the docs). The proxy is a real process. Publish a port on the bridge and look:

```console runnable
$ docker run -d --name web -p 8081:80 httpd:alpine >/dev/null; ps -eo pid,args | grep [d]ocker-proxy
 124806 /usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8081 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
 124811 /usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8081 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
$ docker rm -f web >/dev/null; ps -eo pid,args | grep -c [d]ocker-proxy
0
```

- One `-p 8081:80` started two `docker-proxy` processes, one for IPv4 (`-host-ip 0.0.0.0`) and one for IPv6 (`-host-ip ::`), each forwarding host port 8081 to `172.17.0.2` port 80. (`grep [d]ocker-proxy` matches the processes but not the grep itself.)
- Removing the container removed both. A host-mode container needs neither the proxies nor the NAT rules, which is why the docs list two uses: "To optimize performance" and "In situations where a container needs to handle a large range of ports" (from the docs).

## What host mode does not share

Only the network namespace is the host's. "The container remains isolated in all other aspects (storage, process namespace, user namespace)" (from the docs):

```console runnable
$ readlink /proc/self/ns/uts; readlink /proc/self/ns/pid; readlink /proc/self/ns/mnt
uts:[4026533102]
pid:[4026533104]
mnt:[4026533101]
$ docker run --rm --network host alpine:3.22 sh -c 'readlink /proc/self/ns/uts; readlink /proc/self/ns/pid; readlink /proc/self/ns/mnt'
uts:[4026533239]
pid:[4026533241]
mnt:[4026533238]
$ docker exec hostnet ps -o pid,comm
PID   COMMAND
    1 httpd
    8 httpd
    9 httpd
   10 httpd
   92 ps
```

The UTS namespace (hostname), the PID namespace and the mount namespace all have different numbers from the node's. Inside `hostnet`, httpd is PID `1`, while the node knows it as `124397`.

### The hostname

```console runnable
$ hostname
node1
$ docker run --rm --network host alpine:3.22 hostname
node1
$ docker run --rm alpine:3.22 hostname
3dac3623d682
$ docker run --rm --network host --hostname lab alpine:3.22 hostname
lab
```

- A host-mode container gets the host's name, `node1`, even though it has its own UTS namespace. A normal container gets the first 12 characters of its ID.
- Because the UTS namespace is its own, `--hostname lab` works and changes only the container.

"By default, all containers, including those with `--network=host`, have their own UTS namespace. Setting `--uts` to `host` results in the container using the same UTS namespace as the host" (from the reference):

```console runnable
$ docker run --rm --network host --uts host alpine:3.22 readlink /proc/self/ns/uts
uts:[4026533102]
$ docker run --rm --network host --uts host alpine:3.22 hostname
node1
$ docker run --rm --network host --uts host --hostname lab alpine:3.22 hostname; echo "exit $?"
docker: Error response from daemon: conflicting options: hostname and the UTS mode

Run 'docker run --help' for more information
exit 125
```

With `--uts host` the namespace is the node's own (`4026533102`), and `--hostname` is refused: "Docker disallows combining the `--hostname` and `--domainname` flags with `--uts=host`. This is to prevent containers running in the host's UTS namespace from attempting to change the hosts' configuration" (from the reference). Exit code `125` means the error came from Docker, not from the container.

### /etc/hosts and /etc/resolv.conf

```console runnable
$ cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.19.0.3	node1
$ docker run --rm --network host alpine:3.22 cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.19.0.3	node1
$ docker run --rm --network host --add-host db.lab:192.0.2.10 alpine:3.22 cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
192.0.2.10	db.lab
```

- Without options the container gets a copy of the host's `/etc/hosts`, including the node's own line, `172.19.0.3 node1`.
- With `--add-host`, Docker writes the file itself: the standard `localhost` and IPv6 lines, then `192.0.2.10 db.lab`. The node's own line is gone.

```console runnable
$ grep -v '^#' /etc/resolv.conf

nameserver 127.0.0.11
options ndots:0
$ docker run --rm --network host alpine:3.22 grep -v '^#' /etc/resolv.conf

nameserver 127.0.0.11
options ndots:0
$ docker run --rm --network host --dns 192.0.2.53 alpine:3.22 grep -v '^#' /etc/resolv.conf

nameserver 192.0.2.53
options ndots:0
```

- `/etc/resolv.conf` is the host's too. The node's resolver is `127.0.0.11`, the DNS server of the machine's Docker (the node sits on a user-defined network there). A loopback address works only inside the namespace it belongs to; the host-mode container is in that namespace, so the same line works for it.
- `--dns` still replaces the name server, and keeps the host's `options ndots:0`.

The host's listening sockets are all visible from inside, because they are in the same namespace:

```console runnable
$ docker exec hostnet ss -tlnp 2>&1 | head -3; docker exec hostnet netstat -tln
OCI runtime exec failed: exec failed: unable to start container process: exec: "ss": executable file not found in $PATH
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 127.0.0.11:33025        0.0.0.0:*               LISTEN
tcp        0      0 127.0.0.1:8099          0.0.0.0:*               LISTEN
tcp        0      0 0.0.0.0:22              0.0.0.0:*               LISTEN
tcp        0      0 :::80                   :::*                    LISTEN
tcp        0      0 :::22                   :::*                    LISTEN
```

- httpd:alpine has no `ss`, so the `OCI runtime exec failed` line is `docker exec` saying so; BusyBox `netstat` works.
- `:::80` is httpd. The other lines belong to the node: `127.0.0.11:33025` is the machine's DNS server for the node (port 53 is redirected to it), `127.0.0.1:8099` is a lab service, and port `22` is the node's SSH server. The container could connect to any of them, even to those bound to `127.0.0.1`.

## Ports: -p is ignored, conflicts are real

"Given that the container does not have its own IP-address when using `host` mode networking, port mapping doesn't take effect, and the `-p`, `--publish`, `-P`, and `--publish-all` options are ignored, producing a warning instead" (from the docs). With `hostnet` still holding port 80:

```console runnable
$ docker run -d --name hostnet2 --network host -p 8080:80 httpd:alpine
WARNING: Published ports are discarded when using host network mode
1fbaaa2d45e0d1dbde555d463ed706d3862bd982cfc33b440c46515fd30d3ddc
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8080; echo "exit $?"
000
exit 7
$ docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' hostnet2
exited 1
$ docker logs hostnet2
AH00558: httpd: Could not reliably determine the server's fully qualified domain name, using 172.19.0.3. Set the 'ServerName' directive globally to suppress this message
(98)Address in use: AH00072: make_sock: could not bind to address [::]:80
(98)Address in use: AH00072: make_sock: could not bind to address 0.0.0.0:80
no listening sockets available, shutting down
AH00015: Unable to open logs
$ docker inspect -f '{{json .HostConfig.PortBindings}}' hostnet2
{"80/tcp":[{"HostIp":"","HostPort":"8080"}]}
$ docker rm -f hostnet2 >/dev/null
```

- `WARNING: Published ports are discarded when using host network mode`, and the container is created anyway.
- Port 8080 has nothing: `curl` prints the code `000` and exits `7`, "Failed to connect".
- The container exited with `1`. Its logs say why: `(98)Address in use: AH00072: make_sock: could not bind to address [::]:80` and the same for `0.0.0.0:80`. Port 80 is the node's, `hostnet` already has it, and there is no second port 80 in the same namespace. Then `no listening sockets available, shutting down`.
- `AH00558` is httpd's usual note about the server name. It uses `172.19.0.3`, the node's address, since that is the only address the container sees.
- The discarded mapping is still stored in `HostConfig.PortBindings`.

`-P` behaves the same, but on this Engine it prints no warning:

```console runnable
$ docker run -d --name hostnet2 --network host -P httpd:alpine
99bdb75e3ac897e08536beff6300dee8877b22610444fc5ebefa3ff7144e04eb
$ docker inspect -f '{{.HostConfig.PublishAllPorts}} {{.State.Status}} {{.State.ExitCode}}' hostnet2
true exited 1
$ docker logs hostnet2 2>&1 | tail -3
(98)Address in use: AH00072: make_sock: could not bind to address 0.0.0.0:80
no listening sockets available, shutting down
AH00015: Unable to open logs
$ docker rm -f hostnet2 >/dev/null
```

`PublishAllPorts` is `true`, nothing was published, and the container exited on the same bind error. The docs promise a warning for `-P` too; Docker Engine 29.8.1 printed only the container ID.

```quiz
id: host-p
question: "`hostnet` (httpd, `--network host`) is running. What does `docker run -d --network host -p 8080:80 httpd:alpine` give you?"
options:
  - "httpd on host port 8080"
  - text: "A warning that published ports are discarded, and a container that exits because port 80 is already in use"
    correct: true
  - "An error, and no container"
  - "httpd on both 80 and 8080"
explain: "In host mode the app binds the host's ports itself. `-p` is dropped with a warning, the second httpd tries port 80 in the same namespace, fails with `Address in use`, and exits with 1."
```

## Reaching a host-mode container

From another container, through the host's address on the bridge:

```console runnable
$ docker run --rm alpine:3.22 wget -qO- -T 2 http://172.17.0.1:80
<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
<html>
<head>
<title>It works! Apache httpd</title>
</head>
<body>
<p>It works!</p>
</body>
</html>
```

`172.17.0.1` is the node's address on `docker0`, the default container's gateway. httpd listens on every address of the node, so this reaches it.

Not by name, though:

```console runnable
$ docker network create labnet >/dev/null; docker run -d --name web --network labnet httpd:alpine >/dev/null
$ docker run --rm --network labnet alpine:3.22 ping -c 1 -W 1 web | head -2
PING web (172.18.0.2): 56 data bytes
64 bytes from 172.18.0.2: seq=0 ttl=64 time=0.500 ms
$ docker run --rm --network labnet alpine:3.22 ping -c 1 -W 1 hostnet
ping: bad address 'hostnet'
$ docker rm -f web >/dev/null; docker network rm labnet >/dev/null
```

On `labnet`, the embedded DNS server answers `web` with its address, `172.18.0.2`. `hostnet` is not on `labnet` or on any other network with a DNS server, so `bad address 'hostnet'`.

The other way round, the host-mode container reaches any container by IP, because the host has a route to every bridge:

```console runnable
$ docker run -d --name web httpd:alpine >/dev/null; docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
172.17.0.2
$ docker exec hostnet wget -qO- -T 2 http://$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web)
<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
<html>
<head>
<title>It works! Apache httpd</title>
</head>
<body>
<p>It works!</p>
</body>
</html>
$ docker rm -f web >/dev/null
```

## What host mode refuses

```console runnable
$ docker network connect bridge hostnet
Error response from daemon: container sharing network namespace with another container or host cannot be connected to any other network
$ docker network disconnect host hostnet
Error response from daemon: cannot disconnect container from host network - container was created in host network mode
$ docker run --rm --network host --ip 172.17.0.99 alpine:3.22 true
docker: Error response from daemon: invalid config for network host: invalid endpoint settings:
* user-specified IP address is supported on user-defined networks only
* no configured subnet contains IP address 172.17.0.99

Run 'docker run --help' for more information
$ docker run --rm --network host --sysctl net.ipv4.ip_forward=1 alpine:3.22 true
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: sysctl "net.ipv4.ip_forward" not allowed in host network namespace

Run 'docker run --help' for more information
$ docker run --rm --network host --network bridge alpine:3.22 true
docker: Error response from daemon: failed to set up container networking: failed to add interface veth54dfbfd to sandbox: error setting interface "veth54dfbfd" IP to 172.17.0.2/16: cannot program address 172.17.0.2/16 in sandbox interface because it conflicts with existing route {Ifindex: 12 Dst: 172.17.0.0/16 Src: 172.17.0.1 Gw: <nil> Flags: [] Table: 254 Realm: 0}

Run 'docker run --help' for more information
```

- A container that shares a namespace cannot join any other network, and it cannot leave `host`.
- `--ip` needs a user-defined network with a subnet that contains the address; `host` has neither, so both reasons are listed.
- `net.*` sysctls are refused by runc: "If you use the `--network=host` option using these sysctls are not allowed" (from the reference). Setting one would change the host itself.
- `--network host --network bridge` is not refused up front. Docker tries to add the bridge's interface inside the host's namespace, and fails because the host already has the route for `172.17.0.0/16`.

`--mac-address` is accepted and stored, but there is no interface of the container's own to take it:

```console runnable
$ docker run -d --name hostnet2 --network host --mac-address 02:42:ac:11:00:99 alpine:3.22 sleep 1d >/dev/null; docker inspect -f '{{json .NetworkSettings.Networks.host.MacAddress}}' hostnet2; docker rm -f hostnet2 >/dev/null
"02:42:ac:11:00:99"
```

And the predefined networks stay as they are:

```console runnable
$ docker network create -d host host2
Error response from daemon: only one instance of "host" network is allowed
$ docker network rm host
Error response from daemon: host is a pre-defined network and cannot be removed
exit status 1
$ docker network create -d null none2
Error response from daemon: only one instance of "null" network is allowed
$ docker network rm none
Error response from daemon: none is a pre-defined network and cannot be removed
exit status 1
```

Only one network per Engine may use the `host` driver, and one the `null` driver. `exit status 1` is the CLI's own summary after a failed `rm`.

```quiz
id: host-hostname
question: "On a host named `node1`, what does `docker run --rm --network host alpine:3.22 hostname` print, and in which UTS namespace does it run?"
options:
  - text: "`node1`, in a UTS namespace of its own"
    correct: true
  - "`node1`, in the host's UTS namespace"
  - "The container's short ID, in a UTS namespace of its own"
  - "Nothing, because host mode has no hostname"
explain: "Host mode shares only the network namespace. Docker sets the container's hostname to the host's, but the UTS namespace is still the container's own, which is why `--hostname` works. Only `--uts host` shares the host's UTS namespace, and then `--hostname` is refused."
```

## Where host mode fits

Use it for programs that must see the host's real network, such as monitoring agents and network tools, for servers with a large range of ports, and where the proxy and NAT cost matters. Keep in mind:

- No network isolation: the container can listen on any port of the host and connect to anything bound to the host's loopback.
- One port, one owner: two host-mode containers, or a container and a host service, cannot both listen on the same port.
- No Docker DNS names, no container IP, no `-p`.

Platform support (from the docs):

- Docker Engine on Linux.
- Docker Desktop 4.34 and later, after you sign in and turn on **Settings** > **Resources** > **Network** > **Enable host networking**. There it "works on layer 4": TCP and UDP only, processes "cannot bind to the IP addresses of the host", it does not work with Enhanced Container Isolation, and only Linux containers are supported.
- Swarm services, with `docker service create --network host`: "control traffic (traffic related to managing the swarm and the service) is still sent across an overlay network, but the individual swarm service containers send data using the Docker daemon's host network and ports", so "if a service container binds to port 80, only one service container can run on a given swarm node" (from the docs).

## --network none: loopback only

"If you want to completely isolate the networking stack of a container, you can use the `--network none` flag when starting the container. Within the container, only the loopback device is created" (from the docs). The docs' example with `ip link show` shows only `lo`. On this node:

```console runnable
$ docker run --rm --network none alpine:3.22 ip link show
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
2: tunl0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN qlen 1000
    link/ipip 0.0.0.0 brd 0.0.0.0
3: gre0@NONE: <NOARP> mtu 1476 qdisc noop state DOWN qlen 1000
    link/gre 0.0.0.0 brd 0.0.0.0
4: gretap0@NONE: <BROADCAST,MULTICAST> mtu 1462 qdisc noop state DOWN qlen 1000
    link/ether 00:00:00:00:00:00 brd ff:ff:ff:ff:ff:ff
5: erspan0@NONE: <BROADCAST,MULTICAST> mtu 1450 qdisc noop state DOWN qlen 1000
    link/ether 00:00:00:00:00:00 brd ff:ff:ff:ff:ff:ff
6: ip_vti0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN qlen 1000
    link/ipip 0.0.0.0 brd 0.0.0.0
7: ip6_vti0@NONE: <NOARP> mtu 1428 qdisc noop state DOWN qlen 1000
    link/tunnel6 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00 brd 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00
8: sit0@NONE: <NOARP> mtu 1480 qdisc noop state DOWN qlen 1000
    link/sit 0.0.0.0 brd 0.0.0.0
9: ip6tnl0@NONE: <NOARP> mtu 1452 qdisc noop state DOWN qlen 1000
    link/tunnel6 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00 brd 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00
10: ip6gre0@NONE: <NOARP> mtu 1448 qdisc noop state DOWN qlen 1000
    link/[823] 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00 brd 00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00
$ docker run --rm --network none alpine:3.22 ip link show up
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
```

- `lo` is the only interface that is up.
- The others are the tunnel devices this node's kernel creates in every new network namespace, because their modules are loaded: `tunl0` (IP in IP), `gre0` and `gretap0` (GRE), `erspan0`, `ip_vti0` and `ip6_vti0` (VTI), `sit0` (IPv6 in IPv4), `ip6tnl0` and `ip6gre0`. All are `DOWN` with `qdisc noop`: they carry nothing. On a host without those modules, you see only `lo`, as in the docs.
- `ip link show up` lists only interfaces that are up.

The docs add: "No IPv6 loopback address is configured for containers using the `none` driver." On Docker Engine 29.8.1 it is:

```console runnable
$ docker run --rm --network none alpine:3.22 ip addr show lo
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
    inet 127.0.0.1/8 scope host lo
       valid_lft forever preferred_lft forever
    inet6 ::1/128 scope host
       valid_lft forever preferred_lft forever
$ docker run --rm alpine:3.22 ip addr show lo
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
    inet 127.0.0.1/8 scope host lo
       valid_lft forever preferred_lft forever
    inet6 ::1/128 scope host
       valid_lft forever preferred_lft forever
$ docker run --rm --network none alpine:3.22 sysctl net.ipv6.conf.lo.disable_ipv6 net.ipv6.conf.all.disable_ipv6
net.ipv6.conf.lo.disable_ipv6 = 0
net.ipv6.conf.all.disable_ipv6 = 0
```

Loopback has `127.0.0.1/8` and `::1/128` in a `none` container, exactly as in a default container, and IPv6 is not disabled (`disable_ipv6 = 0`).

```console runnable
$ docker run -d --name isolated --network none alpine:3.22 sleep 1d
55c767cc4cc9874511026432c47b328c5701e93bb1a95d26c53430b9cfc7054f
$ docker inspect -f '{{.HostConfig.NetworkMode}}' isolated
none
$ docker inspect -f '{{json .NetworkSettings.Networks}}' isolated | jq .
{
  "none": {
    "IPAMConfig": null,
    "Links": null,
    "Aliases": null,
    "DriverOpts": null,
    "GwPriority": 0,
    "NetworkID": "20a3e27cac1a0139ce2fed66393122643285843badaa38ad2b337a34cce55d15",
    "EndpointID": "3173afe11165edffaff9e5839aaaae229e9c333509a29e7d4e4893cc8037f2c7",
    "Gateway": "",
    "IPAddress": "",
    "MacAddress": "",
    "IPPrefixLen": 0,
    "IPv6Gateway": "",
    "GlobalIPv6Address": "",
    "GlobalIPv6PrefixLen": 0,
    "DNSNames": null
  }
}
$ docker exec isolated ip route; echo "exit $?"
exit 0
$ docker exec isolated wget -qO- -T 2 http://192.0.2.1; echo "exit $?"
wget: can't connect to remote host (192.0.2.1): Network unreachable
exit 1
```

- `NetworkMode` is `none`, and the one endpoint is on the `none` network (`20a3e27cac1a`) with every address field empty.
- `ip route` prints nothing and succeeds: there is no route at all, not even a default one.
- So any address outside loopback is `Network unreachable` at once; no packet leaves.

### Name resolution, and loopback

```console runnable
$ docker exec isolated cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 8.8.8.8
nameserver 8.8.4.4
options ndots:0

# Based on host file: '/etc/resolv.conf' (legacy)
# Used default nameservers.
# Overrides: []
# Option ndots from: host
$ docker exec isolated cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
$ docker exec isolated nslookup docker.com; echo "exit $?"
nslookup: can't connect to remote host (8.8.8.8): Network unreachable
exit 1
```

- Docker still writes `/etc/resolv.conf`. The node's own resolver, `127.0.0.11`, is a loopback address that means nothing in another namespace, so Docker left it out; with no name server left, it wrote its defaults, Google's `8.8.8.8` and `8.8.4.4` (`Used default nameservers.`). The comments say where each part came from, and that Docker stops managing the file once you edit it.
- They are unreachable anyway: `nslookup` fails with `Network unreachable`.
- `/etc/hosts` has only the standard entries. There is no line for the container's own name, because it has no address.

Loopback itself works, so programs inside the container can still talk to each other:

```console runnable
$ docker exec -d isolated sh -c 'echo hello from loopback | nc -l -p 8081 -s 127.0.0.1'
$ docker exec isolated nc 127.0.0.1 8081
hello from loopback
```

`docker exec -d` starts BusyBox `nc` in the background, listening on `127.0.0.1:8081` (`-l -p 8081 -s 127.0.0.1`) and sending one line to whoever connects. The second `nc` connects and prints it.

### -p with none

```console runnable
$ docker run --rm --network none -p 8080:80 alpine:3.22 true; echo "exit $?"
exit 0
$ docker run -d --name np --network none -p 8080:80 alpine:3.22 sleep 1d; docker inspect -f '{{json .HostConfig.PortBindings}} {{json .NetworkSettings.Ports}}' np; docker port np; docker rm -f np >/dev/null
efc26b3e0fd71f2d5cef7deb81109d40f2dc316b7df74fba92ddf8000d610c3a
{"80/tcp":[{"HostIp":"","HostPort":"8080"}]} {}
```

No warning and no error: the mapping is stored in `PortBindings`, and nothing is published (`Ports` is `{}`, `docker port` prints nothing). There is no address to forward to.

### Leaving none

```console runnable
$ docker network connect bridge isolated
Error response from daemon: container cannot be connected to multiple networks with one of the networks in private (none) mode
$ docker network disconnect none isolated
$ docker inspect -f '{{.HostConfig.NetworkMode}} {{json .NetworkSettings.Networks}}' isolated
none {}
$ docker network connect bridge isolated
$ docker inspect -f '{{.HostConfig.NetworkMode}} {{range $k, $v := .NetworkSettings.Networks}}{{$k}}={{$v.IPAddress}} {{end}}' isolated
none bridge=172.17.0.2
$ docker exec isolated sh -c "ip -o -4 addr | awk '{print \$2, \$4}'"
lo 127.0.0.1/8
eth0 172.17.0.2/16
$ docker restart isolated >/dev/null; docker exec isolated sh -c "ip -o -4 addr | awk '{print \$2, \$4}'"
lo 127.0.0.1/8
eth0 172.17.0.2/16
$ docker rm -f isolated >/dev/null
```

- `none` does not mix with other networks: `container cannot be connected to multiple networks with one of the networks in private (none) mode`.
- Disconnect from `none` first. The container then has no network at all (`{}`), and `connect bridge` works: it gets `eth0` at `172.17.0.2`, while running.
- `NetworkMode` still says `none`, but the bridge connection is kept across a restart.

### A job that needs no network

Use `none` for jobs that only transform files, such as converting documents or checking uploads, so that even a compromised job cannot phone home or attack other services:

```console runnable
$ docker volume create uploads >/dev/null; docker run --rm -v uploads:/data alpine:3.22 sh -c 'printf "a,b\n1,2\n" > /data/in.csv'
$ docker run --rm --network none -v uploads:/data alpine:3.22 sh -c 'tr , "\t" < /data/in.csv > /data/out.tsv && cat /data/out.tsv'
a	b
1	2
$ docker volume rm uploads >/dev/null
```

The first container writes a CSV file into the volume; the second, with no network, turns commas into tabs. Volumes, bind mounts and standard input and output all work without a network.

```diagram network-drivers
```

```quiz
id: none-use
question: A container converts untrusted uploaded images, reading and writing files in a volume. Which network fits best?
options:
  - host, for speed
  - The default bridge
  - text: none, so a malicious file cannot open any connection
    correct: true
  - A user-defined network
explain: If a job needs no network, taking it away removes a whole class of attacks. Its volume works the same.
```

```quiz
id: none-leave
question: "`docker network connect bridge isolated` fails for a container started with `--network none`. How do you give it the bridge without recreating it?"
options:
  - text: "`docker network disconnect none isolated`, then `docker network connect bridge isolated`"
    correct: true
  - "`docker update --network bridge isolated`"
  - "Restart it; `none` is dropped on restart"
  - "It cannot be done; the container must be recreated"
explain: "`none` refuses to share the container with other networks (`private (none) mode`). After it is disconnected, the container has no network and can be connected to one. `NetworkMode` keeps saying `none`, but the connection stays across restarts."
```

```command
id: none-cmd
question: Run a throwaway `alpine:3.22` container with no networking at all that lists the network interfaces that are up, with `ip link show up`.
accept:
  - docker run --rm --network none alpine:3.22 ip link show up
  - docker run --rm --net none alpine:3.22 ip link show up
  - docker run --rm --network=none alpine:3.22 ip link show up
  - docker run --rm --net=none alpine:3.22 ip link show up
pattern: '^docker (container )?run --rm (--network|--net)[ =]none alpine:3\.22 ip link show up$'
```

## --network container:NAME: another container's namespace

"In addition to user-defined networks, you can attach a container to another container's networking stack directly, using the `--network container:<name|id>` flag format" (from the docs). The docs' example is a Redis server that listens only on `127.0.0.1`, and a client in its namespace:

```console runnable
$ docker run -d --name redis redis:alpine --bind 127.0.0.1
e1e63b2888e9a7a399ab13a76e93869137ec2f981a3051f96f1ed2657b55e087
$ docker run --rm --network container:redis redis:alpine redis-cli -h 127.0.0.1 ping
PONG
$ docker run --rm redis:alpine redis-cli -h $(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' redis) ping
Could not connect to Redis at 172.17.0.2:6379: Connection refused
```

- `redis:alpine --bind 127.0.0.1`: the image's entrypoint sees an option and runs `redis-server --bind 127.0.0.1`.
- The client in Redis's namespace reaches it on `127.0.0.1`: `PONG`.
- A client on the bridge, going to Redis's bridge address `172.17.0.2`, gets `Connection refused`: nothing listens there.

This is the sidecar pattern, and how the containers of a Kubernetes Pod share one network. What the second container shares:

```console runnable
$ docker run -d --name cli --network container:redis alpine:3.22 sleep 1d
e73e60f3c75a37cf36eaa3b7fd11b04363ddf80c2db2007c22904d7e173301b8
$ docker inspect -f '{{.HostConfig.NetworkMode}}' cli
container:e1e63b2888e9a7a399ab13a76e93869137ec2f981a3051f96f1ed2657b55e087
$ docker inspect -f '{{.Id}}' redis
e1e63b2888e9a7a399ab13a76e93869137ec2f981a3051f96f1ed2657b55e087
$ docker inspect -f '{{json .NetworkSettings.Networks}}' cli
{}
$ docker exec cli netstat -tln
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 127.0.0.1:6379          0.0.0.0:*               LISTEN
$ docker exec cli ps -o pid,comm
PID   COMMAND
    1 sleep
   13 ps
```

- `NetworkMode` is `container:` plus the full ID of `redis`: the name was resolved when `cli` was created.
- `cli` has no networks of its own (`{}`).
- `netstat` in `cli` shows Redis's socket, `127.0.0.1:6379`.
- The processes are not shared: `cli` sees only its `sleep`.

The same pair once more, recreated, so the IDs differ from above:

```console runnable
$ docker run -d --name redis redis:alpine --bind 127.0.0.1
9140562b38949e6cba3af4a3ac8e1f05982366ca59608a00a7030eb6802b1acf
$ docker run -d --name cli --network container:redis alpine:3.22 sleep 1d
b89af175b4f34513e278d30e2db735ec80d4a9780310a9e078daa98a1faa2792
$ docker run --rm --network container:redis alpine:3.22 sh -c "ip -o -4 addr | awk '{print \$2, \$4}'"
lo 127.0.0.1/8
eth0 172.17.0.2/16
$ docker exec cli cat /etc/hostname; docker exec redis cat /etc/hostname
9140562b3894
9140562b3894
$ docker inspect -f '{{.HostnamePath}} {{.ResolvConfPath}} {{.HostsPath}}' cli
/var/lib/docker/containers/9140562b38949e6cba3af4a3ac8e1f05982366ca59608a00a7030eb6802b1acf/hostname /var/lib/docker/containers/9140562b38949e6cba3af4a3ac8e1f05982366ca59608a00a7030eb6802b1acf/resolv.conf /var/lib/docker/containers/9140562b38949e6cba3af4a3ac8e1f05982366ca59608a00a7030eb6802b1acf/hosts
$ docker inspect -f '{{.HostnamePath}} {{.ResolvConfPath}} {{.HostsPath}}' redis
/var/lib/docker/containers/9140562b38949e6cba3af4a3ac8e1f05982366ca59608a00a7030eb6802b1acf/hostname /var/lib/docker/containers/9140562b38949e6cba3af4a3ac8e1f05982366ca59608a00a7030eb6802b1acf/resolv.conf /var/lib/docker/containers/9140562b38949e6cba3af4a3ac8e1f05982366ca59608a00a7030eb6802b1acf/hosts
```

- Same addresses: `eth0` is Redis's `172.17.0.2`.
- Same hostname, Redis's short ID. `cli`'s `hostname`, `resolv.conf` and `hosts` files are the ones in Redis's folder under `/var/lib/docker/containers/`.

### Flags that do not apply

"The following flags aren't supported for containers using the `container:` networking mode: `--add-host`, `--hostname`, `--dns`, `--dns-search`, `--dns-option`, `--mac-address`, `--publish`, `--publish-all`, `--expose`" (from the docs). Six are refused:

```console runnable
$ docker run --rm --network container:redis --hostname x alpine:3.22 true
docker: Error response from daemon: conflicting options: hostname and the network mode

Run 'docker run --help' for more information
$ docker run --rm --network container:redis --dns 192.0.2.53 alpine:3.22 true
docker: Error response from daemon: conflicting options: dns and the network mode

Run 'docker run --help' for more information
$ docker run --rm --network container:redis --add-host a:192.0.2.1 alpine:3.22 true
docker: Error response from daemon: conflicting options: custom host-to-IP mapping and the network mode

Run 'docker run --help' for more information
$ docker run --rm --network container:redis -p 6380:6379 alpine:3.22 true
docker: Error response from daemon: conflicting options: port publishing and the container type network mode

Run 'docker run --help' for more information
$ docker run --rm --network container:redis -P alpine:3.22 true
docker: Error response from daemon: conflicting options: port publishing and the container type network mode

Run 'docker run --help' for more information
$ docker run --rm --network container:redis --expose 80 alpine:3.22 true
docker: Error response from daemon: conflicting options: port exposing and the container type network mode

Run 'docker run --help' for more information
$ docker network connect bridge cli
Error response from daemon: container sharing network namespace with another container or host cannot be connected to any other network
```

The other three are accepted and do nothing:

```console runnable
$ docker run --rm --network container:redis --dns-search lab --dns-option ndots:2 alpine:3.22 grep -v '^#' /etc/resolv.conf

nameserver 8.8.8.8
nameserver 8.8.4.4
options ndots:0
$ docker run --rm --network container:redis --mac-address 02:42:ac:11:00:99 alpine:3.22 cat /sys/class/net/eth0/address
f6:be:4a:2c:d5:c9
$ docker exec redis cat /sys/class/net/eth0/address
f6:be:4a:2c:d5:c9
```

The `resolv.conf` is Redis's, with no `search lab` and `ndots:0`, and `eth0` keeps Redis's MAC address.

### When the first container restarts

The namespace belongs to the first container's running process:

```console runnable
$ docker restart redis >/dev/null; docker exec cli sh -c "ip -o -4 addr | awk '{print \$2, \$4}'"
lo 127.0.0.1/8
$ docker restart cli >/dev/null; docker exec cli sh -c "ip -o -4 addr | awk '{print \$2, \$4}'"
lo 127.0.0.1/8
eth0 172.17.0.2/16
$ docker stop redis >/dev/null; docker restart cli; echo "exit $?"
Error response from daemon: Cannot restart container cli: cannot join network namespace of a non running container: container redis is exited
exit 1
$ docker run --rm --network container:nosuch alpine:3.22 true
docker: Error response from daemon: joining network namespace of container: No such container: nosuch

Run 'docker run --help' for more information
```

- After `redis` restarted, `cli` kept running in the old namespace, which lost its `eth0`: only `lo` is left. `redis` got a new namespace.
- Restarting `cli` joins the new one, and `eth0` is back.
- `cli` cannot start while `redis` is stopped: `cannot join network namespace of a non running container`.
- The name must exist when the container is created.

```quiz
id: container-restart
question: "`cli` runs with `--network container:redis`. You restart `redis`. What does `cli` see?"
options:
  - text: "Only loopback, until `cli` is restarted too"
    correct: true
  - "Redis's new namespace, at once"
  - "Nothing; `cli` is stopped with `redis`"
  - "Its own new `eth0` on the default bridge"
explain: "`cli` stays in the namespace it joined, which lost its interface when Redis's process ended. The restarted Redis has a new namespace; restarting `cli` joins it."
```

```command
id: container-cmd
question: "Run a throwaway `redis:alpine` container in the network namespace of the running container `redis` that runs `redis-cli -h 127.0.0.1 ping`."
accept:
  - docker run --rm --network container:redis redis:alpine redis-cli -h 127.0.0.1 ping
  - docker run --rm --net container:redis redis:alpine redis-cli -h 127.0.0.1 ping
  - docker run --rm --network=container:redis redis:alpine redis-cli -h 127.0.0.1 ping
  - docker run --rm --net=container:redis redis:alpine redis-cli -h 127.0.0.1 ping
pattern: '^docker (container )?run --rm (--network|--net)[ =]container:redis redis:alpine redis-cli -h 127\.0\.0\.1 ping$'
```

## In Compose: network_mode

Compose writes all of these with `network_mode`: `host`, `none`, `service:{name}` for another service of the project, and `container:{name}` for any container.

```console runnable
$ cat compose.yaml
services:
  cache:
    image: redis:alpine
    command: ["redis-server", "--bind", "127.0.0.1"]
  cli:
    image: redis:alpine
    network_mode: "service:cache"
    command: ["sh", "-c", "sleep 2; redis-cli -h 127.0.0.1 ping; sleep 1d"]
  web:
    image: httpd:alpine
    network_mode: host
  convert:
    image: alpine:3.22
    network_mode: none
    command: ["ip", "-o", "link", "show", "up"]
$ docker compose config --format json | jq -c '.services | to_entries[] | {(.key): {network_mode: .value.network_mode, networks: .value.networks}}'
{"cache":{"network_mode":null,"networks":{"default":null}}}
{"cli":{"network_mode":"service:cache","networks":null}}
{"convert":{"network_mode":"none","networks":null}}
{"web":{"network_mode":"host","networks":null}}
```

`config` fills in `networks: {default}` only for `cache`, the one service without `network_mode`. The other three get no networks.

```console runnable
$ docker compose up -d
 Network nm_default Creating
 Network nm_default Creating
 Container nm-web-1 Creating
 Container nm-convert-1 Creating
 Network nm_default Created
 Network nm_default Created
 Container nm-cache-1 Creating
 Container nm-convert-1 Created
 Container nm-web-1 Created
 Container nm-cache-1 Created
 Container nm-cli-1 Creating
 Container nm-cli-1 Created
 Container nm-convert-1 Starting
 Container nm-cache-1 Starting
 Container nm-web-1 Starting
 Container nm-convert-1 Started
 Container nm-cache-1 Started
 Container nm-cli-1 Starting
 Container nm-cli-1 Started
 Container nm-web-1 Started
$ docker compose ps -a --format '{{.Service}} {{.State}} {{.Ports}}'
cache running 6379/tcp
cli running
convert exited
web running
$ docker compose logs cli convert
cli-1  | PONG
convert-1  | 1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN qlen 1000\    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
$ docker inspect -f '{{.Name}} {{.HostConfig.NetworkMode}}' nm-cache-1 nm-cli-1 nm-web-1 nm-convert-1
/nm-cache-1 nm_default
/nm-cli-1 container:6d3764b8bb3be5016a90f99d66a4c4784f176e94dcc829062fdf2e7ea58a7e4d
/nm-web-1 host
/nm-convert-1 none
$ docker inspect -f '{{.Id}}' nm-cache-1
6d3764b8bb3be5016a90f99d66a4c4784f176e94dcc829062fdf2e7ea58a7e4d
$ docker network ls --filter label=com.docker.compose.project=nm
NETWORK ID     NAME         DRIVER    SCOPE
5476e3120387   nm_default   bridge    local
$ docker compose down
 Container nm-convert-1 Stopping
 Container nm-cli-1 Stopping
 Container nm-web-1 Stopping
 Container nm-convert-1 Stopped
 Container nm-convert-1 Removing
 Container nm-convert-1 Removed
 Container nm-web-1 Stopped
 Container nm-web-1 Removing
 Container nm-web-1 Removed
 Container nm-cli-1 Stopped
 Container nm-cli-1 Removing
 Container nm-cli-1 Removed
 Container nm-cache-1 Stopping
 Container nm-cache-1 Stopped
 Container nm-cache-1 Removing
 Container nm-cache-1 Removed
 Network nm_default Removing
 Network nm_default Removed
```

- `cli` was created after `cache`: `service:cache` makes Compose start `cache` first, and becomes `container:<cache's ID>`.
- `cli` got `PONG` from Redis on `127.0.0.1`, and `convert` printed only `lo`, then exited.
- `web` runs in the node's namespace, and `ps` shows no ports for it. `cache` shows `6379/tcp`, the port its image exposes, published nowhere.
- Compose made `nm_default` for `cache` alone.

`network_mode` and `networks` exclude each other, and `ports` with `host` gets the same warning as `-p`:

```console runnable
$ cat bad.yaml
services:
  web:
    image: httpd:alpine
    network_mode: host
    networks: [front]
networks:
  front: {}
$ docker compose -f bad.yaml config
service web declares mutually exclusive `network_mode` and `networks`: invalid compose project
$ cat bad2.yaml
services:
  web:
    image: httpd:alpine
    network_mode: host
    ports: ["8080:80"]
$ docker compose -f bad2.yaml up -d; echo "exit $?"
 Container nm-web-1 Creating
 web Published ports are discarded when using host network mode
 Container nm-web-1 Created
 Container nm-web-1 Starting
 Container nm-web-1 Started
exit 0
$ docker compose -f bad2.yaml ps -a --format '{{.Service}} {{.State}} {{.Ports}}'
web running
$ docker compose -f bad2.yaml down
 Container nm-web-1 Stopping
 Container nm-web-1 Stopped
 Container nm-web-1 Removing
 Container nm-web-1 Removed
```

- The first file is rejected before anything runs: a service cannot have both `network_mode` and `networks`.
- `web Published ports are discarded when using host network mode`, then the service starts, with no ports.

```mistakes
- **Using host networking to "fix" connectivity problems.** It trades them for port conflicts and no isolation. Fix the network design instead.
- **Adding `-p` or `ports:` in host mode** and expecting a mapping. It is discarded; `-P` does not even warn.
- **Running two host-mode containers on the same port.** The second one fails with `Address in use` and exits.
- **Expecting Docker DNS names for host-mode containers.** They are on no Docker network; reach them through the host's address.
- **Setting a `net.*` sysctl or `--ip` in host mode.** Both are refused; they would change the host.
- **Giving network access to jobs that need none.** Use `--network none`.
- **Trusting the tunnel devices in a `none` container.** `tunl0`, `gre0` and the rest are created by the kernel and stay down.
- **Connecting a `none` container to a network without disconnecting `none` first.**
- **Restarting the main container of a `container:` pair and not its sidecar.** The sidecar is left with only loopback until it restarts too.
- **Passing `--dns-search`, `--dns-option` or `--mac-address` with `container:`** and expecting an effect.
- **Mixing `network_mode` and `networks` in one Compose service.**
```

## Practice

```task
id: hostnet
title: A server on the host's own port
goal: |
  Run `httpd:alpine` in the background as `hostnet` using the **host** network, and load its page from your shell on `localhost:80`.
checks:
  - name: hostnet uses the host network
    run: docker inspect -f '{{.HostConfig.NetworkMode}}' hostnet
    expect: host
  - name: The page answers on the host's port 80
    run: curl -s localhost:80
    match: '[\s\S]*It works![\s\S]*'
    within: 20
  - name: Docker published nothing
    run: docker port hostnet | wc -l
    expect: "0"
solution: |
  docker run -d --name hostnet --network host httpd:alpine
  sleep 1
  curl -s localhost:80
```

```task
id: isolated
title: No network at all
goal: |
  Run `alpine:3.22` in the background as `isolated` (`sleep 1d`) with no networking, and check which network interfaces are up.
checks:
  - name: Only loopback is up
    run: "docker exec isolated ip -o link show up | cut -d: -f2 | tr -d ' '"
    expect: lo
  - name: It is on the none network
    run: docker inspect -f '{{.HostConfig.NetworkMode}}' isolated
    expect: none
solution: |
  docker run -d --name isolated --network none alpine:3.22 sleep 1d
  docker exec isolated ip link show up
```

```task
id: sidecar
title: A sidecar in another container's namespace
goal: |
  Run `redis:alpine` in the background as `cache`, listening only on `127.0.0.1`. Then run `redis:alpine` in the background as `sidecar`, running `sleep 1d` in `cache`'s network namespace, so that `redis-cli` in `sidecar` reaches Redis on `127.0.0.1`.
checks:
  - name: sidecar uses cache's network namespace
    run: '[ "$(docker inspect -f "{{.HostConfig.NetworkMode}}" sidecar)" = "container:$(docker inspect -f "{{.Id}}" cache)" ] && echo same'
    expect: same
  - name: Redis answers on 127.0.0.1 inside sidecar
    run: docker exec sidecar redis-cli -h 127.0.0.1 ping
    expect: PONG
    within: 20
  - name: Redis listens only on loopback
    run: docker exec cache netstat -tln | grep -c '127.0.0.1:6379'
    expect: "1"
solution: |
  docker run -d --name cache redis:alpine --bind 127.0.0.1
  docker run -d --name sidecar --network container:cache redis:alpine sleep 1d
  sleep 1
  docker exec sidecar redis-cli -h 127.0.0.1 ping
```
