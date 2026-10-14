---
id: cli-plugins
title: CLI plugins
summary: "docker compose, docker buildx and even docker build end up in separate programs that the docker command finds on disk and runs. Take the mechanism apart with real output from Docker 29.8.1: the folders the client searches and in which order, the metadata call and every reason a plugin is rejected, what a plugin receives in its arguments and environment, how docker build and docker builder reach buildx, the hooks behind Docker Desktop's \"What's next\" hints, and how signals reach a plugin."
minutes: 50
objectives:
  - Find the CLI plugins the client sees, the file each one runs and the copies it shadows
  - Predict which copy of a plugin runs from cliPluginsExtraDirs, the config folder and the system folders, and why an invalid first copy breaks the command
  - Write a plugin that answers the metadata call, applies docker's global options and reads its own settings from config.json
  - Read every reason the client rejects a plugin in docker info and docker --help, and fix it
  - Trim the help with `DOCKER_HIDE_LEGACY_COMMANDS`, knowing it leaves completion and the commands themselves untouched, and recognise `DOCKER_CLI_EXPERIMENTAL` as inert
  - Add hints after docker commands with plugin hooks, and explain when they appear and how docker build reaches buildx
sources:
  - title: "docker: configuration files, CLI plugin options"
    url: https://docs.docker.com/reference/cli/docker/#configuration-files
  - title: docker/cli cli-plugins
    url: https://github.com/docker/cli/tree/master/cli-plugins
resources:
  - title: docker/cli cli-plugins/manager
    url: https://github.com/docker/cli/tree/master/cli-plugins/manager
    kind: reference
    note: "Plugin discovery, validation, running and hooks: most of the code this lesson quotes."
  - title: docker/cli cli-plugins/metadata
    url: https://github.com/docker/cli/tree/master/cli-plugins/metadata
    kind: reference
    note: "The metadata a plugin returns, and its required fields."
  - title: docker/cli cli-plugins/hooks
    url: https://github.com/docker/cli/tree/master/cli-plugins/hooks
    kind: reference
    note: "The hook request and response, the template functions and the \"What's next\" printer."
  - title: docker/cli helloworld example plugin
    url: https://github.com/docker/cli/tree/master/cli-plugins/examples/helloworld
    kind: reference
    note: "The smallest Go plugin built on docker/cli's plugin package."
  - title: Docker Buildx
    url: https://github.com/docker/buildx
    kind: reference
    note: "A full CLI plugin written in Go, installed on your nodes."
---

## Commands that are programs

The `docker` command has built-in commands such as `ps`, `run` and `volume`. Others, such as `docker compose` and `docker buildx`, aren't in the `docker` binary at all. They're separate programs called **CLI plugins**. When you type `docker compose up`, the client finds a file named `docker-compose`, checks it, and runs it with your command line.

This has nothing to do with *managed plugins* (`docker plugin install`), which extend the daemon and are the next lesson. CLI plugins extend the client, live as plain files on the machine where you type `docker`, and never involve the engine.

The client's half of `docker info` lists the plugins it found. It's worked out by the client alone, from its own disk, before the output reaches the `Server:` part:

```console runnable
$ docker info | sed -n '1,/^Server:/p'
Client: Docker Engine - Community
 Version:    29.8.1
 Context:    default
 Debug Mode: false
 Plugins:
  agent: Docker AI Agent Runner (Docker Inc.)
    Version:  v1.145.0
    Path:     /usr/local/libexec/docker/cli-plugins/docker-agent
  buildx: Docker Buildx (Docker Inc.)
    Version:  v0.37.1
    Path:     /usr/libexec/docker/cli-plugins/docker-buildx
  compose: Docker Compose (Docker Inc.)
    Version:  v5.5.1
    Path:     /usr/libexec/docker/cli-plugins/docker-compose
  mcp: Docker MCP Plugin (Docker Inc.)
    Version:  v0.44.1
    Path:     /usr/local/libexec/docker/cli-plugins/docker-mcp
  model: Docker Model Runner (Docker Inc.)
    Version:  v1.2.6
    Path:     /usr/local/libexec/docker/cli-plugins/docker-model

Server:
```

- `Docker Engine - Community` names the package the client came from, Docker's own `docker-ce-cli`.
- **Version**, **Context** and **Debug Mode** describe the client: version 29.8.1, the context it will use, and whether `-D` is on.
- **Plugins** has up to three lines per plugin. The first is `name: short description (vendor)`, then its version (left out when the plugin gives none) and the file that runs. Your nodes have five: `agent`, `buildx`, `compose`, `mcp` and `model`, all from Docker Inc.
- The last line is where the server's half starts, which `sed` cut off.

The client prints this with `prettyPrintClientInfo` (from the source). A plugin with an error isn't printed here at all; it becomes a warning, printed to stderr after everything else:

```go
	if len(info.Plugins) > 0 {
		fprintln(streams.Out(), " Plugins:")
		for _, p := range info.Plugins {
			if p.Err == nil {
				fprintf(streams.Out(), "  %s: %s (%s)\n", p.Name, p.ShortDescription, p.Vendor)
				fprintlnNonEmpty(streams.Out(), "    Version: ", p.Version)
				fprintlnNonEmpty(streams.Out(), "    Path:    ", p.Path)
			} else {
				info.Warnings = append(info.Warnings, fmt.Sprintf("WARNING: Plugin %q is not valid: %s", p.Path, p.Err))
			}
		}
	}

	if len(info.Warnings) > 0 {
		fprintln(streams.Err(), strings.Join(info.Warnings, "\n"))
	}
```

The five files are in two folders. `buildx` and `compose` came with Docker's own packages, `docker-buildx-plugin` and `docker-compose-plugin`, which put them in `/usr/libexec`; the other three were installed on their own, into `/usr/local/libexec`:

```console runnable
$ ls -l /usr/libexec/docker/cli-plugins /usr/local/libexec/docker/cli-plugins
/usr/libexec/docker/cli-plugins:
total 96580
-rwxr-xr-x 1 root root 68646151 Sep 11 15:42 docker-buildx
-rwxr-xr-x 1 root root 30241338 Sep  3 16:02 docker-compose

/usr/local/libexec/docker/cli-plugins:
total 202424
-rwxr-xr-x 1 root root 137472392 Oct 13 07:15 docker-agent
-rwxr-xr-x 1 root root  43909304 Sep 23 16:45 docker-mcp
-rwxr-xr-x 1 root root  25886904 Oct 13 07:14 docker-model
```

They're ordinary executables owned by root, from 25 MB (`docker-model`) to 137 MB (`docker-agent`). The client searches two more system folders and your own `~/.docker/cli-plugins`; on a fresh node none of them exist:

```console runnable
$ ls -d /usr/local/lib/docker/cli-plugins /usr/lib/docker/cli-plugins ~/.docker/cli-plugins
ls: cannot access '/usr/local/lib/docker/cli-plugins': No such file or directory
ls: cannot access '/usr/lib/docker/cli-plugins': No such file or directory
ls: cannot access '/home/learner/.docker/cli-plugins': No such file or directory
```

A missing folder isn't an error: the client skips folders it can't read. `docker-compose` is a compiled program, not a script. `od -c` shows its first four bytes, the ELF signature every Linux executable starts with (byte 0x7f, octal `177`, then `E`, `L`, `F`):

```console runnable
$ head -c 4 /usr/libexec/docker/cli-plugins/docker-compose | od -c | head -n 1
0000000 177   E   L   F
```

`docker --help` lists plugins among the management commands and marks each with a `*`:

```console runnable
$ docker --help | sed -n '/^Management Commands:/,/^Swarm Commands:/p'
Management Commands:
  agent*      Docker AI Agent Runner
  builder     Manage builds
  buildx*     Docker Buildx
  compose*    Docker Compose
  container   Manage containers
  context     Manage contexts
  image       Manage images
  manifest    Manage Docker image manifests and manifest lists
  mcp*        Docker MCP Plugin
  model*      Docker Model Runner
  network     Manage networks
  plugin      Manage plugins
  system      Manage Docker
  volume      Manage volumes

Swarm Commands:
```

`agent*`, `buildx*`, `compose*`, `mcp*` and `model*` are plugins; the rest are built in. A plugin's description here is its short description. The star comes from `decoratedName` in `cli/cobra.go` (from the source), which adds `*` when a command carries the plugin annotation.

Most plugins also work as programs of their own. Compose and buildx print the same thing either way:

```console runnable
$ docker compose version; /usr/libexec/docker/cli-plugins/docker-compose version
Docker Compose version v5.5.1
Docker Compose version v5.5.1
$ docker buildx version; /usr/libexec/docker/cli-plugins/docker-buildx version
github.com/docker/buildx v0.37.1 0b265a9f62db554fa9aba6dd19e1bd5704bc7d8a
github.com/docker/buildx v0.37.1 0b265a9f62db554fa9aba6dd19e1bd5704bc7d8a
```

A name that is neither built in nor a plugin gets the client's own error and exit status 1:

```console runnable
$ docker nosuch; echo rc=$?
docker: unknown command: docker nosuch

Run 'docker --help' for more information
rc=1
```

Before printing that, the client looked for a file `docker-nosuch` in every plugin folder and found none.

## The metadata call

Before the client lists or runs a plugin, it runs it once with a single argument, `docker-cli-plugin-metadata`, and reads the JSON the plugin prints on stdout. You can make the same call yourself:

```console runnable
$ /usr/libexec/docker/cli-plugins/docker-compose docker-cli-plugin-metadata
{
     "SchemaVersion": "0.1.0",
     "Vendor": "Docker Inc.",
     "Version": "v5.5.1",
     "ShortDescription": "Docker Compose"
}
$ /usr/libexec/docker/cli-plugins/docker-buildx docker-cli-plugin-metadata
{
     "SchemaVersion": "0.1.0",
     "Vendor": "Docker Inc.",
     "Version": "v0.37.1",
     "ShortDescription": "Docker Buildx"
}
$ /usr/local/libexec/docker/cli-plugins/docker-agent docker-cli-plugin-metadata
{
     "SchemaVersion": "0.1.0",
     "Vendor": "Docker Inc.",
     "Version": "v1.145.0",
     "ShortDescription": "Docker AI Agent Runner"
}
```

The odd five-space indent is the same for all three, because they're all written in Go on docker/cli's plugin package, which answers the call for them:

```go
func newMetadataSubcommand(plugin *cobra.Command, meta metadata.Metadata) *cobra.Command {
	if meta.ShortDescription == "" {
		meta.ShortDescription = plugin.Short
	}
	cmd := &cobra.Command{
		Use:    metadata.MetadataSubcommandName,
		Hidden: true,
		// Suppress the global/parent PersistentPreRunE, which
		// needlessly initializes the client and tries to
		// connect to the daemon.
		PersistentPreRun: func(cmd *cobra.Command, args []string) {},
		RunE: func(cmd *cobra.Command, args []string) error {
			enc := json.NewEncoder(os.Stdout)
			enc.SetEscapeHTML(false)
			enc.SetIndent("", "     ")
			return enc.Encode(meta)
		},
	}
	return cmd
}
```

- `Hidden: true` keeps the subcommand out of the plugin's own help.
- The empty `PersistentPreRun` skips the setup that "needlessly initializes the client and tries to connect to the daemon" (from the source). Answering the metadata call never touches the engine.
- If the plugin didn't set `ShortDescription`, the package fills it from the command's `Short` text.

These are all the fields a plugin can return. The comment on `SchemaVersion` says it must be `"0.1.0"`; the check shown later is looser:

```go
// Metadata provided by the plugin.
type Metadata struct {
	// SchemaVersion describes the version of this struct. Mandatory, must be "0.1.0"
	SchemaVersion string `json:",omitempty"`
	// Vendor is the name of the plugin vendor. Mandatory
	Vendor string `json:",omitempty"`
	// Version is the optional version of this plugin.
	Version string `json:",omitempty"`
	// ShortDescription should be suitable for a single line help message.
	ShortDescription string `json:",omitempty"`
	// URL is a pointer to the plugin's homepage.
	URL string `json:",omitempty"`
	// Hidden hides the plugin in completion and help message output.
	Hidden bool `json:",omitempty"`
}
```

| Field | Required | Where you see it |
|---|---|---|
| `SchemaVersion` | yes | Checked, never shown in text. `"0.1.0"` is the only version every client accepts. |
| `Vendor` | yes | In brackets after the description in `docker info`. |
| `Version` | no | The `Version:` line in `docker info`. |
| `ShortDescription` | no | `docker info` and `docker --help`. |
| `URL` | no | Only in `docker info`'s JSON; no text output prints it. |
| `Hidden` | no | `true` takes the plugin out of `docker --help` and shell completion. It still runs. |

`docker info`'s JSON has each plugin's metadata plus the client's own fields:

```console runnable
$ docker info -f '{{json .ClientInfo.Plugins}}' | jq '.[1]'
{
  "SchemaVersion": "0.1.0",
  "Vendor": "Docker Inc.",
  "Version": "v0.37.1",
  "ShortDescription": "Docker Buildx",
  "Name": "buildx",
  "Path": "/usr/libexec/docker/cli-plugins/docker-buildx"
}
```

`Name` is the file name without `docker-`, and `Path` is the file that runs. Two more fields appear only when they're set: `Err`, why the plugin is invalid, and `ShadowedPaths`, other files with the same name that this one hides. Both come from the client's `Plugin` type:

```go
// Plugin represents a potential plugin with all it's metadata.
type Plugin struct {
	metadata.Metadata

	Name string `json:",omitempty"`
	Path string `json:",omitempty"`

	// Err is non-nil if the plugin failed one of the candidate tests.
	Err error `json:",omitempty"`

	// ShadowedPaths contains the paths of any other plugins which this plugin takes precedence over.
	ShadowedPaths []string `json:",omitempty"`
}
```

A template can list every plugin, one per line. The last `{{println}}` and the newline `-f` adds give the blank line at the end:

```console runnable
$ docker info -f '{{range .ClientInfo.Plugins}}{{.Name}} {{.Version}} {{.Path}}{{println}}{{end}}'
agent v1.145.0 /usr/local/libexec/docker/cli-plugins/docker-agent
buildx v0.37.1 /usr/libexec/docker/cli-plugins/docker-buildx
compose v5.5.1 /usr/libexec/docker/cli-plugins/docker-compose
mcp v0.44.1 /usr/local/libexec/docker/cli-plugins/docker-mcp
model v1.2.6 /usr/local/libexec/docker/cli-plugins/docker-model
```

```command
id: plugin-path
question: "Print only the path of the file that `docker compose` runs, using `docker info` with a Go template (single quotes outside, double quotes around the name)."
accept:
  - docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "compose"}}{{.Path}}{{end}}{{end}}'
  - docker info --format '{{range .ClientInfo.Plugins}}{{if eq .Name "compose"}}{{.Path}}{{end}}{{end}}'
  - docker system info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "compose"}}{{.Path}}{{end}}{{end}}'
pattern: '^docker (system )?info (-f|--format)[ =]''\{\{ ?range \.ClientInfo\.Plugins ?\}\}\{\{ ?if eq \.Name "compose" ?\}\}\{\{ ?\.Path ?\}\}\{\{ ?end ?\}\}\{\{ ?end ?\}\}''$'
```

## A plugin of your own

A plugin can be a shell script. This one answers the metadata call and otherwise prints its arguments:

```console runnable
$ cat ~/.docker/cli-plugins/docker-hello
#!/bin/sh
# docker-hello: the smallest CLI plugin
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","Version":"1.0.0","ShortDescription":"Say hello"}'
  exit 0
fi
echo "args: $*"
```

- The file name is `docker-` plus the command name, `hello`.
- When the first argument is `docker-cli-plugin-metadata`, it prints the JSON on one line and exits 0. The JSON is all the client reads.
- Otherwise it's being run as a command: `$*` is every argument it got.

Written with a redirect, the file isn't executable yet:

```console runnable
$ ls -l ~/.docker/cli-plugins
total 4
-rw-r--r-- 1 learner learner 231 Sep 30 19:14 docker-hello
$ docker hello; echo rc=$?
docker: unknown command: docker hello

Run 'docker --help' for more information
rc=1
$ docker info 2>&1 | grep -E 'hello|WARNING: Plugin'
WARNING: Plugin "/home/learner/.docker/cli-plugins/docker-hello" is not valid: failed to fetch metadata: fork/exec /home/learner/.docker/cli-plugins/docker-hello: permission denied
$ docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "hello"}}{{json .}}{{end}}{{end}}' | jq
{
  "Name": "hello",
  "Path": "/home/learner/.docker/cli-plugins/docker-hello",
  "Err": "failed to fetch metadata: fork/exec /home/learner/.docker/cli-plugins/docker-hello: permission denied"
}
```

