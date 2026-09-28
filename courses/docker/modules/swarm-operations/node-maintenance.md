---
id: node-maintenance
title: Node maintenance
summary: Machines need patches, reboots and, one day, replacing. Take a node out of service without dropping its work, bring it back and rebalance, add and remove managers, and retire a node from the swarm cleanly.
minutes: 14
objectives:
  - Drain and pause nodes, and bring them back into service
  - Rebalance a service after a node returns
  - Promote and demote managers, and keep managers free of work
  - Remove a node from the swarm for good
sources:
  - title: "Manage nodes in a swarm"
    url: https://docs.docker.com/engine/swarm/manage-nodes/
  - title: "Drain a node on the swarm"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/drain-node/
  - title: "Administer and maintain a swarm of Docker Engines"
    url: https://docs.docker.com/engine/swarm/admin_guide/
resources:
  - title: "docker node update"
    url: https://docs.docker.com/reference/cli/docker/node/update/
    kind: reference
    note: "Availability, labels and roles, all changed from a manager."
  - title: "docker node rm"
    url: https://docs.docker.com/reference/cli/docker/node/rm/
    kind: reference
    note: "Removing nodes, and when `--force` is needed."
  - title: "Raft consensus in swarm mode"
    url: https://docs.docker.com/engine/swarm/raft/
    kind: docs
    note: "Why managers need a majority, and what that means for their number."
---

## Availability

A node's **availability** says whether it gets work:

| Availability | New tasks | Tasks already there |
| --- | --- | --- |
| `active` | yes | keep running |
| `pause` | no | keep running |
| `drain` | no | stopped and started on other nodes |

Before patching or rebooting node2, drain it:

```sh
docker node update --availability drain node2
```

The tasks of replicated services move to the other nodes; tasks of global services on node2 simply stop. A service with a single replica is down for the moment between its old task stopping and its new one starting, which is one more reason to run at least two.

`docker node ls` shows `Drain` in the `AVAILABILITY` column, and `docker node ps node2` lists what is still being shut down there. Once it lists nothing running, node2 is yours to reboot.

```command
id: drain-cmd
question: Stop giving node3 work and move its tasks elsewhere, before shutting it down.
accept: [docker node update --availability drain node3]
pattern: '^docker node update --availability[ =]drain node3$'
placeholder: docker node …
```

## Back in service

When node2 is patched, make it active again:

```sh
docker node update --availability active node2
```

node2 is empty now, and the swarm leaves it that way: it **never moves running tasks** just to even things out, because moving a task means stopping it. New tasks, from scaling, updates or failures elsewhere, go to node2 first. To rebalance a service now, replace all its tasks with a rolling update:

```sh
docker service update --force web
```

`--force` makes an update with nothing changed. Each replacement task is placed from scratch, so the empty node gets its share. It is a rolling update like any other, with the service's parallelism and delay.

```quiz
id: drain-vs-pause
question: You want node2 to stop receiving new tasks, but its running tasks must not move. Which availability?
options:
  - text: "`pause`"
    correct: true
  - "`drain`"
  - "`active`"
  - "`docker swarm leave` on node2"
explain: "`pause` stops new work only. `drain` also moves what is running."
```

## Managers

[[swarm-fundamentals]] said a production swarm wants 3 or 5 managers. Turn workers into managers, and back:

```sh
docker node promote node2 node3
docker node demote node3
```

A promoted node is a manager at once, but it only counts towards the quorum once it has caught up with the Raft log and shows `Reachable` in `docker node ls`. On a busy swarm that takes a moment, so check before you rely on it.

- Managers run tasks too. In production, drain them, so a busy app never slows the Raft store down. `docker node update --availability drain node1` keeps node1 managing while the workers do the work.
- Spread managers over failure zones. Three managers in one rack fail together.
- Demote a manager before removing it, so the swarm shrinks its quorum cleanly.

## Removing a node

Retiring node3 takes three steps:

1. If it is a manager, demote it: `docker node demote node3`.
2. On node3, leave the swarm: `docker swarm leave`.
3. On a manager, delete its entry: `docker node rm node3`.

Leaving does not delete the entry. The node shows as `Down` in `docker node ls` about ten seconds after it leaves, and `docker node rm` refuses a node that is not `Down` yet:

```console
$ docker node rm node3
Error response from daemon: rpc error: code = FailedPrecondition desc = node ikn9mlvfihaof4mbr9v23o4gf is not down and can't be removed
```

A node that died without leaving never answers again: remove it with `docker node rm --force`. Either way, the machine can join again later with a join token, and gets a new node ID.

