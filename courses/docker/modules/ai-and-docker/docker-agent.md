---
id: docker-agent
title: Docker Agent
summary: "Docker Agent runs teams of AI agents described in YAML. Install it as a CLI plugin, write an agent with a model, instructions and toolsets, run it against Model Runner with and without tool approval, give it MCP tools, split work between a root agent and a sub-agent, catch configuration mistakes, push an agent to a registry and read the artifact, and serve it over an HTTP API and as an MCP server."
minutes: 36
objectives:
  - Explain what Docker Agent is, install it as a CLI plugin, and read what doctor, models and toolsets report
  - Write an agent file with models, instructions, toolsets and sub-agents, and read its canonical form with debug config
  - Run an agent against Docker Model Runner without the terminal UI, and decide which tool calls run with --yolo and --safety
  - Give agents MCP tools from a command or from the Docker MCP Catalog, and delegate between agents with transfer_task
  - Push an agent to a registry, read what the artifact holds, pull and run it, and serve it over the API and as an MCP server
sources:
  - title: Docker Agent
    url: https://docs.docker.com/ai/docker-agent/
resources:
  - title: "docker/docker-agent"
    url: https://github.com/docker/docker-agent
    kind: tool
    note: "The source, the releases this lesson installs from, and a folder of example agents."
  - title: "Docker Agent documentation"
    url: https://docker.github.io/docker-agent/
    kind: docs
    note: "The full configuration reference: every toolset type, model option, hook and flavor."
  - title: "Set up a model"
    url: https://docker.github.io/docker-agent/getting-started/set-up-a-model/
    kind: guide
    note: "API keys, local models and custom endpoints, the page the missing-key error points to."
  - title: "Example agents"
    url: https://github.com/docker/docker-agent/tree/main/examples
    kind: reference
    note: "Real agent files to read: single agents, teams, MCP tools and scripts."
  - title: "OCI artifacts"
    url: https://github.com/opencontainers/image-spec/blob/main/artifacts-guidance.md
    kind: spec
    note: "How a registry stores content that is not a container image, which is what a pushed agent is."
---

## What Docker Agent is

The last two lessons gave tools to MCP clients. Docker Agent is a client of its own, one that you describe in a file instead of writing code. The docs:

> Docker Agent is an open-source framework for building teams of specialized AI agents. Instead of prompting one generalist model, you define agents with specific roles and instructions that collaborate to solve problems. Run these agent teams from your terminal using any LLM provider. (from the docs)

An **agent** here is a model, a set of instructions and a set of tools. The model reads the conversation and either answers or asks for a tool call. Docker Agent runs the call and gives the result back to the model, and this loop goes on until the model answers. A **team** is several agents, one of which, the root, talks to you and hands work to the others.

The docs keep two AI features apart: "Docker Agent is a framework for building and running custom agent teams. For Docker's built-in AI assistant, see Gordon (`docker ai`)" (from the docs). Gordon is the last lesson of this module.

```diagram docker-agent
```

### Installing it

"Docker Agent is included in Docker Desktop 4.63 and later. In Docker Desktop versions 4.49 through 4.62, this feature was called cagent" (from the docs). The old name is still in paths and variables, as this lesson shows. Without Docker Desktop:

| Way | Command or place |
|---|---|
| Homebrew | `brew install docker-agent` |
| Winget | `winget install Docker.Agent` |
| A release binary | `docker-agent-linux-arm64` and others, from GitHub releases |
| From source | the repository's build instructions |

"The `docker-agent` binary should be copied to `~/.docker/cli-plugins` and then can be used with the `docker agent` command. Alternatively, it can be used as a standalone binary" (from the docs). The sandbox has release v1.145.0 in the system plugin folder, `/usr/local/libexec/docker/cli-plugins`, checked against its SHA-256 when the image was built. The first command in a new home directory prints a welcome:

```console runnable
$ docker agent version

Welcome to docker agent! 🚀

For any feedback, please visit: https://docker.qualtrics.com/jfe/form/SV_cNsCIg92nQemlfw

We collect anonymous usage data to help improve docker agent. To disable:
  - Set environment variable: TELEMETRY_ENABLED=false

docker agent version v1.145.0
Commit: 502549c3bb4b2647ffc81fdd5f9ebec29b4dd42d
```

The welcome goes to standard error, once: the command creates `~/.config/cagent/.cagent_first_run` and does not print it again. It is printed even with `TELEMETRY_ENABLED=false`. The sandbox's login shell sets `TELEMETRY_ENABLED=false`, which turns off the usage data; its debug log says `telemetry_msg="Auto-initialized telemetry" enabled=false`. Because the welcome is on standard error, `docker agent … | yq` works on the first run too.

### The commands

`docker agent --help` groups them:

```console runnable
$ docker agent --help
…
Core Commands:
  getting-started Learn docker agent with a hands-on interactive tour
  run             Run an agent
  setup           Interactively set up a model (built-in provider, local, custom endpoint, or Claude Code)
  share           Share agents

Diagnose Commands:
  doctor          Diagnose model and credential setup
  models          List available models
  toolsets        List built-in toolset types

Advanced Commands:
  alias           Manage aliases
  board           Orchestrate agents on a Kanban board
  debug           Debug tools
  eval            Run evaluations for an agent
  new             Create a new agent configuration
  plans           Manage shared plans
  sandbox         Manage docker-agent sandbox settings
  serve           Start an agent as a server
  sessions        Inspect recorded sessions
…
Flags:
      --cache-dir string    Override the cache directory (default: ~/Library/Caches/cagent on macOS)
      --config-dir string   Override the config directory (default: ~/.config/cagent)
      --data-dir string     Override the data directory (default: ~/.cagent)
  -d, --debug               Enable debug logging
      --log-file string     Path to debug log file (default: ~/.cagent/cagent.debug.log; only used with --debug)
  -o, --otel                Enable OpenTelemetry tracing
```

(The usage lines and the `version` command cut.) The three folders are worth knowing before anything else:

| Folder | Default | What goes there |
|---|---|---|
| config | `~/.config/cagent` | `config.yaml`, the first-run marker, a random `user-uuid`, and `.env` when `docker agent setup` stores a key |
| data | `~/.cagent` | `session.db`, every conversation; `store`, pulled agents; the debug log |
| cache | `~/Library/Caches/cagent` on macOS | cached downloads |

The help printed the macOS default for the cache even on this Linux node.

### What it finds: doctor, models and toolsets

`docker agent doctor` reports what the tool can use. On the node, with Model Runner installed as in the first lesson and no API keys:

```console runnable
$ docker agent doctor
User configuration
  /home/learner/.config/cagent/config.yaml: ok

Model provider credentials
  PROVIDER         STATUS    CREDENTIAL                           SOURCE
  anthropic        not set   ANTHROPIC_API_KEY                    -
  openai           not set   OPENAI_API_KEY                       -
  chatgpt          not set   CHATGPT_OAUTH_TOKEN                  -
  github-copilot   not set   GITHUB_TOKEN (+1 more)               -
  google           not set   GOOGLE_API_KEY (+2 more)             -
  mistral          not set   MISTRAL_API_KEY                      -
…
  amazon-bedrock   not set   AWS_BEARER_TOKEN_BEDROCK (+3 more)   -
  opencode-zen     not set   OPENCODE_API_KEY                     -
  opencode-go      not set   OPENCODE_API_KEY                     -

Docker Model Runner
  Status: reachable, 5 model(s) pulled:
    - docker.io/ai/nomic-embed-text-v1.5:latest
    - docker.io/ai/qwen3:0.6B-Q4_K_M
    - docker.io/ai/smollm2:360M-Q4_K_M
    - docker.io/lab/smollm2:ctx1k
    - docker.io/lab/smollm2:ctx2k

Model auto-selection
  auto -> dmr/docker.io/ai/qwen3:0.6B-Q4_K_M

No issues found.
```

