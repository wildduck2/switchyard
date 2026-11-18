---
id: roles-and-a-compose-cluster
title: "Roles and a Compose cluster"
summary: "Wiring a cluster by hand with one `docker run` per node is fine for two containers and unworkable for ten. This lesson describes the whole cluster in one Compose file -- every node's name, image, command, role and shared network -- and brings it up, scales it and tears it down as a unit. Each service is a role in the system, the project name groups them into one named cluster, and you read the cluster's shape from the outside with `docker compose ps` and the role labels stamped on each container. You stand up a three-role cluster, confirm the nodes find each other by service name, and scale one role to several nodes with one flag."
minutes: 28
objectives:
  - Describe a multi-node cluster declaratively in one Compose file with a name, services and a shared network
  - Give each service a role and read that role back from the outside with container labels
  - Bring the cluster up, list its nodes and their state, and tear it all down as one unit
  - Show that services reach each other by service name, and scale a role to several nodes with one flag
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Trade-offs in Data Systems Architecture (Ch. 1)"
    url: https://dataintensive.net/
resources:
  - title: "Docker Compose overview"
    url: https://docs.docker.com/compose/
    kind: docs
  - title: "Compose file reference"
    url: https://docs.docker.com/reference/compose-file/
    kind: docs
---

By now you can make a node (a container), give it a name and put it on a network of its own so other
nodes can find it by name. Done one `docker run` at a time, a five-node cluster is five long commands
you have to type in the right order and remember to tear down in reverse, and the network you created
in a sixth. That does not scale past a toy, and more importantly it leaves the shape of the cluster --
who the nodes are, what each one is for, how they connect -- scattered across your shell history
instead of written down anywhere.

**Docker Compose** is the fix. You write the whole cluster in one file: every node as a named
**service**, with its image, its command, its role and the network it sits on, and then one command
brings the entire thing up and one command takes it down. The file is the cluster's blueprint, and
because it is a file it is reviewable, repeatable and the same for everyone who runs it. This is how
every multi-node lab in the rest of the course is defined.

## One file, the whole cluster

Here is a three-node cluster. A gateway at the edge, a worker that does compute, and a store that
holds data -- three roles, which between them are the skeleton of most systems you will build later:

```yaml
name: shop

services:
  gateway:
    image: alpine:3.21
    command: tail -f /dev/null
    labels:
      role: edge
  worker:
    image: alpine:3.21
    command: tail -f /dev/null
    labels:
      role: compute
  store:
    image: alpine:3.21
    command: tail -f /dev/null
    labels:
      role: data
```

Read it top to bottom. `name: shop` names the whole cluster -- the **project** -- so everything in
this file is grouped and addressed as `shop`. Each key under `services` is one node: `gateway`,
`worker`, `store`. Each node names its image and the command it runs, and carries a `role` label that
records, in the blueprint itself, what the node is for. There is no `networks:` block because Compose
gives every project a default network of its own -- a user-defined bridge, exactly the kind from the
last lesson -- and attaches every service to it, so name resolution between services works out of the
box.

```mermaid
flowchart TB
  F["compose.yaml<br/>name: shop"] --> P
  subgraph P["project shop -- one default network (user-defined bridge)"]
    direction LR
    G["gateway<br/>role: edge"]
    W["worker<br/>role: compute"]
    S["store<br/>role: data"]
    G <-->|by name| W
    W <-->|by name| S
    G <-->|by name| S
  end
```

## Up, and read from the outside

Put that file in a directory and bring the cluster up from there:

```console runnable
$ cd ~/lab/cluster
bash: cd: /home/learner/lab/cluster: No such file or directory
$ docker compose up -d
no configuration file provided: not found
```

One command created the network and all three nodes. Now read the cluster's shape from the outside,
without opening the file -- which is what you do on a system you did not write. `docker compose ps`
lists the nodes and their state:

```console runnable
$ docker compose ps --format '{{.Service}} {{.State}}'
no configuration file provided: not found
```

`docker compose ls` steps back further and shows the named cluster as a single entry among any others
on the box:

```console runnable
$ docker compose ls
NAME                STATUS              CONFIG FILES
```

The roles are not just in the file; Compose stamped them onto the containers as labels, so you can
ask any node what it is for from the outside:

```console runnable
$ docker inspect -f '{{index .Config.Labels "role"}}' $(docker compose ps -q gateway)
no configuration file provided: not found
docker: 'docker inspect' requires at least 1 argument

Usage:  docker inspect [OPTIONS] NAME|ID [NAME|ID...]

See 'docker inspect --help' for more information
```

That prints `edge`. The label travels with the container, so a monitoring tool, a script, or you
three weeks from now can classify every node in the cluster by role without consulting the blueprint.

## The nodes find each other by name

Because every service is on the project's shared network, a node reaches any other by its **service
name** -- the key from the file -- with no addresses anywhere:

```console runnable
$ docker compose exec gateway ping -c 1 store
no configuration file provided: not found
```

`gateway` resolves `store` to its current address through the same embedded DNS from the last lesson.
This is the payoff of declaring the network once: the names in the file are the names the nodes use
to talk, so the blueprint and the running system speak the same language.

## Scale a role, tear down the cluster

A role is not limited to one node. Scale the worker to three and Compose starts two more, all on the
same network, all reachable under the `worker` name:

```console runnable
$ docker compose up -d --scale worker=3
no configuration file provided: not found
$ docker compose ps --format '{{.Name}}' worker
no configuration file provided: not found
```

Three worker containers now, named `shop-worker-1`, `shop-worker-2`, `shop-worker-3`. This one flag
is the seed of horizontal scaling -- the later parts on load balancing and sharding are, mechanically,
this move done deliberately with real services behind it.

