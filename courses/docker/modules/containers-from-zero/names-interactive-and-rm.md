---
id: names-interactive-and-rm
title: Names, interactive shells, and --rm
summary: "Names from the daemon and from you, checked against the pattern in its source, renamed and written to a cid file. Then -i and -t taken apart byte by byte, a real interactive session, detaching and attaching, what Ctrl-C really does to PID 1, and --rm with its volumes and its limits."
minutes: 32
objectives:
  - Name containers correctly, read the name errors, rename them, and write a container's ID to a file
  - Explain what -i and -t each do, open an interactive shell with -it, and leave it without stopping the container
  - Predict what Ctrl-C does to a container, with and without -t and --init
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

"You can identify a container in three ways" (from the docs, *Running containers*): the long ID, the short ID, and a **name**. "The daemon generates a random string name for containers automatically. You can also define a custom name using the `--name` flag."

### Names Docker makes up

```console runnable
$ docker run -d alpine sleep 300; docker run -d alpine sleep 300; docker ps --format '{{.ID}} {{.Names}}'
e7817084b23132d439be3dcbf764c41cf307bd3aeff7508feeeb77b6e15526ac
2491fc9d0663b6fcd4506b4a05f79fc0751f54c829077a241a359f14192401a5
2491fc9d0663 bold_sammet
e7817084b231 agitated_khayyam
```