(Eleven providers cut: openrouter, baseten, ovhcloud, groq, fireworks, deepseek, cerebras, together, huggingface, moonshot and vercel, each with its variable.) Three parts:

- **Model provider credentials.** Each provider and the environment variable it reads its key from. `not set` everywhere: this node has no cloud keys.
- **Docker Model Runner.** `dmr` is the provider name for Model Runner. The tool found the runner and listed its models.
- **Model auto-selection.** With no key, `auto` means a local model. It chose `qwen3:0.6B-Q4_K_M`, a 0.6-billion-parameter model that can call tools, which this lesson uses for every run. It is 484 MB; `docker model pull ai/qwen3:0.6B-Q4_K_M` took 2 minutes 22 seconds on the node.

`docker agent models` shows the default model for providers it has credentials for:

```console runnable
$ docker agent models
PROVIDER   MODEL             DEFAULT
dmr        ai/qwen3:latest   *
```

`ai/qwen3:latest` is 5 GB. Every file in this lesson names its model, so this default does not come into play.

`docker agent toolsets` lists the kinds of tools an agent can be given:

```console runnable
$ docker agent toolsets
TYPE                SUMMARY
a2a                 Connect to remote agents via the Agent-to-Agent (A2A) protocol
api                 Create custom tools that call HTTP APIs
background_agents   Dispatch work to sub-agents concurrently and collect results
background_jobs     Run and manage long-running shell commands
environment         Report the OS and resolved shell (read-only, no arguments)
fetch               Read content from HTTP/HTTPS URLs
file                Read, write, and edit individual files
filesystem          Read, write, list, search, and navigate files and directories
git                 Read-only git repository inspection: status, log, branches, show, blame
lsp                 Connect to Language Server Protocol servers for code intelligence
mcp                 Extend agents with external tools via the Model Context Protocol
mcp_catalog         Discover and activate remote MCP servers from the Docker MCP Catalog
memory              Persistent key-value storage for cross-session recall
model_picker        Let the agent pick between several models per turn
open_url            Open a fixed URL in the user's default browser
openapi             Generate tools automatically from an OpenAPI specification
plan                Shared persistent scratchpad for multi-agent collaboration
rag                 Search document knowledge bases with hybrid retrieval (RAG)
scheduler           Schedule instructions to run at a time or on a recurring interval
script              Define custom shell scripts as named tools with typed parameters
session_context     Reference a previous session as context in the current one
shell               Execute shell commands in the user's environment
tasks               Persistent task database with priorities and dependencies
think               Step-by-step reasoning scratchpad for planning
todo                Manage a task list for complex multi-step workflows
user_prompt         Ask the user questions and collect interactive input
webhook             Send outbound notifications (Slack, Discord, Telegram, IFTTT, Teams, and more)
```

Twenty-seven types. A toolset is one entry under an agent's `toolsets:`; each gives the model one or more tools.

## An agent file

An agent is a YAML file. This one, `agent.yaml`, answers questions about the machine:

```yaml
agents:
  root:
    model: local
    description: A small helper that runs shell commands
    instruction: |
      You answer in one short sentence.
      When the user asks about the system, run a shell command to find out.
    toolsets:
      - type: shell

models:
  local:
    provider: dmr
    model: ai/qwen3:0.6B-Q4_K_M
    max_tokens: 512
    provider_opts:
      context_size: 4096
```

Line by line:

- **`agents:`** a map of agents by name. `root` is the one you talk to.
- **`model: local`** a name defined under `models:`, or a `provider/model` string written in place, shown below.
- **`description:`** a one-line summary. Other agents read it to decide whom to hand work to, and the servers later in this lesson show it to clients.
- **`instruction:`** the system prompt: what this agent is and how it behaves.
- **`toolsets:`** the tools. `type: shell` gives one tool, `shell`, which runs a command.
- **`models.local.provider: dmr`** Docker Model Runner. Other providers are `anthropic`, `openai`, `google` and the ones `doctor` listed.
- **`model: ai/qwen3:0.6B-Q4_K_M`** the model's name for that provider, the same reference `docker model pull` takes.
- **`max_tokens: 512`** the longest answer, in tokens.
- **`provider_opts.context_size: 4096`** an option for the provider. For `dmr` it sets the context the runner loads the model with.

The docs' shorter form, "A basic structure", names models in place:

```yaml
agents:
  root:
    model: claude-sonnet-4-0
    description: Brief role summary
    instruction: |
      Detailed instructions for this agent...
    sub_agents: [helper]

  helper:
    model: gpt-5-mini
    description: Specialist agent role
    instruction: |
      Instructions for the helper agent...
```

### The canonical form: `debug config`

`docker agent debug config <file>` reads a file the way `run` does and prints it back, with every default and name filled in. It does not start the model or the tools, so it is quick and safe to run anywhere. A file with comments:

```yaml
# The team's system helper.
agents:
  root:
    model: local   # defined below
    description: Answers questions about this machine
    instruction: Run a shell command to find out.
    toolsets:
      - type: shell
models:
  local:
    provider: dmr
    model: ai/smollm2:360M-Q4_K_M
```

```console runnable
$ docker agent debug config commented.yaml
version: "16"
agents:
  root:
    name: root
    model: local
    description: Answers questions about this machine
    toolsets:
    - type: shell
      remote:
        url: ""
      api_config: {}
      webhook_config: {}
    instruction: Run a shell command to find out.
models:
  local:
    provider: dmr
    model: ai/smollm2:360M-Q4_K_M
metadata: {}
```

What changed:

- **`version: "16"`** the configuration format version, added.
- **`name: root`** each agent's key, copied into it.
- **`remote`, `api_config`, `webhook_config`** empty settings of every toolset, written out.
- **`metadata: {}`** a section for author, license and such, empty.
- **The comments are gone**, and the fields are in the tool's order.

A model written in place becomes an entry of its own, named by the whole string:

```yaml
agents:
  root:
    model: dmr/ai/qwen3:0.6B-Q4_K_M
    description: A model named inline
    instruction: hi
```

```console runnable
$ docker agent debug config inline.yaml
version: "16"
agents:
  root:
    name: root
    model: dmr/ai/qwen3:0.6B-Q4_K_M
    description: A model named inline
    instruction: hi
models:
  dmr/ai/qwen3:0.6B-Q4_K_M:
    provider: dmr
    model: ai/qwen3:0.6B-Q4_K_M
metadata: {}
```

The canonical form is JSON-friendly YAML, so `yq` and `jq` can answer questions about a file:

```console runnable
$ docker agent debug config commented.yaml | yq -o=json | jq -c '{agents: (.agents|keys), models: (.models|keys), tools: [.agents.root.toolsets[].type]}'
{"agents":["root"],"models":["local"],"tools":["shell"]}
```

This is also exactly what gets pushed to a registry, as the section on sharing shows.

## Running an agent

