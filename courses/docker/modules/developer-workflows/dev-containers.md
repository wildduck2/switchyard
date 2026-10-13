---
id: dev-containers
title: Dev containers
summary: "A dev container is a development environment described in `devcontainer.json`: the image, the tools, the settings and the commands that prepare it, next to the code. Editors such as VS Code and services such as Codespaces read it; underneath, they run Docker. Use the reference CLI in the sandbox to bring environments up from an image, a Dockerfile with Features and a Compose file, and read exactly what it asked Docker to do: the mounts, the labels, the generated Dockerfile, the images it built and the order of its lifecycle commands."
minutes: 24
objectives:
  - Write a devcontainer.json from an image, and bring it up and use it with the devcontainer CLI
  - Explain what the CLI runs in Docker, the labels it finds its container by, and the images it builds
  - Order the lifecycle commands and choose between containerEnv and remoteEnv, and appPort and forwardPorts
  - Add Features, local and published, pin them with the lockfile, and run a dev container from a Compose file
sources:
  - title: "Development Containers: devcontainer.json reference"
    url: https://containers.dev/implementors/json_reference/
  - title: "Development Containers: Features"
    url: https://containers.dev/implementors/features/
  - title: "Dev Container CLI"
    url: https://github.com/devcontainers/cli
resources:
  - title: "VS Code: Developing inside a Container"
    url: https://code.visualstudio.com/docs/devcontainers/containers
    kind: guide
    note: "The editor side: reopening a folder in a container, port forwarding and extensions."
  - title: "Available Features"
    url: https://containers.dev/features
    kind: reference
    note: "The published Features and the registries they come from."
  - title: "Development Containers specification"
    url: https://containers.dev/implementors/spec/
    kind: reference
    note: "How a tool must merge metadata, order lifecycle commands and treat the remote user."
---

## An environment next to the code

