---
id: handling-secrets
title: Handling secrets
summary: Passwords and keys end up in the strangest places, image layers, build history, `docker inspect` output, CI logs. Learn every place a secret can leak in Docker, and the patterns that keep them out, from build secrets to Compose secrets and the `_FILE` convention of official images.
minutes: 15
objectives:
  - List where secrets leak, and show each leak with a command
  - Pass secrets to builds with secret mounts, recapping [[buildkit-builds]]
  - Give running services secrets as files with Compose `secrets`
  - Use the `_FILE` convention of official images
sources:
  - title: Secrets in Compose
    url: https://docs.docker.com/compose/how-tos/use-secrets/
  - title: Build secrets
    url: https://docs.docker.com/build/building/secrets/
  - title: SecretsUsedInArgOrEnv
    url: https://docs.docker.com/reference/build-checks/secrets-used-in-arg-or-env/
resources:
  - title: "Compose file reference: secrets"
    url: https://docs.docker.com/reference/compose-file/secrets/
    kind: reference
    note: "File and environment sources for secrets, and the long syntax with target, uid, gid and mode."
  - title: "Postgres image: Docker secrets"
    url: https://github.com/docker-library/docs/tree/master/postgres#docker-secrets
    kind: docs
    note: "Which variables the official image accepts as _FILE."
  - title: "OWASP Secrets Management Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Secrets_Management_Cheat_Sheet.html
    kind: guide
    note: "Rotation, least privilege and secret stores beyond Docker."
  - title: "gitleaks"
    url: https://github.com/gitleaks/gitleaks
    kind: tool
    note: "Scan repositories for committed secrets before they reach an image."
---

## Where secrets leak

```diagram secret-paths
```

Each leak, shown:

```console
$ docker run -d --name leaky -e DB_PASSWORD=hunter2 alpine:3.22 sleep 1d
$ docker inspect -f '{{json .Config.Env}}' leaky
["DB_PASSWORD=hunter2","PATH=/usr/local/sbin:..."]
```

- **Environment variables** are visible to anyone who can run `docker inspect`, to every process in the container, and in crash dumps and debug pages that print the environment. `ENV` in a Dockerfile is worse: the value ships inside the image.
- **Build arguments** used by `RUN` steps are recorded in `docker history` ([[buildkit-builds]]).
- **Files copied in and deleted later** stay in the earlier layer ([[writing-dockerfiles]]).
- **Images pushed to a registry** carry all of the above to everyone who can pull.

Docker's build checks catch the obvious cases: `SecretsUsedInArgOrEnv` warns when an `ARG` or `ENV` name looks like a secret.

```console
$ docker build --check .
Check complete, 1 warning has been found!

WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "API_TOKEN")
```

## At build time: secret mounts

A short recap of [[buildkit-builds]]: `RUN --mount=type=secret,id=token ...` with `docker build --secret id=token,src=token.txt`. The secret exists only while that step runs, and never reaches a layer, the history or the cache.

## At run time: secrets as files

A **file** is the safest way to hand a secret to a running process: it does not show up in `docker inspect`, is not inherited by child processes, and can have tight permissions. Compose makes this a first-class feature:

```yaml
name: secretdemo
services:
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
    secrets:
      - db_password
secrets:
  db_password:
    file: ./db_password.txt
```

- Each secret a service lists appears at `/run/secrets/<name>`, read-only.
- A secret's source is a `file:` next to the Compose file, or an `environment:` variable of the shell that runs Compose.
- The Compose file itself contains no secret, so it can go into Git; `db_password.txt` goes into `.gitignore`.

```console
$ docker exec secretdemo-db-1 cat /run/secrets/db_password
Sup3rS3cret
$ docker inspect -f '{{json .Config.Env}}' secretdemo-db-1 | grep -c Sup3rS3cret
0
```

## The _FILE convention

The application must read the file. Many official images support a convention: for a variable `X`, they also accept `X_FILE`, the path of a file containing the value. PostgreSQL accepts `POSTGRES_PASSWORD_FILE`, `POSTGRES_USER_FILE` and `POSTGRES_DB_FILE`; MySQL, MariaDB and others do the same. For your own applications, add the same logic: read `API_KEY_FILE` if set, else `API_KEY`.

```quiz
id: env-inspect
question: Who can read a password passed with `-e DB_PASSWORD=...`?
options:
  - Only the process that needs it
  - text: Anyone who can run `docker inspect` on the container, and every process inside it
    correct: true
  - Nobody; Docker encrypts environment variables
  - Only root on the host
explain: Pass a file instead, with Compose secrets or a read-only mount, and use the _FILE convention.
```

```quiz
id: secret-location
question: A Compose service lists the secret `api_key`. Where does the application find it?
options:
  - In the environment variable API_KEY
  - text: "In the file `/run/secrets/api_key`"
    correct: true
  - In the image
  - In docker inspect output
explain: A target can change the file name, but the folder is /run/secrets.
```

