---
id: api-socket-in-containers
title: The API socket inside a container
summary: "Some containers need to drive Docker themselves: CI jobs, test runners, tools that pull and push images. `docker run --use-api-socket` and Compose's `use_api_socket` give a container the daemon's socket and your registry credentials in one flag. This lesson runs both with real output: the bind mount they add, the `config.json` the CLI resolves from `DOCKER_AUTH_CONFIG`, `auths` and credential helpers and copies to `/run/secrets/docker`, `DOCKER_CONFIG`, and every way it goes wrong: a file left in the container's layer that `docker commit` bakes into an image, a read-only root filesystem, a non-root user, a missing helper, and Compose's `up`, which sets `DOCKER_CONFIG` but never copies the file."
minutes: 30
objectives:
  - Give a container the daemon's socket with `--use-api-socket` and `use_api_socket`, and know what that access allows
  - Predict which credentials are copied into the container, from `DOCKER_AUTH_CONFIG`, `auths` and credential helpers, and where they end up
  - "Find the credentials file in a container's writable layer, and keep it out of committed images"
  - "Explain why Compose's `up` sets `DOCKER_CONFIG` without the file, while `docker compose run` copies it"
sources:
  - title: "docker container run: options"
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: "Compose file reference: use_api_socket"
    url: https://docs.docker.com/reference/compose-file/services/#use_api_socket
  - title: Docker Engine 28 release notes
    url: https://docs.docker.com/engine/release-notes/28/
resources:
  - title: "docker/cli: --use-api-socket in create.go"
    url: https://github.com/docker/cli/blob/master/cli/command/container/create.go
    kind: reference
    note: "The client-side implementation: the bind mount, the credentials and the copy after create."
  - title: "docker/compose: apiSocket.go"
    url: https://github.com/docker/compose/blob/main/pkg/compose/apiSocket.go
    kind: reference
    note: "How Compose rewrites a service with use_api_socket before creating it."
  - title: "Protect the Docker daemon socket"
    url: https://docs.docker.com/engine/security/protect-access/
    kind: guide
    note: "Why access to the socket is access to the host, and how to expose it remotely with TLS or SSH."
---

## One flag for the socket and the credentials

A container that runs `docker` commands needs two things from the host: the daemon's **socket**, to send API requests, and, to pull or push private images, your **registry credentials**. The CI lesson mounted the socket by hand with `-v /var/run/docker.sock:/var/run/docker.sock`; that gives the daemon but no credentials.

Docker Engine 28.1 added a flag for both (from the release notes): "Experimental: add a new `--use-api-socket` flag on `docker run` and `docker create` to enable access to Docker socket from inside a container and to share credentials from the host with the container." Compose has the same as a service attribute, `use_api_socket`.

```console runnable
$ docker run --help | grep -A1 api-socket
      --use-api-socket                   Bind mount Docker API socket and
                                         required auth
```

The CLI marks the flag experimental (from the source, `SetAnnotation("use-api-socket", "experimentalCLI", nil) // Mark flag as experimental for now.`), but experimental CLI features are on by default, so it works without any setting.

Everything below runs in the sandbox node. The socket a container gets is the node's, so "the host" here is the node.

## `--use-api-socket` without credentials

The node has no client configuration:

```console runnable
$ ls -l /home/learner/.docker/config.json
ls: cannot access '/home/learner/.docker/config.json': No such file or directory
$ docker run --rm --use-api-socket docker:29.8.1-cli docker ps --format "{{.Image}} {{.Command}}"
docker:29.8.1-cli "docker-entrypoint.s…"
```

`docker:29.8.1-cli` is the official image with only the client. Inside it, `docker ps` reached the node's daemon and listed the only running container: itself.

```console runnable
$ docker run --rm --use-api-socket docker:29.8.1-cli sh -c "ls -l /var/run/docker.sock; echo DOCKER_CONFIG=\$DOCKER_CONFIG; ls -la /run/secrets/docker"
srw-rw----    1 root     ping             0 Oct 13 11:04 /var/run/docker.sock
DOCKER_CONFIG=
ls: /run/secrets/docker: No such file or directory
```

