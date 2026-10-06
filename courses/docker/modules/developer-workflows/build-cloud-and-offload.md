---
id: build-cloud-and-offload
title: Build Cloud and Docker Offload
summary: "Two paid services move work off your machine. Build Cloud moves only the builds: BuildKit runs in the cloud and the images come back or go to a registry. Docker Offload moves the whole Engine: Docker Desktop tunnels to a daemon in the cloud, and your containers, images and volumes live there for the length of a session. Learn how Offload works, its sessions and idle rules, its CLI, what it costs in transfers and lost state, and how to choose between local, Build Cloud, Offload and a remote Engine of your own."
minutes: 14
sandbox: none
objectives:
  - Tell apart what Build Cloud and Docker Offload each move to the cloud
  - Explain Offload's sessions, idle state and grace period, and what is deleted when a session ends
  - Start, check and stop Offload from the CLI, and read its status and diagnostics
  - Choose between building and running locally, Build Cloud, Offload and a remote Engine of your own
sources:
  - title: About Docker Offload
    url: https://docs.docker.com/offload/about/
  - title: Docker Offload quickstart
    url: https://docs.docker.com/offload/quickstart/
  - title: docker offload
    url: https://docs.docker.com/reference/cli/docker/offload/
  - title: Docker Build Cloud
    url: https://docs.docker.com/build-cloud/
resources:
  - title: "Optimize Docker Offload usage"
    url: https://docs.docker.com/offload/optimize/
    kind: docs
    note: "What makes transfers slow, and the ignore files, base images and stages that help."
  - title: "Docker Offload usage"
    url: https://docs.docker.com/offload/usage/
    kind: docs
    note: "The Offload activity page in Docker Home, its filters and CSV export."
  - title: "Troubleshoot Docker Offload"
    url: https://docs.docker.com/offload/troubleshoot/
    kind: docs
    note: "The requirements and the steps to take when sessions fail or fall back to local."
  - title: "Virtual desktop support"
    url: https://docs.docker.com/desktop/setup/vm-vdi/
    kind: docs
    note: "Docker Desktop in a VM or VDI, with nested virtualization or with Offload."
---

## Two things you can move to the cloud

On your machine, Docker Desktop runs one Engine in a Linux VM ([[docker-desktop]]), and that Engine does two jobs: it builds images, through BuildKit, and it runs containers. Docker sells a cloud service for each.

- **Build Cloud** takes over the **builds** only. Buildx sends the build to BuildKit running on a cloud builder; containers still run on your Engine, so the image has to come back to it, or go to a registry. [[multi-platform-and-cache]] covers it in full: `docker buildx create --driver cloud ORG/BUILDER`, native amd64 and arm64, one cache shared by the team, and `--push` or `--load` for the result.
- **Docker Offload** takes over the **whole Engine**. Docker Desktop connects to a Docker daemon in the cloud, and every `docker build`, `docker run` and `docker compose up` runs there: images, containers, volumes and all.

The difference decides almost everything else: what travels over the network, what survives, and what each is for.

## How Docker Offload works

The documentation describes Offload as "a fully managed service for building and running containers in the cloud using the Docker tools you already know, including Docker Desktop, the Docker CLI, and Docker Compose". When a session runs:

1. Docker Desktop opens a secure **SSH tunnel** to a Docker daemon running in the cloud, and triggers the creation of the containers.
2. The cloud side builds or pulls the images it needs and starts the containers there.
3. The connection stays open while containers run and you remain active.
4. When the containers stop running, the environment shuts down and is cleaned up.

In the docs' words, Offload "decouples the Docker Desktop client from the Docker Engine": your CLI and Dashboard talk to Docker Desktop as before, and work on resources in the cloud as if they were local. The docs also say bind mounts and port forwarding keep working, so `-v ./src:/app` mounts your local folder and `-p 8080:80` answers on `localhost:8080`, although the container runs in the cloud.

Each cloud host has **4 vCPUs and 8 GiB of memory**; other sizes go through Docker's sales team. `docker offload start --gpu`, below, requests an engine with a GPU.

### Why it exists

Docker Desktop needs virtualization: its Linux VM runs on the Mac's or Windows' hypervisor. Many companies give developers **virtual desktops** (VDI), which are themselves VMs, and a VM inside a VM needs **nested virtualization**, which many VDI platforms do not offer. Docker's VDI page says so directly: "If nested virtualization is not supported, Docker recommends subscribing to and using Docker Offload." Offload removes the local VM from the picture. It also helps a low-powered laptop that cannot run a heavy Compose stack.

## Sessions, idle state and what is deleted

Offload's cloud resources are shared by all its users, and Docker keeps their use fair with rules about sessions. Each user runs **one session at a time**, and Docker Desktop moves between two states:

