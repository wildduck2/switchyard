---
id: deploy-the-stack
title: Deploy the stack
summary: "Write the stack file that runs status by the digest the gate passed, three replicas on the routing mesh, with the update, rollback and restart settings that the next two lessons put to work. Deploy it only when the gate passes, wait for it to converge, and read what the swarm made of it: tasks on every node, each healthy, the settings as the swarm stores them, and the routing mesh spreading requests."
minutes: 16
objectives:
  - Make a stack file refuse to deploy without a digest, with a required variable
  - Choose update, rollback and restart settings for updates that drop no request
  - Deploy only what the gate passed, and wait for the stack to converge
  - Read a deployed service's tasks, settings and health on every node
sources:
  - title: "Deploy a stack to a swarm"
    url: https://docs.docker.com/engine/swarm/stack-deploy/
  - title: "Compose Deploy Specification"
    url: https://docs.docker.com/reference/compose-file/deploy/
  - title: "Interpolation in Compose files"
    url: https://docs.docker.com/reference/compose-file/interpolation/
resources:
  - title: "docker stack deploy"
    url: https://docs.docker.com/reference/cli/docker/stack/deploy/
    kind: reference
    note: "--detach, --resolve-image, --prune and --with-registry-auth."
  - title: "docker service update"
    url: https://docs.docker.com/reference/cli/docker/service/update/
    kind: reference
    note: "The same update and rollback settings as flags, with their defaults."
---

## The stack file

```yaml title="stack.yaml"
services:
  status:
    image: 127.0.0.1:5000/status@${DIGEST:?set DIGEST to the digest the gate passed}
    ports:
      - "8090:8080"
    stop_grace_period: 10s
    deploy:
      replicas: 3
      update_config:
        parallelism: 1
        delay: 5s
        order: start-first
        failure_action: rollback
        monitor: 15s
      rollback_config:
        parallelism: 1
        order: start-first
      restart_policy:
        condition: any
        delay: 2s
```

### The image, by digest only

**`image: 127.0.0.1:5000/status@${DIGEST:?…}`** takes the digest from the environment variable `DIGEST`. In Compose interpolation, `${VAR:?message}` stops with `message` when the variable is unset or empty, so the file cannot be deployed without a digest:

```console runnable
$ docker stack deploy -c stack.yaml status
invalid interpolation format for services.status.image: "required variable DIGEST is missing a value: set DIGEST to the digest the gate passed"; you may need to escape any $ with another $
$ echo $?
1
```

The last part of the error, about escaping `$`, is a generic hint: here the file is right, and the variable is what is missing.

Why go to this trouble, when a swarm pins images on its own? `docker stack deploy` and `docker service create` ask the registry what a tag points to, and store the digest with it:

```console runnable
$ docker service create -q -d --name tagtest 127.0.0.1:5000/status:1
$ docker service inspect tagtest --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}'
127.0.0.1:5000/status:1@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
$ docker service rm tagtest
```

Every node then runs the same digest, even if the tag moves later. But the digest is the one the tag pointed to **at the moment of the deploy**, which is not necessarily the one the gate checked a minute before. `--resolve-image`, `always` by default, controls that lookup; `never` skips it, and each node would resolve the tag on its own. Deploying the gate's digest leaves no room between the check and the run.

### Ports and stopping

**`ports: - "8090:8080"`** publishes the container's port 8080 on port 8090 of every node, through the routing mesh ([[swarm-fundamentals]]).

**`stop_grace_period: 10s`** is how long a stopping task has between SIGTERM and SIGKILL. The service's handler gives requests in flight 5 seconds, so 10 is enough, with room to spare. The default is 10 seconds as well; writing it down records the decision next to the handler it depends on.

### Updates

**`deploy.replicas: 3`** runs three tasks.

**`update_config`** says how a change of the service, such as a new digest, is rolled out:

| Setting | Value | Means |
| --- | --- | --- |
| `parallelism` | `1` | one task at a time |
| `delay` | `5s` | wait 5 seconds after a task is updated before the next |
| `order` | `start-first` | start the new task, wait until it runs, then stop the old one. The default, `stop-first`, stops the old one first, and for that moment the service has one task fewer |
| `failure_action` | `rollback` | if the update fails, roll the service back to its previous spec. The default is `pause` |
| `monitor` | `15s` | after each task is updated, watch it for 15 seconds; a task that fails in that time counts as a failed update. The default is 5 seconds |

