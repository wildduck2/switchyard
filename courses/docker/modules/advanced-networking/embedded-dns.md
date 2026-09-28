---
id: embedded-dns
title: Inside the embedded DNS server
summary: "Every container on a user-defined network asks `127.0.0.11` for names, yet nothing in the container listens there. Find the rules and the sockets that make it work, see what the server answers itself (names, aliases shared by several containers, reverse lookups), how it forwards everything else, and set search domains and resolver options for one container or the whole Engine."
minutes: 16
objectives:
  - Explain how queries to 127.0.0.11 reach dockerd through a DNAT rule in the container's network namespace
  - Use aliases shared by several containers for round-robin DNS, and the name.network form
  - Read the upstream servers and overrides Docker records in a container's resolv.conf
  - Set DNS servers, search domains and resolver options per container and in daemon.json
sources:
  - title: "Networking overview: DNS services"
    url: https://docs.docker.com/engine/network/#dns-services
  - title: "docker container run: DNS options"
    url: https://docs.docker.com/reference/cli/docker/container/run/#dns
  - title: Docker daemon configuration file
    url: https://docs.docker.com/reference/cli/dockerd/#daemon-configuration-file
resources:
  - title: "resolv.conf(5)"
    url: https://man7.org/linux/man-pages/man5/resolv.conf.5.html
    kind: reference
    note: "nameserver, search and options such as ndots, timeout and attempts, as the C library reads them."
  - title: "dig(1)"
    url: https://bind9.readthedocs.io/en/latest/manpages.html#dig-dns-lookup-utility
    kind: reference
    note: "Querying a chosen server with +short, +noall +answer and reverse lookups with -x."
---

## Where 127.0.0.11 lives

The [[networking]] module used the embedded DNS server: on a user-defined network, `resolv.conf` says `nameserver 127.0.0.11`, and container names resolve. Look inside a container's network namespace for the server:

```sh
docker network create rr
docker run -d --name api1 --network rr --network-alias api alpine sleep 1d
pid=$(docker inspect -f '{{.State.Pid}}' api1)
nsenter -t $pid -n iptables -t nat -S | grep DOCKER_OUTPUT
nsenter -t $pid -n ss -lunp
```

```console
-A OUTPUT -d 127.0.0.11/32 -j DOCKER_OUTPUT
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p tcp -m tcp --dport 53 -j DNAT --to-destination 127.0.0.11:33513
-A DOCKER_OUTPUT -d 127.0.0.11/32 -p udp -m udp --dport 53 -j DNAT --to-destination 127.0.0.11:52747
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port Process
UNCONN 0      0         127.0.0.11:52747      0.0.0.0:*     users:(("dockerd",pid=4674,fd=35))
```

Nothing listens on port 53. Docker put NAT rules in the container's own namespace that send DNS traffic to a random port, and on that port sits a socket owned by `dockerd`, which opened it inside this namespace. A matching SNAT rule makes the replies come from port 53 again. So each container has its own server address, and one daemon on the host answers all of them.

```diagram dns-path
A query leaves the resolver for 127.0.0.11:53 and is redirected to dockerd's socket in the same namespace.
```

## What it answers itself

For the networks the asking container is on, dockerd answers:

- **container names** and **network aliases**;
- **`<name>.<network>`**, the name qualified by the network;
- **reverse lookups** of container addresses.

An alias can belong to several containers. The answer then lists all their addresses, in a changing order, which spreads clients across them without a load balancer:

```sh
docker run -d --name api2 --network rr --network-alias api alpine sleep 1d
nsenter -t $pid -n dig +noall +answer @127.0.0.11 api
nsenter -t $pid -n dig +short @127.0.0.11 -x $(docker inspect -f '{{.NetworkSettings.Networks.rr.IPAddress}}' api2)
```

```console
api.			600	IN	A	172.20.0.3
api.			600	IN	A	172.20.0.2
api2.rr.
```

`dig` runs on the node, entering only the container's network namespace, so the node's tools work against a minimal image. The `600` is the time to live: a client that caches answers may keep using an address for up to 10 minutes after its container is gone.

```quiz
id: alias-rr
question: "Containers api1 and api2 on network rr both have the alias `api`. What does a lookup of `api` from another container on rr return?"
options:
  - text: "Both addresses, in varying order"
    correct: true
  - text: "Only the address of the container that started first"
    why: Every container with the alias is in the answer.
  - text: "An error, because the alias is not unique"
    why: Shared aliases are allowed and are how round-robin DNS works on a network.
explain: Round-robin DNS spreads connections, but clients that cache the first address or keep connections open will not rebalance.
```

