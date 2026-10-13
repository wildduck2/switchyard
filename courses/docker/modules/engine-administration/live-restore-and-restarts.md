---
id: live-restore-and-restarts
title: Restarting the daemon safely
summary: "Upgrades and many settings need dockerd to restart, and by default every container stops with it. Measure what the stopping daemon does to each container, which restart policies bring them back (the docs' table is wrong in two places), how the restart manager backs off, and what live restore keeps running, what it pauses and what it refuses."
minutes: 45
objectives:
  - Describe how dockerd stops containers when it stops or crashes, compute its shutdown timeout, and read each step in the daemon log
  - Predict for each restart policy whether a container comes back after exiting, after a manual stop or kill, and after a daemon restart
  - Read the restart back-off, RestartCount and the Restarting state, and use retry limits, `docker update` and foreground containers with a policy
  - Turn live restore on with a reload and say what keeps working while the daemon is down, what stops, and when logging blocks
  - Know where live restore stops, including reloads that leave it on, a changed `bip`, upgrades and Swarm
sources:
  - title: Live restore
    url: https://docs.docker.com/engine/daemon/live-restore/
  - title: Start containers automatically
    url: https://docs.docker.com/engine/containers/start-containers-automatically/
  - title: "dockerd: shutdown-timeout"
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: docker update
    url: https://docs.docker.com/reference/cli/docker/container/update/
    kind: reference
    note: "Change a container's restart policy without recreating it."
  - title: "docker run: --restart"
    url: https://docs.docker.com/reference/cli/docker/container/run/#restart
    kind: reference
    note: "The flag's values, and the back-off the daemon uses between restarts."
  - title: "moby: restartmanager.go (v29.8.1)"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/internal/restartmanager/restartmanager.go
    kind: reference
    note: "The whole restart decision: the policy switch, the back-off and the 10-second reset."
  - title: "moby: daemon.go (v29.8.1)"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/daemon.go
    kind: reference
    note: "restore(), Shutdown() and shutdownTimeout(): what the daemon does to containers when it starts and stops."
---

Everything in this lesson ran on your node, where `sandbox-dockerd` stands in for systemd: `sudo sandbox-dockerd restart` is `sudo systemctl restart docker`, `stop` and `start` are `systemctl stop` and `start`, and `reload` sends dockerd SIGHUP like `systemctl reload docker`. The daemon writes its log to `/var/log/dockerd.log` (on a systemd host, `journalctl -u docker.service` shows the same lines). The lines quoted "(from the source)" are from Moby v29.8.1, the Engine on your node.

## What a stopping daemon does to containers

Two daemon options decide what happens to containers when dockerd stops. Both are off or at their defaults on your node:

```console runnable
$ docker info --format "{{.LiveRestoreEnabled}}"
false
$ dockerd --help | grep -E -A1 -- "--(live-restore|shutdown-timeout)"
      --live-restore                          Enable live restore of
                                              docker when containers are
--
      --shutdown-timeout int                  Set the default shutdown
                                              timeout (default 15)
```

`--live-restore` (the help's line is cut by `-A1`; it goes on "…are still running") is the second half of this lesson. First, what happens without it. Start one container that ignores its stop signal and one that handles it, and check that nginx is fully up, its master process and four workers:

```console runnable
$ docker run -d --name sleeper alpine sleep 1d
e82886437f9c32bb11a5342e8ac7a079a0b73f0e82897148fd0bd4479a87f347
$ docker run -d --name web nginx:alpine
39559230ad7ed994aa9bd2979974f04b5ed4631c994d12cb5daa0eed9783794e
$ docker top web -o pid,args
PID                 COMMAND
6067                nginx: master process nginx -g daemon off;
6108                nginx: worker process
6109                nginx: worker process
6110                nginx: worker process
6111                nginx: worker process
```

Empty the daemon's log so only this restart is in it, and time the restart:

```console runnable
$ sudo truncate -s 0 /var/log/dockerd.log
$ time sudo sandbox-dockerd restart

real	0m12.641s
user	0m0.307s
sys	0m0.084s
```

12.6 seconds, for a daemon that starts in about one. Neither container came back, and they stopped ten seconds apart:

```console runnable
$ docker ps -a --format "{{.Names}}  {{.Status}}"
web  Exited (0) 12 seconds ago
sleeper  Exited (137) 2 seconds ago
$ docker inspect -f "{{.Name}} {{.State.ExitCode}} {{.State.FinishedAt}}" sleeper web
/sleeper 137 2026-09-30T12:34:31.389879292Z
/web 0 2026-09-30T12:34:21.386567968Z
```

The daemon's log has the whole sequence (`cut` trims each line to 190 characters):

```console runnable
$ grep -E "Processing signal|failed to exit|Daemon shutdown complete|Starting up|Restoring containers|Loading containers|Docker daemon|API listen" /var/log/dockerd.log | cut -c1-190
time="2026-09-30T12:34:21.347578677Z" level=info msg="Processing signal 'terminated'"
time="2026-09-30T12:34:31.362431375Z" level=info msg="Container failed to exit within 10s of signal 15 - using the force" container=e82886437f9c32bb11a5342e8ac7a079a0b73f0e82897148fd0bd4479a
time="2026-09-30T12:34:32.521941709Z" level=info msg="Daemon shutdown complete"
time="2026-09-30T12:34:33.067711751Z" level=info msg="Starting up"
time="2026-09-30T12:34:33.100951126Z" level=info msg="Loading containers: start."
time="2026-09-30T12:34:33.103990626Z" level=info msg="Restoring containers: start."
time="2026-09-30T12:34:33.820090835Z" level=info msg="Loading containers: done."
time="2026-09-30T12:34:33.824125002Z" level=info msg="Docker daemon" commit=464cd50 containerd-snapshotter=true storage-driver=overlayfs version=29.8.1
time="2026-09-30T12:34:33.980925252Z" level=info msg="API listen on /var/run/docker.sock"
```

Line by line:

- **12:34:21.347 `Processing signal 'terminated'`.** The stopping daemon got SIGTERM from its supervisor, as systemd sends it on `systemctl stop` or `restart`.
- It then stops every running container the way `docker stop` does: it sends each one its stop signal and waits for the container's stop timeout, 10 seconds unless the container was created with `--stop-timeout` (Compose's `stop_grace_period`) or the daemon has another `default-stop-timeout`. Both containers got their signals at the same moment.
- **web exited at 12:34:21.386**, 39 ms after the signal, with code 0 (its stop signal is not SIGTERM; see below).
- **12:34:31.362 `Container failed to exit within 10s of signal 15 - using the force`.** sleeper got SIGTERM (15), the default stop signal. `sleep` is PID 1 in its container and has no handler, and the kernel does not deliver a signal to a namespace's PID 1 that has no handler for it ([[production]] measures this). After its 10 seconds, the daemon sent SIGKILL. **137** is 128 plus SIGKILL's number, 9.
- **12:34:32.521 `Daemon shutdown complete`**, then the new daemon: `Starting up`, `Loading containers`, `Restoring containers`, the version line, and `API listen` at 12:34:33.98. Starting took under 1.5 seconds; the other 11 went to sleeper.

The nginx image sets its own stop signal:

```console runnable
$ docker image inspect -f "{{.Config.StopSignal}}" nginx:alpine
SIGQUIT
```

SIGQUIT is nginx's graceful shutdown: the master lets its workers finish their requests and exits, as the end of web's log shows:

```console runnable
$ docker logs web 2>&1 | tail -3
2026/09/30 12:34:21 [notice] 1#1: worker process 31 exited with code 0
2026/09/30 12:34:21 [notice] 1#1: worker process 32 exited with code 0
2026/09/30 12:34:21 [notice] 1#1: exit
```

So a restart takes as long as the slowest container's stop. nginx normally stops at once, but not always. Stopped right after it starts, the stop signal can arrive while the image's entrypoint script is still PID 1 (it runs its setup scripts before it replaces itself with nginx), and that shell ignores it:

```console runnable
$ for i in 1 2 3; do docker run -d --name early nginx:alpine >/dev/null; /usr/bin/time -f "%e s" docker stop early; docker rm early >/dev/null; done
early
0.16 s
early
10.16 s
early
10.17 s
```

The first `docker stop` found nginx running; the other two hit the entrypoint and waited out the 10 seconds.

### The shutdown timeout

The stopping daemon does not wait forever. `shutdown-timeout` is "the default shutdown timeout" (from the reference), 15 seconds, and it is a minimum, not a limit. The daemon raises it for containers with long stop timeouts (from the source):

```go
func (daemon *Daemon) shutdownTimeout(cfg *config.Config) int {
	shutdownTimeout := cfg.ShutdownTimeout
	if shutdownTimeout < 0 {
		return -1
	}
	...
	graceTimeout := 5
	for _, c := range daemon.containers.List() {
		stopTimeout := cfg.DefaultStopTimeout
		if c.Config.StopTimeout != nil {
			stopTimeout = *c.Config.StopTimeout
		}
		if stopTimeout < 0 {
			return -1
		}
		if stopTimeout+graceTimeout > shutdownTimeout {
			shutdownTimeout = stopTimeout + graceTimeout
		}
	}
	return shutdownTimeout
}
```

The result is the larger of `shutdown-timeout` and the longest stop timeout plus 5 seconds, over every container the daemon has, running or not. A negative value anywhere, `shutdown-timeout` or a container's `--stop-timeout -1`, means `-1`, which the daemon's own comment calls waiting "indefinitely". When the time runs out, dockerd logs `Force shutdown daemon` and exits with containers still running; if it finishes in time it logs `Clean shutdown succeeded` at debug level (from the source).

To see the computation, turn debug logging on and lower the minimum to 3 seconds. Both keys reload without a restart. `~/daemon.json.bak` is a copy of the node's default file:

```bash runnable
cp /etc/docker/daemon.json /home/learner/daemon.json.bak
```

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
$ jq ". + {\"debug\": true, \"shutdown-timeout\": 3}" /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload
$ grep "Reloaded configuration" /var/log/dockerd.log | tail -1 | grep -oE "shutdown-timeout[^,]+"; docker info --format "{{.Debug}}"
shutdown-timeout\":3
true
```

The reload line prints the new configuration as JSON inside a quoted log field, hence the `\"`. Now two nginx containers, one with a 30-second stop timeout:

```console runnable
$ docker run -d --name web nginx:alpine
2052c10723c9ac283100df43d386d240661fcc6fd3bf78864db599d46abcf616
$ docker run -d --name db --stop-timeout 30 nginx:alpine
7904cf2188e3eb0e4439f9536f0168eb783fbdcb6c4f1620237808cc99851058
$ sudo truncate -s 0 /var/log/dockerd.log
$ time sudo sandbox-dockerd restart

real	0m2.543s
user	0m0.182s
sys	0m0.058s
$ grep -E "shutdown timeout|clean shutdown|shutting down container|shut down container|Force shutdown|Clean shutdown" /var/log/dockerd.log | cut -c1-200
time="2026-09-30T12:34:59.188963305Z" level=debug msg="daemon configured with a 3 seconds minimum shutdown timeout"
time="2026-09-30T12:34:59.189032305Z" level=debug msg="start clean shutdown of all containers with a 35 seconds timeout..."
time="2026-09-30T12:34:59.189060555Z" level=debug msg="shutting down container" container=7904cf2188e3eb0e4439f9536f0168eb783fbdcb6c4f1620237808cc99851058
time="2026-09-30T12:34:59.189070264Z" level=debug msg="shutting down container" container=2052c10723c9ac283100df43d386d240661fcc6fd3bf78864db599d46abcf616
time="2026-09-30T12:34:59.319594680Z" level=debug msg="shut down container" container=7904cf2188e3eb0e4439f9536f0168eb783fbdcb6c4f1620237808cc99851058
time="2026-09-30T12:34:59.337960722Z" level=debug msg="shut down container" container=2052c10723c9ac283100df43d386d240661fcc6fd3bf78864db599d46abcf616
time="2026-09-30T12:34:59.338560847Z" level=debug msg="Clean shutdown succeeded"
```

