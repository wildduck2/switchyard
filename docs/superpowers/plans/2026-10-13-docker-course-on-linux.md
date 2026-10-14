# The Docker course on Linux Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Docker course runs on the Linux sandbox, with the Docker add-on and a new `docker-tools` add-on, as the learner. Then `sandboxes/docker` is deleted, so Linux is the only sandbox and every terminal logs in as `learner`.

**Architecture:**
- The Docker profile's extras become the `docker-tools` add-on on the Linux profile, pinned to the versions the lessons were captured with:
  - the course tools;
  - ssh between nodes;
  - the GitHub API stand-in, `sandbox-lan` and the `ctr` wrapper;
  - its reset.
- Start hooks let an add-on run services, such as sshd, on every node start.
- The modules move one at a time:
  - each sets its own `sandbox:` to Linux;
  - its lessons are rewritten for the learner (`~/lab`, `sudo` for root-only steps), with outputs captured again where they change;
  - the module passes the runner's verify.
- The last tasks:
  - switch the course itself;
  - delete the Docker profile and everything that knew it;
  - clean what it left in Docker.

**Tech Stack:** Ubuntu 26.04 nodes (linux profile), sh add-on scripts, Bun + TypeScript runner and kit, bun test, the runner's verify.

**Spec:**
- [The sandbox machine](../specs/2026-10-11-linux-sandbox-design.md): "Two plans", the second moving the Docker course.
- [Sandbox add-ons](../specs/2026-10-12-sandbox-addons-design.md): the Docker course "until the second plan moves it onto Linux with the Docker add-on and its course tools", and §14.
- [The learner and sudo](../specs/2026-10-12-learner-and-sudo-design.md): "That course moves to the learner when it comes onto the Linux base, with its own plan".
- The owner's request of 2026-10-13: "disable docker sandboxes remove them i only need one with linux", and "why you're still logging me as root i asked to be logged as a user".

## Global Constraints

- One sandbox, `linux`. Every terminal and every check runs as `learner` (uid 1000, groups `sudo` and `docker`, passwordless sudo). Root is reached only with `sudo` or the Admin switch.
- The lab is `~/lab`, which is `/home/learner/lab`, owned by the learner. Commands, checks, setup and files use `/home/learner/lab`. Prose uses `~/lab`, as the Rust course does.
- Every download is pinned: an apt package version held, or a release URL checked against a SHA-256 in the script. The versions are the ones the lessons were captured with:

  | tool | version |
  |---|---|
  | cosign | 3.0.6 |
  | yq | 4.53.3 |
  | kubectl | 1.36.1 |
  | crane | 0.21.6 |
  | oras | 1.3.0 |
  | skopeo | 1.20.1 |
  | actionlint | 1.7.12 |
  | trivy | 0.74.0 |
  | notation | 1.3.2 |
  | act | 0.2.89 |
  | kind | 0.33.0 |
  | rootless extras | 29.8.1 |
  | docker-bench-security | commit 154869da |
  | testcontainers | 4.15.0 |
  | dev container CLI | 0.89.0 |
  | Model Runner plugin | 1.2.6 |
  | MCP gateway | 0.44.1 |
  | Docker Agent | 1.145.0 |
  | kit-tck | 3.0.0-m.6 |
  | Docker's actions | the five tags and commits in today's `sandboxes/docker/profile.yaml` |

  Where Ubuntu's package has another version, the release is used instead.
- An add-on needs no other add-on to install (sandbox add-ons spec §14). `docker-tools` installs and removes cleanly with Docker off.
- Turning an add-on off leaves the machine as it was before it was on: the manifest test, as for the Docker add-on. Nothing is left over: no orphan image, container, volume, cache folder or dead code.
- Lessons stay fully detailed, with real output. A line of `…` is deliberate trimming and stays.
- Checks assert invariants, never sizes or counts that vary. Checks wait for readiness and never sleep a fixed time.
- Content never names the owner's username, home path or other projects. Fake credentials are only `LABKEYID…`, `labtoken`, `labpass` and `labpass2`. No scanner-valid token shapes.
- No lesson or demo of gaining root through the docker group. Existing text that states the risk stays as it is.
- Tests live in `__tests__/` beside the code. The gate is `zsh $S/gate.sh <log>`, and it must exit 0 before each commit. One commit or more per task, written with `-F` from a message file.
- The runner on :4839 is the owner's own `bun run dev`. A change to a profile or add-on needs them to restart it, so the plan asks once after Task 5 and once after Task 38. Nothing kills it.

## Review Focus