- `docker hello` says "unknown command", as if there were no file. The client found it, but a plugin that fails a check is never run.
- `docker info` says why. To fetch the metadata the client runs the file, and `fork/exec … permission denied` is the error from starting a file without the `x` bit.
- In the JSON the plugin has only `Name`, `Path` and `Err`. There's no metadata because the call never ran. `Err` is a readable string because the client's error type knows how to turn itself into text.

With the `x` bit set, it works:

```console runnable
$ chmod +x ~/.docker/cli-plugins/docker-hello; docker hello world
args: hello world
$ docker info | sed -n '/^  hello/,/Path/p'
  hello: Say hello (Switchyard)
    Version:  1.0.0
    Path:     /home/learner/.docker/cli-plugins/docker-hello
$ docker --help | grep -E '^  (hello|image|compose)'
  images      List images
  compose*    Docker Compose
  hello*      Say hello
  image       Manage images
```

`docker hello world` ran the script with `hello world`. `docker info` shows the metadata, and `docker --help` lists `hello*` with its description next to Compose. `images` also matched the `grep` because it starts with `ima`.

## What a plugin receives

### Its arguments

The client passes a plugin the whole command line, everything after `docker`, including the options that came before the plugin's name:

```console runnable
$ docker --context default -l error hello --verbose world
args: --context default -l error hello --verbose world
$ docker hello --help
args: hello --help
$ docker help hello
args: help hello
$ docker -H unix:///nowhere.sock hello
args: -H unix:///nowhere.sock hello
$ docker hello -H x --context y
args: hello -H x --context y
```

- `--context default -l error` are docker's own global options. The plugin got them first, then its name, then its arguments.
- `docker hello --help` isn't handled by the client: the plugin gets `--help` and has to print its own help.
- `docker help hello` runs the plugin with `help hello`. The client's `help` command tries a plugin before its own help topics.
- `-H unix:///nowhere.sock` points at a socket that doesn't exist, and nothing failed. The client doesn't connect to the engine before running a plugin; that's the plugin's business.
- Options after the plugin's name belong to the plugin. `-H x --context y` reached it untouched.

`PluginRunCommand` builds the command (from the source). It takes `os.Args[1:]` on purpose, because the arguments the client parsed "lack e.g. global options which we must propagate here":

```go
func PluginRunCommand(dockerCli config.Provider, name string, rootcmd *cobra.Command) (*exec.Cmd, error) {
	// This uses the full original args, not the args which may
	// have been provided by cobra to our caller. This is because
	// they lack e.g. global options which we must propagate here.
	args := os.Args[1:]
	if !isValidPluginName(name) {
		// We treat this as "not found" so that callers will
		// fallback to their "invalid" command path.
		return nil, errPluginNotFound(name)
	}
	exename := addExeSuffix(metadata.NamePrefix + name)
```

The client still reads the global options itself first. It stops at the first word that isn't an option, and a mistake before that word fails in the client, with the usage exit status 125, before any plugin runs:

```console runnable
$ docker --nosuch hello; echo rc=$?
unknown flag: --nosuch

Usage:  docker [OPTIONS] COMMAND [ARG...]

Run 'docker --help' for more information
rc=125
```

### Its environment

This plugin prints what it gets besides arguments:

```console runnable
$ cat ~/.docker/cli-plugins/docker-env
#!/bin/sh
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","ShortDescription":"Show what a plugin gets"}'
  exit 0
fi
env | grep -E '^(DOCKER|OTEL)' | sort
echo "parent: $(tr '\0' ' ' < /proc/$PPID/cmdline)"
grep -o '@docker_cli_[0-9a-f]*' /proc/net/unix | sort | uniq -c
$ docker env
DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker
DOCKER_CLI_PLUGIN_SOCKET=@docker_cli_eb23bc581b79ce346b73f945edd89ffa
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20env
parent: docker env
      1 @docker_cli_eb23bc581b79ce346b73f945edd89ffa
```

- The plugin inherits everything the client has. The node's own environment has no `DOCKER` or `OTEL` variables, so every line here came from the client.
- `DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker` is the name the client was started with. Its purpose, from the source: "Assuming $PATH and $CWD remain unchanged this should allow the plugin to re-execute the original CLI."
- `DOCKER_CLI_PLUGIN_SOCKET=@docker_cli_…` is a socket the client listens on while the plugin runs. The `@` means an *abstract* Unix socket, one with a name but no file. `/proc/net/unix` lists one socket with that name: the client's listener. The section on signals shows what it's for.
- `OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20env` is an OpenTelemetry attribute naming the command, `docker env`, with the space written `%20`. Plugins that send telemetry label their data with it.
- `parent:` is the command line of the plugin's parent process: the client itself, still waiting for the plugin to finish.

The socket gets a new random name each time:

```console runnable
$ docker env
DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker
DOCKER_CLI_PLUGIN_SOCKET=@docker_cli_130e812b3f8e2ac8d74d019d0175dcbb
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20env
parent: docker env
      1 @docker_cli_130e812b3f8e2ac8d74d019d0175dcbb
```

`DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND` is exactly the client's first word, so a full path stays a full path. Variables you set yourself pass through, and an `OTEL_RESOURCE_ATTRIBUTES` of your own gets the client's attribute added after a comma:

```console runnable
$ /usr/bin/docker --context default env
DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=/usr/bin/docker
DOCKER_CLI_PLUGIN_SOCKET=@docker_cli_45dbae997409fdc722428056fd1395cf
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20env
parent: /usr/bin/docker --context default env
      1 @docker_cli_45dbae997409fdc722428056fd1395cf
$ DOCKER_CONTEXT=node2 OTEL_RESOURCE_ATTRIBUTES=team=platform docker env
DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker
DOCKER_CLI_PLUGIN_SOCKET=@docker_cli_e997957e992a7d7afb61cc1011f7865c
DOCKER_CONTEXT=node2
OTEL_RESOURCE_ATTRIBUTES=team=platform,docker.cli.cobra.command_path=docker%20env
parent: docker env
      1 @docker_cli_e997957e992a7d7afb61cc1011f7865c
```

The code that sets these variables is the end of `PluginRunCommand`. Standard input, output and error are the client's own:

```go
		cmd := exec.Command(plugin.Path, args...) // #nosec G204 -- ignore "Subprocess launched with a potential tainted input or cmd arguments"

		// Using dockerCli.{In,Out,Err}() here results in a hang until something is input.
		// See: - https://github.com/golang/go/issues/10338
		//      - https://github.com/golang/go/commit/d000e8742a173aa0659584aa01b7ba2834ba28ab
		// os.Stdin is a *os.File which avoids this behaviour. We don't need the functionality
		// of the wrappers here anyway.
		cmd.Stdin = os.Stdin
		cmd.Stdout = os.Stdout
		cmd.Stderr = os.Stderr

		cmd.Env = append(cmd.Environ(), metadata.ReexecEnvvar+"="+os.Args[0])
		cmd.Env = appendPluginResourceAttributesEnvvar(cmd.Env, rootcmd, plugin)

		return cmd, nil
```

### Its exit status

This plugin, `~/.docker/cli-plugins/docker-code`, writes a line to stderr and exits with the code you give it, or kills itself with `KILL`:

```bash
#!/bin/sh
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","ShortDescription":"Exit with a code"}'
  exit 0
fi
echo "to stderr" >&2
[ "$2" = kill ] && kill -KILL $$
exit "$2"
```

```console runnable
$ docker code 0; echo rc=$?
to stderr
rc=0
$ docker code 7; echo rc=$?
to stderr
rc=7
$ docker code 7 2>/dev/null; echo rc=$?
rc=7
$ docker code kill; echo rc=$?
to stderr
rc=255
```

The plugin's stderr is the client's stderr, so `2>/dev/null` hides it. `docker` exits with the plugin's status: 0, then 7. A plugin killed by a signal has no exit status; Go reports it as -1, the client exits with -1, and the shell sees 255:

```go
		statusCode := 1
		exitErr, ok := err.(*exec.ExitError)
		if !ok {
			return err
		}
		if ws, ok := exitErr.Sys().(syscall.WaitStatus); ok {
			statusCode = ws.ExitStatus()
		}
		return cli.StatusError{
			StatusCode: statusCode,
		}
```

### When plugins are called at all

This plugin, `~/.docker/cli-plugins/docker-count`, appends every call's arguments to a file and does nothing else:

```bash
#!/bin/sh
echo "$*" >> /tmp/count.log
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","ShortDescription":"Count calls"}'
  exit 0
fi
```

```console runnable
$ rm -f /tmp/count.log; docker ps -q; docker version -f '{{.Client.Version}}' >/dev/null; cat /tmp/count.log 2>/dev/null | wc -l
0
$ docker count one; cat /tmp/count.log
docker-cli-plugin-metadata
count one
$ rm /tmp/count.log; docker info >/dev/null; docker --help >/dev/null; docker help compose >/dev/null; cat /tmp/count.log
docker-cli-plugin-metadata
docker-cli-plugin-metadata
```

- Built-in commands such as `docker ps` and `docker version` never call a plugin: 0 lines.
- Running a plugin costs two calls: the metadata check, then the command.
- `docker info` and `docker --help` call every plugin's metadata, in parallel, to list them. `docker help compose` called only Compose: it runs `docker-compose help compose`, as `docker help hello` did above.

So a slow or hanging metadata call slows down `docker info`, `docker --help` and every run of that plugin; built-in commands such as `docker ps` never wait for it.

```quiz
id: plugin-args
question: "You run `docker --context prod -D report --since 1h`. What arguments does the plugin `docker-report` get?"
options:
  - text: "`--context prod -D report --since 1h`"
    correct: true
  - text: "`--since 1h`"
    why: "The client passes everything after docker, including its own options and the plugin's name."
  - text: "`report --since 1h`, with DOCKER_CONTEXT=prod in the environment"
    why: "The client doesn't turn --context into a variable. It does set DEBUG=1 for -D, but the arguments still arrive as typed."
  - text: "`docker-cli-plugin-metadata`, and nothing else"
    why: "That's the first call, the metadata check. The second call gets the command line."
explain: "The plugin gets os.Args[1:], so docker's global options arrive before its own name."
```

## Global options and contexts

A shell plugin that calls `docker` itself starts a new client. That client knows only its own arguments and environment:

```console runnable
$ docker context create node2 --docker host=ssh://node2 >/dev/null; docker context ls --format '{{.Name}} {{.DockerEndpoint}}'
Successfully created context "node2"
default unix:///var/run/docker.sock
node2 ssh://node2
$ cat ~/.docker/cli-plugins/docker-hello
#!/bin/sh
# docker-hello: which engine does it reach?
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","Version":"1.0.0","ShortDescription":"Say hello"}'
  exit 0
fi
echo "args: $*"
echo "engine: $(docker info -f '{{.Name}}')"
$ docker hello
args: hello
engine: node1
$ docker --context node2 hello
args: --context node2 hello
engine: node1
$ DOCKER_CONTEXT=node2 docker hello
args: hello
engine: node2
$ docker -H ssh://node2 hello
args: -H ssh://node2 hello
engine: node1
$ docker context use node2 >/dev/null; docker hello; docker context use default >/dev/null
Current context is now "node2"
args: hello
engine: node2
Current context is now "default"
```

- `docker --context node2 hello` reached node1. `--context node2` arrived as the plugin's first two arguments, and the inner `docker info` never saw them.
- `-H ssh://node2` fails the same way.
- `DOCKER_CONTEXT=node2` works, because the inner client inherits the variable.
- `docker context use node2` works, because it writes the current context into `~/.docker/config.json`, which the inner client reads. `Current context is now …` went to stderr, so `>/dev/null` didn't hide it.

The client never turns its options into variables for a plugin. A plugin has to apply them itself; the exercise at the end does this in shell. Plugins built on docker/cli's Go package get it for free: they parse the same global options the client does. The built-in `docker info` for comparison, then two Go plugins given the same `--context node2`:

```console runnable
$ docker --context node2 info -f '{{.Name}}'; docker --context node2 compose version --short
node2
5.5.1
$ docker --context node2 buildx inspect | head -n 5
Name:   node2
Driver: docker

Nodes:
Name:             node2
```

The built-in reports node2. Compose accepted the global option before its name and printed its version. `buildx inspect` shows the builder of the context it was given: `node2`, the node2 engine's own BuildKit, where a shell plugin would have reached node1.

In the Go package, `RunPlugin` hands the command line to the same parser the client uses for global flags:

```go
	cmd, args, err := tcmd.HandleGlobalFlags()
	if err != nil {
		return err
	}
	// We've parsed global args already, so reset args to those
	// which remain.
	cmd.SetArgs(args)
	return cmd.Execute()
```

Some global options are checked by the client before a plugin runs, and a few aren't:

```console runnable
$ docker -H unix:///var/run/docker.sock --context default env; echo rc=$?
conflicting options: cannot specify both --host and --context
rc=1
$ docker -l nosuch env; echo rc=$?
Unable to parse logging level: nosuch
rc=1
$ docker --context nosuch env | head -n 1; echo rc=$?
DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND=docker
rc=0
```

`-H` with `--context`, and a log level that doesn't exist, fail in the client with status 1. A context that doesn't exist isn't looked up, so the plugin started and printed its first line (`rc` here is `head`'s status).

`-D` does reach plugins another way. It turns on the client's debug mode, which sets `DEBUG=1` in the client's own environment:

```go
func Enable() {
	_ = os.Setenv("DEBUG", "1")
	logrus.SetLevel(logrus.DebugLevel)
}

// Disable sets the DEBUG env var to false
// and makes the logger to log at info level.
func Disable() {
	_ = os.Setenv("DEBUG", "")
	logrus.SetLevel(logrus.InfoLevel)
}

// IsEnabled checks whether the debug flag is set or not.
func IsEnabled() bool {
	return os.Getenv("DEBUG") != ""
}
```

This plugin, `~/.docker/cli-plugins/docker-dbg`, prints `DEBUG` and its arguments:

```bash
#!/bin/sh
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","ShortDescription":"Show DEBUG"}'
  exit 0
fi
echo "DEBUG=${DEBUG-unset} args: $*"
```

```console runnable
$ docker dbg; docker -D dbg; DEBUG=1 docker dbg
DEBUG=unset args: dbg
DEBUG=1 args: -D dbg
DEBUG=1 args: dbg
```

With `-D`, the plugin sees `DEBUG=1` as well as `-D` in its arguments. Setting `DEBUG=1` yourself does the same without the argument.

```quiz
id: plugin-context
question: "A shell plugin `docker-report` runs `docker ps`. You type `docker --context prod report`. Which engine does its `docker ps` list?"
options:
  - text: "The engine of the current context, not prod, unless the plugin passes `--context prod` on"
    correct: true
  - text: "prod: the client sets DOCKER_CONTEXT for the plugin"
    why: "It doesn't. The option arrives only as the plugin's arguments."
  - text: "None: --context is refused for plugins"
    why: "The client accepts it and passes it along."
  - text: "prod, because contexts are stored in config.json"
    why: "The current context is stored there; --context prod is only on this one command line."
explain: "`DOCKER_CONTEXT=prod docker report` or `docker context use prod` would reach it, because those reach the inner client too."
```

## Where the client looks

The system folders are fixed in the source:

```go
var defaultSystemPluginDirs = []string{
	"/usr/local/lib/docker/cli-plugins",
	"/usr/local/libexec/docker/cli-plugins",
	"/usr/lib/docker/cli-plugins",
	"/usr/libexec/docker/cli-plugins",
}
```

The full list, in order, comes from `getPluginDirs`. Read the comment, then the code:

```go
// getPluginDirs returns the platform-specific locations to search for plugins
// in order of preference.
//
// Plugin-discovery is performed in the following order of preference:
//
// 1. The "cli-plugins" directory inside the CLIs [config.Path] (usually "~/.docker/cli-plugins").
// 2. Additional plugin directories as configured through [ConfigFile.CLIPluginsExtraDirs].
// 3. Platform-specific defaultSystemPluginDirs.
//
// [ConfigFile.CLIPluginsExtraDirs]: https://pkg.go.dev/github.com/docker/cli@v26.1.4+incompatible/cli/config/configfile#ConfigFile.CLIPluginsExtraDirs
func getPluginDirs(cfg *configfile.ConfigFile) []string {
	var pluginDirs []string

	if cfg != nil {
		pluginDirs = append(pluginDirs, cfg.CLIPluginsExtraDirs...)
	}
	pluginDir := filepath.Join(config.Dir(), "cli-plugins")
	pluginDirs = append(pluginDirs, pluginDir)
	pluginDirs = append(pluginDirs, defaultSystemPluginDirs...)
	return pluginDirs
}
```

The comment says your config folder's `cli-plugins` comes first and `cliPluginsExtraDirs` second. The code appends `cliPluginsExtraDirs` first. The same comment sits above `defaultSystemPluginDirs`. Which one is right? Put three copies of a plugin in three places and ask:

