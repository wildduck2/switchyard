---
id: port-publishing-in-depth
title: Port publishing in depth
summary: "[[containers-from-zero]] published ports and followed the packets. Here the syntax is read completely: every form of `-p` as the CLI parses it, the errors it refuses, the long syntax and what it ignores, SCTP, what `-P` and `EXPOSE` do, IPv6 into an IPv4 container, and who can reach a container on which network."
minutes: 25
objectives:
  - Write every form of `-p`, including IPv6 addresses, random ports, ranges, UDP and SCTP, and read the parser's errors
  - Use the long `published=,target=,protocol=` syntax with `docker run`, knowing that it ignores `host_ip` and `mode`
  - Publish all exposed ports with `-P`, add ports with `--expose`, and combine `-P` with an explicit `-p`
  - Read requested bindings from `HostConfig.PortBindings` and actual ones from `NetworkSettings.Ports` and `docker port`
  - Say which clients reach an unpublished port, and how a container on another network reaches a published one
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
  - title: "go-connections nat.go"
    url: https://github.com/docker/go-connections/blob/v0.8.1/nat/nat.go
    kind: tool
    note: "The parser behind -p: splitParts, ParsePortSpec and its errors."
  - title: "How Container Networking Works: Building a Bridge Network From Scratch"
    url: https://labs.iximiuz.com/tutorials/container-networking-from-scratch
    kind: lab
    note: "Build the veth pairs, bridge and NAT rules by hand to see what -p sets up for you."
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
    kind: reference
    note: "ss -ltnp lists the listening TCP sockets on a host, including the ones Docker publishes."
---

## The syntax of -p

[[containers-from-zero]] published ports one form at a time and followed the packets. This lesson reads the syntax completely, as the CLI parses it.

"By default, for both IPv4 and IPv6, the Docker daemon blocks access to ports that have not been published. Published container ports are mapped to host IP addresses" (from the docs, *Port publishing and mapping*). One `-p` value has up to four parts: `[HOST_IP:][HOST_PORT:]CONTAINER_PORT[/PROTOCOL]`.

The CLI splits it at the colons, from the right:

```go
func splitParts(rawport string) (hostIP, hostPort, containerPort string) {
	parts := strings.Split(rawport, ":")

	switch len(parts) {
	case 1:
		return "", "", parts[0]
	case 2:
		return "", parts[0], parts[1]
	case 3:
		return parts[0], parts[1], parts[2]
	default:
		n := len(parts)
		return strings.Join(parts[:n-2], ":"), parts[n-2], parts[n-1]
	}
}
```

(from the source, `docker/go-connections` `nat/nat.go`, the version the Docker 29.8.1 CLI uses)

- One part: the container port. Two: host port and container port. Three: address, host port, container port.
- More than three: everything before the last two colons is the address, so an IPv6 address works with or without brackets.

| You write | Host side | Container side |
| --- | --- | --- |
| `-p 8080:80` | port 8080 on every address | 80/tcp |
| `-p 127.0.0.1:8080:80` | port 8080 on 127.0.0.1 only | 80/tcp |
| `-p '[::1]:8080:80'` | port 8080 on IPv6 loopback only | 80/tcp |
| `-p 80` | a free port Docker picks, every address | 80/tcp |
| `-p 127.0.0.1::80` | a free port Docker picks, on 127.0.0.1 | 80/tcp |
| `-p 8080-8081:80-81` | 8080 to 80, 8081 to 81 | 80 and 81 |
| `-p 8080-8090:80` | one free port from 8080 to 8090 | 80/tcp |
| `-p 5353:53/udp` | port 5353, UDP | 53/udp |

### Several at once

```console runnable
$ docker run -d --name multi -p 8080-8081:80-81 -p 127.0.0.1::80 -p '[::1]:8082:80' nginx:alpine > /dev/null; docker port multi
80/tcp -> 0.0.0.0:8080
80/tcp -> 127.0.0.1:32781
80/tcp -> [::1]:8082
80/tcp -> [::]:8080
81/tcp -> 0.0.0.0:8081
81/tcp -> [::]:8081
```

