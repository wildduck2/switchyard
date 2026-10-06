---
id: compose-the-stack
title: Compose the stack
summary: Write the compose.yaml that turns the plan into a running system. Two networks with the back one internal, a named volume for Redis, the token as a secret, and health-gated startup so each service starts only when the one it needs is ready. Then verify the design itself, not just the happy path.
minutes: 15
objectives:
  - Wire three services with per-service networks and an internal back network
  - Deliver a secret file and a read-only config file to the right containers
  - Gate startup on healthchecks and start the stack with `up --wait`
  - Verify isolation, persistence and secrets from inside and outside the stack
sources:
  - title: Control startup and shutdown order in Compose
    url: https://docs.docker.com/compose/how-tos/startup-order/
  - title: Networking in Compose
    url: https://docs.docker.com/compose/how-tos/networking/
  - title: Manage secrets securely in Docker Compose
    url: https://docs.docker.com/compose/how-tos/use-secrets/
resources:
  - title: "docker compose up"
    url: https://docs.docker.com/reference/cli/docker/compose/up/
    kind: reference
    note: "--wait, --wait-timeout and the other flags that make up scriptable."
  - title: "Compose file reference: networks"
    url: https://docs.docker.com/reference/compose-file/networks/
    kind: reference
    note: "internal, attachable, custom subnets and driver options."
  - title: "Module ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
    kind: reference
    note: "Every proxy_* directive, including proxy_pass and the headers it sends."
  - title: "Redis persistence"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
    kind: docs
    note: "RDB snapshots versus the append-only file, and what each can lose."
---

## compose.yaml

`/root/lab/m12/compose.yaml`:

```yaml
name: capstone

services:
  web:
    image: nginx:alpine
    ports:
      - "8100:80"
    volumes:
      - ./proxy/default.conf:/etc/nginx/conf.d/default.conf:ro
    depends_on:
      api:
        condition: service_healthy
    networks: [front]

  api:
    build: ./api
    image: capstone/api:1.0.0
    environment:
      REDIS_HOST: cache
    secrets:
      - api_token
    depends_on:
      cache:
        condition: service_healthy
    networks: [front, back]

  cache:
    image: redis:alpine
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
    networks: [back]

networks:
  front: {}
  back:
    internal: true

volumes:
  cache-data: {}

secrets:
  api_token:
    file: ./secrets/api_token.txt
```

Reading it service by service:

- **`web`** is the only service with `ports:`. Its site configuration is bind-mounted **read-only** over the image's default site, so the container cannot change it. It starts only once `api` is healthy, which also guarantees that the name `api` resolves when nginx looks it up at startup.
- **`api`** has both `build:` and `image:`: Compose builds `./api` when the image is missing (or with `--build`) and tags the result `capstone/api:1.0.0`. The secret appears as `/run/secrets/api_token`, exactly where the code reads it. It joins both networks, because it is the only service that talks to both sides.
- **`cache`** runs Redis with the append-only file on, so every write is logged to disk in the `cache-data` volume, not just snapshotted from time to time. Its healthcheck uses `redis-cli ping`, with the same fast start interval as the API.
- **`back`** is `internal: true`: containers on it can reach each other, but it has no gateway to the outside world.

The container names follow the project name: `capstone-web-1`, `capstone-api-1` and `capstone-cache-1`, on the networks `capstone_front` and `capstone_back`, with the volume `capstone_cache-data`.

```quiz
id: build-and-image
question: 'The `api` service has both `build: ./api` and `image: capstone/api:1.0.0`. What does Compose do?'
options:
  - It fails; a service can have only one of them
  - It pulls capstone/api:1.0.0 from Docker Hub and ignores build
  - text: It builds ./api when needed and tags the result capstone/api:1.0.0
    correct: true
  - It builds ./api and ignores the image name
explain: That tag is what Lesson 5 pushes to the registry.
```

## Start it

Compose prints every state change as its own line. After the network and volume lines come the containers, and they are worth reading closely — the dependency chain is right there in the output:

```console
$ cd /root/lab/m12
$ docker compose up -d --wait
 Network capstone_back Creating
 Volume capstone_cache-data Creating
 Network capstone_front Creating
 Volume capstone_cache-data Created
 Network capstone_front Created
 Network capstone_back Created
 Container capstone-cache-1 Creating
 Container capstone-cache-1 Created
 Container capstone-api-1 Creating
 Container capstone-api-1 Created
 Container capstone-web-1 Creating
 Container capstone-web-1 Created
 Container capstone-cache-1 Starting
 Container capstone-cache-1 Started
 Container capstone-cache-1 Waiting
 Container capstone-cache-1 Healthy
 Container capstone-api-1 Starting
 Container capstone-api-1 Started
 Container capstone-api-1 Waiting
 Container capstone-api-1 Healthy
 Container capstone-web-1 Starting
 Container capstone-web-1 Started
 Container capstone-web-1 Waiting
 Container capstone-api-1 Waiting
 Container capstone-cache-1 Waiting
 Container capstone-web-1 Healthy
 Container capstone-cache-1 Healthy
 Container capstone-api-1 Healthy
```

