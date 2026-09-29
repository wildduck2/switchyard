# Docker curriculum v2: complete coverage of Docker

- **Date:** 2026-09-27
- **Status:** approved in conversation, awaiting review of this written spec
- **Depends on:** [Platform v2](./2026-09-27-platform-monorepo-design.md). This curriculum uses module names instead of numbers, `part`, `checklist`, `optional`, `node`, and per-module sandbox requirements.

## Goal

Extend "Docker from zero to production" so it covers all of Docker as documented on docs.docker.com in 2026. Lessons are hands-on and graded in the sandbox wherever the sandbox can run them, and self-checked where it can't.

## What "complete" means

Every section of the docs.docker.com manuals listed in the coverage map (§6) is taught by at least one lesson objective, and every lesson cites the docs pages it is built on in `sources`.

The following are **out of scope**: accounts, billing, the admin console, organization and SSO management, enterprise deployment (MDM, VDI rollout, private Extensions marketplaces), publishing to the Extensions Marketplace, and the enterprise Docker Agentic Platform beyond a one-paragraph overview.

## Size

| | Modules | Lessons | Exams |
| --- | --- | --- | --- |
| Today | 12 | 80 | 12 |
| Added to existing modules | | 7 | |
| New modules | 19 | 128 | 19 |
| **v2 total** | **31** | **215** | **31** |

## Conventions

These are the same as today, extended by the platform spec:

- Every lesson explains one idea, shows it in a `console` block, then checks it with quizzes, command questions and sandbox tasks or exercises.
- Every lesson has `sources` from docs.docker.com and `resources` for going further.
- Every task and exercise has a `solution`. `bun run verify docker/<module>` passes, and `--negative` fails every task on a clean sandbox.
- **Sandbox mode** is marked on each module below:
  - **graded:** every task runs in the sandbox.
  - **mixed:** some lessons are `sandbox: none` or have `optional` tasks (a Docker Hub login, a large download).
  - **self-checked:** the module is `sandbox: none` and uses `checklist` blocks.
- **Exams:**
  - The theory pool has at least 20 questions, 15 are drawn, the time limit is 20 minutes, and 80% passes.
  - Graded and mixed modules have 2 to 4 required practical tasks.
  - Self-checked modules have a checklist practical.
- **Emulation:** graded tasks never register QEMU/binfmt emulation, because on a Linux host that changes the host kernel. Multi-platform tasks use cross-compilation. Emulation is shown in `console` blocks with a warning.
- **Sandbox capabilities used:**
  - `sandbox-dockerd restart` and `config-reset` for daemon configuration
  - multiple nodes on the `switchyard-docker` network, named `node1` to `node3`
  - per-module `memory`

## 1. Structure

Modules are grouped into parts with `part:`. ● marks an existing module (its old ID becomes an alias) and ★ a new one.

| # | Part | Module | Status | Sandbox |
| --- | --- | --- | --- | --- |
| 1 | Foundations | `containers-from-zero` | ● m01 | graded |
| 2 | Foundations | `configuring-containers` | ● m02 + 1 lesson | graded |
| 3 | Foundations | `images-and-registries` | ● m03 | graded |
| 4 | Foundations | `under-the-hood` | ★ | graded |
| 5 | Building images | `writing-dockerfiles` | ● m04 + 1 lesson | graded |
| 6 | Building images | `buildkit-builds` | ● m05 + 1 lesson | graded |
| 7 | Building images | `multi-platform-and-cache` | ★ | mixed |
| 8 | Building images | `bake` | ★ | graded |
| 9 | Data and networks | `storage` | ● m06 + 3 lessons | graded |
| 10 | Data and networks | `networking` | ● m07 | graded |
| 11 | Data and networks | `advanced-networking` | ★ | graded |
| 12 | Multi-container apps | `compose` | ● m08 | graded |
| 13 | Multi-container apps | `compose-in-depth` | ★ | mixed |
| 14 | Operating the Engine | `debugging` | ● m09 + 1 lesson | graded |
| 15 | Operating the Engine | `engine-administration` | ★ | mixed |
| 16 | Operating the Engine | `contexts-api-and-plugins` | ★ (2 nodes) | graded |
| 17 | Security and supply chain | `security` | ● m10 | graded |
| 18 | Security and supply chain | `engine-hardening` | ★ | mixed |
| 19 | Security and supply chain | `registries-and-distribution` | ★ | mixed |
| 20 | Security and supply chain | `supply-chain-security` | ★ | mixed |
| 21 | Production and orchestration | `production` | ● m11 | graded |
| 22 | Production and orchestration | `ci-cd` | ★ | mixed |
| 23 | Production and orchestration | `swarm-fundamentals` | ★ (3 nodes) | graded |
| 24 | Production and orchestration | `swarm-operations` | ★ (3 nodes) | graded |
| 25 | Production and orchestration | `docker-to-kubernetes` | ★ | mixed |
| 26 | Desktop, workflows and platforms | `docker-desktop` | ★ | self-checked |
| 27 | Desktop, workflows and platforms | `developer-workflows` | ★ | mixed |
| 28 | Desktop, workflows and platforms | `windows-containers` | ★ | self-checked |
| 29 | Desktop, workflows and platforms | `ai-and-docker` | ★ | mixed |
| 30 | Capstones | `capstone-single-host` | ● m12 | graded |
| 31 | Capstones | `capstone-release-pipeline` | ★ (3 nodes) | graded |

