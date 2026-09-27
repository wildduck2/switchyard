---
id: healthchecks-and-startup-order
title: Healthchecks and startup order
summary: A container that has started is not a service that is ready. Databases need seconds to accept connections, migrations must finish before the app starts. Learn to describe readiness with healthchecks, make services wait for each other with `depends_on` conditions, and let `docker compose up --wait` tell you when the whole stack is really up.
minutes: 17
objectives:
  - Write healthchecks with `test`, `interval`, `timeout`, `retries` and `start_period`
  - Read health status from `docker compose ps` and `docker inspect`
  - Order startup with `service_started`, `service_healthy` and `service_completed_successfully`
  - Use `docker compose up --wait` in scripts and CI
sources:
  - title: Control startup and shutdown order in Compose
    url: https://docs.docker.com/compose/how-tos/startup-order/
  - title: "Compose file reference: healthcheck"
    url: https://docs.docker.com/reference/compose-file/services/#healthcheck
  - title: "Compose file reference: depends_on"
    url: https://docs.docker.com/reference/compose-file/services/#depends_on
resources:
  - title: "Dockerfile reference: HEALTHCHECK"
    url: https://docs.docker.com/reference/dockerfile/#healthcheck
    kind: reference
    note: "Bake a healthcheck into the image itself, so every runtime gets it."
  - title: "docker compose up: --wait"
    url: https://docs.docker.com/reference/cli/docker/compose/up/
    kind: reference
    note: "--wait and --wait-timeout for scripts that must not continue before the stack is ready."
  - title: "pg_isready"
    url: https://www.postgresql.org/docs/current/app-pg-isready.html
    kind: reference
    note: "The PostgreSQL tool this lesson's healthcheck uses, with its exit codes."
  - title: "Awesome Compose samples with healthchecks"
    url: https://github.com/docker/awesome-compose/tree/master/nginx-flask-mysql
    kind: guide
    note: "A backend that waits for a healthy MySQL, in a real sample."
---

## Started is not ready

`depends_on: [db]` only makes Compose **start** `db` before `app`. PostgreSQL then spends a few seconds initializing, and an app that connects immediately crashes with "connection refused". The fix is to tell Compose what "ready" means.

## Healthchecks

A **healthcheck** is a command Docker runs inside the container at intervals. Exit code 0 means healthy, anything else unhealthy.

```yaml
services:
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_PASSWORD: example
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U postgres"]
      interval: 2s
      timeout: 3s
      retries: 15
      start_period: 5s
```

| Key | Meaning |
| --- | --- |
| `test` | `["CMD", "prog", "arg"]` runs directly; `["CMD-SHELL", "..."]` runs through `sh -c`; `["NONE"]` disables an image's check |
| `interval` | time between checks |
| `timeout` | a check that takes longer counts as failed |
| `retries` | consecutive failures before the container is `unhealthy` |
| `start_period` | grace time at startup when failures do not count |

The status moves from `starting` to `healthy`, or to `unhealthy` after `retries` failures in a row:

```console
$ docker compose ps --format '{{.Service}} {{.Status}}'
db Up 7 seconds (healthy)
$ docker inspect -f '{{.State.Health.Status}}' ordered-db-1
healthy
```

`-h 127.0.0.1` makes `pg_isready` test the TCP port the app will use. During the image's first-run setup the server briefly accepts only local socket connections, so a check over the socket can report ready too early.

Use `$$` for variables the container should expand: `pg_isready -U $${POSTGRES_USER}`.

## depends_on conditions

```yaml
  migrate:
    image: alpine:3.22
    command: ["sh", "-c", "echo migrated"]
    depends_on:
      db:
        condition: service_healthy
  app:
    image: httpd:alpine
    depends_on:
      db:
        condition: service_healthy
      migrate:
        condition: service_completed_successfully
```

| Condition | Waits until the dependency |
| --- | --- |
| `service_started` | has started (the default) |
| `service_healthy` | reports healthy |
| `service_completed_successfully` | has **exited with code 0**, for one-off jobs such as migrations |

```diagram startup-order
```

If `migrate` fails, `app` is never started, and Compose says so: `service "migrate" didn't complete successfully: exit 3`. Adding `restart: true` next to a condition restarts the dependent service whenever a Compose command, such as `docker compose restart db`, updates or restarts the dependency, so it reconnects cleanly.

## up --wait

`docker compose up -d --wait` returns only when every service is running, and healthy if it has a healthcheck, and exits non-zero if something fails. Exactly what a deploy script or a CI job needs before running tests:

```console
$ docker compose up -d --wait
 Container ordered-db-1 Healthy
 Container ordered-app-1 Healthy
$ echo $?
0
```

`--wait-timeout 60` gives up after a minute.

```quiz
id: depends-default
question: "`app` has `depends_on: [db]` in short form. When does Compose start `app`?"
options:
  - When db's healthcheck passes
  - text: Right after starting db, whether or not db is ready
    correct: true
  - After db exits
  - Only with `--wait`
explain: 'The short form means `service_started`. Use `condition: service_healthy` to wait for readiness.'
```