All three containers are **created** up front, then started one at a time: `cache` starts, Compose *waits* for its healthcheck, and only when it reports `Healthy` does `api` start — then the same again before `web`. That `Waiting` between `Started` and `Healthy` is `condition: service_healthy` doing its work; with the short `depends_on` form there would be no `Waiting` line at all.

The last three lines are `--wait` itself, re-checking all three services after everything is up, which is why they appear in a different order from the startup. Do not read the order of *those* lines as the start order; read the clock instead:

```console
$ for c in capstone-cache-1 capstone-api-1 capstone-web-1; do echo "$c $(docker inspect -f '{{.State.StartedAt}}' $c)"; done
capstone-cache-1 2026-10-06T01:53:00.544500138Z
capstone-api-1 2026-10-06T01:53:02.17308868Z
capstone-web-1 2026-10-06T01:53:03.778201583Z
```

Cache, then api 1.6 seconds later, then web 1.6 seconds after that: the plan's chain, each step costing one healthcheck interval. `--wait` returns only when every service runs and every healthcheck passes, and exits non-zero otherwise, which is what makes it safe in a script.

```console
$ docker compose ps
NAME               IMAGE                COMMAND                  SERVICE   CREATED         STATUS                   PORTS
capstone-api-1     capstone/api:1.0.0   "python app.py"          api       4 seconds ago   Up 2 seconds (healthy)   8000/tcp
capstone-cache-1   redis:alpine         "docker-entrypoint.s…"   cache     4 seconds ago   Up 3 seconds (healthy)   6379/tcp
capstone-web-1     nginx:alpine         "/docker-entrypoint.…"   web       4 seconds ago   Up Less than a second    0.0.0.0:8100->80/tcp, [::]:8100->80/tcp
```

The whole stack is up in about four seconds, thanks to the one-second start intervals; with the default ten-second interval the same three healthchecks would have taken half a minute. Only `web` lists a host port — the other two show bare container ports, reachable on the networks and nowhere else.

```console
$ curl -s localhost:8100/hits
{"hits": 1}
$ curl -s localhost:8100/hits
{"hits": 2}
$ curl -s localhost:8100/healthz
{"status": "ok", "secret_loaded": true}
```

The request went host, `web`, `api`, `cache`, and back. `docker compose logs api` shows each request arriving from nginx.

```command
id: up-wait-cmd
question: Start the Compose project in the current folder in the background, and return only when every service is running and healthy.
accept:
  - docker compose up -d --wait
  - docker compose up --wait -d
  - docker compose up --detach --wait
  - docker compose up --wait --detach
pattern: '^docker compose up ((-d|--detach) --wait|--wait (-d|--detach))$'
```

## Verify the design

A working request proves the happy path. The brief asked for more, so check the rest from inside the stack:

```console
$ docker compose exec web nc -z -w 2 cache 6379
nc: bad address 'cache'
$ docker compose exec api nc -z -w 2 cache 6379 && echo reachable
reachable
$ docker compose exec cache nc -z -w 2 1.1.1.1 80; echo $?
1
$ docker network inspect -f '{{.Internal}}' capstone_back
true
$ docker inspect -f '{{json .Config.Env}}' capstone-api-1
["REDIS_HOST=cache","PATH=/usr/local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","LANG=C.UTF-8","GPG_KEY=7169605F62C751356D054A26A821E680E5FA6305","PYTHON_VERSION=3.12.15","PYTHON_SHA256=c2c4321961fab0fb999d66e0cecf521c2ab3994c7992873ea99e306c1094fd5a","PYTHONDONTWRITEBYTECODE=1","PYTHONUNBUFFERED=1"]
```

`web` cannot even resolve `cache`, because `cache` is not on any network `web` is on and Docker's DNS only answers for names a container shares a network with; `api` reaches it; and `cache` cannot get out, because `back` has no gateway.