The minimum was 3 seconds, but db's 30 plus 5 made it **35**. Both containers exited on SIGQUIT in about 150 ms, so the restart took 2.5 seconds; the timeout is only how long the daemon would have waited. On a systemd host, the unit's `TimeoutStopSec` must be longer still, or systemd kills dockerd first (this module's systemd lesson sets it with a drop-in).

### When the daemon crashes

A crash is different: nothing stops the containers. Kill dockerd with SIGKILL. The node's supervisor restarts a dead dockerd by itself, so the `touch` first tells it to leave it stopped (the file is what `sudo sandbox-dockerd stop` creates):

```console runnable
$ docker run -d --name crash-no alpine sleep 1d
cad068c1a292d10c2ebbfbd707dec99d50afd72cf5ad6e2d48d5f98546aa576f
$ docker run -d --name crash-always --restart always alpine sleep 1d
a00cd70b65c350e03ab66e787ed72679a9db2bd3d438b92f062b0691e9dbb9ff
$ sudo touch /run/sandbox-dockerd.stopped; sudo kill -KILL $(cat /var/run/docker.pid)
$ docker ps
Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?
$ ps -eo pid,ppid,args | grep -E "dockerd|containerd|sleep 1d" | grep -v grep
      1       0 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
      7       1 /bin/sh /usr/local/bin/sandbox-dockerd supervise
   7705       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id cad068c1a292d10c2ebbfbd707dec99d50afd72cf5ad6e2d48d5f98546aa576f -address /var/run/docker/containerd/containerd.sock -debug
   7729    7705 sleep 1d
   7760       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id a00cd70b65c350e03ab66e787ed72679a9db2bd3d438b92f062b0691e9dbb9ff -address /var/run/docker/containerd/containerd.sock -debug
   7785    7760 sleep 1d
```

No dockerd, no containerd (the daemon ran containerd as its child, and it went too), yet both `sleep 1d` processes run. Each sits under a `containerd-shim-runc-v2`, whose parent is PID 1, not a daemon: the shim is what keeps a container running without dockerd ([[under-the-hood]]). PID 1 is the node's init and PID 7 its supervisor script; the shims were adopted by PID 1 when they detached from containerd. Start the daemon again:

```console runnable
$ sudo truncate -s 0 /var/log/dockerd.log
$ time sudo sandbox-dockerd start

real	0m11.052s
user	0m0.203s
sys	0m0.040s
$ docker ps -a --format "{{.Names}}  {{.Status}}"
crash-always  Up Less than a second
crash-no  Exited (137) Less than a second ago
$ grep -E "Restoring containers|considered alive|restarting container|starting container|Loading containers" /var/log/dockerd.log | cut -c1-200
time="2026-09-30T12:35:04.019604793Z" level=debug msg="starting containerd binary" binary=/usr/bin/containerd module=supervisor
time="2026-09-30T12:35:04.026098752Z" level=info msg="starting containerd" revision=1294c24a7da8e5a793ed378161673abe94118892 version=v2.3.5
time="2026-09-30T12:35:04.048434543Z" level=info msg="Loading containers: start."
time="2026-09-30T12:35:04.050624793Z" level=info msg="Restoring containers: start."
time="2026-09-30T12:35:04.057302502Z" level=debug msg="shutting down container considered alive by containerd" container=cad068c1a292d10c2ebbfbd707dec99d50afd72cf5ad6e2d48d5f98546aa576f paused=false r
time="2026-09-30T12:35:04.057334127Z" level=debug msg="shutting down container considered alive by containerd" container=a00cd70b65c350e03ab66e787ed72679a9db2bd3d438b92f062b0691e9dbb9ff paused=false r
time="2026-09-30T12:35:14.858243382Z" level=debug msg="starting container" container=a00cd70b65c350e03ab66e787ed72679a9db2bd3d438b92f062b0691e9dbb9ff
time="2026-09-30T12:35:14.917001590Z" level=info msg="Loading containers: done."
```

The first two lines match only because `starting container` is also the start of `starting containerd`: the new daemon starting its containerd again, version v2.3.5. Without live restore, the new daemon finishes the job the dead one never did. It found both containers alive in containerd, logged `shutting down container considered alive by containerd` for each, and stopped them the usual way: SIGTERM, 10 seconds, SIGKILL, which is why the start took 11 seconds. Only then did the restart policies apply: `starting container` a00cd70b65c3…, crash-always, at 12:35:14.858, while crash-no stays `Exited (137)`. A crash without live restore still stops every container, just later.

```diagram daemon-restart-containers
Without live restore, the stopping daemon stops the containers and the starting daemon's restart policies decide which come back; with it, they keep running throughout.
```

## Who comes back after a daemon restart

The `--restart` flag sets a container's restart policy, `no` by default:

```console runnable
$ docker run --help | grep -A1 -- "--restart"
      --restart string                   Restart policy to apply when a
                                         container exits (default "no")
$ docker inspect -f "{{json .HostConfig.RestartPolicy}}" $(docker create alpine) && docker rm $(docker ps -aq) >/dev/null
{"Name":"no","MaximumRetryCount":0}
```

The docs describe the four values in a table. For a daemon restart, two of its rows are wrong. Nine containers test every case: each policy on a container left running, plus containers stopped with `docker stop` or `docker kill` before the restart, and one nginx with `on-failure`:

```bash runnable
S='alpine sleep 1d'
docker run -d --name no-sleep $S
docker run -d --name always-sleep --restart always $S
docker run -d --name always-stopped --restart always $S
docker run -d --name always-killed --restart always $S
docker run -d --name unless-sleep --restart unless-stopped $S
docker run -d --name unless-stopped --restart unless-stopped $S
docker run -d --name onfail-sleep --restart on-failure $S
docker run -d --name onfail-nginx --restart on-failure nginx:alpine
docker run -d --name onfail-stopped --restart on-failure $S
```

```console runnable
$ docker inspect -f "{{.Name}} {{json .HostConfig.RestartPolicy}}" onfail-sleep always-sleep no-sleep
/onfail-sleep {"Name":"on-failure","MaximumRetryCount":0}
/always-sleep {"Name":"always","MaximumRetryCount":0}
/no-sleep {"Name":"no","MaximumRetryCount":0}
```

`MaximumRetryCount` 0 means no limit. Stop three by hand, one second each, and kill one:

```console runnable
$ docker stop -t 1 always-stopped unless-stopped onfail-stopped
always-stopped
unless-stopped
onfail-stopped
$ docker kill always-killed
always-killed
$ docker ps -a --format "table {{.Names}}\t{{.Status}}"
NAMES            STATUS
onfail-stopped   Exited (137) 1 second ago
onfail-nginx     Up 5 seconds
onfail-sleep     Up 6 seconds
unless-stopped   Exited (137) 1 second ago
unless-sleep     Up 6 seconds
always-killed    Exited (137) 1 second ago
always-stopped   Exited (137) 1 second ago
always-sleep     Up 6 seconds
no-sleep         Up 6 seconds
```

Now restart the daemon, with live restore off:

```console runnable
$ time sudo sandbox-dockerd restart

real	0m12.728s
user	0m0.305s
sys	0m0.089s
$ docker ps -a --format "table {{.Names}}\t{{.Status}}"
NAMES            STATUS
onfail-stopped   Up Less than a second
onfail-nginx     Exited (0) 12 seconds ago
onfail-sleep     Up Less than a second
unless-stopped   Exited (137) 14 seconds ago
unless-sleep     Up Less than a second
always-killed    Up Less than a second
always-stopped   Up Less than a second
always-sleep     Up Less than a second
no-sleep         Exited (137) 2 seconds ago
```

Compared with the docs (quotes from the docs):

| Policy | The docs say | Measured after the daemon restart |
| --- | --- | --- |
| `no` | "Don't automatically restart the container. (Default)" | no-sleep stays `Exited (137)`. |
| `on-failure` | "It doesn't restart the container if the daemon restarts." | **Wrong.** onfail-sleep, killed by the stopping daemon with 137, is back, and so is onfail-stopped, which *you* stopped. onfail-nginx exited 0 and stays down. |
| `always` | "If it's manually stopped, it's restarted only when Docker daemon restarts or the container itself is manually restarted." | Right: always-stopped and always-killed are back with always-sleep. |
| `unless-stopped` | "when the container is stopped (manually or otherwise), it isn't restarted even after Docker daemon restarts." | **"Or otherwise" is wrong.** unless-sleep, stopped by the daemon, is back. Only unless-stopped, stopped by hand, stays down. |

The source explains every row. When a container exits, and again for each container when the daemon starts, the restart manager decides (from the source):

```go
switch {
case rm.policy.IsAlways():
	restart = true
case rm.policy.IsUnlessStopped() && !hasBeenManuallyStopped:
	restart = true
case rm.policy.IsOnFailure():
	// the default value of 0 for MaximumRetryCount means that we will not enforce a maximum count
	if maxRetryCount := rm.policy.MaximumRetryCount; maxRetryCount == 0 || rm.restartCount < maxRetryCount {
		restart = exitCode != 0
	}
}
```

- `on-failure` never looks at how the container stopped, only at its last exit code. The daemon's SIGKILL left 137, which is not 0, so it comes back. A manual stop that needed SIGKILL (the `-t 1` above) leaves 137 too.
- `hasBeenManuallyStopped` is set by `docker stop` and `docker kill`, but not while the daemon is shutting down (from the source, `daemon/kill.go`: `if !daemon.IsShuttingDown() { container.HasBeenManuallyStopped = true`). So only your own stop keeps an `unless-stopped` container down; the daemon's does not count.
- `always` ignores the flag entirely. At the next daemon start it brings back even a container you killed.

The restarts at daemon start do not count as restarts:

```console runnable
$ docker inspect -f "{{.Name}} {{.RestartCount}} {{.State.StartedAt}}" onfail-sleep onfail-stopped always-stopped
/onfail-sleep 0 2026-09-30T12:36:13.709468465Z
/onfail-stopped 0 2026-09-30T12:36:13.69888109Z
/always-stopped 0 2026-09-30T12:36:13.709567465Z
```

`RestartCount` only goes up when the restart manager restarts a container after it exits (next section). A starting daemon starts the containers directly.

```quiz
id: after-reboot
question: "Before a planned reboot you stopped container `migrator` with `docker stop` so it would not run again. It has `--restart always`. What happens after the reboot?"
options:
  - text: "It starts again, because always restarts even a container stopped by hand when the daemon starts"
    correct: true
  - text: "It stays stopped, because it was stopped by hand"
    why: "That is unless-stopped. always ignores how the container was stopped once the daemon starts."
  - text: "It stays stopped, because a reboot resets restart counts"
    why: "Restart counts have nothing to do with it; the policy is what the daemon reads at start."
explain: "Use unless-stopped for services an operator may stop on purpose, or remove the container."
```

```quiz
id: onfail-daemon-restart
question: "Container `worker` runs `sleep 1d` with `--restart on-failure`. The daemon restarts without live restore. What happens to worker?"
options:
  - text: "It comes back: the stopping daemon had to kill it, so it exited 137, and on-failure only checks for a non-zero code"
    correct: true
  - text: "It stays exited, because on-failure does not apply to daemon restarts"
    why: "That is what the docs' table says, and the node shows otherwise: onfail-sleep came back."
  - text: "It stays exited, because the daemon stopped it"
    why: "That is the unless-stopped rule, and even there only a manual stop counts."
  - text: "It comes back only if MaximumRetryCount is set"
    why: "0, the default, means no limit."
explain: "An on-failure service that exits 0 on its stop signal, like nginx, stays down instead. Use unless-stopped for services."
```

## The restart manager

A restart policy acts every time a container's main process exits, not only at daemon start. The daemon waits before each restart, and the wait grows (from the source):

```go
const (
	backoffMultiplier = 2
	defaultTimeout    = 100 * time.Millisecond
	maxRestartTimeout = 1 * time.Minute
)
```

A container that fails at once shows it. This one prints the node's uptime in seconds, from `/proc/uptime` (it is not per container, so every container reads the same clock), and exits 1:

```console runnable
$ docker run -d --name loop --restart always alpine sh -c "read up idle < /proc/uptime; echo \$up; exit 1"
dbf5dd8b7e4f4ac8c856e30b212696bb11c1b02644e8b8d7f10848ae34ca37b5
```

14 seconds later:

```console runnable
$ docker ps -a --filter name=loop --format "{{.Names}}  {{.Status}}"
loop  Restarting (1) Less than a second ago
$ docker inspect -f "{{.RestartCount}} {{.State.Status}} {{.State.ExitCode}} {{.State.Restarting}}" loop
8 restarting 1 true
$ docker logs loop
1460.30
1460.46
1460.75
1461.22
1462.13
1463.87
1467.22
1473.70
$ docker logs loop | awk "NR > 1 { printf \"%.2f \", \$1 - p } { p = \$1 } END { print \"\" }"
0.16 0.29 0.47 0.91 1.74 3.35 6.48
```

The gaps between runs are the waits, 0.1, 0.2, 0.4, 0.8, 1.6, 3.2 and 6.4 seconds, each plus the 60 to 150 ms the daemon needs to start a container. The next wait is 12.8 seconds, then 25.6, 51.2, and 60 from then on. Meanwhile the container is **Restarting**: its status shows the last exit code, `(1)`, and when it exited. `RestartCount` is 8 after 8 runs because the daemon counts a restart when it schedules it, at the exit, before the wait:

```console runnable
$ grep "restarting container" /var/log/dockerd.log | tail -n 1
time="2026-09-30T12:41:32.671435668Z" level=info msg="restarting container" container=dbf5dd8b7e4f4ac8c856e30b212696bb11c1b02644e8b8d7f10848ae34ca37b5 exitCode=1 exitedAt="2026-09-30 12:41:32.584581001 +0000 UTC" manualRestart=false restartCount=8 restartPolicy="{always 0}"
```

`restartCount=8` for the restart still waiting, `restartPolicy="{always 0}"` (name and retry limit), and `manualRestart=false`. Each exit is also a `die` event with how long the process ran, in whole seconds:

```console runnable
$ docker events --since 20s --until "$(date +%s)" --filter container=loop --filter event=die --format "{{.Action}} exitCode={{.Actor.Attributes.exitCode}} execDuration={{.Actor.Attributes.execDuration}}" | tail -n 2
die exitCode=1 execDuration=0
die exitCode=1 execDuration=0
```

### The 10-second rule

The docs say (from the docs): "A restart policy only takes effect after a container starts successfully. In this case, starting successfully means that the container is up for at least 10 seconds and Docker has started monitoring it. This prevents a container which doesn't start at all from going into a restart loop." loop never ran for 10 seconds, and it was restarted eight times. What the 10 seconds really do is reset the wait (from the source):

```go
// if the container ran for more than 10s, regardless of status and policy reset
// the timeout back to the default.
if executionDuration.Seconds() >= 10 {
	rm.timeout = 0
}
```

To see it, build an image whose sixth run is long. The script counts its runs in a file inside the container, which survives restarts because a restart reuses the container's filesystem:

```bash runnable
mkdir -p /home/learner/lab/flaky && cd /home/learner/lab/flaky
```

```console runnable
$ cat flaky.sh
#!/bin/sh
n=$(( $(cat /runs 2>/dev/null || echo 0) + 1 ))
echo "$n" > /runs
read up idle < /proc/uptime
echo "run $n started at $up"
if [ "$n" = 6 ]; then sleep "$LONG"; fi
read up idle < /proc/uptime
echo "run $n exited  at $up"
exit 1
$ cat Dockerfile
FROM alpine
COPY --chmod=755 flaky.sh /flaky.sh
ENTRYPOINT ["/flaky.sh"]
$ docker build -q -t flaky .
sha256:ac7c8db59f5de6611f0b2d4cd66382b1357eee516a1442b2275645596160338d
```

Run it twice, with a sixth run of 11 seconds and of 9:

```console runnable
$ docker run -d --name long11 --restart always -e LONG=11 flaky
354e833b60ee5b86c3bbe7f535101e8287a32e6aeebe0a5320c4491509267083
$ docker run -d --name long9 --restart always -e LONG=9 flaky
5ff9238351491bf1ff75b1380f54d0508e6202fae52bb998cfe4afc9aeacce1c
```

19 seconds later:

```console runnable
$ docker logs long11 | head -n 16
run 1 started at 1494.74
run 1 exited  at 1494.74
run 2 started at 1494.99
run 2 exited  at 1494.99
run 3 started at 1495.29
run 3 exited  at 1495.29
run 4 started at 1495.80
run 4 exited  at 1495.80
run 5 started at 1496.70
run 5 exited  at 1496.70
run 6 started at 1498.39
run 6 exited  at 1509.40
run 7 started at 1509.71
run 7 exited  at 1509.71
run 8 started at 1510.02
run 8 exited  at 1510.02
$ docker logs long9 | head -n 16
run 1 started at 1494.88
run 1 exited  at 1494.88
run 2 started at 1495.09
run 2 exited  at 1495.09
run 3 started at 1495.39
run 3 exited  at 1495.39
run 4 started at 1495.89
run 4 exited  at 1495.89
run 5 started at 1496.77
run 5 exited  at 1496.77
run 6 started at 1498.45
run 6 exited  at 1507.46
run 7 started at 1510.74
run 7 exited  at 1510.74
```

Both waited 0.1, 0.2, 0.4, 0.8 and 1.6 seconds (plus start time) before runs 2 to 6. After the long run:

- long11's run 6 lasted 11.01 seconds, so the wait went back to 100 ms: run 7 started 0.31 seconds after run 6 exited, and run 8 another 0.31 later (200 ms plus start time).
- long9's run 6 lasted 9.01 seconds, so the doubling went on: 3.28 seconds, 3.2 plus start time, before run 7.

```console runnable
$ docker events --since 25s --until "$(date +%s)" --filter container=long11 --filter container=long9 --filter event=die --format "{{.Actor.Attributes.name}} execDuration={{.Actor.Attributes.execDuration}}" | sort | uniq -c
      9 long11 execDuration=0
      1 long11 execDuration=11
      6 long9 execDuration=0
      1 long9 execDuration=9
```

The `execDuration` of the long runs, 11 and 9, is what the daemon compared with 10.

A container that does not start at all never gets that far:

```console runnable
$ docker run -d --name nocmd --restart always alpine nosuchcommand
2e14ca2d84d626ff73e5f43c4c4c6538def4be1314e5ba8a4dd31201a6b30580
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "nosuchcommand": executable file not found in $PATH

Run 'docker run --help' for more information
$ docker ps -a --filter name=nocmd --format "{{.Names}}  {{.Status}}"; docker inspect -f "{{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}" nocmd
nocmd  Created
0 created 127
```

The runtime could not execute the command, so the start failed with 127 and the container stayed **Created**. No process ever ran, so no exit reached the restart manager: that is what keeps a broken container out of a restart loop. A process that starts and then fails, like loop, restarts forever with `always`.

### Stopping, starting and updating a restarting container

`docker stop` on a container that is waiting to restart returns at once:

```console runnable
$ time docker stop loop
loop

real	0m0.015s
user	0m0.010s
sys	0m0.002s
$ docker ps -a --filter name=loop --format "{{.Names}}  {{.Status}}"; docker inspect -f "{{.RestartCount}}" loop
loop  Exited (1) Less than a second ago
8
```

There was no process to signal. In the source's words (`daemon/kill.go`): "if the container is currently restarting we do not need to send the signal to the process. Telling the monitor that it should exit on its next event loop is enough". The pending restart was cancelled, and the container is `Exited (1)` with its count kept. This is the docs' rule "If you manually stop a container, the restart policy is ignored until the Docker daemon restarts or the container is manually restarted." A manual start resets both the count and the wait (from the source, `daemon/start.go`: `container.ResetRestartManager(true)` and `container.HasBeenManuallyStopped = false`):

```console runnable
$ docker start loop; sleep 3; docker inspect -f "{{.RestartCount}}" loop
loop
5
$ docker logs loop | tail -n 7 | awk "NR > 1 { printf \"%.2f \", \$1 - p } { p = \$1 } END { print \"\" }"
6.48 0.84 0.21 0.29 0.47 0.92
```

The count started again from 0 and reached 5 in three seconds; the gaps after the manual start (the 0.84) are 0.2, 0.3, 0.5 and 0.9 seconds again. Changing the policy of a restarting container takes effect from its next exit, not the restart already scheduled. A fresh loop, 8 seconds in, while it waits 6.4 seconds for run 8:

```console runnable
$ docker run -d --name loop --restart always alpine sh -c "read up idle < /proc/uptime; echo \$up; exit 1"
e92d9ee2a1bb416afd1a6ccd9fbb9bc29f5872d40e8467438310101f78f5a2ea
$ docker logs loop | wc -l; docker inspect -f "{{.RestartCount}} {{.State.Status}}" loop
7
7 restarting
$ docker update --restart no loop
loop
```

9 seconds later:

```console runnable
$ docker logs loop | wc -l; docker inspect -f "{{.RestartCount}} {{.State.Status}} {{.HostConfig.RestartPolicy.Name}}" loop
8
7 exited no
```

An eighth line: the restart that was already waiting ran. When that run exited, the policy was `no`, so it stayed `exited` and the count stayed 7. `docker update` only swaps the policy the restart manager reads (`SetPolicy`); it does not cancel the timer.

### Limiting retries

`on-failure:N` gives up after N restarts:

```console runnable
$ docker run -d --name retry3 --restart on-failure:3 alpine sh -c "exit 3"
36752f4401eff696ee7e92d0751d95e856d30b6a0ad8f36c3691a18272e03252
$ docker ps -a --filter name=retry3 --format "{{.Names}}  {{.Status}}"; docker inspect -f "{{.RestartCount}} {{json .HostConfig.RestartPolicy}}" retry3
retry3  Exited (3) 3 seconds ago
3 {"Name":"on-failure","MaximumRetryCount":3}
$ docker events --since 10s --until "$(date +%s)" --filter container=retry3 --filter event=start --format "{{.Action}}" | wc -l
4
```

Four starts: the first plus three restarts, then `Exited (3)` for good. A manual start resets the count, so it gets three more:

```console runnable
$ docker start retry3; sleep 4; docker inspect -f "{{.RestartCount}} {{.State.Status}}" retry3
retry3
3 exited
```

The limit only exists for `on-failure`. The CLI and the daemon refuse the other combinations:

```console runnable
$ docker run --rm --restart always alpine true
docker: conflicting options: cannot specify both --restart and --rm

Run 'docker run --help' for more information
$ docker run --restart always:3 alpine true
docker: Error response from daemon: invalid restart policy: maximum retry count can only be used with 'on-failure'

Run 'docker run --help' for more information
$ docker run --restart sometimes alpine true
docker: Error response from daemon: invalid restart policy: unknown policy 'sometimes'; use one of 'no', 'always', 'on-failure', or 'unless-stopped'

Run 'docker run --help' for more information
```

The first is the CLI's own check: a container removed when it exits cannot also be restarted when it exits. The other two come from the daemon.

### Changing a policy in place

`docker update` changes the policy of a container that exists, running or not, without recreating it:

```console runnable
$ docker update --help | grep -A1 -- "--restart"
      --restart string             Restart policy to apply when a
                                   container exits
$ docker run -d --name web nginx:alpine
8d1ca17ff0a33ab3440b0f840edaecb7c5b85acf3e4b99f3f116e41110c77cc5
$ docker update --restart unless-stopped web
web
$ docker inspect -f "{{json .HostConfig.RestartPolicy}}" web
{"Name":"unless-stopped","MaximumRetryCount":0}
$ docker update --restart on-failure:5 web && docker inspect -f "{{json .HostConfig.RestartPolicy}}" web
web
{"Name":"on-failure","MaximumRetryCount":5}
```

The docs' example for every running container, which prints the short IDs it updated:

```console runnable
$ docker run -d --name worker alpine sleep 1d
239e31c3647146d2e08eebcdd9143ceb295c71ac0ccdca0a63c0576ddb122878
$ docker update --restart unless-stopped $(docker ps -q)
239e31c36471
8d1ca17ff0a3
```

A container started with `--rm` cannot get a policy later:

```console runnable
$ docker run -d --rm --name scratchpad alpine sleep 1d
f2a2141af270497cc5d7bab668629f6b10736dc754a347fd435fc96ecb493083
$ docker update --restart always scratchpad
Error response from daemon: Cannot update container f2a2141af270497cc5d7bab668629f6b10736dc754a347fd435fc96ecb493083: Restart policy cannot be updated because AutoRemove is enabled for the container
```

```command
id: update-all-unless-stopped
question: "Give every running container the unless-stopped restart policy without recreating any of them."
accept:
  - docker update --restart unless-stopped $(docker ps -q)
  - docker update --restart=unless-stopped $(docker ps -q)
  - docker container update --restart unless-stopped $(docker ps -q)
pattern: '^docker (container )?update --restart[ =]unless-stopped \$\(docker (ps|container ls) -q\)$'
```

### A foreground container with a policy

The docs' example runs a container with a policy in the foreground. The script counts to five and exits 1:

```bash runnable
mkdir -p /home/learner/lab/ss && cd /home/learner/lab/ss
```

```console runnable
$ cat Dockerfile
FROM busybox:latest
COPY --chmod=755 <<"EOF" /start.sh
echo "Starting..."
for i in $(seq 1 5); do
  echo "$i"
  sleep 1
done
echo "Exiting..."
exit 1
EOF
ENTRYPOINT /start.sh
$ docker build -q -t startstop .
sha256:cb3c1546978fd2ac0065da3a01a31d294fa4e00f12814be86550c8182f4ed548
$ docker run --name ss --restart always startstop; echo "CLI exit status: $?"
Starting...
1
2
3
4
5
Exiting...
CLI exit status: 1
```

The attached CLI ended with the first run and passed on its exit code, 1, while the daemon went on restarting the container:

```console runnable
$ docker ps --format "table {{.Image}}\t{{.Command}}\t{{.Status}}\t{{.Names}}"
IMAGE       COMMAND                  STATUS                                  NAMES
startstop   "/bin/sh -c /start.sh"   Restarting (1) Less than a second ago   ss
```

`docker ps` caught it inside its first 100 ms wait. The shell-form `ENTRYPOINT` became `/bin/sh -c /start.sh`. Two seconds later, attach to the run in progress:

```console runnable
$ docker container attach ss; echo "attach exit status: $?"
3
4
5
Exiting...
attach exit status: 1
$ docker inspect -f "{{.RestartCount}} {{.State.Status}}" ss
2 restarting
```

attach joined the second run after `2` and was "detached again the next time the container exits" (from the docs), with that run's exit code.

The docs also warn (from the docs): "Don't combine Docker restart policies with host-level process managers, as this creates conflicts." If systemd or supervisor starts a container with `docker start`, leave its policy at `no`. Process managers inside a container "aren't Docker-aware" and Docker doesn't recommend them ([[production]] runs one).

```quiz
id: backoff
question: "A container with `--restart always` has failed within a second of every start for a while, and its last wait was 6.4 seconds. Its next run stays up for 12 seconds and then fails. How long does the daemon wait before starting it again?"
options:
  - text: "About 100 ms, because a run of 10 seconds or more resets the wait"
    correct: true
  - text: "12.8 seconds, the next doubling"
    why: "That is what long9 got after a 9-second run. At 10 seconds or more, the wait starts over."
  - text: "It does not restart it, because it ran for more than 10 seconds"
    why: "always restarts after every exit; the 10 seconds only reset the wait."
  - text: "60 seconds, the maximum"
    why: "The wait reaches a minute only after many quick failures in a row."
explain: "The waits are 100 ms doubling up to one minute, and they start over after a run of at least 10 seconds or a manual start."
```

## Live restore

With live restore on, the stopping daemon leaves every container running, and the starting daemon reconnects to them. The docs' two ways to turn it on (from the docs): add `"live-restore": true` to daemon.json and "Restart the Docker daemon. On Linux, you can avoid a restart (and avoid any downtime for your containers) by reloading the Docker daemon", or start dockerd with `--live-restore`, which "isn't recommended because it doesn't set up the environment that `systemd` or another process manager would use". Use the file, and a reload. debug stays on to show the restore:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
$ jq ". + {\"live-restore\": true, \"debug\": true}" /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload
$ grep "Reloaded configuration" /var/log/dockerd.log | tail -n 1 | grep -oE "live-restore[^,]+"
live-restore\":true
$ docker info --format "{{.LiveRestoreEnabled}}"
true
$ docker info 2>/dev/null | grep "Live Restore"
 Live Restore Enabled: true
```

Five containers test it: nginx with a published port, a plain `sleep`, a container that writes a 128-byte line to its output about 90 times a second (a 6-digit counter, the time in seconds, and zeros), one that exits 3 after 8 seconds with `on-failure`, and one that exits after 8 seconds with `--rm`:

```console runnable
$ docker run -d --name lr-web -p 8080:80 nginx:alpine
19d782c3d990f6782eccb16fedacd784d2c82dadfb914024f6067700b849a335
$ docker run -d --name lr-sleep alpine sleep 1d
516417d2cde826dd828b0d0ec545e2a4e15abc3c0907488b8881d02ded603c95
$ docker run -d --name lr-chatty alpine sh -c "i=0; while :; do i=\$((i+1)); printf \"%06d %s %0109d\n\" \$i \$(date +%s) 0; usleep 10000; done"
32f73835188f47d469f982f30f384907d2b6459d593e40e70b404d71fff7080e
$ docker run -d --name lr-exit --restart on-failure alpine sh -c "sleep 8; exit 3"
4ab2e79bc9e9c73f25e5fb24b1796f20a85d1ace3ffe6697dddacec70d9dc0a3
$ docker run -d --name lr-rm --rm alpine sleep 8
f7196d31b95fc664401d7615a7c65e9bb5dd3e1e0a43525a9eaa5d72b3e5b4ff
```

Save a few values for later, the chatty container's PID, its shim's PID and nginx's address:

```bash runnable
docker inspect -f "{{.State.Pid}}" lr-chatty > /home/learner/chatty-pid
awk '/PPid/ { print $2 }' /proc/$(cat /home/learner/chatty-pid)/status > /home/learner/chatty-shim
docker inspect -f "{{.NetworkSettings.Networks.bridge.IPAddress}}" lr-web > /home/learner/lr-ip
```

```console runnable
$ docker ps --format "table {{.ID}}\t{{.Names}}\t{{.Status}}"
CONTAINER ID   NAMES       STATUS
f7196d31b95f   lr-rm       Up 3 seconds
4ab2e79bc9e9   lr-exit     Up 3 seconds
32f73835188f   lr-chatty   Up 3 seconds
516417d2cde8   lr-sleep    Up 3 seconds
19d782c3d990   lr-web      Up 3 seconds
$ docker inspect -f "{{.Name}} pid={{.State.Pid}} started={{.State.StartedAt}}" lr-web lr-sleep lr-chatty
/lr-web pid=12168 started=2026-09-30T12:51:16.751716216Z
/lr-sleep pid=12271 started=2026-09-30T12:51:16.935547216Z
/lr-chatty pid=12327 started=2026-09-30T12:51:17.059821799Z
$ ps -eo pid,ppid,comm | grep -wE "PID|dockerd|containerd|docker-proxy"
    PID    PPID COMMAND
      7       1 sandbox-dockerd
  11618       7 dockerd
  11666   11618 containerd
  12144       1 containerd-shim
  12182   11618 docker-proxy
  12189   11618 docker-proxy
  12247       1 containerd-shim
  12303       1 containerd-shim
  12372       1 containerd-shim
  12465       1 containerd-shim
```

dockerd (11618) runs containerd (11666) and two `docker-proxy` processes, which listen on port 8080 for IPv4 and IPv6. The five shims have PID 1 as their parent. PID 7 is the node's supervisor script, listed because its name contains `dockerd`. (`ps` shows a process name, cut to 15 characters: `containerd-shim` is `containerd-shim-runc-v2`.)

Where does the chatty container's output go? Each line is 128 bytes, and the container's standard output is a pipe:

```console runnable
$ docker logs lr-chatty | tail -n 1 | wc -c
128
$ sudo readlink /proc/$(cat /home/learner/chatty-pid)/fd/1
pipe:[282063]
```

All the standard streams of a fresh container (`sleep 1d`, started with `docker run -d --name pipes alpine sleep 1d`; its PID is in `~/pipes-pid`) show the whole path. The container's own file descriptors (the first, empty line is `ls`'s `total` line with its fields cut away):

```console runnable
$ sudo ls -l /proc/$(cat /home/learner/pipes-pid)/fd | awk "{ print \$9, \$10, \$11 }"

0 -> /dev/null
1 -> pipe:[430081]
2 -> pipe:[430082]
```

Input is `/dev/null`, because it was run without `-i`; output (1) and error (2) are two pipes. Its shim, the container's parent process:

```console runnable
$ sudo ls -l /proc/$(awk "/PPid/ { print \$2 }" /proc/$(cat /home/learner/pipes-pid)/status)/fd | grep -E "pipe|std" | awk "{ print \$9, \$10, \$11 }" | sed -E "s/([0-9a-f]{12})[0-9a-f]{52}/\1/g"
12 -> /run/docker/containerd/63fde6689f5c/63fde6689f5c-stdout
13 -> pipe:[430082]
14 -> /run/docker/containerd/63fde6689f5c/63fde6689f5c-stdout
15 -> /run/docker/containerd/63fde6689f5c/63fde6689f5c-stdout
16 -> /run/docker/containerd/63fde6689f5c/63fde6689f5c-stdout
17 -> /run/docker/containerd/63fde6689f5c/63fde6689f5c-stderr
19 -> /run/docker/containerd/63fde6689f5c/63fde6689f5c-stderr
20 -> /run/docker/containerd/63fde6689f5c/63fde6689f5c-stderr
21 -> /run/docker/containerd/63fde6689f5c/63fde6689f5c-stderr
3 -> pipe:[430081]
```

(the `sed` shortens the 64-character container ID to 12). The shim reads the two pipes, 430081 on its fd 3 and 430082 on 13, and writes what it reads into two FIFOs, named pipes that live in the file system, under `/run/docker/containerd/<id>/`: `…-stdout` (open four times, fds 12 and 14 to 16) and `…-stderr` (17 and 19 to 21). dockerd opens the other ends of the FIFOs, reads them, and stores each line for `docker logs`. The chatty container's shim looks the same. The next commands use a helper, `short`, which cuts log lines for reading: the timestamp down to the time, 64-character IDs down to 12, and the fields after `paused=`, `namespace=` or `module=` off:

```bash runnable
short() { sed -E -e "s/^time=\"[^\"]*T([0-9:.]{12})[0-9]*Z\"/\1/" -e "s/([0-9a-f]{12})[0-9a-f]{52}/\1/g" -e "s/ (paused|namespace|module)=.*//"; }
```

```console runnable
$ sudo ls -l /proc/$(cat /home/learner/chatty-shim)/fd | grep -E "pipe|stdout" | short | awk "{ print \$9, \$10, \$11 }"
12 -> /run/docker/containerd/32f73835188f/32f73835188f-stdout
13 -> pipe:[282064]
14 -> /run/docker/containerd/32f73835188f/32f73835188f-stdout
15 -> /run/docker/containerd/32f73835188f/32f73835188f-stdout
16 -> /run/docker/containerd/32f73835188f/32f73835188f-stdout
3 -> pipe:[282063]
```

So a line the container writes goes into its pipe (282063), the shim copies it into the FIFO, and dockerd reads the FIFO. 282064 is the container's standard error.

### The daemon is down

Stop the daemon, and note the time:

```console runnable
$ date +%s > /home/learner/t-stop; time sudo sandbox-dockerd stop

real	0m1.505s
user	0m0.003s
sys	0m0.000s
$ awk "/Processing signal/ { n = NR } { line[NR] = \$0 } END { for (i = n; i <= NR; i++) print line[i] }" /var/log/dockerd.log | short
12:51:20.517 level=info msg="Processing signal 'terminated'"
12:51:20.539 level=debug msg="Clean shutdown succeeded"
12:51:20.539 level=debug msg="cleaning up proxy network namespace pool"
12:51:20.539 level=info msg="stopping event stream following graceful shutdown" error="context canceled"
12:51:20.539 level=info msg="stopping containerd healthcheck following graceful shutdown" binary=/usr/bin/containerd
12:51:20.539 level=info msg="stopping event stream following graceful shutdown" error="context canceled"
12:51:21.540 level=info msg="Daemon shutdown complete"
```

No container is stopped: `Clean shutdown succeeded` comes 22 ms after the signal. `Shutdown()` returns early (from the source):

```go
// Keep mounts and networking running on daemon shutdown if
// we are to keep containers running and restore them.

cfg := &daemon.config().Config
if cfg.LiveRestoreEnabled && daemon.containers != nil {
	// check if there are any running containers, if none we should do some cleanup
	if ls, err := daemon.Containers(ctx, &backend.ContainerListOptions{}); len(ls) != 0 || err != nil {
		// metrics plugins still need some cleanup
		metrics.CleanupPlugin(daemon.PluginStore)
		return err
	}
}
```

With no running containers, it does the full shutdown instead. What does not work now:

```console runnable
$ docker ps
failed to connect to the docker API at unix:///var/run/docker.sock; check if the path is correct and if the daemon is running: dial unix /var/run/docker.sock: connect: no such file or directory
```

The error differs from the crash's `Cannot connect to the Docker daemon`: a daemon that stops cleanly removes its socket, so the CLI finds no file (`no such file or directory`); after SIGKILL the file stayed and nobody answered it. What still runs:

```console runnable
$ ps -eo pid,ppid,comm | grep -wE "PID|dockerd|containerd|containerd-shim-runc-v2|docker-proxy|nginx|sh|sleep"
    PID    PPID COMMAND
      7       1 sandbox-dockerd
  12144       1 containerd-shim
  12168   12144 nginx
  12247       1 containerd-shim
  12271   12247 sleep
  12303       1 containerd-shim
  12327   12303 sh
  12372       1 containerd-shim
  12400   12372 sh
  12423   12400 sleep
  12465       1 containerd-shim
  12491   12465 sleep
  13415       7 sleep
```

Every container process, under its shim, and nothing of the daemon: no dockerd, no containerd, no docker-proxy. 12327 `sh` is lr-chatty; 12400 `sh` with its `sleep` 12423 is lr-exit, 12491 is lr-rm; 13415 `sleep` is the node supervisor's own. The network is half there:

```console runnable
$ curl -s -o /dev/null -w "%{http_code}\n" -m 2 http://localhost:8080/
000
$ hostname -i
172.19.0.3
$ curl -s -o /dev/null -w "%{http_code}\n" -m 2 http://$(hostname -i):8080/
200
$ curl -s -o /dev/null -w "%{http_code}\n" -m 2 http://$(cat /home/learner/lr-ip)/
200
$ sudo iptables -t nat -S DOCKER | grep 8080
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.2:80
```

`000` means curl got no HTTP answer at all. Port 8080 on `localhost` was docker-proxy's, and docker-proxy was a child of the daemon. The node's own address, 172.19.0.3, still works, because the DNAT rule that rewrites port 8080 to nginx at 172.17.0.2:80 is in the kernel, not in the daemon, and so is the container's address on `docker0`. Clients on other machines reach published ports through that rule; clients on the host itself using `localhost` wait for the daemon.

Logging stops next. After 18 more seconds, the chatty container's process is asleep in the kernel's `pipe_write`, waiting for room in a full pipe:

```console runnable
$ cat /proc/$(cat /home/learner/chatty-pid)/wchan; echo; grep State /proc/$(cat /home/learner/chatty-pid)/status
pipe_write
State:	S (sleeping)
```

### The daemon is back

```console runnable
$ date +%s > /home/learner/t-start; time sudo sandbox-dockerd start

real	0m1.405s
user	0m0.271s
sys	0m0.096s
$ docker ps -a --format "table {{.ID}}\t{{.Names}}\t{{.Status}}"
CONTAINER ID   NAMES       STATUS
4ab2e79bc9e9   lr-exit     Up 2 seconds
32f73835188f   lr-chatty   Up 26 seconds
516417d2cde8   lr-sleep    Up 26 seconds
19d782c3d990   lr-web      Up 26 seconds
$ docker inspect -f "{{.Name}} pid={{.State.Pid}} started={{.State.StartedAt}}" lr-web lr-sleep lr-chatty
/lr-web pid=12168 started=2026-09-30T12:51:16.751716216Z
/lr-sleep pid=12271 started=2026-09-30T12:51:16.935547216Z
/lr-chatty pid=12327 started=2026-09-30T12:51:17.059821799Z
```

The same PIDs and start times: the three containers ran straight through. The two that exited while the daemon was down were handled at start, lr-rm removed and lr-exit restarted:

```console runnable
$ docker inspect -f "{{.RestartCount}} {{.State.StartedAt}}" lr-exit
0 2026-09-30T12:51:41.125021421Z
$ curl -s -o /dev/null -w "%{http_code}\n" -m 2 http://localhost:8080/
200
$ ps -eo pid,ppid,comm | grep -wE "PID|dockerd|containerd|docker-proxy"
    PID    PPID COMMAND
      7       1 sandbox-dockerd
  12144       1 containerd-shim
  12247       1 containerd-shim
  12303       1 containerd-shim
  15467       7 dockerd
  15507   15467 containerd
  15941   15467 docker-proxy
  15948   15467 docker-proxy
  16001       1 containerd-shim
```

A new dockerd and containerd, new docker-proxy processes (localhost answers again), the three old shims, and one new shim, 16001, for lr-exit's new run. The restore, from the log (the first two lines are containerd starting again, caught by `starting container`):

```console runnable
$ awk "/Processing signal/ { n = NR } { line[NR] = \$0 } END { for (i = n; i <= NR; i++) print line[i] }" /var/log/dockerd.log | grep -E "Restoring containers|restoring container|cleaning up dead|setting stopped state|done restoring|starting container|Loading containers" | short
12:51:40.180 level=debug msg="starting containerd binary" binary=/usr/bin/containerd
12:51:40.192 level=info msg="starting containerd" revision=1294c24a7da8e5a793ed378161673abe94118892 version=v2.3.5
12:51:40.213 level=info msg="cleaning up dead shim" id=4ab2e79bc9e9
12:51:40.219 level=warning msg="warnings while cleaning up dead shim" id=4ab2e79bc9e9
12:51:40.219 level=info msg="cleaning up dead shim" id=f7196d31b95f
12:51:40.223 level=warning msg="warnings while cleaning up dead shim" id=f7196d31b95f
12:51:40.246 level=info msg="Loading containers: start."
12:51:40.253 level=info msg="Restoring containers: start."
12:51:40.268 level=debug msg="restoring container" container=f7196d31b95f
12:51:40.268 level=debug msg="restoring container" container=516417d2cde8
12:51:40.268 level=debug msg="restoring container" container=32f73835188f
12:51:40.269 level=debug msg="restoring container" container=19d782c3d990
12:51:40.269 level=debug msg="restoring container" container=4ab2e79bc9e9
12:51:40.270 level=debug msg="setting stopped state" container=4ab2e79bc9e9
12:51:40.270 level=debug msg="setting stopped state" container=f7196d31b95f
12:51:40.274 level=debug msg="done restoring container" container=19d782c3d990
12:51:40.274 level=debug msg="done restoring container" container=32f73835188f
12:51:40.274 level=debug msg="done restoring container" container=516417d2cde8
12:51:40.349 level=debug msg="done restoring container" container=4ab2e79bc9e9
12:51:40.349 level=debug msg="done restoring container" container=f7196d31b95f
12:51:41.116 level=debug msg="starting container" container=4ab2e79bc9e9
12:51:41.203 level=info msg="Loading containers: done."
```

- `cleaning up dead shim` (from containerd, which logs to the same file): the shims of 4ab2e79bc9e9 (lr-exit) and f7196d31b95f (lr-rm) had exited with their processes.
- `restoring container` for all five, then `setting stopped state` for those two: they are recorded as exited, with their exit codes.
- `starting container` 4ab2e79bc9e9: lr-exit's `on-failure` saw its exit code 3. Like the restarts at daemon start earlier, it does not count: `RestartCount` 0.
- lr-rm was removed rather than restarted. For `--rm` containers the source's rule is "Remove the container if live-restore is disabled or if the container has already exited."

### How much a container can log while the daemon is away

The docs (from the docs): "If the daemon is down for a long time, running containers may fill up the FIFO log the daemon normally reads. A full log blocks containers from logging more data. The default buffer size is 64K." Count the chatty container's lines per second, from two seconds before the stop:

```console runnable
$ cat /home/learner/t-stop /home/learner/t-start
1790772680
1790772700
$ docker logs lr-chatty | awk "{ print \$2 }" | uniq -c | awk -v a=$(cat /home/learner/t-stop) "\$2 >= a - 2" | head -n 22
     84 1790772678
     90 1790772679
     90 1790772680
     88 1790772681
     88 1790772682
     87 1790772683
     87 1790772684
     90 1790772685
     91 1790772686
     89 1790772687
     88 1790772688
     90 1790772689
     88 1790772690
     90 1790772691
     85 1790772692
     13 1790772693
     65 1790772700
     88 1790772701
     90 1790772702
     52 1790772703
```

The daemon stopped at …680. The container went on writing about 88 lines a second as if nothing had happened, for 13 seconds. Then, at …693, its writes blocked, and no lines at all carry the times …694 to …699. The daemon started at …700 and read the FIFO again, the write returned, and the lines went on at the full rate. How much fitted:

```console runnable
$ docker logs lr-chatty | awk -v a=$(cat /home/learner/t-stop) -v b=$(cat /home/learner/t-start) "\$2 >= a && \$2 < b" | wc -lc
     1164    148992
```

1,164 lines, 148,992 bytes, more than twice 64K. The lines of …680 written before 12:51:20.539 were still read by the stopping daemon, and the rest waited in more than one buffer: the container's pipe into the shim and the FIFO out of it are each a kernel pipe buffer, and the shim holds what it has read from the first while it waits to write it into the second. A kernel pipe holds 16 pages by default:

```console runnable
$ getconf PAGESIZE; cat /proc/sys/fs/pipe-max-size
4096
1048576
```

16 of the node's 4096-byte pages are 65,536 bytes, the docs' "64K". A container that logs faster fills them sooner, and while it is blocked it does no work at all: here the loop stopped counting. Only the daemon coming back drains them; the docs put it as "you must restart the Docker daemon to flush them". The docs also point at `/proc/sys/fs/pipe-max-size` to "modify the kernel's buffer size", a setting for the whole host's kernel that "You can't modify" on Docker Desktop. Its value, 1 MiB here, is the most a program may ask for when it resizes a pipe (`fcntl` with `F_SETPIPE_SZ`), not what a new pipe gets, so raising it alone does not enlarge the containers' pipes.

### Reload and restart: which daemon decides

Take the keys out of daemon.json again and reload:

```console runnable
$ sudo cp /home/learner/daemon.json.bak /etc/docker/daemon.json && sudo sandbox-dockerd reload
$ docker info --format "live-restore={{.LiveRestoreEnabled}} debug={{.Debug}}"
live-restore=true debug=true
```

Both stay on. A reload changes only the keys the file sets (from the source: `if conf.IsValueSet("live-restore") { newCfg.LiveRestoreEnabled = conf.LiveRestoreEnabled }`), so a missing key keeps its current value. To turn it off with a reload, write `"live-restore": false`. Now the other trap: change the file and **restart** instead of reloading. With `false` in the file, while the running daemon still has it on:

```console runnable
$ jq ". + {\"live-restore\": false, \"debug\": true}" /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && time sudo sandbox-dockerd restart

real	0m12.967s
user	0m0.094s
sys	0m0.041s
$ docker ps -a --format "table {{.Names}}\t{{.Status}}"
NAMES       STATUS
lr-chatty   Exited (137) 1 second ago
lr-sleep    Exited (137) 1 second ago
lr-web      Exited (0) 11 seconds ago
$ awk "/Processing signal/ { n = NR } { line[NR] = \$0 } END { for (i = n; i <= NR; i++) print line[i] }" /var/log/dockerd.log | grep -E "Processing signal|shutdown|shutting down container|Restoring containers|Loading containers" | short
12:51:44.785 level=info msg="Processing signal 'terminated'"
12:51:44.803 level=debug msg="Clean shutdown succeeded"
12:51:44.803 level=info msg="stopping event stream following graceful shutdown" error="context canceled"
12:51:44.803 level=info msg="stopping event stream following graceful shutdown" error="context canceled"
12:51:44.803 level=info msg="stopping containerd healthcheck following graceful shutdown" binary=/usr/bin/containerd
12:51:45.804 level=info msg="Daemon shutdown complete"
12:51:46.410 level=info msg="Loading containers: start."
12:51:46.412 level=info msg="Restoring containers: start."
12:51:46.428 level=debug msg="shutting down container considered alive by containerd" container=516417d2cde8
12:51:46.429 level=debug msg="shutting down container considered alive by containerd" container=32f73835188f
12:51:46.429 level=debug msg="shutting down container considered alive by containerd" container=19d782c3d990
12:51:57.506 level=info msg="Loading containers: done."
```

The stopping daemon still had live restore on and left the containers running (`Clean shutdown succeeded` 18 ms after the signal). The starting one had it off, found them alive, and stopped them: `shutting down container considered alive by containerd` for each, then 11 seconds until `Loading containers: done.` (nginx exited 0 on SIGQUIT, the other two needed SIGKILL). The other direction, `true` in the file while the running daemon has it off:

```console runnable
$ docker start lr-web lr-sleep lr-chatty
lr-web
lr-sleep
lr-chatty
$ jq ". + {\"live-restore\": true, \"debug\": true}" /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && time sudo sandbox-dockerd restart

real	0m13.806s
user	0m0.377s
sys	0m0.178s
$ docker ps -a --format "table {{.Names}}\t{{.Status}}"; docker info --format "live-restore={{.LiveRestoreEnabled}}"
NAMES       STATUS
lr-chatty   Exited (137) 3 seconds ago
lr-sleep    Exited (137) 3 seconds ago
lr-web      Exited (0) 13 seconds ago
live-restore=true
$ awk "/Processing signal/ { n = NR } { line[NR] = \$0 } END { for (i = n; i <= NR; i++) print line[i] }" /var/log/dockerd.log | grep -E "Processing signal|shutdown|shutting down container|shut down container|Daemon shutdown complete" | short
12:51:58.037 level=info msg="Processing signal 'terminated'"
12:51:58.037 level=debug msg="daemon configured with a 15 seconds minimum shutdown timeout"
12:51:58.037 level=debug msg="start clean shutdown of all containers with a 15 seconds timeout..."
12:51:58.037 level=debug msg="shutting down container" container=516417d2cde8
12:51:58.037 level=debug msg="shutting down container" container=19d782c3d990
12:51:58.037 level=debug msg="shutting down container" container=32f73835188f
12:51:58.197 level=debug msg="shut down container" container=19d782c3d990
12:52:08.855 level=debug msg="shut down container" container=32f73835188f
12:52:08.860 level=debug msg="shut down container" container=516417d2cde8
12:52:08.865 level=info msg="stopping event stream following graceful shutdown" error="<nil>"
12:52:08.868 level=debug msg="Clean shutdown succeeded"
12:52:08.872 level=info msg="stopping containerd healthcheck following graceful shutdown" binary=/usr/bin/containerd
12:52:08.872 level=info msg="stopping event stream following graceful shutdown" error="context canceled"
12:52:09.873 level=info msg="Daemon shutdown complete"
```

The stopping daemon had it off, so it stopped everything, with a 15-second timeout (the default minimum, and 10 plus 5). Live restore is on now, for the next restart. Either way: **the stopping daemon keeps or stops the containers, and the starting one keeps or stops what it finds.** Turn live restore on with a reload, check `docker info`, and only then restart.

Back to the defaults. The reload above showed that removing keys does not reset them, so this needs a restart, after removing the containers:

```bash runnable
docker rm -f -v $(docker ps -aq)
sudo cp /home/learner/daemon.json.bak /etc/docker/daemon.json && sudo sandbox-dockerd restart
```

```console runnable
$ docker info --format "live-restore={{.LiveRestoreEnabled}} debug={{.Debug}}"
live-restore=false debug=false
```

## Where live restore stops

### Changed daemon settings

The docs (from the docs): "The live restore option only works to restore containers if the daemon options, such as bridge IP addresses and graph driver, didn't change. If any of these daemon-level configuration options have changed, the live restore may not work and you may need to manually stop the containers." Try the bridge address. Live restore goes on again, with a reload:

```bash runnable
jq '. + {"live-restore": true}' /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload
```

With it on, and one container on the default bridge:

```console runnable
$ docker info --format "{{.LiveRestoreEnabled}}"
true
$ docker run -d --name keep alpine sleep 1d
9c629e8fd164ff79757af9de1b38ec31e2908b61fd5a417f5e7f9a19e9eb29b2
$ docker inspect -f "{{.State.Pid}} {{.NetworkSettings.Networks.bridge.IPAddress}} gw={{.NetworkSettings.Networks.bridge.Gateway}}" keep
24467 172.17.0.2 gw=172.17.0.1
$ ip -4 -o addr show docker0 | awk "{ print \$2, \$4 }"
docker0 172.17.0.1/16
```

Move the default bridge to 10.99.0.1/24 with `bip` and restart:

```console runnable
$ jq ". + {\"live-restore\": true, \"bip\": \"10.99.0.1/24\"}" /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && time sudo sandbox-dockerd restart

real	0m2.670s
user	0m0.245s
sys	0m0.099s
$ sandbox-dockerd status
running, pid 24565
$ docker ps --format "table {{.Names}}\t{{.Status}}"
NAMES     STATUS
keep      Up 2 seconds
$ docker inspect -f "{{.State.Pid}} {{.NetworkSettings.Networks.bridge.IPAddress}} gw={{.NetworkSettings.Networks.bridge.Gateway}}" keep
24467 172.17.0.2 gw=172.17.0.1
$ ip -4 -o addr show docker0 | awk "{ print \$2, \$4 }"
docker0 172.17.0.1/16
$ docker network inspect bridge -f "{{json .IPAM.Config}}"
[{"Subnet":"172.17.0.0/16","Gateway":"172.17.0.1"}]
$ docker exec keep ping -c 1 -W 2 172.17.0.1 | grep "packets"
1 packets transmitted, 1 packets received, 0% packet loss
$ docker run --rm alpine ip -4 -o addr show eth0 | awk "{ print \$2, \$4 }"
eth0 172.17.0.3/16
```

The daemon started and keep runs on, but the new `bip` did nothing: `docker0`, the bridge network and a brand-new container are all still on 172.17.0.0/16. The daemon restored the network its live containers use, and the file says something else. Only a restart with nothing to restore applies it:

```console runnable
$ docker rm -f keep && time sudo sandbox-dockerd restart
keep

real	0m2.711s
user	0m0.132s
sys	0m0.054s
$ ip -4 -o addr show docker0 | awk "{ print \$2, \$4 }"
docker0 10.99.0.1/24
$ docker network inspect bridge -f "{{json .IPAM.Config}}"
[{"Subnet":"10.99.0.0/24","Gateway":"10.99.0.1"}]
$ docker run --rm alpine ip -4 -o addr show eth0 | awk "{ print \$2, \$4 }"
eth0 10.99.0.2/24
```

Plan network and storage changes for a window when containers can stop. And removing `bip` again does not move the bridge back. Put the default file back and restart:

```bash runnable
sudo cp /home/learner/daemon.json.bak /etc/docker/daemon.json && sudo sandbox-dockerd restart
```

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
$ ip -4 -o addr show docker0 | awk "{ print \$2, \$4 }"
docker0 10.99.0.1/24
$ docker network inspect bridge -f "{{json .IPAM.Config}}"
[{"Subnet":"10.99.0.0/24","Gateway":"10.99.0.1"}]
```

Without `bip`, the daemon kept the address `docker0` already had. Setting the old address explicitly moves it, and then the key can go:

```console runnable
$ jq ". + {\"bip\": \"172.17.0.1/16\"}" /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd restart && ip -4 -o addr show docker0 | awk "{ print \$2, \$4 }"
docker0 172.17.0.1/16
$ sudo cp /home/learner/daemon.json.bak /etc/docker/daemon.json && sudo sandbox-dockerd restart && ip -4 -o addr show docker0 | awk "{ print \$2, \$4 }"
docker0 172.17.0.1/16
```

### Upgrades

The docs (from the docs): live restore "is only supported when installing patch releases (`YY.MM.x`), not for major (`YY.MM`) daemon upgrades." 29.8.1 to 29.8.2 keeps containers running; 29.8 to 29.9 or 30.0 does not. And "If you skip releases during an upgrade, the daemon may not restore its connection to the containers. If the daemon can't restore the connection, it can't manage the running containers and you must stop them manually." Installing a package restarts the daemon (this module's systemd lesson), so a minor upgrade needs a window.

The docs also note that live restore "isn't supported for Windows containers, but it does work for Linux containers running on Docker Desktop for Windows."

### Swarm

The docs (from the docs): "The live restore option only pertains to standalone containers, and not to Swarm services." On Linux it is stricter than that. Turn live restore on again:

```bash runnable
jq '. + {"live-restore": true}' /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload
```

```console runnable
$ docker swarm init --advertise-addr 127.0.0.1
Error response from daemon: --live-restore daemon configuration is incompatible with swarm mode
```

The check is in the daemon's configuration (from the source, `daemon/config/config_linux.go`):

```go
// IsSwarmCompatible defines if swarm mode can be enabled in this config
func (conf *Config) IsSwarmCompatible() error {
	if conf.LiveRestoreEnabled {
		return errors.New("--live-restore daemon configuration is incompatible with swarm mode")
	}
	...
```

It runs whenever the daemon starts its Swarm component: at `swarm init`, at `swarm join`, and at every daemon start on a node that is in a swarm. A reload does not run it. So the dangerous order is a swarm first, then live restore. Start from the default file, and widen `short` to cut the 25-character IDs Swarm uses as well:

```bash runnable
sudo cp /home/learner/daemon.json.bak /etc/docker/daemon.json && sudo sandbox-dockerd restart
short() { sed -E -e "s/^time=\"[^\"]*T([0-9:.]{12})[0-9]*Z\"/\1/" -e "s/([0-9a-z]{12})[0-9a-z]{13,52}/\1/g" -e "s/ (paused|namespace|module)=.*//"; }
```


```console runnable
$ docker swarm init --advertise-addr 127.0.0.1 | head -n 1 | short
Swarm initialized: current node (tge3qtmk79ks) is now a manager.
$ docker service create -d --name svc alpine sleep 1d | short
mcqgl47fzupx
$ docker service ps svc --format "{{.Name}} {{.CurrentState}}"
svc.1 Running 4 seconds ago
```

`svc-name` holds the task container's name, from `docker ps --format "{{.Names}}" | grep '^svc' > /home/learner/svc-name`:

```console runnable
$ docker inspect -f "{{.Name}} pid={{.State.Pid}}" $(cat /home/learner/svc-name) | short
/svc.1.p3na8vw80nfn pid=29230
$ jq ". + {\"live-restore\": true}" /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload
$ docker info --format "live-restore={{.LiveRestoreEnabled}} swarm={{.Swarm.LocalNodeState}}"
live-restore=true swarm=active
```

The reload was accepted. The next restart is not:

```console runnable
$ time sudo sandbox-dockerd restart
dockerd exited as it started, three times. See: sandbox-dockerd logs

real	0m8.039s
user	0m0.311s
sys	0m0.128s
$ sandbox-dockerd status
failed: dockerd exited as it started. See: sandbox-dockerd logs
$ grep -E "^failed to start|Daemon shutdown complete.*cluster" /var/log/dockerd.log | tail -n 2 | short
12:56:33.038 level=info msg="Daemon shutdown complete" error="failed to start cluster component: --live-restore daemon configuration is incompatible with swarm mode"
failed to start cluster component: --live-restore daemon configuration is incompatible with swarm mode
```

dockerd started, failed to start its Swarm component, and exited, three times, until the node's supervisor gave up (a systemd unit's start limit does the same). The stopping daemon had live restore on, so the service's task, 29230, is still running with no daemon at all (30216 is the supervisor's own `sleep`):