Two containers without `--name`: `bold_sammet` and `agitated_khayyam`. A generated name is two words joined by `_`: an adjective, then a surname (Fermi, Leavitt and Khayyam have turned up in this course's runs). The daemon tries six generated names, and if all six are taken, falls back to the short ID (from the source, `daemon/names.go`):

```go
func (daemon *Daemon) generateAndReserveName(id, image string) (string, error) {
	var name string
	for i := range 6 {
		var err error
		name, err = daemon.generateContainerName(context.TODO(), &containernamegeneratorv0.GenerateContainerNameRequest{
			Retry:       int64(i),
			ContainerID: id,
			Image:       image,
		})
		if err != nil {
			return "", err
		}
		if name[0] != '/' {
			name = "/" + name
		}

		if err := daemon.containersReplica.ReserveName(name, id); err != nil {
			if cerrdefs.IsConflict(err) {
				continue
			}
			return "", err
		}
		return name, nil
	}

	name = "/" + stringid.TruncateID(id)
	if err := daemon.containersReplica.ReserveName(name, id); err != nil {
		return "", err
	}
	return name, nil
```

### Names you choose

The daemon checks every name you give against one pattern (from the source, `daemon/names/names.go`):

```go
// RestrictedNameChars collects the characters allowed to represent a name, normally used to validate container and volume names.
const RestrictedNameChars = `[a-zA-Z0-9][a-zA-Z0-9_.-]`

// RestrictedNamePattern is a regular expression to validate names against the collection of restricted characters.
var RestrictedNamePattern = lazyregexp.New(`^` + RestrictedNameChars + `+$`)
```

`^` and `$` anchor it to the whole name: one letter or digit first, then **one or more** (`+`) letters, digits, `_`, `.` or `-`. So a name has at least two characters. The check, in `reserveName` (`daemon/names.go`):

```go
func (daemon *Daemon) reserveName(id, name string) (string, error) {
	if !validContainerNamePattern.MatchString(strings.TrimPrefix(name, "/")) {
		return "", errdefs.InvalidParameter(errors.Errorf("Invalid container name (%s), only %s are allowed", name, validContainerNameChars))
	}
	if name[0] != '/' {
		name = "/" + name
	}
```

The name is stored with a `/` in front, which is why `docker inspect` showed `/practical_leavitt` in lesson 2. Three names that fail:

```console runnable
$ docker run --name "my web" alpine true; echo "exit $?"
docker: Error response from daemon: Invalid container name (my web), only [a-zA-Z0-9][a-zA-Z0-9_.-] are allowed

Run 'docker run --help' for more information
exit 125
```

A space: `Invalid container name (my web), only [a-zA-Z0-9][a-zA-Z0-9_.-] are allowed`, exit 125.

```console runnable
$ docker run --name w alpine true; echo "exit $?"
docker: Error response from daemon: Invalid container name (w), only [a-zA-Z0-9][a-zA-Z0-9_.-] are allowed

Run 'docker run --help' for more information
exit 125
```

One character: the same error, though the message seems to allow it. The message prints `RestrictedNameChars`, without the `+` of the pattern.

```console runnable
$ docker run --name=-web alpine true; echo "exit $?"
docker: Error response from daemon: Invalid container name (-web), only [a-zA-Z0-9][a-zA-Z0-9_.-] are allowed

Run 'docker run --help' for more information
exit 125
```

A `-` first: refused. (`--name=-web`, with `=`, hands `-web` to Docker as the value.)

```console runnable
$ docker run --name web.1_a-B alpine true; docker ps -a -l --format '{{.Names}}'
web.1_a-B
```

Everything allowed at once: `.`, `_`, `-`, digits and capitals.

### One name, one container

```console runnable
$ docker run -d --name web nginx:alpine; docker run -d --name web nginx:alpine; echo "exit $?"
603605e6f6321b0e5627aefc71746476affc0ab989ee75f3e8e04e88b0020c4e
docker: Error response from daemon: Conflict. The container name "/web" is already in use by container "603605e6f6321b0e5627aefc71746476affc0ab989ee75f3e8e04e88b0020c4e". You have to remove (or rename) that container to be able to reuse that name.

Run 'docker run --help' for more information
exit 125
```

The second `docker run --name web`: `Conflict. The container name "/web" is already in use by container "603605e6…". You have to remove (or rename) that container to be able to reuse that name.`, exit 125, and no second container. The name belongs to the container until the container is removed, running or not.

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

### Renaming

```console runnable
$ docker rename web site; docker ps --filter name=site --format '{{.Names}} {{.Status}}'
site Up Less than a second
```

`docker rename OLD NEW` renames a container, running or not: `site` is still `Up`. Nothing about the container changes but its name.

```console runnable
$ docker rename site site; echo "exit $?"; docker rename site web.1_a-B; echo "exit $?"; docker rename nothing-here x2; echo "exit $?"
failed to rename container: Error response from daemon: Renaming a container with the same name as its current name
exit 1
failed to rename container: Error response from daemon: Error when allocating new name: Conflict. The container name "/web.1_a-B" is already in use by container "d0a06743de5d4179a6665ccf7d022f004c30a7db5ff2cce75e9eab207e1bb876". You have to remove (or rename) that container to be able to reuse that name.
exit 1
failed to rename container: Error response from daemon: No such container: nothing-here
exit 1
```

Three ways it fails, each exit 1: the same name (`Renaming a container with the same name as its current name`), a name in use (`Error when allocating new name: Conflict…`), a container that doesn't exist (`No such container: nothing-here`).

### A name is not a host name

```console runnable
$ docker run --name named alpine hostname; docker inspect -f '{{.Name}} {{.Config.Hostname}} {{.Id}}' named | cut -c1-40
9fe69f2a1720
/named 9fe69f2a1720 9fe69f2a17200728c0c7
```

`hostname` inside the container prints `9fe69f2a1720`, its short ID, not `named`. `Config.Hostname` is the first 12 characters of the ID. `--hostname` sets it ([[configuring-containers]]), and on a user-defined network, other containers find this one by its name through Docker's DNS ([[networking]]).

### Writing the ID to a file

"To help with automation, you can have Docker write the container ID out to a file of your choosing ... If the file exists already, Docker returns an error" (from the docs, *docker container run*).

```console runnable
$ mkdir -p /home/learner/lab/m05; docker run -d --cidfile /home/learner/lab/m05/app.cid alpine sleep 300 >/dev/null; cat /home/learner/lab/m05/app.cid; echo; docker run -d --cidfile /home/learner/lab/m05/app.cid alpine sleep 300; echo "exit $?"
c668a4b420de73396e10133a2bf4647383bc81a0d857d695af605300d9c975a0
docker: container ID file found, make sure the other container isn't running or delete /home/learner/lab/m05/app.cid

Run 'docker run --help' for more information
exit 125
```

`--cidfile` wrote the full ID, with no newline at the end (hence the `echo`). The second run, with the same file: `container ID file found, make sure the other container isn't running or delete ~/lab/m05/app.cid`, exit 125.

## Interactive containers: -i and -t

Two flags, two separate things:

- **`-i`** (`--interactive`): "keeps the container's `STDIN` open, and lets you send input to the container through standard input" (from the docs).
- **`-t`** (`--tty`): "attaches a pseudo-TTY to the container, connecting your terminal to the I/O streams of the container" (from the docs). A pseudo-TTY is the kernel's stand-in for a terminal: programs on it behave as if a person is typing.

### -i: input

```console runnable
$ echo 'echo hello from stdin' | docker run alpine sh; echo "exit $?"; echo 'echo hello from stdin' | docker run -i alpine sh; echo "exit $?"
exit 0
hello from stdin
exit 0
```

Without `-i`, the piped text never reaches the container. `sh` reads no commands, sees the end of its input and exits 0, silent. With `-i`, `sh` reads `echo hello from stdin` and runs it.

"Using the `-i` flag on its own allows for composition, such as piping input to containers" (from the docs):

```console runnable
$ docker run --rm -i busybox echo "foo bar baz" | docker run --rm -i busybox awk '{ print $2 }' | docker run --rm -i busybox rev
rab
```

Three containers in a pipeline, like three programs: `echo` prints `foo bar baz`, `awk` keeps the second word, `rev` reverses it: `rab`. (`--rm` removes each container when it ends; it comes later in this lesson.)

### -t: a terminal

```console runnable
$ docker run alpine tty; echo "exit $?"; docker run -t alpine tty
not a tty
exit 1
/dev/pts/0
```

`tty` prints the terminal its input is connected to. Without `-t`: `not a tty`, exit 1. With `-t`: `/dev/pts/0`, the first pseudo-terminal in the container.

A terminal changes the output too:

```console runnable
$ docker run -t alpine echo hi | od -c; docker run alpine echo hi | od -c
0000000   h   i  \r  \n
0000004
0000000   h   i  \n
0000003
```

`od -c` prints every byte. With `-t`, `hi` ends in `\r \n`: the terminal turns every newline into carriage return plus newline, as terminals do. Without it, just `\n`. Output from a `-t` container isn't byte-for-byte what the program wrote.

```console runnable
$ docker run -t alpine sh -c 'echo out; echo err >&2' 2>/dev/null; echo ---; docker run alpine sh -c 'echo out; echo err >&2' 2>/dev/null
out
err
---
out
```

With `-t`, the program's output and errors go through one terminal, so they reach you as **one** stream: `2>/dev/null` can't separate them, and `err` shows. Without `-t`, Docker keeps the two streams apart, and `err` goes to `/dev/null`. Scripts that read a container's output should not use `-t`.

```console runnable
$ docker run -it alpine true < /dev/null; echo "exit $?"
cannot attach stdin to a TTY-enabled container because stdin is not a terminal
exit 1
```

`-it` needs your input to be a terminal: with input from `/dev/null`, the CLI refuses: `cannot attach stdin to a TTY-enabled container because stdin is not a terminal`, exit 1. In a script or a pipe, use `-i` alone.

```quiz
id: tty-merges
question: "A script runs `docker run -t myimage report > out.txt 2> err.txt`. What ends up in `err.txt`?"
options:
  - The program's error messages
  - text: Nothing from the program; with a TTY, its errors arrive mixed into `out.txt`
    correct: true
  - Only Docker's own errors
  - "`\\r` characters"
explain: A pseudo-terminal has one output stream. Without `-t`, Docker keeps stdout and stderr apart.
```

### Both: an interactive shell

"The `-i` flag is most often used together with the `--tty` flag to bind the I/O streams of the container to a pseudo terminal, creating an interactive terminal session for the container" (from the docs). Here is a session, typed into a terminal:

```console runnable
$ docker run -it --name shell alpine sh
/ # cat /etc/alpine-release
3.24.2
/ # echo my pid is $$; ps
my pid is 1
PID   USER     TIME  COMMAND
    1 root      0:00 sh
    8 root      0:00 ps
/ # exit
```

`/ # ` is the shell's prompt: `/` is the current directory, and `#` means root. The shell is PID 1, and `ps` sees only itself and `ps`. `exit` ends the shell, and with it the container:

```console runnable
$ docker inspect -f '{{.State.Status}} {{.State.ExitCode}} tty={{.Config.Tty}} stdin={{.Config.OpenStdin}}' shell
exited 0 tty=true stdin=true
```

`exited 0`, and the configuration records both flags: `Config.Tty` true (`-t`), `Config.OpenStdin` true (`-i`).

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

### Leaving without stopping it

"If the container was run with `-i` and `-t`, you can detach from a container and leave it running using the `CTRL-p CTRL-q` key sequence" (from the docs, *docker container attach*).

```console runnable
$ docker run -it --name det alpine sh
/ # echo before > /f
/ #
$ docker ps --filter name=det --format '{{.Names}} {{.Status}}'
det Up 3 seconds
```

A file is written, then `Ctrl-p` `Ctrl-q`: the client returns and the shell keeps running, `Up 3 seconds`. `docker attach` connects your terminal to it again:

```console runnable
$ docker attach det
/ # cat /f
before
/ # exit
$ docker ps -a --filter name=det --format '{{.Names}} {{.Status}}'
det Exited (0) Less than a second ago
```

The same shell: `cat /f` prints `before`. This time `exit` ends the shell, and the container: `Exited (0)`.

```console runnable
$ docker run -it --detach-keys ctrl-x --name dk alpine sh
/ #
$ docker ps --filter name=dk --format '{{.Names}} {{.Status}}'
dk Up 2 seconds
```

`--detach-keys` changes the sequence, here to one key, `Ctrl-x`. The docs list what's allowed: a single letter, or `ctrl-` with `a-z`, `@`, `[`, `\\`, `_` or `^`. `docker attach` takes the same flag.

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

### Ctrl-C and PID 1

The attach docs say: "To stop a container, use `CTRL-c`. This key sequence sends `SIGKILL` to the container. If `--sig-proxy` is true (the default), `CTRL-c` sends a `SIGINT` to the container." And then: "A process running as PID 1 inside a container is treated specially by Linux: it ignores any signal with the default action." Here is what Ctrl-C really does, three ways:

```console runnable
$ docker run -it --name c1 alpine sleep 300
^C
$ docker inspect -f '{{.State.Status}}' c1
running
```

With `-it`, the client passes `Ctrl-C` into the container as a keystroke (`^C` is its echo). The container's terminal turns it into `SIGINT` for `sleep`, which is PID 1 and has no handler: ignored. The container is still `running`, 300 seconds to go.

```console runnable
$ docker run -it --init --name c2 alpine sleep 300
^C
$ docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' c2
exited 130
```

With `--init`, `sleep` isn't PID 1 any more. `SIGINT` kills it, and `docker-init` exits with its code: **130**, 128 + 2, the number of `SIGINT`.

```console runnable
$ docker run --name c3 alpine sleep 300
^C^C^C
got 3 SIGTERM/SIGINTs, forcefully exiting
$ docker inspect -f '{{.State.Status}}' c3
running
```

Without `-t`, `Ctrl-C` is a signal to the **client**, which passes it on (`--sig-proxy`): `SIGINT` to `sleep`, ignored again. After three, the client gives up: `got 3 SIGTERM/SIGINTs, forcefully exiting`. The client exits; the container is still `running`. Nothing sent a `SIGKILL`, whatever the docs say.

```quiz
id: ctrl-c-pid1
question: "You run `docker run -it alpine sleep 300` and press Ctrl-C. Nothing happens. Why?"
options:
  - Ctrl-C is disabled with `-t`
  - text: "`sleep` is PID 1 and has no SIGINT handler, so the SIGINT is ignored"
    correct: true
  - Docker sends SIGKILL, which takes 10 seconds
  - The detach keys replaced Ctrl-C
explain: Run it with `--init` and Ctrl-C works, exit code 130. Or use `docker stop` from another terminal.
```

## Throwaway containers: --rm

"By default, a container's file system persists even after the container exits. This makes debugging a lot easier, since you can inspect the container's final state and you retain all your data. If you are running short-term **foreground** processes, these container file systems can start to pile up" (from the docs). `--rm`: "Automatically remove the container and its associated anonymous volumes when it exits."

```console runnable
$ docker run --rm --name gone alpine echo bye; docker ps -a -q --filter name=gone | wc -l
bye
0
```

`bye`, and then nothing is left: `0` containers named `gone`.

```console runnable
$ docker run --rm -v /data alpine true; docker volume ls -q | wc -l; docker run -v /data --name keepvol alpine true; docker volume ls -q | wc -l; docker rm -v keepvol; docker volume ls -q | wc -l
0
1
keepvol
0
```

`-v /data` gives the container an **anonymous volume**, storage with no name ([[storage]]). With `--rm`, the volume goes with the container: `0` volumes. Without `--rm`, it stays after the container exits: `1`. `docker rm -v` removes it with the container, like `--rm` does: `0` again. "Only volumes that are specified without a name are removed" (from the docs): a named volume, `-v mydata:/data`, is kept.

```console runnable
$ docker run -d --rm --name bg alpine sleep 2 >/dev/null; sleep 3; docker ps -a -q --filter name=bg | wc -l; docker run -d --rm --name bg2 alpine sleep 300 >/dev/null; docker stop -t 1 bg2; docker ps -a -q --filter name=bg2 | wc -l
0
bg2
0
```

`--rm` works with `-d` too: the container removes itself when its command ends (`bg`, gone after 2 seconds), or when it's stopped (`bg2`, gone right after `docker stop`).

```console runnable
$ docker run --rm --restart always alpine true; echo "exit $?"; docker run --rm --restart no alpine true; echo "exit $?"
docker: conflicting options: cannot specify both --restart and --rm

Run 'docker run --help' for more information
exit 125
exit 0
```

`--rm` and a restart policy contradict each other: `conflicting options: cannot specify both --restart and --rm`, exit 125. `--restart no`, the default, is fine.

```console runnable
$ docker run --rm --name nope1 alpine nope; echo "exit $?"; docker ps -a -q --filter name=nope1 | wc -l
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "nope": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
0
```

Even a container that failed to start (exit 127, lesson 2) is removed: no `Created` leftover.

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
explain: "`--rm` cleans up that one container when it exits, however it exits."
```

```mistakes
- **Using only `-t`** (you get a prompt but your typing never arrives) **or only `-i`** (input works but there is no prompt).
- **Using `-t` in scripts.** It adds `\r` to every line and mixes errors into the output.
- **Typing `exit` and expecting the container to keep running.** Detach with `Ctrl-p Ctrl-q` instead.
- **Pressing Ctrl-C at a container that ignores it.** A PID 1 with no handler ignores SIGINT; use `--init`, or `docker stop`.
- **Reusing a name without removing the old container.** The name stays taken until the container is removed, even when it has exited.
- **Adding `--rm` while debugging a crash.** The container and its logs vanish the moment it exits.
```

## Practice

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

```task
id: cid-file
title: Hand the ID to a script
goal: |
  Start `alpine` running `sleep 600` in the background, and have Docker write its container ID to `~/lab/m01/app.cid`. Don't give it a name: the file is how a script would find it.
hints:
  - "`--cidfile FILE` writes the ID. It refuses a file that already exists."
  - "Create the folder first with `mkdir -p ~/lab/m01`."
checks:
  - name: The file names a running container
    run: docker inspect -f '{{.State.Running}}' "$(cat /home/learner/lab/m01/app.cid 2>/dev/null)" 2>/dev/null
    expect: "true"
  - name: That container runs sleep 600
    run: docker inspect -f '{{join .Config.Cmd " "}}' "$(cat /home/learner/lab/m01/app.cid 2>/dev/null)" 2>/dev/null
    expect: sleep 600
solution: |
  mkdir -p /home/learner/lab/m01
  rm -f /home/learner/lab/m01/app.cid
  docker run -d --cidfile /home/learner/lab/m01/app.cid alpine sleep 600
```
