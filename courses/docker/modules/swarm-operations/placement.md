---
id: placement
title: Placement
summary: Left alone, the scheduler puts each task on the node running the fewest copies of its service. Real clusters need more say, such as keeping a database on the machines with fast disks, or spreading copies over zones so that one power failure cannot take them all. Read the filters every node must pass and the reason a task stays `Pending`; label nodes and write constraints, with their syntax errors, case rules and silent typos; watch a label added schedule a waiting task and a label removed reject a running one; use engine labels; spread over zones and racks, with unlabelled nodes as a group of their own; cap tasks per node; reserve memory and CPU (and see a removed service hold its reservation while it stops); collide on a host-mode port and an unsupported platform; advertise and claim generic resources; and write all of it in a stack.
minutes: 39
objectives:
  - Explain how the scheduler filters nodes, orders them, and words the reason a task is `Pending`
  - Label nodes and constrain services with every key, operator and value the parser accepts
  - Predict what a label change does to waiting and running tasks
  - Spread tasks over zones and racks with placement preferences, and cap tasks per node
  - Reserve memory, CPU and generic resources, and tell reservations from limits
  - Set `--limit-cpu`, `--limit-memory` and `--limit-pids`, follow each down to the cgroup that enforces it, and recognise a `--limit-pids` value that is accepted but applies no limit
  - Write placement and resources in a stack file
sources:
  - title: "Deploy services: control service placement"
    url: https://docs.docker.com/engine/swarm/services/#control-service-placement
  - title: "Manage nodes in a swarm"
    url: https://docs.docker.com/engine/swarm/manage-nodes/
  - title: "docker service create"
    url: https://docs.docker.com/reference/cli/docker/service/create/
  - title: "dockerd: node generic resources"
    url: https://docs.docker.com/reference/cli/dockerd/#node-generic-resources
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
  - title: "swarmkit: the scheduler"
    url: https://github.com/moby/swarmkit/tree/master/manager/scheduler
    kind: tool
    note: "The filters, the preference tree and the node ordering this lesson quotes."
---

## The nodes and their resources

The scheduler, a part of the leader manager, decides which node runs each new task ([[swarm-fundamentals]]). What it knows about each node comes from the node itself:

```console runnable
$ docker node ls --format '{{.Hostname}} {{.ManagerStatus}} {{.Availability}} {{.Status}}'; docker node inspect -f '{{.Description.Hostname}} {{.Description.Resources.NanoCPUs}} {{.Description.Resources.MemoryBytes}} {{.Description.Platform.OS}}/{{.Description.Platform.Architecture}}' node1 node2 node3
node1 Leader Active Ready
node2  Active Ready
node3  Active Ready
node1 4000000000 2068389888 linux/aarch64
node2 4000000000 2068389888 linux/aarch64
node3 4000000000 2068389888 linux/aarch64
```

- **`node1 Leader Active Ready`**, **`node2  Active Ready`**, **`node3  Active Ready`**: one manager and two workers, all taking tasks. The `MANAGER STATUS` column is empty for workers.
- **`4000000000`**: `.Description.Resources.NanoCPUs`, the CPUs the node reported, in billionths: 4 CPUs.
- **`2068389888`**: `.Description.Resources.MemoryBytes`, its memory in bytes, about 1.93 GiB.
- **`linux/aarch64`**: `.Description.Platform`, the operating system and the architecture as the kernel names it (`uname -m`). These sandbox nodes run on an ARM machine.

## Where tasks go by default

For every task, the scheduler runs each node through a list of **filters**, in this order (from the source, swarmkit `manager/scheduler/pipeline.go`):

```go
	defaultFilters = []Filter{
		// Always check for readiness first.
		&ReadyFilter{},
		&ResourceFilter{},
		&PluginFilter{},
		&ConstraintFilter{},
		&PlatformFilter{},
		&HostPortFilter{},
		&MaxReplicasFilter{},
	}
```

- **`ReadyFilter`**: the node is `Ready` and `Active` (not paused or drained, the next lesson).
- **`ResourceFilter`**: it has the CPU, memory and generic resources the task reserves.
- **`PluginFilter`**: it has the volume, network and log plugins the task needs.
- **`ConstraintFilter`**: it matches the service's constraints.
- **`PlatformFilter`**: its OS and architecture are among the image's platforms.
- **`HostPortFilter`**: no other task already holds the same host-mode published port.
- **`MaxReplicasFilter`**: it runs fewer tasks of the service than the per-node limit.

A node stops at its first failure, and that filter counts it:

```go
func (p *Pipeline) Process(n *NodeInfo) bool {
	for i, entry := range p.checklist {
		if entry.enabled && !entry.f.Check(n) {
			// Immediately stop on first failure.
			p.checklist[i].failureCount++
			return false
		}
	}
	for i := range p.checklist {
		p.checklist[i].failureCount = 0
	}
	return true
}
```

Among the nodes that pass, the scheduler orders them (from the source, swarmkit `manager/scheduler/scheduler.go`):

```go
	nodeLess := func(a *NodeInfo, b *NodeInfo) bool {
		// If either node has at least maxFailures recent failures,
		// that's the deciding factor.
		recentFailuresA := a.countRecentFailures(now, t)
		recentFailuresB := b.countRecentFailures(now, t)

		if recentFailuresA >= maxFailures || recentFailuresB >= maxFailures {
			if recentFailuresA > recentFailuresB {
				return false
			}
			if recentFailuresB > recentFailuresA {
				return true
			}
		}

		tasksByServiceA := a.ActiveTasksCountByService[t.ServiceID]
		tasksByServiceB := b.ActiveTasksCountByService[t.ServiceID]

		if tasksByServiceA < tasksByServiceB {
			return true
		}
		if tasksByServiceA > tasksByServiceB {
			return false
		}

		// Total number of tasks breaks ties.
		return a.ActiveTasksCount < b.ActiveTasksCount
	}
```

- **`countRecentFailures`**: a node where tasks of this service failed several times recently (`maxFailures`, 5 in the source) goes last.
- **`ActiveTasksCountByService`**: then the fewest tasks **of this service** first.
- **`ActiveTasksCount`**: ties go to the node with the fewest tasks **in total**.

See both rules work. `busy` puts three tasks on node1, then `spread` starts:

```console runnable
$ docker service create -d -q --name busy --replicas 3 --constraint node.hostname==node1 busybox sleep infinity >/dev/null; docker service create --detach=false -q --name spread --replicas 2 busybox sleep infinity >/dev/null; docker service ps --no-trunc --format '{{.Name}} {{.Node}}' spread; docker service scale -d spread=6 >/dev/null; sleep 4; docker service ps -f desired-state=running --format '{{.Node}}' spread | sort | uniq -c
spread.1 node2
spread.2 node3
      2 node1
      2 node2
      2 node3
```

- **`--constraint node.hostname==node1`**: holds `busy`'s three tasks on node1 (constraints are next).
- **`spread.1 node2`**, **`spread.2 node3`**: no node runs `spread` yet, so the total breaks the tie, and node1, with three `busy` tasks, loses.
- **`2 node1`**, **`2 node2`**, **`2 node3`** after `docker service scale -d spread=6`: once node2 and node3 had one each, node1 had the fewest tasks **of `spread`**, and that comes first. The tasks of other services only break ties.

The scheduler does not look at how busy a node really is: the CPU or memory its containers use does not count, only the number of tasks and their reservations.

## Node labels

A **node label** is a key and a value that a manager attaches to a node in the swarm's records. Add some:

```console runnable
$ docker service rm busy spread >/dev/null; docker node update --label-add zone=a node1 >/dev/null; docker node update --label-add zone=a node2 >/dev/null; docker node update --label-add zone=b --label-add disk=ssd --label-add gpu node3; docker node inspect -f '{{.Description.Hostname}} {{json .Spec.Labels}}' node1 node2 node3; docker node ls --filter node.label=zone=b --format '{{.Hostname}}'; docker node inspect --pretty node3 | sed -n '/^Labels/,/^Hostname/p'
node3
node1 {"zone":"a"}
node2 {"zone":"a"}
node3 {"disk":"ssd","gpu":"","zone":"b"}
node3
Labels:
 - disk=ssd
 - gpu
 - zone=b
Hostname:              	node3
```

