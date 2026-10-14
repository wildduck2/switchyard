---
id: logging-drivers
title: Logging drivers and rotation
summary: "By default Docker writes every line a container prints to a JSON file that is never rotated, and a chatty container can fill a disk. This lesson opens the files json-file and local write, rotates and compresses them, adds labels, environment variables and tags to every line, sets defaults for the whole daemon, and reads every error the options can produce."
minutes: 35
objectives:
  - Name the default logging driver, find the log file of a container, and read its JSON lines
  - Rotate and compress logs with json-file and local, and predict how much each keeps
  - Add labels, environment variables and a templated tag to log lines, and read them with `docker logs --details`
  - Set a default driver and options in `daemon.json`, and know which containers they reach
  - Recognize the error each wrong option produces, and when Docker reports it
sources:
  - title: Configure logging drivers
    url: https://docs.docker.com/engine/logging/configure/
  - title: JSON File logging driver
    url: https://docs.docker.com/engine/logging/drivers/json-file/
  - title: Local file logging driver
    url: https://docs.docker.com/engine/logging/drivers/local/
  - title: Customize log driver output
    url: https://docs.docker.com/engine/logging/log_tags/
resources:
  - title: Moby logging drivers source
    url: https://github.com/moby/moby/tree/master/daemon/logger
    kind: tool
    note: "jsonfilelog, local, loginfo.go and loggerutils/log_tag.go: the options, defaults, attributes and tag fields quoted in this lesson."
  - title: "Compose file reference: logging"
    url: https://docs.docker.com/reference/compose-file/services/#logging
    kind: reference
    note: "Driver and options per service, as in this lesson's exercise."
  - title: go-units FromHumanSize
    url: https://pkg.go.dev/github.com/docker/go-units#FromHumanSize
    kind: reference
    note: "How sizes such as 10m, 1KiB and 2g are parsed."
---

## Where logs go

A **logging driver** receives every line a container writes to standard output and standard error, and decides where it goes. Each container has one, chosen when it is created. The daemon's default is `json-file`:

```console runnable
$ docker info --format "{{.LoggingDriver}}"
json-file
$ docker info --format "{{.Plugins.Log}}"
[awslogs fluentd gcplogs gelf journald json-file local splunk syslog]
```

`Plugins.Log` lists the drivers this daemon has, and `docker info` prints the same list on its `Log:` line under the server's `Plugins:`. On Linux there are nine built in, plus `none`, which the list leaves out, and any logging plugin you install. `etwlogs`, the tenth driver of the docs, exists only on Windows.

| Driver | Where lines go | `docker logs` |
| --- | --- | --- |
| `json-file` (default) | JSON lines in a file per container | reads the file |
| `local` | a compact binary file per container, rotated and compressed by default | reads the file |
| `none` | nowhere | fails |
| `syslog`, `journald`, `gelf`, `fluentd`, `awslogs`, `splunk`, `gcplogs` | a log service, local or remote | reads a local copy, the dual logging cache |

The next lesson covers the drivers of the last row. This one covers the files.

```diagram log-flow
```

## json-file: what it writes

This container writes three lines to each stream, then sleeps:

```console runnable
$ docker run -d --name chatty busybox:1.37 sh -c 'i=0; while [ $i -lt 3 ]; do i=$((i+1)); echo "out $i"; echo "err $i" >&2; done; sleep 1d'
df31d91c3c30239b7a8dd1d9c2f11dc4d4716a62fa0beeef46ed4e27f7059d6c
$ docker inspect -f "{{json .HostConfig.LogConfig}}" chatty
{"Type":"json-file","Config":{}}
$ docker inspect -f "{{.LogPath}}" chatty
/var/lib/docker/containers/df31d91c3c30239b7a8dd1d9c2f11dc4d4716a62fa0beeef46ed4e27f7059d6c/df31d91c3c30239b7a8dd1d9c2f11dc4d4716a62fa0beeef46ed4e27f7059d6c-json.log
```

- **`HostConfig.LogConfig`** is the container's logging configuration: `Type` is the driver and `Config` its options, none here.
- **`LogPath`** is the file, `<container ID>-json.log`, in the container's own folder under `/var/lib/docker/containers`. On Docker Desktop, that folder is inside Desktop's virtual machine.

The folder holds the container's configuration next to its log:

```console runnable
$ id=$(docker inspect -f "{{.Id}}" chatty); sudo ls -l /var/lib/docker/containers/$id/ | awk "{print \$1, \$5, \$9}"
total  
drwx------ 4096 checkpoints
-rw------- 3386 config.v2.json
-rw-r----- 455 df31d91c3c30239b7a8dd1d9c2f11dc4d4716a62fa0beeef46ed4e27f7059d6c-json.log
-rw------- 1481 hostconfig.json
-rw-r--r-- 13 hostname
-rw-r--r-- 172 hosts
drwx--x--- 4096 mounts
-rw-r--r-- 306 resolv.conf
-rw-r--r-- 71 resolv.conf.hash
$ cat "$(docker inspect -f "{{.LogPath}}" chatty)"
{"log":"out 1\n","stream":"stdout","time":"2026-09-29T21:05:47.895108632Z"}
{"log":"out 2\n","stream":"stdout","time":"2026-09-29T21:05:47.895197424Z"}
{"log":"out 3\n","stream":"stdout","time":"2026-09-29T21:05:47.89526009Z"}
{"log":"err 1\n","stream":"stderr","time":"2026-09-29T21:05:47.895314757Z"}
{"log":"err 2\n","stream":"stderr","time":"2026-09-29T21:05:47.895319132Z"}
{"log":"err 3\n","stream":"stderr","time":"2026-09-29T21:05:47.895320424Z"}
```

