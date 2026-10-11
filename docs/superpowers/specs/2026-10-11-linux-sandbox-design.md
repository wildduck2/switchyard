# The sandbox machine: Ubuntu with its own Docker and VS Code, and a layer per course

- **Date:** 2026-10-11
- **Status:** approved in conversation, awaiting review of this written spec
- **Depends on:** [Platform v2](./2026-09-27-platform-monorepo-design.md)
- **Changes:** [Rust course](./2026-10-11-rust-course-design.md) §3 (base and privileges) and §4 (VS Code again, in place of Neovim), and the Docker course's profile, `sandboxes/docker`

## Goal

Every sandbox is one full Linux machine, the same in every course: Ubuntu with its own Docker Engine, Git, VS Code and the everyday tools. A course adds only what it teaches, as a layer on top: Rust its toolchains, Docker its tools. Learners get the same machine everywhere and download only the layers their courses need.

## Decisions made in conversation

- **Base:** Ubuntu LTS, chosen over Debian 13, openSUSE Tumbleweed and Arch. Arch's official image is x86_64 only, and the owner's Mac and Docker are arm64.
- **Editor:** VS Code (openvscode-server) replaces Neovim. It is the most mature choice, and rust-analyzer's own team maintains its VS Code client.
- **Layers:** a profile can `extend` another, built by the runner's own image build (§1). Dockerfiles through BuildKit would rewrite the build path for little gain. Prebuilt images on a registry can come later, on top of this.
- **Order:** the Rust course moves first, then the Docker course.
- **Two plans:**
  - The first covers §1–§3 and the Rust layer.
  - The second moves the Docker course and is written once the first has landed, from what the first one learned.
- **The Rust plan:** its Task 11 onward resumes after the first plan, on the new machine.

## 1. Profiles that extend another

- `sandboxes/linux/profile.yaml` is a profile like the others, with `base: ubuntu:<version>@sha256:<digest>`. The digest pins it, so a moved tag never changes the machine under a captured output.
- A course profile sets `extends: linux` in place of `base`.
  - A profile has exactly one of `base` and `extends`.
  - `extends` names another profile in `sandboxes/`, and a chain may not loop.
- A layer inherits every setting it does not set itself: `entrypoint`, `privileged`, `shell`, `workdir`, `resources`, `nodes`, `ports`, `mirror`, `editor`, `ready`, `reset` and `stop`.
  - `name`, `title`, `description` and `prepare` are its own.
  - Its `prepare` runs on top of the base's image, and its `files` are copied over the base's.
- A script a layer sets (`ready.run`, `reset`, `stop`) replaces the base's.
  - The base installs its own as commands, `sandbox-ready` and `sandbox-reset`, so a layer's script can run the base's first.
- **The images:**
  - The runner builds `switchyard-sandbox-linux:<hash>` first, then `switchyard-sandbox-<course>:<hash>` from it. Both use the prepare-and-commit steps it uses today, with the same build cache and streamed log.
  - A layer's hash covers its base's hash, so a change to the base rebuilds every layer on its next start.
- **Old images:** when a build replaces an image, the runner removes the image it replaced, base and layers alike, so no image is left orphaned. A base stays while the current image of any layer is built on it.
- The base can be started on its own like any other profile, as a plain Linux machine.

## 2. The base machine: `sandboxes/linux`

- **Ubuntu:** the newest LTS for which Docker's apt repository publishes Engine 29.8.1 for both arm64 and amd64. That is 26.04 if it does and 24.04 otherwise; spike L1 decides.
- **Docker:** from Docker's apt repository, pinned to the versions the Docker course's outputs were captured with:
  - Engine 29.8.1 (`docker-ce`, `docker-ce-cli`), with the `containerd.io` the repository pairs with it;
  - buildx 0.37.1 and Compose 5.5.1, as the CLI plugins.
- **The daemon:** `sandbox-dockerd` moves from the Docker profile into the base, with `/etc/docker/daemon.default.json`.
  - It keeps every subcommand the Docker lessons use: `restart`, `start`, `stop`, `reload`, `status`, `config-reset` and `logs`. 46 lessons call it.
  - `sandbox-dockerd supervise` is the entrypoint. It runs dockerd and, in node 1, the editor (§3), and starts each again if it exits.
  - It starts sshd and the GitHub API stand-in only where a layer installs them, as the Docker layer does.
- **Privileges:** every node runs privileged, which its own Docker needs.
  - This replaces the Rust spec's "not privileged" (§3). A Rust node can now change the kernel it shares with Docker Desktop's VM, as a Docker node already can.
  - The resets put back what lessons change, as the Docker course's reset does.
- **Mirror:** `mirror: true`. Every machine's Docker pulls Docker Hub images through the runner's cache.
- **Editor:** VS Code in node 1 (§3).
- **Tools, from Ubuntu:**
  - git, curl, wget and ca-certificates;
  - jq, nano, vim, Ubuntu's neovim (with no custom config) and less;
  - tree, htop, procps, iproute2, iputils-ping, dnsutils, netcat-openbsd and rsync;
  - unzip, zip, python3 and bash-completion.
