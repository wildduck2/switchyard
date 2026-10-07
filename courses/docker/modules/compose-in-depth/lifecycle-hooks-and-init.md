---
id: lifecycle-hooks-and-init
title: Lifecycle hooks and init services
summary: "Some work belongs just before or just after a service runs: create a schema, fill a volume, tell a load balancer a container is leaving. Compose has two tools for it. An init service is a container that runs to completion before others start; lifecycle hooks run commands inside a service's container right after it starts and right before Compose stops it. Learn both, and what happens when either fails."
minutes: 14
objectives:
  - Run a one-shot init service before others with `service_completed_successfully`
  - Run commands in a container after it starts and before it stops with `post_start` and `pre_stop`
  - Choose the user and environment a hook runs with
  - Predict what `up` does when an init service or a hook fails, and when hooks do not run
sources:
  - title: "Using lifecycle hooks with Compose"
    url: https://docs.docker.com/compose/how-tos/lifecycle/
  - title: "Services: post_start and pre_stop"
    url: https://docs.docker.com/reference/compose-file/services/#post_start
  - title: "Services: depends_on"
    url: https://docs.docker.com/reference/compose-file/services/#depends_on
resources:
  - title: "Control startup and shutdown order"
    url: https://docs.docker.com/compose/how-tos/startup-order/
    kind: docs
    note: "The three depends_on conditions side by side."
---

## Init services

The [[compose]] module ordered startup with `service_healthy`: wait until a long-running dependency is ready. The third condition waits for a dependency to **finish**:

```yaml
services:
  seed:
    image: alpine
    command: sh -c 'echo seeded > /data/index.html'
    volumes: [site:/data]
  web:
    image: nginx:alpine
    ports: ["8160:80"]
    volumes: [site:/usr/share/nginx/html]
    depends_on:
      seed:
        condition: service_completed_successfully
volumes:
  site:
```

```console
$ docker compose up -d
 Container t7-seed-1 Started
 Container t7-seed-1 Waiting
 Container t7-seed-1 Exited
 Container t7-web-1 Started
$ docker compose ps -a --format '{{.Service}} {{.State}} {{.ExitCode}}'
seed exited 0
web running 0
```

`seed` is an **init service**: it runs, exits 0, and only then does Compose start `web`. Database migrations, downloading assets into a volume, generating certificates and fixing a volume's ownership are typical jobs for one.

Compose also has `pre_start`, which runs such a job as a step of one service, in its own short-lived container; the next lesson covers it in depth. An init service is still the tool when several services wait for the same job.

Two things to know about init services:

- **They run on every `up`.** An exited container is a stopped container, so the next `docker compose up -d` or `start` runs `seed` again, even when nothing changed. Write init services so a second run is harmless: create the table only if it is missing, skip the download if the file exists.
- **A failure stops the services that wait for it.** If `seed` exits with anything but 0, `up` fails and `web` stays created but not started:

```console
$ docker compose up -d
 Container t7-seed-1 Error service "seed" didn't complete successfully: exit 3
service "seed" didn't complete successfully: exit 3
$ docker compose ps -a --format '{{.Service}} {{.State}}'
seed exited
web created
```

The init service's own output tells you why:

```command
id: why-failed
question: "`up` says `service \"seed\" didn't complete successfully: exit 3`. Show everything `seed` printed."
accept:
  - docker compose logs seed
  - docker compose logs --no-log-prefix seed
pattern: '^docker compose logs( --no-log-prefix| -t| --timestamps)* seed$'
placeholder: docker compose …
```

```diagram compose-lifecycle
The init service runs to completion first; the hooks run inside the service's own container, after it starts and before it stops.
```

## Hooks

A hook runs a command inside the service's container, like `docker compose exec` does, at a point in its life:

```yaml
services:
  web:
    image: nginx:alpine
    post_start:
      - command: sh -c 'echo up > /usr/share/nginx/html/started.txt'
    pre_stop:
      - command: ["sh", "-c", "echo draining > /usr/share/nginx/html/stopped.txt"]
        user: root
        environment:
          REASON: shutdown
```

- **`post_start`** runs right after the container starts. It runs alongside the main process, not before it, so it cannot delay the process or prepare files the process reads when it starts; that is an init service's job. It suits work that needs the running container, such as registering it somewhere or warming a cache.
- **`pre_stop`** runs when Compose is about to stop the container, before the main process gets its stop signal. It suits telling a load balancer to stop sending traffic, or flushing a buffer.

Each hook takes `command` and, optionally, `user`, `privileged`, `working_dir` and `environment`. Without `user`, a hook runs as the service's user, so a hook that needs root in a non-root service must say `user: root`.

## When hooks run, and when they fail

```console
$ docker compose restart web
 Container t7-web-1 Restarting
 Container t7-web-1 Started