Everything a project needs to be worked on, the language runtime, the tools, the environment variables and the setup commands, can be written down in `.devcontainer/devcontainer.json`. A tool that supports the [Development Containers specification](https://containers.dev/) reads it and gives you a container with all of that and your code mounted in it. VS Code's Dev Containers extension, JetBrains IDEs and GitHub Codespaces are such tools. The specification's reference implementation is a command-line tool, `devcontainer`, from the npm package `@devcontainers/cli`. It is what the sandbox has, version 0.89.0:

```console runnable
$ devcontainer --help
devcontainer <command>

Commands:
  devcontainer up                   Create and run dev container
  devcontainer set-up               Set up an existing container as a dev container
  devcontainer build [path]         Build a dev container image
  devcontainer run-user-commands    Run user commands
  devcontainer read-configuration   Read configuration
  devcontainer outdated             Show current and available versions
  devcontainer upgrade              Upgrade lockfile
  devcontainer features             Features commands
  devcontainer templates            Templates commands
  devcontainer exec <cmd> [args..]  Execute a command on a running dev container

Options:
  --help                          Show help  [boolean]
  --version                       Show version number  [boolean]
  --oci-auth-hardening            Restrict OCI bearer authentication realms, registry credential forwarding, and token redirects.  [boolean] [default: false]
  --allow-cross-origin-auth-host  Allow an OCI registry to use a cross-origin HTTPS authentication host. Format: <registry-host>=<auth-host>. May be repeated.  [array]

devcontainer@0.89.0 /usr/local/lib/devcontainers-cli
```

It needs Node.js 20 or later and a `docker` CLI; it does its work by running `docker` commands, which is why everything below can be followed with `docker ps` and `docker inspect`. The editors do the same with more on top: installing extensions in the container and forwarding ports to your machine.

## From an image

The smallest useful file names an image. In `~/hello/.devcontainer/devcontainer.json`:

```json
{
  "name": "hello-python",
  "image": "python:3.14-slim",
  "containerEnv": { "APP_ENV": "dev" },
  "postCreateCommand": "python --version > /tmp/created.txt",
  "forwardPorts": [8000]
}
```

- `name` is a display name for editors.
- `image` is the image to run. The alternatives are `build`, a Dockerfile, and `dockerComposeFile`, both below.
- `containerEnv` sets variables on the container itself.
- `postCreateCommand` runs in the container once, after it is created.
- `forwardPorts` asks the tool to forward the container's port 8000 to your machine.

The file is JSON with comments: `//` and `/* */` comments and trailing commas are allowed. `devcontainer up` finds it through `--workspace-folder`, the folder that holds `.devcontainer/`:

```console runnable
$ cd /home/learner/hello
$ devcontainer up --workspace-folder .
[2026-09-28T22:01:02.214Z] @devcontainers/cli 0.89.0. Node.js v24.18.1. linux 6.12.76-linuxkit arm64.
[2026-09-28T22:01:02.337Z] Start: Run: docker run --sig-proxy=false -a STDOUT -a STDERR --mount type=bind,source=/home/learner/hello,target=/workspaces/hello -l devcontainer.local_folder=/home/learner/hello -l devcontainer.config_file=/home/learner/hello/.devcontainer/devcontainer.json -e APP_ENV=dev --entrypoint /bin/sh -l devcontainer.metadata=[{"postCreateCommand":"python --version > /tmp/created.txt","containerEnv":{"APP_ENV":"dev"},"forwardPorts":[8000]}] python:3.14-slim -c echo Container started
…
[2026-09-28T22:01:02.417Z] Container started
[2026-09-28T22:01:02.474Z] Running the postCreateCommand from devcontainer.json...
{"outcome":"success","containerId":"cf34fb74a5e8234be0fb6cd2a58badb0335f1e8cd2471871d180230f330c0da1","remoteUser":"root","remoteWorkspaceFolder":"/workspaces/hello","ociAuthDiagnostics":{"authLookupWouldBeBlocked":false,"registryRedirectWouldPreventCredentialForwarding":false,"authServerRedirect":false}}
```

(The `…` is the rest of the `-c` script, shown below.) The timestamped lines are the log, on stderr; the last line is the result, one JSON object on stdout, so a script can read it with `2>/dev/null | jq`. While it runs, the CLI also reads the terminal: a line typed or pasted after `devcontainer up`, before its prompt came back, was swallowed and never ran, so paste one command at a time. `remoteUser` is the user tools run as inside, and `remoteWorkspaceFolder` is where the code is.

Read the `docker run` line piece by piece, because it is the whole trick:

- `--mount type=bind,source=/home/learner/hello,target=/workspaces/hello` mounts the folder at `/workspaces/<folder name>`, the default `workspaceFolder`. Edits on either side are the same files.
- `-l devcontainer.local_folder=/home/learner/hello` and `-l devcontainer.config_file=…` are how the CLI finds this container again. The next `up`, `exec` or editor looks for a container with these labels.
- `-e APP_ENV=dev` is `containerEnv`.
- `-l devcontainer.metadata=[…]` stores the configuration on the container, so a tool attaching later knows what to run.
- `--entrypoint /bin/sh … -c echo Container started…` replaces the image's command.

```console runnable
$ id=$(docker ps -q --filter label=devcontainer.local_folder=/home/learner/hello)
$ docker inspect $id --format '{{json .Config.Entrypoint}} {{json .Config.Cmd}}'
["/bin/sh"] ["-c","echo Container started\ntrap \"exit 0\" 15\n\nexec \"$@\"\nwhile sleep 1 & wait $!; do :; done","-"]
$ docker inspect $id --format '{{range .Mounts}}{{.Type}} {{.Source}} -> {{.Destination}}{{end}}'
bind /home/learner/hello -> /workspaces/hello
$ docker ps --filter id=$id --format '{{.Names}} {{.Image}} [{{.Ports}}] {{.Status}}'
stupefied_swirles python:3.14-slim [] Up 3 seconds
```

The replaced command prints `Container started`, sets `trap "exit 0" 15` so SIGTERM ends it at once with status 0, runs the image's command if one was passed (`exec "$@"`, none here), and otherwise sleeps in a loop forever. A development container must stay up while nothing runs in it; the image's own command, `python3` here, would exit at once. This is `"overrideCommand": true`, the default for image and Dockerfile configurations; set it to `false` when the image's command is the service you want to run. `docker stop` on it takes a second and exits with 0:

```console runnable
$ docker stop $id >/dev/null
$ docker ps -a --filter label=devcontainer.local_folder=/home/learner/hello --format '{{.Names}} {{.Status}}'
stupefied_swirles Exited (0) Less than a second ago
```

(it took 1 second, timed with `date`). A second `devcontainer up` finds the stopped container by its labels and starts it again, the same container `cf34fb74a5e8`, instead of creating one.

The Ports column is empty: **`forwardPorts` publishes nothing.** It is a request to the editor, which forwards the port through its own connection to the container. The CLI has no such connection, so here the port is only reachable from the container's network. `appPort`, below, is the property that publishes.

To work inside, `devcontainer exec` runs a command as the remote user, in the workspace folder, with the remote environment:

```console runnable
$ devcontainer exec --workspace-folder . sh -c 'pwd; ls; cat /tmp/created.txt; echo APP_ENV=$APP_ENV'
/workspaces/hello
up.err
Python 3.14.7
APP_ENV=dev
```

(`up.err` is a file in the folder, seen through the bind mount.) The postCreateCommand ran: `/tmp/created.txt` exists.

`read-configuration` prints the configuration as the CLI understood it, and where it will put the workspace:

```console runnable
$ devcontainer read-configuration --workspace-folder . 2>/dev/null | jq .workspace
{
  "workspaceFolder": "/workspaces/hello",
  "workspaceMount": "type=bind,source=/home/learner/hello,target=/workspaces/hello"
}
```

With `--include-merged-configuration` and a running container, it adds `mergedConfiguration`: this file merged with the metadata of the image and its Features, with every default filled in:

```console runnable
$ devcontainer read-configuration --workspace-folder . --include-merged-configuration 2>/dev/null | jq .mergedConfiguration
{
  "name": "hello-python",
  "image": "python:3.14-slim",
  "containerEnv": {
    "APP_ENV": "dev"
  },
  "forwardPorts": [
    8000
  ],
  "configFilePath": {
    "$mid": 1,
    "fsPath": "/home/learner/hello/.devcontainer/devcontainer.json",
    "path": "/home/learner/hello/.devcontainer/devcontainer.json",
    "scheme": "vscode-fileHost"
  },
  "init": false,
  "privileged": false,
  "onCreateCommands": [],
  "updateContentCommands": [],
  "postCreateCommands": [
    "python --version > /tmp/created.txt"
  ],
  "postStartCommands": [],
  "postAttachCommands": [],
  "remoteEnv": {},
  "portsAttributes": {}
}
```

Lifecycle commands become lists, because the image and each Feature can bring their own, and all of them run.

There is no `devcontainer down` or `stop`:

```console runnable
$ devcontainer down
…
Unknown argument: down
```

(the `…` is the help text it prints first; the exit status is 1). Stop or remove the container with Docker, found by its label:

```sh runnable
docker rm -f -v $(docker ps -aq --filter label=devcontainer.local_folder=/home/learner/hello)
```

## Lifecycle commands, environment and ports

A fuller file, in `~/shop`, with every lifecycle command appending its name to a log:

```json
{
  "name": "shop",
  "image": "python:3.14-slim",
  "containerEnv": { "APP_ENV": "dev" },
  "remoteEnv": { "EDITOR_ONLY": "yes" },
  "appPort": ["8081:8000"],
  "forwardPorts": [8000],
  "mounts": [{ "type": "volume", "source": "shop-pip-cache", "target": "/root/.cache/pip" }],
  "runArgs": ["--hostname", "shop-dev"],
  "initializeCommand": "echo initialize on $(hostname) >> /home/learner/shop/order.log",
  "onCreateCommand": "echo onCreate >> /workspaces/shop/order.log",
  "updateContentCommand": "echo updateContent >> /workspaces/shop/order.log",
  "postCreateCommand": "echo postCreate >> ${containerWorkspaceFolder}/order.log",
  "postStartCommand": ["sh", "-c", "echo postStart >> /workspaces/shop/order.log"],
  "postAttachCommand": { "a": "echo postAttach-a >> /workspaces/shop/order.log", "b": "echo postAttach-b >> /workspaces/shop/order.log" }
}
```

The first `up`, on node1:

```console runnable
$ devcontainer up --workspace-folder . 2>/dev/null
{"outcome":"success","containerId":"f873a49270614dcbb97d9fc74d832845b1e165c88724e275eac674893a6c1c37","remoteUser":"root",…}
$ cat order.log
initialize on node1
onCreate
updateContent
postCreate
postStart
postAttach-a
postAttach-b
```

| Command | Runs | When |
| --- | --- | --- |
| `initializeCommand` | on the **host**, where the CLI or editor runs | before anything else, on every `up` |
| `onCreateCommand` | in the container | once, right after it is created |
| `updateContentCommand` | in the container | after onCreate; cloud services also rerun it to refresh a prebuilt container |
| `postCreateCommand` | in the container | once, after the two above |
| `postStartCommand` | in the container | every time the container starts |
| `postAttachCommand` | in the container | every time a tool attaches |

`initialize on node1` proves where the first one ran: `hostname` printed the node's name, and it wrote to `~/shop`, a host path. Each command has three forms, all used above: a **string** runs in a shell; an **array** runs directly, without a shell; an **object** runs each of its values **in parallel**. `${containerWorkspaceFolder}` is one of the variables the CLI replaces, with `${localWorkspaceFolder}`, `${localEnv:NAME}` and `${containerEnv:NAME}`.

What runs on later `up`s, with the log emptied before each:

```console runnable
$ devcontainer up --workspace-folder . >/dev/null 2>&1; cat order.log   # container running
initialize on node1
postAttach-a
postAttach-b
$ docker stop $(docker ps -q --filter label=devcontainer.local_folder=/home/learner/shop) >/dev/null
$ devcontainer up --workspace-folder . >/dev/null 2>&1; cat order.log   # after a stop
initialize on node1
postStart
postAttach-b
postAttach-a
$ devcontainer up --workspace-folder . --remove-existing-container >/dev/null 2>&1; cat order.log
initialize on node1
onCreate
updateContent
postCreate
postStart
postAttach-a
postAttach-b
```

The create commands never run again for the same container; `postStart` runs after each start; `b` finished before `a` the second time, because they run at once. `--remove-existing-container` is how you apply a changed `devcontainer.json`: the container is recreated, so the create commands run again. Everything written only inside the container is lost with it, which is why dependencies belong in the image, a Feature or a volume.

The other properties, checked from outside and inside:

```console runnable
$ id=$(docker ps -q --filter label=devcontainer.local_folder=/home/learner/shop)
$ docker ps --filter id=$id --format '{{.Ports}}'
0.0.0.0:8081->8000/tcp, [::]:8081->8000/tcp
$ docker exec $id sh -c 'hostname; echo APP_ENV=$APP_ENV EDITOR_ONLY=$EDITOR_ONLY'
shop-dev
APP_ENV=dev EDITOR_ONLY=
$ devcontainer exec --workspace-folder . sh -c 'echo APP_ENV=$APP_ENV EDITOR_ONLY=$EDITOR_ONLY'
APP_ENV=dev EDITOR_ONLY=yes
$ docker inspect $id --format '{{range .Mounts}}{{.Type}} {{.Name}} -> {{.Destination}}{{println}}{{end}}'
bind  -> /workspaces/shop
volume shop-pip-cache -> /root/.cache/pip
```

- `appPort` **publishes**, like `-p`: `8081:8000` is in the Ports column. `forwardPorts` still published nothing.
- `runArgs` are passed to `docker run` as they are: `--hostname shop-dev`. Anything `docker run` accepts can go here, which also makes it the least portable property: it assumes a local Docker.
- `containerEnv` is on the container, so `docker exec` sees it. `remoteEnv` is only given to the processes the tool starts: `devcontainer exec` sees `EDITOR_ONLY=yes`, plain `docker exec` does not. Use `remoteEnv` for values that may change without recreating the container, such as a PATH addition, and `containerEnv` for everything else.
- `mounts` adds mounts in the `--mount` syntax, here a named volume that keeps pip's cache when the container is recreated. The volume stays after the container is removed; remove it with `docker volume rm shop-pip-cache`.

```quiz
id: env-kinds
question: "A dev container sets `\"remoteEnv\": { \"TOKEN_FILE\": \"/run/t\" }`. A teammate opens a shell with `docker exec -it <id> sh` and runs `echo $TOKEN_FILE`. What do they see?"
options:
  - text: "Nothing: remoteEnv is only given to processes the dev container tool starts"
    correct: true
  - text: "/run/t, because remoteEnv is set on the container"
    why: "That is containerEnv. remoteEnv is applied by the tool to its own processes."
  - text: "An error, because docker exec cannot enter a dev container"
    why: "It is an ordinary container; docker exec works."
  - text: "/run/t, but only after the container is recreated"
    why: "Recreating changes nothing for docker exec; the value is never on the container."
explain: "`devcontainer exec` and the editor's terminals get remoteEnv. Put values every process needs in containerEnv."
```

```quiz
id: ports-kinds
question: "With the devcontainer CLI, which property makes the container's port 8000 reachable on the host's port 8081?"
options:
  - text: "`\"appPort\": [\"8081:8000\"]`"
    correct: true
  - text: "`\"forwardPorts\": [8081]`"
    why: "forwardPorts is forwarded by an editor through its own connection; the CLI publishes nothing for it."
  - text: "`\"forwardPorts\": [\"8081:8000\"]`"
    why: "Same property: a request to the editor, not a published port."
  - text: "`\"portsAttributes\": { \"8000\": { \"label\": \"8081\" } }`"
    why: "portsAttributes only describes ports, for example their label or what to do when they open."
explain: "`appPort` becomes `-p` on `docker run`, and `runArgs` can publish too. `docker ps` shows the result."
```

## A Dockerfile and Features

`build` takes a Dockerfile instead of an image, with `context`, `args` and `target` if needed. **Features** add tools on top: self-contained units, each a folder with a `devcontainer-feature.json` and an `install.sh`, that a tool installs into the image at build time. A local one, next to the configuration in `~/dc2/.devcontainer/`:

```json
{
  "name": "with-feature",
  "build": { "dockerfile": "Dockerfile" },
  "features": {
    "./greeter": { "greeting": "hi" }
  },
  "remoteUser": "dev",
  "postStartCommand": "date +%s > /tmp/started.txt"
}
```

```dockerfile
FROM python:3.14-slim
RUN useradd -m -u 1000 dev
```

`greeter/devcontainer-feature.json` declares one option with a default, and a variable for the container:

```json
{
  "id": "greeter",
  "version": "1.0.0",
  "name": "Greeter",
  "options": {
    "greeting": { "type": "string", "default": "hello", "description": "What to say" }
  },
  "containerEnv": { "GREETER_INSTALLED": "yes" }
}
```

and `greeter/install.sh` installs a command:

```sh
#!/bin/sh
set -e
echo "greeter: GREETING=$GREETING, running as $(id -un), remote user $_REMOTE_USER"
printf "#!/bin/sh\necho %s from the greeter feature\n" "$GREETING" > /usr/local/bin/greet
chmod +x /usr/local/bin/greet
```

`devcontainer up` builds before it runs. The log, shortened:

```console
[2026-09-28T21:46:19.835Z] Resolving Feature dependencies for './greeter'...
[2026-09-28T21:46:19.849Z] Start: Run: docker buildx build --load --build-arg BUILDKIT_INLINE_CACHE=1 -f /tmp/devcontainercli-learner/container-features/0.89.0-1790631979834/Dockerfile-with-features -t vsc-dc2-1b89183de402d96c12fe9cb4f75652ff4026ed99fe76b512d60d3b57ca1bc702 --target dev_containers_target_stage --build-context dev_containers_feature_content_source=/tmp/devcontainercli-learner/container-f…
…
#8 [dev_container_auto_added_stage_label 2/2] RUN useradd -m -u 1000 dev
…
#14 [dev_containers_target_stage 4/4] RUN --mount=type=bind,from=dev_containers_feature_content_source,source=greeter_0,target=/tmp/build-features-src/greeter_0     cp -ar /tmp/build-features-src/greeter_0 /tmp/dev-co…
[2026-09-28T21:46:20.755Z] #14 0.137 greeter: GREETING=hi, running as root, remote user dev
…
[2026-09-28T21:46:21.086Z] Container started
[2026-09-28T21:46:21.156Z] Running the postStartCommand from devcontainer.json...
```

The CLI wrote a new Dockerfile, `Dockerfile-with-features`, under `/tmp/devcontainercli-learner/`, and built it with Buildx. That file, as written (its blank lines shortened):

```dockerfile
ARG _DEV_CONTAINERS_BASE_IMAGE=scratch
FROM python:3.14-slim AS dev_container_auto_added_stage_label
RUN useradd -m -u 1000 dev

ARG _DEV_CONTAINERS_BASE_IMAGE=scratch

FROM $_DEV_CONTAINERS_BASE_IMAGE AS dev_containers_feature_content_normalize
USER root
COPY --from=dev_containers_feature_content_source devcontainer-features.builtin.env /tmp/build-features/
RUN chmod -R 0755 /tmp/build-features/

FROM $_DEV_CONTAINERS_BASE_IMAGE AS dev_containers_target_stage

USER root

RUN mkdir -p /tmp/dev-container-features
COPY --from=dev_containers_feature_content_normalize /tmp/build-features/ /tmp/dev-container-features

RUN \
echo "_CONTAINER_USER_HOME=$( (command -v getent >/dev/null 2>&1 && getent passwd 'root' || grep -E '^root|^[^:]*:[^:]*:root:' /etc/passwd || true) | cut -d: -f6)" >> /tmp/dev-container-features/devcontainer-features.builtin.env && \
echo "_REMOTE_USER_HOME=$( (command -v getent >/dev/null 2>&1 && getent passwd 'dev' || grep -E '^dev|^[^:]*:[^:]*:dev:' /etc/passwd || true) | cut -d: -f6)" >> /tmp/dev-container-features/devcontainer-features.builtin.env

ENV GREETER_INSTALLED="yes"
RUN --mount=type=bind,from=dev_containers_feature_content_source,source=greeter_0,target=/tmp/build-features-src/greeter_0 \
    cp -ar /tmp/build-features-src/greeter_0 /tmp/dev-container-features \
 && chmod -R 0755 /tmp/dev-container-features/greeter_0 \
 && cd /tmp/dev-container-features/greeter_0 \
 && chmod +x ./devcontainer-features-install.sh \
 && ./devcontainer-features-install.sh \
 && rm -rf /tmp/dev-container-features/greeter_0

ARG _DEV_CONTAINERS_IMAGE_USER=root
USER $_DEV_CONTAINERS_IMAGE_USER

LABEL devcontainer.metadata="[ \
{\"id\":\"./greeter\"}, \
{\"postStartCommand\":\"date +%s > /tmp/started.txt\",\"remoteUser\":\"dev\"} \
]"
```

Everything in it is ordinary Dockerfile, from [[writing-dockerfiles]] and [[buildkit-builds]]:

- Your Dockerfile becomes the first stage. The CLI passes its image as the build argument `_DEV_CONTAINERS_BASE_IMAGE`, so the last stage starts from it.
- The Features' files come from a **named build context**, `--build-context dev_containers_feature_content_source=…`, and each is used through a bind mount, then deleted: the Feature's files are not left in the image, only what its `install.sh` did.
- Each Feature is one `RUN`, as **root**, whatever `remoteUser` is. Its `containerEnv` became an `ENV` line before it.
- The configuration went into the `devcontainer.metadata` label of the image, so an image built this way carries its settings with it.

The Feature's `install.sh` is not run directly. The CLI wraps it in `devcontainer-features-install.sh`, which prints a banner, loads two files of variables, and runs it:

```sh
set -a
. ../devcontainer-features.builtin.env
. ./devcontainer-features.env
set +a

chmod +x ./install.sh
./install.sh
```

`devcontainer-features.env` holds the options, with names turned into upper case: `greeting` became `GREETING="hi"`. `devcontainer-features.builtin.env` holds `_CONTAINER_USER=root` and `_REMOTE_USER=dev`, and the two `_…_HOME` lines the `RUN` above appended. That is why the log said `GREETING=hi, running as root, remote user dev`: an install script that sets something up for the user, such as a shell profile, uses `$_REMOTE_USER` and `$_REMOTE_USER_HOME`.

Inside, as the remote user:

```console runnable
$ devcontainer exec --workspace-folder . sh -c 'id; greet; echo GREETER_INSTALLED=$GREETER_INSTALLED; cat /tmp/started.txt; pwd'
uid=1000(dev) gid=1000(dev) groups=1000(dev)
hi from the greeter feature
GREETER_INSTALLED=yes
1790631981
/workspaces/dc2
```

## Two images, and your UID

The build left two images:

```console runnable
$ docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}' | grep vsc
vsc-dc2-1b89183de402d96c12fe9cb4f75652ff4026ed99fe76b512d60d3b57ca1bc702-uid:latest 8e826074b448 204MB
vsc-dc2-1b89183de402d96c12fe9cb4f75652ff4026ed99fe76b512d60d3b57ca1bc702:latest ded7db4b08e0 204MB
```

`vsc-<folder>-<hash>` is the image with the Features. The `-uid` one, the one the container runs, adds a layer that changes the remote user's UID and GID to **yours**, the user who ran the CLI, so that files created in the bind-mounted workspace belong to you on the host. Its layer, from `docker history --no-trunc`, is a shell script run with build arguments:

```text
RUN |3 REMOTE_USER=dev NEW_UID=1000 NEW_GID=1000 /bin/sh -c eval $(sed -n "s/${REMOTE_USER}:[^:]*:\([^:]*\):\([^:]*\):[^:]*:\([^:]*\).*/OLD_UID=\1;OLD_GID=\2;HOME_FOLDER=\3/p" /etc/passwd);
eval $(sed -n "s/\([^:]*\):[^:]*:${NEW_UID}:.*/EXISTING_USER=\1/p" /etc/passwd);
eval $(sed -n "s/\([^:]*\):[^:]*:${NEW_GID}:.*/EXISTING_GROUP=\1/p" /etc/group);
if [ -z "$OLD_UID" ]; then   echo "Remote user not found in /etc/passwd ($REMOTE_USER).";
elif [ "$OLD_UID" = "$NEW_UID" -a "$OLD_GID" = "$NEW_GID" ]; then   echo "UIDs and GIDs are the same ($NEW_UID:$NEW_GID).";
elif [ "$OLD_UID" != "$NEW_UID" -a -n "$EXISTING_USER" ]; then   echo "User with UID exists ($EXISTING_USER=$NEW_UID).";
else   if [ "$OLD_GID" != "$NEW_GID" -a -n "$EXISTING_GROUP" ]; then    echo "Group with GID exists ($EXISTING_GROUP=$NEW_GID).";
  NEW_GID="$OLD_GID";
 fi;
 echo "Updating UID:GID from $OLD_UID:$OLD_GID to $NEW_UID:$NEW_GID.";
 sed -i -e "s/\(${REMOTE_USER}:[^:]*:\)[^:]*:[^:]*/\1${NEW_UID}:${NEW_GID}/" /etc/passwd;
 if [ "$OLD_GID" != "$NEW_GID" ]; then    sed -i -e "s/\([^:]*:[^:]*:\)${OLD_GID}:/\1${NEW_GID}:/" /etc/group;
 fi;
 chown -R $NEW_UID:$NEW_GID $HOME_FOLDER;