- **`docker node update --label-add zone=a node1`**: adds or replaces one label. `--label-add` can be given several times; each `docker node update` prints the node's name (shown for node3 only).
- **`--label-add gpu`**: a key with no value. It is stored with an empty value, **`"gpu":""`**.
- **`.Spec.Labels`**: where node labels live, in the node's **spec**, the part a manager writes.
- **`docker node ls --filter node.label=zone=b`**: nodes with that label and value. The docs: the filter matches "on the presence of a `node.label` alone or a `node.label` and a value", so `--filter node.label=gpu` lists nodes that have the key.
- **`docker node inspect --pretty`**: a `Labels:` list, `key=value`, or the bare key when the value is empty.

`--label-rm zone` removes a label by its key. Only managers can change node labels, so a node cannot label itself. From the docs:

> The labels you set for nodes using `docker node update` apply only to the node entity within the swarm. Do not confuse them with the Docker daemon labels for dockerd.

## Constraints

A **constraint** is a rule each node must match to run the service's tasks. `--constraint` can be given several times, and a node must match **all** of them:

```console runnable
$ docker service create -d -q --name db --constraint node.labels.disk==ssd busybox sleep infinity >/dev/null; docker service create -d -q --name db2 --constraint 'node.labels.disk == SSD' busybox sleep infinity >/dev/null; docker service create -d -q --name db3 --constraint node.labels.DISK==ssd busybox sleep infinity >/dev/null; sleep 4; for s in db db2 db3; do docker service ps --no-trunc --format "$s {{.Node}} {{.CurrentState}} {{.Error}}" $s; done
db node3 Running 5 seconds ago
db2 node3 Running 4 seconds ago
db3  Pending 4 seconds ago "no suitable node (scheduling constraints not satisfied on 3 nodes)"
```

- **`db node3 Running`**: `node.labels.disk==ssd`, only node3 has it.
- **`db2 node3 Running`**: `'node.labels.disk == SSD'`: spaces around the operator are allowed, and the **value** is compared without regard to case.
- **`db3  Pending … "no suitable node (scheduling constraints not satisfied on 3 nodes)"`**: `node.labels.DISK==ssd`. The label **key** is case sensitive, and no node has a `DISK` label. The task waits, with no node, and the reason names the filter and how many nodes failed it.

The parser and the comparison (from the source, swarmkit `manager/constraint/constraint.go`):

```go
var (
	alphaNumeric = regexp.MustCompile(`^(?i)[a-z_][a-z0-9\-_.]+$`)
	// value can be alphanumeric and some special characters. it shouldn't container
	// current or future operators like '>, <, ~', etc.
	valuePattern = regexp.MustCompile(`^(?i)[a-z0-9:\-_\s\.\*\(\)\?\+\[\]\\\^\$\|\/]+$`)

	// operators defines list of accepted operators
	operators = []string{"==", "!="}
)
```

```go
func (c *Constraint) Match(whats ...string) bool {
	var match bool

	// full string match
	for _, what := range whats {
		// case insensitive compare
		if strings.EqualFold(c.exp, what) {
			match = true
			break
		}
	}

	switch c.operator {
	case eq:
		return match
	case noteq:
		return !match
	}

	return false
}
```

```go
		// node labels constraint in form like 'node.labels.key==value'
		case len(constraint.key) > len(NodeLabelPrefix) && strings.EqualFold(constraint.key[:len(NodeLabelPrefix)], NodeLabelPrefix):
			if n.Spec.Annotations.Labels == nil {
				if !constraint.Match("") {
					return false
				}
				continue
			}
			label := constraint.key[len(NodeLabelPrefix):]
			// label itself is case sensitive
			val := n.Spec.Annotations.Labels[label]
			if !constraint.Match(val) {
				return false
			}
```

- **`operators = []string{"==", "!="}`**: the only two. There is no `<`, `>`, `~` or pattern.
- **`strings.EqualFold`**: values match ignoring case.
- **`// label itself is case sensitive`**: the key after `node.labels.` is looked up as written.
- **`if n.Spec.Annotations.Labels == nil`** then **`Match("")`**: a node with no labels at all is compared as if the value were empty; a node without this one label gets `""` from the map lookup. Either way a missing label equals `""`.

### What the parser refuses, and what it lets through

```console runnable
$ docker service rm db db2 db3 >/dev/null; docker service create -d --name x --constraint 'node.labels.zone>a' busybox sleep infinity; docker service create -d --name x --constraint 'node.labels.zone==' busybox sleep infinity; docker service create -d --name x --constraint 'node.labels.zone==a>' busybox sleep infinity; docker service create -d --name x --constraint 'node labels==a' busybox sleep infinity; docker service create -d -q --name typo --constraint node.lables.zone==a busybox sleep infinity >/dev/null; sleep 3; docker service ps --no-trunc --format '{{.Name}} {{.CurrentState}} {{.Error}}' typo; docker service rm typo >/dev/null
Error response from daemon: rpc error: code = Unknown desc = constraint expected one operator from ==, !=
Error response from daemon: rpc error: code = Unknown desc = value '' is invalid
Error response from daemon: rpc error: code = Unknown desc = value 'a>' is invalid
Error response from daemon: rpc error: code = Unknown desc = key 'node labels' is invalid
typo.1 Pending 2 seconds ago "no suitable node (scheduling constraints not satisfied on 3 nodes)"
```

- **`constraint expected one operator from ==, !=`**: `>` is not an operator.
- **`value '' is invalid`**: `node.labels.zone==` has no value.
- **`value 'a>' is invalid`**: values may hold letters, digits, spaces and `: - _ . * ( ) ? + [ ] \ ^ $ | /`, nothing else (the `valuePattern` above).
- **`key 'node labels' is invalid`**: a space in the key. Keys start with a letter or `_`, then letters, digits, `-`, `_` and `.`.
- These come from the managers (**`Error response from daemon: rpc error`**): the CLI does not check constraints.
- **`typo.1 Pending … scheduling constraints not satisfied on 3 nodes`**: `node.lables.zone==a` parses fine. It is not a key the managers know, and an unknown key **never matches**:

```go
		default:
			// key doesn't match predefined syntax
			return false
		}
```

A misspelled key gives no error. The service is created, and its tasks wait forever.

### `!=` and missing labels

```console runnable
$ docker service create -d -q --name notssd --mode global --constraint node.labels.disk!=ssd busybox sleep infinity >/dev/null; docker service create -d -q --name nogpu --mode global --constraint node.labels.gpu!=yes busybox sleep infinity >/dev/null; sleep 4; for s in notssd nogpu; do echo "$s: $(docker service ps -f desired-state=running --format '{{.Node}}' $s | sort | tr '\n' ' ')"; done; docker service rm notssd nogpu >/dev/null
notssd: node1 node2
nogpu: node1 node2 node3
```

- **`--mode global`**: one task on every node that passes ([[swarm-fundamentals]]), which shows at a glance which nodes match.
- **`notssd: node1 node2`**: `node.labels.disk!=ssd`. node1 and node2 have no `disk` label, `""` is not `ssd`, so they match.
- **`nogpu: node1 node2 node3`**: `node.labels.gpu!=yes`. node3 has `gpu` with an empty value, which is not `yes` either.

So `!=` also selects every node **without** the label. No constraint tests whether a label exists: `node.labels.disk!=` is refused, like `zone==` above, because the value is empty. To keep unlabelled nodes out, give every node the label and match a value with `==`.

### Every key

```console runnable
$ ip2=$(docker node inspect -f '{{.Status.Addr}}' node2); echo "node2 is $ip2"; for c in node.role==worker node.platform.os==linux node.platform.arch==aarch64 node.platform.arch==arm64 "node.ip==$ip2" "node.ip!=${ip2%.*}.0/24"; do docker service create -d -q --name t --mode global --constraint "$c" busybox sleep infinity >/dev/null; sleep 3; echo "$c: $(docker service ps -f desired-state=running --format '{{.Node}}' t | sort | tr '\n' ' ')"; docker service rm t >/dev/null; sleep 1; done
node2 is 172.19.0.4
node.role==worker: node2 node3
node.platform.os==linux: node1 node2 node3
node.platform.arch==aarch64: node1 node2 node3
node.platform.arch==arm64:
node.ip==172.19.0.4: node2
node.ip!=172.19.0.0/24:
```

