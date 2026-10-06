---
id: authorization-plugins
title: Authorization plugins
summary: "Whoever can reach the Docker socket can do anything the daemon can. An authorization plugin sees every API request before the daemon handles it and can refuse it. Learn what the daemon sends and what a plugin answers, run a small plugin in Python, write a policy that covers the ways around it, and keep a failing plugin from locking you out."
minutes: 16
objectives:
  - Explain when the daemon asks an authorization plugin, what it sends and what the plugin answers
  - Run a plugin, turn it on in `daemon.json`, and read its refusals
  - Write a policy that also covers `exec` and bind mounts, and know why real policies list what is allowed
  - Know what happens when a plugin stops answering, and keep a way in that does not need it
sources:
  - title: Access authorization plugin
    url: https://docs.docker.com/engine/extend/plugins_authorization/
  - title: dockerd reference
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: "opa-docker-authz"
    url: https://github.com/open-policy-agent/opa-docker-authz
    kind: tool
    note: "An authorization plugin whose rules are written in Open Policy Agent's Rego language."
  - title: "Docker Security Advisory: Docker Engine AuthZ Plugin"
    url: https://www.docker.com/blog/docker-security-advisory-docker-engine-authz-plugin/
    kind: article
    note: "CVE-2024-41110: requests that reached plugins without their body, and why plugins should refuse by default."
---

## A check on every request

[[security]] showed that access to the Docker socket is root on the host. An **authorization plugin** puts a check into the daemon's API: before the daemon handles a request, it sends the request to the plugin, and after it has handled it, the response too.

```diagram authz-flow
```

- **Every plugin listed must allow.** The daemon asks them in order, and the first refusal ends the request. The client sees `authorization denied by plugin <name>: <message>`.
- **Refusing the response** is possible too, after the handler has already run: it hides the result, not the change.

The request the plugin gets, as JSON:

| Field | Holds |
| --- | --- |
| `RequestMethod`, `RequestUri` | `POST`, `/v1.56/containers/create?name=web` |
| `RequestHeaders` | the client's headers, such as its User-Agent |
| `RequestBody` | the JSON body, base64-encoded; left out for anything else, such as a build context |
| `User`, `UserAuthNMethod` | the name in the client's certificate, with TLS client authentication only |
| `ResponseStatusCode`, `ResponseBody`, `ResponseHeaders` | in the second call only |

It answers with `{"Allow": false, "Msg": "privileged containers are not allowed"}`, or `{"Allow": true}`.

A plugin is either a process listening on a socket in `/run/docker/plugins`, which [[contexts-api-and-plugins]] showed the daemon finding, or a managed plugin from `docker plugin install`, such as Open Policy Agent's. Either way, its name goes into `authorization-plugins` in `daemon.json`.

## A plugin in sixty lines

This one, `plugin.py`, handles the three calls a plugin gets: `Plugin.Activate`, where it says it implements `authz`, and `AuthZPlugin.AuthZReq` and `AuthZPlugin.AuthZRes`. It leaves the decision to `policy.py`, which it reads again for every request:

```python
@include shared/plugin.py
```

```python
@include shared/policy.py
```

The task below writes both to `/root/lab/authz`. The socket's name, `no-privileged.sock`, is the plugin's name:

```sh
cd /root/lab/authz
nohup python3 plugin.py >> plugin.log 2>&1 &
jq '. + {"authorization-plugins": ["no-privileged"]}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
sandbox-dockerd restart
```

```console
$ docker info -f '{{json .Plugins.Authorization}}'
["no-privileged"]
$ docker run --rm --privileged alpine:3.22 true
docker: Error response from daemon: authorization denied by plugin no-privileged: privileged containers are not allowed

Run 'docker run --help' for more information
```

A reload applies the list as well, but `docker info` shows it only after a restart. The log shows how many requests one command makes, each checked on its own:

```console
$ docker run --rm alpine:3.22 true
$ grep -v _ping plugin.log | sed -E 's/[0-9a-f]{64}/<id>/'
POST /v1.56/containers/create allowed
POST /v1.56/containers/<id>/attach allowed
POST /v1.56/containers/<id>/wait allowed
POST /v1.56/containers/<id>/start allowed
```

```quiz
id: two-plugins
question: "`authorization-plugins` lists `audit` and then `no-privileged`. `audit` allows a request and `no-privileged` refuses it. What happens?"
options:
  - "The request goes through: the first plugin decides"
  - text: "The request is refused: every plugin in the list must allow it"
    correct: true
  - "The daemon asks audit again"
  - "The daemon fails to start: plugins must agree"
explain: "The daemon asks each plugin in order and stops at the first refusal, so any one of them can refuse."
```

## Every way around it

The policy above checks one request: creating a privileged container. The API has other doors to the same power:

- **`docker exec --privileged`** on a container that is already running sends `POST /containers/<id>/exec` with `"Privileged": true`, which this policy lets through.
- **Bind mounts.** `-v /:/host` gives a container the host's files, and `-v /var/run/docker.sock:/var/run/docker.sock` gives it the daemon. `-v` and Compose send them as strings in `HostConfig.Binds`, `/:/host` or `/:/host:rw`; `--mount` sends objects in `HostConfig.Mounts`, `{"Type": "bind", "Source": "/", ...}`.
- **Paths as written.** The plugin sees `/srv/../etc`, not `/etc`, and cannot tell that a symlink under `/srv` points elsewhere.
- **Everything else:** `--cap-add`, `--pid host`, `--network host`, `--device`, `--security-opt seccomp=unconfined`, `docker cp`, `docker plugin install`.
- **Builds.** BuildKit talks to the daemon through `/session` and `/grpc` requests without a JSON body, so a plugin cannot see what a build runs.

A policy that lists what is forbidden has to know every one of these, and every one a later Engine adds. Real policies list what is allowed and refuse the rest, and Open Policy Agent's plugin writes them as rules over the same fields.

```quiz
id: exec-gap
question: "A policy refuses `POST /containers/create` when `HostConfig.Privileged` is true, and allows everything else. Which of these still gives someone a privileged process?"
options:
  - "`docker run --privileged alpine:3.22 sh`"
  - "`docker compose up` with `privileged: true`"
  - text: "`docker exec --privileged web sh` on a running container"
    correct: true
  - "None of them: the policy covers privileged mode"
explain: "Compose creates containers through the same request as `docker run`. `exec` is a request of its own, `POST /containers/<id>/exec`, with its own `Privileged` field."
```

## When the plugin stops answering

The daemon cannot check a request without the plugin, so it refuses it:

- **A running daemon** retries the plugin with a growing backoff, up to the 30-second timeout (`defaultTimeOut` in `pkg/plugins`), then fails the request: `plugin no-privileged failed with error: Post "http://plugin.moby.localhost/AuthZPlugin.AuthZReq": dial unix /run/docker/plugins/no-privileged.sock: connect: connection refused`. A plugin that dies leaves its socket behind, so the dial is refused; if the socket is gone too, the message ends `no such file or directory` instead.
- **A starting daemon** does not start: `failed to validate authorization plugin: legacy plugin: Post "http://plugin.moby.localhost/Plugin.Activate": ... connect: connection refused`.
- **A plugin that crashes on a request** gives `... AuthZPlugin.AuthZReq": EOF`. `plugin.py` catches its errors and refuses instead, so a typo in `policy.py` shows up at once as `policy error: SyntaxError(...)`.

On a real host the plugin starts before Docker, in a systemd unit with `Before=docker.service` and `Restart=always`, and someone keeps a way in that does not go through the API, a console or SSH as root, to take the plugin out of `daemon.json` when it breaks. In the sandbox, the terminal is that way in.

Plugins should refuse by default for another reason. In 2024, CVE-2024-41110 showed that a request with `Content-Length: 0` reached plugins without its body; a plugin that allowed a request it could not read allowed a privileged container. Engine 27.1.1 fixed the daemon; `plugin.py` refuses a request that says nothing about itself.

## Who is asking

Over the Unix socket every request is anonymous: `User` is empty, so a plugin cannot tell one member of the `docker` group from another. Rules per person need the daemon on TLS with client certificates, as in [[contexts-api-and-plugins]]; `User` is then the name in the client's certificate.

```command
id: authz-info
question: "Print the daemon's authorization plugins as JSON."
accept:
  - docker info -f '{{json .Plugins.Authorization}}'
  - docker info --format '{{json .Plugins.Authorization}}'
  - docker system info -f '{{json .Plugins.Authorization}}'
pattern: '^docker (system )?info (-f|--format)[= ]?(''\{\{ ?json \.Plugins\.Authorization ?\}\}''|"\{\{ ?json \.Plugins\.Authorization ?\}\}")$'
```

```mistakes
- **Turning a plugin on before it runs.** The daemon does not start, and a running one fails every request.
- **Checking only `containers/create`.** `exec`, bind mounts, capabilities, devices and namespaces reach the same power through other fields and requests.
- **Allowing what the plugin cannot read.** A request without a body, or with one the policy does not understand, should be refused.
- **Comparing paths as written.** Normalize them, and prefer named volumes to bind mounts where you can.
- **Expecting a plugin to tell users apart on the Unix socket.** `User` is filled in only with TLS client certificates.
- **No way in without the API.** Keep console or SSH access to take a broken plugin out of `daemon.json`.
```

## Practice

