---
id: topology-and-trust-change
title: "Topology and trust change"
summary: "The three fallacies people skip because they sound like someone else's problem: the topology does not change, there is one administrator, the network is secure. They are the ones that bite in month six, not on day one -- an address you cached now points at a different service, a change you did not make broke you, a token you sent in the clear was readable the whole way. Here you force a container's address to move and watch a cached endpoint betray you, read a plaintext request straight off the wire, and reason about why no single person owns the path your packets take."
minutes: 30
objectives:
  - State fallacies four, five and six and why each one fails on a timescale longer than a demo
  - Force a container's address to change and show a cached endpoint now routes to the wrong service
  - Explain why you resolve a name per connection instead of caching an address, and why connections do not survive a restart
  - Read a plaintext request off the wire with tcpdump and say what that means for trust on a shared network
  - Reason about 'one administrator' and the blast radius of a change you did not make
sources:
  - title: "The Fallacies of Distributed Computing Explained (Rotem-Gal-Oz)"
    url: https://www.rgoarchitects.com/Files/fallacies.pdf
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
resources:
  - title: "Cloudflare -- What is transport layer security (TLS)?"
    url: https://www.cloudflare.com/learning/ssl/transport-layer-security-tls/
    kind: article
  - title: "BeyondCorp -- A New Approach to Enterprise Security (Google)"
    url: https://research.google/pubs/pub43231/
    kind: reference
---

The first three fallacies -- the network is reliable, latency is zero, bandwidth is infinite -- bite
on the first bad afternoon. The three in this lesson are quieter and meaner, because they are true
for the length of a demo and false for the length of a career. On day one your service has a known
address, nobody has touched the firewall, and the traffic never left a trusted LAN. In month six the
address moved, someone you have never met changed a routing rule, and your "internal" traffic
crossed a network segment you did not know existed. These are:

> The topology doesn't change. There is one administrator. The network is secure.

They are failures of *time* and *ownership* rather than of physics. You cannot measure them with a
single `ping`; you see them when the system has run long enough for the world around it to move.

## The topology doesn't change

A topology is which node is where and how to reach it: addresses, routes, the map of the cluster. The
fallacy is believing that map is a constant you can read once and cache. It is not. Containers are
rescheduled onto new hosts and get new addresses. Autoscalers add and remove nodes by the minute. A
load balancer's backing set turns over continuously. The address that answered a second ago may now
belong to something else entirely.

Let us force exactly that and watch a cached address betray us. Stand up a server and a client, and
note the server's address -- the thing a naive client would cache.

```console runnable
$ docker network create topnet
d5f8249291e6e2da8c355f4c178490422071114a6236df4a2aa123a8fcd2837c
$ docker run -d --name web --network topnet nginx:alpine
c0134c97da1da62a66dfec9766ccedf0dd6c9b92d72382c653f0011048d5779c
$ docker run -d --name client --network topnet nicolaka/netshoot:v0.13 sleep infinity
a62a89395212a74935014a3465182c2c419db8f78269d659feab793ba256fdec
$ wait-for 'docker exec client curl -fsS http://web/' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ WEB_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' web)
$ echo "cached address: $WEB_IP"
cached address: 172.18.0.2
```

Now make the topology change the way production does. We remove the server and recreate it, but first
we park a different container on the *old* address with `--ip`, so the address the client cached is
now occupied by a stranger. This is the real failure mode in miniature: the address did not vanish,
it got *reassigned*.

```console runnable
$ docker rm -f web
web
$ docker run -d --name intruder --network topnet --ip "$WEB_IP" nicolaka/netshoot:v0.13 sleep infinity
08b27f9b5809d8dac25a90e6ca7aa5e58b6b5d9ba554de2a7f04250762b0a100
$ docker run -d --name web --network topnet nginx:alpine
0ea589b3cc1aad0f831b467af45c750a240d96743f15768a2fe1e5d9db0cce8f
$ wait-for 'docker exec client curl -fsS http://web/' --timeout 30
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ NEW_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' web)
$ echo "web moved from $WEB_IP to $NEW_IP"
web moved from 172.18.0.2 to 172.18.0.4
```

