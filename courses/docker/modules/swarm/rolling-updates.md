---
id: rolling-updates
title: Registries, rolling updates and rollbacks
summary: A new release on a swarm means every node needs the new image, and the old tasks must give way without the service going down. Run a registry inside the swarm, roll a new version out a task at a time, and roll back, by hand and automatically when the new version fails.
minutes: 16
objectives:
  - Explain why a swarm needs a registry, and run one as a service
  - Roll out a new image with parallelism, delay and update order
  - Roll back by hand, and automatically on failure
  - Read a service's update status
sources:
  - title: "Apply rolling updates to a service"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/rolling-update/
  - title: "docker service update"
    url: https://docs.docker.com/reference/cli/docker/service/update/
  - title: "docker service rollback"
    url: https://docs.docker.com/reference/cli/docker/service/rollback/
  - title: "Deploy a registry server"
    url: https://distribution.github.io/distribution/about/deploying/
resources:
  - title: "Deploy services: image digests"
    url: https://docs.docker.com/engine/swarm/services/#specify-the-image-version-a-service-should-use
    kind: docs
    note: "How the swarm pins a tag to a digest, and what that means for updates."
  - title: "dockerd: insecure registries"
    url: https://docs.docker.com/reference/cli/dockerd/#insecure-registries
    kind: reference
    note: "Why 127.0.0.1 registries work over plain HTTP, and why nothing else should."
---

## Every node needs the image

`docker build` on node1 leaves the image on node1. A service using it gets tasks on node2 and node3 too, and those nodes cannot start them: the tasks are rejected with *No such image*. Every node must be able to pull the image from a **registry**: Docker Hub, your cloud's registry, or one of your own.

A registry can run in the swarm itself:

```sh
docker service create --name registry --publish 5000:5000 registry:3
```

Thanks to the routing mesh, `127.0.0.1:5000` reaches it from every node. Docker also treats registries on `127.0.0.0/8` as local and allows plain HTTP to them, so no certificates are needed. Build two versions of a small site and push both:

```sh
mkdir -p /root/lab/m13/site/v1 /root/lab/m13/site/v2 && cd /root/lab/m13/site
printf 'FROM nginx:alpine\nRUN echo v1 > /usr/share/nginx/html/index.html\n' > v1/Dockerfile
printf 'FROM nginx:alpine\nRUN echo v2 > /usr/share/nginx/html/index.html\n' > v2/Dockerfile
docker build -t 127.0.0.1:5000/site:1 v1 && docker push 127.0.0.1:5000/site:1
docker build -t 127.0.0.1:5000/site:2 v2 && docker push 127.0.0.1:5000/site:2
```

This registry keeps its data inside its task's container, which is fine for a lesson. A real one needs a volume on a fixed node, TLS and authentication (Module 3).

When you create a service, the CLI looks the tag up and records its **digest**, `127.0.0.1:5000/site:1@sha256:…`, so every node runs exactly the same image even if someone pushes a new `:1` later. An update may record the plain tag instead, and `docker service inspect` shows which. Give every release its own tag and never move it, as in Module 11, and a tag always means one image.

```quiz
id: no-such-image
question: You build `shop:dev` on node1 and create a 3-replica service from it. What happens on node2 and node3?
options:
  - text: Their tasks are rejected, because they cannot find or pull `shop:dev`
    correct: true
  - node1 copies the image to them
  - The swarm puts all three tasks on node1
  - They build the image themselves
explain: Push the image to a registry every node can reach, and use that name in the service.
```

## Rolling updates

```sh
docker service create --name site --replicas 3 --publish 8082:80 --update-parallelism 1 --update-delay 5s 127.0.0.1:5000/site:1
docker service update --image 127.0.0.1:5000/site:2 site
```

The update replaces tasks in batches, `--update-parallelism` at a time, waiting `--update-delay` between batches. While it runs, some tasks answer `v1` and some `v2`, and the service never goes down.

```diagram rolling-update
```

