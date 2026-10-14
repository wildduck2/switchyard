---
id: publishing-ports
title: Publishing a port
summary: Exposed against published, -p in every form (address, random port, ranges, UDP), the docker-proxy and iptables rule behind it, loopback-only ports, port clashes, and why a random port changes on restart.
minutes: 32
objectives:
  - Publish a container port on the host with `-p HOST:CONTAINER`
  - Choose which host interface a port listens on
  - Let Docker pick a host port, and read the mapping back
  - Tell an exposed port from a published one, in `docker ps` and in `docker inspect`
  - Explain what `docker-proxy` and the `DOCKER` nat chain each forward
  - Publish ranges and UDP ports, and use `-P` with `EXPOSE` and `--expose`
  - Diagnose `port is already allocated` and `address already in use`
sources:
  - title: Publishing and exposing ports
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/publishing-ports/
  - title: Port publishing and mapping
    url: https://docs.docker.com/engine/network/port-publishing/
  - title: docker container port
    url: https://docs.docker.com/reference/cli/docker/container/port/
  - title: "docker container run: publish or expose port"
    url: https://docs.docker.com/reference/cli/docker/container/run/#publish
  - title: "Running containers: exposed ports"
    url: https://docs.docker.com/engine/containers/run/#exposed-ports
resources:
  - title: "How Container Networking Works: Building a Bridge Network From Scratch"
    url: https://labs.iximiuz.com/tutorials/container-networking-from-scratch
    kind: lab
    note: "Ivan Velichko wires up veth pairs and a bridge by hand, the same plumbing Docker creates for you."
  - title: "Packet filtering and firewalls"
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
    kind: docs
    note: "The iptables rules behind -p, and why published ports can bypass host firewalls such as UFW."
  - title: "Networking overview"
    url: https://docs.docker.com/engine/network/
    kind: docs
    note: "The big picture of Docker networking, which [[networking]] covers hands-on."
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
    kind: reference
    note: "List listening sockets on a host, for example to find out what already holds port 8080."
---
## Why publish

A container has its own network stack. "When you create or run a container using `docker create` or `docker run`, all ports of containers on bridge networks are accessible from the Docker host and other containers connected to the same network. Ports are not accessible from outside the host or, with the default configuration, from containers in other networks" (from the docs, *Port publishing and mapping*).

```console runnable
$ docker run -d --name inside nginx:alpine >/dev/null; docker ps --format '{{.Names}}  {{.Ports}}'
inside  80/tcp
```

The `PORTS` column says `80/tcp`: a port the container **exposes**, nothing more. The number comes from the image:

```console runnable
$ docker image inspect -f '{{json .Config.ExposedPorts}}' nginx:alpine
{"80/tcp":{}}
```

`ExposedPorts` holds what the image's `EXPOSE` instruction declared: `80/tcp`. It is documentation. It opens nothing on the host:

```console runnable
$ curl -sS -m 3 localhost:80; echo "exit $?"
curl: (7) Failed to connect to localhost port 80 after 0 ms: Could not connect to server
exit 7
```

Port 80 on the host: nothing there. `curl` exits `7`, its code for a failed connection.

```console runnable
$ IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' inside); echo $IP; curl -s $IP | grep '<title>'
172.17.0.2
<title>Welcome to nginx!</title>
```

The container's own address, `172.17.0.2` on the default bridge, works from the Docker host: nginx answers. Other machines can't reach that address, and on Docker Desktop your own computer can't either, because the Docker host is a VM. *The default bridge network* in [[networking]] covers those addresses.

## -p HOST:CONTAINER

"Use the `--publish` or `-p` flag to make a port available outside the host, and to containers in other bridge networks. This creates a firewall rule in the host, mapping a container port to a port on the Docker host to the outside world" (from the docs). `-p 8080:80` means **host port 8080 to container port 80**. The two numbers do not need to match, and the host side always comes first.

```diagram port-publishing
```

```console runnable
$ docker run -d --name web -p 8080:80 nginx:alpine; docker ps --format 'table {{.Names}}\t{{.Ports}}'
de4b0e2fa5a39c07537ea72cff1583d41c0deb3682701f2d2e5d83a70c7e6145
NAMES     PORTS
web       0.0.0.0:8080->80/tcp, [::]:8080->80/tcp
inside    80/tcp
```

