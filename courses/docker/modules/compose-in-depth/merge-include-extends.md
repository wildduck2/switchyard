---
id: merge-include-extends
title: Merging, include and extends
summary: "A large application outgrows one Compose file. Learn the four rules Compose uses to merge files, so you can predict the result instead of guessing, then split a project two ways: `include` pulls in another team's whole file with its own relative paths, and `extends` reuses one service definition as the start of another."
minutes: 27
objectives:
  - Predict how Compose merges scalars, mappings, sequences and unique resources across files
  - Split a project into files with `include`, each resolving its own relative paths and `.env`
  - Reuse a service definition from the same or another file with `extends`
  - Choose between `-f`, `include` and `extends` for a given job
sources:
  - title: "Compose file reference: merge"
    url: https://docs.docker.com/reference/compose-file/merge/
  - title: Include
    url: https://docs.docker.com/compose/how-tos/multiple-compose-files/include/
  - title: Extend your Compose file
    url: https://docs.docker.com/compose/how-tos/multiple-compose-files/extends/
  - title: "Compose file reference: include"
    url: https://docs.docker.com/reference/compose-file/include/
resources:
  - title: "Compose file reference: extends"
    url: https://docs.docker.com/reference/compose-file/services/#extends
    kind: reference
    note: "What extends copies, how it resolves paths, and the long form with file and service."
  - title: "docker compose config"
    url: https://docs.docker.com/reference/cli/docker/compose/config/
    kind: reference
    note: "Print the merged, interpolated model, with --services, --format json and --no-interpolate."
  - title: "Improve Docker Compose modularity with include (Docker blog)"
    url: https://www.docker.com/blog/improve-docker-compose-modularity-with-include/
    kind: article
    note: "Why include was added and how it keeps each team's file working on its own."
---

## Four merge rules

The [[compose]] module stacked files with `-f` and used `!override` and `!reset`. What Compose does with each attribute follows from its type, and there are only four cases:

```diagram compose-merge-rules
Each attribute merges according to its kind; `docker compose config` shows the result.
```

Two files show all four:

```sh
mkdir -p /root/lab/cid/merge && cd /root/lab/cid/merge
cat > compose.yaml <<'EOF'
services:
  web:
    image: nginx:alpine
    command: ["nginx", "-g", "daemon off;"]
    ports: ["8080:80"]
    environment:
      MODE: dev
      DEBUG: "1"
    volumes:
      - ./html:/usr/share/nginx/html
      - logs:/var/log/nginx
volumes:
  logs:
EOF
cat > compose.prod.yaml <<'EOF'
services:
  web:
    command: ["nginx", "-g", "daemon off; worker_processes 2;"]
    ports: ["80:80"]
    environment:
      MODE: prod
    volumes:
      - ./dist:/usr/share/nginx/html
EOF
docker compose -f compose.yaml -f compose.prod.yaml config
```

```console
services:
  web:
    command:
      - nginx
      - -g
      - daemon off; worker_processes 2;
    environment:
      DEBUG: "1"
      MODE: prod
    image: nginx:alpine
    ports:
      - target: 80
        published: "8080"
      - target: 80
        published: "80"
    volumes:
      - source: /root/lab/cid/merge/dist
        target: /usr/share/nginx/html
      - source: logs
        target: /var/log/nginx
```

(Shortened: the real output lists every field Compose fills in.) Reading it rule by rule:

- **`command` was replaced.** So are `entrypoint` and `healthcheck.test`, and every scalar such as `image` or `restart`. Appending arguments to a command would make no sense.
- **`environment` was merged by key:** `MODE` changed, `DEBUG` stayed. Every mapping merges this way, including `labels`, `healthcheck` and `deploy`, and so do `environment` and `labels` written as lists, which Compose reads as mappings.
- **`ports` gained an entry.** Sequences are appended: `expose`, `dns` and `extra_hosts` work the same way. An entry already present is not added twice.
- **`volumes` were merged by target.** The second file's `./dist` replaced `./html` because both mount at `/usr/share/nginx/html`; `logs` stayed. `secrets` and `configs` also merge by target, and `ports` by their address, published port, target port and protocol.

