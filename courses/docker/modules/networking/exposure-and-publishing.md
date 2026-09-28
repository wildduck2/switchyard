---
id: exposure-and-publishing
title: Exposure and publishing decisions
summary: Every published port is a door into your host, and Docker opens it on all addresses unless told otherwise, straight past many host firewalls. Learn to decide, per container, whether to publish at all, and if so on which address, so that databases stay private, admin tools stay local, and only the front door faces the world.
minutes: 14
objectives:
  - Decide when a port needs publishing, and when a shared network is enough
  - Publish on all addresses, on localhost only, or on one specific address
  - Explain why published ports bypass firewalls such as ufw, and what to do about it
  - Audit what a host exposes with `docker port` and `docker ps`
sources:
  - title: Port publishing and mapping
    url: https://docs.docker.com/engine/network/port-publishing/
  - title: Packet filtering and firewalls
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/
resources:
  - title: "Packet filtering: Docker and ufw"
    url: https://docs.docker.com/engine/network/packet-filtering-firewalls/#docker-and-ufw
    kind: docs
    note: "Why ufw rules do not apply to published ports, in Docker's own words."
  - title: "Docker with iptables"
    url: https://docs.docker.com/engine/network/firewall-iptables/
    kind: docs
    note: "The DOCKER-USER chain, where your own rules for container traffic belong."
  - title: "Docker with nftables"
    url: https://docs.docker.com/engine/network/firewall-nftables/
    kind: docs
    note: "The newer firewall backend, and how to add rules alongside Docker's."
  - title: "docker container port"
    url: https://docs.docker.com/reference/cli/docker/container/port/
    kind: reference
    note: "List a container's port mappings, all or for one port."
  - title: "Use IPv6 networking"
    url: https://docs.docker.com/engine/daemon/ipv6/
    kind: docs
    note: "Published ports and IPv6: what [::] in docker port output means."
---

## Publish only what outside clients need

Publishing (`-p`) exists for one purpose: letting clients **outside** the container's networks reach it. Containers on the same user-defined network already reach every port of each other, and the Docker host reaches container IPs directly. So:

| Service | Who needs it | Publish |
| --- | --- | --- |
| public website | the world | `-p 80:80` (all addresses) |
| admin panel, dev database | you, on this machine | `-p 127.0.0.1:8080:80` |
| database, cache, queue | only the app | **nothing**; share a network |

```sh
docker run -d --name private-api --network appnet httpd:alpine
docker run -d --name public-web --network appnet -p 127.0.0.1:8087:80 nginx:alpine
docker exec public-web wget -qO- http://private-api     # works, nothing published
```

`EXPOSE` in a Dockerfile publishes nothing. It documents the port, and `-P` publishes every exposed port on random host ports, which is handy for tests and rarely what you want in production.

## Which address?

`-p HOSTPORT:CONTAINERPORT` listens on **every** address of the host (`0.0.0.0`, and `[::]` with IPv6), so any machine that can reach the host can reach the container. Add an address in front to narrow it:

```console
$ docker run -d --name pub-all -p 8095:80 nginx:alpine
$ docker port pub-all
80/tcp -> 0.0.0.0:8095
80/tcp -> [::]:8095
$ docker port public-web 80/tcp
127.0.0.1:8087
$ docker port private-api | wc -l
0
```

- `127.0.0.1:8087:80`: only this machine. Since Docker Engine 28, other hosts on the same local network can no longer sneak in through such a port.
- `192.168.1.10:8087:80`: only on that one interface, for example an internal network card.
- A default address makes forgetting it fail safe: `"ip": "127.0.0.1"` in `daemon.json` for the default bridge, and `-o com.docker.network.bridge.host_binding_ipv4=127.0.0.1` when you create a user-defined network.

```quiz
id: localhost-bind
question: An admin panel is published with `-p 127.0.0.1:9000:80`. Who can open it?
options:
  - Anyone who can reach the host
  - text: Only clients on the Docker host itself
    correct: true
  - Only other containers
  - Nobody; 127.0.0.1 is the container's own loopback
explain: The address is the host's. Reach it remotely through an SSH tunnel if needed.
```

## Firewalls do not see published ports

Docker publishes ports by writing its own packet filtering rules. With the default iptables backend, traffic to a published port is redirected **before** it reaches the rules that tools such as `ufw` or `firewalld` manage on many distributions. The result surprises people every day: `ufw deny 6379` does nothing for a database published with `-p 6379:6379`, and the database is on the internet.

The nftables backend, which [[advanced-networking]] covers, works the other way round: Docker's rules sit in a table of their own, and an iptables `FORWARD` chain whose policy is `DROP`, as `ufw` sets it, still drops container traffic that Docker accepted.

What to do:

- Do not publish what does not need it. Most exposures are databases that only the app used.
- Bind to `127.0.0.1` or a specific internal address.
- If you need host-level filtering, add rules where Docker expects them: the `DOCKER-USER` chain with the iptables backend, or your own table with nftables.

