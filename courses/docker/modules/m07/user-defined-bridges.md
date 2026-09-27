---
id: user-defined-bridges
title: User-defined bridge networks
summary: One `docker network create` fixes both problems of the default bridge. Containers on your own network find each other by name through Docker's DNS server, and containers outside it cannot reach in. Learn to create and inspect networks, give containers aliases, and connect a multi-container application properly.
minutes: 15
objectives:
  - Create, list, inspect and remove user-defined bridge networks
  - Start containers on a network, and reach them by container name and by `--network-alias`
  - Explain how user-defined networks isolate applications from each other
  - Write idempotent scripts that create networks only when missing
sources:
  - title: Bridge network driver
    url: https://docs.docker.com/engine/network/drivers/bridge/
  - title: docker network create
    url: https://docs.docker.com/reference/cli/docker/network/create/
  - title: "Running containers: container networking"
    url: https://docs.docker.com/engine/containers/run/#container-networking
resources:
  - title: "docker network inspect"
    url: https://docs.docker.com/reference/cli/docker/network/inspect/
    kind: reference
    note: "Subnets, gateways and the containers attached to a network, with Go templates."
  - title: "docker network prune"
    url: https://docs.docker.com/reference/cli/docker/network/prune/
    kind: reference
    note: "Remove every network no container uses."
  - title: "Networking overview: DNS services"
    url: https://docs.docker.com/engine/network/#dns-services
    kind: docs
    note: "How the embedded DNS server answers names and forwards everything else."
  - title: "Networking in Compose"
    url: https://docs.docker.com/compose/how-tos/networking/
    kind: docs
    note: "Compose creates a user-defined network for every project automatically. Module 8 relies on it."
---

## Your own network

```sh
docker network create appnet
docker run -d --name api --network appnet --network-alias backend httpd:alpine
docker run --rm --network appnet busybox wget -qO- http://api
docker run --rm --network appnet busybox wget -qO- http://backend
```

Both requests print `<html><body><h1>It works!</h1></body></html>`. On a **user-defined** network, a container can reach another by:

- its **container name** (`api`)
- any **alias** given with `--network-alias` (`backend`), which several containers can share

Behind this is Docker's **embedded DNS server**. Every container on a user-defined network has `nameserver 127.0.0.11` in its `/etc/resolv.conf`. Docker answers container names and aliases itself and forwards every other name to the host's DNS servers.

```diagram embedded-dns
```

`bridge` is the default driver, so `docker network create appnet` is short for `docker network create --driver bridge appnet`. Docker picks a free subnet unless you pass `--subnet`.

## Isolation between networks

Containers on the same user-defined network can reach **all** of each other's ports. Containers on other networks, including the default bridge, can neither resolve the names nor reach the addresses:

```console
$ docker run --rm busybox wget -qO- -T 2 http://api
wget: bad address 'api'
$ docker run --rm busybox wget -qO- -T 3 http://172.19.0.2/
wget: download timed out
```

That makes a network per application a simple security boundary: the shop's database is reachable by the shop, not by the blog next to it. To offer a port to clients outside the network, publish it with `-p`.

```quiz
id: alias
question: Two containers were started with `--network appnet --network-alias search`. What does `wget http://search` from a third container on appnet reach?
options:
  - An error; aliases must be unique
  - text: One of the two; the name resolves to both addresses
    correct: true
  - Both at once
  - The host
explain: A shared alias is a simple way to have several containers answer one name.
```

## Managing networks

```sh
docker network ls
docker network inspect appnet -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
docker network inspect appnet -f '{{range .Containers}}{{.Name}} {{end}}'
docker network rm appnet       # fails while containers are attached
docker network prune -f        # removes every network with no containers
```

Creating a network that already exists is an error (`network with name appnet already exists`), which breaks scripts that run twice. Make them idempotent:

```sh
docker network inspect appnet >/dev/null 2>&1 || docker network create appnet
```

```quiz
id: net-rm
question: "`docker network rm appnet` fails with `network appnet has active endpoints`. What does it mean?"
options:
  - The network is the default bridge
  - text: Containers are still attached; remove or disconnect them first
    correct: true
  - The network is internal
  - It needs `-f`
