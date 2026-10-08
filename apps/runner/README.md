# switchyard-runner

Runs [Switchyard](https://switchyard-gentleduck.vercel.app)'s lesson sandboxes on your own
Docker and pairs them with the course in your browser.

Nothing you do in a lesson runs on anyone else's machine. The runner starts containers with
your Docker, listens on `127.0.0.1` only, and answers the page that knows the pairing code it
prints. Stopping it removes the sandbox.

## Use

You need [Bun](https://bun.sh) 1.3 or newer and a running Docker.

```sh
bunx switchyard-runner --origin https://switchyard-gentleduck.vercel.app
```

It prints a pairing link and a code. Open the link, or paste the code into the course's
Sandbox page, and the terminal there is a shell in the sandbox.

Running the course locally instead? `bunx switchyard-runner` on its own — `localhost` is
always accepted, so no `--origin` is needed.

## Options

| | |
| --- | --- |
| `--port <n>` | port on `127.0.0.1` (default 4839) |
| `--origin <url>` | also accept the app from this origin, repeatable |
| `--app-url <url>` | app address used in the pairing link (default: the `--origin`, if exactly one is given, else `http://localhost:5173`) |
| `--memory <MiB>` | memory per sandbox node (default: the profile's) |
| `--cpus <n>` | CPUs per sandbox node (default: the profile's) |
| `--ports <list>` | node 1 ports published on `127.0.0.1`, e.g. `8080-8089,9090` |
| `--idle <minutes>` | remove the sandbox after this long with no app connected (default 60, 0 = never) |
| `--new-token` | forget the saved pairing code and make a new one |
| `-v`, `--version` | print the version and exit |

`SWITCHYARD_HUB_USERNAME` and `SWITCHYARD_HUB_TOKEN` give the sandbox's image cache a Docker
Hub account, which raises the pull limit above the anonymous one.

## What it starts

A sandbox is one or more Alpine containers, each running its own Docker daemon, built from a
profile in `sandboxes/` that ships inside this package. Every node has its own filesystem and
network, so nothing a lesson does touches your own containers, images or files.

MIT licensed. Source: [wildduck2/switchyard](https://github.com/wildduck2/switchyard).
