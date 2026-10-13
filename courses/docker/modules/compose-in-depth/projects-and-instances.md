---
id: projects-and-instances
title: Projects and instances
summary: "Everything Compose creates carries a project name: containers, networks, volumes and the labels that let Compose find them again. Learn where the name comes from and which source wins, manage projects from any directory, and use the name to run several independent copies of one application from a single file."
minutes: 28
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

That one label is the one you look things up by, but it is not the only one Compose writes. A container carries ten:

```console runnable
$ docker inspect -f '{{json .Config.Labels}}' myshop-web-1 | jq
{
  "com.docker.compose.config-hash": "cb40bfea310bd94b42edd6455a9032ea4b2b6a7b7c62d9bcbacb92f0607fe3e3",
  "com.docker.compose.container-number": "1",
  "com.docker.compose.depends_on": "",
  "com.docker.compose.image": "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f",
  "com.docker.compose.oneoff": "False",
  "com.docker.compose.project": "myshop",
  "com.docker.compose.project.config_files": "/home/learner/lab/proj/My.Shop/compose.yaml",
  "com.docker.compose.project.working_dir": "/home/learner/lab/proj/My.Shop",
  "com.docker.compose.service": "web",
  "com.docker.compose.version": "5.5.1"
}
```

Each one is load-bearing somewhere:

- **`project`**, **`service`** and **`container-number`** are the three parts of the name `myshop-web-1`, stored separately so Compose does not have to parse the name back apart. `container-number` is what `--scale` increments.
- **`config-hash`** is a digest of the service's resolved configuration. `up` compares it against the running container's, and that comparison is what makes `up` recreate a container whose definition changed and leave an unchanged one alone.
- **`image`** is the image ID the container was created from, not the tag. A tag that has since moved does not confuse it.
- **`depends_on`** records the dependencies, empty here because `web` has none.
- **`oneoff`** separates containers `up` made from containers `run` made - the next section is about that.
- **`project.config_files`** and **`project.working_dir`** are how a project remembers where it came from.
- **`version`** is the Compose that created it.

A network and a volume carry a smaller set, with the object's own name in place of `service`:

```console runnable
$ docker network inspect -f '{{json .Labels}}' myshop_default | jq
{
  "com.docker.compose.config-hash": "9243016e8303bfc596bb28551c2296e1c560d65ddfd137d279a126ae4f8fe476",
  "com.docker.compose.network": "default",
  "com.docker.compose.project": "myshop",
  "com.docker.compose.version": "5.5.1"
}
$ docker volume inspect -f '{{json .Labels}}' myshop_data | jq
{
  "com.docker.compose.config-hash": "b03e2f8cb7a7898f292bd412ee6401a62b94fbbf28314bed3814f2b7b651800f",
  "com.docker.compose.project": "myshop",
  "com.docker.compose.version": "5.5.1",
  "com.docker.compose.volume": "data"
}
```

Note that the network's label is `network: default` and the volume's is `volume: data` - the short name from the Compose file, not the prefixed `myshop_default` the object actually has. That is what lets `down` work out which objects belong to this project and what they were called in the file.

## One-off containers break the naming rule

The table above covers containers `up` creates. `docker compose run` creates one of its own, and it is named differently:

```console runnable
$ docker compose run -d --name "" web sleep 30
 Container myshop-web-run-e7cfb3d0518d Created
3aeb3038aedc32676b3b2dcbb11702205a31d7c912b1c7db493373f739667e31
$ docker ps -a --filter label=com.docker.compose.project=myshop --format '{{.Names}}'
myshop-web-run-e7cfb3d0518d
myshop-web-1
```

`myshop-web-run-<hash>` instead of a container number, because a one-off is not the first or second instance of anything - you can start ten without them colliding. Its labels say so:

```console runnable
$ docker inspect -f '{{json .Config.Labels}}' myshop-web-run-e7cfb3d0518d |
    jq '{oneoff: ."com.docker.compose.oneoff", service: ."com.docker.compose.service"}'
{
  "com.docker.compose.oneoff": "True",
  "com.docker.compose.service": "web"
}
```

The `oneoff=True` is the part that matters, because `docker compose ps` filters on it:

```console runnable
$ docker compose ps -a --format '{{.Name}}\t{{.Service}}'
myshop-web-1	web
```