`docker agent run agent.yaml` opens a terminal UI: a chat with the agent. `--exec` runs without it, for scripts and for this lesson. The arguments after the file are messages; `-` reads the message from standard input.

```console runnable
$ time docker agent run --exec agent.yaml 'What is 2 plus 2?' </dev/null
Okay, the user is asking "What is 2 plus 2?" so I need to answer that. Since they're asking a straightforward math question, I should just give them the correct answer. But wait, the instructions say to run a shell command if the user is asking about the system. However, in this case, the question i…
The answer is 4.
real	0m27.040s
```

(The rest of the reasoning line cut.) qwen3 is a reasoning model: it writes its thinking before its answer, and `--exec` prints both. The last line is the answer, after 27 seconds on the node's CPU. `docker model ps` afterwards showed `qwen3:0.6b-q4_k_m  llama.cpp  completion  4 minutes from now`, and `docker stats` put the runner at 970.8 MiB.

### Tool calls and who approves them

Ask something that needs the shell, and the model asks for a tool call. By default Docker Agent asks you first. With `--exec` and standard input at `/dev/null`, there is no one to answer:

```console runnable
$ docker agent run --exec agent.yaml 'Which CPU architecture is this machine? Use uname -m.' </dev/null
…
🛠️ Tool call requires confirmation 🛠️

Calling shell(cmd: "uname -m")

Can I run this tool? ([y]es/[b]alanced/[a]ll/[n]o): 
shell response → "The user rejected the tool call."
…
I couldn't execute the command. Could you please provide more details about the machine or the system you're referring to?
```