```console runnable
$ ps -eo pid,ppid,comm | grep -wE "PID|dockerd|containerd|containerd-shim-runc-v2|sleep"
    PID    PPID COMMAND
      7       1 sandbox-dockerd
  29205       1 containerd-shim
  29230   29205 sleep
  30216       7 sleep
```

Setting it back to `false` and restarting fixes the daemon. The starting daemon, now without live restore, stops the task it finds (SIGTERM, 10 seconds, SIGKILL: most of the 13.9 seconds), and the swarm replaces it:

```console runnable
$ jq ". + {\"live-restore\": false}" /home/learner/daemon.json.bak > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && time sudo sandbox-dockerd restart

real	0m13.944s
user	0m0.205s
sys	0m0.071s
$ docker info --format "live-restore={{.LiveRestoreEnabled}} swarm={{.Swarm.LocalNodeState}}"
live-restore=false swarm=active
$ docker service ps svc --format "{{.Name}} {{.CurrentState}} {{.Error}}"
svc.1 Starting less than a second ago
svc.1 Failed 5 seconds ago "task: non-zero exit (137)"
$ awk "/Processing signal/ { n = NR } { line[NR] = \$0 } END { for (i = n; i <= NR; i++) print line[i] }" /var/log/dockerd.log | grep -E "shutting down container considered alive|fatal task error" | short
12:56:46.916 level=error msg="fatal task error" error="task: non-zero exit (137)"
$ docker swarm leave --force
Node left the swarm.
```

