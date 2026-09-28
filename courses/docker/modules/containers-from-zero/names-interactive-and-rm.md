---
id: names-interactive-and-rm
title: Names, interactive shells, and --rm
summary: Give containers names you can use, open a shell inside a fresh container, and create throwaway containers that clean up after themselves.
minutes: 13
objectives:
  - Name containers correctly and rename them
  - Open an interactive shell with `-it`, and leave it without stopping the container
  - Use `--rm` for throwaway containers, and know when not to
sources:
  - title: docker container run
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: Running containers
    url: https://docs.docker.com/engine/containers/run/
  - title: docker container attach
    url: https://docs.docker.com/reference/cli/docker/container/attach/
  - title: docker container rename
    url: https://docs.docker.com/reference/cli/docker/container/rename/
resources:
  - title: "The TTY demystified"
    url: https://www.linusakesson.net/programming/tty/
    kind: article
    note: "What a terminal really is, and why -t changes how a program behaves."
  - title: "pty(7)"
    url: https://man7.org/linux/man-pages/man7/pty.7.html
    kind: reference
    note: "The pseudo-terminal pair Docker allocates when you pass -t."
  - title: "Play with Docker"
    url: https://labs.play-with-docker.com/
    kind: lab
    note: "A free Docker host in your browser. Handy for trying commands on a second machine."
---

## Names

Without `--name`, the daemon picks a random name such as `vibrant_cannon` or `eager_hopper`. With `--name web` you get a name you can use in every command: `docker stop web`, `docker logs web`. In [[networking]] other containers will reach it by that name too.

The rules:

- The first character is a letter or a digit. The rest can be letters, digits, `_`, `.` or `-`. The pattern is `[a-zA-Z0-9][a-zA-Z0-9_.-]+`.
- At least two characters long. No spaces, no leading `-`.
- **Unique** on a Docker host. To reuse a name, remove the old container or rename it.

```console
$ docker run --name "my web" alpine true
docker: Error response from daemon: Invalid container name (my web), only [a-zA-Z0-9][a-zA-Z0-9_.-] are allowed
$ docker run --name api-v2.1_test alpine true
$ docker run --name api-v2.1_test alpine true
docker: Error response from daemon: Conflict. The container name "/api-v2.1_test" is already in use by container "aedcd04d51b9...". You have to remove (or rename) that container to be able to reuse that name.
```

`docker rename OLD NEW` renames a container, running or not.

```quiz
id: valid-name
question: Which of these is a valid container name?
options:
  - text: "`my web`"
    why: Spaces are not allowed.
  - text: "`-web`"
    why: The first character must be a letter or digit.
  - text: "`x`"
    why: Names need at least two characters.
  - text: "`web-01.blue_v2`"
    correct: true
explain: Letters, digits, `_`, `.` and `-`, starting with a letter or digit, at least two characters.
```

## Interactive containers: -i and -t

Two flags work together:

- `-i` (`--interactive`) keeps the container's standard input open, so what you type reaches it.
- `-t` (`--tty`) gives it a terminal, which brings a prompt, line editing and hidden password input.

Together, `-it`, they give you a shell in a new container:

```console
$ docker run -it --name shell-box alpine sh
/ # cat /etc/alpine-release
3.22.1
/ # echo hi > /root/hi.txt
/ # exit
$ docker ps -a --filter name=shell-box --format '{{.Names}}: {{.Status}}'
shell-box: Exited (0) 4 seconds ago
```

The shell **is** the container's main process. When you type `exit`, the shell ends, so the container stops. It is kept, in the `exited` state, with your file still in its writable layer.

To leave a `-it` container **running**, detach with `Ctrl-p` then `Ctrl-q`. Docker gives your prompt back without a word. `docker attach NAME` reconnects you, and detaching from `attach` prints `read escape sequence`.

```console
$ docker run -it --name keep-going alpine sh
/ #                        (press Ctrl-p, then Ctrl-q)
$ docker ps --format '{{.Names}}: {{.Status}}'
keep-going: Up 12 seconds
$ docker attach keep-going
/ # exit
```

```note Ctrl-c and PID 1
`Ctrl-c` sends `SIGINT` to the main process. You met the PID 1 rule in the last lesson: a program that has no handler for a signal ignores it. So `Ctrl-c` may not stop something like `sleep`; use `docker stop` from another terminal.
```