The one-off is in the project and shares its `service` label, but `ps` does not list it even with `-a`. `docker ps` does. So a `run` container that outlived its command is invisible to the command you would most likely use to look for it - `docker compose down` does remove it, since that works from the project label.

## Where the name comes from

```diagram compose-project-name
The first source that is set wins; the directory name is the fallback.
```

From highest to lowest:

1. **`-p` or `--project-name`** on the command line;
2. **`COMPOSE_PROJECT_NAME`**, from the shell or the project's `.env` file;
3. **`name:`** at the top of the Compose file;
4. **the directory** that holds the Compose file.

`docker compose config --format json | jq -r .name` answers the question without starting anything, which makes the whole hierarchy checkable in one directory. Each line below adds one source to the one above it:

```console runnable
$ cd /home/learner/lab/proj/My.Shop                                    # directory only
$ docker compose config --format json | jq -r .name
myshop
$ docker compose -f with-name.yaml config --format json | jq -r .name
fromfile
$ echo 'COMPOSE_PROJECT_NAME=fromdotenv' > .env                # .env beats name:
$ docker compose -f with-name.yaml config --format json | jq -r .name
fromdotenv
$ COMPOSE_PROJECT_NAME=fromshell docker compose config --format json | jq -r .name
fromshell
$ COMPOSE_PROJECT_NAME=fromshell docker compose -p fromflag config --format json | jq -r .name
fromflag
```

Five sources, five answers, in the order the list gives. The third line is the one to remember: `.env` in the project directory overrides `name:` in the file beside it, so a stray `COMPOSE_PROJECT_NAME` in a committed `.env` quietly renames everyone's project.

A directory name is lowercased and stripped of characters a project name cannot have, so `My.Shop` becomes `myshop`. A name you *give* must already be valid, and the rule is narrower than it looks:

```console runnable
$ for n in Bad.Name 9lives _lead ok-name ok_name a; do
    printf '%-10s ' "$n"; docker compose -p "$n" config --format json 2>&1 | jq -r .name 2>/dev/null \
      || docker compose -p "$n" config 2>&1 | head -1
  done
Bad.Name   invalid project name "Bad.Name": must consist only of lowercase alphanumeric characters, hyphens, and underscores as well as start with a letter or number
9lives     9lives
_lead      invalid project name "_lead": must consist only of lowercase alphanumeric characters, hyphens, and underscores as well as start with a letter or number
ok-name    ok-name
ok_name    ok_name
a          a
```

Hyphens and underscores are both fine, a single letter is fine, and a **leading digit** is fine - `9lives` passes, because the rule says "start with a letter or number". A leading underscore does not, and neither does an uppercase letter or a dot. Compose will lowercase a *directory* for you and refuses to lowercase a name you typed.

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

```console runnable
$ docker compose ls
NAME                STATUS              CONFIG FILES
site-blue           running(1)          /home/learner/lab/proj/My.Shop/compose.yaml
site-green          running(1)          /home/learner/lab/proj/My.Shop/compose.yaml
```

Three columns, and the two projects above show what each one is for:

- **NAME** is the project name, the one the rules above decided.
- **STATUS** is the state of the project's containers, with how many are in that state in parentheses. `running(1)` is one running container.
- **CONFIG FILES** is the file the project was created from. Compose did not go looking for it: `up` recorded the path on the containers it made, and `ls` reads it back. That is why both rows name the same file - these are two instances of it - and why the column still has a path even though this command ran from somewhere else entirely.

The label is the whole of that mechanism, and you can read it the same way `ls` does:

```console runnable
$ docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' myshop-web-1
/home/learner/lab/proj/My.Shop/compose.yaml
```

That is one of ten. Everything Compose knows about a container is on the container, because Compose keeps no state of its own anywhere:

```console runnable
$ docker inspect site-blue-web-1 -f '{{json .Config.Labels}}' | jq -r 'to_entries[] | "\(.key) = \(.value)"' | sort
com.docker.compose.config-hash = 4047570e22661a25ab3cf1d35724009ac56bc53206177227b500e263af1f03aa
com.docker.compose.container-number = 1
com.docker.compose.depends_on =
com.docker.compose.image = sha256:84dd96a0337ae0f15be81afa8c6bd99d06a514a2ab71a1503aba91ce4392ecc2
com.docker.compose.oneoff = False
com.docker.compose.project = site-blue
com.docker.compose.project.config_files = /home/learner/lab/proj/My.Shop/compose.yaml
com.docker.compose.project.working_dir = /home/learner/lab/proj/My.Shop
com.docker.compose.service = web
com.docker.compose.version = 5.5.1
maintainer = NGINX Docker Maintainers <docker-maint@nginx.com>
```

