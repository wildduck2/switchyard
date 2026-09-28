---
id: services-and-tasks
title: Services, tasks and scaling
summary: On a swarm you stop starting containers and start declaring services. A service says what to run and how many copies; the swarm turns it into tasks, places them on nodes and replaces any that die. Create a replicated service, scale it, run one on every node, and watch the swarm heal itself.
minutes: 15
objectives:
  - Create a replicated service and read `docker service ls` and `docker service ps`
  - Explain how services, tasks and containers relate
  - Scale a service, and run a global service on every node
  - Watch the swarm replace a task that dies, and know the restart options
sources:
  - title: "Deploy services to a swarm"
    url: https://docs.docker.com/engine/swarm/services/
  - title: "How services work"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/services/
  - title: "docker service create"
    url: https://docs.docker.com/reference/cli/docker/service/create/
resources:
  - title: "docker service ps"
    url: https://docs.docker.com/reference/cli/docker/service/ps/
    kind: reference
    note: "Filters and formats for the task list, including desired-state."
  - title: "docker service logs"
    url: https://docs.docker.com/reference/cli/docker/service/logs/
    kind: reference
    note: "Logs from every task of a service, wherever it runs."
  - title: "Deploy a service to the swarm"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/deploy-service/
    kind: guide
    note: "The official tutorial for the same steps, with its follow-ups on scaling and deleting."
---

## From containers to services

`docker run` starts one container on one Engine and then forgets about it. On a swarm you create a **service** on a manager:

```sh
docker service create --name web --replicas 3 --publish 8080:80 nginx:alpine
```

It shows a progress bar per replica and returns once all three run. Then:

```console
$ docker service ls
ID             NAME      MODE         REPLICAS   IMAGE          PORTS
q5f3wzq1mh0d   web       replicated   3/3        nginx:alpine   *:8080->80/tcp
$ docker service ps web
ID             NAME      IMAGE          NODE      DESIRED STATE   CURRENT STATE
w834tjwwsznr   web.1     nginx:alpine   node2     Running         Running 20 seconds ago
k3l4v8e0x1pa   web.2     nginx:alpine   node3     Running         Running 18 seconds ago
ugupi2jmx2hr   web.3     nginx:alpine   node1     Running         Running 18 seconds ago
```

Three words, three levels:

- A **service** is the desired state: which image, how many replicas, which ports, which settings. It lives in the managers' Raft store.
- A **task** is one slot of the service, `web.1` to `web.3`, assigned to a node by the scheduler. A task never moves: when one fails, the swarm creates a new task.
- A **container** is what a task runs on its node. On node2, `docker ps` shows it as `web.1.w834tjwwsznr…`.

`REPLICAS 3/3` means 3 running out of 3 wanted. The scheduler spreads replicas, preferring the nodes that run the fewest tasks of the service, and each node pulls the image itself.

```quiz
id: task-level
question: Which of these lives in the managers' Raft store and survives a worker dying?
options:
  - text: The service, with its image, replica count and settings
    correct: true
  - The containers on that worker
  - The worker's image cache
  - The container logs on that worker
explain: The service definition is the desired state. The swarm compares it with what runs and creates tasks to close the gap.
```

## Look inside

```sh
docker service inspect --pretty web
```

`docker service logs web` collects the output of every task, wherever it runs, each line prefixed with the task and node:

```console
$ docker service logs --tail 1 web
web.1.w834tjwwsznr@node2    | 2026/09/27 23:16:30 [notice] 1#1: start worker process 33
web.3.ugupi2jmx2hr@node1    | 2026/09/27 23:16:18 [notice] 1#1: start worker process 33
```

It takes `-f`, `--since` and `--tail` like `docker logs` ([[debugging]]), and `--raw` drops the prefixes.

## Scale

```sh
docker service scale web=5
```

`docker service update --replicas 5 web` does the same. Scaling down removes tasks, and the swarm picks which. Either way you change the desired state, and the swarm does the work.

```command
id: scale-cmd
question: Scale the service `api` to 4 replicas with `docker service scale`.
accept: [docker service scale api=4]
pattern: '^docker service scale api=4$'
placeholder: docker service …
```

## One task per node: global services

A **global** service runs exactly one task on every node, including nodes that join later. It fits agents every machine needs: log shippers, monitoring exporters, security scanners.

```sh
docker service create --name agent --mode global busybox sleep 86400
```

A global service takes no `--replicas`. Two more modes run to completion instead of forever: `replicated-job` runs a set number of tasks until they succeed, such as a database migration, and `global-job` runs one on every node.