- The socket is there: `s` for socket, owned by `root` and group 999, mode `rw-rw----`. 999 is the node's `docker` group; the image's own `/etc/group` gives that number another name, `ping`, because names come from the container's files and only the number is shared.
- With no credentials on the client, nothing else is added: no `DOCKER_CONFIG`, no `/run/secrets/docker`.

What the flag added to the container:

```console runnable
$ docker create --name nocreds --use-api-socket docker:29.8.1-cli true
8f6a5adfc80f49060786ea92939a9c0ebcdd68bbb93ecd43cb42716a5ee71c34
$ docker inspect --format '{{json .HostConfig.Mounts}}' nocreds
[{"Type":"bind","Source":"/var/run/docker.sock","Target":"/var/run/docker.sock","BindOptions":{}}]
$ docker inspect --format '{{json .HostConfig.Binds}} {{json .Mounts}}' nocreds
null [{"Type":"bind","Source":"/var/run/docker.sock","Destination":"/var/run/docker.sock","Mode":"","RW":true,"Propagation":"rprivate"}]
$ docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' nocreds
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
DOCKER_VERSION=29.8.1
DOCKER_BUILDX_VERSION=0.37.1
DOCKER_COMPOSE_VERSION=5.5.1
DOCKER_TLS_CERTDIR=/certs

$ docker rm -v nocreds
nocreds
```

- One entry in `HostConfig.Mounts`, the `--mount` form: a read-write bind of `/var/run/docker.sock` onto the same path. `HostConfig.Binds`, the `-v` form, is empty.
- The environment is the image's own; nothing was added.
- The Engine knows nothing about this flag. (from the Compose source) "`--use-api-socket` is not actually supported by the Docker Engine but is a client-side hack". The CLI turns it into an ordinary mount before sending the create request.

The source path is fixed (from the source): "hard-code engine socket path until https://github.com/moby/moby/pull/43459 gives us a discovery mechanism". The mount always comes from `/var/run/docker.sock` on the daemon's machine. A daemon listening elsewhere, like a rootless one, does not have its socket there. And (from the source) on a Windows Engine the flag fails with `flag --use-api-socket can't be used with a Windows Docker Engine`.

## What the socket gives

The socket is the whole API, with the daemon's privileges:

```console runnable
$ docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:29.8.1-cli docker info --format "{{.Name}} {{.ServerVersion}}"
node1 29.8.1
$ docker run --rm --use-api-socket docker:29.8.1-cli docker run --rm -v /:/host alpine:3.22 cat /host/etc/hostname
node1
$ hostname
node1
```

- A hand-mounted socket and `--use-api-socket` give the same daemon: `node1`.
- The container started a **sibling** container with the node's `/` mounted at `/host`, and read the node's files. It could as well write them, or start a `--privileged` container. Access to the socket is root on the host.

Neither a read-only mount nor a non-root user changes that:

```console runnable
$ docker run --rm -v /var/run/docker.sock:/var/run/docker.sock:ro docker:29.8.1-cli docker run --rm alpine:3.22 echo read-only mount, still allowed
read-only mount, still allowed
$ docker run --rm --user 1000 --use-api-socket docker:29.8.1-cli docker ps -q; echo "exit $?"
permission denied while trying to connect to the docker API at unix:///var/run/docker.sock
exit 1
$ docker run --rm --user 1000 --group-add $(stat -c %g /var/run/docker.sock) --use-api-socket docker:29.8.1-cli docker ps --format "{{.Image}}"; echo "exit $?"
docker:29.8.1-cli
exit 0
```

- `:ro` makes the socket file read-only, but connecting to a socket and sending requests is not a write to the file.
- User 1000 is neither `root` nor in the socket's group, so the connection is refused.
- `--group-add` with the socket's group ID (`stat -c %g` prints it) lets the same user in. That is the usual setup for a non-root tool, and it gives that user the whole API again.

## The credentials

The CLI copies your registry logins into the container. A client configuration with one login, made up for this lesson (`bGFiLXVzZXI6bGFicGFzcw==` is the base64 of `lab-user:labpass`):

```console runnable
$ cat cfg/config.json
{
  "auths": {
    "registry.lab.example:5000": {
      "auth": "bGFiLXVzZXI6bGFicGFzcw=="
    }
  }
}
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker run --rm --use-api-socket docker:29.8.1-cli sh -c "echo DOCKER_CONFIG=\$DOCKER_CONFIG; ls -l /run/secrets/docker; cat /run/secrets/docker/config.json"
DOCKER_CONFIG=/run/secrets/docker
total 4
-rw-------    1 root     root            93 Jan  1  1970 config.json
{
	"auths": {
		"registry.lab.example:5000": {
			"auth": "bGFiLXVzZXI6bGFicGFzcw=="
		}
	}
}
```

- `DOCKER_CONFIG=/home/learner/lab/sock/cfg` points the node's CLI at that folder instead of `~/.docker`.
- In the container, `DOCKER_CONFIG` is set to `/run/secrets/docker`, so the CLI inside reads `/run/secrets/docker/config.json`.
- The file has only `auths`, the logins. The rest of your configuration (formats, proxies, plugins) is not copied.
- It is `0600`, owned by `root`, with a zero timestamp: the CLI wrote it as a tar entry with only a name, a size and a mode.

`DOCKER_CONFIG` is added only when there are credentials (from the source, `if len(creds) > 0`), which is why the first run had none.

### How the file gets there

(from the source) "Ideally, we'd like to copy the config into a tmpfs but unfortunately, the mounts won't be in place until we start the container. This can leave around the config if the container doesn't get deleted." The CLI creates the container, then copies the file into it with the API's copy endpoint, the one `docker cp` uses. So the file is part of the container's **writable layer**:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker run --name kept --use-api-socket docker:29.8.1-cli true
$ docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' kept
DOCKER_CONFIG=/run/secrets/docker
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
DOCKER_VERSION=29.8.1
DOCKER_BUILDX_VERSION=0.37.1
DOCKER_COMPOSE_VERSION=5.5.1
DOCKER_TLS_CERTDIR=/certs

$ docker diff kept
C /run
A /run/docker.sock
A /run/secrets
A /run/secrets/docker
A /run/secrets/docker/config.json
$ docker cp kept:/run/secrets/docker/config.json - | tar -xO
{
	"auths": {
		"registry.lab.example:5000": {
			"auth": "bGFiLXVzZXI6bGFicGFzcw=="
		}
	}
}
```

