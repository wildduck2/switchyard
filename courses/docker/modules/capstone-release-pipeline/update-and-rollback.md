---
id: update-and-rollback
title: Update and roll back
summary: "Ship release 2 through the whole pipeline while a watcher sends five requests a second, and read the update slot by slot: every request answered, by release 1 and then release 2. Then ship release 3, built to fail its health check, which passes the gate and still never serves a request: the swarm rolls it back on its own. Learn to tell a deploy that rolled back from one that worked, and what a rollback leaves behind."
minutes: 20
objectives:
  - Ship a release through build, signature, gate and deploy in five commands
  - Show that a start-first update drops no request, and that two releases serve side by side during it
  - Read how a failing health check turns into an automatic rollback, from the task, the container and the events
  - Tell a completed update from a rollback, which docker stack deploy does not do for you
sources:
  - title: "Apply rolling updates to a service"
    url: https://docs.docker.com/engine/swarm/swarm-tutorial/rolling-update/
  - title: "docker service rollback"
    url: https://docs.docker.com/reference/cli/docker/service/rollback/
  - title: "Compose Deploy Specification: update_config and rollback_config"
    url: https://docs.docker.com/reference/compose-file/deploy/#update_config
resources:
  - title: "docker system events: swarm service and node events"
    url: https://docs.docker.com/reference/cli/docker/system/events/
    kind: reference
    note: "The update, rollback and health_status events this lesson reads."
  - title: "Blue-green and canary releases"
    url: https://martinfowler.com/bliki/BlueGreenDeployment.html
    kind: article
    note: "The other ways to release, when two versions must never serve at once."
---

## The witness

A claim that an update drops no request needs a witness. `watch.sh` asks the service five times a second, from node1, and writes down every answer:

```sh title="watch.sh"
#!/bin/sh
# watch.sh start | stop | report
# asks http://127.0.0.1:8090/ five times a second while it runs, and logs one line per answer
# to watch.log: the time and the reply, or FAILED when there was none within a second
cd "$(dirname "$0")"
case $1 in
  start)
    ./watch.sh stop >/dev/null
    : > watch.log
    (while :; do
      echo "$(date +%T) $(curl -s --max-time 1 127.0.0.1:8090/ || echo FAILED)" >> watch.log
      sleep 0.2
    done) >/dev/null 2>&1 &
    echo $! > watch.pid
    echo "watching, pid $(cat watch.pid)" ;;
  stop)
    [ -s watch.pid ] && kill "$(cat watch.pid)" 2>/dev/null
    rm -f watch.pid
    ./watch.sh report ;;
  report)
    total=$(grep -c . watch.log 2>/dev/null)
    failed=$(grep -c FAILED watch.log 2>/dev/null)
    echo "${total:-0} requests, ${failed:-0} failed"
    grep -o 'release [^ ]*' watch.log 2>/dev/null | sort | uniq -c ;;
  *) echo "usage: watch.sh start | stop | report" >&2; exit 2 ;;
esac
```

- **`cd "$(dirname "$0")"`** moves to the directory the script is in, so `watch.log` and `watch.pid` are always in `~/lab/release`.
- **`start`** stops a watcher that may still run, empties `watch.log` with `: >`, and starts a loop **in the background** with `&`, its output thrown away so that it does not hold the terminal. `$!` is the process ID of that background loop, kept in `watch.pid`.
- Each turn of the loop runs `curl -s --max-time 1`: a request that gets no answer within a second fails, and `|| echo FAILED` writes `FAILED` instead of the answer. `date +%T` puts the time first, and `sleep 0.2` makes it about five requests a second.
- **`stop`** kills the loop by its process ID and prints the report.
- **`report`** counts non-empty lines with `grep -c .`, and failed ones with `grep -c FAILED`. `grep -c` prints `0` and exits `1` when nothing matches, so `${total:-0}` only covers a missing log. Then `grep -o 'release [^ ]*'` keeps `release 1`, `release 2` from each answer, and `sort | uniq -c` counts each release.

The button of this lesson's practice writes it for you.

## Release 2

A release is five commands, run in `~/lab/release`:

