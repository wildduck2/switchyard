---
id: harden-and-limit
title: Harden and limit
summary: Apply everything from [[security]] and [[production]] to all three services at once. A shared block of defaults makes every container read-only, capability-free, unable to gain privileges, limited, log-rotated and restarted on failure. Then work through the two exceptions that real images force on you, nginx's master process and Redis's entrypoint, and fix each one the narrowest possible way.
minutes: 25
objectives:
  - Share hardening defaults between services with an extension field and a YAML merge
  - Give each service only the capabilities and writable paths it really needs
  - Diagnose a hardening setting that breaks a service from its log line
  - Verify users, capabilities, limits and log settings of a running stack
sources:
  - title: "Compose file reference: services"
    url: https://docs.docker.com/reference/compose-file/services/
  - title: Docker Engine security
    url: https://docs.docker.com/engine/security/
  - title: Use Compose in production
    url: https://docs.docker.com/compose/how-tos/production/
resources:
  - title: "Compose file reference: extensions"
    url: https://docs.docker.com/reference/compose-file/extension/
    kind: reference
    note: "x- fields that Compose ignores, made for reuse."
  - title: "Compose file reference: fragments"
    url: https://docs.docker.com/reference/compose-file/fragments/
    kind: reference
    note: "YAML anchors, aliases and merges in Compose files, and their limits."
  - title: "OWASP Docker Security Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "The same rules as a checklist to review any stack against."
  - title: "docker compose top"
    url: https://docs.docker.com/reference/cli/docker/compose/top/
    kind: reference
    note: "Every process of every service, with its user, in one table."
  - title: "Source of the official redis image"
    url: https://github.com/redis/docker-library-redis
    kind: reference
    note: "Read its docker-entrypoint.sh to see when the image drops root, and what it needs to do so."
---

## One block of defaults

Most settings are the same for every service. Write them once as an **extension field** (a top-level key starting with `x-`, which Compose ignores) with a YAML anchor, and merge it into each service:

```yaml
x-hardening: &hardening
  read_only: true
  cap_drop: [ALL]
  security_opt:
    - no-new-privileges:true
  restart: unless-stopped
  logging:
    driver: local
    options:
      max-size: "10m"

services:
  api:
    <<: *hardening
    mem_limit: 128m
    ...
```

`<<: *hardening` copies the anchored keys into the service. `docker compose config` resolves the anchor and shows each service with the keys written out, which is the version to review:

```console runnable
$ docker compose config | head -20
name: capstone
services:
  api:
    build:
      context: /home/learner/lab/m12/api
      dockerfile: Dockerfile
    cap_drop:
      - ALL
    cpus: 0.5
    depends_on:
      cache:
        condition: service_healthy
        required: true
    environment:
      REDIS_HOST: cache
    image: capstone/api:1.0.0
    logging:
      driver: local
      options:
        max-size: 10m
```

`mem_limit: 128m` comes out as `mem_limit: "134217728"`, and `depends_on` grows a `required: true` — resolving is also normalizing. The `x-hardening` block is still in the output, further down:

```console runnable
$ docker compose config | grep -n x-hardening
120:x-hardening:
```

Compose does not act on `x-` keys, but it does not drop them either: they come back in the resolved file for whatever else reads it. So `config` is not a way to check that an anchor was used — the keys appearing inside each service is.

The merge is shallow, and this is the part that catches people. Give `web` its own `security_opt` as well as the merged one:

```yaml
  web:
    <<: *hardening
    cap_add: [CHOWN, SETGID, SETUID]
    security_opt:
      - apparmor:unconfined
```

```console runnable
$ docker compose config --format json | jq -c '.services.web.security_opt, .services.api.security_opt'
["apparmor:unconfined"]
["no-new-privileges:true"]
```

One list, not two. `web` lost `no-new-privileges:true` by writing a line that looks like it adds to the defaults, and nothing warned about it — the stack comes up, one service quietly less hardened than the rest. A merge key replaces whole values, so any key a service sets itself has to repeat whatever it still wants from the block.

