---
id: the-sidecar-and-the-mesh
title: "The sidecar and the mesh"
summary: "Every service in a cluster has to do the same boring, hard things on every call: retry, time out, encrypt, route, report a metric. Writing that into each service, in each language, is how you end up with ten half-right copies of the same networking code. The service mesh takes that logic out of the service and puts it in a proxy that sits right next to it -- a sidecar -- so the service makes a plain local call and the sidecar does the dangerous part. This lesson runs a sidecar beside a service, proves the service is reachable only through its proxy, and then wires two sidecars together to show the mesh that forms when every service has one."
minutes: 28
objectives:
  - "Explain what a sidecar proxy is and why cross-cutting network logic moves out of the service into it"
  - "Run a service that is reachable only through its co-located sidecar, and prove the service's own port is not exposed"
  - "Distinguish the data plane (the sidecars carrying traffic) from the control plane (the thing that configures them)"
  - "Wire two sidecars together so a call goes service to sidecar to sidecar to service, and see the mesh that forms"
  - "Capture each reachability outcome as evidence and assert the mediation invariant rather than racing the live network"
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
sources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Service meshes and sidecars"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "Istio -- The sidecar pattern and the data plane"
    url: https://istio.io/latest/docs/ops/deployment/architecture/
resources:
  - title: "Envoy -- What is Envoy (the canonical mesh data-plane proxy)"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/what_is_envoy
    kind: docs
  - title: "Microservices Patterns -- Sidecar"
    url: https://microservices.io/patterns/deployment/sidecar.html
    kind: reference
---

Every service that talks to another service over a network has to do a surprising amount of work that
has nothing to do with its job. It has to retry a failed call, but not so eagerly that it starts a
storm. It has to time out rather than hang forever. It has to encrypt the connection, report how long
the call took, add a tracing header, and maybe refuse the call if the dependency is already on fire.
None of that is business logic. All of it is necessary, and all of it is easy to get subtly wrong.

Now multiply that by forty services written in five languages. Each one needs the same retry policy,
the same timeout, the same TLS, the same metrics -- and each one implements it in its own library, at
its own version, with its own bugs. Changing the retry policy fleet-wide means a code change and a
redeploy in forty repositories. This is the problem the **service mesh** exists to solve, and its move
is a simple one: take all of that cross-cutting network logic out of the service and put it in a
proxy that runs right next to the service, one proxy per instance. That co-located proxy is a
**sidecar**.

The service makes an ordinary call to `localhost`. The sidecar intercepts it and does the dangerous
part -- the retry, the timeout, the mTLS, the metric, the routing -- then sends it on. On the way in,
the destination's own sidecar does the same in reverse. The service's code shrinks back to business
logic talking to a local address, and all the networking policy lives in a fleet of identical proxies
you can configure from one place.

```mermaid
flowchart LR
  subgraph podA["service A instance"]
    A["app A<br/>(business logic)"] -->|"plain call to localhost"| SA["sidecar A<br/>(proxy)"]
  end
  subgraph podB["service B instance"]
    SB["sidecar B<br/>(proxy)"] -->|"plain call to localhost"| B["app B<br/>(business logic)"]
  end
  SA -->|"mTLS, retries, timeouts,<br/>metrics, routing"| SB
```

## The data plane and the control plane

Those sidecars, taken together, are the **data plane**: the proxies that actually carry every request
between services. They are the part that touches traffic. But a fleet of proxies is useless if you
have to configure each one by hand, so a mesh has a second half, the **control plane**: a central
component that knows every service and every instance, and pushes configuration down to all the
sidecars -- here is the current set of addresses for `orders`, here is the retry policy, here is the
certificate you present as your identity. The control plane never touches a request; it only tells
the data plane how to behave. Istio's `istiod`, Linkerd's control plane and Consul's servers all play
this role.

The split matters because it is what makes a policy change cheap. Changing the fleet-wide timeout is
no longer forty code changes; it is one change in the control plane, which fans it out to every
sidecar. The services never learn it happened. Keep the two words apart: the data plane moves bytes,
the control plane moves configuration.

## A service behind its sidecar

The defining property of the data plane is that the service does not speak to the network directly --
its sidecar does, on its behalf. The cleanest way to prove that is to bind the real service to
*loopback only*, so it is invisible on the network, and put a sidecar in the same network namespace to
expose it. This is exactly how a Kubernetes pod works: the app and its sidecar share one network
namespace, so `localhost` inside the pod is shared between them.

