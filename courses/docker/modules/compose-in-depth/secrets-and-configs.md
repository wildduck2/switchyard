---
id: secrets-and-configs
title: Secrets and configs
summary: "Environment variables are the usual way to hand a password to a container, and the worst: `docker inspect` shows them, child processes inherit them, and crash reports print them. Compose can deliver secrets and configuration as files instead. Learn where they come from, where they land, which options apply to which kind, and the `_FILE` convention that lets images read them."
minutes: 27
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

```sh runnable
mkdir -p /home/learner/lab/cid/sec && cd /home/learner/lab/cid/sec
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
-rw-r--r--    1 1000     1000             9 Sep 28 03:18 db_password
-r--------    1 1000     0                7 Sep 28 03:18 token
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
```

Neither value is in the configuration. The two files differ, though, because Compose delivers the two kinds differently:

- **From `file:`, a bind mount.** The container sees the host file itself, with the host's owner and mode; `uid`, `gid` and `mode` are ignored. A host file with mode `600` owned by root is unreadable to a container running as user 1000: `Permission denied`.
- **From `environment:`, a copy.** Compose writes the value into the container when it creates it, and applies `uid`, `gid` and `mode`.

```diagram compose-secret-delivery
A file secret is bind mounted as it is; an environment secret or inline config is copied in with the owner and mode you set.
```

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

### Measured: `uid` and `mode` on a file secret

That first bullet is the one that catches people, so here it is on the nodes with the options set as
generously as possible. `db_password.txt` is mode `600` and belongs to the learner, uid 1000, who wrote it; the service
runs as user 999, and the secret asks for `uid: "999"` and `mode: 0444`:

```sh runnable
cd /home/learner/lab/cid/sec
printf 'file-secret-val\n' > db_password.txt
chmod 600 db_password.txt
cat > compose.yaml <<'EOF'
name: sec
services:
  app:
    image: alpine
    command: sleep 1d
    user: "999"
    secrets:
      - source: db_password
        uid: "999"
        mode: 0444
secrets:
  db_password:
    file: ./db_password.txt
EOF
docker compose up -d
docker compose exec app ls -ln /run/secrets
docker compose exec app cat /run/secrets/db_password
docker compose exec app sh -c "awk '\$5 ~ /run.secrets/ {print \$1, \$4, \"->\", \$5}' /proc/self/mountinfo"
```

```console
total 4
-rw-------    1 1000     1000            16 Oct  7 10:54 db_password
cat: can't open '/run/secrets/db_password': Permission denied
562 /home/learner/lab/cid/sec/db_password.txt -> /run/secrets/db_password
```

Neither option arrived. `ls -ln` prints owner and group numerically, and both are `1000`, the learner's, with
mode `-rw-------`, which is the host file's `600` and not the `0444` that was asked for. `cat`
therefore fails as user 999, and the quiz above is not a rule to memorise but a consequence.

The last line is that consequence. Each line of `/proc/self/mountinfo` describes one mount in the
container's own namespace: `562` is the mount id, field 4 is the source *on the node*, and field 5
is where it appears inside. So `/run/secrets/db_password` is not a file Compose wrote - it is the
node's own file, mounted. A mount carries an inode, an inode carries exactly one owner and one
mode, and there is nowhere for `uid` or `mode` to go. Compose accepts both keys without complaint
and they do nothing.

To make a file secret readable, change the file: `sudo chown 999 db_password.txt` on the node, or give
it a mode the container's user can read. To have Compose apply owner and mode, the value has to come
from `environment:`, which it copies rather than mounts.

Because a copied secret is written at creation, changing its value does not update a running container, and `docker compose up -d` does not see a change it would have to act on. Recreate it with `docker compose up -d --force-recreate app`.

Compose says as much itself. With an environment-sourced secret in place, change the variable and
run a plain `up -d`:

```sh runnable
docker compose exec app sh -c 'cat /run/secrets/token; echo'
export API_TOKEN=CHANGED-value
docker compose up -d
docker compose exec app sh -c 'cat /run/secrets/token; echo'
docker compose up -d --force-recreate app
docker compose exec app sh -c 'cat /run/secrets/token; echo'
```

```console
env-secret-val
 Container sec-app-1 Running
env-secret-val
 Container sec-app-1 Recreate
 Container sec-app-1 Recreated
 Container sec-app-1 Starting
 Container sec-app-1 Started
CHANGED-value
```

`Running` is the word that matters: Compose looked at the service, found nothing to do, and left the
container alone. It compares the service's *configuration* - image, command, ports, which secrets
the service names - and none of that changed. The secret's value was never part of the comparison;
it was copied into the container when the container was created. `--force-recreate` skips the
comparison, and `Recreate / Recreated / Starting / Started` is the container being replaced, which
is what copies the new value in.

(`cat` is wrapped in `sh -c '...; echo'` because the value has no trailing newline. An
environment-sourced secret is the bytes of the variable and nothing more, so a bare `cat` leaves the
next prompt on the same line.)

