---
id: placement
title: Placement
summary: Left alone, the scheduler puts tasks wherever there is room. Real clusters need more say, such as keeping a database on the machines with fast disks, or spreading copies over racks so that one power failure cannot take them all. Steer tasks with node labels, constraints, spread preferences, per-node limits and reservations, and read why a task stays `Pending`.
minutes: 15
objectives:
  - Explain how the scheduler picks a node for each task
  - Label nodes and constrain services to them
  - Spread tasks over racks or zones with placement preferences
  - Cap tasks per node, reserve resources, and read why a task is `Pending`
sources:
  - title: "Deploy services: control service placement"
    url: https://docs.docker.com/engine/swarm/services/#control-service-placement
  - title: "Manage nodes in a swarm"
    url: https://docs.docker.com/engine/swarm/manage-nodes/
  - title: "docker service create"
    url: https://docs.docker.com/reference/cli/docker/service/create/
resources:
  - title: "docker service create: --constraint"
    url: https://docs.docker.com/reference/cli/docker/service/create/#constraint
    kind: reference
    note: "Every attribute a constraint can test, with examples."
  - title: "docker service create: --placement-pref"
    url: https://docs.docker.com/reference/cli/docker/service/create/#placement-pref
    kind: reference
    note: "How spread preferences divide tasks, including several preferences at once."
  - title: "Compose Deploy Specification"
    url: https://docs.docker.com/reference/compose-file/deploy/
    kind: reference
    note: "`placement` and `resources` for services in a stack."
---

## Where tasks go

For each new task, the scheduler first drops the nodes that cannot take it, then picks among the rest:

1. **Filters**: the node must be `Active` and `Ready`, pass the service's constraints, stay under its per-node limit, and have the CPU and memory the service reserves.
2. **Preferences**: if the service has spread preferences, the tasks are divided evenly over the values of a label.
3. **Spread**: among the nodes left, it prefers those running the fewest tasks of the service.

When no node passes the filters, the task waits in `Pending`, and `docker service ps --no-trunc` says why:

```console
$ docker service ps --no-trunc --format '{{.CurrentState}} {{.Error}}' big
Pending 2 seconds ago "no suitable node (insufficient resources on 3 nodes)"
```

That service asked for `--reserve-memory 100g`. A pending task starts by itself as soon as a node qualifies, so there is no error to see when you create it. Only `docker service ls` showing `0/1`, and `docker service ps`, give it away.

## Labels and constraints

Label a node from a manager:

```sh
docker node update --label-add zone=edge node3
```

Then constrain a service to it:

```sh
docker service create --name gateway --replicas 2 --constraint node.labels.zone==edge nginx:alpine
```

Both tasks run on node3, even though the others are idle. Constraints use `==` or `!=`, and a task must meet all of them:

| Attribute | Example |
| --- | --- |
| `node.role` | `node.role==worker` |
| `node.hostname`, `node.id` | `node.hostname!=node1` |
| `node.labels.<key>` | `node.labels.disk==ssd` |
| `node.platform.os`, `node.platform.arch` | `node.platform.arch==aarch64` |
| `engine.labels.<key>` | labels from the node's own `daemon.json` |

Prefer `node.labels` over `engine.labels` for anything that matters. Only managers can set node labels, while an engine label is whatever that machine says about itself.

Change the constraints of a running service with `--constraint-add` and `--constraint-rm`. That is an update, so the tasks are replaced one by one, as in [[swarm-fundamentals]], and land where the new rules allow.

```command
id: constraint-add
question: The service `web` already runs. Make it run on workers only.
accept: [docker service update --constraint-add node.role==worker web]
pattern: '^docker service update --constraint-add[ =]([''"]?)node\.role ?== ?worker\1 web$'
placeholder: docker service update …
```

```quiz
id: pending-why
question: A service's tasks stay `Pending`. The error says *scheduling constraints not satisfied on 3 nodes*. What is the likely cause?
options:
  - text: The service requires a label, role or hostname that no node has
    correct: true
  - The image cannot be pulled
  - The nodes are out of memory
  - The service has too many replicas
explain: Compare `docker service inspect` constraints with `docker node inspect` labels. A pull failure rejects tasks instead, and missing memory reads *insufficient resources*.
```

## Spread preferences

A constraint says where tasks **may** run. A **preference** says how to divide them. Put two racks behind the three nodes, node1 alone in rack `a`:

```sh
docker node update --label-add rack=a node1
docker node update --label-add rack=b node2
docker node update --label-add rack=b node3
docker service create --name api --replicas 4 --placement-pref spread=node.labels.rack nginx:alpine
```

The four tasks are split evenly over the **racks** first, two each, and then over the nodes inside each rack:

```console
$ docker service ps api --format '{{.Node}}' | sort | uniq -c
      2 node1
      1 node2
      1 node3
```

Without the preference, each node would get one task and a second on one of them, so rack `b` would hold three of the four. If rack `b` loses power, the preference leaves half the service running instead of a quarter.

- Nodes without the label count as one more group of their own.
- A preference never leaves a task pending. It only chooses among the nodes that pass the filters.
- Several `--placement-pref` options divide in order: by zone, then by rack inside each zone.

```quiz
id: spread-count
question: node1 is labelled `zone=a`, and node2 and node3 `zone=b`. A service with **6 replicas** and `--placement-pref spread=node.labels.zone` starts. How many tasks run on node1?
options:
  - "2"
  - text: "3"
    correct: true
  - "4"
  - "6"
explain: The six tasks are split evenly over the two zones, three each. node1 is alone in zone `a`, so it gets all three. node2 and node3 share the other three.
```