```console runnable
$ export COSIGN_PASSWORD=lab-pass
$ ./watch.sh start
watching, pid 120912
$ export VERSION=2
$ docker buildx bake --metadata-file meta.json
$ export DIGEST=$(jq -r '.status["containerimage.digest"]' meta.json)
$ cosign sign --yes --key cosign.key --signing-config offline.json -a release=$VERSION 127.0.0.1:5000/status@$DIGEST
Signing artifact...
$ ./gate.sh 127.0.0.1:5000/status@$DIGEST && docker stack deploy -d=false -c stack.yaml status
passed: 127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc
Updating service status_status (id: obt0hlzyfi9wg3u7k49ltj3vs)
…
verify: Service obt0hlzyfi9wg3u7k49ltj3vs converged
$ ./watch.sh stop
226 requests, 0 failed
     96 release 1
    130 release 2
```

- **`export VERSION=2`** changes the Bake variable, so the build is tagged `status:2`, built with `-X main.version=2`, and labelled `2`.
- **`--metadata-file meta.json`** overwrites the file with this build's digest, which the next commands use: the signature, the gate and the deploy all name the same digest, `sha256:84b718f5…`.
- **`-a release=$VERSION`** records which release this signature approves.
- **`Updating service status_status`**: the stack exists, so `docker stack deploy` updates its service with the new spec, the new digest being the only change. The progress lines, `…` here, are the same as in the last lesson.

The deploy took 42 seconds, and the watcher saw **226 requests, none failed**: 96 answered by release 1, then 130 by release 2.

### Slot by slot

```console runnable
$ docker service ps status_status
ID             NAME                  IMAGE                                                                                           NODE      DESIRED STATE   CURRENT STATE             ERROR     PORTS
byxwmh2ag268   status_status.1       127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node3     Running         Running 38 seconds ago
8ws8rsuedso9    \_ status_status.1   127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550   node1     Shutdown        Shutdown 34 seconds ago
1ug2fo64htwo   status_status.2       127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node1     Running         Running 27 seconds ago
atlfdvzw6b4u    \_ status_status.2   127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550   node3     Shutdown        Shutdown 24 seconds ago
unlusu1gs9uj   status_status.3       127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node2     Running         Running 17 seconds ago
b2skburt1j9m    \_ status_status.3   127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550   node2     Shutdown        Shutdown 14 seconds ago
```

Each **slot**, `.1`, `.2` and `.3`, has its new task on top and the task it replaced under it, marked `\_`. Read slot 1:

1. The new task `byxwmh2ag268`, release 2, started on node3 and became healthy: `Running 38 seconds ago`.
2. Only then was the old task on node1 stopped: `Shutdown 34 seconds ago`, 4 seconds later. That is `order: start-first`. For those seconds, the service had four healthy tasks.
3. The swarm waited `delay: 5s`, and started slot 2's new task, which ran 11 seconds after slot 1's: 5 seconds of delay, and about 5 seconds to pass its first health check.

A slot's new task need not run where the old one did: the scheduler places it like any new task, and here slot 1 moved from node1 to node3.

During those 20 seconds, both releases were answering. The first `release 2` in the log came 5 seconds after the update began:

```console runnable
$ head -3 watch.log
19:44:08 release 1 from 63f00b0c5d37
19:44:08 release 1 from 257d965067fa
19:44:08 release 1 from b5e0afa82345
$ grep -m1 'release 2' watch.log
19:44:17 release 2 from 50ee41dd60b6
```

A rolling update always has this window. Two releases that serve side by side must be compatible: the same API, a database schema both can use. When they cannot be, a release needs another method, such as a blue-green switch between two stacks.

### When is it done?

`-d=false` returned once the tasks ran. The swarm, though, watches the last task for `monitor: 15s` before it calls the update complete:

```console runnable
$ docker service inspect status_status --format '{{json .UpdateStatus}}'
{"State":"updating","StartedAt":"2026-09-28T19:44:12.372312135Z","Message":"update in progress"}
```

About 15 seconds later, `State` is `completed`, with a `CompletedAt`. A manager emits an event for each change of a service's update state:

```console runnable
$ docker events --since 2m --until 0s --filter type=service --format '{{.Action}} {{json .Actor.Attributes}}'
update {"image.new":"127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc","image.old":"127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550","name":"status_status"}
update {"name":"status_status","updatestate.new":"updating"}
update {"name":"status_status","updatestate.new":"completed","updatestate.old":"updating"}
```

