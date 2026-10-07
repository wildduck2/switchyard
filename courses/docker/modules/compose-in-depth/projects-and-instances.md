---
id: projects-and-instances
title: Projects and instances
summary: "Everything Compose creates carries a project name: containers, networks, volumes and the labels that let Compose find them again. Learn where the name comes from and which source wins, manage projects from any directory, and use the name to run several independent copies of one application from a single file."
minutes: 12
objectives:
  - Predict a project's name from `-p`, `COMPOSE_PROJECT_NAME`, `name:` and the directory
  - List projects with `docker compose ls` and manage one from any directory with `-p`
  - Run several instances of one Compose file side by side, and find what would make them collide
sources:
  - title: Specify a project name
    url: https://docs.docker.com/compose/how-tos/project-name/
  - title: docker compose ls
    url: https://docs.docker.com/reference/cli/docker/compose/ls/
  - title: "Compose file reference: name"
    url: https://docs.docker.com/reference/compose-file/version-and-name/#name-top-level-element
resources:
  - title: Pre-defined environment variables in Compose
    url: https://docs.docker.com/compose/how-tos/environment-variables/envvars/
    kind: docs
    note: "COMPOSE_PROJECT_NAME, COMPOSE_FILE and the other variables that change what Compose does."
---

## What the name does

A project name prefixes everything the project creates, and labels it:

| Object | Name for project `shop` |
| --- | --- |
| container of service `web` | `shop-web-1` |
| default network | `shop_default` |
| volume `data` | `shop_data` |
| every object | label `com.docker.compose.project=shop` |

Compose finds a project's containers by that label, not by a file. So the name decides which containers `docker compose ps`, `stop` and `down` act on, and two projects with different names never touch each other's objects.

## Where the name comes from

```diagram compose-project-name
The first source that is set wins; the directory name is the fallback.
```

From highest to lowest:

1. **`-p` or `--project-name`** on the command line;
2. **`COMPOSE_PROJECT_NAME`**, from the shell or the project's `.env` file;
3. **`name:`** at the top of the Compose file;
4. **the directory** that holds the Compose file.

```console
$ cd /root/lab/t8/My.Shop
$ docker compose config --format json | jq -r .name
myshop
$ COMPOSE_PROJECT_NAME=fromenv docker compose -p flag config --format json | jq -r .name
flag
```

A directory name is lowercased and stripped of characters a project name cannot have, so `My.Shop` becomes `myshop`. A name you give must already be valid:

```console
$ docker compose -p Bad.Name config
invalid project name "Bad.Name": must consist only of lowercase alphanumeric characters, hyphens, and underscores as well as start with a letter or number
```

Set `name:` in the file when the application has one name wherever it is checked out. Leave it out, or override it, when you want copies.

```quiz
id: which-name
question: "`/srv/Billing/compose.yaml` has `name: invoices`, and `/srv/Billing/.env` sets `COMPOSE_PROJECT_NAME=billing-dev`. You run `docker compose up -d` in `/srv/Billing`. What is the project name?"
options:
  - text: "billing-dev"
    correct: true
  - text: "invoices"
    why: "COMPOSE_PROJECT_NAME, from the shell or .env, wins over name: in the file."
  - text: "billing"
    why: The directory name is only the fallback when nothing else sets a name.
explain: "Only -p on the command line would win over COMPOSE_PROJECT_NAME."
```

## Projects from anywhere

`docker compose ls` lists the running projects and the files they came from; `-a` adds stopped ones:

```console
$ docker compose ls
NAME                STATUS              CONFIG FILES
site-blue           running(1)          /root/lab/t8/My.Shop/compose.yaml
site-green          running(1)          /root/lab/t8/My.Shop/compose.yaml
```

Three columns, and the two projects above show what each one is for:

- **NAME** is the project name, the one the rules above decided.
- **STATUS** is the state of the project's containers, with how many are in that state in parentheses. `running(1)` is one running container.
- **CONFIG FILES** is the file the project was created from. Compose did not go looking for it: `up` recorded the path on the containers it made, and `ls` reads it back. That is why both rows name the same file - these are two instances of it - and why the column still has a path even though this command ran from somewhere else entirely.

Because Compose finds containers by label, commands that act on what exists work from any directory once you name the project:

```sh
cd /
docker compose -p site-blue ps
docker compose -p site-blue logs web
docker compose -p site-blue down
```

Commands that create things, such as `up` and `run`, still need the file: run them in its directory, or point at it with `-f`.

