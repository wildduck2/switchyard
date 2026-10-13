---
id: gordon
title: Gordon, Docker's AI assistant
summary: "Gordon is the assistant built into Docker Desktop and the docker ai command. Learn where it runs and what each place can reach, which of its actions ask first and how session approvals, tool settings, allow and deny rules and YOLO mode change that, what it reads and keeps, and how an organization turns it on, off and locks it. Then build portcullis, the open-source library Gordon redacts secrets with, and see what it catches and what it lets through. Finish by answering the docs' own use-case questions with the Docker commands behind them, on a Postgres container that crashes on startup."
minutes: 59
objectives:
  - Say where Gordon runs, what each surface can reach, and what it needs to start
  - Predict which of Gordon's actions ask for approval, and what session approvals, tool settings, allow and deny rules and YOLO mode change
  - Explain what Gordon reads and keeps, and test what its redaction catches with portcullis
  - Enable, disable and lock Gordon for yourself and for an organization, and read its usage tiers and windows
  - Answer the docs' use-case questions with the Docker commands behind them, and fix a crashing Postgres container without putting its password in its configuration
sources:
  - title: Gordon
    url: https://docs.docker.com/ai/gordon/
  - title: Gordon's capabilities
    url: https://docs.docker.com/ai/gordon/concepts/capabilities/
  - title: Data privacy and Gordon
    url: https://docs.docker.com/ai/gordon/concepts/data-privacy/
  - title: Using Gordon in Docker Desktop
    url: https://docs.docker.com/ai/gordon/how-to/docker-desktop/
  - title: Using Gordon via CLI
    url: https://docs.docker.com/ai/gordon/how-to/cli/
  - title: Gordon's permission model
    url: https://docs.docker.com/ai/gordon/how-to/permissions/
  - title: Configure Gordon's tools
    url: https://docs.docker.com/ai/gordon/how-to/configure-tools/
  - title: Gordon usage limits and tiers
    url: https://docs.docker.com/ai/gordon/usage-limits/
  - title: Gordon use cases and examples
    url: https://docs.docker.com/ai/gordon/use-cases/
  - title: Settings reference
    url: https://docs.docker.com/enterprise/security/hardened-desktop/settings-management/settings-reference/
resources:
  - title: docker/portcullis
    url: https://github.com/docker/portcullis
    kind: tool
    note: "The redaction library Gordon uses. The lesson builds commit a2eb85d, and quotes its README and source as \"(from the README)\" and \"(from the source)\"."
  - title: "Configure Settings Management with a JSON file"
    url: https://docs.docker.com/enterprise/security/hardened-desktop/settings-management/configure-json-file/
    kind: reference
    note: "Where admin-settings.json lives on each platform, and what locked means."
---

Gordon is Docker's own AI assistant. It lives in Docker Desktop's sidebar and in the terminal as `docker ai`, it reads your containers, images and files, and it runs Docker commands after you approve them.

This lesson is different from the others in this module in one way: Gordon runs on Docker's backend, under your Docker account and its usage limits, and every prompt sends parts of your environment there. So the lab never sends it a prompt. What you see here is one of three things:

- the documented behavior, quoted
- the `docker ai` plugin as installed, captured from its own help
- the Docker commands behind each thing the docs say Gordon answers, run in the sandbox

You'll also build portcullis, the open-source library Gordon uses to redact secrets, and test what it catches.

## What Gordon is

"Gordon is an AI-powered assistant that takes action on your Docker workflows. It analyzes your environment, proposes solutions, and executes commands with your permission" (from the docs). The docs list what it does:

- Explains Docker concepts and commands
- Searches Docker documentation and web resources for solutions
- Writes and modifies Dockerfiles following best practices
- Debugs container failures by reading logs and proposing fixes
- Manages containers, images, volumes, and networks

(from the docs)

"Gordon proposes every action before executing. You approve what it does" (from the docs). The rest of this lesson is about what that sentence covers, and what it doesn't.

### One agent, one sub-agent, five capabilities

Gordon is built from "a primary agent that handles most tasks, with a specialized sub-agent for specific workflows" (from the docs):

- **The main agent** handles Docker operations, development and containerization: creating a Dockerfile, `compose.yaml` and `.dockerignore`, optimizing Dockerfiles, running `ps`, `logs`, `exec`, `build` and `compose`, debugging containers, and writing and reviewing code.
- **The DHI migration sub-agent** migrates Dockerfiles to Docker Hardened Images. "When you request DHI migration, Gordon automatically delegates to the DHI migration sub-agent" (from the docs).

It acts through five capabilities:

| Capability | What it does | The limits the docs give |
| --- | --- | --- |
| Sub-agents | Hand a task to a specialist, like the DHI migration | |
| Shell | Runs Docker CLI commands, system utilities and your project's tools, after you approve them | "Commands run with your user permissions. Gordon cannot access `sudo` unless you've explicitly granted it." |
| Filesystem | Reads and writes files | Reading needs no approval; "Writing files requires your approval." The working directory is a default, not a limit. |
| Knowledge base | "Retrieval-augmented generation to access Docker documentation, best practices, troubleshooting procedures, and security recommendations" | |
| Web | Fetches error messages, package versions and framework docs | "Gordon cannot access authenticated or private resources, and external requests are rate-limited." |

(quotes from the docs)

Gordon isn't the Docker Agent from earlier in this module. Docker Agent is a framework for running agents you define; Gordon is a finished assistant. Nor is it meant to replace a coding assistant: "Use tools like Cursor or GitHub Copilot for application code and refactoring, and use Gordon for containerization, deployment configuration, and Docker operations" (from the docs).

## Where Gordon runs

"Gordon is available on four surfaces" (from the docs):

| Surface | How you open it | What it can reach | Usage |
| --- | --- | --- | --- |
| Docker Desktop | **Gordon** in the sidebar, or the Gordon icon next to a container, image, build or volume | Your Docker environment and files, with your approval | Your Gordon plan's limits |
| CLI | `docker ai` | The same: "the full assistant from the command line" | Your Gordon plan's limits |
| Docker Hub | The Gordon icon on a repository page | That repository's "images, tags, and metadata". "Hand off to Docker Desktop to take action." | Free, shared public limit |
| docs.docker.com | The Gordon icon on any page | Docker questions | Free, shared public limit |

On Hub and the docs, Gordon "does not require a Docker account or a Docker Desktop install. It has its own shared public usage limit and does not access your Docker environment" (from the docs).

To use it in Desktop or the CLI you need:

- **Docker Desktop 4.74 or later.**
- **A signed-in Docker account.** "Gordon is enabled by default for signed-in Docker users" (from the docs).
- **For an organization with a Business subscription, two more steps.** First, "Contact Docker Support to activate Gordon for your organization." Then "an organization administrator must turn on Gordon via Settings Management" (from the docs). That's covered below.

If your network filters outbound traffic, Desktop's firewall allowlist has one entry for Gordon: `https://ai-backend-service.docker.com` (from the docs).

### The `docker ai` plugin

`docker ai` is a CLI plugin, like `buildx` and `compose`. Docker Desktop ships it inside the app and links it into your plugins directory. On a Mac with Desktop 4.83.0:

```console runnable
$ ls -l ~/.docker/cli-plugins/docker-ai
lrwxr-xr-x@ 1 <user>  staff  65 Mar  5  2026 ~/.docker/cli-plugins/docker-ai -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-ai
$ /Applications/Docker.app/Contents/Resources/cli-plugins/docker-ai docker-cli-plugin-metadata
{
     "SchemaVersion": "0.1.0",
     "Vendor": "Docker Inc.",
     "Version": "v1.27.0",
     "ShortDescription": "Docker AI Agent - Ask Gordon"
}
$ docker ai version
v1.27.0 bf8ddafb0776cbfbfaf879e20cc73a51507ea8fa
$ docker version --format '{{.Client.Version}} / {{.Server.Platform.Name}}'
29.2.1 / Docker Desktop 4.83.0 (234302)
```