- `DOCKER_CONFIG` comes first in `Config.Env`: the CLI added it to the create request.
- `docker diff` lists the added files. `A /run/docker.sock` is the empty mount point for the socket; `A /run/secrets/docker/config.json` is the credentials file.
- The container has exited, and the file is still there: `docker cp` read it out (as a tar stream, which `tar -xO` unpacks to the screen).

Anything that saves the layer saves the credentials:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker run --name kept --use-api-socket docker:29.8.1-cli true
$ docker commit kept lab/leak | cut -c1-19
sha256:b180bd756c8a
$ docker run --rm lab/leak cat /run/secrets/docker/config.json
{
	"auths": {
		"registry.lab.example:5000": {
			"auth": "bGFiLXVzZXI6bGFicGFzcw=="
		}
	}
}
$ docker rm -v kept && docker rmi lab/leak | grep -c Deleted
kept
1
```

`docker commit` turned the writable layer into an image layer, and the image carries the login. Pushed, it hands the password to anyone who can pull it. `docker export` writes it into its tar file too:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker run --name kept --use-api-socket docker:29.8.1-cli true
$ docker export kept | tar -t | grep secrets
run/secrets/
run/secrets/docker/
run/secrets/docker/config.json
$ docker rm -v kept
kept
```

Use `--rm`, or remove the container, when it is done.

```diagram api-socket-injection
caption: "The CLI resolves the credentials before creating the container, bind-mounts the socket, and copies config.json in after the create."
```

### Where the credentials come from

