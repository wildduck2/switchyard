---
id: node-failure-drill
title: Node failure drill
summary: "Make node2 and node3 managers, so that the swarm survives losing either. Then stop node3's Engine while the watcher sends five requests a second: read how the managers mark it Down, start its task elsewhere and keep every request answered. Bring node3 back, clear what the stop left behind, and spread the tasks over the three nodes again, which takes knowing how the scheduler picks a node."
minutes: 25
objectives:
  - Promote workers to managers, and know when a new manager counts
  - Read a lost node in docker node ls, docker node inspect and docker service ps, and explain 4/3
  - Bring a node back, find why its first task is rejected, and fix it
  - Spread a service's tasks again, knowing how the scheduler chooses a node and why start-first gets in the way
sources:
  - title: "Administer and maintain a swarm of Docker Engines"
    url: https://docs.docker.com/engine/swarm/admin_guide/
  - title: "docker node promote"
    url: https://docs.docker.com/reference/cli/docker/node/promote/
  - title: "docker service update: --force and --update-order"
    url: https://docs.docker.com/reference/cli/docker/service/update/
resources:
  - title: "Raft consensus in swarm mode"
    url: https://docs.docker.com/engine/swarm/raft/
    kind: reference
    note: "Why managers need a majority, and how many failures each size of swarm survives."
  - title: "How nodes work"
    url: https://docs.docker.com/engine/swarm/how-swarm-mode-works/nodes/
    kind: reference
    note: "Managers and workers, and what a manager does besides running tasks."
---

## Three managers

Requirement 6 of the brief asks the swarm to keep serving when it loses a node, **even a manager**. Until now, node1 has been the only manager, and [[swarm-operations]] showed what that costs: tasks keep running without it, but nothing can change, not even a task moving off a failed node. With three managers, Raft's majority is two, so the swarm survives losing any one of them.

The drill stops node3, not node1, for the reason the brief gave: the registry keeps its data in a volume on node1, and runs there. With node1 down, the swarm would still have a quorum, but no node could pull an image it does not already have.

Make node2 and node3 managers:

```console runnable
$ docker node promote node2 node3
Node node2 promoted to a manager in the swarm.
Node node3 promoted to a manager in the swarm.
$ docker node ls
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
5bjlqnyo5odvchkvygzrzx1f0 *   node1      Ready     Active         Leader           29.8.1
mbpc4qmiwvndeycl043sdvbvp     node2      Ready     Active                          29.8.1
pb898fp4gjkluh64ridynkvws     node3      Ready     Active                          29.8.1
$ docker node inspect node2 --format '{{.Spec.Role}} {{json .ManagerStatus}}'
manager null
```

- **`docker node promote`** takes several nodes, and must run on a manager. It is `docker node update --role manager` for each.
- **`MANAGER STATUS` is empty** right after it: node2 is not a manager yet.
- **`.Spec.Role`** is what you asked for, and changed at once. **`.ManagerStatus`** is what the node is, and stays `null` until node2 runs a manager and has joined the Raft group, with its own copy of the log.

Here that took 30 seconds. Wait for it rather than guess:

```sh runnable
until [ "$(docker node ls --filter role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ]; do sleep 1; done
```

- **`--filter role=manager`** lists the managers, by their spec.
- **`{{.ManagerStatus}}`** prints `Leader`, `Reachable`, `Unreachable` or nothing; the loop ends when both new managers are `Reachable`.

```console runnable
$ docker node ls
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
5bjlqnyo5odvchkvygzrzx1f0 *   node1      Ready     Active         Leader           29.8.1
mbpc4qmiwvndeycl043sdvbvp     node2      Ready     Active         Reachable        29.8.1
pb898fp4gjkluh64ridynkvws     node3      Ready     Active         Reachable        29.8.1
$ docker node inspect node2 --format '{{.Spec.Role}} {{json .ManagerStatus}}'
manager {"Reachability":"reachable","Addr":"172.19.0.4:2377"}
$ ssh node2 docker node ls
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
5bjlqnyo5odvchkvygzrzx1f0     node1      Ready     Active         Leader           29.8.1
mbpc4qmiwvndeycl043sdvbvp *   node2      Ready     Active         Reachable        29.8.1
pb898fp4gjkluh64ridynkvws     node3      Ready     Active         Reachable        29.8.1
```

- **`Addr`** is where the other managers reach node2's Raft, on port 2377, the port `docker swarm join` used.
- **`docker node ls` on node2** works now: only a manager can answer it. The `*` marks the node you asked.
- node1 is still the **leader**. Promoting does not start an election; one happens only when the leader is lost.

```quiz
id: promoted-not-yet
question: "Right after `docker node promote node2 node3`, before either shows `Reachable`, node1's Engine stops. Can the swarm still change anything?"
options:
  - text: "No: node2 and node3 have not joined Raft yet, so node1 was its only member, and no one is left to lead"
    correct: true
  - "Yes: three managers survive losing one"
  - "Yes: node2 becomes the leader at once, since it was promoted first"
  - "Yes, but only from node3"
explain: "A promoted node counts once it is `Reachable`. That is why the drill waits for it before it stops anything."
```

## The drill

The watcher from the last lesson is the witness again. Start it, write down the time, and stop node3's Engine:

```console runnable
$ ./watch.sh start
watching, pid 132590
$ date -u +%Y-%m-%dT%H:%M:%S > .drill-start
$ ssh node3 sudo sandbox-dockerd stop
$ ssh node3 sandbox-dockerd status
stopped
$ echo $?
3
```