Each line the container printed is one JSON object:

- **`log`** is the text, with its newline.
- **`stream`** is where it came from: `stdout` or `stderr`.
- **`time`** is when Docker received it, in UTC with nanoseconds. Trailing zeros are dropped, which is why the third time has one digit fewer.

The file is only readable by root (`-rw-r-----`), and the docs warn against touching it (from the docs): "These files are designed to be exclusively accessed by the Docker daemon. Interacting with these files with external tools may interfere with Docker's logging system and result in unexpected behavior, and should be avoided." `docker logs` prints the `log` fields, each to the stream it came from:

```console runnable
$ docker logs chatty
out 1
out 2
out 3
err 1
err 2
err 3
$ docker logs chatty 2>/dev/null
out 1
out 2
out 3
```

### Long lines and missing newlines

Docker reads the container's output in pieces of at most 16 KiB. A longer line is stored in several entries, and only the last one ends with a newline. Output that ends without a newline is stored without one:

```console runnable
$ docker run --name long busybox:1.37 sh -c "head -c 20000 /dev/zero | tr \"\\0\" x; echo; printf tail-without-newline" > /dev/null
$ jq -c "{len: (.log|length), end: .log[-3:], stream}" "$(docker inspect -f "{{.LogPath}}" long)"
{"len":16384,"end":"xxx","stream":"stdout"}
{"len":3617,"end":"xx\n","stream":"stdout"}
{"len":20,"end":"ine","stream":"stdout"}
$ docker logs long 2>&1 | awk "{print length(\$0)}"
20000
20
```

The 20,000-character line became an entry of 16,384 characters and one of 3,617 (3,616 and the newline). `docker logs` joins them back into one line. A tool that reads the file directly sees two lines, which is one more reason to go through Docker. The Engine counts such lines in its `logger_log_entries_size_greater_than_buffer` metric (from the source).

## Rotation

`json-file` keeps everything, forever, unless you set `max-size`. The docs explain why it stays the default anyway (from the docs): "Docker keeps the json-file logging driver (without log-rotation) as a default to remain backwards compatible with older versions of Docker, and for situations where Docker is used as runtime for Kubernetes." They recommend `local` for everything else.

### max-size and max-file

`max-size` is how large the file can grow before it is rotated; `max-file` is how many files to keep, the current one included. This container prints 100 lines, with at most 1 KB per file and three files:

```console runnable
$ docker run -d --name rot --log-opt max-size=1k --log-opt max-file=3 busybox:1.37 sh -c "i=0; while [ \$i -lt 100 ]; do i=\$((i+1)); echo line \$i; done; sleep 1d"
1f61bdc85d4d902808a9572521c133718313a3db25d040324b79268bbbacac2f
$ sudo ls -l /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" rot)/ | grep json | awk "{print \$5, \$9}" | sed "s/[0-9a-f]\{64\}/<id>/"
625 <id>-json.log
1010 <id>-json.log.1
1012 <id>-json.log.2
3319 config.v2.json
1511 hostconfig.json
$ docker logs rot | head -2; docker logs rot | wc -l
line 67
line 68
34
$ sudo head -c 200 /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" rot)/$(docker inspect -f "{{.Id}}" rot)-json.log.2; echo
{"log":"line 67\n","stream":"stdout","time":"2026-09-29T21:05:51.256101967Z"}
{"log":"line 68\n","stream":"stdout","time":"2026-09-29T21:05:51.256202884Z"}
{"log":"line 69\n","stream":"stdout","time":
```

(`grep json` also matches the two configuration files.) When the current file would pass 1 KB, it becomes `.1`, the old `.1` becomes `.2`, and the old `.2` is deleted. The numbers grow with age: `.2` is the oldest file kept, and starts at line 67. Lines 1 to 66 are gone, and `docker logs` prints the 34 lines that remain, oldest first, across all three files.

```diagram log-rotation
After 100 lines of about 78 bytes each, three files of at most 1 KB hold the last 34.
```

Each entry here takes about 78 bytes for a 7-character line: the JSON around a line costs far more than the line. `max-size` takes a positive number and a unit, `k`, `m` or `g` in either case (from the docs), read as powers of 1,000: `1k` is 1,000 bytes. The size is checked before each write, and the file is rotated once it has **reached** `max-size` (from the source: `w.pos.size >= w.capacity`), so each rotated file ends a little above it: 1,010 and 1,012 bytes here.

