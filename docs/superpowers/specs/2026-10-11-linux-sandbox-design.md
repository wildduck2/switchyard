# The sandbox machine: Ubuntu with its own Docker and VS Code, and a layer per course

- **Date:** 2026-10-11
- **Status:** approved; §4, the first run shown live, added at the owner's request while planning
- **Depends on:** [Platform v2](./2026-09-27-platform-monorepo-design.md)
- **Changes:** [Rust course](./2026-10-11-rust-course-design.md) §3 (base and privileges) and §4 (VS Code again, in place of Neovim), and the Docker course's profile, `sandboxes/docker`
- **Superseded in part:** §1 (profiles that extend another), §5 (course layers) and the Docker Engine in §2's base by [Sandbox add-ons](./2026-10-12-sandbox-addons-design.md)

## Goal

Every sandbox is one full Linux machine, the same in every course: Ubuntu with its own Docker Engine, Git, VS Code and the everyday tools. A course adds only what it teaches, as a layer on top: Rust its toolchains, Docker its tools. Learners get the same machine everywhere and download only the layers their courses need.

## Decisions made in conversation

- **Base:** Ubuntu LTS, chosen over Debian 13, openSUSE Tumbleweed and Arch. Arch's official image is x86_64 only, and the owner's Mac and Docker are arm64.
- **Editor:** VS Code (openvscode-server) replaces Neovim. It is the most mature choice, and rust-analyzer's own team maintains its VS Code client.
- **Layers:** a profile can `extend` another, built by the runner's own image build (§1). Dockerfiles through BuildKit would rewrite the build path for little gain. Prebuilt images on a registry can come later, on top of this.
- **Order:** the Rust course moves first, then the Docker course.
- **First run:** pairing and the first start show what the runner is doing as it does it, on a sandbox page redesigned in the site's new style (§4). The owner asked for this while the first plan was written.
- **Two plans:**
  - The first covers §1–§4 and the Rust layer.
  - The second moves the Docker course and is written once the first has landed, from what the first one learned.
- **The Rust plan:** its Task 11 onward resumes after the first plan, on the new machine.

## 1. Profiles that extend another

- `sandboxes/linux/profile.yaml` is a profile like the others, with `base: ubuntu:<version>@sha256:<digest>`. The digest pins it, so a moved tag never changes the machine under a captured output.
- A course profile sets `extends: linux` in place of `base`.
  - A profile has exactly one of `base` and `extends`.
  - `extends` names another profile in `sandboxes/`, and a chain may not loop.
- A layer inherits every setting it does not set itself: `entrypoint`, `privileged`, `shell`, `workdir`, `resources`, `nodes`, `ports`, `volumes`, `mirror`, `editor`, `ready`, `reset` and `stop`.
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

- **Ubuntu:** 26.04 ("resolute"), the newest LTS, pinned by its digest. Docker's apt repository publishes Engine 29.8.1 for it on both arm64 and amd64 (spike L1).
- **Docker:** from Docker's apt repository, pinned to the versions the Docker course's outputs were captured with:
  - Engine 29.8.1 (`docker-ce`, `docker-ce-cli`), with `containerd.io` 2.3.5, which the repository pairs with it;
  - buildx 0.37.1 and Compose 5.5.1, as the CLI plugins.
- **The daemon:** `sandbox-dockerd` moves from the Docker profile into the base, with `/etc/docker/daemon.default.json`.
  - It keeps every subcommand the Docker lessons use: `restart`, `start`, `stop`, `reload`, `status`, `config-reset` and `logs`. 46 lessons call it.
  - `sandbox-dockerd supervise` is the entrypoint. It runs dockerd and, in node 1, the editor (§3), and starts each again if it exits.
  - It starts sshd and the GitHub API stand-in only where a layer installs them, as the Docker layer does.
  - `/var/lib/docker` is on a volume of each node's own (`volumes: [/var/lib/docker]`, §6), removed with the node.
- **Privileges:** every node runs privileged, which its own Docker needs.
  - This replaces the Rust spec's "not privileged" (§3). A Rust node can now change the kernel it shares with Docker Desktop's VM, as a Docker node already can.
  - The resets put back what lessons change, as the Docker course's reset does.
- **Mirror:** `mirror: true`. Every machine's Docker pulls Docker Hub images through the runner's cache.
- **Editor:** VS Code in node 1 (§3).
- **Tools, from Ubuntu:**
  - git, curl, wget and ca-certificates;
  - jq, nano, vim, Ubuntu's neovim (with no custom config) and less;
  - tree, htop, procps, psmisc, iproute2, iputils-ping, bind9-dnsutils, netcat-openbsd and rsync;
  - unzip, zip, xz-utils, file, python3 and bash-completion;
  - GNU coreutils (`coreutils-from-gnu`) in place of the uutils that 26.04 ships by default, so `ls` and the rest print what GNU's do.