```quiz
id: secret-value-not-compared
question: "You change `API_TOKEN` in your shell and run `docker compose up -d`. Compose prints `Container sec-app-1 Running` and the container still serves the old value. Is Compose wrong?"
options:
  - text: "No. It compares the service's configuration - image, command, ports, which secrets the service names - and none of that changed; the value was copied in when the container was created"
    correct: true
  - text: "Yes: an environment-sourced secret is read at every start, so Running means it failed to re-read it"
    why: "It is copied at creation, not read at start. Nothing re-reads it while the container exists."
  - text: "No, because secrets are bind mounted and the mount still points at the old value"
    why: "That is how a `file:` secret behaves. An `environment:` secret is a copy Compose writes."
  - text: "Yes, and `docker compose restart` would pick the new value up"
    why: "A restart keeps the same container, and the copy lives in it. The container has to be replaced."
explain: "`docker compose up -d --force-recreate app` skips the comparison, and `Recreate / Recreated / Starting / Started` is the container being replaced - which is what copies the new value in. The same holds for a copied config."
```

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
id: file-convention-safe
question: "Why is `POSTGRES_PASSWORD_FILE: /run/secrets/db_password` safe to leave in a Compose file that goes into Git, when `POSTGRES_PASSWORD` would not be?"
options:
  - text: "It holds a path, not a password; the value stays in the file the secret delivers, so the variable is harmless to print or commit"
    correct: true
  - text: "Because Compose encrypts any variable whose name ends in _FILE"
    why: "Compose does nothing special with the name. The image is what looks for it."
  - text: "Because the image refuses to echo a variable ending in _FILE"
    why: "Nothing refuses to print it, and there is nothing worth hiding in a path."
  - text: "It is not safer; the convention exists only for images that cannot read environment variables"
    why: "Keeping the value out of the container's configuration, where `docker inspect` would show it, is the entire point."
explain: "Many official images accept any of their password variables with `_FILE` appended. For your own images, read the file at startup the same way - or support both forms, as the official images do."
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

Both halves of that paragraph are worth seeing. First the copied kind, with one config targeted and
one not:

```sh runnable
mkdir -p /home/learner/lab/cid/cfg && cd /home/learner/lab/cid/cfg
echo 'STAGE=staging' > .env
cat > compose.yaml <<'EOF'
name: capcfg
services:
  web:
    image: nginx:alpine
    ports: ["8470:80"]
    configs:
      - source: site
        target: /etc/nginx/conf.d/default.conf
      - source: plain
configs:
  site:
    content: |
      server {
        listen 80;
        location / { return 200 "hello from ${STAGE} host=$$host\n"; }
      }
  plain:
    content: "just-content\n"
EOF
docker compose up -d
docker compose exec web ls -ln /plain
docker compose exec web cat /plain
docker compose exec web ls -ln /etc/nginx/conf.d/default.conf
docker compose exec web grep -n 'host=' /etc/nginx/conf.d/default.conf
curl -s localhost:8470
```

```console
-r--r--r--    1 0        0               13 Oct  7 10:53 /plain
just-content
-r--r--r--    1 0        0               87 Oct  7 10:53 /etc/nginx/conf.d/default.conf
3:  location / { return 200 "hello from staging host=$host\n"; }
hello from staging host=localhost
```

`plain` had no `target`, and it is at `/plain` - the name, at the root. Both files are
`-r--r--r--`, mode `0444`, owned by root: that is the default for a copied config, and it is
read-only on purpose, because a config is not somewhere to keep state.

The `grep` line shows the escape doing its job. `$$host` reached the file as a single `$host`:
Compose interpolated the content, turned `$$` into a literal `$`, and left the result for nginx.
`${STAGE}` was interpolated too, from `.env`, and was already `staging` before nginx saw it. The
answer `hello from staging host=localhost` is the two layers side by side - Compose expanded one
variable at `up` time, nginx expanded the other per request.

Now the bind-mounted kind, and the trap in it:

```sh runnable
cd /home/learner/lab/cid/cfg
printf 'first-version\n' > site.txt
cat > bind.yaml <<'EOF'
name: capcfg2
services:
  reader:
    image: alpine
    command: sleep 1d
    configs:
      - source: site_file
        target: /app/site.txt
configs:
  site_file:
    file: ./site.txt
EOF
docker compose -f bind.yaml up -d
stat -c 'host inode=%i' site.txt
docker compose -f bind.yaml exec reader cat /app/site.txt
printf 'second-version\n' > site.txt                           # truncate in place: same inode
stat -c 'host inode=%i' site.txt
docker compose -f bind.yaml exec reader cat /app/site.txt
printf 'third-version\n' > site.new && mv site.new site.txt    # replace the name: new inode
stat -c 'host inode=%i' site.txt
docker compose -f bind.yaml exec reader cat /app/site.txt
docker compose -f bind.yaml up -d --force-recreate
docker compose -f bind.yaml exec reader cat /app/site.txt
```

