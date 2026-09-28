---
id: ipv6-networks
title: IPv6 networks
summary: "Docker networks are IPv4-only until you ask for more. Turn IPv6 on for a network and for the default bridge, give a container a fixed IPv6 address, reach it directly and through a published port, see the ip6tables rules that come with it, and build a network with no IPv4 at all."
minutes: 15
objectives:
  - Create a dual-stack network with an IPv6 subnet of your choice or one Docker picks
  - Give a container a fixed IPv6 address and reach it directly and through a published port
  - Enable IPv6 on the default bridge in daemon.json
  - Create an IPv6-only network and explain what NAT does and does not do for IPv6
sources:
  - title: Use IPv6 networking
    url: https://docs.docker.com/engine/network/ipv6/
  - title: docker network create
    url: https://docs.docker.com/reference/cli/docker/network/create/
  - title: Bridge network driver
    url: https://docs.docker.com/engine/network/drivers/bridge/
resources:
  - title: "RFC 4193: Unique Local IPv6 Unicast Addresses"
    url: https://www.rfc-editor.org/rfc/rfc4193
    kind: reference
    note: "The fd00::/8 private range Docker takes its default IPv6 subnets from."
  - title: "Docker daemon configuration: default-address-pools"
    url: https://docs.docker.com/reference/cli/dockerd/#daemon-configuration-file
    kind: reference
    note: "ipv6, fixed-cidr-v6, ip6tables and IPv6 pools for new networks, in daemon.json."
---

## A dual-stack network

`--ipv6` adds an IPv6 subnet to a network alongside its IPv4 one:

```sh
docker network create --ipv6 --subnet fd00:db8:5::/64 v6
docker network inspect v6 -f '{{.EnableIPv4}} {{.EnableIPv6}} {{range .IPAM.Config}}{{.Subnet}} {{end}}'
```

```console
true true fd00:db8:5::/64 172.18.0.0/16
```

The IPv6 subnet is the one given; the IPv4 one still came from Docker's pools. Without `--subnet`, Docker picks a `/64` from a unique local prefix of its own (`fd…`, the IPv6 equivalent of the private IPv4 ranges), so `docker network create --ipv6 name` is enough to try it.

Containers on the network get an address in each family. `--ip6` chooses the IPv6 one, as `--ip` does for IPv4, on a network whose subnet you chose:

```sh
docker run -d --name web6 --network v6 --ip6 fd00:db8:5::10 -p 8086:80 nginx:alpine
docker inspect -f '{{.NetworkSettings.Networks.v6.GlobalIPv6Address}}' web6
curl -sI 'http://[fd00:db8:5::10]/' | head -1
curl -sI 'http://[::1]:8086/' | head -1
```

```console
fd00:db8:5::10
HTTP/1.1 200 OK
HTTP/1.1 200 OK
```

In a URL an IPv6 address goes in square brackets, because its colons would otherwise read as a port. The published port answers on both families, `0.0.0.0:8086` and `[::]:8086`, as `docker port web6` shows.

```command
id: ip6-flag
question: "Run nginx:alpine as **api** on network v6 with the fixed IPv6 address `fd00:db8:5::20`."
accept:
  - docker run -d --name api --network v6 --ip6 fd00:db8:5::20 nginx:alpine
pattern: '^docker (container )?run (-d |--detach )?(--name api |--network v6 |--net v6 |--ip6 fd00:db8:5::20 ){3}(-d |--detach )?nginx:alpine$'
placeholder: docker run …
```

## ip6tables, and NAT for IPv6

Docker writes the same kind of rules for IPv6 with `ip6tables`:

```console
$ ip6tables -t nat -S
…
-A POSTROUTING -s fd00:db8:5::/64 ! -o br-b1eae22fa25b -j MASQUERADE
-A DOCKER ! -s fe80::/10 ! -i br-b1eae22fa25b -p tcp -m tcp --dport 8086 -j DNAT --to-destination [fd00:db8:5::10]:80
```

So by default IPv6 behaves like IPv4: containers leave with the host's address and are reached through published ports. That is convenient on a laptop with a private `fd…` subnet. With real, globally routable IPv6, the usual choice is no NAT at all: give the network a subnet from your allocation and `-o com.docker.network.bridge.gateway_mode_ipv6=routed`, and route that subnet to the host, as the first lesson did for IPv4.

```quiz
id: v6-nat
question: "A container on a network created with `--ipv6 --subnet fd00:db8:5::/64` opens a connection to an IPv6 server outside the host. Which source address does the server see?"
options:
  - text: "The host's IPv6 address, because Docker masquerades IPv6 by default"
    correct: true
  - text: "fd00:db8:5::10, the container's own"
    why: That needs the routed gateway mode for IPv6, and a route back to the subnet.
  - text: "None: containers cannot open IPv6 connections"
    why: They can, once the network has IPv6 and the host has an IPv6 route out.
explain: gateway_mode_ipv6 decides, exactly like its IPv4 twin.
```

