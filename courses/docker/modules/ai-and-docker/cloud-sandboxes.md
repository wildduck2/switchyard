---
id: cloud-sandboxes
title: Cloud sandboxes
summary: "Run sandboxes on Docker's infrastructure instead of your machine. Build a lab image of the real sbx CLI and use the checks it runs before it needs an account: names, workspaces, flags, custom secret hosts, policy rules and whole environment files. Then learn every cloud command from its help and the docs: sizes and platforms, time-to-live and timeout actions, exec, cp, SSH through a generated ProxyCommand, public ports, stop and resume, volumes, templates and kits. Store credentials in the cloud secret store, write account and sandbox network policy, load MCP servers, move a sandbox between your machine and the cloud, and use the Docker Agentic Platform Console, its quotas and its billing."
minutes: 70
objectives:
  - Explain what changes when a command gets --cloud, which resources stay separate, and what a cloud sandbox can't reach on your machine
  - Create, run, attach to, stop, resume and remove cloud sandboxes, and choose their size, platform, time-to-live and timeout action
  - Work inside a cloud sandbox with exec, cp, SSH and public ports, and keep state with volumes and templates
  - Store cloud credentials at account and sandbox scope, including custom secrets, and write account and sandbox network policy
  - Convert a local environment file to a cloud one and fix commands from the CLI's own error messages
  - Move a sandbox between local and cloud and list what does and doesn't travel, and use the Agentic Platform Console within its quotas
sources:
  - title: Cloud sandboxes
    url: https://docs.docker.com/ai/sandboxes/cloud/
  - title: Compare local and cloud sandboxes
    url: https://docs.docker.com/ai/sandboxes/cloud/local-vs-cloud/
  - title: Use cloud sandboxes
    url: https://docs.docker.com/ai/sandboxes/cloud/usage/
  - title: Authenticate cloud agents
    url: https://docs.docker.com/ai/sandboxes/cloud/credentials/
  - title: Manage cloud network policy
    url: https://docs.docker.com/ai/sandboxes/cloud/network-policy/
  - title: Move a sandbox
    url: https://docs.docker.com/ai/sandboxes/cloud/move/
  - title: Environment files
    url: https://docs.docker.com/ai/sandboxes/configuration/environment-files/
  - title: Docker Agentic Platform
    url: https://docs.docker.com/agentic-platform/
  - title: Signup and billing
    url: https://docs.docker.com/agentic-platform/signup/
  - title: Get started with the Agentic Platform
    url: https://docs.docker.com/agentic-platform/get-started/
  - title: Agentic Platform sandboxes
    url: https://docs.docker.com/agentic-platform/sandboxes/
  - title: Agentic Platform kits
    url: https://docs.docker.com/agentic-platform/kits/
  - title: Agentic Platform MCP
    url: https://docs.docker.com/agentic-platform/mcp/
  - title: Agentic Platform secrets
    url: https://docs.docker.com/agentic-platform/secrets/
  - title: Agentic Platform network policies
    url: https://docs.docker.com/agentic-platform/policies/
  - title: Agentic Platform FAQ
    url: https://docs.docker.com/agentic-platform/faq/
  - title: Agentic Platform release notes
    url: https://docs.docker.com/agentic-platform/release-notes/
resources:
  - title: "sbx CLI reference"
    url: https://docs.docker.com/reference/cli/sbx/
    kind: reference
    note: "Every sbx command and flag. The lesson quotes the help of sbx 0.46.0, which the reference is generated from."
  - title: "sbx releases"
    url: https://github.com/docker/sbx-releases/releases
    kind: tool
    note: "Where the lab's sbx 0.46.0 comes from. Each asset lists its SHA-256 digest."
  - title: "Docker Agentic Platform Console"
    url: https://agentic-platform.docker.com/
    kind: tool
    note: "The web Console for cloud sandboxes: kits, secrets, policies, MCP, usage and billing."
---

Every sandbox so far ran on your machine, in a microVM that `sbx` started. A **cloud sandbox** is the same idea on Docker's infrastructure. The docs put it this way: "Cloud sandboxes run AI agents on Docker-managed infrastructure instead of your local machine. Use them when you need an isolated environment that doesn't depend on the compute resources or virtualization support of your host." (from the docs)

There are two ways in:

- **The `sbx` CLI with `--cloud`.** You already know the CLI. Most commands take the global `--cloud` flag and then talk to the Cloud Sandboxes API instead of the local daemon.
- **The Docker Agentic Platform Console**, a web page at `agentic-platform.docker.com`. You pick a kit, set credentials, network access and size, and get a terminal in the browser.

Both are **experimental**. The docs say it on every page: "Cloud sandbox support in the `sbx` CLI is experimental. Features and behavior may change." (from the docs) Both also need a paid subscription. Cloud compute is billed by the second (more on that at the end), and a sandbox only runs after you sign in with an account that has it.

The lab has no subscription and signs in to nothing. So this lesson works like the organization-governance part of the last one: it reads the docs and the CLI's help closely. What the lab *can* do is run the real `sbx` binary, and `sbx` checks a lot before it ever needs an account: names, flags, workspaces, secret hosts, policy rules and whole environment files. Every error message in this lesson came from that binary.

## The lab: sbx in a container

The node doesn't have `sbx`. The lab adds it in a small image. The CLI stays in an unprivileged container with no network, so nothing it does reaches your machine or Docker's servers. These commands build the image. They're also the setup of this lesson's tasks, so you can skip this if a task has already run:

```console runnable
$ docker image inspect lab/sbx:0.46.0 >/dev/null 2>&1 || {
  d=$(mktemp -d) && cd "$d" &&
  case $(uname -m) in aarch64) a=arm64 s=b20da2e5e2ba7a67151a19821960c657c08d8fa8dcfdf5e9751f284d6e55ffa8 ;; *) a=amd64 s=edd86e2f21559e190723fd884c3a1dced161a555afdff85c5921ed45e7d6d56e ;; esac &&
  curl -fsSL --retry 3 -o sbx.tgz "https://github.com/docker/sbx-releases/releases/download/v0.46.0/DockerSandboxes-linux-$a.tar.gz" &&
  echo "$s  sbx.tgz" | sha256sum -c >/dev/null &&
  tar -xzf sbx.tgz --strip-components=1 docker-sbx/sbx && rm sbx.tgz &&
  echo 5377697463687961726453616e64626f > machine-id &&
  printf 'FROM debian:trixie-slim\nCOPY sbx /usr/local/bin/sbx\nCOPY machine-id /etc/machine-id\nENV SBX_NO_TELEMETRY=1\n' > Dockerfile &&
  docker build -q -t lab/sbx:0.46.0 . >/dev/null
  cd /home/learner/lab; rm -rf "$d"
}
```

Line by line:

- **`docker image inspect … || { … }`** runs the block only when the image doesn't exist yet. The download is 72 MB for arm64 and 83 MB for amd64, so it happens once per node. Resetting the lab keeps tagged images.
- **`case $(uname -m) in aarch64) …`** picks the release for the node's CPU. `a` is the name in the file, and `s` is that file's SHA-256 digest as the release lists it. The GitHub release page shows one digest per asset. For example, `DockerSandboxes-linux-arm64.tar.gz` is `sha256:b20da2e5…` and `DockerSandboxes-linux-amd64.tar.gz` is `sha256:edd86e2f…`.
- **`curl … && echo "$s  sbx.tgz" | sha256sum -c`** downloads the release and refuses it unless its digest matches. `sha256sum -c` reads lines of `DIGEST  FILE`, with two spaces between them.
- **`tar -xzf sbx.tgz --strip-components=1 docker-sbx/sbx`** takes one file out of the archive. The archive holds a folder, `docker-sbx/`, with the `sbx` binary (about 140 MB) and what local sandboxes need: `containerd-shim-nerdbox-v1`, a kernel, a root filesystem, `mkfs.erofs` and `libsailor.so`. The lab never starts a local sandbox, so it only keeps `sbx`. `--strip-components=1` drops the `docker-sbx/` folder from the path.
- **`machine-id`.** `sbx` reads `/etc/machine-id` for its usage analytics, and warns on every command when the file is missing: `WARN: analytics: failed to get machine ID: getting machine id: machineid: no machine-id found`. The image gets a fixed ID so the warning goes away.
- **`ENV SBX_NO_TELEMETRY=1`** turns the analytics off. The docs give the variable: "To opt out of CLI usage analytics, set the `SBX_NO_TELEMETRY` environment variable" (from the docs). The container has no network anyway.
- **`FROM debian:trixie-slim`.** `sbx` is a static Go binary, so any Linux base works. Debian adds `bash`.

Now give yourself an `sbx` command that runs the image:

```console runnable
$ sbx() { docker run --rm -i --network none -v "$PWD":/w -w /w lab/sbx:0.46.0 sbx "$@"; }
$ sbx version
sbx version: v0.46.0 991967dc90ce0d9a440cd1df1bdf3e395c5a2693
```

- **`--rm`** removes the container afterwards, so every command starts with no state.
- **`-i`** passes your terminal's input, for the commands that prompt for a secret.
- **`--network none`** leaves the container without a network. Commands that reach the cloud stop at the sign-in check before they'd need one.
- **`-v "$PWD":/w -w /w`** mounts the current folder, so `sbx --cloud env plan ./file.yaml` finds your file.

## What `--cloud` changes

The flag is global. `sbx --help` describes it in one line:

```text
Flags:
      --cloud   Dispatch to Docker Cloud Sandboxes API instead of local sandboxd (supported by a growing set of verbs — run 'sbx --cloud --help' for the current list)
```

**Sandboxd** is the local daemon that runs your local sandboxes. With `--cloud`, a command goes to the Cloud Sandboxes API at `https://connect.docker.com/sandboxes` instead. That's the same API the next lesson calls directly.

`sbx --cloud --help` lists the commands that work in cloud mode. Compare it with `sbx --help`:

```console runnable
$ sbx --cloud --help
…
Sandbox Commands:
  attach      Attach to a cloud sandbox, starting it first if it is stopped
  cp          Copy files or directories between a sandbox and the host
  create      Create a sandbox for an agent
  exec        Execute a command inside a sandbox
  ls          List sandboxes
  move        Move a sandbox between local and cloud
  ports       Manage sandbox port publishing
  rm          Remove one or more sandboxes
  run         Run an agent in a sandbox
  stop        Stop one or more sandboxes without removing them
  ttl         Inspect or extend a cloud sandbox's TTL

Management Commands:
  diagnose    Diagnose common issues with your sbx installation
  mcp         Manage MCP servers
  policy      Manage sandbox policies
  reset       Reset all sandboxes and clean up state
  secret      Manage stored secrets
  template    Manage sandbox templates
  tui         Open the interactive TUI dashboard
  volume      Manage persistent volumes (cloud-only)

Experimental Commands:
  env         (Experimental) Manage sandboxes declaratively from an sbxenv.yaml file
  kit         (Experimental) Manage kit artifacts
  setup       (Experimental) Detect host configuration and prepare Docker Sandboxes
…
```

Four commands in `sbx --help` are missing here: `prune`, `daemon`, `settings` and `skills`. Those only make sense on your machine. `prune` explains itself when you try:

```console runnable
$ sbx --cloud prune
error: 'sbx prune' is not yet supported in --cloud mode; see help for the current set of cloud-supported verbs
  try: sbx --cloud --help
```

It works the other way too. Three commands exist only for the cloud, and they say so without `--cloud`:

```console runnable
$ sbx volume ls
error: volume commands require --cloud; volumes are a cloud-only feature
  try: sbx --cloud volume --help
$ sbx ttl cloud-project
error: ttl is a cloud-only command; rerun with --cloud (local sandboxes are not TTL-managed)
  try: sbx --cloud ttl --help
$ sbx attach cloud-project
error: sbx attach is only supported with --cloud; run 'sbx --cloud attach'
  try: sbx --cloud attach --help
```

Every error ends with a `try:` line that names the help page to read. They all exit with status `1`.

### Two backends, two sets of resources

Adding `--cloud` changes where a command goes, and nothing is shared between the two sides. From the docs: "A sandbox shown by `sbx ls` doesn't appear in `sbx --cloud ls`, and resources created for one backend don't automatically become available to the other. This separation applies to sandboxes, templates, secrets, volumes, and network policy." (from the docs)

A cloud sandbox also can't see your machine at all: "A cloud sandbox has no path back to the machine where you run `sbx`." (from the docs) So none of the host features work:

- Workspace paths, bind mounts, `--clone` and Git worktrees
- GPU, USB, display and nested virtualization options
- Model selection with `--model` and `--provider`
- Host port bindings
- Host-backed agent skills and the full local MCP workflow

"The CLI rejects local-only flags used with `--cloud` instead of ignoring them." (from the docs) Each error says why:

```console runnable
$ sbx --cloud run --clone shell
error: --clone is not supported with --cloud; the in-container git clone depends on the local git daemon and a host repository to clone from; cloud has no host filesystem (repo provisioning for cloud sandboxes is not yet supported)
  try: sbx --cloud run --help
$ sbx --cloud create --gpu shell
error: --gpu is not supported with --cloud; GPU passthrough attaches the local host's GPU; a cloud sandbox has no host GPU
  try: sbx --cloud create --help
$ sbx --cloud create --profile strict shell
error: --profile is not supported with --cloud; governance profiles are local-only
  try: sbx --cloud create --help
$ sbx --cloud create shell /home/learner/lab
error: workspace paths are not supported in --cloud mode (workspaces don't apply); drop the positional path(s): /home/learner/lab
  try: sbx --cloud create --help
```

`sbx --cloud run claude .` is refused too. With `run`, the words after the agent would be the agent's own arguments, so the error suggests `--`:

```console runnable
$ sbx --cloud run claude .
error: trailing positional arguments are not supported in --cloud mode (workspaces don't apply); pass agent args after `--`, e.g.
  try: sbx --cloud run claude -- .
```

Two old flags get plain parser errors. `--model` isn't a flag of `create` at all: `error: unknown flag: --model`. And `--branch` was removed: `error: --branch is no longer supported; use --clone instead`, which cloud refuses anyway.

The docs sum up the differences in one table:

| Capability | Local sandbox | Cloud sandbox |
| --- | --- | --- |
| Compute | Uses resources from the host | Uses Docker-managed cloud resources |
| CPU architecture | Uses the platform supported by the local runtime | Supports `linux/amd64` and `linux/arm64`, subject to account availability; moves must retain the source platform |
| Workspace | Mounts host paths or uses a private Git clone backed by the host repository | Has no access to host paths; transfer files or clone a repository inside the sandbox |
| Hardware | Can use supported host integrations, such as GPU, USB, display, and nested virtualization | Has no access to host hardware |
| Ports | Binds sandbox ports to host addresses and ports | Exposes a sandbox port through a public HTTPS URL |
| Secrets | Reads from the local `sbx` secret store | Reads from the separate `sbx --cloud` secret store |
| Network policy | Uses local and organization policy sources supported by the local runtime | Uses separate, network-only account and sandbox policy; local policies aren't copied |
| MCP servers | Uses servers registered in the local MCP store | Uses servers connected through Docker Agentic Platform |
| Storage | Persists in the local sandbox and its attached host resources | Persists in the cloud sandbox and optional cloud volumes |
| Lifetime | Persists across stops until you remove it | Expires according to its time-to-live and timeout action |
| Billing | No metered sandbox compute charge | Pay-as-you-go compute |

(from the docs)

The last two rows are the ones that surprise people. A cloud sandbox **expires**, and it **costs money while it runs**.

```quiz
id: cloud-separate
question: "You stored a GitHub token with `sbx secret set github` and allowed `registry.npmjs.org` with `sbx policy allow network`. Then you run `sbx --cloud create --name api claude`. What does the new cloud sandbox get?"
options:
  - text: "Neither: cloud sandboxes read the cloud secret store and cloud network policy, which are separate"
    correct: true
  - text: "Both, because they're global"
    why: "\"Global\" means every sandbox on that backend. Local secrets and local policy never reach the cloud."
  - text: "The token only; secrets follow your Docker account"
    why: "The local secret store lives on your machine. Cloud secrets are set with `sbx --cloud secret set`."
  - text: "The rule only; network rules are copied at creation"
    why: "\"Local policy configuration isn't copied to cloud sandboxes\" (from the docs)."
explain: "`--cloud` switches to another backend with its own sandboxes, templates, secrets, volumes and network policy. Set up the cloud side with `sbx --cloud secret` and `sbx --cloud policy`."
```

## Sign in and check your access

Before any cloud command, you need a Docker account with an active Docker Agentic Platform subscription and sbx 0.45.0 or later. The docs list both: "The `sbx` CLI, version 0.45.0 or later" and "An active Docker Agentic Platform subscription" (from the docs). The subscription part is at the end of this lesson.

Then sign in with the account you subscribed with, and check:

```console runnable
$ sbx login
$ sbx --cloud diagnose
```

Without a sign-in, every command that needs the service stops at the same place:

```console runnable
$ sbx --cloud ls
error: Not authenticated to Docker
  try: sbx login
```

`diagnose` shows what's missing. Here it is in the lab, with no network and no sign-in:

```console runnable
$ sbx --cloud diagnose

sbx diagnose
─────────────────────────────────────────

  Installation
  ✓ CLI binary — found
      /usr/local/bin/sbx
  ! Binary version — could not check for updates
      fetch latest release: Get "https://api.github.com/repos/docker/sbx-releases/releases/latest": dial tcp: lookup api.github.com on …: dial udp …: connect: network is unreachable

  Connection
  ✗ Authentication — not signed in
      → Run: sbx login
  ⊘ Cloud API (Authentication unavailable)
  ⊘ Cloud entitlement (Cloud API unavailable)

─────────────────────────────────────────
  1 passed · 1 failed · 1 warnings · 2 skipped
```

It exits with status `1`. The checks, in order:

- **CLI binary** (`✓`, a pass): where `sbx` runs from.
- **Binary version** (`!`, a warning): `sbx` asks GitHub's API for the latest release to see whether yours is current. The lab has no network, so it can't tell. On a machine with a network, this line reads `✓ Binary version — v0.46.0`.
- **Authentication** (`✗`, a failure): no sign-in. The `→` line is the fix.
- **Cloud API** and **Cloud entitlement** (`⊘`, skipped): each depends on the one before. With a sign-in, **Cloud API** checks that the service answers, and **Cloud entitlement** checks that your account has the subscription.

The docs say what to do when entitlement fails: "If the check reports that your account doesn't have access, follow Check account access" (from the docs). That means confirming that checkout completed and that you signed in with the subscribed account. "These checks don't require a local sandbox daemon." (from the docs)

`--json` gives the same checks for a script. `status` is `pass`, `warn`, `fail` or `skip`:

```console runnable
$ sbx --cloud diagnose --json
{
  "version": "1.0",
  "checks": [
    {
      "name": "CLI binary",
      "status": "pass",
      "message": "found",
      "detail": "/opt/sbx/sbx",
      "hint": ""
    },
    {
      "name": "Binary version",
      "status": "pass",
      "message": "v0.46.0",
      "detail": "",
      "hint": ""
    },
    {
      "name": "Authentication",
      "status": "fail",
      "message": "not signed in",
      "detail": "",
      "hint": "Run: sbx login"
    },
    {
      "name": "Cloud API",
      "status": "skip",
      "message": "Skipped: Authentication failed",
      "detail": "",
      "hint": ""
    },
    {
      "name": "Cloud entitlement",
      "status": "skip",
      "message": "Skipped: Cloud API unavailable",
      "detail": "",
      "hint": ""
    }
  ],
  "summary": {
    "pass": 2,
    "warn": 0,
    "fail": 1,
    "skip": 2
  }
}
```

That run came from a container with a network and `sbx` in `/opt/sbx`, so the version check passed. The other options, from `sbx --cloud diagnose --help`: `-o, --output string   Output format: "json" or "github-issue"` and `--upload   Upload diagnostics to Docker support` (from the help). Don't upload diagnostics unless Docker support asks you to.

## Create and run

### Your first cloud sandbox, from the docs

This is the docs' walkthrough. It creates a Claude Code sandbox that can reach GitHub, clones a public repository inside it, runs the agent, copies a file back and removes the sandbox:

```console runnable
$ sbx --cloud secret set anthropic
$ sbx --cloud create --name cloud-project --allow-network github.com:443 claude
$ sbx --cloud exec cloud-project git clone \
    https://github.com/docker/welcome-to-docker.git /home/agent/workspace/project
$ sbx --cloud attach cloud-project
$ sbx --cloud cp cloud-project:/home/agent/workspace/review.md ./review.md
$ sbx --cloud rm cloud-project
```

(from the docs)

1. **`secret set anthropic`** stores an Anthropic API key in the **cloud** secret store. "Credentials configured for local sandboxes aren't available to cloud sandboxes." (from the docs)
2. **`create`** makes the sandbox without attaching to it. `--allow-network github.com:443` adds a network rule for this sandbox at creation.
3. **`exec … git clone`** runs inside the sandbox. There's no workspace to mount, so the code arrives from inside.
4. **`attach`** opens the agent's terminal. In the docs' example, you ask Claude to describe the app in `/home/agent/workspace/review.md`, then press `Ctrl+\` to detach. The agent keeps running.
5. **`cp`** copies the result to your machine.
6. **`rm`** deletes the sandbox. "Removal deletes files stored only in the sandbox." (from the docs)

The rest of this section goes through each command's flags.

### `create` and `run`

`create` makes a sandbox and prints its ID. `run` makes one, or reuses one, and attaches to its agent. `sbx --cloud create --help` begins:

```text
Create a cloud sandbox for an agent.

Cloud sandboxes have no host workspace, so no path follows the agent. Sizing
comes from --cpus and --memory and must land on a billable shape; without them
a cloud sandbox gets 2 CPUs and 4 GiB. A template named with -t / --template
must already exist in the cloud registry.

Cloud sandboxes use cloud network policies. Host network and HTTP policies
do not apply. Set cloud account defaults with
"sbx --cloud policy init <allow-all|balanced|deny-all>".
```

The agents are subcommands, the same eight as for local sandboxes: `claude`, `codex`, `cursor`, `devin`, `docker-agent`, `gemini`, `opencode` and `shell`. The first argument can also be a sandbox kit reference.

### Names

`--name` has stricter rules in the cloud. From the help: "Name for the cloud sandbox: at least two characters, starting with a letter or number, letters, numbers and hyphens only (no periods)". The CLI checks each rule before it needs an account:

```console runnable
$ sbx --cloud create --name a.b shell
error: --name "a.b": invalid sandbox name: cloud sandbox names cannot contain periods
  try: sbx --cloud create --help
$ sbx --cloud create --name default shell
error: --name "default": invalid sandbox name: name cannot be empty or 'default'
  try: sbx --cloud create --help
$ sbx --cloud create --name x shell
error: --name "x": invalid sandbox name: name must be at least 2 characters
  try: sbx --cloud create --help
```

"Periods accepted in local sandbox names aren't accepted in the cloud." (from the docs) Every cloud sandbox also has an ID that starts with `sbx_`, such as `sbx_01abc123`. "Most cloud commands accept either the sandbox name or the `sbx_`-prefixed ID shown in the output." (from the docs)

### Size and platform

"Without resource flags, a cloud sandbox starts with 2 CPUs and 4 GiB of memory." (from the docs) Other sizes must be one of five **shapes**, which the help calls billable:

| Size | CPUs | Memory |
| --- | --- | --- |
| micro | 1 | 2 GiB |
| small | 2 | 4 GiB |
| medium | 4 | 8 GiB |
| large | 8 | 16 GiB |
| xl | 16 | 32 GiB |

(from the docs)

You choose one with `--cpus` and `--memory`:

```console runnable
$ sbx --cloud create --name cloud-project --cpus 4 --memory 8g claude
```

The flags, from the help:

```text
      --cpus int                    vCPUs for the cloud sandbox; with --memory it must name a billable shape: micro (1 vCPU / 2048 MiB), small (2 vCPU / 4096 MiB), medium (4 vCPU / 8192 MiB), large (8 vCPU / 16384 MiB), xl (16 vCPU / 32768 MiB) (default 2)
  -m, --memory string               Memory for the cloud sandbox in binary units (e.g. 4g); with --cpus it must name a billable shape (default 4g)
