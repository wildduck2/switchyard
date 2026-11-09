# Add-ons: one Linux machine, with what a course needs switched on

- **Date:** 2026-10-12
- **Status:** for the owner's review
- **Changed by:** [Lesson add-ons](./2026-10-27-lesson-addons-design.md), which removes the switches, the question and the preference: a lesson installs what it uses, and §5 and §7 hold only where that spec leaves them
- **Depends on:** [The sandbox machine](./2026-10-11-linux-sandbox-design.md)
- **Changes:** that spec's §1 (profiles that extend another) and §5 (course layers), which add-ons replace; its §2, since Docker leaves the base; the [Rust course](./2026-10-11-rust-course-design.md)'s sandbox; the sandbox page's list of profiles

## Goal

The sandbox is one Linux machine. Docker, Rust and whatever later courses teach are add-ons: the learner switches them on and off on the sandbox page, and each one installs into the running machine or comes off it completely. A course says which add-ons it needs, and the site turns them on, after asking unless the learner said not to ask.

## Decisions made in conversation

- **One machine, add-ons on it.** The owner: Linux is the default, with all its package management, and choosing Docker or Rust sets that up on the same Linux, never a separate container with its own Linux.
- **Switches:** the sandbox page lists the add-ons, each with a switch.
- **Courses ask:** a course that needs an add-on asks whether to turn it on. The learner can tell the site to turn on what a course needs without asking.
- **Live:** turning an add-on on installs it into the running nodes, and turning it off removes it from them. Nothing is recreated, and the learner's work stays.
- **Clean:** the owner asked that nothing be left over. That covers dead code, Docker in the base, data no longer used, and orphan images, containers, volumes and caches. Turning an add-on off leaves the machine as it was before it was on (§3).
- **Snapshots instead of layers:** the runner keeps an image of the machine with the add-ons the learner has on, so a start takes seconds and not the length of every install (§4). `extends` and the per-course profiles go.
- **The Docker course** stays on its own machine, `sandboxes/docker`, until the second plan moves it onto Linux with the Docker add-on and its course tools.
- **The Rust course** moves now, onto Linux with the Rust add-on. Plan 1's Tasks 9 to 11 are done by this spec's plan instead.

## 1. Add-ons in the repo

- An add-on is a folder, `sandboxes/<profile>/addons/<name>/`, holding `addon.yaml` and an optional `files/` folder. Only `linux` has add-ons.
- **`addon.yaml`:**
  - `name`: lowercase letters, digits and dashes, the same as its folder, and unique across every profile;
  - `title` and `description`, as the sandbox page shows them;
  - `install`: a POSIX `sh` script that installs it, run as root;
  - `remove`: a POSIX `sh` script that undoes every change `install` made;
  - `files`: the folder whose tree is copied to `/` before `install`. The runner deletes those files, and only the files, before `remove`: a folder may have been there before, as Ubuntu's `/opt` is, so the folders an add-on made are `remove`'s to delete;
  - `ready`: `{ run, timeout }`. `run` exits 0 once the add-on works and prints its version, such as `29.8.1`; `timeout` defaults to 60 seconds;
  - `reset`: run on every node by a soft reset, before the profile's own;
  - `memory`: the MiB per node it needs, when that is more than the profile's.
- A key the parser does not know is refused.
- An add-on's files may not overlap its profile's files or another add-on's. Removing them must never delete something another part of the machine put there.
- **How the scripts run:** `sh -ec` (stop at the first failing command), as root, with:
  - `SANDBOX_CACHE=/var/cache/switchyard/<name>`, the add-on's own folder in the `switchyard-addons` volume, where it keeps its downloads;
  - `SANDBOX_ADDON_HASH`, the hash of its `install` and files;
  - `PATH` with `/usr/local/lib/sandbox` first, where the base's helpers are (§8);
  - `DEBIAN_FRONTEND=noninteractive` and `HOME=/root`.
- **The cache:** around every install, the runner marks the time and afterwards deletes the downloads in `$SANDBOX_CACHE/files` that the install did not use, as the base's build does.
- **The hash:** covers `install` and the files. A change to either is a new version of the add-on: a new snapshot and a new stash (§4, §8).

## 2. Turning an add-on on

- The runner installs an add-on into each running node in turn:
  1. it copies the files;
  2. it runs `install`, with its output going to the log line by line, as a build's does;
  3. it runs `ready.run` until it passes, and keeps the version it printed.
