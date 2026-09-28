---
id: host-and-none
title: Host and none networking
summary: Two special networks sit at the extremes. `host` removes network isolation completely, so the container uses the host's own interfaces and ports. `none` removes networking completely, leaving only loopback. Learn what each one does, the trade-offs, and where each fits.
minutes: 11
objectives:
  - Run a container with `--network host` and explain what it shares with the host
  - Predict what happens to `-p` and to port conflicts in host mode
  - Run a container with `--network none` and confirm it has only loopback
  - Choose between bridge, host and none for a given job
sources:
  - title: Host network driver
    url: https://docs.docker.com/engine/network/drivers/host/
  - title: None network driver
    url: https://docs.docker.com/engine/network/drivers/none/
resources:
  - title: "docker container run: --network"
    url: https://docs.docker.com/reference/cli/docker/container/run/#network
    kind: reference
    note: "Every value --network accepts, including container:NAME to share another container's network."
  - title: "Network drivers"
    url: https://docs.docker.com/engine/network/drivers/
    kind: docs
    note: "The overview of all drivers, including overlay, ipvlan and macvlan for multi-host and LAN setups."
  - title: "network_namespaces(7) manual page"
    url: https://man7.org/linux/man-pages/man7/network_namespaces.7.html
    kind: reference
    note: "The kernel feature behind it all: host mode simply skips creating one."
---

## --network host: no isolation

With `--network host` the container gets **no network namespace of its own**. It sees the host's interfaces, uses the host's IP addresses, and a server in it listens directly on the host's ports:

```console
$ docker run -d --name hostnet --network host httpd:alpine
$ curl -s localhost:80 | grep '<p>'
<p>It works!</p>
$ docker inspect -f '{{.HostConfig.NetworkMode}}' hostnet
host
```

Consequences:

- **No port publishing.** `-p` is pointless and Docker says so: `WARNING: Published ports are discarded when using host network mode`. The app's port is the host's port.
- **Port conflicts are real.** Two host-mode containers, or a container and a host service, cannot both listen on port 80. The second one fails to bind, and the container exits.
- **No container IP, no embedded DNS names.** Other containers reach it through the host's address.
- **No network isolation.** The container sees every interface and can listen on any port of the host.

Where it fits: tools that must see the host's real network (monitoring agents, network diagnostics), services that need a large range of ports, or the rare case where the small cost of the bridge's address translation matters. Docker Engine on Linux supports it; Docker Desktop supports it from version 4.34 once you enable it in the settings.

```quiz
id: host-p
question: What does `docker run -d --network host -p 8080:80 nginx` make available on host port 8080?
options:
  - nginx, as usual
  - text: Nothing; `-p` is discarded, and nginx listens on host port 80 directly
    correct: true
  - An error, and no container
  - nginx on both 80 and 8080
explain: In host mode the app binds to the host's ports itself.
```

## --network none: no network at all

```console
$ docker run -d --name isolated --network none alpine:3.22 sleep 1d
$ docker exec isolated ip link show up
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
$ docker exec isolated wget -qO- -T 2 http://1.1.1.1
wget: can't connect to remote host (1.1.1.1): Network unreachable
```

The only interface that is up is loopback. On some hosts `ls /sys/class/net` also lists tunnel devices such as `tunl0` or `sit0`: the kernel adds them to every network namespace, but they stay down and carry nothing. Nothing gets in, nothing gets out. Use it for jobs that only transform files, such as converting documents or processing uploads from a volume, so that even a compromised job cannot phone home or attack other services.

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
explain: If a job needs no network, taking it away removes a whole class of attacks.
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

```mistakes
- **Using host networking to "fix" connectivity problems.** It trades them for port conflicts and no isolation. Fix the network design instead.
- **Adding `-p` in host mode** and expecting a mapping.
- **Running two host-mode containers on the same port.**
- **Giving network access to jobs that need none.** Use `--network none`.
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
  Run `alpine:3.22` in the background as `isolated` (`sleep 1d`) with no networking, and check which network interfaces it has.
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