`max-file` does nothing without `max-size` (from the docs: "Only effective when `max-size` is also set"):

```console runnable
$ docker run -d --name norot --log-opt max-file=3 busybox:1.37 sh -c "i=0; while [ \$i -lt 100 ]; do i=\$((i+1)); echo line \$i; done; sleep 1d"
539d24a3bcb4699dca5a8a6772e28a89b76f6bd3c22bacd058ef9ccbbec2531d
$ sudo ls /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" norot)/ | grep json | sed "s/[0-9a-f]\{64\}/<id>/"
<id>-json.log
config.v2.json
hostconfig.json
```

### compress

`compress=true` gzips the rotated files:

```console runnable
$ docker run -d --name gz --log-opt max-size=1k --log-opt max-file=3 --log-opt compress=true busybox:1.37 sh -c "i=0; while [ \$i -lt 100 ]; do i=\$((i+1)); echo line \$i; done; sleep 1d"
5edc6332cfb8035793a48debfeb2858582599a5efadbd023e381eb16401758a7
$ sudo ls -l /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" gz)/ | grep json | awk "{print \$5, \$9}" | sed "s/[0-9a-f]\{64\}/<id>/"
703 <id>-json.log
240 <id>-json.log.1.gz
240 <id>-json.log.2.gz
3318 config.v2.json
1529 hostconfig.json
$ docker logs gz | wc -l
35
```

Each rotated file shrank from about 1,000 bytes to 240, but `max-size` still counts the bytes before compression, so the same number of lines is kept: 35 here, since the rotation happened at a slightly different point. Compression saves disk, not history. Reading compressed files costs CPU and temporary disk while `docker logs` decompresses them (from the docs).

## local

The `local` driver writes a compact binary format, and rotates and compresses by default (from the docs): "By default, the `local` driver preserves 100MB of log messages per container and uses automatic compression to reduce the size on disk." That is 5 files of 20M each; in the source the size is `20 * 1024 * 1024`, 20 MiB.

```console runnable
$ docker run -d --name loc --log-driver local busybox:1.37 sh -c "echo hello local; echo oops >&2; sleep 1d"
1d8d426a17684f6a3ca28fa2c7df8a2e6a7479abcf6addc6f2f03af9c418f5ee
$ docker inspect -f "{{json .HostConfig.LogConfig}} [{{.LogPath}}]" loc
{"Type":"local","Config":{}} []
$ sudo ls -la /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" loc)/local-logs/
total 12
drwx------ 2 root root 4096 Sep 29 21:06 .
drwx--x--- 5 root root 4096 Sep 29 21:06 ..
-rw-r----- 1 root root   71 Sep 29 21:06 container.log
$ docker logs loc
hello local
oops
```

`LogPath` is empty on purpose. The source says why (from the source): "Do not set container.LogPath for the local driver. This would expose the value to the API, which should not be done as it means that the log file implementation would become a stable API that cannot change." The file is `local-logs/container.log` in the container's folder.

Its 71 bytes hold both lines:

```console runnable
$ sudo od -A d -t x1 -v /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" loc)/local-logs/container.log | head -6
0000000 00 00 00 1f 0a 06 73 74 64 6f 75 74 10 89 82 e6
0000016 e6 f9 d6 f9 ec 18 1a 0b 68 65 6c 6c 6f 20 6c 6f
0000032 63 61 6c 00 00 00 1f 00 00 00 18 0a 06 73 74 64
0000048 65 72 72 10 cf c4 e1 e7 f9 d6 f9 ec 18 1a 04 6f
0000064 6f 70 73 00 00 00 18
0000071
$ sudo od -A d -c -v /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" loc)/local-logs/container.log | head -6
0000000  \0  \0  \0 037  \n 006   s   t   d   o   u   t 020 211 202 346
0000016 346 371 326 371 354 030 032  \v   h   e   l   l   o       l   o
0000032   c   a   l  \0  \0  \0 037  \0  \0  \0 030  \n 006   s   t   d
0000048   e   r   r 020 317 304 341 347 371 326 371 354 030 032 004   o
0000064   o   p   s  \0  \0  \0 030
0000071
```

Each entry is a Protocol Buffers message between two copies of its length (from the source: "Example log message format: [22][This is a log message.][22][28][This is another log message.][28]"):

| Bytes | Meaning |
| --- | --- |
| `00 00 00 1f` | the message's length, 31, as a 4-byte big-endian number |
| `0a 06` `stdout` | field 1, `source`: a string of 6 bytes |
| `10` `89 82 … 18` | field 2, `time_nano`: the time in nanoseconds, as a variable-length number |
| `1a 0b` `hello local` | field 3, `line`: 11 bytes, without the newline |
| `00 00 00 1f` | the length again, so the file can be read backwards when tailing |

The second entry, 24 bytes (`18`), holds `stderr` and `oops`. No field names, no JSON, and no newline per line: that is why `local` fits more lines in the same space.

With the same 1 KB and three files as before, `local` keeps twice as much:

```console runnable
$ docker run -d --name locrot --log-driver local --log-opt max-size=1k --log-opt max-file=3 busybox:1.37 sh -c "i=0; while [ \$i -lt 100 ]; do i=\$((i+1)); echo line \$i; done; sleep 1d"
8dc3950842d96eb1fb38b712efcabadc35a99f0877379251f5b3e44f86b79269
$ sudo ls -l /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" locrot)/local-logs/ | awk "{print \$5, \$9}"
 
456 container.log
303 container.log.1.gz
299 container.log.2.gz
$ docker logs locrot | head -1; docker logs locrot | wc -l
line 30
71
$ docker run -d --name locnc --log-driver local --log-opt max-size=1k --log-opt max-file=3 --log-opt compress=false busybox:1.37 sh -c "i=0; while [ \$i -lt 100 ]; do i=\$((i+1)); echo line \$i; done; sleep 1d"
d64ab204c9030faa5a9597ff84e53afa89c57a0a31e343702d679f094ce41ff3
$ sudo ls -l /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" locnc)/local-logs/ | awk "{print \$5, \$9}"
 
456 container.log
1015 container.log.1
1015 container.log.2
```

71 lines, from line 30, against 34 for `json-file`. `compress=false` keeps the rotated files as they are. The docs add a scripting trap (from the docs): "Note that `local` is a bash reserved keyword, so you may need to quote it in scripts."

