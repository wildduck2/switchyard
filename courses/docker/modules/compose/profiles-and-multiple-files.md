---
id: profiles-and-multiple-files
title: Profiles and multiple Compose files
summary: One application runs in several shapes. Development wants debug tools, production wants restart policies and different ports, CI wants a test runner. Learn profiles for optional services, the automatic `compose.override.yaml`, stacking files with `-f`, and the merge rules that decide what the final configuration looks like.
minutes: 16
objectives:
  - Mark optional services with `profiles` and enable them with `--profile` or `COMPOSE_PROFILES`
  - Explain how `compose.override.yaml` is merged automatically
  - Stack files with `-f` and predict the merged result
  - Replace instead of append lists with `!override` and remove values with `!reset`
sources:
  - title: Using profiles with Compose
    url: https://docs.docker.com/compose/how-tos/profiles/
  - title: Merge Compose files
    url: https://docs.docker.com/compose/how-tos/multiple-compose-files/merge/
  - title: "Compose file reference: merge"
    url: https://docs.docker.com/reference/compose-file/merge/
resources:
  - title: "Include other Compose files"
    url: https://docs.docker.com/compose/how-tos/multiple-compose-files/include/
    kind: docs
    note: "Split a large application into files owned by different teams, each with its own relative paths."
  - title: "Extend services"
    url: https://docs.docker.com/compose/how-tos/multiple-compose-files/extends/
    kind: docs
    note: "Reuse a service definition from another file as a starting point."
  - title: "Use Compose in production"
    url: https://docs.docker.com/compose/how-tos/production/
    kind: guide
    note: "Docker's advice on a production override file: restart policies, no bind mounts of code, and more."
  - title: "COMPOSE_PROFILES and COMPOSE_FILE"
    url: https://docs.docker.com/compose/how-tos/environment-variables/envvars/
    kind: reference
    note: "Select profiles and files through environment variables, for example in a .env file."
---

## Optional services with profiles

```yaml
name: profdemo
services:
  web:
    image: nginx:alpine
  debug:
    image: busybox
    command: ["sleep", "1d"]
    profiles: [debug]
```

- Services **without** `profiles` always start.
- Services with profiles start only when one of their profiles is **active**: `docker compose --profile debug up -d`, or `COMPOSE_PROFILES=debug`.
- Naming a profiled service directly activates it: `docker compose run --rm debug sh` works without `--profile`.

```console
$ docker compose up -d && docker compose ps --format '{{.Service}}'
web
$ docker compose --profile debug up -d && docker compose ps --format '{{.Service}}'
debug
web
$ docker compose config --profiles
debug
```

Typical profiles: `debug` tools, an `admin` UI, `test` runners, seed jobs.

One trap: `docker compose down` without the profile leaves profiled containers running (and their network in place). Pass the same `--profile` to `down`, or set `COMPOSE_PROFILES` in `.env` so every command sees it.

```quiz
id: profile-start
question: "`web` has no profiles and `debug` has `profiles: [debug]`. What does `docker compose up -d` start?"
options:
  - Both
  - text: Only web
    correct: true
  - Only debug
  - Nothing until a profile is given
explain: Services without profiles are always enabled.
```

## compose.override.yaml

If a file named `compose.override.yaml` sits next to `compose.yaml`, a plain `docker compose` command **merges it in automatically**. Keep the base file production-like, and put development conveniences in the override:

```yaml
# compose.yaml
name: overdemo
services:
  web:
    image: nginx:alpine
    ports: ["8112:80"]
    environment:
      STAGE: base
```

```yaml
# compose.override.yaml
services:
  web:
    environment:
      STAGE: override
      DEBUG: "1"
```

```diagram compose-merge
```

## Stacking files with -f

`-f` names the files explicitly, merged left to right, and then `compose.override.yaml` is **not** loaded:

```sh
docker compose -f compose.yaml -f compose.prod.yaml up -d
docker compose -f compose.yaml -f compose.prod.yaml config    # always check the result
```

The merge rules:

| In the later file | Result |
| --- | --- |
| a single value (`image`, `restart`) | replaces the earlier one |
| a map (`environment`, `labels`) | keys are added or replaced |
| `command`, `entrypoint`, healthcheck `test` | replaced |
| a list (`ports`, `volumes`, `dns`) | **appended**; `ports` and `volumes` entries with the same key are merged |

Appending surprises people with ports: a prod file with `ports: ["80:80"]` adds a second mapping next to the base file's `8112:80`. Two YAML tags fix it:

```yaml
services:
  web:
    ports: !override ["80:80"]     # replace the whole list
    environment:
      DEBUG: !reset null           # remove a key the earlier file set
```