`max_failure_ratio` is left at its default, `0`: a single failed task fails the update.

A task **runs** only once it is healthy. The image has a `HEALTHCHECK`, and a swarm keeps a new task in the `starting` state until the check passes; with `start-first`, the old task is stopped only then. So during an update, the service always has at least three healthy tasks, and a new release that never becomes healthy never replaces anything.

**`rollback_config`** says how a rollback is rolled out: one task at a time, starting the old release before stopping the new. Its `failure_action` and `monitor` keep their defaults, `pause` and `5s`.

**`restart_policy`** restarts a task whose container stops, for **any** reason, 2 seconds later; `max_attempts` is unlimited by default. The swarm starts the new task on whichever node the scheduler picks.

There is no `healthcheck:` in the file: the service uses the image's `HEALTHCHECK`, which is where the check belongs, next to the binary it checks.

### What the swarm will receive

`docker stack config` prints the file as `docker stack deploy` will read it, with the variables replaced:

```console runnable
$ DIGEST=sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550 docker stack config -c stack.yaml
version: "3.13"
services:
  status:
    deploy:
      replicas: 3
      update_config:
        parallelism: 1
        delay: 5s
        failure_action: rollback
        monitor: 15s
        order: start-first
      rollback_config:
        parallelism: 1
        order: start-first
      restart_policy:
        condition: any
        delay: 2s
    image: 127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
    ports:
      - mode: ingress
        target: 8080
        published: 8090
        protocol: tcp
    stop_grace_period: 10s
```

- `version: "3.13"` is the Compose file format version that `docker stack` supports; the file itself needs none.
- The port is in its long form: `mode: ingress` is the routing mesh.

## Deploying

```console runnable
$ cd /home/learner/lab/release
$ export DIGEST=$(jq -r '.status["containerimage.digest"]' meta.json)
$ ./gate.sh 127.0.0.1:5000/status@$DIGEST && docker stack deploy -d=false -c stack.yaml status
passed: 127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
Creating network status_default
Creating service status_status
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
overall progress: 1 out of 3 tasks
…
overall progress: 3 out of 3 tasks
verify: Waiting 15 seconds to verify that tasks are stable...
…
verify: Service obt0hlzyfi9wg3u7k49ltj3vs converged
```

- **`export DIGEST=…`** reads the digest that Bake pushed, and exports it so that `docker stack deploy` sees it.
- **`&&`** runs the deploy only if the gate exits `0`. This one line is the whole policy: nothing reaches the swarm without passing.
- **`-d=false`**, the short form of `--detach=false`, waits until the services converge and shows progress. `docker stack deploy` returns at once by default.
- **`-c stack.yaml`** is the stack file, and **`status`** the stack's name.
- **`Creating network status_default`**: a stack gets its own overlay network, named after the stack, for its services to reach each other.
- **`overall progress`** counts the tasks that run. In a terminal, these lines are redrawn in place, with a bar for each task; without one, as when a script's output is saved, every redraw is a new line, and `…` stands for the repeats here. The tasks take several seconds to run, because each node pulls the image, and each task waits for its first health check, 5 seconds in.
- **`verify: Waiting 15 seconds to verify that tasks are stable`**: the command then waits for the `monitor` period of `update_config`, counting down, in case a task fails early.
- **`verify: Service … converged`**: all three tasks run, and stayed up through that period.

It took 25 seconds. Run again with the same file and digest, `docker stack deploy` changes nothing: the spec is the same.

## What runs

```console runnable
$ docker stack services status
ID             NAME            MODE         REPLICAS   IMAGE                                                                                           PORTS
obt0hlzyfi9w   status_status   replicated   3/3        127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550   *:8090->8080/tcp
$ docker service ps status_status
ID             NAME              IMAGE                                                                                           NODE      DESIRED STATE   CURRENT STATE            ERROR     PORTS
8ws8rsuedso9   status_status.1   127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550   node1     Running         Running 19 seconds ago
atlfdvzw6b4u   status_status.2   127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550   node3     Running         Running 15 seconds ago
b2skburt1j9m   status_status.3   127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550   node2     Running         Running 15 seconds ago
```

