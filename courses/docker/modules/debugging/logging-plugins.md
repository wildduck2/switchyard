---
id: logging-plugins
title: Logging plugins
summary: "A logging plugin is a program the daemon calls over a Unix socket and feeds through a FIFO. This lesson runs one that prints every call and every entry: the five calls and their bodies, the container details StartLogging sends, the stream decoded byte by byte, partial lines, docker logs through ReadLogs or through the daemon's cache, options the daemon cannot check, what a slow, dead or failing plugin does to containers and their lines, and how to build, push, install, alias, configure and upgrade the same plugin as a managed plugin."
minutes: 50
objectives:
  - Use a logging plugin for one container or as the daemon's default, and give its name in the form the daemon accepts
  - Read the calls the daemon makes to a logging plugin, the container details it sends, and the entries it writes to the FIFO
  - Answer Capabilities and ReadLogs so docker logs works, and know when the daemon's cache takes over
  - Predict what happens to containers and lines when a plugin is slow, dies, refuses a call or drops a connection
  - Build a managed logging plugin from a root filesystem and a config.json, push and install it, and change its settings and version
sources:
  - title: Use a logging driver plugin
    url: https://docs.docker.com/engine/logging/plugins/
  - title: Docker log driver plugins
    url: https://docs.docker.com/engine/extend/plugins_logging/
  - title: Docker Engine managed plugin system
    url: https://docs.docker.com/engine/extend/
  - title: Plugin Config Version 1 of Plugin V2
    url: https://docs.docker.com/engine/extend/config/
  - title: Docker Plugin API
    url: https://docs.docker.com/engine/extend/plugin_api/
resources:
  - title: Moby logging drivers source
    url: https://github.com/moby/moby/tree/master/daemon/logger
    kind: tool
    note: "plugin.go, adapter.go, proxy.go, copier.go and internal/logdriver/entry.proto: the calls, the FIFO, the Capabilities reply, the partial pieces and the LogEntry message quoted here."
  - title: docker-log-driver-test
    url: https://github.com/cpuguy83/docker-log-driver-test
    kind: tool
    note: "The docs' reference plugin, in Go: it wraps the json-file driver."
  - title: docker plugin
    url: https://docs.docker.com/reference/cli/docker/plugin/
    kind: reference
    note: "create, enable, disable, inspect, install, push, set, upgrade and rm."
  - title: Docker plugin helpers
    url: https://github.com/docker/go-plugins-helpers
    kind: tool
    note: "Go packages that serve the plugin protocol, including a logging one."
---

## What a logging plugin is

The built-in drivers from the last three lessons are compiled into the daemon. A **logging plugin** is a driver that lives outside it (from the docs):

> Docker logging plugins allow you to extend and customize Docker's logging capabilities beyond those of the built-in logging drivers. A logging service provider can implement their own plugins and make them available on Docker Hub, or a private registry.

For the person who uses one, the docs' whole page is three steps: install it with `docker plugin install <org/image>`, see it with `docker plugin ls` and `docker inspect`, then name it where a built-in driver's name would go, with `--log-driver` and `--log-opt` on `docker run`, or `log-driver` and `log-opts` in `daemon.json`.

Under that, a plugin is a program that answers HTTP requests on a Unix socket. There are two kinds:

- A **legacy plugin** is a process you start yourself. The daemon finds it by a socket in `/run/docker/plugins`, or a `.spec` or `.json` file in `/etc/docker/plugins` or `/usr/lib/docker/plugins`. The file's name is the plugin's name: `/run/docker/plugins/lablog.sock` is the plugin `lablog`.
- A **managed plugin** is packaged like an image, installed with `docker plugin install`, and run by the daemon as a container of its own.

Both speak the same protocol, so this lesson starts with a legacy plugin, which is easier to watch and restart, and packages the very same program as a managed plugin at the end.

`lablog.py` is that program, about 300 lines of Python with no libraries beyond the standard ones; its full text is at the end of the lesson. It answers every call, stores each container's lines so `docker logs` can read them back, and writes a line to its log file for every call it gets and every entry it reads. Environment variables change its behaviour, to show what happens when a plugin gets something wrong:

| Variable | Does |
| --- | --- |
| `CAPS=source` | answers `Capabilities` the way the daemon's source expects (the default) |
| `CAPS=docs` | answers the way the docs show |
| `CAPS=none` | answers with an empty object |
| `STALL=8` | waits 8 seconds before reading a container's stream |
| `RAW=raw.bin` | also saves the stream's raw bytes to `raw.bin` |
| `NONL=1` | sends lines back without adding their newline |
| `DROP=StopLogging` | closes the connection on the first `StopLogging` call without answering |
| `STORE=/var/lib/lablog` | where it keeps each container's lines |

## A name nothing answers

Before anything listens, a container that asks for `lablog` waits, then fails:

```console runnable
$ sudo ls /run/docker/plugins/
$ docker run --rm --log-driver lablog busybox:1.37 true
docker: Error response from daemon: error looking up logging plugin lablog: plugin "lablog" not found

Run 'docker run --help' for more information
(took 15.0 s)
$ sudo ls /run/docker/logging/ 2>&1
```

`lablog` is not a built-in driver, so the daemon looks for a plugin of that name, and keeps looking. The docs say calls to a plugin "are retried with an exponential backoff for up to 30 seconds". The source waits 1, 2, 4 and 8 seconds between tries, and gives up when the next wait would pass 30 seconds, so in practice a name that nothing answers costs **15 seconds**. A typo in `--log-driver` therefore looks like a hang, not an error. Nothing was created for the container: `/run/docker/logging`, the folder for its stream, is empty.

## Starting the plugin and the first container

The plugin takes the socket to listen on and the file to log to. `/run/docker/plugins` is root's, so it runs with `sudo`. Started in the background, it creates its socket:

```sh runnable
sudo python3 lablog.py /run/docker/plugins/lablog.sock plugin.log &
```

```console runnable
$ sudo ls -l /run/docker/plugins/
total 0
srwxr-xr-x 1 root root 0 Sep 29 23:51 lablog.sock
```

The `s` at the start of the mode says it is a socket. Now a container with a label, a variable, and a line on each stream:

```console runnable
$ docker run --name l1 --log-driver lablog --label team=web -e REGION=eu busybox:1.37 sh -c 'echo to stdout; echo to stderr >&2'
to stderr
to stdout
$ docker inspect -f '{{.Id}}' l1
21d7aa7627a9137b0be1fb8dfd3b3e357726a2f4435459a54783c603bea13d08
```

The two lines print in the opposite order: `docker run` copies the two streams to the terminal separately, so their order on screen is not the order they were written. The plugin's log has the real order, and every call the daemon made (from `plugin.log`):

```text
[23:51:57] POST /Plugin.Activate
  empty body, Content-Length: 0
  Accept: application/vnd.docker.plugins.v1.2+json
  -> {"Implements": ["LogDriver"]}
[23:51:57] POST /LogDriver.Capabilities
  body: (empty)
  -> {"Cap": {"ReadLogs": true}}
[23:51:57] POST /LogDriver.StartLogging
{
  "File": "/run/docker/logging/ee1eafcde88d5c663bb66d8dd329e1e209b2dd5ca97f0d04f2c2c6f5f15709f3",
  "Info": {
    "Config": {},
    "ContainerArgs": [
      "-c",
      "echo to stdout; echo to stderr >&2"
    ],
    "ContainerCreated": "2026-09-29T23:51:57.557555838Z",
    "ContainerEntrypoint": "sh",
    "ContainerEnv": [
      "REGION=eu",
      "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    ],
    "ContainerID": "21d7aa7627a9137b0be1fb8dfd3b3e357726a2f4435459a54783c603bea13d08",
    "ContainerImageID": "sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e",
    "ContainerImageName": "busybox:1.37",
    "ContainerLabels": {
      "team": "web"
    },
    "ContainerName": "/l1",
    "DaemonName": "docker",
    "LogPath": ""
  }
}
  -> {"Err": ""}
  entry ee1eafcde88d size=29 source=stdout time_nano=1790725917764799213 line="to stdout"
  entry ee1eafcde88d size=29 source=stderr time_nano=1790725917764800422 line="to stderr"
[23:51:57] POST /LogDriver.StopLogging
  body: {"File": "/run/docker/logging/ee1eafcde88d5c663bb66d8dd329e1e209b2dd5ca97f0d04f2c2c6f5f15709f3"}
  -> {"Err": ""}
```

Every call is a `POST` to a path named `/<Interface>.<Method>`, with a JSON body and a JSON answer. Call by call:

**`/Plugin.Activate`** is the handshake. It has no body at all (`Content-Length: 0`), and the plugin answers with the kinds of plugin it implements, here `LogDriver`. The daemon sends the header `Accept: application/vnd.docker.plugins.v1.2+json`; the Plugin API page says this header "currently is always set to `application/vnd.docker.plugins.v1+json`", which is out of date. The daemon activates a legacy plugin once and remembers it until the daemon restarts: every later container in this lesson starts at `Capabilities`.

**`/LogDriver.Capabilities`** asks what the plugin can do. The docs show a request body of `{}`; the daemon sends none. The answer `{"Cap": {"ReadLogs": true}}` says the plugin can give lines back to `docker logs`. It is asked again for every container, and its section below shows the docs' different answer.

**`/LogDriver.StartLogging`** says a container is starting. `File` is the stream the daemon will write the container's lines to, a FIFO (a named pipe) with a random 64-character name in `/run/docker/logging`. `Info` describes the container. The docs list the same twelve fields as a Go struct and promise only one of them: "`ContainerID` will always be supplied with this struct, but other fields may be empty or missing."

| Field | Here | What it holds |
| --- | --- | --- |
| `Config` | `{}` | the container's `--log-opt` options; no options here |
| `ContainerArgs` | `["-c", "echo to stdout; …"]` | the arguments after the program |
| `ContainerCreated` | `2026-09-29T23:51:57.557555838Z` | when the container was created |
| `ContainerEntrypoint` | `sh` | the program: busybox has no `ENTRYPOINT`, so it is the first word of the command |
| `ContainerEnv` | `REGION=eu`, `PATH=…` | the variables from `-e` and from the image |
| `ContainerID` | `21d7aa…3d08` | the full ID |
| `ContainerImageID` | `sha256:bdf57e…` | the image's ID |
| `ContainerImageName` | `busybox:1.37` | the image as it was asked for |
| `ContainerLabels` | `{"team": "web"}` | every label, not only those named in a `labels` option |
| `ContainerName` | `/l1` | the name, with the leading slash the API keeps |
| `DaemonName` | `docker` | always `docker` |
| `LogPath` | `""` | a log file's path, which only file-based drivers such as json-file have |