| Option | json-file | local |
| --- | --- | --- |
| `max-size` | no limit (`-1`) | 20 MiB |
| `max-file` | `1`, used only with `max-size` | `5` |
| `compress` | `false` | `true` |
| `labels`, `labels-regex`, `env`, `env-regex`, `tag` | yes | yes (not in the docs' table) |

## Labels, environment variables and tags

Log lines can carry attributes: values from the container's labels and environment, and a tag. They are chosen with log options, and `docker logs --details` prints them.

### labels and env

`labels` names labels, and `env` names environment variables, whose values are added to every line:

```console runnable
$ docker run -d --name attrs --label team=web --label tier=front -e os=ubuntu -e customer=acme -e SECRET=x --log-opt labels=team --log-opt env=os,customer busybox:1.37 sh -c "echo hello attrs; sleep 1d"
390dc3709e88226feb7ba8924d1e93896fb913b80b8c3e3ec64ffa511f0aec61
$ cat "$(docker inspect -f "{{.LogPath}}" attrs)"
{"log":"hello attrs\n","stream":"stdout","attrs":{"customer":"acme","os":"ubuntu","team":"web"},"time":"2026-09-29T21:06:50.529813717Z"}
$ docker logs --details attrs
customer=acme,os=ubuntu,team=web hello attrs
$ docker logs attrs
hello attrs
```

- The file gains an **`attrs`** object with the chosen values: `team` from the labels, `os` and `customer` from the environment. `tier` and `SECRET` were not named, so they stay out.
- **`--details`** prints the attributes before each line, as `key=value` pairs separated by commas and sorted by key. Without it, `docker logs` prints the line alone.

`labels-regex` and `env-regex` choose by a regular expression instead of names:

```console runnable
$ docker run -d --name rx --label team=web --label tier=front -e os=ubuntu -e customer=acme --log-opt labels-regex="^t" --log-opt env-regex="^(os|cust)" busybox:1.37 sh -c "echo hello regex; sleep 1d"
868dc4c4e4a2b7c23795b7a32caf684c54bb026b69d2f4bf1fd35ac5f1f0905d
$ docker logs --details rx
customer=acme,os=ubuntu,team=web,tier=front hello regex
```

`^t` matched both `team` and `tier`. A name that the container does not have adds nothing, and `--details` then prints a lone space before the line:

```console runnable
$ docker run -d --name nolabel --log-opt labels=team busybox:1.37 sh -c "echo no label here; sleep 1d"
9a6a5681df4fa2b47df8a4e32772bfb4f61fe43692b75806d5735e37c9b0f040
$ docker logs --details nolabel
 no label here
```

The json-file reference says `labels` and `env` "Applies when starting the Docker daemon" (from the docs), but as these runs show, they work per container too. In `daemon.json` they apply to every container of the default driver, as shown further down.

### tag

`tag` adds one more attribute, `tag`. A plain value is used as it is:

```console runnable
$ docker run -d --name tagonly --log-opt tag=mailer busybox:1.37 sh -c "echo plain tag; sleep 1d" >/dev/null; sleep 1; cat "$(docker inspect -f "{{.LogPath}}" tagonly)"
{"log":"plain tag\n","stream":"stdout","attrs":{"tag":"mailer"},"time":"2026-09-29T21:09:23.020401843Z"}
```

The docs describe `tag` for the drivers that send logs elsewhere, whose default tag is the container's short ID, and the json-file options table does not list it. `json-file` and `local` accept it anyway, and add it only when you set it (from the source: "no default template. and only use a tag if the user asked for it").

A tag can be a Go template. The docs list seven fields; the source has two more, `{{.Command}}` and `{{.Hostname}}`:

```console runnable
$ docker run -d --name alltags --entrypoint sh --log-opt tag="ID={{.ID}} FullID={{.FullID}} Name={{.Name}} ImageID={{.ImageID}} ImageFullID={{.ImageFullID}} ImageName={{.ImageName}} DaemonName={{.DaemonName}} Command={{.Command}} Hostname={{.Hostname}}" busybox:1.37 -c "echo all; sleep 1d" >/dev/null; sleep 1; jq -r .attrs.tag "$(docker inspect -f "{{.LogPath}}" alltags)" | sed -E "s/ ([A-Z][A-Za-z]*=)/\n\1/g"
ID=497daa083a27
FullID=497daa083a27c791426d0530c48c6a78cb78145754fc9759a344dc145a2c98f2
Name=alltags
ImageID=bdf57e528e45
ImageFullID=sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e
ImageName=busybox:1.37
DaemonName=docker
Command=sh -c echo all; sleep 1d
Hostname=node1
```

| Field | Value |
| --- | --- |
| `{{.ID}}` | the first 12 characters of the container ID |
| `{{.FullID}}` | the whole container ID |
| `{{.Name}}` | the container's name, without the leading `/` |
| `{{.ImageID}}` | the first 12 hex characters of the image ID, without `sha256:` |
| `{{.ImageFullID}}` | the whole image ID, with `sha256:` |
| `{{.ImageName}}` | the image as written in `docker run`, here `busybox:1.37` |
| `{{.DaemonName}}` | always `docker` |
| `{{.Command}}` | the entrypoint and arguments, joined by spaces (not in the docs) |
| `{{.Hostname}}` | the **daemon's** host name, `node1` here, not the container's (not in the docs) |

The `sed` only puts each field on its own line. The template runs against the whole logger info, so other parts of it work too, such as a label or the creation time:

```console runnable
$ docker run -d --name tpl --label team=web --log-opt tag="{{.Name}}-{{index .ContainerLabels \"team\"}}-{{.ContainerCreated.Year}}" busybox:1.37 sh -c "echo template; sleep 1d"
33da08adf0b03fab5f659e1b571623f5e40415e3e1127cc1fde6de069cf04ccd
$ docker logs --details tpl
tag=tpl-web-2026 template
```

`--details` escapes the values it prints, as in a URL query: the docs' tag `{{.ImageName}}/{{.Name}}/{{.ID}}` prints with `%3A` for `:` and `%2F` for `/`.

```console runnable
$ docker run -d --name tagged --log-opt tag="{{.ImageName}}/{{.Name}}/{{.ID}}" busybox:1.37 sh -c "echo hello tag; sleep 1d"
5ebc9d46363eb0ef028f2237521d0aea5467970b95285334f936664c7f42b015
$ docker logs --details tagged
tag=busybox%3A1.37%2Ftagged%2F5ebc9d46363e hello tag
```

A wrong field or broken template stops the container from starting:

```console runnable
$ docker run --rm --log-opt tag="{{.Nope}}" busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: template: log-tag:1:2: executing "log-tag" at <.Nope>: can't evaluate field Nope in type *logger.Info

Run 'docker run --help' for more information
$ docker run --rm --log-opt tag="{{.Name" busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: template: log-tag:1: unclosed action

Run 'docker run --help' for more information
```

### Renamed containers

The tag and the attributes are computed when the container starts. The docs say (from the docs): "If you use `docker rename` to rename a container, the new name isn't reflected in the log messages. Instead, these messages continue to use the original container name." That lasts only until the next start:

```console runnable
$ docker run -d --name before --log-opt tag="{{.Name}}" busybox:1.37 sh -c "while true; do echo tick; sleep 1; done"
08447705e9359d9e284f2626a64ddfe744445bfd14ca8cb6d8d60c6e87d631c5
$ docker rename before after; sleep 2; docker logs --details after | tail -1
tag=before tick
$ docker restart -t 0 after >/dev/null; sleep 1.5; docker logs --details after | tail -1
tag=after tick
```

```quiz
id: rename-tag
question: "A container runs with `--log-opt tag={{.Name}}`. You rename it from `api` to `api-old`. What tag do its next lines carry?"
options:
  - text: "`api`, until the container restarts"
    correct: true
  - text: "`api-old` at once"
    why: "The tag is computed when the logging driver starts, with the container."
  - text: "The container's ID"
    why: "The ID is only the default tag of remote drivers, when no tag is set."
  - text: "No tag; renaming removes it"
    why: "The tag option stays; only its value is out of date."
explain: "Restart the container to pick up the new name."
```

## none

`none` discards the output, stores no file, and leaves `docker logs` nothing to read:

```console runnable
$ docker run -d --name silent --log-driver none busybox:1.37 sh -c "echo hi; sleep 1d"
52d17f90dc9db5036a07bb1a90f1e667fc7385e129d4326f0cd9e63205cc2ce9
$ docker logs silent
Error response from daemon: configured logging driver does not support reading
$ docker inspect -f "{{json .HostConfig.LogConfig}} [{{.LogPath}}]" silent
{"Type":"none","Config":{}} []
$ sudo ls /var/lib/docker/containers/$(docker inspect -f "{{.Id}}" silent)/
checkpoints
config.v2.json
hostconfig.json
hostname
hosts
mounts
resolv.conf
resolv.conf.hash
$ docker run --rm --log-driver none --log-opt max-size=1k busybox:1.37 echo accepted
docker: invalid logging opts for driver none

Run 'docker run --help' for more information
```

`none` takes no options at all, and the Docker CLI itself refuses them, before any request reaches the daemon. It suits containers whose output is noise, or must never be stored.

## Delivery mode

Between the container and the driver, Docker delivers lines in one of two modes (from the docs):

- **`mode=blocking`**, the default: each line is handed to the driver before the next is read. If the driver is slow, the container's writes to standard output and standard error wait.
- **`mode=non-blocking`**: lines go into a buffer in memory, and the driver takes them from there. When the buffer is full, new lines are dropped. `max-buffer-size` sets its size, 1 MB by default (1,000,000 bytes in the source).

```console runnable
$ docker run -d --name nb --log-opt mode=non-blocking --log-opt max-buffer-size=4m busybox:1.37 sh -c "echo buffered; sleep 1d" >/dev/null; docker inspect -f "{{json .HostConfig.LogConfig}}" nb; sleep 1; docker logs nb
{"Type":"json-file","Config":{"max-buffer-size":"4m","mode":"non-blocking"}}
buffered
```

Both options work with every driver. A driver that writes a local file is rarely slow, so the modes matter most for drivers that send lines over a network; the next lesson shows a blocked container and a non-blocking one that drops lines. The docs' warning (from the docs): "When the buffer is full, new messages will not be enqueued. Dropping messages is often preferred to blocking the log-writing process of an application." The buffer drops without an error or a counter (from the source).

## Options that fail

Wrong options fail in two places. The daemon checks the names when the container is **created**, and the driver checks the values when the container **starts**:

```console runnable
$ docker run --rm --log-opt maxsize=1k busybox:1.37 true
docker: Error response from daemon: unknown log opt 'maxsize' for json-file log driver

Run 'docker run --help' for more information
$ docker create --name bad --log-opt max-size=abc busybox:1.37 true && docker start bad; docker rm -f bad >/dev/null
4c14ca44c0ac4795960c0b6a64331d1773eb0a5d91e5f7f1c41a2c85525298f9
Error response from daemon: failed to create task for container: failed to initialize logging driver: invalid size: 'abc'
failed to start containers: bad
```

`docker create` accepted `max-size=abc`, since the name is right, and the container exists; only `docker start` found the value wrong. Every other value error looks the same, after `failed to initialize logging driver:`:

| Options | Error |
| --- | --- |
| `max-size=abc` | `invalid size: 'abc'` |
| `max-size=0` | `max-size must be a positive number` |
| `max-file=0` | `max-file cannot be less than 1` |
| `compress=true` alone, or with `max-size` but not `max-file` | `compress cannot be true when max-file is less than 2 or max-size is not set` |
| `--log-driver local`, `compress=true`, `max-file=1` | `compression cannot be enabled when max file count is 1` |
| `--log-driver local`, `max-file=-1` | `max-file must not be negative` |

The driver name and the delivery options fail at creation:

```console runnable
$ docker run --rm --log-driver nosuch busybox:1.37 true
docker: Error response from daemon: error looking up logging plugin nosuch: plugin "nosuch" not found

Run 'docker run --help' for more information
$ docker run --rm --log-opt mode=fast busybox:1.37 true
docker: Error response from daemon: logger: logging mode not supported: fast

Run 'docker run --help' for more information
$ docker run --rm --log-opt max-buffer-size=4m busybox:1.37 true
docker: Error response from daemon: logger: max-buffer-size option is only supported with 'mode=non-blocking'

Run 'docker run --help' for more information
$ docker run --rm --log-opt mode=non-blocking --log-opt max-buffer-size=4x busybox:1.37 true
docker: Error response from daemon: error parsing option max-buffer-size: invalid suffix: 'x'

Run 'docker run --help' for more information
```

An unknown driver name is looked up as a logging plugin before it fails, as the next lessons show. The options of the dual logging cache, `cache-disabled` and the other `cache-` names, are accepted by every driver, including those that never use a cache:

```console runnable
$ docker run --rm --log-driver local --log-opt cache-max-size=1m busybox:1.37 true; echo "exit $?"
exit 0
```

## For the whole daemon

`log-driver` and `log-opts` in `/etc/docker/daemon.json` set the default for new containers. The docs' example sets four options (from the docs); here it is with `local`:

```json
{
  "log-driver": "local",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3",
    "labels": "production_status",
    "env": "os,customer"
  }
}
```

After a restart of the daemon:

```console runnable
$ docker info --format "{{.LoggingDriver}}"
local
$ docker start old >/dev/null; docker inspect -f "{{json .HostConfig.LogConfig}}" old
{"Type":"json-file","Config":{}}
$ docker run -d --name new --label production_status=testing -e os=ubuntu busybox:1.37 sh -c "echo hi new; sleep 1d" >/dev/null; docker inspect -f "{{json .HostConfig.LogConfig}}" new
{"Type":"local","Config":{"env":"os,customer","labels":"production_status","max-file":"3","max-size":"10m"}}
$ docker logs --details new
os=ubuntu,production_status=testing hi new
$ docker run -d --name other --log-driver json-file busybox:1.37 sleep 1d >/dev/null; docker inspect -f "{{json .HostConfig.LogConfig}}" other
{"Type":"json-file","Config":{}}
$ docker run -d --name tweak --log-opt max-size=1m busybox:1.37 sleep 1d >/dev/null; docker inspect -f "{{json .HostConfig.LogConfig}}" tweak
{"Type":"local","Config":{"env":"os,customer","labels":"production_status","max-file":"3","max-size":"1m"}}
```

- **`old`**, created before the change, keeps `json-file` after it starts again. The configuration is copied into a container when it is created, so an existing container must be created again to change it.
- **`new`** got the driver and all four options, copied into its own configuration. `customer` is missing from its attributes because the container has no such variable.
- **`other`** asked for `json-file` and got **none** of the default options: they are copied only into containers of the default driver (from the source). A container that picks another driver must set its own rotation.
- **`tweak`** set `max-size` itself, which wins; the other defaults are still copied.

The values in `log-opts` must be strings, and wrong options stop the daemon from starting at all. With `"max-file": 3`, dockerd exits with:

```text
unable to configure the Docker daemon with file /etc/docker/daemon.json: invalid JSON: json: cannot unmarshal number into Go struct field Config.CommonConfig.LogConfig.log-opts of type string
```

and with a misspelled `"maxfile": "3"`:

```text
failed to start daemon: failed to set log opts: failed to set log opts: unknown log opt 'maxfile' for log driver local
```

So check the file before restarting a production daemon: `dockerd --validate --config-file /etc/docker/daemon.json` (from the lesson on daemon.json).

```quiz
id: daemon-default
question: "daemon.json sets `\"log-driver\": \"local\"` with `\"max-size\": \"10m\"`. After a restart, you run `docker run -d --log-driver json-file app`. How is its log rotated?"
options:
  - text: "Not at all: default options reach only containers of the default driver"
    correct: true
  - text: "At 10m, from the daemon's options"
    why: "The daemon copies its log-opts only into containers that use its default driver."
  - text: "At 20m, the local default"
    why: "The container uses json-file, whose default is no limit."
  - text: "The run fails because the drivers differ"
    why: "Choosing another driver per container is allowed."
explain: "Give such a container its own --log-opt max-size and max-file."
```

```quiz
id: json-rotation
question: "A container runs with `--log-opt max-file=5` and nothing else. How large can its log grow?"
options:
  - text: "Without limit: max-file has no effect without max-size"
    correct: true
  - text: "Five files of 20 MB"
    why: "That is the local driver's default; json-file has no size limit by default."
  - text: "Five files of 10 MB"
    why: "No size is set, so the file is never rotated."
  - text: "The run fails"
    why: "The option is accepted; it simply never applies."
explain: "Set max-size too, or use the local driver."
```

```quiz
id: long-line
question: "An app writes one 40,000-character JSON line to stdout. What does the json-file log contain?"
options:
  - text: "Three entries of at most 16 KiB; docker logs joins them back into one line"
    correct: true
  - text: "One entry with the whole line"
    why: "Docker reads output in pieces of at most 16 KiB."
  - text: "The first 16 KiB only; the rest is dropped"
    why: "The rest is stored in further entries."
  - text: "Nothing: the line is too long"
    why: "Long lines are split, not refused."
explain: "Only the last piece ends with a newline, which is how docker logs knows where the line ends."
```

```command
id: log-opt-cmd
question: Run `nginx:alpine` in the background as `web`, with the `json-file` driver rotating at 10 MB and keeping 3 files.
accept:
  - docker run -d --name web --log-driver json-file --log-opt max-size=10m --log-opt max-file=3 nginx:alpine
  - docker run -d --name web --log-opt max-size=10m --log-opt max-file=3 nginx:alpine
  - docker run -d --name web --log-driver json-file --log-opt max-file=3 --log-opt max-size=10m nginx:alpine
  - docker run -d --name web --log-opt max-file=3 --log-opt max-size=10m nginx:alpine
pattern: '^docker (container )?run -d --name web (--log-driver[ =]json-file )?(--log-opt[ =]max-size=10m --log-opt[ =]max-file=3|--log-opt[ =]max-file=3 --log-opt[ =]max-size=10m) nginx:alpine$'
```

```command
id: details-cmd
question: Print the logs of the container `api` with the attributes each line carries.
accept:
  - docker logs --details api
  - docker container logs --details api
pattern: '^docker (container )?logs --details api$'
placeholder: docker logs …
```

## In Compose

A service's `logging` key takes the same driver and options:

```yaml
services:
  api:
    image: httpd:alpine
    logging:
      driver: local
      options:
        max-size: "5m"
        max-file: "2"
```

## Practice

```task
id: rotated
title: A container with rotating logs
goal: |
  Run `busybox` in the background as `rotated`, printing the date every second, with the `local` logging driver, a maximum file size of **1m** and **3** files.
checks:
  - name: rotated uses local with 1m and 3 files
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' rotated
    expect: local 1m 3
  - name: docker logs still works
    run: sleep 1; docker logs -n 1 rotated | grep -c UTC
    expect: "1"
solution: |
  docker run -d --name rotated --log-driver local --log-opt max-size=1m --log-opt max-file=3 busybox sh -c 'while true; do date; sleep 1; done'
```

```task
id: tagged-logs
title: Log lines that say where they came from
goal: |
  Run `busybox` in the background as `pay`, with the label `team=payments` and the environment variable `REGION=eu`, running `sh -c 'echo started; sleep 1d'`. Its `json-file` log must:

  - rotate at **2m** and keep **4** files, compressed
  - carry the `team` label and the `REGION` variable on every line
  - carry the tag `<container name>/<image name>`, from a template, so that it reads `pay/busybox`
hints:
  - "`--log-opt labels=team --log-opt env=REGION`"
  - "`--log-opt tag='{{.Name}}/{{.ImageName}}'`"
  - "`docker logs --details pay` shows the attributes."
checks:
  - name: pay rotates at 2m, keeps 4 files, compressed
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}} {{index .HostConfig.LogConfig.Config "compress"}}' pay
    expect: json-file 2m 4 true
  - name: The first line carries the label, the variable and the tag
    run: sleep 1; jq -c .attrs "$(docker inspect -f '{{.LogPath}}' pay)" | head -1
    expect: '{"REGION":"eu","tag":"pay/busybox","team":"payments"}'
  - name: The tag is a template, not a fixed value
    run: docker inspect -f '{{index .HostConfig.LogConfig.Config "tag"}}' pay
    match: '\{\{ ?\.Name ?\}\}/\{\{ ?\.ImageName ?\}\}'