```

"If you specify only CPU or memory, the CLI selects the matching value for the other resource. Unsupported combinations are rejected." (from the docs) So `--cpus 8` alone means `large`. `--cpus 3` or `--cpus 4 --memory 4g` is rejected, but only after sign-in, since the lab's `sbx` stops at `Not authenticated to Docker` for both. You'll see this check's own message in an environment file later:

```text
error: sandboxOptions: 3 vCPU / 6144 MiB is not a billable sandbox shape; use one of: micro (1 vCPU / 2048 MiB), small (2 vCPU / 4096 MiB), medium (4 vCPU / 8192 MiB), large (8 vCPU / 16384 MiB), xl (16 vCPU / 32768 MiB)
```

`--platform` picks `linux/amd64` or `linux/arm64`. From the help: "Target platform: linux/amd64 or linux/arm64 (cloud only). With --image-ref, omitting it lets the server resolve the platform from the image and the CLI sends the local CPU as a hint for multi-platform images. With --template, omitting it inherits the template platform." It matters when you plan to move the sandbox to your machine later: "the architectures must match" (from the docs).

### An image or a template instead of an agent

Two flags replace the agent's image:

- **`--image-ref`** launches any OCI image: "OCI image reference for inline-mode cloud create (mutually exclusive with --template; requires --cpus and --memory)" (from the help). There's no agent's default size to fall back on, so you give both.
- **`-t, --template`** names a template saved in the cloud: "A template named with -t / --template must already exist in the cloud registry" (from the help), and `run`'s help adds "the CLI does not upload it". "The template supplies its CPU and memory configuration. Do not combine `--template` with an agent name, `--cpus`, or `--memory`." (from the docs)

Both combination rules are enforced by the service. In the lab, `--image-ref ubuntu:24.04 --cpus 2` and `--template x --cpus 4 --memory 8g` only get as far as `Not authenticated to Docker`.

### Reuse or create: `run`

`run` is the interactive command. Its help explains how it picks a sandbox:

```text
Running an agent that has existing sandboxes, running or stopped, prompts you
to pick one to reuse or to create a new one. Pass --new to skip the prompt and
always create a fresh sandbox. --name NAME reuses and restarts the sandbox of
that name when it exists and creates it otherwise. A launch that bakes a kit
template (a sandbox kit or a mixin with build content) always creates fresh.
--detached skips the prompt: with --name it restarts that sandbox when it
exists, otherwise it creates a new one. A non-interactive run without
--detached is refused, so scripts pass --detached (e.g.
sbx --cloud run -d claude && sbx --cloud exec ...).
```

So:

| Command | No sandbox with that name | Sandbox exists |
| --- | --- | --- |
| `sbx --cloud run claude` | creates one | prompts: reuse one, or create another |
| `sbx --cloud run --new claude` | creates one | creates another |
| `sbx --cloud run --name api claude` | creates `api` | starts `api` if stopped, attaches |
| `sbx --cloud run --detached --name api claude` | creates `api`, prints its ID | starts `api` if stopped, doesn't attach |

A reused sandbox keeps what it was created with: "Flags such as `--cpus`, `--memory`, `--platform`, `--ttl`, `--env`, and `--allow-network` are rejected when resuming. Use `--new` to create a sandbox with different settings." (from the docs)

`--env` and `--env-file` are the exception. They apply to the session. From `run`'s help: "Applies to the agent session, so it takes effect on a re-attach too; also baked into the sandbox when this run creates it". The same goes for arguments to the agent after `--`: `sbx --cloud run claude -- --continue`.

### Attach and detach

`attach` joins a sandbox's agent session:

```text
Opens a PTY-backed exec session against the sandbox's agent process. The
sandbox must already exist; a stopped one is started first. Use
`sbx --cloud run` to create a sandbox and attach in one step.
```

(from the help)

To leave without stopping the agent, press `Ctrl+\`. "Reconnecting joins the existing agent session." (from the docs) If an agent uses `Ctrl+\` itself, change the keys: `--detach-keys ctrl-x,ctrl-d` on `run` or `attach`. The flag's help: "Override the detach gesture that leaves the session running (Docker-style, e.g. "ctrl-\", "ctrl-x,ctrl-d"). Default: Ctrl-\. Use this when the default collides with an agent's keymap (cloud only)."

"An interactive agent session requires `run` or `attach` from a terminal." (from the docs) For scripts, there's `run --detached`, then `exec`, then `rm --force`.

## Expiration

This is the biggest difference from a local sandbox. "Cloud sandboxes expire after one hour by default. On expiration, the service stops sandboxes that can be resumed and deletes the rest." (from the docs)

You set two things at creation:

- **`--ttl`**, the time-to-live: "Cloud sandbox time-to-live before it times out (e.g. 30m, 2h, 1h30m; units are case-insensitive; cloud only; default: server-side)" (from the help).
- **`--on-timeout`**, what happens when it runs out. From the help:

```text
      --on-timeout string           What happens when --ttl lapses: 'stop' stops the sandbox in place so it can be started again later, 'restart' keeps it running by stopping and immediately starting it, or 'delete' removes it. Omit the flag and the server stops the sandbox when it can be started again later, and deletes it otherwise. With 'restart' a supplied --ttl must be at least 1h (cloud only).
```

For example:

```console runnable
$ sbx --cloud create --name cloud-project --ttl 2h --on-timeout delete claude
```

The three actions:

| Action | What happens | Condition |
| --- | --- | --- |
| `stop` | Stops the sandbox. You can start it again later. | "This requires support for stopping the sandbox." (from the docs) |
| `restart` | Stops the sandbox and starts it again right away. | With `--ttl`, it must be at least `1h`. |
| `delete` | Removes the sandbox. | "Volume-backed sandboxes require the `delete` action." (from the docs) |

Without `--on-timeout`, the server picks `stop` when the sandbox can be stopped and `delete` when it can't. The docs say to choose one yourself when the outcome matters. A sandbox that gets deleted takes its files with it.

`--ttl 0` doesn't mean "never expire". The CLI refuses it:

```console runnable
$ sbx --cloud create --ttl 0 shell
error: --ttl must be a positive duration (e.g. 30m, 2h), got 0s; omit it for the server default
  try: sbx --cloud create --help
```

### Check and extend: `sbx --cloud ttl`

```console runnable
$ sbx --cloud ttl cloud-project
$ sbx --cloud ttl +30m cloud-project
```

(from the docs)

From the help:

```text
With one argument, prints the current expiration and the maximum
remaining time before the sandbox's hard 24h-from-creation ceiling.

With two arguments — a duration prefixed with '+' followed by a sandbox
ID or name — extends the TTL by that amount, subject to the server-enforced
ceiling. The server cannot shorten an expiration, so DURATION must be
positive. Units are Go's duration units (h, m, s, ms, us, ns), in either
case (+2h, +2H, +1h30m).
```

Three rules come out of that:

- A sandbox can live at most **24 hours from its creation**. Extensions can't pass that.
- You can only **extend**, never shorten.
- The duration needs a **`+`**. Without one, the CLI stops you:

```console runnable
$ sbx --cloud ttl 30m cloud-project
error: first argument must be a duration prefixed with '+' (got "30m")
  try: sbx --cloud ttl --help
```

After a stopped sandbox resumes, check the expiration again: "Resuming keeps the sandbox ID and state. Check its expiration with `sbx --cloud ttl cloud-project` after resuming." (from the docs)

```quiz
id: cloud-ttl
question: "You create a sandbox with `--ttl 2h` and no `--on-timeout`. Twenty hours later you need it for three more hours. What happens?"
options:
  - text: "It doesn't matter: after 2 hours it was already stopped or deleted, and no extension can go past 24 hours from creation anyway"
    correct: true
  - text: "`sbx --cloud ttl +3h` gives it three more hours"
    why: "Twenty hours in, the 2-hour TTL ran out long ago. Even on a sandbox you had kept extending, `+3h` from hour 20 would pass the 24-hour ceiling."
  - text: "`sbx --cloud ttl 3h` sets the TTL to three hours"
    why: "The duration must start with `+`, and the command only extends."
  - text: "Nothing happened at 2 hours, because there was no `--on-timeout`"
    why: "Without `--on-timeout`, the server still acts: it stops the sandbox if it can be started again, and deletes it otherwise."
explain: "A TTL always ends in an action, the server's default when you don't choose one. Extensions add time with a `+` duration, up to 24 hours from creation."
```

## Work inside a cloud sandbox

### List: `ls`

```console runnable
$ sbx --cloud ls
```

Cloud sandboxes are listed apart from local ones. The flags are the local ones: `--json` for a script and `-q` for names only. The ID column is the `sbx_…` ID the other commands accept.

### Run commands: `exec`

```console runnable
$ sbx --cloud exec cloud-project pwd
$ sbx --cloud exec -it cloud-project bash
```

(from the docs and the help)

The help says `exec` starts a stopped sandbox first, as it does locally. It also lists the flags that don't exist in the cloud:

```text
Flags match the behavior of "docker exec", except detached exec (-d/--detach)
is not supported. Some flags (-d, --user, --privileged)
are not supported with --cloud and are rejected rather than silently ignored.
--detach-keys applies only to an interactive (-i/-t) cloud exec.
```

Each one has its own error:

```console runnable
$ sbx --cloud exec -d cloud-project ls
error: --detach is not supported for exec; omit -d to run the command in the foreground
  try: sbx exec --help
$ sbx --cloud exec --user root cloud-project ls
error: --user is not supported with --cloud; the cloud exec surface runs as the sandbox's default user; --user has no cloud equivalent yet
  try: sbx --cloud exec --help
$ sbx --cloud exec --privileged cloud-project ls
error: --privileged is not supported with --cloud; cloud sandboxes do not grant per-exec privilege escalation; --privileged has no cloud equivalent
  try: sbx --cloud exec --help
```

So every command runs as the sandbox's default user, `agent`. To run something as root, use `sudo` inside the sandbox, as the docs do for a volume: `sbx --cloud exec cloud-project sudo chown agent:agent /workspace/cache`.

The flags that remain: `-e`/`--env` and `--env-file` for variables, `-w`/`--workdir`, and `-i`/`-t` for an interactive shell.

### Copy files: `cp`

```console runnable
$ sbx --cloud cp ./src cloud-project:/home/agent/workspace/src
$ sbx --cloud cp cloud-project:/home/agent/workspace/result.json ./result.json
```

(from the docs)

One side is `SANDBOX:PATH`, where SANDBOX is a name or `sbx_` ID, and the other is a path on your machine. "Copying between two sandboxes is not supported." (from the help) Without a sandbox on either side:

```console runnable
$ sbx --cloud cp a b
error: one of SRC or DST must reference a sandbox (SANDBOX:PATH)
  try: sbx --cloud cp --help
```

The rules for directories are `docker cp`'s: "When copying a directory, the directory itself is placed at the destination. If the destination path does not exist it is created; if it already exists as a directory, the source is placed inside it." (from the help) `-L` follows symbolic links in the source. "Cloud transfers go through the Docker Sandboxes Cloud file API instead of the local sandboxd." (from the help) That's the files API you'll call directly in the next lesson.

The docs add two rules: use **absolute** sandbox paths, and remember that "Copying creates a point-in-time transfer. It doesn't mount or synchronize the local path." (from the docs) For source code, the docs suggest Git instead: clone inside the sandbox and push from it.

### SSH: `setup ssh`

```console runnable
$ sbx --cloud setup ssh
SSH configured. Connect with: ssh sbx_<id>@sbx_cloud
$ ssh sbx_01abc123@sbx_cloud
```

The first command worked in the lab, since it only writes files. The **user** in `ssh USER@HOST` is the sandbox ID, and the host is always `sbx_cloud`. Here's what it wrote:

```console runnable
$ ls -la ~/.ssh
total 16
drwx------ 3 root root 4096 Sep 29 06:58 .
drwx------ 1 root root 4096 Sep 29 06:58 ..
-rw------- 1 root root   32 Sep 29 06:58 config
drwx------ 2 root root 4096 Sep 29 06:58 sandboxes
$ cat ~/.ssh/config
Include ~/.ssh/sandboxes/config
$ cat ~/.ssh/sandboxes/config
# >>> docker sandboxes ssh: sbx_cloud >>>
Host sbx_cloud
    HostName sbx_gateway
    HostKeyAlias sbx_gateway
    IdentityAgent ~/.ssh/sandboxes/%r/agent.sock
    IdentityFile ~/.ssh/sandboxes/%r/%r
    CertificateFile ~/.ssh/sandboxes/%r/%r-cert.pub
    UserKnownHostsFile ~/.ssh/sandboxes/known_hosts
    ProxyCommand "/usr/local/bin/sbx" --cloud ssh-connect '%r' %h %p
    IdentitiesOnly no
    ControlMaster no
    ControlPath none
# <<< docker sandboxes ssh: sbx_cloud <<<
```

Your own `~/.ssh/config` gets one line, `Include ~/.ssh/sandboxes/config`. Everything else goes in a separate file between two marker comments, so `sbx` can find and replace its block without touching yours. In the generated block, `%r` is the remote user, which here is the sandbox ID, `%h` is the host and `%p` the port:

- **`Host sbx_cloud`** matches the name you type after `@`.
- **`HostName sbx_gateway`** and **`HostKeyAlias sbx_gateway`**. Every connection goes to one gateway, not to a sandbox's own address. The host key is saved and checked under that name, in its own **`UserKnownHostsFile`**, so it doesn't mix with your other known hosts.
- **`ProxyCommand "/usr/local/bin/sbx" --cloud ssh-connect '%r' %h %p`** is how the connection gets there. SSH runs this command instead of opening a TCP connection, and talks through its standard input and output. The path is wherever `sbx` was when you ran `setup ssh`. The helper's help explains what it does:

```console runnable
$ sbx --cloud ssh-connect --help
Internal ProxyCommand helper: mint a cert if needed and pipe to the gateway

Usage:
  sbx ssh-connect SANDBOX_ID HOST PORT [flags]

Flags:
  -h, --help         help for ssh-connect
      --ttl string   Certificate lifetime (--cloud only)
