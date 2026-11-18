---
id: a-bridge-network-of-your-own
title: "A bridge network of your own"
summary: "Nodes that cannot find each other are not a cluster. This lesson creates a user-defined bridge network, puts containers on it, and reaches one from another by name rather than by a brittle IP address. The key fact is that a user-defined bridge runs an embedded DNS server, so a name like `db` resolves to whichever address that container currently holds -- while the legacy default bridge gives you addresses and no names at all. You build the network, prove name resolution works, prove it fails on the default bridge, and see where the name-to-address mapping actually lives."
minutes: 28
objectives:
  - Create a user-defined bridge network and attach containers to it with stable names
  - Reach one container from another by name and show the name resolves to the container's current IP
  - Explain why a user-defined bridge resolves names while the default bridge does not
  - Show that the mapping is served by Docker's embedded DNS, and survives a container restart that changes the IP
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Trade-offs in Data Systems Architecture (Ch. 1)"
    url: https://dataintensive.net/
resources:
  - title: "Docker networking -- bridge driver"
    url: https://docs.docker.com/engine/network/drivers/bridge/
    kind: docs
  - title: "Docker networking overview"
    url: https://docs.docker.com/engine/network/
    kind: docs
---

Two nodes on the same machine still have to find each other, and "find" means turn a name you wrote
in a config file into an address packets can be sent to. On a real cluster this is DNS and service
discovery; a node asks "where is `db`?" and gets back an address. You want the same thing in the
sandbox, and you want it without hardcoding IP addresses, because an address is an accident -- it is
assigned when the container starts and it changes when the container restarts. A cluster wired
together by IP address is a cluster that breaks the first time a node bounces.

Docker gives you exactly the right tool, and it hinges on one distinction that trips up almost
everyone the first time: the **default bridge** and a **user-defined bridge** are not the same
network, and only one of them resolves names.

## Make the network first

Create a network of your own before you create any containers on it:

```console runnable
$ docker network create appnet
1dc28e02cc9ce8b16c8e8197ebf16ab92eb0a41c18cd6db30b3f2febb08f3ec3
$ docker network inspect appnet --format '{{.Driver}} {{.Scope}}'
bridge local
```

The driver is `bridge` and the scope is `local` -- a software switch living on this one box, which
is all a bridge network is. Containers attached to it get a virtual interface plugged into that
switch and an address on its subnet, and they can reach each other and nothing reaches in from
outside unless you publish a port. Now put two containers on it. One serves a tiny web page, the
other is a client with nothing to do but make requests:

```console runnable
$ docker run -d --name web --network appnet -w /www alpine:3.21 \
    sh -c 'echo "web is up" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
5bd1f816f1dd98ba248ab33b236fb9780f64b4871e6b3195053316ee33aebf64
$ docker run -d --name caller --network appnet alpine:3.21 tail -f /dev/null
ecbee72648bea83b34447ca838ab10d9461375049a0fd72b301872f4c9f5aa59
```

Do not guess when the web server is ready -- wait for it, with a bounded poll that fails loudly
rather than hanging if something is wrong:

```console runnable
$ wait-for "docker exec caller wget -q -T 2 -O- http://web/" --timeout 30
```

## Reach it by name

Both containers are on `appnet`, so `caller` can reach `web` using the literal name `web`:

```console runnable
$ docker exec caller ping -c 1 web
PING web (172.18.0.2): 56 data bytes
64 bytes from 172.18.0.2: seq=0 ttl=64 time=0.109 ms

--- web ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.109/0.109/0.109 ms
$ docker exec caller wget -q -O- http://web/
web is up
```

The page comes back, and nowhere did you type an address. That name resolved to an address, and you
can see the address it resolved to:

```console runnable
$ docker inspect -f '{{.NetworkSettings.Networks.appnet.IPAddress}}' web
172.18.0.2
$ docker exec caller getent hosts web
172.18.0.2        web  web
```