- **`0.0.0.0:8080`** and **`[::]:8080`**: no address, so every IPv4 and every IPv6 address.
- **`127.0.0.1:32781`**: the empty host port between two colons, filled from the ephemeral range.
- **`[::1]:8082`**: IPv6 loopback only.
- **`81/tcp -> …:8081`**: the range `8080-8081:80-81` paired the ports in order.
- Port 80 is published three times. A container port can have any number of bindings.

```console runnable
$ docker ps --filter name=multi --format '{{.Ports}}' | tr ',' '\n'
0.0.0.0:8080->80/tcp
 127.0.0.1:32781->80/tcp
 [::]:8080->80/tcp
 [::1]:8082->80/tcp
 0.0.0.0:8081->81/tcp
 [::]:8081->81/tcp
```

`docker ps` joins the same list with commas. (`tr` splits it here.)

```console runnable
$ docker inspect -f '{{json .HostConfig.PortBindings}}' multi; echo; docker inspect -f '{{json .Config.ExposedPorts}}' multi
{"80/tcp":[{"HostIp":"","HostPort":"8080"},{"HostIp":"127.0.0.1","HostPort":""},{"HostIp":"::1","HostPort":"8082"}],"81/tcp":[{"HostIp":"","HostPort":"8081"}]}

{"80/tcp":{},"81/tcp":{}}
```

- **`PortBindings`**: what was asked for. **`"HostIp":""`** for no address, **`"HostPort":""`** for "pick one".
- **`ExposedPorts`**: `{"80/tcp":{},"81/tcp":{}}`. nginx's image exposes only 80; the CLI added 81 because it was published:

```go
	// Add published ports as exposed ports.
	exposedPorts := network.PortSet{}
	for port := range ports {
		p, err := network.ParsePort(string(port))
		if err != nil {
			return nil, err
		}
		exposedPorts[p] = struct{}{}
	}
```

(from the source, `docker/cli` `cli/command/container/opts.go`)

```console runnable
$ ss -ltn | grep -E ':808[0-2] |127.0.0.1:3' | awk '{print $4}' | sort
0.0.0.0:8080
0.0.0.0:8081
127.0.0.1:32781
[::1]:8082
[::]:8080
[::]:8081
```

Six listening sockets, one per binding and address family, each held by `docker-proxy` ([[containers-from-zero]]).

### What the parser refuses

```console runnable
$ for p in 127.0.0.1:5432 8080: 80/xyz 70000:80 8000-8002:80-81 localhost:8080:80 ::1:8083:80; do printf '%-20s ' "$p"; docker create -p "$p" nginx:alpine 2>&1 | head -1 | sed 's/^[0-9a-f]\{64\}$/<created>/'; done
127.0.0.1:5432       docker: invalid hostPort: 127.0.0.1
8080:                docker: no port specified: 8080:<empty>
80/xyz               docker: invalid proto: xyz
70000:80             docker: invalid hostPort: 70000
8000-8002:80-81      docker: invalid ranges specified for container and host Ports: 80-81 and 8000-8002
localhost:8080:80    docker: invalid IP address: localhost
::1:8083:80          <created>
```

- **`invalid hostPort: 127.0.0.1`**: two parts are host port and container port, so the address was read as a port. Write `127.0.0.1::5432` for "this address, any port".
- **`no port specified: 8080:<empty>`**.
- **`invalid proto: xyz`**: only `tcp`, `udp` and `sctp` are accepted.
- **`invalid hostPort: 70000`**: ports are 16-bit numbers.
- **`invalid ranges specified …`**: two ranges must have the same length. A host range with a single container port is allowed; it is the "pick one from these" form.
- **`invalid IP address: localhost`**: the address must be an IP, not a name.
- **`<created>`** for `::1:8083:80`: accepted without brackets.

```console runnable
$ docker ps -aq --filter status=created | wc -l; docker rm -v $(docker ps -aq --filter status=created) > /dev/null; docker create --name v6 -p ::1:8083:80 nginx:alpine > /dev/null; docker inspect -f '{{json .HostConfig.PortBindings}}' v6; docker rm -v v6 > /dev/null
1
{"80/tcp":[{"HostIp":"::1","HostPort":"8083"}]}
```