- **Offload idle**: Desktop waits for activity on the Docker API and connects to the cloud only when needed.
- **Offload running**: connected to a cloud environment, which stays connected while Docker sees activity: any Docker API call, a running container, or an active build.

While a session runs, the Dashboard asks whether you are still there:

- after **3 minutes with no activity**;
- during a **long session**: every 3 hours, and after 8 hours of cumulative use in a day, every hour (the 8-hour counter resets each day).

At a prompt you can select **Ask me again later** to continue, **Idle now** to go idle at once, or do nothing, and the session goes idle by itself.

Once idle, there is a **5-minute grace period**: any Docker command resumes the session. After 5 idle minutes the session is **terminated**, and the docs are explicit about the result: "Docker Offload environments are ephemeral, so the remote environment and any containers, images, or volumes in it are deleted. To keep work between sessions, push images to a registry such as Docker Hub before your session ends." `docker offload stop` ends a session the same way: the environment is terminated, and running containers and images are removed.

So nothing you leave in Offload is kept: a database in a volume, an image you built and did not push, a container's logs. Treat an Offload session like a CI runner, and keep anything worth having in a registry, in your repository, or in a service outside it.

There is also a **fair use** policy: up to 8 compute hours per named user per day, across all their sessions. Beyond that, Docker may apply session management at its discretion.

```quiz
id: offload-idle
question: "You start a Compose stack with a PostgreSQL volume in Docker Offload, then go to lunch. The Dashboard's prompt goes unanswered. An hour later you run `docker compose up -d` again. What do you find?"
options:
  - text: "A new environment: the images are pulled or built again and the volume is empty"
    correct: true
  - text: "The same containers, which were only paused while idle"
    why: "Idle for more than 5 minutes terminates the session and deletes its environment."
  - text: "The containers were stopped, but the volume with the data is still there"
    why: "Volumes live in the cloud environment and are deleted with it."
  - text: "Everything was copied back to your local Engine when the session ended"
    why: "Nothing is copied back. Push images to a registry to keep them."
explain: "After 3 minutes without activity you are prompted; unanswered, the session goes idle, and after a 5-minute grace period the environment, with its containers, images and volumes, is deleted."
```

## Getting access

The requirements, from the quickstart and the troubleshooting page:

- Docker Desktop **4.68 or later**, signed in;
- a **Docker Business** subscription and a **Docker Offload** subscription for the organization; an organization owner subscribes through Docker's sales team and manages access for the organization's developers;
- an internet connection, with no proxy or firewall blocking traffic to Docker's cloud.

A developer checks for access by looking for the **Docker Offload toggle** in the Dashboard's header. If it is missing, **Settings** > **Docker Offload** > **Enable Docker Offload** may be off, and when the organization allows it, a developer can toggle it there. Otherwise the organization's administrator has to grant access.

## The docker offload CLI

Docker Desktop installs the `docker offload` plugin with its other plugins, as a link in `~/.docker/cli-plugins/`. On a Mac with Docker Desktop 4.83.0 that is not signed in to an Offload organization:

```console
$ docker offload --help
Usage:  docker offload COMMAND

Docker Offload

Commands:
  start                   Start a Docker Offload session
  status                  Show the status of the Docker Offload connection
  stop                    Stop a Docker Offload session
  version                 Prints the version

Run 'docker offload COMMAND --help' for more information on a command.
$ docker offload version
Docker Offload v0.6.9 build 215 at 2026-07-13
$ docker offload version --json
{"build":"215","commit":"923991e","daemonApiVersion":1,"date":"2026-07-13","engineApiVersion":1,"userAgent":"docker.offload/desktop/v0.6.9(215+923991e+DD4.83.0)-darwin/arm64","version":"v0.6.9"}
```

The plugin is versioned apart from Desktop, v0.6.9 here; its `userAgent` records both, `DD4.83.0`, and the platform, `darwin/arm64`. `version --short` prints just `v0.6.9`.

### start

```console
$ docker offload start --help
Usage:  docker offload start [flags]

Start a Docker Offload session

Examples:
docker offload start

Options:
  -a, --account string     The Docker account to use
  -g, --gpu                Request an engine with a gpu
      --timeout duration   How long to wait for the engine to be ready
                           (default 10s)
```

- `--account` picks the account. When you belong to more than one organization with Offload, the quickstart says `start` lets you select a profile, and your usage is associated with that profile's organization.
- `--gpu` requests an engine with a GPU.
- `--timeout` is how long `start` waits for the cloud engine to be ready, 10 seconds by default.

The Dashboard shows a started session clearly: a cloud icon in its header, and the Dashboard turns **purple**. The quickstart's first test is `docker run --rm hello-world`, which should print `Hello from Docker!` from the cloud. Once a session has started work, the Dashboard's footer shows its estimated duration next to an hourglass, and **Docker Offload** > **Insights** in the left navigation shows the session's details.

### status