(from the source) the CLI "resolves auth-config from the current environment": "If a valid "DOCKER_AUTH_CONFIG" env-var is found, and it contains credentials, it's value is used. If no "DOCKER_AUTH_CONFIG" env-var is found, or it does not contain credentials, it attempts to read from the CLI's credentials store." Engine 28.2 added `DOCKER_AUTH_CONFIG` for this flag. It holds the same JSON as `config.json`:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg DOCKER_AUTH_CONFIG="{\"auths\":{\"other.lab.example\":{\"auth\":\"$(printf lab-user:other | base64)\"}}}" docker run --rm --use-api-socket docker:29.8.1-cli cat /run/secrets/docker/config.json
{
	"auths": {
		"other.lab.example": {
			"auth": "bGFiLXVzZXI6b3RoZXI="
		}
	}
}
$ DOCKER_AUTH_CONFIG="{}" DOCKER_CONFIG=/home/learner/lab/sock/cfg docker run --rm --use-api-socket docker:29.8.1-cli cat /run/secrets/docker/config.json
{
	"auths": {
		"registry.lab.example:5000": {
			"auth": "bGFiLXVzZXI6bGFicGFzcw=="
		}
	}
}
$ DOCKER_AUTH_CONFIG="not json" docker run --rm --use-api-socket docker:29.8.1-cli true; echo "exit $?"
docker: resolving credentials failed: failed to read credentials from DOCKER_AUTH_CONFIG: invalid character 'o' in literal null (expecting 'u')

Run 'docker run --help' for more information
exit 125
```

- With credentials in `DOCKER_AUTH_CONFIG`, only those are copied; the login in `cfg/config.json` is not. The two are not merged.
- `{}` has no credentials, so the CLI fell back to `config.json`.
- Invalid JSON stops `docker run` before anything is created, with exit code 125, the code for a failure of `docker run` itself. (The JSON parser read `n` and expected `null`.)

The credential store includes **credential helpers**. The CLI asks each helper for every login it knows, and writes the answers into the file in plain text. A helper made up for this lesson, which answers `list` and `get` the way real helpers do:

```console runnable
$ cat hcfg/config.json helper/bin/docker-credential-lab
{
  "credsStore": "lab"
}
#!/bin/sh
case "$1" in
  list) echo '{"https://registry.lab.example":"lab-user"}' ;;
  get) read -r url; echo "{\"ServerURL\":\"$url\",\"Username\":\"lab-user\",\"Secret\":\"kept-in-the-helper\"}" ;;
  *) exit 1 ;;
esac
$ PATH=/home/learner/lab/sock/helper/bin:$PATH DOCKER_CONFIG=/home/learner/lab/sock/hcfg docker run --rm --use-api-socket docker:29.8.1-cli cat /run/secrets/docker/config.json
{
	"auths": {
		"https://registry.lab.example": {
			"auth": "bGFiLXVzZXI6a2VwdC1pbi10aGUtaGVscGVy"
		}
	}
}
$ PATH=/home/learner/lab/sock/helper/bin:$PATH DOCKER_CONFIG=/home/learner/lab/sock/hcfg docker run --rm --use-api-socket docker:29.8.1-cli sh -c "cat /run/secrets/docker/config.json | grep auth\\\" | cut -d\\\" -f4 | base64 -d; echo"
lab-user:kept-in-the-helper
```

- On the client, the secret lives only in the helper (on a Mac, the keychain); `hcfg/config.json` names the helper and nothing else.
- In the container it is an `auth` entry again: the base64 of `lab-user:kept-in-the-helper`, readable by anything that runs as root there.
- `--use-api-socket` sends **every** login the client has, not only the ones the container needs.

A helper that cannot run fails the whole command:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/hcfg2 docker run --rm --use-api-socket docker:29.8.1-cli true; echo "exit $?"
docker: resolving credentials failed: resolving credentials failed: error listing credentials - err: exec: "docker-credential-missing": executable file not found in $PATH, out: ``

Run 'docker run --help' for more information
exit 127
```

`hcfg2/config.json` has `"credsStore": "missing"`. A `config.json` copied from Docker Desktop, with `"credsStore": "desktop"`, does the same on a machine without Desktop.

### Keeping the credentials out

(from the source) "If the DOCKER_CONFIG env var is already present, we assume the client knows what they're doing and don't inject the creds."

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker run --rm --use-api-socket -e DOCKER_CONFIG=/mine docker:29.8.1-cli sh -c "echo DOCKER_CONFIG=\$DOCKER_CONFIG; ls /run/secrets/docker 2>&1"
DOCKER_CONFIG=/mine
ls: /run/secrets/docker: No such file or directory
```

`-e DOCKER_CONFIG=…` (any value) gives the socket without the credentials. So does a hand-written `-v /var/run/docker.sock:/var/run/docker.sock`.

### When the copy fails or cannot be read

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker run --rm --read-only --use-api-socket docker:29.8.1-cli sh -c "echo DOCKER_CONFIG=\$DOCKER_CONFIG; ls /run/secrets/docker"; echo "exit $?"
WARNING: injecting docker config.json into container failed: copying config.json into container failed: Error response from daemon: container rootfs is marked read-only
DOCKER_CONFIG=/run/secrets/docker
ls: /run/secrets/docker: No such file or directory
exit 1
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker run --rm --user 1000 --use-api-socket docker:29.8.1-cli cat /run/secrets/docker/config.json; echo "exit $?"
cat: can't open '/run/secrets/docker/config.json': Permission denied
exit 1
```