explain: Only running containers count. A stopped container whose network was removed can no longer start, so clean those up too.
```

```command
id: net-run-cmd
question: Run `redis:alpine` in the background as `cache` on the network `shopnet`, also reachable by the alias `sessions`.
accept:
  - docker run -d --name cache --network shopnet --network-alias sessions redis:alpine
  - docker run -d --network shopnet --network-alias sessions --name cache redis:alpine
  - docker run -d --name cache --net shopnet --network-alias sessions redis:alpine
  - docker run -d --name cache --network shopnet --net-alias sessions redis:alpine
pattern: '^docker (container )?run -d (--name[ =]cache (--network|--net)[ =]shopnet (--network-alias|--net-alias)[ =]sessions|(--network|--net)[ =]shopnet (--network-alias|--net-alias)[ =]sessions --name[ =]cache) redis:alpine$'
```

```mistakes
- **Staying on the default bridge** and hard-coding IPs, when one `docker network create` gives you names.
- **Expecting a container on another network to resolve the name.** Names only resolve within a network.
- **Scripts that `docker network create` unconditionally**, then fail on the second run.
- **Publishing every port** so containers can talk. On a shared network they already can.
```

## Practice

```task
id: appnet
title: Names and aliases
goal: |
  Create a network `appnet`. Run `httpd:alpine` on it in the background as `api`, also reachable by the alias `backend`.
checks:
  - name: backend answers on appnet
    run: docker run --rm --network appnet busybox wget -qO- -T 3 http://backend
    expect: <html><body><h1>It works!</h1></body></html>
  - name: api is invisible from the default bridge
    run: docker run --rm busybox wget -qO- -T 2 http://api 2>&1 | grep -o 'bad address' | head -1
    expect: bad address
  - name: api is on appnet only
    run: docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' api
    expect: appnet
solution: |
  docker network create appnet
  docker run -d --name api --network appnet --network-alias backend httpd:alpine
```

```exercise
id: shop-up
title: An idempotent start script
prompt: |
  Write `up.sh`, which starts a small shop on its own network and can be run **any number of times** without errors:

  - a network `shopnet`, created only if it does not exist
  - `catalog`: `httpd:alpine` on shopnet, reachable as `products`, **not** published
  - `storefront`: `nginx:alpine` on shopnet, published on host port **8093**

  Each run replaces the two containers. The checker runs the script twice and then looks around.
file: /root/lab/m07/up.sh
lang: shell
starter: |
  #!/bin/sh
  set -e
  # start the shop on its own network
lint:
  - name: Creates the network only when missing
    match: 'docker network (inspect|ls)'
before: |
  docker rm -f catalog storefront >/dev/null 2>&1
  docker network rm shopnet >/dev/null 2>&1
  true
checks:
  - name: The script runs twice without errors
    run: sh /root/lab/m07/up.sh >/dev/null 2>&1 && sh /root/lab/m07/up.sh >/dev/null 2>&1 && echo twice-ok
    expect: twice-ok
  - name: storefront reaches catalog as products
    run: docker exec storefront wget -qO- -T 3 http://products
    expect: <html><body><h1>It works!</h1></body></html>
  - name: storefront is published on 8093, catalog is not published
    run: docker port storefront 80/tcp | grep -c ':8093$'; docker port catalog | wc -l
    expect: |-
      1
      0
  - name: Both are on shopnet
    run: docker network inspect shopnet -f '{{range .Containers}}{{.Name}} {{end}}' | tr ' ' '\n' | grep . | sort | tr '\n' ' '
    expect: catalog storefront
solution: |
  #!/bin/sh
  set -e
  # start the shop on its own network
  docker network inspect shopnet >/dev/null 2>&1 || docker network create shopnet
  docker rm -f catalog storefront >/dev/null 2>&1 || true
  docker run -d --name catalog --network shopnet --network-alias products httpd:alpine
  docker run -d --name storefront --network shopnet -p 8093:80 nginx:alpine
```
