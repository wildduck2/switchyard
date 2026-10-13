---
id: desktop-networking
title: Networking on Desktop
summary: "On Docker Desktop, the containers' network lives in a VM, and one process on the host, com.docker.backend, carries everything in and out: it listens on published ports, and every outbound connection of every container leaves the host from it. Watch it answer a published port, reach a server on the Mac from a container with host.docker.internal, see why you cannot reach a container's IP or find docker0, and set up host networking, IPv4 and IPv6 modes, the two proxies, VPNs, certificates and SSH agent forwarding."
minutes: 20
objectives:
  - Explain how published ports and outbound traffic pass through com.docker.backend
  - Reach a service on the host from a container with host.docker.internal
  - Know what Docker Desktop cannot do that Linux can, and use host networking where it helps
  - Configure the Docker Desktop and Containers proxies, certificates and SSH agent forwarding
sources:
  - title: Explore networking features on Docker Desktop
    url: https://docs.docker.com/desktop/features/networking/
  - title: Explore networking how-tos on Docker Desktop
    url: https://docs.docker.com/desktop/features/networking/networking-how-tos/
  - title: Host network driver, Docker Desktop
    url: https://docs.docker.com/engine/network/drivers/host/#docker-desktop
  - title: Change your Docker Desktop settings, Proxies and Network
    url: https://docs.docker.com/desktop/settings-and-maintenance/settings/#proxies
  - title: General FAQs for Desktop
    url: https://docs.docker.com/desktop/troubleshoot-and-support/faqs/general/
  - title: FAQs for Docker Desktop for Mac
    url: https://docs.docker.com/desktop/troubleshoot-and-support/faqs/macfaqs/
  - title: FAQs for Docker Desktop for Windows
    url: https://docs.docker.com/desktop/troubleshoot-and-support/faqs/windowsfaqs/
resources:
  - title: Air-gapped containers
    url: https://docs.docker.com/enterprise/security/hardened-desktop/air-gapped-containers/
    kind: docs
    note: "How an organization forces containers' outbound traffic through the Containers proxy, or blocks it, with a PAC file."
  - title: Networking
    url: https://docs.docker.com/engine/network/
    kind: docs
    note: "Bridge, host and user-defined networks as the Engine implements them, the same inside Docker Desktop's VM."
---

## One process carries the traffic

On a Linux server, containers sit on a bridge, `docker0`, that belongs to the host: the host can route to their IP addresses, and published ports are set up with the host's firewall. On Docker Desktop, the bridge and the containers are inside the VM. The host sees none of it, and one process connects the two, the backend: `com.docker.backend` on Mac, `com.docker.backend.exe` on Windows, and `qemu` on Linux.

- **Published ports**: the backend listens on the host port, and forwards each connection into the VM, where the Engine routes it to the container.
- **Outbound traffic**: a container's packets leave the VM through NAT on a virtual adapter, typically `192.168.65.3`, reach the backend over a shared-memory channel instead of a virtual network card, and the backend opens ordinary connections with the host's own networking APIs.

So firewalls, VPNs and endpoint security tools such as CrowdStrike see container traffic as the backend's traffic, and filter it by that process. The runs below are on the Mac from the architecture lesson, with the course's earlier sandbox image, `switchyard-sandbox-docker`, as a container that has `curl` and Python.

```diagram desktop-network
```

## A published port

Start a small web server in a container and publish its port 8000 on the Mac's port 9095, on the loopback address only:

```console
$ docker run -d --name web -p 127.0.0.1:9095:8000 -w /srv --entrypoint sh switchyard-sandbox-docker:e97e7db6e0bb -c 'echo "hello from a container" > index.html; exec python3 -m http.server 8000'
5854d77544981f8723ae566236fba8dec963e2d0ceecba61339440c1d057f870
$ curl -s http://127.0.0.1:9095/
hello from a container
$ docker port web
8000/tcp -> 127.0.0.1:9095
```

