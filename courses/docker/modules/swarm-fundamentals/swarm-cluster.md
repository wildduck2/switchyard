---
id: swarm-cluster
title: Build a swarm
summary: "Everything so far ran on one Docker Engine, and if that machine dies, so does the app. Swarm mode, built into every Engine, joins several of them into one cluster that keeps services running across machines. Build a three-node swarm with one manager and two workers, and read everything the init creates: the address it advertises, the networks and ports, the state on disk, the certificates of the swarm's own CA, and the join tokens with their two parts. Then rotate a token, and remove a node that left."
minutes: 35
objectives:
  - Explain what an orchestrator adds to a single Engine, and size managers for a quorum
  - Create a swarm with `docker swarm init`, and know how the address it advertises is chosen and when `--advertise-addr` is needed
  - Separate the address a manager advertises from the one it binds with `--listen-addr`, and know where the advertised port comes from and when a worker's listen address starts to matter
  - Read what swarm mode creates on a manager, from the `docker info` settings and the ingress and docker_gwbridge networks to ports 2377, 7946 and 4789, the state in /var/lib/docker/swarm and the node certificates
  - Explain the two parts of a join token, join workers with it, and rotate it
  - List and inspect nodes, and leave a swarm and remove the nodes that left
sources:
  - title: "Swarm mode overview"
    url: https://docs.docker.com/engine/swarm/
  - title: "Swarm mode key concepts"
    url: https://docs.docker.com/engine/swarm/key-concepts/
  - title: "How nodes work"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/nodes/
  - title: "Create a swarm"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/create-swarm/
  - title: "Manage swarm security with public key infrastructure (PKI)"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/pki/
  - title: "docker swarm init"
    url: https://docs.docker.com/reference/cli/docker/swarm/init/
  - title: "docker swarm join-token"
    url: https://docs.docker.com/reference/cli/docker/swarm/join-token/
  - title: "docker node rm"
    url: https://docs.docker.com/reference/cli/docker/node/rm/
resources:
  - title: "Administer and maintain a swarm"
    url: https://docs.docker.com/engine/swarm/admin_guide/
    kind: docs
    note: "Manager counts, quorum, backups and disaster recovery, for when the swarm is real."
  - title: "Raft consensus"
    url: https://raft.github.io/
    kind: reference
    note: "An interactive explanation of how managers agree on the cluster state."
  - title: "SwarmKit"
    url: https://github.com/moby/swarmkit
    kind: tool
    note: "The orchestration library swarm mode is built from: the CA, the dispatcher, the scheduler and the orchestrators."
  - title: "moby: daemon/cluster/listen_addr_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/cluster/listen_addr_linux.go
    kind: reference
    note: "How the daemon picks the address to advertise when you give none."
---

## One engine is one point of failure

Every container so far ran on one Engine. If that machine reboots, crashes or fills its disk, the app is gone, and nothing starts it anywhere else. An **orchestrator** runs your workload across a group of machines and keeps it the way you described it:

- **Desired state.** You say "three copies of this image, on port 8080", and it makes that true and keeps it true.
- **Scheduling.** It picks which machine runs each copy.
- **Self-healing.** When a container or a whole machine dies, it starts replacements elsewhere.

**Swarm mode** is Docker's own orchestrator. It is part of every Docker Engine, built from the [SwarmKit](https://github.com/moby/swarmkit) library, with nothing extra to install. Kubernetes does the same job with more machinery ([[docker-to-kubernetes]]). Swarm mode is the shortest path to the ideas, and it runs real production clusters.

```diagram swarm-cluster
The docker CLI talks to a manager; managers keep the state and hand tasks to every node.
```

## Managers and workers

A swarm is a set of **nodes**, each a Docker Engine in swarm mode:

- **Managers** keep the cluster state, accept `docker service` and `docker node` commands, and schedule work. They agree on the state with the **Raft** consensus algorithm, and one of them is the **leader**, the one that writes.
- **Workers** run the containers they are given, and nothing else. Managers run containers too, unless you tell them not to ([[swarm-operations]]).

Raft needs a majority of the managers, a **quorum**, to change anything. With `N` managers the swarm survives `(N-1)/2` of them failing:

| Managers | Majority | Survives losing |
| --- | --- | --- |
| 1 | 1 | none: fine for learning, not for production |
| 3 | 2 | 1 |
| 4 | 3 | 1 |
| 5 | 3 | 2 |
| 7 | 4 | 3 |

An even number buys nothing (from the docs):

> An odd number of managers is recommended, because the next even number does not make the quorum easier to keep. For instance, whether you have 3 or 4 managers, you can still only lose 1 manager and maintain the quorum.

> Docker recommends a maximum of seven manager nodes for a swarm.

More managers mean more machines that must agree on every write, which slows every change down. And losing the quorum does not stop your app (from the docs): "swarm tasks on existing worker nodes continue to run. However, swarm nodes cannot be added, updated, or removed, and new or existing tasks cannot be started, stopped, moved, or updated."

```quiz
id: quorum
question: A swarm has 3 managers. How many can fail before the swarm can no longer change its state?
options:
  - text: One; losing a second leaves no majority
    correct: true
  - text: None
    why: "Two of three is still a majority."
  - text: Two
    why: "One of three is not a majority."
  - text: All three, because the workers take over
    why: "Workers never vote; they only run tasks."
explain: Two of three is a majority. With one left, running containers keep running, but nothing can be scheduled or changed until a majority is back.
```

## Create the swarm

This lesson's sandbox has three nodes, `node1`, `node2` and `node3`, each a separate Engine with its own terminal tab. They share one network, reach each other by name, and log in to each other with `ssh`, the way you would administer real servers. Everything below runs on node1 unless it says otherwise.

Before anything, node1 is a plain Engine:

```console runnable
$ docker info -f '{{.Swarm.LocalNodeState}}'; docker network ls --format '{{.Name}} {{.Driver}} {{.Scope}}'
inactive
bridge bridge local
host host local
none null local
```

