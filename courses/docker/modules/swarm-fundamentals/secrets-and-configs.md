---
id: secrets-and-configs
title: Secrets and configs
summary: Services need passwords and configuration files, and neither belongs in an image or in environment variables anyone can read with `docker inspect`. The swarm stores secrets encrypted and hands each one only to the tasks that need it, as a file in memory. Configs do the same for files that are not secret. Create both, use them in services and stacks, and rotate a secret without downtime.
minutes: 15
objectives:
  - Create secrets and mount them into services as files under `/run/secrets`
  - Explain how the swarm stores and delivers secrets, and why files beat environment variables
  - Mount configuration files with configs
  - Rotate a secret, and declare secrets and configs in a stack
sources:
  - title: "Manage sensitive data with Docker secrets"
    url: https://docs.docker.com/engine/swarm/secrets/
  - title: "Store configuration data using Docker configs"
    url: https://docs.docker.com/engine/swarm/configs/
  - title: "docker secret create"
    url: https://docs.docker.com/reference/cli/docker/secret/create/
resources:
  - title: "Compose: secrets"
    url: https://docs.docker.com/reference/compose-file/secrets/
    kind: reference
    note: "The top-level `secrets` element, with `file`, `environment` and `external`."
  - title: "Compose: configs"
    url: https://docs.docker.com/reference/compose-file/configs/
    kind: reference
    note: "The top-level `configs` element, for files that are not secret."
  - title: "postgres image: Docker secrets"
    url: https://hub.docker.com/_/postgres
    kind: docs
    note: "See the \"Docker Secrets\" section: the `_FILE` variables many official images read."
---

## Secrets

[[security]] kept secrets out of images and out of `docker inspect`. A swarm has a place built for them. Create a secret on a manager, from a file or from standard input with `-`:

```sh
printf 'correct-horse' | docker secret create db_password -
```

Then give it to a service:

```sh
docker service create --name app --secret db_password busybox sleep 86400
```

Inside each task of `app`, the secret is a file:

```console
$ docker exec <app container> ls -l /run/secrets
-r--r--r--    1 root     root            13 Sep 27 23:45 db_password
$ docker exec <app container> cat /run/secrets/db_password
correct-horse
```

How the swarm handles it:

- It is stored **encrypted** in the managers' Raft log, and sent over the mutual TLS connection between nodes.
- A node receives it only while it runs a task that uses it.
- In the container it sits in an in-memory **tmpfs** at `/run/secrets/<name>`, never on disk, and disappears with the task.
- Nobody can read it back through the API: `docker secret inspect` shows its name and dates, not its value.

`--secret source=db_password,target=password,mode=0400,uid=70` picks the file name under `/run/secrets`, its permissions and owner. A secret can be up to 500 KB.

Many official images read passwords from files through `_FILE` variables, made for exactly this:

```sh
docker service create --name db --secret db_password -e POSTGRES_PASSWORD_FILE=/run/secrets/db_password postgres:16-alpine
```

```quiz
id: secret-env
question: Why mount a password as a file under `/run/secrets` rather than pass it with `-e`?
options:
  - text: Environment variables show up in `docker inspect`, child processes and crash dumps; the file lives only in memory inside the task
    correct: true
  - Environment variables cannot hold special characters
  - Files are faster to read
  - The swarm forbids `-e` on services
explain: The secret stays encrypted in the swarm and appears only as an in-memory file where it is needed.
```

## Configs

A **config** is the same mechanism for files that are not secret: an nginx site, a logging setup, a feature flag file. Configs are not encrypted in the container, and can be mounted anywhere:

```sh
mkdir -p /root/lab/swarm/proxy && cd /root/lab/swarm/proxy
cat > site.conf <<'EOF'
server {
  listen 80;
  location / { return 200 "configured\n"; }
}
EOF
docker config create site_conf site.conf
docker service create --name proxy --config source=site_conf,target=/etc/nginx/conf.d/default.conf --publish 8084:80 nginx:alpine
```

Without `target`, a config lands at `/<config name>`. Unlike secrets, `docker config inspect --pretty site_conf` prints the content.

## Rotating

Secrets and configs cannot be changed, only replaced. To rotate a password, create a new version and swap it in, keeping the file name the app reads:

```sh
printf 'battery-staple' | docker secret create db_password_v2 -
docker service update --secret-rm db_password --secret-add source=db_password_v2,target=db_password app
docker secret rm db_password
```

The update rolls through the tasks like any other. The swarm refuses to remove a secret a service still uses:

```console
$ docker secret rm db_password
Error response from daemon: … secret 'db_password' is in use by the following service: app
```

The app must also accept the new password, so for a database the order is: add the new password in the database, roll it out to the clients, then retire the old one.

```command
id: secret-stdin
question: Create a secret named `api_key` from standard input.
accept: [docker secret create api_key -]
pattern: '^docker secret create api_key -$'
placeholder: docker secret …
```

## In a stack