The `considered alive` line is missing because it is a debug message and debug was off; the swarm's agent saw the task die with 137, logged `fatal task error`, and the orchestrator scheduled a new task, the `Starting` one. `swarm leave --force` is needed on the last manager of a swarm. It leaves the swarm's `docker_gwbridge` network behind; `docker network rm docker_gwbridge` removes it.

Swarm nodes keep their services running through a manager outage in a different way: "Swarm services continue to run on worker nodes but can't be managed until enough Swarm managers are available to maintain a quorum" (from the docs). Restart policies for services are `docker service create --restart-condition` and its related flags, not `--restart` ([[swarm-operations]]).

```quiz
id: swarm-live-restore
question: "On a Swarm manager you add `\"live-restore\": true` to daemon.json and reload. What happens?"
options:
  - text: "The reload is accepted, and the next daemon start fails: live restore is incompatible with swarm mode"
    correct: true
  - text: "The reload fails with an error"
    why: "The reload does not check; docker info showed live-restore=true with swarm=active."
  - text: "Standalone containers survive restarts, and services are handled by the swarm"
    why: "That is how the docs put it. On Linux the daemon refuses to start its Swarm component at all."
  - text: "The node leaves the swarm"
    why: "The swarm state stays on disk; the daemon exits because it cannot start the component."
