---
id: lifecycle-hooks-and-init
title: Lifecycle hooks and init services
summary: "Some work belongs just before or just after a service runs: create a schema, fill a volume, tell a load balancer a container is leaving. Compose has two tools for it. An init service is a container that runs to completion before others start; lifecycle hooks run commands inside a service's container right after it starts and right before Compose stops it. Learn both, and what happens when either fails."
minutes: 29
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

```console runnable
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

```console runnable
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

```console runnable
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

A hook that fails does **not** stop the container - but it does fail the command. On Compose 5.5.1 a
`post_start` hook that exits 4 leaves the service running and `up` returning 1:

```console runnable
$ docker compose up -d
 Container caphook-app-1 Starting
app hook exited with status 4: on the hook stdout
$ echo "up exit status: $?"
up exit status: 1
$ docker compose ps --format '{{.Service}} {{.State}}'
app running
```

Three runs of that file returned 1 every time, and the same file with the hook changed to `exit 0`
returned 0 - so the 1 is the hook's, not the project's. A failing `pre_stop` does the same to the
command that triggered it: `stop` returns 1, and so does `down`.

Two details in that output are worth keeping. The hook's **stdout is on Compose's line**, after the
status (`status 4: on the hook stdout`), and it is *only* there - the container's own log stream
never sees it, so `docker compose logs` comes back empty. And a failing hook **stops the ones after
it**: with three `post_start` hooks where the first exits 4, a breadcrumb file shows only the first
one ran. The second, whose command was a path that does not exist, never reported anything of its
own.

So the difference between the two tools is not that one fails loudly and the other quietly. Both
fail the command. It is *what is left running*: a failing init service leaves the services that
waited on it unstarted, while a failing `post_start` leaves the service up and the rest of its hooks
unrun. Work the application cannot start without belongs in an init service; a hook's script still
has to handle its own errors, because nothing retries it.

```quiz
id: hook-stdout-nowhere
question: "A `post_start` hook fails and you want to see what it printed. `docker compose logs` is empty. Where is the output?"
options:
  - text: "On Compose's own line, after the status: `app hook exited with status 4: on the hook stdout` - and only there, because the container's log stream never sees it"
    correct: true
  - text: "In the container's log, but only with `--no-log-prefix`"
    why: "The prefix is cosmetic. The hook's output is not in the log stream at all."
  - text: "In `docker inspect`, under the hook's execution record"
    why: "There is no such record; hooks belong to Compose and leave nothing in the container's inspect output."
  - text: "Discarded: hook output is never shown anywhere"
    why: "It is shown once, inline, as part of the failure message - which is easy to scroll past."
explain: "So a hook's diagnostics have to be captured where you will find them later: write to a file in a volume, or to a service the hook can reach. The one line Compose prints is the only copy."
```

```quiz
id: hook-failure-leaves-running
question: "A service has three `post_start` hooks and the first exits 4. What is the state afterwards?"
options:
  - text: "The service is running, `up` returned 1, and the second and third hooks never ran"
    correct: true
  - text: "The service is stopped, since a failed hook aborts the container"
    why: "`docker compose ps` reports it `running`. A failing hook fails the command, not the container."
  - text: "The service is running, `up` returned 0, and the remaining hooks ran anyway"
    why: "Three runs returned 1 every time, and the same file with `exit 0` returned 0 - so the status is the hook's."
  - text: "The service is running and the remaining hooks ran, because hooks are independent"
    why: "A breadcrumb file showed only the first hook ran; a failure stops the ones after it."