```console runnable
$ cat /home/learner/lab/team/docker-hello
#!/bin/sh
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","Version":"team","ShortDescription":"Say hello"}'
  exit 0
fi
echo "team copy: $*"
$ ls /home/learner/lab/team /home/learner/.docker/cli-plugins /usr/local/lib/docker/cli-plugins
/home/learner/.docker/cli-plugins:
docker-env
docker-hello

/home/learner/lab/team:
docker-hello

/usr/local/lib/docker/cli-plugins:
docker-hello
$ docker hello
user copy: hello
```

Each copy prints where it came from. Without any setting, the copy in `~/.docker/cli-plugins` wins over the one in the system folder. Now add `~/lab/team` to `cliPluginsExtraDirs`, the setting in `~/.docker/config.json` that lists extra folders:

```console runnable
$ echo '{"cliPluginsExtraDirs": ["/home/learner/lab/team"]}' > ~/.docker/config.json; docker hello
team copy: hello
$ docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "hello"}}{{json .}}{{end}}{{end}}' | jq
{
  "SchemaVersion": "0.1.0",
  "Vendor": "Switchyard",
  "Version": "team",
  "ShortDescription": "Say hello",
  "Name": "hello",
  "Path": "/home/learner/lab/team/docker-hello",
  "ShadowedPaths": [
    "/home/learner/.docker/cli-plugins/docker-hello",
    "/usr/local/lib/docker/cli-plugins/docker-hello"
  ]
}
$ docker info | sed -n '/^  hello/,/Path/p'
  hello: Say hello (Switchyard)
    Version:  team
    Path:     /home/learner/lab/team/docker-hello
```

The code is right: the team's folder beat the user's own. `ShadowedPaths` lists the copies it hides, in search order. The plain `docker info` output doesn't mention them. Remove the setting, then the user's copy:

```console runnable
$ rm ~/.docker/config.json; docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "hello"}}{{.Path}} {{.ShadowedPaths}}{{end}}{{end}}'
/home/learner/.docker/cli-plugins/docker-hello [/usr/local/lib/docker/cli-plugins/docker-hello]
$ rm ~/.docker/cli-plugins/docker-hello; docker hello
system copy: hello
```

So the order, measured on 29.8.1, is:

1. each folder in `cliPluginsExtraDirs`, in the order listed;
2. `cli-plugins` in the client's config folder, usually `~/.docker/cli-plugins`;
3. `/usr/local/lib/docker/cli-plugins`, `/usr/local/libexec/docker/cli-plugins`, `/usr/lib/docker/cli-plugins`, `/usr/libexec/docker/cli-plugins`.

The first file with the right name wins. Folders in `cliPluginsExtraDirs` override a user's own copies, which is what you want for a team folder and a surprise if you expected your own copy to win.

A copy in your own folder can wrap the system's. This one logs its arguments to stderr and hands everything, including the metadata call, to the real Compose:

```console runnable
$ cat ~/.docker/cli-plugins/docker-compose
#!/bin/sh
# my wrapper around the system's compose
[ "$1" = docker-cli-plugin-metadata ] || echo "wrapper: $*" >&2
exec /usr/libexec/docker/cli-plugins/docker-compose "$@"
$ docker compose version
wrapper: compose version
Docker Compose version v5.5.1
$ docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "compose"}}{{json .}}{{end}}{{end}}' | jq
{
  "SchemaVersion": "0.1.0",
  "Vendor": "Docker Inc.",
  "Version": "v5.5.1",
  "ShortDescription": "Docker Compose",
  "Name": "compose",
  "Path": "/home/learner/.docker/cli-plugins/docker-compose",
  "ShadowedPaths": [
    "/usr/libexec/docker/cli-plugins/docker-compose"
  ]
}
$ rm ~/.docker/cli-plugins/docker-compose
```

Because it `exec`s the real binary, the metadata is Compose's own; only `Path` and `ShadowedPaths` show the wrapper.

### An invalid first copy blocks the rest

Put a copy with no vendor in your own folder, in front of the system's valid copy:

```console runnable
$ cat ~/.docker/cli-plugins/docker-hello
#!/bin/sh
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Version":"broken"}'
  exit 0
fi
echo "broken copy: $*"
$ docker hello; echo rc=$?
docker: unknown command: docker hello

Run 'docker --help' for more information
rc=1
$ docker info 2>&1 | grep -E 'hello'
WARNING: Plugin "/home/learner/.docker/cli-plugins/docker-hello" is not valid: plugin metadata does not define a vendor
$ docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "hello"}}{{json .}}{{end}}{{end}}' | jq -c
{"SchemaVersion":"0.1.0","Version":"broken","Name":"hello","Path":"/home/learner/.docker/cli-plugins/docker-hello","Err":"plugin metadata does not define a vendor","ShadowedPaths":["/usr/local/lib/docker/cli-plugins/docker-hello"]}
$ rm ~/.docker/cli-plugins/docker-hello; docker hello
system copy: hello
```

The valid copy in `/usr/local/lib/docker/cli-plugins` didn't run. The client doesn't fall back to the next copy: it takes the first file that exists, and if that one fails a check, the command is unknown. `ShadowedPaths` still lists the valid copy the broken one hides. Removing the broken copy brings the system one back. The loop in `PluginRunCommand` shows it:

```go
	for _, d := range pluginDirs {
		path := filepath.Join(d, exename)

		// We stat here rather than letting the exec tell us
		// ENOENT because the latter does not distinguish a
		// file not existing from its dynamic loader or one of
		// its libraries not existing.
		if _, err := os.Stat(path); os.IsNotExist(err) {
			continue
		}

		c := &candidate{path: path}
		plugin, err := newPlugin(c, rootcmd.Commands())
		if err != nil {
			return nil, err
		}
		if plugin.Err != nil {
			// TODO: why are we not returning plugin.Err?
			return nil, errPluginNotFound(name)
		}
```

The code's own comment asks the question you'd ask: "why are we not returning plugin.Err?". The answer, today, is that the command just becomes unknown, and only `docker info` or `docker --help` tells you why.

### The config folder moves the plugin folder

`DOCKER_CONFIG` and `--config` choose the client's config folder. The plugin folder is inside it, and so is the `config.json` that holds `cliPluginsExtraDirs`:

```console runnable
$ echo '{"cliPluginsExtraDirs": ["/home/learner/lab/team"]}' > ~/.docker/config.json; ls /home/learner/alt /home/learner/alt/cli-plugins
/home/learner/alt:
cli-plugins

/home/learner/alt/cli-plugins:
docker-hello
$ docker hello; DOCKER_CONFIG=/home/learner/alt docker hello; docker --config /home/learner/alt hello
team copy: hello
alt copy: hello
alt copy: --config /home/learner/alt hello
$ DOCKER_CONFIG=/home/learner/alt docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "hello"}}{{.Path}} {{.ShadowedPaths}}{{end}}{{end}}'
/home/learner/alt/cli-plugins/docker-hello [/usr/local/lib/docker/cli-plugins/docker-hello]
$ DOCKER_CONFIG=/home/learner/alt docker info -f '{{range .ClientInfo.Plugins}}{{.Name}} {{end}}'
agent buildx compose hello mcp model
$ rm -r /home/learner/alt
```

- Without `DOCKER_CONFIG`, the team copy wins, as before.
- `DOCKER_CONFIG=/home/learner/alt` and `--config /home/learner/alt` both ran the `alt` copy. With `--config`, the plugin also got `--config /home/learner/alt` as arguments, like any global option.
- With `/home/learner/alt` as the config folder, the client read `/home/learner/alt/config.json` (there is none, so no extra folders) and searched `/home/learner/alt/cli-plugins`. The team folder dropped out, and the `alt` copy shadows only the system one.
- `env`, which lives in `~/.docker/cli-plugins`, is gone from the list.

### How the folder list is read

```console runnable
$ echo '{"cliPluginsExtraDirs": ["lab/team", "~/lab/team", "/home/learner/lab/missing"]}' > ~/.docker/config.json; cd ~ && docker hello; cd /home/learner/lab && docker hello; cd /tmp && docker hello
team copy: hello
system copy: hello
system copy: hello
$ cd /tmp && docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "hello"}}{{.Path}} {{.ShadowedPaths}}{{end}}{{end}}'
~/lab/team/docker-hello [/usr/local/lib/docker/cli-plugins/docker-hello]
$ echo '{"cliPluginsExtraDirs": "/home/learner/lab/team"}' > ~/.docker/config.json; docker hello; echo rc=$?
WARNING: Error parsing config file (/home/learner/.docker/config.json): json: cannot unmarshal string into Go struct field ConfigFile.cliPluginsExtraDirs of type []string
system copy: hello
rc=0
```

- A relative path is relative to the folder you run `docker` in. From `~`, `lab/team` is the team folder; from `~/lab` and `/tmp` it isn't, so the system copy ran.
- `~` isn't expanded. The second command ran in `/tmp`, where the capture had made a folder literally named `~` holding a copy of the team folder, and the client used `~/lab/team/docker-hello` relative to `/tmp`.
- A folder that doesn't exist, `~/lab/missing`, is skipped without a word.
- The value must be a list. A plain string gives a warning that the config file couldn't be parsed; the client carries on without the extra folders, and the system copy runs with status 0.

Use absolute paths.

### Links, broken links and folders

The client reads each folder's entries with `addPluginCandidatesFromDir`:

```go
func addPluginCandidatesFromDir(res map[string][]string, d string) {
	dentries, err := os.ReadDir(d)
	// Silently ignore any directories which we cannot list (e.g. due to
	// permissions or anything else) or which is not a directory
	if err != nil {
		return
	}
	for _, dentry := range dentries {
		switch mode := dentry.Type() & os.ModeType; mode { //nolint:exhaustive,nolintlint // no need to include all possible file-modes in this list
		case os.ModeSymlink:
			if !debug.IsEnabled() {
				// Skip broken symlinks unless debug is enabled. With debug
				// enabled, this will print a warning in "docker info".
				if _, err := os.Stat(filepath.Join(d, dentry.Name())); errors.Is(err, os.ErrNotExist) {
					continue
				}
			}
		case 0:
			// Regular file, keep going
		default:
			// Something else, ignore.
			continue
		}
		name := dentry.Name()
		if !strings.HasPrefix(name, metadata.NamePrefix) {
			continue
		}
		name = strings.TrimPrefix(name, metadata.NamePrefix)
		var err error
		if name, err = trimExeSuffix(name); err != nil {
			continue
		}
		res[name] = append(res[name], filepath.Join(d, dentry.Name()))
	}
}
```

It keeps regular files and symbolic links whose names start with `docker-`, and skips everything else, including folders. A link's own name is the plugin's name:

```console runnable
$ echo '{"cliPluginsExtraDirs": ["/home/learner/lab/team"]}' > ~/.docker/config.json; ln -s /home/learner/lab/team/docker-hello ~/.docker/cli-plugins/docker-hi; docker hi there
team copy: hi there
$ ln -s /home/learner/lab/gone ~/.docker/cli-plugins/docker-gone; ls -l ~/.docker/cli-plugins
total 4
-rwxr-xr-x 1 learner learner 325 Sep 30 19:14 docker-env
lrwxrwxrwx 1 learner learner  22 Sep 30 19:15 docker-gone -> /home/learner/lab/gone
lrwxrwxrwx 1 learner learner  35 Sep 30 19:15 docker-hi -> /home/learner/lab/team/docker-hello
```

`docker hi` ran the team's `docker-hello` through the link, with `hi there` as arguments. `docker-gone` points to nothing. A broken link is skipped unless debug mode is on:

```console runnable
$ docker info 2>&1 | grep -E 'gone|WARNING: Plugin'; docker -D info 2>&1 | grep -E 'gone'
WARNING: Plugin "/home/learner/.docker/cli-plugins/docker-gone" is not valid: failed to fetch metadata: fork/exec /home/learner/.docker/cli-plugins/docker-gone: no such file or directory
$ DEBUG=1 docker info 2>&1 | grep -E 'gone'
WARNING: Plugin "/home/learner/.docker/cli-plugins/docker-gone" is not valid: failed to fetch metadata: fork/exec /home/learner/.docker/cli-plugins/docker-gone: no such file or directory
```

The first `grep` found nothing: without debug mode the broken link is skipped before any check. The one line came from `docker -D info`. On a fresh node the same link gives the same result, counted, and `docker -D --help` lists it among the invalid plugins:

```console runnable
$ ln -s /home/learner/lab/gone ~/.docker/cli-plugins/docker-gone; docker info 2>&1 | grep -c gone
0
$ docker -D --help | grep -A2 '^Invalid Plugins'
Invalid Plugins:
  gone        failed to fetch metadata: fork/exec /home/learner/.docker/cli-plugins/docker-gone: no such file or directory
```

With `-D` or `DEBUG=1`, the link is kept, fails its metadata call (`no such file or directory` is the error for starting a missing file), and shows up as a warning. Use this when a plugin you installed through a link doesn't appear. A folder named like a plugin is ignored even then:

```console runnable
$ mkdir ~/.docker/cli-plugins/docker-adir; docker info -f '{{range .ClientInfo.Plugins}}{{.Name}} {{end}}'
agent buildx compose env hello hi mcp model
```

```quiz
id: plugin-order
question: "`~/.docker/cli-plugins/docker-compose` is v5.5.1, `/opt/team/docker-compose` is v5.4.0, and `config.json` has `\"cliPluginsExtraDirs\": [\"/opt/team\"]`. Which does `docker compose version` run on Docker 29.8.1?"
options:
  - text: "v5.4.0 from /opt/team"
    correct: true
  - text: "v5.5.1, because your own folder is searched first"
    why: "The source comment says so, but the code appends cliPluginsExtraDirs first, and a run confirms it."
  - text: "The newer one: the client compares versions"
    why: "It compares nothing. The first file found wins."
  - text: "Neither: two plugins with one name are both invalid"
    why: "The second is only shadowed; ShadowedPaths lists it."
explain: "Order: cliPluginsExtraDirs, then the config folder's cli-plugins, then the four system folders."
```

```quiz
id: invalid-first
question: "Your own `~/.docker/cli-plugins/docker-compose` prints metadata without a vendor. The system's copy is fine. What does `docker compose version` do?"
options:
  - text: "Fails with `docker: unknown command: docker compose`"
    correct: true
  - text: "Runs the system's copy"
    why: "The client takes the first file it finds and doesn't try the next one."
  - text: "Runs your copy with a warning"
    why: "An invalid plugin is never run."
  - text: "Prints `plugin metadata does not define a vendor` and exits"
    why: "Only docker info and docker --help show the reason."
explain: "Remove or fix the first copy; docker info shows which file it is."
```

## Why a plugin is rejected

The client checks each candidate in `newPlugin`, in this order, and stops at the first failure:

```go
	// Now apply the candidate tests, so these update p.Err.
	if !isValidPluginName(p.Name) {
		p.Err = newPluginError("plugin candidate %q did not match %q", p.Name, pluginNameFormat)
		return p, nil
	}

	for _, cmd := range cmds {
		// Ignore conflicts with commands which are
		// just plugin stubs (i.e. from a previous
		// call to AddPluginCommandStubs).
		if IsPluginCommand(cmd) {
			continue
		}
		if cmd.Name() == p.Name {
			p.Err = newPluginError("plugin %q duplicates builtin command", p.Name)
			return p, nil
		}
		if cmd.HasAlias(p.Name) {
			p.Err = newPluginError("plugin %q duplicates an alias of builtin command %q", p.Name, cmd.Name())
			return p, nil
		}
	}

	// We are supposed to check for relevant execute permissions here. Instead we rely on an attempt to execute.
	meta, err := c.Metadata()
	if err != nil {
		p.Err = wrapAsPluginError(err, "failed to fetch metadata")
		return p, nil
	}

	if err := json.Unmarshal(meta, &p.Metadata); err != nil {
		p.Err = wrapAsPluginError(err, "invalid metadata")
		return p, nil
	}
	if err := validateSchemaVersion(p.Metadata.SchemaVersion); err != nil {
		p.Err = &pluginError{cause: err}
		return p, nil
	}
	if p.Metadata.Vendor == "" {
		p.Err = newPluginError("plugin metadata does not define a vendor")
		return p, nil
	}
	return p, nil
