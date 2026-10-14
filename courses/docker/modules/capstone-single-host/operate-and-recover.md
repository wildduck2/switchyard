---
id: operate-and-recover
title: Operate and recover
summary: A stack is not done when it starts; it is done when someone else can keep it running. Learn to read the three typical failures of this stack from their symptoms, back up the Redis volume so it can really be restored, and roll back a bad release by digest in one line. The module ends where production begins.
minutes: 26
objectives:
  - Trace a symptom at the entrypoint to the failing service with `ps`, `logs` and `inspect`
  - Back up a volume consistently and prove the backup restores
  - Roll back a bad release by deploying the previous digest from `compose.yaml`
  - Explain why the Compose file, not the running containers, is the source of truth
sources:
  - title: docker compose logs
    url: https://docs.docker.com/reference/cli/docker/compose/logs/
  - title: "Volumes: back up, restore, or migrate data volumes"
    url: https://docs.docker.com/engine/storage/volumes/#back-up-restore-or-migrate-data-volumes
  - title: docker compose ps
    url: https://docs.docker.com/reference/cli/docker/compose/ps/
resources:
  - title: "Postmortem culture: learning from failure"
    url: https://sre.google/sre-book/postmortem-culture/
    kind: book
    note: "From Google's SRE book: what to write down after an incident, and why without blame."
  - title: "Canarying releases"
    url: https://sre.google/workbook/canarying-releases/
    kind: book
    note: "Catching a bad release on a small slice of traffic before it reaches everyone."
  - title: "docker/build-push-action"
    url: https://github.com/docker/build-push-action
    kind: tool
    note: "Automate Lesson 5 in CI: build, tag and push on every release."
  - title: "Kubernetes Deployments: rolling back"
    url: https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#rolling-back-a-deployment
    kind: docs
    note: "The same idea as this lesson's rollback, run by an orchestrator."
---

## Read symptoms from the outside in

Users only ever see the entrypoint. Every failure of this stack shows up at `localhost:8100` first, and each symptom points at a different service:

| Symptom at :8100 | First look | Cause in this stack |
| --- | --- | --- |
| `/hits` answers `503`, `/healthz` answers `200` | `docker compose ps` | `cache` is stopped or unreachable |
| `502` or `504` from nginx | `docker compose ps`, then `logs api` | `api` is crashing, restarting or stopped |
| connection refused | `docker compose logs web` | `web` cannot start, for example `host not found in upstream "api"` |
| `up --wait` fails with `is unhealthy` | `docker inspect -f '{{json .State.Health}}'` | a healthcheck keeps failing |

Here is what each looks like.

**The cache is down.** The API stays healthy, as designed in Lesson 1, and reports the problem precisely:

```console runnable
$ curl -s -w ' %{http_code}\n' localhost:8100/hits
{"error": "cache unavailable: [Errno -5] Name has no usable address"} 503
$ docker compose ps --format '{{.Service}} {{.Status}}'
api Up 3 minutes (healthy)
web Up 3 minutes
```

`cache` is missing from `ps` because it is stopped, and a stopped container's name no longer resolves. `docker compose ps -a` lists it as `Exited`.