## 2. Lessons added to existing modules

| Module | Lesson ID | Title | Objective |
| --- | --- | --- | --- |
| `configuring-containers` | `devices-gpus-and-ulimits` | Devices, GPUs and ulimits | Give a container host devices, GPUs through `--gpus` and CDI, and ulimits, and change limits on a running container with `docker update`. |
| `writing-dockerfiles` | `remaining-instructions` | The rest of the Dockerfile | Use `ADD` from git and URLs with checksums, `COPY --link/--chmod/--exclude/--parents`, `SHELL`, `VOLUME`, `STOPSIGNAL`, `ONBUILD` and parser directives. |
| `buildkit-builds` | `inspecting-and-debugging-builds` | Inspecting and debugging builds | Diagnose builds with `--progress=plain`, `--call`, `buildx history`, `buildx debug` and `--metadata-file`. |
| `storage` | `storage-drivers-and-snapshotters` | Storage drivers and snapshotters | Explain overlay2 and containerd snapshotters and find a container's layers on disk. |
| `storage` | `volume-drivers-and-options` | Volume drivers and options | Create volumes with driver options, including NFS through the `local` driver, and know where volume plugins fit. |
| `storage` | `image-mounts` | Image mounts | Mount an image's filesystem into a container with `--mount type=image`. |
| `debugging` | `metrics` | Engine and container metrics | Scrape the Engine's Prometheus endpoint, read per-container cgroup metrics, and run cAdvisor. |

## 3. New modules

### 4 · `under-the-hood`

**Outcome:** Explain and reproduce by hand what Docker does to run a container: the component chain, the OCI specs, namespaces, cgroups and overlay filesystems.

| Lesson | Objective |
| --- | --- |
| `engine-architecture` | Trace `docker run` through the CLI, dockerd, containerd, the shim and runc. |
| `oci-specs` | Read an image index, manifest and config by hand, and a runtime bundle's `config.json`. |
| `namespaces-by-hand` | Create PID, mount, UTS and network namespaces with `unshare`, and enter a container's with `nsenter`. |
| `cgroups-by-hand` | Find a container's cgroup v2 directory and set memory and CPU limits by writing files. |
| `overlayfs-by-hand` | Mount an overlay filesystem from layers and find a container's upper directory. |
| `container-from-scratch` | Build a container without Docker from an exported rootfs, `unshare`, `pivot_root` and a cgroup. |
| `containerd-directly` | Use `ctr` in the `moby` namespace, list snapshots, and explain the containerd image store. |

### 7 · `multi-platform-and-cache`

**Outcome:** Build and publish images for several platforms, and make builds fast with the right driver and cache backend.

| Lesson | Objective |
| --- | --- |
| `platforms-and-manifest-lists` | Read a multi-platform index and pull a specific platform. |
| `emulation-vs-cross-compilation` | Choose between QEMU emulation and cross-compilation with `BUILDPLATFORM` and `TARGETPLATFORM`. |
| `imagetools` | Inspect, create and merge manifest lists with `buildx imagetools`. |
| `build-drivers` | Pick between the docker, docker-container, remote and kubernetes drivers. |
| `cache-backends` | Export and import cache with the inline, registry and local backends and `mode=max`, and know when gha and s3 fit. |
| `named-build-contexts` | Replace a base image or add sources with `--build-context`. |
| `build-cloud` | Know what Docker Build Cloud offloads and when it pays off (sandbox: none, checklist). |