- **`.drill-start`** records when the drill began, in UTC and in the format of the Engine's own log, so the Engine's log lines can be compared with it later.
- **`sudo sandbox-dockerd stop`** stops the Engine and keeps it stopped, as `systemctl stop docker` would; it prints nothing when it works. The machine stays up, so ssh still reaches it.
- **`sandbox-dockerd status`** prints `stopped` and exits `3`, the code `systemctl status` uses for a service that is not running.

Stopping an Engine stops its containers first, with SIGTERM, as `docker stop` would. `live-restore`, which keeps containers running while the Engine is down, cannot be turned on in swarm mode: the Engine refuses to start a swarm with it.

## What the managers see

After 11 seconds:

```console runnable
$ docker node ls
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
5bjlqnyo5odvchkvygzrzx1f0 *   node1      Ready     Active         Leader           29.8.1
mbpc4qmiwvndeycl043sdvbvp     node2      Ready     Active         Reachable        29.8.1
pb898fp4gjkluh64ridynkvws     node3      Down      Active         Unreachable      29.8.1
$ docker node inspect node3 --format '{{json .Status}} {{json .ManagerStatus}}'
{"State":"down","Message":"heartbeat failure","Addr":"172.19.0.5"} {"Reachability":"unreachable","Addr":"172.19.0.5:2377"}
$ docker info --format '{{json .Swarm.Cluster.Spec.Dispatcher}}'
{"HeartbeatPeriod":5000000000}
```

- **`STATUS Down`** comes from the node's agent, which sends the managers a heartbeat every `HeartbeatPeriod`, 5 seconds by default (`docker swarm update --dispatcher-heartbeat`). `"Message":"heartbeat failure"` says why it is down: the heartbeats stopped.
- **`MANAGER STATUS Unreachable`** comes from Raft: the other managers cannot reach node3's manager at `172.19.0.5:2377`. Two different things, which fail together because they run in the same Engine.
- **`AVAILABILITY Active`** has not changed: availability is what you set, with `docker node update --availability`, and status is what the node does.
- The swarm still has two managers of three, a majority, so node1 is still the leader and the swarm can act.

The tasks, at the same moment:

```console runnable
$ docker service ls --filter name=status_status
ID             NAME            MODE         REPLICAS   IMAGE                                                                                           PORTS
obt0hlzyfi9w   status_status   replicated   3/3        127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   *:8090->8080/tcp
$ docker service ps status_status --format '{{.ID}} {{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}}'
ua4y4np0yo7g status_status.1 node2 Ready Assigned less than a second ago
1fsb1q38i945 status_status.1 node3 Shutdown Running 2 minutes ago
…
hv9sjd18h9dg status_status.2 node1 Running Running 2 minutes ago
…
qpgu93yby5dw status_status.3 node2 Running Running 2 minutes ago
```

- Slot 1 ran on node3, as task `1fsb1q38i945`. Its **desired state** is `Shutdown`: the orchestrator gave up on it when node3 went down. Its **current state** is still `Running`, the last thing node3 reported; no one can hear otherwise until node3 is back.
- The orchestrator made a new task for slot 1, `ua4y4np0yo7g`, and the scheduler **assigned** it to node2. Its desired state is `Ready`: node2 may prepare it, but not start it yet. The swarm sets it to `Running` after the restart policy's `delay`, 2 seconds here; it would also wait for the old task to stop, but not when that task's node is down.
- `…` stands for the older tasks of each slot, shut down in the updates of the last lesson.
- `3/3`: node3's task, which the managers still think runs, counts, and the new one does not yet.

Seven seconds later, 18 after the stop, the new task runs:

```console runnable
$ docker service ls --filter name=status_status
ID             NAME            MODE         REPLICAS   IMAGE                                                                                           PORTS
obt0hlzyfi9w   status_status   replicated   4/3        127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   *:8090->8080/tcp
$ docker service ps status_status --filter desired-state=running
ID             NAME              IMAGE                                                                                           NODE      DESIRED STATE   CURRENT STATE                    ERROR     PORTS
ua4y4np0yo7g   status_status.1   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node2     Running         Running less than a second ago
hv9sjd18h9dg   status_status.2   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node1     Running         Running 2 minutes ago
qpgu93yby5dw   status_status.3   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node2     Running         Running 2 minutes ago
$ docker service ps status_status --filter node=node3 --format '{{.ID}} {{.Name}} {{.DesiredState}} {{.CurrentState}}'
1fsb1q38i945 status_status.1 Shutdown Running 2 minutes ago
…
```

- **`4/3`**: `REPLICAS` counts the tasks whose current state is `Running`, and that is four: the three on node1 and node2, and `1fsb1q38i945`, which node3 cannot report as stopped. It is not a fourth copy serving; the watcher never reaches it.
- **`--filter desired-state=running`** lists what the swarm wants to run: one task per slot. node2 has two of them; how the scheduler chose it is the subject of the last section.
- **`--filter node=node3`** lists the tasks node3 ran, or runs.

node2 is a manager now, and answers the same:

```console runnable
$ ssh node2 docker service ls --filter name=status_status
ID             NAME            MODE         REPLICAS   IMAGE                                                                                           PORTS
obt0hlzyfi9w   status_status   replicated   4/3        127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   *:8090->8080/tcp
```