- **`node.role==worker`**: `node2 node3`. The roles are `manager` and `worker`.
- **`node.platform.os==linux`**: all three.
- **`node.platform.arch==aarch64`**: all three, and **`node.platform.arch==arm64`**: none. The node reports the kernel's name for its architecture, `aarch64` (or `x86_64` on Intel), not the image platform names `arm64` and `amd64`.
- **`node.ip==172.19.0.4`**: node2's address in the swarm, from `.Status.Addr`. **`node.ip!=172.19.0.0/24`**: nobody, since all three are in that subnet. `node.ip` takes an address or a CIDR range. It is not in the docs' table of keys; this is the source:

```go
		case strings.EqualFold(constraint.key, "node.ip"):
			nodeIP := net.ParseIP(n.Status.Addr)
			// single IP address, node.ip == 2001:db8::2
			if ip := net.ParseIP(constraint.exp); ip != nil {
				ipEq := ip.Equal(nodeIP)
				if (ipEq && constraint.operator != eq) || (!ipEq && constraint.operator == eq) {
					return false
				}
				continue
			}
			// CIDR subnet, node.ip != 210.8.4.0/24
			if _, subnet, err := net.ParseCIDR(constraint.exp); err == nil {
				within := subnet.Contains(nodeIP)
				if (within && constraint.operator != eq) || (!within && constraint.operator == eq) {
					return false
				}
				continue
			}
			// reject constraint with malformed address/network
			return false
```

- **`// reject constraint with malformed address/network`**: a value that is neither an address nor a range matches no node.

The full list: `node.id`, `node.hostname`, `node.ip`, `node.role`, `node.platform.os`, `node.platform.arch`, `node.labels.<key>` and `engine.labels.<key>`. The prefixes are matched ignoring case; only the label key after them is case sensitive.

Change the constraints of a running service with `--constraint-add` and `--constraint-rm` (an exact string, as it was added). That is an update, so the tasks are replaced under the update policy and land where the new rules allow, as shown with preferences below.

```command
id: constraint-add
question: The service `web` already runs. Make it run on workers only.
accept: [docker service update --constraint-add node.role==worker web]
pattern: '^docker service update --constraint-add[ =]([''"]?)node\.role ?== ?worker\1 web$'
placeholder: docker service update …
```

## When labels change

A task waiting for a label:

```console runnable
$ docker service create -d -q --name east --constraint node.labels.region==east busybox sleep infinity >/dev/null; sleep 3; docker service ls --filter name=east --format '{{.Name}} {{.Replicas}}'; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} {{.Error}}' east; docker node update --label-add region=east node2 >/dev/null; sleep 4; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} {{.Error}}' east
east 0/1
east.1  Pending 3 seconds ago "no suitable node (scheduling constraints not satisfied on 3 nodes)"
east.1 node2 Running 3 seconds ago
```

- **`east 0/1`** and **`east.1  Pending`**: no node has `region=east`.
- **`east.1 node2 Running`** a few seconds after `docker node update --label-add region=east node2`: the scheduler looks at pending tasks again when a node changes, and the task starts. The docs' example does the same with a five-node swarm.

Now take the label away while the task runs:

```console runnable
$ docker node update --label-rm region node2 >/dev/null; sleep 4; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}' east; docker inspect -f '{{.Status.Message}}' $(docker service ps -q -f desired-state=shutdown east | head -1); docker service rm east >/dev/null
east.1  Ready Pending 3 seconds ago | "no suitable node (scheduling constraints not satisfied on 3 nodes)"
east.1 node2 Shutdown Rejected 4 seconds ago | "assigned node no longer meets constraints"
task rejected by constraint enforcer
```

- **`east.1 node2 Shutdown Rejected … "assigned node no longer meets constraints"`**: the running task was stopped.
- **`task rejected by constraint enforcer`**: its status message.
- **`east.1  Ready Pending … scheduling constraints not satisfied on 3 nodes`**: its replacement, waiting for a node again.

The **constraint enforcer** is a part of the managers that watches nodes. When a node changes, it checks the tasks on it against their service's **current** constraints and reservations (from the source, swarmkit `manager/orchestrator/constraintenforcer/constraint_enforcer.go`):

```go
		if placement != nil && len(placement.Constraints) > 0 {
			constraints, _ := constraint.Parse(placement.Constraints)
			if !constraint.NodeMatches(constraints, node) {
				removeTasks[t.ID] = t
				continue
			}
		}

		// Ensure that the task assigned to the node
		// still satisfies the resource limits.
		if t.Spec.Resources != nil && t.Spec.Resources.Reservations != nil {
			if t.Spec.Resources.Reservations.MemoryBytes > available.MemoryBytes {
				removeTasks[t.ID] = t
				continue
			}
			if t.Spec.Resources.Reservations.NanoCPUs > available.NanoCPUs {
				removeTasks[t.ID] = t
				continue
			}

			available.MemoryBytes -= t.Spec.Resources.Reservations.MemoryBytes
			available.NanoCPUs -= t.Spec.Resources.Reservations.NanoCPUs
		}
```

```go
					t.Status.State = api.TaskStateRejected
					t.Status.Message = "task rejected by constraint enforcer"
					t.Status.Err = "assigned node no longer meets constraints"
```

- **`constraint.NodeMatches`**: the node must still match; if not, the task is rejected.
- **`Reservations.MemoryBytes > available.MemoryBytes`**: the same if the node now reports less memory or CPU than its tasks reserve.
- **`TaskStateRejected`**: the orchestrator then starts a replacement, which the scheduler places, or leaves `Pending`.

So adding a label never moves a running task (it already runs somewhere allowed), but removing one evicts the tasks that needed it.

```quiz
id: pending-why
question: A service's task stays `Pending` with *no suitable node (scheduling constraints not satisfied on 3 nodes)*. What is the likely cause?
options:
  - text: The service requires a label, role or hostname that no node has, or a key that is misspelled
    correct: true
  - text: The image cannot be pulled
    why: "Pulls happen on a node after the task is assigned. A pull failure shows as a `Rejected` task with the pull error."
  - text: The nodes are out of memory
    why: "Reservations that do not fit read *insufficient resources*, and the memory in use is never counted."
  - text: The service has too many replicas
    why: "Replicas alone never block. Only `--replicas-max-per-node` does, with *max replicas per node limit exceed*."
explain: Compare the constraints in `docker service inspect` with the labels in `docker node inspect`. Keys are case sensitive and an unknown key such as `node.lables.zone` matches no node, without an error when the service is created.
```

## Engine labels

An **engine label** is set in a node's own Docker Engine, in `daemon.json` or with `dockerd --label`, and the node reports it to the managers. node3 gets one:

```console runnable
$ ssh -n node3 'sudo tee /etc/docker/daemon.json >/dev/null <<EOF
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"],
  "labels": ["storage=nvme"]
}
EOF
sudo sandbox-dockerd reload; docker info -f "{{.Labels}}"'; for i in $(seq 30); do docker node inspect -f '{{json .Description.Engine.Labels}}' node3 | grep -q storage && break; sleep 1; done; docker node inspect -f '{{json .Description.Engine.Labels}}' node3; docker service create -d -q --name fast --mode global --constraint engine.labels.storage==nvme busybox sleep infinity >/dev/null; sleep 4; docker service ps -f desired-state=running --format '{{.Name}} {{.Node}}' fast; docker service rm fast >/dev/null
[storage=nvme]
{"storage":"nvme"}
fast.l7v5j19v5zquylb4vl9m0gfy1 node3
```

- **`"labels": ["storage=nvme"]`**: the daemon's labels, a list of `key=value`.
- **`sudo sandbox-dockerd reload`**: this sandbox's helper for a reload; it sends `SIGHUP` to `dockerd` (`kill -HUP "$(cat /var/run/docker.pid)"` in the script). `labels` is one of the settings the daemon reloads without a restart.
- **`[storage=nvme]`**: `docker info` on node3.
- **`{"storage":"nvme"}`**: `.Description.Engine.Labels` in `docker node inspect` on the manager. The node's **description** is what the node reports about itself, where `.Spec.Labels` is what the managers set.
- **`fast.l7v5j19v… node3`**: `engine.labels.storage==nvme` matches node3 only. A global service's task is named after the node's ID, not a slot number.

