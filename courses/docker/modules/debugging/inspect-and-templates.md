---
id: inspect-and-templates
title: Inspect and Go templates
summary: "`docker inspect` knows everything about a container, an image, a network or a volume, as a wall of JSON. Go templates cut it down to exactly the fact you need, and the same templates format `docker ps` and friends for scripts. Learn the template functions that matter, and how filters combine."
minutes: 16
objectives:
  - Inspect any object, and choose the object type with `--type`
  - Extract fields with `-f`, and use `json`, `index`, `range`, `join`, `slice` and `upper`
  - Format `docker ps` output with placeholders and `table`, or as JSON lines
  - Combine `--filter` options correctly
sources:
  - title: Format command and log output
    url: https://docs.docker.com/engine/cli/formatting/
  - title: docker inspect
    url: https://docs.docker.com/reference/cli/docker/inspect/
  - title: Filter commands
    url: https://docs.docker.com/engine/cli/filter/
resources:
  - title: "docker container ls: formatting"
    url: https://docs.docker.com/reference/cli/docker/container/ls/#format
    kind: reference
    note: "Every placeholder docker ps understands, such as .Names, .Status, .Ports and .Label."
  - title: "docker container ls: filtering"
    url: https://docs.docker.com/reference/cli/docker/container/ls/#filter
    kind: reference
    note: "status, label, ancestor, network, volume, health and the rest."
  - title: "Go text/template"
    url: https://pkg.go.dev/text/template
    kind: reference
    note: "The template language itself: pipelines, variables, range, if and the built-in functions."
  - title: "jq manual"
    url: https://jqlang.org/manual/
    kind: reference
    note: "When a template gets awkward, pipe --format json into jq instead."
---

## Everything about an object

```sh
docker inspect probe                     # a container
docker inspect nginx:alpine              # an image
docker inspect appnet                    # a network
docker inspect --type volume appdata     # say which kind, when names clash
```

The output is JSON: container state, configuration, mounts, networks, and more. It is complete and far too long to read. `-f` (or `--format`) applies a **Go template** to it.

## Templates

`{{.Field.SubField}}` walks into the JSON. Everything outside `{{ }}` is printed as is:

```console
$ docker run -d --name probe -p 8120:80 -e MODE=test -l tier=web nginx:alpine
$ docker inspect -f '{{.Name}} {{.State.Status}} {{.Config.Image}}' probe
/probe running nginx:alpine
```

Container names in `.Name` start with a `/`, for historical reasons.

| Template | Result |
| --- | --- |
| `{{json .Config.Env}}` | the value as JSON: `["MODE=test","PATH=..."]` |
| `{{range .Config.Env}}{{println .}}{{end}}` | one entry per line |
| `{{index .Config.Labels "tier"}}` | a map key, needed when keys contain dots or dashes |
| `{{join .Config.Cmd " "}}` | a list joined into one string: `nginx -g daemon off;` |
| `{{slice .Id 0 12}}` | part of a string: the short ID |
| `{{upper .State.Status}}` | `RUNNING`; also `lower` and `title` |
| `{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}` | keys of a map |

Map keys can hold anything, which is why `index` exists: `{{.Config.Labels.com.example.tier}}` cannot work, `{{index .Config.Labels "com.example.tier"}}` does.

```quiz
id: index-why
question: Why write `{{index .Config.Labels "com.docker.compose.service"}}` instead of `{{.Config.Labels.com.docker.compose.service}}`?
options:
  - index is faster
  - text: The key contains dots, which the dotted form would read as nested fields
    correct: true
  - Labels are lists
  - The dotted form only works for images
explain: index looks a key up literally.
```

## Formatting lists

Commands that list things take `--format` too, with their own placeholders:

```console
$ docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
NAMES     STATUS          PORTS
probe     Up 1 second     0.0.0.0:8120->80/tcp, [::]:8120->80/tcp
$ docker ps --format '{{.Names}} {{.Label "tier"}}'
probe web
$ docker ps --format json | jq -r .Names
probe
```

- `table` adds column headers and aligns with `\t`.
- `{{.Label "tier"}}` reads one label.
- `--format json` prints one JSON object per line, ready for `jq`.

## Filters

`--filter` (or `-f` for `ps`, careful: it is not `--format`) narrows the list on the daemon's side:

```sh
docker ps -a --filter status=exited --filter status=created   # exited OR created
docker ps --filter label=tier=web --filter status=running     # tier=web AND running
```