Now ask macOS which process listens on port 9095:

```console
$ lsof -nP -iTCP:9095 -sTCP:LISTEN
COMMAND    PID     USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
com.docke 5829 <user>  215u  IPv4 0xa01e5ce6ca8a1a25      0t0  TCP 127.0.0.1:9095 (LISTEN)
$ ps -o pid=,comm= -p 5829
 5829 /Applications/Docker.app/Contents/MacOS/com.docker.backend
```

- **`lsof -nP -iTCP:9095 -sTCP:LISTEN`** lists open files that are TCP sockets on port 9095 in the `LISTEN` state; `-n` and `-P` print addresses and ports as numbers.
- **`COMMAND com.docke`** is the first nine characters of the process name, and **`ps`** gives the full path: `com.docker.backend`, running as you.
- **`127.0.0.1:9095`** is the address from `-p 127.0.0.1:9095:8000`. Without the `127.0.0.1:`, the backend listens on every interface, `0.0.0.0`, and other machines on your network can reach the port. **Settings > Resources > Network** can make `127.0.0.1` the default instead.

A host firewall that allows or blocks `com.docker.backend` therefore decides who can reach every published port.

## No route to a container

The container has an IP address inside the VM, but the Mac has no route to it, and no `docker0` interface:

```console
$ docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web
172.17.0.2
$ curl -s -m 3 http://172.17.0.2:8000/
$ echo $?
28
$ ifconfig docker0
ifconfig: interface docker0 does not exist
$ docker rm -f -v web
web
```

`curl -m 3` gives up after three seconds, and exit code `28` is curl's timeout. On Linux, the same `curl` would print the page. The docs list what follows from this:

- There is no `docker0` bridge on the host; it is inside the VM.
- You cannot ping a Linux container from the host.
- There is no IP address per container that the host can reach, since the `bridge` network is not reachable from the host. Windows containers are the exception.

So on Docker Desktop, you reach a container through a published port, never through its IP address.

## Reaching the host from a container

The opposite direction has its own problem: the host's IP address changes with the network you are on, and is missing when you are offline. Docker Desktop gives containers two names instead:

| Name | Resolves to |
| --- | --- |
| `host.docker.internal` | the host |
| `gateway.docker.internal` | the gateway of the VM |

Start a web server on the Mac that listens only on the Mac's loopback address:

```console
$ echo "hello from the Mac" > index.html
$ python3 -m http.server 8765 --bind 127.0.0.1
```

From a container, in another terminal:

```console
$ docker run --rm --entrypoint sh switchyard-sandbox-docker:e97e7db6e0bb -c 'getent hosts host.docker.internal gateway.docker.internal; curl -s http://host.docker.internal:8765/; echo "exit $?"; curl -s http://localhost:8765/; echo "exit $?"; cat /etc/resolv.conf; ip -4 route'
192.168.65.254    host.docker.internal  host.docker.internal
192.168.65.1      gateway.docker.internal  gateway.docker.internal
hello from the Mac
exit 0
exit 7
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 192.168.65.7

# Based on host file: '/etc/resolv.conf' (legacy)
# Overrides: []
default via 172.17.0.1 dev eth0 
172.17.0.0/16 dev eth0 proto kernel scope link src 172.17.0.2 
```

Line by line:

- **`getent hosts`** looks the names up as the container's programs do: `host.docker.internal` is `192.168.65.254` and `gateway.docker.internal` is `192.168.65.1`, both in Docker Desktop's subnet, `192.168.65.0/24`.
- **`curl http://host.docker.internal:8765/`** reached the server on the Mac, although it listens on `127.0.0.1` only.
- **`curl http://localhost:8765/`** failed with exit code `7`, curl's "could not connect": in a container, `localhost` is the container itself.
- **`nameserver 192.168.65.7`**: the container's DNS server is at another address of the same subnet. It is the DNS server Docker Desktop runs for its internal services, which is how the `*.docker.internal` names resolve.
- **`default via 172.17.0.1 dev eth0`**: the container is on the default bridge, `172.17.0.0/16`, inside the VM, as on Linux.