```

1. The name after `docker-` must match `^[a-z][a-z0-9]*$`: a lowercase letter, then lowercase letters or digits.
2. The name can't be a built-in command or an alias of one. Plugin stubs added earlier are skipped, so two plugins don't clash here.
3. Running it with `docker-cli-plugin-metadata` must succeed. The comment says it: execute permission isn't checked, "we rely on an attempt to execute."
4. The output must be JSON that fits the `Metadata` type.
5. `SchemaVersion` must pass `validateSchemaVersion`.
6. `Vendor` must not be empty.

`validateSchemaVersion` accepts more than `0.1.0`:

```go
// Note that CLI versions before 28.4.1 may not support these versions as they were
// hard-coded to only accept "0.1.0".
func validateSchemaVersion(version string) error {
	if version == "0.1.0" {
		return nil
	}
	if version == "" {
		return errors.New("plugin SchemaVersion version cannot be empty")
	}
	major, _, ok := strings.Cut(version, ".")
	majorVersion, err := strconv.Atoi(major)
	if !ok || err != nil {
		return fmt.Errorf("plugin SchemaVersion %q has wrong format: must be <major>.<minor>.<patch>", version)
	}
	if majorVersion > 1 {
		return fmt.Errorf("plugin SchemaVersion %q is not supported: must be lower than 2.0.0", version)
	}
	return nil
}
```

To see every failure at once, a separate config folder holds twenty candidates, one broken per way. Each is a script like this one, with different JSON or a different name:

```console runnable
$ ls /home/learner/v/cli-plugins
docker-1up
docker-Where
docker-badinterp
docker-badschema
docker-builder
docker-extra
docker-fails
docker-image
docker-my-tool
docker-noschema
docker-noshebang
docker-notjson
docker-novendor
docker-ps
docker-schemaone
docker-schematwo
docker-schemazero
docker-stderr
docker-tool.sh
docker-wrongtype
$ cat /home/learner/v/cli-plugins/docker-novendor
#!/bin/sh
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0"}'
  exit 0
fi
echo "$0 ran"
```

What they print for the metadata call, or how they're broken:

| File | Metadata or problem |
|---|---|
| `docker-1up`, `docker-Where`, `docker-my-tool`, `docker-tool.sh` | `{"SchemaVersion":"0.1.0","Vendor":"x"}`; the names are the problem |
| `docker-ps`, `docker-image`, `docker-builder` | the same JSON; built-in names |
| `docker-novendor` | `{"SchemaVersion":"0.1.0"}` |
| `docker-noschema` | `{"Vendor":"x"}` |
| `docker-badschema` | `{"SchemaVersion":"v1","Vendor":"x"}` |
| `docker-schematwo` | `{"SchemaVersion":"2.0.0","Vendor":"x"}` |
| `docker-schemaone` | `{"SchemaVersion":"1.9.9","Vendor":"x"}` |
| `docker-schemazero` | `{"SchemaVersion":"0.2","Vendor":"x"}` |
| `docker-notjson` | `hello` |
| `docker-extra` | `{"SchemaVersion":"0.1.0","Vendor":"x","Colour":"blue"}`, a field the client doesn't know |
| `docker-wrongtype` | `{"SchemaVersion":"0.1.0","Vendor":"x","Hidden":"yes"}`, a string where a boolean belongs |
| `docker-fails` | `#!/bin/sh` and `exit 3`: prints nothing |
| `docker-stderr` | prints `{"SchemaVersion":"0.1.0","Vendor":"x"}`, writes `oops` to stderr, exits 1 |
| `docker-noshebang` | the single line `echo no shebang`, with no `#!` line |
| `docker-badinterp` | the single line `#!/bin/nosuchshell` |

```console runnable
$ DOCKER_CONFIG=/home/learner/v docker info 2>&1 | grep '^WARNING: Plugin' | sed 's|/home/learner/v/cli-plugins/||'
WARNING: Plugin "docker-1up" is not valid: plugin candidate "1up" did not match "^[a-z][a-z0-9]*$"
WARNING: Plugin "docker-Where" is not valid: plugin candidate "Where" did not match "^[a-z][a-z0-9]*$"
WARNING: Plugin "docker-badinterp" is not valid: failed to fetch metadata: fork/exec /home/learner/v/cli-plugins/docker-badinterp: no such file or directory
WARNING: Plugin "docker-badschema" is not valid: plugin SchemaVersion "v1" has wrong format: must be <major>.<minor>.<patch>
WARNING: Plugin "docker-builder" is not valid: plugin "builder" duplicates builtin command
WARNING: Plugin "docker-fails" is not valid: failed to fetch metadata: exit status 3
WARNING: Plugin "docker-image" is not valid: plugin "image" duplicates builtin command
WARNING: Plugin "docker-my-tool" is not valid: plugin candidate "my-tool" did not match "^[a-z][a-z0-9]*$"
WARNING: Plugin "docker-noschema" is not valid: plugin SchemaVersion version cannot be empty
WARNING: Plugin "docker-noshebang" is not valid: failed to fetch metadata: fork/exec /home/learner/v/cli-plugins/docker-noshebang: exec format error
WARNING: Plugin "docker-notjson" is not valid: invalid metadata: invalid character 'h' looking for beginning of value
WARNING: Plugin "docker-novendor" is not valid: plugin metadata does not define a vendor
WARNING: Plugin "docker-ps" is not valid: plugin "ps" duplicates builtin command
WARNING: Plugin "docker-schematwo" is not valid: plugin SchemaVersion "2.0.0" is not supported: must be lower than 2.0.0
WARNING: Plugin "docker-stderr" is not valid: failed to fetch metadata: exit status 1
WARNING: Plugin "docker-tool.sh" is not valid: plugin candidate "tool.sh" did not match "^[a-z][a-z0-9]*$"
WARNING: Plugin "docker-wrongtype" is not valid: invalid metadata: json: cannot unmarshal string into Go struct field Metadata.Hidden of type bool
```

Line by line:

- **`did not match "^[a-z][a-z0-9]*$"`**: `1up` starts with a digit, `Where` has a capital, `my-tool` a dash, `tool.sh` a dot. Name it `docker-tool`, without an extension.
- **`duplicates builtin command`**: `ps`, `image` and `builder` are the client's own. A built-in always wins; the plugin is never even asked for metadata.
- **`failed to fetch metadata: exit status 3`** and **`exit status 1`**: the metadata call failed. The client checks the exit status even when the JSON was fine, as `docker-stderr` shows. What the plugin wrote to stderr isn't shown.
- **`exec format error`**: the kernel couldn't run the file. Your shell would run a script without a `#!` line through itself, but the client starts the file directly, and the kernel needs the `#!` line to know the interpreter.
- **`no such file or directory`** for `docker-badinterp`: the file exists, but the interpreter in its `#!` line doesn't. The kernel reports the same error as for a missing file.
- **`invalid metadata: invalid character 'h' …`**: the output isn't JSON. Anything else your plugin prints for the metadata call, such as a banner, breaks it.
- **`cannot unmarshal string into Go struct field Metadata.Hidden of type bool`**: the JSON is valid but a field has the wrong type.
- **`SchemaVersion version cannot be empty`**, **`has wrong format`**, **`is not supported: must be lower than 2.0.0`**: the three `validateSchemaVersion` errors.
- **`plugin metadata does not define a vendor`**: the last check.

Which ones passed:

```console runnable
$ DOCKER_CONFIG=/home/learner/v docker info -f '{{range .ClientInfo.Plugins}}{{if not .Err}}{{.Name}} {{end}}{{end}}'
agent buildx compose extra mcp model schemaone schemazero
$ DOCKER_CONFIG=/home/learner/v docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "extra" "schemaone" "schemazero"}}{{json .}}{{println}}{{end}}{{end}}'
{"SchemaVersion":"0.1.0","Vendor":"x","Name":"extra","Path":"/home/learner/v/cli-plugins/docker-extra"}
{"SchemaVersion":"1.9.9","Vendor":"x","Name":"schemaone","Path":"/home/learner/v/cli-plugins/docker-schemaone"}
{"SchemaVersion":"0.2","Vendor":"x","Name":"schemazero","Path":"/home/learner/v/cli-plugins/docker-schemazero"}
```

`extra` passed, and its `Colour` is simply dropped. `1.9.9` and `0.2` passed, because only the major version is checked, and `0.2` isn't even three numbers. The source comment warns that "CLI versions before 28.4.1 may not support these versions as they were hard-coded to only accept "0.1.0"": use `0.1.0`.

`docker --help` lists the invalid ones in a section of their own, with the same reasons:

```console runnable
$ DOCKER_CONFIG=/home/learner/v docker --help | sed -n '/^Invalid Plugins:/,/^$/p'
Invalid Plugins:
  1up         plugin candidate "1up" did not match "^[a-z][a-z0-9]*$"
  Where       plugin candidate "Where" did not match "^[a-z][a-z0-9]*$"
  badinterp   failed to fetch metadata: fork/exec /home/learner/v/cli-plugins/docker-badinterp: no such file or directory
  badschema   plugin SchemaVersion "v1" has wrong format: must be <major>.<minor>.<patch>
  builder     plugin "builder" duplicates builtin command
  fails       failed to fetch metadata: exit status 3
  image       plugin "image" duplicates builtin command
  my-tool     plugin candidate "my-tool" did not match "^[a-z][a-z0-9]*$"
  noschema    plugin SchemaVersion version cannot be empty
  noshebang   failed to fetch metadata: fork/exec /home/learner/v/cli-plugins/docker-noshebang: exec format error
  notjson     invalid metadata: invalid character 'h' looking for beginning of value
  novendor    plugin metadata does not define a vendor
  ps          plugin "ps" duplicates builtin command
  schematwo   plugin SchemaVersion "2.0.0" is not supported: must be lower than 2.0.0
  stderr      failed to fetch metadata: exit status 1
  tool.sh     plugin candidate "tool.sh" did not match "^[a-z][a-z0-9]*$"
  wrongtype   invalid metadata: json: cannot unmarshal string into Go struct field Metadata.Hidden of type bool
```

Running an invalid plugin gives the plain "unknown command", and a built-in name runs the built-in:

```console runnable
$ DOCKER_CONFIG=/home/learner/v docker novendor; echo rc=$?
docker: unknown command: docker novendor

Run 'docker --help' for more information
rc=1
$ DOCKER_CONFIG=/home/learner/v docker Where; echo rc=$?
docker: unknown command: docker Where

Run 'docker --help' for more information
rc=1
$ DOCKER_CONFIG=/home/learner/v docker my-tool; echo rc=$?
docker: unknown command: docker my-tool

Run 'docker --help' for more information
rc=1
$ DOCKER_CONFIG=/home/learner/v docker ps --format '{{.Names}}' | head -n 1; echo rc=$?
rc=0
$ DOCKER_CONFIG=/home/learner/v docker schemaone; DOCKER_CONFIG=/home/learner/v docker extra
/home/learner/v/cli-plugins/docker-schemaone ran
/home/learner/v/cli-plugins/docker-extra ran
```

`docker ps` printed no containers and exited 0: it's the built-in, and there are no containers. A name you thought was free can be taken. `secret` is a Swarm command:

```console runnable
$ docker secret
Usage:  docker secret COMMAND

Manage Swarm secrets

Commands:
  create      Create a secret from a file or STDIN as content
  inspect     Display detailed information on one or more secrets
  ls          List secrets
  rm          Remove one or more secrets

Run 'docker secret COMMAND --help' for more information on a command.
$ docker info | sed -n '/^  secret/,/Path/p'
WARNING: Plugin "/home/learner/.docker/cli-plugins/docker-secret" is not valid: plugin "secret" duplicates builtin command
$ docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "secret"}}{{json .}}{{end}}{{end}}' | jq
{
  "Name": "secret",
  "Path": "/home/learner/.docker/cli-plugins/docker-secret",
  "Err": "plugin \"secret\" duplicates builtin command"
}
```

`docker secret` printed the built-in's help, and `docker info`'s `sed` found no `secret` plugin, only the warning on stderr. A rejected plugin is still an ordinary program you can run by its path:

```console runnable
$ /home/learner/v/cli-plugins/docker-my-tool; echo rc=$?
/home/learner/v/cli-plugins/docker-my-tool ran
rc=0
```

```quiz
id: plugin-name
question: "Which file in `~/.docker/cli-plugins` gives you a working `docker lint2` command?"
options:
  - text: "`docker-lint2`, executable, printing `{\"SchemaVersion\":\"0.1.0\",\"Vendor\":\"me\"}` for the metadata call"
    correct: true
  - text: "`docker-lint2.sh`, executable, with the same metadata"
    why: "The name would be lint2.sh, which fails ^[a-z][a-z0-9]*$."
  - text: "`docker-lint2`, mode 644, with the same metadata"
    why: "The metadata call fails with permission denied."
  - text: "`docker-lint2`, executable, printing `{\"SchemaVersion\":\"0.1.0\"}`"
    why: "Vendor is required."
explain: "A valid name, the x bit, and JSON with SchemaVersion and Vendor."
```

## Hidden plugins and completion

`Hidden: true` keeps a plugin out of the help and out of shell completion. This plugin's metadata sets it, along with a `URL`:

```console runnable
$ docker quiet
hidden plugin ran: quiet
$ docker --help | grep -c -E '^  quiet'
0
$ docker info | sed -n '/^  quiet/,/Path/p'
  quiet: Not in the help (Switchyard)
    Version:  0.1.0
    Path:     /home/learner/.docker/cli-plugins/docker-quiet
$ docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "quiet"}}{{json .}}{{end}}{{end}}' | jq
{
  "SchemaVersion": "0.1.0",
  "Vendor": "Switchyard",
  "Version": "0.1.0",
  "ShortDescription": "Not in the help",
  "URL": "https://example.com/quiet",
  "Hidden": true,
  "Name": "quiet",
  "Path": "/home/learner/.docker/cli-plugins/docker-quiet"
}
```

It runs, it's missing from `docker --help`, and `docker info` still lists it. `Hidden` and `URL` are visible only in the JSON.

Shell completion scripts call the hidden command `docker __complete` with the words typed so far. The last line of its answer, `:4`, is a code for the shell: 4 means "don't offer file names":

```console runnable
$ docker __complete qu 2>/dev/null
:4
$ docker __complete hel 2>/dev/null
hello	Say hello
help	Help about the command
:4
$ docker __complete hello --name '' 2>/dev/null
args: __complete hello --name
$ docker __complete compose '' 2>/dev/null | head -n 4
attach	Attach local standard input, output, and error streams to a service's running container
bridge	Convert compose files into another model
build	Build or rebuild services
commit	Create a new image from a service container's changes
```

- `qu` offered nothing: `quiet` is hidden.
- `hel` offered `hello` with its description, and the built-in `help`.
- For words after a plugin's name, the client runs the plugin with `__complete` and the words, and prints what it answers. The shell plugin just echoed them; Compose, a Go plugin, answers with its subcommands.

The client registers a stub command for each plugin, and the stub's completion function does that delegation:

```go
				ValidArgsFunction: func(cmd *cobra.Command, args []string, toComplete string) ([]string, cobra.ShellCompDirective) {
					// Delegate completion to plugin
					cargs := []string{p.Path, cobra.ShellCompRequestCmd, p.Name} //nolint:prealloc // no need to over-complicate things.
					cargs = append(cargs, args...)
					cargs = append(cargs, toComplete)
					origArgs := os.Args
					os.Args = cargs
					defer func() {
						os.Args = origArgs
					}()
					runCommand, runErr := PluginRunCommand(dockerCLI, p.Name, cmd)
					if runErr != nil {
						return nil, cobra.ShellCompDirectiveError
					}
					runErr = runCommand.Run()
					if runErr == nil {
						os.Exit(0) // plugin already rendered complete data
					}
					return nil, cobra.ShellCompDirectiveError
				},
```

### Hiding the built-ins: `DOCKER_HIDE_LEGACY_COMMANDS`

`Hidden: true` is a plugin's own decision about itself. The client also has a switch that hides
**built-in** commands, and it is an environment variable rather than anything in `config.json`:

```console runnable
$ docker --help | grep -E '^  [a-z]' | wc -l
56
$ DOCKER_HIDE_LEGACY_COMMANDS=1 docker --help | grep -E '^  [a-z]' | wc -l
28
```

Exactly half. All three section headers survive - `Common Commands:`, `Management Commands:` and
`Swarm Commands:` - and what is left underneath them is precisely their own contents:

```console runnable
$ DOCKER_HIDE_LEGACY_COMMANDS=1 docker --help | grep -E '^  [a-z]' | awk '{print $1}' | sort | tr '\n' ' '
agent* bake build builder buildx* compose* container context exec image images info login logout manifest mcp* model* network plugin ps pull push run search swarm system version volume
```

Thirteen Common, fourteen Management, one Swarm. The 28 that went are the top-level commands no
section claims:

```text
attach commit cp create diff events export history import inspect kill load logs pause port rename restart rm rmi save start stats stop tag top unpause update wait
```

Every one has a management-command spelling - `docker rm` is `docker container rm`, `docker rmi` is
`docker image rm` - which is what "legacy" means here. `images` and `ps` have one too and stay,
because they sit in `Common Commands:`: the variable goes by section, not by whether a longer
spelling exists.

Hiding is only hiding. Each still runs, and still has its own help:

```console runnable
$ DOCKER_HIDE_LEGACY_COMMANDS=1 docker ps -q | wc -l; echo "exit=$?"
0
exit=0
$ DOCKER_HIDE_LEGACY_COMMANDS=1 docker images --help | head -3
Usage:  docker images [OPTIONS] [REPOSITORY[:TAG]]