- **`inactive`**: `.Swarm.LocalNodeState` from `docker info`. The other values are `pending` (joining), `active`, `error` and `locked`.
- Three networks, all `local`: the default ones from [[networking]].

### Which address?

The other nodes must reach a manager at an address it **advertises**. `docker swarm init` picks one by itself only when there is exactly one candidate:

```console runnable
$ ip -4 -o addr show eth0 | awk "{print \$2, \$4}"; ip addr add 10.99.0.1/24 dev eth0; docker swarm init; ip addr del 10.99.0.1/24 dev eth0
eth0 172.19.0.3/16
Error response from daemon: could not choose an IP address to advertise since this system has multiple addresses on interface eth0 (172.19.0.3 and 10.99.0.1) - specify one with --advertise-addr
```

- **`eth0 172.19.0.3/16`**: node1's one address, on the sandbox network.
- After `ip addr add` gives eth0 a second one, **`could not choose an IP address to advertise since this system has multiple addresses on interface eth0 (172.19.0.3 and 10.99.0.1) - specify one with --advertise-addr`**, and nothing is created. `ip addr del` takes the extra address away again.

The daemon looks at every interface (from the source, moby `daemon/cluster/listen_addr_linux.go`):

```go
	for _, intf := range interfaces {
		// Skip non device or inactive interfaces
		if intf.Type() != "device" || intf.Attrs().Flags&net.FlagUp == 0 {
			continue
		}

		addrs, err := nlwrap.AddrList(intf, netlink.FAMILY_ALL)
		if err != nil {
			continue
		}
```

```go
	if systemAddr == nil {
		if !deviceFound {
			// If no non-loopback device type interface is found,
			// fall back to the regular auto-detection mechanism.
			// This is to cover the case where docker is running
			// inside a container (eths are in fact veths).
			return c.resolveSystemAddrViaSubnetCheck()
		}
		return nil, errNoIP
	}
```

- It considers only up interfaces of type `device` (physical ones), and only global unicast addresses: loopback and link-local ones such as `fe80::` are skipped.
- One interface with one IPv4 and one IPv6 address is fine: IPv4 wins. Two IPv4 addresses, on one interface or on two, is the error above.
- The sandbox nodes are containers, so their `eth0` is a `veth`, not a `device`. With no device found, the daemon falls back to a second search over every interface that skips the subnets Docker itself manages, such as `docker0`'s `172.17.0.0/16`.

On a real server with two network cards, a VPN or a second address, you always pass `--advertise-addr`, with an address or an interface name: `--advertise-addr 192.168.1.10` or `--advertise-addr eth1`.

### The other address: `--listen-addr`

`--advertise-addr` is the address the *other* nodes are told to use. `--listen-addr` is the one the
manager actually binds. They are separate flags with separate defaults:

```console runnable
$ docker swarm init --help | grep -A2 -- '--listen-addr'
      --listen-addr node-addr                  Listen address (format:
                                               "<ip|interface>[:port]")
                                               (default 0.0.0.0:2377)
```

Left alone it binds every address on port 2377:

```console runnable
$ docker swarm init --advertise-addr 172.19.0.3
$ netstat -ltn | grep 2377
tcp        0      0 :::2377                 :::*                    LISTEN
$ docker node inspect self -f '{{.ManagerStatus.Addr}}'
172.19.0.3:2377
```

Narrow it and the two part company. This manager binds loopback only, and goes on advertising the
address other nodes are told to reach:

```console runnable
$ docker swarm init --advertise-addr 172.19.0.3 --listen-addr 127.0.0.1:2377
$ netstat -ltn | grep 2377
tcp        0      0 127.0.0.1:2377          0.0.0.0:*               LISTEN
$ docker node inspect self -f '{{.ManagerStatus.Addr}}'
172.19.0.3:2377
```

Nothing complains. A one-node swarm works perfectly, and every join from another machine fails:
`172.19.0.3:2377` is where they knock, `127.0.0.1:2377` is where the manager listens. The ports can
disagree in the same quiet way:

```console runnable
$ docker swarm init --advertise-addr 172.19.0.3:2377 --listen-addr 172.19.0.3:7777
$ netstat -ltn | grep -E '2377|7777'
tcp        0      0 172.19.0.3:7777         0.0.0.0:*               LISTEN
$ docker node inspect self -f '{{.ManagerStatus.Addr}}'
172.19.0.3:2377
```

An interface name works here too, and resolves to that interface's address:

```console runnable
$ docker swarm init --advertise-addr 172.19.0.3 --listen-addr eth0
$ netstat -ltn | grep 2377
tcp        0      0 172.19.0.3:2377         0.0.0.0:*               LISTEN
```

Where the advertised **port** comes from is worth pinning down, because it is not simply always
2377. Give `--advertise-addr` a port and that port is advertised; leave the port off and it is
taken from `--listen-addr`. The runs above agree: a bare `--advertise-addr 172.19.0.3` with the
default listen address advertised `:2377`, and so did the same flag against
`--listen-addr 127.0.0.1:2377`, while an explicit `--advertise-addr 172.19.0.3:2377` kept `:2377`
even though the manager was listening on `7777`.

The refusals split the CLI from the daemon, as they do elsewhere:

```console runnable
$ docker swarm init --advertise-addr 172.19.0.3 --listen-addr 1.2.3.4:2377; echo "exit=$?"
Error response from daemon: manager stopped: failed to listen on remote API address: listen tcp 1.2.3.4:2377: bind: cannot assign requested address
exit=1
$ docker swarm init --advertise-addr 172.19.0.3 --listen-addr nosuchif; echo "exit=$?"
Error response from daemon: listen address must be an IP address or network interface (with optional port number)
exit=1
$ docker swarm init --advertise-addr 172.19.0.3 --listen-addr 172.19.0.3:notaport; echo "exit=$?"
invalid argument "172.19.0.3:notaport" for "--listen-addr" flag: parse "tcp://172.19.0.3:notaport": invalid port ":notaport" after host
exit=125
```