(The model's reasoning cut.) The empty answer counted as no, and the model was told `The user rejected the tool call.` The four choices are yes to this call, switch to `balanced` for the rest of the session, approve all, or no.

`--yolo` approves every call:

```console runnable
$ docker agent run --exec --yolo agent.yaml 'Which CPU architecture is this machine? Use uname -m.' </dev/null
Okay, the user is asking which CPU architecture their machine uses and wants to know that with the command uname -m. …

Calling shell(
  cmd: "uname -m"
  cwd: "."
)

shell response → "aarch64"
Okay, the user asked which CPU architecture their machine is using, and I used the uname -m command. The response came back as aarch64. …
The machine uses ARM64 architecture.
real	0m13.291s
```

The call, its arguments, the tool's response and then the answer. `--yolo` is "same as `--safety autonomous`" (from the help). `--safety` has four modes, in the help's words:

| Mode | What it does |
|---|---|
| `strict` | ask for everything |
| `balanced` | auto-approve safe calls |
| `restricted` | auto-approve safe calls, deny the rest — for unattended runs |
| `autonomous` | approve everything |

`restricted` is the mode for a script: nothing waits for an answer, and only calls the tool thinks are safe run. `uname -m` counted as safe:

```console runnable
$ docker agent run --exec --safety restricted agent.yaml 'Which CPU architecture is this machine? Use uname -m.' </dev/null
…
shell response → "aarch64"
…
The machine uses aarch64 architecture.
```

`--yolo` on a machine with anything valuable on it lets a model run any command it produces. The next lesson, Docker Sandboxes, exists for that: `run --sandbox` runs the agent inside a sandbox instead.

### Events as JSON

`--json` prints every event as one JSON line, for programs that drive the agent:

```console runnable
$ docker agent run --exec --json agent.yaml 'Say ok.' </dev/null
{"agent_name":"root","timestamp":"2026-09-29T01:16:59.436167169Z","type":"team_info","available_agents":[{"name":"root","description":"A small helper that runs shell commands","provider":"dmr","model"…
{"agent_name":"root","timestamp":"2026-09-29T01:16:59.43617771Z","type":"mcp_init_started"}
{"agent_name":"root","timestamp":"2026-09-29T01:16:59.436456544Z","type":"mcp_init_finished"}
{"agent_name":"root","timestamp":"2026-09-29T01:16:59.436457919Z","type":"toolset_info","available_tools":1,"loading":false}
{"timestamp":"2026-09-29T01:16:59.436501169Z","type":"user_message","message":"Say ok.","session_id":"ce6dbae2-2687-4578-b4a1-39978ec76aff","session_position":0}
{"agent_name":"root","timestamp":"2026-09-29T01:16:59.436502627Z","type":"stream_started","session_id":"ce6dbae2-2687-4578-b4a1-39978ec76aff"}
…
{"timestamp":"2026-09-29T01:16:59.436541419Z","type":"agent_info","agent_name":"root","model":"dmr/ai/qwen3:0.6B-Q4_K_M","description":"A small helper that runs shell commands"}
{"agent_name":"root","timestamp":"2026-09-29T01:16:59.758644419Z","type":"agent_choice_reasoning","content":"Alright","session_id":"ce6dbae2-2687-4578-b4a1-39978ec76aff","message_id":"c1918544-5549-45…
{"agent_name":"root","timestamp":"2026-09-29T01:16:59.794479419Z","type":"agent_choice_reasoning","content":",","session_id":"ce6dbae2-2687-4578-b4a1-39978ec76aff","message_id":"c1918544-5549-45c4-8c4…
…
```

(Lines cut at 200 characters, and the rest of the stream cut.) `team_info` lists the agents; `toolset_info` counts the tools, here one; `agent_choice_reasoning` streams the reasoning one token at a time, and `agent_choice` the answer. Every session is also stored in `~/.cagent/session.db`, and `--session -1` continues the last one.

### Other run flags worth knowing

From `docker agent run --help`, the ones you will reach for:

| Flag | What it does |
|---|---|
| `-a, --agent` | the agent to talk to, instead of the first one |
| `--model [agent=]provider/model` | replace an agent's model for this run |
| `--env-from-file` | read variables, such as API keys, from a file |
| `--working-dir` | the folder tools start in |
| `--prompt-file` | append a file to the prompt |
| `--attach` | attach an image to the message |
| `--hook-pre-tool-use`, `--hook-post-tool-use` and other `--hook-*` | run a command around tool calls and other events |
| `--sandbox`, `--cloud` | run the agent in a Docker sandbox, local or cloud |
| `-w, --worktree` | run in a fresh git worktree, so changes stay out of your checkout |
| `--dry-run` | "Initialize the agent without executing anything" |

`--dry-run` is less dry than it sounds: it creates the model provider, and for `dmr` that pulls a missing model. A dry run on this node printed `Model ai/qwen3:0.6B-Q4_K_M pulled successfully.` before `Dry run mode enabled`. `debug config` is the check that never downloads.

## Tools from MCP servers

`type: mcp` gives an agent the tools of an MCP server, in two ways. This file uses both:

```yaml
agents:
  root:
    model: local
    description: Uses MCP tools
    instruction: |
      Use your tools to answer. Reply with the tool's result only.
    toolsets:
      - type: mcp
        command: docker
        args: ["run", "-i", "--rm", "--network", "none", "lab/shout-mcp:2"]
        tools: ["shout"]
      - type: mcp
        ref: docker:time

models:
  local:
    provider: dmr
    model: ai/qwen3:0.6B-Q4_K_M
    max_tokens: 1024
    provider_opts:
      context_size: 4096
```

- **`command` and `args`** start the server as a process and talk to it over standard input and output: here the `shout` server image from the last lesson, run with no network.
- **`tools: ["shout"]`** keeps only the tools named. The server also has `whoami`, and the agent never sees it.
- **`ref: docker:time`** a server from the Docker MCP Catalog, by its catalog name.

`docker agent debug toolsets` starts every toolset, lists the tools and stops them. It also creates the model provider, so it pulls the model if it is missing; here it was already pulled. With `--debug --log-file`, the log shows what happened to `whoami`:

```console runnable
$ docker agent debug toolsets --debug --log-file debug.log tools.yaml
3 tool(s) for root:
 + shout - Return the text in upper case
 + convert_time - Convert time between timezones
 + get_current_time - Get current time in a specific timezones
$ grep -E 'MCP|Filtering' debug.log
…level=DEBUG msg="MCP catalog not modified (ETag match)"
…level=DEBUG msg="Creating Stdio MCP toolset" command=docker args="[run -i --rm --network none lab/shout-mcp:2]"
…level=DEBUG msg="Creating Stdio MCP toolset" command=docker args=[]
…
…level=DEBUG msg="Added MCP tool" tool=shout
…level=DEBUG msg="Added MCP tool" tool=whoami
…level=DEBUG msg="Listed MCP tools" count=2 server=docker
…level=DEBUG msg="Filtering out tool" tool=whoami
…
```

(Timestamps and other lines cut.) The processes while the toolsets started show what `ref: docker:time` is:

```console runnable
$ ps -eo pid,ppid,args
…
  81073   80991 docker run -i --rm --network none lab/shout-mcp:2
  81074   80991 docker mcp gateway run --servers time --catalog https://desktop.docker.com/mcp/catalog/v3/catalog.yaml --secrets /tmp/mcp-secrets-80991-1103953643 --config /tmp/mcp-config-80991-1522871879
…
  81203   81112 docker run --rm -i --init --security-opt no-new-privileges --cpus 1 --memory 2Gb --pull never -l docker-mcp=true -l docker-mcp-tool-type=mcp -l docker-mcp-name=time -l docker-mcp-transport=stdio mcp/time@sha256:9c46a918633fb474bf8035e3ee90ebac6bcf2b18ccb00679ac4c179cba0ebfcf
```

(Other processes cut.) A `docker:` reference is an MCP Gateway, the last lesson's, started with `--servers time` from Docker's catalog, with temporary secret and configuration files. The gateway then ran `mcp/time` with its usual limits and labels. So `ref: docker:` needs the `docker mcp` plugin, and the server gets the gateway's protections; a `command` toolset gets whatever its command line says.

A run with both:

```console runnable
$ docker agent run --exec --yolo tools.yaml 'Shout the word docker.' </dev/null
…
Calling shout(text: "docker")

shout response → "DOCKER"
…
DOCKER
$ docker agent run --exec --yolo tools.yaml 'What time is it now in Asia/Tokyo?' </dev/null
…
Calling get_current_time(timezone: "Asia/Tokyo")

get_current_time response → (
  datetime: "2026-09-29T10:16:20+09:00"
  is_dst: false
  timezone: "Asia/Tokyo"
)
…
The current time in Asia/Tokyo is 10:16.
```

After each run, `docker ps -a` showed neither server: both ran with `--rm` and ended with the agent.

### Built-in toolsets and scripts

Most toolset types need no server. This file gives one agent several:

```yaml
    toolsets:
      - type: think
      - type: todo
      - type: memory
        path: ./memory.db
      - type: filesystem
      - type: shell
      - type: fetch
      - type: script
        shell:
          disk_free:
            cmd: df -h /
            description: Show free space on the root filesystem
          greet:
            cmd: echo "hello $NAME"
            description: Greet someone
            args:
              NAME:
                type: string
                description: Who to greet
            required: [NAME]
```

```console runnable
$ docker agent debug toolsets kit.yaml
23 tool(s) for root:
 + think - Use the tool to think about something. It will not obtain new information or change the database, but just append the thought to the log. Use it when complex reasoning or some cache memory is needed.
 + create_todo - Create a new todo item with a description
 + create_todos - Create a list of new todo items with descriptions
 + update_todos - Update the status of one or more todo item(s)
 + list_todos - List all current todos with their status
 + add_memory - Add a new memory to the database
 + get_memories - Retrieve all stored memories
 + delete_memory - Delete a specific memory by ID
 + search_memories - Search memories by keywords and/or category. More efficient than retrieving all memories.
 + update_memory - Update an existing memory's content and/or category by ID
 + directory_tree - Get a recursive tree view of files and directories as a JSON structure.
 + edit_file - Make line-based edits to a text file. Each edit replaces exact line sequences with new content.
 + list_directory - Get a detailed listing of all files and directories in a specified path.
 + read_file - Read the contents of a file from the file system. By default the complete file is returned; for text files the optional line (1-based start line) and limit (maximum number of lines) arguments select a line range. Supports text files and images (jpg, png, gif, webp). Images are returned as image content that you can view directly.
 + read_multiple_files - Read the contents of multiple files simultaneously.
 + search_files_content - Searches for text or regex patterns in the content of files matching a GLOB pattern.
 + write_file - Create a new file or completely overwrite an existing file with new content.
 + create_directory - Create one or more new directories or nested directory structures.
 + remove_directory - Remove one or more empty directories.
 + shell - Executes the given shell command with sh on Linux. If unsure which shell syntax to use, call get_environment_info first.
 + fetch - Fetch HTTP/HTTPS URLs; return response bodies and metadata.
 + disk_free - Show free space on the root filesystem
 + greet - Greet someone
```

One toolset can be many tools: `filesystem` alone is nine. A model sees every name and description on every turn, so give an agent only what its job needs. The `script` toolset turns each named command into a tool, and its `args` become the tool's parameters. `--json` shows the schema the model receives:

```console runnable
$ docker agent debug toolsets --json kit.yaml | jq -c '.. | objects | select(.name == "greet")'
{"name":"greet","category":"shell","description":"Greet someone","parameters":{"properties":{"NAME":{"description":"Who to greet","type":"string"}},"required":["NAME"],"type":"object"},"annotations":{"idempotentHint":false,"readOnlyHint":false},"outputSchema":{"type":"string"}}
```

The arguments reach the command as environment variables. With `cmd: echo "hello $NAME from $(hostname)"`:

```console runnable
$ docker agent run --exec --yolo greet.yaml 'Greet Ada with your tool.' </dev/null
Calling greet(NAME: "Ada")

greet response → "hello Ada from node1\n"
…
hello Ada from node1
```

(Reasoning cut.) The command ran in a shell on the node, as the shell toolset does. `memory.db` did not exist after `debug toolsets`: listing the tools did not create it.

## Teams

A team is agents that hand work to each other. The docs' example splits debugging between two:

```yaml
agents:
  root:
    model: openai/gpt-5-mini # Change to the model that you want to use
    description: Bug investigator
    instruction: |
      Analyze error messages, stack traces, and code to find bug root causes.
      Explain what's wrong and why it's happening.
      Delegate fix implementation to the fixer agent.
    sub_agents: [fixer]
    toolsets:
      - type: filesystem
      - type: mcp
        ref: docker:duckduckgo

  fixer:
    model: anthropic/claude-sonnet-4-5 # Change to the model that you want to use
    description: Fix implementer
    instruction: |
      Write fixes for bugs diagnosed by the investigator.
      Make minimal, targeted changes and add tests to prevent regression.
    toolsets:
      - type: filesystem
      - type: shell
```

(from the docs) How it works, in the docs' words: "You interact with the _root agent_, which can delegate work to sub-agents you define. Each agent: Uses its own model and parameters; Has its own context (agents don't share knowledge); Can access built-in tools like todo lists, memory, and task delegation; Can use external tools via MCP servers" (from the docs). And "Sub-agents can have their own sub-agents for deeper hierarchies" (from the docs). Two agents can use two providers: the example's root runs on OpenAI and its fixer on Anthropic.