```quiz
id: migration-condition
question: A `migrate` service runs database migrations and exits. Which condition should `app` use for it?
options:
  - "`service_started`"
  - "`service_healthy`"
  - text: "`service_completed_successfully`"
    correct: true
  - "`restart: always`"
explain: It waits for exit code 0, and blocks app if the migration fails.
```

```command
id: wait-cmd
question: Start the Compose project in the current folder in the background and return only when all services are running and healthy.
accept:
  - docker compose up -d --wait
  - docker compose up --wait -d
  - docker compose up --detach --wait
  - docker compose up --wait
pattern: '^docker compose up ((-d|--detach) --wait|--wait (-d|--detach)|--wait)$'
```

```mistakes
- **`depends_on` without a condition**, expecting it to wait for readiness.
- **A healthcheck that tests the wrong thing**, such as a process existing instead of the port answering.
- **No `start_period`** for slow starters, marking them unhealthy before they had a chance.
- **`$VAR` in a healthcheck** meant for the container. Compose interpolates it. Use `$$VAR`.
```

## Practice

```task
id: ordered
title: Wait for the database, then migrate, then start
goal: |
  In `/root/lab/m08/ordered`, write the project `ordered` from this lesson: `db` (postgres with a `pg_isready` healthcheck), `migrate` (runs after db is healthy) and `app` (runs after db is healthy and migrate completed). Start it with `docker compose up -d --wait`.
checks:
  - name: db is healthy
    run: docker inspect -f '{{.State.Health.Status}}' ordered-db-1
    expect: healthy
  - name: migrate finished with exit code 0
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' ordered-migrate-1
    expect: exited 0
  - name: app is running, and started after migrate finished
    run: '[ "$(docker inspect -f "{{.State.StartedAt}}" ordered-app-1)" \> "$(docker inspect -f "{{.State.FinishedAt}}" ordered-migrate-1)" ] && docker inspect -f "{{.State.Running}}" ordered-app-1'
    expect: "true"
solution: |
  mkdir -p /root/lab/m08/ordered && cd /root/lab/m08/ordered
  cat > compose.yaml <<'EOF'
  name: ordered
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD: example
      healthcheck:
        test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U postgres"]
        interval: 2s
        timeout: 3s
        retries: 15
        start_period: 5s
    migrate:
      image: alpine:3.22
      command: ["sh", "-c", "echo migrated"]
      depends_on:
        db:
          condition: service_healthy
    app:
      image: httpd:alpine
      depends_on:
        db:
          condition: service_healthy
        migrate:
          condition: service_completed_successfully
  EOF
  docker compose up -d --wait
  cd /root
```

```exercise
id: waiter
title: Make the stack start reliably
prompt: |
  In this project, `init` creates a table in the database and `app` needs both. Today everything starts at once, so `init` fails because PostgreSQL is not ready yet. Fix the file so that:

  - `db` has a healthcheck using `pg_isready` over TCP, every 2 seconds, with enough retries
  - `init` starts only when `db` is healthy
  - `app` starts only when `db` is healthy and `init` **completed successfully**

  The checker runs `docker compose up -d --wait` and looks for the table.
file: /root/lab/m08/waiter/compose.yaml
lang: yaml
starter: |
  name: waiter
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_USER: shop
        POSTGRES_PASSWORD: example
    init:
      image: postgres:16-alpine
      command: ["psql", "-h", "db", "-U", "shop", "-c", "CREATE TABLE IF NOT EXISTS items (id int)"]
      environment:
        PGPASSWORD: example
      depends_on: [db]
    app:
      image: httpd:alpine
      depends_on: [db, init]
lint:
  - name: Waits for a healthy database
    match: 'condition: service_healthy'
  - name: Waits for init to finish
    match: 'condition: service_completed_successfully'
before: cd /root/lab/m08/waiter 2>/dev/null && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: up --wait succeeds
    run: cd /root/lab/m08/waiter && timeout 120 docker compose up -d --wait >/dev/null 2>&1 && echo up || echo failed
    expect: up
  - name: init completed and created the table
    run: docker inspect -f '{{.State.ExitCode}}' waiter-init-1; docker exec waiter-db-1 psql -U shop -tAc "select to_regclass('items')"
    expect: |-
      0
      items
  - name: db is healthy and app runs
    run: docker inspect -f '{{.State.Health.Status}}' waiter-db-1; docker inspect -f '{{.State.Running}}' waiter-app-1
    expect: |-
      healthy
      true
solution: |
  name: waiter
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_USER: shop
        POSTGRES_PASSWORD: example
      healthcheck:
        test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U $${POSTGRES_USER}"]
        interval: 2s
        timeout: 3s
        retries: 15
        start_period: 5s
    init:
      image: postgres:16-alpine
      command: ["psql", "-h", "db", "-U", "shop", "-c", "CREATE TABLE IF NOT EXISTS items (id int)"]
      environment:
        PGPASSWORD: example
      depends_on:
        db:
          condition: service_healthy
    app:
      image: httpd:alpine
      depends_on:
        db:
          condition: service_healthy
        init:
          condition: service_completed_successfully
```