The `PORTS` column now reads `0.0.0.0:8080->80/tcp, [::]:8080->80/tcp`: host port 8080 on every IPv4 address (`0.0.0.0`) and every IPv6 address (`[::]`), forwarded to container port 80 over TCP. `inside` still shows its bare `80/tcp`. In this column, an arrow means published, and a bare port means only exposed.

```console runnable
$ curl -s localhost:8080 | head -4
<!DOCTYPE html>
<html>
<head>
<title>Welcome to nginx!</title>
```

### Reading the mapping back

```console runnable
$ docker port web; docker port web 80/tcp; docker port web 80/udp; echo "exit $?"
80/tcp -> 0.0.0.0:8080
80/tcp -> [::]:8080
0.0.0.0:8080
[::]:8080
no public port '80/udp' published for web
exit 1
```

- **`docker port web`**: every mapping, one line each, `CONTAINER_PORT/PROTOCOL -> HOST_IP:HOST_PORT`.
- **`docker port web 80/tcp`**: just the host side for one port. `80` alone means `80/tcp`.
- **`80/udp`**: `no public port '80/udp' published for web`, exit 1. (The docs' example shows an older message, `Error: No public port '7890/udp' published for test`.)

```console runnable
$ docker inspect -f '{{json .HostConfig.PortBindings}}' web; docker inspect -f '{{json .NetworkSettings.Ports}}' web
{"80/tcp":[{"HostIp":"","HostPort":"8080"}]}
{"80/tcp":[{"HostIp":"0.0.0.0","HostPort":"8080"},{"HostIp":"::","HostPort":"8080"}]}
```

Two places in `docker inspect`:

- **`HostConfig.PortBindings`** is what you asked for: container port `80/tcp`, host port `"8080"`, and `HostIp` empty because you named no address.
- **`NetworkSettings.Ports`** is what Docker set up: the same port on `0.0.0.0` and on `::`.

Ports are fixed when the container is created. To change them, remove the container and create a new one.

```tip Your sandbox publishes a few ports to your machine
The runner forwards ports 8080 to 8089 and 9090 from the sandbox to `localhost` on your own computer, if they are free. Publish nginx on 8080 in the sandbox, then open [http://localhost:8080](http://localhost:8080) in your browser.
```

```quiz
id: p-meaning
question: What does `-p 8080:80` do?
options:
  - Forwards container port 8080 to host port 80
  - text: Forwards host port 8080 to container port 80
    correct: true
  - Exposes port 80 only to other containers
  - Opens every port from 80 to 8080
explain: The format is `HOST_PORT:CONTAINER_PORT`.
```

### What does the forwarding

```console runnable
$ sudo ss -ltnp | grep ':8080 '
LISTEN 0      4096         0.0.0.0:8080       0.0.0.0:*    users:(("docker-proxy",pid=3238,fd=8))
LISTEN 0      4096            [::]:8080          [::]:*    users:(("docker-proxy",pid=3244,fd=8))
```

Something on the host now listens on port 8080, twice: `docker-proxy`, one process for `0.0.0.0` and one for `[::]`. `-p` names the process behind each socket, but only your own processes unless you are root, and `docker-proxy` runs as `root`: hence `sudo`.

```console runnable
$ ps -e -o pid,args | grep '[d]ocker-proxy'
   3238 /usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8080 -container-ip 172.17.0.3 -container-port 80 -use-listen-fd
   3244 /usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8080 -container-ip 172.17.0.3 -container-port 80 -use-listen-fd
```

Each `docker-proxy` is told its protocol, the host address and port to listen on, and the container address and port to forward to: `172.17.0.3:80`, `web`'s address. With `-use-listen-fd`, the daemon opens the listening socket itself and hands it over (from the source, `cmd/docker-proxy/main_linux.go`):

```go
// The caller is expected to pass-in open file descriptors ...
const (
	// Pipe for reporting status, as a string. "0\n" if the proxy
	// started normally. "1\n<error message>" otherwise.
	parentPipeFd uintptr = 3 + iota
	// If -use-listen-fd=true, a listening socket ready to accept TCP
	// connections or receive UDP. (Without that option on the command
	// line, the listener needs to be opened by docker-proxy, for
	// compatibility with older docker daemons. In this case fd 4
	// may belong to the Go runtime.)
	listenSockFd
)
```

Both proxies forward to the container's IPv4 address: "Ports on the host's IPv6 addresses will map to the container's IPv4 address if no host IP is given in a port mapping, the bridge network is IPv4-only, and `--userland-proxy=true` (default)" (from the docs).

```console runnable
$ sudo iptables -t nat -S DOCKER | grep 8080
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.3:80
```

And the firewall rule (reading the firewall takes root, so `sudo`): in the `nat` table's `DOCKER` chain, a TCP packet for port 8080 that did **not** arrive from `docker0` (`! -i docker0`) gets its destination rewritten (`DNAT`) to `172.17.0.3:80`. Which packets reach the `DOCKER` chain:

```console runnable
$ sudo iptables -t nat -S PREROUTING | grep DOCKER; sudo iptables -t nat -S OUTPUT | grep -- '-j DOCKER$'
-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER
-A OUTPUT ! -d 127.0.0.0/8 -m addrtype --dst-type LOCAL -j DOCKER
```

- **`PREROUTING`**: packets arriving from outside, addressed to one of the host's own addresses (`--dst-type LOCAL`). A connection from another machine is rewritten here and never touches `docker-proxy`.
- **`OUTPUT`**: connections the host makes itself, to its own addresses, **except** `127.0.0.0/8` (`! -d 127.0.0.0/8`). So `curl localhost:8080` on the host isn't rewritten; it reaches `docker-proxy`, which opens its own connection to the container. *Exposure and publishing decisions* in [[networking]] follows both paths with packet counters.

### Numbers the wrong way round

```console runnable
$ docker run -d --name backwards -p 8081:8080 nginx:alpine >/dev/null; curl -sS -m 3 localhost:8081; echo "exit $?"
curl: (56) Recv failure: Connection reset by peer
exit 56
```

`-p 8081:8080` forwards host port 8081 to container port **8080**, where nginx doesn't listen. The connection to the host port opens, then breaks: `curl` exits `56`, `Recv failure: Connection reset by peer`. Compare exit `7` for a host port with nothing on it.

## Which interfaces

"If you don't specify an IP address (i.e., `-p 80:80` instead of `-p 127.0.0.1:80:80`) when publishing a container's ports, Docker publishes the port on all interfaces (address `0.0.0.0`) by default. These ports are externally accessible. This also applies if you configured UFW to block this specific port, as Docker manages its own iptables rules" (from the docs, `docker container run`).

To keep a port on the host, put the address first: `-p 127.0.0.1:9090:80`. The full form is `HOST_IP:HOST_PORT:CONTAINER_PORT`.

```console runnable
$ docker run -d --name local-httpd -p 127.0.0.1:9090:80 httpd:alpine >/dev/null; docker port local-httpd; ss -ltn | grep ':9090 '
80/tcp -> 127.0.0.1:9090
LISTEN 0      4096       127.0.0.1:9090       0.0.0.0:*
```

One mapping, `127.0.0.1:9090`, and one listening socket, on `127.0.0.1` only. No `[::]` line: naming an IPv4 address publishes on that address alone. For IPv6 loopback too, add a second flag, `-p '[::1]:9090:80'`, quoted because of the brackets.

```console runnable
$ curl -s 127.0.0.1:9090; NODE=$(ip -4 -o addr show eth0 | awk '{print $4}' | cut -d/ -f1); echo $NODE; curl -sS -m 3 $NODE:9090; echo "exit $?"
<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
<html>
<head>
<title>It works! Apache httpd</title>
</head>
<body>
<p>It works!</p>
</body>
</html>
172.19.0.3
curl: (7) Failed to connect to 172.19.0.3 port 9090 after 0 ms: Could not connect to server
exit 7
```

From the host, `127.0.0.1:9090` gets Apache's page. The same port on the host's network address, `172.19.0.3` on `eth0`: `Could not connect to server`, exit 7. Other machines only ever reach that kind of address, so the port is private to the host. "If you include the localhost IP address (`127.0.0.1`, or `::1`) with the publish flag, only the Docker host can access the published container port" (from the docs), with a warning that "In releases older than 28.0.0, hosts within the same L2 segment (for example, hosts connected to the same network switch) can reach ports published to localhost."

```warning Databases and public IPs
`-p 5432:5432` on a server with a public IP address makes your database reachable from anywhere. Bind it to `127.0.0.1`, or better, do not publish it at all and let only other containers reach it ([[networking]]).
```

```quiz
id: all-interfaces
question: With `-p 8080:80` and no IP address, which host interfaces accept connections?
options:
  - Only 127.0.0.1
  - Only the Docker bridge
  - text: All of the host's interfaces
    correct: true
  - None until you run `docker port`
explain: Without a host IP, Docker publishes on 0.0.0.0, and on `::` when IPv6 is available.
```

```quiz
id: loopback-only
question: You want a web container reachable only from the host itself, on port 8080. Which option is right?
options:
  - "`-p 8080:80`"
  - text: "`-p 127.0.0.1:8080:80`"
    correct: true
  - text: "`--expose 8080`"
    why: "--expose only documents a port. It publishes nothing."
  - "`-p 80:127.0.0.1:8080`"
explain: Putting 127.0.0.1 first binds the published port to the loopback interface only.
```

## Let Docker choose

```console runnable
$ docker run -d --name random-port -p 80 nginx:alpine >/dev/null; docker port random-port; cat /proc/sys/net/ipv4/ip_local_port_range
80/tcp -> 0.0.0.0:32768
80/tcp -> [::]:32768
32768	60999
```

`-p 80`, with no host port, publishes container port 80 on a free host port that Docker picks: `32768`. It comes from the host's **ephemeral port range**, `/proc/sys/net/ipv4/ip_local_port_range`, here 32768 to 60999 (from the docs, `docker container run`).

```console runnable
$ docker run -d --name all -P nginx:alpine >/dev/null; docker run -d --name extra --expose 9000 -P nginx:alpine >/dev/null; docker port all; echo ---; docker port extra
80/tcp -> 0.0.0.0:32769
80/tcp -> [::]:32769
---
80/tcp -> 0.0.0.0:32770
80/tcp -> [::]:32770
9000/tcp -> 0.0.0.0:32771
9000/tcp -> [::]:32771
```

**`-P`** (`--publish-all`): "The `-P` flag only publishes port numbers that are explicitly flagged as exposed, either using the Dockerfile `EXPOSE` instruction or the `--expose` flag for the `docker run` command" (from the docs). `all` gets one port, 80 from the image's `EXPOSE`, on `32769`. `extra` adds `--expose 9000`, so it gets two: `32770` for 80 and `32771` for 9000. Each takes the next free port.

```console runnable
$ docker ps -a --format 'table {{.Names}}\t{{.Ports}}' --filter name=extra --filter name=inside
NAMES     PORTS
extra     0.0.0.0:32770->80/tcp, [::]:32770->80/tcp, 0.0.0.0:32771->9000/tcp, [::]:32771->9000/tcp
inside    80/tcp
```

`--expose` alone would have published nothing, just like `inside`'s `80/tcp`.

### Ranges

```console runnable
$ docker run -d --name two -p 8082-8083:80-81 nginx:alpine >/dev/null; docker port two
80/tcp -> 0.0.0.0:8082
80/tcp -> [::]:8082
81/tcp -> 0.0.0.0:8083
81/tcp -> [::]:8083
```

`-p 8082-8083:80-81` maps ranges of the same length, pair by pair: 80 to 8082, 81 to 8083. Nothing listens on port 81 in nginx; publishing never checks.

```console runnable
$ docker run -d --name r1 -p 8085-8086:80 nginx:alpine >/dev/null; docker run -d --name r2 -p 8085-8086:80 nginx:alpine >/dev/null; docker port r1 80; docker port r2 80
0.0.0.0:8085
[::]:8085
0.0.0.0:8086
[::]:8086
```

A **host** range with one container port: Docker picks a free port in the range. `r1` got 8085, and `r2`, run with the same flag, got 8086.

### UDP

```console runnable
$ docker run -d --name udp -p 8084:9999/udp busybox nc -u -l -p 9999 >/dev/null; sleep 1; echo hello-udp | nc -u -w 1 127.0.0.1 8084; sleep 1; docker logs udp; docker port udp
hello-udp
9999/udp -> 0.0.0.0:8084
9999/udp -> [::]:8084
```

TCP is the default. `/udp` publishes a UDP port: `busybox nc -u -l -p 9999` listens for UDP on 9999 in the container, `nc -u` on the host sends `hello-udp` to host port 8084, and the line arrives in the container's log. `docker port` shows `9999/udp`. The docs list `sctp` as the third protocol.

## When the port is taken

```console runnable
$ docker run -d --name web2 -p 8080:80 nginx:alpine; echo "exit $?"; docker ps -a --filter name=web2 --format '{{.Names}}: {{.Status}}'
9e62211b8c0e8ab216ee512bd266250ee699eed746b8f7f0ca41f1dad8d204bc
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint web2 (4ec7842b280d35979bfa06c353f9c9f3734fb4cca66de62ead7fde9b6b9617bf): Bind for 0.0.0.0:8080 failed: port is already allocated

Run 'docker run --help' for more information
exit 125
web2: Created
```

Only one container can hold a given host port on a given address. The second one fails: `Bind for 0.0.0.0:8080 failed: port is already allocated`, exit code 125. The container ID was printed first, because the container is created before its networking is set up, and it is left behind as `Created`, still holding its name.

```console runnable
$ sudo ss -ltnp | grep ':8087 '; docker run -d --name taken -p 8087:80 nginx:alpine; echo "exit $?"
LISTEN 0      1            0.0.0.0:8087       0.0.0.0:*    users:(("nc",pid=3056,fd=3))
9424bf3ad56f941082a5591b0f0fa16d1289b8b4983597b14014f4bffb66520b
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint taken (0d4b81585bec933c8e67071d0bb8c1123f3ed13b55d19f75fc246ada7fcefc53): failed to bind host port 0.0.0.0:8087/tcp: address already in use

Run 'docker run --help' for more information
exit 125
```

A program outside Docker holds port 8087: `nc`, listening on every IPv4 address (`0.0.0.0:8087`). Docker's error is different: `failed to bind host port 0.0.0.0:8087/tcp: address already in use`, exit 125. `sudo ss -ltnp` is how you find out who holds a port.

```quiz
id: port-clash
question: A second `docker run -p 8080:80 …` fails with `port is already allocated`. What else is true?
options:
  - Nothing was created
  - The first container was stopped to free the port
  - text: A new container may be left in the `Created` state
    correct: true
  - Docker picked another port automatically
explain: The container is created before its networking fails, so it stays behind as `Created`, holding its name, until you remove it.
```

```command
id: port-cmd
question: Show which host address and port container port 80 of `web` is published on.
accept:
  - docker port web 80
  - docker port web 80/tcp
  - docker container port web 80
  - docker container port web 80/tcp
pattern: '^docker (container )?port web 80(/tcp)?$'
```

## Finding containers by port

```console runnable
$ docker ps --filter publish=8080 --format '{{.Names}}'; docker ps --filter publish=80 --format '{{.Names}}' | sort | tr '\n' ' '; echo
web
```

`--filter publish=8080` lists the containers that publish **host** port 8080: `web`. `publish=80` finds none, although several containers publish container port 80. *Exposure and publishing decisions* in [[networking]] covers the `expose` filter and port ranges in filters.

## Ports and the container's life

```console runnable
$ docker stop web >/dev/null; docker port web; echo "exit $?"; docker start web >/dev/null; docker port web 80/tcp
exit 0
0.0.0.0:8080
[::]:8080
```

A stopped container publishes nothing: `docker port` prints nothing and exits 0. `docker start` publishes the same fixed port again, 8080.

```console runnable
$ docker restart random-port >/dev/null; docker port random-port 80/tcp
0.0.0.0:32772
[::]:32772
```

A port Docker picked is picked **again** at every start: `random-port` had `32768`, and after a restart it has `32772`. Never hard-code a random port; read it with `docker port` each time.

```console runnable
$ docker container update --help | grep -c -i -E 'publish|port'
0
```

`docker container update` changes limits and the restart policy of an existing container, and has no option about ports (`0` lines match). Changing ports means a new container.

```quiz
id: random-restart
question: "`api` was started with `-p 3000`, and `docker port api` showed `0.0.0.0:32790`. After `docker restart api`, what is true?"
options:
  - It is still on 32790, because ports are fixed at creation
  - text: It may be on a different host port, which `docker port api` shows
    correct: true
  - It is now on host port 3000
  - It publishes nothing until you run `docker port`
explain: "The binding (`HostPort` empty) is fixed, but the port picked for it is chosen again at each start."
```

```quiz
id: publish-all-exposed
question: "An image declares `EXPOSE 80`. You run it with `-P --expose 9000`. What gets published?"
options:
  - Nothing, because `-P` needs port numbers
  - Only 80
  - text: 80 and 9000, each on a host port Docker picks
    correct: true
  - Every port from 80 to 9000
explain: "`-P` publishes every exposed port, from `EXPOSE` and from `--expose`, each on a free ephemeral port."
```

```mistakes
- **Reversing the numbers.** `-p 80:8080` sends host port 80 to container port 8080, where nginx is not listening, and connections are reset.
- **Trying to add a port to a running container.** Ports are set at creation, and `docker update` has no port option. Remove the container and run it again.
- **Expecting `EXPOSE` or `--expose` to make a service reachable.** Only `-p` or `-P` publishes.
- **Browsing to the container port**, `localhost:80`, instead of the host port, `localhost:8080`.
- **Retrying after a port clash and hitting a name conflict.** Remove the `Created` container the failed run left behind.
- **Saving a port Docker picked in a config file.** It changes when the container restarts.
```

## Practice

```task
id: publish-web
title: Publish a web server
goal: Run `nginx:alpine` in the background as `web`, with host port 8080 forwarded to container port 80. Then fetch the page with `curl localhost:8080`.
checks:
  - name: Container port 80 is published on 0.0.0.0:8080
    run: docker port web 80/tcp | head -1
    expect: 0.0.0.0:8080
  - name: The nginx welcome page answers on localhost:8080
    run: wget -qO- localhost:8080 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
solution: |
  docker run -d --name web -p 8080:80 nginx:alpine
  curl -s localhost:8080
```

```task
id: loopback-httpd
title: Loopback only
goal: Run `httpd:alpine` in the background as `local-httpd`, published on host port 9090 of the **loopback interface only**.
hints:
  - Put the IP address before the host port.
checks:
  - name: Port 80 is published on 127.0.0.1:9090 only
    run: docker port local-httpd 80/tcp
    expect: 127.0.0.1:9090
  - name: Apache answers on 127.0.0.1:9090
    run: wget -qO- 127.0.0.1:9090
    match: '[\s\S]*It works![\s\S]*'
solution: docker run -d --name local-httpd -p 127.0.0.1:9090:80 httpd:alpine
```

```task
id: random-port
title: Let Docker choose
goal: Run `nginx:alpine` in the background as `random-port`, publishing container port 80 on a host port that Docker picks. Find out which port it chose and fetch the page from it.
hints:
  - Give `-p` only the container port.
  - "`docker port random-port 80/tcp` shows the choice."
checks:
  - name: Port 80 is published on a port Docker picked
    run: docker port random-port 80/tcp | head -1
    match: '0\.0\.0\.0:\d+'
  - name: nginx answers on that port
    run: |
      port=$(docker port random-port 80/tcp | head -1 | awk -F: '{print $NF}')
      wget -qO- "localhost:$port" | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
solution: |
  docker run -d --name random-port -p 80 nginx:alpine
  docker port random-port 80/tcp
```

```task
id: wrong-way
title: Turn the mapping round
goal: |
  The button below starts `wrongway`, an nginx container published with `-p 8081:8080`. `curl localhost:8081` gets its connection reset. Replace it with a container of the same name, from `nginx:alpine`, that serves the nginx page on host port 8081.
setup: docker rm -f wrongway >/dev/null 2>&1; docker run -d --name wrongway -p 8081:8080 nginx:alpine >/dev/null
hints:
  - nginx listens on port 80 in the container. The host port comes first.
  - Ports can't be changed on an existing container. Remove it and run a new one.
checks:
  - name: Container port 80 of wrongway is published on 0.0.0.0:8081
    run: docker port wrongway 80/tcp | head -1
    expect: 0.0.0.0:8081
  - name: nginx answers on localhost:8081
    run: wget -qO- localhost:8081 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
solution: |
  docker rm -f wrongway
  docker run -d --name wrongway -p 8081:80 nginx:alpine
```

```task
id: find-port
title: Which port did it get?
goal: |
  The button below starts `mystery` with `-P`. Write the host port its container port 80 got, the number only, to `~/lab/m01/port.txt`.
setup: docker rm -f mystery >/dev/null 2>&1; docker run -d --name mystery -P nginx:alpine >/dev/null
hints:
  - "`docker port mystery 80/tcp` prints `ADDRESS:PORT` lines."
  - "`awk -F: '{print $NF}'` keeps what follows the last colon."
checks:
  - name: port.txt holds mystery's host port for 80/tcp
    run: |
      [ "$(cat /home/learner/lab/m01/port.txt)" = "$(docker port mystery 80/tcp | head -1 | awk -F: '{print $NF}')" ] && echo same
    expect: same
solution: |
  mkdir -p /home/learner/lab/m01
  docker port mystery 80/tcp | head -1 | awk -F: '{print $NF}' > /home/learner/lab/m01/port.txt
```