Which to use (from the docs):

> Node labels can be used to limit critical tasks to nodes that meet certain requirements. For example, schedule only on machines where special workloads should be run, such as machines that meet PCI-SS compliance.
>
> A compromised worker could not compromise these special workloads because it cannot change node labels.
>
> Engine labels, however, are still useful because some features that do not affect secure orchestration of containers might be better off set in a decentralized manner.

Any machine that joins the swarm can claim any engine label. Use node labels for anything that matters for security.

## Spread preferences

A constraint says where tasks **may** run. A **placement preference** says how to divide them: `--placement-pref spread=node.labels.zone` splits the tasks evenly over the **values** of the label, then over the nodes inside each value. node1 and node2 are in zone `a`, node3 alone in zone `b`:

```console runnable
$ docker service create --detach=false -q --name zoned --replicas 4 --placement-pref spread=node.labels.zone busybox sleep infinity >/dev/null; docker service ps -f desired-state=running --format '{{.Node}}' zoned | sort | uniq -c; docker service inspect -f '{{json .Spec.TaskTemplate.Placement}}' zoned
      1 node1
      1 node2
      2 node3
{"Preferences":[{"Spread":{"SpreadDescriptor":"node.labels.zone"}}],"Platforms":[{"Architecture":"amd64","OS":"linux"},{"OS":"linux"},{"Architecture":"arm64","OS":"linux"},{"Architecture":"386","OS":"linux"},{"Architecture":"ppc64le","OS":"linux"},{"Architecture":"riscv64","OS":"linux"},{"Architecture":"s390x","OS":"linux"}]}
```

- **`1 node1`**, **`1 node2`**, **`2 node3`**: four tasks, two per zone. Zone `b` has one node, so node3 takes both of its tasks. Without the preference, the default spread would give 2, 1, 1 in some order, three of the four in zone `a`.
- **`"Preferences":[{"Spread":{"SpreadDescriptor":"node.labels.zone"}}]`**: how the service stores it. `spread` is the only strategy.
- **`"Platforms":[…]`**: added by the CLI from the image's index (the stacks lesson); the platform filter, below, reads it.

The preferences build a tree of node groups (from the source, swarmkit `manager/scheduler/nodeset.go`):

```go
			descriptor := spread.SpreadDescriptor
			var value string
			switch {
			case len(descriptor) > len(constraint.NodeLabelPrefix) && strings.EqualFold(descriptor[:len(constraint.NodeLabelPrefix)], constraint.NodeLabelPrefix):
				if node.Spec.Annotations.Labels != nil {
					value = node.Spec.Annotations.Labels[descriptor[len(constraint.NodeLabelPrefix):]]
				}
			case len(descriptor) > len(constraint.EngineLabelPrefix) && strings.EqualFold(descriptor[:len(constraint.EngineLabelPrefix)], constraint.EngineLabelPrefix):
				if node.Description != nil && node.Description.Engine != nil && node.Description.Engine.Labels != nil {
					value = node.Description.Engine.Labels[descriptor[len(constraint.EngineLabelPrefix):]]
				}
			// TODO(aaronl): Support other items from constraint
			// syntax like node ID, hostname, os/arch, etc?
			default:
				continue
			}
```

- **`node.labels.`** and **`engine.labels.`**: the only descriptors read. Anything else hits **`default: continue`** and is skipped.
- **`var value string`**: it stays **`""`** for a node without the label, so those nodes form a group of their own (the next example). The source's comment: "This makes sure that the tree structure is not affected by which properties nodes have and don't have."

A preference never leaves a task pending. It only orders the nodes the filters let through, and the filters still apply:

```console runnable
$ docker service update --detach=false -q --replicas 6 --replicas-max-per-node 2 zoned >/dev/null; docker service ps -f desired-state=running --format '{{.Node}}' zoned | sort | uniq -c
      2 node1
      2 node2
      2 node3
```

- **`--replicas 6 --replicas-max-per-node 2`**: six tasks, at most two per node.
- **`2 node1`**, **`2 node2`**, **`2 node3`**: each zone's share is three, but node3 cannot take a third, so the extra task went to zone `a`. From the docs: "If the nodes in one category … can't handle their fair share of tasks due to constraints or resource limitations, the extra tasks will be assigned to other nodes instead, if possible."

Change placement on a running service:

```console runnable
$ docker service update --detach=false -q --constraint-add node.role==worker --placement-pref-rm spread=node.labels.zone --replicas-max-per-node 0 zoned >/dev/null; docker service ps -f desired-state=running --format '{{.Node}}' zoned | sort | uniq -c; docker service inspect -f '{{json .Spec.TaskTemplate.Placement.Constraints}} {{json .Spec.TaskTemplate.Placement.Preferences}} {{.Spec.TaskTemplate.Placement.MaxReplicas}}' zoned; docker service rm zoned >/dev/null
      3 node2
      3 node3
["node.role==worker"] null 0
```

- **`--constraint-add node.role==worker`**: adds a constraint.
- **`--placement-pref-rm spread=node.labels.zone`**: removes the preference that matches the string. `--placement-pref-add` appends one after the existing ones.
- **`--replicas-max-per-node 0`**: `0` means no limit.
- **`3 node2`**, **`3 node3`**: the update replaced the tasks, and node1, a manager, gets none.
- **`["node.role==worker"] null 0`**: the stored constraint, no preferences, no limit.

### Nodes without the label

Take `zone` off node2:

```console runnable
$ docker node update --label-rm zone node2 >/dev/null; docker service create --detach=false -q --name nolabel --replicas 6 --placement-pref spread=node.labels.zone busybox sleep infinity >/dev/null; docker service ps -f desired-state=running --format '{{.Node}}' nolabel | sort | uniq -c; docker service rm nolabel >/dev/null; docker node update --label-add zone=a node2 >/dev/null
      2 node1
      2 node2
      2 node3
```

- **`2 node1`**, **`2 node2`**, **`2 node3`**: three groups now, `a` (node1), `b` (node3) and **no label** (node2), two tasks each. From the docs:

> Nodes which are missing the label used to spread still receive task assignments. As a group, these nodes receive tasks in equal proportion to any of the other groups identified by a specific label value. In a sense, a missing label is the same as having the label with a null value attached to it. If the service should only run on nodes with the label being used for the spread preference, the preference should be combined with a constraint.

### Several preferences

`zone` back on node2, and a `rack` label on each node:

```console runnable
$ docker node update --label-add rack=r1 node1 >/dev/null; docker node update --label-add rack=r2 node2 >/dev/null; docker node update --label-add rack=r3 node3 >/dev/null; docker service create --detach=false -q --name two --replicas 8 --placement-pref spread=node.labels.zone --placement-pref spread=node.labels.rack busybox sleep infinity >/dev/null; docker service ps -f desired-state=running --format '{{.Node}}' two | sort | uniq -c; docker service rm two >/dev/null
      2 node1
      2 node2
      4 node3
```

- **`--placement-pref spread=node.labels.zone --placement-pref spread=node.labels.rack`**: in order, first by zone, then by rack inside each zone.
- **`2 node1`**, **`2 node2`**: zone `a` got four of the eight tasks, split over its two racks, `r1` and `r2`.
- **`4 node3`**: zone `b` got the other four, all on its only rack and node.

### What the CLI checks

```console runnable
$ docker service create -d --name p --placement-pref pack=node.labels.zone busybox sleep infinity; docker service create -d --name p --placement-pref node.labels.zone busybox sleep infinity; docker service create -d -q --name p --placement-pref spread=node.hostname --placement-pref spread=whatever busybox sleep infinity >/dev/null && docker service inspect -f '{{json .Spec.TaskTemplate.Placement.Preferences}}' p; docker service rm p >/dev/null
invalid argument "pack=node.labels.zone" for "--placement-pref" flag: unsupported placement preference pack (only spread is supported)

Usage:  docker service create [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker service create --help' for more information
invalid argument "node.labels.zone" for "--placement-pref" flag: placement preference must be of the format "<strategy>=<arg>"

Usage:  docker service create [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker service create --help' for more information
[{"Spread":{"SpreadDescriptor":"node.hostname"}},{"Spread":{"SpreadDescriptor":"whatever"}}]
```

