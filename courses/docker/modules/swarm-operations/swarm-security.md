---
id: swarm-security
title: Swarm security
summary: A swarm encrypts and authenticates its own management traffic from the moment it starts, but not your applications' traffic, and its join tokens and certificates are only as safe as you keep them. Rotate a leaked join token, shorten certificate lifetimes and replace the root CA, and encrypt an overlay network.
minutes: 15
objectives:
  - Say what a swarm secures by default, and what it leaves to you
  - Rotate join tokens, and explain what a leaked one allows
  - Read a node's certificate, shorten certificate lifetimes and rotate the root CA
  - Encrypt application traffic on an overlay network
sources:
  - title: "Manage swarm security with public key infrastructure (PKI)"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/pki/
  - title: "Overlay network driver: encrypt traffic on an overlay network"
    url: https://docs.docker.com/engine/network/drivers/overlay/#encrypt-traffic-on-an-overlay-network
  - title: "docker swarm join-token"
    url: https://docs.docker.com/reference/cli/docker/swarm/join-token/
  - title: "docker swarm ca"
    url: https://docs.docker.com/reference/cli/docker/swarm/ca/
resources:
  - title: "Swarm tutorial: open protocols and ports between the hosts"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/#open-protocols-and-ports-between-the-hosts
    kind: docs
    note: "The ports and protocols nodes need between them, and nothing else."
  - title: "Protect the Docker daemon socket"
    url: https://docs.docker.com/engine/security/protect-access/
    kind: docs
    note: "Access to a manager's socket is control over the whole swarm; this is how to limit it."
---

## What the swarm does for you

From `docker swarm init` on, without any option:

- **Every node has a certificate** from the swarm's own root CA, with its node ID and role in it. Management traffic between nodes is mutually authenticated and encrypted with TLS.
- **Certificates renew themselves**, well before they expire, every 90 days by default.
- **The Raft log is encrypted** on each manager's disk, and autolock can lock its key (last lesson).
- **Secrets** are encrypted in the Raft log and in transit, and only reach nodes that run a task using them ([[swarm-fundamentals]]).

What it does not do: **application traffic** between containers on an overlay network crosses the network between nodes unencrypted, unless you ask. And anyone who can reach a manager's Docker socket can run anything, anywhere: a global service with `/` bind-mounted is root on every node. Guard managers' sockets as you would root passwords.

## Join tokens

A join token has two parts after the prefix:

```text
SWMTKN-1-3ldhllv1jian...-9dfozrxbgq7s...
         └ root CA hash ┘ └ secret ┘
```

The joining node uses the first part to check it is talking to the right swarm, and the manager uses the second to decide whether to let it in. There is one token for workers and another for managers. With either, anyone who can reach port 2377 on a manager can join, and a manager token gives them the whole swarm.

If a token leaks, rotate it:

```sh
docker swarm join-token --rotate worker
```

Nodes already in the swarm are not affected; a join token is only used to join. The old token stops working at once:

```console
$ docker swarm join --token SWMTKN-1-3ldhllv1jian... node1:2377
Error response from daemon: rpc error: code = InvalidArgument desc = A valid join token is necessary to join this cluster
```

Treat the manager token as the more precious one: fetch it when you add a manager, and rotate it after.

```quiz
id: token-leak
question: The worker join token was pasted in a public chat. You rotate it. What happens to the workers that already joined with it?
options:
  - text: Nothing. They stay in the swarm, and only new joins need the new token
    correct: true
  - They are disconnected until they join again with the new token
  - They become managers
  - They are removed from the swarm
explain: A join token is only checked when a node joins. After that, a node proves who it is with its certificate.
```

## Certificates

Each node's certificate lives in `/var/lib/docker/swarm/certificates`:

```console
$ openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -subject -issuer -enddate
subject=O=l2vvm0yo8ss7bqya549s2mzto, OU=swarm-manager, CN=auapdswmkaicj5fjx611ssu9w
issuer=CN=swarm-ca
notAfter=Dec 27 00:41:00 2026 GMT
```

`O` is the swarm's ID, `OU` the node's role and `CN` its node ID. The role is part of what the CA signed, which is why a worker cannot pretend to be a manager. When a node is promoted or demoted, it gets a new certificate with the new role.

Shorter lifetimes limit how long a stolen certificate is worth anything:

```sh
docker swarm update --cert-expiry 720h
```

The setting applies to the **next** certificate each node gets. The current ones keep their dates until they renew.

If a manager's disk or keys may have leaked, replace the root CA itself:

```sh
docker swarm ca --rotate
```

The swarm makes a new root CA, gives every node a new certificate signed by it, and then stops trusting the old one. It took a few seconds for three nodes here. Both join tokens change too, since they carry the CA's hash. Each node's `Description.TLSInfo` in `docker node inspect` shows the root it trusts, which is how to tell when every node has moved over.

A swarm can also use a CA you run, with `docker swarm init --external-ca`, when certificates must come from your organisation's PKI.

## Encrypted overlay networks

Encrypt application traffic when you create the network:

```sh
docker network create -d overlay --opt encrypted secure-net
```

Traffic between tasks on different nodes then travels in IPsec tunnels, with keys the managers make and change regularly. Traffic between tasks on the same node never leaves it, and is not encrypted.