explain: "That is the real difference from an init service. A failing init service leaves everything that waited on it unstarted; a failing `post_start` leaves the service up with the rest of its hooks unrun. Work the application cannot start without belongs in an init service, and a hook's script has to handle its own errors, because nothing retries it."
```

### The table, run

Each row below is one command against a service whose `post_start` and `pre_stop` each append a line
to a file in a named volume, and whose main process appends one of its own. The main-process line is
the control: it says whether the container really started again.

```console runnable
$ docker compose up -d       # then: read the log, empty it, run the next command
main-process started
post_start ran
$ docker compose stop
pre_stop ran
$ docker compose start
main-process started
post_start ran
$ docker compose restart
pre_stop ran
main-process started
post_start ran
$ docker stop $(docker compose ps -q app)
$ docker kill $(docker compose ps -q app)
$ docker compose down
pre_stop ran
```

`docker stop` and `docker kill` printed nothing at all: the Engine knows nothing about hooks.

The Engine's **restart policy** is the one row that needs care to measure, because `docker kill` does
not trigger it - the Engine does not restart a container the user stopped or killed, so the test has
to let the process exit on its own. With `restart: always` and a command that sleeps and then exits
7:

```console runnable
$ docker inspect $(docker compose ps -aq app) -f '{{.RestartCount}}'
3
$ # and the log:
main-process started
post_start ran
main-process started
main-process started
main-process started
```

Four main-process lines for three restarts, and `post_start ran` exactly **once** - from the `up`
that created the container. `pre_stop ran` never appears, though the container stopped three times.
The policy's restarts are the Engine's, and they carry no hooks.

### What a hook runs as

Four `post_start` hooks on one service, which itself runs as root with `working_dir: /`:

```console
1 map-form    REASON=from-map SVC=from-service
2 list-form   REASON=from-list SVC=from-service
3 no-env      REASON=unset SVC=from-service
4 uid/wd      uid=1000 pwd=/tmp
```

- They run in **file order**, 1 to 4.
- `environment` works in both forms, the map (`REASON: from-map`) and the list
  (`- REASON=from-list`).
- A hook **inherits the service's environment**: `SVC=from-service` reached all three, including the
  hook that set no environment of its own. A hook's `environment` adds to that, it does not replace
  it.
- `user` and `working_dir` apply together: hook 4 ran as uid 1000 in `/tmp`, while the service runs
  as uid 0 in `/`.

### A dollar sign in a hook command belongs to Compose

A hook's `command` is a string in the Compose file, so **Compose interpolates it before the container
ever sees it**. Writing `${REASON:-unset}` there does not read the hook's environment; it reads
Compose's, at the moment the file is parsed, and substitutes the result into the command.
`docker compose config` shows what is really being sent:

```console runnable
$ docker compose config | sed -n '/post_start/,/environment/p'
    post_start:
      - command:
          - sh
          - -c
          - echo "map-form  REASON=unset" >> /hl/log
        environment:
          REASON: from-map
```

The `environment` entry is still there and still correct - but the command now has the word `unset`
baked into it, and no value of `REASON` can change that. Escape the dollar sign as `$$` to leave the
expansion to the container's shell, and `config` keeps it as `$${REASON:-unset}`. This is the same
rule the lesson *Environment and interpolation* covers in full; it is just easier to miss in a hook,
because the symptom is a variable that looks unset no matter what you do.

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

```quiz
id: restart-policy-no-hooks
question: "You want to check whether the Engine's `restart: always` runs a service's hooks, so you `docker kill` the container. Nothing restarts. What went wrong with the test?"
options:
  - text: "The Engine does not restart a container the user stopped or killed, so the policy never fired; the process has to exit on its own for the test to mean anything"
    correct: true
  - text: "`restart: always` is a Compose-only key that the Engine ignores"
    why: "It is a real Engine restart policy - `RestartCount` reaches 3 once the process exits by itself."
  - text: "The kill succeeded, so the policy correctly treated the container as healthy"
    why: "Health has no part in it. The distinction is who stopped the container."
  - text: "Nothing: no restart is the right answer, and it proves the policy runs no hooks"
    why: "It proves nothing about hooks, because no restart happened at all."
explain: "With a command that sleeps and then exits 7, `RestartCount` reaches 3 and the log shows `main-process started` each time with no `post_start ran` beside it: an Engine restart runs no hooks. The same holds for `docker stop` and `docker kill`, which printed nothing - hooks belong to Compose, so never make a hook the only thing that keeps data safe."
```

## Practice

```task
id: boot-order
title: Seed, start, drain
goal: |
  In `~/lab/cid/boot`, run a project with two services sharing a named volume **site**:

  - **seed** (`alpine`) writes `seeded` to `index.html` in the volume and exits 0;
  - **web** (`nginx:alpine`) serves the volume from `/usr/share/nginx/html` on port **8160**, starts only after **seed** has completed successfully, writes `up` to `started.txt` in the volume right after it starts, and writes `draining` to `stopped.txt` in the volume just before Compose stops it.
hints:
  - "`depends_on: {seed: {condition: service_completed_successfully}}`."
  - "`post_start` and `pre_stop`, each a list of hooks with a `command`."
setup: |
  docker compose -p boot down -v >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/boot && mkdir -p /home/learner/lab/cid/boot
checks:
  - name: seed ran to completion and web waits for it
    run: cd /home/learner/lab/cid/boot && docker compose config --format json | jq -r '.services.web.depends_on.seed.condition' && docker inspect boot-seed-1 -f '{{.State.Status}} {{.State.ExitCode}}'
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
    run: cd /home/learner/lab/cid/boot && docker compose restart web >/dev/null 2>&1 && docker compose exec -T web cat /usr/share/nginx/html/stopped.txt
    expect: draining
    within: 20
solution: |
  cd /home/learner/lab/cid/boot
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
  cd ~
```

```mistakes Common mistakes
- **An init service that is not idempotent.** It runs again on every `up` and `start`; a second run must not fail or duplicate work.
- **Preparing startup files in `post_start`.** The main process is already running; use an init service.
- **Relying on `pre_stop` to save data.** It does not run on a crash, `docker stop` or a restart by the Engine's policy.
- **A root-only hook in a non-root service.** Hooks run as the service's user unless the hook sets `user`.
- **`service_started` for a one-shot job.** It only waits for the container to start, not to finish; use `service_completed_successfully`.
```
