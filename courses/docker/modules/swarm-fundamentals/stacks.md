---
id: stacks
title: Stacks
summary: Typing `docker service create` for every part of an app does not scale, and it leaves no record. A stack deploys a whole app from a Compose file, with a `deploy` section for the swarm settings. Write one, deploy it, change it by redeploying, and learn which Compose keys a swarm ignores.
minutes: 15
objectives:
  - Deploy a multi-service app with `docker stack deploy`
  - Set replicas, update policy and placement in a Compose file's `deploy` section
  - Update a stack by editing its file and redeploying, and remove it
  - Know which Compose keys a swarm ignores, and how stacks handle variables
sources:
  - title: "Deploy a stack to a swarm"
    url: https://docs.docker.com/engine/swarm/stack-deploy/
  - title: "docker stack deploy"
    url: https://docs.docker.com/reference/cli/docker/stack/deploy/
  - title: "Compose Deploy Specification"
    url: https://docs.docker.com/reference/compose-file/deploy/
resources:
  - title: "docker stack config"
    url: https://docs.docker.com/reference/cli/docker/stack/config/
    kind: reference
    note: "Print a stack's final configuration after merging files and filling in variables."
  - title: "Compose file version 3 reference (legacy)"
    url: https://docs.docker.com/reference/compose-file/legacy-versions/
    kind: reference
    note: "The older format `docker stack` reads, and how it differs from the current specification."
  - title: "dockersamples/example-voting-app"
    url: https://github.com/dockersamples/example-voting-app
    kind: lab
    note: "A five-service sample app with a stack file, to deploy on your own swarm."
---

## A whole app from one file

A **stack** is a group of services, networks, volumes, secrets and configs, deployed together from a Compose file. The file looks like the ones from [[compose]], plus a `deploy` section for the swarm:

```yaml
@include shared/shop.yaml
```

```sh
docker stack deploy -c compose.yaml shop
```

```console
Creating network shop_back
Creating service shop_web
Creating service shop_cache
```

Everything gets the stack name as a prefix: `shop_web`, `shop_cache`, `shop_back`. Inside the stack, services still find each other by their short names, so `web` reaches `cache` at `cache:6379`. Networks default to the `overlay` driver.

`docker stack deploy` returns as soon as the swarm has the new state, before the tasks run. Add `--detach=false` to wait, like `docker service create` does.

```sh
docker stack ls
docker stack services shop
docker stack ps shop
```

## The deploy section

| Key | What it sets | `docker service create` flag |
| --- | --- | --- |
| `replicas`, `mode` | how many, or `global` | `--replicas`, `--mode` |
| `update_config` | `parallelism`, `delay`, `order`, `failure_action`, `monitor` | `--update-*` |
| `rollback_config` | the same, for rollbacks | `--rollback-*` |
| `restart_policy` | `condition`, `delay`, `max_attempts`, `window` | `--restart-*` |
| `resources` | `limits` and `reservations` of `cpus` and `memory` | `--limit-*`, `--reserve-*` |
| `placement` | `constraints`, `preferences`, `max_replicas_per_node` | `--constraint`, `--placement-pref` |
| `endpoint_mode` | `vip` or `dnsrr` | `--endpoint-mode` |

`docker compose` on a single Engine also reads `replicas` and `resources`, so one file can serve a laptop and a swarm.

```quiz
id: stack-names
question: A stack `shop` has services `web` and `cache` on its network `back`. How does `web` reach `cache`?
options:
  - text: By the name `cache`, as in Compose
    correct: true
  - Only as `shop_cache`
  - Only through a published port
  - By the IP of the node running it
explain: The stack's services share its networks, where each is known by its short name. `shop_cache` works too.
```

## What a swarm ignores

A swarm runs images from registries, on many nodes, and starts services in any order. Some Compose keys cannot mean anything there:

```console
$ docker stack deploy -c compose.yaml shop
Ignoring unsupported options: build, restart

Ignoring deprecated options:

container_name: Setting the container name is not supported.
```

- `build`: build and push the image first (Lesson 4), then name it in `image`.
- `restart`: use `deploy.restart_policy`.
- `container_name`: tasks are named by the swarm.
- `depends_on` is ignored without a word. Services start in any order, so an app must retry until what it needs answers, which it has to do anyway once tasks start moving between nodes.

`docker stack` reads the Compose file format version 3, older than the Compose Specification `docker compose` uses, so some newer keys are rejected. `docker stack config -c compose.yaml` prints the file as the stack sees it.