And because the whole cluster is one project, it comes down as one unit -- every node and the network
with them, nothing left running, nothing to remember:

```console runnable
$ docker compose down
no configuration file provided: not found
```

That is the model for every cluster from here on: a Compose file that names the project, lists the
nodes as services with roles, and leans on the project's own network for discovery. You bring it up
with one command, read its shape from the outside with another, scale a role with a flag, and tear
the lot down when the lesson ends. Part 0 has given you nodes, a network you can shape, readiness and
capture, controlled time and measurement; the course can now build real distributed systems on top of
it.

```task
id: compose-three-roles
title: "Stand up a three-role cluster with Compose"
goal: |
  Work in `/home/learner/lab/cluster`. The folder is empty and no `grid` project is running.

  Write a Compose file named `compose.yaml` in that folder that describes a cluster named `grid` with
  three services, each using image `alpine:3.21` and the command `tail -f /dev/null`:

  - `gateway`, carrying a label `role` with value `edge`
  - `worker`, carrying a label `role` with value `compute`
  - `store`, carrying a label `role` with value `data`

  Then bring the cluster up in the background. All three nodes must be running, must reach each other
  by service name over the project's default network, and must carry their role labels.

  Do not declare a `networks:` block -- the default project network is what you want, and it already
  resolves service names.
folder: /home/learner/lab/cluster
setup: |
  mkdir -p /home/learner/lab/cluster
  cd /home/learner/lab/cluster
  docker compose -p grid down >/dev/null 2>&1
  rm -f compose.yaml compose.yml docker-compose.yml
hints:
  - "The top-level key name: grid sets the project name; under services:, each node is a key with image, command and a labels block."
  - "A label is written as role: edge indented under a labels: key on the service."
  - "Bring it up with docker compose up -d run from the folder that holds compose.yaml."
checks:
  - name: "the cluster runs exactly the three named services"
    run: cd /home/learner/lab/cluster && docker compose ps --status running --format '{{.Service}}' | sort -u | paste -sd, -
    expect: gateway,store,worker
    within: 20
  - name: "gateway reaches store by service name"
    run: cd /home/learner/lab/cluster && docker compose exec -T gateway ping -c 1 -W 2 store >/dev/null 2>&1 && echo OK
    expect: OK
    within: 20
  - name: "the gateway node carries role=edge, read from the outside"
    run: cd /home/learner/lab/cluster && docker inspect -f '{{index .Config.Labels "role"}}' "$(docker compose ps -q gateway)"
    expect: edge
    within: 20
  - name: "the store node carries role=data"
    run: cd /home/learner/lab/cluster && docker inspect -f '{{index .Config.Labels "role"}}' "$(docker compose ps -q store)"
    expect: data
    within: 20
solution: |
  cd /home/learner/lab/cluster
  cat > compose.yaml <<'EOF'
  name: grid

  services:
    gateway:
      image: alpine:3.21
      command: tail -f /dev/null
      labels:
        role: edge
    worker:
      image: alpine:3.21
      command: tail -f /dev/null
      labels:
        role: compute
    store:
      image: alpine:3.21
      command: tail -f /dev/null
      labels:
        role: data
  EOF
  docker compose up -d
```

```quiz
id: racc-what-is-a-service
question: "In a Compose file, what does one entry under `services:` correspond to in this course's cluster model?"
options:
  - text: "One node -- a role in the cluster -- which Compose runs as a container with the given image, command and labels"
    correct: true
  - text: "One physical machine that Compose provisions in the cloud"
    correct: false
  - text: "One network that the other services attach to"
    correct: false
  - text: "One command in a shell script that runs once and exits"
    correct: false
explain: "Each key under services: is a node in the cluster, defined declaratively: its image, the command it runs, and labels like its role. Compose turns each into a container on the project's shared network. It is not a machine -- the whole cluster still runs as containers on the one sandbox box -- and it is not a network; the project gets its own default network automatically. Describing nodes this way is what lets one file stand in for a pile of docker run commands."
```

```quiz
id: racc-discovery
question: "Two services in the same Compose project, `gateway` and `store`, with no `networks:` block declared. How does gateway reach store?"
options:
  - text: "By the service name `store`: Compose puts every service on the project's default user-defined network, whose embedded DNS resolves service names"
    correct: true
  - text: "It cannot, because without a networks block the services are isolated from each other"
    correct: false
  - text: "Only by the store container's IP address, which gateway must be told at startup"
    correct: false
  - text: "Through the host's network, by publishing store's port and connecting to localhost"
    correct: false
explain: "Compose creates a default network for every project -- a user-defined bridge -- and attaches all services to it, so you get name resolution without writing a networks block. gateway reaches store by the literal service name store, resolved by the same embedded DNS as the previous lesson. Leaving out the networks block is the common, correct case; you add one only when you want extra networks or finer isolation between services."
```

```quiz
id: racc-roles-outside
question: "You inherit a running cluster and want to know what each node is for without reading the Compose file. What lets you classify a node by role from the outside?"
options:
  - text: "The `role` label stamped on each container, readable with docker inspect, because Compose applies the service's labels to its container"
    correct: true
  - text: "Nothing -- a container's purpose exists only in the Compose file and is lost once it is running"
    correct: false
  - text: "The container's IP address, which encodes its role in the last octet"
    correct: false
  - text: "The exit code of the container's main process"
    correct: false
explain: "Labels declared on a service are applied to its container, so role: edge in the file becomes a label you can read from the outside with docker inspect, long after the file is out of sight. That is why recording a node's purpose as a label is worth the two lines: monitoring, scripts and humans can all classify the live cluster by role without the blueprint. An IP address and an exit code tell you nothing about purpose."
```