explain: "Live restore and Swarm mode exclude each other on Linux. Set it to false, or leave the swarm first."
```

```quiz
id: live-restore-upgrade
question: "A host runs Docker Engine 29.8.0 with live restore on. Which of these can you do without stopping its containers?"
options:
  - text: "Upgrade to 29.8.2"
    correct: true
  - text: "Change the default `log-opts` and restart the daemon"
    correct: true
  - text: "Upgrade to 29.9.0"
    why: "Live restore is supported only across patch releases of the same YY.MM."
  - text: "Move the default bridge with `bip` and restart"
    why: "The containers keep running, but the daemon keeps the old bridge address for as long as they use it; the change only lands when nothing is restored."
explain: "Patch upgrades and most settings are fine; minor upgrades need a window, and network or storage changes wait for one."
```

## Choosing

- **Every service gets a restart policy.** `unless-stopped` for anything you may stop on purpose; `always` only when even a manual stop must not survive a reboot; `on-failure` for jobs that should finish, knowing it also brings them back after a daemon restart if they were killed.
- **Live restore for patch upgrades and restart-only settings** on standalone hosts, turned on by a reload before it is needed. It keeps processes, their container addresses and published ports reached from other machines; the Docker API, `localhost` ports and logging pause until the daemon is back.
- **Not on Swarm nodes**, and not a substitute for a window when an upgrade is minor or major, or when networks or storage change.

```command
id: run-unless-stopped
question: "Run nginx:alpine in the background as container `web`, restarting after crashes and daemon restarts, but not after you stop it yourself."
accept:
  - docker run -d --name web --restart unless-stopped nginx:alpine
  - docker run -d --restart unless-stopped --name web nginx:alpine
  - docker run --name web -d --restart unless-stopped nginx:alpine