```

- **`IdentityFile` and `CertificateFile`** point into `~/.ssh/sandboxes/<sandbox-id>/`. **Mint a cert** means the helper uses your Docker sign-in to get a short-lived SSH **certificate** for that sandbox: a key signed by Docker's certificate authority. You don't upload a public key, and each sandbox gets its own.
- **`IdentityAgent`** points at a per-sandbox agent socket in the same folder.
- **`IdentitiesOnly no`** still lets SSH offer the keys in your own agent.
- **`ControlMaster no`** and **`ControlPath none`** turn off connection sharing for this host, so every `ssh` goes through the helper and gets a valid certificate.

The help of `setup ssh` describes the **local** flow: "Write a generated SSH config + known_hosts and include it from ~/.ssh/config so "ssh <name>.sbx" connects with no prompts." (from the help) With `--cloud`, the command wrote the `sbx_cloud` block above instead. The local flow needs the daemon's SSH endpoint turned on, and the lab doesn't have it:

```console runnable
$ sbx setup ssh
error: the sandboxd SSH endpoint is disabled; restart sandboxd after enabling it
  try: sbx settings set feature.ssh true && sbx daemon stop && sbx daemon start
```

There's no cloud `remove`. The subcommand's help reads "Remove SSH client config for the current local app instance", and with `--cloud` it refuses:

```console runnable
$ sbx --cloud setup ssh remove
error: ssh config removal applies to local setup only; omit --cloud
  try: sbx setup ssh remove --help
```

To undo the cloud setup, delete the block between the markers in `~/.ssh/sandboxes/config`.

### Public ports: `ports`

```console runnable
$ sbx --cloud ports cloud-project --publish 8080
$ sbx --cloud ports cloud-project
$ sbx --cloud ports cloud-project --unpublish 8080
```

(from the docs)

A local sandbox binds a port to your machine. A cloud sandbox gets a **public HTTPS URL** instead. From the help:

```text
A port is the sandbox port number alone or with a /tcp suffix; UDP and host
bindings are refused. The cloud control plane assigns a publicly reachable URL
for each exposed port.
```

So `8080` and `8080/tcp` work, and `53/udp` or `127.0.0.1:8080:8080` don't. The lab's `sbx` passes both to the service, which refuses them, so all you see offline is `Not authenticated to Docker`. `--json` prints the list for a script.

"Public" means anyone with the URL. The docs warn: "Treat an exposed URL as a public endpoint. Apply authentication in the service and remove the exposure when you no longer need it." (from the docs)

## Stop, resume and remove

### Stop

```console runnable
$ sbx --cloud stop cloud-project
```

From the help:

```text
With --cloud, stop suspends each sandbox in place: its full state (memory +
disk) is preserved, the host is released, and the sandbox keeps its ID. Stop
returns once the request is accepted. Watch the sandbox reach the stopped
state with "sbx --cloud ls".
```

A stopped cloud sandbox keeps its **memory** as well as its files. "Compute isn't billed while it is stopped." (from the docs) It still counts toward your stored-sandbox quota, which comes up at the end of the lesson.

Two cases where stop doesn't work:

- "Volume-backed sandboxes can't be stopped. Remove a volume-backed sandbox to end it and save the volume snapshot." (from the docs)
- "If stop or resume reports that an existing sandbox was not found, the operation may be disabled for your account." (from the docs)

### Resume

Any of these starts a stopped sandbox again, with the same ID:

```console runnable
$ sbx --cloud attach cloud-project
$ sbx --cloud run --name cloud-project claude
$ sbx --cloud run --detached --name cloud-project claude
```

Or run the agent without `--name` and pick the sandbox from the prompt. `exec` also starts a stopped sandbox.

`stop` isn't a way to save a copy: "Stop does not create a template and does not delete the sandbox." (from the help) For that, save a template, which is later in this section.

### Remove

```console runnable
$ sbx --cloud rm cloud-project
$ sbx --cloud rm --force cloud-project cloud-copy
```

From the help: "With --cloud, deletes the sandbox in Docker Sandboxes Cloud. This action cannot be undone. Once the server accepts the request, rm waits up to 60 seconds per sandbox for the deletion. A removal still completing after that exits 0. Verify it later with "sbx --cloud ls"."

`rm` asks first. With no terminal to ask on, it stops before it does anything:

```console runnable
$ sbx --cloud rm cloud-project cloud-copy
error: stdin is not a terminal; use --force to skip confirmation
```

`--force` skips the question. It also deletes "a sandbox that is in use (e.g. an open SSH connection)" (from the help).

`--all` works for local sandboxes and is refused for cloud ones:

```console runnable
$ sbx --cloud rm --all
error: bulk cloud deletion is intentionally disabled; pass sandbox IDs explicitly
  try: sbx --cloud ls
```

The help gives the reason: "the blast radius covers every sandbox the credential can see, which may include shared or production workloads." To remove several, name each one.

## Volumes

A cloud sandbox's files disappear when it's deleted. A **volume** keeps data apart from any one sandbox. Volumes exist only in the cloud, and they're experimental:

```text
Volumes provide persistent storage that survives across sandbox runs.
Data is saved as a snapshot when a sandbox exits, not continuously
synced. If multiple sandboxes mount the same volume concurrently, the
last sandbox to exit wins — its snapshot overwrites the others.
```

(from the help)

Create one, then attach it when you create a sandbox:

```console runnable
$ sbx --cloud volume create dependency-cache
$ sbx --cloud create --name cloud-project \
    --volume dependency-cache:/workspace/cache claude
$ sbx --cloud exec cloud-project sudo chown agent:agent /workspace/cache
```

(from the docs)

- **`volume create NAME`**. "The volume name must be unique per account; an attempt to create a volume with a name already in use is rejected." (from the help)
- **`--volume NAME:MOUNTPATH`** attaches it, and you can repeat the flag. The path must be absolute. The CLI checks the format itself:

```console runnable
$ sbx --cloud create --volume dependency-cache shell
error: invalid --volume "dependency-cache": expected NAME:/absolute/path
  try: sbx --cloud create --help
```

- **`sudo chown agent:agent`**. "The root directory of a newly created volume is owned by `root`." (from the docs) The agent runs as `agent`, and `exec` has no `--user`, so `sudo` is how you fix the owner.

Three rules follow from the snapshot model:

1. Data is saved **when the sandbox exits**. A crash in the middle of a run doesn't save what the run wrote.
2. With two sandboxes on one volume, the **last one to exit wins**, and the other's writes are lost.
3. A volume-backed sandbox **can't be stopped**, and its `--on-timeout` must be `delete`. It ends by being removed, which saves the snapshot.

The other volume commands:

| Command | What it does |
| --- | --- |
| `sbx --cloud volume ls` | Lists volumes. `--json`, and `-q` for names only |
| `sbx --cloud volume inspect NAME` | Shows one volume. The alias is `get` |
| `sbx --cloud volume rm NAME` | Deletes one. "Volumes attached to active sandboxes cannot be deleted; detach them first by stopping or deleting the sandbox(es) that mount the volume." (from the help). `-f` skips the prompt |

## Templates, images and kits

### Templates

A **template** is a saved sandbox you can create others from. Cloud templates live in their own store: "A local template is not available to `sbx --cloud` until you transfer it." (from the docs)

```console
$ sbx --cloud template save cloud-project cloud-template
$ sbx --cloud create --name cloud-copy --template cloud-template
```

(from the docs)

`template save SANDBOX TAG` takes a running sandbox and a name. It's slow, and the CLI says so before it starts:

```console runnable
$ sbx --cloud template save cloud-project cloud-template --capture-mode all
Cloud template snapshot/load can take several minutes and produce multi-GB artifacts.
See https://docs.docker.com/ai/sandboxes/ for the snapshot/load model.
error: Not authenticated to Docker
  try: sbx login
```

`--capture-mode` picks what's saved. From the help:

| Mode | What it captures | Trade-off |
| --- | --- | --- |
| `disk` (default) | The filesystem only | "cold-boot from a standard OCI image, faster load" |
| `all` | "memory + disk + microVM checkpoint" | "sub-second TTI on resume, slower load" |

**TTI** is time to interactive. With `all`, a new sandbox resumes from the saved memory instead of booting. `-d, --description` stores a note with the template. The sandbox keeps running after the save.

A template holds everything in the filesystem, credentials included: "Snapshots include credentials written to the sandbox filesystem. Remove those credentials before saving a template. Managed cloud secrets stay in the secret store." (from the docs)

The template decides the size, so an agent, `--cpus` and `--memory` don't go with `--template`. The other template commands are `ls`, `inspect`, `load` and `rm`.

### An image instead of a template

```console runnable
$ sbx --cloud create --name tools --image-ref ubuntu:24.04 --cpus 2 --memory 4g
```

`--image-ref` launches any OCI image. It needs both `--cpus` and `--memory`, and it can't go with `--template`.

### Kits

Cloud sandboxes take kits as well: a sandbox kit in place of the agent, or mixins with `--kit`. From the docs:

```console
$ sbx --cloud create --name cloud-tools claude \
    --kit docker.io/<NAMESPACE>/company-cli:1.0.0 \
    --kit-arg company-cli.version=1.2
```

- **`--kit`** adds a mixin. It "must be a mixin; directory, ZIP, git, or OCI" (from the help), and you can repeat it.
- **`--kit-arg company-cli.version=1.2`** passes an argument the kit declares. "The `company-cli` prefix targets the kit by its repository name." (from the docs) Without a prefix, `name=value` goes to every kit.
- **`--kit-args-file FILE`** reads `name=value` lines. `--kit-arg` wins over the file.

"Built-in agents such as `claude` require v2 mixins." (from the docs) A local kit directory like `./my-mixin/` works too, as in the help's example `sbx --cloud create --name my-project claude --kit ./my-mixin/`. A mixin with build content is baked into a template first, so that launch always creates a new sandbox: "A launch that bakes a kit template (a sandbox kit or a mixin with build content) always creates fresh." (from the help)

Before you move a local kit to the cloud, set up its credentials in the cloud secret store, which is the next section.

```quiz
id: cloud-volume
question: "Two cloud sandboxes, `a` and `b`, mount the volume `cache`. `a` writes a file and exits. Then `b`, which never saw that file, exits. What does `cache` hold?"
options:
  - text: "`b`'s snapshot: the last sandbox to exit wins, and `a`'s file is gone"
    correct: true
  - text: "Both sandboxes' files, merged"
    why: "Volumes aren't synced or merged. Each exit saves a whole snapshot."
  - text: "`a`'s file, because it was written first"
    why: "Order of writes doesn't matter. Order of exits does."
  - text: "Nothing: sandboxes on a shared volume can't exit until the other detaches"
    why: "Nothing stops them. That's why the help warns about it."
explain: "A volume is saved as a snapshot when a sandbox exits. With concurrent mounts, the last exit overwrites the others. Give each sandbox its own volume, or make sure only one writes."
```

## Credentials

### Three separate stores

The docs list them:

- "`sbx secret` manages secrets for local sandboxes"
- "`sbx --cloud secret` manages secrets for cloud sandboxes created by the CLI"
- "Docker Agentic Platform manages its own secret names through its web interface"

"A credential created through one interface isn't available through the others." (from the docs) A key you stored for local Claude Code, or saved in the Console, has to be stored again with `sbx --cloud secret` for a CLI cloud sandbox.

The proxy works as it does locally. The value stays outside the sandbox, and the cloud proxy adds it to requests for the service. "Credentials configured with `sbx --cloud secret` stay in the cloud secret store, outside the sandbox filesystem." (from the docs)

### Which command for which agent

| Agent or provider | Recommended command | Authentication |
| --- | --- | --- |
| Claude Code | `sbx --cloud secret set anthropic` | Prompts for an Anthropic API key |
| Codex with OpenAI OAuth | `sbx --cloud secret set openai --oauth` | Opens the OpenAI OAuth flow and stores the resulting credential at account scope |
| Service API key | `sbx --cloud secret set <service>` | Prompts for an API key or token |

(from the docs)

The services and what the cloud store accepts for each:

| Service | Cloud secret authentication |
| --- | --- |
| `anthropic` | API key |
| `cursor` | API key |
| `droid` | API key; cloud-managed OAuth is not supported |
| `github` | Token |
| `google` | API key |
| `groq` | API key |
| `mistral` | API key |
| `nebius` | API key |
| `openai` | API key or OAuth |
| `openrouter` | Use a custom secret |
| `xai` | API key |

(from the docs)

The CLI has its own list, which it prints when you name a service it doesn't know:

```console runnable
$ sbx --cloud secret set nosuchservice
error: unknown service "nosuchservice"; known services: anthropic, aws, cursor, droid, github, google, groq, mistral, nebius, openai, xai
  try: sbx --cloud secret set --help
```

That's the table without `openrouter`, which needs a custom secret, plus `aws`, which the docs don't list for the cloud. The local list in `sbx secret set --help` is longer: "anthropic, copilot, cursor, devin, droid, github, google, groq, mistral, nebius, openai, openrouter, xai".

### OAuth

`--oauth` runs a browser sign-in and stores the tokens in the cloud. The docs mention OpenAI only. The help of sbx 0.46.0 says more: "With --cloud: openai or anthropic, stored only in the cloud (never the local secrets-engine)". Either way, OAuth is **account-scoped only**:

```console runnable
$ sbx --cloud secret set openai --oauth --sandbox cloud-project
error: --oauth with --cloud is account-scoped only; do not set a sandbox scope
  try: sbx --cloud secret set --help