## IPv6 on the default bridge

The default `bridge` network is configured by the daemon, not by `docker network create`, so its IPv6 comes from `daemon.json`:

```sh
jq '. + {"ipv6": true, "fixed-cidr-v6": "fd00:b1::/64"}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
sandbox-dockerd restart
docker run --rm alpine ip -6 -o addr show eth0 scope global
```

```console
11: eth0    inet6 fd00:b1::2/64 scope global flags 02 …
```

`"ipv6": true` turns it on and `fixed-cidr-v6` chooses the subnet. `default-address-pools` in the same file can hold IPv6 pools as well as IPv4 ones, for the networks `docker network create` makes.

```task
id: v6-web
title: A web server with a fixed IPv6 address
goal: "Create network **v6** with IPv6 and the subnet `fd00:db8:5::/64`. Run **web6** (nginx:alpine) on it at `fd00:db8:5::10`, publishing port 8086 to port 80. It must answer at its own address and at `[::1]:8086`."
hints:
  - "`--ipv6 --subnet …` on the network, `--ip6 …` on the container."
  - "Test with `curl 'http://[fd00:db8:5::10]/'`."
checks:
  - name: v6 has IPv6 with the subnet fd00:db8:5::/64
    run: docker network inspect v6 -f '{{.EnableIPv6}} {{range .IPAM.Config}}{{.Subnet}} {{end}}'
    match: 'true .*fd00:db8:5::/64.*'
  - name: web6 has fd00:db8:5::10
    run: docker inspect -f '{{.NetworkSettings.Networks.v6.GlobalIPv6Address}}' web6
    expect: fd00:db8:5::10
  - name: web6 answers at its IPv6 address
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 'http://[fd00:db8:5::10]/'
    expect: "200"
    within: 10
  - name: web6 answers at [::1]:8086
    run: curl -s -o /dev/null -w '%{http_code}' --max-time 3 'http://[::1]:8086/'
    expect: "200"
    within: 10
solution: |
  docker network create --ipv6 --subnet fd00:db8:5::/64 v6
  docker run -d --name web6 --network v6 --ip6 fd00:db8:5::10 -p 8086:80 nginx:alpine
```

```task
id: bridge-v6
title: IPv6 on the default bridge
goal: "Enable IPv6 on node1's default bridge network with the subnet `fd00:b1::/64`, so that a container started with no `--network` gets an address in it."
hints:
  - "Two daemon.json keys: `ipv6` and `fixed-cidr-v6`."
  - "The daemon reads daemon.json when it starts: `sandbox-dockerd restart`."
checks:
  - name: The default bridge has IPv6
    run: docker network inspect bridge -f '{{.EnableIPv6}}'
    expect: "true"
  - name: A new container on it gets an address in fd00:b1::/64
    run: docker run --rm alpine ip -6 -o addr show eth0 scope global | awk '{print $4}'
    match: 'fd00:b1::[0-9a-f:]+/64'
solution: |
  jq '. + {"ipv6": true, "fixed-cidr-v6": "fd00:b1::/64"}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
```

## IPv6 only

A network can also leave IPv4 out:

```sh
docker network create --ipv6 --ipv4=false only6
docker run -d --name solo --network only6 nginx:alpine
docker exec solo ip -o addr show eth0
```

```console
2: eth0    inet6 fd2d:c122:1548::2/64 scope global flags 02 …
2: eth0    inet6 fe80::e4:10ff:fe22:1e05/64 scope link …
```

No `inet` line: solo has no IPv4 address and can only reach IPv6 destinations. It still resolves names through `127.0.0.11`, which lives on its loopback interface. IPv6-only networks are how you test that an application really works without IPv4.

```task
id: v6-only
title: A container with no IPv4
goal: "Create network **only6** with IPv6 and without IPv4, and run **solo** (nginx:alpine) on it."
hints:
  - "`--ipv4=false` removes IPv4 from a network; it needs `--ipv6`."
checks:
  - name: only6 has no IPv4
    run: docker network inspect only6 -f '{{.EnableIPv4}} {{.EnableIPv6}}'
    expect: false true
  - name: solo has an IPv6 address and no IPv4 one
    run: docker exec solo ip -o addr show eth0 | awk '{print $3}' | sort -u | tr '\n' ' '
    expect: inet6
solution: |
  docker network create --ipv6 --ipv4=false only6
  docker run -d --name solo --network only6 nginx:alpine
```

```mistakes Common mistakes
- **Expecting `--ipv6` on the default bridge.** Only `daemon.json` configures it: `ipv6` and `fixed-cidr-v6`.
- **An IPv6 address in a URL without brackets.** `http://fd00:db8:5::10:80/` is ambiguous; write `http://[fd00:db8:5::10]:80/`.
- **`--ip6` on a network whose subnet Docker picked.** Fixed addresses need a subnet you chose with `--subnet`.
- **Assuming IPv6 means no NAT.** Docker masquerades IPv6 by default too; routed mode turns it off.
```