| Setting | Why | Module |
| --- | --- | --- |
| `read_only: true` | nothing can be written outside declared volumes and tmpfs | 10 |
| `cap_drop: [ALL]` | no root powers unless given back by name | 10 |
| `no-new-privileges:true` | setuid binaries cannot raise privileges | 10 |
| `restart: unless-stopped` | back after crashes and reboots, not after a deliberate stop | 11 |
| `logging` `local`, `max-size` | compact, rotated logs that cannot fill the disk | 9, 11 |
| `mem_limit`, `pids_limit`, `cpus` | one runaway container cannot starve the host | 2, 11 |

## api: nothing to give back

The API already runs as user 10001, writes nothing, and needs no capability. The defaults just work:

```yaml
  api:
    <<: *hardening
    build: ./api
    image: capstone/api:1.0.0
    environment:
      REDIS_HOST: cache
    secrets:
      - api_token
    mem_limit: 128m
    cpus: 0.5
    pids_limit: 50
    depends_on:
      cache:
        condition: service_healthy
    networks: [front, back]
```

## web: nginx's master process

`web` is the service that fights back, and it does so twice. Read the errors one at a time rather than reaching for `privileged: true`.

With the defaults alone it exits immediately, and the complaint is about writing, not privileges:

```console runnable
$ docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges:true \
  -v /home/learner/lab/m12/proxy/default.conf:/etc/nginx/conf.d/default.conf:ro \
  --add-host api:127.0.0.1 nginx:alpine
2026/10/06 01:56:09 [emerg] 1#1: mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
nginx: [emerg] mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
```

That is `read_only: true` working as designed: nginx wants scratch directories for buffering request and response bodies, and the root filesystem will not take them. The fix is not to turn `read_only` off but to give it the two paths it writes as tmpfs mounts ([[security]]). Do only that, and a *second*, different error appears:

```console runnable
$ docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges:true \
  --tmpfs /var/cache/nginx --tmpfs /run \
  -v /home/learner/lab/m12/proxy/default.conf:/etc/nginx/conf.d/default.conf:ro \
  --add-host api:127.0.0.1 nginx:alpine
2026/10/06 01:56:09 [emerg] 1#1: chown("/var/cache/nginx/client_temp", 101) failed (1: Operation not permitted)
nginx: [emerg] chown("/var/cache/nginx/client_temp", 101) failed (1: Operation not permitted)
```

The directory can be created now, but not given away. nginx's master process starts as root, creates its temporary directories, hands them to the `nginx` user (UID 101), then starts workers as that user. That takes exactly three capabilities: `CHOWN` for the directories, `SETUID` and `SETGID` to switch users — and `cap_drop: [ALL]` took all three. Note what is *not* on the list: port 80 needs nothing. A server with no capabilities at all, not running as root, binds it:

```console runnable
$ docker run -d --name lowport --cap-drop ALL --user 10001 -p 8112:80 python:3.13-alpine python -m http.server 80
$ docker exec lowport sh -c 'grep -E "^Cap(Eff|Prm)" /proc/self/status; id -u'
CapPrm:	0000000000000000
CapEff:	0000000000000000
10001
$ docker exec lowport netstat -ltn | grep ':80'
tcp        0      0 0.0.0.0:80              0.0.0.0:*               LISTEN
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8112/
200
```

Both capability sets are empty, the process is UID 10001, and it is listening on 80. The reason is one kernel setting, which Docker lowers inside every container's network namespace:

```console runnable
$ docker run --rm --cap-drop ALL alpine:3.22 cat /proc/sys/net/ipv4/ip_unprivileged_port_start
0
```

Zero, so no port is privileged in there. On the host that setting is 1024, which is why the same program needs `NET_BIND_SERVICE` outside a container and nothing inside one. Adding `NET_BIND_SERVICE` to a `cap_add` list is a common and harmless mistake; it is simply never the reason a container cannot listen.

Two errors, two fixes, both named by the message itself:

```yaml
  web:
    <<: *hardening
    image: nginx:alpine
    ports:
      - "8100:80"
    volumes:
      - ./proxy/default.conf:/etc/nginx/conf.d/default.conf:ro
    tmpfs:
      - /var/cache/nginx
      - /run
    cap_add: [CHOWN, SETGID, SETUID]
    mem_limit: 64m
    pids_limit: 50
    depends_on:
      api:
        condition: service_healthy
    networks: [front]
```