- Installs and removals go through the sandbox's queue, one at a time, after any start or reset in progress.
- **Memory:** when the add-on needs more memory per node than the sandbox has, the runner raises every node's limit first, live (`POST /containers/{id}/update`). It never lowers a limit while the nodes run. The next start uses the most memory the profile or any add-on that is on needs.
- **Failure:** an install that fails on any node takes that add-on off again:
  - the runner runs `remove` on the node where it failed, and on every node that already has it;
  - the add-on is no longer wanted, and its status keeps the error;
  - the request fails with the error code `addon-failed`, and the error names the node, the exit status and the last lines of the output;
  - the sandbox stays up, with everything else as it was.
- **New nodes:** a node added to a running sandbox starts from the sandbox's image, and then gets the wanted add-ons it lacks.
- **Status:** every add-on of the running sandbox's profile that is wanted, installed somewhere, or failed has a status:
  - `waiting`: wanted, not on every node yet;
  - `installing`, with the node it is on;
  - `ready`, with its version;
  - `removing`: not wanted, still on a node;
  - `failed`, with its error.

## 3. Turning an add-on off, and what clean means

- The runner deletes the add-on's files on each node in turn, and then runs `remove` there, which deletes the folders the install made.
- `remove` undoes `install`:
  - it uninstalls the packages and what only they pulled in;
  - it removes the repositories, keys, users, groups and folders the install added;
  - it removes the VS Code extensions, and restarts the editor so their settings go too;
  - it stops what the add-on ran.
- **Clean, as a test:** in a node, list every file outside the folders that change on their own, with its type, mode, owner and a hash of its content. The list after turning an add-on on and off again equals the list before. The folders that change on their own:
  - `/proc`, `/sys`, `/dev`, `/run` and `/tmp`;
  - `/var/log` and `/var/cache`, where the add-on cache is;
  - apt's package lists;
  - dpkg's and the account files' backups (`*-old`, `/etc/*-`);
  - `/root/.openvscode-server`, which VS Code writes as it runs;
  - `/root/lab`;
  - the node's volume, `/var/lib/docker`.
- **What stays:** the add-on's downloads in `switchyard-addons`. Turning it on again then downloads nothing, and the stash (§8) makes it quick. A download no install has used is deleted by the next install, and the folder of an add-on the repo no longer has is deleted (§11).

## 4. Snapshots

- **What a start runs:** the image of the profile with the add-ons that are on, in name order. Each add-on is one image on the one before:
  - `switchyard-sandbox-linux:<hash>`, the base;
  - with Docker on, `switchyard-sandbox-linux:<hash of the base, docker and Docker's hash>`;
  - with Rust on as well, the next level, built on that one.
- **Building a level:**
  - It is the add-on's own `install`, run in a build container of the image below, with the add-on cache mounted.
  - The image is committed with the profile's entrypoint and volumes, and the labels `dev.switchyard=image`, `dev.switchyard.profile` and `dev.switchyard.addons`, which lists the add-ons in it.
  - A first start shows each level as a stage of its own, "Add Rust to the Linux image", with its output in the log.
- **A level that fails** fails the start, as a failed build does today. The add-on is no longer wanted and keeps its error, so "Try again" starts the machine without it.
- **Starting from a snapshot:** the new nodes have its add-ons already. Each node waits for its add-ons' `ready` checks as well as the profile's.
- **Toggles while running** change the nodes, not the snapshot. The next start, a recreate included, builds the snapshot of what is on then.
- **The images the runner keeps:** for each profile, its base and the levels of the add-ons that are on now, and the running sandbox's image. Every other image labelled `dev.switchyard=image` goes:
  - after any build;
  - when the runner starts, which also removes the images of profiles the repo no longer has, such as the Debian Rust image.
  - An image a container uses, or one another image is built on, is refused by the engine. The runner tries again once the image above it is gone.

## 5. What the learner has on

- The runner keeps the wanted add-ons per profile in `~/.config/switchyard/settings.json`, beside `runner.json`:
  ```json
  { "addons": { "linux": ["docker", "rust"] } }
  ```
- It reads the file when it starts, and drops names the profiles no longer have. It writes the file through a temporary file and a rename, and keeps the other keys in it.
- A page asks for the add-ons a profile should have with `{ t: "addons", profile, addons }`.
  - The runner saves the set, tells every page (`{ t: "wanted" }`), and brings the running nodes to it.
  - The request answers once the nodes have it, or with `addon-failed`.
  - A set asked for while an install runs takes effect as soon as that install ends. An add-on turned off mid-install ends up removed.