- **`unsupported placement preference pack (only spread is supported)`** and **`placement preference must be of the format "<strategy>=<arg>"`**: the CLI refuses these (from the source, docker/cli `cli/command/service/opts.go`):

```go
func (o *placementPrefOpts) Set(value string) error {
	strategy, arg, ok := strings.Cut(value, "=")
	if !ok || strategy == "" {
		return errors.New(`placement preference must be of the format "<strategy>=<arg>"`)
	}
	if strategy != "spread" {
		return fmt.Errorf("unsupported placement preference %s (only spread is supported)", strategy)
	}

	o.prefs = append(o.prefs, swarm.PlacementPreference{
		Spread: &swarm.SpreadOver{
			SpreadDescriptor: arg,
		},
	})
	o.strings = append(o.strings, value)
	return nil
}
```

- **`[{"Spread":{"SpreadDescriptor":"node.hostname"}},{"Spread":{"SpreadDescriptor":"whatever"}}]`**: anything after `spread=` is stored. Neither is a label, so the scheduler skips both (the `default: continue` above). `spread=node.hostname` is a no-op: the default already spreads over nodes.

The docs add:

> Placement preferences are ignored for global services.

```quiz
id: spread-count
question: node1 is labelled `zone=a`, and node2 and node3 `zone=b`. A service with **6 replicas** and `--placement-pref spread=node.labels.zone` starts. How many tasks run on node1?
options:
  - text: "2"
    why: "That is the default spread over three nodes. The preference splits over the two zones first."
  - text: "3"
    correct: true
  - text: "4"
    why: "Each zone gets half, three tasks."
  - text: "6"
    why: "Zone `b` has nodes that pass every filter, so it gets its share."
explain: The six tasks are split evenly over the two zones, three each. node1 is alone in zone `a`, so it gets all three; node2 and node3 share the other three.
```

## Tasks per node

`--replicas-max-per-node` caps how many tasks of the service one node may run:

```console runnable
$ docker service create -d -q --name capped --replicas 4 --replicas-max-per-node 1 busybox sleep infinity >/dev/null; sleep 5; docker service ls --filter name=capped --format '{{.Name}} {{.Replicas}}'; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} | {{.Error}}' capped; docker service scale -d capped=3 >/dev/null; sleep 2; docker service ls --filter name=capped --format '{{.Name}} {{.Replicas}}'; docker service rm capped >/dev/null
capped 3/4 (max 1 per node)
capped.1 node3 Running 4 seconds ago |
capped.2 node1 Running 4 seconds ago |
capped.3  Pending 5 seconds ago | "no suitable node (max replicas per node limit exceed)"
capped.4 node2 Running 4 seconds ago |
capped 3/3 (max 1 per node)
```

- **`capped 3/4 (max 1 per node)`**: `docker service ls` shows the cap next to the count.
- **`capped.3  Pending … "no suitable node (max replicas per node limit exceed)"`**: three nodes, one task each, and the fourth has nowhere to go. The message is worded that way in the source, with no node count:

```go
func (f *MaxReplicasFilter) Check(n *NodeInfo) bool {
	return uint64(n.ActiveTasksCountByService[f.t.ServiceID]) < f.t.Spec.Placement.MaxReplicas
}

// Explain returns an explanation of a failure.
func (f *MaxReplicasFilter) Explain(_ int) string {
	return "max replicas per node limit exceed"
}
```

- **`capped 3/3 (max 1 per node)`** after `docker service scale -d capped=3`: the waiting task is gone.

The docs pair it with a preference:

> One example where this can be useful is to balance tasks over a set of data centers together with `--placement-pref` and let `--replicas-max-per-node` setting make sure that replicas are not migrated to another datacenter during maintenance or datacenter failure.

## Reservations and limits

A **reservation** is what a task needs: the scheduler places it only on a node that still has that much CPU or memory unreserved, and the task holds it for as long as it runs. A **limit** caps what the container may use, enforced by the kernel on the node ([[configuring-containers]]), and the scheduler ignores it.

```console runnable
$ docker service create -d -q --name big --replicas 4 --reserve-memory 1G busybox sleep infinity >/dev/null; sleep 5; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} | {{.Error}}' big; docker service inspect -f '{{json .Spec.TaskTemplate.Resources}}' big
big.1 node3 Running 4 seconds ago |
big.2 node1 Running 4 seconds ago |
big.3 node2 Running 4 seconds ago |
big.4  Pending 4 seconds ago | "no suitable node (insufficient resources on 3 nodes)"
{"Limits":{},"Reservations":{"MemoryBytes":1073741824}}
```

- **`--reserve-memory 1G`**: 1 GiB, **`"MemoryBytes":1073741824`**. The CLI reads `G` as 1024³.
- **`big.1`**, **`big.2`**, **`big.3`**: one per node. A node has about 1.93 GiB, so a second 1 GiB task does not fit on any of them.
- **`big.4  Pending … "no suitable node (insufficient resources on 3 nodes)"`**.
- **`"Limits":{}`**: no limit was set.

The check (from the source, swarmkit `manager/scheduler/filter.go`):

```go
func (f *ResourceFilter) Check(n *NodeInfo) bool {
	if f.reservations.NanoCPUs > n.AvailableResources.NanoCPUs {
		return false
	}

	if f.reservations.MemoryBytes > n.AvailableResources.MemoryBytes {
		return false
	}

	for _, v := range f.reservations.Generic {
		enough, err := genericresource.HasEnough(n.AvailableResources.Generic, v)
		if err != nil || !enough {
			return false
		}
	}

	return true
}
```

- **`n.AvailableResources`**: the node's CPUs and memory **minus** the reservations of the tasks already on it. What the containers actually use never enters.

```console runnable
$ docker service create -d -q --name more --reserve-memory 512M busybox sleep infinity >/dev/null; docker service create -d -q --name cpus --reserve-cpu 5 busybox sleep infinity >/dev/null; docker service create -d -q --name limited --limit-memory 64G busybox sleep infinity >/dev/null; sleep 5; for s in more cpus limited; do docker service ps --no-trunc --format "$s {{.Node}} {{.CurrentState}} | {{.Error}}" $s; done; docker service rm more cpus limited >/dev/null
more node1 Running 6 seconds ago |
cpus  Pending 5 seconds ago | "no suitable node (insufficient resources on 3 nodes)"
limited node2 Running 4 seconds ago |
```

- **`more node1 Running`**: 512 MiB fits next to `big`'s 1 GiB, on any node.
- **`cpus  Pending … insufficient resources on 3 nodes`**: `--reserve-cpu 5`, and the nodes have 4.
- **`limited node2 Running`**: `--limit-memory 64G` on 2 GB nodes. A limit is an upper bound, not a need. From the docs: "The task will be scheduled even if each of your nodes has only 2GB of memory, because `--limit-memory` is an upper limit."

A reservation is held until the task's container has stopped. Remove `big` and start the same reservation again right away:

```console runnable
$ docker service rm big >/dev/null; docker service create -d -q --name big2 --replicas 3 --reserve-memory 1G busybox sleep infinity >/dev/null; sleep 3; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} | {{.Error}}' big2; ssh -n node1 "docker ps -a --format '{{.Names}} {{.Status}}'" | sed 's/\.[a-z0-9]* / /'; docker inspect -f '{{json .Config.Cmd}} {{.Config.StopSignal}}' busybox; sleep 12; ssh -n node1 "docker ps -a --format '{{.Names}} {{.Status}}'" | sed 's/\.[a-z0-9]* / /'; docker service ps --no-trunc -f desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}} | {{.Error}}' big2; docker service rm big2 >/dev/null
big2.1  Pending 2 seconds ago | "no suitable node (insufficient resources on 3 nodes)"
big2.2  Pending 2 seconds ago | "no suitable node (insufficient resources on 3 nodes)"
big2.3  Pending 2 seconds ago | "no suitable node (insufficient resources on 3 nodes)"
big.2 Up 9 seconds
["sh"]
big2.3 Up 4 seconds
big2.1 node2 Running 4 seconds ago |
big2.2 node3 Running 4 seconds ago |
big2.3 node1 Running 4 seconds ago |
```