- **`config-hash`** is a digest of this service's resolved configuration. It is how `up` decides whether to recreate a container: compute the hash from the file, compare it with the label, and if they match there is nothing to do. This is the mechanism behind every "Compose says `Running` and my change did not apply" - if your change does not alter the service's configuration, it does not alter the hash.
- **`container-number`** is the `-1` in the name, and what `--scale` counts up.
- **`oneoff = False`** separates these from `docker compose run` containers, which carry `True` and are excluded from `ps`.
- **`image`** records the image **ID** that was used, not the tag, so Compose can tell that `nginx:alpine` now points somewhere else.
- **`version`** is the Compose that made it, which matters when two machines run different versions against one host.
- **`maintainer`** is not Compose's at all - it came from the image. Compose's labels are the `com.docker.compose.*` ones, and a label from the image sits beside them.

Networks and volumes carry a smaller set of the same thing:

```console runnable
$ docker network inspect site-blue_front -f '{{json .Labels}}' | jq -r 'to_entries[] | "\(.key) = \(.value)"'
com.docker.compose.config-hash = 863c033d9153d9e03ae56847525530430a66527548551dda3bb7422577b898ae
com.docker.compose.network = front
com.docker.compose.project = site-blue
com.docker.compose.version = 5.5.1
$ docker volume inspect site-blue_data -f '{{json .Labels}}' | jq -r 'to_entries[] | "\(.key) = \(.value)"'
com.docker.compose.config-hash = 28b24b243e2e09833b39925d5be3dfa33c4cbe25f8cf2ce57a9884e4c32cc3a0
com.docker.compose.project = site-blue
com.docker.compose.version = 5.5.1
com.docker.compose.volume = data
```

`com.docker.compose.network = front` and `com.docker.compose.volume = data` are the names **in the file**, next to the prefixed names on the objects - which is how `down` knows that `site-blue_front` is this project's `front` and not something you made by hand. Remove those labels and Compose can no longer find the object; add them to something you created yourself and `down` will delete it.

Delete the file and the column still shows its path, because the path is on the container; move the project and the old path stays until something recreates the container.

STATUS summarises every container in the project, so a project that is partly up names both states with a count each:

```console runnable
$ docker compose ls -a
NAME                STATUS                  CONFIG FILES
myshop              exited(1), running(1)   /home/learner/lab/proj/My.Shop/compose.yaml
```

One container exited and one is running - one project, one row, both states. This is also why `running(1)` on its own is worth reading carefully: it means every container in the project is running, not that the project has one container.

For anything that has to parse this, ask for JSON instead of the columns:

```console runnable
$ docker compose ls --format json | jq
[
  {
    "Name": "myshop",
    "Status": "running(1)",
    "ConfigFiles": "/home/learner/lab/proj/My.Shop/compose.yaml"
  }
]
```

Three keys matching the three columns, with `ConfigFiles` as one string - it is comma-separated when a project was created from several files with `-f`.

Because Compose finds containers by label, commands that act on what exists work from any directory once you name the project:

```console runnable
$ cd /
$ docker compose -p site-blue ps --format '{{.Name}} {{.State}}'
site-blue-web-1 running
$ docker compose -p site-blue logs --tail 1
web-1  | 172.18.0.1 - - [08/Oct/2026:15:24:18 +0000] "GET / HTTP/1.1" 200 896 "-" "curl/8.14.1"
$ docker compose -p site-blue down -v
[…]
```

Commands that create things, such as `up` and `run`, still need the file - and say so, with a status worth checking:

```console runnable
$ docker compose -p nofile up -d
no configuration file provided: not found
$ echo $?
1
$ docker compose -f /home/learner/lab/proj/My.Shop/compose.yaml -p withf up -d
 Container withf-web-1 Started
$ echo $?
0
$ docker inspect withf-web-1 -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}'
/home/learner/lab/proj/My.Shop
```

`-f` with a path makes `up` work from anywhere, and note the `working_dir` label: it is the **file's** directory, not the one you ran the command in. Every relative path in the file - a build context, a bind mount, an `env_file` - resolves against that, so `-f` from elsewhere behaves exactly as if you had been standing in the project directory.