**The API crashes.** nginx answers for it:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8100/hits
502
$ docker compose ps --format '{{.Service}} {{.Status}}'
api Restarting (1) Less than a second ago
cache Up 22 seconds (healthy)
web Up 24 seconds
$ docker compose logs --tail 6 api
api-1  | Traceback (most recent call last):
api-1  |   File "/app/app.py", line 8, in <module>
api-1  |     CACHE = (os.environ.get("REDIS_HOST", "cache"), int(os.environ["CACHE_PORT"]))
api-1  |                                                         ~~~~~~~~~~^^^^^^^^^^^^^^
api-1  |   File "<frozen os>", line 714, in __getitem__
api-1  | KeyError: 'CACHE_PORT'
```

Repeat that `curl` a few times and the code moves between `502` and `504`. Both mean "the proxy could not get an answer from `api`", and nginx's own error log says which happened:

```console runnable
$ docker compose logs web | grep -oE '\[error\].*while connecting to upstream' | sed 's/.*\[error\] //' | sort -u
22#22: *11 connect() failed (111: Connection refused) while connecting to upstream
22#22: *15 upstream timed out (110: Operation timed out) while connecting to upstream
```

`Connection refused` gives the `502`: the container is up, so its address answers, but nothing is listening on 8000 because the process died on import. `upstream timed out` gives the `504`: the container is between restarts and the address goes nowhere, so nginx waits out `proxy_connect_timeout` first. Two codes, one cause, and neither is worth debugging in nginx.

Run `docker compose ps` twice and the `api` row will often disagree with itself, which is the symptom rather than a glitch. `unless-stopped` keeps restarting a container that exits, and Docker waits longer before each attempt:

```console runnable
$ for i in 1 2 3 4; do docker compose ps --format '{{.Service}} {{.Status}}' | grep '^api'; sleep 2; done
api Restarting (1) 13 seconds ago
api Restarting (1) 15 seconds ago
api Up Less than a second (health: starting)
api Restarting (1) 1 second ago
$ docker inspect -f '{{.State.ExitCode}} {{.RestartCount}}' capstone-api-1
1 10
```

Most of the time the container is not running at all; it is waiting out a backoff that grows after each failure, which is why the "N seconds ago" climbs. The brief `Up Less than a second (health: starting)` is the next attempt, and it never reaches `healthy` because the process dies before the healthcheck's first probe. `RestartCount` is the number that actually tells the story: a service that has restarted ten times is crash-looping, however it happens to look in `ps` at the moment you ask.

There is one more thing worth knowing about this failure, because it decides whether a deployment script notices it. The `depends_on` condition from Lesson 3 means `web` refuses to start until `api` is healthy, so the deployment that rolled this release out *already failed*, with no `--wait` anywhere:

```console runnable
$ docker compose up -d
 Container capstone-api-1 Waiting
 Container capstone-api-1 Error dependency api failed to start
dependency failed to start: container capstone-api-1 is unhealthy
$ echo $?
1
```

`--wait` makes `up` wait for every service's healthcheck; a `service_healthy` condition makes it wait for that one dependency whether or not you asked. Either way the command exits non-zero, which is what lets `up -d --wait && ./smoke.sh` from Lesson 5 stop instead of marching on to declare success.

**web cannot find the API.** nginx resolves `api` once, at startup. If `api` does not exist at that moment, for example after `docker compose rm api` followed by a restart of `web`, nginx refuses to start, and `unless-stopped` keeps retrying:

```console runnable
$ docker compose ps -a --format '{{.Service}} {{.Status}}'
cache Up 13 seconds (healthy)
web Restarting (1) Less than a second ago
$ docker compose logs web | grep emerg
web-1  | nginx: [emerg] host not found in upstream "api" in /etc/nginx/conf.d/default.conf:5
```

`docker compose up -d --wait` starts `api` first, because of `depends_on`, and `web` recovers.

```quiz
id: symptom-503
question: "`/hits` answers 503 while `/healthz` answers 200. Where do you look first?"
options:
  - The nginx configuration
  - text: At the cache, starting with docker compose ps
    correct: true
  - At the API image's healthcheck
  - At the host's firewall
explain: The API is up and answering; only the call that needs Redis fails.
```

```command
id: logs-tail-cmd
question: Show only the last 20 log lines of the `api` service of the current Compose project.
accept:
  - docker compose logs --tail 20 api
  - docker compose logs --tail=20 api
  - docker compose logs -n 20 api