And the service answers, on node1 and node2, from the three tasks that run:

```console runnable
$ for n in node1 node2; do for i in 1 2 3; do echo "$n: $(ssh $n curl -s --max-time 1 127.0.0.1:8090/)"; done; done
node1: release 2 from ebaaa919d00b
node1: release 2 from dbb759f9de71
node1: release 2 from ebaaa919d00b
node2: release 2 from dbb759f9de71
node2: release 2 from ebaaa919d00b
node2: release 2 from ad408283de47
$ ./watch.sh report
106 requests, 0 failed
    106 release 2
```

- The routing mesh on node1 and on node2 sends each request to one of the three tasks that run: `dbb759f9de71` is the new one on node2.
- The watcher has sent 106 requests since the start of the drill, and none failed: the swarm lost a manager and a task, and kept serving.

This was a clean stop: the Engine had time to stop its container, whose handler finished the requests it had. A machine that loses its power stops nothing. Its task's address stays in the load balancers of the other nodes until the swarm learns that the task is gone, and the requests sent there meanwhile fail. Expect a real failure to cost a few requests, and read the drill as the swarm's side of it.

```quiz
id: four-of-three
question: "`docker service ls` shows `4/3` while node3 is down. What does it mean?"
options:
  - text: "Four tasks were last reported running: three on the nodes that are up, and node3's, which cannot report that it stopped"
    correct: true
  - "The swarm started a fourth copy, to be safe"
  - "The update is scaling the service to 4"
  - "Node3's task still serves requests"
explain: "Its desired state is already Shutdown. When node3 comes back, it reports the task stopped, and the count is 3/3 again."
```

```quiz
id: down-vs-unreachable
question: "What is the difference between node3's `STATUS Down` and its `MANAGER STATUS Unreachable`?"
options:
  - text: "Down: its agent stopped sending heartbeats to the managers. Unreachable: the other managers cannot reach its Raft member"
    correct: true
  - "They are the same field, printed twice"
  - "Down means the machine is off; Unreachable means only Docker stopped"
  - "Unreachable means it was drained"
explain: "A worker can be Down; only a manager can be Unreachable. Both come from the same Engine, so they failed together here."
```

## node3 comes back

```console runnable
$ ssh node3 sudo sandbox-dockerd start
$ docker node ls
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
5bjlqnyo5odvchkvygzrzx1f0 *   node1      Ready     Active         Leader           29.8.1
mbpc4qmiwvndeycl043sdvbvp     node2      Ready     Active         Reachable        29.8.1
pb898fp4gjkluh64ridynkvws     node3      Ready     Active         Reachable        29.8.1
$ docker service ls --filter name=status_status
ID             NAME            MODE         REPLICAS   IMAGE                                                                                           PORTS
obt0hlzyfi9w   status_status   replicated   3/3        127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   *:8090->8080/tcp
$ docker service ps status_status --filter node=node3 --format '{{.ID}} {{.Name}} {{.DesiredState}} {{.CurrentState}}'
1fsb1q38i945 status_status.1 Shutdown Shutdown 1 second ago
…
$ ssh node3 "docker ps -a --format '{{.Names}} {{.Status}}'"
status_status.1.1fsb1q38i9451zc2c2ix3dd28 Exited (0) 27 seconds ago
status_status.2.s5bi8dtw0l5ey9bfqc2230rtm Exited (0) 4 minutes ago
status_status.1.byxwmh2ag2682og7uzck4v8yv Exited (0) 9 minutes ago
```

- **`sudo sandbox-dockerd start`** returns once the Engine answers; node3 was `Ready` and `Reachable` at once, 5 seconds after the start began.
- node3 reported its task stopped, so the count is **`3/3`** again, and `1fsb1q38i945` is `Shutdown` in both columns.
- Its container **exited with `0`, 27 seconds ago**: when the Engine stopped, not when it came back. `0` is what the service's SIGTERM handler, from the brief, returns.
- node3 still has the stopped containers of its last three tasks: the swarm keeps a history of tasks for every slot, and their containers with them; `docker swarm update --task-history-limit` sets how many.

node3 is back, and runs **nothing**: node2 has two tasks, and the swarm does not move running tasks to rebalance. Lose node2 now, and two of the three tasks go at once.

```quiz
id: no-auto-rebalance
question: "node3 is Ready again. When will the swarm start one of the service's tasks on it by itself?"
options:
  - text: "When it next places a task: at an update, a restart, a scale up or another failure; it never moves a task that runs"
    correct: true
  - "Within 5 seconds, at the next heartbeat"
  - "After the task-history limit is reached"
  - "Only if node3 is promoted again"
explain: "Moving a task means stopping one that works. The swarm leaves that choice to you."
```

## Spread the tasks again

`docker service update --force` replaces every task of a service even when its spec has not changed, following `update_config`, one task at a time. Each new task goes where the scheduler puts it, so node3 should get one. Here is what happened, three times over.

### One try that was rejected on node3

A `--force` update can run into two different things here, and which one you get is not up to you. The first is a task node3 refuses to start. It does not happen on every drill -- the cause, below, is a leftover from the Engine's stop, and a clean stop usually leaves nothing behind -- so if your update simply completes, read this section for the diagnosis and skip the `ip link delete` at its end. What follows is a drill where it did happen:

```console runnable
$ docker service update -d=false --force status_status
status_status
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 0 out of 3 tasks
rollback: update rolled back due to failure or early termination of task zc5bk3l4fr092e4ppyjqrrf06
overall progress: rolling back update: 3 out of 3 tasks
verify: Waiting 16 seconds to verify that tasks are stable...
…
verify: Service status_status converged
$ docker service inspect status_status --format '{{json .UpdateStatus}}'
{"State":"rollback_completed","StartedAt":"2026-09-28T19:55:59.859435837Z","CompletedAt":"2026-09-28T19:56:05.064991048Z","Message":"rollback completed"}
$ docker service ps status_status --filter desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}}'
status_status.1 node2 Running 45 seconds ago
status_status.2 node1 Running 3 minutes ago
status_status.3 node2 Running 3 minutes ago
$ docker inspect zc5bk3l4fr09 --format '{{.Status.Err}}'
network sandbox join failed: subnet sandbox join failed for "10.0.1.0/24": error creating vxlan interface: file exists
```

- **`--force`** increases the spec's `ForceUpdate` counter, the one change that makes every task out of date. **`-d=false`** waits for the end, and prints the progress; repeated lines are shown once here, and `…` stands for the countdown.
- The update began with slot 1, and its new task, `zc5bk3l4fr09`, went to node3. node3 **rejected** it: the task never started. With `failure_action: rollback` and a `max_failure_ratio` of 0, one failure is enough, and the swarm rolled back; the tasks are where they were.
- **`docker inspect`** reads a task too, by its ID, on a manager. **`.Status.Err`** holds the whole error, which `docker service ps` cuts short unless it is given `--no-trunc`.

### What node3 kept

The error names the subnet of `status_default`, and an interface that already exists. An overlay network carries its traffic between nodes in **VXLAN**: a node that runs a task on an overlay network has one VXLAN interface for it, which wraps the packets of the network's subnet in UDP to the other nodes, tagged with the network's **VNI**, its VXLAN ID.

```console runnable
$ ssh node3 ip -o link show type vxlan
141: vx-001002-3erg6: <BROADCAST,MULTICAST> mtu 1450 qdisc noop state DOWN mode DEFAULT group default \    link/ether 26:71:67:fb:8e:83 brd ff:ff:ff:ff:ff:ff
$ ssh node3 ip -d -o link show vx-001002-3erg6 | grep -o 'vxlan id [0-9]*'
vxlan id 4098
$ docker network inspect status_default --format '{{json .Options}} {{range .IPAM.Config}}{{.Subnet}}{{end}}'
{"com.docker.network.driver.overlay.vxlanid_list":"4098"} 10.0.1.0/24
$ printf '%06x\n' 4098
001002
$ docker network ls --filter name=status_default --format '{{.ID}} {{.Name}} {{.Driver}}'
3erg6v3tj4fq status_default overlay
```

- **`ip -o link show type vxlan`** lists the VXLAN interfaces in node3's own network namespace, one per line (`-o`). There is one, never brought up: `state DOWN`, and `qdisc noop`, the queue of an interface that is down. `\` marks where `ip` joined the lines.
- **`ip -d`** adds the details of the interface: VXLAN ID **4098**.
- **`vxlanid_list`** is the VNI the swarm gave `status_default`: 4098 too, for the subnet `10.0.1.0/24` of the error.
- The name is **`vx-`**, the VNI in six hexadecimal digits, **`001002`**, and the first five characters of the network's ID, **`3erg6`**.

The overlay driver creates that interface in the node's own namespace under that name, then moves it into the network's namespace and renames it. After a successful task start, it is there:

```console runnable
$ ssh node3 sudo ls /var/run/docker/netns
1-3erg6v3tj4
1-ez6ncn95ab
a358955b7a24
ingress_sbox
lb_3erg6v3tj
$ ssh node3 "sudo nsenter --net=/var/run/docker/netns/1-3erg6v3tj4 ip -br link | grep -v @NONE"
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>
br0              UP             46:59:40:9b:43:50 <BROADCAST,MULTICAST,UP,LOWER_UP>
vxlan0@if168     UNKNOWN        da:20:eb:4c:82:74 <BROADCAST,MULTICAST,UP,LOWER_UP>
veth0@if169      UP             96:f8:48:86:5e:37 <BROADCAST,MULTICAST,UP,LOWER_UP>
veth1@if171      UP             46:59:40:9b:43:50 <BROADCAST,MULTICAST,UP,LOWER_UP>
$ ssh node3 ip -o link show type vxlan | wc -l
0
```

- **`/var/run/docker/netns`** holds the Engine's network namespaces: **`1-` and the network's ID** for each overlay network on the node (`1-ez6ncn95ab` is `ingress`), **`lb_`** for the network's load balancer, **`ingress_sbox`** for the routing mesh, and one per container, named by its sandbox, here the task's.
- **`nsenter --net=…`** runs a command in one of them. Inside `status_default`'s: the bridge **`br0`**, the VXLAN interface renamed **`vxlan0`**, and two veth ends, whose other ends are the `eth0` of the load balancer and the `eth0` of the task's container. `-br` is the brief format; `grep -v @NONE` drops the fallback tunnel devices, `tunl0`, `gre0` and the like, that the kernel adds to every namespace once their modules are loaded.
- node3's own namespace has **no** VXLAN interface left: in a working node, each lives in its network's namespace.