### 8 · `bake`

**Outcome:** Describe a project's builds declaratively with Bake and run them locally and in CI.

| Lesson | Objective |
| --- | --- |
| `bake-files-and-targets` | Write targets and groups in HCL, and build from a Compose file. |
| `variables-and-functions` | Parameterize with variables, built-in functions and user functions. |
| `inheritance-and-overrides` | Share settings with `inherits` and override with `--set`. |
| `matrices` | Generate targets with `matrix`. |
| `target-contexts` | Chain targets with `target:` contexts. |
| `bake-in-ci` | Use `--print`, metadata files and Bake in CI. |

### 11 · `advanced-networking`

**Outcome:** Explain how Docker networking works in the kernel and use the advanced drivers and firewall integration deliberately.

| Lesson | Objective |
| --- | --- |
| `how-publishing-works` | Explain DNAT, `docker-proxy`, the userland proxy and the `nat` and `routed` gateway modes. |
| `packet-filtering` | Read Docker's iptables and nftables rules and filter traffic in `DOCKER-USER`. |
| `ipv6-networks` | Enable IPv6 on the daemon and on a network, and reach a container over IPv6. |
| `macvlan` | Give containers their own addresses on the parent network with macvlan. |
| `ipvlan` | Use ipvlan in L2 and L3 modes and know when to prefer it over macvlan. |
| `embedded-dns` | Explain the embedded DNS server at `127.0.0.11` and configure `--dns`, search domains and options. |
| `network-troubleshooting` | Diagnose connectivity with netshoot, `nsenter` + `tcpdump`, and conntrack. |

### 13 · `compose-in-depth`

**Outcome:** Structure, compose and run large multi-service applications with the full Compose specification.

| Lesson | Objective |
| --- | --- |
| `merge-include-extends` | Predict merge results and split projects with `include` and `extends`. |
| `fragments-and-extensions` | Remove repetition with YAML anchors and `x-` extension fields. |
| `secrets-and-configs` | Deliver secrets and configs to services as files. |
| `compose-watch` | Sync, rebuild and restart on change with `develop.watch`. |
| `scaling-and-deploy` | Scale services and set `deploy` resources and GPU reservations. |
| `lifecycle-hooks-and-init` | Use `post_start`/`pre_stop` hooks and one-shot init services with `service_completed_successfully`. |
| `projects-and-instances` | Run several instances of one app with project names. |
| `compose-bridge` | Convert a Compose app to Kubernetes manifests with Compose Bridge. Mixed: graded if spike C1 passes, otherwise a checklist. |

### 15 · `engine-administration`

**Outcome:** Install, configure, restart and upgrade a Docker Engine safely.

| Lesson | Objective |
| --- | --- |
| `installing-on-linux` | Install from the apt/dnf repositories, the convenience script or static binaries, and explain the post-install steps and what membership in the `docker` group grants (checklist + quiz). |
| `daemon-json` | Configure the daemon with `daemon.json` vs flags, and know which keys reload without a restart. |
| `data-root-and-address-pools` | Move the data root and set `default-address-pools` to avoid subnet clashes. |
| `registry-mirrors-and-proxies` | Configure registry mirrors, insecure registries and the daemon proxy. |
| `live-restore-and-restarts` | Restart the daemon without stopping containers by using `live-restore`. |
| `daemon-logs-and-debug` | Read daemon logs, turn on debug mode, and get a stack dump. |
| `systemd-and-upgrades` | Manage dockerd with systemd and socket activation, and plan upgrades (sandbox: none, checklist). |

### 16 · `contexts-api-and-plugins` (2 nodes)

**Outcome:** Drive local and remote engines from the CLI, the API and SDKs, and extend Docker with plugins.