The plugin answers `{"Err": ""}`: an empty `Err` means success, and the docs say `{}` does too.

Then the **entries** arrive through the FIFO, not over HTTP. The plugin prints each one as it decodes it: the first 12 characters of the FIFO's name, the size of the entry in bytes, then the entry's fields. `source` is the stream, `time_nano` the time the daemon read the line, in nanoseconds since 1970, and `line` the text. The line has **no newline**: the daemon cuts the stream at each newline and drops it. By the timestamps, stdout came 1.2 µs before stderr, the order the container wrote them.

**`/LogDriver.StopLogging`** comes when the container stops. Its body is the same `File`. The docs: "Once a response is received, the file will be removed by Docker. You must make sure to collect all logs on the stream before responding to this request or risk losing log data." They also warn that it "does not mean that the container has been removed only that it has stopped."

The container's folder has no log file of any kind: every line went to the plugin.

```console runnable
$ sudo ls /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' l1)/
checkpoints
config.v2.json
hostconfig.json
hostname
hosts
mounts
resolv.conf
resolv.conf.hash
```

## The stream, byte by byte

Started with `RAW=raw.bin`, the plugin also saves the raw bytes it reads. One line, `hi`:

```console runnable
$ docker run --rm --log-driver lablog busybox:1.37 echo hi
hi
$ od -A d -t x1 raw.bin
0000000 00 00 00 16 0a 06 73 74 64 6f 75 74 10 98 a7 a5
0000016 a4 a9 f8 fb ec 18 1a 02 68 69
0000026
$ od -A d -c raw.bin
0000000  \0  \0  \0 026  \n 006   s   t   d   o   u   t 020 230 247 245
0000016 244 251 370 373 354 030 032 002   h   i
0000026
```

`od` prints a file's bytes: `-A d` numbers the rows by their decimal offset, `-t x1` shows each byte in hexadecimal, and `-c` as a character where it can (`\n`, `\0`) or in octal where it cannot. The whole stream is 26 bytes, and the plugin decoded it as:

```text
  entry b25b124ae0b8 size=22 source=stdout time_nano=1790725945851204504 line="hi"
```

The docs describe the format: "Since protocol buffers are not self-delimited you must decode them from the stream using the following stream format: `[size][message]`", where `size` is "a 4-byte big endian binary encoded uint32". The message is a `LogEntry`, defined in the daemon's source as a protocol buffer (from the source, `entry.proto`):

```text
message LogEntry {
	string source = 1;
	int64 time_nano = 2;
	bytes line = 3;
	bool partial = 4;
	PartialLogEntryMetadata partial_log_metadata = 5;
	repeated LogAttr attrs = 6;
}

message PartialLogEntryMetadata {
	bool last = 1;
	string id = 2;
	int32 ordinal = 3;
}
```

A protocol buffer writes each field as a key byte, then the value. The key byte is the field's number times 8, plus a wire type: 0 for a number, 2 for bytes that follow their length. So the 26 bytes read:

| Bytes | Means |
| --- | --- |
| `00 00 00 16` | size: 0x16 = 22 bytes of message follow |
| `0a` | field 1 (`source`), wire type 2: 1 × 8 + 2 = 10 = 0x0a |
| `06` `73 74 64 6f 75 74` | length 6, then `stdout` |
| `10` | field 2 (`time_nano`), wire type 0: 2 × 8 = 16 = 0x10 |
| `98 a7 a5 a4 a9 f8 fb ec 18` | a varint: 7 bits per byte, low bits first, the top bit set on every byte but the last. It is 1790725945851204504, the `time_nano` above |
| `1a` | field 3 (`line`), wire type 2: 3 × 8 + 2 = 26 = 0x1a |
| `02` `68 69` | length 2, then `hi` |