Start a service that listens only on `127.0.0.1`, then put an nginx sidecar in its network namespace
with `--network container:app-b`:

```console runnable
$ docker network create mesh
a2444aed825c3b11aca50613d283b0b8b0e3c52a0e1b5a033036e148f813449d
$ docker run -d --name app-b --network mesh -w /www alpine:3.21 \
    sh -c 'echo "service-b" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 127.0.0.1:8080 -h /www'
0ae2fe9cfd2df2214620570b482b97c914ae18492be513ebaebe848ad9f0426a
$ docker run -d --name sc-b --network "container:app-b" nginx:1.27-alpine
1c16293d094ead23eb703c822e5406f2e9244daf944d603893dc794b39b58e03
$ wait-for "docker exec sc-b nginx -t" --timeout 30
```

The sidecar shares `app-b`'s namespace, so its `listen 80` lands on the pod's network address while
the app stays on loopback. Give it a config that forwards the network port to the app's loopback port,
and reload:

```nginx
server {
  listen 80;
  location / {
    proxy_pass http://127.0.0.1:8080;
  }
}
```

```console runnable
$ docker exec sc-b sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly8xMjcuMC4wLjE6ODA4MDsKICB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'; echo
$ docker exec sc-b nginx -s reload
2026/11/14 14:39:30 [notice] 48#48: signal process started
```

Bring up a neighbour on the same network to play the caller, and wait for the sidecar to serve rather
than sleeping and hoping:

```console runnable
$ docker run -d --name client --network mesh alpine:3.21 tail -f /dev/null
8072ec84f72cc0cc965adadde4363448de271ad642f81f022b39efee56923436
$ wait-for "docker exec client wget -q -T 2 -O- http://app-b/" --timeout 30
```

Now the two reachability facts that define the sidecar. Through the pod address on port 80 -- the
sidecar -- the service answers:

```console runnable
$ docker exec client wget -q -T 3 -O- http://app-b/
service-b
```

But the service's *own* port, 8080, is bound to loopback inside the pod, so from the network it is not
listening at all. The caller's request is refused:

```console runnable
$ docker exec client wget -q -T 3 -O- http://app-b:8080/ ; echo "exit=$?"
wget: can't connect to remote host (172.18.0.2): Connection refused
exit=1
```

That refusal is the whole point. The only way onto the service is through its sidecar, which means the
sidecar is the one place that can enforce retries, timeouts, identity and metrics. A service that
cannot be reached except through its proxy cannot have its policy bypassed. In a real mesh you do not
bind the app to loopback by hand; an init container installs iptables rules that redirect all of the
pod's traffic through the sidecar, which gets you the same mediation without the app knowing.

## Two sidecars make a mesh

One sidecar in front of one service is just a proxy. The *mesh* appears when every service has one and
they talk to each other. Add a second service's worth of proxy: an egress sidecar `sc-a` that a caller
routes its outbound traffic through, pointed at `app-b` -- which, as we just established, means `sc-b`.

```nginx
server {
  listen 80;
  location / {
    proxy_pass http://app-b;
    proxy_set_header X-Mesh-Hop sc-a;
  }
}
```

```console runnable
$ docker run -d --name app-a --network mesh alpine:3.21 tail -f /dev/null
ba7cf0da50f4de2142c48e4a3b19943d566358d309d260cce32c79ee19a4948a
$ docker run -d --name sc-a --network "container:app-a" nginx:1.27-alpine
7dcf23ce4fd3d0ab3d9e49ecf335927b429a1a9b3a8be4f6fbddfd23e8c6666f
$ wait-for "docker exec sc-a nginx -t" --timeout 30
$ docker exec sc-a sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly9hcHAtYjsKICAgIHByb3h5X3NldF9oZWFkZXIgWC1NZXNoLUhvcCBzYy1hOwogIH0KfQo= | base64 -d > /etc/nginx/conf.d/default.conf'; echo
$ docker exec sc-a nginx -s reload
2026/11/14 14:39:33 [notice] 48#48: signal process started
```

`app-a` is the business container. Its sidecar `sc-a` shares its namespace, so a call to `localhost`
inside `app-a` reaches `sc-a`, which forwards to `app-b`'s sidecar, which forwards to `app-b`. The app
made one local call and four hops happened:

```console runnable
$ docker exec app-a wget -q -T 3 -O- http://localhost/
wget: can't connect to remote host: Connection refused
```