| Option | Default | |
| --- | --- | --- |
| `--update-parallelism` | 1 | tasks replaced at once; 0 means all |
| `--update-delay` | 0s | wait between batches |
| `--update-order` | `stop-first` | `start-first` starts the new task before stopping the old one |
| `--update-monitor` | 5s | how long a new task is watched for failure |
| `--update-failure-action` | `pause` | `pause`, `continue` or `rollback` |
| `--update-max-failure-ratio` | 0 | share of failed tasks tolerated before the failure action |

- `start-first` keeps full capacity during the update, but needs room for one extra task per batch.
- With a healthcheck, a new task counts as running only once it is healthy, so the update waits for a working app instead of a started process.
- Any change to the task, not only the image, rolls out the same way: environment, command, mounts, limits. `--force` replaces every task with no change at all.

The CLI waits and shows progress until the update ends; `--detach` returns at once. Either way, the service records where it stands:

```console
$ docker service inspect -f '{{.UpdateStatus.State}}' site
completed
```

The states are `updating`, `paused` and `completed`, then `rollback_started`, `rollback_paused` and `rollback_completed` for rollbacks.

```quiz
id: start-first
question: A service runs 2 replicas that each need most of a node's memory. Which update order is safer?
options:
  - text: "`stop-first`, because `start-first` needs room for an extra task"
    correct: true
  - "`start-first`, because it never lowers capacity"
  - Both need the same resources
  - Neither; updates need a free node
explain: "`start-first` briefly runs old and new side by side. Without spare resources, the new task stays pending."
```

## Rollbacks

A bad release goes back with one command:

```sh
docker service rollback site
```

It restores the service's **previous spec**, the whole of it, and only one step back. Rollbacks have their own settings: `--rollback-parallelism`, `--rollback-delay`, `--rollback-order` and the rest.

With `--update-failure-action rollback`, the swarm does it for you: when a new task fails within the monitor period, it stops the update and rolls back.

```sh
docker service update --update-failure-action rollback site
```

Set that on its own, or when you create the service. A rollback restores the whole previous spec, so a failure action changed in the same command as a broken image is rolled back with it. And after an automatic rollback, `docker service rollback` has no previous spec left to go to.

```command
id: rollback-cmd
question: Return the service `site` to the version it ran before its last update.
accept: [docker service rollback site, docker service update --rollback site]
pattern: '^docker service (rollback site|update --rollback site)$'
placeholder: docker service …
```

```mistakes
- **Deploying an image built on one node.** Other nodes reject their tasks. Push to a registry first.
- **Reusing a tag for a new release.** Nodes that already hold `app:latest` may keep their copy, so one name can mean different code on different nodes. Tag every release once.
- **Leaving the failure action at `pause`.** A broken release stops halfway, with old and new versions mixed, until someone notices.
- **Updates with no healthcheck.** A task that starts and then serves errors counts as a success.
```

## Practice

```task
id: registry
title: A registry for the swarm
goal: |
  Run a service **registry** from `registry:3`, publishing port **5000**. Build the two versions of the site from this lesson and push them as `127.0.0.1:5000/site:1` and `127.0.0.1:5000/site:2`.
hints: ["The commands are in the first section; run them in order."]
setup: |
  @include shared/cluster.sh
checks:
  - name: registry publishes port 5000
    run: docker service inspect -f '{{range .Endpoint.Ports}}{{.PublishedPort}}:{{.TargetPort}}{{end}}' registry
    expect: "5000:5000"
  - name: The registry holds site:1 and site:2
    run: wget -qO- -T 3 http://127.0.0.1:5000/v2/site/tags/list | jq -r '.tags | sort | join(" ")'
    expect: 1 2
  - name: node3 can pull site:2 through the mesh
    run: ssh -n node3 docker pull -q 127.0.0.1:5000/site:2
    expect: 127.0.0.1:5000/site:2
solution: |
  docker service create --name registry --publish 5000:5000 registry:3
  mkdir -p /root/lab/m13/site/v1 /root/lab/m13/site/v2 && cd /root/lab/m13/site
  printf 'FROM nginx:alpine\nRUN echo v1 > /usr/share/nginx/html/index.html\n' > v1/Dockerfile
  printf 'FROM nginx:alpine\nRUN echo v2 > /usr/share/nginx/html/index.html\n' > v2/Dockerfile
  docker build -t 127.0.0.1:5000/site:1 v1 && docker push 127.0.0.1:5000/site:1
  docker build -t 127.0.0.1:5000/site:2 v2 && docker push 127.0.0.1:5000/site:2
  cd /root/lab
```