solution: |
  docker run -d --name pay --label team=payments -e REGION=eu \
    --log-opt max-size=2m --log-opt max-file=4 --log-opt compress=true \
    --log-opt labels=team --log-opt env=REGION --log-opt tag='{{.Name}}/{{.ImageName}}' \
    busybox sh -c 'echo started; sleep 1d'
```

```task
id: silent
title: No logs at all
goal: |
  Run `busybox` in the background as `silent` with the `none` logging driver, running `sh -c 'echo hi; sleep 1d'`, and try `docker logs silent`.
checks:
  - name: docker logs cannot read it
    run: docker logs silent 2>&1 | grep -o 'does not support reading'
    expect: does not support reading
  - name: silent is running
    run: docker inspect -f '{{.State.Running}}' silent
    expect: "true"
solution: |
  docker run -d --name silent --log-driver none busybox sh -c 'echo hi; sleep 1d'
  docker logs silent
```

```exercise
id: compose-logging
title: Log rotation in Compose
prompt: |
  Write a Compose file for the project `logcfg` with two services:

  - `api`: `httpd:alpine` using the `local` driver with `max-size` 5m and `max-file` 2
  - `worker`: `busybox` running `sleep 1d`, with logging turned off entirely

  The checker starts the project and inspects the containers.
file: /home/learner/lab/m09/logcfg/compose.yaml
lang: yaml
starter: |
  name: logcfg
  services:
before: cd /home/learner/lab/m09/logcfg 2>/dev/null && docker compose down >/dev/null 2>&1; true
checks:
  - name: The project starts
    run: cd /home/learner/lab/m09/logcfg && docker compose up -d >/dev/null 2>&1 && echo started
    expect: started
  - name: api rotates with local, 5m, 2 files
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' logcfg-api-1
    expect: local 5m 2
  - name: worker logs nothing
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}}' logcfg-worker-1
    expect: none
solution: |
  name: logcfg
  services:
    api:
      image: httpd:alpine
      logging:
        driver: local
        options:
          max-size: "5m"
          max-file: "2"
    worker:
      image: busybox
      command: ["sleep", "1d"]
      logging:
        driver: none
```

```mistakes Common mistakes
- **Leaving `json-file` without `max-size`** on a server. Its log grows until the disk is full.
- **Setting `max-file` alone.** It does nothing without `max-size`.
- **Expecting `compress` to keep more history.** `max-size` counts bytes before compression.
- **Reading or editing the log files with other tools.** Long lines are split across entries, and Docker owns the files.
- **Numbers instead of strings** in daemon.json `log-opts`: the daemon does not start.
- **Expecting a daemon.json change to reach existing containers,** or containers that name another driver.
- **Trusting `docker create` to check option values.** A bad `max-size` fails only at `docker start`.
- **`--log-driver none`** and then needing the logs to debug.
- **Expecting a rename to change the tag** before the container restarts.
```