```console
host inode=205447
first-version
host inode=205447
second-version
host inode=205518
second-version
third-version
```

Read the inode numbers down the left. The shell's `>` opens the existing file and truncates it, so
the inode stays `205447` and the container sees `second-version` at once - a single-file bind mount
does follow an in-place write. Then `mv` puts a *different* file at that name: inode `205518`. The
mount is still attached to `205447`, which still exists precisely because the mount holds it, so the
container goes on reading `second-version` while the node shows `third-version` at that path. Only
recreating the container mounts the new inode.

This is why "I changed the file and nothing happened" is usually true and usually not Docker's
fault. Anything that writes a temporary file and renames it over the original produces a new inode,
and that is most editors, `sed -i`, and any `tool > tmp && mv tmp file`. Mount a *directory* rather
than a single file when the file will be rewritten that way, or recreate the container after a
change.

Top-level `secrets` and `configs` can also be `external: true`, which in Swarm names objects created with `docker secret create`; the swarm modules use those.

```quiz
id: config-dollar-and-mode
question: "An nginx config delivered through `content` needs the literal nginx variable `$host`, and the file arrives as `-r--r--r--` owned by root. What do you write, and can the container fix the mode?"
options:
  - text: "Write `$$host`, because `content` is interpolated like the rest of the file; and 0444 root-owned is the deliberate default for a copied config, since a config is not somewhere to keep state"
    correct: true
  - text: "Write `$host` and quote the line; the mode comes from the image's umask"
    why: "An unescaped `$host` is interpolated away by Compose before nginx ever sees it, and the mode is Compose's default, not the image's."
  - text: "Write `\\$host`; the mode can be changed with `chmod` inside the container"
    why: "The escape in Compose interpolation is a doubled dollar, and a read-only copy is not yours to chmod at will."
  - text: "Write `$${host}`, since only braced references are interpolated"
    why: "Both forms are interpolated. Doubling the dollar is what escapes either."
explain: "A config with no `target` lands at `/<name>` - `plain` arrived as `/plain`. And `content` and `environment` are copied in, so `mode` works on them, while a `file:` config is bind mounted as it is, exactly like a file secret."
```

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
  In `~/lab/cid/vault`, run a project with service **db** from `postgres:17-alpine`. Its password must come from a secret named **db_password**, read from the file `~/lab/cid/vault/db_password.txt` (already written), through `POSTGRES_PASSWORD_FILE`. The password must not appear in the container's environment.
hints:
  - "`secrets: [db_password]` on the service, and a top-level `secrets:` entry with `file:`."
  - "`POSTGRES_PASSWORD_FILE: /run/secrets/db_password`."
setup: |
  docker compose -p vault down -v >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/vault && mkdir -p /home/learner/lab/cid/vault
  printf 'Tr0ub4dor-3' > /home/learner/lab/cid/vault/db_password.txt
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
  cd /home/learner/lab/cid/vault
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
  cd ~
```

```task
id: inline-config
title: A configuration written inline
goal: |
  In `~/lab/cid/greet`, run service **web** from `nginx:alpine` publishing port **8131**. Give it `/etc/nginx/conf.d/default.conf` from a config named **site** written inline with `content:`, so that every request gets `hello from ` followed by the value of the variable `STAGE`, which `~/lab/cid/greet/.env` sets to `staging`, and a newline.
hints:
  - "`location / { return 200 \"hello from ${STAGE}\\n\"; }` inside a `server` block listening on 80."
  - "`content:` is interpolated from `.env` like the rest of the file."
setup: |
  docker compose -p greet down >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/greet && mkdir -p /home/learner/lab/cid/greet
  echo 'STAGE=staging' > /home/learner/lab/cid/greet/.env
checks:
  - name: web answers with the stage
    run: curl -s --max-time 3 localhost:8131
    expect: hello from staging
    within: 20
  - name: The configuration comes from a config named site
    run: cd /home/learner/lab/cid/greet && docker compose config --format json | jq -r '.services.web.configs[0].source, .services.web.configs[0].target, (.configs.site.content | test("STAGE|staging"))'
    expect: |-
      site
      /etc/nginx/conf.d/default.conf
      true
solution: |
  cd /home/learner/lab/cid/greet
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
  cd ~
```

```mistakes Common mistakes
- **Secrets in `environment:`.** `docker inspect`, child processes and logs all see them. Use a secret and a `_FILE` variable.
- **Setting `mode` on a file secret.** It is a bind mount of the host file; fix the host file's permissions instead.
- **Expecting `up -d` to pick up a changed secret.** Copied secrets are written at creation; use `--force-recreate`.
- **Committing the secret file.** Keep `db_password.txt` out of the repository, for example with `.gitignore`, and create it on each machine.
```