- **`big2.1`**, **`big2.2`**, **`big2.3`** all **`Pending … insufficient resources on 3 nodes`**: three seconds after `docker service rm big`, its tasks still count.
- **`big.2 Up 9 seconds`**: on node1, `big`'s container still runs. `sleep infinity` is PID 1, which ignores `SIGTERM` unless it handles it, and the image sets no stop signal (**`["sh"] `**: `.Config.Cmd`, then an empty `.Config.StopSignal`, so the default `SIGTERM`). Docker waits the stop grace period, 10 seconds, then kills it.
- **`big2.3 Up 4 seconds`** and all three **`Running`** twelve seconds later: once the old containers were gone, so were their reservations.

### Two reasons at once

`both` reserves 1500 MiB on each zone `a` node, then `filler` wants 1 GiB on node2:

```console runnable
$ docker service create -d -q --name both --replicas 2 --constraint node.labels.zone==a --reserve-memory 1500M busybox sleep infinity >/dev/null; sleep 3; docker service create -d -q --name filler --constraint node.hostname==node2 --reserve-memory 1G busybox sleep infinity >/dev/null; sleep 4; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} | {{.Error}}' both filler; docker service rm both filler >/dev/null
both.1 node1 Running 7 seconds ago |
both.2 node2 Running 7 seconds ago |
filler.1  Pending 3 seconds ago | "no suitable node (insufficient resources on 2 nodes; scheduling constraints not satisfied on 1 node)"
```

- **`both.1 node1`**, **`both.2 node2`**: each zone `a` node now has under 500 MiB unreserved.
- **`filler.1  Pending … "no suitable node (insufficient resources on 2 nodes; scheduling constraints not satisfied on 1 node)"`**: node1 and node2 failed the **resource** filter, which runs before the constraint filter, so they were counted there. node3 has the memory but is not node2. The reasons are sorted by how many nodes failed each (from the source, swarmkit `manager/scheduler/pipeline.go`):

```go
func (p *Pipeline) Explain() string {
	var explanation string

	// Sort from most failures to least

	sortedByFailures := make([]checklistEntry, len(p.checklist))
	copy(sortedByFailures, p.checklist)
	sort.Sort(sort.Reverse(checklistByFailures(sortedByFailures)))

	for _, entry := range sortedByFailures {
		if entry.failureCount > 0 {
			if len(explanation) > 0 {
				explanation += "; "
			}
			explanation += entry.f.Explain(entry.failureCount)
		}
	}

	return explanation
```

and the scheduler wraps the result (from the source, swarmkit `manager/scheduler/scheduler.go`):

```go
			if explanation != "" {
				newT.Status.Err = "no suitable node (" + explanation + ")"
			} else {
				newT.Status.Err = "no suitable node"
			}
```

So a reason counts each node once, under the **first** filter it failed. `insufficient resources on 2 nodes` does not mean those nodes match the constraints.

Reserving well, from the docs:

> If `--reserve-memory` is greater than or equal to `--limit-memory`, Docker won't schedule a service on a host that doesn't have enough memory. `--limit-memory` will limit the service's memory to stay within that limit, so if every service has a memory-reservation and limit set, Docker services will be less likely to saturate the host. Other non-service containers or applications running directly on the Docker host could still exhaust memory.

The docs call reserving and limiting the same amount **conservative**, and reserving the normal need while limiting at the peak **flexible**.

### The two limits with no reservation twin

`--limit-memory` has `--reserve-memory` beside it and `--limit-cpu` has `--reserve-cpu`, but
`--limit-pids` stands alone: there is no reserving a number of processes. All three limits on one
service, followed all the way down to the cgroup that enforces them:

```console runnable
$ docker service create --name lim --replicas 1 --limit-cpu 0.5 --limit-pids 100 --limit-memory 64M busybox:1.36 sleep 600
$ docker service inspect lim -f '{{json .Spec.TaskTemplate.Resources.Limits}}'
{"NanoCPUs":500000000,"MemoryBytes":67108864,"Pids":100}
$ docker inspect $(docker ps -q --filter label=com.docker.swarm.service.name=lim) -f 'NanoCpus={{.HostConfig.NanoCpus}} PidsLimit={{.HostConfig.PidsLimit}} Memory={{.HostConfig.Memory}}'
NanoCpus=500000000 PidsLimit=100 Memory=67108864
$ docker exec $(docker ps -q --filter label=com.docker.swarm.service.name=lim) sh -c 'cat /sys/fs/cgroup/cpu.max /sys/fs/cgroup/pids.max'
50000 100000
100
```

Three representations of the same three numbers:

- **`--limit-cpu 0.5`** is stored as **`"NanoCPUs":500000000`**, half of a billion nanoCPUs, and
  reaches the kernel as **`cpu.max` = `50000 100000`**: 50 ms of CPU in every 100 ms period.
- **`--limit-pids 100`** becomes **`"Pids":100`** and **`pids.max` = `100`**. The help calls it
  "Limit maximum number of processes (default 0 = unlimited)".
- **`--limit-memory 64M`** is **67108864** bytes, `M` read as 1024² as it is above.

The task scheduled and ran, because all three are upper bounds rather than needs - the same rule
`--limit-memory 64G` demonstrated on 2 GB nodes.

`--limit-pids` has one sharp edge. Zero means unlimited, as documented, and it drops the key
rather than storing a zero. A **negative** value is accepted too, stored as given, and quietly
produces no limit at all:

```console runnable
$ docker service update --limit-pids 0 lim >/dev/null; docker service inspect lim -f '{{json .Spec.TaskTemplate.Resources.Limits}}'
{}
$ docker service update --limit-pids -5 lim >/dev/null; echo "exit=$?"
exit=0
$ docker service inspect lim -f '{{json .Spec.TaskTemplate.Resources.Limits}}'
{"Pids":-5}
$ docker service ls --filter name=lim --format '{{.Replicas}}'
1/1
$ docker inspect $(docker ps -q --filter label=com.docker.swarm.service.name=lim) -f '{{.HostConfig.PidsLimit}}'
<nil>
$ docker exec $(docker ps -q --filter label=com.docker.swarm.service.name=lim) sh -c 'cat /sys/fs/cgroup/pids.max'
max
```

`{"Pids":-5}` is in the spec, the service converges to `1/1`, no task reports an error, and the
container's limit is `<nil>` with a cgroup reading `max`. Nothing rejected it and nothing applied
it. A value typed wrong this way asks for a limit, reports success, and leaves the task
unlimited - worth knowing before a `--limit-pids` is trusted to be holding anything.

Only a value the CLI cannot parse is refused, and that happens before the daemon is involved:

```console runnable
$ docker service update --limit-cpu abc lim; echo "exit=$?"
invalid argument "abc" for "--limit-cpu" flag: failed to parse abc as a rational number
exit=125
```

Exit **125** is the CLI rejecting its own arguments, as against the daemon's exit 1.

## Host ports and platforms

Two filters come from the service itself rather than from flags about placement:

```console runnable
$ docker service create -d -q --name hostport --replicas 4 --publish mode=host,published=8090,target=80 nginx:alpine >/dev/null; sleep 6; docker service ps --no-trunc -f desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}} | {{.Error}}' hostport; docker service rm hostport >/dev/null
hostport.1 node3 Running 5 seconds ago |
hostport.2 node1 Running 5 seconds ago |
hostport.3  Pending 5 seconds ago | "no suitable node (host-mode port already in use on 3 nodes)"
hostport.4 node2 Running 5 seconds ago |
```

- **`--publish mode=host,published=8090,target=80`**: host mode binds port 8090 on the node running the task, with no routing mesh ([[swarm-fundamentals]]).
- **`hostport.3  Pending … "no suitable node (host-mode port already in use on 3 nodes)"`**: four tasks, three nodes, one port 8090 each. The fourth waits.

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -H 'Content-Type: application/json' -d '{"Name":"amd","TaskTemplate":{"ContainerSpec":{"Image":"busybox","Command":["sleep","infinity"]},"Placement":{"Platforms":[{"Architecture":"amd64","OS":"linux"}]}}}' http://localhost/services/create; echo; sleep 4; docker service ps --no-trunc --format '{{.Name}} {{.CurrentState}} | {{.Error}}' amd; docker service rm amd >/dev/null; docker service create -d -q --name nores --no-resolve-image busybox sleep infinity >/dev/null; docker service inspect -f '{{json .Spec.TaskTemplate.Placement}} {{.Spec.TaskTemplate.ContainerSpec.Image}}' nores; docker service rm nores >/dev/null
{"ID":"msw2b1lgasg6o2b9hf2nisarz","Warnings":null}

