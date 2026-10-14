---
id: profiles-and-multiple-files
title: Profiles and multiple Compose files
summary: One application runs in several shapes. Development wants debug tools, production wants restart policies and different ports, CI wants a test runner. Learn profiles for optional services, the automatic `compose.override.yaml`, stacking files with `-f`, and the merge rules that decide what the final configuration looks like.
minutes: 26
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

```console runnable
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

That trap is worth watching happen, because a successful-looking `down` is exactly what hides it:

```sh runnable
cd /home/learner/lab/m08/profiles
docker compose --profile debug up -d            # both services running
docker compose down                             # note: no --profile
docker ps -a --filter label=com.docker.compose.project=profdemo --format '{{.Names}} {{.Status}}'
docker network ls --filter name=profdemo --format '{{.Name}} {{.Driver}}'
docker compose ps -a --format '{{.Service}} {{.State}}'
docker compose --profile debug down             # the fix
```

```console
 Container profdemo-web-1 Stopping
 Container profdemo-web-1 Stopped
 Container profdemo-web-1 Removing
 Container profdemo-web-1 Removed
 Network profdemo_default Removing
 Network profdemo_default Resource is still in use
profdemo-debug-1 Up Less than a second
profdemo_default bridge
debug running
 Container profdemo-debug-1 Stopping
 Container profdemo-debug-1 Stopped
 Container profdemo-debug-1 Removing
 Container profdemo-debug-1 Removed
 Network profdemo_default Removing
 Network profdemo_default Removed
```

`down` removed `web`, then tried to remove the network and said `Resource is still in use` - because
`profdemo-debug-1` is still attached to it. And then it **exited 0**. That is the whole problem:
nothing in the output says "I left a container running", the one line that hints at it is about the
network rather than the container, and a script that checks only the exit status learns nothing at
all.

`docker compose ps -a` does list the survivor as `debug running`, so the project is not hidden from
you - but you have to go and look, and the natural reading of a `down` that exited 0 is that the
project is gone. With `--profile debug`, the same `down` removes the container and then the network
really does go.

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

The merge is easy to describe and easy to get wrong, so look at the result rather than the two
inputs:

```sh runnable
cd /home/learner/lab/m08/override
docker compose config --format json | jq -S '.services.web.environment'
docker compose up -d
docker compose exec web printenv STAGE DEBUG
```

```console
{
  "DEBUG": "1",
  "STAGE": "override"
}
override
1
```

Two different things happened to one map. `DEBUG` did not exist in the base file, so it was added.
`STAGE` existed as `base`, and the later file's single value *replaced* it - `base` is simply gone,
not appended to, not warned about. `printenv` inside the running container confirms the merged file
is what actually ran, which is the point worth trusting: `config` is not a preview of something
Compose might do differently at `up` time, it is the same merged model.

## Stacking files with -f

`-f` names the files explicitly, merged left to right, and then `compose.override.yaml` is **not** loaded:

```sh runnable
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

Both tags are easier to trust once you have seen the unfixed version. Staying in the override
directory, because `compose.override.yaml` being ignored is half of what this demonstrates:

```sh runnable
cd /home/learner/lab/m08/override
cat > compose.prod.yaml <<'EOF'
services:
  web:
    ports: ["8481:80"]
    environment:
      STAGE: prod
EOF
docker compose -f compose.yaml -f compose.prod.yaml config --format json | jq -c '.services.web.ports | map(.published + ":" + (.target|tostring))'
docker compose -f compose.yaml -f compose.prod.yaml config --format json | jq -S '.services.web.environment'
docker compose -f compose.yaml -f compose.prod.yaml up -d
docker compose -f compose.yaml -f compose.prod.yaml ps --format '{{.Ports}}'
for p in 8480 8481; do
  printf '  %s -> %s\n' "$p" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 localhost:$p)"
done
```

```console
["8480:80","8481:80"]
{
  "STAGE": "prod"
}
0.0.0.0:8480->80/tcp, 0.0.0.0:8481->80/tcp, [::]:8480->80/tcp, [::]:8481->80/tcp
  8480 -> 200
  8481 -> 200
```

The base file's `8480:80` is still there and the prod file's `8481:80` is next to it. Both are
really published - two IPv4 mappings, two IPv6 mappings, and both ports answer `200` - so this is
not a quirk of how `config` prints things. A prod file written expecting to *change* the port
instead opens a second one, and the old one stays reachable.

The environment is the other half: it says `prod` and not `override`, which is how you can tell
`compose.override.yaml` was not read. It is sitting in that same directory, and naming files with
`-f` turned it off.

Now with the tags:

```sh runnable
cat > compose.fix.yaml <<'EOF'
services:
  web:
    ports: !override ["8482:80"]
    environment:
      STAGE: !reset null
EOF
docker compose -f compose.yaml -f compose.fix.yaml config --format json | jq -c '.services.web.ports | map(.published + ":" + (.target|tostring))'
docker compose -f compose.yaml -f compose.fix.yaml config --format json | jq -S '.services.web.environment'
docker compose -f compose.yaml -f compose.fix.yaml up -d
docker compose -f compose.yaml -f compose.fix.yaml ps --format '{{.Ports}}'
```

```console
["8482:80"]
null
0.0.0.0:8482->80/tcp, [::]:8482->80/tcp
```

`!override` replaced the whole list: `8480:80` is not in the merged model and not in the published
ports. `!reset null` removed `STAGE`, and since it was the base file's only variable, the service
ends up with `environment: null` - the key is gone entirely rather than set to an empty map or to a
null value. Both tags act at merge time, which is why `config` is the right place to check them.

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
  In `~/lab/m08/profiles`, write the `profdemo` project from this lesson. Start it once without a profile, then again with the `debug` profile.
checks:
  - name: The project knows the debug profile
    run: cd /home/learner/lab/m08/profiles && docker compose config --profiles
    expect: debug
  - name: web and debug are running
    run: docker ps --filter label=com.docker.compose.project=profdemo --format '{{.Label "com.docker.compose.service"}}' | sort | tr '\n' ' '
    expect: debug web
solution: |
  mkdir -p /home/learner/lab/m08/profiles && cd /home/learner/lab/m08/profiles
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
  cd ~
```

```task
id: overdemo
title: The automatic override file
goal: |
  In `~/lab/m08/override`, write `compose.yaml` (project `overdemo`, service `web` from `nginx:alpine` on port **8112**, with `STAGE: base`) and a `compose.override.yaml` that sets `STAGE` to `override`. Start it with a plain `docker compose up -d`.
checks:
  - name: The override won
    run: docker exec overdemo-web-1 printenv STAGE
    expect: override
  - name: Port 8112 is published once
    run: docker port overdemo-web-1 80/tcp | grep -c '^0\.0\.0\.0:8112$'
    expect: "1"
solution: |
  mkdir -p /home/learner/lab/m08/override && cd /home/learner/lab/m08/override
  printf 'name: overdemo\nservices:\n  web:\n    image: nginx:alpine\n    ports: ["8112:80"]\n    environment:\n      STAGE: base\n' > compose.yaml
  printf 'services:\n  web:\n    environment:\n      STAGE: override\n' > compose.override.yaml
  docker compose up -d
  cd ~
```

```exercise
id: prod-layer
title: A production layer
prompt: |
  `~/lab/m08/layers/compose.yaml` is the development setup: `web` on port 8116 with `STAGE: dev`. Write `compose.prod.yaml` so that `docker compose -f compose.yaml -f compose.prod.yaml` gives:

  - `web` with `STAGE: prod`, `restart: always`, and published on **8117 only** (not 8116 as well)
  - an extra service `metrics` from `busybox` running `sleep 1d`, which exists only in this production view

  The checker merges the two files and starts the result.
file: /home/learner/lab/m08/layers/compose.prod.yaml
lang: yaml
starter: |
  services:
    web:
lint:
  - name: Replaces the ports list instead of appending
    match: 'ports: !override'
before: |
  mkdir -p /home/learner/lab/m08/layers && cd /home/learner/lab/m08/layers
  printf 'name: layers\nservices:\n  web:\n    image: nginx:alpine\n    ports: ["8116:80"]\n    environment:\n      STAGE: dev\n' > compose.yaml
  docker compose -f compose.yaml -f compose.prod.yaml down >/dev/null 2>&1; true
checks:
  - name: The merged web service is right
    run: cd /home/learner/lab/m08/layers && docker compose -f compose.yaml -f compose.prod.yaml config --format json | jq -r '.services.web | [.environment.STAGE, .restart, (.ports | map(.published) | join(","))] | join(" ")'
    expect: prod always 8117
  - name: metrics exists only in the production view
    run: cd /home/learner/lab/m08/layers && docker compose -f compose.yaml -f compose.prod.yaml config --services | sort | paste -sd ' '; docker compose config --services | paste -sd ' '
    expect: |-
      metrics web
      web
  - name: The production view starts
    run: cd /home/learner/lab/m08/layers && docker compose -f compose.yaml -f compose.prod.yaml up -d >/dev/null 2>&1; docker exec layers-web-1 printenv STAGE; docker ps --filter label=com.docker.compose.project=layers --format '{{.Label "com.docker.compose.service"}}' | sort | tr '\n' ' '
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
