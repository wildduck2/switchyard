---
id: daemon-logs-and-debug
title: Daemon logs and debugging
summary: "When the daemon itself misbehaves, refusing to start, failing pulls or hanging, the answer is in its own log, not in any container's. Find that log on each platform, read its lines and levels, turn on debug mode without a restart and read every API request it logs, set log-level and log-format and know what a reload does with them, check a configuration with dockerd --validate, and take goroutine stack dumps of dockerd and containerd."
minutes: 35
objectives:
  - Find the daemon's log on a systemd host, on Docker Desktop, on Windows and in the sandbox, and tell dockerd's lines from containerd's and from other output
  - Read a log line's time, level, message and fields, and know which API errors reach the log at the default level
  - Turn debug mode on and off with a reload, and read the API requests, request bodies and pull steps it logs
  - Set log-level and log-format, predict what a reload and a restart do with them and with debug, and check a configuration with dockerd --validate
  - Take goroutine stack dumps of dockerd and containerd with SIGUSR1, find the files, and read them for a stuck request
sources:
  - title: Read the daemon logs
    url: https://docs.docker.com/engine/daemon/logs/
  - title: Troubleshooting the Docker daemon
    url: https://docs.docker.com/engine/daemon/troubleshoot/
  - title: "dockerd: Daemon logging format"
    url: https://docs.docker.com/reference/cli/dockerd/#log-format
  - title: "dockerd: Configuration reload behavior"
    url: https://docs.docker.com/reference/cli/dockerd/#configuration-reload-behavior
resources:
  - title: "journalctl(1)"
    url: https://man7.org/linux/man-pages/man1/journalctl.1.html
    kind: reference
    note: "Filtering the journal by unit, time and boot, and following it."
  - title: "Moby docker-v29.8.1: daemon/server/middleware/debug.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/server/middleware/debug.go
    kind: reference
    note: "What debug mode logs for each API request: the body of JSON POST requests under 4 KB, with six key names masked."
  - title: "Moby docker-v29.8.1: daemon/command/daemon.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/command/daemon.go
    kind: reference
    note: "configureDaemonLogs (log-level, log-format, raw-logs at start), reloadConfig (the debug toggle) and supervisorOpts (containerd's level)."
  - title: "Moby docker-v29.8.1: daemon/internal/stack/stackdump.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/internal/stack/stackdump.go
    kind: reference
    note: "How SIGUSR1 names and writes the goroutine-stacks file."
  - title: "Docker CLI v29.8.1: cli/command/system/inspect.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/system/inspect.go
    kind: reference
    note: "The order in which `docker inspect` without --type looks for a name, and the /info call that decides whether swarm objects are tried."
  - title: "docker-signal"
    url: https://github.com/moby/docker-signal
    kind: tool
    note: "Sends the stack-dump event to dockerd on Windows, where there is no SIGUSR1."
---

## Where the log is

dockerd writes its log to its standard error and never picks a file itself; whatever starts it decides where that output goes. The docs list the usual places (from the docs):

| Operating system | Location |
| --- | --- |
| Linux | `journalctl -xu docker.service` (or `/var/log/syslog` or `/var/log/messages`, depending on the distribution) |
| macOS (Docker Desktop) | `~/Library/Containers/com.docker.docker/Data/log/vm/init.log` |
| Windows (WSL2) | `%LOCALAPPDATA%\Docker\log\vm\init.log` |
| Windows (Windows containers) | the Windows Event Log |

### On a systemd host

systemd starts dockerd from `docker.service` and keeps everything it writes in the journal. These commands weren't run in the sandbox, which has no systemd:

```bash
journalctl -xu docker.service                     # the docs' command: -u picks the unit, -x adds explanations where the journal has them
journalctl -u docker.service -f                   # follow new lines, like tail -f
journalctl -u docker.service --since "10 min ago" # only recent lines
journalctl -u docker.service -b                   # since the last boot
journalctl -u containerd.service                  # containerd's own unit
```

The last line matters because the packaged `docker.service` starts dockerd with `--containerd=/run/containerd/containerd.sock` (see *systemd and upgrades*): dockerd uses the containerd that `containerd.service` runs, so containerd's lines are in that unit's journal, not in Docker's.

### On Docker Desktop

The Engine runs inside Desktop's VM, and the docs say its lines go into `init.log` as JSON, one object per line, with a `"component"` field naming the service, and filter for `"component":"dockerd"` (from the docs). Check the names your version uses before you rely on that filter. On the Mac used for this course, counting components over the current and rotated files:

```console runnable
$ docker version --format '{{.Server.Platform.Name}}'
Docker Desktop 4.83.0 (234302)
$ cat ~/Library/Containers/com.docker.docker/Data/log/vm/init.log* | grep -o '"component":"[a-z-]*"' | sort | uniq -c | sort -rn
53622 "component":"apiproxy"
  16 "component":"containerd"
  10 "component":"trim"
   8 "component":"command"
   2 "component":"volume"
   2 "component":"mutagen-conduit"
```

There is no `dockerd` component at all. The Engine's lines are there under `command`:

```console runnable
$ cat ~/Library/Containers/com.docker.docker/Data/log/vm/init.log* | grep -m1 '"msg":"received task-delete event from containerd"'
{"component":"command","container":"d50414fd91d427a84103fa8a5a031db22003bd891882094a431cee608dca7b9f","level":"info","module":"libcontainerd","msg":"received task-delete event from containerd","namespace":"moby","time":"2026-09-30T17:22:10.361604889Z","topic":"/tasks/delete","type":{}}
```

That is a dockerd message (you'll see it in the sandbox's log below), with the component added. So on this version, `grep '"component":"command"'` finds the Engine's lines. Also from the docs: on Desktop you don't edit `daemon.json` by hand but through **Settings > Docker Engine**, and you can't send the daemon a signal for a stack dump; **Troubleshoot** collects diagnostics instead.

### In the sandbox

Your node has no systemd either. A script, `sandbox-dockerd`, plays its part: it starts dockerd and sends its output to `/var/log/dockerd.log`. The process tree shows who started whom:

```console runnable
$ cat /var/run/docker.pid; echo; ps -eo pid,ppid,args | grep -E '[d]ockerd|[c]ontainerd --config'
36
      1       0 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
      7       1 /bin/sh /usr/local/bin/sandbox-dockerd supervise
     36       7 dockerd
     64      36 /usr/bin/containerd --config /var/run/docker/containerd/containerd.toml
```

`/var/run/docker.pid` holds dockerd's PID, `36`. `ps -e` lists every process, not only yours. dockerd's parent is `sandbox-dockerd supervise` (PID 7), which runs under `docker-init`, the node's PID 1. dockerd itself started containerd (PID 64, parent 36): with no containerd running, dockerd runs its own "managed" containerd. Where each process's output goes is visible in `/proc`:

```console runnable
$ sudo ls -l /proc/$(cat /var/run/docker.pid)/fd/1 /proc/$(cat /var/run/docker.pid)/fd/2 /proc/$(pidof containerd)/fd/2
l-wx------ 1 root root 64 Oct 13 09:25 /proc/36/fd/1 -> /var/log/dockerd.log
l-wx------ 1 root root 64 Oct 13 09:25 /proc/36/fd/2 -> /var/log/dockerd.log
l-wx------ 1 root root 64 Oct 13 09:25 /proc/64/fd/2 -> /var/log/dockerd.log
```

File descriptors 1 and 2 are standard output and standard error. dockerd's both point at `/var/log/dockerd.log`, and containerd inherited the same file, so **the two daemons share one log**. `sandbox-dockerd logs N` prints its last N lines:

```console runnable
$ sandbox-dockerd logs 3
time="2026-09-30T17:49:32.003744676Z" level=info msg="cleaning up dead shim" id=f5fc2fb7fd36a4edc6f7c6925e11f21b8de9a34812de84b594aac256659fdaa3 namespace=moby
time="2026-09-30T17:49:32.230592343Z" level=error msg="Handler for POST /swarm/leave returned error" error-response="This node is not part of a swarm" method=POST module=api request-url="/v1.56/swarm/leave?force=1" status=503 vars="map[version:1.56]"
time="2026-09-30T17:58:28.226920883Z" level=info msg="image pulled" digest="sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8" remote="docker.io/library/alpine:3.22"
```

## Reading the log

### A line's parts

Four lines mark a normal start:

```console runnable
$ grep -E 'msg="(Starting up|Docker daemon|Daemon has completed initialization|API listen on /var/run/docker.sock)"' /var/log/dockerd.log
time="2026-10-13T09:23:18.162150549Z" level=info msg="Starting up"
time="2026-10-13T09:23:18.335377799Z" level=info msg="Docker daemon" commit=464cd50 containerd-snapshotter=true storage-driver=overlayfs version=29.8.1
time="2026-10-13T09:23:18.463952883Z" level=info msg="Daemon has completed initialization"
time="2026-10-13T09:23:18.463981174Z" level=info msg="API listen on /var/run/docker.sock"
```

Each line is `key=value` pairs in the text format:

- `time` is when it was logged: RFC 3339 with nanoseconds, and `Z` for UTC.
- `level` is how serious it is: `debug`, `info`, `warning` or `error` in these logs (the setting is spelled `warn`; the line says `warning`).
- `msg` is the message. Quotes are added when the value has spaces or other special characters.
- Everything after `msg` is a field that says what the message is about, in alphabetical order. The `Docker daemon` line gives the build: `commit=464cd50`, `containerd-snapshotter=true` (images are stored by containerd's snapshotter), `storage-driver=overlayfs` and `version=29.8.1`.

`Starting up` is the first line dockerd writes; `API listen on /var/run/docker.sock` is when it starts answering clients. The 302 ms between them, here, is the time a `docker` command would have waited.

### Lines that aren't dockerd's

On your node the file starts with dockerd's own lines. The script that starts it writes nothing there itself:

```console runnable
$ head -3 /var/log/dockerd.log
time="2026-10-13T09:23:18.162150549Z" level=info msg="Starting up"
time="2026-10-13T09:23:18.162614507Z" level=info msg="containerd not running, starting managed containerd"
time="2026-10-13T09:23:18.163597966Z" level=info msg="started new containerd process" address=/var/run/docker/containerd/containerd.sock binary=/usr/bin/containerd module=supervisor pid=64
```

Plain lines still get in. When dockerd can't start, it prints the reason a second time, as a bare `failed to start daemon: …` line after its last log line. Go's HTTP server prints its own complaints, such as `http2: server: error reading preface from client`, with a plain date in front. Only lines that start with `time=` are log lines, so count levels with `grep -o`, which skips the rest:

```console runnable
$ grep -o 'level=[a-z]*' /var/log/dockerd.log | sort | uniq -c
      1 level=error
    103 level=info
      3 level=warning
```

Most of those 103 `info` lines are containerd's. Its start is in the same file:

```console runnable
$ grep -m2 -E 'msg="(starting containerd|containerd successfully booted in [0-9.]*s)"' /var/log/dockerd.log; grep -c 'msg="loading plugin"' /var/log/dockerd.log
time="2026-10-13T09:23:18.183237716Z" level=info msg="starting containerd" revision=1294c24a7da8e5a793ed378161673abe94118892 version=v2.3.5
time="2026-10-13T09:23:18.199679966Z" level=info msg="containerd successfully booted in 0.017195s"
64
```

containerd v2.3.5 logged a `loading plugin` line for each of its 64 plugins (some followed by `skip loading plugin` with the reason) and booted in 17 ms. The warnings are all from this startup:

```console runnable
$ grep 'level=warning' /var/log/dockerd.log | cut -c1-200
time="2026-10-13T09:23:18Z" level=warning msg="Configuration migrated from version 2, use `containerd config migrate` to avoid migration" t="20.416µs"
time="2026-10-13T09:23:18.183467049Z" level=warning msg="failed check for fsverity support" error="enable fsverity failed: operation not supported" path=/var/lib/docker/containerd/daemon/io.containerd
time="2026-10-13T09:23:18.240747424Z" level=warning msg="failed check for fsverity support" error="enable fsverity failed: operation not supported" path=/var/lib/docker/plugins/storage
```

The first is containerd saying the configuration file dockerd wrote for it is in the old version 2 format; it's the only line here whose time has no fractional seconds. The other two say that the filesystem doesn't support fs-verity, a kernel feature for checking file contents; going by the paths, once for containerd's content store and once for dockerd's plugin storage. Neither stops anything. Learn the warnings a healthy daemon prints on your hosts, so the new ones stand out.

### Which errors are logged

An API request that fails with a 5xx status is logged at `error` level. This node isn't in a swarm, so leaving one fails with 503:

```console runnable
$ docker swarm leave --force; echo rc=$?; tail -n 1 /var/log/dockerd.log
Error response from daemon: This node is not part of a swarm
rc=1
time="2026-09-30T17:58:28.279027383Z" level=error msg="Handler for POST /swarm/leave returned error" error-response="This node is not part of a swarm" method=POST module=api request-url="/v1.56/swarm/leave?force=1" status=503 vars="map[version:1.56]"
```

The line is `Handler for <method> <route> returned error`, and its fields give the whole story: `error-response` is the message the client got, `request-url` the path with its query (`?force=1` is `--force`), `status` the HTTP status, `vars` the values taken from the path, and `module=api` says it came from the API server. The `/v1.56` in the path is the API version the client negotiated.

A 4xx error, which means the request was wrong, isn't logged at all at the default level:

```console runnable
$ n=$(wc -l < /var/log/dockerd.log); docker inspect nosuch-container > /dev/null; echo rc=$?; tail -n +$((n+1)) /var/log/dockerd.log | wc -l
error: no such object: nosuch-container
rc=1
0
```

The trick in that command, `n=$(wc -l < file)` then `tail -n +$((n+1))`, prints only the lines added after it began; you'll see it again below. Zero lines: the client said `no such object`, the log said nothing. This is the source, from `daemon/server/server.go`:

```go
			if statusCode >= http.StatusInternalServerError {
				log.G(ctx).WithFields(log.Fields{
					"module":         "api",
					"method":         route.Method(),
					"request-url":    r.RequestURI,
					"vars":           vars,
					"error-response": err,
					"status":         statusCode,
				}).Errorf("Handler for %s %s returned error", route.Method(), route.Path())
			}
```

A failed pull is a 5xx, and the daemon logs what it tried:

```console runnable
$ n=$(wc -l < /var/log/dockerd.log); docker pull 127.0.0.1:5999/nothing:1; echo rc=$?; tail -n +$((n+1)) /var/log/dockerd.log
Error response from daemon: failed to resolve reference "127.0.0.1:5999/nothing:1": failed to do request: Head "https://127.0.0.1:5999/v2/nothing/manifests/1": dial tcp 127.0.0.1:5999: connect: connection refused
rc=1
time="2026-09-30T18:04:03.583598885Z" level=info msg="host will try HTTPS first since it is configured for HTTP with a TLS configuration, consider changing host to HTTPS or removing unused TLS configuration" host="127.0.0.1:5999"
time="2026-09-30T18:04:03.584138885Z" level=info msg="fetch failed" error="failed to do request: Head \"https://127.0.0.1:5999/v2/nothing/manifests/1\": dial tcp 127.0.0.1:5999: connect: connection refused" host="127.0.0.1:5999" method=HEAD url="https://127.0.0.1:5999/v2/nothing/manifests/1"
time="2026-09-30T18:04:03.585946177Z" level=error msg="Handler for POST /images/create returned error" error-response="failed to resolve reference \"127.0.0.1:5999/nothing:1\": failed to do request: Head \"https://127.0.0.1:5999/v2/nothing/manifests/1\": dial tcp 127.0.0.1:5999: connect: connection refused" method=POST module=api request-url="/v1.56/images/create?fromImage=127.0.0.1%3A5999%2Fnothing&tag=1" status=500 vars="map[version:1.56]"
```

Nothing listens on port 5999. The first line explains the `https://` in the error: a registry on a loopback address is allowed plain HTTP, but the client still tries HTTPS first. `fetch failed` gives the exact URL (`HEAD .../v2/nothing/manifests/1`, the manifest of tag `1`) and the network error. The last line, cut here, repeats the error the client printed.

The same file has a line for requests the client gave up on, at `info` level, with status 499 (from the source):

```go
		if err := handlerFunc(ctx, w, r, vars); err != nil {
			if r.Context().Err() != nil {
				// Request is canceled, and client likely went away. Don't attempt
				// to write JSON body, but log for debugging. Log the status as
				// "499 Client Closed Request", which is non-standard, but aligns
				// with NGINX and CloudFlare.
				w.WriteHeader(statusClientClosedRequest) // for OTEL/metrics
				log.G(ctx).WithFields(log.Fields{
					"module":      "api",
					"method":      route.Method(),
					"request-url": r.RequestURI,
					"vars":        vars,
					"error":       err,
					"status":      statusClientClosedRequest,
				}).Info("request cancelled by client")
				return
```

It appears only when the handler returns an error after the client left. It didn't appear for the three ways tried here: stopping `docker logs -f` after 2 seconds, and cutting off `POST /containers/dl-w/wait` and `POST /containers/dl-w/stop?t=10` after 2 seconds with `curl --max-time 2`. Those handlers returned no error. The stop even carried on without its client (debug mode, covered next, was on for this test, which is why the request itself is logged):

```console runnable
$ curl -s --max-time 2 --unix-socket /var/run/docker.sock -X POST 'http://localhost/v1.56/containers/dl-w/stop?t=10'; echo rc=$?; sleep 1; grep -E 'dl-w/stop' /var/log/dockerd.log | cut -c1-260
rc=28
time="2026-09-30T18:00:15.009993085Z" level=debug msg="handling POST request" method=POST module=api request-url="/v1.56/containers/dl-w/stop?t=10" vars="map[name:dl-w version:1.56]"
$ sleep 10; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' dl-w; grep -E 'cancelled by client' /var/log/dockerd.log | tail -n 1
exited 137
```

`rc=28` is curl's timeout. `sleep` as PID 1 ignores SIGTERM, so ten seconds later the daemon killed the container (exit code 137) as asked, although nobody was waiting for the answer. Pressing Ctrl-C on a `docker stop` doesn't cancel it.

```command
id: journal-follow
question: "On an Ubuntu server, follow the Docker daemon's log as new lines arrive."
accept:
  - journalctl -u docker.service -f
  - journalctl -u docker -f
  - journalctl -fu docker
  - journalctl -fu docker.service
  - sudo journalctl -u docker.service -f
  - sudo journalctl -u docker -f
pattern: '^(sudo )?journalctl (-u docker(\.service)? -f|-f -u docker(\.service)?|-fu docker(\.service)?|--unit[ =]docker(\.service)? (-f|--follow))$'
placeholder: journalctl …
```

```quiz
id: api-errors-logged
question: "At the default log level, which failed request leaves a line in the daemon's log?"
options:
  - text: "A pull from a registry that refuses the connection"
    correct: true
  - text: "`docker inspect` of a name that doesn't exist"
    why: "That is a 404. 4xx errors are the client's mistake and aren't logged at info level; debug mode logs them."
  - text: "`docker run` with a Content-Type the API doesn't accept"
    why: "That is a 400, also not logged at info level."
  - text: "None: failed requests are only reported to the client"
    why: "Requests that fail with 500 or more are logged at error level with the method, path, status and message."
explain: "The pull failed with a 500, so `Handler for POST /images/create returned error` was logged, after the `fetch failed` line with the URL."
```

## Debug mode

Debug mode adds the `debug` level to the log: every API request, and many details of what the daemon does for each. It's off by default:

```console runnable
$ docker info -f '{{.Debug}} {{.LoggingDriver}}'; grep -c debug /etc/docker/daemon.json
false json-file
0
$ docker info | grep -E '^ ?Debug Mode'
 Debug Mode: false
 Debug Mode: false
```

`docker info` prints `Debug Mode` twice, once in the Client section and once in the Server section. `{{.Debug}}` is the server's.

### Turning it on with a reload

The docs' way is `"debug": true` in `daemon.json` and a SIGHUP, which makes dockerd reload its configuration (from the docs). `debug` is one of the settings a reload applies (see *daemon.json*), so no container stops. `jq` adds the key; `sudo sandbox-dockerd reload` is `kill -HUP` to the PID in `/var/run/docker.pid`:

```console runnable
$ jq '. + {"debug": true}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "debug": true
}
$ sudo sandbox-dockerd reload; sleep 1; tail -n 2 /var/log/dockerd.log
time="2026-09-30T17:58:28.573866508Z" level=info msg="Got signal to reload configuration" config-file=/etc/docker/daemon.json
time="2026-09-30T17:58:28.580671925Z" level=info msg="Reloaded configuration" config="{\"pidfile\":\"/var/run/docker.pid\",\"data-root\":\"/var/lib/docker\",\"exec-root\":\"/var/run/docker\",\"group\":\"docker\",\"proxies\":{},\"max-concurrent-downloads\":3,\"max-concurrent-uploads\":5,\"max-download-attempts\":5,\"shutdown-timeout\":15,\"debug\":true,\"hosts\":[\"unix:///var/run/docker.sock\"],\"swarm-default-advertise-addr\":\"\",\"swarm-raft-heartbeat-tick\":0,\"swarm-raft-election-tick\":0,\"metrics-addr\":\"\",\"log-level\":\"info\",\"log-format\":\"text\",\"host-gateway-ips\":[\"172.17.0.1\"],\"default-stop-timeout\":10,\"log-driver\":\"json-file\",\"mtu\":1500,\"ip\":\"0.0.0.0\",\"icc\":true,\"iptables\":true,\"ip6tables\":true,\"ip-forward\":true,\"ip-masq\":true,\"userland-proxy\":true,\"userland-proxy-path\":\"/usr/bin/docker-proxy\",\"default-address-pools\":{\"Values\":null},\"network-control-plane-mtu\":1500,\"registry-mirrors\":[\"http://mirror:5000\"],\"experimental\":false,\"containerd\":\"/var/run/docker/containerd/containerd.sock\",\"builder\":{\"GC\":{},\"Entitlements\":{}},\"containerd-namespace\":\"moby\",\"containerd-plugin-namespace\":\"plugins.moby\",\"default-runtime\":\"runc\",\"cdi-spec-dirs\":[\"/etc/cdi\",\"/var/run/cdi\"],\"nri-opts\":{},\"min-api-version\":\"1.40\",\"seccomp-profile\":\"builtin\",\"default-shm-size\":67108864,\"default-ipc-mode\":\"private\",\"default-cgroupns-mode\":\"private\",\"resolv-conf\":\"/etc/resolv.conf\"}"
```

The second line is cut here; it goes on to print the daemon's whole configuration after the reload, as JSON inside the `config` field. `sed` can take it out for `jq`:

```console runnable
$ sudo sandbox-dockerd reload; sleep 1; tail -n 1 /var/log/dockerd.log | sed 's/.*config="//; s/"$//; s/\\"/"/g' | jq -c 'keys | length'
46
$ tail -n 1 /var/log/dockerd.log | sed 's/.*config="//; s/"$//; s/\\"/"/g' | jq '{debug, "log-level", "log-format", "exec-root", "registry-mirrors"}'
{
  "debug": true,
  "log-level": "info",
  "log-format": "text",
  "exec-root": "/var/run/docker",
  "registry-mirrors": [
    "http://mirror:5000"
  ]
}
```

46 top-level keys, with `debug` now `true`. The daemon also sends a `reload` event, with the reloadable settings as attributes:

```console runnable
$ docker events --since 30s --until "$(date +%s)" --filter type=daemon --format '{{.Action}} debug={{.Actor.Attributes.debug}} name={{.Actor.Attributes.name}}'
reload debug=true name=node1
```

The same process, now in debug mode:

```console runnable
$ docker info -f '{{.Debug}}'; cat /var/run/docker.pid
true
67
```

Still PID 67. In debug mode, `docker info`'s Server section prints four more lines (the Client section printed `Debug Mode: false` before them; this is the server's part of the output):

