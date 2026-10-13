---
id: logs-deep-dive
title: Logs in depth
summary: "`docker logs` is the first tool you reach for when something breaks. See exactly what Docker captures (PID 1's stdout and stderr, not `docker exec` and not files), how the daemon turns output into timestamped entries in a JSON file, split at 16 KB and kept without a newline when there is none, and pick exactly the lines you need with `-n`, `-t`, `--since`, `--until`, `-f` and the two streams. Then read the same logs through the API, raw and multiplexed, with `--details`, and learn when logs disappear and when `docker logs` can't read them at all."
minutes: 35
objectives:
  - "Explain what Docker captures: PID 1's stdout and stderr, not `docker exec` output and not files inside the container, and fix an application that logs to a file"
  - Read the entries the daemon writes, and predict their timestamps, their order, how long lines are split and what happens to a line without a newline
  - "Pick exactly the lines you need with `-n`, `-t`, `--since` and `--until` in every time format the CLI accepts, and separate stdout from stderr"
  - "Follow live output with `-f`, and predict when it stops on its own"
  - "Read logs through the API, raw and multiplexed, add `--details`, and know how long logs live and when `docker logs` can't read them"
sources:
  - title: View container logs
    url: https://docs.docker.com/engine/logging/
  - title: docker container logs
    url: https://docs.docker.com/reference/cli/docker/container/logs/
  - title: "Engine API: get container logs"
    url: https://docs.docker.com/reference/api/engine/latest/#tag/Container/operation/ContainerLogs
resources:
  - title: "Configure logging drivers"
    url: https://docs.docker.com/engine/logging/configure/
    kind: docs
    note: "Where logs go and how long they are kept. The next lesson."
  - title: "Customize log driver output: tags"
    url: https://docs.docker.com/engine/logging/log_tags/
    kind: reference
    note: "The templates `--log-opt tag` accepts, shown in this lesson with `--details`."
  - title: "Moby docker-v29.8.1: daemon/logger/copier.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/logger/copier.go
    kind: reference
    note: "Where each line gets its timestamp, and where long lines are split."
  - title: "Moby docker-v29.8.1: daemon/logs.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/logs.go
    kind: reference
    note: "ContainerLogs: the checks before reading, the tail value, and why follow is off for stopped containers."
  - title: "Moby docker-v29.8.1: client/internal/timestamp"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/client/internal/timestamp/timestamp.go
    kind: reference
    note: "Every time format `--since` and `--until` accept, and how each is read."
  - title: "The Twelve-Factor App: Logs"
    url: https://12factor.net/logs
    kind: article
    note: "The classic argument for treating logs as event streams on stdout, which is exactly what Docker expects."
---

## What Docker captures

"By default, `docker logs` shows the command's `STDOUT` and `STDERR`" (from the docs). The command is the container's main process, PID 1. Docker connects a pipe to its standard output and another to its standard error, reads both, and hands every line to the container's **logging driver**, which stores it. `docker logs` asks the daemon to read the lines back.

```diagram log-flow
```

The node's default driver:

```console runnable
$ docker info --format '{{.LoggingDriver}}'
json-file
```

`json-file` is the default: every line goes into a JSON file on the host. *Logging drivers and rotation* covers the other drivers and their options; this lesson reads logs with the default.

### Two streams, one log

A container that writes to both streams once a second:

```console runnable
$ docker run -d --name chatty busybox sh -c 'i=0; while true; do i=$((i+1)); echo "out $i"; echo "err $i" >&2; sleep 1; done' >/dev/null; sleep 3.5; docker logs chatty
out 1
err 1
err 2
out 2
out 3
err 3
out 4
err 4
```

`sh -c` runs a loop as PID 1. Each round prints `out N` on stdout and `err N` on stderr, with `>&2` sending `echo`'s output to file descriptor 2. After 3.5 seconds `docker logs chatty` printed both streams interleaved. Within one second, `out 1` came before `err 1`, but `err 2` before `out 2`. The two lines of a round are written at almost the same moment, and the order they land in is the order the daemon happened to store them; the section on timestamps shows why.

Where the log lives:

```console runnable
$ docker inspect -f '{{json .HostConfig.LogConfig}}' chatty; docker inspect -f '{{.LogPath}}' chatty
{"Type":"json-file","Config":{}}
/var/lib/docker/containers/627c0b5d94e13836bfdc428163bb53fb66a2a35440d2edb86764c63452fb11c6/627c0b5d94e13836bfdc428163bb53fb66a2a35440d2edb86764c63452fb11c6-json.log
```

| Field | Value | Meaning |
|---|---|---|
| `HostConfig.LogConfig.Type` | `json-file` | The driver this container uses, fixed when it was created. No `--log-driver` was given, so it is the daemon's default |
| `HostConfig.LogConfig.Config` | `{}` | The driver's options, from `--log-opt`. Empty means every option has its default, which for json-file is no size limit |
| `LogPath` | `/var/lib/docker/containers/<id>/<id>-json.log` | The file json-file writes, in the container's folder under the daemon's data root. Only file-based drivers fill it in |