**`"HostIp":"::1"`**: the brackets are optional; the CLI strips them anyway.

The checks, in order:

```go
	proto = strings.ToLower(proto)
	if err := validateProto(proto); err != nil {
		return nil, err
	}

	if ip != "" && ip[0] == '[' {
		// Strip [] from IPV6 addresses
		rawIP, _, err := net.SplitHostPort(ip + ":")
		if err != nil {
			return nil, fmt.Errorf("invalid IP address %v: %w", ip, err)
		}
		ip = rawIP
	}
	if ip != "" && net.ParseIP(ip) == nil {
		return nil, errors.New("invalid IP address: " + ip)
	}

	startPort, endPort, err := parsePortRange(containerPort)
	if err != nil {
		return nil, errors.New("invalid containerPort: " + containerPort)
	}

	var startHostPort, endHostPort int
	if hostPort != "" {
		startHostPort, endHostPort, err = parsePortRange(hostPort)
		if err != nil {
			return nil, errors.New("invalid hostPort: " + hostPort)
		}
		if (endPort - startPort) != (endHostPort - startHostPort) {
			// Allow host port range iff containerPort is not a range.
			// In this case, use the host port range as the dynamic
			// host port range to allocate into.
			if endPort != startPort {
				return nil, fmt.Errorf("invalid ranges specified for container and host Ports: %s and %s", containerPort, hostPort)
			}
		}
	}
```

### The long syntax

`-p` also takes `name=value` pairs, the syntax of services and Compose:

```go
func convertToStandardNotation(ports []string) ([]string, error) {
	optsList := []string{}
	for _, publish := range ports {
		if strings.Contains(publish, "=") {
			params := map[string]string{"protocol": "tcp"}
			for param := range strings.SplitSeq(publish, ",") {
				k, v, ok := strings.Cut(param, "=")
				if !ok || k == "" {
					return optsList, fmt.Errorf("invalid publish opts format (should be name=value but got '%s')", param)
				}
				params[k] = v
			}
			optsList = append(optsList, fmt.Sprintf("%s:%s/%s", params["published"], params["target"], params["protocol"]))
		} else {
			optsList = append(optsList, publish)
		}
	}
```

Only `published`, `target` and `protocol` are read; the result is rebuilt into the short form.

```console runnable
$ docker run -d --name long1 -p published=8083,target=80 nginx:alpine > /dev/null; docker port long1; docker run -d --name long2 -p published=8084,target=80,host_ip=127.0.0.1,mode=host nginx:alpine > /dev/null; docker port long2; docker run -d --name long3 -p target=80,protocol=udp nginx:alpine > /dev/null; docker port long3
80/tcp -> 0.0.0.0:8083
80/tcp -> [::]:8083
80/tcp -> 0.0.0.0:8084
80/tcp -> [::]:8084
80/udp -> 0.0.0.0:32772
80/udp -> [::]:32772
```

- **`0.0.0.0:8083`**: `published=8083,target=80`.
- **`0.0.0.0:8084`** for `host_ip=127.0.0.1,mode=host`: both keys were ignored without a word. The port is open on every address, not loopback. Use the short form for an address.
- **`80/udp -> 0.0.0.0:32772`**: no `published`, so `:80/udp`, a random port.

```console runnable
$ docker run --rm -p target nginx:alpine true; echo "exit $?"
docker: invalid containerPort: target

Run 'docker run --help' for more information
exit 125
```

**`invalid containerPort: target`**: a key without `=` is read as the short form.

### SCTP

The CLI docs: "You can also specify udp and sctp ports."

```console runnable
$ docker run -d --name sctp -p 8085:9/sctp busybox sleep 1d > /dev/null; docker port sctp; sudo ss -lnp -A sctp 2>/dev/null | grep -c 8085
9/sctp -> 0.0.0.0:8085
9/sctp -> [::]:8085
2
```

**`9/sctp`**, and **`2`** listening SCTP sockets for port 8085, one per address family.