```console runnable
$ docker info | grep -E -A4 '^ ?Debug Mode'
 Debug Mode: true
  File Descriptors: 28
  Goroutines: 61
  System Time: 2026-09-30T17:58:29.748853592Z
  EventsListeners: 0
```

- **File Descriptors**: files and sockets dockerd has open. A number that keeps growing hints at a leak.
- **Goroutines**: Go's lightweight threads in dockerd. The same idea: a count that only grows means something is stuck.
- **System Time**: the daemon's clock, to compare with the client's.
- **EventsListeners**: clients currently following `docker events`.

### Every API request

Now each request is logged before it's handled:

```console runnable
$ docker ps > /dev/null; tail -n 2 /var/log/dockerd.log
time="2026-09-30T17:58:29.762696592Z" level=debug msg="handling HEAD request" method=HEAD module=api request-url=/_ping vars="map[]"
time="2026-09-30T17:58:29.763441717Z" level=debug msg="handling GET request" method=GET module=api request-url=/v1.56/containers/json vars="map[version:1.56]"
$ docker version > /dev/null; tail -n 2 /var/log/dockerd.log
time="2026-09-30T17:58:29.773514092Z" level=debug msg="handling HEAD request" method=HEAD module=api request-url=/_ping vars="map[]"
time="2026-09-30T17:58:29.773737092Z" level=debug msg="handling GET request" method=GET module=api request-url=/v1.56/version vars="map[version:1.56]"
$ docker volume ls > /dev/null; grep 'request-url=/v1.56/volumes' /var/log/dockerd.log | tail -n 1
time="2026-09-30T18:00:14.795996710Z" level=debug msg="handling GET request" method=GET module=api request-url=/v1.56/volumes vars="map[version:1.56]"
```

Every command starts with `HEAD /_ping`, which asks the daemon which API versions it supports, and then makes its real request: `docker ps` is `GET /containers/json`, `docker version` is `GET /version`, `docker volume ls` is `GET /volumes`. This is how you find out what a client, a CI job or a tool with the socket mounted is actually asking the daemon to do. `vars` holds the parts of the path the router picked out, here only the version.

Failed requests get a second line, `error response for ... request`, with the status. `docker inspect` of an unknown name shows how the client searches:

```console runnable
$ docker inspect nosuch-container > /dev/null; tail -n 3 /var/log/dockerd.log
error: no such object: nosuch-container
time="2026-09-30T17:58:29.800143092Z" level=debug msg="handling GET request" method=GET module=api request-url=/v1.56/info vars="map[version:1.56]"
time="2026-09-30T17:58:29.805044800Z" level=debug msg="handling GET request" method=GET module=api request-url=/v1.56/plugins/nosuch-container/json vars="map[name:nosuch-container version:1.56]"
time="2026-09-30T17:58:29.805096550Z" level=debug msg="error response for GET request" error-response="plugin \"nosuch-container\" not found" method=GET module=api request-url=/v1.56/plugins/nosuch-container/json status=404 vars="map[name:nosuch-container version:1.56]"
$ docker inspect nosuch-container > /dev/null 2>&1; tail -n 30 /var/log/dockerd.log | grep 'handling' | grep -o 'request-url=[^ ]*'; tail -n 30 /var/log/dockerd.log | grep -c 'status=404'
request-url=/_ping
request-url=/v1.56/containers/json
request-url=/_ping
request-url="/v1.56/events?filters=%7B%22type%22%3A%7B%22daemon%22%3Atrue%7D%7D&since=1790791184&until=1790791214"
request-url=/_ping
request-url=/v1.56/containers/nosuch-container/json
request-url=/v1.56/images/nosuch-container/json
request-url=/v1.56/networks/nosuch-container
request-url=/v1.56/volumes/nosuch-container
request-url=/v1.56/info
request-url=/v1.56/plugins/nosuch-container/json
5
```

In the second block, the first four paths are earlier requests, ending with the `docker events` call above; `docker inspect`'s requests start at the third `/_ping`. `docker inspect` without `--type` tries each kind of object in turn (from the CLI's source, `cli/command/system/inspect.go`): a container, an image, a network and a volume with that name; then, before the first swarm kind, one `/info` call to see whether this node is a swarm manager. It isn't, so services, tasks and nodes are skipped, a plugin is tried, and secrets and configs are skipped too. Each lookup failed with 404, and the last command counted those five `status=404` lines.

### A container's life in the log

Debug mode logs much more than requests. The messages from one `docker run`, counted in order:

```console runnable
$ n=$(wc -l < /var/log/dockerd.log); docker run --name dl-a -e DB_PASSWORD=labsecret alpine:3.22 true; tail -n +$((n+1)) /var/log/dockerd.log | grep -o 'msg="[^"]*"' | uniq -c
      2 msg="handling HEAD request"
      1 msg="handling POST request"
      1 msg="container mounted via snapshotter"
      1 msg="container mounted via layerStore"
      1 msg="handling POST request"
      1 msg="attach: stdout: begin"
      1 msg="attach: stderr: begin"
      2 msg="handling POST request"
      1 msg="container mounted via snapshotter"
      1 msg="container mounted via layerStore"
      1 msg="bundle dir created"
      1 msg="connecting to shim f74188aea0fdccc3cac1b81b621eb2f41f446796599af14a24d5777df1e374f0"
      1 msg="sandbox set key processing took 1.089208ms for container f74188aea0fdccc3cac1b81b621eb2f41f446796599af14a24d5777df1e374f0"
      1 msg="Assigning addresses for endpoint dl-a's interface on network bridge"
      1 msg="RequestAddress(LocalDefault/172.17.0.0/16, <nil>, map[com.docker.network.endpoint.name:dl-a])"
      1 msg="Request address PoolID:172.17.0.0/16 Bits: 65536, Unselected: 65533, Sequence: (0xc0000000, 1)->(0x0, 2046)->(0x1, 1)->end Curr:3 Serial:false PrefAddress:invalid IP "
      1 msg="/usr/sbin/iptables, [--wait -t raw -C PREROUTING -d 172.17.0.2 ! -i docker0 -j DROP]"
      1 msg="/usr/sbin/iptables, [--wait -t raw -A PREROUTING -d 172.17.0.2 ! -i docker0 -j DROP]"
      1 msg="bridge endpoint host link is up"
      1 msg="link has been set to up"
      1 msg="link update"
      1 msg="Bridge port is forwarding"
      1 msg="Sending unsolicited ARP/NA"
      1 msg="No non-localhost DNS nameservers are left in resolv.conf. Using default external servers"
      1 msg="sbJoin: gwep4 ''->'61f61ad9761c', gwep6 ''->''"
      1 msg="Programming external connectivity on endpoint"
      1 msg="EnableService START"
      1 msg="EnableService DONE"
      1 msg="shim disconnected"
      1 msg="received task-delete event from containerd"
      1 msg="cleaning up after shim disconnected"
      1 msg="cleaning up dead shim"
      1 msg="attach: stderr: end"
      1 msg="attach: stdout: end"
      1 msg="attach done"
      1 msg="Unsolicited ARP/NA sends cancelled"
      1 msg="/usr/sbin/iptables, [--wait -t raw -C PREROUTING -d 172.17.0.2 ! -i docker0 -j DROP]"
      1 msg="/usr/sbin/iptables, [--wait -t raw -D PREROUTING -d 172.17.0.2 ! -i docker0 -j DROP]"
      1 msg="Releasing addresses for endpoint dl-a's interface on network bridge"
      1 msg="ReleaseAddress(LocalDefault/172.17.0.0/16, 172.17.0.2)"
      1 msg="Released address Address:172.17.0.2 Sequence:Bits: 65536, Unselected: 65533, Sequence: (0xc0000000, 1)->(0x0, 2046)->(0x1, 1)->end Curr:3"
```

Read down the list and you have the whole run: the API requests (ping, create, attach, wait, start); the container's filesystem mounted by the snapshotter; the attached output streams; containerd's bundle directory and its shim; the address taken from the bridge's pool (IPAM, the IP address manager: `RequestAddress`, then `Request address PoolID:172.17.0.0/16`); the exact `iptables` commands (`-C` checks whether a rule exists, `-A` appends it); the veth link coming up and the bridge port forwarding; the DNS setup; then the process exiting (`shim disconnected`, `task-delete`), the output streams ending, the rule deleted (`-D`) and the address released. When one of those steps fails, this is where you see which.

### Request bodies, and what they reveal

For a POST with a JSON body, the first line also has a `form-data` field with the body. The create request from that `docker run`, reduced with `jq` to its top-level keys and three of them:

```console runnable
$ grep 'request-url="/v1.56/containers/create?name=dl-a"' /var/log/dockerd.log | grep -o 'form-data="[^ ]*' | sed 's/^form-data="//; s/"$//; s/\\"/"/g' | jq -c 'keys, {Image, Cmd, Env}'
["AttachStderr","AttachStdin","AttachStdout","Cmd","Domainname","Entrypoint","Env","HostConfig","Hostname","Image","Labels","NetworkingConfig","OpenStdin","StdinOnce","Tty","User","Volumes","WorkingDir"]
{"Image":"alpine:3.22","Cmd":["true"],"Env":["DB_PASSWORD=labsecret"]}
```

This is the whole container configuration the CLI sent, and **`DB_PASSWORD=labsecret` is in the log in clear text**. The daemon hides only values whose key is one of six names, in any letter case (from the source, `daemon/server/middleware/debug.go`):

```go
	if form, ok := inp.(map[string]any); ok {
		scrub := []string{
			// Note: The Data field contains the base64-encoded secret in 'secret'
			// and 'config' create and update requests. Currently, no other POST
			// API endpoints use a data field, so we scrub this field unconditionally.
			// Change this handling to be conditional if a new endpoint is added
			// in future where this field should not be scrubbed.
			"data",
			"jointoken",
			"password",
			"secret",
			"signingcakey",
			"unlockkey",
		}
	loop0:
		for k, v := range form {
			for _, m := range scrub {
				if strings.EqualFold(m, k) {
					form[k] = "*****"
					continue loop0
				}
			}
			maskSecretKeys(v)
		}
	}
```

`Env` is a list of `NAME=value` strings, not keys, so nothing in it is hidden. A label map shows the rule:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -H 'Content-Type: application/json' -d '{"Image":"alpine:3.22","Labels":{"Password":"labsecret","db.password":"labsecret","SECRET":"labsecret"}}' 'http://localhost/v1.56/containers/create?name=dl-m'; echo; grep 'name=dl-m' /var/log/dockerd.log | grep -o 'form-data="[^ ]*'
{"Id":"a8c9bd5481d80662bc17e20a5a9f70065c16d0e23be8e5a81b83f2c0be71fd10","Warnings":[]}

form-data="{\"Image\":\"alpine:3.22\",\"Labels\":{\"Password\":\"*****\",\"SECRET\":\"*****\",\"db.password\":\"labsecret\"}}"
```

`Password` and `SECRET` became `*****`: the names match, case aside, even nested inside `Labels`. `db.password` didn't, because the whole key must equal a name on the list. Before you share a debug log, read it for secrets.

Not every body is logged. The rules come before the body is read:

```go
		if r.Method != http.MethodPost {
			return handleWithLogs(ctx, w, r, vars)
		}
		if err := httputils.CheckForJSON(r); err != nil {
			return handleWithLogs(ctx, w, r, vars)
		}
		maxBodySize := 4096 // 4KB
		if r.ContentLength > int64(maxBodySize) {
			return handleWithLogs(ctx, w, r, vars)
		}

		body := r.Body
		bufReader := bufio.NewReaderSize(body, maxBodySize)
		r.Body = ioutils.NewReadCloserWrapper(bufReader, func() error { return body.Close() })

		b, err := bufReader.Peek(maxBodySize)
		if err != io.EOF {
			// either there was an error reading, or the buffer is full (in which case the request is too large)
			return handleWithLogs(ctx, w, r, vars)
		}
```

Only POST requests with a JSON Content-Type qualify, and only if the body fits in the 4096-byte buffer with room to spare: `Peek(4096)` must reach the end (`io.EOF`), which means at most 4095 bytes. Two bodies either side of the limit:

```console runnable
$ python3 -c 'import json; print(json.dumps({"Image":"alpine:3.22","Labels":{"big":"x"*4048}}), end="")' > b4095.json; python3 -c 'import json; print(json.dumps({"Image":"alpine:3.22","Labels":{"big":"x"*4049}}), end="")' > b4096.json; wc -c b4095.json b4096.json
     4095 b4095.json
     4096 b4096.json
     8191 total
$ for f in b4095 b4096; do curl -s -o /dev/null --unix-socket /var/run/docker.sock -H 'Content-Type: application/json' -d @$f.json "http://localhost/v1.56/containers/create?name=dl-$f"; done; grep -E 'name=dl-(b4095|b4096)' /var/log/dockerd.log | grep -o 'msg="handling POST request" form-data=.\{30\}\|msg="handling POST request" method=POST'
msg="handling POST request" form-data="{\"Image\":\"alpine:3.22\",\"
msg="handling POST request" method=POST
```

Both containers were created. The 4095-byte request (first line) was logged with its body; the 4096-byte one (second line) without. A body sent without the JSON Content-Type isn't logged either, and here the API refused it too (`curl -d` sends `application/x-www-form-urlencoded`):

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -d '{"Image":"alpine:3.22"}' 'http://localhost/v1.56/containers/create?name=dl-d'; echo; tail -n 2 /var/log/dockerd.log
{"message":"unsupported Content-Type header (application/x-www-form-urlencoded): must be 'application/json'"}

time="2026-09-30T17:58:30.140305300Z" level=debug msg="handling POST request" method=POST module=api request-url="/v1.56/containers/create?name=dl-d" vars="map[version:1.56]"
time="2026-09-30T17:58:30.140384634Z" level=debug msg="error response for POST request" error-response="unsupported Content-Type header (application/x-www-form-urlencoded): must be 'application/json'" method=POST module=api request-url="/v1.56/containers/create?name=dl-d" status=400 vars="map[version:1.56]"
```

### Where a pull goes

Debug mode is also how you see which registry a pull really used. With the node's mirror configured:

```console runnable
$ n=$(wc -l < /var/log/dockerd.log); docker pull -q busybox:1.37; tail -n +$((n+1)) /var/log/dockerd.log | grep -E 'msg=resolv'
docker.io/library/busybox:1.37
time="2026-09-30T18:04:33.938670719Z" level=debug msg=resolving host="mirror:5000" method=HEAD url="http://mirror:5000/v2/library/busybox/manifests/1.37?ns=docker.io"
time="2026-09-30T18:04:34.336202135Z" level=debug msg=resolved desc.digest="sha256:bdf57e528e45e4433820e045b29b4597825a1c9e38353532d90a01445013f82e" host="mirror:5000" method=HEAD url="http://mirror:5000/v2/library/busybox/manifests/1.37?ns=docker.io"
```

`resolving` and `resolved` name `host="mirror:5000"`: the tag was resolved through the mirror, and `?ns=docker.io` tells the mirror which registry the image belongs to. When you're not sure whether a mirror or a proxy is being used, this answers it. The steps of a failed pull, message by message:

```console runnable
$ n=$(wc -l < /var/log/dockerd.log); docker pull 127.0.0.1:5999/nothing:1 > /dev/null 2>&1; tail -n +$((n+1)) /var/log/dockerd.log | grep -o 'msg="[^"]*"' | cut -c1-160
msg="handling HEAD request"
msg="handling POST request"
msg="remote introspection plugin filters"
msg="host will try HTTPS first since it is configured for HTTP with a TLS configuration, consider changing host to HTTPS or removing unused TLS configuration"
msg="do request"
msg="fetch failed"
msg="FIXME: Got an API for which error does not match any expected type!!!"
msg="error response for POST request"
msg="FIXME: Got an API for which error does not match any expected type!!!"
msg="Handler for POST /images/create returned error"
```

`do request` is logged before each HTTP request with its headers; the error became a 500 (`FIXME: Got an API for which error does not match any expected type!!!` is the daemon noting that the error had no specific type, which is why the status is 500).

### The client's own debug flag

`docker -D` (or `--debug`) is a different thing: it turns on debug output in the client, not the daemon:

```console runnable
$ docker -D info 2>&1 | head -4
Client:
 Version:    29.8.1
 Context:    default
 Debug Mode: true
$ docker -D rm nosuch-container; echo rc=$?
Error response from daemon: No such container: nosuch-container
rc=1
```

The client reports `Debug Mode: true`; for this failed `rm` it printed nothing more. The daemon's side of a request is only in the daemon's log.

### Turning it off

Removing the key isn't enough:

```console runnable
$ jq 'del(.debug)' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload; sleep 1; docker info -f '{{.Debug}}'; docker ps > /dev/null; tail -n 1 /var/log/dockerd.log | cut -c1-120
true
time="2026-09-30T17:58:39.271315471Z" level=debug msg="handling GET request" method=GET module=api request-url=/v1.56/co
```

Still `true`, and still logging requests. A reload changes only the settings the file sets, and the toggle runs only when `debug` is in the file (from the source, `daemon/command/daemon.go`):

```go
		if cfg.IsValueSet("debug") {
			debugEnabled := debug.IsEnabled()
			switch {
			case debugEnabled && !cfg.Debug: // disable debug
				debug.Disable()
			case cfg.Debug && !debugEnabled: // enable debug
				debug.Enable()
			}
		}
```

Set it to `false`:

```console runnable
$ jq '. + {"debug": false}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload; sleep 1; docker info -f '{{.Debug}}'; n=$(wc -l < /var/log/dockerd.log); docker ps > /dev/null; tail -n +$((n+1)) /var/log/dockerd.log | wc -l
false
0
```

`false`, and a `docker ps` adds no lines. Debug mode writes a lot (the one `docker run` above logged 43 lines), so turn it off when you have what you need.

```quiz
id: debug-live
question: "Pulls fail on a production host now and then, and you want the daemon's debug output while it happens, without stopping any container. What do you do?"
options:
  - text: "Set `\"debug\": true` in daemon.json and reload the daemon"
    correct: true
  - text: "Set `\"log-level\": \"debug\"` and reload the daemon"
    why: "A reload doesn't apply log-level; it waits for a restart."
  - text: "Run `docker --debug pull`"
    why: "That turns on the client's debug mode. The daemon's side of the pull is in the daemon's log."
explain: "debug is on the reload list. Turn it off afterwards with `\"debug\": false` and another reload; deleting the key isn't enough."
```

```quiz
id: debug-masking
question: "Debug mode is on. A teammate runs `docker run -e API_TOKEN=abc123 --label password=hunter2 app`. What does the daemon's log show?"
options:
  - text: "`API_TOKEN=abc123` in clear text and the label's value as `*****`"
    correct: true
  - text: "Both values as `*****`"
    why: "Only values under a key named data, jointoken, password, secret, signingcakey or unlockkey are hidden. Env entries are strings in a list, not keys."
  - text: "Both values in clear text"
    why: "The label's key is `password`, which is on the list, so its value is hidden."
  - text: "Neither: request bodies are never logged"
    why: "JSON POST bodies under 4096 bytes are logged as form-data."
explain: "The key must equal a name on the list, in any case: `Password` and `SECRET` are hidden, `db.password` isn't."
```

## log-level, log-format and debug

Three settings control the log. From `dockerd --help`:

```console runnable
$ dockerd --help | grep -E -A1 -- '--(debug|log-level|log-format|raw-logs|validate) '
  -D, --debug                                 Enable debug mode
      --default-address-pool pool-options     Default address pools for