| Lesson | Objective |
| --- | --- |
| `cli-config-and-credentials` | Configure `~/.docker/config.json`: credential stores and helpers, output formats, detach keys. |
| `contexts-and-remote-engines` | Switch between engines with contexts, including over SSH to `node2`. |
| `securing-the-socket-with-tls` | Expose `node2`'s daemon over TCP with mutual TLS and connect from `node1`. |
| `engine-api-with-curl` | Call the Engine API over the socket with curl: list, create, start, logs. |
| `sdks` | Script the Engine with the Python SDK, and know the Go SDK. |
| `cli-plugins` | Install and write a CLI plugin. |
| `managed-plugins` | Install, configure and remove managed plugins (volume, network, log, authz). |

### 18 · `engine-hardening`

**Outcome:** Harden the Engine itself, not just individual containers.

| Lesson | Objective |
| --- | --- |
| `rootless-mode` | Run the daemon without root and know its limits. Graded if spike R1 passes, otherwise a checklist. |
| `userns-remap` | Map container root to an unprivileged host range with `userns-remap`. |
| `daemon-security-defaults` | Set daemon-wide `no-new-privileges`, `icc: false` and seccomp defaults. |
| `authorization-plugins` | Explain authz plugins and enforce a simple policy. |
| `cis-benchmark` | Run docker-bench-security and fix what it flags. |
| `apparmor-and-selinux` | Apply AppArmor and SELinux profiles, and know what the sandbox can't show (quiz + console). |
| `enhanced-container-isolation` | Know what ECI in Docker Desktop protects (sandbox: none, checklist). |

### 19 · `registries-and-distribution`

**Outcome:** Operate registries and move images between them, online and offline.

| Lesson | Objective |
| --- | --- |
| `docker-hub-in-depth` | Use repositories, access tokens, pull limits and trusted content (Docker Official Images, Verified Publisher, DSOS). Login tasks are `optional`. |
| `run-a-registry` | Run `registry:3` with persistent storage. |
| `registry-tls-and-auth` | Put TLS and htpasswd authentication in front of a registry. |
| `pull-through-cache-and-mirrors` | Run a pull-through cache and point the daemon at it. |
| `registry-http-api` | Read catalogs, tags and manifests, and resolve digests, with the registry HTTP API. |
| `deleting-and-garbage-collection` | Delete manifests and reclaim space with garbage collection. |
| `oci-artifacts-and-referrers` | Push and attach OCI artifacts and discover referrers with `oras`. |
| `offline-and-air-gapped` | Move images without a registry by using OCI layouts, `skopeo` and `crane`. |

### 20 · `supply-chain-security`

**Outcome:** Know what's in an image, where it came from, whether it's vulnerable, and who signed it, and enforce all of that.

| Lesson | Objective |
| --- | --- |
| `sbom-attestations` | Attach and read SBOM attestations. |
| `provenance-attestations` | Attach SLSA provenance (`mode=max`) and read it with `imagetools`. |
| `scout-and-triage` | Analyze CVEs with Docker Scout, compare images, and record VEX statements (login tasks are `optional`). |
| `signing-and-verification` | Sign and verify with cosign (with a key, and keyless) and know notation. |
| `hardened-images` | Use, customize and verify Docker Hardened Images and migrate to them (`optional`). |
| `build-policies` | Validate base images and git sources with build policies. |
| `base-image-updates` | Automate base-image updates with Renovate or Dependabot (the exercise is linted). |

### 22 · `ci-cd`

**Outcome:** Build, test, scan and ship images from CI and promote them by digest.

| Lesson | Objective |
| --- | --- |
| `pipeline-anatomy` | Lay out the lint, build, test, scan, push and deploy-by-digest stages. |
| `github-actions-build-push` | Write a workflow with setup-buildx, login and build-push-action (the exercise is linted with actionlint, then run with act; see spike A1). |
| `tags-and-labels-with-metadata` | Generate tags and labels with metadata-action. |
| `ci-caching-and-multi-platform` | Cache and build multi-platform images in CI. |
| `integration-tests` | Run integration tests with Compose and Testcontainers. |
| `docker-inside-ci` | Choose between Docker-in-Docker, mounting the socket and rootless BuildKit. |
| `promote-by-digest` | Promote an image across environments by digest. |

### 23 · `swarm-fundamentals` (3 nodes)

**Outcome:** Build a swarm and run replicated services, networks, secrets and stacks on it.