```task
id: enable-plugin
title: Turn on an authorization plugin
goal: |
  `/root/lab/authz` holds the plugin from this lesson, `plugin.py`, and its rules, `policy.py`, which refuse privileged containers. On node 1:

  - start the plugin in the background with `python3`, appending its output to `/root/lab/authz/plugin.log`
  - make the daemon use it, keeping everything else in `daemon.json`, and restart the daemon so `docker info` lists it
  - run a container `app` from `alpine:3.22` running `sleep infinity`
setup: |
  @include shared/plugin.sh
hints:
  - "`nohup python3 plugin.py >> plugin.log 2>&1 &` keeps it running after the command returns."
  - "The key is `authorization-plugins`, a list of names; the socket `no-privileged.sock` gives the plugin's name."
  - "Start the plugin first: a daemon that cannot reach a listed plugin does not start."
checks:
  - name: docker info lists the plugin
    run: docker info -f '{{json .Plugins.Authorization}}'
    expect: '["no-privileged"]'
  - name: daemon.json still has the mirror
    run: docker info -f '{{.RegistryConfig.Mirrors}}'
    expect: "[http://mirror:5000/]"
  - name: A privileged container is refused
    run: docker run --rm --privileged alpine:3.22 true 2>&1 | grep -o 'authorization denied by plugin.*'
    expect: "authorization denied by plugin no-privileged: privileged containers are not allowed"
  - name: app runs, and the plugin logged its creation
    run: docker inspect -f '{{.State.Running}}' app && grep -q '^POST /v[0-9.]*/containers/create allowed' /root/lab/authz/plugin.log && echo logged
    expect: |-
      true
      logged
solution: |
  cd /root/lab/authz
  nohup python3 plugin.py >> plugin.log 2>&1 &
  sleep 1
  jq '. + {"authorization-plugins": ["no-privileged"]}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
  docker run -d --name app alpine:3.22 sleep infinity
```

```exercise
id: close-the-gaps
title: A policy that closes the gaps
prompt: |
  The plugin's policy refuses privileged containers and nothing else. Extend `decide` so that it also refuses:

  - `docker exec --privileged`
  - bind mounts from anywhere but `/srv` and the folders below it, whether they come from `-v` or `--mount`; `/srv/../etc` is not below `/srv`

  Named volumes, ordinary `exec` and everything else stay allowed. The checker runs the plugin with your `policy.py`, turns it on and tries each case.
file: /root/lab/authz/policy.py
lang: python
starter: |
  @include shared/policy.py
lint:
  - name: Looks at exec requests
    match: exec
before: |
  @include shared/plugin.sh
  cd /root/lab/authz
  # a fresh plugin process, detached from this script
  ss -xlpn | awk '$5 == "/run/docker/plugins/no-privileged.sock"' | grep -o 'pid=[0-9]*' | cut -d= -f2 | xargs -r kill
  rm -f /run/docker/plugins/no-privileged.sock
  setsid nohup python3 plugin.py >> plugin.log 2>&1 </dev/null &
  for i in $(seq 1 25); do [ -S /run/docker/plugins/no-privileged.sock ] && break; sleep 0.2; done
  if ! jq -e '."authorization-plugins" | index("no-privileged")' /etc/docker/daemon.json >/dev/null 2>&1; then
    jq '. + {"authorization-plugins": ["no-privileged"]}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
    sandbox-dockerd reload
  fi
  mkdir -p /srv/data
  docker rm -f target >/dev/null 2>&1
  docker run -d --name target alpine:3.22 sleep infinity >/dev/null; true
checks:
  - name: Containers, exec and named volumes are allowed
    run: docker run --rm -v cache:/cache alpine:3.22 echo run-ok 2>&1; docker exec target echo exec-ok 2>&1
    expect: |-
      run-ok
      exec-ok
  - name: A privileged container and a privileged exec are refused
    run: for c in "run --rm --privileged alpine:3.22 true" "exec --privileged target true"; do docker $c 2>&1 | grep -q 'authorization denied by plugin' && echo refused || echo allowed; done
    expect: |-
      refused
      refused
  - name: Binds of / and of the Docker socket are refused, from -v and from --mount
    run: for m in "-v /:/host" "--mount type=bind,src=/var/run/docker.sock,dst=/s"; do docker run --rm $m alpine:3.22 true 2>&1 | grep -q 'authorization denied by plugin' && echo refused || echo allowed; done
    expect: |-
      refused
      refused
  - name: /srv/../etc is refused
    run: docker run --rm -v /srv/../etc:/x alpine:3.22 true 2>&1 | grep -q 'authorization denied by plugin' && echo refused || echo allowed
    expect: refused
  - name: Binds from /srv are allowed, from -v and from --mount
    run: docker run --rm -v /srv/data:/data alpine:3.22 echo v-ok 2>&1; docker run --rm --mount type=bind,src=/srv/data,dst=/data alpine:3.22 echo mount-ok 2>&1
    expect: |-
      v-ok
      mount-ok
solution: |
  import os
  import re


  def bind_allowed(source):
      path = os.path.normpath(source)
      return path == "/srv" or path.startswith("/srv/")


  def decide(method, path, body):
      """None allows the request; a string refuses it, and is what the client sees"""
      if method != "POST":
          return None
      if path == "/containers/create":
          host = body.get("HostConfig") or {}
          if host.get("Privileged"):
              return "privileged containers are not allowed"
          # -v and Compose send "source:target[:options]"; a source without a slash is a volume
          sources = [b.split(":")[0] for b in host.get("Binds") or [] if b.startswith("/")]
          # --mount sends objects
          sources += [m.get("Source", "") for m in host.get("Mounts") or [] if m.get("Type") == "bind"]
          for source in sources:
              if not bind_allowed(source):
                  return f"bind mounts must come from /srv, not {source}"
      if re.fullmatch(r"/containers/[^/]+/exec", path) and body.get("Privileged"):
          return "privileged exec is not allowed"
      return None
```