- **`docker-cli-plugin-metadata`** is the question the Docker CLI asks every plugin to learn its name and version. That's how `docker ai` shows up in `docker --help`.
- **The version** is the plugin's own, v1.27.0, not Desktop's.

Its help:

```console runnable
$ docker ai --help
Usage:  docker ai [OPTIONS] COMMAND

Docker AI Agent - Ask Gordon

Examples:
	To start a conversation thread
	$ docker ai

	Or ask a single question:
	$ docker ai "How do I run redis?"
	$ docker ai "What's Docker Scout?"

Options:
  -C, --working-dir string   Sets the working directory for the command

Commands:
  version                 Show the version information

Run 'docker ai COMMAND --help' for more information on a command.
```

- **`docker ai`** alone opens the terminal user interface (TUI), a conversation you type into. "Exit the TUI with `/exit` or Ctrl+C" (from the docs).
- **`docker ai "…"`** starts with your prompt as its first question.
- **`-C`, `--working-dir`** sets the directory Gordon starts from. Without it, "Gordon uses your current shell directory as the working directory" (from the docs).
- **`version`** is the only command this build lists. The docs also describe `docker ai feedback`, which "Opens a feedback form in your browser" (from the docs); v1.27.0's help doesn't list it.

### In Docker Desktop

The **Gordon** view in the sidebar is the same assistant in a chat window:

- **The working directory** is chosen when you start, and changed with the directory icon in the input area.
- **Contextual help**: "The Gordon icon appears throughout Docker Desktop. Selecting it opens Gordon pre-loaded with context about the item you are working with, such as container logs or build output" (from the docs).
- **Suggested questions**: container rows can "flag detected issues, such as 'Container exited with an error' or 'Container keeps restarting'", image rows can flag "an image being dangling, unused, or unusually large", and build rows can offer "Why did this build fail?" (from the docs).
- **A usage indicator** shows how close you are to your limit.

```quiz
id: gordon-surfaces
question: "A colleague with no Docker account asks Gordon a question on a Docker Hub repository page. What can it do for them?"
options:
  - text: "Answer about that repository's images, tags and metadata, against a shared public limit, and then hand off to Docker Desktop for anything that acts"
    correct: true
  - text: "Nothing: every surface requires a signed-in Docker account"
    why: "Sign-in is required for Desktop and the CLI. Hub and docs.docker.com \"do not require a Docker account or a Docker Desktop install\"."
  - text: "Everything the CLI can, since it is the same assistant"
    why: "It is the same assistant with different reach: on Hub it \"does not access your Docker environment\"."
  - text: "Answer, but the questions count against your organization's Gordon plan"
    why: "Hub and the docs have their own shared public usage limit, separate from any plan."
explain: "Four surfaces: Desktop and `docker ai` reach your Docker environment and files with your approval and use your plan's limits; Hub is scoped to one repository; docs.docker.com answers Docker questions. Desktop and the CLI also need Docker Desktop 4.74 or later and a signed-in account, and a Business organization needs Docker Support to activate Gordon and an administrator to turn it on through Settings Management."
```

## Permissions

"Before Gordon uses a tool or action that can modify your system, it proposes the action and waits for your approval before executing" (from the docs).