- **Shell and folders:**
  - The shell is `bash -l`, and the workdir is `/root/lab`.
  - `/etc/profile.d/switchyard.sh` sets the prompt and the PATH, as each profile's does now.
- **Nodes and ports:**
  - `nodes: { default: 1, max: 3 }`.
  - `ports: [8080-8089]` on the learner's 127.0.0.1, as now, plus the editor's port (§3).
- **Resources:** `memory: 2048`, `cpus: 2`, the Docker profile's today. A layer that needs more sets its own.
- **`sandbox-ready`:** passes when the node's Docker answers `docker info` and, in node 1, the editor answers on its port.
- **`sandbox-reset`:**
  - Puts back the default `daemon.json` with `sandbox-dockerd config-reset`, which restarts Docker only if it changed.
  - Removes every container, image, volume, network and build cache entry in the node's Docker.
  - Then ends the learner's processes. It spares the entrypoint's own tree (dockerd, containerd and the editor), the terminals' exec roots and itself. The Rust reset's rule today would kill dockerd and the editor, so the base's rule spares that tree by its root.
  - Empties `/root/lab` and `/tmp`.
  - Restarts the editor and clears its open editors and terminals, keeping its extensions and settings.
- The base has no `stop`. The Docker profile's `stop`, which removes the containers on NFS volumes first, stays in the Docker layer.

## 3. Editor: VS Code

This is the Rust spec's §4 design, moved into the base so that every course has it.

- **Server:**
  - openvscode-server 1.109.5, pinned and checked against its SHA-256, runs in node 1 only.
  - `sandbox-dockerd supervise` starts it and starts it again if it exits.
  - It runs with `--connection-token-file /etc/switchyard/editor-token` and listens on port 8090 inside node 1. The profile says so with `editor: { port: 8090 }`, which replaces today's `editor: [command]`.
- **Token:**
  - 24 random bytes, new for every node 1, written to the token file (0600) before the node starts.
  - It is never in the environment or the log. The runner reports it only on the paired WebSocket, never on `/health`.
  - Without the token, the server answers nothing but its error page.
- **Port:** published on the learner's 127.0.0.1. The runner uses the same number when it is free and any free port otherwise, and reports the one it used in `SandboxInfo.editor: { port, token }`.
- **Extensions:**
  - Pinned VSIX files from Open VSX, or from a project's own release, each checked against its SHA-256 and installed when the image is built.
  - The base gets Docker's and Red Hat's YAML extensions, if Open VSX has them (spike L3).
  - Layers add their own (§4).