When a rule gives the wrong answer, the tags from the [[compose]] module change it: `!override` replaces the whole attribute, `!reset` removes it. `docker compose config` is the way to check: it prints exactly what `up` would run.

```quiz
id: merge-predict
question: "compose.yaml gives web `ports: [\"8080:80\"]` and `environment: {MODE: dev, DEBUG: \"1\"}`. compose.prod.yaml gives it `ports: [\"80:80\"]` and `environment: {MODE: prod}`. What does `-f compose.yaml -f compose.prod.yaml` produce?"
options:
  - text: "Ports 8080 and 80; MODE=prod and DEBUG=1"
    correct: true
  - text: "Port 80 only; MODE=prod only"
    why: That is what `!override` on both attributes would give. Without it, sequences append and mappings merge by key.
  - text: "Port 80 only; MODE=prod and DEBUG=1"
    why: environment is right, but ports is a sequence, so the second file's entry is added to the first.
  - text: "Ports 8080 and 80; MODE=prod only"
    why: ports is right, but environment is a mapping, so DEBUG survives.
explain: "Sequences append and mappings merge by key. Only command, entrypoint and healthcheck.test are replaced whole."
```

## include: another team's file, whole

Stacking with `-f` has a weakness: every relative path is resolved against the first file's directory, so a file written for its own folder breaks when it is merged from somewhere else. `include` fixes that. Each included file is loaded as a Compose application of its own, with its own directory for relative paths and its own `.env`, and its services, networks and volumes then join the project:

```sh
mkdir -p /root/lab/cid/inc/db && cd /root/lab/cid/inc
cat > db/compose.yaml <<'EOF'
services:
  db:
    image: postgres:17-alpine
    environment:
      POSTGRES_PASSWORD: ${DB_PASSWORD}
    volumes:
      - ./init:/docker-entrypoint-initdb.d
EOF
echo DB_PASSWORD=from-db-folder > db/.env
cat > compose.yaml <<'EOF'
include:
  - db/compose.yaml
services:
  app:
    image: alpine
    command: sleep 1d
    depends_on: [db]
EOF
docker compose config --format json | jq -c '.services.db | {environment, source: .volumes[0].source}'
```

```console
{"environment":{"POSTGRES_PASSWORD":"from-db-folder"},"source":"/root/lab/cid/inc/db/init"}
```

`./init` resolved against `db/`, and `DB_PASSWORD` came from `db/.env`, not the project's. The team that owns `db/` can keep running its file on its own, and `app` can depend on `db` as if it were local. Included files may include others in turn.

The long form sets the paths explicitly:

```yaml
include:
  - path: db/compose.yaml
    env_file: prod.env              # instead of db/.env
    project_directory: .            # resolve relative paths from here instead
  - path: [cache/compose.yaml, cache/compose.local.yaml]   # merged with -f rules first
```

A list under `path` is the documented way to change an included service: the files are merged by the rules above before the result joins the project. Compose's documentation says that defining the same service again in the including file is a conflict. Versions have differed on whether they reject it or merge it, so do not rely on either.

### Why include exists, shown rather than asserted

That `-f` resolves every relative path against the **first** file's directory is the whole reason
`include` exists, and it takes two directories to see. Each gets its own `index.html` and its own
`.env`:

```sh
mkdir -p /root/lab/cid/merge/child/html /root/lab/cid/merge/html && cd /root/lab/cid/merge
printf 'PARENT html\n' > html/index.html
printf 'CHILD html\n'  > child/html/index.html
printf 'PORT=8520\n' > .env
printf 'PORT=8521\n' > child/.env
```

`child/compose.yaml` mounts `./html` and publishes `${PORT}`, written to work from its own folder.
Stack it with `-f` and ask Compose what it resolved:

```console
$ docker compose -f compose.yaml -f child/compose.yaml config --format json | jq -r '.services.api.volumes[0].source'
/root/lab/cid/merge/html
$ curl -s localhost:8520
PARENT html
```

The child asked for `./html` and got the **parent's** `html`. Nothing failed and nothing warned: it
served the wrong bytes. That is the failure mode to remember, because a path resolved against the
wrong directory is not an error, it is wrong content.

Through `include`, the same file keeps its own directory, and the including file keeps its own:

```console
$ docker compose config --format json | jq -r '.services.api.volumes[0].source'
/root/lab/cid/merge/child/html
$ curl -s localhost:8520
CHILD html
$ curl -s localhost:8522
PARENT html
```

### The included file's .env is read, but it does not win

The directory half of that promise holds exactly. The `.env` half is narrower than it sounds. The
child publishes `${PORT}`, the parent's `.env` says 8520 and the child's says 8521:

```console
$ docker compose config --format json | jq -r '.services.api.ports[0].published'
8520
```

The including project's value wins. Remove the parent's `.env` and the child's turns out to be read
after all:

```console
$ rm .env && docker compose config --format json | jq -r '.services.api.ports[0].published'
8521
```

So the included file's `.env` is not ignored - it fills in the keys the including project does not
define. Naming it explicitly does not change that order either, which is the part most likely to
surprise you:

```console
$ cat compose.yaml
name: merge
include:
  - path: child/compose.yaml
    env_file: child/.env
$ docker compose config --format json | jq -r '.services.api.ports[0].published'
8520
```

Write an included file so that it works on its own, and treat any variable the including project
also defines as the including project's to set.

### Redefining an included service, on this version

The warning above stands for other versions. On Compose 5.5.1 the answer is measurable, and it
merges by the four rules at the top of this lesson rather than rejecting:

```console
$ docker compose config --format json | jq -c '.services.api | {image, env: .environment, published: .ports[0].published, source: .volumes[0].source}'
{"image":"nginx:alpine","env":{"ADDED_BY_PARENT":"yes"},"published":"8520","source":"/root/lab/cid/merge/child/html"}
```

`docker compose config` exits 0, and the child's `image`, `ports` and `volumes` all survive with the
including file's `environment` added on top. Knowing what this version does is worth having; relying
on it is still what the warning is about.

## extends: one service as a template

`extends` works on a single service. It copies another service's definition, from the same file or another one, and applies the local attributes on top with the same merge rules:

```sh
mkdir -p /root/lab/cid/ext/common && cd /root/lab/cid/ext
cat > common/worker.yaml <<'EOF'
services:
  worker:
    image: python:3.13-alpine
    command: python -m worker
    environment:
      QUEUE: default
      LOG_LEVEL: info
    volumes:
      - ./src:/app
    restart: unless-stopped
EOF
cat > compose.yaml <<'EOF'
services:
  mail:
    extends:
      file: common/worker.yaml
      service: worker
    environment:
      QUEUE: mail
  debug-mail:
    extends: mail
    environment:
      LOG_LEVEL: debug
EOF
docker compose config --format json | jq -c '.services | map_values({environment, source: .volumes[0].source})'
```

```console
{"debug-mail":{"environment":{"LOG_LEVEL":"debug","QUEUE":"mail"},"source":"/root/lab/cid/ext/common/src"},"mail":{"environment":{"LOG_LEVEL":"info","QUEUE":"mail"},"source":"/root/lab/cid/ext/common/src"}}
```

Three things to notice:

- `extends: mail` is the short form, for a service in the same file, and extending an extended service works.
- Relative paths come from the file that defines them: `./src` is `common/src`.
- Only the service is copied, but its relationships travel with it, which the next section measures.

### What extends carries that you may not expect

`depends_on`, `links` and `volumes_from` are all copied onto the extending service, so the
extending project must define whatever they name. All three fail the same way when it does not,
and `links` and `volumes_from` are both reported as a *depends*, which is the detail that makes
the error hard to recognise:

```console
$ docker compose config          # the base has links: [helper]; this project has no helper
service "child" depends on undefined service "helper": invalid compose project
$ docker compose config          # the base has volumes_from: [datavol] instead
service "child" depends on undefined service "datavol": invalid compose project
```

Define the service it names and the copy is plain:

```console
$ docker compose config --format json | jq -c '.services.child | {depends_on}'
{"depends_on":{"helper":{"condition":"service_started","required":true}}}
```

So `extends` is not only "the attributes of one service". Treat a base service's dependencies as
part of what you are copying, and keep template services free of them if the template is meant to
be used anywhere.

```diagram compose-include-extends
-f merges whole files, include adds another application, extends copies one service.
```

```quiz
id: pick-mechanism
question: "The payments team keeps `payments/compose.yaml` with relative bind mounts and its own `.env`, and runs it on its own. The shop project must run it together with its own services, unchanged. Which fits?"
options:
  - text: "`include: [payments/compose.yaml]` in the shop's compose.yaml"
    correct: true
  - text: "`docker compose -f compose.yaml -f payments/compose.yaml up`"
    why: "With -f, relative paths resolve against the first file's directory and only that directory's .env is read, so the payments file's paths and variables break."
  - text: "`extends` for each payments service"
    why: extends copies services one at a time and leaves out their networks, volumes and dependencies.
explain: include loads the file as an application of its own, so its relative paths keep working. Its `.env` is read too, but only fills in variables the including project does not define.
```

```command
id: config-merged
question: "Print the configuration Compose would run when `compose.yaml` and `compose.ci.yaml` are stacked, in that order."
accept:
  - docker compose -f compose.yaml -f compose.ci.yaml config
  - docker compose --file compose.yaml --file compose.ci.yaml config
pattern: '^docker compose (-f|--file) compose\.yaml (-f|--file) compose\.ci\.yaml config$'
placeholder: docker compose …
```

## Practice

```task
id: include-payments
title: Give payments its own file
goal: |
  `/root/lab/cid/shop/compose.yaml` defines **web** and **payments** in one file. Move **payments** into `/root/lab/cid/shop/payments/compose.yaml` and include that file from the shop's `compose.yaml`. In its own file, payments must serve `./html` (the `payments/html` folder, relative to its file) and publish port `${PAYMENTS_PORT}`, which `payments/.env` already sets to 8121. Start the project.
hints:
  - "The included file resolves `./html` against its own folder, and reads `payments/.env`."
  - "Check with `docker compose config` before `up`."
setup: |
  docker compose -p shop down >/dev/null 2>&1
  rm -rf /root/lab/cid/shop && mkdir -p /root/lab/cid/shop/web /root/lab/cid/shop/payments/html
  echo 'shop front' > /root/lab/cid/shop/web/index.html
  echo 'payments desk' > /root/lab/cid/shop/payments/html/index.html
  echo 'PAYMENTS_PORT=8121' > /root/lab/cid/shop/payments/.env
  cat > /root/lab/cid/shop/compose.yaml <<'EOF'
  name: shop
  services:
    web:
      image: nginx:alpine
      ports: ["8120:80"]
      volumes: [./web:/usr/share/nginx/html:ro]
    payments:
      image: nginx:alpine
      ports: ["8121:80"]
      volumes: [./payments/html:/usr/share/nginx/html:ro]
  EOF
checks:
  - name: The shop's compose.yaml includes payments/compose.yaml and no longer defines payments
    run: cd /root/lab/cid/shop && grep -A2 '^include:' compose.yaml | grep -q 'payments/compose.yaml' && ! grep -Eq '^ +payments:' compose.yaml && echo split
    expect: split
  - name: payments/compose.yaml defines payments on its own, from ./html and ${PAYMENTS_PORT}
    run: cd /root/lab/cid/shop/payments && [ "$(docker compose config --services)" = payments ] && grep -q 'PAYMENTS_PORT' compose.yaml && grep -q '\./html' compose.yaml && echo own
    expect: own
  - name: The project has web and payments, with payments' paths resolved in its folder
    run: cd /root/lab/cid/shop && docker compose config --services | sort | paste -sd ' '; docker compose config --format json | jq -r '.services.payments.volumes[0].source, .services.payments.ports[0].published'
    expect: |-
      payments web
      /root/lab/cid/shop/payments/html
      8121
  - name: Both answer
    run: curl -s --max-time 3 localhost:8120; curl -s --max-time 3 localhost:8121
    expect: |-
      shop front
      payments desk
    within: 20
solution: |
  cd /root/lab/cid/shop
  cat > payments/compose.yaml <<'EOF'
  services:
    payments:
      image: nginx:alpine
      ports: ["${PAYMENTS_PORT}:80"]
      volumes: [./html:/usr/share/nginx/html:ro]
  EOF
  cat > compose.yaml <<'EOF'
  name: shop
  include:
    - payments/compose.yaml
  services:
    web:
      image: nginx:alpine
      ports: ["8120:80"]
      volumes: [./web:/usr/share/nginx/html:ro]
  EOF
  docker compose up -d
  cd /root
```

```task
id: extend-workers
title: Two workers from one template
goal: |
  `/root/lab/cid/jobs/common/worker.yaml` defines a **worker** service. In `/root/lab/cid/jobs/compose.yaml`, define **mail** and **reports**, both extending that worker, with `QUEUE` set to `mail` and `reports`. reports also sets `LOG_LEVEL` to `debug`. Start the project.
hints:
  - "`extends: {file: common/worker.yaml, service: worker}`, then only what differs."
setup: |
  docker compose -p jobs down >/dev/null 2>&1
  rm -rf /root/lab/cid/jobs && mkdir -p /root/lab/cid/jobs/common/scripts
  cat > /root/lab/cid/jobs/common/worker.yaml <<'EOF'
  services:
    worker:
      image: alpine
      command: sleep 1d
      environment:
        QUEUE: default
        LOG_LEVEL: info
      volumes:
        - ./scripts:/scripts:ro
      restart: unless-stopped
  EOF
checks:
  - name: mail and reports both extend worker
    run: cd /root/lab/cid/jobs && [ "$(grep -c 'extends:' compose.yaml)" -ge 2 ] && echo extends
    expect: extends
  - name: Each has its queue and log level, and the template's mount
    run: cd /root/lab/cid/jobs && docker compose config --format json | jq -r '.services | to_entries[] | "\(.key) \(.value.environment.QUEUE) \(.value.environment.LOG_LEVEL) \(.value.volumes[0].source)"' | sort
    expect: |-
      mail mail info /root/lab/cid/jobs/common/scripts
      reports reports debug /root/lab/cid/jobs/common/scripts
  - name: Both run with the template's restart policy
    run: docker ps --filter label=com.docker.compose.project=jobs --format '{{.Label "com.docker.compose.service"}}' | sort | paste -sd ' '; docker inspect jobs-mail-1 -f '{{.HostConfig.RestartPolicy.Name}}'
    expect: |-
      mail reports
      unless-stopped
solution: |
  cd /root/lab/cid/jobs
  cat > compose.yaml <<'EOF'
  name: jobs
  services:
    mail:
      extends: {file: common/worker.yaml, service: worker}
      environment:
        QUEUE: mail
    reports:
      extends: {file: common/worker.yaml, service: worker}
      environment:
        QUEUE: reports
        LOG_LEVEL: debug
  EOF
  docker compose up -d
  cd /root
```

```mistakes Common mistakes
- **Expecting a second file's list to replace the first.** Sequences append; use `!override` when you mean replace.
- **Stacking another folder's file with `-f`.** Its relative paths and `.env` are resolved from the first file's folder. Use `include`.
- **Expecting `extends` to bring dependencies along.** It copies one service; the services it depends on must exist in the project.
- **Reading the YAML to find out what runs.** Run `docker compose config`; it applies every merge, include and interpolation.
```