```quiz
id: p-forms
question: Which option publishes container port 5432 on a port Docker chooses, reachable only from the host itself?
options:
  - text: "`-p 5432`"
    why: "That picks a port, but on every address."
  - text: "`-p 127.0.0.1::5432`"
    correct: true
  - text: "`-p 127.0.0.1:5432`"
    why: "Two parts are HOST_PORT:CONTAINER_PORT, so the CLI refuses it: `invalid hostPort: 127.0.0.1`."
  - text: "`-p published=,target=5432,host_ip=127.0.0.1`"
    why: "`docker run` ignores `host_ip` in the long syntax; the port would be open on every address."
explain: An empty host port between the two colons means "pick one for me" on the given address.
```

## -P, EXPOSE and --expose

An image can declare the ports its software listens on with `EXPOSE` ([[writing-dockerfiles]]). That declaration publishes nothing and opens nothing. `-P` reads it: "The -P, or --publish-all, flag publishes all the exposed ports to the host. Docker binds each exposed port to a random port on the host" (from the docs).

"The -P flag only publishes port numbers that are explicitly flagged as exposed, either using the Dockerfile EXPOSE instruction or the --expose flag for the docker run command" (from the docs). `--expose` takes a port or a range, with an optional protocol:

```console runnable
$ docker run -d --name ex --expose 7000-7002 --expose 53/udp -P nginx:alpine > /dev/null; docker port ex | sort -t/ -k1n | grep -v '\[::\]'
53/udp -> 0.0.0.0:32773
80/tcp -> 0.0.0.0:32780
7000/tcp -> 0.0.0.0:32782
7001/tcp -> 0.0.0.0:32783
7002/tcp -> 0.0.0.0:32784
```

- **`53/udp`**, **`80/tcp`** (from the image) and **`7000/tcp`** to **`7002/tcp`** (the range): every exposed port, each on its own random port.
- The numbers are not consecutive. Docker picks a free port in the range each time; other containers used the rest.

```console runnable
$ docker run -d --name both -P -p 8086:80 --expose 9000 nginx:alpine > /dev/null; docker port both | grep -v '\[::\]'; docker inspect -f '{{.HostConfig.PublishAllPorts}} {{json .HostConfig.PortBindings}}' both
80/tcp -> 0.0.0.0:8086
9000/tcp -> 0.0.0.0:32785
true {"80/tcp":[{"HostIp":"","HostPort":"8086"}]}
```

- **`80/tcp -> 0.0.0.0:8086`**: the explicit `-p` wins for port 80.
- **`9000/tcp -> 0.0.0.0:32785`**: `-P` published the rest.
- **`true {"80/tcp":…}`**: `PublishAllPorts` is a flag on the container; the random ports are not in `PortBindings`.

```console runnable
$ docker run -d --name bb -P busybox sleep 1d > /dev/null; docker inspect -f '{{json .Config.ExposedPorts}}' bb; docker port bb | wc -l
null
0
```

**`null`** and **`0`**: busybox exposes nothing, so `-P` publishes nothing.

```quiz
id: expose-meaning
question: An image has `EXPOSE 8080`. You run it with `docker run -d myapp` and no other options. Can you reach port 8080 from another machine?
options:
  - text: Yes, EXPOSE publishes the port
    why: "It is a declaration in the image; only `-p` or `-P` publish."
  - text: Yes, but only on 127.0.0.1
    why: "Nothing is bound on the host at all."
  - text: No, nothing is published without `-p` or `-P`
    correct: true
  - text: "Only after `docker port myapp 8080`"
    why: "`docker port` only reads the mappings."
explain: "EXPOSE is metadata that `-P` uses, as busybox's `null` showed from the other side."
```

## What you asked for, and what you got

- `.HostConfig.PortBindings`: what you asked for.
- `.NetworkSettings.Ports`: what you got, with the real port numbers. `docker port` prints the same.

```console runnable
$ docker create --name later -p 8087:80 -p 127.0.0.1::80 nginx:alpine > /dev/null; docker port later | wc -l; docker inspect -f '{{json .NetworkSettings.Ports}}' later; docker start later > /dev/null; docker inspect -f '{{json .NetworkSettings.Ports}}' later
0
{}
{"80/tcp":[{"HostIp":"0.0.0.0","HostPort":"8087"},{"HostIp":"::","HostPort":"8087"},{"HostIp":"127.0.0.1","HostPort":"32786"}]}
```