- `--filter type=service` keeps the events of services, which only managers emit; containers, networks and nodes have their own types.
- `--since 2m --until 0s` prints what happened in the last two minutes and exits, instead of waiting for new events.
- `.Actor.Attributes` holds what changed. One update to the service produced **three** events, and they are worth reading as a sequence. The first is the spec change itself, and it is the only one that names the images: `image.old` is what was running, `image.new` what was asked for. It carries no `updatestate`, because at that instant the manager has accepted the new spec but not yet begun. The second says `updatestate.new: updating` with no `updatestate.old`, since there was no update state before. The third is the one that matters for a pipeline: `updating` → `completed`.
- Every event after the first names only the state, never the image, so a script that watches for the outcome has to have remembered the digest from the first event. That is why the next section reads `UpdateStatus` instead: it is one query that holds both the state and the times, and it does not depend on catching an event stream at the right moment.

The swarm also keeps the spec it replaced:

```console runnable
$ docker service inspect status_status --format '{{.PreviousSpec.TaskTemplate.ContainerSpec.Image}}'
127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
```

## Release 3: built to fail

The `broken` target builds the same image with `-X main.healthy=false`: it starts, answers `/`, and fails every health check. It stands for any release that does not work, a missing configuration or a database it cannot reach.

```console runnable
$ ./watch.sh start
watching, pid 122302
$ export VERSION=3
$ docker buildx bake --metadata-file meta.json broken
$ export DIGEST=$(jq -r '.broken["containerimage.digest"]' meta.json)
$ cosign sign --yes --key cosign.key --signing-config offline.json -a release=$VERSION 127.0.0.1:5000/status@$DIGEST
Signing artifact...
$ ./gate.sh 127.0.0.1:5000/status@$DIGEST && docker stack deploy -d=false -c stack.yaml status
passed: 127.0.0.1:5000/status@sha256:b0a0f9f4448b268fbb83e7f976c7de457e5d03f05db5fd00eda32c05fadf62fd
Updating service status_status (id: obt0hlzyfi9wg3u7k49ltj3vs)
overall progress: 0 out of 3 tasks
1/3:
2/3:
3/3:
rollback: update rolled back due to failure or early termination of task sjv0i6hlosrki3n835260q9wb
overall progress: rolling back update: 3 out of 3 tasks
verify: Service obt0hlzyfi9wg3u7k49ltj3vs converged
$ echo $?
0
$ ./watch.sh stop
159 requests, 0 failed
    159 release 2
```

- **`.broken["containerimage.digest"]`**: the metadata file has one key per target built, and this build was `broken`.
- **The gate passed it.** It is pinned, signed, has an SBOM and no vulnerabilities. A gate checks where an image comes from and what is in it; whether it works is the health check's job.
- **`overall progress: 0 out of 3 tasks`, and it never moved.** A slot counts as done when its new task is healthy, and no release 3 task ever was, so the counter sat at zero until the rollback took over. Compare the previous lesson's deploy, where it climbed 1, 2, 3.
- **`rollback: update rolled back due to failure or early termination of task sjv0i6hlosrk…`**: the swarm gave up on release 3 and went back to release 2, on its own, as `failure_action: rollback` asked. "Early termination" is the swarm's phrase for a task that stopped before it could be counted — here because the swarm itself stopped it for being unhealthy.
- **`overall progress: rolling back update: 3 out of 3 tasks`.** The rollback is reported through the same progress counter as an update, and it reached 3 out of 3: this is the line that says the rollback finished, not just that it started. Read with the one above, the pair is the whole story — the update got 0 of 3, the rollback got 3 of 3.
- **`echo $?` prints `0`.** `docker stack deploy` succeeded in sending the new spec, and the service converged, on release 2. Its exit code does not say that the release you shipped is not running.
- **159 requests, none failed, all release 2.** Release 3 never answered one: a task that is not healthy is never running, and a task that is not running gets no traffic from the routing mesh. And with `start-first`, no release 2 task had been stopped.

### What happened to the task

The failed task ran on node2. Its container is still there, stopped:

```console runnable
$ ssh node2 "docker ps -a --filter name=status_status.2.sjv0i6hlosrk --format '{{.Names}} {{.Status}}'"
status_status.2.sjv0i6hlosrki3n835260q9wb Exited (0) 32 seconds ago
$ ssh node2 "docker inspect \$(docker ps -aq --filter name=status_status.2.sjv0i6hlosrk) --format '{{json .State.Health}}'" | jq .
{
  "Status": "unhealthy",
  "FailingStreak": 2,
  "Log": [
    {
      "Start": "2026-09-28T19:45:04.321727381Z",
      "End": "2026-09-28T19:45:04.348140715Z",
      "ExitCode": 1,
      "Output": ""
    },
    {
      "Start": "2026-09-28T19:45:09.351439467Z",
      "End": "2026-09-28T19:45:09.391332509Z",
      "ExitCode": 1,
      "Output": ""
    }
  ]
}
$ ssh node2 "docker logs \$(docker ps -aq --filter name=status_status.2.sjv0i6hlosrk)"
release 3 listening on :8080
stopped
$ ssh node2 "docker events --since 10m --until 0s --filter event=health_status --format '{{.Time}} {{.Action}} {{.Actor.Attributes.name}}'"
1790624459 health_status: healthy status_status.3.b2skburt1j9minkaakd57kcb4
1790624678 health_status: healthy status_status.3.unlusu1gs9ujiw35cow5n841r
1790624709 health_status: unhealthy status_status.2.sjv0i6hlosrki3n835260q9wb
```

- Each ssh command is in double quotes, so that node2's shell gets the `--format` template as one argument; ssh joins its arguments with spaces, and quotes that are not themselves quoted are lost on the way. `\$` keeps node1's shell from running `$(docker ps …)`: it runs on node2.
- The container started at 19:44:59. Its checks at 5 and 10 seconds exited `1`, since `/health` answered 503, and printed nothing. With `--retries=2`, the second failure made it `unhealthy`, at 19:45:09; the check at 5 seconds counted, since it fell at the very end of the start period.
- The swarm then stopped it with SIGTERM: the handler printed `stopped` and the process exited `0`, at 19:45:11.
- `health_status` events come from the Engine that runs the container, so they are read on node2; `.Time` is in seconds since 1970. The two `healthy` events are the release 2 tasks that started on node2 during the updates.

`docker service ps` shows the rest of slot 2:

```console runnable
$ docker service ps status_status --filter name=status_status.2
ID             NAME                  IMAGE                                                                                           NODE      DESIRED STATE   CURRENT STATE                 ERROR     PORTS
p1dgrnlv1v4w   status_status.2       127.0.0.1:5000/status@sha256:b0a0f9f4448b268fbb83e7f976c7de457e5d03f05db5fd00eda32c05fadf62fd   node2     Shutdown        Shutdown 15 seconds ago
sjv0i6hlosrk    \_ status_status.2   127.0.0.1:5000/status@sha256:b0a0f9f4448b268fbb83e7f976c7de457e5d03f05db5fd00eda32c05fadf62fd   node2     Shutdown        Complete 17 seconds ago
1ug2fo64htwo    \_ status_status.2   127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc   node1     Running         Running about a minute ago
atlfdvzw6b4u    \_ status_status.2   127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550   node3     Shutdown        Shutdown 57 seconds ago
```

- `sjv0i6hlosrk` is the failed task: `Complete`, because its process exited `0` after the swarm stopped it.
- `p1dgrnlv1v4w` is a second release 3 task that the restart policy started in its place, 2 seconds later; the rollback shut it down.
- `1ug2fo64htwo`, release 2, never stopped: `Running about a minute ago`.

And the service's own record:

```console runnable
$ docker service inspect status_status --format '{{json .UpdateStatus}}'
{"State":"rollback_completed","StartedAt":"2026-09-28T19:44:59.03740842Z","CompletedAt":"2026-09-28T19:45:16.576617345Z","Message":"rollback completed"}
$ docker events --since 2m --until 0s --filter type=service --format '{{.Action}} {{json .Actor.Attributes}}'
update {"image.new":"127.0.0.1:5000/status@sha256:b0a0f9f4448b268fbb83e7f976c7de457e5d03f05db5fd00eda32c05fadf62fd","image.old":"127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc","name":"status_status"}
update {"name":"status_status","updatestate.new":"updating"}
update {"image.new":"127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc","image.old":"127.0.0.1:5000/status@sha256:b0a0f9f4448b268fbb83e7f976c7de457e5d03f05db5fd00eda32c05fadf62fd","name":"status_status","updatestate.new":"rollback_started","updatestate.old":"updating"}
update {"name":"status_status","updatestate.new":"rollback_completed","updatestate.old":"rollback_started"}
```