- The service is `status_status`: the stack's name, then the service's.
- **`3/3`**: three tasks run out of three wanted. `*:8090->8080/tcp` is the routing mesh on every node.
- The scheduler **spread** the tasks, one per node. The task on node1 ran first: node1's Engine already had the image, from the test run of Lesson 2, while node2 and node3 pulled it first.

The settings as the swarm stores them, with durations in nanoseconds:

```console runnable
$ docker service inspect status_status --format '{{json .Spec.UpdateConfig}}'
{"Parallelism":1,"Delay":5000000000,"FailureAction":"rollback","Monitor":15000000000,"MaxFailureRatio":0,"Order":"start-first"}
$ docker service inspect status_status --format '{{json .Spec.RollbackConfig}}'
{"Parallelism":1,"FailureAction":"pause","Monitor":5000000000,"MaxFailureRatio":0,"Order":"start-first"}
$ docker service inspect status_status --format '{{.Spec.TaskTemplate.ContainerSpec.StopGracePeriod}} {{json .Spec.TaskTemplate.RestartPolicy}} {{json .Spec.EndpointSpec.Ports}}'
10s {"Condition":"any","Delay":2000000000,"MaxAttempts":0} [{"Protocol":"tcp","TargetPort":8080,"PublishedPort":8090,"PublishMode":"ingress"}]
$ docker service inspect status_status --format '{{json .Spec.Labels}}'
{"com.docker.stack.image":"127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550","com.docker.stack.namespace":"status"}
```

- `RollbackConfig` shows the two defaults the file did not set: `FailureAction: pause` and `Monitor: 5s`.
- `MaxAttempts: 0` means no limit on restarts.
- The labels `com.docker.stack.namespace` and `com.docker.stack.image` are how `docker stack` finds its services, and what image the file asked for.

Each node runs one healthy task:

```console runnable
$ for n in node1 node2 node3; do ssh -n $n "docker ps --filter name=status_status --format '{{.Names}} {{.Status}}'" | sed "s/^/$n /"; done
node1 status_status.1.8ws8rsuedso97h7vhh2p018o5 Up 24 seconds (healthy)
node2 status_status.3.b2skburt1j9minkaakd57kcb4 Up 20 seconds (healthy)
node3 status_status.2.atlfdvzw6b4uui4o9mh8mv0hx Up 20 seconds (healthy)
```

- A task's container is named after the task: the service, the slot number, and the task ID.
- `sed "s/^/$n /"` puts the node's name at the start of each line.

And every node answers on port 8090:

```console runnable
$ for n in node1 node2 node3; do echo "$n: $(ssh -n $n curl -s 127.0.0.1:8090/)"; done
node1: release 1 from b5e0afa82345
node2: release 1 from b5e0afa82345
node3: release 1 from b5e0afa82345
$ for i in 1 2 3 4 5 6; do curl -s 127.0.0.1:8090/; done
release 1 from 63f00b0c5d37
release 1 from 257d965067fa
release 1 from b5e0afa82345
release 1 from 63f00b0c5d37
release 1 from 257d965067fa
release 1 from b5e0afa82345
```

- The routing mesh on each node balances with IPVS, round robin over the service's healthy tasks **wherever they run**. Here all three nodes happened to answer from the same task, `b5e0afa82345`, but that is where their independent rotations happened to be, not a rule: each node keeps its own and nothing synchronises them, so repeat the loop and the three answers will often disagree. What the run does prove is the part that matters — node2 and node3 served a request from a task that is not theirs, so a request is never routed preferentially to the local replica, and a node with no task of the service at all still answers.
- Six requests from node1 went to the three tasks in turn, and then round again in the same order. The stable order is what makes it a rotation rather than a random choice. The host name is the container's short ID, `b5e0afa82345` for `8ws8rsuedso9…`'s container, and so on.

```quiz
id: digest-required
question: "What does `${DIGEST:?set DIGEST to the digest the gate passed}` do when DIGEST is not set?"
options:
  - "Deploys the tag latest"
  - "Deploys with an empty digest, and the tasks fail to pull"
  - text: "Stops docker stack deploy with that message, and deploys nothing"
    correct: true
  - "Asks for the value"
explain: "`${VAR:?message}` is an error when VAR is unset or empty; `${VAR?message}` only when it is unset."
```