## Limits and reservations

- `--replicas-max-per-node 1` allows at most one task per node, for services where two copies on one machine make no sense.
- `--reserve-memory` and `--reserve-cpu` make the scheduler count what each task needs, so a node is never promised more than it has.
- `--limit-memory` and `--limit-cpu` cap what a running task may use, as `--memory` and `--cpus` do for a single container ([[configuring-containers]]).

Reservations decide **where** a task may go, and limits what it may do once there. A service with limits but no reservations can still pack ten memory-hungry tasks onto one node.

When the limit per node leaves some replicas nowhere to go, `docker service ls` says so:

```console
$ docker service create -d --name cache --replicas 4 --replicas-max-per-node 1 redis:alpine
$ docker service ls --format '{{.Name}} {{.Replicas}}'
cache 3/4 (max 1 per node)
$ docker service ps --no-trunc -f desired-state=running --format '{{.CurrentState}} {{.Error}}' cache | grep Pending
Pending 9 seconds ago "no suitable node (max replicas per node limit exceed)"
```

`-d` matters here. Without it, `docker service create` waits for the service to converge, and this one never will.

## In a stack

All of this has a place in a Compose file's `deploy` section:

```yaml
services:
  db:
    image: postgres:17
    deploy:
      replicas: 2
      placement:
        constraints: [node.labels.disk == ssd]
        preferences:
          - spread: node.labels.rack
        max_replicas_per_node: 1
      resources:
        reservations: { cpus: "0.5", memory: 512M }
        limits: { memory: 1G }
```

```mistakes
- **Constraints nobody can meet.** A typo such as `node.labels.dsik` leaves tasks pending forever, with no error on create. Check `docker service ps --no-trunc`.
- **Labelling after creating.** Tasks are placed when they start. Labels added later move nothing until the tasks are replaced, for example with `docker service update --force`.
- **Placing by engine labels** for anything sensitive. Any machine can claim them; only managers set node labels.
- **Limits without reservations.** Limits stop a task from taking too much, but only reservations stop the scheduler from overfilling a node.
```

## Practice

```task
id: edge-placement
title: Pin a service to labelled nodes
goal: |
  Label **node3** with `zone=edge`. Then create a service **gateway** with **2 replicas** of `nginx:alpine` that may run only on nodes labelled `zone=edge`.
hints: ["`--constraint node.labels.zone==edge`"]
setup: |
  @include shared/cluster.sh
checks:
  - name: node3 has the label zone=edge
    run: docker node inspect -f '{{index .Spec.Labels "zone"}}' node3
    expect: edge
  - name: gateway is constrained to zone=edge
    run: docker service inspect -f '{{join .Spec.TaskTemplate.Placement.Constraints ","}}' gateway
    match: 'node\.labels\.zone ?== ?edge'
  - name: Both tasks run on node3
    run: docker service ps gateway -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep Running | cut -d' ' -f1 | tr '\n' ' '
    expect: node3 node3
    within: 30
solution: |
  docker node update --label-add zone=edge node3
  docker service create --name gateway --replicas 2 --constraint node.labels.zone==edge nginx:alpine
```

```task
id: rack-spread
title: Spread over racks
goal: |
  Label **node1** `rack=a`, and **node2** and **node3** `rack=b`. Then create a service **api** with **4 replicas** of `nginx:alpine`, spread evenly over the racks.
hints:
  - "`--placement-pref spread=node.labels.rack`"
  - Label the nodes first. If `api` started before the labels, `docker service update --force api` places its tasks again.
setup: |
  @include shared/cluster.sh
checks:
  - name: The nodes are labelled a, b and b
    run: for n in node1 node2 node3; do docker node inspect -f '{{index .Spec.Labels "rack"}}' $n; done | tr '\n' ' '
    expect: a b b
  - name: api spreads over node.labels.rack
    run: docker service inspect -f '{{range .Spec.TaskTemplate.Placement.Preferences}}{{.Spread.SpreadDescriptor}}{{end}}' api
    expect: node.labels.rack
  - name: Rack a's only node runs half of the 4 tasks
    run: docker service ps api -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep -c '^node1 Running'
    expect: "2"
    within: 30
solution: |
  docker node update --label-add rack=a node1
  docker node update --label-add rack=b node2
  docker node update --label-add rack=b node3
  docker service create --name api --replicas 4 --placement-pref spread=node.labels.rack nginx:alpine
```

```task
id: one-per-node
title: One per node, and a task that waits
goal: |
  Create a service **cache** with **4 replicas** of `redis:alpine`, never more than **one per node**. With three nodes, one task has nowhere to go: find its reason with `docker service ps`.
hints:
  - "`--replicas-max-per-node 1`"
  - This service never converges, so create it with `-d`, or press Ctrl-C to stop waiting for it.
setup: |
  @include shared/cluster.sh
checks:
  - name: cache allows one task per node
    run: docker service inspect -f '{{.Spec.Mode.Replicated.Replicas}} {{.Spec.TaskTemplate.Placement.MaxReplicas}}' cache
    expect: 4 1
  - name: Three tasks run and the fourth waits
    run: docker service ls --filter name=cache --format '{{.Replicas}}'
    expect: 3/4 (max 1 per node)
    within: 30
  - name: The waiting task is Pending
    run: docker service ps cache -f desired-state=running --format '{{.CurrentState}}' | grep -c Pending
    expect: "1"
solution: |
  docker service create -d --name cache --replicas 4 --replicas-max-per-node 1 redis:alpine
  docker service ps --no-trunc cache
```