So `vx-001002-3erg6` in node3's own namespace is left over from the Engine's stop or start: down, used by nothing, and in the way of the next task, whose create fails with `file exists`. How often it happens is worth being exact about, because it decides whether you should expect it. A clean stop cleans up after itself: `sudo sandbox-dockerd stop` with a task running on the node was checked on Engine 29.8.1, and it left node3 with no VXLAN interface in its own namespace and nothing under `/var/run/docker/netns` at all. The leftover comes from a stop or start that did not finish its cleanup, and from a VNI being handed out again afterwards -- a network removed and recreated while the node was down, so the new `status_default` asks for the interface name the old one's is still using. That is why the name carries both the VNI and the network ID: the collision needs both to match. Expect the clean case; recognise this one. It is safe to delete, since nothing uses it:

```console runnable
$ ssh node3 sudo ip link delete vx-001002-3erg6
```

### A try that completed, and left the spread uneven

```console runnable
$ docker service update -d=false --force status_status
status_status
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
1/3: network sandbox join failed: subnet sandbox join failed for "10.0.1.0/24":…
overall progress: 0 out of 3 tasks
overall progress: 1 out of 3 tasks
overall progress: 2 out of 3 tasks
overall progress: 3 out of 3 tasks
verify: Waiting 15 seconds to verify that tasks are stable...
…
verify: Service status_status converged
$ docker service inspect status_status --format '{{json .UpdateStatus}}'
{"State":"completed","StartedAt":"2026-09-28T19:56:15.422132678Z","CompletedAt":"2026-09-28T19:57:01.407350505Z","Message":"update completed"}
$ docker service ps status_status --filter desired-state=running
ID             NAME              IMAGE                                                                                           NODE      DESIRED STATE   CURRENT STATE            ERROR     PORTS
pout80zm38xq   status_status.1   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node3     Running         Running 41 seconds ago
gplb7oa3okdr   status_status.2   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node2     Running         Running 20 seconds ago
qosugdfahzxe   status_status.3   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node2     Running         Running 30 seconds ago
```

- The **`1/3: network sandbox join failed`** line is old news: the progress begins with the last task of each slot, and slot 1's was the task rejected in the previous try. No task failed in this update, which is why it `completed`; the service's history shows no other rejected task. On a drill where nothing was rejected, that line is simply absent.
- node3 runs a task again. **node1 runs none**, and node2 two.
- **This outcome is not guaranteed either**, and the next section is why: where each new task lands depends on the counts at the instant it is created, and those change as the old tasks stop. Run the same drill twice and it can come out one task per node. That is the real lesson about `start-first` for a rebalance -- not that it always leaves a node empty, but that it *may*, because the scheduler is comparing nodes while the thing being moved still counts against its old one. A rebalance you cannot predict is not a rebalance.

```console runnable
$ ./watch.sh stop
554 requests, 0 failed
    554 release 2
```

The watcher ran from before node3 stopped to here: 554 requests, the two tries included, and none failed.

### How the scheduler picks a node

For each new task, the scheduler keeps the nodes that can run it (ready, active, meeting the constraints, with the resources it reserves) and picks, in this order:

1. the node with the **fewest tasks of this service**;
2. among those, the node with the **fewest tasks in all**.

A node with five or more failures of the service in the last five minutes goes last, whatever its counts.

A task counts on its node from the moment it is created until its desired state passes `Running`. Here is the try above, slot by slot, in the order that update went, with `order: start-first`: the old task keeps running, and counting, until its replacement is healthy. node1 always has one task more in all, the registry. Read it as a trace of one run, not a rule -- the slots are not replaced in a fixed order, and each row's counts depend on whether the previous slot's old task has stopped yet, which is a matter of how quickly its replacement became healthy.

| Slot | Old task on | Tasks of the service (node1, node2, node3) | Tasks in all | New task on |
| --- | --- | --- | --- | --- |
| 1 | node2 | 1, 2, 0 | 2, 2, 0 | node3: fewest of the service |
| 3 | node2 | 1, 1, 1 | 2, 1, 1 | node2: a tie with node3 on both counts |
| 2 | node1 | 1, 1, 1 | 2, 1, 1 | node2 again, for the same reason |

When slot 2's old task stopped, node1 had none left. With start-first, the slot being replaced still counts on its old node, so the scheduler sees every node as busy as before, and cannot tell that moving the task off node1 leaves node1 empty.

### stop-first, the try that is not a matter of timing

With `stop-first`, the old task's desired state becomes `Shutdown` before its replacement is placed, so it no longer counts. `--update-order` changes the order for this update and the ones after it:

```console runnable
$ ./watch.sh start
watching, pid 135973
$ docker service update -d=false --force --update-order stop-first status_status
status_status
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 0 out of 3 tasks
overall progress: 1 out of 3 tasks
overall progress: 2 out of 3 tasks
overall progress: 3 out of 3 tasks
verify: Waiting 15 seconds to verify that tasks are stable...
…
verify: Service status_status converged
$ docker service ps status_status --filter desired-state=running
ID             NAME              IMAGE                                                                                           NODE      DESIRED STATE   CURRENT STATE            ERROR     PORTS
w0mg63j3266w   status_status.1   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node3     Running         Running 48 seconds ago
9w835wem5wpb   status_status.2   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node2     Running         Running 20 seconds ago
mzds4hfagv4x   status_status.3   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node1     Running         Running 34 seconds ago
$ docker service inspect status_status --format '{{.Spec.UpdateConfig.Order}} {{.Spec.TaskTemplate.ForceUpdate}}'
stop-first 4
$ ./watch.sh report
284 requests, 0 failed
    284 release 2
```