```console
$ docker offload status --help
Usage:  docker offload status

Show the status of the Docker Offload connection

Options:
  -f, --format string   Format of output (default: pretty, one of:
                        pretty|json)
  -w, --watch           Watch for status updates
$ docker offload status
  Account: N/A
  State: Stopped
  Session started: N/A
  Time until idle: N/A
$ docker offload status --format json
{"status":"STATUS_STOPPED","accountName":"","engineStatus":"ENGINE_STATUS_STOPPED","engineWorkerID":"","failedReason":"ENGINE_FAILED_REASON_UNKNOWN","idleBlockReason":"","renewalReason":"","renewalFallbackMessage":""}
```

- The pretty format shows the account, the session's state, when it started, and how long until it goes idle; with no session, `N/A` and `Stopped`.
- The pretty format draws on the terminal. Run from a script, with no terminal, it failed with `could not open a new TTY: open /dev/tty: device not configured` and exit status 1; `--format json` works anywhere.
- In JSON, `status` and `engineStatus` are the session's and the cloud engine's states, both stopped here; `accountName` and `engineWorkerID` are empty because there is no session; `failedReason` is `ENGINE_FAILED_REASON_UNKNOWN`, no failure recorded.
- `--watch` keeps printing updates as the state changes.

### stop

```console
$ docker offload stop --help
Usage:  docker offload stop

Stop a Docker Offload session

Examples:
docker offload stop

Options:
      --terminate   Terminate the remote lease
```

`stop` ends the session, and with it the environment and everything in it. `--terminate` is described only by its help line, "Terminate the remote lease".

### diagnose

The reference also lists `docker offload diagnose`, which v0.6.9's `--help` does not show but which works:

```console
$ docker offload diagnose --help
Usage:  docker offload diagnose

Print diagnostic information

Options:
      --zip   Create a zip archive of diagnostic data
$ docker offload diagnose
{
  "daemon": {
    "logFilePath": "~/.docker/cloud/logs/cloud-daemon.log",
    "version": "v0.6.9",
    "buildDate": "2026-07-13",
    "pid": 16153,
    "daemonApiVersion": 1,
    "engineApiVersion": 1,
    "env": "cloud",
    "apiServerStatus": "OFFLINE",
    "dataPlaneServerStatus": "OFFLINE"
  },
  "status": {
    "status": "STATUS_STOPPED",
    "accountName": "",
    "engineStatus": "ENGINE_STATUS_STOPPED",
    "engineWorkerID": "",
    "failedReason": "ENGINE_FAILED_REASON_UNKNOWN",
    "idleBlockReason": "",
    "renewalReason": "",
    "renewalFallbackMessage": ""
  },
  "error": "rpc error: code = Unauthenticated desc = GetAccounts: unauthenticated",
  "version": "v0.6.9",
  "buildDate": "2026-07-13"
}
```

(the home folder shortened to `~`). It shows the pieces:

- `daemon` is a local process Docker Desktop runs for Offload, with its PID and its log, `~/.docker/cloud/logs/cloud-daemon.log`, the first file to read when sessions fail.
- `apiServerStatus` and `dataPlaneServerStatus` are its connections to Docker's cloud, `OFFLINE` with no session.
- `status` is the same object `status --format json` prints.
- `error` explains what it could not do: `GetAccounts: unauthenticated`, because this machine is not signed in to an account with Offload.

The troubleshooting page's steps use the same commands: check that **Enable Docker Offload** is on, run `docker offload status`, then `docker offload diagnose`, start a new session with `docker offload start` if you are not connected, check `docker login`, sign out and in again if needed, and check your usage.

## What changes when the Engine is far away

Everything a build or a container reads from your machine now crosses the network. The optimization page's advice is the same as for any remote builder, [[writing-dockerfiles]] applied with more at stake:

- a **`.dockerignore`** close to your `.gitignore`, so `.git`, build output and `node_modules` are not uploaded with every build;
- **slim base images** and **multi-stage builds**, so less is built and stored;
- **fetch large files during the build**, with `ADD` or `RUN curl`, so they go from the internet to the cloud host directly instead of through your connection;
- **parallel build tools**, such as `make --jobs=4`, to use the cloud host's CPUs.

Bind mounts have the same cost at run time: the files are on your machine and the container is not, so every file a container reads from a mount crosses the network. The live-reload lesson measured what file sharing costs between a Mac and Docker Desktop's VM on the same machine; keep mounts small in Offload, and test the loop you depend on before relying on it.

## Usage and costs

Organization owners and members with analytics permissions see usage in **Docker Home** > **Offload** > **Offload activity**:

- totals at the top: total and average duration, total sessions, unique images used and unique users;
- filters by period, by user, by active sessions and by session duration;
- **Download CSV**, with each session's ID, username, image, start and end time, duration in seconds, status and container count;
- cards for usage over time, the most used images and the top users, and a list of sessions, active ones first. Without organization-wide permission, you see **My Offload sessions**.