```

### Scope

"Credentials use account scope by default. An account-scoped credential is available to cloud sandboxes in the Docker account" (from the docs):

```console
$ sbx --cloud secret set github
$ sbx --cloud secret set openai --sandbox cloud-project
```

- **Account scope** is the cloud's version of "global": every cloud sandbox on your account.
- **`--sandbox NAME`** stores it for one sandbox. "A sandbox-scoped secret takes precedence over an account-scoped secret for the same service. Set it before creating the sandbox so the CLI can include it when the sandbox starts." (from the docs)

For scripts, pipe the value in, as locally: `echo "$ANTHROPIC_API_KEY" | sbx --cloud secret set anthropic`.

### What the cloud store doesn't take

Two local features are missing. **Registry credentials** are refused outright:

```console runnable
$ sbx --cloud secret set --registry ghcr.io --password-stdin
error: --registry is not supported with --cloud (local-only feature)
  try: sbx --cloud secret set --help
```

**Dynamic sources**, `--ref` and `--command`, aren't supported either: "The cloud secret commands don't support registry credentials or dynamic `--ref` and `--command` resolvers." (from the docs) sbx 0.46.0 doesn't refuse them, though. It asks for a value as if you hadn't passed them:

```console runnable
$ echo tok | sbx --cloud secret set github --command "gh auth token"
Enter secret: error: Not authenticated to Docker
  try: sbx login
```

So don't rely on them. To resolve a command or a vault reference **once** and upload the result, use an environment file with `snapshot: true`. That's later in this lesson.

### Custom secrets

For an API that isn't a built-in service:

```console runnable
$ sbx --cloud secret set-custom --name project-api \
    --host api.example.com --env PROJECT_API_TOKEN
```

(from the docs)

The command prompts for the value. It works differently from a local custom secret:

- **Locally**, the sandbox gets a placeholder in the variable, and the proxy swaps the placeholder for the secret wherever it appears in a request to the host.
- **In the cloud**, the sandbox still gets a placeholder in `PROJECT_API_TOKEN`, but the proxy sets a **header** on every request to the host, whatever the request contains: "The cloud proxy sets `Authorization: Bearer <secret>` on requests to `api.example.com`. Unlike local custom secrets, cloud injection sets the header based on the destination host without requiring a matching placeholder in the request." (from the docs)

The flags that shape the header, from the help:

```text
      --format string        How the value fills the header, with one %s; default "Bearer %s" when --header is omitted (with --cloud)
      --header string        HTTP header the proxy sets to the secret on requests to --host; default Authorization (with --cloud)
      --name string          Secret name; default derived from the first --host (with --cloud)
```

| Flags | Header on requests to the host |
| --- | --- |
| (none) | `Authorization: Bearer <secret>` |
| `--header X-Api-Key` | `X-Api-Key: <secret>` |
| `--header X-Api-Key --format 'Token %s'` | `X-Api-Key: Token <secret>` |
| `--header Authorization --format 'Bearer %s'` | `Authorization: Bearer <secret>` |

"When you specify a header, the default value is the raw secret." (from the docs) Without `--name`, the name comes from the first host. The help's example removes `api.example.com`'s secret as `api-example-com`.

**Hosts** are stricter than locally. "Each `--host` must be an exact DNS name without a scheme, port, or path. Repeat the flag for multiple hosts. IP addresses and wildcards aren't supported." (from the docs) The CLI checks all of that before it needs an account:

```console runnable
$ sbx --cloud secret set-custom --name p --host "*.example.com" --env X --token abc
error: wildcard host "*.example.com" is not supported with --cloud yet; name each exact host with a separate --host
  try: sbx --cloud secret set-custom --help
$ sbx --cloud secret set-custom --name p --host 10.0.0.1 --env X --token abc
error: IP address host "10.0.0.1" is not supported with --cloud yet; use the DNS name
  try: sbx --cloud secret set-custom --help
$ sbx --cloud secret set-custom --name p --host https://api.example.com --env X --token abc
error: --host "https://api.example.com" must be a bare host name without scheme, port or path
  try: sbx --cloud secret set-custom --help
$ sbx --cloud secret set-custom --name p --host api.example.com:8443 --env X --token abc
error: --host "api.example.com:8443" must be a bare host name without scheme, port or path
  try: sbx --cloud secret set-custom --help
```

A custom name can't be a service name: "A custom secret name can't match a built-in service name." (from the docs)

```console runnable
$ sbx --cloud secret set-custom --name anthropic --host api.example.com --token abc
error: secret name "anthropic" belongs to the managed anthropic integration; choose another --name
  try: sbx --cloud secret set-custom --help
```

`--token abc` in these examples only gets the check to run without a prompt. It puts the secret in your shell history, so don't use it for a real one.

### List and remove

```console runnable
$ sbx --cloud secret ls
$ sbx --cloud secret rm github
$ sbx --cloud secret rm openai --sandbox cloud-project
$ sbx --cloud secret rm project-api
$ sbx --cloud secret rm --host api.example.com
```

(from the docs)

`ls` shows names and scopes, never values. `rm` takes a service, a custom secret's name, or `--host` for the custom secret that serves a host. It asks first, and `--force` skips the question. Bulk removal is refused, as for sandboxes:

```console runnable
$ sbx --cloud secret rm --all
error: bulk cloud secret deletion is intentionally disabled; remove secrets individually with `sbx --cloud secret rm <service>`
  try: sbx --cloud secret ls
```

### Credentials inside the sandbox

An agent can also sign in from inside the sandbox, for example with Claude Code's `/login`. Then the credentials are ordinary files in the sandbox: "Those files can be included in templates and `sbx move` snapshots. If you signed in inside an agent, follow the provider's sign-out guidance and remove those credentials before capturing or moving the sandbox." (from the docs) Secrets from the store never have this problem.

```quiz
id: cloud-custom-secret
question: "A cloud sandbox must call `api.corp.example.com` and `files.corp.example.com` with the header `X-Api-Key: <key>`. Which command stores the key?"
options:
  - text: "`sbx --cloud secret set-custom --name corp-api --host api.corp.example.com --host files.corp.example.com --header X-Api-Key --env CORP_TOKEN`"
    correct: true
  - text: "`sbx --cloud secret set-custom --name corp-api --host '*.corp.example.com' --header X-Api-Key --env CORP_TOKEN`"
    why: "Cloud custom secrets take exact DNS names only. The CLI refuses the wildcard."
  - text: "`sbx --cloud secret set-custom --name corp-api --host api.corp.example.com --host files.corp.example.com --env CORP_TOKEN`"
    why: "Without `--header`, the cloud proxy sets `Authorization: Bearer <key>`."
  - text: "`sbx --cloud secret set-custom --name corp-api --host https://api.corp.example.com --header X-Api-Key --env CORP_TOKEN`"
    why: "A host has no scheme, port or path. The CLI refuses it."
explain: "Repeat `--host` for each exact name. With `--header`, the value is the raw secret unless you add `--format`."
```

## Network policy

Cloud sandboxes have their own policy store, and it covers the network only. "Local policy configuration isn't copied to cloud sandboxes." (from the docs)

### Two scopes

- **Account policy**: "Your account policy supplies the default for cloud sandboxes you create in the Docker account." (from the docs)
- **Sandbox policy**: "A sandbox policy adds rules for one cloud sandbox." (from the docs)

"Matching deny rules take precedence over allow rules across the applicable policies." (from the docs) A new sandbox gets the account policy, the rules on its `create` command, and "network access declared by the agent or kit" (from the docs).

### Set the default: `init`

```console runnable
$ sbx --cloud policy init deny-all
$ sbx --cloud policy init balanced
$ sbx --cloud policy init deny-all --sandbox cloud-project
```

The three presets are the local ones:

| Preset | Default | Rules it adds |
| --- | --- | --- |
| `allow-all` | allow | none |
| `balanced` | deny | "allow rules for common development services" (from the docs) |
| `deny-all` | deny | none |

From the help: "There is no one-time setup: init sets the default mode for the account, or for one sandbox with --sandbox, keeps the existing allow and deny rules, and can be run again." Running `init` again changes the default and **keeps** your rules. To start clean, `reset` first. "A deny-all default still permits destinations allowed by applicable sandbox or agent-kit rules." (from the docs) The CLI checks the name:

```console runnable
$ sbx --cloud policy init open
error: invalid policy "open": must be one of "allow-all", "balanced", or "deny-all"
  try: sbx --cloud policy init --help
```

The Console, at the end of this lesson, has a preset called **Open** that allows any host. In the CLI, that's `allow-all`.

### Allow and deny

```console runnable
$ sbx --cloud policy allow network api.github.com:443
$ sbx --cloud policy allow network api.anthropic.com:443 --sandbox cloud-project
$ sbx --cloud policy deny network example.com
```

(from the docs)

Without `--sandbox`, a rule goes on the account policy. The patterns are the local ones. From the help of `allow network`: "exact domains (example.com), wildcard subdomains (*.example.com), multi-label wildcards (**.example.com), single-character globs (api?.example.com), character classes (api[12].example.com, api[!1].example.com), and optional port suffixes (example.com:443)", plus IPs and CIDR prefixes. A bare `*` is refused:

```console runnable
$ sbx --cloud policy allow network '*'
error: invalid network pattern "*": use "**" to match all hosts, or "*.example.com" for wildcard subdomains
  try: sbx --cloud policy allow network --help
```

Three local features don't exist in the cloud: "HTTP method and path restrictions, `--protocol`, and local governance profiles aren't supported." (from the docs)

```console runnable
$ sbx --cloud policy allow network registry.npmjs.org:443 --protocol tcp
error: --protocol is not supported with cloud policy
  try: sbx --cloud policy allow network --help
$ sbx --cloud policy allow network api.github.com --method GET --path '/repos/**'
error: HTTP policy rules are not enabled (feature.l7-http-policy)
  try: sbx --cloud policy allow network --help
```

The second error depends on your local settings. The lab's `sbx` has HTTP rules turned off, so it fails at that check. On a machine where `feature.l7-http-policy` is on, the same command stops at the cloud check: `error: HTTP rules are not supported for cloud policy; --method/--path apply to local policy only`. Either way, a cloud rule is a host, an address or a range, with an optional port, and nothing more.

You can also add rules for one sandbox as you create it. `--allow-network` and `--deny-network` can be repeated:

```console runnable
$ sbx --cloud create --name cloud-project \
    --allow-network api.github.com:443 \
    --deny-network example.com claude
```

(from the docs)

### Inspect and verify

```console runnable
$ sbx --cloud policy ls
$ sbx --cloud policy ls cloud-project
$ sbx --cloud exec cloud-project curl -I https://api.github.com
$ sbx --cloud policy log cloud-project
```

(from the docs)

The sandbox view of `ls` "shows its policy document, or your account default when the sandbox has no policy document. It does not show the complete combination of applicable rules." (from the docs) So `ls` isn't proof. Try the connection, then read the decision in `policy log`. "These records describe cloud network policy decisions. They aren't Docker AI Governance organization audit logs." (from the docs)

### Remove and reset

```console runnable
$ sbx --cloud policy rm network --resource api.github.com:443
$ sbx --cloud policy rm network --sandbox cloud-project --resource api.anthropic.com:443
$ sbx --cloud policy reset
```

"Cloud rules have no IDs: --resource removes the pattern from both the allow and deny lists, and the output names each list it was removed from." (from the help) `reset` deletes the account's custom policy, asks first, and "Afterwards the default the server now stores is printed." (from the help) "Sandbox-specific policies remain in place and can still grant access. Inspect those policies separately." (from the docs)

## MCP servers

Cloud sandboxes don't use your local MCP servers. "Cloud sandboxes don't use servers registered in the local MCP store with `sbx mcp add`." (from the docs) You connect servers in the Agentic Platform Console, under **MCP**, with the same Docker account, and then load one into a running sandbox:

```console runnable
$ sbx --cloud mcp load <server-name> --sandbox cloud-project
```

From the help: "There is no local registration: the cloud gateway resolves the server name itself, and the sandbox may be given by name or sbx_ ID. Connected agents see the new server's tools immediately." `--sandbox` is required:

```console runnable
$ sbx --cloud mcp load notion
error: required flag(s) "sandbox" not set
  try: sbx --cloud mcp load --help
```

To choose servers at creation instead, use `--static-mcp`: "Cloud sandboxes resolve names on the cloud MCP gateway." (from the help) For example, `--static-mcp notion,atlassian`. The set is fixed at creation.

`mcp ls` reads what the gateways report:

```console runnable
$ sbx --cloud mcp ls
$ sbx --cloud mcp ls cloud-project
```

"This is not a complete inventory of configured servers: unused configurations and gateways that do not report server names are absent, including with --quiet." (from the help) The account listing leaves out servers a gateway skipped. The sandbox view includes them, with the gateway's state and host.

## Environment files in the cloud

An `sbxenv.yaml`, from the Configuring sandboxes lesson, can describe a cloud sandbox too. The docs' example:

```yaml
schemaVersion: "1"
name: cloud-project
agent: shell