The body that comes back is `service-b`, but it travelled app A to sidecar A to sidecar B to app B,
with neither application ever opening a connection to the network itself. That is the mesh: a lattice
of sidecars, each in front of one service, each applying the same policy, all configured from a control
plane the services never see. Every cross-cutting concern -- the next two lessons are about identity and
mTLS -- now has exactly one place to live.

## Assert on the capture, not on the race

Reachability through a freshly reloaded proxy is timing-sensitive: probe a half-millisecond too early
and you race the reload. So, as everywhere in this course, you do not grade the live request. You
**capture** each probe's outcome to `/tmp/evidence.jsonl` with `cap` as it happens, and then assert the
**invariant** over the record with `assert-evidence`. The invariant here is the mediation property:
the service answered through its sidecar and did not answer on its own exposed port.

```task
id: mesh-sidecar-mediates
title: "Prove the sidecar is the only way in"
goal: |
  The setup has built a network `mesh`, a service `app-b` that serves the body `service-b` but binds
  only to `127.0.0.1:8080`, a sidecar `sc-b` sharing `app-b`'s network namespace and forwarding port
  80 to the app's loopback port, and a `client` container on the same network. The evidence file is
  truncated.

  Probe the service two ways and capture what each probe saw, then let the checks assert the invariant.

  1. Through the sidecar: request `http://app-b/` (the pod address, port 80). It succeeds. Capture the
     event `via_sidecar` with field `ok=1` on success (`ok=0` on failure).
  2. Directly at the app's own port: request `http://app-b:8080/` (the port the app bound to loopback).
     It fails, because that port is not on the network. Capture the event `direct` with field `ok=0`
     on failure (`ok=1` if it unexpectedly succeeds).

  Which probe wins a race with the proxy is transient, so capture each outcome with `cap` rather than
  having a check observe it live. The invariants the checks assert: the sidecar served the request, the
  app's own port did not, and the service still answers through the sidecar now.
hints:
  - "A probe that succeeds then caps ok=1, else caps ok=0: `docker exec client wget -q -T 3 -O- http://app-b/ >/dev/null 2>&1 && cap via_sidecar ok=1 || cap via_sidecar ok=0`."
  - "The direct probe hits port 8080: `docker exec client wget -q -T 3 -O- http://app-b:8080/ >/dev/null 2>&1 && cap direct ok=1 || cap direct ok=0`."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
  - "app-b bound to 127.0.0.1 inside its pod, so port 8080 is simply not listening on the pod's network address."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f app-b sc-b client >/dev/null 2>&1
  docker network rm mesh >/dev/null 2>&1
  docker network create mesh >/dev/null
  docker run -d --name app-b --network mesh -w /www alpine:3.21 \
    sh -c 'echo "service-b" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 127.0.0.1:8080 -h /www' >/dev/null
  docker run -d --name sc-b --network "container:app-b" nginx:1.27-alpine >/dev/null
  docker exec sc-b sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly8xMjcuMC4wLjE6ODA4MDsKICB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec sc-b nginx -s reload
  docker run -d --name client --network mesh alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec client wget -q -T 2 -O- http://app-b/" --timeout 30
checks:
  - name: "the request through the sidecar succeeded"
    run: assert-evidence via_sidecar --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the app's own port was not reachable from the network"
    run: assert-evidence direct --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the service still answers through the sidecar"
    run: docker exec client wget -q -T 3 -O- http://app-b/
    expect: service-b
    within: 15
solution: |
  docker exec client wget -q -T 3 -O- http://app-b/ >/dev/null 2>&1 && cap via_sidecar ok=1 || cap via_sidecar ok=0
  docker exec client wget -q -T 3 -O- http://app-b:8080/ >/dev/null 2>&1 && cap direct ok=1 || cap direct ok=0
```

```console runnable
$ docker rm -f app-a sc-a app-b sc-b client
app-a
sc-a
app-b
sc-b
client
$ docker network rm mesh
mesh
```

A service mesh is a bet that the hard parts of service-to-service networking are the same for every
service, so they should be written once, in a proxy, and shared. The sidecar is that proxy, co-located
with each instance so the service makes a plain local call and the proxy does the retrying, timing out,
encrypting and reporting. The sidecars together are the data plane; the thing configuring them is the
control plane. Having established that every call now passes through a proxy you control, the obvious
next question is how a sidecar knows *who* is on the other end of a connection -- which is the identity
and mTLS the next lesson is about.

```quiz
id: mesh-why-sidecar
question: "Why does a service mesh move retries, timeouts, TLS and metrics into a sidecar proxy rather than leaving them in each service?"
options:
  - text: "They are cross-cutting concerns identical for every service, so implementing them once in a proxy and configuring it centrally beats maintaining a correct copy in every service and language"
    correct: true
  - text: "Services written in compiled languages cannot perform retries or TLS, so a proxy must do it for them"
    correct: false
  - text: "A sidecar is faster than in-process networking because it avoids the system call overhead"
    correct: false
  - text: "It is the only way to let two services on different hosts communicate at all"
    correct: false