The two lines agree: `getent hosts web`, run inside `caller`, returns the same address that
`docker inspect` reports for `web`. The name is not magic text; it is a DNS record that points at the
container's current IP.

```mermaid
sequenceDiagram
  participant C as caller
  participant DNS as embedded DNS 127.0.0.11
  participant W as web
  C->>DNS: who is "web"?
  DNS-->>C: web is 172.x.x.x
  C->>W: GET http://172.x.x.x/
  W-->>C: "web is up"
```

## Where the name lives

The resolution is done by an **embedded DNS server** that Docker runs for every user-defined network,
reachable inside each container at the fixed address `127.0.0.11`. Look at the resolver configuration
the container was handed:

```console runnable
$ docker exec caller cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 127.0.0.11
options ndots:0

# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [host(127.0.0.11)]
# Overrides: []
# Option ndots from: host
```

The `nameserver` line points at `127.0.0.11`. When `caller` looks up `web`, the request goes to that
embedded server, which knows every container name on `appnet` and answers with the right address;
anything it does not recognise as a container name it forwards to the real DNS upstream. The important
consequence is that the name tracks the container, not a fixed address. Restart `web` and its IP can
change, but the name still finds it:

```console runnable
$ docker restart web
web
$ wait-for "docker exec caller wget -q -T 2 -O- http://web/" --timeout 30
$ docker exec caller wget -q -O- http://web/
web is up
```

That is the whole reason to wire a cluster by name. The address was free to change under you and the
client never had to care.

## Why the default bridge cannot do this

Every Docker install has a pre-existing network called `bridge`, the **default bridge**, and this is
the trap. Containers started with no `--network` land on it, they get addresses, they can even reach
each other by IP -- but the default bridge has no embedded DNS for container names. Put a container
on it and try the name:

```console runnable
$ docker run -d --name stray alpine:3.21 tail -f /dev/null
e8003d72829bda1c71e45edc26b1d3311b4569968f366e5fa9e51429d904a953
$ docker exec stray ping -c 1 web
ping: bad address 'web'
```

That lookup fails: `stray` is on the default bridge, `web` is on `appnet`, and even two containers
both on the default bridge cannot resolve each other by name. Name resolution between containers is a
feature of user-defined networks only. This is the single most common reason a beginner's containers
"cannot see each other" -- they were never put on a network of their own, so there is nothing serving
their names. The fix is never to add `/etc/hosts` entries by hand; it is to create a user-defined
bridge and attach the containers to it, which is the first thing every cluster in this course does.

## Cleaning up

```console runnable
$ docker rm -f web caller stray
web
caller
stray
$ docker network rm appnet
appnet
```

A user-defined bridge, stable names, and resolution handled by an embedded DNS that follows the
container through restarts: that is the addressing model the rest of the course assumes. The next
lesson stops creating containers one `docker run` at a time and describes the whole cluster -- names,
network and roles -- in a single Compose file.

```task
id: bridge-reach-by-name
title: "Wire two nodes and reach one by name"
goal: |
  Work in `/home/learner/lab/containers/bridge`. The setup leaves you a clean slate with no
  `gridnet` network and no `api` or `client` containers.

  Build a two-node cluster on a network of your own and prove name resolution works:

  1. Create a user-defined bridge network named `gridnet`.
  2. On it, run a container named `api` that serves the text `api ready` on port 80 (a tiny busybox
     httpd is enough), and a container named `client` that stays alive doing nothing.
  3. From `client`, fetch `http://api/` by name and confirm you get `api ready` back.

  Do not hardcode an IP address anywhere -- reach `api` by its name. Wait for the service to be ready
  rather than sleeping.
folder: /home/learner/lab/containers/bridge
setup: |
  mkdir -p /home/learner/lab/containers/bridge
  docker rm -f api client >/dev/null 2>&1
  docker network rm gridnet >/dev/null 2>&1