```command
id: secret-build-cmd
question: Build the current folder as `app:1`, passing the file `npmrc.txt` as the build secret with the id `npmrc`.
accept:
  - docker build --secret id=npmrc,src=npmrc.txt -t app:1 .
  - docker build -t app:1 --secret id=npmrc,src=npmrc.txt .
  - docker build --secret id=npmrc,source=npmrc.txt -t app:1 .
  - docker buildx build --secret id=npmrc,src=npmrc.txt -t app:1 .
pattern: '^docker (buildx )?build (--secret[ =]id=npmrc,(src|source)=npmrc\.txt (-t|--tag)[ =]app:1|(-t|--tag)[ =]app:1 --secret[ =]id=npmrc,(src|source)=npmrc\.txt) \.$'
```

```mistakes
- **Secrets in `environment:`**, visible in `docker inspect` and `docker compose config`.
- **Committing `.env` or secret files to Git.** Commit an example file, ignore the real one.
- **`ENV` for anything sensitive** in a Dockerfile.
- **Printing secrets in logs** while debugging, then shipping those logs.
```

## Practice

```task
id: secretdemo
title: A database password as a Compose secret
goal: |
  In `/root/lab/m10/secret`, create `db_password.txt` containing `Sup3rS3cret` (without a trailing newline) and the `secretdemo` Compose file from this lesson. Start it.
checks:
  - name: The secret file is in the container
    run: docker exec secretdemo-db-1 cat /run/secrets/db_password
    expect: Sup3rS3cret
    within: 20
  - name: The password is not in the container's environment
    run: docker inspect -f '{{json .Config.Env}}' secretdemo-db-1 | grep -c Sup3rS3cret
    expect: "0"
  - name: The database accepts the password from the secret
    run: docker run --rm --network secretdemo_default -e PGPASSWORD=Sup3rS3cret postgres:16-alpine psql -h db -U postgres -tAc 'select 1'
    expect: "1"
solution: |
  mkdir -p /root/lab/m10/secret && cd /root/lab/m10/secret
  printf 'Sup3rS3cret' > db_password.txt
  cat > compose.yaml <<'EOF'
  name: secretdemo
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD_FILE: /run/secrets/db_password
      secrets:
        - db_password
  secrets:
    db_password:
      file: ./db_password.txt
  EOF
  docker compose up -d
  sleep 5
  cd /root
```

```exercise
id: vault
title: Move secrets out of the environment
prompt: |
  This Compose file passes a database password and an API key as plain environment variables. Rewrite it so that:

  - the password comes from the file `./db_password.txt` as a secret `db_password`, used by `db` through `POSTGRES_PASSWORD_FILE`
  - `worker` gets the same secret, and the API key from the shell variable `API_KEY` as a secret `api_key`
  - no password or key appears in either container's environment

  The checker creates `db_password.txt` with `vault-pass-1`, sets `API_KEY=key-42` and starts the project. `worker` prints the size of both secret files.
file: /root/lab/m10/vault/compose.yaml
lang: yaml
starter: |
  name: vault
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD: vault-pass-1
    worker:
      image: busybox
      command: ["sh", "-c", "wc -c < /run/secrets/db_password; wc -c < /run/secrets/api_key; sleep 1d"]
      environment:
        DB_PASSWORD: vault-pass-1
        API_KEY: key-42
lint:
  - name: Declares top-level secrets
    match: '^secrets:'
before: |
  mkdir -p /root/lab/m10/vault && printf 'vault-pass-1' > /root/lab/m10/vault/db_password.txt
  cd /root/lab/m10/vault && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: The project starts
    run: cd /root/lab/m10/vault && API_KEY=key-42 docker compose up -d >/dev/null 2>&1; sleep 4; docker inspect -f '{{.State.Status}}' vault-db-1 vault-worker-1
    expect: |-
      running
      running
  - name: worker reads both secrets from files
    run: docker logs vault-worker-1 | tr -d ' '
    expect: |-
      12
      6
  - name: No secret in any environment
    run: docker inspect -f '{{json .Config.Env}}' vault-db-1 vault-worker-1 | grep -cE 'vault-pass-1|key-42'
    expect: "0"
  - name: db accepts the password from the secret
    run: docker run --rm --network vault_default -e PGPASSWORD=vault-pass-1 postgres:16-alpine psql -h db -U postgres -tAc 'select 1'
    expect: "1"
solution: |
  name: vault
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD_FILE: /run/secrets/db_password
      secrets:
        - db_password
    worker:
      image: busybox
      command: ["sh", "-c", "wc -c < /run/secrets/db_password; wc -c < /run/secrets/api_key; sleep 1d"]
      secrets:
        - db_password
        - api_key
  secrets:
    db_password:
      file: ./db_password.txt
    api_key:
      environment: API_KEY
```