Variables work as in Compose, `${TAG:-alpine}` and all, but only from your shell: **stacks do not read `.env` files**. Export the variables, or put them on the command line:

```sh
TAG=1.27-alpine docker stack deploy -c compose.yaml shop
```

## Update and remove

To change a stack, edit the file and run the same `docker stack deploy` again. Services whose settings changed are updated with their update policy, and the rest are left alone. A service you delete from the file keeps running, unless you deploy with `--prune`.

```sh
docker stack rm shop
```

removes its services, networks, configs and secrets. Named volumes stay, as with `docker compose down`.

```command
id: stack-rm
question: Remove the stack `shop` and everything it created, except volumes.
accept: [docker stack rm shop]
pattern: '^docker stack (rm|remove|down) shop$'
placeholder: docker stack …
```

```mistakes
- **Leaving `build` in the file** and expecting the swarm to build. It warns and moves on, and the service fails if the image is not in a registry.
- **Relying on `depends_on`** for start order. Make services retry instead.
- **Counting on a `.env` file.** A stack never reads one, so variables fall back to their defaults or stay empty.
- **Deleting a service from the file** and expecting it to stop. Deploy with `--prune`, or remove it with `docker service rm`.
```

## Practice

```exercise
id: shop-stack
title: Write the shop stack
prompt: |
  Write a stack file with two services on an overlay network **back**:

  - **web**: `nginx:alpine`, **2 replicas**, port **8083** published to 80, updated **one task at a time**, **start-first**
  - **cache**: `redis:alpine`, **1 replica**, placed only on **manager** nodes

  The checker deploys it as the stack **shop** and waits for it.
file: /root/lab/swarm/shop/compose.yaml
lang: yaml
starter: |
  services:
    web:
      image: nginx:alpine
lint:
  - name: Has a deploy section
    match: 'deploy:'
  - name: Does not try to build
    not: 'build:'
setup: |
  @include shared/cluster.sh
checks:
  - name: The stack deploys, with 2 web and 1 cache replica running
    run: cd /root/lab/swarm/shop && docker stack deploy --detach=false -c compose.yaml shop >/dev/null 2>&1; docker stack services shop --format '{{.Name}} {{.Replicas}}' | sort | tr '\n' ' '
    expect: shop_cache 1/1 shop_web 2/2
  - name: back is an overlay network
    run: docker network inspect -f '{{.Driver}}' shop_back
    expect: overlay
  - name: web updates one at a time, start-first
    run: docker service inspect -f '{{.Spec.UpdateConfig.Parallelism}} {{.Spec.UpdateConfig.Order}}' shop_web
    expect: 1 start-first
  - name: cache is placed on managers only
    run: docker service inspect -f '{{join .Spec.TaskTemplate.Placement.Constraints ","}}' shop_cache
    match: 'node\.role ?== ?manager'
  - name: node3 serves web on 8083
    run: wget -qO- -T 3 http://node3:8083 | grep -q 'Welcome to nginx' && echo served
    expect: served
solution: |
  @include shared/shop.yaml
```

```task
id: shop-scale
title: Scale by redeploying
goal: |
  Change **web** to **3 replicas** in `/root/lab/swarm/shop/compose.yaml`, then apply it by deploying the stack **shop** again.
hints: ["Edit the file with `nano`, then run the same `docker stack deploy` command."]
setup: |
  @include shared/cluster.sh
  mkdir -p /root/lab/swarm/shop
  [ -f /root/lab/swarm/shop/compose.yaml ] || cat > /root/lab/swarm/shop/compose.yaml <<'EOF'
  @include shared/shop.yaml
  EOF
  docker stack ls --format '{{.Name}}' | grep -qx shop || docker stack deploy -c /root/lab/swarm/shop/compose.yaml shop >/dev/null 2>&1
checks:
  - name: The file asks for 3 web replicas
    run: docker stack config -c /root/lab/swarm/shop/compose.yaml | awk '/^  web:/{w=1} /^  [a-z]+:/ && !/^  web:/{w=0} w && /replicas:/{print $2}'
    expect: "3"
  - name: shop_web runs 3 replicas
    run: docker service ls --filter name=shop_web --format '{{.Replicas}}'
    expect: 3/3
    within: 30
solution: |
  cd /root/lab/swarm/shop
  sed -i 's/replicas: 2/replicas: 3/' compose.yaml
  docker stack deploy --detach=false -c compose.yaml shop
  cd /root/lab
```