A local team to watch the hand-off, `team.yaml`:

```yaml
agents:
  root:
    model: local
    description: Coordinator
    instruction: |
      You never answer yourself. Hand every request to the shouter agent.
    sub_agents: [shouter]
  shouter:
    model: local
    description: Repeats the user's text in capital letters
    instruction: |
      Repeat the text you are given in capital letters and nothing else.

models:
  local:
    provider: dmr
    model: ai/qwen3:0.6B-Q4_K_M
    max_tokens: 1024
    provider_opts:
      context_size: 4096
```

```console runnable
$ docker agent run --exec --yolo team.yaml 'hello world' </dev/null
…
Calling transfer_task(
  agent: "shouter"
  expected_output: "HELLO WORLD"
  task: "repeat the user's text in capital letters"
)

Okay, the user said "Please proceed." So my task is to repeat the user's text in capital letters. …
HELLO WORLD

transfer_task response → "HELLO WORLD"
…
HELLO WORLD
```

(Reasoning cut.) `sub_agents` gave the root a tool, `transfer_task`, with three arguments: which agent, the task, and the expected output. The shouter's reasoning begins `the user said "Please proceed."`: it started a conversation of its own from the task, and the words `hello world` reached it only through the root's `expected_output`. Its answer became the tool's response, and the root answered with it. The shouter's `description` is what the root read to choose it.

`--agent shouter` talks to the shouter directly. `--agent nobody` with `--dry-run` printed `Dry run mode enabled. Agent initialized but will not execute.` and exited 0: a dry run does not check the agent name.

## Mistakes it catches

Three broken files, and what `run` said about them:

```console runnable
$ docker agent run --dry-run bad1.yaml
parsing config file
[1:1] unknown field "descripton"
>  1 | descripton: typo in a field name
       ^
   2 | instruction: hi
   3 | model: local
$ docker agent run --dry-run bad2.yaml
agent 'root' references non-existent model 'missing'
$ docker agent run --dry-run bad3.yaml
agent 'root' references non-existent sub-agent 'nobody'
```

(Colors removed.) Each exited 1. A misspelled field is an error, not a silently ignored key. In `bad1.yaml` it was the fourth line, under `root:`; the `[1:1]` and the lines shown count from the start of the agent's own fields. A model name missing from `models:` (`bad2.yaml`) and a sub-agent that is not defined (`bad3.yaml`) are caught before anything runs. `docker agent debug config` printed the same three errors, each with exit 1, without creating the model provider.

A model with no key:

```console runnable
$ docker agent run --dry-run --model openai/gpt-5-mini agent.yaml
The following environment variables must be set:
 - OPENAI_API_KEY

Provide them using any of these sources:
 - Shell environment:      export OPENAI_API_KEY=<value>
 - Env file:               docker agent run --env-from-file <file> ...
 - Docker Agent env file:  docker agent setup (stores the key in ~/.config/cagent/.env)

See https://docs.docker.com/ai/docker-agent/guides/secrets/ for details.

No API key? Run a local model instead: docker agent run --model dmr/ai/qwen3 ...
(the model is pulled on first use; `docker model ls` shows models already pulled)
Or run `docker agent setup` to configure a provider or local model interactively.
Step-by-step model setup (API key or local): https://docker.github.io/docker-agent/getting-started/set-up-a-model/
```

Exit 1. `--model` replaced the file's model for the run, and the check for the key came before anything else. The docs' way to set keys:

```console
$ export ANTHROPIC_API_KEY=<your_key>  # For Claude models
$ export OPENAI_API_KEY=<your_key>     # For OpenAI models
$ export GOOGLE_API_KEY=<your_key>     # For Gemini models
```

(from the docs) `run --exec` with the same missing key also exits 1. A model that cannot be pulled fails the same way at start. `serve mcp` with `model: ai/nosuchmodel:1` printed `Pulling model ai/nosuchmodel:1...`, then `Failed to pull model: … pull access denied, repository does not exist or may require authorization` and `failed to load agents: failed to pull model ai/nosuchmodel:1`, with the advice to `docker model pull` it by hand, and exited.

## Aliases and new agents

An alias is a short name for a file or a registry reference:

```console runnable
$ docker agent alias add sysinfo /home/learner/dm/ag/agent.yaml
Alias 'sysinfo' created successfully
  Alias: sysinfo
  Agent: /home/learner/dm/ag/agent.yaml

You can now run: docker agent run sysinfo
$ docker agent alias ls
Registered aliases (1):

  sysinfo → /home/learner/dm/ag/agent.yaml

Run an alias with: docker agent run <alias>
$ docker agent alias rm sysinfo
Alias 'sysinfo' removed successfully
```

`docker agent new "a web scraper that extracts product prices"` asks a model to write an agent file for you. Its `--max-iterations` is the most agent loop turns: "default: 20 for DMR, unlimited for other providers" (from the help). A small local model writes poor files; read and `debug config` what it makes. `docker agent run coder` runs a built-in coding agent, and `docker agent run` with no file uses the project's configuration or a built-in default agent.

## Sharing agents through a registry

"Agent configurations are packaged as OCI artifacts. Push and pull them like container images" (from the docs):

```console
$ docker agent share push ./debugger.yaml myusername/debugger
$ docker agent share pull myusername/debugger
```

(from the docs) "Use Docker Hub or any OCI-compatible registry. Pushing creates the repository if it doesn't exist yet" (from the docs). With a registry on the node:

```console runnable
$ docker run -d --name registry -p 5000:5000 registry:3
…
$ docker agent share push ./agent.yaml localhost:5000/lab/agents/sysinfo:v1
Pushing agent ./agent.yaml to localhost:5000/lab/agents/sysinfo:v1
Successfully pushed artifact to localhost:5000/lab/agents/sysinfo:v1
```

Plain HTTP to `localhost` worked without any setting. What the registry holds:

```console runnable
$ crane manifest --insecure localhost:5000/lab/agents/sysinfo:v1 | jq .
{
  "annotations": {
    "io.docker.agent.version": "v1.145.0",
    "io.docker.cagent.version": "v1.145.0",
    "org.opencontainers.image.created": "2026-09-29T01:17:00Z",
    "org.opencontainers.image.description": "OCI artifact containing agent.yaml"
  },
  "artifactType": "application/vnd.docker.agent.config.v1+json",
  "config": {
    "mediaType": "application/vnd.docker.container.image.v1+json",
    "size": 233,
    "digest": "sha256:7a82015da81717827c604cc1b08c12c1b4a43f1a647840f4f5f4092a28c6b383"
  },
  "layers": [
    {
      "mediaType": "application/vnd.docker.image.rootfs.diff.tar.gzip",
      "size": 326,
      "digest": "sha256:91ebb5670a6f3031342daebbcb17d6f017c07d77dc8e02612951fbe470f1c3c2"
    }
  ],
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "schemaVersion": 2
}
```