## cache: Redis's entrypoint

With the defaults alone, `cache` starts and then stops:

```console runnable
$ docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges:true \
  -v cache-data:/data redis:alpine redis-server --appendonly yes
1:M 08 Oct 2026 12:18:21.777 * Server initialized
1:M 08 Oct 2026 12:18:21.777 # Can't open or create append-only dir appendonlydir: Permission denied
$ echo $?
1
```

Exit 1, not a crash and not a hang: Redis says what it could not do and gives up. On a volume where a previous run already made that directory the same cause reports differently — `# Opening the temp file for AOF rewrite in rewriteAppendOnlyFile(): Permission denied` — so the message depends on how far it got, and both mean the same thing.

The `redis` image's entrypoint starts as root, fixes the ownership of `/data`, then switches to the `redis` user, but only when it has the `SETUID` and `SETGID` capabilities. Without them it carries on as root, and root without capabilities has no `DAC_OVERRIDE`: it cannot write into `/data`, which belongs to `redis`. Both halves of that are visible from inside:

```console runnable
$ docker run --rm --read-only --cap-drop ALL -v cache-data:/data --entrypoint sh redis:alpine -c 'id; ls -ld /data'
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
drwxr-xr-x    3 redis    redis         4096 Oct  8 12:16 /data
```

Running as `uid=0(root)`, which is the switch not happening, against a directory owned by `redis` with no write bit for anyone else. Root is the one user for whom that would normally not matter, and `cap_drop: [ALL]` is what makes it matter.

With `user: redis` there is no switch to make, and the same command writes:

```console runnable
$ docker run --rm --read-only --cap-drop ALL --user redis -v cache-data:/data --entrypoint sh redis:alpine \
  -c 'id; touch /data/probe && echo wrote && rm -f /data/probe'
uid=999(redis) gid=1000(redis) groups=1000(redis),1000(redis)
wrote
```

Adding capabilities back would work. Better: start Redis as `redis` in the first place, so there is nothing to switch and nothing to give back:

```yaml
  cache:
    <<: *hardening
    image: redis:alpine
    user: redis
    command: ["redis-server", "--appendonly", "yes"]
    volumes:
      - cache-data:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 10s
      timeout: 3s
      retries: 3
      start_period: 10s
      start_interval: 1s
    mem_limit: 256m
    pids_limit: 50
    networks: [back]
```

The volume's files already belong to `redis`, because the entrypoint fixed their ownership on the first run.

```quiz
id: redis-user
question: 'With `cap_drop: [ALL]` and no `user:`, why can Redis not write to `/data`?'
options:
  - The volume is read-only
  - text: The entrypoint skips switching to the redis user without SETUID and SETGID, and root without capabilities cannot write to a directory owned by redis
    correct: true
  - Redis refuses to run as root
  - read_only also applies to volumes
explain: "`user: redis` avoids the switch entirely, so no capability has to come back."
```

```quiz
id: merge-shallow
question: 'A service merges `<<: *hardening` and also sets its own `security_opt: [apparmor:custom]`. What does it end up with?'
options:
  - Both no-new-privileges and apparmor:custom
  - text: Only apparmor:custom, because a merge key does not combine lists
    correct: true
  - Only no-new-privileges
  - An error
explain: Keys set in the service win over merged ones, whole values at a time. Check with docker compose config.
```

## Apply and verify

`docker compose up -d --wait` recreates all three containers, because their configuration changed. The volume stays, so the count continues:

```console runnable
$ docker compose up -d --wait
$ curl -s localhost:8100/hits
{"hits": 3}
$ docker compose top
SERVICE  #   UID    PID    PPID   C   STIME  TTY  TIME      CMD
api      1   10001  10998  10973  2   18:10  ?    00:00:00  python app.py
cache    1   999    10914  10890  0   18:10  ?    00:00:00  redis-server *:6379
web      1   root   11075  11048  3   18:10  ?    00:00:00  nginx: master process nginx -g daemon off;
web      1   101    11124  11075  0   18:10  ?    00:00:00  nginx: worker process
web      1   101    11125  11075  0   18:10  ?    00:00:00  nginx: worker process
$ for s in web api cache; do docker inspect -f "$s {{.HostConfig.ReadonlyRootfs}} {{json .HostConfig.CapDrop}} {{json .HostConfig.CapAdd}}" capstone-$s-1; done
web true ["ALL"] ["CAP_CHOWN","CAP_SETGID","CAP_SETUID"]
api true ["ALL"] null
cache true ["ALL"] null
$ docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.PIDs}}'
NAME               MEM USAGE / LIMIT   PIDS
capstone-web-1     2.844MiB / 64MiB    3
capstone-api-1     8.383MiB / 128MiB   1
capstone-cache-1   3.609MiB / 256MiB   6
```

