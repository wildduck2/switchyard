---
id: default-bridge
title: The default bridge network
summary: Every container you have run so far was plugged into a network called `bridge` without you asking. Learn what that network gives a container, an IP address, outbound access and isolation, what it does not give, names, and why real applications move to networks of their own.
minutes: 13
objectives:
  - List Docker's networks and name the three that always exist
  - Find a container's IP address and reach an unpublished port from the Docker host
  - Explain how containers reach the outside world and how the outside reaches them
  - Show that containers on the default bridge cannot find each other by name
sources:
  - title: Networking overview
    url: https://docs.docker.com/engine/network/
  - title: Bridge network driver
    url: https://docs.docker.com/engine/network/drivers/bridge/
  - title: "Bridge: differences between user-defined bridges and the default bridge"
    url: https://docs.docker.com/engine/network/drivers/bridge/#differences-between-user-defined-bridges-and-the-default-bridge
resources:
  - title: "Networking with standalone containers"
    url: https://docs.docker.com/engine/network/drivers/bridge/#usage-examples
    kind: guide
    note: "Docker's own walkthrough of the default bridge next to a user-defined one."
  - title: "Network drivers"
    url: https://docs.docker.com/engine/network/drivers/
    kind: docs
    note: "bridge, host, none, overlay, ipvlan and macvlan, and when each fits."
  - title: "Legacy container links"
    url: https://docs.docker.com/engine/network/links/
    kind: docs
    note: "The old --link way to name containers on the default bridge. Worth recognizing, not using."
  - title: "Container networking from scratch (iximiuz)"
    url: https://labs.iximiuz.com/tutorials/container-networking-from-scratch
    kind: lab
    note: "Build what Docker's bridge does by hand with network namespaces, veth pairs and a Linux bridge."
---

## Three networks from the start

```console
$ docker network ls --format '{{.Name}} {{.Driver}}'
bridge bridge
host host
none null
```

- `bridge` is the **default bridge**. Every container you start without `--network` joins it.
- `host` and `none` are special and covered in Lesson 5.

A **bridge** network is a virtual switch inside the Docker host. Each container on it gets a virtual network interface (`eth0`) with its own private IP address, plugged into that switch.

```diagram network-drivers
```

## Addresses, and who can reach them

Start nginx **without** publishing a port, and look up its address:

```console
$ docker run -d --name net-a nginx:alpine
$ docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a
172.18.0.2
$ curl -s http://172.18.0.2/ | grep -o 'Welcome to nginx!' | head -1
Welcome to nginx!
```

The Docker **host** can reach any port of a container on a bridge network directly by its IP. Nothing was published, and `docker port net-a` prints nothing. Other machines cannot: to them, those addresses exist only inside this host. That is what `-p` is for: it maps a port on the host's own addresses to the container.

The addresses are Docker's choice (often `172.17.0.0/16` for the default bridge, `172.18.0.0/16` in your sandbox) and change when containers are recreated. Never hard-code them.

In Docker Engine 29 the address lives under the network's name, `.NetworkSettings.Networks.bridge.IPAddress`. The old top-level `.NetworkSettings.IPAddress` field is gone.

**Outbound**, containers reach the internet through the host: Docker translates their private source address to the host's (masquerading), the same way a home router does for a laptop.

```quiz
id: unpublished
question: nginx runs on the default bridge with no `-p`. Who can load its page on port 80?
options:
  - Nobody
  - text: The Docker host, using the container's IP, and other containers on the same bridge
    correct: true
  - Any machine on the local network
  - Only containers started with `--link`
explain: Publishing is only needed for clients outside the host, or on other networks.
```

## No names on the default bridge

Containers on the default bridge can talk to each other by IP, but **not by name**:

```console
$ docker run -d --name net-b busybox sleep 1d
$ docker exec net-b wget -qO- http://net-a
wget: bad address 'net-a'
$ docker exec net-b wget -qO- http://172.18.0.2 | head -2
<!DOCTYPE html>
<html>
```

Because IPs change, this makes the default bridge a poor home for anything with more than one container. Its DNS settings are also copied from the host, with no container names in them. The old workaround, `--link`, is legacy.