From the start of the update to the end of the rollback: 17 seconds.

### Tell success from rollback

Since `docker stack deploy` exits `0` either way, the pipeline's last step reads `UpdateStatus` until the swarm has decided:

```sh runnable
state=
for i in $(seq 1 60); do
  state=$(docker service inspect status_status --format '{{if .UpdateStatus}}{{.UpdateStatus.State}}{{end}}')
  case $state in
    updating|rollback_started) sleep 2 ;;
    *) break ;;
  esac
done
echo "status_status: ${state:-no update}"
[ "$state" = completed ]
```

- `{{if .UpdateStatus}}…{{end}}` prints nothing for a service that was never updated, instead of failing on an empty field.
- The loop waits while the update or its rollback is in progress, 2 minutes at most.
- The last line makes the script's exit code `0` only for `completed`. `rollback_completed`, `paused` and `rollback_paused` all fail the pipeline, which is what should page someone.

## After a rollback

The spec is release 2's again, and the swarm keeps no previous spec after a rollback:

```console runnable
$ docker service inspect status_status --format '{{.Spec.TaskTemplate.ContainerSpec.Image}} prev={{json .PreviousSpec}}'
127.0.0.1:5000/status@sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc prev=null
$ docker service rollback status_status
Error response from daemon: rpc error: code = FailedPrecondition desc = service obt0hlzyfi9wg3u7k49ltj3vs does not have a previous spec
```

`docker service rollback` goes back to `PreviousSpec`. After release 2's update, that was release 1; after the automatic rollback, there is none, so a manual rollback has nowhere to go.

Two things are now out of step. The swarm runs release 2, and the environment of the pipeline still says `DIGEST=` release 3: the next `docker stack deploy` with that digest would try release 3 again. The stack file and its digest are the record of what should run, so put them back in step by deploying what runs, or by shipping release 4 with the fix:

```console runnable
$ export DIGEST=sha256:84b718f5442fdbca8befe86ac7402ec79ef75822a36d007a4c04e0de40e428cc
$ docker stack deploy -c stack.yaml status
Since --detach=false was not specified, tasks will be created in the background.
In a future release, --detach=false will become the default.
Updating service status_status (id: obt0hlzyfi9wg3u7k49ltj3vs)
$ docker service inspect status_status --format '{{json .UpdateStatus}}'
null
```

- Without `-d=false`, `docker stack deploy` warns that it did not wait, and that waiting will become the default.
- The spec it sent is the one running, so no task changes: `UpdateStatus` is `null`, as for a service never updated.

```quiz
id: gate-broken
question: "Release 3 fails every health check. Why did the gate pass it?"
options:
  - "The gate does not scan images built with Bake"
  - text: "The gate checks the digest, the signature, the SBOM and known vulnerabilities; whether the service works is what the health check tells the swarm"
    correct: true
  - "Trivy skipped it because it was signed"
  - "The gate only checks release 1"
explain: "Each safeguard answers one question. The gate asks whether an image may run; the health check asks whether it does."
```

```quiz
id: no-traffic-broken
question: "Why did no request reach release 3 during its failed update?"
options:
  - "The watcher only asked node1's task"
  - text: "Its task never became healthy, so it never ran and never joined the routing mesh; with start-first, no release 2 task had stopped"
    correct: true
  - "Release 3 refused connections"
  - "The gate removed it from the registry"
explain: "With `stop-first`, one release 2 task would have stopped first, and the service would have run on two tasks until the rollback."
```

```quiz
id: deploy-exit-code
question: "`docker stack deploy -d=false` printed `rollback: update rolled back…`. What was its exit code, and why does that matter?"
options:
  - "1, so the pipeline stops"
  - text: "0: the deploy sent the spec and the service converged, on the old release. The pipeline must read UpdateStatus to know"
    correct: true
  - "2, reserved for rollbacks"
  - "It never exits"
explain: "`rollback_completed` is a state of the service, not an error of the command."
```

```quiz
id: previous-spec
question: "After the automatic rollback, what does `docker service rollback status_status` do?"
options:
  - "Rolls back to release 1"
  - "Rolls forward to release 3"
  - text: "Fails: the service has no previous spec after a rollback"
    correct: true
  - "Restarts the three tasks"
explain: "A rollback replaces the spec with the previous one and clears PreviousSpec."
```