`read_only: true` is in force on all three, and the three writable paths the stack declares are the only ones that take a write:

```console runnable
$ docker compose exec api sh -c 'touch /tmp-probe'
touch: /tmp-probe: Read-only file system
$ docker compose exec cache sh -c 'touch /data/probe && echo wrote && rm -f /data/probe'
wrote
$ docker compose exec web sh -c 'touch /var/cache/nginx/probe && echo wrote && rm -f /var/cache/nginx/probe'
wrote
```

The root filesystem refuses, the named volume accepts, the tmpfs accepts. That is the whole shape of `read_only`: it covers the image's layers, not the mounts you declared on top of them, which is why the setting is compatible with services that have data.

The only root process left in the stack is nginx's master, holding three capabilities; everything that handles requests runs as a normal user. `nginx.conf` ships `worker_processes auto;`, so the number of `nginx: worker process` rows — and `web`'s `PIDS` in `docker stats` — follows the host's CPU count and will differ from this capture on your machine.

The count carried on from `{"hits": 2}` to `{"hits": 3}` across the recreation, which is the other thing worth noticing: `up -d --wait` replaced all three containers because their configuration changed, and said so (`Container capstone-web-1 Recreate`, `Recreated`, `Started`), but `capstone_cache-data` is a named volume and was never in the containers' writable layers. Hardening changed how the processes run; it did not touch the data.

```command
id: compose-top-cmd
question: Show the processes of every service in the current Compose project, with their users.
accept:
  - docker compose top
pattern: '^docker compose top$'
```

```mistakes
- **Adding capabilities until it works**, instead of reading the error and adding back the one it names.
- **`privileged: true`** "to make it start". It undoes every setting on this page.
- **Assuming merges combine lists.** Check the merged result with `docker compose config`: a service that writes its own
  `security_opt` loses the block's, and the stack still comes up.
- **Adding `NET_BIND_SERVICE` for a low port.** `ip_unprivileged_port_start` is 0 inside a container, so no port in
  there needs a capability.
- **Forgetting tmpfs paths** on read-only services, then turning `read_only` off again.
- **Limits so tight** that the service is killed under normal load. Measure with `docker stats` first.
```

## Practice