amd.1 Pending 3 seconds ago | "no suitable node (unsupported platform on 3 nodes)"
{} busybox:latest
```

- **`"Platforms":[{"Architecture":"amd64","OS":"linux"}]`**: a service created through the API, `POST /services/create`, saying its image runs only on `linux/amd64`.
- **`amd.1 Pending … "no suitable node (unsupported platform on 3 nodes)"`**: the nodes are `aarch64`. The filter (from the source, swarmkit `manager/scheduler/filter.go`):

```go
func (f *PlatformFilter) platformEqual(imgPlatform, nodePlatform api.Platform) bool {
	// normalize "x86_64" architectures to "amd64"
	if imgPlatform.Architecture == "x86_64" {
		imgPlatform.Architecture = "amd64"
	}
	if nodePlatform.Architecture == "x86_64" {
		nodePlatform.Architecture = "amd64"
	}

	// normalize "aarch64" architectures to "arm64"
	if imgPlatform.Architecture == "aarch64" {
		imgPlatform.Architecture = "arm64"
	}
	if nodePlatform.Architecture == "aarch64" {
		nodePlatform.Architecture = "arm64"
	}

	if (imgPlatform.Architecture == "" || imgPlatform.Architecture == nodePlatform.Architecture) && (imgPlatform.OS == "" || imgPlatform.OS == nodePlatform.OS) {
		return true
	}
	return false
}
```

- **`"aarch64"` → `"arm64"`**, **`"x86_64"` → `"amd64"`**: the node's kernel names are turned into image names before comparing.
- **`imgPlatform.Architecture == ""`**: an entry with no architecture matches any. The `{"OS":"linux"}` the CLI wrote for `busybox` above lets every Linux node through.
- **`--no-resolve-image`**: the CLI does not look the image up, **`{}`**: no platforms, and **`busybox:latest`** with no digest. The platform filter has nothing to check, and a node of the wrong architecture would take the task and fail to run it.

## Generic resources

A node can advertise resources of its own, such as GPUs or disks, in `daemon.json`. node2 gets two `SSD` units and two named `GPU`s:

```console runnable
$ ssh -n node2 'sudo tee /etc/docker/daemon.json >/dev/null <<EOF
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"],
  "node-generic-resources": ["SSD=2", "GPU=gpu-0", "GPU=gpu-1"]
}
EOF
sudo sandbox-dockerd restart >/dev/null'; for i in $(seq 60); do docker node inspect -f '{{json .Description.Resources.GenericResources}}' node2 | grep -q SSD && [ "$(docker node inspect -f '{{.Status.State}}' node2)" = ready ] && break; sleep 1; done; docker node inspect -f '{{json .Description.Resources.GenericResources}}' node2
[{"DiscreteResourceSpec":{"Kind":"SSD","Value":2}},{"NamedResourceSpec":{"Kind":"GPU","Value":"gpu-0"}},{"NamedResourceSpec":{"Kind":"GPU","Value":"gpu-1"}}]
```

- **`"node-generic-resources": ["SSD=2", "GPU=gpu-0", "GPU=gpu-1"]`**: `key=number` is a **discrete** resource, a count. `key=name`, repeated, is a **named** set, one item each.
- **`sudo sandbox-dockerd restart`**: the daemon restarted with the new file.
- **`{"DiscreteResourceSpec":{"Kind":"SSD","Value":2}}`**, **`{"NamedResourceSpec":{"Kind":"GPU","Value":"gpu-0"}}`**: what the node now reports, in `.Description.Resources.GenericResources`.

The daemon flag is `--node-generic-resource`; the docs' text calls it `--node-generic-resources`, which is the `daemon.json` key.

```console runnable
$ docker service create -d -q --name ssd --replicas 3 --generic-resource SSD=1 busybox sleep infinity >/dev/null; sleep 6; docker service ps --no-trunc --format '{{.Name}} {{.Node}} {{.CurrentState}} | {{.Error}}' ssd; docker service rm ssd >/dev/null; sleep 2
ssd.1  Pending 5 seconds ago | "no suitable node (insufficient resources on 3 nodes)"
ssd.2 node2 Running 5 seconds ago |
ssd.3 node2 Running 5 seconds ago |
```

- **`--generic-resource SSD=1`**: each task reserves one `SSD`.
- **`ssd.2 node2`**, **`ssd.3 node2`**: node2 has two, and nobody else has any.
- **`ssd.1  Pending … insufficient resources on 3 nodes`**: the third task. Generic resources go through the same resource filter as memory and CPU.

A service asks for a **number** of a named resource, and each task is given particular ones:

```console runnable
$ docker service create -d -q --name gpu --replicas 2 --generic-resource GPU=1 busybox sleep infinity >/dev/null; sleep 6; docker service ps --format '{{.Name}} {{.Node}} {{.CurrentState}}' gpu; docker service inspect -f '{{json .Spec.TaskTemplate.Resources.Reservations}}' gpu; ssh -n node2 'for c in $(docker ps -q -f label=com.docker.swarm.service.name=gpu); do docker exec $c env | grep DOCKER_RESOURCE; done'; for t in $(docker service ps -q gpu); do docker inspect -f '{{json .GenericResources}}' $t; done; docker service rm gpu >/dev/null
gpu.1 node2 Running 5 seconds ago
gpu.2 node2 Running 5 seconds ago
{"GenericResources":[{"DiscreteResourceSpec":{"Kind":"GPU","Value":1}}]}
DOCKER_RESOURCE_GPU=gpu-0
DOCKER_RESOURCE_GPU=gpu-1
[{"NamedResourceSpec":{"Kind":"GPU","Value":"gpu-1"}}]
[{"NamedResourceSpec":{"Kind":"GPU","Value":"gpu-0"}}]
```

- **`--generic-resource GPU=1`**: one GPU per task, any of them.
- **`{"GenericResources":[{"DiscreteResourceSpec":{"Kind":"GPU","Value":1}}]}`**: the service stores a count.
- **`DOCKER_RESOURCE_GPU=gpu-0`**, **`DOCKER_RESOURCE_GPU=gpu-1`**: inside each container, the variable naming the GPU it was given, so the program knows which one to use.
- **`[{"NamedResourceSpec":{"Kind":"GPU","Value":"gpu-1"}}]`**: the task's `.GenericResources` in `docker inspect`, what the scheduler assigned.

The variable (from the source, swarmkit `api/genericresource/string.go`, called by the Engine with the prefix `DOCKER_RESOURCE`):

```go
func EnvFormat(res []*api.GenericResource, prefix string) []string {
	envs := make(map[string][]string)
	for _, v := range res {
		key := Kind(v)
		val := Value(v)
		envs[key] = append(envs[key], val)
	}

	env := make([]string, 0, len(res))
	for k, v := range envs {
		k = strings.ToUpper(prefix + "_" + k)
		env = append(env, k+"="+strings.Join(v, ","))
	}

	return env
}
```

- **`strings.ToUpper(prefix + "_" + k)`**: `DOCKER_RESOURCE_` and the kind in capitals; several items of one kind are joined with commas.

```console runnable
$ docker service create -d --name bad --generic-resource 'GPU=two' busybox sleep infinity; docker service create -d --name bad --generic-resource 'GPU' busybox sleep infinity 2>&1 | head -1
invalid generic-resource request `GPU=two`, Named Generic Resources is not supported for service create or update
invalid argument "GPU" for "--generic-resource" flag: invalid generic-resource format `GPU` expected `name=value`
```

- **`Named Generic Resources is not supported for service create or update`**: a service cannot ask for `gpu-1` by name, only for a count:

```go
func ParseGenericResources(value []string) ([]swarm.GenericResource, error) {
	if len(value) == 0 {
		return nil, nil
	}

	swarmResources, err := genericresource.Parse(value)
	if err != nil {
		return nil, fmt.Errorf("invalid generic resource specification: %w", err)
	}

	for _, res := range swarmResources {
		if res.NamedResourceSpec != nil {
			return nil, fmt.Errorf("invalid generic-resource request `%s=%s`, Named Generic Resources is not supported for service create or update",
				res.NamedResourceSpec.Kind, res.NamedResourceSpec.Value,
			)
		}
	}

	return swarmResources, nil
}
```

- **`invalid generic-resource format `GPU` expected `name=value``**: the CLI wants `kind=count`.

The docs' use case:

> The current expected use case is to advertise NVIDIA GPUs so that services requesting `NVIDIA-GPU=[0-16]` can land on a node that has enough GPUs for the task to run.

Advertising a GPU does not make it reachable in the container. That still needs the device ([[configuring-containers]]); the resource only steers placement and sets the variable.

## In a stack

The same settings live under `deploy` in a Compose file ([[swarm-fundamentals]]):

```console runnable
$ mkdir -p /home/learner/lab/place && cd /home/learner/lab/place && cat > place.yaml <<'EOF'
services:
  web:
    image: nginx:alpine
    deploy:
      replicas: 4
      placement:
        constraints:
          - node.labels.zone == a
        preferences:
          - spread: node.labels.rack
        max_replicas_per_node: 2
      resources:
        reservations:
          cpus: '0.25'
          memory: 64M
        limits:
          cpus: '0.5'
          memory: 128M