```quiz
id: start-first-capacity
question: "With `order: start-first` and `parallelism: 1`, how many healthy tasks does the service have during an update of 3 replicas?"
options:
  - "2, while each task is replaced"
  - text: "At least 3: each new task starts and becomes healthy before an old one stops"
    correct: true
  - "Exactly 6"
  - "It depends on the delay"
explain: "With `stop-first`, the default, the old task stops first, and the service has 2 for a moment."
```

```quiz
id: swarm-pins-tag
question: "A swarm pins a tag to a digest when a service is created. Why deploy the gate's digest anyway?"
options:
  - "Swarms cannot pull tags from a local registry"
  - text: "The swarm pins what the tag points to at deploy time, which may not be what the gate checked"
    correct: true
  - "Tags are not supported in stack files"
  - "The digest makes the pull faster"
explain: "Between the gate and the deploy, anyone who can push can move the tag."
```

```command
id: stack-deploy-wait
question: "Deploy `stack.yaml` as the stack `status`, and wait until its services converge."
accept:
  - docker stack deploy -d=false -c stack.yaml status
  - docker stack deploy --detach=false -c stack.yaml status
  - docker stack deploy -c stack.yaml -d=false status
  - docker stack deploy --compose-file stack.yaml --detach=false status
pattern: '^docker stack deploy ((-d=false|--detach=false) (-c|--compose-file) stack\.yaml|(-c|--compose-file) stack\.yaml (-d=false|--detach=false)) status$'
explain: "`docker stack deploy` is detached by default."
```

```mistakes
- **A stack file with a tag.** The swarm pins whatever the tag means at deploy time, gate or no gate.
- **`${DIGEST}` without `:?`.** An unset variable becomes an empty string, and the deploy stops with `invalid image reference for service status: invalid reference format`, which says nothing about the missing digest.
- **`order: stop-first` for a service that must not drop requests.** Each task is gone before its replacement is healthy.
- **A health check only in the stack file, or none.** Without one, a task runs as soon as its process starts, and an update replaces healthy tasks with ones that do not work.
- **`stop_grace_period` shorter than the service's own shutdown.** Requests in flight are killed with SIGKILL.
```

## Practice