An address that is not on the machine reaches the daemon, which tries to bind it and fails with the
kernel's own `cannot assign requested address`, exit **1**. A port that is not a number never
leaves the CLI: exit **125**.

#### A worker's listen address waits for a promotion

`docker swarm join` takes `--listen-addr` as well, and on a worker it does nothing whatsoever -
until the day that worker becomes a manager:

```console runnable
$ docker swarm join --advertise-addr 172.19.0.4 --listen-addr 172.19.0.4:7777 --token <worker-token> 172.19.0.3:2377
This node joined a swarm as a worker.
$ netstat -ltn | grep -E '2377|7777'
$ docker node promote node2
Node node2 promoted to a manager in the swarm.
$ netstat -ltn | grep -E '2377|7777'
tcp        0      0 172.19.0.4:7777         0.0.0.0:*               LISTEN
$ docker node inspect node2 -f '{{.ManagerStatus.Addr}}'
172.19.0.4:7777
```

The first `grep` prints nothing: a worker listens on neither port. The address it was handed at
join time is stored and applied the moment it is promoted - and since its `--advertise-addr`
carried no port, the advertised port is the listen address's `7777`, which is the rule above seen
from the other side.

### docker swarm init

```console runnable
$ docker swarm init
Swarm initialized: current node (wdzd095w2d6vgogcelf412www) is now a manager.

To add a worker to this swarm, run the following command:

    docker swarm join --token SWMTKN-1-2d2pvp…-6zyb… 172.19.0.3:2377

To add a manager to this swarm, run 'docker swarm join-token manager' and follow the instructions.
```

- **`current node (wdzd095w2d6vgogcelf412www)`**: node1's **node ID**, 25 random characters, the name the swarm uses for it.
- **`is now a manager`**: the first manager, and with no other, the leader.
- **`docker swarm join --token SWMTKN-1-2d2pvp…-6zyb… 172.19.0.3:2377`**: the command another Engine runs to join as a worker. Tokens are shortened in this lesson: a join token is a password. `172.19.0.3:2377` is the advertised address and the management port.
- **`docker swarm join-token manager`**: the command that prints the other token, the one that makes managers.

Running it again changes nothing:

```console runnable
$ docker swarm init
Error response from daemon: This node is already part of a swarm. Use "docker swarm leave" to leave this swarm and join another one.
```

### What the node is now

```console runnable
$ docker info 2>/dev/null | sed -n '/^ Swarm:/,/^ Runtimes:/p' | sed '$d'
 Swarm: active
  NodeID: wdzd095w2d6vgogcelf412www
  Is Manager: true
  ClusterID: ze5kdobmukpu6he42k4ndcmpq
  Managers: 1
  Nodes: 1
  Data Path Port: 4789
  Orchestration:
   Task History Retention Limit: 5
  Raft:
   Snapshot Interval: 10000
   Number of Old Snapshots to Retain: 0
   Heartbeat Tick: 1
   Election Tick: 10
  Dispatcher:
   Heartbeat Period: 5 seconds
  CA Configuration:
   Expiry Duration: 3 months
   Force Rotate: 0
  Autolock Managers: false
  Root Rotation In Progress: false
  Node Address: 172.19.0.3
  Manager Addresses:
   172.19.0.3:2377
```

- **`Swarm: active`**, **`Is Manager: true`**, and the **`NodeID`** from the init.
- **`ClusterID: ze5kdobmukpu6he42k4ndcmpq`**: the swarm's own ID. Every node of this swarm carries it in its certificate, below.
- **`Managers: 1`**, **`Nodes: 1`**: counts that only a manager shows.
- **`Data Path Port: 4789`**: the UDP port overlay networks use between nodes (*The routing mesh and overlay networks*, later in this module). `--data-path-port` at init changes it.
- **`Task History Retention Limit: 5`**: how many old tasks the swarm keeps per slot, which is the history `docker service ps` shows (*Services, tasks and scaling*).
- **`Raft:`** the consensus settings: a snapshot of the state every **10000** log entries, **0** old snapshots kept, a heartbeat every **1** tick and an election after **10** ticks without one.
- **`Dispatcher: Heartbeat Period: 5 seconds`**: how often every node reports to the managers. A node silent for three periods is marked down, as you will see.
- **`CA Configuration: Expiry Duration: 3 months`**: how long node certificates last; **`Force Rotate: 0`** counts forced rotations.
- **`Autolock Managers: false`**: whether managers need a key to start ([[swarm-operations]]).
- **`Node Address`** and **`Manager Addresses`**: this node's address, and every manager's address with its port.

Most of these are flags of `docker swarm init` and can change later with `docker swarm update`: `--task-history-limit`, `--snapshot-interval`, `--max-snapshots`, `--dispatcher-heartbeat`, `--cert-expiry`, `--autolock`.

The init also created two networks and opened three ports:

```console runnable
$ docker network ls --format '{{.Name}} {{.Driver}} {{.Scope}}'; docker network inspect ingress -f '{{json .IPAM.Config}} ingress={{.Ingress}}'; docker network inspect docker_gwbridge -f '{{json .IPAM.Config}} {{json .Options}}'
bridge bridge local
docker_gwbridge bridge local
host host local
ingress overlay swarm
none null local
[{"Subnet":"10.0.0.0/24","Gateway":"10.0.0.1"}] ingress=true
[{"Subnet":"172.18.0.0/16","Gateway":"172.18.0.1"}] {"com.docker.network.bridge.enable_icc":"false","com.docker.network.bridge.enable_ip_masquerade":"true","com.docker.network.bridge.name":"docker_gwbridge"}
```

- **`ingress overlay swarm`**: an **overlay** network, spanning every node, with **`10.0.0.0/24`**. It carries published ports, the routing mesh. **`ingress=true`** marks it as that network; a swarm has at most one.
- **`docker_gwbridge bridge local`**: a bridge on each node, **`172.18.0.0/16`**, that connects containers on overlay networks to the outside world. **`enable_icc":"false"`**: containers on it cannot talk to each other through it, only out.
- **`swarm`** scope: the managers own the network and its subnet, and each node gets it when it runs a task attached to it. Every node gets `ingress`.