$ docker compose exec web cat /usr/share/nginx/html/stopped.txt
draining
```

| Command | `pre_stop` | `post_start` |
| --- | --- | --- |
| `docker compose up`, `start` | | runs |
| `docker compose stop`, `down` | runs | |
| `docker compose restart` | runs | runs |
| `docker stop`, a crash, the Engine's restart policy | does not run | does not run |

Hooks belong to Compose, not the Engine. A container stopped with plain `docker stop`, killed by the kernel, or restarted by its restart policy runs no hooks, so never make a hook the only thing that keeps data safe.

A hook that fails does not stop the container, and - unlike an init service - it does not fail `up` either. Compose prints the hook's status and carries on:

```console
$ docker compose up -d
 Container t7-web-1 Starting
 web hook exited with status 4
$ echo "up exit status: $?"
up exit status: 0
$ docker compose ps --format '{{.Service}} {{.State}}'
web running
```

Exit 0 from `up`, with the failure only on the output. That is the sharpest difference between the two tools in this lesson: a failing init service makes `up` exit non-zero and leaves the services that waited on it unstarted, while a failing `post_start` hook is advisory - the service is up, the project is up, and the only trace is a line that scrolled past. So anything that must actually hold up the application belongs in an init service, and a hook's own script has to handle its errors, because nothing above it will.

```quiz
id: hook-or-init
question: "Before nginx starts, a script must write a configuration file that nginx reads once at startup. Where does the script belong?"
options:
  - text: "In an init service that writes the file to a shared volume, with `service_completed_successfully`"
    correct: true
  - text: "In a `post_start` hook"
    why: post_start runs alongside the main process, so nginx may already have read its configuration when the hook writes the file.
  - text: "In a `pre_stop` hook of the previous container"
    why: pre_stop does not run when a container crashes or is stopped with docker stop, and it does not run at all on the first start.
explain: "Work the main process depends on at startup goes in an init service. Hooks are for work that needs the container running."
```

## Practice

```task
id: boot-order
title: Seed, start, drain
goal: |
  In `/root/lab/cid/boot`, run a project with two services sharing a named volume **site**:

  - **seed** (`alpine`) writes `seeded` to `index.html` in the volume and exits 0;
  - **web** (`nginx:alpine`) serves the volume from `/usr/share/nginx/html` on port **8160**, starts only after **seed** has completed successfully, writes `up` to `started.txt` in the volume right after it starts, and writes `draining` to `stopped.txt` in the volume just before Compose stops it.
hints:
  - "`depends_on: {seed: {condition: service_completed_successfully}}`."
  - "`post_start` and `pre_stop`, each a list of hooks with a `command`."
setup: |
  docker compose -p boot down -v >/dev/null 2>&1
  rm -rf /root/lab/cid/boot && mkdir -p /root/lab/cid/boot
checks:
  - name: seed ran to completion and web waits for it
    run: cd /root/lab/cid/boot && docker compose config --format json | jq -r '.services.web.depends_on.seed.condition' && docker inspect boot-seed-1 -f '{{.State.Status}} {{.State.ExitCode}}'
    expect: |-
      service_completed_successfully
      exited 0
  - name: web serves what seed wrote
    run: curl -s --max-time 3 localhost:8160
    expect: seeded
    within: 15
  - name: The post_start hook wrote started.txt
    run: curl -s --max-time 3 localhost:8160/started.txt
    expect: up
    within: 15
  - name: A restart runs the pre_stop hook
    run: cd /root/lab/cid/boot && docker compose restart web >/dev/null 2>&1 && docker compose exec -T web cat /usr/share/nginx/html/stopped.txt
    expect: draining
    within: 20
solution: |
  cd /root/lab/cid/boot
  cat > compose.yaml <<'EOF'
  services:
    seed:
      image: alpine
      command: sh -c 'echo seeded > /data/index.html'
      volumes: [site:/data]
    web:
      image: nginx:alpine
      ports: ["8160:80"]
      volumes: [site:/usr/share/nginx/html]
      depends_on:
        seed:
          condition: service_completed_successfully
      post_start:
        - command: sh -c 'echo up > /usr/share/nginx/html/started.txt'
      pre_stop:
        - command: sh -c 'echo draining > /usr/share/nginx/html/stopped.txt'
  volumes:
    site:
  EOF
  docker compose up -d
  cd /root
```

```mistakes Common mistakes
- **An init service that is not idempotent.** It runs again on every `up` and `start`; a second run must not fail or duplicate work.
- **Preparing startup files in `post_start`.** The main process is already running; use an init service.
- **Relying on `pre_stop` to save data.** It does not run on a crash, `docker stop` or a restart by the Engine's policy.
- **A root-only hook in a non-root service.** Hooks run as the service's user unless the hook sets `user`.
- **`service_started` for a one-shot job.** It only waits for the container to start, not to finish; use `service_completed_successfully`.
```