```command
id: down-elsewhere
question: "You are in your home directory. Stop and remove project `shop-staging`, whose file is somewhere else."
accept:
  - docker compose -p shop-staging down
  - docker compose --project-name shop-staging down
  - docker compose --project-name=shop-staging down
pattern: '^docker compose (-p |--project-name[ =])shop-staging down$'
placeholder: docker compose …
```

## Several instances of one file

Since the name separates everything, one file can run as several independent instances: a copy per branch, per customer, or a blue and a green release side by side. What makes instances collide is anything the file fixes outside the project:

- **host ports**, since only one container can publish a given port;
- **`container_name`**, since container names are global;
- **`external` networks and volumes**, which all instances share by design.

Make those configurable with variables, and give each instance its name and values:

```yaml
services:
  web:
    image: nginx:alpine
    ports: ["${WEB_PORT:-8080}:80"]
```

```sh
WEB_PORT=8171 docker compose -p site-blue up -d
WEB_PORT=8172 docker compose -p site-green up -d
```

For instances you keep, write each one's values to its own file and pass it with `--env-file`, as the [[compose]] module showed, instead of typing them each time.

```quiz
id: collide
question: "You start the same Compose file twice with different `-p` names. Which of its settings make the second `up` fail or interfere with the first?"
options:
  - text: "`ports: [\"8080:80\"]`"
    correct: true
  - text: "`container_name: web`"
    correct: true
  - text: "A named volume `data` defined in the file"
    why: "Each project gets its own volume, such as site-blue_data and site-green_data."
  - text: "A network `backend` defined in the file"
    why: "Each project gets its own network, prefixed with its name."
explain: "What the project creates is prefixed; what the file fixes globally is not."
```

## Practice

```task
id: two-instances
title: Blue and green
goal: |
  `/root/lab/cid/site/compose.yaml` publishes **web** on the fixed host port 8170. Change it so the host port comes from the variable **WEB_PORT**, defaulting to 8170. Then run two instances of that file from its directory: project **site-blue** on port **8171** and project **site-green** on port **8172**. No other project should run from that file.
hints:
  - "`ports: [\"${WEB_PORT:-8170}:80\"]`."
  - "`WEB_PORT=8171 docker compose -p site-blue up -d`, and the same for green."
setup: |
  for p in site site-blue site-green; do docker compose -p $p down >/dev/null 2>&1; done
  rm -rf /root/lab/cid/site && mkdir -p /root/lab/cid/site
  printf 'services:\n  web:\n    image: nginx:alpine\n    ports: ["8170:80"]\n' > /root/lab/cid/site/compose.yaml
checks:
  - name: The host port comes from WEB_PORT, with 8170 as the default
    run: cd /root/lab/cid/site && WEB_PORT=9999 docker compose config --format json | jq -r '.services.web.ports[0].published' && env -u WEB_PORT docker compose config --format json | jq -r '.services.web.ports[0].published'
    expect: |-
      9999
      8170
  - name: Exactly site-blue and site-green run from the file
    run: docker compose ls -a --format json | jq -r '.[] | select(.ConfigFiles == "/root/lab/cid/site/compose.yaml") | .Name' | sort
    expect: |-
      site-blue
      site-green
  - name: Blue answers on 8171 and green on 8172
    run: docker inspect site-blue-web-1 site-green-web-1 -f '{{(index (index .NetworkSettings.Ports "80/tcp") 0).HostPort}}' && for p in 8171 8172; do curl -s -o /dev/null -w '%{http_code} ' --max-time 3 localhost:$p; done
    expect: |-
      8171
      8172
      200 200
    within: 15
solution: |
  cd /root/lab/cid/site
  cat > compose.yaml <<'EOF'
  services:
    web:
      image: nginx:alpine
      ports: ["${WEB_PORT:-8170}:80"]
  EOF
  WEB_PORT=8171 docker compose -p site-blue up -d
  WEB_PORT=8172 docker compose -p site-green up -d
  cd /root
```

```mistakes Common mistakes
- **Renaming the directory of a running project.** The next `up` computes a new name and starts a second copy beside the first; `down` with the old name, or pin it with `name:`.
- **A fixed host port or `container_name` in a file you run twice.** Make them variables.
- **Expecting `name:` to beat `COMPOSE_PROJECT_NAME`.** The variable wins, even from `.env`; only `-p` beats it.
- **Running `up -p` from the wrong directory.** `up` reads the file where you are; use `-f` or `cd` first.
```