```console runnable
$ ss -ltnu | awk 'NR==1 || /:2377 |:7946 |:4789 /'
Netid State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
udp   UNCONN 0      0            0.0.0.0:4789       0.0.0.0:*
udp   UNCONN 0      0                  *:7946             *:*
tcp   LISTEN 0      4096               *:7946             *:*
tcp   LISTEN 0      4096               *:2377             *:*
```

- **`tcp *:2377`**: cluster management, the managers' API. Only managers listen on it.
- **`tcp *:7946`** and **`udp *:7946`**: the gossip between nodes, about who is alive and which networks they have.
- **`udp 0.0.0.0:4789`**: VXLAN, the overlay network traffic itself. `ss -p` shows no process for it: the kernel's VXLAN driver owns the socket, not `dockerd`.

On real machines, open these four between the nodes, and nowhere else.

### The state on disk

Everything swarm mode keeps lives under `/var/lib/docker/swarm`:

```console runnable
$ cd /var/lib/docker/swarm; ls -F . certificates raft; cat state.json; echo; cat docker-state.json; echo
.:
certificates/
docker-state.json
raft/
state.json
worker/

certificates:
swarm-node.crt
swarm-node.key
swarm-root-ca.crt

raft:
snap-v3-encrypted/
wal-v3-encrypted/
[{"node_id":"wdzd095w2d6vgogcelf412www","addr":"172.19.0.3:2377"}]
{"LocalAddr":"172.19.0.3","RemoteAddr":"","ListenAddr":"0.0.0.0:2377","AdvertiseAddr":"172.19.0.3:2377","DataPathAddr":"","DefaultAddressPool":[],"SubnetSize":24,"DataPathPort":4789,"JoinInProgress":false}
```

- **`certificates/`**: the node's certificate and key, and the swarm's root CA certificate.
- **`raft/`**: the Raft log (`wal-v3-encrypted`) and snapshots (`snap-v3-encrypted`), the whole cluster state. Only managers have it. Both are encrypted with a key the manager keeps; with `--autolock`, a key you keep instead.
- **`worker/`**: the tasks this node runs, in `tasks.db`.
- **`state.json`**: the managers this node knows, with their addresses: **`[{"node_id":"wdzd…","addr":"172.19.0.3:2377"}]`**.
- **`docker-state.json`**: the addresses the init used: **`ListenAddr":"0.0.0.0:2377"`** (every interface), **`AdvertiseAddr":"172.19.0.3:2377"`**, **`DataPathPort":4789`**, **`SubnetSize":24`** and an empty **`DefaultAddressPool`**: overlay networks get `/24` subnets from Docker's default pool, `10.0.0.0/8`. `--default-addr-pool` and `--default-addr-pool-mask-length` at init change them.

### Certificates, made for you

Every node talks to the managers over mutual TLS, with certificates from a **certificate authority the swarm runs itself**:

```console runnable
$ cd /var/lib/docker/swarm/certificates; openssl x509 -in swarm-node.crt -noout -subject -issuer -dates -ext extendedKeyUsage,subjectAltName; openssl x509 -in swarm-root-ca.crt -noout -subject -dates; date -u
subject=O=ze5kdobmukpu6he42k4ndcmpq, OU=swarm-manager, CN=wdzd095w2d6vgogcelf412www
issuer=CN=swarm-ca
notBefore=Oct  5 17:27:00 2026 GMT
notAfter=Jan  3 18:27:00 2027 GMT
X509v3 Extended Key Usage:
    TLS Web Server Authentication, TLS Web Client Authentication
X509v3 Subject Alternative Name:
    DNS:swarm-manager, DNS:wdzd095w2d6vgogcelf412www, DNS:swarm-ca
subject=CN=swarm-ca
notBefore=Oct  5 18:22:00 2026 GMT
notAfter=Sep 30 18:22:00 2046 GMT
Mon Oct  5 18:27:07 UTC 2026
```

- **`subject=O=ze5kdobm…, OU=swarm-manager, CN=wdzd095w…`**: the organization is the cluster ID, the organizational unit is the **role**, and the common name is the node ID. The role is part of the certificate: a worker's says `swarm-worker`, as you will see, and promoting or demoting a node gets it a new certificate.
- **`issuer=CN=swarm-ca`**: signed by the swarm's own root CA.
- **`notBefore=Oct  5 17:27:00`**, an hour before **`date -u`** printed **`18:27:07`**, and **`notAfter=Jan  3 18:27:00 2027`**: 90 days from now.
- **`TLS Web Server Authentication, TLS Web Client Authentication`**: one certificate for both sides of a connection.
- **`DNS:swarm-manager, DNS:wdzd…, DNS:swarm-ca`**: the names it is valid for, the role, the node ID and, on managers, the CA.
- The root CA: **`notAfter=Sep 30 18:22:00 2046`**, 20 years.

The numbers come from SwarmKit (from the source, swarmkit `ca/certificates.go`):

```go
	// RootCAExpiration represents the default expiration for the root CA in seconds (20 years)
	RootCAExpiration = "630720000s"
	// DefaultNodeCertExpiration represents the default expiration for node certificates (3 months)
	DefaultNodeCertExpiration = 2160 * time.Hour
	// CertBackdate represents the amount of time each certificate is backdated to try to avoid
	// clock drift issues.
	CertBackdate = 1 * time.Hour
	// CertLowerRotationRange represents the minimum fraction of time that we will wait when randomly
	// choosing our next certificate rotation
	CertLowerRotationRange = 0.5
	// CertUpperRotationRange represents the maximum fraction of time that we will wait when randomly
	// choosing our next certificate rotation
	CertUpperRotationRange = 0.8
	// MinNodeCertExpiration represents the minimum expiration for node certificates
	MinNodeCertExpiration = 1 * time.Hour
```