| Lesson | Objective |
| --- | --- |
| `swarm-architecture` | Explain managers, workers, Raft and the task model. |
| `create-and-join` | Create a swarm on `node1` and join `node2` and `node3`. |
| `services-and-scaling` | Run replicated and global services and scale them. |
| `overlay-and-routing-mesh` | Connect services over overlay networks and publish through the routing mesh. |
| `swarm-secrets-and-configs` | Deliver secrets and configs to services. |
| `stacks` | Deploy a Compose file as a stack. |

### 24 · `swarm-operations` (3 nodes)

**Outcome:** Update, maintain, secure and recover a swarm.

| Lesson | Objective |
| --- | --- |
| `rolling-updates-and-rollback` | Update services with health-gated rolling updates and roll back. |
| `placement` | Place tasks with constraints, preferences and labels. |
| `node-maintenance` | Drain, pause and promote nodes. |
| `quorum-and-recovery` | Survive and recover from losing managers, including `--force-new-cluster`. |
| `autolock-and-backups` | Autolock a swarm and back up and restore its state. |
| `troubleshooting-services` | Find why tasks are pending, failing or unreachable. |
| `swarm-security` | Encrypt overlay networks and rotate certificates and join tokens. |

### 25 · `docker-to-kubernetes`

**Outcome:** Map Docker and Compose knowledge onto Kubernetes, ready for the Kubernetes course.

| Lesson | Objective |
| --- | --- |
| `concepts-map` | Map containers, services, networks and volumes to pods, Deployments, Services and PVCs. |
| `local-clusters` | Run a local cluster with kind or Desktop's Kubernetes. Graded if spike K1 passes, otherwise a checklist. |
| `from-compose-to-manifests` | Turn a Compose app into manifests with Compose Bridge and by hand. |
| `images-in-clusters` | Pull private images with `imagePullSecrets`, pin digests, and choose a pull policy. |

### 26 · `docker-desktop` (self-checked)

**Outcome:** Understand, configure and troubleshoot Docker Desktop.

| Lesson | Objective |
| --- | --- |
| `desktop-architecture` | Explain the VM, the virtualization frameworks and the WSL 2 backend. |
| `install-and-settings` | Install Desktop and set resources and Resource Saver. |
| `file-sharing` | Choose between virtiofs, gRPC FUSE and synchronized file sharing. |
| `desktop-networking` | Use `host.docker.internal`, host networking on Desktop, proxies and VPNs. |
| `desktop-features` | Use the containerd image store, Kubernetes, GPUs and Docker Debug. |
| `extensions` | Use extensions and know how the Extensions SDK builds them. |
| `troubleshoot-and-backup` | Diagnose Desktop problems and back up and restore its data. |

### 27 · `developer-workflows`

**Outcome:** Use Docker in the everyday inner development loop.

| Lesson | Objective |
| --- | --- |
| `docker-init` | Scaffold Dockerfile, Compose and `.dockerignore` with `docker init`. |
| `dev-containers` | Describe a development environment with `devcontainer.json`. |
| `live-reload` | Choose between bind mounts and compose watch for hot reload, including their performance. |
| `debugging-apps` | Attach debuggers to apps in containers, and use `docker debug`. |
| `build-cloud-and-offload` | Know when to offload builds and containers to Build Cloud and Docker Offload (sandbox: none, checklist). |

### 28 · `windows-containers` (self-checked)

**Outcome:** Understand and run Windows containers.

| Lesson | Objective |
| --- | --- |
| `how-windows-containers-work` | Explain Windows container architecture and how it differs from Linux. |
| `base-images-and-compatibility` | Choose nanoserver, servercore or windows and match the host version. |
| `isolation-modes` | Choose between process and Hyper-V isolation. |
| `windows-dockerfiles` | Write Windows Dockerfiles with `escape`, `SHELL` and PowerShell. |
| `networking-and-storage` | Know the Windows network drivers and the storage differences. |
| `running-windows-containers` | Switch engines in Desktop and run on Windows Server. |

### 29 · `ai-and-docker` (mixed)

**Outcome:** Run models, MCP servers and agents with Docker, run coding agents in local and cloud sandboxes and govern them, drive sandboxes from code, and control Gordon.