The server is back and healthy, at a **new** address. The client that cached the old one is now in
trouble, and there are two distinct ways to see it. Reaching the service by its cached address no
longer finds `nginx` -- it finds `intruder`, which does not speak HTTP, so the request fails:

```console runnable
$ docker exec client curl -fsS --max-time 3 -o /dev/null -w '%{http_code}\n' "http://$WEB_IP/"
curl: (7) Failed to connect to 172.18.0.2 port 80 after 0 ms: Couldn't connect to server
000
```

But reaching it by **name** works, because Docker's embedded DNS re-resolved `web` to its new
address the moment we asked:

```console runnable
$ docker exec client curl -fsS -o /dev/null -w '%{http_code}\n' http://web/
200
```

```mermaid
flowchart TD
  C[client] -->|cached 172.x.0.2| OLD[172.x.0.2 = intruder now]
  C -->|resolve name 'web' per call| DNS[embedded DNS]
  DNS -->|current address| NEW[web, new address]
  OLD -.->|connection refused / wrong service| X[failure]
  NEW -->|200 OK| OK[success]
```

The lesson is a rule you follow everywhere after this: **resolve the name, do not cache the
address.** A name is a stable handle that the infrastructure keeps pointed at the right place; an
address is a fact that was true once. This is the whole reason service discovery exists -- the
registry that a Compose cluster's roles and later service discovery
build is machinery for never caching a topology. It is also why a long-lived connection does not
survive the far end being rescheduled: the restart tears down the TCP state, you get a reset, and you
must reconnect through a fresh name lookup rather than reopening the old socket.

## The network is secure

The fourth fallacy is the one that turns into a breach. On a shared network -- which every cloud VPC,
every Kubernetes pod network, every datacentre fabric is -- anything that can see your packets can
read them, unless you encrypted them. Plaintext is not "probably fine inside the firewall"; it is a
copy of your data handed to everything on the path.

Watch it directly. We capture the client's own traffic while it sends a request carrying a bearer
token in a header, the way an internal service-to-service call often does:

```console runnable
$ docker exec -d client sh -c 'tcpdump -i eth0 -A -w /tmp/wire.pcap port 80'
$ wait-for 'docker exec client sh -c 'pgrep tcpdump'' --timeout 10
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ docker exec client curl -fsS -o /dev/null -H 'Authorization: Bearer s3cr3t-token-42' http://web/
$ docker exec client pkill tcpdump
$ docker exec client sh -c 'tcpdump -r /tmp/wire.pcap -A 2>/dev/null | grep -o "Bearer s3cr3t-token-42"'
Bearer s3cr3t-token-42
```

The token comes straight back out of the capture, in the clear, exactly as it travelled. Nothing was
broken into; we read what was on the wire. On a real network the capturer is a compromised host, a
misconfigured mirror port, or a cloud provider's own fabric -- and the defence is not "trust the
network", it is "assume the network is hostile and encrypt everything on it." That assumption, taken
to its conclusion, is the zero-trust posture the BeyondCorp paper in the resources describes: there is
no safe interior, so every call authenticates and encrypts regardless of where it originates. In
practice that means TLS between services -- the subject mtls and identity builds -- so the same
capture would yield nothing but ciphertext.

```mermaid
sequenceDiagram
  participant C as client
  participant W as shared network (anything can watch)
  participant S as service
  C->>W: GET / Authorization: Bearer s3cr3t-token-42
  Note over W: tcpdump reads the token in cleartext
  W->>S: same bytes, forwarded
  Note over C,S: with TLS, W sees only ciphertext
```

## There is one administrator

The sixth fallacy is believing a single person or team controls the whole path your packets take and
can reason about every change to it. In any system past a certain size this is simply false. Your
packets cross a network run by one team, through a firewall owned by another, past a load balancer a
third team configures, into a cloud whose internals nobody in your company administers at all. A
change any of them makes -- a tightened security group, a new egress proxy, a shortened DNS TTL, a
dropped route -- can break you, and you did not make it and may not be told about it.