- **`RootCAExpiration`**: 630720000 s, 20 years.
- **`DefaultNodeCertExpiration`**: 2160 h, 90 days, the `3 months` of `docker info`.
- **`CertBackdate`**: one hour, so a node whose clock runs a little behind still accepts a fresh certificate.
- **`CertLowerRotationRange`** and **`CertUpperRotationRange`**: each node renews its certificate at a random moment between 50 % and 80 % of its lifetime, so they do not all renew at once.
- **`MinNodeCertExpiration`**: `--cert-expiry` cannot go below an hour.

## Join tokens

A manager prints a join command again at any time:

```console runnable
$ docker swarm join-token worker
To add a worker to this swarm, run the following command:

    docker swarm join --token SWMTKN-1-2d2pvp…-6zyb… 172.19.0.3:2377
```

`-q` prints only the token, for scripts. Look at its parts:

```console runnable
$ docker swarm join-token -q worker | awk -F- "{print \$1, \$2, length(\$3), length(\$4)}"; docker swarm join-token -q manager | awk -F- "{print \$1, \$2, length(\$3), length(\$4)}"; [ "$(docker swarm join-token -q worker | cut -d- -f3)" = "$(docker swarm join-token -q manager | cut -d- -f3)" ] && echo third part is the same
SWMTKN 1 50 25
SWMTKN 1 50 25
third part is the same
```

- **`SWMTKN`** and **`1`**: the prefix and the format version.
- **`50`** characters: the third part. **`third part is the same`** in the worker and the manager token.
- **`25`** characters: the last part, which differs.

The format, and the code that makes it (from the source, swarmkit `ca/config.go`):

```go
// v1: SWMTKN-1-<SHA256 digest of root CA cert in base 36, 0-left-padded to 50 chars>-<16-byte secret in base 36 0-left-padded to 25 chars>
// v2: SWMTKN-2-<0/1 whether its FIPS or not>-<same rest of data as v1>
func GenerateJoinToken(rootCA *RootCA, fips bool) string {
	var secretBytes [generatedSecretEntropyBytes]byte

	if _, err := cryptorand.Read(secretBytes[:]); err != nil {
		panic(fmt.Errorf("failed to read random bytes: %v", err))
	}

	var nn, dgst big.Int
	nn.SetBytes(secretBytes[:])
	dgst.SetString(rootCA.Digest.Encoded(), 16)

	fmtString := "SWMTKN-1-%0[1]*s-%0[3]*s"
	if fips {
		fmtString = "SWMTKN-2-1-%0[1]*s-%0[3]*s"
	}
	return fmt.Sprintf(fmtString, base36DigestLen,
		dgst.Text(joinTokenBase), maxGeneratedSecretLength, nn.Text(joinTokenBase))
```

- The third part is the **SHA-256 digest of the root CA certificate**, written in base 36.
- The last part is **16 random bytes**, also in base 36: the secret.

Decode the third part back to hexadecimal, and compare it with the CA certificate's digest:

```console runnable
$ t=$(docker swarm join-token -q worker); python3 -c "import sys; print(\"%064x\" % int(sys.argv[1].split(\"-\")[2], 36))" "$t"; sha256sum /var/lib/docker/swarm/certificates/swarm-root-ca.crt | cut -d" " -f1
5ed12057b972b1d47b1d864210964ace590472bea01fd5b76d1332cfc85ddbd8
5ed12057b972b1d47b1d864210964ace590472bea01fd5b76d1332cfc85ddbd8
```

The two lines are the same. This is what makes a token safe to use over a network you do not trust (from the docs):

> When a node joins the swarm, the joining node uses the digest to validate the root CA certificate from the remote manager. The remote manager uses the secret to ensure the joining node is an approved node.

So the joining node knows it talks to the right swarm, and the swarm knows the node may join. A bad token is refused at either step:

```console runnable
$ ssh -n node2 docker swarm join --token SWMTKN-1-not-a-token node1:2377; t=$(docker swarm join-token -q worker); ssh -n node2 docker swarm join --token ${t%-*}-0000000000000000000000000 node1:2377
Error response from daemon: invalid join token
Error response from daemon: rpc error: code = InvalidArgument desc = A valid join token is necessary to join this cluster
```

- **`invalid join token`**: `SWMTKN-1-not-a-token` does not have the shape above, and node2's own daemon refuses it before contacting anyone.
- **`rpc error: code = InvalidArgument desc = A valid join token is necessary to join this cluster`**: the right CA digest with a secret of zeros. `${t%-*}` is the token without its last part. The manager refused it.

## Join the workers

In node2's tab, you would paste the command node1 printed:

```sh node=2
docker swarm join --token <worker token> node1:2377
```

`node1:2377` works as the address, as does `172.19.0.3:2377`. With ssh, from node1, the token never needs copying:

```console runnable
$ ssh node2 docker swarm join --token $(docker swarm join-token -q worker) node1:2377
This node joined a swarm as a worker.
```

The `$(…)` runs on node1, so node2 receives the token itself. In a loop or a script, add `-n`: without it, ssh reads your terminal's input and swallows the commands meant to run after it:

```console runnable
$ for n in node3; do ssh -n $n docker swarm join --token $(docker swarm join-token -q worker) node1:2377; done; docker node ls
This node joined a swarm as a worker.
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
wdzd095w2d6vgogcelf412www *   node1      Ready     Active         Leader           29.8.1
kpri12mtgjamp8inwegqtov88     node2      Ready     Active                          29.8.1
4nvcgrj5mtdqdbmaomzwuw0pf     node3      Ready     Active                          29.8.1
```

- **`ID`**: the node ID, with **`*`** marking the node you are on.
- **`HOSTNAME`**: the machine's hostname. Two nodes can have the same one, as you will see.
- **`STATUS`**: whether the managers hear from the node, **`Ready`** or `Down`.
- **`AVAILABILITY`**: whether it takes new work: **`Active`**, `Pause` or `Drain` ([[swarm-operations]]).
- **`MANAGER STATUS`**: empty for workers, **`Leader`** for the leader, `Reachable` or `Unreachable` for other managers.
- **`ENGINE VERSION`**: each node's Docker version, **`29.8.1`**.