- **Settings:** telemetry off, no welcome page, `/root/lab` as the default folder, and format on save.
- **Webviews** (the Markdown preview, rust-analyzer's views) load from the local server, never from a CDN (spike L2).
- **In the site:**
  - **Editor tab:** the dock gets it back beside the terminals, as an iframe on `http://127.0.0.1:<port>/?tkn=<token>&folder=<folder>`. It is made on first use and then kept behind the terminals, so switching back keeps the open files and rust-analyzer's state.
  - **New-tab link:** opens the editor in its own browser tab, for a browser that refuses the iframe.
  - **Header button:** an Editor button beside the terminal's opens the dock on the Editor tab.
  - **Tasks:** "Open in the editor", on a task that names a `folder`, opens that folder.
- **What goes:** Neovim's path. That is `editor` as a terminal command, the runner's editor session, the Editor tab as a terminal, and the Rust profile's Neovim build and its config.

## 4. Course layers

### Rust: `sandboxes/rust`, first

- `extends: linux`.
- **`prepare`:** today's steps without Neovim, from Ubuntu's archive instead of Debian's:
  - rustup from its pinned release;
  - Rust 1.99.0 with its components and the musl and WASI targets;
  - the pinned nightly with Miri;
  - wasmtime, cargo-semver-checks, cargo-expand, cbindgen and mini-redis;
  - the course's crates, fetched so that builds work offline;
  - build-essential, gdb, lldb, valgrind, musl-tools and libclang;
  - the `sy-*` graders.
- **Extensions:** rust-analyzer 0.4.3079 (Open VSX), CodeLLDB 1.12.3 (its GitHub release, for the node's architecture) and Even Better TOML (Open VSX). rust-analyzer runs the toolchain's own `rust-analyzer` component, so its version matches the compiler's.
- **`reset`:** `sandbox-reset`, then today's Rust steps:
  - unset `rustup override`s whose folders are gone;
  - remove programs the learner installed with `cargo install`;
  - empty the grading copies.
- **`ready`:** `sandbox-ready && rustc --version | cut -d' ' -f2`.
- **Nodes and resources:**
  - `nodes: { default: 1, max: 1 }`, as now.
  - `memory` is spike L4's peak plus 25%, rounded up to 512 MiB.
- **Lessons:**
  - `the-editor` is written again for VS Code, as the original outline had it: diagnostics, quick fixes, inlay hints, go to definition, rename, the run and debug lenses, and format on save.
  - The other lessons, the exam and `course.yaml` stop naming Neovim.
  - Outputs that show the OS are captured again on Ubuntu.
  - Every lesson written so far is verified again.

### Docker: `sandboxes/docker`, second

- `extends: linux`.
- **`prepare`:** today's tools move off Alpine's packages.
  - A tool comes from Ubuntu's archive when that version is the one the course captured, or prints the same.
  - Otherwise it comes from its pinned release, checked as today.
  - The tools, by group:
    - inspection and networking: tcpdump, conntrack, nftables, attr and slirp4netns;
    - rootless mode;
    - docker-bench-security;
    - supply chain: cosign, yq, Trivy and Notation;
    - registries: crane, oras and skopeo;
    - CI: act, actionlint, Node, pytest and Testcontainers;
    - the dev containers CLI;
    - Kubernetes: kind and kubectl;
    - Docker's AI plugins: Model Runner, the MCP Toolkit and Docker Agent;
    - kit-tck, the sandbox kits' conformance checker;
    - ssh between nodes.
- **`reset` and `stop`:** its own replace the base's. They already clean everything the base's would, and more.
- **Nodes and ports:** `nodes: { default: 1, max: 3 }` and `ports: [8080-8089, 9090]`, as now.
- **Lessons:**
  - All 240 are verified again.
  - Outputs that changed are captured again: GNU tools where BusyBox printed before, paths and package names.
  - Prose that names Alpine as the node's OS changes. A lesson that runs an Alpine image keeps it.

## 5. Platform changes

- **Kit:**
  - The profile schema gains `extends`.
  - Parsing checks for exactly one of `base` and `extends`, a known name and no loop.
  - Loading resolves a chain into one profile with the inherited settings filled in.
  - `editor` becomes `{ port }`, and `SandboxInfo.editor` becomes `{ port, token }`.
- **Runner:**
  - `loadProfiles` resolves the chains and hashes each layer over its base.
  - `prepareImage` builds a missing base before the layer.
  - Replaced images are removed for every profile.
  - The editor's token and port behaviour comes back from dafc20f, and the editor's terminal session goes.
- **Web:**
  - The Editor tab, the new-tab link and "Open in the editor" come back from 8cb2bac, fitted to today's dock.
  - The header gets its Editor button, and the editor's terminal session goes from `terms.ts`.
- **Verify** is unchanged; it runs on the new machines.

## 6. Spikes, before the build tasks

| Spike | Question | Decides |
|---|---|---|
| L1 | Does Docker's apt repository publish Engine 29.8.1, buildx 0.37.1 and Compose 5.5.1 for Ubuntu 26.04 on both arm64 and amd64? | The Ubuntu version: 26.04 if so, else 24.04 |
| L2 | Do VS Code's webviews load from the local openvscode-server rather than a CDN? | Whether `product.json` needs its webview address changed |
| L3 | Which of rust-analyzer, Even Better TOML, Docker's extension and Red Hat's YAML does Open VSX publish, at which versions? | The pinned extension list |
| L4 | What is the memory peak in a Rust node with dockerd, VS Code, rust-analyzer and a tokio build running? | The Rust layer's `memory` |
| L5 | How large are the base and each layer? | The sizes the sandbox page states |

## 7. Testing

- **Kit:** `extends` parsing (both or neither of `base` and `extends`, an unknown name, a loop), each inherited setting and its override, and the editor's port.
- **Runner:**
  - A change to the base changes every layer's tag.
  - The base is built before the layer.
  - Replaced images are removed.
  - The token is new for every node 1 and never reaches the environment or the log.
  - The editor's port falls back to a free one.
- **Web:** the Editor tab's address carries the token and the folder; the header button opens the dock on the Editor tab; the new-tab link points at the same address.
- **End to end, on the runner:**
  - Both images build.
  - In a Rust node, `docker info` answers and `docker build` of an image `FROM scratch` succeeds, with no pull.
  - VS Code answers with the token and refuses without it.
  - A Rust file shows rust-analyzer's diagnostics and inlay hints, checked on a Playwright screenshot.
- **Courses:** the runner's verify over the Rust course, then over the Docker course; every lesson passes.

## 8. Out of scope

- Prebuilt images on a registry, pulled instead of built. These can come later, on top of §1.
- One image with every course's tools at once.
- A Linux course. The base can run on its own (§1), but no course uses it yet.

## 9. Risks

- **Docker course outputs:** they change wherever GNU tools replace BusyBox. The verify finds the graded ones. Ungraded outputs are captured again wherever a lesson shows the node's own tools.
- **Missing Docker version:** Docker's repository may not have 29.8.1 for either LTS. Then the base takes the newest LTS with the oldest 29.x the repository has for it, and the Docker course's version outputs are captured again.
- **Privileged Rust nodes:** a Rust node can change the VM's kernel settings, as a Docker node can. The resets put back what the lessons change.
- **Image sizes:** the base adds Docker and VS Code to every course's download. Spike L5 measures them, and the sandbox page states them.
