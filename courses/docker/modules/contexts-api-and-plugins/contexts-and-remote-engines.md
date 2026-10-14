---
id: contexts-and-remote-engines
title: Contexts and remote engines
summary: "The docker command can drive any engine it can reach, not only the one on your machine. Learn to point it at another host over SSH, to save those endpoints as contexts you switch between, and exactly which setting wins when a flag, an environment variable and the current context disagree."
minutes: 28
objectives:
  - Run commands against another host's engine over SSH with `-H` or `DOCKER_HOST`
  - Create, switch, inspect and remove contexts
  - Predict which engine a command talks to when flags, variables and the current context disagree
sources:
  - title: Docker contexts
    url: https://docs.docker.com/engine/manage-resources/contexts/
  - title: "Protect the Docker daemon socket: use SSH"
    url: https://docs.docker.com/engine/security/protect-access/#use-ssh-to-protect-the-docker-daemon-socket
resources:
  - title: docker context
    url: https://docs.docker.com/reference/cli/docker/context/
    kind: reference
    note: "Every context subcommand and its options."
  - title: "ssh_config(5): ControlMaster"
    url: https://man7.org/linux/man-pages/man5/ssh_config.5.html
    kind: reference
    note: "Reusing one SSH connection for many docker commands."
---

## Another host's engine

The client only needs an address to talk to. `-H`, or the `DOCKER_HOST` variable, gives it one:

| Address | Reaches |
| --- | --- |
| `unix:///var/run/docker.sock` | the local socket, the default |
| `ssh://node2` | node2's socket, through SSH |
| `tcp://node2:2376` | a daemon listening on TCP, which must use TLS, as the next lesson shows |

```console runnable
$ docker -H ssh://node2 info -f '{{.Name}}'
node2
$ DOCKER_HOST=ssh://node2 docker ps --format '{{.Names}}'
on-node2
```

With `ssh://`, the client logs in and runs `docker system dial-stdio` on the other host, which connects to that host's socket, and speaks the API through the SSH connection. So the remote host needs the `docker` command and a user that may use its socket, and the login must work without questions: a key, and an entry in `known_hosts`. Your nodes have both. Nothing on the remote side listens on the network beyond sshd.

Each command opens a new SSH connection. Many commands in a row go faster when SSH keeps one open, in `~/.ssh/config`:

```text
Host node2
  ControlMaster auto
  ControlPath ~/.ssh/control-%C
  ControlPersist yes
```

Ten `docker --context node2 info` calls, before and after adding that:

```text
ten commands, one SSH connection each:   1.5s
ten commands, with ControlMaster:        0.7s
```

About 80ms a command on a connection to a container on the same machine. Across a real network, where the handshake is the slow part, the gap is wider - and it is the reason a script that runs twenty remote `docker` commands feels slow when nothing is actually slow.

## Contexts

Typing `-H ssh://…` every time gets old, and a TLS endpoint needs three certificate paths too. A **context** saves an endpoint under a name:

```console runnable
$ docker context create node2 --description "the second node" --docker host=ssh://node2
node2
Successfully created context "node2"
$ docker context ls
NAME        DESCRIPTION                               DOCKER ENDPOINT               ERROR
default *   Current DOCKER_HOST based configuration   unix:///var/run/docker.sock
node2       the second node                           ssh://node2
$ docker --context node2 ps --format '{{.Names}}'
on-node2
$ docker context use node2
node2
Current context is now "node2"
$ docker ps --format '{{.Names}}'
on-node2
$ docker context use default
```

The `*` marks the current context. `docker context use` writes `currentContext` into `~/.docker/config.json`, so it lasts for every later command and every terminal of that user, which is the source of many "why is it on the wrong host" moments; `docker context show` prints the current one.

| Command | Does |
| --- | --- |
| `docker context inspect node2` | the endpoint and where its files are |
| `docker context update node2 --description …` | change a context |
| `docker context rm node2` | remove it; refused while it is current, unless `-f` |
| `docker context export node2` / `import` | move a context, TLS files included, to another machine |

