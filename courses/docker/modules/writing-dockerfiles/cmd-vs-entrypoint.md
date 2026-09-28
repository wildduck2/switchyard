---
id: cmd-vs-entrypoint
title: CMD vs ENTRYPOINT
summary: [[configuring-containers]] overrode an image's command and entrypoint from the outside. Now write them yourself. Learn how the two combine, why exec form is almost always right, and how to build an image that behaves like a command-line tool with sensible defaults.
minutes: 14
objectives:
  - Write `CMD` and `ENTRYPOINT` in exec form and predict the command they produce together
  - Explain why shell form breaks arguments and signals
  - Build an image that works like a command with overridable default arguments
  - Use the `exec "$@"` pattern in entrypoint scripts
sources:
  - title: "Dockerfile reference: understand how CMD and ENTRYPOINT interact"
    url: https://docs.docker.com/reference/dockerfile/#understand-how-cmd-and-entrypoint-interact
  - title: "Dockerfile reference: ENTRYPOINT"
    url: https://docs.docker.com/reference/dockerfile/#entrypoint
  - title: "Dockerfile reference: CMD"
    url: https://docs.docker.com/reference/dockerfile/#cmd
  - title: JSONArgsRecommended
    url: https://docs.docker.com/reference/build-checks/json-args-recommended/
resources:
  - title: "Why Your Dockerized Application Isn't Receiving Signals"
    url: https://hynek.me/articles/docker-signals/
    kind: article
    note: "The shell-form signal problem in depth, with fixes for entrypoint scripts."
  - title: "tini"
    url: https://github.com/krallin/tini
    kind: tool
    note: "A tiny init for containers that forwards signals and reaps zombies. docker run --init uses it."
  - title: "Best practices: ENTRYPOINT"
    url: https://docs.docker.com/build/building/best-practices/#entrypoint
    kind: docs
    note: "Docker's guidance on using ENTRYPOINT for the main command and a helper script for setup."
---

## Two instructions, one command

A container starts one process. Its argument list is `ENTRYPOINT` followed by `CMD`, just as you saw from the outside in [[configuring-containers]]:

- `ENTRYPOINT` is the part that stays: the program the image **is**.
- `CMD` is the part that is easy to replace: default arguments, which anything after the image name in `docker run` overrides.

```dockerfile
FROM alpine:3.22
ENTRYPOINT ["echo", "greeting:"]
CMD ["world"]
```

```console
$ docker build -t greeter:1.0 .
$ docker run --rm greeter:1.0
greeting: world
$ docker run --rm greeter:1.0 docker
greeting: docker
$ docker run --rm --entrypoint echo greeter:1.0 replaced
replaced
```

Without an `ENTRYPOINT`, `CMD` is the whole command, which is what most images do: `CMD ["nginx", "-g", "daemon off;"]`.

```diagram entrypoint-and-cmd
The same rules as in [[configuring-containers]], now set by your Dockerfile.
```

## Exec form and shell form

Both instructions accept two forms, and the choice matters far more here than for `RUN`:

| Form | Written as | What Docker starts |
| --- | --- | --- |
| **exec** | `CMD ["python", "app.py"]` | `python app.py` directly, as PID 1 |
| **shell** | `CMD python app.py` | `/bin/sh -c "python app.py"`, with the shell as PID 1 |

Shell form has two problems:

- **Signals.** `docker stop` sends SIGTERM to PID 1. In shell form that is the shell, which does not pass it on to your app. The app never shuts down cleanly and gets killed after the 10 second timeout.
- **Arguments.** A shell-form `ENTRYPOINT` ignores `CMD` and anything you pass to `docker run`, because everything is folded into one `sh -c` string.

The full table, from the Dockerfile reference:

| | No ENTRYPOINT | `ENTRYPOINT exec_entry p1` | `ENTRYPOINT ["exec_entry", "p1"]` |
| --- | --- | --- | --- |
| **No CMD** | error | `/bin/sh -c exec_entry p1` | `exec_entry p1` |
| **`CMD ["exec_cmd", "p1"]`** | `exec_cmd p1` | `/bin/sh -c exec_entry p1` | `exec_entry p1 exec_cmd p1` |
| **`CMD exec_cmd p1`** | `/bin/sh -c exec_cmd p1` | `/bin/sh -c exec_entry p1` | `exec_entry p1 /bin/sh -c exec_cmd p1` |

Use exec form for both, and the result is always "entrypoint followed by arguments". Docker's build checks warn about shell form with the `JSONArgsRecommended` rule.

```warning Exec form does not expand variables
`CMD ["echo", "$HOME"]` prints the text `$HOME`, because no shell runs. If you need a shell, say so explicitly: `CMD ["sh", "-c", "echo $HOME"]`, and make the shell `exec` the final program so it still receives signals.
```