- `welcome` carries the wanted sets, so every page shows the same switches.
- `sandbox.ensure` with `req.addons` adds those to the wanted set. It never takes one away.

## 6. Courses and lessons

- `sandbox:` in a course, module or lesson gains `addons`, a list of add-on names:
  ```yaml
  sandbox: { profile: linux, addons: [rust], nodes: 1 }
  ```
- Add-ons add up down the levels: a lesson's are its module's and its course's, plus its own, while the profile stays the same. A level that names another profile starts again from that profile's.
- The compiler refuses a name the profile has no add-on for, and keeps the list sorted with no repeats.
- `SandboxReq.addons` carries the list to the site. It is absent when empty, so a requirement without add-ons is the same as before.
- **The Rust course:** `sandbox: { profile: linux, addons: [rust], nodes: 1 }`.

## 7. The site

- **The sandbox page:**
  - The "Profiles" section and its cards go.
  - The add-ons panel lists Linux's add-ons. Each row has a switch, its title and description, and a status line: "Installs when the sandbox starts", "Installing on node 1…", "On · 29.8.1", "Removing…", or the error.
  - While an add-on installs or comes off, the runner's log streams under the list, as it does for a start.
  - A switch under the list, "Turn on what a course needs without asking", is the learner's choice. It is kept in this browser.
  - The steps' last step, with no sandbox running, has a "Start" button for the Linux machine.
  - The machine card shows the machine's description and the add-ons that are on.
- **The gate in front of a lesson**, after it checks the profile, compares the lesson's add-ons with the wanted set:
  - With some missing, it asks "Turn on Rust?", with the same checkbox as the panel's switch.
    - With the switch on, it turns them on without asking, once per requirement.
    - The question comes before a start, so a stopped sandbox starts with the add-on in its snapshot.
  - While one installs, a banner says so, with no button.
  - An add-on that failed shows its error and "Try again".
  - Declining leaves the banner that says what the lesson cannot check yet.
- **The catalog** names a course's sandbox with its add-ons: "Linux with Rust".
- **A lesson's link to the sandbox page** carries its add-ons: `#/sandbox?profile=linux&nodes=1&addons=rust`.

## 8. The base without Docker

- **`prepare`:**
  - Docker's repository, packages, holds and VS Code extension go.
  - `zstd` joins the everyday tools, for the stash.
  - The Debian Rust image's leftovers in the build cache go, which nothing else uses: its `apt` folder, and its downloads in `files` by name, since the Docker course's downloads share that folder.
- **Kept, because add-ons need them at the node's start and cannot add them live:**
  - `privileged: true`;
  - `volumes: [/var/lib/docker]`;
  - `mirror: true`;
  - the nesting `sandbox-dockerd` does at the start (cgroups, `securityfs`, shared mounts);
  - `/home` on a tmpfs.
- **`sandbox-dockerd`:**
  - It stays the entrypoint, and keeps its name and subcommands for the Docker lessons.
  - `supervise` runs the editor and waits until `dockerd` exists before starting it. It picks legacy iptables and copies `daemon.json` before each start, since both come with the add-on.
  - Its other subcommands say "Docker is not installed. Turn on the Docker add-on on the sandbox page." while there is no `dockerd`.
  - sshd and the GitHub API stand-in go: the Docker course's own machine has them, and the second plan decides where they go next.
- **`sandbox-ready`** waits for the editor only. **`sandbox-reset`** loses its Docker steps, which become the Docker add-on's reset.
- **The editor's settings:**
  - Before VS Code starts, `sandbox-editor` merges every file in `/usr/local/share/sandbox/vscode/`, in name order, into the machine's settings.
  - The base's settings move to `linux.json` there, without Docker's.
  - An add-on adds its own file.
- **Helpers for add-on scripts,** in `/usr/local/lib/sandbox`:
  - `packages install PACKAGE...`: apt, with its downloads in `$SANDBOX_CACHE/apt`. It fetches the package lists first and drops them after, unless they were there already.
  - `packages remove PACKAGE...`: purge, held packages included, then `autoremove --purge`.
  - `stash save PATH...` and `stash restore PATH...`:
    - `save` writes the paths to `$SANDBOX_CACHE/stash-$SANDBOX_ADDON_HASH.tar.zst` and deletes older stashes.
    - `restore` checks the stash and unpacks it, or fails when there is none. An install restores in seconds what it built once, for each node and each snapshot after the first.
  - `vsix remove ID` removes an extension `vsix` installed.