- **`0`** and **`{}`** for a created container: nothing is bound until it starts.
- After `docker start`: **`"HostPort":"8087"`** for both address families, and **`"HostPort":"32786"`** for the one Docker picked.

Random ports are picked again at every start, so scripts should look the port up each time ([[containers-from-zero]]).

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

## IPv6 into an IPv4 container

"Ports on the host's IPv6 addresses will map to the container's IPv4 address if no host IP is given in a port mapping, the bridge network is IPv4-only, and --userland-proxy=true (default)" (from the docs).

```console runnable
$ curl -s -m 3 'http://[::1]:8082/' | grep '<title>'; docker network inspect -f 'EnableIPv6={{.EnableIPv6}}' bridge; sudo ss -ltnp | grep ':8082 ' | grep -o 'docker-proxy' | head -1
<title>Welcome to nginx!</title>
EnableIPv6=false
docker-proxy
```

- **`Welcome to nginx!`** through `[::1]:8082`.
- **`EnableIPv6=false`**: the default bridge has no IPv6, so the container has none.
- **`docker-proxy`** holds the socket: it accepts the IPv6 connection and opens a new IPv4 one to the container. That is why the third condition is the userland proxy. [[advanced-networking]] turns it off and gives networks IPv6.

## Who can reach a container

"When you create or run a container using docker create or docker run, all ports of containers on bridge networks are accessible from the Docker host and other containers connected to the same network. Ports are not accessible from outside the host or, with the default configuration, from containers in other networks" (from the docs).

```console runnable
$ ip=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' bb); echo "bb is $ip"; ipm=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' multi); docker exec bb wget -qO- -T 3 http://$ipm/ | grep '<title>'
bb is 172.17.0.9
<title>Welcome to nginx!</title>
```

From `bb`, on the same default bridge: **`Welcome to nginx!`** straight from `multi`'s address, port 80, nothing published needed.

"Use the --publish or -p flag to make a port available outside the host, and to containers in other bridge networks" (from the docs):

```console runnable
$ docker network create other > /dev/null; gw=$(docker network inspect -f '{{(index .IPAM.Config 0).Gateway}}' other); ipm=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' multi); docker run --rm --network other busybox sh -c "wget -qO- -T 3 http://$ipm/ | grep '<title>'; echo \"direct: exit \$?\"; wget -qO- -T 3 http://$gw:8080/ | grep '<title>'; echo \"via $gw:8080: exit \$?\""
wget: download timed out
direct: exit 1
<title>Welcome to nginx!</title>
via 172.18.0.1:8080: exit 0
```

- **`download timed out`**, **`direct: exit 1`**: from a container on another network, `multi`'s own address is blocked.
- **`via 172.18.0.1:8080: exit 0`**: the published port, through the host's address on that network (its gateway), works.

The Docker host itself reaches any container on a bridge by its IP, published or not ([[containers-from-zero]]). On Docker Desktop that host is a virtual machine: published ports are forwarded to your Mac or Windows machine, but by default container IPs are not reachable from it ([[docker-desktop]]).

```warning Published ports and host firewalls
"If you don't specify an IP address (i.e., -p 80:80 instead of -p 127.0.0.1:80:80) when publishing a container's ports, Docker publishes the port on all interfaces (address 0.0.0.0) by default. These ports are externally accessible. This also applies if you configured UFW to block this specific port, as Docker manages its own iptables rules" (from the docs). [[advanced-networking]] shows the rules and the `DOCKER-USER` chain.
```

```quiz
id: host-reach
question: "Container `api` runs a web server on port 80 on the default bridge and publishes `-p 8080:80`. Container `job` runs on a user-defined network `jobs`. Which address works from `job`?"
options:
  - text: "`api`'s own IP address, port 80"
    why: "Direct access between different bridge networks is blocked, as `direct: exit 1` showed."
  - text: "The `jobs` network's gateway address, port 8080"
    correct: true
  - text: "`localhost:8080`"
    why: "Inside `job`, `localhost` is `job` itself."
  - text: None, containers on different networks can never talk
    why: "Published ports are reachable through host addresses."
explain: "Publishing makes a port available \"to containers in other bridge networks\" through the host's addresses, and the gateway of `jobs` is one of them. Or connect `job` to the same network ([[networking]])."
```