The file itself, on the node (*Logging drivers and rotation* lists the rest of the container's folder):

```console runnable
$ head -4 $(docker inspect -f '{{.LogPath}}' chatty)
{"log":"out 1\n","stream":"stdout","time":"2026-10-01T11:56:46.46461888Z"}
{"log":"err 1\n","stream":"stderr","time":"2026-10-01T11:56:46.464618422Z"}
{"log":"err 2\n","stream":"stderr","time":"2026-10-01T11:56:47.467818297Z"}
{"log":"out 2\n","stream":"stdout","time":"2026-10-01T11:56:47.467887339Z"}
```

One JSON object per line, one line of output per object:

| Key | Example | Meaning |
|---|---|---|
| `log` | `"out 1\n"` | The bytes the process wrote, newline included, as a JSON string |
| `stream` | `"stdout"` | Which pipe they came from, `stdout` or `stderr` |
| `time` | `"2026-10-01T11:56:46.46461888Z"` | When the daemon read the line, in UTC with nanoseconds. Trailing zeros are dropped, so this one has eight digits (`.464618880`) |

Look at the first two entries. `out 1` is first in the file, but its time, `.464618880`, is later than `err 1`'s `.464618422`. Each stream has its own reader in the daemon, and each takes its own timestamp; the file order is just the order the two readers got to write.

### Not captured: `docker exec`

```console runnable
$ docker exec chatty echo from-exec; docker logs chatty 2>&1 | grep -c from-exec
from-exec
0
```

`docker exec` printed `from-exec` to the terminal, and `grep -c` counted 0 matches in the logs, stderr included (`2>&1`). An exec process gets its own stdout and stderr, connected to the `docker exec` client, not to the container's log.

A process started by exec can still write to the log, by writing to PID 1's stdout:

```console runnable
$ docker exec chatty sh -c 'echo to-pid1 > /proc/1/fd/1'; docker logs -n 4 chatty 2>/dev/null
out 4
to-pid1
```

`/proc/1/fd/1` is PID 1's file descriptor 1. Writing to it from an exec'd shell put `to-pid1` into the log, between `out 4` and the next lines. `-n 4` asked for the last four entries and `2>/dev/null` dropped the stderr ones, which is why only two are left (*Two streams in your shell* below). What those descriptors are:

```console runnable
$ docker exec chatty ls -l /proc/1/fd
total 0
lrwx------    1 root     root            64 Oct  1 11:56 0 -> /dev/null
l-wx------    1 root     root            64 Oct  1 11:56 1 -> pipe:[8740348]
l-wx------    1 root     root            64 Oct  1 11:56 2 -> pipe:[8740349]
```

| fd | Points to | Meaning |
|---|---|---|
| `0` | `/dev/null` | stdin. Without `-i`, the container's input is empty |
| `1` | `pipe:[8740348]` | stdout, the write end of a pipe whose read end is in the daemon (the number is the pipe's inode) |
| `2` | `pipe:[8740349]` | stderr, a second pipe |

`l-wx------` means the descriptor is open for writing only. Two different pipes, which is how the daemon knows which stream each line came from.

### Not captured: files

```console runnable
$ docker run -d --name filelog busybox sh -c 'mkdir -p /var/log; while true; do date >> /var/log/app.log; sleep 1; done' >/dev/null; sleep 3; docker logs filelog | wc -l; docker exec filelog tail -2 /var/log/app.log
0
Thu Oct  1 11:56:52 UTC 2026
Thu Oct  1 11:56:53 UTC 2026
```

The container appended the date to `/var/log/app.log` every second. `docker logs filelog` returned 0 lines, while `tail` inside the container shows the file filling up. A file is just a file; nothing in Docker reads it. "If your image runs a non-interactive process such as a web server or a database, that application may send its output to log files instead of `STDOUT` and `STDERR`" (from the docs).

The docs name two fixes used by official images. nginx links the files to the standard streams:

```console runnable
$ docker run --rm --entrypoint ls nginx:alpine -l /var/log/nginx/
total 0
lrwxrwxrwx    1 root     root            11 Sep 22 21:18 access.log -> /dev/stdout
lrwxrwxrwx    1 root     root            11 Sep 22 21:18 error.log -> /dev/stderr
```

`--entrypoint ls` replaced the image's entrypoint so the container just lists the folder. Both files are symbolic links: `access.log -> /dev/stdout` and `error.log -> /dev/stderr`. nginx opens `/var/log/nginx/access.log` as usual and ends up writing into its own stdout. httpd changes its configuration instead:

```console runnable
$ docker run --rm httpd:alpine grep -nE '^ *(ErrorLog|CustomLog) ' /usr/local/apache2/conf/httpd.conf
317:ErrorLog /proc/self/fd/2
346:    CustomLog /proc/self/fd/1 common
```

Line 317 sends the error log to `/proc/self/fd/2` and line 346 the access log to `/proc/self/fd/1`, the process's own stderr and stdout. "The official `httpd` driver changes the `httpd` application's configuration to write its normal output directly to `/proc/self/fd/1` (which is `STDOUT`) and its errors to `/proc/self/fd/2` (which is `STDERR`)" (from the docs, where "driver" means the image).

`/dev/stdout` is `/proc/self/fd/1`, so both fixes write to *the writing process's own* stdout. That is PID 1's pipe for the server and the workers it forks, but not for a process started with `docker exec`:

```console runnable
$ docker run -d --name fixed busybox sh -c 'mkdir -p /var/log; ln -sf /proc/1/fd/1 /var/log/app.log; while true; do date >> /var/log/app.log; sleep 1; done' >/dev/null; sleep 3; docker logs fixed; docker exec fixed readlink /var/log/app.log
Thu Oct  1 12:06:29 UTC 2026
Thu Oct  1 12:06:30 UTC 2026
Thu Oct  1 12:06:31 UTC 2026
Thu Oct  1 12:06:32 UTC 2026
/proc/1/fd/1
```

```console runnable
$ docker run -d --name fixed2 busybox sh -c 'mkdir -p /var/log; ln -sf /dev/stdout /var/log/app.log; while true; do date >> /var/log/app.log; sleep 1; done' >/dev/null; sleep 3; docker logs fixed2; docker exec fixed2 sh -c 'readlink /var/log/app.log; echo via-exec >> /var/log/app.log'; docker logs fixed2 | grep -c via-exec
Thu Oct  1 12:06:32 UTC 2026
Thu Oct  1 12:06:33 UTC 2026
Thu Oct  1 12:06:34 UTC 2026
Thu Oct  1 12:06:35 UTC 2026
/dev/stdout
via-exec
0
```

`fixed` links the file to `/proc/1/fd/1` and `fixed2` to `/dev/stdout`. Both containers' own loops reach the log. But in `fixed2`, an exec'd shell appending `via-exec` to the same file printed it on the exec's terminal (`via-exec`), and the log has 0 copies: `/dev/stdout` resolved to the exec'd shell's stdout. Link to `/proc/1/fd/1` when other processes, such as cron jobs or exec'd scripts, also write to the file.

```quiz
id: exec-output
question: "You run `docker exec web sh -c 'echo cache cleared'`. Where does `cache cleared` appear?"
options:
  - "In `docker logs web`, because every process in the container shares the log"
  - text: "Only in the terminal that ran `docker exec`. The log holds PID 1's stdout and stderr; an exec process has its own"
    correct: true
  - "In both places"
  - "Nowhere, because exec output is discarded"
explain: "`docker logs` counted 0 lines with `from-exec`. To reach the log from an exec process, write to `/proc/1/fd/1` or `/proc/1/fd/2`."
```

## From output to entries

Knowing how the daemon cuts output into entries explains every surprise `-t`, `-n` and `--since` produce later.

### When the timestamp is taken

`-t` (`--timestamps`) prints each entry's time in front of it:

```console runnable
$ docker logs -t -n 4 chatty
2026-10-01T11:56:52.488085341Z out 7
2026-10-01T11:56:52.488086091Z err 7
2026-10-01T11:56:53.488944342Z out 8
2026-10-01T11:56:53.488954217Z err 8
```

The time is not when the process wrote the line. It is when the daemon's reader found the line's newline:

```console runnable
$ docker run -d --name slow busybox sh -c 'printf "start "; sleep 3; echo end; sleep 1d' >/dev/null; sleep 5; docker inspect -f '{{.State.StartedAt}}' slow; docker logs -t slow
2026-10-01T11:56:53.922763134Z
2026-10-01T11:56:56.979966885Z start end
```

`slow` printed `start ` without a newline, slept 3 seconds, then printed `end` and a newline. The container started at `11:56:53.92` (`State.StartedAt`), but the entry `start end` is stamped `11:56:56.98`, three seconds later: the daemon kept the unfinished `start ` in its buffer until the newline arrived, and stamped the whole line then. This is the daemon's reader, one per stream (from the source, `daemon/logger/copier.go`):

```go
			for q := bytes.IndexByte(buf[p:n], '\n'); q >= 0; q = bytes.IndexByte(buf[p:n], '\n') {
				select {
				case <-c.closed:
					return
				default:
					msg := NewMessage()
					msg.Source = name
					msg.Line = append(msg.Line, buf[p:p+q]...)

					if hasMorePartial {
						msg.PLogMetaData = &types.PartialLogMetaData{ID: partialid, Ordinal: ordinal, Last: true}

						// reset
						partialid = ""
						ordinal = 0
						firstPartial = true
						hasMorePartial = false
					}
					if msg.PLogMetaData == nil {
						msg.Timestamp = time.Now().UTC()
					} else {
						msg.Timestamp = partialTS
					}
```

Each time a read leaves a newline in the buffer, the bytes before it become a message with `msg.Timestamp = time.Now().UTC()`, the daemon's clock in UTC, not the container's. The stdout reader and the stderr reader run separately, and each calls `time.Now()` on its own, which is why `err 1` in the file had an earlier time than `out 1` before it.

### Long lines

The buffer has a limit (from the source):

```go
const (
	// readSize is the maximum bytes read during a single read
	// operation.
	readSize = 2 * 1024

	// defaultBufSize provides a reasonable default for loggers that do
	// not have an external limit to impose on log line size.
	defaultBufSize = 16 * 1024
)
```

The daemon reads at most 2 KiB at a time (`readSize`) into a buffer of 16 KiB (`defaultBufSize`; a driver can ask for another size, json-file doesn't). When the buffer is full and holds no newline, its contents are stored as a **partial** entry:

```go
			if eof || (p == 0 && n == len(buf)) {
				if p < n {
					msg := NewMessage()
					msg.Source = name
					msg.Line = append(msg.Line, buf[p:n]...)

					// Generate unique partialID for first partial. Use it across partials.
					// Record timestamp for first partial. Use it across partials.
					// Initialize Ordinal for first partial. Increment it across partials.
					if firstPartial {
						msg.Timestamp = time.Now().UTC()
						partialTS = msg.Timestamp
						partialid = stringid.GenerateRandomID()
						ordinal = 1
						firstPartial = false
						totalPartialLogs.Inc(1)
					} else {
						msg.Timestamp = partialTS
					}
					msg.PLogMetaData = &types.PartialLogMetaData{ID: partialid, Ordinal: ordinal, Last: false}
					ordinal++
					hasMorePartial = true
```

The first piece gets `time.Now()`, and every later piece of the same line reuses it (`partialTS`). A line of 40,000 characters, then a short one:

```console runnable
$ docker run -d --name long busybox sh -c 'head -c 40000 /dev/zero | tr "\\0" a; echo; echo short' >/dev/null; sleep 1; f=$(docker inspect -f '{{.LogPath}}' long); wc -l < $f; jq -c '{len: (.log|length), nl: (.log|endswith("\n")), time}' $f
4
{"len":16384,"nl":false,"time":"2026-10-01T12:02:03.201028888Z"}
{"len":16384,"nl":false,"time":"2026-10-01T12:02:03.201028888Z"}
{"len":7233,"nl":true,"time":"2026-10-01T12:02:03.201028888Z"}
{"len":6,"nl":true,"time":"2026-10-01T12:02:03.202463888Z"}
```

`head -c 40000 /dev/zero | tr "\\0" a` makes 40,000 `a` characters; `echo` ends the line and `echo short` writes a second one. `jq` prints, for every entry in the file, the length of its `log` field, whether it ends with a newline, and its `time`. The long line became three entries: 16,384, 16,384 and 7,233 characters (7,232 and the newline), all with the same time `12:02:03.201028888`. Only the last ends in a newline. The file has 4 lines for 2 lines of output. The JSON writer adds the newline back only on a complete message or the last piece (from the source, `daemon/logger/jsonfilelog/jsonfilelog.go`):

```go
func marshalMessage(msg *logger.Message, extra json.RawMessage, buf *bytes.Buffer) error {
	logLine := msg.Line
	if msg.PLogMetaData == nil || (msg.PLogMetaData != nil && msg.PLogMetaData.Last) {
		logLine = append(msg.Line, '\n')
	}
	err := (&jsonlog.JSONLogs{
		Log:      logLine,
		Stream:   msg.Source,
		Created:  msg.Timestamp,
		RawAttrs: extra,
	}).MarshalJSONBuf(buf)
	if err != nil {
		return errors.Wrap(err, "error writing log message to buffer")
	}
	err = buf.WriteByte('\n')
	return errors.Wrap(err, "error finalizing log buffer")
}
```

How `docker logs` handles the pieces:

```console runnable
$ docker logs long | wc -lc; docker logs -n 1 long; docker logs -n 2 long | wc -c
        2     40007
short
7239
```

- **`wc -lc`** counted 2 lines and 40,007 bytes: 40,000 `a`, a newline, `short` and a newline. Without options, the pieces are printed back to back and the line is whole.
- **`-n 1`** printed `short`: one entry.
- **`-n 2`** printed 7,239 bytes: the last piece of the long line (7,233) and `short` (6). `-n` counts **entries**, not lines. The output started in the middle of the long line, with nothing to say so.

`-t` prints a timestamp in front of every entry, pieces included:

```console runnable
$ docker logs -t long | grep -o '20[0-9-]*T[0-9:.]*Z' ; docker logs -t long | head -c 40 ; echo
2026-10-01T12:02:03.201028888Z
2026-10-01T12:02:03.201028888Z
2026-10-01T12:02:03.201028888Z
2026-10-01T12:02:03.202463888Z
2026-10-01T12:02:03.201028888Z aaaaaaaaa
```

```console runnable
$ docker run -d --name long busybox sh -c 'head -c 40000 /dev/zero | tr "\\0" a; echo' >/dev/null; sleep 1; docker logs -t long | cut -c16400-16460
aaaaaaaaaaaaaaaa2026-10-01T12:04:30.075613262Z aaaaaaaaaaaaaa
```

Four timestamps for two lines of output: three for the pieces of the long line, all the same, and one for `short`. The second command cuts characters 16,400 to 16,460 out of another 40,000-character line: the timestamp sits in the middle of the `a` characters, at character 16,416. The first timestamp and its space take 31 characters, then come the 16,384 characters of the first piece, then the second piece's timestamp. Tools that split `-t` output on newlines and expect a timestamp at the start of every line, and nowhere else, break on long lines.

### Output without a newline

```console runnable
$ docker run -d --name nonl busybox printf 'no newline' >/dev/null; sleep 1; docker logs nonl | od -c; cat $(docker inspect -f '{{.LogPath}}' nonl); echo; docker logs -t nonl; echo '<end>'
0000000   n   o       n   e   w   l   i   n   e
0000012
{"log":"no newline","stream":"stdout","time":"2026-10-01T12:02:04.455563764Z"}

2026-10-01T12:02:04.455563764Z no newline<end>
```

`printf 'no newline'` wrote ten characters and exited. When a stream ends, the copier stores whatever is left as a partial entry (the `eof` case above), and the JSON writer adds no newline: the file has `"log":"no newline"`. `od -c` shows `docker logs` printing exactly the ten bytes, so the next thing in your terminal, `<end>` here, lands on the same line. Pipelines that count lines with `wc -l` miss such a last line.

```quiz
id: tail-entries
question: "A container printed one line of 40,000 characters, then the line `done`. With the default json-file driver, what does `docker logs -n 2` print?"
options:
  - "The whole 40,000-character line and `done`"
  - text: "The end of the long line, from a point in its middle, and `done`. The line was stored as three entries of at most 16 KiB, and `-n` counts entries"
    correct: true
  - "Only `done`, because the long line was dropped"
  - "An error, because the line is too long"
explain: "`-n 2` printed 7,239 bytes: the last piece (7,233 bytes, newline included) and `short`. `-n 1` printed only `short`."
```

## The last lines: `-n`

A container that prints ten lines, one a second, and exits:

```bash runnable
docker run -d --name ticker busybox sh -c 'for i in $(seq 1 10); do echo "tick $i"; sleep 1; done'
```

```console runnable
$ docker ps -a --filter name=ticker --format '{{.Names}} {{.Status}}'; docker logs -t ticker
ticker Exited (0) 1 second ago
2026-10-01T12:00:48.240947756Z tick 1
2026-10-01T12:00:49.247431465Z tick 2
2026-10-01T12:00:50.254947340Z tick 3
2026-10-01T12:00:51.259482716Z tick 4
2026-10-01T12:00:52.262850883Z tick 5
2026-10-01T12:00:53.270291717Z tick 6
2026-10-01T12:00:54.306449009Z tick 7
2026-10-01T12:00:55.310706426Z tick 8
2026-10-01T12:00:56.313990801Z tick 9
2026-10-01T12:00:57.317640302Z tick 10
```

`Exited (0)`: the container is stopped, and its log is all there. `-n` (long form `--tail`) takes a number of entries from the end:

```console runnable
$ docker logs -n 3 ticker; docker logs --tail 0 ticker | wc -l; docker logs ticker | wc -l; docker logs -n -1 ticker | wc -l; docker logs -n abc ticker | wc -l
tick 8
tick 9
tick 10
0
10
10
10
```

| Command | Lines | Why |
|---|---|---|
| `docker logs -n 3 ticker` | `tick 8` to `tick 10` | The last three entries |
| `docker logs --tail 0 ticker` | 0 | Zero entries. Useful with `-f`, as shown later |
| `docker logs ticker` | 10 | `-n` defaults to `all` |
| `docker logs -n -1 ticker` | 10 | A negative number means all |
| `docker logs -n abc ticker` | 10 | So does a value that isn't a number, without an error |

"Passing a negative number or a non-integer to `--tail` is invalid and the value is set to `all` in that case" (from the docs). "Invalid" here doesn't mean an error: the daemon turns the value into a number, and anything it can't parse becomes -1 (from the source, `daemon/logs.go`):

```go

	tailLines, err := strconv.Atoi(config.Tail)
	if err != nil {
		tailLines = -1
```

The log file reader then treats 0 as "nothing" and anything below 0 as "every file, from the start" (from the source, `daemon/logger/loggerutils/logfile.go`):

```go
	if config.Tail == 0 {
		w.fsopMu.RUnlock()
		return true
	}
```

```go
	if nLines <= 0 {
		for _, fo := range files {
			span.AddEvent("Open file", attribute.String("file", fo.Ref()))

			ra, err := fo.ReaderAt(ctx)
			if err != nil {
				return nil, err
			}
			out = append(out, ra)

		}
		return out, nil
	}
```

A typo such as `-n 1O` (letter O) prints the whole log. With a large log, that is a lot of output.

## Timestamps: `-t`

`-t` adds each entry's time in front of it, in UTC, with nanoseconds always nine digits long (from the source, `daemon/server/httputils/logstream/logstream.go`):

```go
// rfc3339NanoFixed is time.RFC3339Nano with nanoseconds padded using zeros to
// ensure the formatted time isalways the same number of characters.
const rfc3339NanoFixed = "2006-01-02T15:04:05.000000000Z07:00"
```

"To ensure that the timestamps are aligned the nano-second part of the timestamp will be padded with zero when necessary" (from the docs). The JSON file drops trailing zeros (`.46461888Z`), `docker logs -t` doesn't, so every timestamp it prints is 30 characters long and the text always starts at character 32. `cut -d' ' -f1` takes the timestamp and `cut -d' ' -f2-` the text, as the next commands do.

## A time window: `--since` and `--until`

`--since` keeps entries from a time on, `--until` entries up to a time. With the fifth tick's own timestamp:

```console runnable
$ t5=$(docker logs -t ticker | sed -n 5p | cut -d' ' -f1); echo $t5; docker logs --since $t5 ticker | tr '\n' ' '; echo; docker logs --until $t5 ticker | tr '\n' ' '; echo
2026-10-01T12:00:52.262850883Z
tick 5 tick 6 tick 7 tick 8 tick 9 tick 10
tick 1 tick 2 tick 3 tick 4 tick 5
```

`sed -n 5p` takes the fifth line of `docker logs -t`, and `cut` keeps its timestamp. `--since` returned `tick 5` to `tick 10` and `--until` returned `tick 1` to `tick 5`: **both ends are inclusive**, so an entry stamped exactly at the boundary is in both. To split a log into two parts without overlap, add a nanosecond to one of the bounds.

### Every format

The CLI turns the value into a Unix time before sending it (from the source, `client/internal/timestamp/timestamp.go`):

```go
// These are additional predefined layouts for use in Time.Format and Time.Parse
// with --since and --until parameters for `docker logs` and `docker events`
const (
	rFC3339Local     = "2006-01-02T15:04:05"           // RFC3339 with local timezone
	rFC3339NanoLocal = "2006-01-02T15:04:05.999999999" // RFC3339Nano with local timezone
	dateWithZone     = "2006-01-02Z07:00"              // RFC3339 with time at 00:00:00
	dateLocal        = "2006-01-02"                    // RFC3339 with local timezone and time at 00:00:00
)

// GetTimestamp tries to parse given string as golang duration,
// then RFC3339 time and finally as a Unix timestamp. If
// any of these were successful, it returns a Unix timestamp
// as string otherwise returns the given value back.
// In case of duration input, the returned timestamp is computed
// as the given reference time minus the amount of the duration.
func GetTimestamp(value string, reference time.Time) (string, error) {
	if d, err := time.ParseDuration(value); value != "0" && err == nil {
		return strconv.FormatInt(reference.Add(-d).Unix(), 10), nil
	}

	var format string
	// if the string has a Z or a + or three dashes use parse otherwise use parseinlocation
	parseInLocation := !strings.ContainsAny(value, "zZ+") && strings.Count(value, "-") != 3

	if strings.Contains(value, ".") {
		if parseInLocation {
			format = rFC3339NanoLocal
		} else {
			format = time.RFC3339Nano
		}
	} else if strings.Contains(value, "T") {
		// we want the number of colons in the T portion of the timestamp
		tcolons := strings.Count(value, ":")
		// if parseInLocation is off and we have a +/- zone offset (not Z) then
		// there will be an extra colon in the input for the tz offset subtract that
		// colon from the tcolons count
		if !parseInLocation && !strings.ContainsAny(value, "zZ") && tcolons > 0 {
			tcolons--
		}
		if parseInLocation {
			switch tcolons {
			case 0:
				format = "2006-01-02T15"
			case 1:
				format = "2006-01-02T15:04"
			default:
				format = rFC3339Local
			}
		} else {
			switch tcolons {
			case 0:
				format = "2006-01-02T15Z07:00"
			case 1:
				format = "2006-01-02T15:04Z07:00"
			default:
				format = time.RFC3339
			}
		}
	} else if parseInLocation {
		format = dateLocal
	} else {
		format = dateWithZone
	}

	var t time.Time
	var err error

	if parseInLocation {
		t, err = time.ParseInLocation(format, value, time.FixedZone(reference.Zone()))
	} else {
		t, err = time.Parse(format, value)
	}

	if err != nil {
		// if there is a `-` then it's an RFC3339 like timestamp
		if strings.Contains(value, "-") {
			return "", err // was probably an RFC3339 like timestamp but the parser failed with an error
		}
		if _, _, err := parseTimestamp(value); err != nil {
			return "", fmt.Errorf("failed to parse value as time or duration: %q", value)
		}
		return value, nil // unix timestamp in and out case (meaning: the value passed at the command line is already in the right format for passing to the server)
	}

	return fmt.Sprintf("%d.%09d", t.Unix(), int64(t.Nanosecond())), nil
}
```

Read in order:

1. **A Go duration** (`time.ParseDuration`): `30s`, `10m`, `1h30m`, `1.5h`. The result is now minus the duration, **in whole seconds** (`.Unix()` drops the fraction). `"0"` is excluded, because `0` is a valid Unix time.
2. **A date and time.** If the value contains `Z`, `z`, `+`, or three dashes (a date and a negative offset such as `-05:00`), the zone is in the value. Otherwise the value is read in the **client's** time zone (`time.FixedZone(reference.Zone())`), where `docker logs` runs, not where the daemon runs.
3. **A Unix time**, `seconds[.nanoseconds]`, passed through as it is.

| Value | Layout used | Meaning |
|---|---|---|
| `2026-10-01` | `2006-01-02` | Midnight at the start of that day, local time |
| `2026-10-01Z`, `2026-10-01+09:00` | `2006-01-02Z07:00` | Midnight, in the given zone |
| `2026-10-01T12` | `2006-01-02T15` | The start of that hour, local time |
| `2026-10-01T12:05` | `2006-01-02T15:04` | That minute, local time |
| `2026-10-01T12:05:30` | `2006-01-02T15:04:05` | That second, local time |
| `2026-10-01T12:05:30Z`, `…+09:00` | RFC 3339 | With a zone |
| `2026-10-01T12:05:30.5`, `…Z` | RFC 3339 with nanoseconds | Fractions, local time or with a zone |
| `1790856052`, `1790856052.25` | none, a Unix time | Seconds since 1970, UTC by definition |

The docs list "RFC3339Nano, `2006-01-02T15:04:05`, `2006-01-02T15:04:05.999999999`, `2006-01-02T07:00`, and `2006-01-02`" (from the docs). The code has no `2006-01-02T07:00` layout; the closest are `2006-01-02Z07:00`, a date with a zone, and `2006-01-02T15:04`, a time without seconds. The hour-only and minute-only forms aren't in the docs at all.

A Unix time, with and without a fraction:

```console runnable
$ t5=$(docker logs -t ticker | sed -n 5p | cut -d' ' -f1); s=$(python3 -c 'import sys,datetime;print(int(datetime.datetime.fromisoformat(sys.argv[1][:19]+"+00:00").timestamp()))' $t5); echo $s; docker logs --since $s ticker | tr '\n' ' '; echo; docker logs --since $s.990000000 ticker | tr '\n' ' '; echo
1790856052
tick 5 tick 6 tick 7 tick 8 tick 9 tick 10
tick 6 tick 7 tick 8 tick 9 tick 10
```

`python3` turned the fifth tick's time (`12:00:52.26`) into Unix seconds, without the fraction: `1790856052`, that is `12:00:52.000`. `--since 1790856052` returned `tick 5` onwards. `--since 1790856052.990000000`, 0.99 seconds later, started at `tick 6`. The docs: "When providing Unix timestamps enter seconds[.nanoseconds] … the optional .nanoseconds field is a fraction of a second no more than nine digits long" (from the docs).

A time without a zone is read in the client's zone:

```console runnable
$ t5=$(docker logs -t ticker | sed -n 5p | cut -d' ' -f1); tok=$(python3 -c 'import sys,datetime,zoneinfo;print(datetime.datetime.fromisoformat(sys.argv[1][:26]+"+00:00").astimezone(zoneinfo.ZoneInfo("Asia/Tokyo")).strftime("%Y-%m-%dT%H:%M:%S"))' $t5); echo $tok; TZ=Asia/Tokyo docker logs --since $tok ticker | tr '\n' ' '; echo; docker logs --since $tok ticker | wc -l; docker logs --since $tok+09:00 ticker | tr '\n' ' '; echo
2026-10-01T21:00:52
tick 5 tick 6 tick 7 tick 8 tick 9 tick 10
0
tick 5 tick 6 tick 7 tick 8 tick 9 tick 10
```

The fifth tick in Tokyo time is `21:00:52`. `TZ=Asia/Tokyo docker logs --since 2026-10-01T21:00:52` ran the client in Tokyo's zone and returned `tick 5` onwards. The same value without `TZ` returned **0** lines: the node's zone is UTC, so the client read it as 21:00:52 UTC, nine hours in the future. Adding the offset, `+09:00`, makes the value mean the same thing everywhere. When a script runs on a server and you copy a time from your laptop, give the zone.

Dates and hours:

```console runnable
$ d=$(date -u +%Y-%m-%d); docker logs --since $d ticker | wc -l; docker logs --until $d ticker | wc -l; docker logs --since $(date -u +%Y-%m-%dT%H) ticker | wc -l
10
0
10
```

`--since` today (`2026-10-01`, midnight UTC here) returned all 10 lines; `--until` today returned 0, since every tick is after midnight. `--since 2026-10-01T12`, the start of the current hour, returned 10.

Errors:

```console runnable
$ docker logs --since yesterday ticker; echo exit $?; docker logs --since 2026-13-01 ticker; echo exit $?; docker logs --since -1h ticker | wc -l
invalid value for "since": failed to parse value as time or duration: "yesterday"
exit 1
invalid value for "since": parsing time "2026-13-01": month out of range
exit 1
0
```

| Value | Result | Why |
|---|---|---|
| `yesterday` | `failed to parse value as time or duration: "yesterday"`, exit 1 | Not a duration, has no `-`, and isn't a number either |
| `2026-13-01` | `parsing time "2026-13-01": month out of range`, exit 1 | Has a `-`, so the parser's own error is returned (line 86 of the source) |
| `-1h` | 0 lines, no error | A negative duration: now minus minus one hour, one hour in the **future** |

### Relative times

A container that keeps printing, started six seconds before:

```bash runnable
docker run -d --name live busybox sh -c 'i=0; while true; do i=$((i+1)); echo "live $i"; sleep 1; done'
```

```console runnable
$ docker logs --since 2s live; echo ---; docker logs --until 2s live | tail -1; date -u +%T; docker logs -t -n 1 live
live 5
live 6
live 7
---
live 4
12:01:07
2026-10-01T12:01:07.386594376Z live 7
```

At `12:01:07`, `--since 2s` returned `live 5` to `live 7`, three lines for "two seconds". The CLI computed `12:01:07.x - 2s` and dropped the fraction: `12:01:05.000`. `live 5` was written at `12:01:05.37`, inside the window. `--until 2s` stopped at `live 4` (`12:01:04.37`, before `12:01:05.000`). Relative times can reach up to one second further back than you asked.

### How the daemon applies the window

The log file reader checks each entry (from the source, `daemon/logger/loggerutils/logfile.go`):

```go
		if !fwd.since.IsZero() {
			if msg.Timestamp.Before(fwd.since) {
				continue
			}
			// We've found our first message with a timestamp >= since. As message
			// timestamps might not be monotonic, we need to skip the since check for all
			// subsequent messages so we do not filter out later messages which happen to
			// have timestamps before since.
			fwd.since = time.Time{}
		}
		if !fwd.until.IsZero() && msg.Timestamp.After(fwd.until) {
			log.G(ctx).Debug("Log is newer than requested window, skipping remaining logs")
			return false
		}
```

- **`since`**: entries before it are skipped. Once one entry is at or after it, the check is switched off (`fwd.since = time.Time{}`), so an older timestamp later in the file (`err 1` before `out 1`, as in the file earlier) isn't lost.
- **`until`**: the first entry **after** it stops the reading. Everything after it is ignored, even an entry with an earlier time.

`-n` and a time window together: the reader takes the last entries for `-n` first, then applies the window to them:

```console runnable
$ t5=$(docker logs -t ticker | sed -n 5p | cut -d' ' -f1); docker logs -n 3 --since $t5 ticker | tr '\n' ' '; echo; docker logs -n 8 --since $t5 ticker | tr '\n' ' '; echo; docker logs -n 2 --until $t5 ticker | wc -l; docker logs --until $t5 ticker | tail -2 | tr '\n' ' '; echo
tick 8 tick 9 tick 10
tick 5 tick 6 tick 7 tick 8 tick 9 tick 10
0
tick 4 tick 5
```

With `t5` the fifth tick's time, `-n 3 --since $t5` printed the last three entries, all after `t5`. `-n 8 --since $t5` took the last eight entries (`tick 3` to `tick 10`) and the window dropped the two before `t5`. `-n 2 --until $t5` printed **nothing**: the last two entries are `tick 9` and `tick 10`, both after `t5`. To get the last lines before a time, `--until` alone and `tail` in the shell: `docker logs --until $t5 ticker | tail -2`.

```quiz
id: since-zone
question: "On a server whose time zone is UTC, `docker logs --since 2026-10-01T09:00 api` prints nothing, but you know the container logged at 9:30 Tokyo time that morning. Why?"
options:
  - "`--since` needs seconds in the time"
  - text: "A time without a zone is read in the client's zone, UTC here, so `09:00` means 18:00 Tokyo time. Use `2026-10-01T09:00+09:00`"
    correct: true
  - "The daemon only keeps logs for one hour"
  - "`--since` only takes durations such as `30m`"
explain: "The same `--since 2026-10-01T21:00:52` returned `tick 5` to `tick 10` with `TZ=Asia/Tokyo` and 0 lines without it. An offset such as `+09:00` or `Z` makes the value independent of the client."
```

## Following: `-f`

"The `docker logs --follow` command will continue streaming the new output from the container's `STDOUT` and `STDERR`" (from the docs). It prints the log as usual, then keeps the connection open and prints new entries as they arrive. In a terminal it runs until Ctrl-C; the commands here use `timeout` to stop it.

```console runnable
$ timeout 3 docker logs -f -n 2 live; echo exit $?
live 6
live 7
live 8
live 9
live 10
exit 143
```

`-n 2` printed the last two entries (`live 6`, `live 7`), then three new ones arrived during the three seconds. `timeout 3` sent SIGTERM and the exit status was 143, 128 + 15 for SIGTERM. (The node's `timeout` is BusyBox's; GNU `timeout` reports 124 instead.) `-f -n 0` is the usual way to watch only new lines: no history, then everything that comes.

### When `-f` stops by itself

On a container that has already stopped:

```console runnable
$ s=$EPOCHREALTIME; docker logs -f ticker | wc -l; echo "$s $EPOCHREALTIME" | awk '{printf "%.2f s\n", $2-$1}'
10
0.01 s
```

`docker logs -f ticker` printed the 10 lines and returned after 0.01 seconds. The daemon switches follow off when the container isn't running (from the source, `daemon/logs.go`):

```go
	cLog, cLogCreated, err := daemon.getLogger(ctr)
	if err != nil {
		return nil, false, err
	}
```

```go
	follow := config.Follow && !cLogCreated
	logs := logReader.ReadLogs(ctx, logger.ReadConfig{
		Since:  config.Since,
		Until:  config.Until,
		Tail:   tailLines,
		Follow: follow,
	})
```

`getLogger` returns the running container's driver, or creates a new one to read the files when there is none (`cLogCreated` true), which means the container isn't running. `follow := config.Follow && !cLogCreated` then turns follow off. A script that runs `docker logs -f` on a container that crashed returns at once instead of hanging.

On a container that exits while you follow:

```console runnable
$ docker run -d --name short busybox sh -c 'echo first; sleep 2; echo second' >/dev/null; s=$EPOCHREALTIME; docker logs -f short; echo exit $?; echo "$s $EPOCHREALTIME" | awk '{printf "%.2f s\n", $2-$1}'
first
second
exit 0
2.06 s
```

`short` printed `first`, waited 2 seconds, printed `second` and exited. `docker logs -f short` printed both and returned **when the container exited**, with exit status 0, 2.06 seconds after it started.

Restarting a container ends the follow too:

```console runnable
$ docker run -d --name loop busybox sh -c 'trap "exit 0" TERM; i=0; while true; do i=$((i+1)); echo "loop $i"; sleep 1; done' >/dev/null; sleep 2; (sleep 2; docker restart loop >/dev/null) & date -u +%T; timeout 10 docker logs -f -n 1 loop; echo exit $?; date -u +%T; docker ps --filter name=loop --format '{{.Names}} {{.Status}}'
12:04:21
loop 3
loop 4
loop 5
exit 0
12:04:24
loop Up 5 seconds
```

`loop` prints `loop N` every second, and `trap "exit 0" TERM` makes it exit at once on `docker restart`'s SIGTERM. The follow started at `12:03:09`, printed `loop 3` (the last entry, `-n 1`), `loop 4` and `loop 5`, and ended with status 0 at `12:03:12`, when the background `docker restart` stopped the container. The container was running again (`Up 5 seconds`), but the follow didn't come back. To watch a container across restarts, run `docker logs -f` in a loop, or use `docker events` (*Events*).

Removing a followed container ends it as well:

```console runnable
$ docker logs -f -n 0 loop > /home/learner/lab/follow.txt 2>&1 & sleep 3; docker rm -f loop >/dev/null; sleep 1; cat /home/learner/lab/follow.txt; jobs; wait; echo waited
loop 9
loop 10
loop 11
[1]+  Done                       docker logs -f -n 0 loop > /home/learner/lab/follow.txt 2>&1
waited
```

The follow ran in the background, writing to `follow.txt`. `docker rm -f loop` removed the container; the file has the three entries written in between, and `jobs` shows the follow as `Done`.

### `-f` with `--until`

`--until` in the future, while following:

```console runnable
$ date -u +%T; timeout 10 docker logs -t -f -n 0 --until -3s live; echo exit $?; date -u +%T
12:01:12
2026-10-01T12:01:13.423904670Z live 13
2026-10-01T12:01:14.428313046Z live 14
exit 0
12:01:15
```

At `12:01:12`, `--until -3s` asked for entries up to three seconds from now, `12:01:15` (whole seconds). The follow printed `live 13` and `live 14`, and returned with status 0 at `12:01:15`, when `live 15` arrived with a later time: the first entry after `until` stops the reading, as the source above showed. Nothing stops it before an entry arrives:

```console runnable
$ timeout 6 docker logs -f -n 0 --until -2s quiet; echo exit $?
exit 143
```

`quiet` (`sleep 1d`) prints nothing. With `--until -2s`, the follow was still waiting after 6 seconds and `timeout` killed it (143). `--until` ends a follow only when the container writes a later entry.

The docs' example of `--until` with `-f`:

```bash runnable
docker run --name test -d busybox sh -c "while true; do $(echo date); sleep 1; done"
date
docker logs -f --until=2s test
```

The docs show `docker logs -f --until=2s test` printing `16:40:00`, `16:40:01` and `16:40:02` right after `date` printed `16:40:00` (from the docs), as if it followed for two more seconds. `2s` is a duration, so it means **two seconds ago**:

```console runnable
$ date -u +%T; docker logs -t -f --until=2s live | tail -2; date -u +%T
12:01:21
2026-10-01T12:01:17.439423506Z live 17
2026-10-01T12:01:18.446370381Z live 18
12:01:21
```

At `12:01:21`, `docker logs -t -f --until=2s live` printed the log up to `live 18` (`12:01:18.44`, before `12:01:19.000`) and returned **at once**: the next entry, `live 19`, written a second after `live 18`, was already in the file and after the window. To follow for a while, use a future time (`--until -10s`) and make sure the container writes something after it, or stop the follow with `timeout`.

```quiz
id: follow-stopped
question: "A container crashed and is in the Exited state. A script runs `docker logs -f crashed`. What happens?"
options:
  - "It hangs until someone presses Ctrl-C"
  - text: "It prints the log and returns at once. The daemon turns follow off when the container isn't running"
    correct: true
  - "It fails with an error because the container is stopped"
  - "It starts the container to follow it"
explain: "`docker logs -f ticker` on an exited container returned after 0.01 seconds with all 10 lines. A followed container that exits, restarts or is removed ends the follow too."
```

```command
id: follow-new-cmd
question: Follow the container `web`, printing only lines it writes from now on, without its history.
accept:
  - docker logs -f -n 0 web
  - docker logs -n 0 -f web
  - docker logs --follow --tail 0 web
  - docker logs --tail 0 --follow web
  - docker logs -f --tail 0 web
  - docker logs -f --tail=0 web
  - docker container logs -f -n 0 web
pattern: '^docker (container )?logs ((-f|--follow) (-n|--tail)[ =]0|(-n|--tail)[ =]0 (-f|--follow)) web$'
```

## Two streams in your shell

`docker logs` writes the container's stdout entries to **its own** stdout and the stderr entries to its own stderr (from the source, `cli/command/container/logs.go`):

```go
func runLogs(ctx context.Context, dockerCli command.Cli, opts *logsOptions) error {
	c, err := dockerCli.Client().ContainerInspect(ctx, opts.container, client.ContainerInspectOptions{})
	if err != nil {
		return err
	}

	resp, err := dockerCli.Client().ContainerLogs(ctx, c.Container.ID, client.ContainerLogsOptions{
		ShowStdout: true,
		ShowStderr: true,
		Since:      opts.since,
		Until:      opts.until,
		Timestamps: opts.timestamps,
		Follow:     opts.follow,
		Tail:       opts.tail,
		Details:    opts.details,
	})
	if err != nil {
		return err
	}
	defer func() { _ = resp.Close() }()

	if c.Container.Config.Tty {
		_, err = io.Copy(dockerCli.Out(), resp)
	} else {
		_, err = stdcopy.StdCopy(dockerCli.Out(), dockerCli.Err(), resp)
	}
	return err
}
```

The CLI inspects the container first (so a wrong name fails before anything is read), asks for both streams (`ShowStdout: true, ShowStderr: true`; the CLI has no option to ask for one), and then:

- **Without a TTY**, `stdcopy.StdCopy` splits the response into `dockerCli.Out()` and `dockerCli.Err()`, stdout and stderr.
- **With a TTY** (`Config.Tty`, from `docker run -t`), `io.Copy` copies everything to stdout.

So your shell decides what to keep:

```console runnable
$ docker logs -n 4 chatty 2>/dev/null
out 12
out 13
```

```console runnable
$ docker logs -n 4 chatty >/dev/null
err 12
err 13
```

`-n 4` took the last four entries, two from each stream. `2>/dev/null` threw away the stderr half and left `out 12` and `out 13`; `>/dev/null` threw away the stdout half and left `err 12` and `err 13`. `-n` counts entries of both streams before your shell splits them.

The classic mistake:

```console runnable
$ docker logs chatty | grep -c err; docker logs chatty 2>&1 | grep -c err
err 1
err 2
err 3
err 4
err 5
err 6
err 7
err 8
err 9
err 10
err 11
err 12
err 13
0
13
```

`docker logs chatty | grep -c err` printed 13 `err` lines **and** a count of 0. The pipe carries only stdout. The stderr entries went straight to the terminal, past `grep`, which looked like matches; `grep` saw none of them. With `2>&1` first, both streams go into the pipe and `grep` counted 13.

Merging the streams loses their order:

```console runnable
$ docker logs -n 6 chatty 2>&1 | cat; docker logs -t -n 6 chatty 2>&1 | sort | cut -d' ' -f2-
err 11
out 11
out 12
err 12
out 13
err 13
out 11
err 11
out 12
err 12
out 13
err 13
```

With `2>&1 | cat`, `err 11` came before `out 11`, then `out 12` before `err 12`. The CLI writes the two streams through two separate descriptors and the order in which the shell's pipe receives them isn't guaranteed. Sorting `-t` output by its timestamp, then removing the timestamp (`cut -d' ' -f2-`), gives `out` before `err` in every second, the order the daemon stamped them. Saving everything to one file: `docker logs -t chatty > all.txt 2>&1`, and sort by the timestamps when the order matters.

```quiz
id: logs-grep
question: "`docker logs web | grep ERROR` finds nothing, but the errors are clearly there when you run `docker logs web`. Why?"
options:
  - grep cannot read Docker output
  - text: The errors are on stderr, which the pipe does not carry; add `2>&1` before the pipe
    correct: true
  - The logs are compressed
  - "`docker logs` needs `-f`"
explain: "`docker logs web 2>&1 | grep ERROR` searches both streams. Without it, the stderr lines go to the terminal past `grep` and look like matches."
```

## Containers with a TTY

`docker run -t` gives the container a terminal instead of two pipes. A terminal has one output, so stdout and stderr become one stream. The same commands, with and without `-t`:

```console runnable
$ docker run -d --name mix busybox sh -c 'echo to-out; echo to-err >&2; sleep 600' >/dev/null; docker run -d -t --name tty busybox sh -c 'echo to-out; echo to-err >&2; sleep 600' >/dev/null; sleep 1; docker logs tty 2>/dev/null | od -c; docker logs tty 2>&1 >/dev/null | wc -l
0000000   t   o   -   o   u   t  \r  \n   t   o   -   e   r   r  \r  \n
0000020
0
```

```console runnable
$ docker logs mix 2>/dev/null | od -c; cat $(docker inspect -f '{{.LogPath}}' tty)
0000000   t   o   -   o   u   t  \n
0000007
{"log":"to-out\r\n","stream":"stdout","time":"2026-10-01T12:01:59.489753178Z"}
{"log":"to-err\r\n","stream":"stdout","time":"2026-10-01T12:01:59.489784261Z"}
```

| | Without `-t` (`mix`) | With `-t` (`tty`) |
|---|---|---|
| `docker logs … 2>/dev/null` | `to-out\n` only; `to-err` was on stderr and was thrown away | `to-out\r\n` **and** `to-err\r\n`: both are on stdout |
| JSON file | `"stream":"stdout"` and `"stream":"stderr"` | `"stream":"stdout"` for both |
| Line ends | `\n` | `\r\n`: the terminal turns each newline into a carriage return and a newline, as a terminal does for the screen |

`docker logs tty 2>&1 >/dev/null | wc -l`, which counts only the lines on stderr, printed 0. With a TTY, `2>/dev/null` can't hide errors and `2>&1` changes nothing. The `\r` stays in the log, and a file saved from such a log has Windows line ends:

```console runnable
$ docker logs tty | grep -c 'to-out$'; docker logs tty | tr -d '\r' | grep -c 'to-out$'
0
1
```

`grep -c 'to-out$'` found 0 lines: `$` matches at the end of the line, and the line ends in `\r`, not `t`. After `tr -d '\r'` it found 1. Unless a program needs a terminal, run long-lived containers without `-t`.

```quiz
id: tty-streams
question: "A container was started with `docker run -d -t`. What does `docker logs app 2>/dev/null` print?"
options:
  - "Only what the app wrote to stdout"
  - text: "Everything the app wrote to either stream, with `\\r\\n` line ends: with a terminal there is a single stream, stored as stdout"
    correct: true
  - "Nothing, because TTY output isn't logged"
  - "Only what the app wrote to stderr"
explain: "With `-t`, `docker logs tty 2>/dev/null` printed `to-out` and `to-err`, each ending in `\\r\\n`, and nothing came out on stderr. The JSON file stamps both `stdout`."
```

## Extra attributes: `--details`

"The `docker logs --details` command will add on extra attributes, such as environment variables and labels, provided to `--log-opt` when creating the container" (from the docs). The driver options `labels`, `env` and `tag` (*Logging drivers and rotation* covers them and their `-regex` forms) choose what each entry carries:

```console runnable
$ docker run -d --name det --label team=shop --label owner='web team' --log-opt labels=team,owner -e ENVIRONMENT=prod -e SECRET=x --log-opt env=ENVIRONMENT busybox echo hello >/dev/null; sleep 1; docker logs --details det; docker logs det; cat $(docker inspect -f '{{.LogPath}}' det)
ENVIRONMENT=prod,owner=web+team,team=shop hello
hello
{"log":"hello\n","stream":"stdout","attrs":{"ENVIRONMENT":"prod","owner":"web team","team":"shop"},"time":"2026-10-01T12:02:00.699288637Z"}
```

`--log-opt labels=team,owner` names two of the container's labels and `--log-opt env=ENVIRONMENT` one of its environment variables; `SECRET` isn't named, so it isn't recorded. The JSON file keeps them in an `attrs` object on every entry. `docker logs` without `--details` prints only `hello`. With it, the attributes come first, then a space, then the line:

```go
func appendAttrs(dst []byte, attrs []backend.LogAttr) []byte {
	// Note this sorts attrs in-place. That is fine here - nothing else is
	// going to use Attrs or care about the order.
	slices.SortFunc(attrs, func(a, b backend.LogAttr) int {
		return cmp.Compare(a.Key, b.Key)
	})

	for i, pair := range attrs {
		if i > 0 {
			dst = append(dst, ',')
		}
		dst = append(dst, url.QueryEscape(pair.Key)...)
		dst = append(dst, '=')
		dst = append(dst, url.QueryEscape(pair.Value)...)
	}
	return dst
}
```

Sorted by name (`ENVIRONMENT` before `owner` before `team`: uppercase letters sort first), joined with commas, and each name and value **URL-encoded** with `url.QueryEscape`: the label `web team` became `web+team`. A script that parses `--details` output must decode it, `+` as a space and `%2F` as `/`:

```console runnable
$ docker run -d --name tagged --log-opt tag='{{.Name}}/{{.ImageName}}' busybox echo hi >/dev/null; sleep 1; docker logs --details tagged; cat $(docker inspect -f '{{.LogPath}}' tagged)
tag=tagged%2Fbusybox hi
{"log":"hi\n","stream":"stdout","attrs":{"tag":"tagged/busybox"},"time":"2026-10-01T12:02:01.883236804Z"}
```

`--log-opt tag='{{.Name}}/{{.ImageName}}'` set a tag from a template (from the docs, *Customize log driver output*). The file stores `"tag":"tagged/busybox"`, and `--details` prints `tag=tagged%2Fbusybox`.

## The logs API

`docker logs` is a client of one endpoint, `GET /containers/{name}/logs`. Called with curl on the daemon's socket, it shows what the CLI receives.

### The multiplexed stream

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -D - -o /dev/null 'http://localhost/v1.56/containers/mix/logs?stdout=1&stderr=1' | grep -i content-type
Content-Type: application/vnd.docker.multiplexed-stream
```

`-D -` prints the response headers, `-o /dev/null` throws the body away. For a container without a TTY, the body is `application/vnd.docker.multiplexed-stream`:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/v1.56/containers/mix/logs?stdout=1&stderr=1' | od -An -c
 001  \0  \0  \0  \0  \0  \0  \a   t   o   -   o   u   t  \n 002
  \0  \0  \0  \0  \0  \0  \a   t   o   -   e   r   r  \n
```

`od -An -c` prints every byte, `\0` for a zero byte and three octal digits for other unprintable ones. Each entry comes with an 8-byte header in front. The format, as the client describes it (from the source, `client/container_logs.go`):

```go
// The stream format on the response uses one of two formats:
//
//   - If the container is using a TTY, there is only a single stream (stdout)
//     and data is copied directly from the container output stream, no extra
//     multiplexing or headers.
//   - If the container is *not* using a TTY, streams for stdout and stderr are
//     multiplexed.
//
// The format of the multiplexed stream is defined in the [stdcopy] package,
// and as follows:
//
//	[8]byte{STREAM_TYPE, 0, 0, 0, SIZE1, SIZE2, SIZE3, SIZE4}[]byte{OUTPUT}
//
// STREAM_TYPE can be 1 for [Stdout] and 2 for [Stderr]. Refer to [stdcopy.StdType]
// for details. SIZE1, SIZE2, SIZE3, and SIZE4 are four bytes of uint32 encoded
// as big endian, this is the size of OUTPUT. You can use [stdcopy.StdCopy]
// to demultiplex this stream.
```

| Bytes | Here | Meaning |
|---|---|---|
| 1 | `001`, then `002` | The stream: 1 is stdout, 2 is stderr (0, stdin, isn't used; 3 carries the daemon's own errors) |
| 2 to 4 | `\0 \0 \0` | Always zero |
| 5 to 8 | `\0 \0 \0 \a` | The length of what follows, as a 32-bit big-endian number. `\a` is the byte 7 (the bell character): `to-out\n` is 7 bytes |
| 9 onwards | `t o - o u t \n` | The entry itself |

This is why the CLI can send each line to the right stream: `stdcopy.StdCopy` reads a header, then exactly that many bytes, and writes them to stdout or stderr according to byte 1. Programs that read the raw API without demultiplexing see these headers as garbage at the start of every line.

Only stderr, with timestamps:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/v1.56/containers/mix/logs?stderr=1&timestamps=1' | od -An -c | head -4
 002  \0  \0  \0  \0  \0  \0   &   2   0   2   6   -   1   0   -
   0   1   T   1   2   :   0   1   :   5   9   .   3   7   1   6
   4   3   3   0   3   Z       t   o   -   e   r   r  \n
```

The query asked for `stderr=1` only, and every frame has stream `002`. The length byte `&` is 38: a 30-character timestamp, a space and `to-err\n`. Each query parameter matches an option of `docker logs`:

| Parameter | CLI option |
|---|---|
| `stdout=1`, `stderr=1` | always both from the CLI; at least one is required |
| `timestamps=1` | `-t` |
| `tail=N` | `-n N`; the CLI doesn't send `all` |
| `since=`, `until=` | `--since`, `--until`, as a Unix time: the CLI converts the other formats before sending |
| `follow=1` | `-f` |
| `details=1` | `--details` |

### With a TTY: the raw stream

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -D - 'http://localhost/v1.56/containers/tty/logs?stdout=1&stderr=1' | grep -ai -e content-type -e to-
Content-Type: application/vnd.docker.raw-stream
to-out
to-err
```

For the `tty` container the body is `application/vnd.docker.raw-stream`: the bytes as they are, no headers, and `grep -a` found both lines as text.

API versions before 1.42 label both kinds `raw-stream` (from the source, `daemon/server/router/container/container_routes.go`):

```go
	contentType := types.MediaTypeRawStream
	if !tty && versions.GreaterThanOrEqualTo(httputils.VersionFromContext(ctx), "1.42") {
		contentType = types.MediaTypeMultiplexedStream
	}
	w.Header().Set("Content-Type", contentType)

	// if has a tty, we're not muxing streams. if it doesn't, we are. simple.
	// this is the point of no return for writing a response. once we call
	// WriteLogStream, the response has been started and errors will be
	// returned in band by WriteLogStream
	logstream.Write(ctx, w, msgs, logsConfig, !tty)
```

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -D - -o /dev/null 'http://localhost/v1.41/containers/mix/logs?stdout=1' | grep -i content-type
Content-Type: application/vnd.docker.raw-stream
```

At `/v1.41/`, the stream for `mix` was still multiplexed, but labelled `raw-stream`. Old clients have to know from the container's `Config.Tty`, as the CLI does, whether to demultiplex.

### Errors

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -w ' %{http_code}\n' 'http://localhost/v1.56/containers/mix/logs'
{"message":"must specify at least one of 'stdout' or 'stderr'"}
 400
```

No `stdout` or `stderr` parameter: status 400 and `must specify at least one of 'stdout' or 'stderr'`. The daemon checks the parameters before it starts streaming, because "once we call WriteLogStream, the response has been started and errors will be returned in band" (from the source):

```go
func (c *containerRouter) getContainersLogs(ctx context.Context, w http.ResponseWriter, r *http.Request, vars map[string]string) error {
	if err := httputils.ParseForm(r); err != nil {
		return err
	}

	// Args are validated before the stream starts because when it starts we're
	// sending HTTP 200 by writing an empty chunk of data to tell the client that
	// daemon is going to stream. By sending this initial HTTP 200 we can't report
	// any error after the stream starts (i.e. container not found, wrong parameters)
	// with the appropriate status code.
	stdout, stderr := httputils.BoolValue(r, "stdout"), httputils.BoolValue(r, "stderr")
	if !stdout && !stderr {
		return errdefs.InvalidParameter(errors.New("must specify at least one of 'stdout' or 'stderr'"))
	}
```

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -w ' %{http_code}\n' 'http://localhost/v1.56/containers/mix/logs?stdout=1&since=abc'; curl -s --unix-socket /var/run/docker.sock -w ' %{http_code}\n' 'http://localhost/v1.56/containers/nosuch/logs?stdout=1'
{"message":"invalid value for \"since\": invalid timestamp \"abc\": invalid seconds \"abc\": invalid syntax"}
 400
{"message":"No such container: nosuch"}
 404
```

`since=abc` failed with 400: the daemon accepts only Unix times (`ParseUnixTimestamp`), the conversion from other formats happens in the client. An unknown container gives 404 and `No such container: nosuch`, which `docker logs` prints as `Error response from daemon: No such container: …`.

`tail` follows the daemon's rules shown earlier:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/v1.56/containers/mix/logs?stdout=1&stderr=1&tail=1' | od -An -c; curl -s --unix-socket /var/run/docker.sock 'http://localhost/v1.56/containers/mix/logs?stdout=1&stderr=1&tail=-5' | od -An -c | head -2
 002  \0  \0  \0  \0  \0  \0  \a   t   o   -   e   r   r  \n
 001  \0  \0  \0  \0  \0  \0  \a   t   o   -   o   u   t  \n 002
  \0  \0  \0  \0  \0  \0  \a   t   o   -   e   r   r  \n
```

`tail=1` returned the last entry, `to-err`. `tail=-5` returned both entries, as `all` would.

### An experimental JSON format

API 1.54 added a way to get each entry as a JSON object (from the source):

```go
	var logFormat string
	// TODO(thaJeztah): this is currently experimental; there is no implementation
	// for this feature yet in the client, and the response struct is not yet part
	// of the API type definitions. Change this to API 1.55 once the remaining parts
	// are completed.
	if versions.GreaterThanOrEqualTo(httputils.VersionFromContext(ctx), "1.54") {
		// Opt-in through "format" query-arg or JSON stream "Accept" header if
		// set; wildcards ("*/*", "application/*") are not considered.
		logFormat = r.Form.Get("format")
		if logFormat != "" && logFormat != "json" {
			return errdefs.InvalidParameter(errors.New("unsupported log format"))
		}
		if logFormat == "" && contenttype.MatchAcceptStrict(r.Header, jsonTypes) != "" {
			logFormat = "json"
		}
	}
```

```go
	if logFormat == "json" {
		w.Header().Set("Content-Type", contenttype.Negotiate(r.Header, jsonTypes, types.MediaTypeNDJSON))
		logstream.WriteJSON(ctx, w, msgs, logsConfig)
		return nil
	}
```

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -D - 'http://localhost/v1.56/containers/mix/logs?stdout=1&stderr=1&timestamps=1&format=json' | grep -v -i -e '^date' -e '^api-version' -e '^docker-' -e '^ostype' -e '^server'
HTTP/1.1 200 OK
Content-Type: application/jsonl
Transfer-Encoding: chunked

{"Line":"to-out\n","Source":"stdout","Timestamp":"2026-10-01T12:01:59.371520428Z"}
{"Line":"to-err\n","Source":"stderr","Timestamp":"2026-10-01T12:01:59.371643303Z"}
```

`format=json` returned one object per entry, `Content-Type: application/jsonl`: the `Line`, its `Source` stream and its `Timestamp`, with no header bytes. The comment calls it experimental, the CLI doesn't use it, and the response isn't in the API's type definitions yet, so treat it as a preview.

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -w ' %{http_code}\n' 'http://localhost/v1.56/containers/mix/logs?stdout=1&format=text'; curl -s --unix-socket /var/run/docker.sock -D - -o /dev/null 'http://localhost/v1.53/containers/mix/logs?stdout=1&format=json' | grep -i content-type
{"message":"unsupported log format"}
 400
Content-Type: application/vnd.docker.multiplexed-stream
```

`format=text` failed with `unsupported log format`: `json` is the only value. At API 1.53 the parameter is ignored and the stream stays multiplexed. An `Accept` header asks for the same thing:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -H 'Accept: application/x-ndjson' 'http://localhost/v1.56/containers/det/logs?stdout=1&details=1'
{"Line":"hello\n","Source":"stdout","Timestamp":"2026-10-01T12:02:00.699288637Z","Attrs":[{"Key":"team","Value":"shop"},{"Key":"ENVIRONMENT","Value":"prod"},{"Key":"owner","Value":"web team"}]}
```

`Accept: application/x-ndjson` selected the JSON format without `format=json`. With `details=1`, `Attrs` is a list of `Key` and `Value` pairs, not URL-encoded (`"web team"`), and not sorted.

```quiz
id: mux-header
question: "Reading `GET /containers/api/logs?stdout=1&stderr=1` with a plain HTTP client, every line starts with 8 odd bytes, such as `002 \\0 \\0 \\0 \\0 \\0 \\0 \\a`. What are they?"
options:
  - "Corruption caused by a missing `Accept` header"
  - text: "The multiplexing header of a container without a TTY: the stream (2 is stderr), three zero bytes and the length of the entry (7)"
    correct: true
  - "The entry's timestamp, in binary"
  - "A checksum of the line"
explain: "`Content-Type: application/vnd.docker.multiplexed-stream` says so. `stdcopy.StdCopy` in Go demultiplexes it; a container with `-t` returns a raw stream without headers."
```

## How long logs live

Logs belong to the container, not to one run of it:

```console runnable
$ docker run -d --name life busybox sh -c 'echo started at $(date +%T)' >/dev/null; sleep 2; docker start life >/dev/null; sleep 2; docker restart life >/dev/null; sleep 1; docker logs life
started at 12:04:11
started at 12:04:13
started at 12:04:15
```

`life` prints the time it started and exits. `docker run`, `docker start` and `docker restart` each ran it once, and the log holds all three runs, in one file:

```console runnable
$ docker stop life >/dev/null; docker logs -t life; f=$(docker inspect -f '{{.LogPath}}' life); ls -l $f | awk '{print $5, $NF}' | sed 's|/[0-9a-f]\{64\}|/<id>|g'
2026-10-01T12:04:11.422112211Z started at 12:04:11
2026-10-01T12:04:13.514503587Z started at 12:04:13
2026-10-01T12:04:15.584589338Z started at 12:04:15
270 /var/lib/docker/containers/<id>/<id>-json.log
```

After `docker stop`, the log is still there: 3 entries, 270 bytes. Removing the container removes it:

```console runnable
$ f=$(docker inspect -f '{{.LogPath}}' life); docker rm life >/dev/null; docker logs life; echo exit $?; ls $(dirname $f) 2>&1 | sed 's|[0-9a-f]\{64\}|<id>|g'
Error response from daemon: No such container: life
exit 1
ls: /var/lib/docker/containers/<id>: No such file or directory
```

`docker rm` deleted the container's whole folder, log included: `No such container` and exit 1 from `docker logs`, and the folder no longer exists. A container started with `--rm` takes its log with it the moment it exits:

```console runnable
$ docker run --rm --name gone busybox echo bye; docker logs gone; echo exit $?
bye
Error response from daemon: No such container: gone
exit 1
```

`bye` was printed by the attached `docker run`, and by the time `docker logs gone` ran, there was nothing left. For a job whose output you may need later, skip `--rm`, or save the output first.

A container that was created but never started:

```console runnable
$ docker create --name fresh busybox echo hi >/dev/null; docker logs fresh; echo exit $?; docker inspect -f 'LogPath={{.LogPath}}' fresh | sed 's|/[0-9a-f]\{64\}|/<id>|g'; ls -l $(dirname $(docker inspect -f '{{.LogPath}}' fresh)) | awk 'NR>1 {print $5, $NF}' | sed 's|[0-9a-f]\{64\}|<id>|g'; s=$EPOCHREALTIME; docker logs -f fresh; echo "$s $EPOCHREALTIME" | awk '{printf "%.2f s\n", $2-$1}'
exit 0
LogPath=/var/lib/docker/containers/<id>/<id>-json.log
0 <id>-json.log
4096 checkpoints
2434 config.v2.json
1482 hostconfig.json
0.01 s
```

```console runnable
$ docker start fresh >/dev/null; sleep 1; docker logs fresh; docker inspect -f '{{.LogPath}}' fresh | sed 's|/[0-9a-f]\{64\}|/<id>|g'
hi
/var/lib/docker/containers/<id>/<id>-json.log
```

`docker logs fresh` printed nothing with status 0. The log file already exists, empty (0 bytes), next to the container's configuration. `-f` returned after 0.01 seconds, since the container isn't running. After `docker start`, the same file holds `hi`.

### When `docker logs` can't read

```console runnable
$ docker run -d --name nolog --log-driver none busybox echo hi >/dev/null; sleep 1; docker logs nolog; echo exit $?; docker inspect -f 'LogPath={{.LogPath}} {{json .HostConfig.LogConfig}}' nolog
Error response from daemon: configured logging driver does not support reading
exit 1
LogPath= {"Type":"none","Config":{}}
```

With `--log-driver none`, nothing is stored. `docker logs` fails with `configured logging driver does not support reading` and exit 1, and `LogPath` is empty (from the source, `daemon/logs.go`):

```go
	if ctr.HostConfig.LogConfig.Type == "none" {
		return nil, false, logger.ErrReadLogsNotSupported{}
	}
```

```go
// ErrReadLogsNotSupported is returned when the underlying log driver does not support reading
type ErrReadLogsNotSupported struct{}

func (ErrReadLogsNotSupported) Error() string {
	return "configured logging driver does not support reading"
}
```

Drivers that send logs to another system (syslog, journald, fluentd, and the rest) are read through a local copy, the dual logging cache, unless it is switched off with `cache-disabled`. *Syslog, journald, GELF and Fluentd* shows it.

The `local` driver stores entries in its own binary format:

```console runnable
$ docker run -d --name loc --log-driver local busybox sh -c 'echo one; echo two >&2' >/dev/null; sleep 1; docker logs -t loc; docker inspect -f 'LogPath={{.LogPath}}' loc; ls $(dirname $(docker inspect -f '{{.HostnamePath}}' loc))/local-logs
2026-10-01T12:04:31.199420345Z one
2026-10-01T12:04:31.199459887Z two
LogPath=
container.log
```

`docker logs` reads it like json-file, but `LogPath` is empty and the file is `local-logs/container.log` in the container's folder. Here `-t` shows `one` at `.472447507` printed before `two` at `.472427549`: the order is the order stored, not the order of the timestamps, with this driver too.

### Rotation and size

By default json-file never deletes anything. With `max-size` and `max-file` (*Logging drivers and rotation*), old entries are dropped, and `docker logs` can't show them:

```console runnable
$ docker run -d --name rot --log-opt max-size=10k --log-opt max-file=2 busybox sh -c 'seq 1 5000' >/dev/null; sleep 2; docker logs rot | head -1; docker logs rot | wc -l; ls -l $(dirname $(docker inspect -f '{{.LogPath}}' rot)) | grep json | awk '{print $5, $NF}' | sed 's|[0-9a-f]\{64\}|<id>|g'
4840
161
2025 <id>-json.log
10050 <id>-json.log.1
3004 config.v2.json
1512 hostconfig.json
```

`seq 1 5000` printed 5,000 lines. With files of at most 10 KB and at most 2 of them, `docker logs` returned 160 lines, starting at `4841`: the first 4,840 lines were deleted with the rotated files. Two files are left, `-json.log.1` (10,029 bytes, full) and `-json.log` (1,947 bytes, being written).

How big the JSON is compared with the output:

```console runnable
$ docker run -d --name big busybox seq 1 100000 >/dev/null; sleep 3; docker logs big | wc -c; stat -c %s $(docker inspect -f '{{.LogPath}}' big); tail -1 $(docker inspect -f '{{.LogPath}}' big)
588895
7566798
{"log":"100000\n","stream":"stdout","time":"2026-10-01T12:04:26.787280177Z"}
```

100,000 numbers are 588,895 bytes of output, and 7,568,039 bytes on disk, about 13 times more. Every short line carries `{"log":…,"stream":"stdout","time":"…"}`: the last entry, `100000`, is 77 bytes in the file for 7 bytes of output. A chatty container fills a disk faster than its output suggests.

```quiz
id: logs-lifetime
question: A container crashed during the night and is now in the Exited state. Can you still read what it printed?
options:
  - text: Yes, `docker logs` works on stopped containers until they are removed
    correct: true
  - No, logs are deleted when a container stops
  - Only with `-f`
  - Only if it was started with `--rm`
explain: "The log of `life` kept all three runs through `docker stop`, and was deleted by `docker rm`. `--rm` would have removed the container, and its log, as soon as it exited."
```

```quiz
id: none-driver
question: "`docker logs worker` fails with `configured logging driver does not support reading`. What is the most likely cause?"
options:
  - "The container is stopped"
  - text: "The container was started with `--log-driver none`, or with a remote driver whose local cache is switched off"
    correct: true
  - "The log file is larger than 100 MB"
  - "`docker logs` needs `--details` for this container"
explain: "`docker inspect -f '{{json .HostConfig.LogConfig}}' worker` shows the driver. With `none`, nothing was stored at all."
```

```command
id: logs-since-cmd
question: Show the log lines the container `api` wrote in the last 15 minutes, with timestamps.
accept:
  - docker logs -t --since 15m api
  - docker logs --since 15m -t api
  - docker logs --timestamps --since 15m api
  - docker container logs -t --since 15m api
  - docker logs --since=15m -t api
pattern: '^docker (container )?logs ((-t|--timestamps) --since[ =]15m|--since[ =]15m (-t|--timestamps)) api$'
```

```command
id: details-cmd
question: Show the last 20 log lines of `web` with the labels and environment variables recorded with each line.
accept:
  - docker logs --details -n 20 web
  - docker logs -n 20 --details web
  - docker logs --details --tail 20 web
  - docker logs --tail 20 --details web
  - docker container logs --details -n 20 web
pattern: '^docker (container )?logs (--details (-n|--tail)[ =]20|(-n|--tail)[ =]20 --details) web$'
```

```mistakes
- **Apps that log to files inside the container.** Docker never reads them; link the files to `/proc/1/fd/1` and `/proc/1/fd/2`, or configure the app to log to the console.
- **Expecting `docker exec` output in the logs.** Only PID 1's streams are captured, and a link to `/dev/stdout` points at the exec'd process's own stdout.
- **Piping `docker logs` without `2>&1`**, losing stderr while its lines look like matches on the screen.
- **Trusting merged output's order.** Sort `-t` output by timestamp when the order matters.
- **A time without a zone in `--since`.** It is read in the client's zone; add `Z` or an offset.
- **`-n` with a typo.** Anything that isn't a number shows the whole log, without an error.
- **Reading `-t` output line by line with long lines.** A line over 16 KiB is several entries, each with its own timestamp, in the middle of the line.
- **The docs' `-f --until=2s`.** It means two seconds ago and returns at once.
- **Expecting logs after `docker rm`, or from a `--rm` container.** Ship them elsewhere if you need them longer.
- **Containers with `-t` for services.** stdout and stderr merge, and every line ends in `\r\n`.
```

## Practice

```task
id: last5
title: The last five lines, with timestamps
goal: |
  Start `chatty` as shown in this lesson. Save its **last 5 lines**, from both streams, with timestamps, into `~/lab/m09/last5.txt`.
hints:
  - "`docker logs -t -n 5 chatty > ~/lab/m09/last5.txt 2>&1`"
checks:
  - name: The file has 5 timestamped lines from chatty
    run: wc -l < /home/learner/lab/m09/last5.txt | tr -d ' '; head -1 /home/learner/lab/m09/last5.txt
    match: '5\n\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{9}Z (out|err) \d+'
solution: |
  mkdir -p /home/learner/lab/m09
  docker run -d --name chatty busybox sh -c 'i=0; while true; do i=$((i+1)); echo "out $i"; echo "err $i" >&2; sleep 1; done'
  sleep 4
  docker logs -t -n 5 chatty > /home/learner/lab/m09/last5.txt 2>&1
```

```task
id: stderr-only
title: Only the errors
goal: |
  From the last **10** lines of `chatty`, save only the **stderr** lines into `~/lab/m09/err.txt`. The button below starts `chatty` if it is not running.
hints:
  - Send stdout to `/dev/null` and stderr to the file.
setup: |
  mkdir -p /home/learner/lab/m09
  docker inspect chatty >/dev/null 2>&1 || docker run -d --name chatty busybox sh -c 'i=0; while true; do i=$((i+1)); echo "out $i"; echo "err $i" >&2; sleep 1; done' >/dev/null
  docker start chatty >/dev/null; sleep 6
checks:
  - name: err.txt has only err lines, at most 10 and at least 4
    run: n=$(grep -c . /home/learner/lab/m09/err.txt); bad=$(grep -vc '^err [0-9]*$' /home/learner/lab/m09/err.txt); [ "$bad" = 0 ] && [ "$n" -ge 4 ] && [ "$n" -le 10 ] && echo ok
    expect: ok
solution: |
  docker logs -n 10 chatty 2> /home/learner/lab/m09/err.txt > /dev/null
```

```task
id: window
title: A time window
goal: |
  The button below starts `ticker`, which prints `tick 1` to `tick 10`, one a second, and waits until it is done. Using the timestamps from `docker logs -t` with `--since` and `--until`, save exactly the lines `tick 4` to `tick 7`, without timestamps, into `~/lab/m09/window.txt`.
hints:
  - "`docker logs -t ticker | grep 'tick 4$' | cut -d' ' -f1` gives the fourth tick's time."
  - Both ends of the window are inclusive.
setup: |
  mkdir -p /home/learner/lab/m09
  docker rm -f ticker >/dev/null 2>&1
  docker run -d --name ticker busybox sh -c 'for i in $(seq 1 10); do echo "tick $i"; sleep 1; done' >/dev/null
  sleep 11
checks:
  - name: window.txt has tick 4 to tick 7
    run: cat /home/learner/lab/m09/window.txt
    expect: |-
      tick 4
      tick 5
      tick 6
      tick 7
solution: |
  a=$(docker logs -t ticker | grep 'tick 4$' | cut -d' ' -f1)
  b=$(docker logs -t ticker | grep 'tick 7$' | cut -d' ' -f1)
  docker logs --since "$a" --until "$b" ticker > /home/learner/lab/m09/window.txt
```

```task
id: file-to-logs
title: A log file into docker logs
goal: |
  An application appends to `/var/log/app.log`. Start a container `applog` from `busybox` that runs the loop `while true; do date >> /var/log/app.log; sleep 1; done`, keeping `>> /var/log/app.log`, so that every line written to that file shows in `docker logs applog`, **including lines written by `docker exec`**.
hints:
  - Make `/var/log/app.log` a symbolic link before the loop starts.
  - "`/dev/stdout` is the stdout of whichever process opens it. `/proc/1/fd/1` is PID 1's, which is what Docker captures."
checks:
  - name: The dates show in docker logs
    run: sleep 2; [ "$(docker logs applog 2>&1 | grep -c UTC)" -ge 2 ] && echo ok
    expect: ok
  - name: A line written with docker exec shows too
    run: docker exec applog sh -c 'echo probe-from-exec >> /var/log/app.log'; sleep 1; docker logs applog 2>&1 | grep -q probe-from-exec && echo ok
    expect: ok
solution: |
  docker run -d --name applog busybox sh -c 'mkdir -p /var/log; ln -sf /proc/1/fd/1 /var/log/app.log; while true; do date >> /var/log/app.log; sleep 1; done'
```

```exercise
id: errors-script
title: Recent errors from both streams
prompt: |
  Write `errors.sh CONTAINER MINUTES`. It prints the lines containing `ERROR` that the container wrote in the last `MINUTES` minutes, from **both** streams, each with its timestamp.

  The checker starts a container `noisy` that prints two `ERROR` lines, one of them on stderr, between `INFO` lines.
file: /home/learner/lab/m09/errors.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: errors.sh CONTAINER MINUTES
lint:
  - name: Uses --since
    match: '--since'
before: |
  docker rm -f noisy >/dev/null 2>&1
  docker run -d --name noisy busybox sh -c 'echo "INFO start"; echo "ERROR disk full" >&2; echo "INFO ok"; echo "ERROR timeout"; sleep 1d' >/dev/null
  sleep 1
checks:
  - name: Two ERROR lines, with timestamps
    run: sh /home/learner/lab/m09/errors.sh noisy 5 | sed -E 's/^[0-9-]+T[0-9:.]+Z /TS /' | sort
    expect: |-
      TS ERROR disk full
      TS ERROR timeout
  - name: No INFO lines
    run: sh /home/learner/lab/m09/errors.sh noisy 5 | grep -c INFO
    expect: "0"
solution: |
  #!/bin/sh
  # usage: errors.sh CONTAINER MINUTES
  docker logs -t --since "${2}m" "$1" 2>&1 | grep ERROR
```