| Asks first, by default | Doesn't ask |
| --- | --- |
| Commands executed in your shell | Reading files, listing directories (even outside Gordon's working directory) |
| Writing or changing files | Searching the Docker documentation |
| Fetching information from the internet | Analyzing code or explaining errors |

(from the docs)

### Approving for a session

When Gordon asks, you can approve once or for the rest of the conversation. This is the docs' example:

```console runnable
$ docker ai "check my containers and clean up stopped ones"

Gordon proposes:
  docker ps -a

Approve? [Y/n/a]: a

[Gordon executes docker ps -a]

Gordon proposes:
  docker container prune -f

[Executes automatically - you approved shell access for this session]
```

(from the docs)

Read it carefully. The question was about `docker ps -a`, a read-only listing. Answering `a` approved **the shell tool**, not that command: "Gordon can use that specific tool without asking again during the current conversation" (from the docs). So the next command, `docker container prune -f`, which deletes every stopped container, ran without a prompt. In Desktop, the same choice is **Approve for this session**.

Session approvals end when:

- You close the Gordon view (Desktop)
- You exit `docker ai` (CLI)
- You start a new conversation

(from the docs)

### Tool settings, allow and deny rules, YOLO

To change the defaults, open the **Gordon** view in Desktop and select the settings icon under the text input. The dialog has two tabs:

- **Basic**: turn each tool on or off, choose whether Gordon asks before using it, and turn on YOLO mode, "auto-approve mode that bypasses permission checks" (from the docs).
- **Advanced**: **Allow rules** and **Deny rules**, lists of commands or patterns.

"The new permission settings apply immediately to all sessions" (from the docs). How they combine:

| The tool is | The command | What Gordon does |
| --- | --- | --- |
| Off | Isn't on an allow rule | Nothing. "Disabled tools cannot be used by Gordon, even with your approval," and it "will not request permission to use them." |
| Off | Is on an allow rule | Proposes it. "Gordon can use allow-listed commands even when the main tool is disabled." |
| On | Is on a deny rule | Nothing. Deny rules "Block specific commands while keeping the tool enabled." |
| On | Anything else | Proposes it and asks, unless you approved the tool for this session or YOLO mode is on. |

(quotes from the docs)

Allow rules don't skip the question: "Gordon still requests approval before running allow-listed tools, unless YOLO mode … is enabled" (from the docs). The docs' examples: turn the shell tool off but allow `cat`, `grep` and `ls`; or keep the shell on but deny `chown` and `chmod`.

### What approval doesn't protect

The docs' security considerations:

- **The working directory isn't a boundary.** "It does not constrain Gordon's access to files or directories; Gordon can read files outside this directory" (from the docs). And reads don't ask.
- **Gordon can make mistakes.** Before approving, "Confirm commands match your intent", "Check container names and image tags are correct", "Verify volume mounts and port mappings", and "Review file changes for important logic" (from the docs).
- **Destructive operations are your call.** "Gordon warns about destructive operations but won't prevent them. Operations like `docker container rm`, `docker system prune`, and `docker volume rm` can cause permanent data loss" (from the docs).

To stop Gordon mid-action, press Ctrl+C in the CLI or select **Cancel** in Desktop. To undo what it did, use the usual tools: restore files from Git, restart containers, rebuild images, recreate volumes from backups. "Use version control for all files in your working directory" (from the docs).

For organizations, administrators can "Disable Gordon entirely", "Restrict tool capabilities" and "Set working directory boundaries", and for tools, "Disable specific tools for all users", "Lock tool configuration to prevent users from changing it" and "Set organization-wide tool policies" (from the docs).

```quiz
id: gordon-session-approval
question: "Gordon proposes `docker ps -a` and you answer `a`. A minute later, in the same conversation, it decides to run `docker volume rm pgdata`. What happens?"
options:
  - text: "It runs without asking: `a` approved the shell tool for the rest of the conversation, not just `docker ps -a`"
    correct: true
  - text: "It asks again, because `docker volume rm` is destructive"
    why: "Gordon warns about destructive operations, but the docs say it won't prevent them, and the docs' own example shows `docker container prune -f` running right after an `a`."
  - text: "It asks again, because session approval covers only the exact command you approved"
    why: "Session approval is per tool: \"Gordon can use that specific tool without asking again during the current conversation.\""
  - text: "It can't: `docker volume rm` needs `sudo`"
    why: "It runs with your user permissions, and your user can talk to the Docker daemon. `sudo` has nothing to do with it."
explain: "Answer `y` for one command and `a` only when you'd approve every shell command for the rest of the conversation. A deny rule for commands like `docker volume rm` blocks them even with the shell tool on."
```

```quiz
id: gordon-off-but-allowed
question: "The shell tool is turned off, and `ls` is on the allow list. You ask Gordon something that would need `ls`. What happens?"
options:
  - text: "It proposes `ls` and asks, because an allow rule works even with the tool off - and allow rules do not skip the question"
    correct: true
  - text: "Nothing, since a disabled tool cannot be used at all"
    why: "That is true for commands with no allow rule: \"Disabled tools cannot be used by Gordon, even with your approval\". An allow-listed command is the exception."
  - text: "It runs `ls` without asking, which is what the allow list means"
    why: "\"Gordon still requests approval before running allow-listed tools, unless YOLO mode … is enabled\"."
  - text: "It asks you to re-enable the shell tool first"
    why: "No re-enabling is needed; the allow rule is what makes the command reachable."
explain: "The four combinations: tool off and not allow-listed, Gordon does nothing and does not even ask; tool off and allow-listed, it proposes; tool on and deny-listed, it does nothing; tool on and anything else, it proposes and asks unless you approved the tool for this session or YOLO mode is on. New permission settings \"apply immediately to all sessions\"."
```

```quiz
id: gordon-workdir-boundary
question: "You start `docker ai -C ~/project` so Gordon works on that project. Which files can it read?"
options:
  - text: "Any file your user can read. The working directory sets where it starts, not a boundary - and reads are not among the actions it asks about"
    correct: true
  - text: "Only files under ~/project, which is what -C enforces"
    why: "\"It does not constrain Gordon's access to files or directories; Gordon can read files outside this directory\"."
  - text: "Only files under ~/project unless you approve each one outside it"
    why: "Reading files and listing directories \"even outside Gordon's working directory\" are in the column that does not ask."
  - text: "Any file, but each read is logged for you to review afterwards"
    why: "Nothing in the docs offers a read log. The protection on offer is organizational: administrators can set working directory boundaries."
explain: "So a secret in a file anywhere your user can reach is in scope, which is the reason the redaction question matters and why administrators get \"Set working directory boundaries\" as a separate control. Writes, shell commands and internet fetches do ask."
```

## What Gordon sees and keeps

What Gordon can read depends on where you use it:

- **Local files.** With `docker ai`, files and directories on your system, starting from the working directory. In Desktop, "if you ask about a specific file or directory in the Gordon view, you'll be prompted to select the relevant context" (from the docs).
- **Local images.** "All images in your local image store" (from the docs).
- **Your Docker daemon's state**: "Running and stopped containers", "Container logs and configuration", "Images and image layers", "Volumes and networks", and "Build cache" (from the docs).

What Docker keeps depends on your subscription:

| Subscription | What's kept |
| --- | --- |
| Paid: Docker Desktop Pro, Team and Business, and Gordon Plus, Max and Ultra | Nothing. "Your queries, Gordon's responses, and any code or files processed are not stored." |
| Personal (free) | "Anonymized conversation threads are stored for 5 days to help guarantee quality of service and fight abuse." |
| All | "Data is never used for training AI models or shared with third parties." It's encrypted in transit, and Docker's AI providers work "under zero-data-retention agreements". |

(quotes from the docs)

### Redaction: build portcullis and try it

Before a request leaves, "Gordon automatically detects and redacts secrets and other sensitive material from your requests using portcullis, Docker's open source redaction library. Around 240 patterns are covered" (from the docs). "Detected values are replaced with `[REDACTED]` before your request is processed" (from the docs).

portcullis is a small Go library with two functions: "`func Contains(text string) bool // detect`" and "`func Redact(text string) string // scrub`" (from the README). It also has a command, `portcullis-scan`, which "walks a directory tree and prints every secret occurrence found in regular files" (from the source). Build both in the sandbox, from the commit this lesson was written against:

```console runnable
$ mkdir -p /home/learner/lab/gordon/portcullis && cd /home/learner/lab/gordon/portcullis
$ curl -fsSL https://codeload.github.com/docker/portcullis/tar.gz/a2eb85db2b08ca2c73739d87df4de58e99fe1b86 | tar -xz --strip-components=1
$ ls
LICENSE
README.md
SECURITY.md
aho.go
aho_bench_test.go
aho_test.go
cmd
doc.go
edge_cases_test.go
example_test.go
go.mod
go.sum
gogo.yaml
luhn_test.go
portcullis.go
portcullis_bench_test.go
portcullis_test.go
prefilter_test.go
redact_internal_test.go
redact_size_test.go
rules.go
validators.go
validators_test.go
```

`Redact` has no command of its own, so add one, `cmd/redact/main.go`, that sends standard input through it:

```go
// Command redact copies standard input to standard output with every
// secret that portcullis detects replaced by [REDACTED].
package main

import (
	"io"
	"os"

	"github.com/docker/portcullis"
)

func main() {
	in, err := io.ReadAll(os.Stdin)
	if err != nil {
		os.Exit(2)
	}
	os.Stdout.WriteString(portcullis.Redact(string(in)))
}
```

And a `Dockerfile` that builds both commands and keeps only the binaries:

```dockerfile
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -o /out/ ./cmd/...

FROM scratch
COPY --from=build /out/ /
USER 65532
ENTRYPOINT ["/portcullis-scan"]
```

- **`golang:1.27-alpine`**: the README says it "Requires Go 1.26.5+".
- **`CGO_ENABLED=0`** makes static binaries, which is what lets them run in `scratch`, an image with no files at all. `-trimpath` leaves your build paths out of them.
- **`-o /out/ ./cmd/...`**: with a directory as the output and a pattern that matches two commands, `go build` writes both, `/out/portcullis-scan` and `/out/redact`.
- **`USER 65532`**: nothing in the image needs root.

```console runnable
$ docker build -q -t lab/portcullis:1 .
sha256:76929e5c431b850f41c07c61ea5f3645d5d3f5e2c614157a21e2e7ff5bf36cd5
$ docker image ls lab/portcullis
IMAGE              ID             DISK USAGE   CONTENT SIZE   EXTRA
lab/portcullis:1   76929e5c431b       14.1MB          5.1MB        
$ docker run --rm lab/portcullis:1
usage: portcullis-scan [flags] <path>

  -binary
    	also scan binary files (NUL byte in first 8 KiB)
  -ignore value
    	glob pattern to skip (repeatable); e.g. '*_test.go' or 'vendor/**'
  -max-size int
    	skip files larger than this many bytes (0 disables the limit) (default 10485760)
  -workers int
    	parallel worker count (default 4)
```

Now a test file. Some of these values look exactly like real tokens, and a file that holds one verbatim can trip other scanners, like a Git host's push protection. portcullis's own tests build them from pieces for that reason: "Each value is split across string concatenation so the verbatim token never appears on a single source line in case downstream tooling scans the test file itself" (from the source). The shell can do the same:

```sh runnable
mkdir -p /home/learner/lab/gordon/app && cd /home/learner/lab/gordon/app
A30=$(printf '%030d' 0 | tr 0 A)
A27=$(printf '%027d' 0 | tr 0 A)
ID=RZPUZDIKQEXAMPLE
KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY
cat > .env <<ENV
GITHUB_TOKEN=ghp_${A30}0uCPlr
README_TOKEN=ghp_1234567890abcdef1234567890abcdef1234
DOCKER_PAT=dckr_pat_${A27}
AWS_ACCESS_KEY_ID=AKIA${ID}
DOCS_AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE
AWS_SECRET_ACCESS_KEY=${KEY}
DATABASE_URL=postgres://app:correct-horse-battery@db:5432/app
POSTGRES_PASSWORD=correct-horse-battery
SESSION_SECRET=Zm9vYmFyYmF6cXV4MTIzNDU2
ENV
```

`printf '%030d' 0` prints thirty zeros, and `tr 0 A` turns them into thirty `A`s. The `GITHUB_TOKEN`, `DOCKER_PAT` and `AWS_ACCESS_KEY_ID` values are portcullis's own test fixtures, rebuilt here. In the output below, the ones portcullis detects are shortened with `…` for the same reason.

What `Redact` does to it:

```console runnable
$ docker run --rm -i --entrypoint /redact lab/portcullis:1 < .env
GITHUB_TOKEN=[REDACTED]
README_TOKEN=ghp_1234567890abcdef1234567890abcdef1234
DOCKER_PAT=[REDACTED]
AWS_ACCESS_KEY_ID=[REDACTED]
DOCS_AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE
AWS_SECRET_ACCESS_KEY=[REDACTED]
DATABASE_URL=postgres://app:[REDACTED]@db:5432/app
POSTGRES_PASSWORD=correct-horse-battery
SESSION_SECRET=Zm9vYmFyYmF6cXV4MTIzNDU2
```

Line by line:

| Line | Result | Why |
| --- | --- | --- |
| `GITHUB_TOKEN` | Redacted | A GitHub token's last six characters are a checksum of the rest. The rule matches `ghp_` and 36 characters, then a validator, `validGitHubChecksum`, checks the checksum. This one is valid. |
| `README_TOKEN` | **Kept** | This is the README's own example, which it says becomes `token=[REDACTED]`. Its checksum is wrong, so this version lets it through. |
| `DOCKER_PAT` | Redacted | A Docker personal access token, `dckr_pat_` and 27 characters. |
| `AWS_ACCESS_KEY_ID` | Redacted | Its validator "decodes the embedded 12-digit AWS account ID for modern access-key IDs, rejecting strings whose base32 body cannot encode one" (from the source). |
| `DOCS_AWS_ACCESS_KEY_ID` | **Kept** | The example key from AWS's docs can't encode an account ID; portcullis's tests assert it's rejected. |
| `AWS_SECRET_ACCESS_KEY` | Redacted | Found by its variable name and its 40-character shape. |
| `DATABASE_URL` | Password only | "Connection-string rules … redact only the password / key span so log readers can still tell which host or account was being addressed" (from the README). |
| `POSTGRES_PASSWORD` | **Kept** | The same password, but alone. There's no pattern for a bare password. |
| `SESSION_SECRET` | **Kept** | A random string with no known prefix or shape. |

The scanner reports the same findings with their places. Its output is `<path>:<line>:<col>: <value>`, and its exit status says what it found: "0 scan completed; no secrets found. 1 scan completed; at least one secret was found. 2 invocation error (bad flags, unreadable root, etc.) or one or more files could not be read" (from the source).

```console runnable
$ docker run --rm -v "$PWD:/scan:ro" lab/portcullis:1 /scan; echo "exit $?"
.env:1:14: ghp_AAAA…0uCPlr
.env:3:12: dckr_pat_AAAA…
.env:4:19: AKIA…EXAMPLE
.env:6:23: wJalr…EXAMPLEKEY
.env:7:29: correct-horse-battery
exit 1
$ cd .. && docker run --rm -v "$PWD:/scan:ro" lab/portcullis:1 -ignore portcullis/ /scan; echo "exit $?"
portcullis-scan: /scan/db-password: open /scan/db-password: permission denied
portcullis-scan: 1 file(s) could not be read
app/.env:1:14: ghp_AAAA…0uCPlr
app/.env:3:12: dckr_pat_AAAA…
app/.env:4:19: AKIA…EXAMPLE
app/.env:6:23: wJalr…EXAMPLEKEY
app/.env:7:29: correct-horse-battery
exit 2
```

- **`-ignore portcullis/`** skips the library's source, whose tests are full of fixtures. A pattern with a `/` is "anchored to the scan root" (from the source).
- **Exit 2 in the second scan**: `~/lab/gordon/db-password`, which you'll make later in this lesson, is mode 600 and owned by root, and the scanner runs as user 65532. It says so and fails, so "a permission problem can't masquerade as a clean result" (from the source).
- **Line 8 isn't reported** even though its value is on line 7 too. Detection is by pattern, not by value.

One more property: "The default marker `[REDACTED]` is chosen so it does not match any built-in rule; redacting an already-redacted string is a no-op" (from the README). Sending a line through twice:

```console runnable
$ echo "token=ghp_${A30}0uCPlr, before: [REDACTED]" | docker run --rm -i --entrypoint /redact lab/portcullis:1 | tee /dev/stderr | docker run --rm -i --entrypoint /redact lab/portcullis:1
token=[REDACTED], before: [REDACTED]
token=[REDACTED], before: [REDACTED]
```

What this means for Gordon: redaction is a safety net for known token formats, applied to what Gordon sends. A password that's just a random string reaches Gordon's backend as it is. So keep secrets out of the places Gordon reads without asking: files in and around your project, and containers' configuration. The Postgres fix at the end of this lesson does exactly that.

```quiz
id: gordon-redaction
question: "You ask Gordon about a failing container. Its configuration has `DB_PASSWORD=Tr0ub4dor-and-3` and `REGISTRY_TOKEN=dckr_pat_…` (a real token). What does Gordon's backend get?"
options:
  - text: "The Docker token as `[REDACTED]`, and the password as it is"
    correct: true
  - text: "Both as `[REDACTED]`, because the variable names say they're secrets"
    why: "portcullis's rules match token shapes, prefixes and some key names with their value's shape. A bare password has no shape to match, as `POSTGRES_PASSWORD=correct-horse-battery` showed."
  - text: "Neither: Gordon never reads container configuration"
    why: "The docs list \"Container logs and configuration\" among what Gordon can access."
  - text: "Nothing, because paid plans keep no data"
    why: "Keeping no data is about retention after the request. The request itself still goes to Docker's backend and its providers."
explain: "Redaction catches known formats. Keep other secrets out of what Gordon reads: pass them as files, like `POSTGRES_PASSWORD_FILE`, not as environment values."
```

## Turning Gordon on and off

For yourself, in Docker Desktop:

1. Open Docker Desktop Settings.
2. Navigate to the **AI** section.
3. Clear the **Enable Gordon** option.
4. Select **Apply**.

(from the docs)

That turns off the CLI too: "Gordon CLI is part of Docker Desktop. To disable it, disable Gordon in Docker Desktop Settings" (from the docs).

For an organization, the setting is `enableDockerAI` in Settings Management:

| Property | Value |
| --- | --- |
| Default | `false` |
| Accepted values (individuals) | `true`, `false` |
| Accepted values (Business tier) | `"Disabled"`, `"Enabled"`, `"Always Enabled"` |
| JSON key | `enableDockerAI` |
| Docker Home | **Enable Gordon** |

(from the docs)

"Docker Business customers must set this to `"Enabled"` or `"Always Enabled"` in Docker Home. Setting to `"User Defined"` alone will not activate Gordon" (from the docs).

Settings Management can also come from an `admin-settings.json` file on each machine:

- Mac: `/Library/Application Support/com.docker.docker/admin-settings.json`
- Windows: `C:\ProgramData\DockerDesktop\admin-settings.json`
- Linux: `/usr/share/docker-desktop/admin-settings.json`

(from the docs)

Every setting in it is an object with a `value` and a `locked` field. "When `locked` is set to `true`, users can't change that value in Docker Desktop, the CLI, or config files. When `locked` is set to `false`, the value acts like a default suggestion and users can still update it" (from the docs). In the same shape as the docs' example file, Gordon turned off and locked:

```json
{
  "configurationFileVersion": 2,
  "enableDockerAI": {
    "locked": true,
    "value": false
  }
}
```

Two things to know about this file:

- **It forces sign-in.** "The presence of the `admin-settings.json` file enforces sign-in on Docker Desktop" (from the docs).
- **An unlocked value doesn't override a user's choice.** "Settings where `locked` is set to `false` are ignored on existing installs if a user has already customized that value" (from the docs).

The same file's beta-features table says: "If `allowBetaFeatures` is true, setting `enableDockerAI` to `true` enables Gordon by default. You can independently control this setting from the `allowBetaFeatures` setting" (from the docs).

```quiz
id: gordon-admin-unlocked
question: "An administrator ships `admin-settings.json` with `enableDockerAI` set to `value: true, locked: false` to machines where some developers already turned Gordon off themselves. What do those developers get?"
options:
  - text: "Gordon stays off for them: an unlocked value \"is ignored on existing installs if a user has already customized that value\""
    correct: true
  - text: "Gordon is turned on, and they can turn it off again"
    why: "That is what an unlocked default does on a machine where the user never set it. Here they already did."
  - text: "Gordon is turned on and cannot be changed"
    why: "That is `locked: true`. With `locked: false` the value \"acts like a default suggestion\"."
  - text: "The file is rejected, because an unlocked value needs configurationFileVersion 3"
    why: "The example file in the docs is version 2 with unlocked values."
explain: "Two more consequences of that file worth remembering: \"The presence of the `admin-settings.json` file enforces sign-in on Docker Desktop\", whatever is in it; and on the Business tier the value is a word, where `\"User Defined\"` alone \"will not activate Gordon\" - it has to be `\"Enabled\"` or `\"Always Enabled\"`."
```

## Usage limits

"Gordon is included with every Docker account at the Base tier. Paid Gordon plans unlock higher usage limits" (from the docs). The limits count questions, and a question costs more when it involves "more context, files, or Docker operations" (from the docs):

| Tier | Allocation | Per 4 hours | Per day | Per month |
| --- | --- | --- | --- | --- |
| Base | Included with any Docker account | ~40 | ~100 | ~180 |
| Plus | 2× Base | ~80 | ~200 | ~360 |
| Max | 5× Base | ~200 | ~500 | ~900 |
| Ultra | 10× Base | ~400 | ~1000 | ~1800 |

(from the docs)

"These are estimates and vary based on question complexity" (from the docs). And the windows are fixed, not sliding: "The 4-hour window resets every 4 hours starting at 00:00 UTC, the daily window resets at 00:00 UTC, and the monthly window resets on the first day of each calendar month at 00:00 UTC" (from the docs).

What that means on the Base tier:

- **Windows start at 00:00, 04:00, 08:00, 12:00, 16:00 and 20:00 UTC.** Forty questions between 03:00 and 03:59 use up that window; at 04:00 you get another forty.
- **The day still counts them.** After those forty, about sixty are left until 00:00 UTC, however the 4-hour windows reset.
- **The month is the tightest.** About 180 a month is less than two full days at the daily rate.

```quiz
id: gordon-window-reset
question: "On the Base tier you ask forty questions between 03:00 and 03:59 UTC and hit the 4-hour limit. When can you ask again, and how many are left today?"
options:
  - text: "At 04:00, when a fixed window opens with about another forty - but the daily count keeps going, so roughly sixty remain until 00:00 UTC"
    correct: true
  - text: "At 07:59, four hours after the first question, since the window slides"
    why: "\"The 4-hour window resets every 4 hours starting at 00:00 UTC\" - the windows are fixed at 00:00, 04:00, 08:00, 12:00, 16:00 and 20:00."
  - text: "At 04:00, with the daily allowance reset as well"
    why: "The daily window resets at 00:00 UTC only."
  - text: "Not until tomorrow: hitting the 4-hour limit consumes the day"
    why: "The limits are separate counters, and about a hundred a day leaves room after forty."
explain: "The monthly window is the one that actually binds: about 180 questions a month is less than two full days at the daily rate. All three are estimates, and a question \"costs\" more when it involves more context, files or Docker operations."
```

## The use cases, by hand

The docs' use cases are questions you can ask Gordon, from a view in Desktop or from the CLI. Gordon answers them the way you would: it proposes Docker commands, you approve them, it reads their output. Here are those commands, on the docs' own example, "why is my postgres container crashing on startup?"

```console runnable
$ docker run -d --name db -v db-data:/var/lib/postgresql/data postgres:16-alpine
d3e1bba1fb88c05a5d77af62ec1c0e0fe0dadf9450ed41fadfcf26458fdadf68
$ docker ps -a --filter name=^db$
CONTAINER ID   IMAGE                COMMAND                  CREATED         STATUS                     PORTS     NAMES
d3e1bba1fb88   postgres:16-alpine   "docker-entrypoint.s…"   3 seconds ago   Exited (1) 3 seconds ago             db
```

**"Why did this container exit?"** Its state, then its log:

```console runnable
$ docker inspect --format 'status={{.State.Status}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}} error={{printf "%q" .State.Error}} restarts={{.RestartCount}}' db
status=exited exit=1 oom=false error="" restarts=0
$ docker logs db
Error: Database is uninitialized and superuser password is not specified.
       You must specify POSTGRES_PASSWORD to a non-empty value for the
       superuser. For example, "-e POSTGRES_PASSWORD=password" on "docker run".

       You may also use "POSTGRES_HOST_AUTH_METHOD=trust" to allow all
       connections without a password. This is *not* recommended.

       See PostgreSQL documentation about "trust":
       https://www.postgresql.org/docs/current/auth-trust.html
```

- **`exit=1`, `oom=false`**: the program exited on its own with status 1. It wasn't killed for memory, which would show `oom=true` and usually exit 137.
- **`error=""`**: Docker had no trouble starting it. That field holds errors like a missing executable.
- **The log** is the image's entrypoint refusing to initialize a database with no superuser password.

**"How long did this container run?"**

```console runnable
$ docker inspect --format 'started={{.State.StartedAt}} finished={{.State.FinishedAt}}' db
started=2026-09-29T08:05:12.837870629Z finished=2026-09-29T08:05:12.928114004Z
```

About a tenth of a second: it failed before doing anything.

**"What environment variables are set in this container?"**

```console runnable
$ docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' db
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
GOSU_VERSION=1.19
LANG=en_US.utf8
PG_MAJOR=16
PG_VERSION=16.15
PG_SHA256=c1575341fa7bd40f5274ea465b34390f4dc64cdd0770af327005caaeb9f6b7ed
DOCKER_PG_LLVM_DEPS=llvm21-dev 		clang21
PGDATA=/var/lib/postgresql/data

```

All of them came from the image. None came from `docker run`, which is the problem.

**"What security settings are applied to this container?"**

```console runnable
$ docker inspect --format 'user={{printf "%q" .Config.User}} privileged={{.HostConfig.Privileged}} readonly={{.HostConfig.ReadonlyRootfs}} capadd={{.HostConfig.CapAdd}} capdrop={{.HostConfig.CapDrop}} secopt={{.HostConfig.SecurityOpt}}' db
user="" privileged=false readonly=false capadd=[] capdrop=[] secopt=[]
```

The defaults: the image's user (root, which the entrypoint drops to `postgres` itself), not privileged, a writable root file system, the default capabilities and security options.

**"What entrypoint is configured?"** and **"What's the base architecture of this image?"**

```console runnable
$ docker image inspect --format 'entrypoint={{json .Config.Entrypoint}} cmd={{json .Config.Cmd}} os/arch={{.Os}}/{{.Architecture}} size={{.Size}}' postgres:16-alpine
entrypoint=["docker-entrypoint.sh"] cmd=["postgres"] os/arch=linux/arm64 size=410695345
```

**"Which containers are using this volume?"**

```console runnable
$ docker ps -a --filter volume=db-data --format '{{.Names}} {{.Status}}'
db Exited (1) 3 seconds ago
```

`-a` matters: without it, stopped containers that still hold the volume aren't listed, and a volume that's in use can't be removed.

**"How much disk space is Docker using?"**

```console runnable
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          45        2         1.43GB    595.9MB (41%)
Containers      3         3         27.9MB    0B (0%)
Local Volumes   2         2         70.65MB   0B (0%)
Build Cache     82        0         1.437GB   1.151GB
```

**"List my images sorted by size"** `docker image ls` has no sort option, and its sizes are rounded, human-readable strings. `docker image inspect` gives bytes:

```console runnable
$ docker image ls --format '{{.ID}}' | sort -u | while read id; do docker image inspect --format '{{.Size}} {{index .RepoTags 0}}' "$id"; done | sort -rn | head -5
410695345 postgres:16-alpine
345901137 node:22-slim
326783280 lab/sbx:0.46.0
291414752 localhost:5000/lab/setca:1.0.0
291414737 localhost:5000/lab/setab:1.0.0
```

`sort -u` on the IDs matters, because one image with several tags is listed once per tag.

**"What build arguments were used?"** and **"Why did this build fail?"** come from the build history. After building the portcullis image with `--build-arg GOFLAGS=-mod=readonly`:

```console runnable
$ docker buildx history inspect tbpkpobjohmy7cvluzls1y1e9
Name:		portcullis
Context:	.
Dockerfile:	Dockerfile

Started:	2026-09-29 07:57:37
Duration:	0.6s
Build Steps:	10/10 (40% cached)

Image Resolve Mode:	local

BUILD ARG	VALUE
GOFLAGS		-mod=readonly

Materials:
URI							DIGEST
pkg:docker/golang@1.27-alpine?platform=linux%2Farm64	sha256:8a5910f31396cd4d89662f56c68b3ae31d374308270a1c3bd96672ee5ed43414

Attachments:
DIGEST									PLATFORM	TYPE
sha256:605a2b36c7cc2f2ba8addee67c234bc865ea2fa058838d6f6ce1c22d99b99716			application/vnd.oci.image.index.v1+json
sha256:20a8a30bdb807c37bf00580f105dfc1b90f796df91c6d47a46e84b8b200450c3			https://slsa.dev/provenance/v1
sha256:65a107b3dfa9a6ead32d45d5c73c47a00a87e0a37d6229adf42468cca35fb94e	linux/arm64	application/vnd.oci.image.manifest.v1+json

Print build logs: docker buildx history logs tbpkpobjohmy7cvluzls1y1e9
View build in Docker Desktop: docker-desktop://dashboard/build/default/default/tbpkpobjohmy7cvluzls1y1e9
```

The ID comes from `docker buildx history ls`. For a failed build, the logs command on its last lines is where the error is.

**"Clean up all unused Docker resources"** means `docker system prune`, and this is where the destructive-operations warning applies. Its own prompt says what it removes, answered here with `N`:

```console runnable
$ echo N | docker system prune
WARNING! This will remove:
  - all stopped containers
  - all networks not used by at least one container
  - all dangling images
  - unused build cache

Are you sure you want to continue? [y/N] 
$ echo N | docker system prune -a --volumes
WARNING! This will remove:
  - all stopped containers
  - all networks not used by at least one container
  - all anonymous volumes not used by at least one container
  - all images without at least one container associated to them
  - all build cache

Are you sure you want to continue? [y/N] 
```

"All stopped containers" includes the `db` above, and everything you haven't got a container for goes with `-a`. With `-f`, as in the docs' `docker container prune -f` example, there's no prompt, so the approval you give Gordon is the only question anyone asks.

### The fix, done properly

The quickest fix is the one in the log: `-e POSTGRES_PASSWORD=password`. It works, and it puts the password in the container's configuration, where `docker inspect` shows it to anyone who can talk to the daemon, and where Gordon reads it, without asking and without redacting it. The image also reads the password from a file named by `POSTGRES_PASSWORD_FILE`. First, check that the failed start left the volume empty:

```console runnable
$ docker run --rm -v db-data:/d --entrypoint ls postgres:16-alpine -A /d
$ docker rm db
db
$ cd /home/learner/lab/gordon
$ (umask 077; head -c 18 /dev/urandom | base64 > db-password); ls -l db-password
-rw------- 1 learner learner 25 Sep 29 08:05 db-password
$ docker run -d --name db -v db-data:/var/lib/postgresql/data -v "$PWD/db-password:/run/secrets/db-password:ro" -e POSTGRES_PASSWORD_FILE=/run/secrets/db-password postgres:16-alpine
aa01e9780cb04b172c54f6907ae03712d295b5384ded25386d224e9429148368
$ docker ps -a --filter name=^db$ --format '{{.Names}} {{.Status}}'
db Up 3 seconds
$ docker logs db 2>&1 | tail -5
2026-09-29 08:05:18.204 UTC [1] LOG:  listening on IPv4 address "0.0.0.0", port 5432
2026-09-29 08:05:18.204 UTC [1] LOG:  listening on IPv6 address "::", port 5432
2026-09-29 08:05:18.206 UTC [1] LOG:  listening on Unix socket "/var/run/postgresql/.s.PGSQL.5432"
2026-09-29 08:05:18.208 UTC [54] LOG:  database system was shut down at 2026-09-29 08:05:18 UTC
2026-09-29 08:05:18.211 UTC [1] LOG:  database system is ready to accept connections
```

- **`ls -A` printed nothing**: the entrypoint gave up before creating anything, so there's no half-made database in the volume.
- **`umask 077`** in a subshell makes the file mode 600 from the start. With `chmod` afterwards, it exists for a moment readable by anyone.
- **`head -c 18 /dev/urandom | base64`**: 18 random bytes as 24 characters, plus a newline. The image's entrypoint reads the file and strips the trailing newline.
- **`:ro`**: the container can read the file, not change it.

Where the password is now:

```console runnable
$ docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' db | grep POSTGRES
POSTGRES_PASSWORD_FILE=/run/secrets/db-password
$ docker exec db ls -l /run/secrets/db-password
-rw-------    1 1000     1000            25 Sep 29 08:05 /run/secrets/db-password
$ docker exec -u postgres db cat /run/secrets/db-password
cat: can't open '/run/secrets/db-password': Permission denied
$ docker exec -u postgres db sh -c 'tr "\0" "\n" < /proc/1/environ | cut -d= -f1'
HOSTNAME
PWD
PG_SHA256
HOME
LANG
GOSU_VERSION
PG_MAJOR
PG_VERSION
SHLVL
DOCKER_PG_LLVM_DEPS
PGDATA
PATH
$ docker inspect --format '{{range .Mounts}}{{println .Type .Source "->" .Destination .RW}}{{end}}' db
bind /home/learner/lab/gordon/db-password -> /run/secrets/db-password false
volume /var/lib/docker/volumes/db-data/_data -> /var/lib/postgresql/data true

```

- **The configuration holds a path**, not the password.
- **The file is root's, mode 600, inside the container too**: a bind mount keeps the host file's owner and mode. The entrypoint starts as root, reads it, then drops to the `postgres` user (uid 70), which can't read it.
- **The server's environment has neither variable.** PID 1 is the `postgres` server, running as `postgres`, so `docker exec -u postgres` can read its `/proc/1/environ`. Its variable names are all the image's.

It works, and the password is checked. Postgres's `pg_hba.conf` decides who needs a password:

```console runnable
$ docker exec db pg_isready -U postgres
/var/run/postgresql:5432 - accepting connections
$ docker exec db sh -c 'grep -v "^#" "$PGDATA/pg_hba.conf" | grep -v "^$"'
local   all             all                                     trust
host    all             all             127.0.0.1/32            trust
host    all             all             ::1/128                 trust
local   replication     all                                     trust
host    replication     all             127.0.0.1/32            trust
host    replication     all             ::1/128                 trust
host all all all scram-sha-256
$ docker exec -e PGPASSWORD="$(cat db-password)" db sh -c 'psql -h "$(hostname -i)" -U postgres -tAc "select 1"'
1
$ docker exec -e PGPASSWORD=nope db sh -c 'psql -h "$(hostname -i)" -U postgres -tAc "select 1"'
psql: error: connection to server at "172.18.0.3", port 5432 failed: FATAL:  password authentication failed for user "postgres"
$ docker exec -e PGPASSWORD=nope db sh -c 'psql -h 127.0.0.1 -U postgres -tAc "select 1"'
1
```

Inside the container, the socket and `127.0.0.1` are `trust`: no password is checked, so a wrong one still gets `1`. Only the last line, `host all all all scram-sha-256`, asks for one, so the test has to connect to the container's own address, `hostname -i`.

One more thing the image does, which catches everyone once: it reads the password only when it creates the database. On a volume that already has one:

```console runnable
$ docker stop db && docker rm db
db
db
$ docker run -d --name db2 -v db-data:/var/lib/postgresql/data -e POSTGRES_PASSWORD=something-else postgres:16-alpine
30aec4b8b7855221be8928eaad1c86cc4525d5992f95709364d073d32c6709a5
$ docker logs db2 2>&1 | grep -i initialization
PostgreSQL Database directory appears to contain a database; Skipping initialization
$ docker exec -e PGPASSWORD=something-else db2 sh -c 'psql -h "$(hostname -i)" -U postgres -tAc "select 1"'
psql: error: connection to server at "172.18.0.3", port 5432 failed: FATAL:  password authentication failed for user "postgres"
$ docker exec -e PGPASSWORD="$(cat db-password)" db2 sh -c 'psql -h "$(hostname -i)" -U postgres -tAc "select 1"'
1
$ docker stop db2 && docker rm db2
db2
db2
```

The new variable was ignored. The old password, stored in the database, still works. To change it, change it in Postgres, or start over with an empty volume. And stop Postgres with `docker stop`, not `docker rm -f`: `-f` kills it, and the next start has to recover the database first.

## Writing prompts

From the docs:

- **Include relevant context**: "my postgres container" not "the database".
- **State your goal**: "make my build faster" not "optimize".
- **Include error messages** when debugging.
- **Describe the result, not the steps.** "Gordon works best when you describe what you want to achieve rather than how to do it" (from the docs).
- **Follow up.** "Gordon maintains context across a conversation, so you can follow up with clarifications or ask related questions without repeating yourself" (from the docs).
- **Start in the right directory**, `cd ~/my-project` before `docker ai`, or use `-C`.

## Practice

```checklist
id: gordon-checklist
title: Before you approve what Gordon proposes
intro: Gordon asks before it runs a command or writes a file. Use this list each time it asks.
items:
  - id: intent
    text: "The command does what you asked for, and you could explain every flag in it. If not, ask Gordon to explain it or reject it."
  - id: names
    text: "Container names, image tags, volume names and paths are the ones you mean, not ones with similar names."
  - id: mounts
    text: "Volume mounts and published ports are what you expect, with nothing mounted from your home directory or published on all interfaces by accident."
  - id: destructive
    text: "Anything with `rm`, `prune`, `-f` or `--volumes` in it has a backup, or you don't need what it removes."
  - id: session
    text: "You answer `a` or Approve for this session only when you'd approve every command that tool could run for the rest of the conversation."
  - id: files
    text: "Your working directory is under version control, so you can review and revert every file Gordon writes."
  - id: secrets
    text: "No passwords or keys sit in files, environment values or logs Gordon can read without asking. Redaction only catches known formats."
```

```task
id: gordon-postgres
title: Why is my postgres container crashing on startup?
goal: |
  The container `db` in the sandbox exited right after it started. It's the docs' own example question. Answer it yourself, then fix it the way you'd want Gordon to.

  1. Before you change anything, write one line to `~/lab/gordon/why.txt`: `exit <its exit code>: <the first line of its log>`.
  2. Create `~/lab/gordon/db-password` holding a password, readable only by its owner.
  3. Replace `db` with a container with the same name and image, `postgres:16-alpine`, that:
     - keeps the volume `db-data` at `/var/lib/postgresql/data`
     - mounts your password file read-only at `/run/secrets/db-password`
     - gets its password through `POSTGRES_PASSWORD_FILE`, so no password appears in its configuration

  The checks log in over the container's own IP address with the password in your file.
hints:
  - "`docker inspect --format '{{.State.ExitCode}}' db`, and `docker logs db 2>&1 | head -1` for the first line."
  - "`(umask 077; …)` in a subshell makes new files mode 600."
  - "One file as a bind mount: `-v ~/lab/gordon/db-password:/run/secrets/db-password:ro`."
  - "The image reads the password only when the data directory is empty. If you started it once with a different password, remove `db` and the volume and start again."
setup: |
  mkdir -p /home/learner/lab/gordon
  cd /home/learner/lab/gordon
  docker rm -f -v db db2 >/dev/null 2>&1 || true
  docker volume rm -f db-data >/dev/null 2>&1 || true
  rm -f why.txt db-password
  docker run -d --name db -v db-data:/var/lib/postgresql/data postgres:16-alpine >/dev/null
  docker wait db >/dev/null
checks:
  - name: "`why.txt` has the exit code and the first log line"
    run: cat /home/learner/lab/gordon/why.txt
    expect: "exit 1: Error: Database is uninitialized and superuser password is not specified."
  - name: The password file is readable only by its owner
    run: |
      f=/home/learner/lab/gordon/db-password; [ -s "$f" ] && stat -c %a "$f"
    expect: "600"
  - name: "`db` runs `postgres:16-alpine` and accepts connections"
    run: |
      i=0; while [ $i -lt 20 ] && ! docker exec db pg_isready -U postgres -q 2>/dev/null; do sleep 1; i=$((i+1)); done
      docker inspect --format '{{.Config.Image}} {{.State.Status}} restarts={{.RestartCount}}' db
    expect: postgres:16-alpine running restarts=0
  - name: Its configuration names a file, not a password
    run: docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' db | grep '^POSTGRES_'
    expect: POSTGRES_PASSWORD_FILE=/run/secrets/db-password
  - name: "`db-data` and the read-only password file are mounted"
    run: docker inspect --format '{{range .Mounts}}{{println .Type (or .Name .Source) .Destination .RW}}{{end}}' db | grep . | sort
    expect: |-
      bind /home/learner/lab/gordon/db-password /run/secrets/db-password false
      volume db-data /var/lib/postgresql/data true
  - name: The password in your file logs in over the network
    run: |
      docker exec -e PGPASSWORD="$(cat /home/learner/lab/gordon/db-password)" db sh -c 'psql -h "$(hostname -i)" -U postgres -tAc "select 1"'
    expect: "1"
solution: |
  cd /home/learner/lab/gordon
  echo "exit $(docker inspect --format '{{.State.ExitCode}}' db): $(docker logs db 2>&1 | head -1)" > why.txt
  (umask 077; head -c 18 /dev/urandom | base64 > db-password)
  docker rm db
  docker run -d --name db \
    -v db-data:/var/lib/postgresql/data \
    -v /home/learner/lab/gordon/db-password:/run/secrets/db-password:ro \
    -e POSTGRES_PASSWORD_FILE=/run/secrets/db-password \
    postgres:16-alpine
```

```task
id: gordon-redact
title: What would Gordon's redaction miss?
goal: |
  `~/lab/gordon/portcullis` holds portcullis's source at the lesson's commit, with the `cmd/redact` command from the lesson already added.

  1. Build `lab/portcullis:2` from it with a Dockerfile of your own:
     - a static build of both commands in `golang:1.27-alpine`
     - a final image with nothing in it but the two binaries, `/portcullis-scan` and `/redact`, in one layer
     - running as user 65532
     - `/portcullis-scan` as its entrypoint, and `/scan` as its default argument, so `docker run --rm -v "$PWD:/scan:ro" lab/portcullis:2` scans the current directory with no arguments
  2. `~/lab/gordon/shop/.env` is a project's environment file. Write `~/lab/gordon/shop/missed.txt`: the names of the variables whose lines `redact` leaves unchanged, one per line, sorted.
hints:
  - "`go build -o /out/ ./cmd/...` builds every command under `cmd` into `/out/`. `CGO_ENABLED=0` makes them static."
  - "`FROM scratch` starts from nothing, and one `COPY --from=build` makes one layer."
  - "`ENTRYPOINT` is the program, `CMD` its default arguments. Both in JSON form."
  - "Run `redact` with `--entrypoint /redact` and the file on standard input. `grep -Fxf .env` keeps the output lines that appear, whole, in `.env`."
setup: |
  mkdir -p /home/learner/lab/gordon/portcullis /home/learner/lab/gordon/shop
  cd /home/learner/lab/gordon/portcullis
  [ -f go.mod ] || curl -fsSL https://codeload.github.com/docker/portcullis/tar.gz/a2eb85db2b08ca2c73739d87df4de58e99fe1b86 | tar -xz --strip-components=1
  mkdir -p cmd/redact
  cat > cmd/redact/main.go <<'GO'
  // Command redact copies standard input to standard output with every
  // secret that portcullis detects replaced by [REDACTED].
  package main

  import (
      "io"
      "os"

      "github.com/docker/portcullis"
  )

  func main() {
      in, err := io.ReadAll(os.Stdin)
      if err != nil {
          os.Exit(2)
      }
      os.Stdout.WriteString(portcullis.Redact(string(in)))
  }
  GO
  rm -f Dockerfile
  docker rmi -f lab/portcullis:2 >/dev/null 2>&1 || true
  cd /home/learner/lab/gordon/shop
  rm -f missed.txt
  A30=$(printf '%030d' 0 | tr 0 A)
  A27=$(printf '%027d' 0 | tr 0 A)
  P24=$(printf '%024d' 0 | tr 0 p)
  G52=$(printf '%052d' 0 | tr 0 a)
  cat > .env <<ENV
  REGISTRY_TOKEN=dckr_pat_${A27}
  CI_TOKEN=ghp_${A30}0uCPlr
  BACKUP_TOKEN=ghp_${A30}0uCPls
  MONGO_URL=mongodb://shop:${P24}@mongo:27017/shop
  REDIS_URL=redis://:${P24}@cache:6379/0
  LLM_KEY=gsk_${G52}
  ADMIN_PASSWORD=hunter2-hunter2
  JWT_SECRET=9b1c6f0e4d2a8b7c5e3f1a0d9c8b7a6f
  ENV
checks:
  - name: "`lab/portcullis:2` runs `/portcullis-scan /scan` as user 65532"
    run: docker image inspect --format '{{json .Config.Entrypoint}} {{json .Config.Cmd}} {{.Config.User}}' lab/portcullis:2
    expect: '["/portcullis-scan"] ["/scan"] 65532'
  - name: It's one layer with no shell in it
    run: |
      echo "$(docker image inspect --format '{{len .RootFS.Layers}}' lab/portcullis:2) layer, sh exit $(docker run --rm --pull never --entrypoint /bin/sh lab/portcullis:2 -c true >/dev/null 2>&1; echo $?)"
    expect: 1 layer, sh exit 127
  - name: "`/redact` redacts a GitHub token"
    run: |
      A30=$(printf '%030d' 0 | tr 0 A); echo "token ghp_${A30}0uCPlr here" | docker run --rm --pull never -i --entrypoint /redact lab/portcullis:2
    expect: token [REDACTED] here
  - name: "With no arguments, it scans `/scan` and finds secrets in `shop`"
    run: |
      cd /home/learner/lab/gordon/shop && docker run --rm --pull never -v "$PWD:/scan:ro" lab/portcullis:2 | cut -d: -f1,2 | tr '\n' ' '; docker run --rm --pull never -v "$PWD:/scan:ro" lab/portcullis:2 >/dev/null; echo "exit $?"
    expect: .env:1 .env:2 .env:4 .env:5 .env:6 exit 1
  - name: "`missed.txt` names the lines `redact` leaves alone"
    run: cat /home/learner/lab/gordon/shop/missed.txt
    expect: |-
      ADMIN_PASSWORD
      BACKUP_TOKEN
      JWT_SECRET
solution: |
  cd /home/learner/lab/gordon/portcullis
  cat > Dockerfile <<'DF'
  FROM golang:1.27-alpine AS build
  WORKDIR /src
  COPY . .
  RUN CGO_ENABLED=0 go build -trimpath -o /out/ ./cmd/...

  FROM scratch
  COPY --from=build /out/ /
  USER 65532
  ENTRYPOINT ["/portcullis-scan"]
  CMD ["/scan"]
  DF
  docker build -q -t lab/portcullis:2 .
  cd /home/learner/lab/gordon/shop
  docker run --rm -i --entrypoint /redact lab/portcullis:2 < .env | grep -Fxf .env | cut -d= -f1 | sort > missed.txt
```

```mistakes Common mistakes
- **Answering `a` to a harmless command.** It approves the whole tool for the conversation. The docs' own example runs `docker container prune -f` without a prompt after `a` on `docker ps -a`.
- **Treating the working directory as a sandbox.** Gordon reads files outside it, and reads don't ask.
- **Counting on redaction.** portcullis catches known token formats and connection-string passwords. A bare password or a random secret goes through as it is.
- **Passing secrets as `-e VAR=value`.** They end up in the container's configuration, where `docker inspect` and Gordon read them. Use a `_FILE` variable or a secret file.
- **Testing a Postgres password over `127.0.0.1` inside the container.** That's `trust` in the image's `pg_hba.conf`; any password works. Connect to the container's own address.
- **Changing `POSTGRES_PASSWORD` on an existing volume.** The image only reads it when it creates the database. The old password still works.
- **Expecting an unlocked admin setting to win.** With `locked: false`, a value the user has already changed stays.
- **Setting Gordon to "User Defined" for a Business organization.** It must be "Enabled" or "Always Enabled", after Docker Support activates it.
- **Reading the usage windows as sliding.** They reset at fixed UTC times: every 4 hours from 00:00, daily at 00:00, monthly on the 1st.
```