--
      --log-format string                     Set the logging format
                                              ("text"|"json") (default "text")
  -l, --log-level string                      Set the logging level
                                              ("debug"|"info"|"warn"|"error"|"fatal") (default "info")
--
      --raw-logs                              Full timestamps without
                                              ANSI coloring
--
      --validate                              Validate daemon
                                              configuration and exit
```

(`grep -A1` also printed the line after `--debug`, which belongs to another flag.) Each has a `daemon.json` key of the same name. The help lists five levels, but the daemon also accepts `trace` and `panic`, in any case (from the source, `daemon/config/config.go`):

```go
func validateDaemonLogConfig(cfg DaemonLogConfig) error {
	// validate log-level
	if cfg.LogLevel != "" {
		// FIXME(thaJeztah): find a better way for this; this depends on knowledge of containerd's log package internals.
		// Alternatively: try  log.SetLevel(config.LogLevel), and restore the original level, but this also requires internal knowledge.
		switch strings.ToLower(cfg.LogLevel) {
		case "panic", "fatal", "error", "warn", "info", "debug", "trace":
			// These are valid. See [log.SetLevel] for a list of accepted levels.
		default:
			return fmt.Errorf("invalid logging level: %s", cfg.LogLevel)
		}
	}

	// validate log-format
	if logFormat := cfg.LogFormat; logFormat != "" {
		switch logFormat {
		case log.TextFormat, log.JSONFormat:
			// These are valid
		default:
			return fmt.Errorf("invalid log format: %s", logFormat)
		}
	}
	return nil
}
```

### A reload ignores log-level

Put `"log-level": "warn"` in the file and reload:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"],
  "debug": false,
  "log-level": "warn"
}
$ sudo sandbox-dockerd reload; sleep 1; tail -n 1 /var/log/dockerd.log | sed 's/.*config="//; s/"$//; s/\\"/"/g' | jq -c '{debug, "log-level"}'
{"debug":null,"log-level":"info"}
$ docker run --rm alpine:3.22 true; tail -n 3 /var/log/dockerd.log | cut -c1-150
time="2026-09-30T18:00:29.269001133Z" level=info msg="shim disconnected" id=6c6b9089cffa7be7f7aa45848f9d17a3d816378bed17efcd1fe257bbde93faff namespace
time="2026-09-30T18:00:29.269064758Z" level=info msg="cleaning up after shim disconnected" id=6c6b9089cffa7be7f7aa45848f9d17a3d816378bed17efcd1fe257bb
time="2026-09-30T18:00:29.269710508Z" level=info msg="cleaning up dead shim" id=6c6b9089cffa7be7f7aa45848f9d17a3d816378bed17efcd1fe257bbde93faff names
```

The configuration it reports still says `info` (and `debug` is missing, which `jq` shows as `null`, because `false` is left out of the JSON). A container run still logs `info` lines. log-level is applied once, at start, by `configureDaemonLogs` (from the source):

```go
// configureDaemonLogs sets the logging level and formatting. It expects
// the passed configuration to already be validated, and ignores invalid options.
func configureDaemonLogs(ctx context.Context, conf config.DaemonLogConfig) error {
	switch conf.LogFormat {
	case log.JSONFormat:
		if err := log.SetFormat(log.JSONFormat); err != nil {
			return err
		}
	case log.TextFormat, "":
		if err := log.SetFormat(log.TextFormat); err != nil {
			return err
		}
		if conf.RawLogs {
			// FIXME(thaJeztah): this needs a better solution: containerd doesn't allow disabling colors, and this code is depending on internal knowledge of "log.SetFormat"
			if l, ok := log.L.Logger.Formatter.(*logrus.TextFormatter); ok {
				l.DisableColors = true
			}
		}
	default:
		return fmt.Errorf("unknown log format: %s", conf.LogFormat)
	}

	logLevel := conf.LogLevel
	if logLevel == "" {
		logLevel = "info"
	}
	if err := log.SetLevel(logLevel); err != nil {
		log.G(ctx).WithError(err).Warn("configure log level")
	}
	return nil
}
```

It's only read at start, so restart:

```console runnable
$ n=$(wc -l < /var/log/dockerd.log); sudo sandbox-dockerd restart; tail -n +$((n+1)) /var/log/dockerd.log | cut -c1-160
time="2026-10-13T10:35:16.477019756Z" level=info msg="Processing signal 'terminated'"
time="2026-10-13T10:35:16.494248881Z" level=info msg="stopping event stream following graceful shutdown" error="<nil>" module=libcontainerd namespace=moby
time="2026-10-13T10:35:16.499428048Z" level=info msg="stopping containerd healthcheck following graceful shutdown" binary=/usr/bin/containerd module=supervisor 
time="2026-10-13T10:35:16.499618090Z" level=info msg="stopping event stream following graceful shutdown" error="context canceled" module=libcontainerd namespace
time="2026-10-13T10:35:17.502301548Z" level=info msg="Daemon shutdown complete"
time="2026-10-13T10:35:18Z" level=warning msg="Configuration migrated from version 2, use `containerd config migrate` to avoid migration" t="10.208µs"
time="2026-10-13T10:35:18.379054132Z" level=warning msg="failed check for fsverity support" error="enable fsverity failed: operation not supported" path=/var/li
time="2026-10-13T10:35:18.425711340Z" level=warning msg="failed check for fsverity support" error="enable fsverity failed: operation not supported" path=/var/li
```

The old process logged its shutdown at `info` (`Processing signal 'terminated'` is the SIGTERM it got, and `Daemon shutdown complete` its last line). The new one printed no `Starting up` and no `API listen on`: those are `info` too. Only the script output and three warnings. The same level reached containerd, through the configuration file dockerd writes for it:

```console runnable
$ sudo grep -A2 '^\[debug\]' /var/run/docker/containerd/containerd.toml
[debug]
level = 'warn'
format = 'text'
```

At `warn`, a container run is silent, and errors still get through:

```console runnable
$ n=$(wc -l < /var/log/dockerd.log); docker run --rm alpine:3.22 true; docker swarm leave --force 2>/dev/null; tail -n +$((n+1)) /var/log/dockerd.log | cut -c1-120
time="2026-09-30T18:00:32.128067718Z" level=error msg="Handler for POST /swarm/leave returned error" error-response="Thi
```

### debug beats log-level, and leaves you at info

The docs tell you to check that `log-level` is `info` or `debug` before you turn debug on (from the docs). With `"debug": true` and `"log-level": "warn"` in the file, a reload turns it on anyway:

```console runnable
$ sudo sandbox-dockerd reload; sleep 1; docker info -f '{{.Debug}}'; docker ps > /dev/null; tail -n 2 /var/log/dockerd.log | cut -c1-150
true
time="2026-09-30T18:00:33.391267760Z" level=debug msg="handling HEAD request" method=HEAD module=api request-url=/_ping vars="map[]"
time="2026-09-30T18:00:33.391520635Z" level=debug msg="handling GET request" method=GET module=api request-url=/v1.56/containers/json vars="map[versio
```

The catch is turning it off. Back to `"debug": false`, still with `"log-level": "warn"`, and reload:

```console runnable
$ sudo sandbox-dockerd reload; sleep 1; n=$(wc -l < /var/log/dockerd.log); docker run --rm alpine:3.22 true; tail -n +$((n+1)) /var/log/dockerd.log | cut -c1-140
time="2026-09-30T18:00:34.511166552Z" level=info msg="No non-localhost DNS nameservers are left in resolv.conf. Using default external serve
time="2026-09-30T18:00:34.512817552Z" level=info msg="sbJoin: gwep4 ''->'4341ab93fa41', gwep6 ''->''" eid=4341ab93fa41 ep=adoring_bell net=b
time="2026-09-30T18:00:34.525466344Z" level=info msg="received task-delete event from containerd" container=bf9cf0233b8b9b600ded8b2c6a804bbe
```

`info` lines again: the daemon is now at `info`, not the `warn` it started with. Turning debug off always sets `info` (from the source, `daemon/command/debug/debug.go`):

```go
// Enable sets the DEBUG env var to true
// and makes the logger to log at debug level.
func Enable() {
	_ = os.Setenv("DEBUG", "1")
	_ = log.SetLevel(log.DebugLevel)
}

// Disable sets the DEBUG env var to false
// and makes the logger to log at info level.
func Disable() {
	_ = os.Unsetenv("DEBUG")
	_ = log.SetLevel(log.InfoLevel)
}

// IsEnabled checks whether the debug flag is set or not.
func IsEnabled() bool {
	return os.Getenv("DEBUG") != ""
}
```

A restart brings `warn` back. The lines above are all dockerd's: there's no `connecting to shim` or `shim disconnected`, which containerd logs at `info`. containerd never changed level:

```console runnable
$ sudo grep -A2 '^\[debug\]' /var/run/docker/containerd/containerd.toml
[debug]
level = 'warn'
format = 'text'
```

containerd's level is written into its configuration when dockerd starts it, `debug` if debug mode is on at start, otherwise the log-level (from the source):

```go
func supervisorOpts(cfg *config.Config) []supervisor.DaemonOpt {
	var opts []supervisor.DaemonOpt
	if cfg.Debug {
		opts = append(opts, supervisor.WithLogLevel("debug"))
	} else {
		opts = append(opts, supervisor.WithLogLevel(cfg.DaemonLogConfig.LogLevel))
	}

	if logFormat := cfg.DaemonLogConfig.LogFormat; logFormat != "" {
		opts = append(opts, supervisor.WithLogFormat(logFormat))
	}
```

So a reload changes dockerd's level and never containerd's. To get containerd's debug lines, start with `"debug": true`:

```console runnable
$ sudo sandbox-dockerd restart; sudo grep -A2 '^\[debug\]' /var/run/docker/containerd/containerd.toml
[debug]
level = 'debug'
format = 'text'
$ n=$(wc -l < /var/log/dockerd.log); docker run --rm alpine:3.22 true; tail -n +$((n+1)) /var/log/dockerd.log | grep -E 'namespace=moby|module=libcontainerd' | cut -c1-150
time="2026-09-30T18:00:37.288523887Z" level=debug msg="bundle dir created" bundle=/var/run/docker/containerd/cd4e7e7536019daf146005fb6a8c899d1184106d3
time="2026-09-30T18:00:37.300330429Z" level=info msg="connecting to shim cd4e7e7536019daf146005fb6a8c899d1184106d3cb8cc6b5071ead1715307c6" address="un
time="2026-09-30T18:00:37.302006970Z" level=debug msg="starting signal loop" namespace=moby path=/run/docker/containerd/daemon/io.containerd.runtime.v
time="2026-09-30T18:00:37.332079387Z" level=debug msg=event module=libcontainerd namespace=moby topic=/tasks/create
time="2026-09-30T18:00:37.342499762Z" level=debug msg=event module=libcontainerd namespace=moby topic=/tasks/start
time="2026-09-30T18:00:37.348430304Z" level=debug msg=event module=libcontainerd namespace=moby topic=/tasks/exit
time="2026-09-30T18:00:37.353148762Z" level=info msg="shim disconnected" id=cd4e7e7536019daf146005fb6a8c899d1184106d3cb8cc6b5071ead1715307c6 namespace
time="2026-09-30T18:00:37.353167054Z" level=info msg="cleaning up after shim disconnected" id=cd4e7e7536019daf146005fb6a8c899d1184106d3cb8cc6b5071ead1
time="2026-09-30T18:00:37.353185220Z" level=info msg="cleaning up dead shim" id=cd4e7e7536019daf146005fb6a8c899d1184106d3cb8cc6b5071ead1715307c6 names
time="2026-09-30T18:00:37.353200137Z" level=debug msg=event module=libcontainerd namespace=moby topic=/tasks/delete
time="2026-09-30T18:00:37.353213304Z" level=info msg="received task-delete event from containerd" container=cd4e7e7536019daf146005fb6a8c899d1184106d3c
time="2026-09-30T18:00:37.357064387Z" level=warning msg="warnings while cleaning up dead shim" id=cd4e7e7536019daf146005fb6a8c899d1184106d3cb8cc6b5071
```

Lines with `namespace=moby` come from containerd and the shim it started; `moby` is the containerd namespace that Docker's containers live in. `starting signal loop` is containerd's side at `debug`. Lines with `module=libcontainerd` are dockerd receiving containerd's events (`topic=/tasks/create`, `/tasks/start`, `/tasks/exit`, `/tasks/delete`).

With a daemon on a systemd host, `-D` on the command line has the same effect as `"debug": true`, but the docs warn that starting dockerd by hand may give it a different environment than the service has (from the docs).

### log-format json

`"log-format": "json"` writes each line as a JSON object, for log collectors. It needs a restart too:

```console runnable
$ sudo sandbox-dockerd restart; grep -E '"msg":"(Starting up|API listen on /var/run/docker.sock|starting containerd)"' /var/log/dockerd.log
{"level":"info","msg":"Starting up","time":"2026-09-30T18:00:39.006831679Z"}
{"level":"info","msg":"starting containerd","revision":"1294c24a7da8e5a793ed378161673abe94118892","time":"2026-09-30T18:00:39.014812346Z","version":"v2.3.5"}
{"level":"info","msg":"API listen on /var/run/docker.sock","time":"2026-09-30T18:00:39.935399346Z"}
$ sudo grep -A2 '^\[debug\]' /var/run/docker/containerd/containerd.toml
[debug]
level = 'debug'
format = 'json'
```

The same fields, as JSON keys, in alphabetical order, and containerd switched format with it. With JSON, a request body is logged as an object instead of a string:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -H 'Content-Type: application/json' -d '{"Image":"alpine:3.22","Labels":{"Password":"labsecret"}}' 'http://localhost/v1.56/containers/create?name=dl-j' > /dev/null; grep 'name=dl-j' /var/log/dockerd.log | head -n 1 | jq .
{
  "form-data": {
    "Image": "alpine:3.22",
    "Labels": {
      "Password": "*****"
    }
  },
  "level": "debug",
  "method": "POST",
  "module": "api",
  "msg": "handling POST request",
  "request-url": "/v1.56/containers/create?name=dl-j",
  "time": "2026-09-30T18:00:39.952778138Z",
  "vars": {
    "version": "1.56"
  }
}
```

The file now mixes older text lines, script output and JSON. `jq -R` reads each line as a string, and `fromjson?` parses it or quietly skips it:

```console runnable
$ jq -R -c 'fromjson? | select(.level == "error" or .level == "warning") | {time, level, msg}' /var/log/dockerd.log | tail -n 4
{"time":"2026-09-30T18:00:39.015436971Z","level":"warning","msg":"failed check for fsverity support"}
{"time":"2026-09-30T18:00:39.046847721Z","level":"warning","msg":"failed check for fsverity support"}
```

Only two lines matched, the two fs-verity warnings from this start. Every older warning was a text line, and `fromjson?` skipped it.

`raw-logs` is the third setting. Its help says "Full timestamps without ANSI coloring", and in the source it only turns off colors for the text format (the `DisableColors` line in `configureDaemonLogs` above). Colors and short timestamps are what the logging library, logrus, uses when it writes to a terminal; in a file or the journal, lines already have full times and no colors, as every line in this lesson shows.

### Checking a configuration first

`dockerd --validate` reads the configuration, checks it and exits, without touching the running daemon:

```console runnable
$ docker rm -f -v dl-j > /dev/null; dockerd --validate; echo rc=$?
configuration OK
rc=0
$ dockerd --validate --log-format text; echo rc=$?
unable to configure the Docker daemon with file /etc/docker/daemon.json: the following directives are specified both as a flag and in the configuration file: log-format: (from flag: text, from file: json)
rc=1
$ dockerd --validate --log-level debug; echo rc=$?
configuration OK
rc=0
```

The file sets `log-format` (json at this point), so the flag `--log-format` conflicts with it; the docs say using both "produces an error" (from the docs). `--log-level` isn't in the file, so the flag is fine. `--config-file` checks another file:

```console runnable
$ echo '{"log-level": "verbose"}' > /home/learner/lab/dl/a.json; dockerd --validate --config-file /home/learner/lab/dl/a.json; echo rc=$?
unable to configure the Docker daemon with file /home/learner/lab/dl/a.json: merged configuration validation from file and command line flags failed: invalid logging level: verbose
rc=1
$ echo '{"log-level": "TRACE"}' > /home/learner/lab/dl/a.json; dockerd --validate --config-file /home/learner/lab/dl/a.json; echo rc=$?
configuration OK
rc=0
$ echo '{"log-format": "yaml"}' > /home/learner/lab/dl/a.json; dockerd --validate --config-file /home/learner/lab/dl/a.json; echo rc=$?
unable to configure the Docker daemon with file /home/learner/lab/dl/a.json: merged configuration validation from file and command line flags failed: invalid log format: yaml
rc=1
$ echo '{"log-format": "JSON"}' > /home/learner/lab/dl/a.json; dockerd --validate --config-file /home/learner/lab/dl/a.json; echo rc=$?
unable to configure the Docker daemon with file /home/learner/lab/dl/a.json: merged configuration validation from file and command line flags failed: invalid log format: JSON
rc=1
$ dockerd --validate --config-file /home/learner/lab/dl/a.json --log-level verbose; echo rc=$?
unable to configure the Docker daemon with file /home/learner/lab/dl/a.json: merged configuration validation from file and command line flags failed: invalid logging level: verbose
rc=1
```

Levels are compared in lower case, so `TRACE` passes; formats aren't, so `JSON` fails. The last command adds a bad flag to that bad file: flags and file are merged and then checked, and only the first problem found is reported, the level, which is checked before the format. What a bad value does to a running daemon depends on how it arrives. A reload with `"log-level": "verbose"` is refused as a whole, and nothing changes:

```console runnable
$ sudo sandbox-dockerd reload; sleep 1; tail -n 2 /var/log/dockerd.log | cut -c1-240; docker info -f '{{.Debug}}'
{"config-file":"/etc/docker/daemon.json","level":"info","msg":"Got signal to reload configuration","time":"2026-09-30T18:00:40.214146847Z"}
{"error":"file configuration validation failed: invalid logging level: verbose","level":"error","msg":"Error reloading configuration","time":"2026-09-30T18:00:40.214251888Z"}
true
```

(`debug` stays `true`, from the previous start.) A restart with `"log-format": "yaml"` doesn't start at all:

```console runnable
$ sudo sandbox-dockerd restart; echo rc=$?; sandbox-dockerd status
dockerd exited as it started, three times. See: sandbox-dockerd logs
rc=1
failed: dockerd exited as it started. See: sandbox-dockerd logs
$ tail -n 3 /var/log/dockerd.log
unable to configure the Docker daemon with file /etc/docker/daemon.json: merged configuration validation from file and command line flags failed: invalid log format: yaml
unable to configure the Docker daemon with file /etc/docker/daemon.json: merged configuration validation from file and command line flags failed: invalid log format: yaml
unable to configure the Docker daemon with file /etc/docker/daemon.json: merged configuration validation from file and command line flags failed: invalid log format: yaml
```

The error isn't a log line (no `time=`, no `level=`): logging isn't set up yet when the configuration is checked, so dockerd prints it plainly and exits. Like systemd, `sandbox-dockerd` gave up after three quick failures. On a systemd host this same line is in `journalctl -u docker.service`. Fixing the file brings it back:

```console runnable
$ cat /etc/docker/daemon.json; sudo sandbox-dockerd start; echo rc=$?; sandbox-dockerd status
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
rc=0
running, pid 5704
$ tail -n 1 /var/log/dockerd.log | cut -c1-120; sudo grep -A2 '^\[debug\]' /var/run/docker/containerd/containerd.toml
time="2026-09-30T18:00:45.318200126Z" level=info msg="API listen on /var/run/docker.sock"
[debug]
level = ''
format = 'text'
```

With no log settings at all, dockerd leaves containerd's level empty, which means containerd's own default.

```quiz
id: debug-off-level
question: "daemon.json has `\"log-level\": \"warn\"`. You set `\"debug\": true` and reload, collect what you need, then set `\"debug\": false` and reload again. At what level does the daemon log now?"
options:
  - text: "info"
    correct: true
  - text: "warn"
    why: "log-level is only applied at start. Turning debug off sets the level to info."
  - text: "debug"
    why: "`\"debug\": false` in the file does turn debug off on reload."
explain: "Restart the daemon to get back to warn. containerd stayed at warn throughout: a reload never changes its level."
```

```command
id: validate-cmd
question: "Check /etc/docker/daemon.json for errors without starting, stopping or reloading the daemon."
accept:
  - dockerd --validate
  - sudo dockerd --validate
  - dockerd --validate --config-file /etc/docker/daemon.json
  - sudo dockerd --validate --config-file /etc/docker/daemon.json