```task
id: deploy-release
title: Deploy release 1
goal: |
  The button below brings back release 1, signed, the gate, and removes the stack `status` and `stack.yaml`. In `~/lab/release`, write `stack.yaml` and deploy it as the stack **status**:

  - the service **status** runs `127.0.0.1:5000/status` by a digest taken from the variable **DIGEST**, and refuses to deploy when it is unset or empty
  - **3** replicas, port **8090** published to **8080**, a stop grace period of **10s**
  - updates one task at a time, **5s** apart, **starting the new task first**, **rolling back** on failure, monitoring each task for **15s**
  - rollbacks one task at a time, starting first
  - tasks restart on **any** exit, after **2s**
  - deploy **release 1** by its digest, only if `gate.sh` passes it
hints:
  - "`${DIGEST:?message}` stops the deploy when DIGEST is unset or empty."
  - "`crane digest 127.0.0.1:5000/status:1` prints release 1's digest; `meta.json` has it too."
  - "`./gate.sh 127.0.0.1:5000/status@$DIGEST && docker stack deploy -d=false -c stack.yaml status`"
setup: |
  @include shared/swarm.sh
  @include shared/app.sh
  @include shared/registry.sh
  @include shared/build.sh
  @include shared/release.sh
  @include shared/gate.sh
  docker stack rm status >/dev/null 2>&1
  for i in $(seq 1 30); do docker network ls -q --filter name=status_default | grep -q . || break; sleep 1; done
  rm -f /home/learner/lab/release/stack.yaml
checks:
  - name: All three nodes are ready to be scheduled on
    # Placement is decided ONCE, when the service is created, and only across nodes the manager
    # already calls ready. shared/swarm.sh waits for that, but gives up silently after 30s - so
    # a slow node leaves the stack with every replica on whichever node was ready, and the
    # report said only `got: 0 0 3`. This names the precondition instead of leaving it a theory.
    run: |
      r=$(docker node ls --format '{{.Status}} {{.Availability}}' 2>&1 | grep -c 'Ready Active')
      echo "$r"
      [ "$r" = 3 ] || docker node ls --format '  {{.Hostname}} status={{.Status}} availability={{.Availability}} manager={{.ManagerStatus}}' 2>&1
    expect: "3"
    within: 60
  - name: status_status runs release 1 by its digest
    run: '[ "$(docker service inspect status_status --format "{{.Spec.TaskTemplate.ContainerSpec.Image}}")" = "127.0.0.1:5000/status@$(crane digest 127.0.0.1:5000/status:1)" ] && echo pinned'
    expect: pinned
  - name: 3 of 3 tasks run
    run: docker service ls --filter name=status_status --format '{{.Replicas}}'
    expect: 3/3
    within: 60
  - name: Port 8090 goes to 8080 on the routing mesh
    run: docker service inspect status_status --format '{{range .Endpoint.Ports}}{{.PublishedPort}}->{{.TargetPort}} {{.PublishMode}}{{end}}'
    expect: 8090->8080 ingress
  - name: Updates go one at a time, 5s apart, start first, roll back on failure, monitored 15s
    run: docker service inspect status_status --format '{{.Spec.UpdateConfig.Parallelism}} {{.Spec.UpdateConfig.Delay}} {{.Spec.UpdateConfig.Order}} {{.Spec.UpdateConfig.FailureAction}} {{.Spec.UpdateConfig.Monitor}}'
    expect: 1 5s start-first rollback 15s
  - name: Rollbacks go one at a time, start first
    run: docker service inspect status_status --format '{{.Spec.RollbackConfig.Parallelism}} {{.Spec.RollbackConfig.Order}}'
    expect: 1 start-first
  - name: Tasks stop within 10s and restart on any exit after 2s
    run: docker service inspect status_status --format '{{.Spec.TaskTemplate.ContainerSpec.StopGracePeriod}} {{.Spec.TaskTemplate.RestartPolicy.Condition}} {{.Spec.TaskTemplate.RestartPolicy.Delay}}'
    expect: 10s any 2s
  - name: Three healthy tasks, wherever the scheduler put them
    # This asked for `1 1 1`, which the task never requires: the goal asks for 3 replicas and says
    # nothing about placement, and the stack sets neither max_replicas_per_node nor a spread
    # preference. Swarm's default spread balances on each node's TOTAL task count, so tasks left on
    # node1 by earlier lessons - it is the manager - push all three replicas onto node2 and node3.
    # Run 1 and run 5 both reported `0 2 1` here, which was the scheduler obeying its own rules.
    # Assert what the goal does demand, three healthy tasks, and print the spread instead of
    # failing on it.
    run: |
      t=0; spread=""
      for n in node1 node2 node3; do
        c=$(ssh -n $n "docker ps --filter name=status_status --filter health=healthy -q" | wc -l)
        t=$((t + c)); spread="$spread$n=$c "
      done
      echo "$t healthy"
      [ "$t" = 3 ] || {
        echo "--- where they actually are: $spread"
        docker service ps status_status --no-trunc --format '{{.Node}} {{.CurrentState}} {{.Error}}' 2>&1 | head -5
      }
    expect: 3 healthy
    within: 60
  - name: node2 and node3 answer with release 1
    run: for n in node2 node3; do ssh -n $n curl -s --max-time 3 127.0.0.1:8090/ | cut -d' ' -f1-2; done
    expect: |-
      release 1
      release 1
  - name: stack.yaml refuses to deploy without DIGEST, and puts DIGEST after @
    run: |-
      cd /home/learner/lab/release && { docker stack config -c stack.yaml >/dev/null 2>&1 && echo "no DIGEST needed" || echo "DIGEST required"; DIGEST=sha256:0123 docker stack config -c stack.yaml 2>/dev/null | grep -o 'image: .*'; }
    expect: |-
      DIGEST required
      image: 127.0.0.1:5000/status@sha256:0123
solution: |
  cd /home/learner/lab/release
  cat > stack.yaml <<'EOF'
  services:
    status:
      image: 127.0.0.1:5000/status@${DIGEST:?set DIGEST to the digest the gate passed}
      ports:
        - "8090:8080"
      stop_grace_period: 10s
      deploy:
        replicas: 3
        update_config:
          parallelism: 1
          delay: 5s
          order: start-first
          failure_action: rollback
          monitor: 15s
        rollback_config:
          parallelism: 1
          order: start-first
        restart_policy:
          condition: any
          delay: 2s
  EOF
  export DIGEST=$(crane digest 127.0.0.1:5000/status:1)
  ./gate.sh 127.0.0.1:5000/status@$DIGEST && docker stack deploy -d=false -c stack.yaml status
  cd /home/learner
```