```quiz
id: global-new-node
question: A global service runs on three nodes, and a fourth node joins the swarm. What happens?
options:
  - text: The swarm starts a task of it on the new node
    correct: true
  - Nothing until you scale it to 4
  - One of the three tasks moves to the new node
  - The service must be recreated
explain: Global means one task on every available node, now and later.
```

## Self-healing

A task whose container exits, for any reason, is replaced by a new task. The **restart policy** says when and how fast:

| Option | Default | |
| --- | --- | --- |
| `--restart-condition` | `any` | `none`, `on-failure` or `any` |
| `--restart-delay` | `5s` | wait before starting the replacement |
| `--restart-max-attempts` | unlimited | give up after this many |

Remove one of web's containers behind the swarm's back, on node2:

```sh node=2
docker rm -f $(docker ps -q --filter name=web. | head -1)
```

Then on node1, `docker service ps web` shows the replacement, with the failed task under it:

```console
NAME        NODE    DESIRED STATE   CURRENT STATE                ERROR
web.1       node2   Running         Running 2 seconds ago
 \_ web.1   node2   Shutdown        Failed 8 seconds ago         "task: non-zero exit (137)"
```

The swarm also replaces tasks whose healthcheck fails: an unhealthy container is stopped and a new task started. That is a difference from [[production]], where Docker alone only reported health.

```mistakes
- **Fixing tasks by hand.** `docker stop` or `docker rm` on a task's container only makes the swarm start another. Change the service instead: `docker service update` or `scale`.
- **Reading `docker ps` on one node** as if it showed the service. It shows only that node's containers; `docker service ps` shows every task.
- **Images built on one node.** `docker build` on node1 leaves the image on node1 only, and other nodes cannot start tasks from it. Lesson 4 puts images in a registry every node can reach.
```

## Practice

```task
id: web-service
title: A replicated web service
goal: Create a service **web** with **3 replicas** of `nginx:alpine`, publishing port **8080** to the container's port 80.
hints:
  - "The button below builds the three-node swarm if you do not have one."
  - "`--replicas` and `--publish` go before the image name."
setup: |
  @include shared/cluster.sh
checks:
  - name: web wants 3 replicas
    run: docker service inspect -f '{{.Spec.Mode.Replicated.Replicas}}' web
    expect: "3"
  - name: It runs nginx:alpine
    run: docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' web
    match: 'nginx:alpine(@sha256:[0-9a-f]{64})?'
  - name: Port 8080 is published to 80
    run: docker service inspect -f '{{range .Endpoint.Ports}}{{.PublishedPort}}:{{.TargetPort}} {{end}}' web
    expect: "8080:80"
  - name: Three tasks run, one on each node
    run: docker service ps web -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep Running | cut -d' ' -f1 | sort | tr '\n' ' '
    expect: node1 node2 node3
    within: 30
solution: docker service create --name web --replicas 3 --publish 8080:80 nginx:alpine
```

```task
id: scale-and-global
title: Scale up, and an agent on every node
goal: |
  Scale **web** to **5** replicas. Then create a **global** service **agent** from `busybox` running `sleep 86400`.
hints: ["`--mode global` makes a global service."]
setup: |
  @include shared/cluster.sh
  docker service inspect web >/dev/null 2>&1 || docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
checks:
  - name: web wants 5 replicas
    run: docker service inspect -f '{{.Spec.Mode.Replicated.Replicas}}' web
    expect: "5"
  - name: agent is a global service
    run: docker service inspect -f '{{if .Spec.Mode.Global}}global{{end}}' agent
    expect: global
  - name: agent runs once on every node
    run: docker service ps agent -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep Running | cut -d' ' -f1 | sort | tr '\n' ' '
    expect: node1 node2 node3
    within: 30
solution: |
  docker service scale web=5
  docker service create --name agent --mode global busybox sleep 86400
```

```task
id: self-heal
title: Watch the swarm heal
goal: |
  On **node2**, remove one of web's containers with `docker rm -f`. Then, on node1, watch `docker service ps web` until the swarm has replaced it.
hints: ["On node2, `docker ps --filter name=web.` lists web's containers there."]
setup: |
  @include shared/cluster.sh
  docker service inspect web >/dev/null 2>&1 || docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
checks:
  - name: A task of web failed on node2
    run: docker service ps web -f desired-state=shutdown --format '{{.Node}} {{.CurrentState}}' | grep -c '^node2 Failed'
    match: '[1-9][0-9]*'
  - name: Every replica runs again
    run: docker service ls --filter name=web --format '{{.Name}} {{.Replicas}}' | grep '^web '
    match: 'web ([0-9]+)/\1'
    within: 30
solution: |
  ssh -n node2 'docker rm -f $(docker ps -q --filter name=web. | head -1)'
  sleep 8
  docker service ps web
```