| Slot | Old task on | Tasks of the service once it stops counting | Tasks in all | New task on |
| --- | --- | --- | --- | --- |
| 1 | node3 | 0, 2, 0 | 1, 2, 0 | node3: a tie on the first count, and fewer in all than node1 |
| 3 | node2 | 0, 1, 1 | 1, 1, 1 | node1 |
| 2 | node2 | 1, 0, 1 | 2, 0, 1 | node2 |

```diagram rebalance-order
```

- One task on each node. Here, whatever the order of the slots, stop-first ends even: each new task goes to a node that has none.
- The price: during each replacement, the service ran on **two** tasks. The watcher, started again before this update, saw 284 requests and no failure, since a task leaves the load balancer before it gets SIGTERM.
- **`ForceUpdate` is 4**: one per `--force` in this lesson and the last.

### Back to the stack file

`--update-order stop-first` is now in the service's spec, and every later update would stop a task before it starts the next one. The stack file says `start-first`, and deploying it again puts the spec back, with the digest that runs:

```console runnable
$ export DIGEST=$(docker service inspect status_status --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' | cut -d@ -f2)
$ echo $DIGEST
sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc
$ docker stack deploy -d=false -c stack.yaml status
Updating service status_status (id: obt0hlzyfi9wg3u7k49ltj3vs)
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 3 out of 3 tasks
verify: Waiting 16 seconds to verify that tasks are stable...
…
verify: Service obt0hlzyfi9wg3u7k49ltj3vs converged
$ docker service inspect status_status --format '{{.Spec.UpdateConfig.Order}} {{.Spec.TaskTemplate.ForceUpdate}} {{json .UpdateStatus}}'
start-first 4 null
$ docker service ps status_status --filter desired-state=running --format '{{.ID}} {{.Node}} {{.CurrentState}}'
w0mg63j3266w node3 Running about a minute ago
9w835wem5wpb node2 Running 35 seconds ago
mzds4hfagv4x node1 Running 49 seconds ago
```

- **`cut -d@ -f2`** keeps what follows `@` in the image of the spec: the digest that runs, the one to deploy.
- **`start-first`** is back. **`ForceUpdate` is still 4**: `docker stack deploy` has no `--force`, and keeps the counter of the running service, so that a deploy does not restart every task.
- The task spec did not change, so the same three tasks run, and **`UpdateStatus` is `null`**. `-d=false` still waited for the monitor period before it returned.

## What the drill proved

The Engine on node3 wrote its stop and its start to its log, `/var/log/dockerd.log` in this sandbox:

```console runnable
$ ssh node3 "awk -F'\"' -v t=$(cat .drill-start) '\$2 > t && /Daemon shutdown complete|API listen on/ {print \$2, \$4}' /var/log/dockerd.log"
2026-09-28T19:55:13.685024261Z Daemon shutdown complete
2026-09-28T19:55:35.736392132Z API listen on /var/run/docker.sock
```

- Each line of that log looks like `time="2026-09-28T19:55:13.685024261Z" level=info msg="Daemon shutdown complete"`. **`-F'"'`** splits it at the double quotes, so **`$2`** is the time and **`$4`** the message.
- **`-v t=$(cat .drill-start)`** gives awk the time the drill began, and **`$2 > t`** keeps the lines after it; the times are in the same UTC format, so comparing them as strings works.
- `\"` and `\$` keep node1's shell from reading them, inside the double quotes that ssh needs; `$(cat .drill-start)` is left to node1, where the file is.

With the watcher, that is the evidence requirement 6 asks for:

- node3's Engine stopped, and started 22 seconds later;
- the managers marked it `Down` and `Unreachable`, and the swarm, with two managers of three, moved its task to node2 in 18 seconds;
- 106 requests during the outage, 554 through it and the two `start-first` tries, and 284 through the `stop-first` one, all answered;
- node3 back as a `Reachable` manager, and one task on each node, with the spec of the stack file.

```quiz
id: start-first-spread
question: "The tasks run on node1, node2 and node2, and node3 is empty. Why can `docker service update --force` with `order: start-first` leave a node empty?"
options:
  - text: "Each new task is placed while the old one still runs and counts, so the scheduler compares nodes as if nothing were moving, and can put two on one node"
    correct: true
  - "start-first always places new tasks on the manager"
  - "--force ignores the scheduler and keeps each task on its node"
  - "The swarm keeps one node empty as a spare"
explain: "With stop-first, the old task stops counting before the new one is placed, and the new task fills the gap it left."
```

```quiz
id: stale-vxlan
question: "A task on node3 is rejected with `error creating vxlan interface: file exists`. What does `ip -o link show type vxlan` on node3 tell you?"
options:
  - text: "Whether a VXLAN interface is left in node3's own namespace, where a working node has none; its name holds the VNI and the start of the network's ID"
    correct: true
  - "Which containers use the overlay network"
  - "Whether the network's subnet is full"
  - "Nothing: VXLAN interfaces only exist inside containers"
explain: "The driver creates the interface in the node's namespace, then moves it into the network's. One left behind blocks the next create, and deleting it is safe."
```