1. **A node started from a snapshot with `docker-tools` on:** sshd and the GitHub API stand-in run, with no install in that node, and `ssh node2 docker info` works from node1 as the learner. It works the same after a live install into three running nodes. (Tasks 2, 3)
2. **A reset:** it kills a rootless dockerd a lesson started as the learner, and every process of users the lesson added. It never kills the learner's terminal shell or VS Code. (Task 4)
3. **A check or setup line that needs root but lacks `sudo`:** it fails with "Permission denied". The module's verify catches every one. `sudo` never asks for a password, so no check waits out its timeout. (Lesson move procedure, step 3)
4. **`docker-tools` turned off:** the node's manifest matches the one before it was on, and the shared ssh key stays only in the add-on cache. (Task 1)
5. **A terminal opened before `docker-tools` was installed:** `trivy`, `kind` and the rest are on its `PATH`, through `/usr/local/bin`. `ssh node2` works in it without a new login. (Tasks 1, 3)

---

## Decisions this plan makes

The specs left these to this plan.

- **Course tools as one add-on, `docker-tools`** ("Docker course tools"). Folding them into `docker` would make Rust learners who turn Docker on download about 600 MB they never use. The course asks for `addons: [docker, docker-tools]`.
- **ssh between nodes** lives in `docker-tools`, as the learner, with one key per sandbox cache:
  - The add-on cache volume (`switchyard-addons`, mounted at `/var/cache/switchyard` in every node) holds one user key and one host key. The first node to install makes them, under a `mkdir` lock.
  - Every node then has the same keys, whether it was installed live or started from a snapshot.
  - The private key never leaves the Docker volume, and it opens nothing but the sandbox's own nodes. That is the same reach as the key the Docker image carried.
- **Start hooks:** `sandbox-dockerd supervise` runs every executable in `/usr/local/lib/sandbox/start.d/` once at node start, in the background. An add-on installs its hook there, and its `install` runs the hook itself for nodes already running.
- **The reset** is split between the two add-ons:
  - The Docker add-on's reset gains the two Docker-generic steps that must come before its `docker rm`: the authorization plugin and the NFS containers.
  - `docker-tools` takes the rest of the Docker profile's reset, rewritten for the learner. It kills by user ID: every uid except 0 and 1000, plus the learner's own rootless daemons, by executable.
- **Port 9090** joins the Linux profile's ports, for the three lessons that use it.
- **Root's name in the prompt:** the theme's `%(!.learner.%n)` goes, and the prompt shows the real user. Root shows as root.
- **Modules move one at a time.** Each moved module's `sandbox:` names Linux until Task 37 moves the course itself, so every module stays verifiable throughout.

## Files

- Create:
  - `sandboxes/linux/addons/docker-tools/addon.yaml`
  - `sandboxes/linux/addons/docker-tools/files/…`:
    - `usr/local/bin/github-api`, `usr/local/bin/sandbox-lan`, `usr/local/sbin/ctr`
    - `usr/local/lib/sandbox/start.d/docker-tools`
    - `etc/ssh/sshd_config.d/switchyard.conf`
    - `home/learner/.actrc`
  - `apps/runner/src/__tests__/docker-tools.test.ts`
