---
id: quorum-and-recovery
title: Quorum and recovery
summary: Nodes fail. When a worker dies, the swarm moves its tasks and carries on. When too many managers die, the swarm keeps serving but can no longer change anything. Make both happen on purpose, and bring a swarm that lost its quorum back with `--force-new-cluster`.
minutes: 16
objectives:
  - Watch the swarm notice a failed node and replace its tasks
  - Explain quorum, and why managers come in odd numbers
  - Recognise a swarm that has lost its quorum, and what still works
  - Recover it with `docker swarm init --force-new-cluster`
sources:
  - title: "Administer and maintain a swarm of Docker Engines"
    url: https://docs.docker.com/engine/swarm/admin_guide/
  - title: "Raft consensus in swarm mode"
    url: https://docs.docker.com/engine/swarm/raft/
  - title: "How nodes work"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/nodes/
resources:
  - title: "docker swarm init: --force-new-cluster"
    url: https://docs.docker.com/reference/cli/docker/swarm/init/#force-new-cluster
    kind: reference
    note: "What the option keeps and what it throws away."
  - title: "Raft"
    url: https://raft.github.io/
    kind: reference
    note: "An interactive picture of leader election and log replication."
  - title: "In Search of an Understandable Consensus Algorithm"
    url: https://raft.github.io/raft.pdf
    kind: article
    note: "The Raft paper. Section 5 explains elections and why a majority is needed."
---

## Failing on purpose

To see failures, you need to cause them. In this sandbox, `sandbox-dockerd stop` stops a node's Docker Engine and keeps it stopped, as `systemctl stop docker` or a crash would, and `sandbox-dockerd start` starts it again. From node1, run it on another node with ssh:

```sh
ssh node3 sandbox-dockerd stop
```

The machine stays up, so you can still `ssh` into it. For the swarm, the node is gone.

## When a worker fails

Every node sends the managers a heartbeat, every 5 seconds by default. When a node misses a few, the managers mark it `Down` and start its tasks on other nodes. Stopping Docker on node3, with `web` running one task on each node, looks like this:

```console
$ docker node ls --format '{{.Hostname}} {{.Status}}'
node1 Ready
node2 Ready
node3 Down
$ docker service ps web --format '{{.Node}} {{.DesiredState}} {{.CurrentState}}'
node1 Running Running 25 seconds ago
node2 Running Running 25 seconds ago
node2 Running Running less than a second ago
node3 Shutdown Running 25 seconds ago
```

In this sandbox, node3 showed `Down` after about 12 seconds, and its task ran again on node2 after about 18. The old task on node3 still says `Running`: the managers cannot reach node3 to hear otherwise, so they only set its desired state to `Shutdown`. For the same reason, `docker service ls` can show `4/3` for a while.

When node3 comes back, it hears that the task should stop, stops it, and is `Ready` again, with nothing to run. As the last lesson showed, the swarm does not move tasks back.

## Quorum

Managers store the swarm's state with Raft, and Raft only changes anything when a **majority** of the managers agree. A majority of what the swarm was told to expect, not of those still alive:

| Managers | Majority | Survives losing |
| --- | --- | --- |
| 1 | 1 | none |
| 3 | 2 | 1 |
| 4 | 3 | 1 |
| 5 | 3 | 2 |
| 7 | 4 | 3 |

A fourth manager adds nothing: four still survive only one failure, with one more machine that can fail. The same arithmetic splits a network: if a link breaks and leaves two managers on one side and one on the other, the side with two keeps working and the other waits.

When the **leader** fails but a majority is left, the others elect a new one within seconds, and nothing is lost.

```quiz
id: five-managers
question: A swarm has 5 managers. Two of them fail at the same time. What happens?
options:
  - text: The swarm keeps working, because 3 of 5 is a majority
    correct: true
  - The swarm stops accepting changes until one comes back
  - The running tasks stop
  - The remaining 3 managers become a new swarm of 3, with a majority of 2
explain: Five managers survive two failures. The majority is counted from the five the swarm expects, so a third failure would stop it, even though two managers would still be running.
```

## Losing the quorum

With three managers, stopping two leaves one, and one of three is not a majority:

```console
$ docker node ls
Error response from daemon: rpc error: code = Unknown desc = The swarm does not have a leader. It's possible that too few managers are online. Make sure more than half of the managers are online.
```

What still works, and what does not:

- **Running containers keep running**, and the routing mesh keeps sending them requests.
- **Nothing can change.** No service can be created, scaled or updated. A task that fails is not replaced. Secrets and configs cannot be added.

The first choice is always to bring the managers back. Once a majority is online, they elect a leader, and the swarm carries on as if nothing happened.

## Forcing a new cluster

If the lost managers are gone for good, a surviving manager can start over from its own copy of the state:

```sh
docker swarm init --force-new-cluster
```

It keeps the services, networks, secrets, configs and nodes it knows about, and makes itself the **only manager** of a swarm of one manager, so it has a quorum again. It took about 15 seconds in this sandbox. Then:

- Nodes that come back join again. A lost manager that still has its state even returns as a manager, as its entry says it is one.
- Nodes that never come back stay listed. Demote them, then remove them with `docker node rm --force`.
- Promote new managers until you have three or five again.

Use it only when the majority is really gone. The new cluster starts from this manager's copy of the state, so changes that had not reached it yet are lost, and managers that were only cut off fall in line with it when they return.

```mistakes
- **Two managers.** They survive no failure at all, since either one failing leaves one of two, and that is no majority. One manager is as safe, and three are safer.
- **Forcing a new cluster during a blip.** Managers that are only slow or cut off come back on their own, with nothing lost. Forcing a new cluster first can throw away changes the surviving manager had not received.
- **Restarting every manager at once** for an upgrade. Restart one, wait until it is `Reachable` again, then the next.
- **Trusting `docker service ls` while a node is down.** It still counts that node's tasks as running. `docker service ps` shows what the managers want and what they last heard.
```

## Practice

```task
id: worker-fails
title: A worker fails
goal: |
  A service **web** runs three tasks, one per node. Stop Docker on **node3**, then watch the managers mark it `Down` and run all three tasks on node1 and node2. Leave node3 stopped.
hints:
  - "`ssh node3 sandbox-dockerd stop`"
  - "`docker node ls` and `docker service ps web` show the swarm catching up. It takes about 20 seconds."
setup: |
  @include shared/cluster.sh
  # node2 and node3 as workers, and web spread over all three nodes
  docker node demote node2 node3 >/dev/null 2>&1
  @include shared/web.sh
checks:
  - name: node3 is Down
    run: docker node inspect -f '{{.Status.State}}' node3
    expect: down
    within: 40
  - name: Three tasks of web run on node1 and node2
    run: docker service ps web -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep -v '^node3' | grep -c Running
    expect: "3"
    within: 40
  - name: node1 and node2 still serve on port 8080
    run: for n in node1 node2; do wget -qO- -T 3 http://$n:8080; done | grep -c '<h1>Welcome to nginx'
    expect: "2"
    within: 20
solution: |
  ssh node3 sandbox-dockerd stop
  docker node ls
  docker service ps web
```

```task
id: lose-quorum
title: Lose the quorum
goal: |
  The swarm now has three managers. Stop Docker on **node2** and **node3**, then try `docker node ls` on node1. It has no majority left, so it cannot answer, but web keeps serving.
hints:
  - "`ssh node2 sandbox-dockerd stop`, then the same for node3."
  - The swarm notices within about 10 seconds.
setup: |
  @include shared/cluster.sh
  @include shared/web.sh
  @include shared/three-managers.sh
checks:
  - name: Docker is stopped on node2 and node3
    run: for n in node2 node3; do ssh -n $n docker info >/dev/null 2>&1 && echo running || echo stopped; done | tr '\n' ' '
    expect: stopped stopped
  - name: node1 says the swarm has no leader
    run: docker node ls 2>&1 >/dev/null | grep -o 'does not have a leader'
    expect: does not have a leader
    within: 40
  - name: node1 still serves web on port 8080
    run: wget -qO- -T 2 http://node1:8080 | grep -c '<h1>Welcome to nginx'
    expect: "1"
    within: 20
solution: |
  ssh node2 sandbox-dockerd stop
  ssh node3 sandbox-dockerd stop
  docker node ls
```

```task
id: force-new-cluster
title: Recover with a new cluster
goal: |
  Make node1 a working manager again with `docker swarm init --force-new-cluster`. Then start Docker on **node2** and **node3**, and wait until they are back as reachable managers and web runs 3 of 3.
hints:
  - "`ssh node2 sandbox-dockerd start`"
  - The returning managers take up to half a minute to show `Reachable`.
setup: |
  # start from where the last task ended: three managers, two of them stopped
  if docker node ls >/dev/null 2>&1; then
    @include shared/cluster.sh
    @include shared/web.sh
    @include shared/three-managers.sh
    for n in node2 node3; do ssh -n $n sandbox-dockerd stop; done
    for i in $(seq 40); do docker node ls >/dev/null 2>&1 || break; sleep 1; done
  fi
checks:
  - name: node1 is the leader again
    run: docker node inspect -f '{{.ManagerStatus.Leader}}' node1
    expect: "true"
  - name: node2 and node3 are back as reachable managers
    run: docker node ls -f role=manager --format '{{.ManagerStatus}}' | sort | tr '\n' ' '
    expect: Leader Reachable Reachable
    within: 60
  - name: web runs 3 of 3
    run: docker service ls --filter name=web --format '{{.Replicas}}'
    expect: 3/3
    within: 60
solution: |
  docker swarm init --force-new-cluster
  ssh node2 sandbox-dockerd start
  ssh node3 sandbox-dockerd start
  docker node ls
```