List images
```

This is where it parts company with the `Hidden: true` above, which takes a plugin out of shell
completion as well. The variable does not:

```console runnable
$ DOCKER_HIDE_LEGACY_COMMANDS=1 docker __complete ima 2>/dev/null
image	Manage images
images	List images
:4
```

Identical to the unset run. A shell still offers what the help has stopped listing, so this is a
tidier `--help` and nothing more - not a way to stop anyone using those commands. And any non-empty
value turns it on, which is worth knowing before writing `=false` and expecting off:

| value | commands in the help |
| --- | --- |
| unset or empty | 56 |
| `1` | 28 |
| `0` | 28 |
| `false` | 28 |

### `DOCKER_CLI_EXPERIMENTAL`, which no longer does anything

`DOCKER_CLI_EXPERIMENTAL` appears in plenty of older write-ups, where it gated experimental client
commands - `docker manifest` among them. On this client it gates nothing, and the client has no
experimental field left to report:

```console runnable
$ docker version --format '{{json .Client}}'
{"Version":"29.8.1","ApiVersion":"1.56","DefaultAPIVersion":"1.56","GitCommit":"4a63305","GoVersion":"go1.26.8","Os":"linux","Arch":"arm64","BuildTime":"Tue Sep 15 16:24:36 2026","Context":"default"}
```

Nine fields, none of them `Experimental`, and that JSON is byte-identical with the variable set to
`enabled` and to `disabled`. The command it used to gate is listed and runs either way:

```console runnable
$ docker --help | grep -c '^  manifest'
1
$ DOCKER_CLI_EXPERIMENTAL=disabled docker --help | grep -c '^  manifest'
1
$ DOCKER_CLI_EXPERIMENTAL=disabled docker manifest inspect busybox:1.36 >/dev/null; echo "exit=$?"
exit=0
```

`manifest` is still experimental - its `--help` says so, which as [[multi-platform-and-cache]]
shows is now the only place that status appears. It is just not switchable from the environment any
more. Read an inherited `DOCKER_CLI_EXPERIMENTAL=enabled` in an old script for what it is:
harmless, and not the reason anything works.

## Settings for plugins in config.json

The docs describe one key for plugins: "The property `plugins` contains settings specific to CLI plugins. The key is the plugin name, while the value is a further map of options, which are specific to that plugin." (from the docs). Their sample:

```json
{
  "plugins": {
    "plugin1": {
      "option": "value"
    },
    "plugin2": {
      "anotheroption": "anothervalue",
      "athirdoption": "athirdvalue"
    }
  }
}
```

In the client's config type, `plugins` is a map of maps of strings, next to the other keys this lesson uses:

```go
	CLIPluginsExtraDirs  []string                     `json:"cliPluginsExtraDirs,omitempty"`
	Plugins              map[string]map[string]string `json:"plugins,omitempty"`
	Aliases              map[string]string            `json:"aliases,omitempty"`
	Features             map[string]string            `json:"features,omitempty"`
```

Values are strings: `"true"`, not `true`. The client passes nothing to the plugin; a plugin reads its own entry. Go plugins call `PluginConfig`:

```go
// PluginConfig retrieves the requested option for the given plugin.
func (c *ConfigFile) PluginConfig(pluginname, option string) (string, bool) {
	if c.Plugins == nil {
		return "", false
	}
	pluginConfig, ok := c.Plugins[pluginname]
	if !ok {
		return "", false
	}
	value, ok := pluginConfig[option]
	return value, ok
}
```

A shell plugin reads the file:

```console runnable
$ cat ~/.docker/cli-plugins/docker-greet
#!/bin/sh
# docker-greet: reads its own options from config.json
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","Version":"1.0.0","ShortDescription":"Greet"}'
  exit 0
fi
config="${DOCKER_CONFIG:-$HOME/.docker}/config.json"
greeting=$(jq -r '.plugins.greet.greeting // "hello"' "$config" 2>/dev/null || echo hello)
echo "$greeting from $config"
$ docker greet
hello from /home/learner/.docker/config.json
$ echo '{"plugins": {"greet": {"greeting": "good morning"}}}' > ~/.docker/config.json; docker greet
good morning from /home/learner/.docker/config.json
```

The script finds the file from `DOCKER_CONFIG`, like the client. But the client doesn't export `DOCKER_CONFIG` when you use `--config`:

```console runnable
$ docker --config /home/learner/.docker env | grep -c DOCKER_CONFIG
0
$ mkdir -p /home/learner/other && echo '{"plugins": {"greet": {"greeting": "hi from other"}}}' > /home/learner/other/config.json; DOCKER_CONFIG=/home/learner/other docker greet; docker --config /home/learner/other greet
docker: unknown command: docker greet

Run 'docker --help' for more information
docker: unknown command: docker greet

Run 'docker --help' for more information
```

Both commands failed, and for the reason seen earlier: `greet` was in `~/.docker/cli-plugins`, and a different config folder means a different plugin folder. With `greet` moved to a system folder, it runs both ways:

```console runnable
$ mkdir -p /home/learner/other && echo '{"plugins": {"greet": {"greeting": "hi from other"}}}' > /home/learner/other/config.json; DOCKER_CONFIG=/home/learner/other docker greet; docker --config /home/learner/other greet
hi from other from /home/learner/other/config.json
good morning from /home/learner/.docker/config.json
```

With `DOCKER_CONFIG` it read `/home/learner/other/config.json`. With `--config` it read the default file, because `--config /home/learner/other` was only in its arguments. A shell plugin that reads its settings should look for `--config` among the arguments before its name, as it does for `--context`.

The same `plugins` map holds the hook settings in the next section.

## Hooks: hints after a command

After some commands, Docker Desktop prints hints under a bold **What's next:**. They come from CLI plugins, through *hooks*. This is the relevant part of `config.json` on a Mac running Docker Desktop, whose client is 29.2.1:

```console runnable
$ docker version -f '{{.Client.Version}}'
29.2.1
$ jq '{features, plugins}' ~/.docker/config.json
{
  "features": {
    "hooks": "true"
  },
  "plugins": {
    "-x-cli-hints": {
      "enabled": "true"
    },
    "ai": {
      "hooks": "build,buildx build,run,compose"
    },
    "compose": {
      "hooks": "logs,compose logs,compose attach,compose up"
    },
    "debug": {
      "hooks": "exec"
    },
    "offload": {
      "hooks": "build,buildx,compose,container,exec,image,images,info,network,ps,pull,run,system,volume"
    },
    "scout": {
      "hooks": "pull,buildx build"
    }
  }
}
```

- `"features": {"hooks": "true"}` turns hooks on.
- Each `plugins` entry with a `hooks` key names commands. After `docker pull`, the client asks the `scout` plugin for a hint; after `docker exec`, the `debug` plugin.
- `-x-cli-hints` isn't a valid plugin name, so it can't be a plugin; the hook code reads only the keys `hooks` and `error-hooks`.

When a hook matches, the client runs the plugin with its own name, `docker-cli-plugin-hooks` and a JSON request, then reads a JSON response:

```go
// RunHook executes the plugin's hooks command
// and returns its unprocessed output.
func (p *Plugin) RunHook(ctx context.Context, hookData hooks.Request) ([]byte, error) {
	hDataBytes, err := json.Marshal(hookData)
	if err != nil {
		return nil, wrapAsPluginError(err, "failed to marshall hook data")
	}

	pCmd := exec.CommandContext(ctx, p.Path, p.Name, metadata.HookSubcommandName, string(hDataBytes)) // #nosec G204 -- ignore "Subprocess launched with a potential tainted input or cmd arguments"
	pCmd.Env = os.Environ()
	pCmd.Env = append(pCmd.Env, metadata.ReexecEnvvar+"="+os.Args[0])

	out, err := pCmd.Output()
	if err != nil {
		if _, ok := errors.AsType[*exec.ExitError](err); ok {
			return nil, wrapAsPluginError(err, "plugin hook subcommand exited unsuccessfully")
		}
		return nil, wrapAsPluginError(err, "failed to execute plugin hook subcommand: "+pCmd.String())
	}
	return out, nil
}
```

The request and response types:

```go
// Request is the type representing the information
// that plugins declaring support for hooks get passed when
// being invoked following a CLI command execution.
type Request struct {
	// RootCmd is a string representing the matching hook configuration
	// which is currently being invoked. If a hook for "docker context"
	// is configured and the user executes "docker context ls", the plugin
	// is invoked with "context".
	RootCmd string `json:"RootCmd,omitzero"`

	// Flags contains flags that were set on the command for which the
	// hook was invoked. It uses flag names as key, with leading hyphens
	// removed ("--flag" and "-flag" are included as "flag" and "f").
	//
	// Flag values are not included and are set to an empty string,
	// except for boolean flags known to the CLI itself, for which
	// the value is either "true", or "false".
	//
	// Plugins can use this information to adjust their [Response]
	// based on whether the command triggering the hook was invoked
	// with.
	Flags map[string]string `json:"Flags,omitzero"`

	// CommandError is a string containing the error output (if any)
	// of the command for which the hook was invoked.
	CommandError string `json:"CommandError,omitzero"`
}

// Response represents a plugin hook response. Plugins
// declaring support for CLI hooks need to print a JSON
// representation of this type when their hook subcommand
// is invoked.
type Response struct {
	Type     ResponseType `json:"Type"`
	Template string       `json:"Template,omitzero"`
}
```

`Type` 0, `NextSteps`, is the only response type. `Template` is the text to print.

### A hook plugin

This plugin logs each request and answers with whatever `~/lab/hint.json` holds, so the tests below only change that file:

```console runnable
$ cat ~/.docker/cli-plugins/docker-hint
#!/bin/sh
# docker-hint: a plugin that only answers hooks
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","ShortDescription":"Print hints"}'
  exit 0
fi
if [ "$2" = docker-cli-plugin-hooks ]; then
  echo "$3" >> /tmp/hint.log
  cat /home/learner/lab/hint.json
  exit 0
fi
echo "hint: nothing to run"
$ cat /home/learner/lab/hint.json
{"Type":0,"Template":"Mount it: docker run -v {{argValue 0}}:/data alpine"}
```

The client runs hooks only when its standard output is a terminal. To test that from a script, this Python helper runs a command on a pseudo-terminal, a fake terminal the kernel provides, and prints what the command wrote:

```python
# ptyrun.py: run a command with a pseudo-terminal as its stdin, stdout and stderr
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
out = b''
while True:
    try:
        d = os.read(fd, 4096)
    except OSError:
        break
    if not d:
        break
    out += d
_, st = os.waitpid(pid, 0)
sys.stdout.write(out.decode().replace('\r\n', '\n'))
sys.exit(os.waitstatus_to_exitcode(st))
```

A hook for `volume create`, first without the feature, then with it:

```console runnable
$ echo '{"plugins": {"hint": {"hooks": "volume create"}}}' > ~/.docker/config.json; python3 ~/ptyrun.py docker volume create v1
v1
$ echo '{"features": {"hooks": "true"}, "plugins": {"hint": {"hooks": "volume create"}}}' > ~/.docker/config.json; python3 ~/ptyrun.py docker volume create v1
v1

What's next:
    Mount it: docker run -v v1:/data alpine
$ docker volume create v1; cat /tmp/hint.log
v1
{"RootCmd":"volume create","Flags":{}}
```

- Without `features.hooks`, nothing: hooks are off by default.
- With it, the volume's name, a blank line, `What's next:`, and the hint indented by four spaces. `{{argValue 0}}` became `v1`, the command's first argument.
- Without a terminal (the third command writes to a pipe), no hint, and the log has only the one request from before. The request says which hook matched (`RootCmd`) and which flags were set (`Flags`, empty here).

The flags come with names but not values:

```console runnable
$ python3 ~/ptyrun.py docker volume create --label team=a --driver local v2; tail -n 1 /tmp/hint.log
v2

What's next:
    Mount it: docker run -v v2:/data alpine
{"RootCmd":"volume create","Flags":{"driver":"","label":""}}
$ python3 ~/ptyrun.py docker volume ls -q
v1
v2
```

`docker volume ls` doesn't match `volume create`, so no hint.

### When hooks run

The client decides in two places. After a built-in command, if there's a subcommand, stdout is a terminal, and hooks are enabled:

```go
	// If the command is being executed in an interactive terminal
	// and hooks are enabled, run the plugin hooks. Print the command's
	// error first so that hook output is rendered after the error.
	if subCommand != nil && dockerCli.Out().IsTerminal() && dockerCli.HooksEnabled() {
		errMessage := cmdErrorMessage(err)
		err = printCommandError(dockerCli.Err(), err)
		pluginmanager.RunCLICommandHooks(ctx, dockerCli, cmd, subCommand, errMessage)
	}
```

After a plugin, with the same two checks, and only if the plugin was found (`!errdefs.IsNotFound(err)`), so an unknown command never gets a hint:

```go
		if err != nil || pluginmanager.IsPluginCommand(ccmd) {
			err := tryPluginRun(ctx, dockerCli, cmd, args[0], envs)
			if ccmd != nil && dockerCli.Out().IsTerminal() && dockerCli.HooksEnabled() && !errdefs.IsNotFound(err) {
				errMessage := cmdErrorMessage(err)
				err = printCommandError(dockerCli.Err(), err)
				pluginmanager.RunPluginHooks(ctx, dockerCli, cmd, ccmd, args, errMessage)
			}
```

Whether hooks are enabled, in `HooksEnabled`:

```go
func (cli *DockerCli) HooksEnabled() bool {
	// use DOCKER_CLI_HOOKS env var value if set and not empty
	if v := os.Getenv("DOCKER_CLI_HOOKS"); v != "" {
		enabled, err := strconv.ParseBool(v)
		if err != nil {
			return false
		}
		return enabled
	}
	// legacy support DOCKER_CLI_HINTS env var
	if v := os.Getenv("DOCKER_CLI_HINTS"); v != "" {
		enabled, err := strconv.ParseBool(v)
		if err != nil {
			return false
		}
		return enabled
	}
	featuresMap := cli.ConfigFile().Features
	if v, ok := featuresMap["hooks"]; ok {
		enabled, err := strconv.ParseBool(v)
		if err != nil {
			return false
		}
		return enabled
	}
	// default to false
	return false
}
```

`DOCKER_CLI_HOOKS` wins if set, then the older `DOCKER_CLI_HINTS`, then `features.hooks` in `config.json`. Each is parsed as a boolean, and a value that isn't one means off:

```console runnable
$ DOCKER_CLI_HOOKS=0 python3 ~/ptyrun.py docker volume create v1
v1
$ DOCKER_CLI_HOOKS=maybe python3 ~/ptyrun.py docker volume create v1
v1
$ DOCKER_CLI_HINTS=false python3 ~/ptyrun.py docker volume create v1
v1
$ echo '{"plugins": {"hint": {"hooks": "volume create"}}}' > ~/.docker/config.json; DOCKER_CLI_HOOKS=1 python3 ~/ptyrun.py docker volume create v1
v1

What's next:
    Mount it: docker run -v v1:/data alpine
```

The last one has no `features` key at all; `DOCKER_CLI_HOOKS=1` turned hooks on for that command.

```command
id: hooks-off
question: "Hooks are on in your config.json. Create the volume `cache` without any hints, for this one command, without editing config.json."
accept:
  - DOCKER_CLI_HOOKS=0 docker volume create cache
  - DOCKER_CLI_HOOKS=false docker volume create cache
  - DOCKER_CLI_HINTS=false docker volume create cache
pattern: '^DOCKER_CLI_(HOOKS|HINTS)=(0|false|False|FALSE|f|F) docker volume create cache$'
```

### Which commands match

A hook is a comma-separated list of command prefixes, compared word by word:

```go
func pluginMatch(pluginCfg map[string]string, subCmd string, cmdErrorMessage string) (string, bool) {
	// Check "hooks" first — these always fire regardless of command outcome.
	if match, ok := matchHookConfig(pluginCfg["hooks"], subCmd); ok {
		return match, true
	}

	// Check "error-hooks" — these only fire when there was an error.
	if cmdErrorMessage != "" {
		if match, ok := matchHookConfig(pluginCfg["error-hooks"], subCmd); ok {
			return match, true
		}
	}

	return "", false
}

// matchHookConfig checks if a comma-separated hook configuration string
// contains a prefix match for the given subcommand.
func matchHookConfig(configuredHooks string, subCmd string) (string, bool) {
	if configuredHooks == "" {
		return "", false
	}

	for hookCmd := range strings.SplitSeq(configuredHooks, ",") {
		if hookMatch(hookCmd, subCmd) {
			return hookCmd, true
		}
	}

	return "", false
}

func hookMatch(hookCmd, subCmd string) bool {
	hookCmdTokens := strings.Split(hookCmd, " ")
	subCmdTokens := strings.Split(subCmd, " ")

	if len(hookCmdTokens) > len(subCmdTokens) {
		return false
	}

	for i, v := range hookCmdTokens {
		if v != subCmdTokens[i] {
			return false
		}
	}

	return true
}
```