fi; # buildkit
```

(one line in the output, split at `;` here). It was run by the learner on node1, UID and GID 1000, so `NEW_UID=1000 NEW_GID=1000`; `dev` is already 1000:1000 in the image, so the script took the `UIDs and GIDs are the same` branch and changed nothing: `dev` stayed 1000, as `id` showed. The same configuration, copied to `/home/coder/dc3` and brought up by a user `coder` with UID 1500:

```console runnable
$ sudo su coder -c 'cd /home/coder/dc3 && devcontainer up --workspace-folder . >/dev/null 2>&1 && devcontainer exec --workspace-folder . sh -c "id; ls -lan /workspaces/dc3; touch /workspaces/dc3/made-inside"'
uid=1500(dev) gid=1500(dev) groups=1500(dev)
total 4
drwxr-xr-x 3 1500 1500   60 Sep 28 21:46 .
drwxr-xr-x 3    0    0 4096 Sep 28 21:46 ..
drwxr-xr-x 3 1500 1500  120 Sep 28 21:46 .devcontainer
$ sudo ls -ln /home/coder/dc3/made-inside
-rw-rw-rw- 1 1500 1500 0 Sep 28 21:46 /home/coder/dc3/made-inside
```

Its `-uid` image was built with `NEW_UID=1500 NEW_GID=1500`, `dev` became 1500, and the file created inside belongs to `coder` on the host. That is the problem [[storage]] described for bind mounts, solved by rewriting `/etc/passwd` in a layer. It happens only on Linux hosts and only when a `remoteUser` or `containerUser` is set (the `hello` example had neither, so no `-uid` image was built), and `"updateRemoteUserUID": false` turns it off. On Docker Desktop, file sharing already maps ownership, as [[docker-desktop]] showed.

## Published Features

A Feature published to a registry is referenced by its OCI address and a major version:

```json
{
  "image": "python:3.14-slim",
  "features": {
    "ghcr.io/devcontainers/features/git:1": { "version": "os-provided" }
  }
}
```

It is an OCI artifact, like the signatures and SBOMs in [[supply-chain-security]]: a manifest whose single layer is the Feature's folder as a tarball. `devcontainer features info` reads it (Node's `DEP0169` deprecation warning and the box drawing around the headings left out):

```console runnable
$ devcontainer features info manifest ghcr.io/devcontainers/features/git:1
Manifest
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.devcontainers",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2
  },
  "layers": [
    {
      "mediaType": "application/vnd.devcontainers.layer.v1+tar",
      "digest": "sha256:6b7e077c4182c53f733824262a0ef4982be5207b0b2b42ec34eea1efdfd0e668",
      "size": 19968,
      "annotations": {
        "org.opencontainers.image.title": "devcontainer-feature-git.tgz"
      }
    }
  ],
  "annotations": {
    "dev.containers.metadata": "{\"id\":\"git\",\"version\":\"1.3.8\",\"name\":\"Git (from source)\",…,\"options\":{\"version\":{\"type\":\"string\",\"proposals\":[\"latest\",\"system\",\"os-provided\"],\"default\":\"os-provided\",\"description\":\"Select or enter a Git version.\"},\"ppa\":{\"type\":\"boolean\",\"default\":true,\"description\":\"Install from PPA if available (only supported for Ubuntu distributions)\"}},…,\"installsAfter\":[\"ghcr.io/devcontainers/features/common-utils\"]}",
    "com.github.package.type": "devcontainer_feature"
  }
}