```quiz
id: leave-manager
question: node2 is one of three managers. You run `docker swarm leave` on it. What happens?
options:
  - text: It refuses, and says to demote the node first or use `--force`
    correct: true
  - node2 leaves, and the swarm has two managers
  - node2 becomes a worker
  - The swarm loses its quorum
explain: A manager leaving could cost the swarm its quorum, so the Engine asks you to demote it first. `--force` leaves anyway, and the other managers keep listing node2 as an `Unreachable` manager, counted in the quorum, until you demote it and remove it with `docker node rm --force`.
```

```mistakes
- **Expecting a rebalance** after a node comes back. The swarm only places new tasks. Use `docker service update --force` when it matters.
- **Rebooting without draining.** The tasks do come back elsewhere, but only after the swarm notices the node is down, and connections to them break mid-request.
- **Removing managers without demoting.** The swarm keeps counting them for its quorum until they are gone from `docker node ls`.
- **Promoting and immediately stopping.** A manager that is not `Reachable` yet has not joined the Raft store, so it adds nothing to the quorum.
```

## Practice

```task
id: drain-node
title: Maintenance on node2
goal: |
  A service **web** runs 3 replicas. Drain **node2** so its task moves to the other nodes, and make sure web still runs all 3.
hints: ["`docker node update --availability …`"]
setup: |
  @include shared/cluster.sh
  docker service inspect web >/dev/null 2>&1 || docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
  docker node update --availability active node2 >/dev/null
checks:
  - name: node2 is drained
    run: docker node inspect -f '{{.Spec.Availability}}' node2
    expect: drain
  - name: No task of web runs on node2
    run: docker service ps web -f desired-state=running --format '{{.Node}}' | grep -c node2
    expect: "0"
  - name: web still runs 3 of 3
    run: docker service ls --filter name=web --format '{{.Replicas}}'
    expect: 3/3
    within: 30
solution: docker node update --availability drain node2
```

```task
id: back-in-service
title: Back in service, rebalanced
goal: |
  Make **node2** active again, then rebalance **web** so that node2 runs one of its tasks again.
hints: ["The swarm does not move tasks by itself. `docker service update --force` replaces them."]
setup: |
  @include shared/cluster.sh
  # without the last task's web, start from where it ended: node2 drained, web elsewhere
  if ! docker service inspect web >/dev/null 2>&1; then
    docker node update --availability drain node2 >/dev/null
    docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
  fi
checks:
  - name: node2 is active
    run: docker node inspect -f '{{.Spec.Availability}}' node2
    expect: active
  - name: A task of web runs on node2
    run: docker service ps web -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep -c '^node2 Running'
    match: '[1-9]'
    within: 30
solution: |
  docker node update --availability active node2
  docker service update --force web
```

```task
id: three-managers
title: Three managers
goal: Promote **node2** and **node3**, so the swarm has three managers and survives losing one.
hints: ["`docker node promote` takes several nodes at once."]
setup: |
  @include shared/cluster.sh
checks:
  - name: node2 and node3 are managers
    run: docker node ls -f role=manager --format '{{.Hostname}}' | sort | tr '\n' ' '
    expect: node1 node2 node3
  - name: All three are reachable, one of them the leader
    run: docker node ls -f role=manager --format '{{.ManagerStatus}}' | sort | tr '\n' ' '
    expect: Leader Reachable Reachable
    within: 30
solution: docker node promote node2 node3
```

```task
id: retire-node
title: Retire node3
goal: |
  node3 is being replaced. Remove it from the swarm cleanly: demote it if it is a manager, make it leave, and delete its entry, so `docker node ls` lists only node1 and node2.
hints:
  - Run `docker swarm leave` on node3 with `ssh node3 …`.
  - "`docker node rm` works once node3 shows `Down`, about ten seconds after it leaves."
setup: |
  @include shared/cluster.sh
checks:
  - name: node3 has left the swarm
    run: ssh -n node3 docker info -f '{{.Swarm.LocalNodeState}}'
    expect: inactive
  - name: The swarm lists node1 and node2 only
    run: docker node ls --format '{{.Hostname}}' | sort | tr '\n' ' '
    expect: node1 node2
  - name: Every manager left is reachable
    run: docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -cv -e Leader -e Reachable
    expect: "0"
solution: |
  docker node demote node3
  ssh node3 docker swarm leave
  until docker node ls --format '{{.Hostname}} {{.Status}}' | grep -q 'node3 Down'; do sleep 1; done
  docker node rm node3
```