- With `--read-only`, the Engine refuses the copy. The CLI prints a warning and **starts the container anyway**, with `DOCKER_CONFIG` pointing at a folder that does not exist. (The exit code 1 is from `ls`.)
- With `--user 1000`, the file is there but `0600 root`: the process cannot read it, so pulls and pushes inside run without credentials.

`docker create` copies the file at create time too, so a later `docker start` finds it:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker create --name made --use-api-socket docker:29.8.1-cli cat /run/secrets/docker/config.json
b696ce4e7402b756e56a4f7f9c3e8dac3f790f43cffa2846ec17eb75b47af0ed
$ docker start -a made; docker rm -v made
{
	"auths": {
		"registry.lab.example:5000": {
			"auth": "bGFiLXVzZXI6bGFicGFzcw=="
		}
	}
}made
```

(`made` right after the `}` is `docker rm` printing the name; the file has no final newline.)

```quiz
id: sock-helper-plaintext
question: "Your laptop keeps registry passwords in the macOS keychain through `\"credsStore\": \"desktop\"`. You run `docker run --use-api-socket my-ci-tool`. What does the container get?"
options:
  - text: "Every login the helper knows, as base64 `user:password` in `/run/secrets/docker/config.json`"
    correct: true
  - "A `config.json` with `\"credsStore\": \"desktop\"`, so the passwords stay in the keychain"
  - "Only the login of the registry the image came from"
  - "No credentials, because helpers cannot be copied"
explain: "The CLI resolves every credential before it creates the container, through the helper, and writes them into the file in plain `auths` form."
```

```quiz
id: sock-commit-leak
question: "A container started with `--use-api-socket` and your credentials has exited. A colleague runs `docker commit` on it and pushes the image. What is in the image?"
options:
  - text: "Your logins, in `/run/secrets/docker/config.json`"
    correct: true
  - "Nothing from the flag: `/run/secrets` is a tmpfs"
  - "Only the environment variable `DOCKER_CONFIG`"
  - "The Docker socket"
explain: "The CLI copies the file into the writable layer after create, not into a tmpfs. `docker diff` lists it, and `docker commit` keeps it. Run such containers with `--rm`."
```

## Compose: `use_api_socket`

(from the reference) "When `use_api_socket` is set, the container is able to interact with the underlying container engine through the API socket. Your credentials are mounted inside the container so the container acts as a pure delegate for your commands relating to the container engine. Typically, commands ran by container can `pull` and `push` to your registry."

```console runnable
$ cat compose.yaml
name: sock
services:
  tool:
    image: docker:29.8.1-cli
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    use_api_socket: true
  plain:
    image: docker:29.8.1-cli
    command: ["sleep", "1d"]
    stop_grace_period: 1s
  own:
    image: docker:29.8.1-cli
    command: ["sleep", "1d"]
    stop_grace_period: 1s
    use_api_socket: true
    environment:
      DOCKER_CONFIG: /mine
$ docker compose config | grep -B1 -A1 use_api
    stop_grace_period: 1s
    use_api_socket: true
  plain:
--
    stop_grace_period: 1s
    use_api_socket: true