Canonical Identifier
ghcr.io/devcontainers/features/git@sha256:fd75977de13a9979000e0e78baf949adb0ca71d2398995fa22e0a36d7e7e7fe2
```

(the `…` inside the annotation stands for its description, documentation URL and editor customizations). The config blob is 2 bytes, `{}`; the options and `installsAfter`, which orders Features, live in the annotation, so a tool can read them without downloading the layer. `features info tags` lists the versions, ending with `1.3.8`; `:1` means the newest `1.x`.

`devcontainer up` took 18.93 seconds here and wrote a **lockfile** beside the configuration, `devcontainer-lock.json`:

```json
{
  "features": {
    "ghcr.io/devcontainers/features/git:1": {
      "version": "1.3.8",
      "resolved": "ghcr.io/devcontainers/features/git@sha256:fd75977de13a9979000e0e78baf949adb0ca71d2398995fa22e0a36d7e7e7fe2",
      "integrity": "sha256:fd75977de13a9979000e0e78baf949adb0ca71d2398995fa22e0a36d7e7e7fe2"
    }
  }
}
```

Committed, it pins `:1` to that digest for everyone, as a digest pins an image. The CLI writes it by default; `--frozen-lockfile` fails the `up` if it is missing or would change, which is what CI wants, and `--no-lockfile` turns it off. Local Features are not locked: the lockfile of `dc2` is `{"features": {}}`. To see what newer versions exist, and to update the lock:

```console runnable
$ devcontainer outdated --workspace-folder .
…
Feature                             Current  Wanted  Latest
ghcr.io/devcontainers/features/git  1.3.8    1.3.8   1.3.8
```

(`…` is the version line and Node's warning). `devcontainer upgrade --workspace-folder .` rewrites the lock to the wanted versions. And the Feature worked: `devcontainer exec --workspace-folder . git --version` printed `git version 2.47.3`, the Debian package, because `os-provided` installs the distribution's Git.

```quiz
id: feature-runs
question: "A Feature's `install.sh` writes a shell alias into the remote user's `~/.bashrc`. The remote user is `dev`. Where and as whom does the script run?"
options:
  - text: "At image build time, as root; it finds dev's home in `$_REMOTE_USER_HOME`"
    correct: true
  - text: "When the container starts, as dev"
    why: "Features run in a RUN step of the generated Dockerfile, not at start."
  - text: "At build time, as dev, because remoteUser is dev"
    why: "Each Feature's RUN is preceded by USER root."
  - text: "On the host, before the build"
    why: "That is initializeCommand. Features run inside the image being built."