env:
  PROJECT_NAME: example

sandboxOptions:
  cpus: 2
  memory: 4g
```

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
$ sbx --cloud env run --detached ./cloud.sbxenv.yaml
$ sbx --cloud env exec ./cloud.sbxenv.yaml -- printenv PROJECT_NAME
$ sbx --cloud env rm ./cloud.sbxenv.yaml
```

(from the docs)

"Cloud environments support agents and kits, environment variables, CPU and memory limits, credentials for supported providers, and host lifecycle commands." (from the docs) Lifecycle commands still run on **your machine**, with your privileges.

What they reject: "Remove `workspace`, `additionalWorkspaces`, clone options, `ports`, `registries`, and MCP server definitions from a local file before using it in cloud mode. Cloud environments also reject local sandbox options such as GPU, USB, display, shared skills, templates, and governance profiles. These checks run before host commands or provisioning." (from the docs)

### A local file, converted

Those checks run before sign-in, so the lab can show them. Here's a local environment file with one of each problem:

```yaml
schemaVersion: "1"
name: web.project
agent: shell
workspace: .
ports:
  - sandbox: 8080
    host: 8080
env:
  PROJECT_NAME: example
secrets:
  github:
    command: gh auth token
mcp:
  servers:
    - name: notes
      url: https://mcp.example.com/mcp
sandboxOptions:
  cpus: 3
  memory: 6g
```

Plan it for the cloud, fix what the error names, and plan again. The errors come one at a time, in this order:

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
error: workspace is not supported by sbx --cloud env; remove 'workspace:' from /w/cloud.sbxenv.yaml: a cloud sandbox cannot mount a host directory, so clone the project inside the sandbox from a kit instead
  try: sbx --cloud env --help
```

Remove `workspace:`. The files arrive another way: `sbx --cloud cp`, or a clone inside the sandbox.

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
error: ports (host bindings) is not supported by sbx --cloud env
  try: sbx --cloud env --help
```

Remove `ports:`. Publish the port with `sbx --cloud ports` after creation. "Kits can publish TCP ports through cloud endpoints." (from the help)

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
error: mcp.servers is not supported by sbx --cloud env
  try: sbx --cloud env --help
```

Remove `mcp:`. Connect the server in the Console and use `sbx --cloud mcp load`.

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
error: secrets.github source is not supported by cloud env; use value, or set snapshot: true on ref/command for creation-time resolution
  try: sbx --cloud env --help
```

A `command:` secret runs whenever the value is needed, and a cloud sandbox can't call back to your machine to run it. Add `snapshot: true`:

```yaml
secrets:
  github:
    command: gh auth token
    snapshot: true
```

From the docs: "The command runs on the host after plan approval. The resolved value is stored as a literal secret and doesn't refresh. Recreate the environment to rotate it. Snapshots also work with local environments. A snapshot can't set `refresh` or `noVerify`." A `value:` works too, but then the secret is in the file.

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
error: --name "web.project": invalid sandbox name: cloud sandbox names cannot contain periods
  try: sbx --cloud env --help
```

Rename it to `web-project`.

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
error: sandboxOptions: 3 vCPU / 6144 MiB is not a billable sandbox shape; use one of: micro (1 vCPU / 2048 MiB), small (2 vCPU / 4096 MiB), medium (4 vCPU / 8192 MiB), large (8 vCPU / 16384 MiB), xl (16 vCPU / 32768 MiB)
  try: sbx --cloud env --help
```

The local sandbox had 3 CPUs and 6 GiB. The smallest shape with at least that much is `medium`, 4 CPUs and 8 GiB:

```yaml
sandboxOptions:
  cpus: 4
  memory: 8g
```

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
error: Not authenticated to Docker
  try: sbx login
```

That's as far as the lab goes. Every check that runs before sign-in passed. The file now reads:

```yaml
schemaVersion: "1"
name: web-project
agent: shell
env:
  PROJECT_NAME: example
secrets:
  github:
    command: gh auth token
    snapshot: true
sandboxOptions:
  cpus: 4
  memory: 8g
```

Three more results from the lab. `cpus: 8` alone passes, because the CLI picks the matching memory. `cpus: 4` with `memory: 4g` fails with `4 vCPU / 4096 MiB is not a billable sandbox shape`. And a snapshot with a refresh fails before any of this:

```console runnable
$ sbx --cloud env plan ./cloud.sbxenv.yaml
error: invalid /w/cloud.sbxenv.yaml: secret "github": snapshot cannot be combined with refresh
  try: sbx --cloud env --help
```

### State, retries and credentials

The rest of the cloud rules come from `sbx --cloud env --help`:

- **Credential order.** "sandbox-scoped secrets override account defaults, and secrets declared in the file override both. The plan shows inherited credentials. Removal deletes only secrets provisioned by this environment."
- **Changes.** "Bindings and secrets are provisioned at creation; editing them requires recreating the sandbox." `env` changes apply to new sessions: "rejoining a live agent keeps that process's existing environment."
- **Where state lives.** "State belongs to this machine, the selected cloud endpoint, Docker identity and ordered environment files. Use the same target and files for subsequent commands."
- **Tokens.** "DOCKER_ACCESS_TOKEN uses a token-specific state scope: changing the token starts with separate state. Use sbx login for state that survives token refresh."
- **Interrupted creation.** "If creation is interrupted, retry the same command and declaration within 23 hours."
- **Lifecycle commands** "inherit the cloud endpoint and expose SBX_SANDBOX_ID after creation", so a `postCreate` script on your machine can run `sbx --cloud exec "$SBX_SANDBOX_ID" …`.

## Move a sandbox between local and cloud

`sbx move` copies a sandbox's filesystem to the other side:

```console runnable
$ sbx move local-project --to cloud
$ sbx move cloud-project --to local --name local-copy
```

(from the docs)

"The `move` command spans both backends, so don't add the global `--cloud` flag." (from the docs) With `--cloud`, sbx 0.46.0 looks the source up in the cloud, whatever `--to` says.

What it does, from the docs:

1. "Captures the source sandbox filesystem as a template image"
2. "Transfers the image across the local and cloud boundary"
3. "Creates a destination sandbox from the image"

It's a copy, not a live migration. "Running processes and in-memory state do not travel. The destination sandbox gets a new ID" (from the help), and "Neither direction deletes the source." (from the help) Remove the source yourself once the destination works.

### What happens to the source

| Direction | Source |
| --- | --- |
| Local to cloud | Stopped while it's captured. Restart it with `sbx run --name <name>`. |
| Cloud to local | Asked to stop after the destination exists. "This is a best-effort operation, so the cloud source can remain running if it can't be stopped." (from the docs) A cloud source with no agent is left running. |

### What travels and what doesn't

| Item | Local to cloud | Cloud to local |
| --- | --- | --- |
| Files in the sandbox's filesystem | Yes | Yes |
| Workspace and other host mounts | No: the CLI warns and asks, and `--force` skips the question | No host workspace is created. Copy files out with `sbx cp` |
| Secrets from `sbx secret` or `sbx --cloud secret` | No: the destination uses its own store | No |
| Credentials saved in files by an agent's sign-in | Yes | Yes |
| Environment variables | Yes: "A local sandbox's environment is part of its image" (from the help) | No |
| Cloud volumes | n/a | No |
| Network policy | No: cloud policy applies. HTTP rules make the CLI warn and ask | No: "starts with the host's default policy" (from the help) |
| Published TCP ports | Republished under new cloud URLs. Refused ports are skipped with a warning | Saved and bound on loopback while it runs. Host ports can change on restart |
| CPU and memory | Rounded **up** to a cloud shape. None recorded: cloud defaults with a warning. Above `xl`: the move stops | Local defaults |

There are no `--cpus` or `--memory` flags on `move`. And "A cloud port published with an explicit host binding stops a move to local." (from the help)

### Platform and disk

"The snapshot retains the source sandbox's platform." (from the docs) `move` doesn't convert between `linux/amd64` and `linux/arm64`. For a cloud sandbox you'll bring home, create it with `--platform` set to your machine's. "The CLI checks compatibility before transferring the snapshot." (from the docs)

Moving to local needs room: "Layer reuse during download can require up to 32 GiB of temporary host disk space in addition to the local runtime's image storage." (from the docs) If staging runs out of space, the help says "the move falls back to the export stream".

### Expiration of the destination

A cloud destination expires like any cloud sandbox, "even if the local source had none" (from the docs):

```console
$ sbx move local-project --to cloud --ttl 2h --on-timeout stop
```

(from the docs)

- **`--ttl`** is from 15 seconds to 24 hours. Without it, the server's default applies, "typically 1h" (from the help).
- **`--on-timeout`** is `stop` or `delete`. Without it, the move asks for `stop` when the sandbox supports it, and gets the server's `delete` otherwise. "An explicit request fails if stopping is unavailable." (from the docs)
- **`--name`** sets the name. By default it's "'moved-' + the source name; a cloud destination always adds a short unique suffix, a local one only when that name is already taken" (from the help).

The CLI checks these before it needs an account:

```console runnable
$ sbx move cloud-project --to mars
error: unknown --to value "mars" (expected 'local' or 'cloud')
  try: sbx move --help
$ sbx move cloud-project --to cloud --ttl 5s
error: --ttl must be between 15s and 24h (got 5s); omit --ttl for the server default
  try: sbx move --help
$ sbx move cloud-project --to local --ttl 1h
error: --ttl only applies to '--to cloud' (local sandboxes are not TTL-managed)
  try: sbx move --help
$ sbx move cloud-project
error: required flag(s) "to" not set
  try: sbx move --help
```

After a move, the docs say to check both sides: `sbx ls` and `sbx --cloud ls`. Then check the destination's files, credentials, ports and volumes before you remove the source.

```quiz
id: cloud-move
question: "You move a local sandbox to the cloud with `sbx move api --to cloud`. The local sandbox had a workspace, a GitHub token from `sbx secret set github`, and 3 CPUs. What does the cloud copy have?"
options:
  - text: "Only what's in its own filesystem, no GitHub token unless the cloud store has one, and 4 CPUs"
    correct: true
  - text: "The workspace files, the token and 3 CPUs"
    why: "Workspace files are a host mount and don't travel. Secrets don't either. And 3 CPUs isn't a cloud shape."
  - text: "Everything, because `move` is a live migration"
    why: "\"Running processes and in-memory state do not travel.\" (from the help) Only the filesystem goes."
  - text: "The token only: secrets follow the sandbox"
    why: "The destination uses its own secret store."