```console runnable
$ echo '{"features": {"hooks": "true"}, "plugins": {"hint": {"hooks": "network,vol,image ls"}}}' > ~/.docker/config.json; rm /tmp/hint.log; python3 ~/ptyrun.py docker network ls -q --no-trunc | wc -l; python3 ~/ptyrun.py docker volume ls -q; python3 ~/ptyrun.py docker image ls -q | wc -l; cat /tmp/hint.log
3
v1
v2
2
{"RootCmd":"network","Flags":{"no-trunc":"true","quiet":"true"}}
{"RootCmd":"image ls","Flags":{"quiet":"true"}}
```

- `network` matched `network ls`: a prefix of whole words. The request's `RootCmd` is the hook that matched, `network`, not the full command.
- `vol` didn't match `volume ls`. Words are compared whole.
- `image ls` matched. `docker images` wouldn't: its command name is `images`.
- Boolean flags do carry a value, `"true"`; `-q` arrives under its long name, `quiet`.
- No hint was printed after either. `ptyrun.py` passes on everything the terminal received, so `wc -l` would have counted hint lines, but the counts are only the output: 3 networks, 2 images. The template still says `{{argValue 0}}`, and these commands have no arguments, so the template failed and the hint was dropped. The log proves both hooks were called.

The list is split on commas and nothing else, so write it without spaces, as Docker Desktop does. From `matchHookConfig` and `hookMatch` above: in `"network, volume"`, the second hook is ` volume`, which splits into an empty word and `volume`, and the empty word never equals a command's first word.

### The template

`Template` can use Go template functions that read the command:

```go
const maxMessages = 10

func ParseTemplate(hookTemplate string, cmd *cobra.Command) ([]string, error) {
	out := hookTemplate
	if strings.Contains(hookTemplate, "{{") {
		// Message may be a template.
		msgContext := commandInfo{cmd: cmd}

		tmpl, err := template.New("").Funcs(template.FuncMap{
			"command":   msgContext.command,
			"flagValue": msgContext.flagValue,
			"argValue":  msgContext.argValue,

			// kept for backward-compatibility with old templates.
			"flag": func(_ any, flagName string) (string, error) { return msgContext.flagValue(flagName) },
			"arg":  func(_ any, i int) (string, error) { return msgContext.argValue(i) },
		}).Parse(hookTemplate)
		if err != nil {
			return nil, err
		}
		var b bytes.Buffer
		err = tmpl.Execute(&b, msgContext)
		if err != nil {
			return nil, err
		}
		out = b.String()
	}
	if n := strings.Count(out, "\n"); n > maxMessages {
		return nil, fmt.Errorf("hook template contains too many messages (%d): maximum is %d", n, maxMessages)
	}
	return strings.SplitN(out, "\n", maxMessages), nil
}
```

```console runnable
$ cat /home/learner/lab/hint.json; echo '{"features": {"hooks": "true"}, "plugins": {"hint": {"hooks": "volume create"}}}' > ~/.docker/config.json; python3 ~/ptyrun.py docker volume create --driver local v3
{"Type":0,"Template":"command={{command}} driver={{flagValue \"driver\"}} first={{argValue 0}}\nold: {{.Name}} {{flag . \"driver\"}} {{arg . 0}}"}
v3

What's next:
    command=create driver=local first=v3
    old: create local v3
```

`{{command}}` is the command's own name, `create`, not `volume create`. `{{flagValue "driver"}}` is the flag's value, which the request didn't carry. `{{argValue 0}}` is the first argument. The second line uses the older forms, kept "for backward-compatibility with old templates" (from the source).

A hook that goes wrong is skipped without a word. `-D` shows why, as debug lines on stderr:

```console runnable
$ cat /home/learner/lab/hint.json; python3 ~/ptyrun.py docker volume create v3
{"Type":0,"Template":"label={{flagValue \"nosuch\"}}"}
v3
$ python3 ~/ptyrun.py docker -D volume create v3 | grep -v -E '^v3$'
time="2026-09-30T19:17:05Z" level=debug msg="Plugin hook invocation failed" error="template: :1:8: executing \"\" at <flagValue \"nosuch\">: error calling flagValue: failed to parse hook template: flagValue: no flags found" plugin=hint
```

`nosuch` isn't a flag of `volume create`, so the template failed. The other failures:

```console runnable
$ cat /home/learner/lab/hint.json; python3 ~/ptyrun.py docker -D volume create v3 | grep -v -E '^v3$'
{"Type":0,"Template":"1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11"}

What's next:
    1
    2
    3
    4
    5
    6
    7
    8
    9
    10
11
$ cat /home/learner/lab/hint.json; python3 ~/ptyrun.py docker -D volume create v3 | grep -v -E '^v3$'
{"Type":1,"Template":"hi"}
time="2026-09-30T19:17:05Z" level=debug msg="Plugin hook invocation failed" error="unexpected hook response type: 1" plugin=hint
$ cat /home/learner/lab/hint.json; python3 ~/ptyrun.py docker -D volume create v3 | grep -v -E '^v3$'
{"Type":0,"Template":"  "}
time="2026-09-30T19:17:05Z" level=debug msg="Plugin responded with an empty hook message; ignoring" plugin=hint
$ cat /home/learner/lab/hint.json; python3 ~/ptyrun.py docker -D volume create v3 | grep -v -E '^v3$'
not json
time="2026-09-30T19:17:05Z" level=debug msg="Plugin hook invocation failed" error="failed to unmarshal hook response (\"not json\\n\"): invalid character 'o' in literal null (expecting 'u')" plugin=hint
```

- **Eleven lines** were printed, but not as eleven hints. The limit counts newlines: ten newlines are allowed, and `SplitN(out, "\n", 10)` then leaves `10\n11` as the tenth message, so `11` lands at the start of a line with no indent.
- **`"Type":1`**: "unexpected hook response type: 1".
- **A template of spaces**: "Plugin responded with an empty hook message; ignoring".
- **Not JSON**: "failed to unmarshal hook response".

Twelve lines, eleven newlines, is over the limit:

```console runnable
$ cat /home/learner/lab/hint.json; python3 ~/ptyrun.py docker -D version -f '{{.Client.Version}}'
{"Type":0,"Template":"1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12"}
29.8.1
time="2026-09-30T19:18:39Z" level=debug msg="Plugin hook invocation failed" error="hook template contains too many messages (11): maximum is 10" plugin=hint
```

The heading's bold comes from terminal escape codes; `cat -A` shows them, and shows that an empty line inside a template is kept:

```console runnable
$ cat /home/learner/lab/hint.json; python3 ~/ptyrun.py docker volume create v3 | cat -A
{"Type":0,"Template":"First line\n\nThird line after an empty one"}
v3$
$
^[[1mWhat's next:^[[0m$
    First line$
    $
    Third line after an empty one$
```

`^[[1m` turns bold on and `^[[0m` turns it off. The printer adds the blank line, the heading and four spaces before each message, including the empty one:

```go
const (
	whatsNext = "\n\033[1mWhat's next:\033[0m\n"
	indent    = "    "
)

// PrintNextSteps renders list of [NextSteps] messages and writes them
// to out. It is a no-op if messages is empty.
func PrintNextSteps(out io.Writer, messages []string) {
	if len(messages) == 0 {
		return
	}

	_, _ = io.WriteString(out, whatsNext)
	for _, msg := range messages {
		_, _ = io.WriteString(out, indent)
		_, _ = io.WriteString(out, msg)
		_, _ = io.WriteString(out, "\n")
	}
}
```

It writes to the command's stderr, not stdout, so `docker volume create v1 > name.txt` would still show the hint on the terminal and keep it out of the file:

```go
func runHooks(ctx context.Context, cfg *configfile.ConfigFile, rootCmd, subCommand *cobra.Command, invokedCommand string, flags map[string]string, cmdErrorMessage string) {
	nextSteps := invokeAndCollectHooks(ctx, cfg, rootCmd, subCommand, invokedCommand, flags, cmdErrorMessage)
	hooks.PrintNextSteps(subCommand.ErrOrStderr(), nextSteps)
}
```

### Hooks on failure, and after plugins

`error-hooks` fire only when the command failed, and the request carries the error. `hint.json` now holds `{"Type":0,"Template":"Command failed: {{command}}"}`:

```console runnable
$ echo '{"features": {"hooks": "true"}, "plugins": {"hint": {"error-hooks": "volume rm,run"}}}' > ~/.docker/config.json; rm /tmp/hint.log; python3 ~/ptyrun.py docker volume rm v3; echo rc=$?
v3
rc=0
$ python3 ~/ptyrun.py docker volume rm nosuch; echo rc=$?
Error response from daemon: get nosuch: no such volume

What's next:
    Command failed: rm
rc=1
$ python3 ~/ptyrun.py docker run --rm alpine:3.22 sh -c 'exit 3'; echo rc=$?

What's next:
    Command failed: run
rc=3
$ cat /tmp/hint.log
{"RootCmd":"volume rm","Flags":{},"CommandError":"Error response from daemon: get nosuch: no such volume"}
{"RootCmd":"run","Flags":{"rm":"true"},"CommandError":"exited with code 3"}
```

- Removing `v3` worked, so no hint.
- Removing `nosuch` failed. The error came first, then the hint: the client prints the error before running hooks so the hint ends up last.
- `docker run` exited 3 because the container did. That error has no message, so the request says `exited with code 3`, as `cmdErrorMessage` builds it (from the source).
- The command's exit status is unchanged by the hook.

Hooks also run after plugin commands, where the client can't parse the flags, so it collects every word that starts with a dash. Here `hint.json` holds `{"Type":0,"Template":"after the plugin"}`, and `docker-hello` now ends with `exit "${HELLO_EXIT:-0}"`, so it exits with `$HELLO_EXIT` when that's set:

```go
// getNaiveFlags string-matches argv and parses them into a map.
// This is used when calling hooks after a plugin command, since
// in this case we can't rely on the cobra command tree to parse
// flags in this case. In this case, no values are ever passed,
// since we don't have enough information to process them.
func getNaiveFlags(args []string) map[string]string {
	flags := make(map[string]string)
	for _, arg := range args {
		if strings.HasPrefix(arg, "--") {
			flags[arg[2:]] = ""
			continue
		}
		if strings.HasPrefix(arg, "-") {
			flags[arg[1:]] = ""
		}
	}
	return flags
}
```

```console runnable
$ echo '{"features": {"hooks": "true"}, "plugins": {"hint": {"hooks": "hello"}}}' > ~/.docker/config.json; rm /tmp/hint.log; python3 ~/ptyrun.py docker hello --name x -v world; cat /tmp/hint.log
args: hello --name x -v world

What's next:
    after the plugin
{"RootCmd":"hello","Flags":{"name":"","v":""}}
$ HELLO_EXIT=4 python3 ~/ptyrun.py docker --context default hello; echo rc=$?; tail -n 1 /tmp/hint.log
args: --context default hello

What's next:
    after the plugin
rc=4
{"RootCmd":"hello","Flags":{},"CommandError":"exited with code 4"}
```

`--name` and `-v` became `name` and `v`, with no values; `x` and `world` were dropped. The second run failed with status 4; the hook still ran, with `exited with code 4`, and the global `--context default` didn't stop the match.

```quiz
id: hook-terminal
question: "Hooks are on and `scout` hooks `pull`. `docker pull alpine` in your terminal ends with a What's next hint. The same command in a CI job, or piped into `less`, doesn't. Why?"
options:
  - text: "The client runs hooks only when its standard output is a terminal"
    correct: true
  - text: "CI sets DOCKER_CLI_HOOKS=0 automatically"
    why: "Nothing sets it for you. The check is on stdout."
  - text: "Hints are printed only for errors in scripts"
    why: "Those are error-hooks, and they need a terminal too."
  - text: "less strips the What's next section"
    why: "The client never printed it."
explain: "`dockerCli.Out().IsTerminal()` is part of the condition, for built-in commands and plugins alike."
```

```quiz
id: hook-prefix
question: "A plugin's hook setting is `\"hooks\": \"image\"`. After which command does the client call it?"
options:
  - text: "`docker image ls`"
    correct: true
  - text: "`docker images`"
    why: "That command's name is images, a different word."
  - text: "`docker imagetools`"
    why: "Words are compared whole, not as strings."
  - text: "`docker buildx imagetools inspect`"
    why: "The first word is buildx."
explain: "Each hook is split into words, and each word must equal the command's word in the same place."
```

## docker build is a plugin call

`docker build` is a built-in command, but the client forwards it to the buildx plugin before the built-in gets a chance. The only exception in the code is a Windows engine that doesn't advertise BuildKit. A stand-in for buildx shows what buildx receives. It hands the metadata call to the real buildx, so the client accepts it, and otherwise prints its arguments and two variables:

```console runnable
$ cat ~/.docker/cli-plugins/docker-buildx
#!/bin/sh
# a stand-in for buildx that shows what it receives
if [ "$1" = docker-cli-plugin-metadata ]; then
  exec /usr/libexec/docker/cli-plugins/docker-buildx "$@"
fi
echo "args: $*"
env | grep -E '^(BUILDX_BUILDER|OTEL_RESOURCE_ATTRIBUTES)='
$ docker build -t demo /home/learner/lab/ctx
args: buildx build -t demo /home/learner/lab/ctx
BUILDX_BUILDER=default
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker
$ docker image build /home/learner/lab/ctx
args: buildx build /home/learner/lab/ctx
BUILDX_BUILDER=default
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20image
$ docker --context default build --builder mine /home/learner/lab/ctx
args: --context default buildx build --builder mine /home/learner/lab/ctx
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker
$ BUILDX_BUILDER=other docker build /home/learner/lab/ctx
args: buildx build /home/learner/lab/ctx
BUILDX_BUILDER=other
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker
$ docker builder prune -f
args: buildx prune -f
BUILDX_BUILDER=default
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20builder
$ docker builder ls
args: buildx ls
BUILDX_BUILDER=default
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20builder
$ docker bake --print
args: buildx bake --print
BUILDX_BUILDER=default
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker
$ docker buildx ls
args: buildx ls
OTEL_RESOURCE_ATTRIBUTES=docker.cli.cobra.command_path=docker%20buildx
```

- `docker build …` became `buildx build …`, and `docker image build` too.
- `docker builder prune -f` became `buildx prune -f`, and `docker builder ls` became `buildx ls`: every `docker builder` subcommand goes to buildx when it's installed.
- `docker bake` became `buildx bake`.
- A forwarded command gets `BUILDX_BUILDER=default`, the current context's name, so it builds with that context's own builder even if you picked another with `docker buildx use` (the reason given in the source, below). It's left out when you chose a builder, with `--builder` or your own `BUILDX_BUILDER`.
- The telemetry command path is the part of your command before the forwarded word: `docker` for `docker build` and `docker bake`, `docker image` for `docker image build`, `docker builder` for `docker builder …`.
- Global options before `build` stay where they were: `--context default buildx build …`.
- `docker buildx ls`, typed directly, is an ordinary plugin call with no `BUILDX_BUILDER`.

The forwarding table, from `cmd/docker/builder.go`:

```go
	aliases := [][3][]string{
		{
			{"bake"},
			{alias, "bake"},
			{},
		},
		{
			{"builder"},
			{alias},
			{"builder"},
		},
		{
			{"build"},
			{alias, "build"},
			{},
		},
		{
			{"image", "build"},
			{alias, "build"},
			{"image"},
		},
	}
```

And the variable:

```go
	// If build subcommand is forwarded, user would expect "docker build" to
	// always create a local docker image (default context builder). This is
	// for better backward compatibility in case where a user could switch to
	// a docker container builder with "docker buildx --use foo" which does
	// not --load by default. Also makes sure that an arbitrary builder name
	// is not being set in the command line or in the environment before
	// setting the default context and keep "buildx install" behavior if being
	// set (builder alias).
	if forwarded && !useAlias && !hasBuilderName(args, os.Environ()) {
		envs = append([]string{"BUILDX_BUILDER=" + dockerCli.CurrentContext()}, envs...)
	}

	// overwrite the command path for this plugin using the alias name.
	cmd.Annotations[metadata.CommandAnnotationPluginCommandPath] = strings.Join(append([]string{cmd.CommandPath()}, fwcmdpath...), " ")

	return fwargs, fwosargs, envs, nil