hints:
  - "Create the network first with docker network create gridnet, then pass --network gridnet to both docker run commands."
  - "A one-liner server: sh -c 'echo \"api ready\" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' with -w /www as the working directory."
  - "wait-for \"docker exec client wget -q -T 2 -O- http://api/\" --timeout 30 blocks until the name resolves and the page is served."
checks:
  - name: "gridnet is a user-defined bridge"
    run: docker network inspect gridnet --format '{{.Driver}}'
    expect: bridge
  - name: "client reaches api by name over HTTP"
    run: docker exec client wget -q -T 3 -O- http://api/
    expect: api ready
    within: 20
  - name: "the name api resolves to api's actual container IP (not a hardcoded host entry)"
    run: test "$(docker exec client getent hosts api | awk '{print $1}')" = "$(docker inspect -f '{{.NetworkSettings.Networks.gridnet.IPAddress}}' api)" && echo MATCH
    expect: MATCH
    within: 20
solution: |
  cd /home/learner/lab/containers/bridge
  docker network create gridnet
  docker run -d --name api --network gridnet -w /www alpine:3.21 \
    sh -c 'echo "api ready" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
  docker run -d --name client --network gridnet alpine:3.21 tail -f /dev/null
  wait-for "docker exec client wget -q -T 2 -O- http://api/" --timeout 30
```

```quiz
id: bnoo-why-user-defined
question: "You start two containers with plain `docker run` (no --network) and one cannot reach the other by name. What is the cause and the fix?"
options:
  - text: "They are on the default bridge, which has no embedded DNS for container names; create a user-defined bridge network and attach both containers to it"
    correct: true
  - text: "Docker's DNS is misconfigured globally; restart the Docker daemon to repair it"
    correct: false
  - text: "You must add each container's IP to the other's /etc/hosts by hand after every start"
    correct: false
  - text: "Container names only resolve if the containers were started in the same command"
    correct: false
explain: "Containers started without --network land on the pre-existing default bridge, which assigns addresses but runs no name resolution for container names -- two containers on it can reach each other only by IP. Name-based discovery is a feature of user-defined bridge networks, which run an embedded DNS server. The fix is to create a network of your own and put both containers on it; editing /etc/hosts by hand is fragile because addresses change on restart, which is exactly what the DNS avoids."
```

```quiz
id: bnoo-dns-location
question: "Inside a container on a user-defined bridge, what actually turns the name `db` into an address, and where does the container send that query?"
options:
  - text: "Docker's embedded DNS server, reached at the fixed address 127.0.0.11 listed in the container's /etc/resolv.conf"
    correct: true
  - text: "The host's /etc/hosts file, which Docker keeps in sync with every container's name"
    correct: false
  - text: "A broadcast on the subnet that every container answers for its own name"
    correct: false
  - text: "The public DNS resolver on the internet, which Docker registers container names with"
    correct: false
explain: "Each container on a user-defined network gets a resolv.conf pointing its nameserver at 127.0.0.11, an embedded DNS server Docker runs. That server knows the names of all containers on the network and answers with the right address, forwarding anything that is not a container name to the real upstream resolver. Because it answers from live container state, the name maps to whatever address the target holds right now."
```

```quiz
id: bnoo-restart-ip
question: "You wire `app` to talk to `cache` by name. `cache` restarts and comes back with a different IP address. What happens to `app`?"
options:
  - text: "Nothing breaks: the name `cache` resolves through the embedded DNS to the new IP on the next lookup, so app keeps working without any change"
    correct: true
  - text: "app keeps hitting the old IP until you manually update its configuration"
    correct: false
  - text: "The name becomes permanently unresolvable because DNS cached the old address"
    correct: false
  - text: "Docker refuses to restart cache because app depends on its address"
    correct: false
explain: "This is the entire point of reaching nodes by name instead of by address. The embedded DNS resolves the name from current container state, so when cache comes back on a new IP the next lookup of `cache` returns the new address and app is none the wiser. A cluster wired by hardcoded IP would break here, because the address it was told is an accident of the previous start. Name-based discovery is what lets nodes restart freely."
```