| Lesson | Objective |
| --- | --- |
| `model-runner-basics` | Install Model Runner, pull, run and remove models, and read what the runner and its store keep. |
| `model-runner-api` | Call a model through the OpenAI-compatible API from the host, a container and a Compose service. |
| `inference-engines-and-config` | Choose llama.cpp, vLLM or Diffusers and a quantization, and set a model's context size and engine flags. |
| `packaging-models` | Package a GGUF file into a model artifact, read it in a registry, and make a variant. |
| `models-in-compose` | Declare `models:` and provider services in Compose, and predict the variables each service gets. |
| `mcp-catalog-and-toolkit` | Speak MCP by hand, read the Docker MCP Catalog, and build profiles of servers and tools. |
| `mcp-gateway` | Run the MCP Gateway from a catalog with secrets and configuration, and serve it over HTTP with a token. |
| `docker-agent` | Write and run an agent file with models, toolsets and sub-agents against Model Runner. |
| `docker-sandboxes` | Explain what a sandbox isolates, install `sbx`, run the daemon, and create, run and remove sandboxes (self-checked). |
| `sandbox-configuration` | Store secrets at the right scope, and read, set and unset host settings (self-checked). |
| `sandbox-workflows` | Give sandboxes MCP servers, SSH access and editor connections (self-checked). |
| `sandbox-kits` | Author, build, publish and check v3 kits: workloads, mixins and sets. |
| `kits-v2` | Write, publish, sign and verify v2 kits, and migrate them to v3 (self-checked). |
| `sandbox-governance` | Write network, HTTP and MCP policies, manage organization policies and their API, and read monitoring and audit output. |
| `cloud-sandboxes` | Run, size, expire, connect to and remove cloud sandboxes, and move sandboxes between local and cloud. |
| `sandboxes-api` | Drive cloud sandboxes from code with the SDK, against an offline stand-in of the API. |
| `gordon` | Control what Gordon may do and see, test its redaction with portcullis, and answer its use cases with the Docker commands behind them. |

Sandbox memory: the default 2048 MB, one model loaded at a time (spike M1).

### 31 · `capstone-release-pipeline` (3 nodes)

**Outcome:** Ship a signed, attested, multi-platform release through your own registry to a swarm, with zero downtime and a practiced recovery.

| Lesson | Objective |
| --- | --- |
| `brief` | Turn the requirements into a Bake file, a registry plan and a stack plan. |
| `bake-the-release` | Build a multi-platform image with SBOM and provenance using Bake. |
| `sign-and-publish` | Push to your own registry and sign with cosign. |
| `policy-gate` | Block unsigned or vulnerable images before deploy. |
| `deploy-the-stack` | Deploy the stack to the swarm by digest. |
| `update-and-rollback` | Roll out a new version with zero downtime and roll back a bad one. |
| `node-failure-drill` | Lose a node and a manager and recover without downtime. |

## 4. Spikes before authoring

Each spike is a short, throwaway test, done at the start of the phase that needs it.

| ID | Question | Modules | If it fails |
| --- | --- | --- | --- |
| C1 | Can Compose Bridge run inside the sandbox? | 13, 25 | Those lessons use a checklist and show the output in `console` blocks |
| R1 | Can a rootless dockerd run inside a sandbox node? | 18 | The lesson uses a checklist and a quiz |
| K1 | Can kind start a single-node cluster inside a node within 4 GiB? | 25 | The lesson uses a checklist and Desktop's Kubernetes |
| M1 | Can Model Runner (`docker-model-plugin`) serve a small model on CPU inside a node within 4 GiB? | 29 | The model tasks become `optional` and the lessons are otherwise checklist-based |
| A1 | Can act run a workflow with Docker's actions inside a node, offline? | 22 | Workflows are linted with actionlint and their steps run as a local script |
| A2 | Can Testcontainers run tests against the node's Docker? | 22 | Integration tests use Compose only |
| A3 | Can a node run Docker-in-Docker, a mounted socket and rootless BuildKit? | 22 | The lesson compares them in `console` blocks |

Results:

- **C1 passed** (2026-09-28): `docker compose bridge convert` from Compose v5.5.1 runs inside a node and writes Kubernetes manifests with Kustomize overlays. Its transformer image, `docker/compose-bridge-kubernetes`, is 7.7 MB and comes through the mirror, so a conversion takes about two seconds once the mirror has it.
- **R1 passed with conditions** (2026-09-28): a rootless dockerd runs inside a node under a user with a `/etc/subuid` range. It needs `slirp4netns`, `fuse-overlayfs` and the `docker-rootless-extras` tarball that matches the Engine, an `XDG_RUNTIME_DIR` owned by that user, and a tmpfs data root, because overlayfs cannot stack on the node's overlay root filesystem. Without systemd there are no cgroups, so `--memory` and `--cpus` are silently ignored. The lesson must never run `dockerd-rootless-setuptool.sh check`'s suggested `modprobe`, since nodes share the VM kernel. The `reset` script kills non-root daemons and unmounts tmpfs mounts under `/home`.
- **A1 passed with conditions** (2026-09-28): act 0.2.83 from Alpine runs workflows on the node itself with `-P ubuntu-latest=-self-hosted`, and emulates `actions/checkout` by copying the working tree. A workflow of `run:` steps with two jobs, `needs` and a digest passed through job outputs ran in about 5 s. Docker's actions work too: `setup-buildx-action@v4` (with `driver-opts: network=host` to push to `localhost:5000`), `build-push-action@v7`, `login-action@v4` with `--var` and `-s`, and `bake-action@v7` with `source: .`. Cloning them from GitHub takes minutes and about 100 MB each, so the sandbox image keeps `action.yml` and `dist/` of pinned releases in `/opt/actions`, checked against their commits, and `~/.actrc` maps them with `--local-repository`; a run then takes about 12 s. `metadata-action@v6` reads the repository from the GitHub API and fails without it, so a 30-line stand-in on `127.0.0.1:8099` answers `GET /repos/{owner}/{repo}` and `~/.actrc` sets `GITHUB_API_URL` to it; with a remote `origin` on github.com, it then gives the documented tags for branch and tag pushes. The `gha` cache does not work under act (no `ACTIONS_RUNTIME_TOKEN`), so graded caching uses registry and local cache. `setup-qemu-action` is never mapped, and graded workflows never use it. act leaves a workspace in `~/.cache/act` after a failed run, which reset removes. act 0.2.83 still processes `::set-env::` and `::add-path::` (CVE-2026-34041, CVE-2026-34042, fixed in 0.2.86), so the sandbox image installs 0.2.89 from its release, checked against `checksums.txt`, and the workflows run unchanged.
- **K1 passed** (2026-09-28): kind v0.33.0 created a single-node Kubernetes 1.37.0 cluster (`kindest/node:v1.37.0@sha256:a1ed56cf…`, 355 MB to download, 1.3 GB on disk) inside a node capped at 1.5 GiB. The node peaked at about 1 GiB with the cluster running, and a two-node cluster fitted in 1.1 GiB. The first creation took 2 min 44 s with the image pull through the mirror; later ones took 30 to 80 s with `--wait` (29 s to a Ready node once nothing else ran in the node), so a lesson's setup can recreate the cluster within its 120 s. `kind load docker-image` copies an image in 4 s, a NodePort answers on the node through `extraPortMappings`, and the kind node's containerd pulls through the sandbox's mirror when `/etc/containerd/certs.d/docker.io/hosts.toml` names the mirror's IP (the name `mirror` does not resolve inside kind's nodes). The kubelet sets `kernel.panic` to 10 in Desktop's VM, as Desktop's own Kubernetes does; the user approved this. kubectl 1.36 comes from Alpine, one minor version behind the cluster, which is supported. Reset removes the clusters with the containers and `/root/.kube` with them.
- **A2 passed** (2026-09-28): Testcontainers for Python 4.15.0, installed from its pinned wheel over Alpine's `py3-docker-py`, `py3-dotenv`, `py3-wrapt`, `py3-typing-extensions` and `py3-urllib3`, ran a pytest test against a container of a freshly built image in about 6 s, and Ryuk removed the container afterwards. The Go and Java libraries, the ones Docker maintains, are shown in `console` blocks.
- **A3 passed** (2026-09-28): inside a node, `docker:29-dind` with TLS certificates in a shared volume served `docker:29-cli` on another container, which built and ran an image; a mounted socket listed the node's containers; `moby/buildkit:rootless` built and pushed as uid 1000 with `buildctl-daemonless.sh` and `--oci-worker-no-process-sandbox`, and as a `remote` buildx builder. The images are large (480, 224 and 377 MB), so a lesson pulls each once, through the mirror.
- **M1 passed with conditions** (2026-09-29): the Model Runner plugin 1.2.6, unpacked from Docker's `.deb`, installs `docker/model-runner:latest` (server v1.2.8, llama.cpp b9879 for CPU, a 4.02 GB image that comes through the mirror) inside a node. `ai/smollm2:360M-Q4_K_M` (256 MiB) loads in about 1.5 s and answers at about 50 tokens/s on 2 CPUs, and the runner with `ai/qwen3:0.6B-Q4_K_M` loaded uses 971 MiB. Docker Desktop's VM on the authoring machine has 1.93 GiB, so the module keeps the default 2048 MB limit rather than 4096, and its lessons load one model at a time. The runner pulls models itself, past the Engine's mirror; `MODEL_RUNNER_REGISTRY_MIRRORS` (found in the source, not the docs), set in the shell to the cache's address, brings a cached pull from 79 s to 2 s. vLLM and Diffusers need CUDA and are shown in `console` blocks. MCP Gateway v0.44.1 and Docker Agent v1.145.0 run fully on Engine. The `sbx` CLI v0.46.0 runs its daemon in a glibc container, but every sandbox needs KVM and a Docker sign-in, so the Sandboxes lessons are self-checked, and building a kit with Buildx is graded.

## 5. Authoring phases

One PR per module, as for Modules 1 to 12. Every existing lesson is checked against the current docs in phase A, so drift (for example nftables and gateway modes in Engine 28/29) is fixed.

| Phase | Modules | Includes |
| --- | --- | --- |
| A. Engine gaps | 4, 11, 13, 15, 16, 19 | the 7 lessons added to existing modules; the audit of existing lessons; spike C1 |
| B. Build and supply chain | 7, 8, 18, 20, 22 | spikes R1, A1, A2 and A3 |
| C. Orchestration | 23, 24, 25, 31 | spike K1 |
| D. Platforms | 26, 27, 28, 29 | spike M1 |

**Definition of done per module:**
- every lesson has objectives, sources, resources, at least one quiz or command question, and hands-on work suited to its sandbox mode
- there are diagrams for the module's key mechanisms
- there is an exam
- `bun run check` is green
- `bun run verify docker/<module>` passes and `--negative` fails every task

## 6. Coverage map

| docs.docker.com section | Modules |
| --- | --- |
| Get started, concepts | 1, 3 |
| Engine: install | 15 |
| Engine: containers (run, resource constraints, GPUs, start automatically, runmetrics) | 1, 2, 14, 21 |
| Engine: CLI (completion, proxy, filter, formatting) | 14 (filters and formatting), 16 (config, completion, proxy) |
| Engine: daemon (start, IPv6, proxy, live-restore, embedded containerd) | 11, 15 |
| Engine: storage (volumes, bind mounts, tmpfs, drivers, image mounts, containerd store) | 4, 9 |
| Engine: networking (drivers, port publishing, iptables/nftables, packet filtering) | 10, 11 |
| Engine: logging | 14 |
| Engine: security (incl. rootless, userns, seccomp, AppArmor, TLS) | 16, 17, 18 |
| Engine: swarm mode | 23, 24 |
| Engine API, SDKs, plugins | 16 |
| Build: concepts, Dockerfile, context, building, best practices | 5, 6 |
| Build: builders and drivers, multi-platform, cache, exporters | 6, 7 |
| Build: Bake | 8 |
| Build: checks, secrets, variables, CDI | 2, 5, 6 |
| Build: attestations, policies | 20 |
| Build: CI (GitHub Actions) | 22 |
| Build Cloud | 7, 27 |
| Compose: intro, getting started, how-tos, file reference | 12, 13 |
| Compose Bridge | 13, 25 |
| Docker Hub (repos, usage, image library, trusted content, mirror) | 3, 19 |
| Registry (distribution) | 19 |
| Docker Scout | 20 |
| Docker Hardened Images | 20 |
| Docker Desktop (setup, features, settings, troubleshoot) | 26 |
| Extensions (use + SDK overview) | 26 |
| Offload | 27 |
| Testcontainers | 22 |
| AI: Model Runner, models in Compose, MCP Catalog/Toolkit/Gateway, Docker Agent, Sandboxes, Gordon | 29 |
| Production practices, healthchecks, signals, tagging | 21 |
| Debugging and observability | 14 |
| Kubernetes on Desktop | 25, 26 |
| Windows containers | 28 |