Node and service commands work only on a manager:

```console runnable
$ ssh -n node2 docker node ls
Error response from daemon: This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state. Please run this command on a manager node or promote the current node to a manager.
```

(from the source, moby `daemon/cluster/errors.go`):

```go
	// errSwarmNotManager is returned if the node is not a swarm manager.
	errSwarmNotManager notAvailableError = "This node is not a swarm manager. Worker nodes can't be used to view or modify cluster state. Please run this command on a manager node or promote the current node to a manager."
```

A worker knows much less:

```console runnable
$ ssh -n node2 "docker info 2>/dev/null | sed -n '/^ Swarm:/,/^ Runtimes:/p' | sed '\$d'; ls -F /var/lib/docker/swarm; openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -subject"
 Swarm: active
  NodeID: kpri12mtgjamp8inwegqtov88
  Is Manager: false
  Node Address: 172.19.0.4
  Manager Addresses:
   172.19.0.3:2377
certificates/
docker-state.json
state.json
worker/
subject=O=ze5kdobmukpu6he42k4ndcmpq, OU=swarm-worker, CN=kpri12mtgjamp8inwegqtov88
```

- **`Is Manager: false`**, with no cluster ID, counts or Raft settings.
- **`Manager Addresses: 172.19.0.3:2377`**: where it reports.
- No **`raft/`** directory: workers keep no cluster state.
- **`OU=swarm-worker`**: the same cluster in `O`, a worker's role in `OU`.

```command
id: worker-token
question: On a manager, print only the token workers use to join, nothing else.
accept: [docker swarm join-token -q worker, docker swarm join-token --quiet worker]
pattern: '^docker swarm join-token (-q|--quiet) worker$'
placeholder: docker swarm …
```

```quiz
id: node-ls-worker
question: You run `docker node ls` on node2, a worker. What happens?
options:
  - text: It lists every node
    why: "Workers do not hold the list."
  - text: It lists only node2
    why: "It lists nothing at all."
  - text: It fails, because only managers hold the cluster state
    correct: true
  - text: It promotes node2 to a manager
    why: "Promotion is `docker node promote`, run on a manager."
explain: Run node and service commands on a manager, or point your CLI at one with `docker -H ssh://node1` or a context ([[contexts-api-and-plugins]]).
```

## Inspect a node

```console runnable
$ docker node inspect --pretty node2
ID:			kpri12mtgjamp8inwegqtov88
Hostname:              	node2
Joined at:             	2026-10-05 18:27:17.379415094 +0000 utc
Status:
 State:			Ready
 Availability:         	Active
 Address:		172.19.0.4
Platform:
 Operating System:	linux
 Architecture:		aarch64
Resources:
 CPUs:			4
 Memory:		1.926GiB
Plugins:
 Log:		awslogs, fluentd, gcplogs, gelf, journald, json-file, local, splunk, syslog
 Network:		bridge, host, ipvlan, macvlan, null, overlay
 Volume:		local
Engine Version:		29.8.1
TLS Info:
 TrustRoot:
-----BEGIN CERTIFICATE-----
MIIBaTCCARCgAwIBAgIUB5rYB/DGiiCseLGkB99DdSawDrQwCgYIKoZIzj0EAwIw
EzERMA8GA1UEAxMIc3dhcm0tY2EwHhcNMjYxMDA1MTgyMjAwWhcNNDYwOTMwMTgy
MjAwWjATMREwDwYDVQQDEwhzd2FybS1jYTBZMBMGByqGSM49AgEGCCqGSM49AwEH
A0IABFjMe3VacTIaw0rHESOsfM0GXA9wUdWh6yf5XmdWOpydazQDwhg6Fp/zJHxd
MuhrxeS2l/sxxe9SGHvSwx3+xJmjQjBAMA4GA1UdDwEB/wQEAwIBBjAPBgNVHRMB
Af8EBTADAQH/MB0GA1UdDgQWBBQmLdmkK74lAhwSzk1JXpQH51OuIzAKBggqhkjO
PQQDAgNHADBEAiBBzguyALHLxvW4IqQT31k4Ir0h1HlpwAuXiXwUop9FQQIgIgkX
+pOLl1D5hK78uQZHsaQqd+PomsjT1Ol/tvkNee0=
-----END CERTIFICATE-----

 Issuer Subject:	MBMxETAPBgNVBAMTCHN3YXJtLWNh
 Issuer Public Key:	MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEWMx7dVpxMhrDSscRI6x8zQZcD3BR1aHrJ/leZ1Y6nJ1rNAPCGDoWn/MkfF0y6GvF5LaX+zHF71IYe9LDHf7EmQ==
```

- **`Joined at`**: when it joined.
- **`Status`**: **`State: Ready`**, **`Availability: Active`** and the **`Address`** the managers see, `172.19.0.4`.
- **`Platform`** and **`Resources`**: **`aarch64`**, **`4`** CPUs and **`1.926GiB`**, which the scheduler uses for constraints and reservations (*Services, tasks and scaling*, [[swarm-operations]]).
- **`Plugins`**: the log, network and volume drivers this Engine has.
- **`TLS Info`**: the root CA the node trusts, and its certificate issuer's subject and public key in base 64. They change when you rotate the CA with `docker swarm ca --rotate`.

`-f` reads single fields:

```console runnable
$ docker node inspect node2 -f '{{.Spec.Role}} {{.Spec.Availability}} {{.Status.State}} {{.Status.Addr}}'; docker node inspect self -f '{{.ManagerStatus.Leader}} {{.ManagerStatus.Reachability}} {{.ManagerStatus.Addr}}'
worker active ready 172.19.0.4
true reachable 172.19.0.3:2377
```

- **`worker active ready 172.19.0.4`**: `.Spec` holds what you asked for (`Role`, `Availability`), `.Status` what is.
- **`self`** names the node you are on. **`true reachable 172.19.0.3:2377`**: `.ManagerStatus`, which only managers have.

## Rotate a token

A token is needed only to join; nodes that joined do not use it again. If one leaks, rotate it:

```console runnable
$ old=$(docker swarm join-token -q worker); docker swarm join-token --rotate worker; ssh -n node3 docker swarm leave; ssh -n node3 docker swarm join --token $old node1:2377; ssh -n node3 docker swarm join --token $(docker swarm join-token -q worker) node1:2377
Successfully rotated worker join token.