pattern: '^(sudo )?dockerd --validate( --config-file[ =]/etc/docker/daemon\.json)?$'
placeholder: dockerd …
```

## A daemon that hangs

Sometimes `docker` commands neither fail nor finish. Restarting destroys the evidence, so first ask the daemon where it's stuck: **SIGUSR1** makes dockerd write the stack of every goroutine to a file, and carry on. The docs (from the docs):

```bash
sudo kill -SIGUSR1 $(pidof dockerd)
```

### Taking a dump

To have something stuck to find, one container runs `sleep 1d`, and `docker wait dl-w &` waits for it in the background: a request that won't return until the container stops. Then the signal (debug mode was on for this part):

```console runnable
$ docker rm -f -v dl-m > /dev/null; docker run -d --name dl-w alpine:3.22 sleep 1d
fe2317ed1098e42975da1c8e46581a605c5b6ad915bd0773b86f18c74d50e364
$ cat /var/run/docker.pid; sudo kill -USR1 $(cat /var/run/docker.pid); sleep 1; tail -n 1 /var/log/dockerd.log
5704
time="2026-09-30T18:01:40.548774847Z" level=debug msg="Sending unsolicited ARP/NA" eid=611a7e4f6a25 ep=dl-w iface=eth0 ifi=11 ip4=172.17.0.2/16 ip6="<nil>" mac="92:ed:e3:2b:ea:bc" mcastRouteOk=true n=2 net=bridge nid=75848dc5a170
```

With debug on, other lines followed within the second, so the last line isn't the dump's. The file is in dockerd's exec root, `/var/run/docker`, a folder only root may enter, so the `*` has to be expanded by a root shell, `sudo sh -c`:

```console runnable
$ sudo sh -c 'ls -l /var/run/docker/goroutine-stacks-*.log'
-rw-r--r-- 1 root root 48140 Sep 30 18:01 /var/run/docker/goroutine-stacks-2026-09-30T180139Z.log
```

The name is the time with the colons removed, and the file is readable by anyone (`0644`) (from the source, `daemon/internal/stack/stackdump.go`):

```go
// DumpToFile appends the runtime stack into a file named "goroutine-stacks-<timestamp>.log"
// in dir and returns the full path to that file. If no directory name is
// provided, it outputs to os.Stderr.
func DumpToFile(dir string) (string, error) {
	var f *os.File
	if dir != "" {
		path := filepath.Join(dir, fmt.Sprintf(stacksLogNameTemplate, strings.ReplaceAll(time.Now().Format(time.RFC3339), ":", "")))
		var err error
		f, err = os.OpenFile(path, os.O_CREATE|os.O_WRONLY, 0o644)
		if err != nil {
			return "", errors.Wrap(err, "failed to open file to write the goroutine stacks")
		}
		defer func() {
			_ = f.Sync()
			_ = f.Close()
		}()
	} else {
		f = os.Stderr
	}
	return f.Name(), dump(f)
}
```

The directory is the daemon's exec root, or its data root if there's none (from the source, `daemon/daemon.go`):

```go
	// set up SIGUSR1 handler on Unix-like systems, or a Win32 global event
	// on Windows to dump Go routine stacks
	stackDumpDir := cfgStore.Root
	if execRoot := cfgStore.GetExecRoot(); execRoot != "" {
		stackDumpDir = execRoot
	}
	d.setupDumpStackTrap(stackDumpDir)
```

A second dump, a minute later, printed its line where you expect it:

```console runnable
$ sudo kill -USR1 $(cat /var/run/docker.pid); sleep 1; tail -n 1 /var/log/dockerd.log
time="2026-09-30T18:02:42.614839333Z" level=info msg="goroutine stacks written to /var/run/docker/goroutine-stacks-2026-09-30T180242Z.log"
$ sudo sh -c 'ls /var/run/docker/goroutine-stacks-*.log' | wc -l; docker info -f '{{.Debug}}'; cat /var/run/docker.pid
2
true
5704
```

Two files, and the same daemon (PID 5704) still answering. Dump files are never deleted by the daemon; remove them when you're done.

### Reading it

```console runnable
$ sudo head -n 12 /var/run/docker/goroutine-stacks-2026-09-30T180139Z.log
goroutine 77 [running]:
github.com/moby/moby/v2/daemon/internal/stack.dump(0x5ae8d5e8aec0)
	/usr/src/moby/daemon/internal/stack/stackdump.go:51 +0x58
github.com/moby/moby/v2/daemon/internal/stack.DumpToFile({0x2fed064?, 0xf?})
	/usr/src/moby/daemon/internal/stack/stackdump.go:40 +0x124
github.com/moby/moby/v2/daemon.(*Daemon).setupDumpStackTrap.func1()
	/usr/src/moby/daemon/debugtrap_unix.go:20 +0x58
created by github.com/moby/moby/v2/daemon.(*Daemon).setupDumpStackTrap in goroutine 1
	/usr/src/moby/daemon/debugtrap_unix.go:18 +0xa8

goroutine 1 [sync.WaitGroup.Wait, locked to thread]:
sync.runtime_SemacquireWaitGroup(0x5ae8d66b7748?, 0x40?)
```

Each goroutine is a paragraph: a header `goroutine <number> [<state>]:`, then the calls on its stack, newest first, each function followed by its file and line. Goroutine 77 is `running`: it's the one writing the dump (`stack.dump`, called from the SIGUSR1 handler in `debugtrap_unix.go`). Goroutine 1, the program's first, is waiting on a `sync.WaitGroup`. How many, and in what states:

```console runnable
$ sudo grep -c '^goroutine ' /var/run/docker/goroutine-stacks-2026-09-30T180139Z.log; sudo cat /var/run/docker/goroutine-stacks-2026-09-30T180139Z.log | wc -l
63
767
$ sudo grep -o '^goroutine [0-9]* \[[^],]*' /var/run/docker/goroutine-stacks-2026-09-30T180139Z.log | cut -d'[' -f2 | sort | uniq -c | sort -rn
     23 select
     18 chan receive
     11 IO wait
      4 sync.Cond.Wait
      2 syscall
      2 sleep
      1 sync.WaitGroup.Wait
      1 running
      1 chan receive (nil chan)
```

A healthy daemon is mostly waiting: `select` and `chan receive` (waiting on Go channels), `IO wait` (on a socket), `sync.Cond.Wait`. That's normal. What you look for is a request that should have finished. `docker wait` is `POST /containers/{name}/wait`, handled by `postContainersWait`:

```console runnable
$ sudo grep -n 'postContainersWait' /var/run/docker/goroutine-stacks-2026-09-30T180139Z.log
710:github.com/moby/moby/v2/daemon/server/router/container.(*containerRouter).postContainersWait(0x5ae8d67111a0, {0x31ce2b8, 0x5ae8d68e7140}, {0x31c88e0, 0x5ae8d675b900}, 0x5ae8d64848c0, 0x5ae8d68e6f30)
$ sudo awk -v RS= '/postContainersWait/' /var/run/docker/goroutine-stacks-2026-09-30T180139Z.log | grep -E '^goroutine|^github.com/moby/moby/v2/daemon' | head -n 6
goroutine 364 [chan receive]:
github.com/moby/moby/v2/daemon/server/router/container.(*containerRouter).postContainersWait(0x5ae8d67111a0, {0x31ce2b8, 0x5ae8d68e7140}, {0x31c88e0, 0x5ae8d675b900}, 0x5ae8d64848c0, 0x5ae8d68e6f30)
github.com/moby/moby/v2/daemon/server/middleware.(*ExperimentalMiddleware).WrapHandler.ExperimentalMiddleware.WrapHandler.func1({0x31ce2b8, 0x5ae8d68e7140}, {0x31c88e0, 0x5ae8d675b900}, 0x5ae8d64848c0, 0x5ae8d68e6f30)
github.com/moby/moby/v2/daemon/server/middleware.(*VersionMiddleware).WrapHandler.VersionMiddleware.WrapHandler.func1({0x31ce2b8, 0x5ae8d68e7080}, {0x31c88e0, 0x5ae8d675b900}, 0x5ae8d64848c0, 0x5ae8d68e6f30)
github.com/moby/moby/v2/daemon/server.(*Server).handlerWithGlobalMiddlewares.DebugRequestMiddleware.func1.1({0x31ce2b8, 0x5ae8d68e7080}, {0x31c88e0, 0x5ae8d675b900}, 0x5ae8d64848c0, 0x5ae8d68e6f30)
github.com/moby/moby/v2/daemon/server.(*Server).handlerWithGlobalMiddlewares.DebugRequestMiddleware.func1({0x31ce2b8, 0x5ae8d68e7080}, {0x31c88e0, 0x5ae8d675b900}, 0x5ae8d64848c0, 0x5ae8d68e6f30)
```

`awk -v RS=` reads blank-line-separated paragraphs, so it prints the whole goroutine; the `grep` keeps the header and dockerd's own functions. Goroutine 364 is in `chan receive` inside the wait handler, below the middlewares that wrap every request (the debug middleware among them). For a hang, the question is what the stuck goroutine waits for, and whether many goroutines wait at the same place: a pile-up in one function, often on a lock (`sync.Mutex.Lock`), points at the problem.

Once a goroutine has waited long, its header says for how long. Sixty-two seconds after the first dump:

```console runnable
$ sudo awk -v RS= '/postContainersWait/' /var/run/docker/goroutine-stacks-2026-09-30T180242Z.log | head -n 1
goroutine 364 [chan receive]:
$ sudo grep -c 'minutes\]:$' /var/run/docker/goroutine-stacks-2026-09-30T180242Z.log; sudo grep -o '^goroutine [0-9]* \[[^]]*minutes\]' /var/run/docker/goroutine-stacks-2026-09-30T180242Z.log | head -n 3
42
goroutine 44 [select, 1 minutes]
goroutine 45 [select, 1 minutes]
goroutine 46 [select, 1 minutes]
```

42 goroutines now show how many minutes they have waited. Goroutine 364 had waited more than a minute too, and showed no time yet: the figure is a lower bound, and a recent wait may show none. Take two dumps a few minutes apart; goroutines stuck in both, at the same line, are your suspects.

The wait was still pending, and ended when its container did:

```console runnable
$ docker info -f '{{.ContainersRunning}}'; cat /home/learner/lab/dl/wait.out
1
$ docker rm -f -v dl-w > /dev/null; sleep 1; cat /home/learner/lab/dl/wait.out
137
```

`wait.out` was empty while the request hung, then `137`, the exit code of the killed `sleep`.

### Signals close together, and quiet logs

Three signals sent at once gave one dump (the count of `goroutine stacks written` lines went from 6 to 7):

```console runnable
$ P=$(cat /var/run/docker.pid); grep -c 'goroutine stacks written' /var/log/dockerd.log; sudo kill -USR1 $P; sudo kill -USR1 $P; sudo kill -USR1 $P; sleep 2; grep -c 'goroutine stacks written' /var/log/dockerd.log; sudo sh -c 'ls /var/run/docker/goroutine-stacks-*.log'
6
7
/var/run/docker/goroutine-stacks-2026-09-30T180401Z.log
```

Signals of one kind don't queue up, and the handler's channel holds a single signal (from the source, `daemon/debugtrap_unix.go`):

```go
func (daemon *Daemon) setupDumpStackTrap(root string) {
	c := make(chan os.Signal, 1)
	signal.Notify(c, unix.SIGUSR1)
	go func() {
		for range c {
			path, err := stack.DumpToFile(root)
			if err != nil {
				log.G(context.TODO()).WithError(err).Error("failed to write goroutines dump")
			} else {
				log.G(context.TODO()).Infof("goroutine stacks written to %s", path)
			}
		}
	}()
}
```

Spaced by 1.2 seconds, two dumps and two files (the first file is from an earlier signal):

```console runnable
$ P=$(cat /var/run/docker.pid); sudo kill -USR1 $P; sleep 1.2; sudo kill -USR1 $P; sleep 1; grep 'goroutine stacks written' /var/log/dockerd.log | tail -n 2; sudo sh -c 'ls /var/run/docker/goroutine-stacks-*.log'
time="2026-09-30T18:03:24.638374381Z" level=info msg="goroutine stacks written to /var/run/docker/goroutine-stacks-2026-09-30T180324Z.log"
time="2026-09-30T18:03:25.840820423Z" level=info msg="goroutine stacks written to /var/run/docker/goroutine-stacks-2026-09-30T180325Z.log"
/var/run/docker/goroutine-stacks-2026-09-30T180322Z.log
/var/run/docker/goroutine-stacks-2026-09-30T180324Z.log
/var/run/docker/goroutine-stacks-2026-09-30T180325Z.log
```

Two dumps in the same second would get the same name, and the file is opened without truncating or appending (`O_CREATE|O_WRONLY` in `DumpToFile` above, whatever its comment says), so the second would write over the first from the start. Space your dumps at least a second apart.

`goroutine stacks written` is an `info` line. At `"log-level": "error"`, there's no line at all, but the file is still written:

```console runnable
$ grep log-level /etc/docker/daemon.json; n=$(wc -l < /var/log/dockerd.log); sudo kill -USR1 $(cat /var/run/docker.pid); sleep 1; tail -n +$((n+1)) /var/log/dockerd.log | wc -l; sudo sh -c 'ls /var/run/docker/goroutine-stacks-*.log'
  "log-level": "error"