`partial` and `partial_log_metadata` are missing because they are false and empty, and a protocol buffer leaves such fields out. `attrs` is never filled: the `labels` and `env` options of the built-in drivers reach a plugin only through `Info`. For a short line, each entry costs 24 bytes besides the line itself (4 for the size, 8 for `source`, 10 for the time, 2 for the line's key and length): the 100,000 lines of `seq 1 100000`, 488,895 digits, become a stream of 2,888,895 bytes.

The docs point to the daemon's own Go encoder and decoder for this format. `lablog.py` decodes it by hand in its `varint`, `fields` and `decode` functions.

## Long lines and a last line with no newline

A line of 20,000 characters, then one more without a newline at the end:

```console runnable
$ docker run --rm --log-driver lablog busybox:1.37 sh -c 'head -c 20000 /dev/zero | tr "\0" x; echo; printf "no newline"' > /dev/null
```

```text
  entry f6b95dc2d678 size=16478 source=stdout time_nano=1790725943270920336 line=<16384 bytes> partial=true meta={"id": "68ccf5eebef24d5098982f950916d2c1a733fdf8ad8363ab34c88f237b3e8195", "last": false, "ordinal": 1}
  entry f6b95dc2d678 size=3711 source=stdout time_nano=1790725943270920336 line=<3616 bytes> partial=true meta={"id": "68ccf5eebef24d5098982f950916d2c1a733fdf8ad8363ab34c88f237b3e8195", "last": true, "ordinal": 2}
  entry f6b95dc2d678 size=102 source=stdout time_nano=1790725943297224795 line="no newline" partial=true meta={"id": "b6dea169ffe2f56afbed8e49ac2fe4e25bb5ff4f1cfce14beef7a02e328c3d40", "last": false, "ordinal": 1}
```

The daemon reads a container's output into a 16 KiB buffer (from the source). A line longer than that is sent in pieces, as it is to every driver:

- The first piece is 16,384 bytes, the second the remaining 3,616, and both say `partial=true`.
- Both carry the same `id`, a random 64-character value, and number themselves with `ordinal` 1 and 2.
- Only the second has `last: true`. Both keep the time of the first piece.
- `size` grows by the metadata: 16,478 bytes for 16,384 bytes of line.

The last line, `no newline`, ended with the stream instead of a newline. It is sent as the **first piece of a partial line**, `last: false`, and no last piece ever follows. A plugin that holds pieces until it sees `last` has to write out what it holds when `StopLogging` comes, or it loses the container's final line.

## Reading back: ReadLogs

`docker logs` on a container that uses a plugin asks the plugin. First with `NONL=1`, where the plugin sends each line back exactly as it arrived:

```console runnable
$ docker logs l1
to stdoutto stderr
```

The two lines run together. The daemon writes out what `ReadLogs` returns byte for byte, and the lines arrived without their newline, so the plugin has to put it back. `lablog.py` adds `\n` to every line that was not a partial piece, or was the last one. With that:

```console runnable
$ docker logs l1
to stdout
to stderr
```

Here, the lines keep their real order: `docker logs` reads them in one stream. The plugin saw this (from `plugin.log`, the `Info` shortened):

```text
[23:52:04] POST /LogDriver.Capabilities
  body: (empty)
  -> {"Cap": {"ReadLogs": true}}
[23:52:04] POST /LogDriver.StartLogging
{
  "File": "/run/docker/logging/7ffa5f5623668db0f1e3b799de3e4c0afb0438744e1719f55ecf5eaf1930c1a7",
  "Info": {
…
    "ContainerName": "/l1",
…
  }
}
  -> {"Err": ""}
[23:52:04] POST /LogDriver.ReadLogs
  body: {"Config": {"Since": "0001-01-01T00:00:00Z", "Until": "0001-01-01T00:00:00Z", "Tail": -1, "Follow": false}, "Info.ContainerID": "21d7aa7627a9", "keys": ["Config", "Info"]}
  -> 2 entries
[23:52:04] POST /LogDriver.StopLogging
  body: {"File": "/run/docker/logging/7ffa5f5623668db0f1e3b799de3e4c0afb0438744e1719f55ecf5eaf1930c1a7"}
  -> {"Err": ""}
```

`l1` had stopped, so the daemon had no logger for it. To read its logs it creates one, exactly as for a start: `Capabilities`, then `StartLogging` with a **new FIFO** and the container's full `Info`, then `ReadLogs`, then `StopLogging`. So `StartLogging` does not mean a container started; a plugin that counts starts from it counts every `docker logs` of a stopped container too. For a running container, `docker logs` uses the logger it already has, and only `ReadLogs` is called.

The body of `ReadLogs` has two keys, printed by `lablog.py` as `keys`: `Info`, the same object `StartLogging` got, which says whose lines to send, and `Config`, what to send. The docs call that key `ReadConfig` and give it three fields; the daemon sends `Config`, with four (from the source):

```text
type ReadConfig struct {
	Since  time.Time
	Until  time.Time
	Tail   int
	Follow bool
}
```

`Until` is not in the docs. `0001-01-01T00:00:00Z` is Go's zero time and means "not set", and `Tail: -1` means all lines. The answer is not JSON: it is a stream of entries in the same `[size][message]` format the plugin reads, and `-> 2 entries` is how many `lablog.py` wrote. Its `Content-Type` does not matter.

### --tail, --since and --until

Five lines, then each way to choose some:

```console runnable
$ docker run --name l3 --log-driver lablog busybox:1.37 sh -c 'for i in 1 2 3 4 5; do echo line $i; done'
line 1
line 2
line 3
line 4
line 5
$ docker logs --tail 2 l3
line 4
line 5
```

```text
[23:52:13] POST /LogDriver.ReadLogs
  body: {"Config": {"Since": "0001-01-01T00:00:00Z", "Until": "0001-01-01T00:00:00Z", "Tail": 2, "Follow": false}, "Info.ContainerID": "9fc62c36437c", "keys": ["Config", "Info"]}
  -> 2 entries
```

`Tail` is the only choice the plugin must make itself: it sent the last 2. For the time limits, `lablog.py` ignores them and sends everything:

```console runnable
$ docker logs -t --since 1h l3
2026-09-29T23:52:12.977383137Z line 1
2026-09-29T23:52:12.977397221Z line 2
2026-09-29T23:52:12.977398137Z line 3
2026-09-29T23:52:12.977398637Z line 4
2026-09-29T23:52:12.977399137Z line 5
$ docker logs -t --until 2026-09-29T23:52:12.977398137Z l3
2026-09-29T23:52:12.977383137Z line 1
2026-09-29T23:52:12.977397221Z line 2
2026-09-29T23:52:12.977398137Z line 3
$ docker logs -t --since 2026-09-29T23:52:12.977398137Z l3
2026-09-29T23:52:12.977398137Z line 3
2026-09-29T23:52:12.977398637Z line 4
2026-09-29T23:52:12.977399137Z line 5
```

```text
  body: {"Config": {"Since": "2026-09-29T22:52:14Z", "Until": "0001-01-01T00:00:00Z", "Tail": -1, "Follow": false}, "Info.ContainerID": "9fc62c36437c", "keys": ["Config", "Info"]}
  -> 5 entries
  body: {"Config": {"Since": "0001-01-01T00:00:00Z", "Until": "2026-09-29T23:52:12.977398137Z", "Tail": -1, "Follow": false}, "Info.ContainerID": "9fc62c36437c", "keys": ["Config", "Info"]}
  -> 5 entries
  body: {"Config": {"Since": "2026-09-29T23:52:12.977398137Z", "Until": "0001-01-01T00:00:00Z", "Tail": -1, "Follow": false}, "Info.ContainerID": "9fc62c36437c", "keys": ["Config", "Info"]}
  -> 5 entries
```

- `--since 1h` became an absolute time, one hour before the request, to the second.
- `-t` prints each line's `time_nano` as a timestamp: the times the plugin stored are the ones `docker logs` shows.
- The plugin sent 5 entries every time, and `docker logs` still printed only the right ones: the daemon checks each entry it gets back, drops those before `Since`, and stops at the first one after `Until` (from the source: "plugin should handle this, but check just in case"). `Since` includes its own time, and so does `Until`: line 3 is in both answers.

### --follow

```console runnable
$ docker run -d --name l4 --log-driver lablog busybox:1.37 sh -c 'for i in 1 2 3; do echo tick $i; sleep 1; done'
76898e3a7489d6b9527f974b66095f56fcceae6423c961588a3ac56482f88381
$ docker logs -f l4
tick 1
tick 2
tick 3
(took 3.2 s)
```

```text
[23:52:18] POST /LogDriver.Capabilities
  body: (empty)
[23:52:18] POST /LogDriver.StartLogging
[23:52:18] POST /LogDriver.ReadLogs
  body: {"Config": {"Since": "0001-01-01T00:00:00Z", "Until": "0001-01-01T00:00:00Z", "Tail": -1, "Follow": true}, "Info.ContainerID": "76898e3a7489", "keys": ["Config", "Info"]}
[23:52:21] POST /LogDriver.StopLogging
  body: {"File": "/run/docker/logging/a0597b0055123f0e72caeadb1cbd6b5a58ae077f0b3d41b06b178f13e57d79ca"}
  -> 3 entries
```

`Capabilities` and `StartLogging` are `l4`'s own start. `l4` was still running when `docker logs -f` came, so the daemon used the logger it had and called only `ReadLogs`. With `Follow: true` the plugin keeps the answer open and sends each new line as it arrives. Nothing in the call says when to stop. The only sign that the container is done is the `StopLogging` for its FIFO, here three seconds later, so `lablog.py` ends the stream then, and `-> 3 entries` comes after it. `docker logs -f` returned when the stream ended, after 3.2 seconds.

## Capabilities: the docs' answer and the source's

The docs give this as the answer to `Capabilities`:

```text
{
  "ReadLogs": true
}
```

The daemon decodes the answer into this struct (from the source):

```text
type logPluginProxyCapabilitiesResponse struct {
	Cap Capability
	Err string
}
```

It reads `Cap.ReadLogs`, so the docs' answer, with no `Cap`, means "no capabilities". With `CAPS=docs`:

```console runnable
$ docker run --name l2 --log-driver lablog busybox:1.37 echo docs capabilities
docs capabilities
$ docker logs l2
docs capabilities
```

```text
[23:52:08] POST /LogDriver.Capabilities
  -> {"ReadLogs": true}
[23:52:08] POST /LogDriver.StartLogging
  -> {"Err": ""}
[23:52:08] POST /LogDriver.StopLogging
  -> {"Err": ""}
[23:52:09] POST /LogDriver.Capabilities
  -> {"ReadLogs": true}
[23:52:09] POST /LogDriver.StartLogging
  -> {"Err": ""}
[23:52:09] POST /LogDriver.StopLogging
  -> {"Err": ""}
```

`docker logs` worked, yet `ReadLogs` was never called. For a driver that cannot read, the daemon keeps its own copy of the lines, the **dual logging cache** from the remote logging drivers lesson, in the container's folder:

```console runnable
$ sudo ls /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' l2)/ | grep cached
container-cached.log
$ docker run --name l2b --log-driver lablog busybox:1.37 echo no capabilities
no capabilities
$ sudo ls /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' l2b)/ | grep cached
container-cached.log
```

`l2b` ran with `CAPS=none`, an empty answer, and got the same cache. So a plugin that follows the docs to the letter still works with `docker logs`, but through the cache, with its `cache-*` options, not through the plugin. The second group of calls in the log above is `docker logs l2`: even to read the cache, the daemon starts the plugin's logger for a stopped container.

## Options

A plugin's options arrive in `Info.Config`, and the plugin decides what they mean. `lablog.py` knows one, `lab-prefix`, and refuses any other it does not recognise:

```console runnable
$ docker run --rm --log-driver lablog --log-opt lab-prefix=web busybox:1.37 echo with an option
with an option
$ docker run --rm --log-driver lablog --log-opt colour=blue busybox:1.37 echo refused
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: error creating logger: unknown log opt 'colour' for lablog

Run 'docker run --help' for more information
$ sudo ls /run/docker/logging/
af9b0d807bd144f3b4b78c43d503065c55b0c02272a7e04c848862bd194dac14
```

```text
[23:52:05] POST /LogDriver.StartLogging
    "Config": {
      "lab-prefix": "web"
  -> {"Err": ""}
[23:52:06] POST /LogDriver.StartLogging
      "colour": "blue"
  -> {"Err": "unknown log opt 'colour' for lablog"}
```

The plugin's `Err` text reaches the user after `error creating logger:`, and the container does not start. The FIFO the daemon made for it stays behind, which the next section comes back to. And the refusal came at start, not at create:

```console runnable
$ docker create --name opt-check --log-driver lablog --log-opt colour=blue busybox:1.37 true
4494e79757b090f1ad66633690ea2d9f7ceff2cbcb7eb3d1f2cf96590a8d7740
$ docker rm opt-check
opt-check
$ docker run --rm --log-driver lablog --log-opt mode=sideways busybox:1.37 true
docker: Error response from daemon: logger: logging mode not supported: sideways

Run 'docker run --help' for more information
```

The daemon has no list of a plugin's options, so `docker create` accepts anything. It checks only the options every driver shares, `mode` and `max-buffer-size`, which fail at create as for a built-in driver. A Compose file or a script that only creates containers learns about a bad plugin option when the container first starts.

## FIFOs, restarts and leaks

Every start gets a new FIFO, and every stop removes it:

```console runnable
$ docker run -d --name l5 --log-driver lablog busybox:1.37 sleep 1d
4624f43a034b3b33ee8de698a0db86d5a05f334083505f0caaa8d9d62f8bc188
$ sudo ls /run/docker/logging/
3aa7ece9f77eb497e8302a544e0b0e4223e9a8d4b533fdaf8c90a5c9bf8b552b
af9b0d807bd144f3b4b78c43d503065c55b0c02272a7e04c848862bd194dac14
$ docker restart -t 1 l5
l5
$ sudo ls /run/docker/logging/
af9b0d807bd144f3b4b78c43d503065c55b0c02272a7e04c848862bd194dac14
e2d59c7f8d05d48a6f6e9211e5667dd39afd2a039abd88b53f654d14aebc51fd
$ docker rm -f -v l5
l5
$ sudo ls /run/docker/logging/
af9b0d807bd144f3b4b78c43d503065c55b0c02272a7e04c848862bd194dac14
```

(from `plugin.log`)

```text
[23:52:27] POST /LogDriver.Capabilities
  body: (empty)
[23:52:27] POST /LogDriver.StartLogging
  "File": "/run/docker/logging/3aa7ece9f77eb497e8302a544e0b0e4223e9a8d4b533fdaf8c90a5c9bf8b552b",
[23:52:28] POST /LogDriver.StopLogging
  body: {"File": "/run/docker/logging/3aa7ece9f77eb497e8302a544e0b0e4223e9a8d4b533fdaf8c90a5c9bf8b552b"}
[23:52:28] POST /LogDriver.Capabilities
  body: (empty)
[23:52:28] POST /LogDriver.StartLogging
  "File": "/run/docker/logging/e2d59c7f8d05d48a6f6e9211e5667dd39afd2a039abd88b53f654d14aebc51fd",
[23:52:29] POST /LogDriver.StopLogging
  body: {"File": "/run/docker/logging/e2d59c7f8d05d48a6f6e9211e5667dd39afd2a039abd88b53f654d14aebc51fd"}
```

`3aa7ec…` was `l5`'s first stream. A restart is a stop and a start, so the plugin gets `StopLogging` for it, then `StartLogging` with `e2d59c…`; `rm -f` stops the container, and the last `StopLogging` removes that one too. The `af9b0d…` that stays in every listing belongs to no container: it is the FIFO of the `colour=blue` container, which the plugin refused. The daemon creates the FIFO before it calls `StartLogging`, and when the call fails it does not remove it (from the source). Each refused start leaves one empty FIFO in `/run/docker/logging` until something deletes it. Nothing uses them, so `rm /run/docker/logging/<name>` is safe for a FIFO that no running container's `StartLogging` named.

## Slow plugins: where lines wait and where they are lost

```diagram log-plugin
```

A container's output passes through three stages before the plugin sees it:

1. **A buffer in the daemon**, one per stream, which takes what the container writes. The container's writes wait only once it holds about 1 MB (from the source, `blockThreshold = 1e6`).
2. **The copier**, which cuts the buffer's bytes into lines and hands each one to the driver.
3. **The FIFO**, which the kernel gives 65,536 bytes. When it is full, the driver's write waits until the plugin reads.

A plugin started with `STALL=20` reads nothing for 20 seconds. `pipesz.py` asks the kernel how big a pipe is and how many bytes wait in it:

```python
@include shared/pipesz.py
```

```console runnable
$ docker run -d --name s1 --log-driver lablog busybox:1.37 sh -c 'seq 1 500000; echo finished > /tmp/done; sleep 1d'
2dca6f58b3b76216070385d0d46cf8e7f5119bfdf3e59ecea2ac974df821e82b
$ sudo python3 pipesz.py /run/docker/logging/$(sudo ls /run/docker/logging/)
capacity 65536 bytes, waiting 65337 bytes
$ docker exec s1 cat /tmp/done
cat: can't open '/tmp/done': No such file or directory
$ docker exec s1 ps -o pid,stat,args
PID   STAT COMMAND
    1 S    sh -c seq 1 500000; echo finished > /tmp/done; sleep 1d
    7 S    seq 1 500000
   14 R    ps -o pid,stat,args
$ docker exec s1 cat /tmp/done
cat: can't open '/tmp/done': No such file or directory
```

`pipesz.py`, the first `cat` and `ps` ran 5 seconds after the start, the second `cat` 25 seconds later. The FIFO holds 65,337 bytes, as many whole entries as fit in 65,536. The daemon's 1 MB buffer is full behind it, and `seq`, whose 500,000 lines are 3.4 MB, sleeps (`S`) in a write to its standard output. It had not finished at the last check either, 10 seconds after the plugin began reading, because a Python plugin that writes every entry to a file is slower than `seq`. **A slow plugin slows the container down.** This is the default `mode=blocking` of every driver.

### A container that exits before the plugin catches up

A plugin that waits 8 seconds, and a container whose 100,000 lines (588,895 bytes) fit in the daemon's buffer, so it writes them all and exits at once:

```console runnable
$ docker run --rm --log-driver lablog busybox:1.37 seq 1 100000 > /dev/null
(took 10.5 s)
$ grep -c entry plugin.log
49165
$ grep entry plugin.log | tail -1
  entry e5269506e765 size=25 source=stdout time_nano=1790726717812830459 line="49165"
```

The plugin received 49,165 of the 100,000 lines. The daemon's log explains the rest (from the daemon's log):