To add a worker to this swarm, run the following command:

    docker swarm join --token SWMTKN-1-2d2pvp…-cua6… 172.19.0.3:2377

Node left the swarm.
Error response from daemon: rpc error: code = InvalidArgument desc = A valid join token is necessary to join this cluster
This node joined a swarm as a worker.
```

- **`Successfully rotated worker join token.`** The new token has the same **`SWMTKN-1-2d2pvp…`** start, the same CA, and a new secret, **`-cua6…`**.
- node3 leaves, then tries the **old** token: **`A valid join token is necessary to join this cluster`**.
- With the new one: **`This node joined a swarm as a worker.`**
- node2, which joined with the old token, is untouched: tokens are checked only at joining.

`docker swarm join-token --rotate manager` does the same for the manager token, which matters more: anyone who has it can join with full control.

## Leaving a swarm

node3 left and joined again. The swarm now has a problem:

```console runnable
$ s=$(date +%s); until docker node ls --format '{{.Status}}' | grep -q Down; do sleep 1; done; echo Down after $(( $(date +%s) - s )) s; docker node ls; docker node inspect $(docker node ls -q -f name=node3) -f '{{.ID}} {{.Status.State}} {{.Status.Message}}'
Down after 4 s
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
wdzd095w2d6vgogcelf412www *   node1      Ready     Active         Leader           29.8.1
kpri12mtgjamp8inwegqtov88     node2      Ready     Active                          29.8.1
4nvcgrj5mtdqdbmaomzwuw0pf     node3      Down      Active                          29.8.1
yhkm7hj3sunlpv1bzxk98xztt     node3      Ready     Active                          29.8.1
4nvcgrj5mtdqdbmaomzwuw0pf down heartbeat failure
yhkm7hj3sunlpv1bzxk98xztt ready
```

- **`Down after 4 s`** of polling. The manager marks a node down when its heartbeats stop for three periods, 15 seconds, give or take, counted from the leave, which happened before the two joins.
- **Two `node3` lines**: **`4nvcgrj5…`** is **`Down`**, the node3 that left. **`yhkm7hj3…`** is the node3 that joined again, with a **new node ID**. A node that leaves and joins is a new node.
- **`down heartbeat failure`**: `.Status.Message` says why.

The heartbeat settings (from the source, swarmkit `manager/dispatcher/dispatcher.go`):

```go
	// DefaultHeartBeatPeriod is used for setting default value in cluster config
	// and in case if cluster config is missing.
	DefaultHeartBeatPeriod       = 5 * time.Second
	defaultHeartBeatEpsilon      = 500 * time.Millisecond
	defaultGracePeriodMultiplier = 3
```

The managers keep a node that left in the list until you remove it (from the docs): "The node will still appear in the node list, and marked as `down`. It no longer affects swarm operation, but a long list of `down` nodes can clutter the node list."

```console runnable
$ docker node rm node3; for id in $(docker node ls -q -f name=node3); do docker node rm $id; done; docker node ls --format "{{.Hostname}} {{.Status}}"
Error response from daemon: node node3 is ambiguous (2 matches found)
4nvcgrj5mtdqdbmaomzwuw0pf
Error response from daemon: rpc error: code = FailedPrecondition desc = node yhkm7hj3sunlpv1bzxk98xztt is not down and can't be removed
node1 Ready
node2 Ready
node3 Ready
```

- **`node node3 is ambiguous (2 matches found)`**: a hostname works only while it is unique. Use the ID.
- **`4nvcgrj5mtdqdbmaomzwuw0pf`**: the down entry, removed. `docker node rm` prints what it removed.
- **`node yhkm7hj3… is not down and can't be removed`**: the live one, refused. The list ends with one node3.

The rule (from the source, swarmkit `manager/controlapi/node.go`):

```go
		}
		if node.Spec.DesiredRole == api.NodeRoleManager {
			if s.raft == nil {
				return status.Errorf(codes.FailedPrecondition, "node %s is a manager but cannot access node information from the raft memberlist", request.NodeID)
			}
			if member := s.raft.GetMemberByNodeID(request.NodeID); member != nil {
				return status.Errorf(codes.FailedPrecondition, "node %s is a cluster manager and is a member of the raft cluster. It must be demoted to worker before removal", request.NodeID)
			}
		}
		if !request.Force && node.Status.State == api.NodeStatus_READY {
			return status.Errorf(codes.FailedPrecondition, "node %s is not down and can't be removed", request.NodeID)
		}
```

- A **manager** cannot be removed while it is a member of Raft: demote it first.
- A **Ready** node needs `--force`. The code that follows adds the removed node's certificate to the cluster's block list until it expires, so the machine cannot come back with it. Keep `--force` for a machine you lost or must shut out; the docs warn that it "may cause transient errors or interruptions, depending on the type of task being run on the node."

A manager is protected more:

```console runnable
$ docker swarm leave
Error response from daemon: You are attempting to leave the swarm on a node that is participating as a manager. Removing the last manager erases all current state of the swarm. Use `--force` to ignore this message.
```

With other managers, the message says how many would be left and whether the quorum survives (from the source, moby `daemon/cluster/swarm.go`):