```

`DOCKER_BUILDKIT` is read first. It must be a boolean, and `0` keeps the old builder, with a warning:

```console runnable
$ DOCKER_BUILDKIT=maybe docker build /home/learner/lab/ctx; echo rc=$?
DOCKER_BUILDKIT environment variable expects boolean value: strconv.ParseBool: parsing "maybe": invalid syntax
rc=1
$ DOCKER_BUILDKIT=0 docker build -q -t legacy /home/learner/lab/ctx; echo rc=$?; docker rmi legacy
DEPRECATED: The legacy builder is deprecated and will be removed in a future release.
            BuildKit is currently disabled; enable it by removing the DOCKER_BUILDKIT=0
            environment-variable.

sha256:1a078de216960e8f3ee78fac49560a23ba91fcd7e4d9e684aa455cc590300f2b
rc=0
Untagged: legacy:latest
Deleted: sha256:1a078de216960e8f3ee78fac49560a23ba91fcd7e4d9e684aa455cc590300f2b
```

### The builder alias

`config.json` has an `aliases` map, and `builder` is the only name it may set. Pointing it at a plugin sends `build` and `builder` there instead of buildx:

```console runnable
$ echo '{"aliases": {"builder": "hello"}}' > ~/.docker/config.json; docker build -t demo /home/learner/lab/ctx; docker builder ls
args: hello build -t demo /home/learner/lab/ctx
args: hello ls
$ echo '{"aliases": {"ps": "hello"}}' > ~/.docker/config.json; docker version -f '{{.Client.Version}}'; echo rc=$?
not allowed to alias "ps" (allowed: map[string]struct {}{"builder":struct {}{}})
rc=1
$ echo '{"aliases": {"builder": "image"}}' > ~/.docker/config.json; docker version -f '{{.Client.Version}}'; echo rc=$?
not allowed to alias with builtin "image" as target
rc=1
$ echo '{"aliases": {"builder": "nosuch"}}' > ~/.docker/config.json; docker build /home/learner/lab/ctx; echo rc=$?; docker version -f '{{.Client.Version}}'
ERROR: BuildKit is enabled but the buildx component is missing or broken.
       Install the buildx component to build images with BuildKit:
       https://docs.docker.com/go/buildx/
rc=1
29.8.1
```

- With the alias `hello`, the `hello` plugin got `hello build …` and `hello ls`.
- An alias for any other name breaks every command, even `docker version`: the client checks the aliases before it runs anything.
- An alias to a built-in is refused the same way.
- An alias to a plugin that doesn't exist fails only builds, with the "missing or broken" error, because an alias counts as asking for BuildKit.

```go
const (
	keyBuilderAlias = "builder"
)

var allowedAliases = map[string]struct{}{
	keyBuilderAlias: {},
}

func processAliases(dockerCli command.Cli, cmd *cobra.Command, args, osArgs []string) ([]string, []string, []string, error) {
	var err error
	var envs []string
	aliasMap := dockerCli.ConfigFile().Aliases
	aliases := make([][2][]string, 0, len(aliasMap))

	for k, v := range aliasMap {
		if _, ok := allowedAliases[k]; !ok {
			return args, osArgs, envs, fmt.Errorf("not allowed to alias %q (allowed: %#v)", k, allowedAliases)
		}
		if c, _, err := cmd.Find(strings.Split(v, " ")); err == nil {
			if !pluginmanager.IsPluginCommand(c) {
				return args, osArgs, envs, fmt.Errorf("not allowed to alias with builtin %q as target", v)
			}
		}
		aliases = append(aliases, [2][]string{{k}, {v}})
	}
```

`docker buildx install` writes exactly this alias, and it's deprecated:

```console runnable
$ rm ~/.docker/config.json ~/.docker/cli-plugins/docker-buildx; docker buildx install; cat ~/.docker/config.json; echo; docker buildx uninstall; cat ~/.docker/config.json; echo
Command "install" is deprecated, use 'docker buildx' directly, without relying on the 'docker builder' alias
{
	"auths": {},
	"aliases": {
		"builder": "buildx"
	}
}
Command "uninstall" is deprecated, use 'docker buildx' directly, without relying on the 'docker builder' alias
{
	"auths": {}
}
```

Note the empty `auths` map left behind: in the config file type, `auths` has no `omitempty`, so every save writes it.

### When buildx is broken

With an invalid `docker-buildx` in front of the real one:

```console runnable
$ docker build -q -t legacy /home/learner/lab/ctx; echo rc=$?; docker rmi -f legacy >/dev/null
plugin metadata does not define a vendor

DEPRECATED: The legacy builder is deprecated and will be removed in a future release.
            Install the buildx component to build images with BuildKit:
            https://docs.docker.com/go/buildx/

sha256:fd307f9243edd46d82036bfff91aa419e251bb017376ef6f8a7248a56b5e90f9
rc=0
$ docker bake; echo rc=$?
plugin metadata does not define a vendor

ERROR: docker bake requires the buildx component but it is missing or broken.
       Install the buildx component to use bake:
       https://docs.docker.com/go/buildx/
rc=1
$ DOCKER_BUILDKIT=1 docker build /home/learner/lab/ctx; echo rc=$?
plugin metadata does not define a vendor

ERROR: BuildKit is enabled but the buildx component is missing or broken.
       Install the buildx component to build images with BuildKit:
       https://docs.docker.com/go/buildx/
rc=1
```

- `docker build` printed the plugin's error and a deprecation warning, then built with the old builder and succeeded. A broken buildx doesn't break `docker build`, it quietly changes which builder you get.
- `docker bake` has no fallback and fails.
- `DOCKER_BUILDKIT=1` asks for BuildKit explicitly, so the build fails instead of falling back.

```go
		if len(args) > 0 && args[0] == "bake" {
			return args, osargs, nil, newBuilderError(bakeMissingError, perr)
		}
		// if builder is enforced with DOCKER_BUILDKIT=1, cmd must fail
		// if the plugin is missing or broken.
		if useBuilder {
			return args, osargs, nil, newBuilderError(buildxMissingError, perr)
		}
		// otherwise, display warning and continue
		_, _ = fmt.Fprintf(dockerCli.Err(), "%s\n\n", newBuilderError(buildxMissingWarning, perr))
		return args, osargs, nil, nil
	}
```

```quiz
id: builder-prune
question: "buildx is installed and nothing is configured. What does `docker builder prune -f` run?"
options:
  - text: "`docker-buildx buildx prune -f`, with BUILDX_BUILDER set to the current context's name"
    correct: true
  - text: "The built-in builder prune, which knows nothing about buildx"
    why: "The client forwards every docker builder command to buildx before the built-in runs."
  - text: "`docker-buildx builder prune -f`"
    why: "builder is replaced by buildx, so the plugin sees buildx prune -f."
  - text: "Nothing: builder needs the builder alias in config.json"
    why: "The alias only changes which plugin gets it; buildx is the default."
explain: "build, image build, builder and bake are forwarded; builder keeps its path for telemetry."
```

## Signals and the plugin socket

When you press Ctrl-C in a terminal, the kernel sends `SIGINT` to every process in the foreground group, so the client and its plugin both get it. This plugin reports signals and otherwise runs for ten seconds:

```console runnable
$ cat ~/.docker/cli-plugins/docker-sleeper
#!/bin/sh
# docker-sleeper: runs for ten seconds and reports signals
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","ShortDescription":"Sleep and report signals"}'
  exit 0
fi
trap 'echo "plugin got SIGINT"; exit 130' INT
trap 'echo "plugin got SIGTERM"' TERM
echo "plugin started"
i=0; while [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done
echo "plugin finished"
$ python3 ~/ctrlc.py docker sleeper; echo rc=$?
plugin started
^Cplugin got SIGINT
rc=130
```

`ctrlc.py` is `ptyrun.py` with one change: a second after starting the command it types Ctrl-C (byte `0x03`) on the pseudo-terminal. The plugin caught `SIGINT` and exited 130, and the client exited with the plugin's status. The client got the same `SIGINT`, but on a terminal it leaves the plugin alone, whatever the number of signals, as the start of `tryTerminatePlugin` says:

```go
	tryTerminatePlugin := func(force bool) {
		// If stdin is a TTY, the kernel will forward
		// signals to the subprocess because the shared
		// pgid makes the TTY a controlling terminal.
		//
		// The plugin should have its own copy of this
		// termination logic, and exit after 3 retries
		// on its own.
		if dockerCli.Out().IsTerminal() {
			return
		}
```

Without a terminal nothing signals the whole group: a supervisor or `kill` sends a signal to one process ID, usually the client's. The plugin is a separate process, the client's child. Here with a copy of `docker-sleeper` that only runs `sleep 3`:

```console runnable
$ docker sleeper & sleep 1; ps -o pid,ppid,args | grep -E '^ *[0-9]+ +[0-9]+ (docker |/bin/sh /home/learner/.docker/cli-plugins/docker-)sleeper'; wait
  10441   10440 docker sleeper
  10453   10441 /bin/sh /home/learner/.docker/cli-plugins/docker-sleeper sleeper
```

Here the client does act. One `SIGTERM` to the client, then three:

```console runnable
$ docker sleeper > /tmp/s.log 2>&1 & cli=$!; sleep 1; kill -TERM $cli; wait $cli; echo rc=$?; cat /tmp/s.log
rc=0
plugin started
plugin finished
$ docker sleeper > /tmp/s.log 2>&1 & cli=$!; sleep 1; kill -TERM $cli; sleep 1; kill -TERM $cli; sleep 1; kill -TERM $cli; wait $cli; echo rc=$?; cat /tmp/s.log; sleep 1; ps -o pid,args | grep -c '[c]li-plugins/docker-sleeper'
rc=1
plugin started
got 3 SIGTERM/SIGINTs, forcefully exiting
0
```

- After one signal, the plugin didn't notice anything, ran its ten seconds and finished. The client waited for it and exited 0, the plugin's status.
- After three, the client killed the plugin with `SIGKILL`, printed `got 3 SIGTERM/SIGINTs, forcefully exiting` and exited 1. The plugin never printed `plugin finished` or `plugin got SIGTERM`, and a second later `ps` counted 0 plugin processes (`[c]` keeps `grep` from counting its own command line).

The loop that counts them:

```go
	go func() {
		retries := 0
		// catch the first signal through context cancellation
		<-ctx.Done()
		tryTerminatePlugin(false)

		// register subsequent signals
		signals := make(chan os.Signal, exitLimit)
		signal.Notify(signals, platformsignals.TerminationSignals...)

		force := false
		for range signals {
			retries++
			// If we're still running after 3 interruptions
			// (SIGINT/SIGTERM), send a SIGKILL to the plugin as a
			// final attempt to terminate, and exit.
			if retries >= exitLimit {
				force = true
			}
			tryTerminatePlugin(force)
			if force {
				// Plugin has been killed; return to prevent further
				// loop iterations from calling close(forceExitCh) again.
				return
			}
		}
	}()
```

The first signal cancels the client's context and closes the plugin socket. That's the whole message: a plugin that connected to `DOCKER_CLI_PLUGIN_SOCKET` sees the connection end and knows to stop. A shell plugin never connects, so it doesn't notice. The Go package connects for every plugin:

```go
// ConnectAndWait connects to the socket passed via well-known env var,
// if present, and attempts to read from it until it receives an EOF, at which
// point cb is called.
func ConnectAndWait(cb func()) {
	socketAddr, ok := os.LookupEnv(EnvKey)
	if !ok {
		// if a plugin compiled against a more recent version of docker/cli
		// is executed by an older CLI binary, ignore missing environment
		// variable and behave as usual
		return
	}
	addr, err := net.ResolveUnixAddr("unix", socketAddr)
	if err != nil {
		return
	}
	conn, err := net.DialUnix("unix", nil, addr)
	if err != nil {
		return
	}

	go func() {
		b := make([]byte, 1)
		for {
			_, err := conn.Read(b)
			if errors.Is(err, io.EOF) {
				cb()
				return
			}
		}
	}()
}
```

Compose connects, so it stops cleanly on one signal to the client:

```console runnable
$ cat /home/learner/lab/sig/compose.yaml
services:
  app:
    image: alpine:3.22
    command: ["sleep", "300"]
    init: true
$ docker compose -f /home/learner/lab/sig/compose.yaml up > /tmp/up.log 2>&1 & cli=$!; sleep 4; grep -o '@docker_cli_[0-9a-f]*' /proc/net/unix | sort | uniq -c; kill -TERM $cli; wait $cli; echo rc=$?; cat /tmp/up.log
      2 @docker_cli_d6e6afcd6421d0d8e704efea2f29603a
rc=130
 Network sig_default Creating
 Network sig_default Creating
 Network sig_default Created
 Network sig_default Created
 Container sig-app-1 Creating
 Container sig-app-1 Created
Attaching to app-1
 Container sig-app-1 Starting
 Container sig-app-1 Started
 Compose Stopping Gracefully Stopping... press Ctrl+C again to force
 Container sig-app-1 Stopping
 Container sig-app-1 Stopped
$ docker compose -f /home/learner/lab/sig/compose.yaml ps -a --format '{{.Name}} {{.Status}}'
sig-app-1 Exited (143) Less than a second ago
```

- `/proc/net/unix` now lists the socket name twice: the client's listener, and the connection the client accepted from Compose.
- `SIGTERM` went to the client only. Compose printed `Gracefully Stopping...` and stopped the container, because its connection closed.
- Compose exited 130 and the client exited with that status.
- The container exited with 143, 128 + 15: `sleep` got `SIGTERM` when Compose stopped it.

### Talking to the engine through the client

A Go plugin normally opens its own connection to the engine. With `DOCKER_CLI_PLUGIN_USE_DIAL_STDIO` set, it starts the client instead, as `docker system dial-stdio`, and speaks the API through its standard input and output:

```console runnable
$ DOCKER_CLI_PLUGIN_USE_DIAL_STDIO=1 docker compose -f /home/learner/lab/sig/compose.yaml up > /tmp/up.log 2>&1 & cli=$!; sleep 4; ps -o pid,ppid,args | grep -E '^ *[0-9]+ +[0-9]+ (docker|/usr/libexec)'; kill -TERM $cli; wait $cli; echo rc=$?
  10248   10247 docker compose -f /home/learner/lab/sig/compose.yaml up
  10265   10248 /usr/libexec/docker/cli-plugins/docker-compose compose -f /home/learner/lab/sig/compose.yaml up
  10276   10265 docker system dial-stdio
  10284   10265 docker system dial-stdio
  10292   10265 docker system dial-stdio
rc=130
$ docker compose -f /home/learner/lab/sig/compose.yaml down 2>&1 | tail -n 1; rm -r /home/learner/lab/sig /tmp/up.log
 Network sig_default Removed
```

`ps` without `-e` lists only your own processes, so the daemon's aren't there. The client (10248), Compose as its child (10265), and three `docker system dial-stdio` processes started by Compose, one per connection it opened. The Go package builds that command from `DOCKER_CLI_PLUGIN_ORIGINAL_CLI_COMMAND` and the global options before the plugin's name:

```go
func withPluginClientConn(name string) command.CLIOption {
	return func(cli *command.DockerCli) error {
		cmd := "docker"
		if x := os.Getenv(metadata.ReexecEnvvar); x != "" {
			cmd = x
		}
		var flags []string

		// Accumulate all the global arguments, that is those
		// up to (but not including) the plugin's name. This
		// ensures that `docker system dial-stdio` is
		// evaluating the same set of `--config`, `--tls*` etc
		// global options as the plugin was called with, which
		// in turn is the same as what the original docker
		// invocation was passed.
		for _, a := range os.Args[1:] {
			if a == name {
				break
			}
			flags = append(flags, a)
		}
		flags = append(flags, "system", "dial-stdio")

		helper, err := connhelper.GetCommandConnectionHelper(cmd, flags...)
		if err != nil {
			return err
		}
		apiClient, err := client.New(client.WithDialContext(helper.Dialer))
		if err != nil {
			return err
		}
		return command.WithAPIClient(apiClient)(cli)
	}
}
```

```quiz
id: signal-three
question: "A shell plugin ignores the plugin socket. A supervisor sends SIGTERM to the `docker` process running it, with no terminal involved. What happens?"
options:
  - text: "Nothing visible after one signal; after the third, the client kills the plugin and exits 1"
    correct: true
  - text: "The plugin gets SIGTERM at once"
    why: "Without a terminal the signal goes to the client only; the client closes the socket, which the plugin doesn't watch."
  - text: "The client exits at once and leaves the plugin running"
    why: "The client keeps waiting for the plugin."
  - text: "The client exits 143 at once"
    why: "It waits for the plugin; with one signal its status is the plugin's."
explain: "Plugins built on docker/cli's Go package connect to DOCKER_CLI_PLUGIN_SOCKET and stop when it closes."
```

## Docker Desktop's plugins

On a Mac, Docker Desktop installs its plugins as links in your own folder, pointing into the app:

```console runnable
$ ls -l ~/.docker/cli-plugins | awk 'NR>1 {print $9, $10, $11}'
docker-agent -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-agent
docker-ai -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-ai
docker-buildx -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-buildx
docker-compose -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-compose
docker-debug -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-debug
docker-desktop -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-desktop
docker-dhi -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-dhi
docker-extension -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-extension
docker-init -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-init
docker-mcp -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-mcp
docker-model -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-model
docker-offload -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-offload
docker-pass -> /Applications/Docker.app/Contents/Library/SecretsEngine/docker-pass.app/Contents/MacOS/docker-pass
docker-sandbox -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-sandbox
docker-sbom -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-sbom
docker-scout -> /Applications/Docker.app/Contents/Resources/cli-plugins/docker-scout
```

Sixteen links. Updating Docker Desktop updates what they point to. Since they sit in `~/.docker/cli-plugins`, a copy in a `cliPluginsExtraDirs` folder shadows them, and an invalid copy there breaks the command. `docker info` shows which file you actually get.

## Plugins in Go

Plugins you ship are usually written in Go on `github.com/docker/cli/cli-plugins/plugin`, which handles the metadata call, docker's global options, the socket and the client connection. docker/cli's example, its whole `main`:

```go
func main() {
	plugin.Run(func(dockerCLI command.Cli) *cobra.Command {
		goodbye := &cobra.Command{
			Use:   "goodbye",
			Short: "Say Goodbye instead of Hello",
			Run: func(cmd *cobra.Command, _ []string) {
				_, _ = fmt.Fprintln(dockerCLI.Out(), "Goodbye World!")
			},
		}
		apiversion := &cobra.Command{
			Use:   "apiversion",
			Short: "Print the API version of the server",
			RunE: func(_ *cobra.Command, _ []string) error {
				apiClient := dockerCLI.Client()
				ping, err := apiClient.Ping(context.Background(), client.PingOptions{})
				if err != nil {
					return err
				}
				_, _ = fmt.Println(ping.APIVersion)
				return nil
			},
		}

		exitStatus2 := &cobra.Command{
			Use:   "exitstatus2",
			Short: "Exit with status 2",
			RunE: func(_ *cobra.Command, _ []string) error {
				_, _ = fmt.Fprintln(dockerCLI.Err(), "Exiting with error status 2")
				os.Exit(2)
				return nil
			},
		}

		var (
			who, optContext string
			preRun, debug   bool
		)
		cmd := &cobra.Command{
			Use:   "helloworld",
			Short: "A basic Hello World plugin for tests",
			PersistentPreRunE: func(cmd *cobra.Command, args []string) error {
				if err := plugin.PersistentPreRunE(cmd, args); err != nil {
					return err
				}
				if preRun {
					_, _ = fmt.Fprintln(dockerCLI.Err(), "Plugin PersistentPreRunE called")
				}
				return nil
			},
			RunE: func(cmd *cobra.Command, args []string) error {
				if debug {
					_, _ = fmt.Fprintln(dockerCLI.Err(), "Plugin debug mode enabled")
				}

				switch optContext {
				case "Christmas":
					_, _ = fmt.Fprintln(dockerCLI.Out(), "Merry Christmas!")
					return nil
				case "":
					// nothing
				}

				if who == "" {
					who, _ = dockerCLI.ConfigFile().PluginConfig("helloworld", "who")
				}
				if who == "" {
					who = "World"
				}

				_, _ = fmt.Fprintln(dockerCLI.Out(), "Hello", who)
				dockerCLI.ConfigFile().SetPluginConfig("helloworld", "lastwho", who)
				return dockerCLI.ConfigFile().Save()
			},
		}

		flags := cmd.Flags()
		flags.StringVar(&who, "who", "", "Who are we addressing?")
		flags.BoolVar(&preRun, "pre-run", false, "Log from prerun hook")
		// These are intended to deliberately clash with the CLIs own top
		// level arguments.
		flags.BoolVarP(&debug, "debug", "D", false, "Enable debug")
		flags.StringVarP(&optContext, "context", "c", "", "Is it Christmas?")

		cmd.AddCommand(goodbye, apiversion, exitStatus2)
		return cmd
	},
		metadata.Metadata{
			SchemaVersion: "0.1.0",
			Vendor:        "Docker Inc.",
			Version:       "testing",
		})
}
```

`plugin.Run` takes two things: a function that builds the plugin's command tree, and the metadata to return.

- The metadata has no `ShortDescription`, so the package fills it from the main command's `Short`, "A basic Hello World plugin for tests".
- `goodbye` prints "Goodbye World!" through `dockerCLI.Out()`.
- `apiversion` pings the engine through `dockerCLI.Client()`, a client the package has already set up from the global options, `--context` included.
- `exitstatus2` exits 2, which the client passes on as its own status.
- The main command reads `who` from its `plugins` entry with `PluginConfig("helloworld", "who")`, then writes `lastwho` back with `SetPluginConfig` and `Save`, which rewrites `config.json`.
- Its `--debug`/`-D` and `--context`/`-c` flags "are intended to deliberately clash with the CLIs own top level arguments" (from the source). Before the plugin's name they're docker's; after it, the plugin's own, so `-c Christmas` prints "Merry Christmas!" instead of picking a context.

`RunningStandalone` tells a plugin it was started directly, not by the client:

```go
// RunningStandalone tells a CLI plugin it is run standalone by direct execution
func RunningStandalone() bool {
	if os.Getenv(metadata.ReexecEnvvar) != "" {
		return false
	}
	return len(os.Args) < 2 || os.Args[1] != metadata.MetadataSubcommandName
}
```

## Practice

```exercise
id: whereami
title: A plugin that knows where it is
prompt: |
  Write the CLI plugin **docker whereami**. It prints the current context's name, then the engine's name and server version, on one line: `docker whereami` prints `default node1 29.8.1`, and `docker --context node2 whereami` prints `node2 node2 29.8.1`. Give it a vendor and a short description.
file: /home/learner/.docker/cli-plugins/docker-whereami
lang: shell
starter: |
  #!/bin/sh
  if [ "$1" = docker-cli-plugin-metadata ]; then
    echo '{"SchemaVersion":"0.1.0"}'
    exit 0
  fi
lint:
  - name: Answers the metadata command
    match: 'docker-cli-plugin-metadata'
before: |
  docker context rm -f node2 >/dev/null 2>&1
  docker context create node2 --docker host=ssh://node2 >/dev/null
  docker context use default >/dev/null
checks:
  - name: docker info lists whereami with a vendor and a description
    run: |-
      docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "whereami"}}{{.Name}}: {{.ShortDescription}} ({{.Vendor}}){{end}}{{end}}'
    match: 'whereami: \S.* \(\S.*\)'
  - name: docker whereami reports the default context and node1
    run: docker whereami
    match: 'default node1 [0-9]+\.[0-9]+\.[0-9]+'
  - name: docker --context node2 whereami reports node2
    run: docker --context node2 whereami
    match: 'node2 node2 [0-9]+\.[0-9]+\.[0-9]+'
