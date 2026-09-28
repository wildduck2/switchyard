---
id: exec-cp-and-namespaces
title: Exec, cp, and debug sidecars
summary: Sometimes you have to look inside. Learn to run commands in a live container as any user and in any folder, move files in and out, list its processes from the host, and debug minimal images that have no shell by attaching a toolbox container to their process and network namespaces.
minutes: 15
objectives:
  - Run commands in a container with `exec`, choosing user, working directory and environment
  - List a container's processes with `docker top`
  - Copy files into and out of containers with `docker cp`
  - Debug a container without tools from a sidecar sharing its PID and network namespaces
sources:
  - title: docker container exec
    url: https://docs.docker.com/reference/cli/docker/container/exec/
  - title: docker container cp
    url: https://docs.docker.com/reference/cli/docker/container/cp/
  - title: "docker container run: --pid"
    url: https://docs.docker.com/reference/cli/docker/container/run/#pid
resources:
  - title: "docker container top"
    url: https://docs.docker.com/reference/cli/docker/container/top/
    kind: reference
    note: "A container's processes as the host sees them, with ps options."
  - title: "docker debug"
    url: https://docs.docker.com/reference/cli/docker/debug/
    kind: reference
    note: "Docker Desktop's built-in toolbox shell for slim containers, the packaged version of this lesson's sidecar."
  - title: "nsenter(1) manual page"
    url: https://man7.org/linux/man-pages/man1/nsenter.1.html
    kind: reference
    note: "Enter a container's namespaces from the host, the low-level tool behind all of this."
  - title: "netshoot"
    url: https://github.com/nicolaka/netshoot
    kind: tool
    note: "A popular debug image full of network tools, made to be attached with --network container:NAME."
---

## exec, precisely

`docker exec` starts an extra process in a running container. Beyond `-it` for a shell:

| Option | Example |
| --- | --- |
| `-u USER` | `docker exec -u nobody probe id` runs as another user |
| `-w DIR` | `docker exec -w /etc/nginx probe ls` starts in that folder |
| `-e KEY=value` | adds a variable for this process only |
| `-d` | runs in the background |

```console
$ docker exec -u nobody probe id
uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
$ docker exec -e FOO=bar probe sh -c 'echo $FOO $MODE'
bar test
```

The process sees the container's filesystem, network and environment, and dies with the container. It does not need to be in the image's `CMD`.

`docker top` lists the processes from the host's point of view, with host PIDs, and works even when the image has no `ps`:

```console
$ docker top webdbg -o pid,args
PID                 COMMAND
10313               nginx: master process nginx -g daemon off;
10344               nginx: worker process
```

## Files in and out

```sh
docker cp webdbg:/etc/nginx/conf.d/default.conf ./default.conf     # out
docker cp ./index.html webdbg:/usr/share/nginx/html/index.html      # in
docker cp webdbg:/etc/nginx - | tar t                               # a tar stream
```

`docker cp` works on stopped containers too, which makes it the way to rescue a crash dump or a half-written file from a container that will not start. Changes copied in live in the writable layer: they vanish when the container is recreated.

```quiz
id: cp-stopped
question: A container crashed and is in the Exited state. Can you copy its `/app/crash.log` out?
options:
  - text: Yes, `docker cp` works on stopped containers
    correct: true
  - No, it must be running
  - Only with docker exec
  - Only if the file is in a volume
explain: Its writable layer still exists until the container is removed.
```

## Images without a shell

Production images are often minimal: distroless or `FROM scratch` images have no shell, no `ps`, no `wget`. `docker exec -it app sh` fails with `executable file not found`. Instead, start a **debug container** that brings the tools and joins the target's namespaces:

```sh
docker run --rm -it --pid container:webdbg --network container:webdbg busybox sh
```

```diagram debug-sidecar
```

- `--pid container:webdbg` shares its **process** namespace: `ps` lists webdbg's processes, and `/proc/<pid>/root` shows its filesystem.
- `--network container:webdbg` shares its **network**: `localhost` is webdbg's localhost, with the same ports and interfaces.

```console
$ docker run --rm --pid container:webdbg busybox ps
PID   USER     TIME  COMMAND
    1 root      0:00 nginx: master process nginx -g daemon off;
   30 root      0:00 nginx: worker process
   36 root      0:00 ps
```

The target is untouched: nothing is installed in it, and the sidecar disappears with `--rm`. Docker Desktop packages the same idea as `docker debug`.

```quiz
id: sidecar-localhost
question: A debug container runs with `--network container:api`. What does `wget http://localhost:8080` inside it reach?
options:
  - The debug container's own port 8080
  - The Docker host's port 8080
  - text: The api container's port 8080
    correct: true
  - Nothing; localhost is blocked
explain: The two containers share one network namespace, so one localhost.
```

```command
id: exec-user-cmd
question: In the running container `db`, run `whoami` as the user `postgres`.
accept:
  - docker exec -u postgres db whoami
  - docker exec --user postgres db whoami
  - docker exec --user=postgres db whoami
  - docker container exec -u postgres db whoami
pattern: '^docker (container )?exec (-u|--user)[ =]postgres db whoami$'
```

```mistakes
- **Installing debug tools into a running container.** Use a sidecar instead; the container stays as built.
- **Fixing things with `exec` or `cp` and walking away.** The next recreate loses the change. Fix the image or the configuration.
- **Expecting `docker exec` to work on a stopped container.** Use `docker cp`, or `docker run` a copy with another entrypoint.
- **Forgetting `-it`** for interactive shells.
```

## Practice

```task
id: webdbg
title: Copy files out and in
goal: |
  Run `nginx:alpine` in the background as `webdbg`, published on port **8121**. Copy its `/etc/nginx/conf.d/default.conf` to `/root/lab/m09/default.conf`. Then create a local file containing `copied in` and copy it into the container as `/usr/share/nginx/html/index.html`.
checks:
  - name: nginx serves the copied page
    run: curl -s localhost:8121
    expect: copied in
    within: 20
  - name: default.conf was copied out
    run: grep -c 'listen' /root/lab/m09/default.conf
    match: '[1-9]\d*'
solution: |
  mkdir -p /root/lab/m09
  docker run -d --name webdbg -p 8121:80 nginx:alpine
  sleep 1
  docker cp webdbg:/etc/nginx/conf.d/default.conf /root/lab/m09/default.conf
  echo 'copied in' > /root/lab/m09/index.html
  docker cp /root/lab/m09/index.html webdbg:/usr/share/nginx/html/index.html
```

```task
id: sidecar-ps
title: Processes seen from a sidecar
goal: |
  List `webdbg`'s processes from a throwaway `busybox` container that shares its PID namespace, and save the output as `/root/lab/m09/ps.txt`. The button below starts `webdbg` if it is not running.
setup: |
  mkdir -p /root/lab/m09
  docker inspect webdbg >/dev/null 2>&1 || docker run -d --name webdbg -p 8121:80 nginx:alpine >/dev/null
  docker start webdbg >/dev/null
checks:
  - name: ps.txt shows the nginx master process as PID 1
    run: 'awk ''$1 == 1'' /root/lab/m09/ps.txt | grep -c ''nginx: master process'''
    expect: "1"
solution: |
  docker run --rm --pid container:webdbg busybox ps > /root/lab/m09/ps.txt
```
