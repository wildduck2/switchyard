---
id: port-publishing-in-depth
title: Port publishing in depth
summary: [[containers-from-zero]] published one port. Real services need more control. Learn every form of `-p`, what `-P` and `EXPOSE` really do, how to tell the ports you asked for from the ones you got, and how the Docker host reaches a container that publishes nothing.
minutes: 15
objectives:
  - Write every form of `-p`, including loopback-only, ephemeral, ranges and UDP
  - Publish all of an image's exposed ports with `-P`, and add ports with `--expose`
  - Read requested bindings from `HostConfig.PortBindings` and actual ones from `docker port`
  - Reach an unpublished container from the Docker host by its IP address
sources:
  - title: Port publishing and mapping
    url: https://docs.docker.com/engine/network/port-publishing/
  - title: "docker container run: --publish"
    url: https://docs.docker.com/reference/cli/docker/container/run/#publish
  - title: "docker container run: --publish-all"
    url: https://docs.docker.com/reference/cli/docker/container/run/#publish-all
  - title: "Running containers: exposed ports"
    url: https://docs.docker.com/engine/containers/run/#exposed-ports
resources:
  - title: "Packet filtering and firewalls"
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
    kind: docs
    note: "The iptables and nftables rules Docker writes for published ports, and how to restrict them."
  - title: "Bridge network driver"
    url: https://docs.docker.com/engine/network/drivers/bridge/
    kind: docs
    note: "The default network every container in this lesson joins, and where its IP addresses come from."
  - title: "How Container Networking Works: Building a Bridge Network From Scratch"
    url: https://labs.iximiuz.com/tutorials/container-networking-from-scratch
    kind: lab
    note: "Build the veth pairs, bridge and NAT rules by hand to see what -p sets up for you."
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
    kind: reference
    note: "ss -ltnp lists the listening TCP sockets on a host, including the ones Docker publishes."
---

## The forms of -p

`-p` (`--publish`) always reads **host side first, container side last**. Everything except the container port is optional:

| You write | Host side | Container side |
| --- | --- | --- |
| `-p 8080:80` | port 8080 on every interface | 80/tcp |
| `-p 127.0.0.1:8080:80` | port 8080 on loopback only | 80/tcp |
| `-p 80` | a free port Docker picks, every interface | 80/tcp |
| `-p 127.0.0.1::80` | a free port Docker picks, loopback only | 80/tcp |
| `-p 8080-8081:80-81` | ports 8080 and 8081 | 80 and 81 |
| `-p 5353:53/udp` | port 5353, UDP | 53/udp |

Repeat `-p` for more ports. TCP is the default, so `/tcp` is only needed for clarity. The ports Docker picks come from the host's ephemeral range, usually 32768 to 60999.

```console
$ docker run -d --name multi -p 8083-8084:80-81 -p 127.0.0.1::80 nginx:alpine
$ docker port multi
80/tcp -> 0.0.0.0:8083
80/tcp -> 127.0.0.1:32768
80/tcp -> [::]:8083
81/tcp -> 0.0.0.0:8084
81/tcp -> [::]:8084
$ docker ps --filter name=multi --format '{{.Ports}}'
0.0.0.0:8083->80/tcp, 127.0.0.1:32768->80/tcp, [::]:8083->80/tcp, 0.0.0.0:8084->81/tcp, [::]:8084->81/tcp
```

Without an address, a port is published on every IPv4 address, `0.0.0.0`, and on every IPv6 address, `[::]`, so each shows twice. A container port can be published more than once, as port 80 is here. Publishing a port does not make anything listen on it: nginx only listens on 80, so a request to 8084 fails, from this host with `Connection reset by peer`.

```quiz
id: p-forms
question: Which option publishes container port 5432 on a port Docker chooses, reachable only from the host itself?
options:
  - "`-p 5432`"
  - text: "`-p 127.0.0.1::5432`"
    correct: true
  - text: "`-p 127.0.0.1:5432`"
    why: "This reads as HOST_PORT:CONTAINER_PORT. Docker rejects it with invalid hostPort: 127.0.0.1."
  - "`-P 127.0.0.1:5432`"
explain: An empty host port between the two colons means "pick one for me" on the given address.
```

## -P, EXPOSE and --expose

Images can declare the ports their software listens on, with `EXPOSE` in the Dockerfile. That declaration is **documentation**: it publishes nothing and opens nothing. It matters in exactly one place, `-P` (`--publish-all`), which publishes every exposed port on a random host port.

```console
$ docker image inspect -f '{{json .Config.ExposedPorts}}' httpd:alpine
{"80/tcp":{}}
$ docker run -d --name pub-demo -P --expose 3000 httpd:alpine
$ docker port pub-demo
80/tcp -> 0.0.0.0:32769
80/tcp -> [::]:32769
3000/tcp -> 0.0.0.0:32770
3000/tcp -> [::]:32770
```

`--expose` adds to the image's list when you run a container. In `docker ps`, a port that is only exposed shows without an arrow, as `80/tcp`. A published one shows as `0.0.0.0:32769->80/tcp`.

```quiz
id: expose-meaning
question: An image has `EXPOSE 8080`. You run it with `docker run -d myapp` and no other options. Can you reach port 8080 from outside the host?
options:
  - Yes, EXPOSE publishes the port
  - Yes, but only on 127.0.0.1
  - text: No, nothing is published without `-p` or `-P`
    correct: true
  - Only after `docker port myapp 8080`
explain: EXPOSE is metadata that `-P` uses. It never publishes a port on its own.
```