explain: "A move copies the sandbox's filesystem, rounds sizes up to a cloud shape, and leaves host mounts and managed secrets behind. Set the cloud secret before you move, and copy the workspace in with `sbx --cloud cp`."
```

## A known limitation: `docker exec` inside a cloud sandbox

A cloud sandbox can run Docker inside, like a local one, but the docs list a bug: "When running Docker inside a cloud sandbox, `docker exec` can access the sandbox VM filesystem instead of the target container's filesystem. This also affects `docker compose exec` and Docker healthchecks, which use the same execution path." (from the docs)

This matters in three ways:

- A command can fail because the files it needs aren't there. Or it can **succeed on the wrong files**: "A successful exit status doesn't confirm that the command used the target container's filesystem." (from the docs)
- **Healthchecks** run through the same path, so they can report the wrong result. A Compose service with `depends_on: condition: service_healthy` can wait forever.
- A container's **main process**, started by `docker run`, is fine.

The workaround in the docs: "Where your workflow supports it, run setup or readiness checks as a container's main command." For example, run a migration as its own `docker run --rm` container instead of `docker exec` into the app, and wait for readiness from a container that polls the service.

## The Docker Agentic Platform Console

The Console is the web side of the same service, at `agentic-platform.docker.com`. "Your agent keeps working when you close the Console, disconnect your computer, or put it to sleep." (from the docs) It's experimental too. The lab can't open it, so this section follows the docs.

### Subscribe and pay

One subscription covers every way in: "To use Docker Agentic Platform or run cloud sandboxes through the CLI, API, or SDKs, activate a Docker Agentic Platform pay-as-you-go subscription." (from the docs)

- **Whose account.** "Subscribe using your personal Docker account. You can use this account even if you belong to an organization." (from the docs) It's billed apart from any other Docker subscription.
- **How to subscribe.** Sign in to the Console. An account without access is sent to Docker Billing to check out. Then come back to the Console.
- **What you pay for.** "Cloud sandboxes use pay-as-you-go compute with no recurring subscription fee. Docker meters compute in seconds, based on sandbox runtime and the CPU and memory configuration. Your model provider bills inference separately." (from the docs) A bigger shape costs more per second, and a stopped sandbox costs nothing for compute.
- **When.** "Billing is monthly, on the day you subscribed. Your invoice reflects usage accrued during the previous billing period." (from the docs)
- **Where to look.** **Usage & billing** in the Console shows pricing, usage and credits. "Compute credits offset eligible cloud compute usage; they don't cover model-provider charges." (from the docs)
- **Access problems.** "confirm that checkout completed and that you're using the account with the active subscription" (from the docs). The plan is in Docker Home under **Billing** > **Active subscriptions** > **Docker Agentic Platform**. `sbx --cloud diagnose` checks the same thing from the CLI as **Cloud entitlement**.

### Start a sandbox

1. Open the Console and select **New**.
2. Choose a kit.
3. Add any credentials the launcher asks for.
4. Review the options, including network policies.
5. Select **Run**. A missing required credential opens its input.

(from the docs)

The launcher's options:

| Option | What to choose |
| --- | --- |
| Agent credentials | Add the API keys or tokens your kit needs. Saved credentials are reused by default; deselect optional credentials you don't want to include. |
| GitHub token | Provide a token for Copilot or for cloning private repositories and pushing changes. Copilot uses the same token for both. Repository access is optional for other agents. |
| Network policies | Review the hosts and services the sandbox can reach. |
| MCP tools | Choose the servers your agent can use and authorize them if prompted. |
| Compute and platform | Choose CPU and memory resources. Under **Platform**, use **auto** or a platform supported by the kit's image. |
| Timer | Under **Run for**, choose 1 to 24 hours. Under **When the time is up**, choose **Stop**, **Delete**, or **Restart** if offered. |

(from the docs)

"After launch, you can't change the selected credentials, tools, network policies, or compute size." (from the docs) That's the same rule as `--new` in the CLI: settings belong to creation.

### Work in a sandbox

- **Platform.** **auto** "uses the platform provided by the kit's image". "An explicit platform choice requires the image to support that platform; otherwise, creation fails." (from the docs)
- **Files.** "Each sandbox starts with a fresh filesystem." Nothing syncs with your computer. "Commit and push any work you want to keep before deleting the sandbox." (from the docs)
- **The Sandboxes page** lists each sandbox's "name, type, status, hourly rate, expiration, and age" (from the docs).
- **Tabs.** The **+** button opens another shell in the same sandbox. The agent keeps its own tab.
- **Images.** In Claude Code, you can paste or drop an image onto the terminal to attach it to the prompt.
- **Connect.** The **Connect** panel shows SSH options: the `sbx` CLI, or a connect script with a public key you manage under **Settings**.
- **Ports.** Under **Connect via a Port**, enter a port and select **Open Port** to get a public URL. "Port 2222 is reserved for SSH and can't be published through this control." (from the docs)

### Pause, resume, delete, and the timer

The Console says **pause** where the CLI says stop:

- "Pause a running sandbox to stop it without deleting its files."
- "Resume a paused sandbox to continue working with it. Resuming starts a fresh timer with the original duration."
- "When a sandbox stops, all processes inside it stop too, including background processes."

(from the docs)

When the timer ends, **Stop** stops the sandbox, **Delete** deletes it with its files, and **Restart**, where it's offered, restarts it.

### Quotas

"The following default quotas apply across your cloud sandbox account, whether resources are created through the Console, CLI, or API" (from the docs):

| Resource | Default limit |
| --- | ---: |
| Concurrent sandboxes | 10 |
| Stored sandboxes | 50 |
| Volumes | 100 |
| Secrets | 100 |
| Images being prepared at the same time | 3 |

(from the docs)

**Concurrent** means running. **Stored** means existing, running or not. That makes the fix depend on the error:

- "Stopping an ordinary sandbox releases its concurrency slot, but the sandbox still counts toward stored usage." (from the docs)
- "If it reports a sandbox storage limit, delete a sandbox; stopping it doesn't free a stored-sandbox slot." (from the docs)
- "An always-on sandbox retains its concurrency reservation while stopped." (from the docs)

Your account can have other limits. The docs say to confirm them with Docker before you plan around one.

### Kits

"A kit defines a sandbox's base image, agent, setup, network rules, and the credentials it can use." (from the docs) The **Kits** page lists kits curated by Docker: Claude Code, Codex, Antigravity, Hermes and the Shell kit. A badge shows whether each is a v2 or a v3 kit.

- **Public only.** "Launching a kit from the Console requires both the kit and its base image to be public. To run a kit from a private Docker Hub repository, use the Docker Sandboxes CLI." (from the docs)
- **By reference.** Under **New**, **add a public kit** takes a reference like `myorg/my-kit:1.0`, and you can leave out `docker.io/`. It must be a sandbox kit: "You can't launch a sandbox from a container image reference or a mixin kit." (from the docs) The Console doesn't combine kits.
- **Size.** "Custom kits can contain up to 64 MiB of registry content, measured as the total size of the config blob and compressed layers declared in the kit manifest. The kit's file payload must also fit within 256 MiB when loaded for launch." (from the docs) Past that, the launcher says "That kit is larger than this platform accepts". The docs' advice: check the reference is a kit and not an image, and put large dependencies in the base image.

### Secrets

The Console's names aren't the CLI's. They're the variable names:

| Service | Secret ID | Used by |
| --- | --- | --- |
| Anthropic | `ANTHROPIC_API_KEY` | Claude Code, OpenCode, and Hermes with Anthropic models |
| OpenAI | `OPENAI_API_KEY` | Codex, OpenCode, and Hermes with OpenAI models |
| Google | `GEMINI_API_KEY` | Gemini CLI, Antigravity, and OpenCode with Google models |
| Groq | `GROQ_API_KEY` | OpenCode with Groq models |
| xAI | `XAI_API_KEY` | OpenCode with xAI models |
| GitHub | `GITHUB_TOKEN` | Copilot and kits that support GitHub access |

(from the docs)

The launcher includes the saved ones the kit supports. **Custom** secrets work like the CLI's: hosts, a header, a format such as `Bearer %s`, an optional variable name, and a placeholder the sandbox sees. "To edit a custom secret, enter its value again; saved values can't be retrieved." (from the docs)

### Network policies

There are two kinds:

- **Kit policies** are the kit's own rules. They're read-only and always apply.
- **User policies** are the ones you pick in the launcher: the read-only presets **Open** (any host) and **Balanced** (a curated list), or your own.

Policies marked **Always applied** are selected by default and can't be deselected. The launcher remembers your last choices in the same browser.

How they combine: "Allow rules from all applicable user policies and the kit are combined. A destination allowed by any of these rules is permitted unless an explicit deny rule blocks it. Deny rules take precedence over allow rules." (from the docs) So **Open** plus **Balanced** is still Open. Balanced's list doesn't narrow anything, since Open's `**` already allows every host.

The rule behind that: "If the combined allow list contains any rules, destinations outside that list are blocked. This default behavior isn't an explicit deny rule: adding an allow rule in another policy permits the matching destinations. If the combined allow list is empty or absent, the sandbox can reach any destination except those blocked by deny rules." (from the docs)

The patterns:

| Pattern | Example | Matches |
| --- | --- | --- |
| Exact hostname | `example.com` | `example.com` only, not subdomains |
| Single-level wildcard | `*.example.com` | One subdomain level, such as `api.example.com` |
| Multi-level wildcard | `**.example.com` | Any depth: `api.example.com`, `v2.api.example.com` |
| Hostname with port | `example.com:443` | `example.com` on port 443 only |

(from the docs)

CIDR ranges work too, such as `10.0.0.0/8` and `2001:db8::/32`. A blocked request shows up in the agent as "an HTTP 403 response, a connection failure, or another service error" (from the docs). The error names the host, and that's the host to add.

### MCP

Under **MCP**, connect a predefined server or add one by URL, and authorize it if asked. "Connecting an MCP server doesn't restrict or inspect the sandbox's other network traffic." (from the docs) There are no MCP-specific policies yet. The same page has an **MCP Gateway endpoint URL** for clients outside the Console. **Add to your client** has instructions for VS Code and Codex CLI.

### Retention and sharing

From the FAQ:

- "The initial release is for individual use." Nothing is shared with a team.
- "Service logs are kept for 31 days and raw telemetry for 12 months."
- "All snapshots, including the most recent snapshot created when you pause a sandbox, are automatically deleted after seven days of non-use."

The last one matters most. A paused sandbox that you don't touch for a week loses its snapshot.

### Release history

The release notes date the platform. It launched on August 26, 2026 with Claude Code, Codex, OpenCode, Copilot and Gemini CLI sandboxes, timers of 1 to 24 hours, MCP servers, secrets and network policies. The experimental public release followed on September 24, 2026. It added the **Kits** catalog, public kit references, the Hermes and Antigravity kits, custom secrets, platform selection, the **Restart** timer action, shell tabs and port publishing.

```quiz
id: cloud-quota
question: "The Console refuses a new sandbox with a sandbox storage limit. You have 10 running and 40 stopped sandboxes. What frees a slot?"
options:
  - text: "Deleting a sandbox"
    correct: true
  - text: "Stopping a running sandbox"
    why: "Stopping frees a concurrency slot. A stopped sandbox still counts toward the 50 stored."
  - text: "Pausing every sandbox"
    why: "Pausing is stopping. Paused sandboxes are still stored."
  - text: "Removing a volume"
    why: "Volumes have their own quota of 100. They don't count toward stored sandboxes."
explain: "Concurrent counts running sandboxes, and stored counts all of them. A storage limit needs a delete, while a concurrency limit needs a stop or a delete."
```

## Practice

```checklist
id: cloud-checklist
title: Before you run agents in the cloud
intro: Run through this list before you start cloud sandboxes for real work.
items:
  - id: access
    text: "`sbx --cloud diagnose` passes Authentication, Cloud API and Cloud entitlement with the account you subscribed with."
  - id: secrets
    text: "Every credential the agent needs is in the cloud store, with `sbx --cloud secret set`, at account scope or set for the sandbox before it's created."
  - id: policy
    text: "The account policy has a preset from `sbx --cloud policy init`, and the hosts the agent needs are allowed with plain network rules."
  - id: size
    text: "The sandbox's `--cpus` and `--memory` name a real shape, from micro to xl, and the platform matches your machine if you'll move it home."
  - id: ttl
    text: "`--ttl` and `--on-timeout` are set on purpose, and `delete` is only used where losing the files is fine."
  - id: files
    text: "Work that must outlive the sandbox is pushed to Git, copied out with `sbx --cloud cp`, or kept in a volume that only one sandbox writes."
  - id: ports
    text: "Every published port's service has its own authentication, and the port is unpublished when you're done."
  - id: creds
    text: "No agent sign-in files are left in a sandbox before `template save` or `sbx move`."
  - id: cleanup
    text: "Finished sandboxes are removed by name with `sbx --cloud rm --force`, since `--all` is refused, and deleted, not just stopped, when the storage quota matters."
```

```task
id: cloud-env
title: A local environment file, made cloud-ready
goal: |
  `~/lab/cloud/local.sbxenv.yaml` describes a project's local sandbox. The lab image `lab/sbx:0.46.0` is built.

  Write `~/lab/cloud/cloud.sbxenv.yaml`, a cloud version of it:

  1. The sandbox is named `web-project`.
  2. It keeps the `shell` agent and `PROJECT_NAME: example`.
  3. It gets the smallest cloud shape with at least the local sandbox's CPUs and memory.
  4. The GitHub token still comes from `gh auth token`, resolved once when the sandbox is created.
  5. It declares nothing a cloud environment rejects.

  Check it with `sbx --cloud env plan ./cloud.sbxenv.yaml` from `~/lab/cloud`, using the lab's wrapper `sbx() { docker run --rm -i --network none -v "$PWD":/w -w /w lab/sbx:0.46.0 sbx "$@"; }`. It's ready when the only error left is `error: Not authenticated to Docker`.
hints:
  - "Start with `cp local.sbxenv.yaml cloud.sbxenv.yaml` and plan it. Each run names one problem. Fix it and plan again."
  - "The shapes are micro 1/2g, small 2/4g, medium 4/8g, large 8/16g and xl 16/32g."
  - "A `command:` secret needs `snapshot: true` in the cloud."
  - "Cloud names allow letters, numbers and hyphens, with no periods."
setup: |
  docker image inspect lab/sbx:0.46.0 >/dev/null 2>&1 || {
    d=$(mktemp -d) && cd "$d" &&
    case $(uname -m) in aarch64) a=arm64 s=b20da2e5e2ba7a67151a19821960c657c08d8fa8dcfdf5e9751f284d6e55ffa8 ;; *) a=amd64 s=edd86e2f21559e190723fd884c3a1dced161a555afdff85c5921ed45e7d6d56e ;; esac &&
    curl -fsSL --retry 3 -o sbx.tgz "https://github.com/docker/sbx-releases/releases/download/v0.46.0/DockerSandboxes-linux-$a.tar.gz" &&
    echo "$s  sbx.tgz" | sha256sum -c >/dev/null &&
    tar -xzf sbx.tgz --strip-components=1 docker-sbx/sbx && rm sbx.tgz &&
    echo 5377697463687961726453616e64626f > machine-id &&
    printf 'FROM debian:trixie-slim\nCOPY sbx /usr/local/bin/sbx\nCOPY machine-id /etc/machine-id\nENV SBX_NO_TELEMETRY=1\n' > Dockerfile &&
    docker build -q -t lab/sbx:0.46.0 . >/dev/null
    cd /home/learner/lab; rm -rf "$d"
  }
  mkdir -p /home/learner/lab/cloud
  cd /home/learner/lab/cloud
  rm -f cloud.sbxenv.yaml
  cat > local.sbxenv.yaml <<'Y'
  schemaVersion: "1"
  name: web.project
  agent: shell
  workspace: .
  ports:
    - sandbox: 8080
      host: 8080
  env:
    PROJECT_NAME: example
  secrets:
    github:
      command: gh auth token
  mcp:
    servers:
      - name: notes
        url: https://mcp.example.com/mcp
  sandboxOptions:
    cpus: 3
    memory: 6g
  Y