Contexts live in `~/.docker/contexts/meta/<sha256 of the name>/meta.json`, and their certificates in `~/.docker/contexts/tls/`. There is not much to a context:

```console runnable
$ docker context inspect node2 | jq -c '.[0] | {Name, Metadata, Endpoints, TLSMaterial: (.TLSMaterial|keys), Storage}'
{"Name":"node2","Metadata":{"Description":"the second node"},"Endpoints":{"docker":{"Host":"ssh://node2","SkipTLSVerify":false}},"TLSMaterial":[],"Storage":{"MetadataPath":"/home/learner/.docker/contexts/meta/15b18a72…","TLSPath":"/home/learner/.docker/contexts/tls/15b18a72…"}}
$ cat $(docker context inspect node2 -f '{{.Storage.MetadataPath}}')/meta.json
{"Name":"node2","Metadata":{"Description":"the second node"},"Endpoints":{"docker":{"Host":"ssh://node2","SkipTLSVerify":false}}}
```

An `ssh://` context is that one line of JSON - no secret in it, because the secret is your SSH key, which stays where it is. `TLSMaterial` is empty, and the `TLSPath` directory is not created until something puts certificates there. That is why the next section's TLS export is a different matter entirely.

The two commands in that table that have something to say for themselves:

```console runnable
$ docker context rm staging
context "staging" is in use, set -f flag to force remove
$ docker context rm -f staging
staging
$ docker context show
default
```

Forcing the removal of the *current* context leaves you on `default`, rather than on nothing. And `--from` copies an endpoint without retyping it:

```console runnable
$ docker context create node2b --from node2 --description "a copy"
node2b
$ docker context ls --format '{{.Name}}	{{.Description}}	{{.DockerEndpoint}}'
default  Current DOCKER_HOST based configuration  unix:///var/run/docker.sock
node2    node two, over ssh                       ssh://node2
node2b   a copy                                   ssh://node2
```

"TLS files included" is the row worth proving, because it decides whether an exported context is
something you can email or something you have to treat as a secret. Exporting a mutual-TLS
context of the kind the socket lesson builds later in this module:

```sh runnable
docker context export node2-tls /home/learner/lab/tls/ctx.tar
tar -tvf /home/learner/lab/tls/ctx.tar | awk '{print "   " $1, $3, $NF}'
docker context import node2-copy /home/learner/lab/tls/ctx.tar
docker context inspect node2-copy -f '{{.Endpoints.docker.Host}}'
docker --context node2-copy info -f '{{.Name}}'
docker context inspect node2-copy -f '{{.Storage.TLSPath}}'
```

```console
   -rw-r--r-- 107 meta.json
   drwx------ 0 tls
   drwx------ 0 tls/docker
   -rw------- 1822 tls/docker/ca.pem
   -rw------- 1801 tls/docker/cert.pem
   -rw------- 3268 tls/docker/key.pem
Successfully imported context "node2-copy"
tcp://node2:2376
node2
/home/learner/.docker/contexts/tls/477ec386bc27f0bac09e9319acdc4d8fe661423b522dc7f6d3798c09f3e5555f
```

The archive is `meta.json` plus a `tls/docker/` directory, and the third file in it is
`key.pem` - the client's **private key**, 3268 bytes, mode `600` inside the archive. The import
works end to end: the copy has the same endpoint and `docker --context node2-copy info` answers
`node2`, which it could only do with that key.

So treat an exported context the way you treat the key itself. It is a credential for root on the
remote daemon, the tar carries no passphrase, and `tar` preserves the `600` mode only if whatever
moves the file does too - email, a chat upload or an object store generally will not. If you only
need to share *where* the daemon is, send the `--docker "host=…"` line and let the other side
supply its own certificate.

## Which engine a command talks to

When several settings are present, the first one found wins:

| | Setting |
| --- | --- |
| 1 | `--context` / `-c` or `-H` on the command line, never both |
| 2 | `DOCKER_HOST` |
| 3 | `DOCKER_CONTEXT` |
| 4 | `currentContext` in config.json, from `docker context use` |
| 5 | the local socket |

```diagram context-resolution
The client takes the engine from the first setting it finds, from the command line down to the local socket.
```

Every row of that table, measured against three engines - the current context set to `staging`, which points at node3, a context `node2`, and node1's own socket:

```console runnable
$ docker info -f '{{.Name}}'
node3
$ DOCKER_CONTEXT=node2 docker info -f '{{.Name}}'
node2
$ DOCKER_HOST=unix:///var/run/docker.sock DOCKER_CONTEXT=node2 docker info -f '{{.Name}}'
node1
$ DOCKER_HOST=unix:///var/run/docker.sock DOCKER_CONTEXT=node2 docker --context node2 info -f '{{.Name}}'
node2
$ DOCKER_HOST=unix:///var/run/docker.sock docker -H ssh://node2 info -f '{{.Name}}'
node2
```

Three different engines from the same command, decided entirely by what was set. The third line is the one to remember: a `DOCKER_HOST` in a profile beat a `DOCKER_CONTEXT` set deliberately on the command line.

`--context` and `-H` are the two that cannot be combined, and the client refuses rather than choosing:

```console runnable
$ docker --context node2 -H ssh://node2 ps
conflicting options: cannot specify both --host and --context
```

`docker context show` follows the same rules, which makes it the quickest way to see what is in effect:

```text
plain                   staging
DOCKER_CONTEXT=node2    node2
DOCKER_HOST set         default
```

With `DOCKER_HOST` set it prints `default`, not `staging` - the context is not being used, so the client reports the one that reads `DOCKER_HOST`. And a `DOCKER_CONTEXT` naming something that does not exist fails every command, with the hashed path it looked in:

```console runnable
$ DOCKER_CONTEXT=nosuch docker info
Failed to initialize: unable to resolve docker endpoint: context "nosuch": context not found: open /home/learner/.docker/contexts/meta/9e62f93e…/meta.json: no such file or directory
```

`DOCKER_HOST` beats the current context, and the client says so when you switch:

```console runnable
$ DOCKER_HOST=unix:///var/run/docker.sock docker context use node2
Warning: DOCKER_HOST environment variable overrides the active context. To use "node2", either set the global --context flag, or unset DOCKER_HOST environment variable.
```

A `DOCKER_HOST` left in a shell profile silently sends every command to one engine whatever context you choose; `env | grep DOCKER_` is the first thing to check.

```quiz
id: which-engine
question: "Your shell has `DOCKER_CONTEXT=node2` and `DOCKER_HOST=unix:///var/run/docker.sock`, and the current context in config.json is `staging`. Where does `docker ps` go, and where does `docker --context node2 ps` go?"
options:
  - text: "The local socket, then node2"
    correct: true
  - text: "node2 both times, because DOCKER_CONTEXT names a context"
    why: "DOCKER_HOST comes before DOCKER_CONTEXT; only the --context flag beats it."
  - text: "staging, then node2"
    why: "The current context in config.json comes after both variables."
explain: "Flags first, then DOCKER_HOST, then DOCKER_CONTEXT, then the current context."
```

```command
id: create-context
question: "Create a context named prod that reaches the engine on host prod1 over SSH as user deploy."
accept:
  - docker context create prod --docker host=ssh://deploy@prod1
  - docker context create prod --docker "host=ssh://deploy@prod1"
  - docker context create --docker host=ssh://deploy@prod1 prod