```yaml
services:
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
    secrets: [db_password]
    configs:
      - source: pg_conf
        target: /etc/postgresql/postgresql.conf

secrets:
  db_password:
    file: ./db_password.txt   # read when you deploy, then stored in the swarm
configs:
  pg_conf:
    file: ./postgresql.conf
```

`file` creates the secret or config when the stack deploys, named with the stack prefix, such as `shop_db_password`. `external: true` uses one that already exists, created with `docker secret create`, and keeps its value out of the project folder entirely. `docker stack rm` removes the ones the stack created.

```mistakes
- **Secrets in environment variables.** `docker service inspect` shows them to anyone with API access.
- **Committing the file behind `file:`.** The swarm encrypts the secret, but the plain file still sits in your repository. Use `external: true`, or keep the file out of Git.
- **Removing the old secret first.** The swarm refuses while it is in use, which is the point: add the new one, update, then remove.
- **Logging secrets while debugging.** `docker service logs` sends everything to whoever can read logs.
```

## Practice

```task
id: app-secret
title: A secret for a service
goal: |
  Create a secret **db_password** holding `correct-horse`, and a service **app** from `busybox` running `sleep 86400` that gets the secret.
hints: ["`printf 'correct-horse' | docker secret create db_password -` avoids a trailing newline."]
setup: |
  @include shared/cluster.sh
checks:
  - name: db_password exists
    run: docker secret inspect -f '{{.Spec.Name}}' db_password
    expect: db_password
  - name: app mounts it at /run/secrets/db_password
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.SecretName}}:{{.File.Name}} {{end}}' app
    expect: db_password:db_password
  - name: A task of app reads correct-horse from the file
    run: n=$(docker service ps app -f desired-state=running --format '{{.Node}}' | head -1); ssh -n $n 'docker exec $(docker ps -q -f name=app. | head -1) cat /run/secrets/db_password'
    expect: correct-horse
    within: 30
solution: |
  printf 'correct-horse' | docker secret create db_password -
  docker service create --name app --secret db_password busybox sleep 86400
```

```task
id: proxy-config
title: A config file for nginx
goal: |
  Write the nginx site from this lesson to `/root/lab/swarm/proxy/site.conf`, store it as a config **site_conf**, and run a service **proxy** from `nginx:alpine` that mounts it as `/etc/nginx/conf.d/default.conf` and publishes port **8084** to 80.
hints: ["`--config source=site_conf,target=/etc/nginx/conf.d/default.conf`"]
setup: |
  @include shared/cluster.sh
checks:
  - name: site_conf holds the site
    run: docker config inspect -f '{{printf "%s" .Spec.Data}}' site_conf | grep -c 'return 200'
    expect: "1"
  - name: proxy mounts it as the default site
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Configs}}{{.ConfigName}}:{{.File.Name}}{{end}}' proxy
    expect: site_conf:/etc/nginx/conf.d/default.conf
  - name: Every node answers with the configured page
    run: for n in node1 node2 node3; do wget -qO- -T 3 http://$n:8084; done | tr '\n' ' '
    expect: configured configured configured
    within: 30
solution: |
  mkdir -p /root/lab/swarm/proxy && cd /root/lab/swarm/proxy
  printf 'server {\n  listen 80;\n  location / { return 200 "configured\\n"; }\n}\n' > site.conf
  docker config create site_conf site.conf
  docker service create --name proxy --config source=site_conf,target=/etc/nginx/conf.d/default.conf --publish 8084:80 nginx:alpine
  cd /root/lab
```

```task
id: rotate-secret
title: Rotate the password
goal: |
  Create **db_password_v2** holding `battery-staple`. Update **app** so it uses the new secret under the **same file name**, `/run/secrets/db_password`. Then remove the old **db_password**.
hints: ["`--secret-rm` and `--secret-add source=…,target=…` go in one `docker service update`."]
setup: |
  @include shared/cluster.sh
  docker secret inspect db_password >/dev/null 2>&1 || docker secret inspect db_password_v2 >/dev/null 2>&1 || printf 'correct-horse' | docker secret create db_password - >/dev/null
  docker service inspect app >/dev/null 2>&1 || docker service create -q --name app --secret db_password busybox sleep 86400 >/dev/null
checks:
  - name: app uses db_password_v2 as /run/secrets/db_password
    run: docker service inspect -f '{{range .Spec.TaskTemplate.ContainerSpec.Secrets}}{{.SecretName}}:{{.File.Name}} {{end}}' app
    expect: db_password_v2:db_password
  - name: The old secret is gone
    run: docker secret ls --format '{{.Name}}' | grep -cx db_password
    expect: "0"
  - name: The task reads the new password
    run: n=$(docker service ps app -f desired-state=running --format '{{.Node}}' | head -1); ssh -n $n 'docker exec $(docker ps -q -f name=app. | head -1) cat /run/secrets/db_password'
    expect: battery-staple
    within: 30
solution: |
  printf 'battery-staple' | docker secret create db_password_v2 -
  docker service update --secret-rm db_password --secret-add source=db_password_v2,target=db_password app
  docker secret rm db_password
```