checks:
  - name: "`sbx --cloud env plan` gets as far as sign-in"
    run: |
      cd /home/learner/lab/cloud && docker run --rm --network none -v "$PWD":/w -w /w lab/sbx:0.46.0 sbx --cloud env plan ./cloud.sbxenv.yaml 2>&1 | head -1
    expect: "error: Not authenticated to Docker"
  - name: The sandbox is named `web-project`
    run: |
      yq '.name' /home/learner/lab/cloud/cloud.sbxenv.yaml
    expect: web-project
  - name: It keeps the `shell` agent and `PROJECT_NAME`
    run: |
      yq '.agent + " " + .env.PROJECT_NAME' /home/learner/lab/cloud/cloud.sbxenv.yaml
    expect: shell example
  - name: It's a medium sandbox, 4 CPUs and 8 GiB
    run: |
      yq '[.sandboxOptions.cpus, .sandboxOptions.memory] | map(. // "" | tostring) | join(" ")' /home/learner/lab/cloud/cloud.sbxenv.yaml
    match: '4( 8[gG]| 8192[mM])?'
  - name: The GitHub token is a snapshot of `gh auth token`
    run: |
      yq '.secrets.github.command + " " + (.secrets.github.snapshot | tostring)' /home/learner/lab/cloud/cloud.sbxenv.yaml
    expect: gh auth token true
  - name: No workspace, ports or MCP servers
    run: |
      yq 'has("workspace") or has("ports") or has("mcp")' /home/learner/lab/cloud/cloud.sbxenv.yaml
    expect: "false"
solution: |
  cd /home/learner/lab/cloud
  cat > cloud.sbxenv.yaml <<'Y'
  schemaVersion: "1"
  name: web-project
  agent: shell
  env:
    PROJECT_NAME: example
  secrets:
    github:
      command: gh auth token
      snapshot: true
  sandboxOptions:
    cpus: 4
    memory: 8g
  Y
```

```task
id: cloud-commands
title: Fix a cloud setup script
goal: |
  `~/lab/cloud/fix.sh` is a script someone wrote to set up cloud sandboxes. Each command has a comment above it that says what it should do, and every command fails. The lab image `lab/sbx:0.46.0` is built.

  Fix every command so it does what its comment says and passes all the checks the CLI runs before sign-in. Keep the comments, one command under each, in the same order, and start each command with `sbx --cloud`, or with `sbx move` for a move. A fixed command stops at `error: Not authenticated to Docker`.

  Test a command with the lab's wrapper, `sbx() { docker run --rm -i --network none -v "$PWD":/w -w /w lab/sbx:0.46.0 sbx "$@"; }`, by pasting it at the prompt.
hints:
  - "Run each command as it is first and read the error. Every one names what's wrong."
  - "Cloud custom secrets take exact host names only. Repeat `--host`."
  - "Cloud network rules are a host with an optional port: no `--protocol`, no `--method`, no `--path`."
  - "`ttl` takes a duration with a `+`, and `exec` has no `--user`. Use `sudo` inside the sandbox."
  - "`rm` needs the sandbox names, and without a terminal it needs `--force`."
setup: |
  docker image inspect lab/sbx:0.46.0 >/dev/null 2>&1 || {
    d=$(mktemp -d) && cd "$d" &&
    case $(uname -m) in aarch64) a=arm64 s=b20da2e5e2ba7a67151a19821960c657c08d8fa8dcfdf5e9751f284d6e55ffa8 ;; *) a=amd64 s=edd86e2f21559e190723fd884c3a1dced161a555afdff85c5921ed45e7d6d56e ;; esac &&
    curl -fsSL --retry 3 -o sbx.tgz "https://github.com/docker/sbx-releases/releases/download/v0.46.0/DockerSandboxes-linux-$a.tar.gz" &&
    echo "$s  sbx.tgz" | sha256sum -c >/dev/null &&
    tar -xzf sbx.tgz --strip-components=1 docker-sbx/sbx && rm sbx.tgz &&
    echo 5377697463687961726453616e64626f > machine-id &&
    printf 'FROM debian:trixie-slim\nCOPY sbx /usr/local/bin/sbx\nCOPY machine-id /etc/machine-id\nENV SBX_NO_TELEMETRY=1\n' > Dockerfile &&
    docker build -q -t lab/sbx:0.46.0 . >/dev/null
    cd /home/learner/lab; rm -rf "$d"
  }
  mkdir -p /home/learner/lab/cloud
  cat > /home/learner/lab/cloud/fix.sh <<'F'
  # 1. Store the corp API key as the custom secret corp-api, for api.corp.example.com and files.corp.example.com, in CORP_TOKEN
  sbx --cloud secret set-custom --name corp-api --host '*.corp.example.com' --env CORP_TOKEN
  # 2. Let every cloud sandbox reach registry.npmjs.org on port 443
  sbx --cloud policy allow network registry.npmjs.org:443 --protocol tcp
  # 3. Let every cloud sandbox reach api.github.com
  sbx --cloud policy allow network api.github.com --method GET --path '/repos/**'
  # 4. Give cloud-project two more hours
  sbx --cloud ttl 2h cloud-project
  # 5. Update the package lists in cloud-project, as root
  sbx --cloud exec --user root cloud-project apt-get update
  # 6. Remove cloud-project and cloud-copy, without a prompt
  sbx --cloud rm --all
  F
checks:
  - name: "1. `corp-api` names both hosts exactly"
    run: |
      cd /home/learner/lab/cloud && l=$(grep -v -e '^#' -e '^[[:space:]]*$' fix.sh | sed -n 1p) && q=$(printf '%s' "$l" | tr -d "\"'")
      for w in 'sbx --cloud secret set-custom ' '--name corp-api' '--host api.corp.example.com' '--host files.corp.example.com' '--env CORP_TOKEN'; do case "$q" in *"$w"*) ;; *) echo "command 1 has no $w"; exit 0;; esac; done
      case "$q" in *'*'*) echo "command 1 still has a wildcard"; exit 0;; esac
      echo x | docker run --rm -i --network none lab/sbx:0.46.0 bash -c "$l" 2>&1 | grep -o 'error: .*' | head -1
    expect: "error: Not authenticated to Docker"
  - name: "2. `registry.npmjs.org:443` is allowed"
    run: |
      cd /home/learner/lab/cloud && l=$(grep -v -e '^#' -e '^[[:space:]]*$' fix.sh | sed -n 2p) && q=$(printf '%s' "$l" | tr -d "\"'")
      for w in 'sbx --cloud policy allow network ' 'registry.npmjs.org:443'; do case "$q" in *"$w"*) ;; *) echo "command 2 has no $w"; exit 0;; esac; done
      echo x | docker run --rm -i --network none lab/sbx:0.46.0 bash -c "$l" 2>&1 | grep -o 'error: .*' | head -1
    expect: "error: Not authenticated to Docker"
  - name: "3. `api.github.com` is allowed"
    run: |
      cd /home/learner/lab/cloud && l=$(grep -v -e '^#' -e '^[[:space:]]*$' fix.sh | sed -n 3p) && q=$(printf '%s' "$l" | tr -d "\"'")
      for w in 'sbx --cloud policy allow network ' 'api.github.com'; do case "$q" in *"$w"*) ;; *) echo "command 3 has no $w"; exit 0;; esac; done
      echo x | docker run --rm -i --network none lab/sbx:0.46.0 bash -c "$l" 2>&1 | grep -o 'error: .*' | head -1
    expect: "error: Not authenticated to Docker"
  - name: "4. `cloud-project` gets two more hours"
    run: |
      cd /home/learner/lab/cloud && l=$(grep -v -e '^#' -e '^[[:space:]]*$' fix.sh | sed -n 4p)
      printf '%s\n' "$l" | grep -q -E '^sbx --cloud ttl \+(2[hH]|120[mM]) cloud-project$' || { echo "command 4 isn't a two-hour extension of cloud-project"; exit 0; }
      echo x | docker run --rm -i --network none lab/sbx:0.46.0 bash -c "$l" 2>&1 | grep -o 'error: .*' | head -1
    expect: "error: Not authenticated to Docker"
  - name: "5. `apt-get update` runs as root in `cloud-project`"
    run: |
      cd /home/learner/lab/cloud && l=$(grep -v -e '^#' -e '^[[:space:]]*$' fix.sh | sed -n 5p) && q=$(printf '%s' "$l" | tr -d "\"'")
      for w in 'sbx --cloud exec ' 'cloud-project' 'sudo apt-get update'; do case "$q" in *"$w"*) ;; *) echo "command 5 has no $w"; exit 0;; esac; done
      echo x | docker run --rm -i --network none lab/sbx:0.46.0 bash -c "$l" 2>&1 | grep -o 'error: .*' | head -1
    expect: "error: Not authenticated to Docker"
  - name: "6. `cloud-project` and `cloud-copy` are removed without a prompt"
    run: |
      cd /home/learner/lab/cloud && l=$(grep -v -e '^#' -e '^[[:space:]]*$' fix.sh | sed -n 6p) && q=$(printf '%s' "$l" | tr -d "\"'")
      for w in 'sbx --cloud rm ' ' cloud-project' ' cloud-copy'; do case "$q" in *"$w"*) ;; *) echo "command 6 has no $w"; exit 0;; esac; done
      echo x | docker run --rm -i --network none lab/sbx:0.46.0 bash -c "$l" 2>&1 | grep -o 'error: .*' | head -1
    expect: "error: Not authenticated to Docker"
solution: |
  cat > /home/learner/lab/cloud/fix.sh <<'F'
  # 1. Store the corp API key as the custom secret corp-api, for api.corp.example.com and files.corp.example.com, in CORP_TOKEN
  sbx --cloud secret set-custom --name corp-api --host api.corp.example.com --host files.corp.example.com --env CORP_TOKEN
  # 2. Let every cloud sandbox reach registry.npmjs.org on port 443
  sbx --cloud policy allow network registry.npmjs.org:443
  # 3. Let every cloud sandbox reach api.github.com
  sbx --cloud policy allow network api.github.com
  # 4. Give cloud-project two more hours
  sbx --cloud ttl +2h cloud-project
  # 5. Update the package lists in cloud-project, as root
  sbx --cloud exec cloud-project sudo apt-get update
  # 6. Remove cloud-project and cloud-copy, without a prompt
  sbx --cloud rm --force cloud-project cloud-copy
  F
```

```mistakes Common mistakes
- **Expecting local setup to carry over.** Secrets, network policy, templates, volumes and MCP servers are separate for `--cloud`. Set each one up with `sbx --cloud`.
- **Forgetting the timer.** A cloud sandbox expires after an hour by default, and the server deletes the ones it can't stop. Set `--ttl` and `--on-timeout`, and extend with `sbx --cloud ttl +DURATION`, up to 24 hours from creation.
- **Asking for a size that isn't a shape.** `--cpus 3` or `4` CPUs with `4g` is refused. Use micro, small, medium, large or xl.
- **Putting a period in a cloud name.** `web.project` works locally and is refused in the cloud.
- **Using `--user`, `-d` or `--privileged` with `exec`.** Cloud exec runs as the default user in the foreground. Use `sudo` inside.
- **Treating a published port as private.** The URL is public. Put authentication in the service and unpublish when you're done.
- **Mounting one volume in two sandboxes that both write.** The last one to exit overwrites the other's data.
- **Saving a template or moving a sandbox after an agent signed in inside it.** The sign-in files go along. Use the secret store, or sign out and remove them first.
- **Writing wildcard or IP hosts in a cloud custom secret.** Cloud custom secrets take exact DNS names. Repeat `--host`.
- **Adding `--protocol`, `--method` or `--path` to a cloud rule.** Cloud policy is network-only.
- **Relying on `--ref` or `--command` for a cloud secret.** They aren't supported. Use an environment file with `snapshot: true`.
- **Adding `--cloud` to `sbx move`.** `move` spans both backends. Run it without the flag.
- **Trusting `docker exec` and healthchecks inside a cloud sandbox.** They can run against the VM's filesystem. Run checks as a container's main process.
- **Stopping sandboxes to fix a storage-quota error.** Stopped sandboxes are still stored. Delete one.
```