The server's log on the Mac shows where the container's request came from:

```console
…
127.0.0.1 - - [29/Sep/2026 00:15:38] "GET / HTTP/1.1" 200 -
```

`127.0.0.1`: the backend made the connection on the Mac, from the Mac's loopback. That is why a server that only listens on `localhost` can still be reached through `host.docker.internal`, and why a host firewall sees that traffic as the backend's.

On Linux servers these names do not exist by default. `--add-host=host.docker.internal:host-gateway` adds `host.docker.internal` pointing at the host's bridge address; [[networking]] covers it.

```quiz
id: who-listens
question: "`docker run -p 8080:80 nginx` runs on a Mac. Which process holds port 8080 open on the Mac?"
options:
  - text: "com.docker.backend"
    correct: true
  - "dockerd"
  - "nginx"
  - "com.docker.virtualization"
explain: "dockerd and nginx run in the VM. The backend listens on the host port and forwards each connection into the VM."
```

```quiz
id: localhost-in-container
question: "A database runs on your Mac, listening on 127.0.0.1:5432. What does a container use to reach it?"
options:
  - text: "host.docker.internal:5432"
    correct: true
  - "localhost:5432"
  - "172.17.0.1:5432"
  - "the Mac's Wi-Fi IP address"
explain: "localhost is the container itself. host.docker.internal is forwarded by the backend, which connects from the Mac's loopback, so a server bound to 127.0.0.1 accepts it. The Wi-Fi address changes, and a server bound to 127.0.0.1 would not accept connections to it anyway."
```

## Host networking

On Linux, `--network host` gives a container the host's network stack. On Docker Desktop, the container would get the VM's stack, not the host's, so it is a feature you turn on, in 4.34 and later:

1. Sign in to Docker Desktop.
2. Open **Settings > Resources > Network**.
3. Select **Enable host networking**, then **Apply and restart**.

It then works in both directions, for TCP and UDP: a server in a container started with `--net=host` is reachable on the host's `localhost`, and such a container reaches the host's servers on its own `localhost`. The docs show it with netcat:

```console
$ docker run --rm -it --net=host nicolaka/netshoot nc -lkv 0.0.0.0 8000
$ nc localhost 8000
```

The first command, in one terminal, listens on port 8000 in a container. The second, in another terminal on the host, connects to it, and what you type there appears in the container's terminal.

Its limits come from how it works, at layer 4:

- A container cannot bind to the host's own IP addresses; it has no access to the host's interfaces.
- Protocols below TCP and UDP, such as ICMP or raw sockets, are not carried.
- It does not work with Enhanced Container Isolation: isolating containers from the host and giving them the host's network contradict each other.
- Only Linux containers.

## The network settings

**Settings > Resources > Network** has the rest of the knobs:

| Setting | What it does |
| --- | --- |
| **Docker subnet** | The private subnet of Docker Desktop's internal services, DNS and the proxy among them. Default `192.168.65.0/24`. Change it when it overlaps a network you use, such as a VPN's. |
| **Use kernel networking for UDP** | A faster path for UDP on Mac, which may not work with VPN software. |
| **Enable host networking** | As above. |
| **Default networking mode** (Mac and Windows) | The IP families of new networks: **Dual IPv4/IPv6** (default), **IPv4 only** or **IPv6 only**. Flags or Compose options can override it per network. |
| **DNS resolution behavior** (Mac and Windows) | Which DNS records containers get: **Auto** (recommended) drops the record types the host cannot use, A for IPv4 or AAAA for IPv6; **Filter IPv4** and **Filter IPv6**, in dual mode only, block one kind; **No filtering** returns both. |