```text
time="2026-09-30T00:05:17.810269709Z" level=warning msg="logger didn't exit in time: logs may be truncated"
time="2026-09-30T00:05:18.116432417Z" level=error msg="Error writing log message" driver=lablog error="write /proc/self/fd/33: file already closed" message=49166
…
time="2026-09-30T00:05:18.143444625Z" level=error msg="Error writing log message" driver=lablog error="write /proc/self/fd/33: file already closed" message=99939
```

When a container exits, the daemon waits for the copier to finish, but for at most 10 seconds (from the source, `loggerCloseTimeout = 10 * time.Second`). Then it warns and closes the driver: `StopLogging`, then it closes its end of the FIFO. The copier still had lines, and each write to the closed FIFO fails. `message=` is **the line's text**, not a counter: the copier logs the line that failed, and `seq`'s lines are numbers. The first failure is line 49,166, right after the last one the plugin got.

The daemon's log has only 342 of these errors, the last for line 99,939, yet 50,835 lines were lost. The copier did try every one of them; the daemon limits how many it logs (from the source):

```text
// Rates based on journald defaults of 10,000 messages in 30s.
// reference: https://www.freedesktop.org/software/systemd/man/journald.conf.html#RateLimitIntervalSec=
var logErrorLimiter = rate.NewLimiter(333, 333)
```

That is 333 errors at once, then 333 a second. The failures came within 27 ms (00:05:18.116 to 00:05:18.143), so 333 were logged at once and 9 more as the limit refilled. Every failure is still counted. With `"metrics-addr": "127.0.0.1:9323"` in `daemon.json`, the daemon serves its counters in Prometheus format, and the same run, repeated:

```console runnable
$ curl -s http://127.0.0.1:9323/metrics | grep '^logger_'
logger_log_entries_size_greater_than_buffer_total 0
logger_log_read_operations_failed_total 0
logger_log_write_operations_failed_total 0
$ docker run --rm --log-driver lablog busybox:1.37 seq 1 100000 > /dev/null
(took 10.5 s)
$ grep -c entry plugin.log
49358
$ grep -c 'Error writing log message' since.txt
340
$ curl -s http://127.0.0.1:9323/metrics | grep '^logger_'
logger_log_entries_size_greater_than_buffer_total 0
logger_log_read_operations_failed_total 0
logger_log_write_operations_failed_total 50642
```