explain: "The wrapper loads `_REMOTE_USER`, `_REMOTE_USER_HOME` and the options as variables before running install.sh as root."
```

## From a Compose file

When the project already has a Compose file, the dev container can be one of its services. In `~/dc5/.devcontainer/compose.yaml`:

```yaml
services:
  app:
    image: python:3.14-slim
    command: sleep infinity
    volumes:
      - ..:/workspace:cached
  web:
    image: python:3.14-slim
    command: python -m http.server 8080 --directory /srv
    volumes:
      - ..:/srv:ro
```

and `devcontainer.json`:

```json
{
  "name": "compose-dev",
  "dockerComposeFile": "compose.yaml",
  "service": "app",
  "runServices": ["app", "web"],
  "workspaceFolder": "/workspace",
  "shutdownAction": "stopCompose"
}
```

- `dockerComposeFile` is relative to `devcontainer.json`, and can be a list of files merged as `-f` merges them.
- `service` is the one you work in; `runServices` the ones to start, all of them by default.
- The workspace is **not mounted for you** with Compose: the service's own volume, `..:/workspace`, does it, and `workspaceFolder` says where it is.
- `shutdownAction` tells an editor what to do when you close it: `stopCompose`, the default for Compose, stops the project; `none` leaves it running. The CLI has no close, so it ignores it.

The log shows the Compose commands:

```console
[2026-09-28T21:47:55.249Z] Start: Run: docker compose -f /home/learner/dc5/.devcontainer/compose.yaml --profile * config
[2026-09-28T21:47:55.330Z] Start: Run: docker compose --project-name dc5_devcontainer -f /home/learner/dc5/.devcontainer/compose.yaml build app web
[2026-09-28T21:47:55.376Z] Start: Run: docker compose --project-name dc5_devcontainer -f /home/learner/dc5/.devcontainer/compose.yaml -f /tmp/devcontainercli-learner/docker-compose/docker-compose.devcontainer.containerFeatures-1790632075375-839a91b6-efe2-44bf-a620-1cc0ea475637.yml up -d app web
{"outcome":"success","containerId":"adfb6dcf4947b5d9ad79793cf66a1d1ea1552d37f7b28d992d67bdf0f6af38fc","composeProjectName":"dc5_devcontainer","remoteUser":"root","remoteWorkspaceFolder":"/workspace",…}
```

The project is named `<folder>_devcontainer`. The CLI added a Compose file of its own, merged last:

```yaml
services:
  'app':
    entrypoint: ["/bin/sh", "-c", "echo Container started\n
trap \"exit 0\" 15\n
\n
exec \"$$@\"\n
while sleep 1 & wait $$!; do :; done", "-"]
    labels:
      - 'devcontainer.local_folder=/home/learner/dc5'
      - 'devcontainer.config_file=/home/learner/dc5/.devcontainer/devcontainer.json'
      - 'devcontainer.metadata=[{"shutdownAction":"stopCompose"}]'
```

The same keep-alive entrypoint and labels, for the `app` service only (`$$` is Compose's escape for `$`). With the entrypoint replaced, the service's `command`, `sleep infinity`, is passed to it and run by `exec "$@"`. Both services run, and the dev container reaches the other one by its service name:

```console runnable
$ docker ps --format '{{.Names}} {{.Image}} {{.Status}}' | grep dc5
dc5_devcontainer-web-1 python:3.14-slim Up Less than a second
dc5_devcontainer-app-1 python:3.14-slim Up Less than a second
$ devcontainer exec --workspace-folder . sh -c 'pwd; python -c "import urllib.request; print(urllib.request.urlopen(\"http://web:8080/index.html\").read())"'
/workspace
b'hi\n'
```

Take it down as any project: `docker compose -p dc5_devcontainer down`.

## Building ahead

Building on every laptop is slow. `devcontainer build` builds the same image once, to push and share:

```sh runnable
devcontainer build --workspace-folder . --image-name registry.example.com/team/dev:1 --push
```

Its other flags are Buildx's: `--platform`, `--cache-from`, `--cache-to`, `--label`, `--output`. Because the configuration is in the image's `devcontainer.metadata` label, a `devcontainer.json` that names that image gets the Features and settings without building. `up --prebuild` stops after `onCreateCommand` and `updateContentCommand`, the part of the setup a prebuild does ahead of time.

```command
id: dc-exec
question: "Run `pytest` in the running dev container of the current folder, as its remote user."
accept:
  - devcontainer exec --workspace-folder . pytest
pattern: '^devcontainer exec --workspace-folder \.\/? pytest$'
placeholder: devcontainer …
```

```command
id: dc-recreate
question: "You changed `devcontainer.json`. Bring the dev container of the current folder up again, recreating the container."
accept:
  - devcontainer up --workspace-folder . --remove-existing-container
  - devcontainer up --remove-existing-container --workspace-folder .
pattern: '^devcontainer up (--workspace-folder \.\/? --remove-existing-container|--remove-existing-container --workspace-folder \.\/?)$'
placeholder: devcontainer …
```

## Practice

```task
id: dev-env
title: A dev container for a Python project
goal: |
  Write `~/lab/dev/.devcontainer/devcontainer.json` and bring the dev container up with the devcontainer CLI. It must:

  - run `python:3.14-slim`
  - have `APP_ENV=dev` in the container's own environment, where `docker exec` sees it
  - keep pip's cache, `~/.cache/pip`, in a named volume `lab-dev-cache`
  - publish the container's port 8000 on the node's port 8082
  - write `python --version` to `/tmp/created.txt` once, when the container is created
hints:
  - "`containerEnv`, not `remoteEnv`, for a variable `docker exec` sees."
  - "`\"mounts\": [{ \"type\": \"volume\", \"source\": \"lab-dev-cache\", \"target\": \"~/.cache/pip\" }]`"
  - "`appPort` publishes; `forwardPorts` does not with the CLI."
  - "`devcontainer up --workspace-folder ~/lab/dev`, with `--remove-existing-container` after a change."
setup: |
  docker ps -aq --filter label=devcontainer.local_folder=/home/learner/lab/dev | xargs -r docker rm -f -v >/dev/null
  docker volume rm -f lab-dev-cache >/dev/null 2>&1
  rm -rf /home/learner/lab/dev && mkdir -p /home/learner/lab/dev
  printf 'print("hello from the dev container")\n' > /home/learner/lab/dev/app.py
  docker pull -q python:3.14-slim >/dev/null 2>&1
checks:
  - name: One dev container for ~/lab/dev runs
    run: docker ps -q --filter label=devcontainer.local_folder=/home/learner/lab/dev | wc -l
    expect: "1"
  - name: It runs python:3.14-slim
    run: docker inspect $(docker ps -q --filter label=devcontainer.local_folder=/home/learner/lab/dev) --format '{{.Config.Image}}'
    expect: python:3.14-slim
  - name: APP_ENV=dev is in the container's environment
    run: docker inspect $(docker ps -q --filter label=devcontainer.local_folder=/home/learner/lab/dev) --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -x APP_ENV=dev
    expect: APP_ENV=dev
  - name: pip's cache is the named volume lab-dev-cache
    run: docker inspect $(docker ps -q --filter label=devcontainer.local_folder=/home/learner/lab/dev) --format '{{range .Mounts}}{{if eq .Destination "/root/.cache/pip"}}{{.Type}} {{.Name}}{{end}}{{end}}'
    expect: volume lab-dev-cache
  - name: Port 8000 is published on 8082
    run: docker port $(docker ps -q --filter label=devcontainer.local_folder=/home/learner/lab/dev) 8000/tcp | head -n 1
    expect: 0.0.0.0:8082
  - name: The workspace is at /workspaces/dev
    run: devcontainer exec --workspace-folder /home/learner/lab/dev pwd 2>/dev/null
    expect: /workspaces/dev
  - name: The create command wrote the Python version
    run: docker exec $(docker ps -q --filter label=devcontainer.local_folder=/home/learner/lab/dev) cat /tmp/created.txt
    match: 'Python 3\.14\.[0-9]+'
solution: |
  mkdir -p /home/learner/lab/dev/.devcontainer && cd /home/learner/lab/dev
  cat > .devcontainer/devcontainer.json <<'EOF'
  {
    "name": "lab-dev",
    "image": "python:3.14-slim",
    "containerEnv": { "APP_ENV": "dev" },
    "mounts": [{ "type": "volume", "source": "lab-dev-cache", "target": "/root/.cache/pip" }],
    "appPort": ["8082:8000"],
    "postCreateCommand": "python --version > /tmp/created.txt"
  }
  EOF
  devcontainer up --workspace-folder .
```

```mistakes Common mistakes
- **Expecting `forwardPorts` to publish.** Only an editor forwards it; with the CLI, use `appPort`.
- **Editing devcontainer.json and running `up` again.** The existing container is reused; add `--remove-existing-container`.
- **Installing tools in postCreateCommand.** They are lost when the container is recreated; put them in the Dockerfile or a Feature.
- **Putting a secret in containerEnv.** It is on the container and in `docker inspect` for anyone with access to Docker.
- **Assuming a Feature runs as the remote user.** It runs as root at build time; use `$_REMOTE_USER` and `$_REMOTE_USER_HOME`.
- **Running the CLI from a folder that was deleted.** Node cannot start without a working directory: `Error: ENOENT: process.cwd failed with error no such file or directory`. `cd` to a folder that exists first.
- **Forgetting the leftovers.** There is no `devcontainer down`: remove containers by their `devcontainer.local_folder` label, the `vsc-…` images and the volumes you mounted.
```