- **`artifactType`** `application/vnd.docker.agent.config.v1+json`: this is how a registry, or a tool, knows the artifact is an agent and not an image.
- **`annotations`** the version that pushed it, under the new name and the old one (`cagent`), the time, and the file name in a description.
- **`config`** an image config media type, with almost nothing in it.
- **`layers`** one, 326 bytes, labelled as a gzipped tar.

```console runnable
$ crane config --insecure localhost:5000/lab/agents/sysinfo:v1
{"architecture":"","created":"0001-01-01T00:00:00Z","history":[{"created":"0001-01-01T00:00:00Z"}],"os":"","rootfs":{"type":"layers","diff_ids":["sha256:2989d2a11dc33fc79872bcc87479213d90acf2fc00aeab6219e3f763e5cf3d93"]},"config":{}}
```

No architecture, no OS, a zero time. The layer is not a tar, despite its media type:

```console runnable
$ crane blob --insecure localhost:5000/lab/agents/far@sha256:6998743621848f3bf3629d276ad1db44413b958a61464bfb054db975ac5ebb6e | tar -tzvf -
tar: invalid tar magic
$ crane blob --insecure localhost:5000/lab/agents/commented@sha256:0374180a13e2c0e084fdeab00fc99105c965a0844a24fb1f2c3f1d33b04ea65e | gzip -dc
version: "16"
agents:
  root:
    name: root
    model: local
    description: Answers questions about this machine
    toolsets:
    - type: shell
      remote:
        url: ""
      api_config: {}
      webhook_config: {}
    instruction: Run a shell command to find out.
models:
  local:
    provider: dmr
    model: ai/smollm2:360M-Q4_K_M
metadata: {}
$ crane blob --insecure localhost:5000/lab/agents/commented@sha256:0374180a13e2c0e084fdeab00fc99105c965a0844a24fb1f2c3f1d33b04ea65e | gzip -dc | diff - <(docker agent debug config commented.yaml) && echo same-as-debug-config
same-as-debug-config
```

The layer is the agent's canonical form, gzipped: `commented.yaml`'s comments are not in the registry. The config's `diff_ids` entry is the SHA-256 of that YAML, as for an image layer's uncompressed tar:

```console runnable
$ crane blob --insecure localhost:5000/lab/agents/commented@$d | gzip -dc | sha256sum
f400bcb9e99675330619af9d2c6e023b038f997462f83d7a24f2c40d721f1988  -
$ crane config --insecure localhost:5000/lab/agents/commented:v1 | jq -r '.rootfs.diff_ids[0]'
sha256:f400bcb9e99675330619af9d2c6e023b038f997462f83d7a24f2c40d721f1988
```

(`$d` is the layer digest from the manifest.) So to check that a registry has the current version of a file, compare the layer with `debug config` of the file, not with the file.

`share push --encrypt --key <key>` also embeds "an encrypted copy of the agent in the annotations" (from the help), and `share pull --key` takes the "Key used to verify the agent" (from the help). The key can be a PEM or OpenSSH key or a shared secret, inline or as `file://<path>`, or in `DOCKER_AGENT_ENCRYPT_KEY`.

### Pulling and running a pushed agent

A registry reference runs like a file:

```console runnable
$ docker agent run --exec --yolo localhost:5000/lab/agents/sysinfo:v1 'Which kernel release is this? Use uname -r.' </dev/null
…
shell response → "6.12.76-linuxkit"
…
The kernel release is 6.12.76-linuxkit.
```

`share pull` writes the file into the current folder, named from the reference:

```console runnable
$ docker agent share pull localhost:5000/lab/agents/sysinfo:v1
Pulling agent localhost:5000/lab/agents/sysinfo:v1
Agent saved to localhost:5000_lab_agents_sysinfo:v1.yaml
```

The file holds the canonical form. A second pull, after a line was added to that file, printed the same two lines and wrote the file again: the added line was gone. `--force`, "Force pull even if the configuration already exists locally" (from the help), printed the same. A pull replaces a local edit without asking.

Both keep a copy under `~/.cagent/store`:

```console runnable
$ ls ~/.cagent/store
refs
sha256-6daf5518159f5d65d8cbf488b6cdc4c435a9609f05a7c29f6ab91c75bd25537b.json
sha256-6daf5518159f5d65d8cbf488b6cdc4c435a9609f05a7c29f6ab91c75bd25537b.tar
…
$ cat ~/.cagent/store/sha256-6daf5518….json
{
  "digest": "sha256:6daf5518159f5d65d8cbf488b6cdc4c435a9609f05a7c29f6ab91c75bd25537b",
  "reference": "localhost:5000/lab/agents/far:v1",
  "size": 4096,
  "stored_at": "2026-09-29T03:12:49.692489053Z",
  "annotations": {
    …
  }
}
$ tar -tvf ~/.cagent/store/sha256-6daf5518….tar
-rw-r--r-- 0/0             233 1970-01-01 00:00 sha256:d7fd5e50da02ef3102ad81c64caa3f0151b7c1cce221c069c69a9aebe02400d9
-rw-r--r-- 0/0             295 1970-01-01 00:00 6998743621848f3bf3629d276ad1db44413b958a61464bfb054db975ac5ebb6e.tar.gz
-rw-r--r-- 0/0             219 1970-01-01 00:00 manifest.json
```

(Other entries and the annotations cut.) Each artifact is a `.json` with its reference and a `.tar` in the `docker save` layout: the config, the layer and a `manifest.json` with `RepoTags`. The file name is the manifest digest, the same as `crane digest --insecure localhost:5000/lab/agents/far:v1`. Each file under `refs/` is named by the SHA-256 of a reference string (`printf %s localhost:5000/lab/agents/far:v1 | sha256sum` gave `1d8abde3…`, the name of one) and holds that digest.

## Agents as servers

`docker agent serve` puts an agent behind a protocol:

```console runnable
$ docker agent serve --help
…
Available Commands:
  a2a         Start an agent as an A2A (Agent-to-Agent) server
  acp         Start an agent as an ACP (Agent Client Protocol) server
  api         Start the API server
  chat        Start an agent as an OpenAI-compatible chat completions server
  mcp         Start an agent as an MCP (Model Context Protocol) server
…
```

`acp` is how editors talk to agents; `chat` lets any OpenAI client talk to one as if it were a model; `a2a` is for other agents. This lesson drives the two you can test with curl.

### The HTTP API

```console runnable
$ docker agent serve api agent.yaml --listen 127.0.0.1:8080 &
$ curl -s 127.0.0.1:8080/api/ping
{"status":"ok"}
$ curl -s 127.0.0.1:8080/api/agents | jq .
[
  {
    "name": "agent",
    "description": "A small helper that runs shell commands",
    "multi": false
  }
]
$ curl -s -X POST 127.0.0.1:8080/api/sessions -H 'Content-Type: application/json' -d '{"title":"lab"}' | jq -c '{id, title}'
{"id":"425cea06-4371-4cb9-b4bc-72d8adf82578","title":"lab"}
```

`--listen` defaults to `127.0.0.1:8080` anyway. `serve api` takes a file or a folder of agent files. The file `agent.yaml` is listed by its name without the extension, `agent`, and `multi` says whether it holds more than one agent. A session is a conversation. A message goes to `/api/sessions/<id>/agent/<name>`, and the answer streams back as server-sent events:

```console runnable
$ curl -s -N -X POST 127.0.0.1:8080/api/sessions/$SID/agent/agent -H 'Content-Type: application/json' -d '{"messages":[{"role":"user","content":"Which CPU architecture is this? Use uname -m."}]}' > sse.txt
$ grep -E 'tool_call_confirmation' sse.txt | head -1
data: {"agent_name":"root","timestamp":"2026-09-29T01:17:46.877028094Z","type":"tool_call_confirmation","tool_call":{"id":"EUakv57luq4kVbiCk1de9FoV9etAEr15","type":"function","function":{"name":"shell","arguments":"{\"cmd\": \"uname -m\", \"cwd\": \".\"}"}},…
```

(Cut at 400 characters.) The stream held one `team_info`, `stream_started`, 280 `agent_choice_reasoning` events, 14 `partial_tool_call`, one `tool_call`, then `tool_call_confirmation` and `stream_stopped`: the API server asks before tool calls, and the request ended there. The answer is a separate request:

```console runnable
$ curl -s -X POST 127.0.0.1:8080/api/sessions/$SID/resume -H 'Content-Type: application/json' -d '{"confirmation":"approve"}' -w ' [%{http_code}]\n'
{"message":"session resumed"}
 [200]
$ curl -s 127.0.0.1:8080/api/sessions/$SID | jq -c '[.messages[]? | {role: (.message.role // .role), content: ((.message.content // .content // "")|tostring|.[0:80])}]'
[{"role":"user","content":"Which CPU architecture is this? Use uname -m."},{"role":"assistant","content":""},{"role":"tool","content":"aarch64"},{"role":"assistant","content":"The CPU architecture is aarch64."}]
```

(`$SID` is the session ID.) The session ran on in the server after the resume: the user's message, the assistant's tool call (empty content), the tool's output and the answer. `serve api` has `--auth-token` for a Bearer token, "empty = no authentication" (from the help), and `--session-workingdir-root` to keep sessions' working folders under one directory, "recommended for multi-user deployments" (from the help).

### An agent as an MCP server

`serve mcp` turns each agent into one MCP tool, so any MCP client, including another agent, can use a whole agent as a tool. Over streaming HTTP, with a token:

```console runnable
$ docker agent serve mcp --http --auth-token labtoken sysinfo.yaml &
Tool safety policy: restricted (source: serve default)
MCP HTTP server listening on http://127.0.0.1:8081
```

Two lines of log. The first names how tool calls are approved: `restricted`, the serve default, since no one is there to ask; `--safety` changes it. The default address is `127.0.0.1:8081`. `--insecure-no-auth` is the flag to "Allow unauthenticated non-loopback HTTP binding (insecure)" (from the help), so a server on another address is meant to have a token. Without the token, and with a wrong one:

```console runnable
$ curl -s -D - -X POST localhost:8081/mcp -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -d "$INIT"
HTTP/1.1 401 Unauthorized
Www-Authenticate: Bearer
Date: Tue, 29 Sep 2026 03:18:59 GMT
Content-Length: 0
$ curl -s -D - -X POST localhost:8081/mcp … -H 'Authorization: Bearer wrong' -d "$INIT"
HTTP/1.1 401 Unauthorized
…
```

(`$INIT` is an `initialize` request, the one from the last lesson.) With it:

```console runnable
$ curl -s -D - -X POST localhost:8081/mcp -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -H 'Authorization: Bearer labtoken' -d "$INIT"
HTTP/1.1 200 OK
Cache-Control: no-cache, no-transform
Connection: keep-alive
Content-Type: text/event-stream
Date: Tue, 29 Sep 2026 03:18:59 GMT
Transfer-Encoding: chunked

event: message
data: {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"logging":{},"tools":{"listChanged":true}},"protocolVersion":"2025-06-18","serverInfo":{"name":"docker agent","version":"v1.145.0"}}}
```

No `Mcp-Session-Id` header: unlike the gateway, this server keeps no session, and `tools/list` works on its own:

```console runnable
$ curl -s -X POST localhost:8081/mcp … -H 'Authorization: Bearer labtoken' -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | sed -n 's/^data: //p' | jq -c '.result.tools[] | {name, description, input: .inputSchema}'
{"name":"root","description":"Answers questions about this machine","input":{"type":"object","properties":{"message":{"type":"string","description":"the message to send to the agent"}},"required":["message"],"additionalProperties":false}}
```

One tool, named after the agent, with the agent's description and one argument, `message`. A call runs the agent:

```console runnable
$ curl … -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"root","arguments":{"message":"Which CPU architecture is this? Use uname -m."}}}'
event: message
data: {"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"{\"response\":\"The CPU architecture is aarch64.\"}"}],"structuredContent":{"response":"The CPU architecture is aarch64."}}}
```

The agent's answer comes back twice: as text holding JSON, and as `structuredContent`. `/health` and `/` answered 401 too; everything is behind the token. Without `--http`, `serve mcp` speaks over standard input and output, the way a client's configuration file starts it.

## The rest of the tool

From each command's help, briefly:

- **`eval`** runs an agent against the evaluations in a folder, `./evals` by default, inside containers, with a judge model for "relevance checking" (from the help); `--judge-model` defaults to `anthropic/claude-opus-5`, and `--baseline` exits non-zero "on regression" against a saved run.
- **`sandbox allow`, `deny` and `list`** keep "the persistent sandbox network allowlist" (from the help) for `run --sandbox`.
- **`sessions diff`** compares two recorded sessions.
- **`debug`** has `auth`, `config`, `oauth`, `skills`, `title` and `toolsets`.
- **`board`** and **`plans`** coordinate several agents through a Kanban board and shared plans.
- **`setup`** asks which provider or local model to use and can store a key in `~/.config/cagent/.env`.
- **`getting-started`** is an interactive tour in the terminal UI.

```quiz
id: ref-docker
question: "An agent file has a toolset `type: mcp` with `ref: docker:time`. What runs when the agent starts?"
options:
  - text: "An MCP Gateway, docker mcp gateway run --servers time from Docker's catalog, which runs the mcp/time container"
    correct: true
  - text: "docker run mcp/time directly, with no gateway"
    why: "That is what a command toolset does. The process list showed docker mcp gateway run --servers time."
  - text: "Nothing: ref only records where the tool came from"
    why: "The tools convert_time and get_current_time were listed and called, so something ran."
  - text: "A remote server at desktop.docker.com"
    why: "desktop.docker.com served the catalog file; the server ran as a local container."
explain: "ref: docker:<name> starts the gateway with --servers <name> and Docker's catalog, so the server gets the gateway's limits, labels and secrets handling. It needs the docker mcp plugin."
```

```quiz
id: pushed-layer
question: "A file with comments is pushed with `docker agent share push`. Which is true of the artifact's one layer?"
options:
  - text: "It is the canonical form from debug config, gzipped, without the comments"
    correct: true
  - text: "It is the original file in a tar, comments and all"
    why: "tar said 'invalid tar magic', and gzip -dc gave the canonical YAML."
  - text: "It is the file encrypted with a key"
    why: "Encryption needs --encrypt and --key, and goes into the annotations."
  - text: "It is a container image layer holding docker-agent"
    why: "The config has no architecture and no OS; the layer is a few hundred bytes."
explain: "The media type says tar.gzip, but the content is the canonical YAML, gzipped. Compare it with debug config of the file, not the file itself."
```

