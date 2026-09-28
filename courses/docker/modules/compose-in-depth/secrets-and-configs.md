---
id: secrets-and-configs
title: Secrets and configs
summary: "Environment variables are the usual way to hand a password to a container, and the worst: `docker inspect` shows them, child processes inherit them, and crash reports print them. Compose can deliver secrets and configuration as files instead. Learn where they come from, where they land, which options apply to which kind, and the `_FILE` convention that lets images read them."
minutes: 16
objectives:
  - Explain why secrets in environment variables leak, and deliver them as files instead
  - Define secrets and configs from files, environment variables and inline content
  - Set a secret's or config's path, owner and mode, and know when those options apply
  - Pass a secret to an image through the `_FILE` convention
sources:
  - title: Manage secrets securely in Docker Compose
    url: https://docs.docker.com/compose/how-tos/use-secrets/
  - title: "Compose file reference: secrets"
    url: https://docs.docker.com/reference/compose-file/secrets/
  - title: "Compose file reference: configs"
    url: https://docs.docker.com/reference/compose-file/configs/
  - title: "Services: secrets and configs"
    url: https://docs.docker.com/reference/compose-file/services/#secrets
resources:
  - title: "postgres image: Docker secrets"
    url: https://hub.docker.com/_/postgres#docker-secrets
    kind: docs
    note: "The _FILE variables official images read, such as POSTGRES_PASSWORD_FILE."
  - title: "OWASP: Secrets Management Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Secrets_Management_Cheat_Sheet.html
    kind: article
    note: "Why environment variables are a weak place for secrets, and what to use at scale."
---

## Why not environment variables

A password in `environment:` works, and it leaks:

- `docker inspect` prints it to anyone who can talk to the Engine.
- Every process the container starts inherits it, including ones that write their environment to logs or error reports.
- It ends up in shell history, CI logs and `docker compose config` output.

A **secret** is a file instead. Compose puts it at `/run/secrets/<name>` in the containers that ask for it, and nowhere else. Only processes that open the file read it, and it never appears in the container's configuration.

## Secrets

A project declares its secrets at the top level, each from a file or from an environment variable of the shell running Compose. A service lists the ones it may read:

```sh
mkdir -p /root/lab/cid/sec && cd /root/lab/cid/sec
printf 's3cret-pw' > db_password.txt
export API_TOKEN=tok-123
cat > compose.yaml <<'EOF'
services:
  app:
    image: alpine
    command: sleep 1d
    user: "1000"
    secrets:
      - db_password                 # short form: /run/secrets/db_password
      - source: api_token           # long form
        target: token               # /run/secrets/token
        uid: "1000"
        mode: 0400
secrets:
  db_password:
    file: ./db_password.txt
  api_token:
    environment: API_TOKEN
EOF
docker compose up -d
docker compose exec app ls -ln /run/secrets
docker inspect sec-app-1 -f '{{json .Config.Env}}'
```

```console
-rw-r--r--    1 0        0                9 Sep 28 03:18 db_password
-r--------    1 1000     0                7 Sep 28 03:18 token
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
```

Neither value is in the configuration. The two files differ, though, because Compose delivers the two kinds differently:

- **From `file:`, a bind mount.** The container sees the host file itself, with the host's owner and mode; `uid`, `gid` and `mode` are ignored. A host file with mode `600` owned by root is unreadable to a container running as user 1000: `Permission denied`.
- **From `environment:`, a copy.** Compose writes the value into the container when it creates it, and applies `uid`, `gid` and `mode`.

```diagram compose-secret-delivery
A file secret is bind mounted as it is; an environment secret or inline config is copied in with the owner and mode you set.
```

Because a copied secret is written at creation, changing its value does not update a running container, and `docker compose up -d` does not see a change it would have to act on. Recreate it with `docker compose up -d --force-recreate app`.

## The _FILE convention

An application must read the file. Many official images accept any of their password variables with `_FILE` appended, holding a path instead of a value:

```yaml
services:
  db:
    image: postgres:17-alpine
    environment:
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
    secrets: [db_password]
secrets:
  db_password:
    file: ./db_password.txt
```

The variable is harmless to print; the password is only in the file. For your own images, read the file at startup the same way, or support both forms as the official images do.

```quiz
id: secret-perms
question: "`db_password.txt` on the host is mode 600, owned by root. The service runs as user 999 and lists the secret from `file: ./db_password.txt` with `mode: 0444`. What happens when it reads /run/secrets/db_password?"
options:
  - text: "Permission denied: a file secret is bind mounted with the host file's owner and mode, and `mode` is ignored"
    correct: true
  - text: "It reads it, because mode 0444 makes it readable by everyone"
    why: Compose only applies mode to secrets it copies in, from environment variables; a file secret is the host file itself.
  - text: "Compose refuses to start the service"
    why: Compose starts it; the error only appears when the process opens the file.
explain: "Make the host file readable to the container's user, or use an environment-sourced secret, whose owner and mode Compose sets."
```

## Configs

**Configs** work the same way for non-secret files a service needs, such as a web server's configuration, and add a third source: `content`, written inline and interpolated like the rest of the file. They land at `/<name>` unless `target` says otherwise:

```yaml
services:
  web:
    image: nginx:alpine
    ports: ["8130:80"]
    configs:
      - source: site
        target: /etc/nginx/conf.d/default.conf
configs:
  site:
    content: |
      server {
        listen 80;
        location / { return 200 "hello from ${STAGE:-dev}\n"; }
      }
```

`content` is interpolated, so a literal `$`, such as an nginx variable, is written `$$`: `$$host`. Like secrets, a config from `file:` is bind mounted as it is, while `content` and `environment` are copied in with the default mode `0444` or the one you set. Either way, recreate the container after a change: a copy is only written at creation, and a single-file bind mount keeps showing the old file when an editor saves by replacing it.

Top-level `secrets` and `configs` can also be `external: true`, which in Swarm names objects created with `docker secret create`; the swarm modules use those.

```command
id: recreate-one
question: "You changed the value of an environment-sourced secret used by service `app`. Recreate only that service's container, even though Compose sees no change in the service."
accept:
  - docker compose up -d --force-recreate app
  - docker compose up --force-recreate -d app
  - docker compose up --detach --force-recreate app
  - docker compose up --force-recreate --detach app
pattern: '^docker compose up ((-d|--detach|--force-recreate) ){2}app$'
placeholder: docker compose …
```

## Practice

```task
id: db-secret
title: A database password as a file
goal: |
  In `/root/lab/cid/vault`, run a project with service **db** from `postgres:17-alpine`. Its password must come from a secret named **db_password**, read from the file `/root/lab/cid/vault/db_password.txt` (already written), through `POSTGRES_PASSWORD_FILE`. The password must not appear in the container's environment.
hints:
  - "`secrets: [db_password]` on the service, and a top-level `secrets:` entry with `file:`."
  - "`POSTGRES_PASSWORD_FILE: /run/secrets/db_password`."
setup: |
  docker compose -p vault down -v >/dev/null 2>&1
  rm -rf /root/lab/cid/vault && mkdir -p /root/lab/cid/vault
  printf 'Tr0ub4dor-3' > /root/lab/cid/vault/db_password.txt
checks:
  - name: db reads the password from /run/secrets/db_password
    run: docker exec vault-db-1 printenv POSTGRES_PASSWORD_FILE; docker exec vault-db-1 cat /run/secrets/db_password; echo
    expect: |-
      /run/secrets/db_password
      Tr0ub4dor-3
  - name: The password is not in the container's environment
    run: docker inspect vault-db-1 -f '{{json .Config.Env}}' | grep -c 'Tr0ub4dor' || true
    expect: "0"
  - name: The database accepts the password over TCP
    run: docker exec -e PGPASSWORD=Tr0ub4dor-3 vault-db-1 psql -h 127.0.0.1 -U postgres -tAc 'select 42'
    expect: "42"
    within: 60
solution: |
  cd /root/lab/cid/vault
  cat > compose.yaml <<'EOF'
  name: vault
  services:
    db:
      image: postgres:17-alpine
      environment:
        POSTGRES_PASSWORD_FILE: /run/secrets/db_password
      secrets: [db_password]
  secrets:
    db_password:
      file: ./db_password.txt
  EOF
  docker compose up -d
  cd /root
```

```task
id: inline-config
title: A configuration written inline
goal: |
  In `/root/lab/cid/greet`, run service **web** from `nginx:alpine` publishing port **8131**. Give it `/etc/nginx/conf.d/default.conf` from a config named **site** written inline with `content:`, so that every request gets `hello from ` followed by the value of the variable `STAGE`, which `/root/lab/cid/greet/.env` sets to `staging`, and a newline.
hints:
  - "`location / { return 200 \"hello from ${STAGE}\\n\"; }` inside a `server` block listening on 80."
  - "`content:` is interpolated from `.env` like the rest of the file."
setup: |
  docker compose -p greet down >/dev/null 2>&1
  rm -rf /root/lab/cid/greet && mkdir -p /root/lab/cid/greet
  echo 'STAGE=staging' > /root/lab/cid/greet/.env
checks:
  - name: web answers with the stage
    run: curl -s --max-time 3 localhost:8131
    expect: hello from staging
    within: 20
  - name: The configuration comes from a config named site
    run: cd /root/lab/cid/greet && docker compose config --format json | jq -r '.services.web.configs[0].source, .services.web.configs[0].target, (.configs.site.content | test("STAGE|staging"))'
    expect: |-
      site
      /etc/nginx/conf.d/default.conf
      true
solution: |
  cd /root/lab/cid/greet
  cat > compose.yaml <<'EOF'
  name: greet
  services:
    web:
      image: nginx:alpine
      ports: ["8131:80"]
      configs:
        - source: site
          target: /etc/nginx/conf.d/default.conf
  configs:
    site:
      content: |
        server {
          listen 80;
          location / { return 200 "hello from ${STAGE}\n"; }
        }
  EOF
  docker compose up -d
  cd /root
```

```mistakes Common mistakes
- **Secrets in `environment:`.** `docker inspect`, child processes and logs all see them. Use a secret and a `_FILE` variable.
- **Setting `mode` on a file secret.** It is a bind mount of the host file; fix the host file's permissions instead.
- **Expecting `up -d` to pick up a changed secret.** Copied secrets are written at creation; use `--force-recreate`.
- **Committing the secret file.** Keep `db_password.txt` out of the repository, for example with `.gitignore`, and create it on each machine.
```