0
/var/run/docker/goroutine-stacks-2026-09-30T180329Z.log
$ sudo sh -c 'ls -t /var/run/docker/goroutine-stacks-*.log' | head -n 1
/var/run/docker/goroutine-stacks-2026-09-30T180329Z.log
```

`ls -t` sorts newest first, so its first line is the latest dump.

### containerd's dump

When containers hang in `docker stop` or `docker rm`, the problem may be in containerd. It takes SIGUSR1 too, and does it differently:

```console runnable
$ n=$(wc -l < /var/log/dockerd.log); sudo kill -USR1 $(pidof containerd); sleep 1; tail -n +$((n+1)) /var/log/dockerd.log | cut -c1-150 | head -n 4; tail -n +$((n+1)) /var/log/dockerd.log | grep -c '^goroutine '
time="2026-09-30T18:02:44.796894834Z" level=info msg="=== BEGIN goroutine stack dump ===\ngoroutine 50 [running]:\ngithub.com/containerd/containerd/v2
time="2026-09-30T18:02:44.797777501Z" level=info msg="goroutine stack dump written to /tmp/containerd.5712.stacks.log"
0
$ sudo sh -c 'ls /tmp/*stacks* /var/run/docker/containerd/*stacks*' 2>&1 | head -n 3
ls: cannot access '/var/run/docker/containerd/*stacks*': No such file or directory
/tmp/containerd.5712.stacks.log
```

containerd puts the whole dump into **one** `info` line of the log (newlines written as `\n`, which is why no line starts with `goroutine`) and also writes it to `/tmp/containerd.<pid>.stacks.log`. On a systemd host, send it to the PID of `containerd.service`'s process.

### On Windows and Desktop

Windows has no SIGUSR1. The docs say to download [docker-signal](https://github.com/moby/docker-signal), find dockerd's process ID with `Get-Process dockerd`, and run it with `--pid=<PID of daemon>` (from the docs). On Docker Desktop for Mac and Windows it isn't possible to generate a stack trace by hand; **Troubleshoot** sends diagnostics to Docker instead (from the docs).

```quiz
id: dump-where
question: "The daemon runs with `\"log-level\": \"error\"`. You send it SIGUSR1 and the log shows nothing new. What happened?"
options:
  - text: "The dump was written to a goroutine-stacks file in the exec root; its log line is at info level, so it was filtered out"
    correct: true
  - text: "The daemon ignored the signal because debug mode is off"
    why: "The SIGUSR1 handler doesn't depend on debug mode or the log level."
  - text: "The dump went to the daemon's log at error level"
    why: "dockerd writes its dump to a file and only logs the file's path, at info level. It's containerd that puts its dump into the log."
explain: "`sudo sh -c 'ls -t /var/run/docker/goroutine-stacks-*.log' | head -n 1` finds it."
```

```diagram daemon-debug-tools
Three tools for three symptoms: the log for errors, debug mode for what clients ask, a stack dump for a daemon that hangs.
```

## Practice

```task
id: watch-the-api
title: What does the client ask for?
goal: |
  Find out which API path the daemon receives for `docker volume ls`. Turn on the daemon's debug logging without restarting it, run the command, and write the request's path, such as `/v1.56/containers/json`, to `~/lab/eng/api.txt`. Leave debug on.
hints:
  - "`\"debug\": true` in daemon.json, then `sudo sandbox-dockerd reload`."
  - "`sandbox-dockerd logs 5` after running `docker volume ls`: look for `request-url=`."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  rm -f /home/learner/lab/eng/api.txt
  cat /var/run/docker.pid > /home/learner/lab/eng/.dockerd.pid
checks:
  - name: The daemon logs at debug level, without having restarted
    run: docker info -f '{{.Debug}}' && [ "$(cat /var/run/docker.pid)" = "$(cat /home/learner/lab/eng/.dockerd.pid)" ] && echo same process
    expect: |-
      true
      same process
  - name: api.txt has the path docker volume ls requests
    run: tr -d ' \n' < /home/learner/lab/eng/api.txt
    match: '(GET)?/v1\.[0-9]+/volumes'
solution: |
  jq '. + {"debug": true}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd reload
  sleep 1
  docker volume ls >/dev/null
  grep -o 'request-url=/v1\.[0-9]*/volumes' /var/log/dockerd.log | tail -1 | cut -d= -f2 > /home/learner/lab/eng/api.txt
```

```task
id: debug-then-quiet
title: Debug a quiet daemon, then quiet it again
goal: |
  This node's daemon logs at `warn` level. Turn on debug mode without a restart, find the API path that `docker network ls` requests, and write it, such as `/v1.56/containers/json`, to `~/lab/eng/net-api.txt`. Then put the daemon back the way it was: debug off and logging at `warn`, so that running a container adds no `info` line to `/var/log/dockerd.log`.
hints:
  - "`\"debug\": true` and a reload turn debug on, whatever log-level says."
  - "Turning debug off with a reload leaves the daemon at info, not warn: log-level is only read at start."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  jq '. + {"log-level": "warn"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  mkdir -p /home/learner/lab/eng
  rm -f /home/learner/lab/eng/net-api.txt
  wc -l < /var/log/dockerd.log > /home/learner/lab/eng/.log-lines
checks:
  - name: net-api.txt has the path docker network ls requests
    run: tr -d ' \n' < /home/learner/lab/eng/net-api.txt
    match: '(GET)?/v1\.[0-9]+/networks'
  - name: The daemon logged that request in debug mode
    run: tail -n +$(($(cat /home/learner/lab/eng/.log-lines) + 1)) /var/log/dockerd.log | grep -q -E 'request-url(=|":")/v1\.[0-9]+/networks' && echo logged
    expect: logged
  - name: Debug is off and daemon.json keeps log-level warn
    run: docker info -f '{{.Debug}}' && jq -r '."log-level"' /etc/docker/daemon.json
    expect: |-
      false
      warn
  - name: A container run adds no info lines to the log
    run: n=$(wc -l < /var/log/dockerd.log); docker run --rm alpine:3.22 true >/dev/null 2>&1; sleep 1; tail -n +$((n+1)) /var/log/dockerd.log | grep -c -E 'level=info|"level":"info"'
    expect: "0"
solution: |
  jq '. + {"debug": true}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd reload
  sleep 1
  docker network ls >/dev/null
  grep -o 'request-url=/v1\.[0-9]*/networks' /var/log/dockerd.log | tail -1 | cut -d= -f2 > /home/learner/lab/eng/net-api.txt
  jq '. + {"debug": false}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
```

```task
id: stack-dump
title: Evidence from a stuck daemon
goal: |
  Users report that the daemon hangs. Before anyone restarts it, take a stack dump of the running dockerd and copy the file it writes to `~/lab/eng/stacks.log`. dockerd must keep running as the same process.
hints:
  - "`sudo kill -USR1` to dockerd's PID, which is in `/var/run/docker.pid`."
  - "The log's last lines name the file it wrote; `sudo sh -c 'ls -t /var/run/docker/goroutine-stacks-*.log'` lists the newest first."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  rm -f /home/learner/lab/eng/stacks.log
  sudo sh -c 'rm -f /var/run/docker/goroutine-stacks-*.log'
  cat /var/run/docker.pid > /home/learner/lab/eng/.dockerd.pid
checks:
  - name: stacks.log is a dump the daemon wrote for this task
    run: sudo sh -c 'for f in /var/run/docker/goroutine-stacks-*.log; do cmp -s "$f" /home/learner/lab/eng/stacks.log && echo copied && break; done'
    expect: copied
  - name: It holds the daemon's goroutines
    run: '[ "$(grep -c "^goroutine " /home/learner/lab/eng/stacks.log)" -gt 10 ] && echo goroutines'
    expect: goroutines
  - name: dockerd was not restarted
    run: '[ "$(cat /var/run/docker.pid)" = "$(cat /home/learner/lab/eng/.dockerd.pid)" ] && echo same process'
    expect: same process
solution: |
  sudo kill -USR1 $(cat /var/run/docker.pid)
  sleep 1
  sudo cat $(sudo sh -c 'ls -t /var/run/docker/goroutine-stacks-*.log' | head -1) > /home/learner/lab/eng/stacks.log
```

```mistakes Common mistakes
- **Looking in `docker logs` for the daemon's problems.** That shows a container's output; the daemon's own log is in the journal, Desktop's `init.log` or the file its service writes.
- **Filtering Desktop's init.log for `"component":"dockerd"` and finding nothing.** Check which components your version writes; on Desktop 4.83 the Engine's lines are `"component":"command"`.
- **Expecting 404s and other 4xx errors in the log.** Only 5xx errors are logged at the default level; turn on debug to see every request and its status.
- **Setting `log-level` to debug in a hurry.** A reload ignores it; `"debug": true` and a reload work at once.
- **Deleting the `debug` key to turn debug off.** A reload changes only the keys in the file; set `"debug": false`.
- **Expecting the old level back after debug.** Turning debug off by reload sets `info`; restart to get `warn` or `error` back.
- **Sharing a debug log without reading it.** Env values, and any key not on the six-name list, are logged in clear text.
- **Restarting a hung daemon first.** The restart destroys the state you need; send SIGUSR1 first, twice, a few minutes apart.
- **Waiting for the dump's log line at `warn` or `error` level.** It's an info line; the file is written anyway, in the exec root.
```