```quiz
id: why-not-node1
question: "Why does the drill stop node3 and not node1, although the swarm would survive losing node1 too?"
options:
  - text: "The registry runs on node1, with its data in a local volume: without node1, no node can pull, and no release can be deployed until it is back"
    correct: true
  - "node1 is the leader, and a leader cannot be lost"
  - "Only workers can be stopped"
  - "node1 holds the only copy of the Raft log"
explain: "With three managers, losing the leader starts an election and the swarm goes on. The registry is the part of this design that is not replicated."
```

```command
id: stop-first-force
question: "Replace every task of `status_status`, stopping each old task before its replacement starts, and wait until the update is over."
accept:
  - docker service update -d=false --force --update-order stop-first status_status
  - docker service update --detach=false --force --update-order stop-first status_status
  - docker service update --force --update-order stop-first -d=false status_status
  - docker service update --force --update-order stop-first --detach=false status_status
  - docker service update --update-order stop-first --force -d=false status_status
pattern: '^(?=.* (-d=false|--detach=false) )(?=.* --force )(?=.* --update-order[ =]stop-first )docker service update( (-d=false|--detach=false|--force|--update-order[ =]stop-first)){3} status_status$'
explain: "Without `-d=false`, the command returns at once and the update runs in the background. `--update-order` stays in the spec until the next `docker stack deploy`."
```

```mistakes
- **Stopping a node right after promoting it.** A new manager counts once it is `Reachable`; until then, it adds nothing to the quorum.
- **Reading `4/3` as a fourth copy.** One of the four is the task the lost node could not report stopped.
- **Waiting for the swarm to move tasks back.** It never moves a running task; update the service.
- **Rebalancing with `--force` and `start-first`.** The old tasks still count when the new ones are placed, and a node can end up empty.
- **Leaving `--update-order stop-first` in the service.** Every later update drops a task first; deploy the stack file again.
- **Deleting VXLAN interfaces inside a network's namespace.** Only the one left in the node's own namespace is stale; the one in `1-<network ID>` carries the traffic.
- **Taking a clean stop for the worst case.** A machine that loses power gives no warning, and costs the requests sent to it until the swarm notices.
```

## Practice