Two commands do *not* fail on a project that does not exist, which is worth knowing before you write a script around them:

```console runnable
$ docker compose -p nothere ps
NAME      IMAGE     COMMAND   SERVICE   CREATED   STATUS    PORTS
$ echo $?
0
$ docker compose -p nothere down
WARN[0000] Warning: No resource found to remove for project "nothere".
$ echo $?
0
```

`ps` on nothing is an empty table, and `down` on nothing is a warning - both exit `0`. So `down` is safe to run twice and safe to run on a name you are not sure about, and `ps` tells you a project is absent only by the absence of rows. Count the rows; do not check the status.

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
- **`external` networks and volumes**, which all instances share by design, and which `down -v` will not remove.

Make those configurable with variables, and give each instance its name and values:

```yaml
services:
  web:
    image: nginx:alpine
    ports: ["${WEB_PORT:-8080}:80"]
    volumes: [data:/usr/share/nginx/html/data]
    networks: [front]
volumes:
  data:
networks:
  front:
```

```console runnable
$ WEB_PORT=8171 docker compose -p site-blue up -d
$ WEB_PORT=8172 docker compose -p site-green up -d
$ docker ps --format '{{.Names}}  {{.Ports}}'
site-blue-web-1  0.0.0.0:8171->80/tcp, [::]:8171->80/tcp
site-green-web-1  0.0.0.0:8172->80/tcp, [::]:8172->80/tcp
$ docker volume ls -q; docker network ls --format '{{.Name}}' | grep site
site-blue_data
site-green_data
site-blue_front
site-green_front
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8171
200
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:8172
200
```

Two containers, two volumes, two networks, two ports, one file. Nothing is shared and nothing had to be renamed.

For instances you keep, write each one's values to its own file and pass it with `--env-file`, as the [[compose]] module showed, instead of typing them each time.

### The three collisions, each one measured

**A host port that is taken** fails at the last possible moment - after the network and the container already exist:

```console runnable
$ WEB_PORT=8171 docker compose -p site-third up -d
 Network site-third_default  Created
 Container site-third-web-1  Created
 Container site-third-web-1  Starting
Error response from daemon: failed to set up container networking: driver failed programming
external connectivity on endpoint site-third-web-1 (1f63e5f27b7d…): Bind for 0.0.0.0:8171 failed:
port is already allocated
$ echo $?
1
$ docker compose -p site-third ps
NAME      IMAGE     COMMAND   SERVICE   CREATED   STATUS    PORTS
$ docker compose -p site-third ps -a --format '{{.Name}} {{.State}}'
site-third-web-1 created
```

Read those last two commands together. `ps` shows nothing and `ps -a` shows a container in state **`created`** - made, never started, invisible to the command you would naturally run to see what happened. The project is now half-built: a network, and a container that has never run. Free the port and the next `up` does not create anything, it just starts what is there:

```console runnable
$ docker compose -p site-blue down -v
$ WEB_PORT=8171 docker compose -p site-third up -d
 Container site-third-web-1  Starting
 Container site-third-web-1  Started
$ echo $?
0
```

No `Creating` line - the container from the failed attempt was reused. Which is convenient here and confusing when the failure was yesterday and the file has changed since.

**A `container_name`** fails earlier, and leaves something different behind:

```console runnable
$ docker compose -f cn.yaml -p cn-one up -d
 Container fixed-web  Started
$ docker compose -f cn.yaml -p cn-two up -d
 Network cn-two_default  Created
 Container fixed-web  Creating
Error response from daemon: Conflict. The container name "/fixed-web" is already in use by
container "a90238fa7eb9…". You have to remove (or rename) that container to be able to reuse
that name.
$ echo $?
1
$ docker compose -f cn.yaml -p cn-two ps -a --format '{{.Name}}'
$ docker network ls --format '{{.Name}}' | grep cn-two
cn-two_default
$ docker inspect fixed-web -f '{{index .Config.Labels "com.docker.compose.project"}}'
cn-one
```

`ps -a` is empty this time - the container was never created, so `cn-two` owns no containers - but `cn-two_default` **was** created and stays. A network nobody will ever use, which `docker compose ls` will not show you because the project has no containers to find it by. That is how a host accumulates orphan networks: failed `up` attempts, each leaving one.

And the container that does exist belongs to `cn-one`. `container_name` takes the name out of the project's hands entirely, which is why a file that sets it can only ever have one instance - and why the advice in [[compose]] to leave it out is not style but a constraint.