- Modify:
  - `sandboxes/linux/files/usr/local/bin/sandbox-dockerd` (start hooks)
  - `sandboxes/linux/addons/docker/addon.yaml` (reset)
  - `sandboxes/linux/profile.yaml` (ports)
  - both theme files (Task 5; the Docker profile's goes with it in Task 38)
  - `courses/docker/course.yaml`
  - `courses/docker/modules/**/*.md`
  - `docs/sandboxes.md`
  - runner, kit and web tests and code that name the `docker` profile (Task 38)
- Delete: `sandboxes/docker/` (Task 38).

---

### Task 1: The `docker-tools` add-on: its tools

**Files:** Create `sandboxes/linux/addons/docker-tools/addon.yaml` and its `files/` (ctr, sandbox-lan, github-api, .actrc). Test: `apps/runner/src/__tests__/docker-tools.test.ts`.

**Interfaces:**
- Produces: the add-on `docker-tools`, which the runner lists. With it on, these are on the `PATH`:
  - trivy, cosign, notation, crane, oras, skopeo, yq, act, actionlint, kind, kubectl, devcontainer, kit-tck, htpasswd, tcpdump, nft, conntrack, slirp4netns;
  - rootlesskit and `dockerd-rootless.sh`;
  - `python3 -c 'import docker, paramiko, testcontainers, pytest'`;
  - the docker-model, docker-mcp and docker-agent CLI plugins in `/usr/local/libexec/docker/cli-plugins`;
  - `/opt/actions/<five actions>` and `/opt/docker-bench-security`.

- [ ] **Step 1: Write the failing test** (`docker-tools.test.ts`):

```ts
import { expect, it } from "bun:test"

import { findRoot } from "@switchyard/kit/fs"

import { loadProfiles } from "../profiles"

const linux = () => {
  const lp = loadProfiles(findRoot(import.meta.dir)).get("linux")
  if (!lp) throw new Error("the linux profile is missing")
  return lp
}
const tools = () => {
  const a = linux().addons.find((x) => x.addon.name === "docker-tools")
  if (!a) throw new Error("the docker-tools add-on is missing")
  return a
}

it("offers the Docker course's tools as an add-on of the Linux machine", () => {
  const a = tools().addon
  expect(a.title).toBe("Docker course tools")
  expect(a.ready.run).toBe("trivy --version")
})

it("installs each tool at the version the lessons were captured with, every download checked", () => {
  const s = tools().addon.install
  for (const pin of [
    "trivy/releases/download/v0.74.0/", "notation/releases/download/v1.3.2/", "cosign/releases/download/v3.0.6/",
    "yq/releases/download/v4.53.3/", "dl.k8s.io/release/v1.36.1/", "go-containerregistry/releases/download/v0.21.6/",
    "oras/releases/download/v1.3.0/", "actionlint/releases/download/v1.7.12/", "act/releases/download/v0.2.89/",
    "kind/releases/download/v0.33.0/", "docker-rootless-extras-29.8.1.tgz", "docker-bench-security/archive/154869da6418089decf7e1ab0cfca0e1cdfc5c49",
    "testcontainers-4.15.0-py3-none-any.whl", "@devcontainers/cli/-/cli-0.89.0.tgz", "docker-model-plugin_1.2.6",
    "mcp-gateway/releases/download/v0.44.1/", "docker-agent/releases/download/v1.145.0/", "sandbox-kit-spec/releases/download/v3.0.0-m.6/",
  ])
    expect(`${pin} ${s.includes(pin)}`).toBe(`${pin} true`)
  // every download goes through get, which checks a SHA-256, or through a checksums file
  expect(s).not.toMatch(/curl [^|\n]*https:/)
  // and skopeo comes from Ubuntu at the version the lessons show
  expect(s).toContain("skopeo=1.20.1")
})

it("puts back everything it installed when it is turned off", () => {
  const r = tools().addon.remove
  for (const p of ["/usr/local/bin/trivy", "/usr/local/bin/kind", "/opt/actions", "/opt/docker-bench-security", "/usr/local/libexec/docker/cli-plugins/docker-model", "/usr/local/lib/devcontainers-cli"])
    expect(`${p} ${r.includes(p)}`).toBe(`${p} true`)
  expect(r).toContain("packages remove")
})
```

- [ ] **Step 2: Run it.**
  - Run: `bun test apps/runner/src/__tests__/docker-tools.test.ts`
  - Expected: FAIL, "the docker-tools add-on is missing".

- [ ] **Step 3: Pin the SHA-256s.**
  - In a scratch script, write each release's checksum for arm64 and x86_64 from its published checksums file. That covers trivy, notation, cosign, crane, oras, actionlint, act, kind (`.sha256sum`), kubectl (`.sha256`) and yq (`checksums`, the SHA-256 column).
  - Rootless extras 29.8.1 and the docker-bench tarball publish no checksums: download each into a new scratch directory and run `shasum -a 256`.
  - The testcontainers, Model Runner, MCP gateway, Docker Agent, kit-tck and dev container CLI values are the ones in today's `sandboxes/docker/profile.yaml`.

- [ ] **Step 4: Write `addon.yaml`.**
  - Its structure:
    - `name: docker-tools`
    - `title: Docker course tools`
    - a description that lists the tools and the measured size;
    - `files: files/`
    - `ready: { run: "trivy --version", timeout: 60 }`
    - `memory: 3072`, since the kind and Model Runner lessons needed more than 2 GiB in the Docker profile.
  - `install` uses the base's `get` (URL, SHA, name) and `packages`.
  - Ubuntu packages:

    ```sh
    packages install openssh-server openssh-client nftables tcpdump conntrack attr apache2-utils uidmap \
      slirp4netns skopeo=1.20.1* python3-docker python3-paramiko python3-pytest python3-dotenv python3-wrapt \
      python3-typing-extensions python3-pip nodejs
    ```

    If `apt-cache policy skopeo` shows no 1.20.1 in 26.04, take skopeo's static release instead. Record it as a Ruling.
  - Then the releases, by the same patterns as the Docker profile's `prepare`, lines 20–109. Each `fetch` + `sha256sum -c` becomes `get URL SHA`; `apk add` becomes `packages install`; `/usr/share/bash-completion/completions` stays.
  - Write `case $(uname -m) in aarch64) a=arm64 u=arm64 t=ARM64 ;; x86_64) a=amd64 u=x86_64 t=64bit ;; *) echo "No pinned downloads for $(uname -m)" >&2; exit 1 ;; esac` once, with each artifact's two SHAs beside it.
  - The Model Runner plugin keeps the Docker profile's Python reader for the `.deb`, since `ar` is not in the base.
  - `pip install --no-deps --no-index --break-system-packages "$tc"` for testcontainers.
  - The five actions are cloned at their commits into `$SANDBOX_CACHE/actions/<commit>` and copied to `/opt/actions/<name>`, as the profile's `action()` does.
- [ ] **Step 5: Write `remove`.**
  - It deletes every path `install` made: the binaries in `/usr/local/bin`, `/usr/local/libexec/docker/cli-plugins/docker-{model,mcp,agent}`, `/opt/actions`, `/opt/docker-bench-security`, `/usr/local/lib/devcontainers-cli` and the bash completions it wrote.
  - It runs `pip uninstall -y --break-system-packages testcontainers` and `packages remove` with the same package list.
- [ ] **Step 6: Files.**
  - `usr/local/sbin/ctr`: the Docker profile's wrapper, ending in `exec /usr/bin/ctr "$@"`, since containerd.io puts ctr in `/usr/bin` on Ubuntu.
  - `usr/local/bin/sandbox-lan`: copied unchanged.
  - `usr/local/bin/github-api`: copied, with its comment saying `~/.actrc`.
  - `home/learner/.actrc`: copied from `root/.actrc`.
- [ ] **Step 7: Run the test.**
  - Run: `bun test apps/runner/src/__tests__/docker-tools.test.ts apps/runner/src/__tests__/addons.test.ts`
  - Expected: PASS.
- [ ] **Step 8: Gate and commit:** `sandboxes: the Docker course's tools as the add-on docker-tools, on the Linux machine, at the versions its lessons show`.

### Task 2: Start hooks, sshd and the GitHub API stand-in

**Files:**
- Modify `sandboxes/linux/files/usr/local/bin/sandbox-dockerd`.
- Create `sandboxes/linux/addons/docker-tools/files/usr/local/lib/sandbox/start.d/docker-tools` and `…/etc/ssh/sshd_config.d/switchyard.conf`.
- Test: `apps/runner/src/__tests__/docker-tools.test.ts`.

**Interfaces:**
- Produces: `/usr/local/lib/sandbox/start.d/*` run once at node start, as root, in name order, each in the background with its output in `/var/log/sandbox-start.log`.
- The hook `docker-tools` starts sshd if none runs and `github-api` if 127.0.0.1:8099 does not answer. It is idempotent.

- [ ] **Step 1: Failing tests.**
  - Run the base's `sandbox-dockerd` under `sh` with `PATH` stubs: a stub `dockerd` that exits, and `HOLD` set so the loop parks. Assert that a `start.d` script writing to a temp file ran once.
  - Run the `docker-tools` hook with stub `sshd` and `github-api` on `PATH`, twice. Assert that each was started once: the second run sees the pid file and the answering port, faked by a stub `curl` that exits 0.
- [ ] **Step 2: Run them.** They fail: no `start.d` handling.
- [ ] **Step 3: Implement.**
  - In `supervise`, after `nest`:

    ```sh
    # add-ons' services, such as sshd, start with every node, including one started from a
    # snapshot where nothing was installed
    for f in /usr/local/lib/sandbox/start.d/*; do
      [ -x "$f" ] && "$f" >>/var/log/sandbox-start.log 2>&1 </dev/null &
    done
    ```

  - The hook:

    ```sh
    #!/bin/sh
    # docker-tools: sshd for the other nodes, and the GitHub API stand-in that act's workflows ask
    [ -f /run/sshd.pid ] && kill -0 "$(cat /run/sshd.pid)" 2>/dev/null || { mkdir -p /run/sshd && /usr/sbin/sshd -E /var/log/sshd.log; }
    curl -sf -o /dev/null -m 2 127.0.0.1:8099/repos/lab/app || setsid github-api >>/var/log/github-api.log 2>&1 </dev/null &
    ```

  - `sshd_config.d/switchyard.conf`: `PermitRootLogin no`, `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `AllowUsers learner`.
  - `install` ends with `/usr/local/lib/sandbox/start.d/docker-tools`.
  - `remove` begins by killing sshd and github-api by executable (the `/proc/*/exe` loop, as the reset does) and deleting the hook.
- [ ] **Step 4: Tests pass**, with `profiles.test.ts` and `learner.test.ts`.
- [ ] **Step 5: Gate and commit:** `sandboxes: add-ons start services with every node, from start.d; docker-tools runs sshd and the GitHub API stand-in`.

### Task 3: ssh between nodes, as the learner

**Files:** Modify `addon.yaml` (install and remove). Test: `docker-tools.test.ts`.

**Interfaces:** Produces `ssh node2 <command>` and `docker -H ssh://node2`, as the learner, from any node, with no prompt.

- [ ] **Step 1: Failing test.**
  - Run the key block of `install` under `sh`, twice concurrently, with `SANDBOX_CACHE` set to a temp directory and a stub `ssh-keygen` that writes its `-f` file.
  - Assert that one key pair exists, both runs copied the same one, and the lock directory is gone.
- [ ] **Step 2: Run it.** It fails.
- [ ] **Step 3: Implement**, in `install` before the hook:

  ```sh
  # one key pair and one host key for every node of every sandbox: the first install makes them in
  # the add-on cache, which every node mounts, so nodes installed live and nodes started from a
  # snapshot trust each other alike
  k=$SANDBOX_CACHE/ssh
  if mkdir "$k.lock" 2>/dev/null; then
    [ -f "$k/id_ed25519" ] || { mkdir -p "$k" && ssh-keygen -q -t ed25519 -N '' -C switchyard-sandbox -f "$k/id_ed25519" &&
      ssh-keygen -q -t ed25519 -N '' -f "$k/ssh_host_ed25519_key"; }
    rmdir "$k.lock"
  else
    i=0; while [ ! -f "$k/ssh_host_ed25519_key.pub" ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
  fi
  install -m 600 "$k/ssh_host_ed25519_key" /etc/ssh/ssh_host_ed25519_key
  install -m 644 "$k/ssh_host_ed25519_key.pub" /etc/ssh/ssh_host_ed25519_key.pub
  install -d -m 700 -o learner -g learner /home/learner/.ssh
  install -m 600 -o learner -g learner "$k/id_ed25519" /home/learner/.ssh/id_ed25519
  install -m 644 -o learner -g learner "$k/id_ed25519.pub" /home/learner/.ssh/id_ed25519.pub
  install -m 600 -o learner -g learner "$k/id_ed25519.pub" /home/learner/.ssh/authorized_keys
  echo "node* $(cut -d' ' -f1,2 "$k/ssh_host_ed25519_key.pub")" | install -m 644 -o learner -g learner /dev/stdin /home/learner/.ssh/known_hosts
  ```

  - `remove`: `rm -rf /home/learner/.ssh /etc/ssh/ssh_host_ed25519_key*`. The cache's `ssh/` stays: it is the cache's, as downloads are.
  - In `apps/runner/src/addons.ts`, `cacheSweep` keeps `ssh/` beside `files/`. Add a test for that in `addons.test.ts` first, and watch it fail.
- [ ] **Step 4: Tests pass.**
- [ ] **Step 5: Gate and commit:** `sandboxes: the learner reaches the other nodes over ssh, with one key in the add-on cache that every node shares`.

### Task 4: The Docker course's reset on Linux

**Files:** Modify `sandboxes/linux/addons/docker/addon.yaml` (`reset`) and `docker-tools/addon.yaml` (`reset`). Test: `docker-tools.test.ts`.

**Interfaces:** Consumes the soft reset's order: add-ons in the course's order, then `sandbox-reset`. Confirm the order in `apps/runner/src/sandbox.ts` before writing, and record a Ruling if it differs.

- [ ] **Step 1: Failing tests.**
  - The Docker add-on's reset runs the authorization-plugin line and the NFS-containers loop (Docker profile lines 147–155) before its `docker ps -aq | xargs -r docker rm -f`. Assert their order.
  - `docker-tools`' reset contains each of the Docker profile's later steps, rewritten. Assert these:
    - `"/home/learner/.docker"`, `"/home/learner/.kube"`, `"/home/learner/.cache/act"`;
    - `awk -F: '$3 >= 1001 {print $1}'`, which kills processes by user;
    - no `pgrep -v -u 0`;
    - `"^/(home/learner/lab|mnt)(/|$)|^/home/(?!learner)"`, done with awk logic and not a regex lookahead, since awk has none: match `^/home/` and skip `/home/learner/`.
  - A process test: run the kill block under `sh` with a fake `/proc` built in a temp directory. It holds pid entries owned by uids 0, 1000 and 1001, with a 1000 entry whose `exe` is `rootlesskit`. Assert that only the 1001 and rootlesskit pids are killed, with a stub `kill` that logs.
- [ ] **Step 2: Run them.** They fail.
- [ ] **Step 3: Implement.**
  - Move lines 147–155 to the head of the Docker add-on's reset.
  - In `docker-tools`' reset, take lines 160–306 and change them:
    - `/root/lab` → `/home/learner/lab`.
    - `/root/.docker`, `.kube`, `.cache/act`, `.cache/actcache`, `.cache/docker-compose`, `.cagent`, `.config/cagent`, `.config/notation` and `.config/containers` → the learner's, and the root ones too, since `sudo` lessons may make them.
    - The `homes` and `passwd` restore keeps the files `install` copied to `/usr/local/share/sandbox/docker-tools/`.
    - Kill by user: every pid whose uid is not 0 or 1000. Learner pids whose `exe` is rootlesskit, `dockerd`, `containerd`, `slirp4netns` or `rootlesskit-docker-proxy` under the learner's `~/bin` or `/usr/local/bin`, when their parent is not the entrypoint's dockerd.
    - `sandbox-dockerd github-api` → `/usr/local/lib/sandbox/start.d/docker-tools`.
    - The python stand-in loop's guard path is built as `d=/home/learner/l; d="${d}ab"`.
  - Delete the lines the Docker add-on's reset already covers: `docker ps -aq` rm, network prune, volume rm, builder prune, history rm and image prune.
- [ ] **Step 4: Tests pass.**
- [ ] **Step 5: Gate and commit:** `sandboxes: the Docker course's reset, as the docker and docker-tools add-ons' resets, for the learner`.

### Task 5: The Linux profile: port 9090, and the prompt names the real user

**Files:**
- Modify `sandboxes/linux/profile.yaml` and `sandboxes/linux/files/home/learner/.oh-my-zsh/custom/themes/switchyard.zsh-theme`.
- Tests: `profiles.test.ts`, `zsh.test.ts`.

- [ ] **Step 1: Failing tests.**
  - `profiles.test.ts`: the linux profile's ports are `[8080-8089, 9090]`.
  - `zsh.test.ts`: the linux theme contains `%n@%m` and not `learner.%n`.
- [ ] **Step 2: Run them.** They fail.
- [ ] **Step 3:** Set `ports: [8080-8089, 9090]`, and make the theme's user part `%n@%m`. Its comment loses "Root … shows as learner". `docs/sandboxes.md` says the learner's prompt is `➜ learner@node1:~/lab$`.
- [ ] **Step 4: Tests pass.**
- [ ] **Step 5: Gate and commit:** `sandboxes: Linux publishes 9090 too, and the prompt shows who is logged in`.
- [ ] **Step 6: Ask the owner to restart their runner** (Ctrl-C, then `bun run dev`).
  - Then run `bun $S/sy.ts ensure linux 3 docker,docker-tools`. In node1, as the learner, check:
    - `ssh node2 docker info --format '{{.Name}}'` prints `node2`;
    - `trivy --version` and `kind version` print the pinned versions;
    - `curl -s 127.0.0.1:8099/repos/lab/app` answers.
  - Then `bun $S/sy.ts addons linux ''` and back on. Compare the manifest before and after, and run the same checks on the live install.

### The lesson move procedure

Tasks 6–36 follow these steps. Each task's row in the table below gives its module, its nodes, and the counts that size the work.

1. **The module's `sandbox:`** in `courses/docker/course.yaml` becomes `{ profile: linux, addons: [docker, docker-tools], nodes: <n> }`. The module's exam inherits it.
2. **Paths, mechanically,** with `$S/move-lesson.py <module>`, written in Task 6 and reused. It rewrites inside code (fences and the code fields of kit blocks: `run`, `setup`, `before`, `solution`, `starter`, `file`, `checks`) and outside it:
   - `/root/lab` → `/home/learner/lab` in code, `~/lab` in prose.
   - `/root/.docker`, `/root/.ssh`, `/root/.kube`, `/root/.cache`, `/root/.config`, `/root/.actrc` and `/root/.local` → `/home/learner/…` in code, `~/…` in prose.
   - The script prints every other `/root` it leaves, and each is decided by hand.
3. **Root-only steps, by hand,** lesson by lesson.
   - A command that runs on the node and needs root gets `sudo`. This applies in `$` lines, Run blocks, `setup`, `before`, `solution` and checks. Examples: `ip netns`, `nsenter`, `iptables`, `nft`, `sysctl -w`, `mount`, `runc`, `ctr`, `tcpdump`, reading `/var/lib/docker`, writing `/etc/docker`, and `sandbox-dockerd restart|stop|start|reload|config-reset`.
   - A command inside a container (`docker exec`, `docker run`) does not need it.
   - A redirect into a root-owned file becomes `| sudo tee`, and an edit becomes `sudo nano` or `sudo sh -c '…'`.
   - `apk add` on the node becomes `sudo apt-get install -y`. Inside an Alpine container it stays.
   - Prose that says "root" about the node's user is corrected. Prose about root inside containers stays.
4. **Outputs captured again**, wherever a command, a path, an owner or a tool changed, in a Linux node with the module's add-ons, as the learner. Write a capture script, `docker cp` it into node1, and run it from the file. Replace only the lines that differ. Keep `…` trims.
5. **Check:** `bun run check` passes, and `bun run verify docker/<module>` passes every item. A failure is diagnosed, never retried into a pass.
6. **Commit:** `courses/docker: <module> runs on Linux as the learner`.

| Task | Module | Nodes | Lessons | /root/lab | other /root | root-only cmds* | ssh node | sandbox-dockerd | /var/lib/docker |
|---|---|---|---|---|---|---|---|---|---|
| 6 | containers-from-zero | 1 | 7 | 59 | 7 | 17 | 0 | 0 | 9 |
| 7 | configuring-containers | 1 | 7 | 55 | 3 | 33 | 0 | 5 | 2 |
| 8 | images-and-registries | 1 | 6 | 118 | 8 | 9 | 0 | 0 | 8 |
| 9 | under-the-hood | 1 | 7 | 289 | 4 | 469 | 0 | 24 | 30 |
| 10 | writing-dockerfiles | 1 | 7 | 129 | 2 | 7 | 0 | 0 | 4 |
| 11 | buildkit-builds | 1 | 9 | 216 | 34 | 105 | 0 | 0 | 2 |
| 12 | multi-platform-and-cache | 1 | 8 | 87 | 17 | 17 | 0 | 12 | 1 |
| 13 | bake | 1 | 6 | 90 | 0 | 0 | 0 | 0 | 0 |
| 14 | storage | 1 | 9 | 186 | 39 | 330 | 0 | 16 | 159 |
| 15 | networking | 2 | 6 | 84 | 5 | 184 | 15 | 32 | 20 |
| 16 | advanced-networking | 2 | 7 | 54 | 141 | 906 | 182 | 77 | 3 |
| 17 | compose | 1 | 10 | 256 | 19 | 19 | 0 | 0 | 2 |
| 18 | compose-in-depth | 1 | 12 | 285 | 64 | 32 | 0 | 2 | 0 |
| 19 | debugging | 1 | 12 | 331 | 46 | 78 | 1 | 9 | 64 |
| 20 | engine-administration | 1 | 8 | 100 | 64 | 69 | 0 | 163 | 45 |
| 21 | contexts-api-and-plugins | 2 | 8 | 187 | 151 | 25 | 17 | 8 | 5 |
| 22 | security | 1 | 7 | 278 | 26 | 96 | 0 | 2 | 6 |
| 23 | engine-hardening | 1 | 7 | 69 | 10 | 98 | 6 | 39 | 70 |
| 24 | registries-and-distribution | 2 | 8 | 159 | 11 | 16 | 6 | 8 | 4 |
| 25 | supply-chain-security | 1 | 9 | 221 | 1 | 2 | 0 | 0 | 0 |
| 26 | production | 1 | 6 | 42 | 10 | 8 | 0 | 0 | 17 |
| 27 | ci-cd | 1 | 10 | 84 | 49 | 23 | 0 | 0 | 4 |
| 28 | swarm-fundamentals | 3 | 6 | 87 | 0 | 38 | 32 | 0 | 21 |
| 29 | swarm-operations | 3 | 6 | 70 | 13 | 32 | 109 | 62 | 49 |
| 30 | docker-to-kubernetes | 1 | 4 | 32 | 1 | 2 | 0 | 0 | 0 |
| 31 | docker-desktop | none | 7 | 0 | 0 | 28 | 0 | 0 | 5 |
| 32 | developer-workflows | 1 | 5 | 35 | 58 | 27 | 0 | 0 | 1 |
| 33 | windows-containers | 1 | 6 | 22 | 0 | 16 | 0 | 0 | 1 |
| 34 | ai-and-docker | 1 | 17 | 301 | 134 | 40 | 0 | 0 | 18 |
| 35 | capstone-single-host | 1 | 6 | 58 | 0 | 6 | 0 | 0 | 0 |
| 36 | capstone-release-pipeline | 3 | 7 | 72 | 0 | 2 | 24 | 10 | 0 |

\* The root-only count includes commands run inside containers, which keep no `sudo`. It sizes the reading, not the edits.

Notes for particular tasks:

- **Task 6:**
  - It writes `$S/move-lesson.py` first, with a test in `$S/__tests__`. The test covers a fence, a kit block's `checks.run`, prose, and a `/root/lab` inside a URL path that must not change (none is expected).
  - It runs the script over all 31 modules in dry-run mode and saves the report of leftover `/root` uses that each later task reads.
- **Task 9 (under-the-hood), Task 16 (advanced-networking), Task 14 (storage):** most of the `sudo` work. Their namespaces, cgroups and mounts lessons run on the node.
- **Task 23 (engine-hardening):**
  - Rootless mode runs as the learner itself, which is now a real non-root user.
  - The lesson's "create a user" steps are kept only where the lesson is about another user.
  - Outputs are captured again.
- **Task 31 (docker-desktop):** `sandbox: none` stays. Only prose that says the sandbox is root changes.
- **Task 33 (windows-containers):** no node work beyond the paths.

### Task 37: The course runs on Linux

**Files:** Modify `courses/docker/course.yaml`. Test: `packages/kit/src/__tests__` (course compile), `bun run check`.

- [ ] **Step 1: Failing test.** A kit test compiles the Docker course and expects every module's sandbox profile to be `linux`, with add-ons `[docker, docker-tools]`, except docker-desktop's `none`.
- [ ] **Step 2:** The course-level `sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }`. Module overrides keep only `nodes:`.
- [ ] **Step 3:** The test and `bun run check` pass.
- [ ] **Step 4: Gate and commit:** `courses/docker: the course runs on Linux with Docker and its tools`.

### Task 38: The Docker profile goes

**Files:**
- Delete `sandboxes/docker/`.
- Modify every file that names the profile. The list comes from `git grep -n -E "\"docker\" profile|profile: docker|sandboxes/docker|get\(\"docker\"\)|profile\(\"docker\"\)|name === \"docker\"" -- apps packages docs sandboxes courses`.

- [ ] **Step 1: Failing test.** `profiles.test.ts`: `loadProfiles` returns exactly `["linux"]`.
- [ ] **Step 2: Delete and edit.**
  - Remove `sandboxes/docker/`.
  - Drop the docker entries in `zsh.test.ts` (`USERS`, `RCS`, the Docker install test), `profiles.test.ts`, `learner.test.ts` and any runner or web test with a docker profile fixture. Those fixtures keep a profile named in the test itself, not the repo's.
  - Kit messages "such as docker" become "such as linux".
  - In `docs/sandboxes.md`, every paragraph about the Docker profile goes or is rewritten for `docker-tools`: ssh, `sandbox-lan`, the reset, the mirror and adding a profile.
- [ ] **Step 3:** The test, `bun run check` and the gate pass.
- [ ] **Step 4: Commit:** `sandboxes: the Docker profile goes; Linux is the one machine, and the learner its user`.
- [ ] **Step 5: Clean.** Ask the owner to restart their runner. Its start sweeps `switchyard-sandbox-docker:*` images. Then, by hand:
  - list and remove any `switchyard-sandbox-docker` image left;
  - in the build cache volume, remove the Docker profile's own folders (`apk/`, `actions/` and its `files/` downloads), through a script file in a Linux node that mounts the volume;
  - check that `docker volume ls --filter dangling=true` shows only the three named volumes and the owner's own;
  - report `docker system df`.

### Task 39: The whole course, and the terminal as the learner

- [ ] **Step 1:** Run `bun run verify docker`, log to `$S/verify-docker-linux.log`. Every item passes. Each failure is diagnosed and fixed in its lesson, then that module is verified again.
- [ ] **Step 2:** Run `bun run verify rust`. Every item passes.
- [ ] **Step 3:** A Playwright run of the sandbox page, light and dark:
  - the terminal shows `➜ learner@node1:~/lab$`, and `whoami` prints `learner`;
  - the Admin switch shows root's `root@node1:~#`;
  - the add-on list shows Docker and Docker course tools.
  - The script scrubs secrets and goes to `about:blank` before closing.
- [ ] **Step 4:** Final review of the branch, then superpowers:finishing-a-development-branch.