- **Shell and folders:**
  - The shell is `bash -l`, and the workdir is `/root/lab`.
  - `/etc/profile.d/switchyard.sh` sets the prompt and the PATH, as each profile's does now.
  - The image's `ubuntu` user goes, so the first user a lesson adds gets UID 1000.
- **Nodes and ports:**
  - `nodes: { default: 1, max: 3 }`.
  - `ports: [8080-8089]` on the learner's 127.0.0.1, as now, plus the editor's port (§3).
- **Resources:** `memory: 2048`, `cpus: 2`, the Docker profile's today. A layer that needs more sets its own.
- **`sandbox-ready`:** passes when the node's Docker answers `docker info` and, in node 1, the editor answers on its port.
- **`sandbox-reset`:**
  - Puts back the default `daemon.json` with `sandbox-dockerd config-reset`, which restarts Docker only if it changed.
  - Removes every container, volume and network in the node's Docker, its build cache and its untagged images. Pulled images stay, so a reset does not download them again.
  - Then ends the learner's processes. It spares the entrypoint's own tree (dockerd, containerd and the editor), the terminals' exec roots and itself. The Rust reset's rule today would kill dockerd and the editor, so the base's rule spares that tree by its root.
  - Empties `/root/lab` and `/tmp`.
  - Restarts the editor and clears its open editors and terminals, keeping its extensions and settings.
- The base has no `stop`. The Docker profile's `stop`, which removes the containers on NFS volumes first, stays in the Docker layer.

## 3. Editor: VS Code

This is the Rust spec's §4 design, moved into the base so that every course has it.

- **Server:**
  - openvscode-server 1.109.5, pinned and checked against its SHA-256, runs in node 1 only.
  - `sandbox-dockerd supervise` starts `sandbox-editor supervise` in node 1, which starts the server and starts it again if it exits. `sandbox-editor` also has `status`, `stop`, `start` and `restart`.
  - It runs with `--connection-token-file /etc/switchyard/editor-token` on 127.0.0.1:8091 inside node 1, behind the gate.
- **Gate** (found while planning):
  - VS Code's own token check trades `?tkn=` for a `SameSite=Lax` cookie. A browser does not send that cookie from an iframe on another site, so the Editor tab could never load.
  - A small gate, `sandbox-editor.cjs`, run by the Node.js that ships inside openvscode-server, listens on port 8090 in node 1. The profile says so with `editor: { port: 8090 }`, which replaces today's `editor: [command]`.
  - The token is the first part of the path: `http://127.0.0.1:<port>/<token>/`. The gate refuses every request, page or WebSocket, that does not carry it. It strips it and passes the request on with the token's cookie and `X-Forwarded-Prefix: /<token>`, so the links VS Code writes keep the prefix.
  - The first page load after the gate starts gets `Clear-Site-Data: "storage"` and a reload. A reset restarts the editor, so the browser forgets the open editors, terminals and layout it kept for the old one.
  - The first plan opens it in Chromium, Firefox and WebKit, in the Editor tab and in a tab of its own.
- **Token:**
  - 24 random bytes, new for every node 1, written to the token file (0600) before the node starts.
  - It is never in the environment or the log; the gate writes `<token>` in its place. The runner reports it only on the paired WebSocket, never on `/health`.
  - Without the token, the gate answers 403 and VS Code is never reached.
- **Port:** published on the learner's 127.0.0.1. The runner uses the same number when it is free and any free port otherwise, and reports the one it used in `SandboxInfo.editor: { port, token }`.
- **Extensions:**
  - Pinned VSIX files from Open VSX, or from a project's own release, each checked against its SHA-256 and installed when the image is built.
  - The base gets Docker's extension 0.18.0 and Red Hat's YAML 1.25.0, from Open VSX (spike L3).
  - `product.json` loses its `extensionsGallery`, so no extension installs from a gallery or updates itself.
  - Layers add their own (§5).