**An external volume** does not collide at all; it is shared, which is either the point or a surprise:

```console runnable
$ docker volume create shared-data
$ docker compose -f ext.yaml -p ext-a up -d        # both append to /d/log.txt
$ docker compose -f ext.yaml -p ext-b up -d
$ docker compose -f ext.yaml -p ext-a exec w cat /d/log.txt
written by ac9fbc8154b2
written by f8d595f30fd8
```

Two projects, one file, each writing its own hostname - and both lines are in one file, because `external: true` means "this volume is not mine, use the one that exists". No prefix, no isolation. `down -v` then does the other half of the surprise:

```console runnable
$ docker compose -f ext.yaml -p ext-a down -v
 Network ext-a_default  Removed
$ docker volume ls -q | grep shared-data
shared-data
$ docker compose -f ext.yaml -p ext-b ps --format '{{.State}}'
running
```

`-v` removes the volumes the project **created**, and it created none - so an external volume survives `down -v`, which is the right behaviour and the opposite of what `-v` suggests. The other instance is untouched and still running on it. If you want the data gone, `docker volume rm` it yourself, after every project using it is down.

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
  `~/lab/cid/site/compose.yaml` publishes **web** on the fixed host port 8170. Change it so the host port comes from the variable **WEB_PORT**, defaulting to 8170. Then run two instances of that file from its directory: project **site-blue** on port **8171** and project **site-green** on port **8172**. No other project should run from that file.
hints:
  - "`ports: [\"${WEB_PORT:-8170}:80\"]`."
  - "`WEB_PORT=8171 docker compose -p site-blue up -d`, and the same for green."
setup: |
  for p in site site-blue site-green; do docker compose -p $p down >/dev/null 2>&1; done
  rm -rf /home/learner/lab/cid/site && mkdir -p /home/learner/lab/cid/site
  printf 'services:\n  web:\n    image: nginx:alpine\n    ports: ["8170:80"]\n' > /home/learner/lab/cid/site/compose.yaml
checks:
  - name: The host port comes from WEB_PORT, with 8170 as the default
    run: cd /home/learner/lab/cid/site && WEB_PORT=9999 docker compose config --format json | jq -r '.services.web.ports[0].published' && env -u WEB_PORT docker compose config --format json | jq -r '.services.web.ports[0].published'
    expect: |-
      9999
      8170
  - name: Exactly site-blue and site-green run from the file
    run: docker compose ls -a --format json | jq -r '.[] | select(.ConfigFiles == "/home/learner/lab/cid/site/compose.yaml") | .Name' | sort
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
  cd /home/learner/lab/cid/site
  cat > compose.yaml <<'EOF'
  services:
    web:
      image: nginx:alpine
      ports: ["${WEB_PORT:-8170}:80"]
  EOF
  WEB_PORT=8171 docker compose -p site-blue up -d
  WEB_PORT=8172 docker compose -p site-green up -d
  cd ~
```

```mistakes Common mistakes
- **Renaming the directory of a running project.** The next `up` computes a new name and starts a second copy beside the first; `down` with the old name, or pin it with `name:`.
- **A fixed host port or `container_name` in a file you run twice.** Make them variables.
- **Expecting `name:` to beat `COMPOSE_PROJECT_NAME`.** The variable wins, even from `.env`; only `-p` beats it.
- **Running `up -p` from the wrong directory.** `up` reads the file where you are; use `-f` or `cd` first. With no file at all it exits `1` with `no configuration file provided: not found`.
- **Looking for the wreckage of a failed `up` with `ps`.** A port collision leaves a container in state `created`, which only `ps -a` shows, and the next `up` reuses it instead of creating a new one.
- **Leaving the networks of failed `up` attempts behind.** A `container_name` conflict creates `<project>_default` and no container, so the project has nothing for `docker compose ls` to find it by, and the network stays until you prune it.
- **Expecting `down -v` to delete an external volume.** `-v` removes only what the project created; an `external: true` volume survives, with every instance's data in it.
- **Scripting around `docker compose ps` or `down` exit codes.** Both exit `0` on a project that does not exist - `ps` prints a header and `down` prints a warning.
- **Editing a service without changing its configuration and expecting a recreate.** `up` compares `com.docker.compose.config-hash`; if the resolved configuration is identical, there is nothing to do.
```