(`since.txt` holds the daemon's log lines written during the run.) 49,358 lines received and 50,642 failed writes make exactly 100,000: every lost line is in `logger_log_write_operations_failed_total`, and 340 of them in the log. The other two counters are for reads from the container's output that failed, and for lines longer than the 16 KiB buffer, the partial lines above. `docker run` took 10.5 seconds and exited 0: nothing a script sees says that half the output is gone.

### mode=non-blocking

The same run in non-blocking mode, first with the default buffer, then with 64 KiB:

```console runnable
$ docker run --rm --log-driver lablog --log-opt mode=non-blocking busybox:1.37 seq 1 100000 > /dev/null
(took 14.8 s)
$ grep -c entry plugin.log
100000
$ docker run --rm --log-driver lablog --log-opt mode=non-blocking --log-opt max-buffer-size=64k busybox:1.37 seq 1 100000 > /dev/null
(took 9.7 s)
$ grep -c entry plugin.log
17006
```

```text
  entry e1d0af1ce639 size=21 source=stdout time_nano=1790726511933383544 line="1"
  entry e1d0af1ce639 size=25 source=stdout time_nano=1790726511938972336 line="17006"
```

Non-blocking mode puts a ring buffer, 1 MB by default, between the copier and the driver, and a separate goroutine empties it into the FIFO. When the container exits, the daemon waits for the ring buffer to be empty **without the 10-second limit**: all 100,000 lines arrived, and `docker run` took 14.8 seconds. With `max-buffer-size=64k`, lines that did not fit while the plugin slept were dropped: the plugin got lines 1 to 17,006 and nothing after, and the daemon's log has no warning or error for either run.

## A plugin that dies

A container writes a line, sleeps 3 seconds, then writes 100,000 lines. The plugin is killed 2 seconds after the start, when it has read `before`, and the commands below run 6 seconds after that:

```console runnable
$ docker run -d --name w1 --log-driver lablog busybox:1.37 sh -c 'echo before; sleep 3; seq 1 100000; echo finished > /tmp/done; sleep 1d'
816010a54c14db49f50ddbcfb67fb92fedaee71bb6c45a7e7a9b0ebca3f693b6
$ docker exec w1 cat /tmp/done
finished
$ sudo python3 pipesz.py /run/docker/logging/$(sudo ls /run/docker/logging/)
capacity 65536 bytes, waiting 65337 bytes
```

The container finished: its 588,895 bytes fit in the daemon's buffer. The FIFO is full, and the daemon holds the rest. The daemon opens the FIFO for reading and writing (from the source, `O_RDWR|O_CREAT|O_NONBLOCK`, "to avoid broken pipe errors on plugin failure"), so a dead reader does not break the writes; they just wait.

`docker logs` now waits for the plugin, and gets no answer:

```console runnable
$ docker logs w1
error from daemon in stream: Error grabbing logs: error getting log reader: Post "http://plugin.moby.localhost/LogDriver.ReadLogs": dial unix /run/docker/plugins/lablog.sock: connect: connection refused

(took 15.0 s)
```

The socket file is still there, but nothing listens on it, so each connection is refused. The daemon logged a warning for each try, at 00:03:00.99, 00:03:01.99, 00:03:03.99 and 00:03:08.00, 1, 2 and 4 seconds apart, then 8 seconds later it gave up (from the daemon's log, shortened):

```text
time="2026-09-30T00:03:00.994470423Z" level=warning msg="Unable to connect to plugin: plugin.moby.localhost/LogDriver.ReadLogs: Post \"http://plugin.moby.localhost/LogDriver.ReadLogs\": dial unix /run/docker/plugins/lablog.sock: connect: connection refused, re…
…
time="2026-09-30T00:03:16.003046430Z" level=error msg="Error streaming logs: error getting log reader: Post \"http://plugin.moby.localhost/LogDriver.ReadLogs\": dial unix /run/docker/plugins/lablog.sock: connect: connection refused" method="(*Daemon).Container…
```

`plugin.moby.localhost` is not a real host: the daemon's HTTP client uses it as the host name for every plugin, and dials the socket instead.

### rm -f that never returns

Removing the container is worse:

```console runnable
$ timeout 20 docker rm -f -v w1; echo exit $?
exit 143
(took 20.1 s)
$ docker ps -a --format '{{.Names}} {{.Status}}'
w1 Up 44 seconds
```

`timeout` killed `docker rm` after 20 seconds (exit 143 is 128 + 15, killed by `SIGTERM`), and the container is still up. The driver writes each entry while holding a lock, and the write that is waiting on the full FIFO holds it. To close the driver, the daemon needs the same lock, so `rm`, `stop` and `kill` all wait for a reader that is never coming back. Draining the FIFO by hand releases it:

```console runnable
$ sudo timeout 30 cat /run/docker/logging/71bcf1496eeb720dbbe42f13bd64c741094d63a26bcd5f83490d27809add48b5 | wc -c
2888895
(took 30.0 s)
$ docker ps -a --format '{{.Names}} {{.Status}}'
```

`cat` read 2,888,895 bytes, the entries for all 100,000 lines of `seq`, and would have waited for more, since the daemon keeps its end open; `timeout` stopped it after 30 seconds. The lines went to `wc`, so they are lost, but the write finished and released the lock. The removal that the killed `docker rm` had asked for went on inside the daemon, and `docker ps -a` lists nothing. The daemon then tried to say `StopLogging` to the dead plugin, 15 seconds of retries again (from the daemon's log, shortened):

```text
time="2026-09-30T00:03:36.201981051Z" level=warning msg="Unable to connect to plugin: plugin.moby.localhost/LogDriver.StopLogging: Post \"http://plugin.moby.localhost/LogDriver.StopLogging\": dial unix /run/docker/plugins/lablog.sock: connect: connection refus…
…
time="2026-09-30T00:03:51.210859710Z" level=warning msg="error closing log driver" error="Post \"http://plugin.moby.localhost/LogDriver.StopLogging\": dial unix /run/docker/plugins/lablog.sock: connect: connection refused"
```

```console runnable
$ sudo ls /run/docker/logging/
71bcf1496eeb720dbbe42f13bd64c741094d63a26bcd5f83490d27809add48b5
```

`w1` was removed, and its FIFO leaked: when `StopLogging` fails, the daemon returns before it closes and deletes the FIFO (from the source).

### A container that starts while the plugin is down

With the dead plugin's socket file still in `/run/docker/plugins`:

```console runnable
$ sudo ls /run/docker/plugins/
lablog.sock
$ docker run --rm --log-driver lablog busybox:1.37 echo hi
docker: Error response from daemon: failed to create task for container: failed to initialize logging driver: error creating logger: Post "http://plugin.moby.localhost/LogDriver.StartLogging": dial unix /run/docker/plugins/lablog.sock: connect: connection refused

Run 'docker run --help' for more information
(took 30.1 s)
$ sudo ls /run/docker/logging/ | wc -l
1
```

30 seconds, twice 15: the daemon's log has four warnings for `Capabilities` (00:04:06, :07, :09, :13), whose failure the daemon ignores, then four for `StartLogging` (00:04:21, :22, :24, :28), whose failure stops the container at 00:04:36. The FIFO it made before `StartLogging` stays behind. A socket file with no process behind it costs twice as much as no socket at all, which fails in 15 seconds with `not found`.

### A retry that loses its body

`DROP=StopLogging` makes the plugin close the connection on the first `StopLogging` without answering, as a plugin that crashes in the middle of a call would (from `plugin.log`):

```console runnable
$ docker run --rm --log-driver lablog busybox:1.37 echo dropped
dropped
$ grep -E '^\[|^  [-(e]' plugin.log
[00:05:21] POST /LogDriver.Capabilities
  -> {"Cap": {"ReadLogs": true}}
[00:05:21] POST /LogDriver.StartLogging
  -> {"Err": ""}
  entry 795495dace34 size=27 source=stdout time_nano=1790726721422017794 line="dropped"
[00:05:21] POST /LogDriver.StopLogging
  (dropped without an answer)
[00:05:22] POST /LogDriver.StopLogging
  empty body, Content-Length: 0
  -> {"Err": "no File in the request"}
```

(from the daemon's log)

```text
time="2026-09-30T00:05:21.440136794Z" level=warning msg="Unable to connect to plugin: plugin.moby.localhost/LogDriver.StopLogging: Post \"http://plugin.moby.localhost/LogDriver.StopLogging\": EOF, retrying in 1s"
time="2026-09-30T00:05:22.443389752Z" level=warning msg="error closing log driver" error="no File in the request"
```

The daemon retried after a second, as promised, but the retry had an **empty body**. The client writes the request's JSON into a buffer and sends that buffer; the first try read it to the end, and the retry sends the same, now empty, buffer (from the source, `callWithRetry`). The plugin cannot tell which FIFO to close and says so, the daemon logs `error closing log driver`, and the FIFO leaks again:

```console runnable
$ sudo ls /run/docker/logging/
795495dace3409d5b8d295ac53c9df85dc74cc0ebcb002d95456d870222bf5c4
```

A plugin should treat an empty body as a retry it cannot serve and answer with an error, as `lablog.py` does, not crash on it. Its own state for that FIFO must be cleaned up some other way, for example when a later `StartLogging` for the same container comes.

```quiz
id: caps-answer
question: "A plugin answers `/LogDriver.Capabilities` with `{\"ReadLogs\": true}`, as the docs show, and implements `/LogDriver.ReadLogs`. What does `docker logs` do?"
options:
  - text: "It reads the daemon's own cache, `container-cached.log`, and never calls ReadLogs"
    correct: true
  - text: "It calls ReadLogs"
    why: "The daemon reads `Cap.ReadLogs` from the answer. Without `Cap`, the plugin has no capabilities."
  - text: "It fails with `configured logging driver does not support reading`"
    why: "That is for a driver that cannot read when the cache is disabled. By default the daemon keeps a cache for such drivers."
explain: "The daemon expects `{\"Cap\": {\"ReadLogs\": true}}`. Any other answer means no ReadLogs, and dual logging's cache takes over."
```

```quiz
id: startlogging-count
question: "A plugin counts container starts by counting `StartLogging` calls. A container runs once and exits; then someone runs `docker logs` on it three times. What does the plugin count?"
options:
  - text: "4"
    correct: true
  - text: "1"
    why: "For a stopped container, the daemon has no logger, so each docker logs creates one: StartLogging with a new FIFO, ReadLogs, StopLogging."
  - text: "0, because `docker logs` calls only ReadLogs"
    why: "Only for a running container, whose logger already exists."
explain: "StartLogging means a logger was created, not that a container started. Use `Info.ContainerID` and the FIFO name to tell them apart."
```

```quiz
id: bad-option
question: "`docker create --name web --log-driver lablog --log-opt colour=blue busybox` succeeds, though lablog refuses `colour`. When does the mistake show?"
options:
  - text: "At `docker start web`, with `error creating logger: unknown log opt 'colour' for lablog`"
    correct: true
  - text: "Never: unknown options are ignored"
    why: "The plugin sees them in `Info.Config`, and can refuse them in its StartLogging answer."
  - text: "At `docker create`, which should have failed"
    why: "The daemon cannot know a plugin's options, so it checks only mode and max-buffer-size at create."
explain: "Plugin options are checked by the plugin, and the plugin is only asked when the container starts."
```

```quiz
id: dead-plugin-rm
question: "A plugin crashed while a busy container was logging to it. `docker rm -f` on the container does not return. What gets it moving?"
options:
  - text: "Reading the container's FIFO in /run/docker/logging until the daemon's write finishes, or starting the plugin again"
    correct: true
  - text: "Waiting 10 seconds for the logger timeout"
    why: "That limit is for the copier. Closing the driver needs the lock that the waiting write holds, and nothing times out there."
  - text: "`docker kill` instead of `rm -f`"
    why: "Every way to stop the container ends in the same close, which waits for the same lock."
explain: "The write blocked on a full FIFO holds the driver's lock. Anything that reads the FIFO releases it; the lines read are lost unless a working plugin reads them."
```

## Managed plugins

The same `lablog.py`, packaged so the daemon installs and runs it. A managed plugin is a folder with two things (from the docs): `config.json`, which describes the plugin, and `rootfs`, "the root filesystem of the plugin". The docs build `rootfs` by exporting a container, which here is Python's Alpine image with the plugin copied in:

```console runnable
$ id=$(docker create python:3.14-alpine true) && mkdir -p lablog-plugin/rootfs && docker export "$id" | tar -x -C lablog-plugin/rootfs && docker rm -vf "$id"
776cd10e81ba9ff0db644f640cb3aed215b512c6f935777185a21c4e6ead3732
$ cp lablog.py lablog-plugin/rootfs/lablog.py
$ ls lablog-plugin/rootfs/
bin
dev
etc
home
lablog.py
lib
media
mnt
opt
proc
root
run
sbin
srv
sys
tmp
usr
var
$ du -sh lablog-plugin/rootfs
55.5M	lablog-plugin/rootfs
```

`docker create` makes a container without starting it, `docker export` writes its filesystem as a tar stream, and `tar -x -C` unpacks it into `rootfs`. The printed ID is the removed container's. Then `config.json`:

```console runnable
$ cat lablog-plugin/config.json
{
  "description": "A lab logging plugin that prints every call and entry",
  "documentation": "https://docs.docker.com/engine/extend/plugins_logging/",
  "entrypoint": ["python3", "/lablog.py", "/run/docker/plugins/lablog.sock", "/dev/stdout"],
  "interface": {
    "types": ["docker.logdriver/1.0"],
    "socket": "lablog.sock"
  },
  "network": { "type": "none" },
  "env": [
    { "name": "CAPS", "description": "How to answer LogDriver.Capabilities", "settable": ["value"], "value": "source" },
    { "name": "STORE", "description": "Where entries are kept", "value": "/var/lib/lablog" }
  ]
}
```

Field by field, from the docs' config reference:

- **`description`** and **`documentation`**: text for `docker plugin ls` and a URL; the docs mark both required.
- **`entrypoint`**: the command, as in a Dockerfile's `ENTRYPOINT`. The plugin logs to `/dev/stdout`, which the daemon collects.
- **`interface.types`**: what the plugin implements; `docker.logdriver/1.0` makes it a logging driver. The others are `docker.volumedriver/1.0`, `docker.networkdriver/1.0`, `docker.ipamdriver/1.0`, `docker.authz/1.0` and `docker.metricscollector/1.0`.
- **`interface.socket`**: the socket's file name; the docs say "the socket will be created in `/run/docker/plugins`", inside the plugin, so the entrypoint listens on `/run/docker/plugins/lablog.sock`.
- **`network.type`**: `bridge`, `host` or `none`. A logging plugin that ships lines to a service needs a network; this one writes to a file, so `none`.
- **`env`**: variables with defaults. `settable: ["value"]` lets `docker plugin set` change `CAPS`; `STORE` cannot be changed.

The config reference has more fields, which this plugin does not need: `workdir`, `user`, `mounts`, `propagatedMount`, `ipchost`, `pidhost`, `args`, and `linux` with `capabilities`, `allowAllDevices` and `devices`.

### create, enable and the daemon's log

```console runnable
$ docker plugin create lab/lablog ./lablog-plugin
lab/lablog
$ docker plugin ls
ID             NAME                DESCRIPTION                                     ENABLED
14e830a8209d   lab/lablog:latest   A lab logging plugin that prints every call …   false
$ docker run --rm --log-driver lab/lablog busybox:1.37 echo disabled
docker: Error response from daemon: error looking up logging plugin lab/lablog: plugin lab/lablog found but disabled

Run 'docker run --help' for more information
$ docker plugin enable lab/lablog
lab/lablog
$ docker plugin ls
ID             NAME                DESCRIPTION                                     ENABLED
14e830a8209d   lab/lablog:latest   A lab logging plugin that prints every call …   true
```

`docker plugin create` sends the folder to the daemon, which stores it as a plugin named `lab/lablog`, with the tag `latest` added, and **disabled**. A disabled plugin fails at once, with `found but disabled`, not after 15 seconds. `enable` starts its container; the daemon's log shows it in containerd's `plugins.moby` namespace, apart from ordinary containers in `moby` (from the daemon's log, shortened):

```text
time="2026-09-30T00:07:41.716543303Z" level=info msg="connecting to shim 14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234" address="unix:///run/containerd/s/61eaffde8535fed48dfe678c8a219e4f47c994dddd05efabd5df3114b90f5c88" namespace=p…
```

The socket is in a folder named after the plugin's full ID, next to two FIFOs for the plugin's own output:

```console runnable
$ docker plugin inspect -f '{{.Id}}' lab/lablog
14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234
$ sudo ls -l /run/docker/plugins/
total 4
drwx------ 2 root root 4096 Sep 30 00:07 14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234
$ sudo ls -l /run/docker/plugins/$(docker plugin inspect -f '{{.Id}}' lab/lablog)/
total 0
prwx------ 1 root root 0 Sep 30 00:07 14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234-stderr
prwx------ 1 root root 0 Sep 30 00:07 14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234-stdout
srwxr-xr-x 1 root root 0 Sep 30 00:07 lablog.sock
```

The daemon mounts this folder at `/run/docker/plugins` inside the plugin. The docs' note that "The `/run/docker/plugins` directory is mandatory inside of the plugin's filesystem" is not true of this daemon. The `rootfs` exported from `python:3.14-alpine` has no such folder, and a plugin made from it, `lab/nodir`, enables and works:

```console runnable
$ ls lablog-plugin/rootfs/run/
lock
$ docker plugin create lab/nodir ./lablog-plugin
lab/nodir
$ docker plugin enable lab/nodir
lab/nodir
$ docker run --rm --log-driver lab/nodir busybox:1.37 echo no directory needed
no directory needed
$ sudo ls -l /var/lib/docker/plugins/$(docker plugin inspect -f '{{.Id}}' lab/nodir)/rootfs/run/docker/
total 8
drwx------ 2 root root 4096 Sep 30 00:14 logging
drwxr-xr-x 2 root root 4096 Sep 30 00:14 plugins
```

The daemon made both folders in the plugin's copy of the `rootfs`, `plugins` for the socket and `logging` for the FIFOs (next section). `/var/lib/docker/plugins/<ID>` is where the daemon keeps each plugin.

### Using it

```console runnable
$ docker run --name m1 --log-driver lab/lablog busybox:1.37 echo from a managed plugin
from a managed plugin
```

The plugin's standard output goes to the daemon's log, one line per line, at `level=info`, with the plugin's ID (from the daemon's log, shortened):

```text
time="2026-09-30T00:07:45Z" level=info msg="[00:07:45] POST /LogDriver.StartLogging" plugin=14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234
time="2026-09-30T00:07:45Z" level=info msg="  \"File\": \"/run/docker/logging/97cf6562febb600b1d4e22648a816293fdc89d09b6855b28d912b93c8eab1af3\"," plugin=14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234
…
time="2026-09-30T00:07:46Z" level=info msg="  entry 97cf6562febb size=41 source=stdout time_nano=1790726866181233014 line=\"from a managed plugin\"" plugin=14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234
time="2026-09-30T00:07:46Z" level=info msg="[00:07:46] POST /LogDriver.StopLogging" plugin=14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234
```

This is the docs' first debugging advice: a plugin's output is in the daemon's log, so `grep plugin=<ID>` in it reads what the plugin said. It also means a chatty logging plugin fills the daemon's log.

```console runnable
$ docker logs m1
from a managed plugin
$ docker inspect -f '{{json .HostConfig.LogConfig}}' m1
{"Type":"lab/lablog","Config":{}}
$ docker run --rm --log-driver lab/lablog:latest busybox:1.37 echo with the tag
with the tag
$ docker run --rm --log-driver lablog busybox:1.37 echo short name
docker: Error response from daemon: error looking up logging plugin lablog: plugin "lablog" not found

Run 'docker run --help' for more information
(took 15.0 s)
```

The driver's name is the plugin's name, `lab/lablog`, with or without `:latest`. The last part alone, `lablog`, is looked for as a legacy plugin, and costs the usual 15 seconds.

### Where the FIFO is

`StartLogging` said `/run/docker/logging/97cf65…`, but that folder on the host is empty:

```console runnable
$ docker run -d --name m2 --log-driver lab/lablog busybox:1.37 sh -c 'echo waiting; sleep 1d'
829459b96fca82a2cc4299feedb077c33db7ea8867fbaf5c6308c449563146fe
$ sudo ls /run/docker/logging/
$ sudo ls /var/lib/docker/plugins/14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234/rootfs/run/docker/logging/
a5171627bfb47331fab3061133477f8ba9dbfe485cc5a55c1473b9302c5c14ba
$ sudo ls /var/lib/docker/plugins/14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234/rootfs/var/lib/lablog/
5e0c6ccefd73435d6f8828a91c89bbad0f92510e424907fb635935f3613e9298.jsonl
829459b96fca82a2cc4299feedb077c33db7ea8867fbaf5c6308c449563146fe.jsonl
cd1a08fc17b9e277446732e5d37cabca320fe9d1dc807f08c1aa02c705107cd9.jsonl
$ sudo ls /var/lib/docker/plugins/14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234/
config.json
rootfs
```

For a managed plugin, the daemon makes the FIFO inside the plugin's `rootfs`, under `/var/lib/docker/plugins/<ID>/rootfs`, and gives the plugin the path as the plugin sees it. The plugin's own files are there too: `lablog.py`'s store, one file per container (`m1`, the `with the tag` container and `m2`). They live in the `rootfs`, so they are lost when the plugin is removed or upgraded; the docs' `propagatedMount` keeps a folder outside the `rootfs` for data that must survive an upgrade.

### What keeps a plugin in use

```console runnable
$ docker plugin disable lab/lablog
Error response from daemon: plugin lab/lablog:latest is in use
$ docker plugin set lab/lablog CAPS=docs
Error response from daemon: cannot set on an active plugin, disable plugin before setting
$ docker plugin inspect -f '{{json .Settings.Env}}' lab/lablog
["CAPS=source","STORE=/var/lib/lablog"]
```

`m2` is running, and a running container's logger counts as a use. A stopped container does not. But `docker logs` on a stopped container creates a logger for a moment, and closes it only after the command returns:

```console runnable
$ docker run --name z1 --log-driver lab/lablog busybox:1.37 echo one
one
$ docker ps -a --format '{{.Names}} {{.Status}}'
z1 Exited (0) Less than a second ago
$ docker plugin disable lab/lablog
lab/lablog
$ docker plugin enable lab/lablog
lab/lablog
$ docker logs z1; docker plugin disable lab/lablog
one
Error response from daemon: plugin lab/lablog:latest is in use
$ sleep 1; docker plugin disable lab/lablog
lab/lablog
```

A script that reads a container's logs and then disables the plugin needs a pause between the two.

### Debugging a managed plugin

The docs suggest three ways in. The socket answers `curl` directly, at its path on the host:

```console runnable
$ sudo curl -s -X POST --unix-socket /run/docker/plugins/14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234/lablog.sock http://localhost/LogDriver.Capabilities
{"Cap": {"ReadLogs": true}}
```

The plugin's container is a runc container with a state folder of its own, and a containerd task in the `plugins.moby` namespace:

```console runnable
$ which runc; sudo runc --root /run/docker/runtime-runc/plugins.moby list
/usr/bin/runc
ID                                                                 PID         STATUS      BUNDLE                                                                                                                                      CREATED                          OWNER
14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234   10655       running     /run/docker/containerd/daemon/io.containerd.runtime.v2.task/plugins.moby/14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234   2026-09-30T00:07:41.887899678Z   root
$ sudo ls /run/docker/runtime-runc/
moby
plugins.moby
$ sudo ctr -n plugins.moby containers ls
CONTAINER                                                           IMAGE    RUNTIME                  
14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234    -        io.containerd.runc.v2    
$ sudo ctr -n plugins.moby tasks ls
TASK                                                                PID      STATUS    
14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234    10655    RUNNING
$ sudo ctr -n plugins.moby tasks exec --exec-id dbg 14e830a8209d8b8b52f364d40a8e5003f37eceb3237e27e1f13ea13fa3504234 ls /var/lib/lablog
5e0c6ccefd73435d6f8828a91c89bbad0f92510e424907fb635935f3613e9298.jsonl
829459b96fca82a2cc4299feedb077c33db7ea8867fbaf5c6308c449563146fe.jsonl
cd1a08fc17b9e277446732e5d37cabca320fe9d1dc807f08c1aa02c705107cd9.jsonl
```

`which` shows that this node has a `runc` binary to run. `runc --root` names the folder where runc keeps its containers' state. The docs give this command for a plugin that does not start: `list` shows its ID, the process's PID on the host (10655, the same in both tools), and the bundle, the folder containerd prepared for it. The daemon keeps its containers in two such folders, `moby` for ordinary containers and `plugins.moby` for plugins, the same names as containerd's namespaces. `ctr` asks containerd instead. `ctr tasks exec` runs a command inside the plugin, as `docker exec` does for a container; `--exec-id` is any name for that process, and `ls /var/lib/lablog` shows the store from inside.

### Settings

```console runnable
$ docker rm -f -v m1 m2
m1
m2
$ docker plugin disable lab/lablog
lab/lablog
$ docker plugin set lab/lablog STORE=/tmp
Error response from daemon: "STORE" is not settable
$ docker plugin set lab/lablog CAPS=docs
$ docker plugin enable lab/lablog
lab/lablog
$ docker run --name m3 --log-driver lab/lablog busybox:1.37 echo docs caps
docs caps
$ sudo ls /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' m3)/ | grep cached
container-cached.log
```

With no container running it, the plugin disables, `CAPS` changes, and the next container shows the effect: the docs' `Capabilities` answer, and the daemon's cache.

### One root filesystem, one plugin

```console runnable
$ docker plugin create lab/lablog ./lablog-plugin
lab/lablog
$ docker plugin inspect -f '{{json .Config.Rootfs.DiffIds}}' lab/lablog
["sha256:a9d9ea555993daf282a6dae8dec000fd2c0ad5dbcfe254c1692ffe499150761c"]
$ docker plugin create lab/second ./lablog-plugin
Error response from daemon: content sha256:a9d9ea555993daf282a6dae8dec000fd2c0ad5dbcfe254c1692ffe499150761c: already exists
```

Before `lab/second`, the `description` in `config.json` was changed, so the two plugins differ. It was refused all the same: the digest in the error is the `rootfs` layer's, the one `lab/lablog` already has, and the daemon's store will not take the same layer for a second plugin. A copy of the folder, made with busybox's `cp -a`, was accepted:

```console runnable
$ docker plugin create lab/copy ./copy-plugin
lab/copy
$ docker plugin inspect -f '{{json .Config.Rootfs.DiffIds}}' lab/copy
["sha256:0abb780d5d8539344a33726564a0b820d6ebc565bcdbb0ee88d91de78c21a4bb"]
$ stat -c '%y %n' lablog-plugin/rootfs/bin/sh copy-plugin/rootfs/bin/sh
2026-09-30 00:14:52.710873002 +0000 lablog-plugin/rootfs/bin/sh
2026-09-30 00:15:13.415873012 +0000 copy-plugin/rootfs/bin/sh
```

The files are the same, but the layer is a tar of the folder, and a tar records each file's time. `bin/sh` is a symbolic link, and busybox's `cp -a` gave the copied link the time of the copy, so the tar, and its digest, changed. The practical rule: remove the old plugin before creating another from the same folder, as the next section does to push it under a registry name.

### Push and install

A plugin name that starts with a registry is pushed there, like an image. A registry runs on port 5000:

```console runnable
$ docker plugin create localhost:5000/lab/lablog:1.0 ./lablog-plugin
localhost:5000/lab/lablog:1.0
$ docker plugin push localhost:5000/lab/lablog:1.0
The push refers to repository [localhost:5000/lab/lablog]
a1c2c6dfb40c: Preparing
52a953698a79: Preparing
e2a688bdb744: Preparing
a1c2c6dfb40c: Preparing
52a953698a79: Preparing
e2a688bdb744: Preparing
a1c2c6dfb40c: Waiting
a1c2c6dfb40c: Upload complete
52a953698a79: Upload complete
e2a688bdb744: Upload complete
$ curl -s http://localhost:5000/v2/lab/lablog/manifests/1.0 -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' | jq .
{
  "schemaVersion": 2,
  "config": {
    "mediaType": "application/vnd.docker.plugin.v1+json",
    "digest": "sha256:e2a688bdb7443cb7286f0bffd16be15534dbfc1559215658b1b3fb83a27df2be",
    "size": 878
  },
  "layers": [
    {
      "mediaType": "application/vnd.docker.image.rootfs.diff.tar.gzip",
      "digest": "sha256:52a953698a7997ebd288cc7de72052ad609f35b31fdd39ee6d83421b0b294391",
      "size": 18061289
    }
  ],
  "mediaType": "application/vnd.docker.distribution.manifest.v2+json"
}
```

A plugin travels as an image manifest with one difference: its config's media type is `application/vnd.docker.plugin.v1+json`, which is how a registry, and `docker pull`, tell a plugin from an image. The config (878 bytes) is `config.json` in the daemon's spelling, and the one layer is the `rootfs`, 55.5 MB compressed to 18 MB. The push lists three digests: the manifest (`a1c2c6…`), the layer and the config. The config blob, read in two parts:

```console runnable
$ curl -s http://localhost:5000/v2/lab/lablog/manifests/1.0 -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' | jq -r .config.digest > cfg.txt; curl -s http://localhost:5000/v2/lab/lablog/blobs/$(cat cfg.txt) | jq -c 'del(.linux, .mounts, .args, .PropagatedMount, .IpcHost, .PidHost, .user, .workdir)'
{"Args":{"Description":"","Name":"","Settable":null,"Value":null},"Description":"A lab logging plugin that prints every call and entry","Documentation":"https://docs.docker.com/engine/extend/plugins_logging/","Entrypoint":["python3","/lablog.py","/run/docker/plugins/lablog.sock","/dev/stdout"],"Env":[{"Description":"How to answer LogDriver.Capabilities","Name":"CAPS","Settable":["value"],"Value":"source"},{"Description":"Where entries are kept","Name":"STORE","Settable":null,"Value":"/var/lib/lablog"}],"Interface":{"Socket":"lablog.sock","Types":["docker.logdriver/1.0"]},"Linux":{"AllowAllDevices":false,"Capabilities":null,"Devices":null},"Mounts":null,"Network":{"Type":"none"},"User":{},"WorkDir":"","rootfs":{"diff_ids":["sha256:52a953698a7997ebd288cc7de72052ad609f35b31fdd39ee6d83421b0b294391"],"type":"layers"}}
$ curl -s http://localhost:5000/v2/lab/lablog/blobs/$(cat cfg.txt) | jq -c '{rootfs, user, workdir, args, linux, mounts, PropagatedMount, IpcHost, PidHost}'
{"rootfs":{"diff_ids":["sha256:52a953698a7997ebd288cc7de72052ad609f35b31fdd39ee6d83421b0b294391"],"type":"layers"},"user":null,"workdir":null,"args":null,"linux":null,"mounts":null,"PropagatedMount":"","IpcHost":false,"PidHost":false}
```

The first command saves the config's digest from the manifest in `cfg.txt`, fetches the blob, and hides eight keys to show the rest. That rest is `config.json` in the daemon's spelling, with capitals, every field filled in with its default, and `rootfs.diff_ids` naming the layer. The second shows the keys hidden before: the blob also has lower-case `user`, `workdir`, `args`, `linux` and `mounts`, all `null`, next to the capitalised ones, and three more fields at their defaults. Installing it back asks first:

```console runnable
$ docker plugin rm localhost:5000/lab/lablog:1.0
localhost:5000/lab/lablog:1.0
$ docker plugin install localhost:5000/lab/lablog:1.0 < /dev/null
Plugin "localhost:5000/lab/lablog:1.0" is requesting the following privileges:
 - network: [none]
Do you grant the above permissions? [y/N] permission denied while installing plugin localhost:5000/lab/lablog:1.0
$ docker plugin ls
ID        NAME      DESCRIPTION   ENABLED
$ echo y | docker plugin install localhost:5000/lab/lablog:1.0
Plugin "localhost:5000/lab/lablog:1.0" is requesting the following privileges:
 - network: [none]
Do you grant the above permissions? [y/N] 1.0: Pulling from localhost:5000/lab/lablog
Digest: sha256:a1c2c6dfb40cc0320226a1fcebdccf75becc1b0577fa0ebee5c74540c7b31741
52a953698a79: Waiting
52a953698a79: Download complete
52a953698a79: Complete
Installed plugin localhost:5000/lab/lablog:1.0
$ docker plugin ls
ID             NAME                            DESCRIPTION                                     ENABLED
a7257f009575   localhost:5000/lab/lablog:1.0   A lab logging plugin that prints every call …   true
```

Every install lists the privileges the plugin's config asks for, even `network: [none]`, which grants nothing. With no answer (standard input is empty) the install stops with `permission denied`, and nothing is installed. Answered `y`, it pulls and **enables** the plugin, unlike `create`. The name keeps its registry and tag, and the driver's name must match, tag included:

```console runnable
$ docker run --rm --log-driver localhost:5000/lab/lablog:1.0 busybox:1.37 echo by full name
by full name
$ docker run --rm --log-driver localhost:5000/lab/lablog busybox:1.37 echo without the tag
docker: Error response from daemon: error looking up logging plugin localhost:5000/lab/lablog: plugin "localhost:5000/lab/lablog" not found

Run 'docker run --help' for more information
```

Without the tag, the daemon looks for `:latest`, which does not exist. That long name ends up in every container's `HostConfig.LogConfig.Type`, so install such a plugin under a short **alias**:

```console runnable
$ docker plugin install --grant-all-permissions --alias shipper --disable localhost:5000/lab/lablog:1.0 CAPS=none
1.0: Pulling from localhost:5000/lab/lablog
Digest: sha256:a1c2c6dfb40cc0320226a1fcebdccf75becc1b0577fa0ebee5c74540c7b31741
52a953698a79: Waiting
52a953698a79: Pulling fs layer
52a953698a79: Complete
Installed plugin localhost:5000/lab/lablog:1.0
$ docker plugin ls
ID             NAME             DESCRIPTION                                     ENABLED
b8a5d42eea6e   shipper:latest   A lab logging plugin that prints every call …   false
$ docker plugin inspect -f '{{.Name}} {{.PluginReference}} {{.Enabled}} {{json .Settings.Env}}' shipper
shipper:latest localhost:5000/lab/lablog:1.0 false ["CAPS=none","STORE=/var/lib/lablog"]
```

- `--grant-all-permissions` answers the question in advance, for scripts.
- `--alias shipper` names the plugin locally; `PluginReference` remembers where it came from.
- `--disable` installs it without starting it, so settings can still change.
- `CAPS=none` at the end sets a setting at install time.

```console runnable
$ docker run --rm --log-driver shipper busybox:1.37 echo while disabled
docker: Error response from daemon: error looking up logging plugin shipper: plugin shipper found but disabled

Run 'docker run --help' for more information
$ docker plugin enable shipper
shipper
$ docker run --name a1 --log-driver shipper busybox:1.37 echo through the alias
through the alias
$ docker inspect -f '{{json .HostConfig.LogConfig}}' a1
{"Type":"shipper","Config":{}}
$ sudo ls /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' a1)/ | grep cached
container-cached.log
$ docker logs a1
through the alias
```

`CAPS=none` took effect: no `ReadLogs`, so the daemon's cache serves `docker logs`.

### Upgrade

Version 1.1 adds one line to `lablog.py`, a comment `# 1.1`, which makes a new layer. It is created, pushed and removed like 1.0:

```console runnable
$ docker plugin create localhost:5000/lab/lablog:1.1 ./lablog-plugin
localhost:5000/lab/lablog:1.1
$ docker plugin push localhost:5000/lab/lablog:1.1
The push refers to repository [localhost:5000/lab/lablog]
91a7b1d2959f: Preparing
e2bdba96926e: Preparing
9a99bc5ffcc6: Preparing
91a7b1d2959f: Preparing
e2bdba96926e: Preparing
9a99bc5ffcc6: Preparing
91a7b1d2959f: Waiting
91a7b1d2959f: Upload complete
e2bdba96926e: Upload complete
9a99bc5ffcc6: Upload complete
$ docker plugin rm localhost:5000/lab/lablog:1.1
localhost:5000/lab/lablog:1.1
```

`docker plugin upgrade` replaces the plugin's `rootfs` and config and keeps its name and settings:

```console runnable
$ docker plugin upgrade --grant-all-permissions shipper localhost:5000/lab/lablog:1.1
the plugin must be disabled before upgrading
$ docker plugin disable shipper
shipper
$ docker plugin upgrade --grant-all-permissions shipper localhost:5000/lab/lablog:1.1 < /dev/null; echo exit $?
Upgrading plugin shipper:latest from localhost:5000/lab/lablog:1.0 to localhost:5000/lab/lablog:1.1
Plugin images do not match, are you sure? [y/N] exit 0
$ docker plugin inspect -f '{{.PluginReference}}' shipper
localhost:5000/lab/lablog:1.0
```

Even with `--grant-all-permissions`, the CLI asks again, because the new reference differs from the old one, tag included. With no answer, it did **nothing and exited 0**: a script that checks only the exit code believes it upgraded. Answered:

```console runnable
$ echo y | docker plugin upgrade --grant-all-permissions shipper localhost:5000/lab/lablog:1.1; echo exit $?
Upgrading plugin shipper:latest from localhost:5000/lab/lablog:1.0 to localhost:5000/lab/lablog:1.1
Plugin images do not match, are you sure? [y/N] 1.1: Pulling from localhost:5000/lab/lablog
Digest: sha256:517f1fffabccd8bc2d02b0dffea300a1809e71c6740a8fc2b56435079ca37b62
c382bcccc495: Waiting
c382bcccc495: Download complete
c382bcccc495: Complete
Upgraded plugin shipper:latest to localhost:5000/lab/lablog:1.1
exit 0
$ docker plugin inspect -f '{{.Name}} {{.PluginReference}} {{.Enabled}} {{json .Settings.Env}}' shipper
shipper:latest localhost:5000/lab/lablog:1.1 false ["CAPS=none","STORE=/var/lib/lablog"]
$ docker plugin upgrade --grant-all-permissions --skip-remote-check shipper localhost:5000/lab/lablog:1.0; echo exit $?
Upgrading plugin shipper:latest from localhost:5000/lab/lablog:1.1 to localhost:5000/lab/lablog:1.0
1.0: Pulling from localhost:5000/lab/lablog
Digest: sha256:cb89ec02c83895bf0e7d6b559e6db39c56e6d8cbc4b3bc952cecfdec5b8f58cd
a9d9ea555993: Already exists
a9d9ea555993: Complete
Upgraded plugin shipper:latest to localhost:5000/lab/lablog:1.0
exit 0
```

The alias, `CAPS=none` and the disabled state survived the upgrade. `--skip-remote-check` skips the question, and "upgrades" to any reference, here back to 1.0. The plugin stays disabled until `docker plugin enable shipper`.

## A plugin as the daemon's default

```console runnable
$ jq -c '{"log-driver", "log-opts"}' /etc/docker/daemon.json
{"log-driver":"shipper","log-opts":{"lab-prefix":"all"}}
$ docker info --format '{{.LoggingDriver}}'
shipper
```

After a restart the daemon's default driver is the plugin, with `lab-prefix=all` for every container that does not choose its own driver. Being the default is not a use: with no container running, the plugin disables, and then every container without its own `--log-driver` fails:

```console runnable
$ docker plugin disable shipper
shipper
$ docker run --name d1 busybox:1.37 echo by default
docker: Error response from daemon: error looking up logging plugin shipper: plugin shipper found but disabled

Run 'docker run --help' for more information
$ docker run --rm --log-driver json-file busybox:1.37 echo json-file wins
json-file wins
```

The daemon does not check the default when it starts. With `"log-driver": "lab/missing"`, a plugin that does not exist, it started normally and reported the name:

```console runnable
$ docker info --format '{{.LoggingDriver}}'
lab/missing
$ docker run --rm busybox:1.37 echo hi
docker: Error response from daemon: error looking up logging plugin lab/missing: plugin "lab/missing" not found

Run 'docker run --help' for more information
(took 15.0 s)
$ docker run --rm --log-driver local busybox:1.37 echo with local
with local
(took .5 s)
```

Every container that relies on the default now waits 15 seconds and fails, while those that name a driver run. A typo in `log-driver` does not show at restart; it shows when the first container starts.

## Windows

The docs are short: "Logging plugins are not currently supported on Windows." On Windows the built-in drivers, including `etwlogs`, are the only ones.

```quiz
id: plugin-names
question: "A logging plugin was installed with `docker plugin install registry.example.com/acme/shipper:2.1`, and no alias. Which `--log-driver` value works?"
options:
  - text: "`registry.example.com/acme/shipper:2.1`"
    correct: true
  - text: "`shipper`"
    why: "That is looked for as a legacy plugin named shipper, and fails after 15 seconds."
  - text: "`registry.example.com/acme/shipper`"
    why: "Without a tag the daemon looks for `:latest`, which is not installed."
explain: "The driver's name is the plugin's name, tag included unless it is latest. Install with `--alias` to get a short one."
```

```quiz
id: same-rootfs
question: "`docker plugin create acme/logs ./plugin` worked. You edit only `./plugin/config.json` and run `docker plugin create acme/logs-test ./plugin`. What happens?"
options:
  - text: "It fails with `content sha256:…: already exists`: the rootfs layer is the same as acme/logs's"
    correct: true
  - text: "It creates acme/logs-test with the new config"
    why: "The daemon refuses to store the same rootfs layer for a second plugin, whatever the config says."
  - text: "It replaces acme/logs"
    why: "A plugin is replaced only by `docker plugin upgrade`, and only from a registry."
explain: "Remove the first plugin, or change the rootfs, before creating another from the same folder."
```

```command
id: install-alias
question: "Install `localhost:5000/lab/lablog:1.0` as `shipper`, without being asked about privileges, without starting it, and with `CAPS` set to `none`."
accept:
  - docker plugin install --grant-all-permissions --alias shipper --disable localhost:5000/lab/lablog:1.0 CAPS=none
  - docker plugin install --alias shipper --grant-all-permissions --disable localhost:5000/lab/lablog:1.0 CAPS=none
  - docker plugin install --disable --alias shipper --grant-all-permissions localhost:5000/lab/lablog:1.0 CAPS=none
pattern: '^docker plugin install( (--grant-all-permissions|--alias[ =]shipper|--disable)){3} localhost:5000/lab/lablog:1\.0 CAPS=none$'
placeholder: docker plugin install …
```

## lablog.py

The whole plugin. `Handler.do_POST` answers the five calls; `consume` reads a container's FIFO frame by frame with `read_exact`, and `decode` takes each `LogEntry` apart; `load` and `encode` send stored lines back for `ReadLogs`, adding the newline to whole lines.

```python
@include shared/lablog.py
```

A plugin for real use would also send each line somewhere, batch and retry, and remove a container's store when it is removed. Nothing tells a logging plugin that a container was removed: `StopLogging` only means it stopped.

## Practice

```task
id: legacy-lablog
title: Ship a container's logs through a plugin
goal: |
  `lablog.py` is in `~/lab/m09/lablog`. Run it as a **legacy logging plugin** named `lablog`:

  - it listens on the socket that gives it that name, and logs to `~/lab/m09/lablog/plugin.log`
  - it keeps running after your command returns

  Then run `busybox` as `shipped`, not removed when it exits, with that plugin as its driver and the plugin's option `lab-prefix` set to `web`, running `echo shipped by a plugin`. Check that `docker logs shipped` prints the line.
setup: |
  @include shared/lablog.sh
hints:
  - "The plugin's arguments are the socket and the log file: `sudo python3 lablog.py SOCKET LOGFILE`, with `sudo` because `/run/docker/plugins` is root's."
  - "A legacy plugin named `lablog` listens on `/run/docker/plugins/lablog.sock`."
  - "`nohup … > /dev/null 2>&1 &` keeps it running."
checks:
  - name: The plugin listens on lablog.sock
    run: sudo test -S /run/docker/plugins/lablog.sock && sudo curl -s -X POST --unix-socket /run/docker/plugins/lablog.sock http://localhost/LogDriver.Capabilities
    expect: '{"Cap": {"ReadLogs": true}}'
  - name: shipped uses lablog with lab-prefix=web
    run: docker inspect -f '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "lab-prefix"}}' shipped
    expect: lablog web
  - name: The plugin received the line
    run: grep -q 'line="shipped by a plugin"' /home/learner/lab/m09/lablog/plugin.log && echo received
    expect: received
  - name: docker logs reads it back
    run: docker logs shipped
    expect: shipped by a plugin
solution: |
  cd /home/learner/lab/m09/lablog
  sudo nohup python3 lablog.py /run/docker/plugins/lablog.sock /home/learner/lab/m09/lablog/plugin.log > /dev/null 2>&1 &
  sleep 1
  docker run --name shipped --log-driver lablog --log-opt lab-prefix=web busybox echo shipped by a plugin
  docker logs shipped
```

```exercise
id: managed-lablog
title: Package lablog as a managed plugin
prompt: |
  `~/lab/m09/managed/rootfs` holds Python's Alpine image with `lablog.py` at `/lablog.py`. Write the `config.json` beside it so that `docker plugin create lab/shipper ~/lab/m09/managed` makes a working logging plugin:

  - it runs `python3 /lablog.py /run/docker/plugins/lablog.sock /dev/stdout`
  - it is a logging driver, and its socket is `lablog.sock`
  - it has no network
  - it has a variable `CAPS`, default `source`, that `docker plugin set` can change

  The checks create, enable and use the plugin.
file: /home/learner/lab/m09/managed/config.json
lang: json
starter: |
  {
    "description": "lablog as a managed plugin",
    "documentation": "https://docs.docker.com/engine/extend/plugins_logging/",
    "entrypoint": [],
    "interface": {
      "types": [],
      "socket": ""
    }
  }
before: |
  @include shared/lablog-rootfs.sh
checks:
  - name: The plugin is created and enabled
    run: docker plugin create lab/shipper /home/learner/lab/m09/managed >/dev/null && docker plugin enable lab/shipper >/dev/null && docker plugin inspect -f '{{.Enabled}}' lab/shipper
    expect: "true"
  - name: It is a logging driver with no network
    run: docker plugin inspect -f '{{json .Config.Interface.Types}} {{.Config.Network.Type}}' lab/shipper
    expect: '["docker.logdriver/1.0"] none'
  - name: A container's line reaches it and docker logs reads it back
    run: docker run --name shipcheck --log-driver lab/shipper busybox echo through a managed plugin >/dev/null && docker logs shipcheck
    expect: through a managed plugin
  - name: CAPS can be set
    run: sleep 1; docker plugin disable lab/shipper >/dev/null && docker plugin set lab/shipper CAPS=docs && docker plugin inspect -f '{{json .Settings.Env}}' lab/shipper
    expect: '["CAPS=docs"]'
solution: |
  {
    "description": "lablog as a managed plugin",
    "documentation": "https://docs.docker.com/engine/extend/plugins_logging/",
    "entrypoint": ["python3", "/lablog.py", "/run/docker/plugins/lablog.sock", "/dev/stdout"],
    "interface": {
      "types": ["docker.logdriver/1.0"],
      "socket": "lablog.sock"
    },
    "network": { "type": "none" },
    "env": [
      { "name": "CAPS", "description": "How to answer LogDriver.Capabilities", "settable": ["value"], "value": "source" }
    ]
  }
```

```mistakes Common mistakes
- **Answering Capabilities with `{"ReadLogs": true}`, as the docs show.** The daemon reads `{"Cap": {"ReadLogs": true}}`; anything else means its own cache serves `docker logs`.
- **Sending lines back from ReadLogs without their newline.** The daemon removed it on the way in, and prints what comes back as is.
- **Treating StartLogging as a container start.** `docker logs` on a stopped container calls it too, with a new FIFO.
- **Forgetting the last line.** A final line without a newline arrives as a partial piece with no last piece; write it out at StopLogging.
- **Expecting `docker create` to reject a plugin's options.** Only the plugin checks them, when the container starts.
- **Crashing on an empty body.** A retried call has one; answer with an error.
- **Relying on StopLogging to clean up after a crash.** A failed start or stop leaks its FIFO in `/run/docker/logging`.
- **Calling a managed plugin by the last part of its name.** Use the full name with its tag, or an alias.
- **Creating a second plugin from the same folder.** The same rootfs layer is refused; remove the first one.
- **Trusting the exit code of `docker plugin upgrade`.** Without an answer to its question it exits 0 and changes nothing.
- **Leaving a stale socket in /run/docker/plugins.** A socket nobody listens on makes every container wait 30 seconds before failing.
```