```command
id: update-state
question: "Print only the state of the last update of `status_status`, such as `completed` or `rollback_completed`."
accept:
  - docker service inspect status_status --format '{{.UpdateStatus.State}}'
  - docker service inspect --format '{{.UpdateStatus.State}}' status_status
  - docker service inspect status_status -f '{{.UpdateStatus.State}}'
pattern: '^docker service inspect ((--format|-f) ''\{\{ ?\.UpdateStatus\.State ?\}\}'' status_status|status_status (--format|-f) ''\{\{ ?\.UpdateStatus\.State ?\}\}'')$'
explain: "It errors on a service that was never updated; `{{if .UpdateStatus}}…{{end}}` covers that."
```

```mistakes
- **Trusting the exit code of `docker stack deploy`.** It is `0` after a rollback; read `UpdateStatus`.
- **Reading `UpdateStatus` as soon as `-d=false` returns.** The swarm is still watching the last task, and the state is still `updating`.
- **Two releases that cannot serve side by side, shipped with a rolling update.** For the length of the update, clients get both.
- **Deploying the failed digest again after a rollback.** The pipeline's `DIGEST` still names it; set it back, or ship a fix.
- **`failure_action: pause`, the default, on a service that must keep serving.** A failed update stops halfway, with tasks of both releases, until someone acts.
```

## Practice