solution: |
  #!/bin/sh
  # docker whereami: which engine this docker command talks to
  if [ "$1" = docker-cli-plugin-metadata ]; then
    echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","Version":"1.0.0","ShortDescription":"Show which engine docker talks to"}'
    exit 0
  fi
  # the arguments before the plugin's name are docker's global options, such as --context
  globals=""
  while [ "$#" -gt 0 ] && [ "$1" != whereami ]; do globals="$globals $1"; shift; done
  echo "$(docker $globals context show) $(docker $globals info -f '{{.Name}} {{.ServerVersion}}')"
```

```task
id: team-plugins
title: The team's plugin folder
goal: |
  Your team keeps its CLI plugins in `~/lab/plugins`, which has `docker-stamp` version 0.3.0. An old copy, version 0.1.0, sits in `~/.docker/cli-plugins`, and another tool manages that folder, so leave the old copy where it is. Make `docker stamp` run the team's copy, without copying or linking it anywhere.
hints:
  - "`cliPluginsExtraDirs` in `~/.docker/config.json` lists extra folders to search."
  - "Which is searched first, those folders or `~/.docker/cli-plugins`? `docker info`'s JSON has `ShadowedPaths`."
setup: |
  mkdir -p /home/learner/lab/plugins /home/learner/.docker/cli-plugins
  rm -f /home/learner/.docker/config.json
  for v in 0.1.0 0.3.0; do
    printf '#!/bin/sh\nif [ "$1" = docker-cli-plugin-metadata ]; then\n  echo %s\n  exit 0\nfi\necho "stamp %s: $(docker info -f "{{.Name}}") $(date -u +%%Y)"\n' "'{\"SchemaVersion\":\"0.1.0\",\"Vendor\":\"Platform team\",\"Version\":\"$v\",\"ShortDescription\":\"Print a build stamp\"}'" "$v" > /home/learner/lab/stamp-$v
    chmod +x /home/learner/lab/stamp-$v
  done
  mv /home/learner/lab/stamp-0.1.0 /home/learner/.docker/cli-plugins/docker-stamp
  mv /home/learner/lab/stamp-0.3.0 /home/learner/lab/plugins/docker-stamp
checks:
  - name: docker stamp runs the team's copy
    run: docker stamp
    match: 'stamp 0\.3\.0: node1 [0-9]{4}'
  - name: It comes from ~/lab/plugins and shadows the old copy
    run: docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "stamp"}}{{.Path}} {{.ShadowedPaths}}{{end}}{{end}}'
    expect: /home/learner/lab/plugins/docker-stamp [/home/learner/.docker/cli-plugins/docker-stamp]
  - name: The old copy is still there
    run: /home/learner/.docker/cli-plugins/docker-stamp docker-cli-plugin-metadata | jq -r .Version
    expect: 0.1.0
solution: |
  echo '{"cliPluginsExtraDirs": ["/home/learner/lab/plugins"]}' > ~/.docker/config.json
  docker stamp
```

```task
id: fix-plugin
title: A plugin that does not run
goal: |
  `~/lab/report/docker-Report` is a colleague's plugin that should add `docker report`, printing how many containers are running. The client ignores it. Install a fixed copy for root, so that `docker report` prints `running: N` and `docker info` lists `report` with its vendor and no warning about it. Leave the colleague's file as it is.
hints:
  - "`docker info` and `docker --help` both say why a plugin is invalid, once the client can find it."
  - "Check the name, the file's mode and the JSON it prints for `docker-cli-plugin-metadata`."
setup: |
  mkdir -p /home/learner/lab/report /home/learner/.docker/cli-plugins
  rm -f /home/learner/.docker/cli-plugins/docker-report /home/learner/.docker/cli-plugins/docker-Report
  cat > /home/learner/lab/report/docker-Report <<'EOF'
  #!/bin/sh
  if [ "$1" = docker-cli-plugin-metadata ]; then
    echo '{"SchemaVersion":"1","Vendor":"Platform team","Version":"0.2.0","ShortDescription":"Count running containers"}'
    exit 0
  fi
  echo "running: $(docker ps -q | wc -l)"
  EOF
  chmod 644 /home/learner/lab/report/docker-Report
checks:
  - name: docker report prints the count
    run: docker report
    match: 'running: [0-9]+'
  - name: docker info lists report with its vendor
    run: docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "report"}}{{.Name}} ({{.Vendor}}){{if .Err}} {{.Err}}{{end}}{{end}}{{end}}'
    expect: report (Platform team)
  - name: No warning mentions it
    run: docker info 2>&1 >/dev/null | grep -c -i 'report'
    expect: "0"
  - name: The colleague's file is unchanged
    run: grep -c '"SchemaVersion":"1"' /home/learner/lab/report/docker-Report
    expect: "1"
solution: |
  mkdir -p ~/.docker/cli-plugins
  sed 's/"SchemaVersion":"1"/"SchemaVersion":"0.1.0"/' /home/learner/lab/report/docker-Report > ~/.docker/cli-plugins/docker-report
  chmod +x ~/.docker/cli-plugins/docker-report
  docker report
```

```task
id: volume-hint
title: A hint after volume create
goal: |
  After `docker volume create NAME` in a terminal, the team wants the hint `Mount it with: docker run -v NAME:/data IMAGE`, with the real name in place of NAME. Write a plugin `docker-voltip` in `~/.docker/cli-plugins` that answers the hook call, and configure the client so the hint appears after `docker volume create` and after no other command. `python3 ~/lab/ptyrun.py docker volume create demo` runs a command on a terminal for testing.
hints:
  - "The client runs the plugin as `docker-voltip voltip docker-cli-plugin-hooks '<json>'` and reads `{\"Type\":0,\"Template\":\"…\"}`."
  - "`{{argValue 0}}` in the template is the command's first argument."
  - "Hooks need `features.hooks` set to `\"true\"` and a `hooks` entry for the plugin under `plugins`."
setup: |
  mkdir -p /home/learner/lab /home/learner/.docker/cli-plugins
  rm -f /home/learner/.docker/config.json /home/learner/.docker/cli-plugins/docker-voltip
  docker volume rm -f vt-check vt-pipe >/dev/null 2>&1
  cat > /home/learner/lab/ptyrun.py <<'EOF'
  # ptyrun.py: run a command with a pseudo-terminal as its stdin, stdout and stderr
  import os, pty, sys
  pid, fd = pty.fork()
  if pid == 0:
      os.execvp(sys.argv[1], sys.argv[1:])
  out = b''
  while True:
      try:
          d = os.read(fd, 4096)
      except OSError:
          break
      if not d:
          break
      out += d
  _, st = os.waitpid(pid, 0)
  sys.stdout.write(out.decode().replace('\r\n', '\n'))
  sys.exit(os.waitstatus_to_exitcode(st))
  EOF
checks:
  - name: The plugin is valid
    run: docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "voltip"}}{{.Name}}{{if .Err}} {{.Err}}{{end}}{{end}}{{end}}'
    expect: voltip
  - name: The hint follows docker volume create on a terminal
    run: python3 /home/learner/lab/ptyrun.py docker volume create vt-check; docker volume rm vt-check >/dev/null
    match: 'vt-check\s+\S*What''s next:\S*\s+Mount it with: docker run -v vt-check:/data IMAGE'
  - name: No hint after other commands
    run: python3 /home/learner/lab/ptyrun.py docker volume ls -q | grep -c 'Mount it'; python3 /home/learner/lab/ptyrun.py docker network ls -q | grep -c 'Mount it'
    expect: |-
      0
      0
solution: |
  mkdir -p ~/.docker/cli-plugins
  cat > ~/.docker/cli-plugins/docker-voltip <<'EOF'
  #!/bin/sh
  if [ "$1" = docker-cli-plugin-metadata ]; then
    echo '{"SchemaVersion":"0.1.0","Vendor":"Platform team","ShortDescription":"Hints after volume commands"}'
    exit 0
  fi
  if [ "$2" = docker-cli-plugin-hooks ]; then
    echo '{"Type":0,"Template":"Mount it with: docker run -v {{argValue 0}}:/data IMAGE"}'
    exit 0
  fi
  EOF
  chmod +x ~/.docker/cli-plugins/docker-voltip
  echo '{"features": {"hooks": "true"}, "plugins": {"voltip": {"hooks": "volume create"}}}' > ~/.docker/config.json
  python3 /home/learner/lab/ptyrun.py docker volume create demo
```

```mistakes Common mistakes
- **Expecting your own copy in `~/.docker/cli-plugins` to win over a team folder.** On 29.8.1 the folders in `cliPluginsExtraDirs` are searched first, whatever the source comment says. `ShadowedPaths` shows who hides whom.
- **An invalid plugin in front of a good one.** The client takes the first file with the name and doesn't fall back; the command becomes unknown.
- **A plugin that ignores the options before its name.** `docker --context prod myplugin` then acts on the current context's engine.
- **Metadata without a vendor, a name with capitals, dashes or `.sh`, or a missing `x` bit.** The client skips the plugin; `docker info` and `docker --help` say why.
- **Printing anything but the JSON for `docker-cli-plugin-metadata`.** A banner or a warning on stdout makes it invalid metadata.
- **Naming a plugin after a built-in command**, such as `secret`. Built-ins always win.
- **`"~/tools"` or a relative path in `cliPluginsExtraDirs`.** Neither is expanded; the second depends on the folder you're in. And a string instead of a list breaks the whole config.json.
- **Expecting hook hints in scripts or CI.** Hooks run only when stdout is a terminal, and only with `features.hooks` or `DOCKER_CLI_HOOKS` on.
- **A broken buildx.** `docker build` quietly falls back to the old builder; `docker bake` and `DOCKER_BUILDKIT=1` fail.
- **An alias other than `builder` in config.json.** Every docker command fails until it's removed.
```