```task
id: harden
title: Harden the stack
goal: |
  The button below restores the files from Lessons 1 to 3 in `~/lab/m12`. Harden `compose.yaml` and apply it with `docker compose up -d --wait`:

  - every service: read-only root filesystem, all capabilities dropped, `no-new-privileges`, a memory and a PID limit, the `local` log driver with a `max-size`, and restart unless stopped
  - `web` adds back exactly `CHOWN`, `SETGID` and `SETUID`, with tmpfs mounts for the paths nginx writes
  - `cache` runs as the `redis` user and adds no capability back; `api` adds none either
setup: |
  @include shared/files.sh
  @include shared/image.sh
  @include shared/compose.sh
checks:
  - name: Every service is read-only, drops all capabilities and cannot gain privileges
    run: for s in web api cache; do docker inspect -f "$s {{.HostConfig.ReadonlyRootfs}} {{json .HostConfig.CapDrop}} {{range .HostConfig.SecurityOpt}}{{.}}{{end}}" capstone-$s-1; done
    match: '^web true \["ALL"\] no-new-privileges(:true)?\napi true \["ALL"\] no-new-privileges(:true)?\ncache true \["ALL"\] no-new-privileges(:true)?$'
  - name: Only web adds capabilities back, exactly CHOWN, SETGID and SETUID
    run: docker inspect -f '{{range .HostConfig.CapAdd}}{{println .}}{{end}}' capstone-web-1 | sed 's/^CAP_//' | sort | tr '\n' ' '; echo; for s in api cache; do docker inspect -f "$s {{len .HostConfig.CapAdd}}" capstone-$s-1; done
    expect: |-
      CHOWN SETGID SETUID
      api 0
      cache 0
  - name: cache runs as UID 999 (redis), api as UID 10001
    run: docker top capstone-cache-1 -o pid,uid,args | awk '/redis-server/ {print $2; exit}'; docker top capstone-api-1 -o pid,uid,args | awk '/app.py/ {print $2; exit}'
    expect: |-
      999
      10001
  - name: Every service has limits, rotated local logs and restarts unless stopped
    run: 'for s in web api cache; do c=capstone-$s-1; m=$(docker inspect -f "{{.HostConfig.Memory}}" $c); p=$(docker inspect -f "{{.HostConfig.PidsLimit}}" $c); ms=$(docker inspect -f "{{index .HostConfig.LogConfig.Config \"max-size\"}}" $c); echo "$s $([ "$m" -gt 0 ] 2>/dev/null && [ "$p" -gt 0 ] 2>/dev/null && echo limited) $(docker inspect -f "{{.HostConfig.LogConfig.Type}}" $c) $([ -n "$ms" ] && echo rotated) $(docker inspect -f "{{.HostConfig.RestartPolicy.Name}}" $c)"; done'
    expect: |-
      web limited local rotated unless-stopped
      api limited local rotated unless-stopped
      cache limited local rotated unless-stopped
  - name: The stack still works through the proxy
    run: a=$(curl -s localhost:8100/hits | jq -r .hits); b=$(curl -s localhost:8100/hits | jq -r .hits); [ "$b" -gt "$a" ] 2>/dev/null && echo counting; curl -s localhost:8100/healthz | jq -r .status
    expect: |-
      counting
      ok
solution: |
  cd /home/learner/lab/m12
  cat > compose.yaml <<'EOF'
  @include shared/compose-hardened.yaml
  EOF
  docker compose up -d --wait
  cd /home/learner
```

```exercise
id: cache-caps
title: A Redis with no capabilities at all
prompt: |
  This hardened Redis stops right after starting. Fix it without giving it any capability back: keep `cap_drop: [ALL]`, the read-only root filesystem and `no-new-privileges`, add no `cap_add`, and keep the data in the `data` volume.

  The checker starts the project, writes to Redis twice, and looks at who runs it.
file: /home/learner/lab/m12/redis-hard/compose.yaml
lang: yaml
starter: |
  name: redishard
  services:
    cache:
      image: redis:alpine
      command: ["redis-server", "--appendonly", "yes"]
      read_only: true
      cap_drop: [ALL]
      security_opt:
        - no-new-privileges:true
      volumes:
        - data:/data
  volumes:
    data: {}
lint:
  - name: Adds no capability back
    not: 'cap_add'
  - name: Keeps all capabilities dropped
    match: 'cap_drop: \[ALL\]'
before: cd /home/learner/lab/m12/redis-hard 2>/dev/null && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: Redis accepts writes
    run: cd /home/learner/lab/m12/redis-hard && docker compose up -d >/dev/null 2>&1; sleep 2; docker exec redishard-cache-1 redis-cli incr visits; docker exec redishard-cache-1 redis-cli incr visits
    expect: |-
      1
      2
  - name: The writes land in the append-only file on the volume
    run: docker exec redishard-cache-1 ls /data/appendonlydir | grep -c '\.aof$'
    match: '^[1-9]$'
  - name: No capabilities, read-only, and Redis runs as UID 999
    run: docker inspect -f '{{json .HostConfig.CapDrop}} {{len .HostConfig.CapAdd}} {{.HostConfig.ReadonlyRootfs}}' redishard-cache-1; docker top redishard-cache-1 -o pid,uid,args | awk '/redis-server/ {print $2; exit}'
    expect: |-
      ["ALL"] 0 true
      999
solution: |
  name: redishard
  services:
    cache:
      image: redis:alpine
      user: redis
      command: ["redis-server", "--appendonly", "yes"]
      read_only: true
      cap_drop: [ALL]
      security_opt:
        - no-new-privileges:true
      volumes:
        - data:/data
  volumes:
    data: {}
```