```quiz
id: ufw
question: "`ufw` blocks every incoming port except 22, yet a Redis container started with `-p 6379:6379` is reachable from the internet. Why?"
options:
  - ufw is not running
  - text: Docker's own firewall rules redirect published ports before ufw's rules are checked
    correct: true
  - Redis opens the port itself
  - The container runs in host mode
explain: Do not publish internal services, or bind them to 127.0.0.1.
```

## Auditing a host

```sh
docker ps --format '{{.Names}}\t{{.Ports}}'
docker port CONTAINER
```

Anything showing `0.0.0.0:` or `[::]:` is open to every network the host is on. For each one, ask: does something outside this machine need it?

```command
id: publish-local-cmd
question: Run `httpd:alpine` in the background as `admin`, reachable only from the Docker host itself on port 9000.
accept:
  - docker run -d --name admin -p 127.0.0.1:9000:80 httpd:alpine
  - docker run -d -p 127.0.0.1:9000:80 --name admin httpd:alpine
  - docker run -d --name admin --publish 127.0.0.1:9000:80 httpd:alpine
pattern: '^docker (container )?run -d (--name[ =]admin (-p|--publish)[ =]127\.0\.0\.1:9000:80|(-p|--publish)[ =]127\.0\.0\.1:9000:80 --name[ =]admin) httpd:alpine$'
```

```mistakes
- **Publishing databases and caches** so the app can reach them. Share a network instead.
- **Trusting ufw or firewalld to protect published ports.**
- **`-p 8080:80` for tools only you use.** Bind to `127.0.0.1`.
- **`-P` in production**, publishing every exposed port on random ports.
```

## Practice

```task
id: private-public
title: One private, one local-only
goal: |
  On `appnet` (the button below creates it if needed), run `httpd:alpine` as `private-api` with **no** published ports, and `nginx:alpine` as `public-web` published on host port **8087** of `127.0.0.1` only. Check that public-web reaches private-api by name.
setup: docker network inspect appnet >/dev/null 2>&1 || docker network create appnet >/dev/null
checks:
  - name: private-api publishes nothing
    run: docker port private-api | wc -l
    expect: "0"
  - name: public-web is published on 127.0.0.1:8087 only
    run: docker port public-web 80/tcp
    expect: 127.0.0.1:8087
  - name: public-web reaches private-api
    run: docker exec public-web wget -qO- -T 3 http://private-api
    match: '[\s\S]*It works![\s\S]*'
solution: |
  docker network inspect appnet >/dev/null 2>&1 || docker network create appnet
  docker run -d --name private-api --network appnet httpd:alpine
  docker run -d --name public-web --network appnet -p 127.0.0.1:8087:80 nginx:alpine
  docker exec public-web wget -qO- http://private-api
```

```exercise
id: close-doors
title: Close the doors that should be closed
prompt: |
  This script starts a shop, and publishes far too much. Fix it so that:

  - `shop-db` (Redis) is **not published** at all
  - `shop-admin` is reachable only from the Docker host, on `127.0.0.1:8098`
  - `shop-web` stays published on port **8099** on all addresses
  - `shop-web` can still reach `shop-db` on port 6379

  The checker runs the script and inspects the ports.
file: /root/lab/m07/shop.sh
lang: shell
starter: |
  #!/bin/sh
  docker network inspect edge >/dev/null 2>&1 || docker network create edge
  docker rm -f shop-db shop-admin shop-web >/dev/null 2>&1
  docker run -d --name shop-db --network edge -p 6379:6379 redis:alpine
  docker run -d --name shop-admin --network edge -p 8098:80 httpd:alpine
  docker run -d --name shop-web --network edge -p 8099:80 nginx:alpine
before: docker rm -f shop-db shop-admin shop-web >/dev/null 2>&1; true
checks:
  - name: The script runs
    run: sh /root/lab/m07/shop.sh >/dev/null 2>&1; docker inspect -f '{{.State.Running}}' shop-db shop-admin shop-web | sort -u
    expect: "true"
  - name: shop-db is not published
    run: docker port shop-db | wc -l
    expect: "0"
  - name: shop-admin is on 127.0.0.1:8098 only
    run: docker port shop-admin 80/tcp
    expect: 127.0.0.1:8098
  - name: shop-web is on 8099, all addresses
    run: docker port shop-web 80/tcp | grep -c '^0\.0\.0\.0:8099$'
    expect: "1"
  - name: shop-web still reaches shop-db
    run: docker exec shop-web sh -c 'nc -z -w 2 shop-db 6379 && echo reachable'
    expect: reachable
solution: |
  #!/bin/sh
  docker network inspect edge >/dev/null 2>&1 || docker network create edge
  docker rm -f shop-db shop-admin shop-web >/dev/null 2>&1
  docker run -d --name shop-db --network edge redis:alpine
  docker run -d --name shop-admin --network edge -p 127.0.0.1:8098:80 httpd:alpine
  docker run -d --name shop-web --network edge -p 8099:80 nginx:alpine
```