pattern: '^docker compose logs (--tail[ =]20|-n 20) api$'
```

## Back up the data

A backup is a copy you have **restored** at least once. For a volume, the approach from [[storage]] works: a throwaway container mounts the volume read-only and writes an archive to the host. Stop the writer first, so no file changes halfway through the copy:

```console runnable
$ cd /home/learner/lab/m12 && mkdir -p backup
$ docker compose stop cache
$ docker run --rm -v capstone_cache-data:/data:ro -v "$PWD/backup":/backup alpine:3.22 tar czf /backup/cache-data.tar.gz -C /data .
$ docker compose start cache
$ tar tzvf backup/cache-data.tar.gz
drwxr-xr-x 999/1000          0 2026-09-27 18:14 ./
drwx------ 999/1000          0 2026-09-27 18:12 ./appendonlydir/
-rw------- 999/1000         88 2026-09-27 18:12 ./appendonlydir/appendonly.aof.manifest
-rw------- 999/1000         89 2026-09-27 18:12 ./appendonlydir/appendonly.aof.1.base.rdb
-rw------- 999/1000         71 2026-09-27 18:12 ./appendonlydir/appendonly.aof.1.incr.aof
-rw------- 999/1000        102 2026-09-27 18:14 ./dump.rdb
```

`-C /data .` stores paths relative to the volume, and `tar` keeps the owner (`999`, the `redis` user), so the archive can be extracted straight into another volume. While `cache` is stopped, `/hits` answers `503`; Redis's persistence documentation describes ways to copy its files without stopping it, when those seconds matter.

Now prove it restores, into a scratch volume and a scratch Redis:

```console runnable
$ docker volume create restore-test
$ docker run --rm -v restore-test:/data -v "$PWD/backup":/backup:ro alpine:3.22 tar xzf /backup/cache-data.tar.gz -C /data
$ docker run -d --name restore-check --user redis -v restore-test:/data redis:alpine redis-server --appendonly yes
$ docker exec restore-check redis-cli get hits
43
$ docker rm -f restore-check && docker volume rm restore-test
```

```quiz
id: stop-writer
question: Why stop `cache` before archiving its volume?
options:
  - tar cannot read files that are open
  - text: A running Redis can change its files halfway through the copy, leaving an archive whose files do not match each other
    correct: true
  - The volume is locked while the container runs
  - Stopping flushes the data to the image
explain: Stopping the writer gives a consistent copy. Databases also offer online backup methods for when downtime is not an option.
```

## Roll back a bad release

Someone released `1.0.1`, deployed it by digest, and the API crashes: it now requires a `CACHE_PORT` variable the Compose file does not set. The fix will come in `1.0.2`; right now, users need the counter back. Because every deployment names a digest, the rollback is one line:

```sh runnable
cd /home/learner/lab/m12
good=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}')
sed -i "s#image: localhost:5000/capstone/api@sha256:[0-9a-f]*#image: localhost:5000/capstone/api@$good#" compose.yaml
docker compose up -d --wait
```

Here it is, run against the broken release. The deployment that put it there had already failed - `up -d --wait` exits 1 in two seconds, because `web` waits on `api` and `api` never becomes healthy:

```console runnable
$ docker compose up -d --wait
 Container capstone-api-1 Waiting
 Container capstone-api-1 Error dependency api failed to start
dependency failed to start: container capstone-api-1 is unhealthy
$ echo $?
1
$ docker inspect -f '{{.State.ExitCode}} {{.RestartCount}}' capstone-api-1
0 3
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8100/hits
502
```

Now the two lines of the rollback, and what Compose does with them:

```console runnable
$ docker compose config --images | grep api
localhost:5000/capstone/api@sha256:3b0e905c947184a804119bb55744dae7ddb0b19e4ddbecdf14024d81578721c0
$ sed -i "s#image: localhost:5000/capstone/api@sha256:[0-9a-f]*#image: localhost:5000/capstone/api@$good#" compose.yaml
$ docker compose config --images | grep api
localhost:5000/capstone/api@sha256:b0a00bce4c100fc4f2697b02778c3e5803c081373bcea1e2409f738b69504581
$ docker compose up -d --wait
 Container capstone-web-1 Running
 Container capstone-cache-1 Running
 Container capstone-api-1 Recreate
 Container capstone-api-1 Recreated
 Container capstone-api-1 Started
 Container capstone-api-1 Healthy
 Container capstone-web-1 Healthy
 Container capstone-cache-1 Healthy