```task
id: rolling
title: Roll out version 2
goal: |
  Create a service **site** with **3 replicas** of `127.0.0.1:5000/site:1`, publishing port **8082** to 80. Give it an update policy of **one task at a time**, **5 seconds** apart, **start-first**, rolling back on failure. Then update it to `127.0.0.1:5000/site:2`.
hints:
  - "The options are `--update-parallelism`, `--update-delay`, `--update-order` and `--update-failure-action`."
  - "`docker service update --image …` does the rollout."
setup: |
  @include shared/cluster.sh
  @include shared/site.sh
checks:
  - name: The update policy is 1 at a time, 5s apart, start-first, rollback on failure
    run: docker service inspect -f '{{.Spec.UpdateConfig.Parallelism}} {{.Spec.UpdateConfig.Delay}} {{.Spec.UpdateConfig.Order}} {{.Spec.UpdateConfig.FailureAction}}' site
    expect: 1 5s start-first rollback
  - name: site runs version 2
    run: docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site
    match: '127\.0\.0\.1:5000/site:2(@sha256:[0-9a-f]{64})?'
  - name: The update completed
    run: for i in $(seq 25); do s=$(docker service inspect -f '{{.UpdateStatus.State}}' site); [ "$s" = updating ] || break; sleep 1; done; echo $s
    expect: completed
  - name: Every node serves v2
    run: for n in node1 node2 node3; do wget -qO- -T 3 http://$n:8082; done | tr '\n' ' '
    expect: v2 v2 v2
solution: |
  docker service create --name site --replicas 3 --publish 8082:80 --update-parallelism 1 --update-delay 5s --update-order start-first --update-failure-action rollback 127.0.0.1:5000/site:1
  docker service update --image 127.0.0.1:5000/site:2 site
```

```task
id: auto-rollback
title: A release that rolls itself back
goal: |
  Build a broken version 3 from `nginx:alpine` whose command is `false`, so its containers exit at once, and push it as `127.0.0.1:5000/site:3`. Update **site** to it and watch the swarm roll back to version 2 on its own.
hints:
  - "`CMD [\"false\"]` in a Dockerfile makes the container exit with code 1."
  - "The failure action you set in the last task does the rolling back."
setup: |
  @include shared/cluster.sh
  @include shared/site.sh
  docker service inspect site >/dev/null 2>&1 || docker service create -q --name site --replicas 3 --publish 8082:80 --update-parallelism 1 --update-delay 5s --update-order start-first --update-failure-action rollback 127.0.0.1:5000/site:2 >/dev/null
checks:
  - name: site:3 is in the registry
    run: wget -qO- -T 3 http://127.0.0.1:5000/v2/site/tags/list | jq -r '.tags | index("3") != null'
    expect: "true"
  - name: The update to site:3 was rolled back
    run: for i in $(seq 25); do s=$(docker service inspect -f '{{.UpdateStatus.State}}' site); case $s in updating|rollback_started) sleep 1 ;; *) break ;; esac; done; echo $s
    expect: rollback_completed
  - name: site runs version 2 again
    run: docker service inspect -f '{{.Spec.TaskTemplate.ContainerSpec.Image}}' site
    match: '127\.0\.0\.1:5000/site:2(@sha256:[0-9a-f]{64})?'
  - name: It still serves v2
    run: wget -qO- -T 3 http://node2:8082
    expect: v2
solution: |
  mkdir -p /root/lab/m13/site/v3 && cd /root/lab/m13/site
  printf 'FROM nginx:alpine\nCMD ["false"]\n' > v3/Dockerfile
  docker build -t 127.0.0.1:5000/site:3 v3 && docker push 127.0.0.1:5000/site:3
  docker service update --image 127.0.0.1:5000/site:3 site
  cd /root/lab
```