- It costs CPU on every packet. Encrypt the networks that carry sensitive data, not all of them by default.
- The nodes' firewalls must let IPsec ESP (IP protocol 50) through, besides the usual ports.
- Windows nodes do not support it: they join the network and quietly cannot talk on it.
- `docker network inspect` lists `encrypted` among the network's options.

```mistakes
- **Keeping the manager token around.** Anyone with it and a route to port 2377 gets the whole swarm. Rotate it after each use.
- **Opening swarm ports to the world.** 2377, 7946 and 4789 are for the nodes alone. Firewall them to the nodes' addresses.
- **Assuming overlays are encrypted.** The management traffic is; your containers' traffic is not, until you add `--opt encrypted`.
- **Expecting `--cert-expiry` to act at once.** It shapes the next certificates. Rotate the CA, or wait for renewal.
```

## Practice

```task
id: rotate-join-token
title: A leaked join token
goal: |
  The worker join token was pasted in a public chat. Rotate it, so that it no longer lets anyone join. The nodes already in the swarm must stay.
hints: ["`docker swarm join-token --rotate …`"]
setup: |
  @include shared/cluster.sh
  docker swarm join-token -q worker >/root/lab/swarm/leaked-token
checks:
  - name: The worker token is not the leaked one
    run: '[ "$(docker swarm join-token -q worker)" != "$(cat /root/lab/swarm/leaked-token)" ] && echo rotated'
    expect: rotated
  - name: All three nodes are still in the swarm
    run: docker node ls --format '{{.Hostname}} {{.Status}}' | sort | tr '\n' ' '
    expect: node1 Ready node2 Ready node3 Ready
solution: docker swarm join-token --rotate worker
```

```task
id: rotate-ca
title: Shorter certificates from a new CA
goal: |
  Make node certificates last **30 days** (720 hours). Then rotate the root CA, so that every node gets a new certificate, from a new CA, that expires within 30 days.
hints:
  - "`docker swarm update --cert-expiry …`"
  - The lifetime applies to new certificates only, so set it before you rotate.
setup: |
  @include shared/cluster.sh
  docker info -f '{{.Swarm.Cluster.TLSInfo.TrustRoot}}' >/root/lab/swarm/old-root.pem
checks:
  - name: Certificates last 720 hours
    run: docker info -f '{{.Swarm.Cluster.Spec.CAConfig.NodeCertExpiry}}'
    expect: 720h0m0s
  - name: The root CA is new
    run: '[ "$(docker info -f "{{.Swarm.Cluster.TLSInfo.TrustRoot}}")" != "$(cat /root/lab/swarm/old-root.pem)" ] && echo rotated'
    expect: rotated
  - name: Every node trusts the new root
    run: root=$(docker info -f '{{.Swarm.Cluster.TLSInfo.TrustRoot}}'); for n in node1 node2 node3; do [ "$(docker node inspect -f '{{.Description.TLSInfo.TrustRoot}}' $n)" = "$root" ] && echo new || echo old; done | tr '\n' ' '
    expect: new new new
    within: 30
  - name: node1's certificate expires within 30 days
    run: openssl x509 -in /var/lib/docker/swarm/certificates/swarm-node.crt -noout -checkend 2678400 >/dev/null && echo later || echo soon
    expect: soon
    within: 30
solution: |
  docker swarm update --cert-expiry 720h
  docker swarm ca --rotate
```

```task
id: encrypted-net
title: An encrypted network
goal: |
  Create an **encrypted**, **attachable** overlay network **secure-net**. Run a service **internal** on it: 2 replicas of `nginx:alpine`, one on node2 and one on node3, never on node1. A container on node1 attached to secure-net must reach it at `http://internal`.
hints:
  - "`--opt encrypted --attachable`"
  - "`--constraint node.hostname!=node1` and `--replicas-max-per-node 1`"
setup: |
  @include shared/cluster.sh
  for n in node2 node3; do docker node update --availability active $n >/dev/null; done
checks:
  - name: secure-net is an encrypted, attachable overlay
    run: docker network inspect -f '{{.Driver}} {{.Attachable}}{{range $k, $v := .Options}}{{if eq $k "encrypted"}} encrypted{{end}}{{end}}' secure-net
    expect: overlay true encrypted
  - name: internal is attached to secure-net
    run: '[ "$(docker service inspect -f "{{range .Spec.TaskTemplate.Networks}}{{.Target}}{{end}}" internal)" = "$(docker network inspect -f "{{.ID}}" secure-net)" ] && echo attached'
    expect: attached
  - name: Its tasks run on node2 and node3
    run: docker service ps internal -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep Running | cut -d' ' -f1 | sort | tr '\n' ' '
    expect: node2 node3
    within: 30
  - name: node1 reaches internal over secure-net
    run: docker run --rm --network secure-net nginx:alpine wget -qO- -T 3 http://internal | grep -c '<h1>Welcome to nginx'
    expect: "1"
    within: 30
solution: |
  docker network create -d overlay --opt encrypted --attachable secure-net
  docker service create --name internal --replicas 2 --replicas-max-per-node 1 --constraint node.hostname!=node1 --network secure-net nginx:alpine
```