EOF
docker stack deploy -d -c place.yaml place; sleep 6; docker service ps -f desired-state=running --format '{{.Name}} {{.Node}}' place_web; docker service inspect -f '{{json .Spec.TaskTemplate.Placement.Constraints}} {{json .Spec.TaskTemplate.Placement.Preferences}} {{.Spec.TaskTemplate.Placement.MaxReplicas}}' place_web; docker service inspect -f '{{json .Spec.TaskTemplate.Resources}}' place_web
Creating network place_default
Creating service place_web
place_web.1 node1
place_web.2 node1
place_web.3 node2
place_web.4 node2
["node.labels.zone == a"] [{"Spread":{"SpreadDescriptor":"node.labels.rack"}}] 2
{"Limits":{"NanoCPUs":500000000,"MemoryBytes":134217728},"Reservations":{"NanoCPUs":250000000,"MemoryBytes":67108864}}
```

- **`placement.constraints`**: a list, one constraint per item, written with spaces here.
- **`placement.preferences`**: a list of `spread:` items, in order.
- **`placement.max_replicas_per_node: 2`**: `--replicas-max-per-node`.
- **`resources.reservations`** and **`resources.limits`**: `cpus` as a string, `memory` with a unit.
- **`place_web.1 node1`** … **`place_web.4 node2`**: zone `a` only, two per rack, two per node.
- **`["node.labels.zone == a"]`**: the constraint is stored as written, spaces included.
- **`"NanoCPUs":500000000`**, **`"MemoryBytes":134217728`**: half a CPU and 128 MiB of limit; **`250000000`** and **`67108864`**: a quarter CPU and 64 MiB reserved.

```console runnable
$ cd /home/learner/lab/place && docker node inspect -f '{{.Description.Hostname}} {{json .Spec.Labels}}' node1 node2 node3; docker stack rm place; for n in node1 node2 node3; do docker node update --label-rm zone --label-rm rack $n >/dev/null; done; docker node update --label-rm disk --label-rm gpu node3 >/dev/null; docker node inspect -f '{{.Description.Hostname}} {{json .Spec.Labels}}' node1 node2 node3; rm -rf /home/learner/lab/place
node1 {"rack":"r1","zone":"a"}
node2 {"rack":"r2","zone":"a"}
node3 {"disk":"ssd","gpu":"","rack":"r3","zone":"b"}
Removing service place_web
Removing network place_default
node1 {}
node2 {}
node3 {}
```

- The labels before, then **`Removing service place_web`**, then **`{}`** on every node: `docker stack rm` removes services, never node labels. Take labels off with `docker node update --label-rm`.

```mistakes
- **A misspelled key.** `node.lables.zone==a` or `node.labels.DISK==ssd` is accepted, and the tasks wait forever with *scheduling constraints not satisfied*. Only bad operators, values and key characters are refused.
- **`arm64` in a constraint.** Nodes report `aarch64` and `x86_64`; `node.platform.arch==arm64` matches nothing. The platform filter normalizes names, constraints do not.
- **`!=` on a label some nodes lack.** A missing label is `""`, so `node.labels.disk!=ssd` also picks every unlabelled node.
- **Removing a label a running service needs.** The constraint enforcer rejects its tasks at once, and the replacements wait.
- **Spreading over a label only some nodes have.** The unlabelled nodes become one more group with an equal share. Add a constraint if they should get nothing.
- **Limits without reservations.** Limits stop a task from taking too much, but only reservations stop the scheduler from overfilling a node.
- **Expecting a removed service to free its reservations at once.** They are held until its containers have stopped, up to the stop grace period.
- **Placing by engine labels** for anything sensitive. Any machine can claim them; only managers set node labels.
- **Reading `insufficient resources on 2 nodes` as "those nodes match otherwise".** Each node is counted under the first filter it failed.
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
  Create a service **cache** with **4 replicas** of `nginx:alpine`, never more than **one per node**. With three nodes, one task has nowhere to go: find its reason with `docker service ps --no-trunc`.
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
  - name: The waiting task says why
    run: docker service ps --no-trunc cache -f desired-state=running --format '{{.CurrentState}} {{.Error}}' | grep Pending | cut -d'"' -f2
    expect: no suitable node (max replicas per node limit exceed)
solution: |
  docker service create -d --name cache --replicas 4 --replicas-max-per-node 1 nginx:alpine
  docker service ps --no-trunc cache
```

```task
id: reserve-fix
title: A reservation nobody can meet
goal: |
  The service **report** was created, but its task never starts. Find the reason, then change the service's **memory reservation** to **64 MB** so that it runs.
hints:
  - "`docker service ps --no-trunc report` gives the reason."
  - "`docker service inspect -f '{{json .Spec.TaskTemplate.Resources}}' report` shows what it reserves."
  - "`docker service update --reserve-memory 64M report`"
setup: |
  @include shared/cluster.sh
  docker service rm report >/dev/null 2>&1
  docker service create -d -q --name report --reserve-memory 64G nginx:alpine >/dev/null
checks:
  - name: report reserves 64 MiB
    run: docker service inspect -f '{{.Spec.TaskTemplate.Resources.Reservations.MemoryBytes}}' report
    expect: "67108864"
  - name: A task of report runs
    run: docker service ps report -f desired-state=running --format '{{.CurrentState}}' | grep -c Running
    expect: "1"
    within: 30
solution: |
  docker service ps --no-trunc report
  docker service update --reserve-memory 64M report
```

```task
id: typo-constraint
title: A constraint with a typo
goal: |
  node3 is labelled `disk=ssd`, and the service **db** should run there. Its task waits instead. Find the mistake in its constraint and fix the service, without removing it, so that **db** runs on node3.
hints:
  - "`docker service inspect -f '{{json .Spec.TaskTemplate.Placement.Constraints}}' db`"
  - "`--constraint-rm` takes the constraint exactly as stored; `--constraint-add` adds the right one, in the same update."
setup: |
  @include shared/cluster.sh
  docker node update --label-add disk=ssd node3 >/dev/null
  docker service rm db >/dev/null 2>&1
  docker service create -d -q --name db --constraint node.labels.dsik==ssd nginx:alpine >/dev/null
checks:
  - name: db's only constraint is node.labels.disk==ssd
    run: docker service inspect -f '{{join .Spec.TaskTemplate.Placement.Constraints ","}}' db
    match: '^node\.labels\.disk ?== ?ssd$'
  - name: db runs on node3
    run: docker service ps db -f desired-state=running --format '{{.Node}} {{.CurrentState}}' | grep -c '^node3 Running'
    expect: "1"
    within: 30
solution: |
  docker service inspect -f '{{json .Spec.TaskTemplate.Placement.Constraints}}' db
  docker service update --constraint-rm node.labels.dsik==ssd --constraint-add node.labels.disk==ssd db
```