```quiz
id: it-shell
question: You want an interactive shell in a new Alpine container. Which command is right?
options:
  - text: "`docker run -d alpine sh`"
    why: "-d detaches; sh with no input exits immediately."
  - text: "`docker run -it alpine sh`"
    correct: true
  - text: "`docker run alpine -it sh`"
    why: Options after the image name are passed to the container as its command.
  - text: "`docker exec -it alpine sh`"
    why: exec needs an existing, running container, not an image.
explain: "`-i` keeps input open and `-t` gives a terminal. Options go before the image name."
```

```quiz
id: exit-shell
question: Inside `docker run -it alpine sh` you type `exit`. What happens to the container?
options:
  - It keeps running in the background
  - text: It stops and stays on disk as an exited container
    correct: true
  - It is removed automatically
  - It restarts
explain: The shell was the main process. When it ends, the container stops, and without `--rm` it is kept.
```

## Throwaway containers: --rm

Stopped containers stay on disk by default. That helps with debugging, but they pile up. `--rm` tells Docker to remove the container, and its anonymous volumes, as soon as it exits:

```sh
docker run --rm alpine echo "gone after exit"
```

- It works for foreground and background (`-d`) containers.
- It cannot be combined with a restart policy: `docker run --rm --restart always …` fails with `conflicting options` and exit code 125.
- When the container is removed, its logs go with it.

```quiz
id: what-rm-does
question: What does `--rm` do?
options:
  - text: Removes the image after the container exits
    why: Images are never touched by --rm.
  - text: Removes the container, and its anonymous volumes, when it exits
    correct: true
  - Removes all stopped containers
  - Prevents the container from writing files
explain: "`--rm` cleans up that one container when it exits."
```

```quiz
id: detach-keys
question: How do you leave a `-it` container without stopping it?
options:
  - "`Ctrl-c`"
  - Type `exit`
  - text: Press `Ctrl-p`, then `Ctrl-q`
    correct: true
  - Close the terminal
explain: "`Ctrl-p Ctrl-q` is the default detach sequence for containers started with `-i` and `-t`."
```

```mistakes
- **Using only `-t`** (you get a prompt but your typing never arrives) **or only `-i`** (input works but there is no prompt).
- **Typing `exit` and expecting the container to keep running.** Detach with `Ctrl-p Ctrl-q` instead.
- **Reusing a name without removing the old container.** A `docker run` that fails after creating the container, for example on a port clash, can also leave a `Created` container holding the name.
- **Adding `--rm` while debugging a crash.** The container and its logs vanish the moment it exits.
```

## Practice

The interactive task needs your keyboard in the terminal. Click into it first.

```task
id: shell-box
title: An interactive shell
goal: Start an interactive `sh` shell in a new `alpine` container named `shell-box`. Inside it, create the file `/root/hi.txt` with any content, then type `exit`.
hints:
  - "`docker run -it --name shell-box alpine sh`"
  - "`echo hi > /root/hi.txt` creates the file."
checks:
  - name: shell-box ran interactively and has exited
    run: docker inspect -f '{{.State.Status}} {{.Config.Tty}} {{.Config.OpenStdin}}' shell-box
    expect: exited true true
  - name: The file is in its writable layer
    run: docker diff shell-box | grep -x 'A /root/hi.txt'
    expect: A /root/hi.txt
solution: |
  docker run -it --name shell-box alpine sh
  # then, inside the container:
  echo hi > /root/hi.txt
  exit
```

```task
id: throwaway
title: A throwaway container
goal: Run `alpine` with the command `echo "gone after exit"` in a container named `throwaway` that removes itself when it exits.
checks:
  - name: throwaway ran and was destroyed on exit
    run: docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=throwaway --filter event=destroy --format '{{.Action}}' | head -1
    expect: destroy
  - name: Nothing is left of it
    run: docker container inspect throwaway >/dev/null 2>&1 || echo gone
    expect: gone
solution: docker run --rm --name throwaway alpine echo "gone after exit"
```

```task
id: rename
title: Rename a running container
goal: Run `nginx:alpine` in the background as `tmp-name`, then rename it to `proper-name` without stopping it.
checks:
  - name: proper-name exists and is still running
    run: docker inspect -f '{{.Name}} {{.State.Running}}' proper-name
    expect: /proper-name true
  - name: The old name is free again
    run: docker container inspect tmp-name >/dev/null 2>&1 || echo free
    expect: free
solution: |
  docker run -d --name tmp-name nginx:alpine
  docker rename tmp-name proper-name
```