Changing the networking mode resets the DNS filter to **Auto**. After changing the subnet, reset the Kubernetes cluster and leave any swarm, since both remember the old addresses. On Windows, the tab is missing in Windows containers mode.

## Proxies

`docker info` showed that the Engine itself pulls through a proxy Docker Desktop runs:

```console
$ docker info
…
 HTTP Proxy: http.docker.internal:3128
 HTTPS Proxy: http.docker.internal:3128
 No Proxy: hubproxy.docker.internal
…
```

`http.docker.internal:3128` is Docker Desktop's internal proxy, which forwards to the host's network, following the proxy settings you give Docker Desktop. **Settings > Resources > Proxies** has two of them:

| Proxy | Used for | Modes |
| --- | --- | --- |
| **Docker Desktop proxy** | Host-level traffic: signing in, the app, the CLI and extensions. It also serves image pulls when the Containers proxy is not configured. | **System proxy** (the host's static proxy or PAC file), **No proxy**, **Manual configuration** |
| **Containers proxy** | Every `docker pull` and Compose pull, always; and containers' own outbound traffic when an organization turns on air-gapped containers. | **Same as host proxy**, **System proxy**, **No proxy**, **Manual configuration** |

In manual mode you give an HTTP and an HTTPS proxy as `http://proxy:port` or `https://proxy:port`, and a list of hosts and domains that bypass them, such as `registry-1.docker.com,*.docker.com,10.0.0.0/8`. Docker Desktop supports HTTP, HTTPS and, with a Business subscription, SOCKS5 proxies. Some details matter in practice:

- **PAC files** work when their URL is set statically. WPAD, auto-discovery through DHCP or a `wpad.<domain>` DNS name, is not supported, so give the PAC URL explicitly. A web server that hosts it must serve `.pac` as `application/x-ns-proxy-autoconfig`. A PAC file for the Containers proxy must return a proxy for registry hosts, or pulls fail.
- **Authentication**: with **Basic**, Docker Desktop asks for the credentials once and keeps them in the OS credential store; use an `https://` proxy URL so the password is encrypted. **Kerberos and NTLM** need a Business subscription and the `--proxy-enable-kerberosntlm` installer flag, and work on Windows; on Mac they are not supported natively, and the workaround is a local proxy on `localhost`.
- **Tools that talk to the Engine's API directly**, CLI plugins among them, do not use these settings; give them `HTTP_PROXY`, `HTTPS_PROXY` and `NO_PROXY`.
- **Windows containers** use the proxy only with **Use proxy for Windows Docker daemon**.

To see which proxy Docker Desktop chose, read `httpproxy.log`, in `~/Library/Containers/com.docker.docker/Data/log/host` on Mac and `%LOCALAPPDATA%/Docker/log/host/` on Windows. On the Mac in this lesson, with no proxy configured:

```console
$ cd ~/Library/Containers/com.docker.docker/Data/log/host
$ grep -h "will use proxy" httpproxy.log* | tail -2
[2026-03-13T18:08:50.734380000Z] host will use proxy: disabled 
[2026-03-13T18:08:50.734719000Z] Linux will use proxy: disabled 
$ grep -h "registry-1.docker.io" httpproxy.log | tail -3
[2026-09-28T15:11:56.725216000Z] req 120 HTTP CONNECT registry-1.docker.io:443: replying 200 OK
[2026-09-28T15:11:56.729719000Z] req 120 HTTP CONNECT registry-1.docker.io:443: proxying to registry-1.docker.io:443
[2026-09-28T15:12:57.102938000Z] req 120 HTTP CONNECT registry-1.docker.io:443: successful after 1m0.5860555s with 9319 bytes transferred (3 remaining in-progress HTTP requests)
```

- **`host will use proxy: disabled`** and **`Linux will use proxy: disabled`** are the decisions for the host's traffic and for the VM's. With a proxy they read like `host will use proxy: static system http_proxy=http://…:3128 …` for the system proxy, or `app settings …` for a manual one. The log is rotated, so the `.log.N` and dated files hold older decisions.
- **`req 120 HTTP CONNECT registry-1.docker.io:443`** is a pull from Docker Hub passing through the internal proxy: the Engine asked it for a tunnel to the registry, and it connected directly, `proxying to registry-1.docker.io:443`, since no upstream proxy is set.

## VPNs and certificates

VPNs usually just work: the backend makes the containers' connections as an ordinary app on the host, so they follow the host's routes into the VPN. What breaks is an overlap: a VPN that routes `192.168.65.0/24`, or the container subnets, conflicts with Docker Desktop's own; change the **Docker subnet**, or the Engine's `default-address-pools` in `daemon.json`, to something free.

Corporate proxies and registries often use a company's own certificate authority. Docker Desktop builds a bundle of the CAs you trust on the host, from the macOS keychain or the Windows certificate store, and appends it to the Engine's trusted certificates, so a CA the host trusts is trusted for pulls. On a Mac, add one with `security`:

```console
$ security add-trusted-cert -d -r trustRoot -k ~/Library/Keychains/login.keychain ca.crt
```

`-d` adds it to the admin trust settings, `-r trustRoot` trusts it as a root, and `-k` names the keychain, here your own login keychain. With `sudo` and `/Library/Keychains/System.keychain` it applies to all users.

For one registry, put its files in `~/.docker/certs.d/<registry>:<port>/`: `ca.crt` to trust its server certificate, and `client.cert` and `client.key` to authenticate to it with a client certificate. When Docker Desktop starts, it copies `~/.docker/certs.d` to `/etc/docker/certs.d` in the VM. Restart Docker Desktop after any change to the keychain or to that folder. A registry listed in **insecure registries** is never sent a client certificate, and its certificates are ignored. [[registries-and-distribution]] covers registry certificates on Linux.

## SSH agent forwarding

On Mac and Linux, Docker Desktop exposes the host's SSH agent in the VM as `/run/host-services/ssh-auth.sock`. Bind mount it and point `SSH_AUTH_SOCK` at it, and `ssh` and `git` in the container use your keys without copying them:

```console
$ docker run --rm --mount type=bind,src=/run/host-services/ssh-auth.sock,target=/run/host-services/ssh-auth.sock -e SSH_AUTH_SOCK=/run/host-services/ssh-auth.sock --entrypoint sh switchyard-sandbox-docker:e97e7db6e0bb -c 'ssh-add -l; echo "exit $?"'
The agent has no identities.
exit 1
$ docker run --rm --entrypoint sh switchyard-sandbox-docker:e97e7db6e0bb -c 'ssh-add -l; echo "exit $?"'
Could not open a connection to your authentication agent.
exit 2
```

`ssh-add -l` lists the keys the agent holds. With the socket, it reached the Mac's agent, which holds no keys on this Mac: exit code `1`. Without the socket, there is no agent at all: exit code `2`. With keys loaded, the first command lists their fingerprints instead. The `src` is a path in the VM, not on the host, so it needs no file sharing. In Compose:

```yaml
services:
  web:
    image: nginx:alpine
    volumes:
      - type: bind
        source: /run/host-services/ssh-auth.sock
        target: /run/host-services/ssh-auth.sock
    environment:
      - SSH_AUTH_SOCK=/run/host-services/ssh-auth.sock
```

For builds, `RUN --mount=type=ssh` with `docker build --ssh default` is the way, as [[buildkit-builds]] showed; it never puts the socket in a container you run.

```quiz
id: proxy-pull
question: "Pulls fail behind a corporate proxy, while the dashboard and `docker login` work. Which setting do you check first?"
options:
  - text: "The Containers proxy, which every docker pull uses"
    correct: true
  - "The Docker Desktop proxy, which is only used for pulls"
  - "HTTP_PROXY in daemon.json"
  - "The Docker subnet"
explain: "Sign-in and the app use the Docker Desktop proxy; pulls always use the Containers proxy, which falls back to the Docker Desktop proxy only when it is not configured. A PAC file there must return a proxy for registry hosts."
```

```quiz
id: host-net-limits
question: "With host networking enabled on Docker Desktop, which of these does NOT work?"
options:
  - text: "A container binding to the Mac's Wi-Fi IP address"
    correct: true
  - "A container listening on port 8000 that the Mac reaches on localhost:8000"
  - "A container reaching a UDP service on the Mac's localhost"
  - "A container reaching a TCP service on the Mac's localhost"
explain: "Host networking on Docker Desktop works at layer 4 for TCP and UDP in both directions, but a container has no access to the host's interfaces, so it cannot bind to their addresses."
```

```command
id: ssh-agent
question: "On a Mac, run `alpine` with `ssh -T git@github.com`, giving the container the Mac's SSH agent: bind mount Docker Desktop's agent socket to the same path with `-v`, and set `SSH_AUTH_SOCK` with `-e`."
accept:
  - docker run --rm -v /run/host-services/ssh-auth.sock:/run/host-services/ssh-auth.sock -e SSH_AUTH_SOCK=/run/host-services/ssh-auth.sock alpine ssh -T git@github.com
  - docker run --rm -e SSH_AUTH_SOCK=/run/host-services/ssh-auth.sock -v /run/host-services/ssh-auth.sock:/run/host-services/ssh-auth.sock alpine ssh -T git@github.com
  - docker run -v /run/host-services/ssh-auth.sock:/run/host-services/ssh-auth.sock -e SSH_AUTH_SOCK=/run/host-services/ssh-auth.sock alpine ssh -T git@github.com
pattern: '^docker (container )?run (--rm )?(?=.*-v /run/host-services/ssh-auth\.sock:/run/host-services/ssh-auth\.sock )(?=.*-e SSH_AUTH_SOCK=/run/host-services/ssh-auth\.sock ).*alpine ssh -T git@github\.com$'
placeholder: docker run …
```

## Practice

```checklist
id: network-on-your-machine
title: Networking on your machine
intro: "On the machine that runs Docker Desktop, not in the sandbox."
items:
  - id: published
    text: "Publish a port on `127.0.0.1`, and find the process that listens on it with `lsof -nP -iTCP:<port> -sTCP:LISTEN` (or `Get-NetTCPConnection -LocalPort <port>` on Windows)."
  - id: no-route
    text: "Try `curl` on the container's IP address from the host, and read the exit code."
  - id: host-internal
    text: "Start a server on the host bound to 127.0.0.1, and reach it from a container through host.docker.internal."
  - id: proxy
    text: "Open Settings > Resources > Proxies, and read the latest `will use proxy` lines in httpproxy.log."
  - id: subnet
    text: "Check that no VPN or office network you use overlaps 192.168.65.0/24 or 172.17.0.0/16."
  - id: ssh
    text: "On a Mac or Linux, run `ssh-add -l` in a container with and without the agent socket, and compare the exit codes."
```

```mistakes Common mistakes
- **Using `localhost` in a container to reach the host.** It is the container; use `host.docker.internal`.
- **Reaching containers by IP from the host.** There is no route; publish a port.
- **Publishing on every interface by default.** `-p 8080:80` is open to your network; use `-p 127.0.0.1:8080:80` or make localhost the default.
- **Expecting `--network host` to work as on Linux without turning it on.** Enable host networking, sign in, and remember it stops at layer 4.
- **Setting only the Docker Desktop proxy.** Pulls use the Containers proxy when it is configured.
- **Listing a registry as insecure to use a client certificate.** Insecure registries get no client certificate.
- **Letting a VPN overlap 192.168.65.0/24.** Change the Docker subnet.
```