pattern: '^docker context create (prod --docker "?host=ssh://deploy@prod1"?|--docker "?host=ssh://deploy@prod1"? prod)$'
placeholder: docker context create …
```

## Compose, buildx and the rest

Every tool built on the client follows the context: `docker --context node2 compose up -d` creates the project on node2 from a compose file on your machine, and `docker buildx build` sends the build context to node2's builder. Keep in mind what runs where. Image names, volumes and **bind-mount paths are node2's**: `./data:/data` in a compose file mounts a directory on node2, not the one beside your compose file.

That one is worth seeing, because nothing about it looks wrong. A project on node1 with a `./data` directory that has a file in it, brought up through a context pointing at node2:

```console runnable
$ ls ./data
from-node1.txt
$ docker --context node2 compose up -d
 Container ctxdemo-web-1 Started
$ docker --context node2 compose logs web        # the container ran `ls /data`
$ ssh node2 ls -a /home/learner/lab/ctx/proj/data
.  ..
$ ssh node2 docker ps --format '{{.Names}}'
ctxdemo-web-1
$ docker ps --format '{{.Names}}'
```

The container's `ls /data` printed nothing, because node2's daemon created `~/lab/ctx/proj/data` as an empty directory at that same path on node2 and mounted that. The compose file was read on node1; the path in it was resolved on node1 into an absolute path, and then used on node2. Nothing failed, nothing warned, and the file the service was supposed to read is still sitting on the other machine.

Relative paths are the trap because they look local. A named volume, or a path you have deliberately created on the remote host, is what works.

```mistakes
- **A relative bind mount through a remote context.** The path is resolved locally and used remotely, so the daemon creates an empty directory on the other host and mounts that - no warning, and the file you meant to mount stays on your machine.
- **A `DOCKER_HOST` left in a shell profile.** It beats both `DOCKER_CONTEXT` and the current context, so every command goes to one engine whatever you select. `env | grep DOCKER_` first.
- **Reading `docker context ls` as what is in effect.** The `*` marks the stored current context; a variable can override it. `docker context show` follows the real rules.
- **Emailing an exported TLS context.** The archive carries the client private key and no passphrase. An `ssh://` context is one line of JSON and safe to share; a TLS one is a credential for root on that daemon.
- **Expecting `docker context rm` to work on the current context.** It refuses without `-f`, and forcing it leaves you on `default`.
```

## Practice

```task
id: node2-context
title: A context for node2
goal: |
  From node1, create a context named **node2** that reaches node2's engine over SSH, and use it to run **remote-web** (nginx:alpine, detached) on node2. Leave node1's current context as `default`.
hints:
  - "`docker context create node2 --docker host=ssh://node2`"
  - "`docker --context node2 run …` uses a context for one command without switching."
setup: |
  docker context use default >/dev/null 2>&1
  docker context rm -f node2 >/dev/null 2>&1
  docker rm -f remote-web >/dev/null 2>&1
  ssh node2 docker rm -f remote-web >/dev/null 2>&1
  true
checks:
  - name: Context node2 reaches node2 over SSH
    run: docker context inspect node2 -f '{{.Endpoints.docker.Host}}' && docker --context node2 info -f '{{.Name}}'
    match: 'ssh://(learner@)?node2\s+node2'
  - name: remote-web runs on node2
    node: 2
    run: docker inspect -f '{{.Config.Image}} {{.State.Running}}' remote-web
    expect: nginx:alpine true
  - name: Nothing named remote-web is on node1
    run: docker ps -aq -f name=^remote-web$ | wc -l
    expect: "0"
  - name: node1 still uses the default context
    run: docker context show
    expect: default
solution: |
  docker context create node2 --docker host=ssh://node2
  docker --context node2 run -d --name remote-web nginx:alpine
```

```task
id: remote-compose
title: Deploy to node2 from node1
goal: |
  `~/lab/remote/compose.yaml` on node1 describes a small web project, **shop**, publishing port 8082. Run it on node2, without copying the file there, so that `curl node2:8082` from node1 answers. Nothing of it may run on node1.
hints:
  - "The context from the previous task, or `-H ssh://node2`, works for `docker compose` too."
  - "`-p shop` or `name: shop` sets the project name; the file already has it."