The fix is one command away: your own network, next lesson. The default bridge also has a wider isolation problem: every container started without `--network` lands on it, so unrelated applications can reach each other.

```quiz
id: bridge-names
question: Why does `wget http://net-a` fail from another container on the default bridge?
options:
  - net-a has no published port
  - text: The default bridge has no name resolution for containers
    correct: true
  - busybox cannot resolve names
  - Containers on one network cannot talk
explain: User-defined networks have Docker's built-in DNS. The default bridge does not.
```

```command
id: ip-cmd
question: Print the IP address of the container `web` on the default bridge network, using a Go template.
accept:
  - docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
  - docker inspect --format '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
  - docker container inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
  - docker inspect -f "{{.NetworkSettings.Networks.bridge.IPAddress}}" web
pattern: '^docker (container )?inspect (-f|--format)[ =](''|")\{\{ ?\.NetworkSettings\.Networks\.bridge\.IPAddress ?\}\}(''|") web$'
```

```mistakes
- **Hard-coding container IPs** in configuration. They change on every recreate.
- **Expecting names to resolve on the default bridge.** Create a network.
- **Leaving everything on the default bridge**, where unrelated containers can reach each other.
- **Using `.NetworkSettings.IPAddress`** from old tutorials. Read the address from `.NetworkSettings.Networks.<name>`.
```

## Practice

```task
id: net-a
title: Reach an unpublished container
goal: |
  Run `nginx:alpine` in the background as `net-a` with **no** published ports. Save its IP address on the default bridge into `/root/lab/m07/net-a-ip.txt`, and load its page from your shell with that address.
hints:
  - "`mkdir -p /root/lab/m07 && docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a > /root/lab/m07/net-a-ip.txt`"
  - "`curl -s http://$(cat /root/lab/m07/net-a-ip.txt)/`"
checks:
  - name: The saved IP is net-a's, and it serves nginx
    run: ip=$(cat /root/lab/m07/net-a-ip.txt); [ -n "$ip" ] && [ "$ip" = "$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a)" ] && curl -s "http://$ip/" | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
    within: 20
  - name: Nothing is published
    run: docker port net-a | wc -l
    expect: "0"
solution: |
  docker run -d --name net-a nginx:alpine
  mkdir -p /root/lab/m07
  docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a > /root/lab/m07/net-a-ip.txt
  curl -s "http://$(cat /root/lab/m07/net-a-ip.txt)/"
```

```task
id: by-ip-not-name
title: IPs work, names do not
goal: |
  Start `busybox` in the background as `net-b`, running `sleep 1d`, on the default bridge. From inside `net-b`:

  - fetch net-a's page **by IP** with `wget -qO-` and save the output on the host as `/root/lab/m07/by-ip.html`
  - try `wget -qO- http://net-a` and save its **error message** as `/root/lab/m07/by-name.txt`

  The button below starts `net-a` if it is not running.
hints:
  - "`docker exec net-b wget -qO- http://$(cat /root/lab/m07/net-a-ip.txt) > /root/lab/m07/by-ip.html`"
  - "`docker exec net-b wget -qO- http://net-a 2> /root/lab/m07/by-name.txt`"
setup: |
  mkdir -p /root/lab/m07
  docker inspect net-a >/dev/null 2>&1 || docker run -d --name net-a nginx:alpine >/dev/null
  docker start net-a >/dev/null
  docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' net-a > /root/lab/m07/net-a-ip.txt
checks:
  - name: by-ip.html has the nginx page
    run: grep -o 'Welcome to nginx!' /root/lab/m07/by-ip.html | head -1
    expect: Welcome to nginx!
  - name: by-name.txt shows the lookup failed
    run: grep -o "bad address 'net-a'" /root/lab/m07/by-name.txt | head -1
    expect: bad address 'net-a'
solution: |
  docker run -d --name net-b busybox sleep 1d
  docker exec net-b wget -qO- "http://$(cat /root/lab/m07/net-a-ip.txt)" > /root/lab/m07/by-ip.html
  docker exec net-b wget -qO- http://net-a 2> /root/lab/m07/by-name.txt
  cat /root/lab/m07/by-name.txt
```