networks:
```

`config` shows the attribute as written: the mount and the credentials are added later, when containers are created. It must be a boolean:

```console runnable
$ docker compose config; echo "exit $?"
validating /home/learner/lab/sock/proj/compose.yaml: services.tool.use_api_socket must be a boolean
exit 1
```

(That file had `use_api_socket: "yes"`.)

### What `up` creates

```console runnable
$ docker compose up -d 2>&1 | grep -c Started
3
$ docker inspect --format '{{json .HostConfig.Mounts}}' sock-tool-1
null
$ docker inspect --format '{{json .HostConfig.Binds}}' sock-tool-1
["/var/run/docker.sock:/var/run/docker.sock:rw"]
$ docker inspect --format '{{json .Mounts}}' sock-tool-1 | jq -c '.[] | [.Type, .Source, .Destination, .RW]'
["bind","/var/run/docker.sock","/var/run/docker.sock",true]
$ docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' sock-tool-1 | grep DOCKER_CONFIG
DOCKER_CONFIG=/run/secrets/docker
$ docker compose exec tool docker ps --format "{{.Names}}"
sock-own-1
sock-tool-1
sock-plain-1
$ docker compose exec plain ls /var/run/docker.sock
ls: /var/run/docker.sock: No such file or directory
```

- Compose adds the socket as a volume of the service, so it lands in `HostConfig.Binds` (the `-v` form), where the CLI used `Mounts`. The result is the same bind.
- `DOCKER_CONFIG` is set although the node has no credentials. Compose sets it whenever the service does not set it itself; the CLI sets it only with credentials.
- Only services that ask get the socket. `use_api_socket` arrived in Compose 2.37.2, and 2.38.0 fixed it to "only expose API socket to service asking for it". `plain` has none.

### `up` never copies the credentials

```console runnable
$ docker compose exec tool sh -c "ls -l /run/secrets/docker; cat /run/secrets/docker/config.json"
ls: /run/secrets/docker: No such file or directory
cat: can't open '/run/secrets/docker/config.json': No such file or directory
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker compose up -d --force-recreate 2>&1 | grep -E "Recreated|Started"
 Container sock-plain-1 Recreated 
 Container sock-tool-1 Recreated 
 Container sock-own-1 Recreated 
 Container sock-tool-1 Started 
 Container sock-own-1 Started 
 Container sock-plain-1 Started 
$ docker compose exec tool cat /run/secrets/docker/config.json
cat: can't open '/run/secrets/docker/config.json': No such file or directory
$ docker compose exec own cat /run/secrets/docker/config.json
cat: can't open '/run/secrets/docker/config.json': No such file or directory
$ docker diff sock-tool-1
C /run
A /run/docker.sock
```

Recreated with the same credentials as before, there is still no file, and `docker diff` shows only the socket's mount point. `DOCKER_AUTH_CONFIG` and a credential helper give the same result.

The source explains it. Compose turns the attribute into three things (from the source): a bind mount of `/var/run/docker.sock`, `DOCKER_CONFIG=/run/secrets/docker` "If the DOCKER_CONFIG env var is already present, we assume the client knows what they're doing and don't inject the creds", and a **config** named `#apisocket` whose content is a `config.json` with the credentials, targeted at `/run/secrets/docker/config.json`. The mount and the variable are part of the create request. The config, like every config and secret with inline content, is copied into the container just **before it starts**. `up` rewrites the project only inside its create step, and its start step works from the original project, which has no `#apisocket` config. So nothing is copied.

`up` still resolves the credentials, so a broken helper fails it, while `config` does not read them at all:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/hcfg2 docker compose up -d --force-recreate tool; echo "exit $?"
resolving credentials failed: error listing credentials - err: exec: "docker-credential-missing": executable file not found in $PATH, out: ``
exit 1
$ DOCKER_CONFIG=/home/learner/lab/sock/hcfg2 docker compose config -q; echo "exit $?"
exit 0
```

`docker compose create` followed by `docker compose start` is the same as `up`:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker compose create tool 2>&1 | grep Created; DOCKER_CONFIG=/home/learner/lab/sock/cfg docker compose start tool 2>&1 | grep Started; docker diff sock-tool-1
 Container sock-tool-1 Created 
 Container sock-tool-1 Started 
C /run
A /run/docker.sock
```

### `run` does copy them

`docker compose run` rewrites the project once and uses it for the whole one-off container, so a broken helper fails it like `up`, and working credentials arrive:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/hcfg2 docker compose run --rm tool true; echo "exit $?"
resolving credentials failed: error listing credentials - err: exec: "docker-credential-missing": executable file not found in $PATH, out: ``
exit 1
```


```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker compose run --rm --no-deps tool cat /run/secrets/docker/config.json
 Container sock-tool-run-7463ccd106a9 Creating 
 Container sock-tool-run-7463ccd106a9 Created 
{
	"auths": {
		"registry.lab.example:5000": {
			"auth": "bGFiLXVzZXI6bGFicGFzcw=="
		}
	}
}
```

Without credentials, `run` still writes a file, with no logins in it:

```console runnable
$ cat compose.yaml
name: sock
services:
  tool:
    image: docker:29.8.1-cli
    use_api_socket: true
  locked:
    image: docker:29.8.1-cli
    use_api_socket: true
    read_only: true