- **The motd** stops naming Docker.

## 9. The Docker add-on

- **Files:**
  - `etc/docker/daemon.default.json`, from the base;
  - `usr/local/share/sandbox/vscode/docker.json`, `{ "docker.lsp.telemetry": "off" }`.
- **`install`:**
  - Docker's apt repository, with its key checked against the pinned SHA-256;
  - the pinned packages, held as now: Engine 29.8.1, containerd.io 2.3.5, buildx 0.37.1, Compose 5.5.1;
  - Docker's VS Code extension 0.18.0, for the node's architecture;
  - then the editor restarts.
- **`remove`:**
  1. stop dockerd, then purge the packages;
  2. remove the repository, its key, `/etc/docker`, containerd's and Docker's state, sockets and log, and `/root/.docker`;
  3. empty `/var/lib/docker`, unmounting what dockerd mounted there;
  4. remove the `docker` group;
  5. remove the extension, and restart the editor.
- **`reset`:** the base's old Docker steps: default `daemon.json`, then remove containers, volumes, networks, build cache and images no tag names.
- **`ready`:** `docker version --format '{{.Server.Version}}'`, with 90 seconds.

## 10. The Rust add-on

- **`install`:** Plan 1's Rust layer for Ubuntu (its Task 9), as an add-on:
  - the compilers, debuggers and libraries from Ubuntu, through `packages install`, with libclang from the LLVM release Ubuntu's lldb comes from;
  - rustup 1.29.1 and Rust 1.99.0 with its components and targets;
  - the pinned nightly with Miri;
  - wasmtime, cargo-semver-checks, cargo-expand, cbindgen and mini-redis;
  - the proxies on the PATH, and the bash completions;
  - the course's crates;
  - the rust-analyzer, CodeLLDB and Even Better TOML extensions.
- **The stash:** `/root/.rustup`, `/root/.cargo`, `/root/.cache/miri` and the two downloaded binaries go in the stash after the first full install, and later installs restore them.
- **Files,** moved from `sandboxes/rust`:
  - `opt/sy-crates`, the `sy-*` graders, `.gdbinit` and `.lldbinit`, unchanged;
  - `etc/profile.d/rust.sh`, which puts `~/.cargo/bin` on the PATH;
  - `usr/local/share/sandbox/vscode/rust.json`, the rust-analyzer settings.
  - Neovim's `init.lua` goes.
- **`remove`:** the packages, the toolchains, `~/.cargo`, the links and completions it made, and the extensions.
- **`reset`:** the graders' build folders, rustup's overrides for folders the reset empties, and programs the learner installed with `cargo install`.
- **`memory`:** 2560 until spike L4 measures a node with VS Code, rust-analyzer and a build (Plan 1 §7).
- **`ready`:** `rustc --version | cut -d' ' -f2`, with 120 seconds.
- **The Rust course** moves to it.
  - `the-editor` is rewritten for VS Code, as Plan 1's Task 10 has it.
  - Every written lesson is verified again on the new machine.

## 11. Cleanup

- **Code that goes:**
  - `extends`: in the kit's parser, `profileExtends`, the chain in `readProfiles`, and `parent` in the runner;
  - the layer image plan and its tests;
  - `ProfileCard` and the Profiles section;
  - `sandboxes/rust`, and the Debian and Neovim leftovers in content and tests;
  - Docker in the base, and the base's Docker settings.
  - A search for each removed name finds nothing but history.
- **Images:**
  - The sweep (§4) removes the Debian Rust image and every replaced linux image and snapshot.
  - `debian:trixie-slim` is removed once no container uses it, since no profile pulls it any more.
- **Volumes:**
  - Nodes and build containers are removed with their anonymous volumes.
  - The named volumes are `switchyard-build-cache`, `switchyard-mirror` and `switchyard-addons`, and nothing else is ours.
  - Dangling volumes that are not ours are listed for the owner and not touched.
- **Caches:**
  - The runner deletes the folder of an add-on the repo no longer has, in node 1 after a start.
  - The base's build deletes the Debian Rust image's apt folder and downloads from the build cache (§8).
  - The Docker course's folders in the build cache stay until the second plan moves that course.

## 12. Protocol and platform changes