```task
id: ship-and-roll-back
title: Ship release 2, and a release 3 that rolls back
goal: |
  The button below brings back the swarm, the registry, the keys, the Dockerfile, the Bake file, the gate, `watch.sh`, and the stack `status` running release 1. In `~/lab/release`:

  - start `watch.sh`, and keep it running until the end
  - ship **release 2**: build it with Bake, sign its digest with **release=2**, and deploy that digest if the gate passes it
  - ship **release 3** from the **broken** target the same way, signed with **release=3**, and let the swarm roll it back
  - stop `watch.sh`
  
  Leave the service as the rollback left it.
hints:
  - "`VERSION=2 docker buildx bake --metadata-file meta.json`, then `jq -r '.status[\"containerimage.digest\"]' meta.json`."
  - "For release 3: `VERSION=3 docker buildx bake --metadata-file meta.json broken`, and the digest is under `.broken`."
  - "`docker service inspect status_status --format '{{.UpdateStatus.State}}'` says rollback_completed once the swarm is done."
setup: |
  @include shared/swarm.sh
  @include shared/app.sh
  @include shared/registry.sh
  @include shared/build.sh
  @include shared/release.sh
  @include shared/gate.sh
  @include shared/watch.sh
  cd /home/learner/lab/release && ./watch.sh stop >/dev/null 2>&1; rm -f watch.log
  docker stack rm status >/dev/null 2>&1
  for i in $(seq 1 30); do docker network ls -q --filter name=status_default | grep -q . || break; sleep 1; done
  @include shared/stack.sh
checks:
  - name: The service runs status:2 by its digest, 3 tasks
    run: |
      d2=$(crane digest 127.0.0.1:5000/status:2 2>/dev/null)
      if [ -z "$d2" ]; then
        # This was one && chain, so a missing :2 printed NOTHING at all. The tag list is the
        # discriminator: no :2 means bake never pushed it, while a :2 that exists means the gate
        # or the deploy refused it - and the solution's own output is never reported, so the
        # check has to say which.
        echo "127.0.0.1:5000/status has no :2 tag. The tags it does have:"
        crane ls 127.0.0.1:5000/status 2>&1 | head -8 | sed 's/^/  /'
        echo "--- what the service runs, and its update state:"
        docker service inspect status_status --format 'image={{.Spec.TaskTemplate.ContainerSpec.Image}} update={{if .UpdateStatus}}{{.UpdateStatus.State}}{{else}}none{{end}}' 2>&1
        echo "--- meta.json, which bake writes only when it succeeds:"
        if [ -f /home/learner/lab/release/meta.json ]; then
          jq -r 'to_entries[] | "  " + .key + " -> " + (.value["containerimage.digest"] // "no digest")' /home/learner/lab/release/meta.json 2>&1 | head -5
        else
          echo "  meta.json does not exist, so bake never finished"
        fi
        exit 0
      fi
      img=$(docker service inspect status_status --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' 2>&1)
      if [ "$img" != "127.0.0.1:5000/status@$d2" ]; then
        echo "the tag :2 exists but the service does not run it, so the gate or the deploy refused it"
        echo "  service runs: $img"
        echo "  :2 is:        127.0.0.1:5000/status@$d2"
        docker service inspect status_status --format '  update={{if .UpdateStatus}}{{.UpdateStatus.State}} {{.UpdateStatus.Message}}{{else}}none{{end}}' 2>&1
        # Run 5 reached this branch with update=rollback_completed and a digest belonging to
        # NEITHER :2 nor :3, while the watcher counted "301 release 1" and no other release. So
        # release 2's own deploy rolled back and release 2 never served a request. Naming the
        # digest takes a tag list, and the reason the rollback fired is in the task history: the
        # stack monitors each new task for 15s with failure_action: rollback, which is tight for a
        # container to pass its healthcheck under the load of a full run.
        echo "--- which release each tag is, so the digest above can be named:"
        for v in 1 2 3; do printf '  :%s -> %s\n' "$v" "$(crane digest 127.0.0.1:5000/status:$v 2>&1)"; done
        echo "--- the tasks, newest first, with whatever error triggered the rollback:"
        docker service ps status_status --no-trunc --format '  {{.Name}} desired={{.DesiredState}} {{.CurrentState}} {{.Error}}' 2>&1 | head -8
        exit 0
      fi
      docker service ps status_status --filter desired-state=running --format '{{.Image}} {{.CurrentState}}' | grep "$d2" | grep -c Running
    expect: "3"
    within: 60
  - name: Release 2 is signed with release=2
    run: cd /home/learner/lab/release && cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=2 127.0.0.1:5000/status@$(crane digest 127.0.0.1:5000/status:2) >/dev/null 2>&1 && echo verified
    expect: verified
  - name: Release 3 is the broken build, signed with release=3
    run: d3=$(crane digest 127.0.0.1:5000/status:3) && cd /home/learner/lab/release && cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=3 127.0.0.1:5000/status@$d3 >/dev/null 2>&1 && docker buildx imagetools inspect 127.0.0.1:5000/status@$d3 --format '{{json .Provenance}}' | jq -r '[.[] | .SLSA.buildDefinition.externalParameters.request.args["build-arg:HEALTHY"]] | unique | join(" ")'
    expect: "false"
  - name: The swarm tried release 3 and rolled it back
    run: d3=$(crane digest 127.0.0.1:5000/status:3) && docker service ps status_status --format '{{.Image}} {{.DesiredState}}' | grep "$d3" | cut -d' ' -f2 | sort -u
    expect: Shutdown
  - name: watch.sh ran and has stopped
    run: '[ -s /home/learner/lab/release/watch.log ] || { echo "never ran"; exit 0; }; [ -e /home/learner/lab/release/watch.pid ] && echo "still running" || echo stopped'
    expect: stopped
  - name: The watcher saw releases 1 and 2 answer, never 3, and no request failed
    run: cd /home/learner/lab/release && ./watch.sh report
    match: '^[1-9][0-9]{2,} requests, 0 failed\n +[0-9]+ release 1\n +[0-9]+ release 2$'
solution: |
  cd /home/learner/lab/release
  export COSIGN_PASSWORD=lab-pass
  ./watch.sh start
  export VERSION=2
  docker buildx bake --metadata-file meta.json
  export DIGEST=$(jq -r '.status["containerimage.digest"]' meta.json)
  cosign sign --yes --key cosign.key --signing-config offline.json -a release=$VERSION 127.0.0.1:5000/status@$DIGEST
  ./gate.sh 127.0.0.1:5000/status@$DIGEST && docker stack deploy -d=false -c stack.yaml status
  export VERSION=3
  docker buildx bake --metadata-file meta.json broken
  export DIGEST=$(jq -r '.broken["containerimage.digest"]' meta.json)
  cosign sign --yes --key cosign.key --signing-config offline.json -a release=$VERSION 127.0.0.1:5000/status@$DIGEST
  ./gate.sh 127.0.0.1:5000/status@$DIGEST && docker stack deploy -d=false -c stack.yaml status
  for i in $(seq 1 60); do
    case $(docker service inspect status_status --format '{{.UpdateStatus.State}}') in
      updating|rollback_started) sleep 2 ;;
      *) break ;;
    esac
  done
  ./watch.sh stop
  cd /home/learner
```