```quiz
id: ports-merge
question: "`compose.yaml` publishes `8112:80`. `compose.prod.yaml` sets `ports: [\"80:80\"]`. What does `-f compose.yaml -f compose.prod.yaml` publish?"
options:
  - Only 80
  - text: Both 8112 and 80
    correct: true
  - Only 8112
  - An error
explain: 'Lists are appended. Use `ports: !override [...]` to replace them.'
```

```command
id: profile-cmd
question: Start the Compose project in the current folder in the background with the `tools` profile enabled.
accept:
  - docker compose --profile tools up -d
  - docker compose --profile=tools up -d
  - COMPOSE_PROFILES=tools docker compose up -d
  - docker compose --profile tools up --detach
pattern: '^(COMPOSE_PROFILES=tools docker compose up (-d|--detach)|docker compose --profile[ =]tools up (-d|--detach))$'
```

```mistakes
- **`down` without the profile**, leaving profiled containers running.
- **Forgetting that `-f` disables the automatic override file.** List it explicitly if you want it.
- **Expecting a later file to replace `ports`.** It appends. Use `!override`.
- **Guessing the merged result.** Run `docker compose config`.
```

## Practice

```task
id: profdemo
title: A debug tool on demand
goal: |
  In `/root/lab/m08/profiles`, write the `profdemo` project from this lesson. Start it once without a profile, then again with the `debug` profile.
checks:
  - name: The project knows the debug profile
    run: cd /root/lab/m08/profiles && docker compose config --profiles
    expect: debug
  - name: web and debug are running
    run: docker ps --filter label=com.docker.compose.project=profdemo --format '{{.Label "com.docker.compose.service"}}' | sort | tr '\n' ' '
    expect: debug web
solution: |
  mkdir -p /root/lab/m08/profiles && cd /root/lab/m08/profiles
  cat > compose.yaml <<'EOF'
  name: profdemo
  services:
    web:
      image: nginx:alpine
    debug:
      image: busybox
      command: ["sleep", "1d"]
      profiles: [debug]
  EOF
  docker compose up -d
  docker compose --profile debug up -d
  cd /root
```

```task
id: overdemo
title: The automatic override file
goal: |
  In `/root/lab/m08/override`, write `compose.yaml` (project `overdemo`, service `web` from `nginx:alpine` on port **8112**, with `STAGE: base`) and a `compose.override.yaml` that sets `STAGE` to `override`. Start it with a plain `docker compose up -d`.
checks:
  - name: The override won
    run: docker exec overdemo-web-1 printenv STAGE
    expect: override
  - name: Port 8112 is published once
    run: docker port overdemo-web-1 80/tcp | grep -c '^0\.0\.0\.0:8112$'
    expect: "1"
solution: |
  mkdir -p /root/lab/m08/override && cd /root/lab/m08/override
  printf 'name: overdemo\nservices:\n  web:\n    image: nginx:alpine\n    ports: ["8112:80"]\n    environment:\n      STAGE: base\n' > compose.yaml
  printf 'services:\n  web:\n    environment:\n      STAGE: override\n' > compose.override.yaml
  docker compose up -d
  cd /root
```

```exercise
id: prod-layer
title: A production layer
prompt: |
  `/root/lab/m08/layers/compose.yaml` is the development setup: `web` on port 8116 with `STAGE: dev`. Write `compose.prod.yaml` so that `docker compose -f compose.yaml -f compose.prod.yaml` gives:

  - `web` with `STAGE: prod`, `restart: always`, and published on **8117 only** (not 8116 as well)
  - an extra service `metrics` from `busybox` running `sleep 1d`, which exists only in this production view

  The checker merges the two files and starts the result.
file: /root/lab/m08/layers/compose.prod.yaml
lang: yaml
starter: |
  services:
    web:
lint:
  - name: Replaces the ports list instead of appending
    match: 'ports: !override'
before: |
  mkdir -p /root/lab/m08/layers && cd /root/lab/m08/layers
  printf 'name: layers\nservices:\n  web:\n    image: nginx:alpine\n    ports: ["8116:80"]\n    environment:\n      STAGE: dev\n' > compose.yaml
  docker compose -f compose.yaml -f compose.prod.yaml down >/dev/null 2>&1; true
checks:
  - name: The merged web service is right
    run: cd /root/lab/m08/layers && docker compose -f compose.yaml -f compose.prod.yaml config --format json | jq -r '.services.web | [.environment.STAGE, .restart, (.ports | map(.published) | join(","))] | join(" ")'
    expect: prod always 8117
  - name: metrics exists only in the production view
    run: cd /root/lab/m08/layers && docker compose -f compose.yaml -f compose.prod.yaml config --services | sort | paste -sd ' '; docker compose config --services | paste -sd ' '
    expect: |-
      metrics web
      web
  - name: The production view starts
    run: cd /root/lab/m08/layers && docker compose -f compose.yaml -f compose.prod.yaml up -d >/dev/null 2>&1; docker exec layers-web-1 printenv STAGE; docker ps --filter label=com.docker.compose.project=layers --format '{{.Label "com.docker.compose.service"}}' | sort | tr '\n' ' '
    expect: |-
      prod
      metrics web
solution: |
  services:
    web:
      restart: always
      ports: !override ["8117:80"]
      environment:
        STAGE: prod
    metrics:
      image: busybox
      command: ["sleep", "1d"]
```
