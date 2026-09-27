---
id: publishing-ports
title: Publishing a port
summary: A web server in a container is unreachable until you publish its port. Learn how `-p` works, which network interfaces it opens, and how to keep a port private to your machine.
minutes: 14
objectives:
  - Publish a container port on the host with `-p HOST:CONTAINER`
  - Choose which host interface a port listens on
  - Let Docker pick a host port, and read the mapping back
sources:
  - title: Publishing and exposing ports
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/publishing-ports/
  - title: Port publishing and mapping
    url: https://docs.docker.com/engine/network/port-publishing/
  - title: docker container port
    url: https://docs.docker.com/reference/cli/docker/container/port/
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
    note: "The big picture of Docker networking, which Module 7 covers hands-on."
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
    kind: reference
    note: "List listening sockets on a host, for example to find out what already holds port 8080."
---

## Why publish

A container has its own network stack. A web server listening on port 80 inside it is not reachable from outside the container, and by default Docker publishes **no** ports. (The Docker host itself can reach containers on their internal IP address; Module 7 covers that.)

## -p HOST:CONTAINER

Publishing sets up a forwarding rule: traffic arriving on a port of the host goes to a port in the container. `-p 8080:80` means **host 8080 to container 80**. The two numbers do not need to match, and the host side always comes first.

```diagram port-publishing
```

```sh
docker run -d --name web -p 8080:80 nginx:alpine
curl -s localhost:8080 | head -4
```

```console
$ docker ps --format 'table {{.Names}}\t{{.Ports}}'
NAMES     PORTS
web       0.0.0.0:8080->80/tcp, [::]:8080->80/tcp
$ docker port web
80/tcp -> 0.0.0.0:8080
80/tcp -> [::]:8080
$ curl -s localhost:8080 | head -4
<!DOCTYPE html>
<html>
<head>
<title>Welcome to nginx!</title>
```

The `[::]` lines appear only when the host has IPv6. Ports are fixed when the container is created. To change them, remove the container and create a new one.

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

## Which interfaces

Without an IP address, Docker publishes on **all** of the host's interfaces: `0.0.0.0`, plus `::` when IPv6 is on. Anything that can reach the host can reach the service, and Docker's firewall rules can bypass host firewalls such as UFW.

To keep a port on your own machine, put the address first: `-p 127.0.0.1:8080:80`. The full form is `HOST_IP:HOST_PORT:CONTAINER_PORT`.

```console
$ docker run -d --name local-httpd -p 127.0.0.1:9090:80 httpd:alpine
$ docker port local-httpd 80/tcp
127.0.0.1:9090
$ curl -s 127.0.0.1:9090
<html><body><h1>It works!</h1></body></html>
```

```warning Databases and public IPs
`-p 5432:5432` on a server with a public IP address makes your database reachable from anywhere. Bind it to `127.0.0.1`, or better, do not publish it at all and let only other containers reach it (Module 7).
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

- `-p 80`, with no host port, publishes container port 80 on a free host port that Docker picks.
- `-P` (`--publish-all`) publishes every port the image declares with `EXPOSE`, each to a random host port.
- `EXPOSE` in an image only documents a port. It never publishes anything by itself.
- `-p 8080:80/udp` publishes UDP instead of TCP, which is the default.

```console
$ docker run -d --name random-port -p 80 nginx:alpine
$ docker port random-port 80/tcp
0.0.0.0:32768
```

In `docker ps`, `0.0.0.0:8080->80/tcp` means published. A bare `80/tcp` means only exposed.

## When the port is taken

Only one container can hold a given host port on a given address. A second one fails with `port is already allocated`, exit code 125, and is left behind in the `Created` state, still holding its name:

```console
$ docker run -d --name web2 -p 8080:80 nginx:alpine
docker: Error response from daemon: failed to set up container networking: ... Bind for 0.0.0.0:8080 failed: port is already allocated
$ docker ps -a --filter name=web2 --format '{{.Names}}: {{.Status}}'
web2: Created
```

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

```mistakes
- **Reversing the numbers.** `-p 80:8080` sends host port 80 to container port 8080, where nginx is not listening.
- **Trying to add a port to a running container.** Ports are set at creation. Remove the container and run it again.
- **Expecting `EXPOSE` to make a service reachable.** Only `-p` or `-P` publishes.
- **Browsing to the container port**, `localhost:80`, instead of the host port, `localhost:8080`.
- **Retrying after a port clash and hitting a name conflict.** Remove the `Created` container the failed run left behind.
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
    expect: <html><body><h1>It works!</h1></body></html>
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