```go
	if state.IsManager() && !force {
		msg := "You are attempting to leave the swarm on a node that is participating as a manager. "
		if state.IsActiveManager() {
			active, reachable, unreachable, err := managerStats(state.controlClient, state.NodeID())
			if err == nil {
				if active && removingManagerCausesLossOfQuorum(reachable, unreachable) {
					if isLastManager(reachable, unreachable) {
						msg += "Removing the last manager erases all current state of the swarm. Use `--force` to ignore this message. "
						return errors.WithStack(notAvailableError(msg))
					}
					msg += fmt.Sprintf("Removing this node leaves %v managers out of %v. Without a Raft quorum your swarm will be inaccessible. ", reachable-1, reachable+unreachable)
				}
			}
		} else {
			msg += "Doing so may lose the consensus of your cluster. "
```

`--force` leaves anyway. On the last manager, that deletes the swarm:

```console runnable
$ ssh -n node2 docker swarm leave; ssh -n node3 docker swarm leave; docker swarm leave --force; docker info -f "{{.Swarm.LocalNodeState}}"; docker network ls --format "{{.Name}}" | tr "\n" " "; echo; ls /var/lib/docker/swarm
Node left the swarm.
Node left the swarm.
Node left the swarm.
inactive
bridge docker_gwbridge host none
```

- The two workers leave first, so nothing is left behind.
- **`inactive`**, and **`ingress`** is gone with the swarm. **`docker_gwbridge`** stays: it is a local network, and `docker network rm docker_gwbridge` removes it when nothing uses it.
- **`ls /var/lib/docker/swarm`** prints nothing: the certificates, the Raft log and the tasks are deleted.

Resetting the sandbox makes every node leave its swarm, so each lesson in this module starts fresh. Tasks that need a cluster have a button that builds one.

```mistakes
- **An even number of managers.** Four survive no more failures than three, and need more of them to agree.
- **One manager in production.** If it dies, nothing can be scheduled or changed. Containers keep running, but nobody manages them.
- **Handing out the manager token.** It lets any Engine join with full control of the swarm. Rotate a leaked token with `docker swarm join-token --rotate manager`; nodes that already joined are not affected.
- **Skipping `--advertise-addr`** on machines with several addresses. The init refuses to guess, or, with one address on a private interface, the other nodes get an address they cannot reach.
- **Removing a node by hostname** after it left and joined again. It joined with a new ID, and two entries share the name: remove the `Down` one by ID.
- **`docker node rm --force` on a node you can still reach.** Run `docker swarm leave` on it first, and remove it once it is `Down`.
- **Opening 2377 to the world.** Only the nodes need 2377, 7946 and 4789, and only from each other.
```

## Practice

```task
id: init-swarm
title: Start a swarm on node1
goal: Make **node1** the first manager of a new swarm.
hints: ["One command, in node1's terminal."]
checks:
  - name: node1 is in a swarm
    run: docker info -f '{{.Swarm.LocalNodeState}}'
    expect: active
  - name: node1 is a manager
    run: docker info -f '{{.Swarm.ControlAvailable}}'
    expect: "true"
solution: docker swarm init
```

```task
id: join-workers
title: Add two workers
goal: Join **node2** and **node3** to node1's swarm as **workers**, from their own terminal tabs or with `ssh` from node1.
hints:
  - "`docker swarm join-token worker` on node1 prints the whole join command."
  - "`node1:2377` works as the address in the join command."
setup: |
  [ "$(docker info -f '{{.Swarm.LocalNodeState}}')" = active ] || docker swarm init >/dev/null
checks:
  - name: The swarm has three nodes, all Ready
    run: docker node ls --format '{{.Hostname}}:{{.Status}}' | sort | tr '\n' ' '
    expect: node1:Ready node2:Ready node3:Ready
  - name: node2 and node3 are workers
    run: docker node ls --filter role=worker --format '{{.Hostname}}' | sort | tr '\n' ' '
    expect: node2 node3
solution: |
  for n in node2 node3; do ssh -n $n docker swarm join --token $(docker swarm join-token -q worker) node1:2377; done
```

```task
id: rotate-worker
title: A leaked worker token
goal: |
  The worker token was pasted into a public chat. Make it useless, without touching the manager token or the nodes that already joined.
hints: ["`docker swarm join-token` has an option for this."]
setup: |
  @include shared/cluster.sh
  mkdir -p /root/lab/swarm
  docker swarm join-token -q worker > /root/lab/swarm/old-worker
  docker swarm join-token -q manager > /root/lab/swarm/old-manager
checks:
  - name: The worker token changed
    run: '[ "$(docker swarm join-token -q worker)" != "$(cat /root/lab/swarm/old-worker)" ] && echo changed'
    expect: changed
  - name: The manager token did not
    run: '[ "$(docker swarm join-token -q manager)" = "$(cat /root/lab/swarm/old-manager)" ] && echo same'
    expect: same
  - name: All three nodes are still Ready
    run: docker node ls --format '{{.Hostname}}:{{.Status}}' | sort | tr '\n' ' '
    expect: node1:Ready node2:Ready node3:Ready
solution: docker swarm join-token --rotate worker
```

```task
id: stale-node
title: Clean up after a rejoin
goal: |
  node3 left the swarm and joined again, and `docker node ls` now shows it twice. Once the old entry is `Down` (about 15 seconds), remove it, so the list has node1, node2 and node3, each once and `Ready`.
hints:
  - "`docker node rm node3` is ambiguous. Use the ID of the `Down` entry."
  - "`docker node ls --format '{{.ID}} {{.Status}}'` prints both."
setup: |
  @include shared/cluster.sh
  if [ "$(docker node ls -q -f name=node3 | wc -l)" -lt 2 ]; then
    ssh -n node3 docker swarm leave >/dev/null
    ssh -n node3 docker swarm join --token "$(docker swarm join-token -q worker)" node1:2377 >/dev/null
  fi
checks:
  - name: Three nodes, each once, all Ready
    run: docker node ls --format '{{.Hostname}}:{{.Status}}' | sort | tr '\n' ' '
    expect: node1:Ready node2:Ready node3:Ready
solution: |
  until docker node ls --format '{{.Status}}' | grep -q Down; do sleep 1; done
  docker node rm $(docker node ls --format '{{.ID}} {{.Status}}' | awk '$2 == "Down" {print $1}')
```