$ docker compose run --rm tool cat /run/secrets/docker/config.json 2>&1 | grep -v Container
 Network sock_default Creating 
 Network sock_default Creating 
 Network sock_default Created 
 Network sock_default Created 
{
	"auths": {}
}
```

A `read_only` service cannot receive the file, and here Compose fails where the CLI only warned:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker compose run --rm locked true; echo "exit $?"
 Container sock-locked-run-c0aaa6d90799 Creating 
 Container sock-locked-run-c0aaa6d90799 Created 
cannot create config "" in read-only service locked: `file` is the sole supported option
exit 1
$ DOCKER_CONFIG=/home/learner/lab/sock/cfg docker compose up -d locked 2>&1 | grep -E "Started|Error|cannot"; echo "exit $?"
 Container sock-locked-1 Started 
exit 0
```

- `run` failed with the general error for configs with inline content in read-only services. The config's name is empty in the message (`config ""`) because `#apisocket` is a key with no name field.
- The failed `run` left `sock-locked-run-c0aaa6d90799` behind in the `Created` state, despite `--rm`: `docker ps -a` still listed it afterwards.
- `up` started the same service without complaint, since it copies nothing.

| | `docker run --use-api-socket` | `up` with `use_api_socket` | `docker compose run` |
| --- | --- | --- | --- |
| socket | bind in `HostConfig.Mounts` | bind in `HostConfig.Binds` | bind in `HostConfig.Binds` |
| `DOCKER_CONFIG` | only with credentials | always, unless the service sets it | always, unless the service sets it |
| `/run/secrets/docker/config.json` | copied after create | **never copied** | copied before start; `{"auths": {}}` without credentials |
| a helper that fails | exit 127 | exit 1 | exit 1 |
| read-only root filesystem | warning, starts without the file | starts | fails, leaves a created container |

```quiz
id: sock-compose-up
question: "A service has `use_api_socket: true`, and you are logged in to a private registry. After `docker compose up -d`, a `docker pull` of a private image inside the service fails with an authentication error. Why?"
options:
  - text: "`up` sets `DOCKER_CONFIG=/run/secrets/docker` but never copies the credentials file there"
    correct: true
  - "`use_api_socket` never passes credentials; only the socket"
  - "The socket is mounted read-only"
  - "Compose needs `--use-api-socket` on the command line as well"
explain: "Compose adds the credentials as a config that is copied at start, but `up` starts containers from the project without it. `docker compose run` copies the file."
```

```command
id: sock-run-cmd
question: "Run `docker:29.8.1-cli` with the daemon's socket and your registry credentials, removing the container when it exits, and list the images from inside it with `docker images`."
accept:
  - docker run --rm --use-api-socket docker:29.8.1-cli docker images
  - docker run --use-api-socket --rm docker:29.8.1-cli docker images
  - docker container run --rm --use-api-socket docker:29.8.1-cli docker images
  - docker container run --use-api-socket --rm docker:29.8.1-cli docker images
pattern: '^docker (container )?run (--rm --use-api-socket|--use-api-socket --rm) docker:29\.8\.1-cli docker images$'
```

```mistakes
- **Treating the socket as a narrow permission.** It is the whole API, and a container with it can start a privileged container or mount the host's `/`. `:ro` and non-root users do not change that.
- **Forgetting that every login goes along.** `--use-api-socket` copies all the client's credentials, helpers included, in plain text. Use `DOCKER_AUTH_CONFIG` with only the logins the job needs, or `-e DOCKER_CONFIG=…` to send none.
- **Keeping the container.** The credentials file is in the writable layer: `docker diff`, `docker cp`, `docker commit` and `docker export` all reach it. Use `--rm`.
- **Expecting credentials in `up` services.** Compose 5.5.1's `up` sets `DOCKER_CONFIG` to an empty folder. Use `docker compose run` for jobs that need the credentials, or mount a config of your own.
- **Running the tool as a non-root user.** It needs the socket's group with `--group-add`, and it still cannot read the `0600 root` credentials file.
```