## Choosing where the work runs

| | Local Engine | Build Cloud | Docker Offload | Your own remote Engine |
| --- | --- | --- | --- | --- |
| What moves | nothing | builds | builds and containers | builds and containers |
| Set up with | Docker Desktop or Engine | `docker buildx create --driver cloud` | `docker offload start` | a context, `docker context create --docker host=ssh://…` ([[contexts-api-and-plugins]]) |
| State between sessions | kept | a shared build cache | deleted after a session | kept, on your server |
| Needs a local Engine | yes | yes, to run what you build | no | no |
| Shared with the team | no | the cache and build history | no, one session per user | as you set it up |
| Paid | Desktop license where required | Docker subscription | Business plus Offload subscription | your server |

- **Local** stays the default: no transfers, no sessions, and it works offline.
- **Build Cloud** pays off when builds are slow, when you ship amd64 and arm64 images and do not want to emulate one of them, and when a team or CI can share one cache.
- **Offload** fits when you cannot or should not run the Engine locally: a VDI without nested virtualization, a machine too small for the stack, or a GPU you do not have. You accept that every session starts empty.
- **A remote Engine you run** gives persistence and control, at the price of running and securing it yourself.

```quiz
id: which-service
question: "Developers at a bank work on virtual desktops without nested virtualization, and need to run the team's Compose stack. Which service fits?"
options:
  - text: "Docker Offload"
    correct: true
  - text: "Docker Build Cloud"
    why: "It moves builds only; the containers still need an Engine the virtual desktop cannot run."
  - text: "Docker Desktop with more memory for its VM"
    why: "Its VM needs virtualization, which a VM without nested virtualization cannot provide."
  - text: "A multi-platform build with QEMU"
    why: "Emulation changes the architecture of what is built, not where the Engine runs."
explain: "Offload runs the whole Engine in the cloud, so Docker Desktop needs no local VM for containers. Docker's VDI page recommends it where nested virtualization is not supported."
```

```quiz
id: what-moves
question: "With a cloud builder set by `docker buildx use cloud-acme-default`, you run `docker buildx build -t api .` for your machine's platform, and then `docker run api`. Where does the container run?"
options:
  - text: "On your local Engine: Build Cloud built the image and loaded it back"
    correct: true
  - text: "In the cloud, on the same machine that built it"
    why: "Build Cloud runs BuildKit only; it has no containers."
  - text: "Nowhere: the image stays in the cloud cache"
    why: "With `--tag` and a single platform, Buildx loads the result automatically."
  - text: "In Docker Offload, which Build Cloud starts"
    why: "They are separate services; Offload runs only when you start a session."
explain: "Build Cloud moves builds, not containers. Offload is the service that runs containers in the cloud."
```

## Practice

```checklist
id: try-offload
title: A session in Docker Offload
intro: "With Docker Desktop 4.68 or later, signed in to an organization that has Docker Offload."
items:
  - id: access
    text: "Find the Docker Offload toggle in the Dashboard's header, or turn on **Settings** > **Docker Offload** > **Enable Docker Offload**."
  - id: status-before
    text: "Run `docker offload status` and `docker offload status --format json`, and read each field."
  - id: start
    text: "Run `docker offload start`, and see the Dashboard turn purple with a cloud icon."
  - id: hello
    text: "Run `docker run --rm hello-world`, and find the session's duration by the hourglass and in **Docker Offload** > **Insights**."
  - id: mount-port
    text: "Run a web server with a bind mount of a local folder and `-p 8080:80`, edit a file, and fetch `localhost:8080`: both cross the tunnel."
  - id: ignore
    text: "Build a project twice, once with a `.dockerignore` that leaves out `.git` and dependency folders, and compare the context transfer."
  - id: push
    text: "Push an image you built to a registry before the session ends."
  - id: ephemeral
    text: "Stop with `docker offload stop`, start again, and confirm with `docker images` and `docker volume ls` that the environment is new."
  - id: diagnose
    text: "Run `docker offload diagnose`, and find the daemon's log file."
  - id: choose
    text: "For your own team, write down which of local, Build Cloud, Offload or a remote Engine fits builds, and which fits running the stack, and why."
```

```mistakes Common mistakes
- **Confusing Build Cloud with Offload.** Build Cloud builds; Offload builds and runs.
- **Keeping state in an Offload session.** Containers, images and volumes are deleted when the session ends; push images and keep data elsewhere.
- **Ignoring the prompts.** Unanswered, they send the session idle, and 5 idle minutes delete it.
- **Uploading the whole project.** Without a `.dockerignore`, every build sends `.git` and dependency folders over the network.
- **Scripting the pretty status.** It needs a terminal; use `docker offload status --format json`.
```