```quiz
id: exec-approval
question: "`docker agent run --exec agent.yaml 'Use uname -m' </dev/null` makes the model ask for a shell call. What happens?"
options:
  - text: "The call is refused, and the model is told the user rejected it"
    correct: true
  - text: "The call runs, because --exec has no one to ask"
    why: "Only --yolo or a --safety mode that approves it would run it."
  - text: "The command hangs waiting for input"
    why: "Standard input is /dev/null, so the question read an empty answer."
  - text: "The run exits with an error"
    why: "The run went on: the model answered that it could not execute the command."
explain: "An empty answer is a no. For unattended runs pick --safety restricted, which approves only calls it thinks are safe, or --yolo in a sandbox."
```

```task
id: agent-team
title: A team in a registry
goal: |
  A registry runs at `localhost:5000`. Write `~/lab/agents/team.yaml`, a team with:

  1. one model named `local`: provider `dmr`, model `ai/smollm2:360M-Q4_K_M`;
  2. an agent `root` using `local`, with a description and instructions of your choice, whose only sub-agent is `shouter`;
  3. an agent `shouter` using `local`, with one MCP toolset that runs `docker run -i --rm --network none lab/shout-mcp:2` and gives it only the `shout` tool.

  Push it as `localhost:5000/lab/agents/team:v1`. No model needs to run.
hints:
  - "Check the file at any time with `docker agent debug config ~/lab/agents/team.yaml`; it reports a misspelled field or a missing model or sub-agent."
  - "An MCP toolset from a command: `type: mcp`, `command: docker`, `args: [run, -i, --rm, --network, none, lab/shout-mcp:2]`, and `tools: [shout]` to keep one tool."
  - "`docker agent share push <file> <reference>`. If you change the file, push again: the registry holds the canonical form of the file you pushed."
setup: |
  docker rm -f -v registry >/dev/null 2>&1
  docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  rm -rf /home/learner/lab/agents
  mkdir -p /home/learner/lab/agents
  until curl -sf localhost:5000/v2/ >/dev/null; do sleep 1; done
checks:
  - name: The file is a valid agent configuration
    run: docker agent debug config /home/learner/lab/agents/team.yaml >/dev/null 2>&1 && echo valid
    expect: "valid"
  - name: root hands work to shouter only
    run: docker agent debug config /home/learner/lab/agents/team.yaml 2>/dev/null | yq -o=json | jq -c '.agents.root.sub_agents'
    expect: '["shouter"]'
  - name: Both agents use the local Model Runner model
    run: docker agent debug config /home/learner/lab/agents/team.yaml 2>/dev/null | yq -o=json | jq -r '.models as $m | [.agents.root.model, .agents.shouter.model] | map("\(.)=\($m[.].provider)/\($m[.].model)") | join(" ")'
    expect: "local=dmr/ai/smollm2:360M-Q4_K_M local=dmr/ai/smollm2:360M-Q4_K_M"
  - name: shouter runs the shout server with only the shout tool
    run: docker agent debug config /home/learner/lab/agents/team.yaml 2>/dev/null | yq -o=json | jq -c '.agents.shouter.toolsets | map({type, command, args, tools})'
    expect: '[{"type":"mcp","command":"docker","args":["run","-i","--rm","--network","none","lab/shout-mcp:2"],"tools":["shout"]}]'
  - name: The registry holds an agent artifact
    run: crane manifest --insecure localhost:5000/lab/agents/team:v1 2>/dev/null | jq -r .artifactType
    expect: "application/vnd.docker.agent.config.v1+json"
  - name: The pushed agent is the current file
    run: |
      d=$(crane manifest --insecure localhost:5000/lab/agents/team:v1 2>/dev/null | jq -r '.layers[0].digest')
      a=$(crane blob --insecure "localhost:5000/lab/agents/team@$d" 2>/dev/null | gzip -dc 2>/dev/null)
      b=$(docker agent debug config /home/learner/lab/agents/team.yaml 2>/dev/null)
      [ -n "$d" ] && [ -n "$a" ] && [ "$a" = "$b" ] && echo current
    expect: "current"
solution: |
  cat > /home/learner/lab/agents/team.yaml <<'Y'
  agents:
    root:
      model: local
      description: Coordinator
      instruction: Hand every request to the shouter agent.
      sub_agents: [shouter]
    shouter:
      model: local
      description: Repeats text in capital letters
      instruction: Use the shout tool on the text you are given.
      toolsets:
        - type: mcp
          command: docker
          args: [run, -i, --rm, --network, none, lab/shout-mcp:2]
          tools: [shout]
  models:
    local:
      provider: dmr
      model: ai/smollm2:360M-Q4_K_M
  Y
  docker agent share push /home/learner/lab/agents/team.yaml localhost:5000/lab/agents/team:v1
```

```task
id: agent-over-mcp
title: An agent as an MCP tool
goal: |
  `~/lab/agents/sysinfo.yaml` is an agent that answers questions about the machine, with its model already pulled into Model Runner.

  Serve it as an MCP server over streaming HTTP, in the background:

  1. on `127.0.0.1:8081`;
  2. accepting only requests with the Bearer token `labtoken`;
  3. with its output in `~/lab/agents/serve.log`.
hints:
  - "`docker agent serve mcp --help`: `--http` switches from standard input and output to HTTP, and `--auth-token` sets the token."
  - "Run it with `nohup … > ~/lab/agents/serve.log 2>&1 &` so it keeps running after the command returns."
  - "Test it: `curl -s -X POST localhost:8081/mcp -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -H 'Authorization: Bearer labtoken' -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}'`."
setup: |
  m=$(getent hosts mirror | awk '{print $1; exit}'); [ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS=http://$m:5000
  docker model install-runner >/dev/null 2>&1
  docker model pull ai/smollm2:360M-Q4_K_M >/dev/null 2>&1
  mkdir -p /home/learner/lab/agents
  rm -f /home/learner/lab/agents/serve.log
  cat > /home/learner/lab/agents/sysinfo.yaml <<'Y'
  agents:
    root:
      model: local
      description: Answers questions about this machine
      instruction: Run a shell command to find out.
      toolsets:
        - type: shell
  models:
    local:
      provider: dmr
      model: ai/smollm2:360M-Q4_K_M
  Y
checks:
  - name: The server listens on 127.0.0.1:8081 only
    run: ss -Hltn 'sport = :8081' | awk '{print $4}' | sort -u
    expect: "127.0.0.1:8081"
    within: 15
  - name: A request without the token is refused
    run: "curl -s -o /dev/null -w '%{http_code}' -X POST localhost:8081/mcp -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}'"
    expect: "401"
  - name: With the token, the agent is one tool that takes a message
    run: "curl -s -X POST localhost:8081/mcp -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -H 'Authorization: Bearer labtoken' -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}' | sed -n 's/^data: //p' | jq -r '.result.tools[] | \"\\(.name) \\(.inputSchema.required | join(\",\"))\"'"
    expect: "root message"
  - name: The log shows the server's address
    run: grep -o 'listening on http://[0-9.:]*' /home/learner/lab/agents/serve.log
    expect: "listening on http://127.0.0.1:8081"
solution: |
  cd /home/learner/lab/agents
  nohup docker agent serve mcp --http --auth-token labtoken sysinfo.yaml > /home/learner/lab/agents/serve.log 2>&1 &
  until ss -Hltn 'sport = :8081' | grep -q 8081; do sleep 1; done
```