pattern: '^(?=.* (-d|--detach) )(?=.* --name[ =]web )(?=.* --restart[ =]unless-stopped )docker (container )?run( (-d|--detach|--name[ =]web|--restart[ =]unless-stopped)){3} nginx:alpine$'
```

## Practice

```task
id: survive-restarts
title: Who survives a daemon restart
goal: |
  Two containers run on the node. **api** must be running again by itself after the daemon restarts, and after it crashes. **report** was stopped on purpose and must stay stopped when the daemon restarts. Keep both containers; do not recreate them. Live restore stays off.
hints:
  - "`docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' api report` shows their policies."
  - "`docker update --restart …` changes a policy in place."
  - "always restarts even a container stopped by hand when the daemon starts; unless-stopped does not. on-failure skips an nginx that exited 0."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  docker rm -f api report >/dev/null 2>&1
  docker run -d --name api nginx:alpine >/dev/null
  docker run -d --name report --restart always alpine sleep 1d >/dev/null
  docker stop -t 1 report >/dev/null
  docker inspect -f '{{.Id}}' api report > /home/learner/lab/eng/.ids
checks:
  - name: api and report are the original containers
    run: docker inspect -f '{{.Id}}' api report | cmp -s - /home/learner/lab/eng/.ids && echo same containers
    expect: same containers
  - name: api restarts after a crash
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' api
    match: 'always|unless-stopped'
  - name: After a daemon restart, api runs and report stays stopped
    run: |-
      sudo sandbox-dockerd restart >/dev/null 2>&1
      for i in 1 2 3 4 5 6 7 8 9 10; do [ "$(docker inspect -f '{{.State.Running}}' api)" = true ] && break; sleep 1; done
      docker inspect -f '{{.Name}} {{.State.Running}}' api report
    expect: |-
      /api true
      /report false