```mistakes Common mistakes
- **`-p 127.0.0.1:8080`.** Two parts are always HOST_PORT:CONTAINER_PORT. Write `127.0.0.1:8080:8080`, or `127.0.0.1::8080` for any port.
- **`host_ip=` in `docker run -p`'s long syntax.** It is ignored, and the port opens on every address.
- **Treating `EXPOSE` as publishing.** It is a note in the image that `-P` reads.
- **Hard-coding a random port.** Look it up with `docker port` after each start.
- **Reading `PortBindings` for the actual port.** It is what was requested: empty for random ports, and nothing for `-P`.
- **Publishing every port "just in case".** Publish what outside clients need, and bind to `127.0.0.1` when only the host needs it.
```

## Practice

```task
id: pub-all
title: Publish everything the container exposes
goal: "Run `nginx:alpine` in the background as `pub-all`, exposing ports **9000 to 9001** in addition to the image's port 80, and publishing **all** of them with a single flag. Then find the host port Docker chose for 80 and fetch the page from it."
hints:
  - "`--expose` takes a range. `-P` is a capital letter."
  - "`docker port pub-all 80/tcp` shows the mapping."
checks:
  - name: pub-all publishes all exposed ports
    run: docker inspect -f '{{.HostConfig.PublishAllPorts}} {{.State.Running}}' pub-all
    expect: true true
  - name: Three ports are published on IPv4
    run: docker port pub-all | grep -c '0.0.0.0'
    expect: "3"
  - name: nginx answers on the chosen port
    run: |
      port=$(docker port pub-all 80/tcp | head -1 | awk -F: '{print $NF}')
      wget -qO- "localhost:$port" | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
solution: |
  docker run -d --name pub-all --expose 9000-9001 -P nginx:alpine
  docker port pub-all 80/tcp
```

```task
id: local-only
title: Loopback only, on a fixed port
goal: Run `nginx:alpine` in the background as `local-only`, reachable on host port **8082** of the IPv4 loopback address only.
checks:
  - name: The binding asks for 127.0.0.1:8082
    run: docker inspect -f '{{(index (index .HostConfig.PortBindings "80/tcp") 0).HostIp}}:{{(index (index .HostConfig.PortBindings "80/tcp") 0).HostPort}}' local-only
    expect: 127.0.0.1:8082
  - name: Only one binding exists
    run: docker port local-only
    expect: 80/tcp -> 127.0.0.1:8082
  - name: nginx answers on 127.0.0.1:8082
    run: wget -qO- 127.0.0.1:8082 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
solution: docker run -d --name local-only -p 127.0.0.1:8082:80 nginx:alpine
```

```task
id: no-publish
title: Reach it without publishing
goal: |
  Run `nginx:alpine` in the background as `hidden`, **without publishing any port**. Find its IP address with `docker inspect`, fetch its home page from your shell, and save the page to `~/lab/m02/hidden.html`.
hints:
  - "`docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' hidden` prints the IP."
  - "`curl -s http://IP/ > ~/lab/m02/hidden.html`, after `mkdir -p ~/lab/m02`."
checks:
  - name: hidden is running and publishes nothing
    run: echo "$(docker inspect -f '{{.State.Running}}' hidden) $(docker port hidden | wc -l)"
    expect: true 0
  - name: The saved page is nginx's
    run: grep -c '<title>Welcome to nginx!</title>' /home/learner/lab/m02/hidden.html
    expect: "1"
solution: |
  docker run -d --name hidden nginx:alpine
  ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' hidden)
  mkdir -p /home/learner/lab/m02
  # nginx is a second or so behind `docker run -d` returning. Fetching too early writes an
  # empty file, and the saved page is then wrong with nothing to retry - so wait for a body.
  for i in $(seq 20); do
    curl -sf "http://$ip/" > /home/learner/lab/m02/hidden.html && [ -s /home/learner/lab/m02/hidden.html ] && break
    sleep 1
  done
```
