---
id: operate-and-recover
title: Operate and recover
summary: A stack is not done when it starts; it is done when someone else can keep it running. Learn to read the three typical failures of this stack from their symptoms, back up the Redis volume so it can really be restored, and roll back a bad release by digest in one line. The module ends where production begins.
minutes: 15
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

```console
$ curl -s -w ' %{http_code}\n' localhost:8100/hits
{"error": "cache unavailable: [Errno -5] Name has no usable address"} 503
$ docker compose ps --format '{{.Service}} {{.Status}}'
api Up 3 minutes (healthy)
web Up 3 minutes
```

`cache` is missing from `ps` because it is stopped, and a stopped container's name no longer resolves. `docker compose ps -a` lists it as `Exited`.

**The API crashes.** nginx answers for it:

```console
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

```console
$ docker compose logs web | grep -oE '\[error\].*while connecting to upstream' | sed 's/.*\[error\] //' | sort -u
22#22: *11 connect() failed (111: Connection refused) while connecting to upstream
22#22: *15 upstream timed out (110: Operation timed out) while connecting to upstream
```

`Connection refused` gives the `502`: the container is up, so its address answers, but nothing is listening on 8000 because the process died on import. `upstream timed out` gives the `504`: the container is between restarts and the address goes nowhere, so nginx waits out `proxy_connect_timeout` first. Two codes, one cause, and neither is worth debugging in nginx.

Run `docker compose ps` twice and the `api` row will often disagree with itself, which is the symptom rather than a glitch. `unless-stopped` keeps restarting a container that exits, and Docker waits longer before each attempt:

```console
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

```console
$ docker compose up -d
 Container capstone-api-1 Waiting
 Container capstone-api-1 Error dependency api failed to start
dependency failed to start: container capstone-api-1 is unhealthy
$ echo $?
1
```

`--wait` makes `up` wait for every service's healthcheck; a `service_healthy` condition makes it wait for that one dependency whether or not you asked. Either way the command exits non-zero, which is what lets `up -d --wait && ./smoke.sh` from Lesson 5 stop instead of marching on to declare success.

**web cannot find the API.** nginx resolves `api` once, at startup. If `api` does not exist at that moment, for example after `docker compose rm api` followed by a restart of `web`, nginx refuses to start, and `unless-stopped` keeps retrying:

```console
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

```console
$ cd /root/lab/m12 && mkdir -p backup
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

```console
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

```sh
cd /root/lab/m12
good=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}')
sed -i "s#image: localhost:5000/capstone/api@sha256:[0-9a-f]*#image: localhost:5000/capstone/api@$good#" compose.yaml
docker compose up -d --wait
```

Change the **file**, not just the containers. Starting the old image by hand would work until the next `docker compose up`, which would faithfully redeploy the broken digest. The Compose file is the description of what should run; keep it in version control, and every deployment is a commit and every rollback a `git revert`.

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
- **Hot-fixing containers by hand**, so the next deployment undoes the fix or brings the bug back.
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
  The button below restores the released stack from Lesson 5, starts it, and sets the counter to **41**. Back up the volume `capstone_cache-data` to `/root/lab/m12/backup/cache-data.tar.gz`, with `cache` stopped during the copy, and paths relative to the volume so that extracting the archive into an empty volume restores the data. Start `cache` again afterwards.
setup: |
  @include shared/files.sh
  @include shared/image.sh
  @include shared/hardened.sh
  @include shared/release.sh
  @include shared/up.sh
  rm -rf /root/lab/m12/backup
  docker exec capstone-cache-1 redis-cli set hits 41 >/dev/null
checks:
  - name: The archive holds Redis's append-only files
    run: tar tzf /root/lab/m12/backup/cache-data.tar.gz | grep -c 'appendonlydir/appendonly\.aof\.manifest$'
    expect: "1"
  - name: The archive restores into an empty volume, with the count
    run: docker rm -f bk-check >/dev/null 2>&1; docker volume rm -f bk-check >/dev/null 2>&1; docker volume create bk-check >/dev/null; docker run --rm -v bk-check:/data -v /root/lab/m12/backup:/backup:ro alpine:3.22 tar xzf /backup/cache-data.tar.gz -C /data; docker run -d --name bk-check --user redis -v bk-check:/data redis:alpine redis-server --appendonly yes >/dev/null; sleep 2; docker exec bk-check redis-cli get hits; docker rm -f bk-check >/dev/null; docker volume rm bk-check >/dev/null
    match: '^(4[1-9]|[5-9][0-9]|[1-9][0-9]{2,})$'
  - name: The cache is running and healthy again
    run: docker inspect -f '{{.State.Health.Status}}' capstone-cache-1; curl -s localhost:8100/hits | jq -r 'has("hits")'
    expect: |-
      healthy
      true
solution: |
  cd /root/lab/m12 && mkdir -p backup
  docker compose stop cache
  docker run --rm -v capstone_cache-data:/data:ro -v "$PWD/backup":/backup alpine:3.22 tar czf /backup/cache-data.tar.gz -C /data .
  docker compose start cache
  sleep 3
  cd /root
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
    run: cd /root/lab/m12 && d=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}') && docker compose config --images | grep -cxF "localhost:5000/capstone/api@$d"
    expect: "1"
  - name: The API is healthy and the counter answers through the proxy
    run: docker inspect -f '{{.State.Health.Status}}' capstone-api-1; curl -s -o /dev/null -w '%{http_code}\n' localhost:8100/hits
    expect: |-
      healthy
      200
solution: |
  cd /root/lab/m12
  docker compose ps
  docker compose logs --tail 5 api
  good=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}')
  sed -i "s#image: localhost:5000/capstone/api@sha256:[0-9a-f]*#image: localhost:5000/capstone/api@$good#" compose.yaml
  docker compose up -d --wait
  cd /root
```
