---
id: swarm-cluster
title: Build a swarm
summary: Everything so far ran on one Docker Engine, and if that machine dies, so does the app. Swarm mode, built into every Engine, joins several of them into one cluster that keeps services running across machines. Build a three-node swarm with one manager and two workers, and learn what each role does.
minutes: 14
objectives:
  - Explain what an orchestrator adds to a single Engine
  - Tell managers from workers, and size managers for fault tolerance
  - Create a swarm with `docker swarm init` and join nodes with a token
  - List nodes, read their status, and leave a swarm
sources:
  - title: "Swarm mode overview"
    url: https://docs.docker.com/engine/swarm/
  - title: "Swarm mode key concepts"
    url: https://docs.docker.com/engine/swarm/key-concepts/
  - title: "How nodes work"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/nodes/
  - title: "Create a swarm"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/create-swarm/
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
    note: "The orchestration library swarm mode is built from."
---

## One engine is one point of failure

Every container so far ran on one Engine. If that machine reboots, crashes or fills its disk, the app is gone, and nothing starts it anywhere else. An **orchestrator** runs your workload across a group of machines and keeps it the way you described it:

- **Desired state.** You say "three copies of this image, on port 8080", and it makes that true and keeps it true.
- **Scheduling.** It picks which machine runs each copy.
- **Self-healing.** When a container or a whole machine dies, it starts replacements elsewhere.

**Swarm mode** is Docker's own orchestrator, part of every Docker Engine, with nothing extra to install. Kubernetes does the same job with more machinery. Swarm mode is the shortest path to the ideas, and it runs real production clusters.

```diagram swarm-cluster
The docker CLI talks to a manager; managers keep the state and hand tasks to every node.
```

## Managers and workers

A swarm is a set of **nodes**, each a Docker Engine in swarm mode:

- **Managers** keep the cluster state, accept `docker service` and `docker node` commands, and schedule work. They agree on the state with the **Raft** consensus algorithm, and one of them is the **leader**.
- **Workers** run the containers they are given, and nothing else. Managers run containers too, unless you tell them not to.

Raft needs a majority of the managers, a **quorum**, to change anything. With `N` managers the swarm survives `(N-1)/2` of them failing:

| Managers | Majority | Survives losing |
| --- | --- | --- |
| 1 | 1 | none: fine for learning, not for production |
| 3 | 2 | 1 |
| 5 | 3 | 2 |

An even number buys nothing: 4 managers need 3 to agree, so they still survive only 1 failure. Docker recommends 3 or 5 managers, and no more than 7.

```quiz
id: quorum
question: A swarm has 3 managers. How many can fail before the swarm can no longer change its state?
options:
  - text: One; losing a second leaves no majority
    correct: true
  - None
  - Two
  - All three, because the workers take over
explain: Two of three is a majority. With one left, running containers keep running, but nothing can be scheduled or changed until a majority is back.
```

## Create the swarm

This lesson's sandbox has three nodes, `node1`, `node2` and `node3`, each a separate Engine with its own terminal tab. On node1:

```sh
docker swarm init
```

```console
Swarm initialized: current node (o3lqp7llregx1me9kie46htv9) is now a manager.

To add a worker to this swarm, run the following command:

    docker swarm join --token SWMTKN-1-5j8x...-0kfd... 172.19.0.2:2377

To add a manager to this swarm, run 'docker swarm join-token manager' and follow the instructions.
```

node1 is now the swarm's first manager, and its leader. The printed command is what another Engine runs to join. Its **token** names both the swarm and the role: one token makes workers, another makes managers. A manager prints either again at any time:

```sh
docker swarm join-token worker
```

`-q` prints only the token, for scripts. A machine with several network interfaces needs `--advertise-addr` to say which address the other nodes should use. The sandbox nodes have one, so Docker picks it.

```tip Ports a swarm needs
Between nodes: **2377/tcp** for cluster management, **7946/tcp and udp** for nodes finding each other, and **4789/udp** for overlay network traffic. On real machines, open these between the nodes and nowhere else.
```

## Join the workers

Switch to node2's tab and run the join command node1 printed. `node1:2377` works as the address:

```sh node=2
docker swarm join --token <worker token> node1:2377
```

The sandbox nodes also reach each other over ssh, the way you would administer real servers, which saves copying the token by hand. From node1:

```console
$ ssh node3 docker swarm join --token $(docker swarm join-token -q worker) node1:2377
This node joined a swarm as a worker.
```

The `$(…)` runs on node1, so node3 receives the token itself. In a loop or a script, add `-n`: without it, ssh reads your terminal's input and swallows the commands meant to run after it.

Back on the manager:

```console
$ docker node ls
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
o3lqp7llregx1me9kie46htv9 *   node1      Ready     Active         Leader           29.8.1
xtgydt9466cb8u623sc3vcr1x     node2      Ready     Active                          29.8.1
5rk0qcl1wpglqa5mw2co95nw9     node3      Ready     Active                          29.8.1
```

- `*` marks the node you are on.
- **STATUS** is whether the managers hear from the node: `Ready` or `Down`.
- **AVAILABILITY** is whether it takes new work: `Active`, `Pause` or `Drain` ([[swarm-operations]]).
- **MANAGER STATUS** is empty for workers, and `Leader` or `Reachable` for managers.

Node and service commands work only on a manager. On a worker, `docker node ls` fails with *This node is not a swarm manager*.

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
  - It lists every node
  - It lists only node2
  - text: It fails, because only managers hold the cluster state
    correct: true
  - It promotes node2 to a manager
explain: Run node and service commands on a manager, or point your CLI at one with `docker -H ssh://node1` or a context.
```

## Leaving a swarm

- A worker leaves with `docker swarm leave`. The managers then list it as `Down` until you remove it with `docker node rm`.
- A manager needs `docker swarm leave --force`, because leaving can cost the quorum. When the last manager leaves, the swarm is gone.
- `docker info -f '{{.Swarm.LocalNodeState}}'` prints `active` or `inactive`, and `{{.Swarm.ControlAvailable}}` says whether the node is a manager.

Resetting the sandbox makes every node leave its swarm, so each lesson in this module starts fresh. Tasks that need a cluster have a button that builds one.

```mistakes
- **An even number of managers.** Four survive no more failures than three, and need more of them to agree.
- **One manager in production.** If it dies, nothing can be scheduled or changed. Containers keep running, but nobody manages them.
- **Handing out the manager token.** It lets any Engine join with full control of the swarm. Rotate a leaked token with `docker swarm join-token --rotate manager`.
- **Skipping `--advertise-addr`** on machines with several interfaces, so the other nodes get an address they cannot reach.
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