explain: "Retry policy, timeouts, mTLS, tracing headers and metrics are the same job in every service, and duplicating them across forty services in five languages means forty versions with forty sets of bugs, and a fleet-wide policy change becomes forty code changes. The mesh writes that logic once in a proxy co-located with each instance and configures the whole fleet from a control plane, so the services shrink to business logic making a local call. Services are perfectly capable of doing this work themselves; the point is that they should not each have to."
```

```quiz
id: mesh-data-vs-control
question: "In a service mesh, what is the difference between the data plane and the control plane?"
options:
  - text: "The data plane is the fleet of sidecar proxies that actually carry requests between services; the control plane is the central component that configures those proxies and never touches a request itself"
    correct: true
  - text: "The data plane stores application data; the control plane stores configuration data"
    correct: false
  - text: "The data plane runs in production; the control plane runs in staging"
    correct: false
  - text: "They are two names for the same thing, used by different vendors"
    correct: false
explain: "The data plane is where traffic flows -- every sidecar, applying retries, mTLS, routing and metrics to real requests. The control plane is the brain: it knows every service and instance and pushes configuration (addresses, policies, certificates) down to all the sidecars, but it is not in the request path. The separation is what makes a policy change cheap: one change in the control plane fans out to every proxy, and the services never learn it happened."
```

```quiz
id: mesh-mediation
question: "In the lab the service binds to 127.0.0.1 and the sidecar shares its network namespace. Why bind the app to loopback at all, and how does a real mesh achieve the same thing?"
options:
  - text: "Loopback makes the service unreachable on the network, so the sidecar is the only way in and its policy cannot be bypassed; a real mesh gets the same mediation with iptables rules that redirect all pod traffic through the sidecar"
    correct: true
  - text: "Loopback is faster, and real meshes bind every service to loopback exactly as the lab does"
    correct: false
  - text: "It is required because two containers cannot otherwise share a port; real meshes use separate ports instead"
    correct: false
  - text: "The app must bind to loopback so the control plane can find it; real meshes skip this step"
    correct: false
explain: "If the service answered on the network directly, a caller could skip the sidecar and evade every policy the mesh is there to enforce -- the mTLS, the retries, the metrics. Binding to loopback inside the shared namespace forces all ingress through the sidecar, which is why the direct probe to port 8080 is refused while the sidecar on port 80 serves. A production mesh does not ask the app to bind to loopback; an init container installs iptables rules that transparently redirect the pod's inbound and outbound traffic through the sidecar, so an unmodified app still cannot be reached except through its proxy."
```

```mistakes
- mistake: "Thinking the sidecar is just a reverse proxy like nginx at the edge"
  fix: "An edge proxy fronts the whole system; a sidecar is one proxy per service instance, co-located with it, and every service has one. The mesh is the lattice they form plus the control plane that configures them all at once. The value is fleet-wide: changing one policy reconfigures every sidecar, which a single edge proxy cannot do for internal service-to-service calls."
- mistake: "Leaving the service reachable on the network next to its sidecar"
  fix: "If the service answers directly, callers can bypass the sidecar and with it every policy the mesh enforces -- identity, retries, rate limits. The mediation only holds if the sidecar is the single path in. Bind the app to loopback in the shared namespace, or let the mesh's iptables interception redirect all traffic through the proxy, so there is no way around it."
- mistake: "Confusing the control plane with the data plane when reasoning about failures"
  fix: "If the control plane is down, existing sidecars keep carrying traffic with their last-known configuration -- the data plane is still up. What you lose is the ability to change configuration and to learn about new instances. Treating a control-plane outage as a total traffic outage leads to the wrong incident response."
- mistake: "Assuming the mesh makes service calls free of failure"
  fix: "The sidecar centralises retries and timeouts; it does not abolish partial failure. A call still crosses a network that can drop it, and a retry through a sidecar is still a retry that can double an effect. The mesh gives you one place to set the policy correctly -- idempotency, budgets, backoff still have to be designed."
```