```task
id: round-robin
title: One name, two servers
goal: "Create network **rr** and run **api1** and **api2** (alpine, `sleep 1d`) on it, both with the network alias **api**. A lookup of `api` on rr must return both their addresses."
hints:
  - "`--network-alias api` on each `docker run`."
  - "Check with `nsenter -t <pid> -n dig +short @127.0.0.11 api`."
checks:
  - name: api resolves to exactly the addresses of api1 and api2
    run: pid=$(docker inspect -f '{{.State.Pid}}' api1); a=$(nsenter -t $pid -n dig +short @127.0.0.11 api | sort | tr '\n' ' '); b=$(for c in api1 api2; do docker inspect -f '{{.NetworkSettings.Networks.rr.IPAddress}}' $c; done | sort | tr '\n' ' '); [ -n "$a" ] && [ "$a" = "$b" ] && echo both
    expect: both
solution: |
  docker network create rr
  docker run -d --name api1 --network rr --network-alias api alpine sleep 1d
  docker run -d --name api2 --network rr --network-alias api alpine sleep 1d
```

## Everything else is forwarded

Names that are not containers go upstream. The comments Docker leaves at the end of `resolv.conf` say where:

```console
$ docker exec api1 cat /etc/resolv.conf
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

`ExtServers` are the upstream servers, taken from the host's `resolv.conf`. `host(…)` means dockerd sends those queries from the host's own network namespace, which is what makes a resolver on the host's loopback work, such as systemd-resolved at `127.0.0.53`. The last line says where each option came from. (The sandbox node is itself a container, so its upstream is the outer Engine's `127.0.0.11`, and its own `resolv.conf` already has `ndots:0`. On an ordinary host that line says `internal`.) `--dns` replaces the upstream servers for one container, and `"dns"` in `daemon.json` for all of them; container names keep working either way.

The default bridge has no embedded server: its containers get a copy of the host's `resolv.conf`, and a loopback nameserver there is useless to them.

## Search domains and ndots

`search` lists domains the resolver appends to short names, and `ndots` decides when: a name with fewer dots than `ndots` is tried with each search domain first, then as it is. Docker sets `ndots:0`, so names are always tried as they are first, which keeps container names fast. Set them per container, or Engine-wide:

```sh
jq '. + {"dns-search": ["lab.internal"], "dns-opts": ["ndots:2"]}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
sandbox-dockerd restart
docker start api1 api2
docker run --rm --network rr alpine sh -c 'grep -E "^(search|options)" /etc/resolv.conf; getent hosts api'
```

```console
search lab.internal
options ndots:2
172.20.0.3        api  api
```

With `ndots:2`, the resolver first asked for `api.lab.internal`, which dockerd forwarded upstream and got `NXDOMAIN`, and only then for `api`. Every lookup of a short name now costs an extra round trip, which is why raising `ndots` needs a reason. (Kubernetes uses `ndots:5` for its own search domains.)

Test names the way the application resolves them. `getent hosts` uses the C library, like most programs. BusyBox's `nslookup` in Alpine tries only the first search domain and reports `NXDOMAIN` for a name that works.

```command
id: dig-in-netns
question: "The variable `pid` holds the main PID of container api1. From the node, ask Docker's DNS server in api1's network namespace for the name `web`, with `dig`."
accept:
  - nsenter -t $pid -n dig @127.0.0.11 web
  - nsenter --target $pid --net dig @127.0.0.11 web
pattern: '^nsenter (-t|--target) \$pid (-n|--net) dig (\+short )?@127\.0\.0\.11 (\+short )?web$'
placeholder: nsenter …
```

```task
id: daemon-dns
title: Search domains for every container
goal: "Configure node1's Engine so that every new container gets the search domain `lab.internal` and the resolver option `ndots:2`, on user-defined networks as well as the default bridge."
hints:
  - "The daemon.json keys are `dns-search` and `dns-opts`, both lists."
  - "They apply to containers created after `sandbox-dockerd restart`."
setup: docker network create dnscheck >/dev/null 2>&1; true
checks:
  - name: A container on a user-defined network gets them
    run: docker run --rm --network dnscheck alpine grep -E '^(search|options)' /etc/resolv.conf
    expect: |-
      search lab.internal
      options ndots:2
  - name: A container on the default bridge gets them
    run: docker run --rm alpine grep -E '^(search|options)' /etc/resolv.conf
    expect: |-
      search lab.internal
      options ndots:2
solution: |
  jq '. + {"dns-search": ["lab.internal"], "dns-opts": ["ndots:2"]}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
```

```mistakes Common mistakes
- **Looking for a DNS server process in the container.** It is dockerd, reached through NAT rules inside the container's namespace.
- **Expecting round-robin DNS to balance load evenly.** Clients cache answers and reuse connections; it only spreads new lookups.
- **Raising `ndots` without need.** Every short name then costs a search-domain lookup first.
- **Testing with BusyBox `nslookup` when search domains are set.** Use `getent hosts`, which resolves the way applications do.
- **Hard-coding container addresses because names "flap".** A cached answer can live 10 minutes; restart or reconnect clients instead of pinning addresses.
```