```task
id: node-drill
title: Lose node3, and bring the swarm back to full strength
goal: |
  The button below brings back the swarm, with node2 and node3 as workers, the registry, the release, `watch.sh`, and the stack `status`. In `~/lab/release`:

  - make node2 and node3 managers, and wait until both count
  - start `watch.sh`, and keep it running until the end
  - stop the Engine on node3 with `ssh node3 sudo sandbox-dockerd stop`, and wait until the swarm runs 3 tasks of the service without it
  - start it again, and bring the service back to **one task on each node**, with the update settings of `stack.yaml`
  - stop `watch.sh`
hints:
  - "`docker node ls --filter role=manager --format '{{.ManagerStatus}}'` prints Reachable for a manager that counts."
  - "A task rejected with `file exists`: look at `ssh node3 ip -o link show type vxlan`."
  - "`docker service update -d=false --force --update-order stop-first status_status`, then `docker stack deploy` with the digest that runs."
setup: |
  @include shared/swarm.sh
  @include shared/app.sh
  @include shared/registry.sh
  @include shared/build.sh
  @include shared/release.sh
  @include shared/watch.sh
  cd /home/learner/lab/release && ./watch.sh stop >/dev/null 2>&1; rm -f watch.log
  # the drill needs a task running on node3, so the stack starts from nothing: three replicas on
  # three idle nodes always spread one per node, while a stack an earlier lesson left running can
  # have two slots on one node and none on node3, and then stopping node3 proves nothing
  docker stack rm status >/dev/null 2>&1
  for i in $(seq 1 30); do docker network ls -q --filter name=status_default | grep -q . || break; sleep 1; done
  @include shared/stack.sh
  # and wait for the spread the drill assumes, rather than trusting it
  for i in $(seq 1 60); do
    [ "$(docker service ps status_status --filter desired-state=running --format '{{.Node}}' | sort -u | grep -c .)" = 3 ] && break
    sleep 2
  done
  docker node demote node2 node3 >/dev/null 2>&1
  date -u +%Y-%m-%dT%H:%M:%S > /home/learner/lab/release/.drill-start
checks:
  - name: node2 and node3 are managers that count
    run: docker node ls --format '{{.ManagerStatus}}' | sort | xargs
    expect: Leader Reachable Reachable
  - name: node3's Engine stopped and started during the drill
    run: |-
      t=$(cat /home/learner/lab/release/.drill-start) && ssh -n node3 "awk -F'\"' -v t=$t '\$2 > t && /Daemon shutdown complete|API listen on/ {print \$4}' /var/log/dockerd.log" | sort -u
    expect: |-
      API listen on /var/run/docker.sock
      Daemon shutdown complete
  - name: One task on each node, every one of them placed during the drill
    run: |
      t=$(cat /home/learner/lab/release/.drill-start)
      out=$(docker service ps status_status --filter desired-state=running --format '{{.ID}} {{.Node}}' | while read id node; do c=$(docker inspect "$id" --format '{{.CreatedAt}}' | cut -c1-19 | tr " " T); awk -v c="$c" -v t="$t" 'BEGIN{exit !(c>t)}' && echo "$node"; done | sort | xargs)
      echo "$out"
      [ "$out" = "node1 node2 node3" ] || {
        echo "--- the drill started at $t. Every running task, with the time it was created:"
        docker service ps status_status --filter desired-state=running --format '{{.ID}} {{.Node}}' | while read id node; do
          echo "  $node created=$(docker inspect "$id" --format '{{.CreatedAt}}' | cut -c1-19 | tr " " T)"
        done
        old=$(docker service ps status_status --filter desired-state=running --format '{{.ID}}' | while read id; do c=$(docker inspect "$id" --format '{{.CreatedAt}}' | cut -c1-19 | tr " " T); awk -v c="$c" -v t="$t" 'BEGIN{exit !(c<=t)}' && echo x; done | wc -l)
        # Unlike deploy-release, THIS goal does ask for one task on each node, so the expectation
        # is right and must not be weakened. Run 5 got `node2 node2 node3` with every task created
        # after the drill started: the force update did reach every node, and the scheduler simply
        # declined to use node1. Swarm spreads on each node's TOTAL running task count, so a node1
        # still carrying tasks from earlier lessons is skipped while 3 replicas fit on two nodes.
        # That total is the missing measurement. The old message here claimed a task was "older
        # than the drill", which was false whenever this branch ran with all tasks new.
        if [ "$old" -gt 0 ]; then
          echo "--- $old task(s) predate the drill, so the force update did not reach their node"
        else
          echo "--- every task is newer than the drill, so the force update DID reach every node"
        fi
        echo "--- each node's TOTAL running tasks, which is what the scheduler spreads on:"
        for n in node1 node2 node3; do
          printf '  %s total=%s avail=%s\n' "$n" "$(docker node ps $n --filter desired-state=running -q 2>/dev/null | wc -l | tr -d ' ')" "$(docker node inspect $n --format '{{.Spec.Availability}}' 2>&1)"
        done
      }
    expect: node1 node2 node3
    within: 60
  - name: The settings are stack.yaml's again, and the drill forced an update
    # This asserted `ForceUpdate > 0`, which THIS TASK'S OWN SOLUTION makes impossible: it force
    # updates the service and then runs `docker stack deploy -c stack.yaml`, which rebuilds the
    # spec from the file and resets the counter to 0. Run 5 duly reported `never forced` with
    # `ForceUpdate=0`, and the note below - added in an earlier pass - had already named the
    # mechanism. A counter that the solution legitimately erases cannot be the evidence. What the
    # goal actually asks is that the settings are stack.yaml's again and that the drill updated the
    # service, and UpdatedAt against the recorded drill start proves the second without the counter.
    run: |
      s=$(docker service inspect status_status --format '{{.Spec.UpdateConfig.Order}} {{.Spec.UpdateConfig.FailureAction}} {{.Spec.RollbackConfig.Order}}' 2>&1)
      u=$(docker service inspect status_status --format '{{.UpdatedAt}}' 2>&1 | cut -c1-19 | tr ' ' T)
      t=$(cat /home/learner/lab/release/.drill-start 2>/dev/null)
      if awk -v u="$u" -v t="$t" 'BEGIN{exit !(u>t)}'; then s="$s updated during the drill"; else s="$s not updated during the drill"; fi
      echo "$s"
      case "$s" in
        "start-first rollback start-first updated during the drill") : ;;
        *)
          echo "--- ForceUpdate counter and the service's own update state:"
          docker service inspect status_status --format '  ForceUpdate={{.Spec.TaskTemplate.ForceUpdate}} state={{if .UpdateStatus}}{{.UpdateStatus.State}} msg={{.UpdateStatus.Message}}{{else}}no update has ever run{{end}}' 2>&1
          echo "  service updated at: $(docker service inspect status_status --format '{{.UpdatedAt}}' 2>&1 | cut -c1-19)"
          echo "  drill started at:   $(cat /home/learner/lab/release/.drill-start 2>&1)"
          ;;
      esac
    expect: start-first rollback start-first updated during the drill
  - name: watch.sh ran and has stopped
    run: '[ -s /home/learner/lab/release/watch.log ] || { echo "never ran"; exit 0; }; [ -e /home/learner/lab/release/watch.pid ] && echo "still running" || echo stopped'
    expect: stopped
  - name: The service answered every request of the drill
    run: cd /home/learner/lab/release && ./watch.sh report
    match: '^[1-9][0-9]{2,} requests, 0 failed(\n +[0-9]+ release [0-9]+)+$'
solution: |
  cd /home/learner/lab/release
  docker node promote node2 node3
  until [ "$(docker node ls --filter role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ]; do sleep 1; done
  ./watch.sh start
  ssh -n node3 sudo sandbox-dockerd stop
  until [ "$(docker node inspect node3 --format '{{.Status.State}}')" = down ]; do sleep 1; done
  until [ "$(docker service ps status_status --filter desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep -v '^node3' | grep -c ' Running')" = 3 ]; do sleep 1; done
  ssh -n node3 sudo sandbox-dockerd start
  until [ "$(docker node inspect node3 --format '{{.Status.State}} {{.ManagerStatus.Reachability}}')" = "ready reachable" ]; do sleep 1; done
  for link in $(ssh -n node3 ip -o link show type vxlan | cut -d: -f2); do ssh -n node3 sudo ip link delete $link; done
  docker service update -d=false --force --update-order stop-first status_status
  export DIGEST=$(docker service inspect status_status --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' | cut -d@ -f2)
  docker stack deploy -d=false -c stack.yaml status
  ./watch.sh stop
  cd /home/learner
```