$ echo $?
0
```

Three seconds, and read the first three lines again: **`Running`, `Running`, `Recreate`.** Compose compares each service against the file and touches only what differs, so `web` and `cache` are left exactly as they were - no restart, no dropped connections, no lost Redis data. The counter proves it:

```console runnable
$ curl -s localhost:8100/hits
{"hits": 42}
```

41 before the bad release went out, 42 after the rollback: the data was never in the service that failed. That is the payoff of the volume in Lesson 2 and the internal network in Lesson 3, arriving on the day it matters.

Run the same command again with nothing changed and Compose does nothing at all, in 1.6 seconds, with no `Recreate` line anywhere - which is what makes `docker compose up -d --wait` safe to put in a deployment script that may run twice.

### Why the file, and not the container

Change the **file**, not just the containers. The reason is worth measuring, because there are two ways to hot-fix by hand and they go wrong differently.

**Reusing the service's container name wedges the project.** Remove `capstone-api-1`, start the good digest under that same name, and users are served - by a container Compose did not create and does not recognise. Every deployment after that fails before it starts:

```console runnable
$ docker compose up -d
 Container capstone-api-1 Creating
Error response from daemon: Conflict. The container name "/capstone-api-1" is already in use by container "198184faf2f6…"
$ echo $?
1
```

That is not a transient failure. It happens again on the next deployment, and on the one after the file has been corrected - the project cannot be managed at all until someone removes the container by hand, and whoever does that is probably not the person who made it.

**Using a different name leaves the file lying.** Start the good digest as `api-hotfix` instead, and Compose simply does not see it:

```console runnable
$ docker compose ps --format '{{.Service}} {{.Status}}'
cache Up 2 minutes (healthy)
web Up 2 minutes
$ docker ps --format '{{.Names}}  {{.Status}}' | grep api
api-hotfix  Up 2 minutes (healthy)
```

A stack whose own tooling reports two of its three services. Then the next routine deployment - a colleague adding an unrelated environment variable, a CI job on a schedule - reads the file and does what it says:

```console runnable
$ docker compose up -d --wait
 Container capstone-api-1 Started
 Container capstone-api-1 Error dependency api failed to start
dependency failed to start: container capstone-api-1 is unhealthy
$ echo $?
1
```

The broken digest is back, because that is what the file said all along. And now two containers answer to the alias `api` on that network, so the proxy's answers depend on which one DNS hands it:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8100/hits
502
$ docker compose logs --tail 40 web | grep -c upstream
3
```

One more detail from that run, if you ever do need a container to stand in for a service: the hot fix has to join the same networks. Started on `capstone_back` alone it was healthy and unreachable, because `web` proxies to `api` from `capstone_front`, and `/hits` stayed at 502 throughout.

The Compose file is the description of what should run; keep it in version control, and every deployment is a commit and every rollback a `git revert`.

```quiz
id: file-is-truth
question: Why roll back by editing `compose.yaml` instead of running the old image with `docker run`?
options:
  - docker run cannot use digests
  - text: The next docker compose up would redeploy whatever the file says, bringing the broken release back
    correct: true
  - Containers started by hand cannot join Compose networks
  - Compose deletes containers it did not create
explain: Keep the file and the running state in agreement, and the file in version control.
```

```mistakes
- **Guessing instead of reading logs.** `ps` says which service, `logs` says why.
- **Backups that were never restored**, discovered to be empty on the day they are needed.
- **Archiving a live database's files** and trusting the result.
- **Hot-fixing containers by hand**, so the next deployment undoes the fix or brings the bug back. Under the service's own name it is worse: every later `up` fails with `Conflict. The container name … is already in use`, until someone finds and removes it.
- **Trusting `docker compose ps` to show the stack.** It shows the containers Compose owns. A hand-started replacement is invisible there and visible in `docker ps`.
- **Assuming a redeployment restarts everything.** `up -d` recreates only the services that differ from the file, which is why a rollback of one service keeps the others' data and connections.
- **Rolling back to a tag** that someone may already have moved.
```

## What you built

A three-service application that starts in order and proves itself healthy, keeps its data across redeployments, exposes one port, isolates its database, keeps its token out of images and environments, runs with the fewest privileges each process needs, ships as an immutable digest, and can be backed up and rolled back by whoever is on call. That is the whole path of this course, from `docker run hello-world` to operating a stack.