The consequences are concrete. A firewall rule added for one service silently blocks a port another
service quietly depended on. An MTU change on one segment fragments packets that used to fit, and a
protocol that assumed they fit starts failing intermittently. A DNS record is updated by a team that
does not know you cached it. None of these are bugs in your code; they are changes in a system you do
not own, and the only defence is to design as if the path is adversarial and mutable: short DNS TTLs,
explicit timeouts on everything (the discipline of timeouts and their tuning), health checks that
notice when a dependency has quietly moved, and alerts that fire on *their* change as fast as on
yours. "There is one administrator" is really the assumption that you can hold the whole system in
one head. You cannot, and the system that survives is the one built to tolerate the parts of itself
that no single person governs.

```mermaid
flowchart LR
  A[your service] --> FW[firewall: team B]
  FW --> LB[load balancer: team C]
  LB --> NET[VPC fabric: cloud provider]
  NET --> DEP[dependency: team D]
  style FW stroke-dasharray: 4 4
  style LB stroke-dasharray: 4 4
  style NET stroke-dasharray: 4 4
  style DEP stroke-dasharray: 4 4
```

Every dashed box is a place a change can originate that breaks you and that you did not authorise.
The map is not yours to freeze.

## Clean up

```console runnable
$ docker rm -f client web intruder
client
web
intruder
$ docker network rm topnet
topnet
```

```quiz
id: topology-resolve-not-cache
question: "A client caches a service's IP address at startup and reuses it. The service is later rescheduled onto a new host with a new address. What is the correct design, and why?"
options:
  - text: "Resolve the service name per connection instead of caching the address, because the name is a stable handle while an address is only a fact that was true once"
    correct: true
  - text: "Cache the address but refresh it every 24 hours, since topology rarely changes faster than daily"
    correct: false
  - text: "Pin the service to a static IP so the cache stays valid forever"
    correct: false
  - text: "Cache the address; a rescheduled service keeps its old address for backward compatibility"
    correct: false
explain: "Topology changes: containers get new addresses, autoscalers turn nodes over, load-balancer backing sets churn. A cached address can even be reassigned to a different service, so requests to it reach a stranger. Names are the stable handle the infrastructure keeps pointed at the right place, which is why service discovery exists and why you resolve per connection rather than caching."
```

```quiz
id: topology-network-secure
question: "Two internal services talk over plain HTTP inside a cloud VPC, passing a bearer token in a header. The team says it is safe because it never leaves the private network. What is wrong with that reasoning?"
options:
  - text: "A shared network has no safe interior: anything on the path -- a compromised host, a mirror port, the provider's fabric -- can read plaintext, so the token must be encrypted in transit"
    correct: true
  - text: "Nothing; traffic inside a VPC is physically isolated and cannot be captured"
    correct: false
  - text: "The only risk is latency; private networks are secure by definition"
    correct: false
  - text: "It is safe as long as the token is long enough to resist guessing"
    correct: false
explain: "The network-is-secure fallacy assumes a trusted interior that does not exist. Any party that can observe the packets can read cleartext, as a tcpdump of your own request shows the token verbatim. The defence is to assume the network is hostile and encrypt everything on it with TLS, the zero-trust posture, rather than relying on where the traffic originates."
```

```quiz
id: topology-one-admin
question: "Your service breaks in production. Nothing in your code or config changed. Which explanation is consistent with the 'there is one administrator' fallacy?"
options:
  - text: "A team you do not control tightened a firewall rule, changed an MTU, or updated a DNS record on the path your packets take"
    correct: true
  - text: "Impossible: if your code did not change, the system cannot have changed"
    correct: false
  - text: "A cosmic-ray bit flip, which is the only way an unchanged system fails"
    correct: false
  - text: "Your service must have a hidden bug that only appears on prime-numbered days"
    correct: false
explain: "Your packets cross networks, firewalls, load balancers and a cloud fabric owned by different teams and vendors. Any of them can make a change that breaks you without telling you, because no single administrator governs the whole path. The defence is to design for a mutable, unowned path: short TTLs, explicit timeouts, health checks and alerts that catch someone else's change as fast as your own."
```

## Practice