The environment is the interesting one. `REDIS_HOST=cache` is ours; everything after it comes from `python:3.12-alpine`, and that list changes whenever the base image is rebuilt — `PYTHON_VERSION` and the `GPG_KEY` and `PYTHON_SHA256` the image used to verify its own download are not things to memorise. What matters is what is **not** there, and that is better asserted than eyeballed:

```console
$ docker inspect -f '{{json .Config.Env}}' capstone-api-1 | grep -cF "$(tr -d '\n' < secrets/api_token.txt)"
0
$ docker compose exec api cat /run/secrets/api_token | wc -c
41
```

Zero occurrences of the token in the environment, and the same 41 bytes readable at `/run/secrets/api_token` — in the filesystem, where only this container's user can read it, rather than in a variable that `docker inspect` prints to anyone and every child process inherits. Each line here maps back to a requirement of the brief.

```quiz
id: service-healthy
question: 'What would change if `web` used `depends_on: [api]` instead of `condition: service_healthy`?'
options:
  - Nothing
  - text: web would start as soon as the api container started, possibly before the API answers, so early requests could fail
    correct: true
  - web would never start
  - api would start after web
explain: The short form only orders container starts. The condition waits for the healthcheck.
```

```quiz
id: appendonly
question: Why does `cache` run with `--appendonly yes`?
options:
  - To make Redis faster
  - text: Every write is logged to the volume, so counts survive crashes and restarts, not just clean shutdowns
    correct: true
  - It is required for healthchecks
  - It makes the data directory read-only
explain: Without it, Redis only saves periodic snapshots, and a crash loses the writes since the last one.
```

```mistakes
- **`depends_on` in its short form**, which starts containers in order but does not wait for them to be ready.
- **Forgetting `internal: true`**, which leaves the back network with a route to the internet.
- **"Temporarily" publishing the cache port** to debug, then forgetting it. Use `docker compose exec` instead.
- **Mounting configuration read-write** when the container never needs to change it.
- **Testing only the happy path.** Isolation and secrets are requirements too; check them.
```

## Practice

```task
id: stack-up
title: Bring the stack up
goal: |
  The button below restores the files from Lessons 1 and 2 in `/root/lab/m12` and builds the image if it is missing. Write `compose.yaml` for the project **`capstone`** as planned:

  - `web` (`nginx:alpine`) on `front`, the only service published, on host port **8100**, with `proxy/default.conf` mounted read-only
  - `api` (`capstone/api:1.0.0`, built from `./api`) on `front` and `back`, with the secret `api_token` from `secrets/api_token.txt`
  - `cache` (`redis:alpine`, append-only) on `back`, data in the named volume `cache-data`, with a `redis-cli ping` healthcheck
  - `back` is internal; `api` starts when `cache` is healthy, `web` when `api` is healthy

  Start it with `docker compose up -d --wait`.
setup: |
  @include shared/files.sh
  @include shared/image.sh
  cd /root/lab/m12 && docker compose down -v >/dev/null 2>&1; rm -f compose.yaml
checks:
  - name: Hits count up through the proxy, and the secret is loaded
    run: a=$(curl -s localhost:8100/hits | jq -r .hits); b=$(curl -s localhost:8100/hits | jq -r .hits); [ "$b" -gt "$a" ] 2>/dev/null && echo counting; curl -s localhost:8100/healthz | jq -r .secret_loaded
    expect: |-
      counting
      true
  - name: Only web publishes a port
    run: for s in web api cache; do echo "$s $(docker inspect -f '{{len .HostConfig.PortBindings}}' capstone-$s-1)"; done
    expect: |-
      web 1
      api 0
      cache 0
  - name: back is internal, and web cannot reach cache
    run: docker network inspect -f '{{.Internal}}' capstone_back; docker exec capstone-web-1 sh -c 'nc -z -w 2 cache 6379 >/dev/null 2>&1 && echo reached || echo isolated'
    expect: |-
      true
      isolated
  - name: The cache keeps its data in capstone_cache-data, and the token is in no environment variable
    run: docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' capstone-cache-1; docker inspect -f '{{json .Config.Env}}' capstone-api-1 | grep -cF "$(tr -d '\n' < /root/lab/m12/secrets/api_token.txt)"
    expect: |-
      capstone_cache-data
      0
  - name: Startup is gated on health
    run: cd /root/lab/m12 && docker compose config --format json | jq -r '.services.api.depends_on.cache.condition, .services.web.depends_on.api.condition'
    expect: |-
      service_healthy
      service_healthy
solution: |
  cd /root/lab/m12
  cat > compose.yaml <<'EOF'
  @include shared/compose-basic.yaml
  EOF
  docker compose up -d --wait
  cd /root
```