- **Settings:** telemetry off, no welcome page, `/root/lab` as the default folder, `bash -l` in its terminals, the page's light or dark theme, and autosave a second after an edit. Autosave never formats; an explicit save (`Ctrl+S`) does.
- **Webviews** (the Markdown preview, rust-analyzer's views) load their frame from `{{uuid}}.vscode-cdn.net`, as openvscode-server's `product.json` ships it (spike L2). The frame is VS Code's own static page for the server's commit; what a webview shows comes from the server. It stays, as that address gives each webview an origin of its own, which one local port cannot.
- **In the site:**
  - **Editor tab:** the dock gets it back beside the terminals, as an iframe on `http://127.0.0.1:<port>/<token>/?folder=<folder>`. It is made on first use and then kept behind the terminals, so switching back keeps the open files and rust-analyzer's state.
  - **New-tab link:** opens the editor in its own browser tab, for a browser that refuses the iframe.
  - **Header button:** an Editor button beside the terminal's opens the dock on the Editor tab.
  - **Tasks:** "Open in the editor", on a task that names a `folder`, opens that folder.
- **What goes:** Neovim's path. That is `editor` as a terminal command, the runner's editor session, the Editor tab as a terminal, and the Rust profile's Neovim build and its config.

## 4. The first run, live

The first start downloads Ubuntu and builds two images, the base and then the course's layer. That takes minutes, and a spinner with no news looks stuck. The learner sees each stage and the build's own output as it happens.

- **Stages:** the runner reports the start as steps in `SandboxInfo.setup`, each with an id, a label, a state (`waiting`, `active`, `done` or `failed`) and its start and end times.
  - "Download ubuntu:26.04", when the base's image is not on the machine;
  - "Build the Linux image", when the base's image is missing;
  - "Build the Rust image", when the layer's image is missing;
  - "Start node 1", then each further node.
  - A start that builds nothing has only the node steps. When a build fails, its step is `failed` and the steps after it stay `waiting`.
- **The log:** under the stages, the runner's log streams line by line, as the build prints it, and stays in view at its newest line until the learner scrolls up. It can be copied whole.
- **The sandbox page,** redesigned in the site's new style (duck-ui, the numbered steps of its docs):
  1. **Start the runner:** the command, with a copy button.
  2. **Pair:** the code the runner prints.
  3. **Start the sandbox:** the stages, each with its time, and the log under them. A failure shows the error, the log and "Try again".
  - A finished step folds to one line with a check. Once the sandbox is ready, the page leads with the machine itself: its profile, with the description that states its size (spike L5), nodes, ports, the editor and the actions.
- **From a lesson:** "Set up the sandbox" opens the sandbox page for that lesson's profile. Once paired, the page starts that profile itself, and a link leads back to the lesson.
- **The dock** shows the same stages and log while the sandbox starts.

## 5. Course layers

### Rust: `sandboxes/rust`, first

- `extends: linux`.
- **`prepare`:** today's steps without Neovim, from Ubuntu's archive instead of Debian's:
  - rustup from its pinned release;
  - Rust 1.99.0 with its components and the musl and WASI targets;
  - the pinned nightly with Miri;
  - wasmtime, cargo-semver-checks, cargo-expand, cbindgen and mini-redis;
  - the course's crates, fetched so that builds work offline;
  - build-essential, pkg-config, libssl-dev, gdb, lldb, valgrind, musl-tools and ripgrep, and libclang from the LLVM release Ubuntu's lldb comes from;
  - the `sy-*` graders.
- **Extensions:** rust-analyzer 0.3.3073 (Open VSX, the newest stable; 0.4.3079 is a nightly), CodeLLDB 1.12.3 (its GitHub release, for the node's architecture) and Even Better TOML 0.21.2 (Open VSX). rust-analyzer runs the toolchain's own `rust-analyzer` component, so its version matches the compiler's.
- **`reset`:** `sandbox-reset`, then today's Rust steps:
  - unset `rustup override`s whose folders are gone;
  - remove programs the learner installed with `cargo install`;
  - empty the grading copies.
- **`ready`:** `sandbox-ready && rustc --version | cut -d' ' -f2`.
- **Nodes and resources:**
  - `nodes: { default: 1, max: 1 }`, as now.
  - `memory` is spike L4's peak with no OOM kill, its anonymous memory with swap counted, plus 25%, rounded up to a multiple of 512 MiB. When that is 2048 or less, the layer takes the base's 2048.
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

## 6. Platform changes

- **Kit:**
  - The profile schema gains `extends`.
  - Parsing checks for exactly one of `base` and `extends`, a known name and no loop.
  - Loading resolves a chain into one profile with the inherited settings filled in.
  - `editor` becomes `{ port }`, and `SandboxInfo.editor` becomes `{ port, token }`.
  - The profile schema gains `volumes`, paths each node keeps on a volume of its own. dockerd cannot keep its overlay storage on the container's own overlay root. The `docker:dind` image declares `/var/lib/docker` a volume for that reason, and Ubuntu's image does not, so the base declares it here (found while planning).
  - `SandboxInfo.setup` carries the stages (§4). The protocol's version goes up, so a runner and a site that disagree say so.
- **Runner:**
  - `loadProfiles` resolves the chains and hashes each layer over its base.
  - `prepareImage` builds a missing base before the layer.
  - Replaced images are removed for every profile.
  - The editor's token and port behaviour comes back from dafc20f, and the editor's terminal session goes.
  - The image keeps the profile's `volumes`, and the profile's hash covers them.
  - A start reports its stages as it goes (§4).
- **Web:**
  - The Editor tab, the new-tab link and "Open in the editor" come back from 8cb2bac, fitted to today's dock.
  - The header gets its Editor button, and the editor's terminal session goes from `terms.ts`.
  - The sandbox page and the dock's start view are redesigned around the stages and the live log (§4).
- **Verify** is unchanged; it runs on the new machines.

## 7. Spikes, before the build tasks

| Spike | Question | Decides |
|---|---|---|
| L1 | Does Docker's apt repository publish Engine 29.8.1, buildx 0.37.1 and Compose 5.5.1 for Ubuntu 26.04 on both arm64 and amd64? | The Ubuntu version: 26.04 if so, else 24.04 |
| L2 | Do VS Code's webviews load from the local openvscode-server rather than a CDN? | Whether `product.json` needs its webview address changed |
| L3 | Which of rust-analyzer, Even Better TOML, Docker's extension and Red Hat's YAML does Open VSX publish, at which versions? | The pinned extension list |
| L4 | What is the memory peak in a Rust node with dockerd, VS Code, rust-analyzer and a tokio build running? | The Rust layer's `memory` |
| L5 | How large are the base and each layer? | The size each profile's description states |

L1, L2 and L3 ran while the first plan was written:

- **L1:** yes. Ubuntu 26.04 gets `docker-ce` 5:29.8.1-1~ubuntu.26.04~resolute, `containerd.io` 2.3.5, buildx 0.37.1 and Compose 5.5.1, on arm64 and amd64.
- **L2:** no. `product.json` sends webviews to `{{uuid}}.vscode-cdn.net`, and that stays (§3).
- **L3:** Red Hat's YAML 1.25.0, Docker's extension 0.18.0 (a file per architecture), rust-analyzer 0.3.3073 (the newest stable; 0.4.3079 is a nightly) and Even Better TOML 0.21.2. CodeLLDB 1.12.3 comes from its GitHub release.

L4 and L5 need the images, so the first plan runs them once each is built. Docker Desktop's VM has about 1.93 GiB, less than the Rust node's 2560 MiB limit, so L4 holds the node to what the VM can give before it measures.

## 8. Testing

- **Kit:** `extends` parsing (both or neither of `base` and `extends`, an unknown name, a loop), each inherited setting and its override, and the editor's port.
- **Runner:**
  - A change to the base changes every layer's tag.
  - The base is built before the layer.
  - Replaced images are removed.
  - The token is new for every node 1 and never reaches the environment or the log.
  - The editor's port falls back to a free one.
  - A first start reports a download, two builds and the nodes, in order. A start with only the layer missing reports one build. A failed build marks its step and leaves the rest waiting.
- **Gate:** a request without the token, with a wrong one or with the token as only the start of the path's first part is refused, and VS Code is never contacted. A refused WebSocket gets no upgrade. The token never reaches its log.
- **Web:**
  - The Editor tab's address carries the token and the folder; the header button opens the dock on the Editor tab; the new-tab link points at the same address.
  - The setup flow shows the right step for each state of the runner, and a lesson's link carries its profile and leads back.
- **End to end, on the runner:**
  - Both images build.
  - In a Rust node, `docker info` answers and `docker build` of an image `FROM scratch` succeeds, with no pull.
  - VS Code answers with the token and refuses without it.
  - A Rust file shows rust-analyzer's diagnostics and inlay hints, checked on a Playwright screenshot.
  - The setup flow, caught mid-build on a Playwright screenshot in the light and dark themes, shows the stages and the log.
- **Courses:** the runner's verify over the Rust course, then over the Docker course; every lesson passes.

## 9. Out of scope

- Prebuilt images on a registry, pulled instead of built. These can come later, on top of §1.
- One image with every course's tools at once.
- A Linux course. The base can run on its own (§1), but no course uses it yet.

## 10. Risks

- **Docker course outputs:** they change wherever GNU tools replace BusyBox. The verify finds the graded ones. Ungraded outputs are captured again wherever a lesson shows the node's own tools.
- **Missing Docker version:** settled by spike L1: Docker's repository has 29.8.1 for 26.04 on both architectures.
- **Privileged Rust nodes:** a Rust node can change the VM's kernel settings, as a Docker node can. The resets put back what the lessons change.
- **Image sizes:** the base adds Docker and VS Code to every course's download. Spike L5 measures them, and each profile's description, which the sandbox page shows, states its size.