- **Protocol 4:**
  - `SandboxReq.addons?: string[]`;
  - `ProfileInfo.addons: { name, title, description }[]`;
  - `SandboxInfo.addons?: AddonStatus[]`, with `AddonStatus { name, state, node?, version?, error? }`;
  - the error codes `unknown-addon` and `addon-failed`;
  - the client message `addons`, the server message `wanted`, and `wanted` in `welcome`.
  - A runner and a site on different protocols say which one to update, as today.
- **Kit:**
  - `parseAddon`;
  - `readProfiles` reads each profile's add-ons and checks their names;
  - `parseProfile` needs `base` and has no `extends`;
  - the compiler's `addons`.
- **Runner:**
  - the add-on loader, with its hashes and the overlap check;
  - `settings.ts`;
  - live install, removal and status;
  - snapshots, and the image sweep;
  - the cache volume in nodes and level builds;
  - the add-ons' resets, and live memory.
- **Verify** sets the add-ons each lesson asks for, exactly, before it starts the lesson's sandbox. It puts the learner's set back at the end.
- **Web:**
  - the client's `wanted` and `setAddons`;
  - `needFor`'s `addons` and `installing`;
  - the gate's question and the auto switch;
  - the add-ons panel, with a Switch from duck-ui;
  - the catalog's name, and the links.

## 13. Testing

- **Kit:**
  - `addon.yaml` parsing: each key, a missing script, an unknown key, a name that does not match its folder, a name two profiles share;
  - `addons` in content: validation, the union down the levels, a reset on a profile switch, an unknown name;
  - a profile with `extends` is refused.
- **Runner, on the fake engine:**
  - settings: load, save, unknown names dropped, other keys kept;
  - messages: the `addons` message;
  - install in node order, with the files first and the output in the log;
  - remove: files first, then `remove`;
  - memory raised before an install that needs it;
  - a failure on node 2 rolls back node 1, fails with `addon-failed`, and leaves the sandbox ready;
  - turning an add-on off mid-install ends with it removed;
  - growing after toggles gives the new nodes exactly the wanted set;
  - soft reset runs add-on resets before the profile's;
  - a snapshot's tags change with the base and with each add-on's hash;
  - a first start's stages, and a level's failure;
  - recreate after toggles builds the current set's snapshot;
  - the sweep keeps every profile's current chain and removes the rest, an older profile's image included;
  - the cache sweep keeps defined add-ons only;
  - verify sets the exact set and restores it.
- **Shipped files:** the base has no Docker in `prepare`; scripts are plain sh; settings files are JSON; add-ons' files do not overlap.
- **Web:**
  - `needFor` with add-ons;
  - the gate asks, auto-enables once, shows installing and a failure;
  - the preference survives a reload and storage that throws;
  - the panel's switches send the right sets;
  - the catalog's name, and the links' `addons`.
- **End to end, on the runner:**
  - the base builds without Docker, starts, and VS Code loads with the workspace;
  - turning Docker on in a running sandbox installs it, and `docker run` of an image built `FROM scratch` works;
  - turning Docker off leaves the manifest as it was;
  - starting again with Docker on uses its snapshot and starts in seconds;
  - the sandbox page's switches, log and auto switch, and a lesson's question, checked on Playwright screenshots in both themes;
  - no orphan image, container or volume afterwards.
- **Courses:** the runner's verify over the Rust course on Linux with Rust, positive and negative; every lesson passes.

## 14. Out of scope

- Moving the Docker course onto Linux with the Docker add-on. The second plan does that, with the Docker course's own tools as an add-on or several.
- Prebuilt snapshots on a registry.
- Add-ons for other profiles, add-ons that need other add-ons, and versions of an add-on to choose from.
- Lowering a running node's memory when an add-on goes.

## 15. Risks

- **A remove that misses something:** the manifest test (§3) catches it for Docker and Rust. A new add-on gets the same test before it ships.
- **Disk:** a stash is one more compressed copy of the add-on. Rust's is the largest, around 1 GB uncompressed before compression. Spike L5 measures the base, each snapshot level and each stash, and the add-ons' descriptions state their size.
- **Long live installs:** Rust's first install takes as long as its build did. The panel and the lesson's banner say it is installing, and the stash makes every later one quick.
- **Privileged nodes without Docker:** the base stays privileged for an add-on that may never be turned on, as the Linux spec already accepted.
- **Two places a set can change:** the panel and a course's question. Both go through the runner, which keeps one set per profile and tells every page.