setup: |
  mkdir -p /home/learner/lab/remote
  cat > /home/learner/lab/remote/compose.yaml <<'EOF'
  name: shop
  services:
    web:
      image: nginx:alpine
      ports:
        - "8082:80"
  EOF
  docker compose -f /home/learner/lab/remote/compose.yaml down >/dev/null 2>&1
  ssh node2 'docker ps -aq -f label=com.docker.compose.project=shop | xargs -r docker rm -f' >/dev/null 2>&1
  ssh node2 rm -rf /home/learner/lab/remote
  true
checks:
  - name: compose reads the file as project shop
    run: docker compose -f /home/learner/lab/remote/compose.yaml config --format json 2>&1 | jq -r '.name' 2>&1
    expect: shop
  - name: shop's web runs on node2
    node: 2
    run: |
      out=$(docker ps -f label=com.docker.compose.project=shop --format '{{.Label "com.docker.compose.service"}} {{.State}}' 2>&1)
      printf '%s\n' "$out"
      # With no container this printed nothing at all, and an empty got: tells the next reader
      # only that both streams were empty. Say what node2 does have instead - and in a FULL run
      # the previous task's plain `remote-web` is still here, which is not this project, so print
      # each container's project label rather than just its name.
      [ -n "$out" ] || { echo "no container carries label com.docker.compose.project=shop; node2 has:"; \
        docker ps -a --format '{{.Names}} [{{.Label "com.docker.compose.project"}}] {{.Status}}' 2>&1 | head -10; \
        echo "and nothing is listening on 8082:"; \
        (ss -ltn 2>/dev/null | grep ':8082 ' || echo "  8082 closed"); }
    expect: web running
  - name: node2:8082 answers from node1
    # In runs 4 and 5 this reported `curl said 000 after 0.00036s` - refused in a third of a
    # millisecond, so nothing was listening rather than something being slow - while node2 held
    # only the PREVIOUS task's plain `remote-web`, started two seconds earlier. The solution is a
    # single line, so no line was swallowed: either the `ssh://` call failed or it had not
    # finished when the check ran. This lesson's own Common mistakes names the first case (a
    # password prompt or an unknown host key makes `ssh://` fail), so the solution now keeps its
    # output and this prints it. "up exit=0" with nothing on 8082 would mean the check ran too
    # early; a non-zero exit names the real reason.
    run: |
      curl -s --max-time 3 node2:8082 2>&1 | grep -o '<title>.*</title>' && exit 0
      curl -s -o /dev/null -w 'curl said %{http_code} after %{time_total}s\n' --max-time 3 node2:8082 2>&1
      echo "--- what the solution's own up -d printed:"
      cat /home/learner/lab/remote/up.log 2>&1 || echo "(no up.log: the solution line never ran)"
    expect: <title>Welcome to nginx!</title>
    within: 10
  - name: Nothing of shop runs on node1, and node2 has no copy of the file
    run: docker ps -aq -f label=com.docker.compose.project=shop | wc -l; ssh node2 ls /home/learner/lab/remote/compose.yaml 2>&1 | grep -c 'No such file'
    expect: |-
      0
      1
solution: |
  docker -H ssh://node2 compose -f /home/learner/lab/remote/compose.yaml up -d > /home/learner/lab/remote/up.log 2>&1; echo "up exit=$?" >> /home/learner/lab/remote/up.log
```

```mistakes Common mistakes
- **A forgotten `docker context use`.** It lasts for every later command and terminal; check `docker context show` before anything destructive.
- **A `DOCKER_HOST` in a shell profile.** It overrides the current context everywhere; only `--context` beats it.
- **Bind mounts in a compose file run through a remote context.** The paths are the remote host's, not yours.
- **SSH that asks questions.** A password prompt or an unknown host key makes `ssh://` fail; set up keys and known_hosts first.
```