```quiz
id: shell-entry
question: "A Dockerfile has `ENTRYPOINT python app.py` (shell form). What does `docker run myimg --debug` run?"
options:
  - "`python app.py --debug`"
  - text: "`/bin/sh -c \"python app.py\"`, and `--debug` is ignored"
    correct: true
  - "`--debug`"
  - "`python --debug`"
explain: A shell-form ENTRYPOINT ignores CMD and run arguments. Exec form, `ENTRYPOINT [\"python\", \"app.py\"]`, would pass `--debug` along.
```

```quiz
id: sigterm-shell
question: "Why can `docker stop` take the full 10 seconds for an image with `CMD node server.js`?"
options:
  - Node.js always ignores signals
  - text: The shell is PID 1 and does not forward SIGTERM to node
    correct: true
  - Docker waits 10 seconds for every container
  - Shell form disables `docker stop`
explain: Shell form wraps the command in `/bin/sh -c`. Use exec form so node itself is PID 1 and receives SIGTERM.
```

## Entrypoint scripts

Real images often need setup before the main program starts: create a config from environment variables, wait for a database, fix permissions. The common pattern is a small script as `ENTRYPOINT` that ends with `exec "$@"`:

```sh
#!/bin/sh
set -e
# setup work goes here, for example:
echo "starting with APP_ENV=${APP_ENV:-dev}"
exec "$@"
```

```dockerfile
COPY --chmod=755 docker-entrypoint.sh /usr/local/bin/
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
```

`exec "$@"` replaces the script with whatever `CMD`, or the user, supplied. The main program becomes PID 1 and gets signals directly, and `docker run image sh` still gives you a shell after the setup ran. That is exactly how `nginx:alpine` and `redis:alpine` are built.

One more rule: setting `ENTRYPOINT` in your Dockerfile **resets the `CMD` inherited from the base image**. If you want default arguments, set `CMD` again after it.

```command
id: exec-args
question: Write the exec-form CMD that makes a container run `python -m http.server 8000`.
accept:
  - CMD ["python", "-m", "http.server", "8000"]
  - CMD ["python","-m","http.server","8000"]
pattern: '^CMD \[ ?"python", ?"-m", ?"http\.server", ?"8000" ?\]$'
```

```mistakes
- **Shell form for `CMD` or `ENTRYPOINT`.** Signals and arguments break. Use exec form.
- **Single quotes in exec form.** It must be JSON, with double quotes.
- **Entrypoint scripts without `exec`.** The script stays PID 1 and swallows signals.
- **Expecting `$VARS` to expand in exec form.** Use `["sh", "-c", "…"]` when you need a shell.
- **Setting `ENTRYPOINT` and losing the base image's `CMD`.** Set `CMD` again.
```

## Practice

```task
id: greeter
title: A command with a default argument
goal: |
  In `/root/lab/m04/greeter`, write a Dockerfile based on `alpine:3.22` whose entrypoint is `echo greeting:` and whose default argument is `world`, both in exec form. Build it as `greeter:1.0`, then try `docker run --rm greeter:1.0`, `docker run --rm greeter:1.0 docker` and `docker run --rm --entrypoint echo greeter:1.0 replaced`.
checks:
  - name: Default, replaced argument and replaced entrypoint all behave
    run: docker run --rm greeter:1.0; docker run --rm greeter:1.0 docker; docker run --rm --entrypoint echo greeter:1.0 replaced
    match: 'greeting: world\ngreeting: docker\nreplaced'
  - name: Both are in exec form
    run: docker image inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' greeter:1.0
    expect: '["echo","greeting:"] ["world"]'
solution: |
  mkdir -p /root/lab/m04/greeter && cd /root/lab/m04/greeter
  printf 'FROM alpine:3.22\nENTRYPOINT ["echo", "greeting:"]\nCMD ["world"]\n' > Dockerfile
  docker build -t greeter:1.0 .
  cd /root
```

```exercise
id: counter-tool
title: Package a tool
prompt: |
  Write a Dockerfile based on `busybox` that turns `seq` into a tool: by default it prints the numbers 1 to 3, one per line. Arguments given to `docker run` must replace the default, so `docker run IMAGE 5` prints 1 to 5 and `docker run IMAGE 2 4` prints 2 to 4.
file: /root/lab/m04/counter/Dockerfile
lang: dockerfile
starter: |
  FROM busybox
lint:
  - name: ENTRYPOINT in exec form
    match: '^ENTRYPOINT \['
  - name: CMD in exec form
    match: '^CMD \['
checks:
  - name: The image builds
    run: cd /root/lab/m04/counter && docker build -q -t counter:check . >/dev/null && echo built
    expect: built
  - name: By default it counts to 3
    run: docker run --rm counter:check | tr '\n' ' '
    expect: 1 2 3
  - name: Arguments replace the default
    run: echo "$(docker run --rm counter:check 5 | tr '\n' ' ')| $(docker run --rm counter:check 2 4 | tr '\n' ' ')"
    expect: 1 2 3 4 5 | 2 3 4
solution: |
  FROM busybox
  ENTRYPOINT ["seq"]
  CMD ["3"]
```