```task
id: fx-topology-moves
title: "Force the topology to change and catch the cached address betraying you"
goal: |
  Work in `/home/learner/lab/fallacies/topology`. The setup has created a bridge network `fxtop`, an
  `nginx:alpine` server named `fxweb`, and a `nicolaka/netshoot` client named `fxclient` running
  `sleep infinity`.

  Show the fifth fallacy biting: an address you cached is not stable, and reaching a service by name
  survives a topology change while reaching it by a cached address does not. Capture to
  `/tmp/evidence.jsonl` with `cap` and write one summary file.

  1. `wait-for` `fxweb` to answer from `fxclient`. Read `fxweb`'s current address into a variable and
     `cap topology ip_before=<that address>`.
  2. Remove `fxweb`. Start a decoy container named `fxintruder` on `fxtop` pinned to the old address
     with `--ip`, so the cached address is now occupied by something that is not your server. Then
     start `fxweb` again (it gets a new address).
  3. `wait-for` `fxweb` by name again. Read its new address and `cap topology ip_after=<new address>`.
  4. From `fxclient`, make one request to the service **by name** (`http://fxweb/`). On success,
     `cap request by=name outcome=ok`.
  5. Write `verdict.txt` with exactly two lines, each derived by asserting the evidence first, not by
     echoing a constant -- the first line `topology_changed=yes` and the second line `by_name=ok`. The
     first line you write only after confirming, in the shell, that the before and after addresses
     differ; the second only after `assert-evidence request --where by=name --where outcome=ok`.
folder: /home/learner/lab/fallacies/topology
setup: |
  mkdir -p /home/learner/lab/fallacies/topology
  rm -f /home/learner/lab/fallacies/topology/*.txt /tmp/evidence.jsonl
  docker rm -f fxweb fxclient fxintruder 2>/dev/null || true
  docker network rm fxtop 2>/dev/null || true
  docker network create fxtop
  docker run -d --name fxweb --network fxtop nginx:alpine
  docker run -d --name fxclient --network fxtop nicolaka/netshoot:v0.13 sleep infinity
hints:
  - "Read a container's address with: `docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' fxweb`."
  - "Pin the decoy to the freed address: `docker run -d --name fxintruder --network fxtop --ip \"$IP_BEFORE\" nicolaka/netshoot:v0.13 sleep infinity`, started before you recreate fxweb."
  - "Compare the two addresses as strings in the shell: `[ \"$IP_BEFORE\" != \"$IP_AFTER\" ]` before writing the first verdict line."
checks:
  - name: "The address moved and the service is still reachable by name"
    run: cd /home/learner/lab/fallacies/topology && test -s verdict.txt && cat verdict.txt
    expect: |
      topology_changed=yes
      by_name=ok
  - name: "The evidence shows a successful by-name request after the move"
    run: assert-evidence request --where by=name --where outcome=ok && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
solution: |
  cd /home/learner/lab/fallacies/topology
  wait-for 'docker exec fxclient curl -fsS http://fxweb/' --timeout 30
  IP_BEFORE=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' fxweb)
  cap topology ip_before=$IP_BEFORE
  docker rm -f fxweb
  docker run -d --name fxintruder --network fxtop --ip "$IP_BEFORE" nicolaka/netshoot:v0.13 sleep infinity
  docker run -d --name fxweb --network fxtop nginx:alpine
  wait-for 'docker exec fxclient curl -fsS http://fxweb/' --timeout 30
  IP_AFTER=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' fxweb)
  cap topology ip_after=$IP_AFTER
  docker exec fxclient curl -fsS -o /dev/null http://fxweb/ && cap request by=name outcome=ok
  : > verdict.txt
  [ "$IP_BEFORE" != "$IP_AFTER" ] && echo "topology_changed=yes" >> verdict.txt
  assert-evidence request --where by=name --where outcome=ok && echo "by_name=ok" >> verdict.txt
```

Three fallacies, one shape: the world the system runs in is not a constant. The map changes, the
owners are plural, and the wire is public. The systems that last are the ones that assume all three
from the start -- resolving names instead of caching addresses, encrypting instead of trusting the
segment, and alerting on changes they did not make -- rather than the ones that learn it in month
six.