## Practice

```task
id: sock-delegate
title: A client container with the socket and one login
goal: |
  `~/lab/sockapi/cfg/config.json` holds one made-up login for `registry.lab.example:5000`.

  Start a container named `sockcli` in the background from `docker:29.8.1-cli`, running `sleep 600`, that:

  - can use the node's daemon (`docker exec sockcli docker ps` works);
  - received the login from `~/lab/sockapi/cfg` as its credentials.

  Do not write a `-v` or `--mount` for the socket yourself.
setup: |
  mkdir -p /home/learner/lab/sockapi/cfg
  printf '{\n  "auths": {\n    "registry.lab.example:5000": {\n      "auth": "%s"\n    }\n  }\n}\n' "$(printf lab-user:labpass | base64)" > /home/learner/lab/sockapi/cfg/config.json
  docker rm -f -v sockcli >/dev/null 2>&1; true
hints:
  - "`DOCKER_CONFIG` tells the node's CLI which folder holds its `config.json`."
  - "`--use-api-socket` adds the socket and the credentials."
checks:
  - name: sockcli can reach the daemon
    run: docker exec sockcli docker ps --filter name=sockcli --format '{{.Names}}'
    expect: sockcli
  - name: the socket came from --use-api-socket
    run: docker inspect -f '{{range .HostConfig.Mounts}}{{.Type}} {{.Source}}{{end}} binds={{len .HostConfig.Binds}}' sockcli
    expect: bind /var/run/docker.sock binds=0
  - name: DOCKER_CONFIG points at the copied file
    run: docker exec sockcli sh -c 'echo $DOCKER_CONFIG'
    expect: /run/secrets/docker
  - name: the login is inside
    run: docker exec sockcli cat /run/secrets/docker/config.json | grep -c 'registry.lab.example:5000'
    expect: "1"
solution: |
  DOCKER_CONFIG=/home/learner/lab/sockapi/cfg docker run -d --name sockcli --use-api-socket docker:29.8.1-cli sleep 600
```

```exercise
id: sock-compose
title: Only the CI service gets the socket
prompt: |
  In this project, `web` does not need Docker at all, and `ci` mounts the socket by hand with `:ro`, which protects nothing.

  Fix the file so that:

  - `web` has no access to the socket;
  - `ci` gets the socket through `use_api_socket`, with no `volumes` entry for it.

  The checker runs `docker compose up -d` and asks `ci` for the project's containers.
file: /home/learner/lab/sockex/compose.yaml
lang: yaml
starter: |
  name: sockex
  services:
    web:
      image: busybox:1.37
      command: ["sleep", "1d"]
      stop_grace_period: 1s
      use_api_socket: true
    ci:
      image: docker:29.8.1-cli
      command: ["sleep", "1d"]
      stop_grace_period: 1s
      volumes:
        - /var/run/docker.sock:/var/run/docker.sock:ro
lint:
  - name: Uses use_api_socket
    match: 'use_api_socket: true'
  - name: Does not mount the socket by hand
    not: 'docker\.sock'
before: cd /home/learner/lab/sockex 2>/dev/null && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: up succeeds and ci sees web
    run: cd /home/learner/lab/sockex && docker compose up -d >/dev/null 2>&1 && docker exec sockex-ci-1 docker ps --filter name=sockex-web-1 --format '{{.Names}}'
    expect: sockex-web-1
  - name: web has no socket
    run: docker inspect -f '{{len .Mounts}}' sockex-web-1
    expect: "0"
  - name: ci's socket comes from use_api_socket
    run: docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' sockex-ci-1 | grep DOCKER_CONFIG; docker inspect -f '{{json .HostConfig.Binds}}' sockex-ci-1
    expect: |-
      DOCKER_CONFIG=/run/secrets/docker
      ["/var/run/docker.sock:/var/run/docker.sock:rw"]
solution: |
  name: sockex
  services:
    web:
      image: busybox:1.37
      command: ["sleep", "1d"]
      stop_grace_period: 1s
    ci:
      image: docker:29.8.1-cli
      command: ["sleep", "1d"]
      stop_grace_period: 1s
      use_api_socket: true
```