Where to go from here: automate the release in CI, run the same Compose file on more than one machine with an orchestrator such as Kubernetes or Swarm, and add metrics and alerting so that the symptoms above page someone before users notice. The resources below are good next steps.

## Practice

```task
id: backup
title: Back up the counter
goal: |
  The button below restores the released stack from Lesson 5, starts it, and sets the counter to **41**. Back up the volume `capstone_cache-data` to `~/lab/m12/backup/cache-data.tar.gz`, with `cache` stopped during the copy, and paths relative to the volume so that extracting the archive into an empty volume restores the data. Start `cache` again afterwards.
setup: |
  @include shared/files.sh
  @include shared/image.sh
  @include shared/hardened.sh
  @include shared/release.sh
  @include shared/up.sh
  rm -rf /home/learner/lab/m12/backup
  docker exec capstone-cache-1 redis-cli set hits 41 >/dev/null
checks:
  - name: The archive holds Redis's append-only files
    run: tar tzf /home/learner/lab/m12/backup/cache-data.tar.gz | grep -c 'appendonlydir/appendonly\.aof\.manifest$'
    expect: "1"
  - name: The archive restores into an empty volume, with the count
    run: docker rm -f bk-check >/dev/null 2>&1; docker volume rm -f bk-check >/dev/null 2>&1; docker volume create bk-check >/dev/null; docker run --rm -v bk-check:/data -v /home/learner/lab/m12/backup:/backup:ro alpine:3.22 tar xzf /backup/cache-data.tar.gz -C /data; docker run -d --name bk-check --user redis -v bk-check:/data redis:alpine redis-server --appendonly yes >/dev/null; sleep 2; docker exec bk-check redis-cli get hits; docker rm -f bk-check >/dev/null; docker volume rm bk-check >/dev/null
    match: '^(4[1-9]|[5-9][0-9]|[1-9][0-9]{2,})$'
  - name: The cache is running and healthy again
    run: docker inspect -f '{{.State.Health.Status}}' capstone-cache-1; curl -s localhost:8100/hits | jq -r 'has("hits")'
    expect: |-
      healthy
      true
solution: |
  cd /home/learner/lab/m12 && mkdir -p backup
  docker compose stop cache
  docker run --rm -v capstone_cache-data:/data:ro -v "$PWD/backup":/backup alpine:3.22 tar czf /backup/cache-data.tar.gz -C /data .
  docker compose start cache
  sleep 3
  cd /home/learner
```

```task
id: rollback
title: Roll back 1.0.1
goal: |
  The button below restores the released stack, then builds, pushes and deploys a broken `1.0.1` by digest. Find out what is wrong from the logs, then roll back to `1.0.0` **by digest**, in `compose.yaml`, and wait until the stack is healthy.
setup: |
  @include shared/files.sh
  @include shared/image.sh
  @include shared/hardened.sh
  @include shared/release.sh
  @include shared/up.sh
  @include shared/bad-release.sh
checks:
  - name: api runs the 1.0.0 digest
    run: d=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}'); docker inspect -f '{{.Config.Image}}' capstone-api-1 | grep -cxF "localhost:5000/capstone/api@$d"
    expect: "1"
  - name: compose.yaml says so too, so the next up keeps it
    run: cd /home/learner/lab/m12 && d=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}') && docker compose config --images | grep -cxF "localhost:5000/capstone/api@$d"
    expect: "1"
  - name: The API is healthy and the counter answers through the proxy
    run: docker inspect -f '{{.State.Health.Status}}' capstone-api-1; curl -s -o /dev/null -w '%{http_code}\n' localhost:8100/hits
    expect: |-
      healthy
      200
solution: |
  cd /home/learner/lab/m12
  docker compose ps
  docker compose logs --tail 5 api
  good=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}')
  sed -i "s#image: localhost:5000/capstone/api@sha256:[0-9a-f]*#image: localhost:5000/capstone/api@$good#" compose.yaml
  docker compose up -d --wait
  cd /home/learner
```