## What you asked for, and what you got

Two parts of `docker inspect` describe ports, and they answer different questions:

- `.HostConfig.PortBindings` is **what you asked for**. An ephemeral port shows as an empty `HostPort`.
- `.NetworkSettings.Ports` is **what you got**, with the actual port number. `docker port` prints the same thing in a friendlier way.

```console
$ docker run -d --name eph -p 127.0.0.1::80 nginx:alpine
$ docker inspect -f '{{json .HostConfig.PortBindings}}' eph
{"80/tcp":[{"HostIp":"127.0.0.1","HostPort":""}]}
$ docker inspect -f '{{json .NetworkSettings.Ports}}' eph
{"80/tcp":[{"HostIp":"127.0.0.1","HostPort":"32768"}]}
```

Ephemeral ports can change when the container restarts. Scripts should look the port up each time rather than remember it.

```command
id: port-lookup
question: Print the host address and port that container port 80/tcp of `eph` is published on, and nothing else.
accept:
  - docker port eph 80
  - docker port eph 80/tcp
  - docker container port eph 80
  - docker container port eph 80/tcp
pattern: '^docker (container )?port eph 80(/tcp)?$'
```

## Reaching a container without publishing

Publishing is for clients **outside** the Docker host. The host itself can already reach every container on the default bridge network through the container's own IP address:

```sh
docker run -d --name hidden-demo httpd:alpine
ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' hidden-demo)
echo "$ip"
curl -s "http://$ip/"
```

```console
$ curl -s "http://$ip/" | grep '<p>'
<p>It works!</p>
```

In your sandbox the shell runs on the Docker host, so this works. On Docker Desktop for Mac or Windows, the Docker host is a hidden virtual machine, so container IPs are not reachable from your laptop. Publishing is the portable way.

```tip Publish only what outside clients need
A web front end needs a published port. The database behind it does not: other containers can reach it over a Docker network without any `-p`, as [[networking]] shows. Every published port is one more thing reachable from the network.
```

```warning Published ports and host firewalls
Docker inserts its own firewall rules for published ports. On Linux, a port published on `0.0.0.0` can be reachable from other machines even when a host firewall such as UFW says the port is closed. Bind to `127.0.0.1` when only local access is intended.
```

```quiz
id: host-reach
question: A container on the default bridge runs a web server on port 80 and publishes nothing. From where can you fetch its page?
options:
  - From nowhere, it is fully isolated
  - text: From the Docker host, using the container's IP address
    correct: true
  - From any machine on the network, using the host's IP
  - Only from inside the container
explain: The default bridge is a network on the Docker host. The host has a route to it; outside machines do not.
```

```mistakes
- **Treating `EXPOSE` as publishing.** It is a note in the image. Use `-p` or `-P`.
- **Hard-coding an ephemeral port.** Look it up with `docker port` after each start.
- **Reading `PortBindings` for the actual port.** It shows what was requested, which is empty for ephemeral ports.
- **Publishing every port "just in case".** Publish what outside clients need, and bind to `127.0.0.1` when only the host needs it.
```

## Practice

```task
id: pub-all
title: Publish everything the image exposes
goal: Run `httpd:alpine` in the background as `pub-all`, publishing **all** of its exposed ports with a single flag. Find the host port Docker chose and fetch the page from it.
hints:
  - It is a capital letter.
  - "`docker port pub-all` shows the mapping."
checks:
  - name: pub-all publishes all exposed ports
    run: docker inspect -f '{{.HostConfig.PublishAllPorts}} {{.State.Running}}' pub-all
    expect: true true
  - name: Apache answers on the chosen port
    run: |
      port=$(docker port pub-all 80/tcp | head -1 | awk -F: '{print $NF}')
      wget -qO- "localhost:$port"
    match: '[\s\S]*It works![\s\S]*'
solution: |
  docker run -d --name pub-all -P httpd:alpine
  docker port pub-all
```

```task
id: local-only
title: Loopback only, on a fixed port
goal: Run `nginx:alpine` in the background as `local-only`, reachable on host port **8082** of the loopback interface only.
checks:
  - name: The binding asks for 127.0.0.1:8082
    run: docker inspect -f '{{(index (index .HostConfig.PortBindings "80/tcp") 0).HostIp}}:{{(index (index .HostConfig.PortBindings "80/tcp") 0).HostPort}}' local-only
    expect: 127.0.0.1:8082
  - name: nginx answers on 127.0.0.1:8082
    run: wget -qO- 127.0.0.1:8082 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
solution: docker run -d --name local-only -p 127.0.0.1:8082:80 nginx:alpine
```

```task
id: no-publish
title: Reach it without publishing
goal: |
  Run `httpd:alpine` in the background as `hidden`, **without publishing any port**. Find its IP address with `docker inspect`, fetch its home page from your shell, and save the page to `/root/lab/m02/hidden.html`.
hints:
  - "`docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' hidden` prints the IP."
  - "`curl -s http://IP/ > /root/lab/m02/hidden.html`, after `mkdir -p /root/lab/m02`."
checks:
  - name: hidden is running and publishes nothing
    run: echo "$(docker inspect -f '{{.State.Running}}' hidden) $(docker port hidden | wc -l)"
    expect: true 0
  - name: The saved page is Apache's
    run: grep -c '<p>It works!</p>' /root/lab/m02/hidden.html
    expect: "1"
solution: |
  docker run -d --name hidden httpd:alpine
  ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' hidden)
  mkdir -p /root/lab/m02
  curl -s "http://$ip/" > /root/lab/m02/hidden.html
```
