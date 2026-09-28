---
id: cli-plugins
title: CLI plugins
summary: "docker buildx and docker compose are not part of the docker command: they are CLI plugins, separate programs the client finds and runs. Learn where the client looks for them, the small protocol a plugin answers, how it receives docker's global options, and write a plugin of your own that respects the current context."
minutes: 12
objectives:
  - Find which CLI plugins are installed and where the client looks for them
  - Write a CLI plugin that answers the metadata command and handles docker's global options
  - Share plugins through a directory in `cliPluginsExtraDirs`
sources:
  - title: "docker: configuration files, cliPluginsExtraDirs"
    url: https://docs.docker.com/reference/cli/docker/#configuration-files
  - title: docker/cli cli-plugins
    url: https://github.com/docker/cli/tree/master/cli-plugins
resources:
  - title: docker/cli cli-plugins/metadata
    url: https://github.com/docker/cli/tree/master/cli-plugins/metadata
    kind: reference
    note: "The metadata a plugin returns, and its required fields."
  - title: Docker Buildx
    url: https://github.com/docker/buildx
    kind: reference
    note: "A full CLI plugin written in Go, installed on your nodes."
---

## Commands that are programs

Run `docker compose` and the client starts another program, `docker-compose`, and hands it the rest of the command line. `docker info` lists these plugins:

```console
$ docker info
Client:
 Version:    29.8.1
 Context:    default
 Debug Mode: false
 Plugins:
  buildx: Docker Buildx (Docker Inc.)
    Version:  v0.37.1
    Path:     /usr/local/libexec/docker/cli-plugins/docker-buildx
  compose: Docker Compose (Docker Inc.)
    Version:  v5.5.1
    Path:     /usr/local/libexec/docker/cli-plugins/docker-compose
```

A plugin is any executable named `docker-<name>`, where the name is lowercase letters and digits, in one of these directories, searched in this order:

1. `~/.docker/cli-plugins`, the user's own;
2. the directories listed in `cliPluginsExtraDirs` in config.json;
3. `/usr/local/lib/docker/cli-plugins`, `/usr/local/libexec/docker/cli-plugins`, `/usr/lib/docker/cli-plugins`, `/usr/libexec/docker/cli-plugins`, where packages install them.

The first one found wins, so a user can run a newer Compose than the system's by dropping it into `~/.docker/cli-plugins`. A plugin cannot replace a built-in command: a `docker-ps` is ignored. Docker Scout, Docker Model Runner and Docker Desktop's extensions are all plugins.

## The protocol

Before running a plugin, the client calls it with one argument, `docker-cli-plugin-metadata`, and expects JSON back:

```json
{"SchemaVersion": "0.1.0", "Vendor": "Switchyard", "Version": "1.0.0", "ShortDescription": "Say hello"}
```

`SchemaVersion` and `Vendor` are required. A plugin that fails the checks is not run, and `docker info` says why:

```console
WARNING: Plugin "/root/.docker/cli-plugins/docker-novendor" is not valid: plugin metadata does not define a vendor
WARNING: Plugin "/root/.docker/cli-plugins/docker-Where" is not valid: plugin candidate "Where" did not match "^[a-z][a-z0-9]*$"
```

Then the client runs it with the whole command line, starting from the options that came **before** the plugin's name:

```console
$ cat ~/.docker/cli-plugins/docker-hello
#!/bin/sh
if [ "$1" = docker-cli-plugin-metadata ]; then
  echo '{"SchemaVersion":"0.1.0","Vendor":"Switchyard","Version":"1.0.0","ShortDescription":"Say hello"}'
  exit 0
fi
echo "args: $*"
docker info -f '{{.Name}}'
$ docker hello world
args: hello world
node1
$ docker --context node2 hello world
args: --context node2 hello world
node1
```

The second run went to node1, not node2: `--context node2` arrived as an argument, and the plugin's own `docker info` knew nothing of it. The client does not turn its options into `DOCKER_CONTEXT` or `DOCKER_HOST` for the plugin; a plugin has to pass docker's global options on itself. Variables you set yourself, such as `DOCKER_CONTEXT=node2`, reach it like any other environment variable. Plugins written in Go use the packages in `github.com/docker/cli/cli-plugins`, which answer the metadata call and parse the global options for them.

```diagram cli-plugin-dispatch
The client finds docker-hello in the plugin directories, asks it for its metadata, then runs it with the whole command line.
```

```quiz
id: plugin-order
question: "`/usr/libexec/docker/cli-plugins/docker-compose` is v5.4.0 and `~/.docker/cli-plugins/docker-compose` is v5.5.1. Which does `docker compose version` run?"
options:
  - text: "v5.5.1, because the user's directory is searched first"
    correct: true
  - text: "v5.4.0, because system directories win"
    why: "The user's ~/.docker/cli-plugins is searched before cliPluginsExtraDirs and the system directories."
  - text: "Neither: two plugins with one name make both invalid"
    why: "The first one found is used; the others are shadowed."
explain: "The first match in search order wins."
```

## Practice

```exercise
id: whereami
title: A plugin that knows where it is
prompt: |
  Write the CLI plugin **docker whereami**. It prints the current context's name, then the engine's name and server version, on one line: `docker whereami` prints `default node1 29.8.1`, and `docker --context node2 whereami` prints `node2 node2 29.8.1`. Give it a vendor and a short description.
file: /root/.docker/cli-plugins/docker-whereami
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
  docker context create node2 --docker host=ssh://root@node2 >/dev/null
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
title: The team's plugin directory
goal: |
  Your team keeps its CLI plugins in `/root/lab/plugins`, which already has `docker-stamp`. Make `docker stamp` work without copying or linking the plugin anywhere.
hints:
  - "`cliPluginsExtraDirs` in `~/.docker/config.json` lists extra directories to search."
setup: |
  mkdir -p /root/lab/plugins
  rm -f /root/.docker/config.json /root/.docker/cli-plugins/docker-stamp
  cat > /root/lab/plugins/docker-stamp <<'EOF'
  #!/bin/sh
  if [ "$1" = docker-cli-plugin-metadata ]; then
    echo '{"SchemaVersion":"0.1.0","Vendor":"Platform team","Version":"0.3.0","ShortDescription":"Print a build stamp"}'
    exit 0
  fi
  echo "stamp: $(docker info -f '{{.Name}}') $(date -u +%Y)"
  EOF
  chmod +x /root/lab/plugins/docker-stamp
checks:
  - name: docker stamp runs the team's plugin
    run: docker stamp
    match: 'stamp: node1 [0-9]{4}'
  - name: It comes from /root/lab/plugins
    run: docker info -f '{{range .ClientInfo.Plugins}}{{if eq .Name "stamp"}}{{.Path}}{{end}}{{end}}'
    expect: /root/lab/plugins/docker-stamp
solution: |
  mkdir -p ~/.docker
  echo '{"cliPluginsExtraDirs": ["/root/lab/plugins"]}' > ~/.docker/config.json
  docker stamp
```

```mistakes Common mistakes
- **A plugin that ignores the options before its name.** `docker --context prod myplugin` then acts on the wrong engine.
- **Metadata without a vendor, or a name with capitals or dashes.** The client skips the plugin; `docker info` shows why.
- **Naming a plugin after a built-in command.** Built-ins always win.
- **Upgrading the system's Compose while an old copy sits in ~/.docker/cli-plugins.** The user's copy still runs.
```