Filters with the **same key** are combined with OR, filters with **different keys** with AND. Useful keys: `status`, `name` (a substring or regular expression), `label`, `ancestor` (image), `network`, `volume`, `health`, `exited=137`.

```quiz
id: filter-logic
question: What does `docker ps --filter label=team=a --filter label=team=b --filter status=running` list?
options:
  - Containers with both labels
  - text: Running containers labeled team=a or team=b
    correct: true
  - Every running container
  - Nothing, the filters conflict
explain: Same key, OR. Different keys, AND.
```

```command
id: inspect-cmd
question: Print only the health status of the container `api` using a Go template.
accept:
  - docker inspect -f '{{.State.Health.Status}}' api
  - docker inspect --format '{{.State.Health.Status}}' api
  - docker container inspect -f '{{.State.Health.Status}}' api
  - docker inspect -f "{{.State.Health.Status}}" api
pattern: '^docker (container )?inspect (-f|--format)[ =](''|")\{\{ ?\.State\.Health\.Status ?\}\}(''|") api$'
```

```mistakes
- **Parsing the default `docker ps` table with `awk`.** Columns shift. Use `--format`.
- **Dotted access to keys with dots or dashes.** Use `index`.
- **Confusing `docker ps -f` (filter) with `-f` of inspect (format).**
- **Expecting two different filter keys to mean OR.**
```

## Practice

```task
id: web-report
title: A report of labeled containers
goal: |
  Run two `nginx:alpine` containers in the background labeled `tier=web`, named `web-a` and `web-b`, published on host ports **8122** and **8123**, and one `busybox` container `batch` (`sleep 1d`) labeled `tier=jobs`. Then write the **names and ports** of the running `tier=web` containers, one per line as `NAME PORTS`, sorted by name, into `/root/lab/m09/web.txt`.
hints:
  - "`docker ps --filter label=tier=web --format '{{.Names}} {{.Ports}}' | sort`"
checks:
  - name: web.txt lists exactly web-a and web-b with their ports
    run: sed -E 's/, \[::\]:[0-9]+->80\/tcp//' /root/lab/m09/web.txt
    expect: |-
      web-a 0.0.0.0:8122->80/tcp
      web-b 0.0.0.0:8123->80/tcp
  - name: batch is running with tier=jobs
    run: docker ps --filter label=tier=jobs --format '{{.Names}}'
    expect: batch
solution: |
  mkdir -p /root/lab/m09
  docker run -d --name web-a -l tier=web -p 8122:80 nginx:alpine
  docker run -d --name web-b -l tier=web -p 8123:80 nginx:alpine
  docker run -d --name batch -l tier=jobs busybox sleep 1d
  docker ps --filter label=tier=web --format '{{.Names}} {{.Ports}}' | sort > /root/lab/m09/web.txt
```

```exercise
id: describe
title: Describe a container in one line
prompt: |
  Write `describe.sh NAME`, printing `NAME STATUS IMAGE` for the container given as the first argument, without the leading `/` of `.Name`. For a stopped container the status is `exited`. For a container that does not exist, print `NAME missing` and exit with code 1.

  The checker runs it against a running nginx, a stopped busybox and a name that does not exist.
file: /root/lab/m09/describe.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: describe.sh NAME
lint:
  - name: Uses docker inspect with a template
    match: 'docker (container )?inspect (-f|--format)'
before: |
  docker rm -f probe-run probe-stop >/dev/null 2>&1
  docker run -d --name probe-run nginx:alpine >/dev/null
  docker create --name probe-stop busybox true >/dev/null && docker start -a probe-stop >/dev/null
checks:
  - name: A running container
    run: sh /root/lab/m09/describe.sh probe-run
    expect: probe-run running nginx:alpine
  - name: A stopped container
    run: sh /root/lab/m09/describe.sh probe-stop
    expect: probe-stop exited busybox
  - name: A missing container, exit code 1
    run: sh /root/lab/m09/describe.sh nosuch; echo "exit $?"
    expect: |-
      nosuch missing
      exit 1
solution: |
  #!/bin/sh
  # usage: describe.sh NAME
  out=$(docker inspect -f '{{slice .Name 1}} {{.State.Status}} {{.Config.Image}}' "$1" 2>/dev/null) || { echo "$1 missing"; exit 1; }
  echo "$out"
```