solution: |
  docker update --restart unless-stopped api report
```

```task
id: keep-running
title: Restart the daemon without stopping web
goal: |
  Container **web** serves traffic on the node. Configure the daemon so that `sudo sandbox-dockerd restart` leaves web running: the same container, started only once, before and after the restart. The setting must be in /etc/docker/daemon.json, with the file's other keys kept, and web must not stop while you apply it.
hints:
  - "`docker info --format '{{.LiveRestoreEnabled}}'` shows what the running daemon uses."
  - "`jq '. + {\"live-restore\": true}' /etc/docker/daemon.json` prints the file with one key added; write it to another file first, then move it over the original."
  - "The stopping daemon decides. Apply the setting with `sudo sandbox-dockerd reload`, not a restart."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null 2>&1
  mkdir -p /home/learner/lab/lr
  docker rm -f web >/dev/null 2>&1
  docker run -d --name web nginx:alpine >/dev/null
  docker inspect -f '{{.State.StartedAt}}' web > /home/learner/lab/lr/.started
checks:
  - name: daemon.json turns live restore on and keeps the mirror
    run: jq -c '[."live-restore", ."registry-mirrors"]' /etc/docker/daemon.json
    expect: '[true,["http://mirror:5000"]]'
  - name: web was not restarted while you applied it
    run: docker inspect -f '{{.State.StartedAt}}' web | cmp -s - /home/learner/lab/lr/.started && echo same start
    expect: same start
  - name: web keeps running through a daemon restart
    run: |-
      for i in 1 2 3 4 5; do [ "$(docker info -f '{{.LiveRestoreEnabled}}')" = true ] && break; sleep 1; done
      sudo sandbox-dockerd restart >/dev/null 2>&1
      [ "$(docker inspect -f '{{.State.Running}} {{.State.StartedAt}}' web)" = "true $(cat /home/learner/lab/lr/.started)" ] && echo still running
    expect: still running
solution: |
  jq '. + {"live-restore": true}' /etc/docker/daemon.json > /tmp/daemon.json
  sudo mv /tmp/daemon.json /etc/docker/daemon.json
  sudo sandbox-dockerd reload
```

```checklist
id: before-daemon-restart
title: Before you restart a daemon that runs services
intro: Go through this list before a restart, an upgrade or a settings change on a host with containers you care about.
items:
  - id: policies
    text: "Every service has `unless-stopped` or `always` (`docker inspect -f '{{.Name}} {{.HostConfig.RestartPolicy.Name}}' $(docker ps -q)`), so it comes back even if live restore is off."
  - id: running-daemon
    text: "If containers must keep running, `docker info` says `Live Restore Enabled: true` now, in the running daemon, not only in daemon.json."
  - id: patch
    text: "An upgrade is a patch release of the same YY.MM. Anything else gets a window."
  - id: settings
    text: "The same restart does not change `bip`, networks or the storage driver; those wait for a window with no containers."
  - id: swarm
    text: "The host is not a Swarm node, or live restore stays off on it."
  - id: timeouts
    text: "Without live restore: `shutdown-timeout`, and systemd's `TimeoutStopSec`, cover the slowest container's stop timeout plus 5 seconds."
  - id: quick
    text: "The daemon will be back within seconds: chatty containers block once their two pipes fill, and `localhost` ports and the API are down until it is."
```

```mistakes Common mistakes
- **Believing the docs' table for daemon restarts.** `on-failure` brings back a container the stopping daemon killed (137), and `unless-stopped` comes back unless *you* stopped it.
- **`always` for a service you sometimes stop by hand.** It comes back at the next daemon restart or reboot, even after `docker kill`; use `unless-stopped`.
- **`on-failure` for a service.** A clean exit on the daemon's stop signal counts as success, so nginx stays down after a daemon restart.
- **Reading the 10-second rule as "no restarts before 10 seconds".** A failing container restarts at once with a growing wait; 10 seconds of running only resets the wait. Only a container whose process never starts stays out of the loop.
- **Recreating a container to change its policy.** `docker update --restart` changes it in place, and applies from the next exit.
- **A stop timeout longer than anything waits for.** The daemon's shutdown timeout grows with `--stop-timeout`, but systemd's `TimeoutStopSec` does not; and `--stop-timeout -1` makes the daemon wait forever.
- **Editing daemon.json and restarting straight away.** The stopping daemon still has the old setting. Reload, check `docker info`, then restart.
- **Deleting `live-restore` from daemon.json and reloading to turn it off.** A reload keeps keys that are not in the file; write `false`.
- **Changing `bip` under live restore and expecting it to apply.** The daemon keeps the old bridge while restored containers use it.
- **Live restore on a Swarm node.** The next daemon start fails with "incompatible with swarm mode".
- **Leaving the daemon down with chatty containers.** Their writes block after about two pipe buffers, and they stop working until the daemon reads again.
```
