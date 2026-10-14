---
id: restart-policies
title: Restart policies
summary: Processes crash, and hosts reboot. A restart policy tells the Docker daemon what to do when a container's main process ends. Watch each of the four policies with real events, measure the back-off, see what counts as a manual stop (even a `docker kill -s HUP`), what a daemon restart brings back, and how to change the policy of a running container.
minutes: 25
objectives:
  - Choose between `no`, `on-failure[:N]`, `always` and `unless-stopped`, and read the rule from the restart manager's source
  - Measure the back-off from `docker events`, and explain the 10-second reset and `RestartCount`
  - Tell a crash from a manual stop, including `docker kill` with a signal that stops nothing
  - Predict which containers a daemon restart brings back, including `on-failure` ones killed at shutdown
  - Change the policy of an existing container with `docker update --restart`, and read the errors for invalid policies and `--rm`
sources:
  - title: Start containers automatically
    url: https://docs.docker.com/engine/containers/start-containers-automatically/
  - title: "docker container run: --restart"
    url: https://docs.docker.com/reference/cli/docker/container/run/#restart
  - title: docker container update
    url: https://docs.docker.com/reference/cli/docker/container/update/
resources:
  - title: "moby: daemon/internal/restartmanager/restartmanager.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/internal/restartmanager/restartmanager.go
    kind: reference
    note: "The whole policy in one function: the back-off, the 10-second reset and the four rules."
  - title: "moby: daemon/kill.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/kill.go
    kind: reference
    note: "Where any docker kill marks a container as manually stopped."
  - title: "Live restore"
    url: https://docs.docker.com/engine/daemon/live-restore/
    kind: docs
    note: "Keep containers running while the daemon itself restarts or is upgraded, a different feature from restart policies."
  - title: "Pod lifecycle: restart policy (Kubernetes)"
    url: https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/#restart-policy
    kind: docs
    note: "The same idea one level up, with the same exponential back-off, in the orchestrator most teams use next."
  - title: "systemd.service(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.service.5.html
    kind: reference
    note: "Restart= in a systemd unit. Docker's advice is to use one supervisor, not both."
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "Why a stopped container often shows exit code 137: SIGKILL is signal 9."
---

## Who restarts a container?

A container is a process. When it exits, nothing brings it back unless something is told to. On a single Docker host that something is the daemon, and the **restart policy** tells it when. "Docker recommends that you use restart policies, and avoid using process managers to start containers" (from the docs, *Start containers automatically*).

| Policy | Description (from the docs) |
| --- | --- |
| `no` | "Don't automatically restart the container. (Default)" |
| `on-failure[:max-retries]` | "Restart the container if it exits due to an error, which manifests as a non-zero exit code." |
| `always` | "Always restart the container if it stops. If it's manually stopped, it's restarted only when Docker daemon restarts or the container itself is manually restarted." |
| `unless-stopped` | "Similar to always, except that when the container is stopped (manually or otherwise), it isn't restarted even after Docker daemon restarts." |

The decision is a few lines in the daemon's restart manager:

```go
	var restart bool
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

(from the source, moby `daemon/internal/restartmanager/restartmanager.go`). `always` restarts on any exit, `unless-stopped` unless it was stopped by hand, `on-failure` on a non-zero code while retries remain.

```diagram restart-policies
```

This lesson watches each rule with `docker events`. A small helper prints each exit and the delay before the next start:

```console runnable
$ cat ~/gaps.sh
# usage: gaps.sh SINCE CONTAINER: prints each action, and the delay from die to the next start
id=$(docker inspect -f '{{.Id}}' "$2")
docker events --since "$1" --until "$(date +%s)" --filter container="$id" --filter event=start --filter event=die --format '{{.Action}} {{.TimeNano}} {{index .Actor.Attributes "exitCode"}}' |
awk '$1=="die"{d=$2; printf "die %s\n", $3} $1=="start"{ if (d) printf "start after %d ms\n", ($2-d)/1000000; else print "start" }'
```

## on-failure, with a limit

```console runnable
$ docker run -d --name crashy --restart on-failure:3 busybox sh -c 'echo failing; exit 1' > /dev/null; sleep 3; docker logs crashy; docker inspect -f '{{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}' crashy
failing
failing
failing
failing
3 exited 1
```

- Four **`failing`** lines: the first run and three restarts.
- **`3 exited 1`**: `RestartCount` reached the limit, so the container stayed down with its last exit code.

```console runnable
$ docker run -d --name ok --restart on-failure busybox true > /dev/null; docker run -d --name ok2 --restart always busybox true > /dev/null; sleep 2; docker inspect -f '{{.Name}} {{.RestartCount}} {{.State.Status}}' ok ok2
/ok 0 exited
/ok2 5 restarting
```

- **`/ok 0 exited`**: `true` exits 0, so `on-failure` does nothing.
- **`/ok2 5 restarting`**: `always` restarts even a successful exit; five times in two seconds.

## The backoff

"An increasing delay (double the previous delay, starting at 100 milliseconds) is added before each restart to prevent flooding the server" (from the docs, `docker run`):

```go
const (
	backoffMultiplier = 2
	defaultTimeout    = 100 * time.Millisecond
	maxRestartTimeout = 1 * time.Minute
)
```

```console runnable
$ sleep 1; since=$(date +%s); docker run -d --name loop --restart always busybox sh -c 'exit 1' > /dev/null; sleep 0.5; docker ps -a --filter name=loop --format '{{.Names}}: {{.Status}}'; sleep 7; sh ~/gaps.sh $since loop
loop: Up Less than a second
start
die 1
start after 79 ms
die 1
start after 193 ms
die 1
start after 420 ms
die 1
start after 820 ms
die 1
start after 1605 ms
die 1
```

- **`loop: Up Less than a second`**: caught between two crashes. Between them, `docker ps` shows `Restarting (1)`.
- **`start after 79 ms`**, **`193`**, **`420`**, **`820`**, **`1605`**: about 100, 200, 400, 800, 1600 ms. The delay doubles at each crash, up to one minute.

```console runnable
$ docker inspect -f '{{.RestartCount}} {{.State.Restarting}}' loop; docker stop loop > /dev/null; docker inspect -f '{{.RestartCount}} {{.State.Status}}' loop; sleep 3; docker inspect -f '{{.RestartCount}} {{.State.Status}}' loop
7 true
7 exited
7 exited
```

- **`7 true`**: seven restarts so far, and `State.Restarting` is true while it waits.
- **`7 exited`**, twice: `docker stop` ends the loop. "until either the on-failure limit, the maximum delay of 1 minute is hit, or when you docker stop or docker rm -f the container" (from the docs).

### Ten seconds resets it

"If a container is successfully restarted (the container is started and runs for at least 10 seconds), the delay is reset to its default value of 100 ms" (from the docs):

```go
	// if the container ran for more than 10s, regardless of status and policy reset
	// the timeout back to the default.
	if executionDuration.Seconds() >= 10 {
		rm.timeout = 0
	}
	switch {
	case rm.timeout == 0:
		rm.timeout = defaultTimeout
	case rm.timeout < maxRestartTimeout:
		rm.timeout *= backoffMultiplier
	}
	if rm.timeout > maxRestartTimeout {
		rm.timeout = maxRestartTimeout
	}

```

```console runnable
$ sleep 1; since=$(date +%s); docker run -d --name slow --restart always busybox sh -c 'sleep 11; exit 1' > /dev/null; sleep 24; sh ~/gaps.sh $since slow; docker rm -f -v slow > /dev/null
start
die 1
start after 98 ms
die 1
start after 85 ms
```

**`start after 98 ms`**, then **`85 ms`** again, not 200: each run lasted 11 seconds, so the timer went back to 100 ms.

The docs also say "A restart policy only takes effect after a container starts successfully. In this case, starting successfully means that the container is up for at least 10 seconds". `loop`, which never lived for a second, was still restarted seven times: the ten seconds reset the delay; they do not switch the policy on.

## Options it refuses

```console runnable
$ docker run --rm --restart always busybox true; docker run -d --restart always:3 busybox true; docker run -d --restart sometimes busybox true; docker run -d --restart on-failure:-1 busybox true
docker: conflicting options: cannot specify both --restart and --rm

Run 'docker run --help' for more information
docker: Error response from daemon: invalid restart policy: maximum retry count can only be used with 'on-failure'

Run 'docker run --help' for more information
docker: Error response from daemon: invalid restart policy: unknown policy 'sometimes'; use one of 'no', 'always', 'on-failure', or 'unless-stopped'

Run 'docker run --help' for more information
docker: Error response from daemon: invalid restart policy: maximum retry count cannot be negative

Run 'docker run --help' for more information
```

- **`cannot specify both --restart and --rm`**: from the CLI. `--rm` removes the container when it exits, so there would be nothing to restart.
- **`maximum retry count can only be used with 'on-failure'`**: `always:3` is refused.
- **`unknown policy 'sometimes'`**, with the four valid names.
- **`maximum retry count cannot be negative`**.

```quiz
id: policy-pick
question: "A queue worker should come back after a crash, and also after the host reboots, but stay down when an operator stops it for maintenance, even across a daemon restart. Which policy?"
options:
  - text: "`always`"
    why: "A manually stopped `always` container is started again when the daemon restarts, as `always-stopped` showed."
  - text: "`unless-stopped`"
    correct: true
  - text: "`on-failure`"
    why: "It does not restart a container that exited with code 0."
  - text: "`no`"
    why: "Nothing would bring it back after a crash."
explain: "`unless-stopped` restarts after crashes and at daemon start, except for containers stopped by hand."
```

## What counts as a manual stop

```console runnable
$ docker run -d --name hardkill --restart always busybox sleep 1d > /dev/null; sleep 1; sudo kill -9 $(docker inspect -f '{{.State.Pid}}' hardkill); sleep 2; docker inspect -f '{{.RestartCount}} {{.State.Status}}' hardkill; docker kill hardkill > /dev/null; sleep 2; docker inspect -f '{{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}' hardkill
1 running
1 exited 137
```

- **`1 running`**: `kill -9` from the host is a crash to the daemon. `always` restarted it.
- **`1 exited 137`**: `docker kill` is a manual stop. Nothing restarted it.

Inside `docker kill`, the daemon marks the container before it sends the signal:

```go
	var unpause bool
	if container.Config.StopSignal != "" && stopSignal != syscall.SIGKILL {
		containerStopSignal, err := signal.ParseSignal(container.Config.StopSignal)
		if err != nil {
			return err
		}
		if containerStopSignal == stopSignal {
			container.ExitOnNext()
			unpause = container.State.Paused
		}
	} else {
		container.ExitOnNext()
		unpause = container.State.Paused
	}

	if !daemon.IsShuttingDown() {
		container.HasBeenManuallyStopped = true
		if err := container.CheckpointTo(ctx, daemon.containersReplica); err != nil {
			log.G(ctx).WithFields(log.Fields{
				"error":     err,
				"container": container.ID,
			}).Warn("error checkpointing container state")
		}
	}
```

(from the source, moby `daemon/kill.go`). Two things happen:

- `ExitOnNext()` cancels the restart manager, so not even `always` restarts it. It runs for SIGKILL, for the container's stop signal, and for any signal when the image sets no stop signal.
- `HasBeenManuallyStopped = true` runs for **every** signal, even one that does not stop anything.

nginx's stop signal is SIGQUIT, and SIGHUP makes it reload its configuration ([[containers-from-zero]]):

```console runnable
$ for p in always unless-stopped; do docker run -d --name hup-$p --restart $p nginx:alpine > /dev/null; done; sleep 2; for p in always unless-stopped; do docker kill -s HUP hup-$p > /dev/null; sudo kill -9 $(docker inspect -f '{{.State.Pid}}' hup-$p); done; sleep 3; docker inspect -f '{{.Name}} {{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}' hup-always hup-unless-stopped
/hup-always 1 running 0
/hup-unless-stopped 0 exited 137
```

- **`/hup-always 1 running 0`**: after `docker kill -s HUP` and then a real crash, `always` restarted it.
- **`/hup-unless-stopped 0 exited 137`**: the same steps, and `unless-stopped` did **not**. The reload marked it as manually stopped, and it stays marked until it is started again.

```console runnable
$ docker start hup-unless-stopped > /dev/null; sleep 1; sudo kill -9 $(docker inspect -f '{{.State.Pid}}' hup-unless-stopped); sleep 3; docker inspect -f '{{.Name}} {{.RestartCount}} {{.State.Status}}' hup-unless-stopped
/hup-unless-stopped 1 running
```

**`1 running`**: after a `docker start`, the mark is cleared and crashes are restarted again. To reload a long-running `unless-stopped` container, `docker exec web nginx -s reload` leaves the policy alone.

## In the foreground

"When you run a container in the foreground, stopping a container causes the attached CLI to exit as well, regardless of the restart policy of the container" (from the docs):

```console runnable
$ docker run --restart always --name fg busybox sh -c 'echo run; sleep 2; exit 1'; echo "CLI exit $?"; sleep 1; docker ps -a --filter name=fg --format '{{.Names}}: {{.Status}}'; docker stop fg > /dev/null
run
CLI exit 1
fg: Up Less than a second
```

- **`run`**, then **`CLI exit 1`**: the CLI returned with the first exit.
- **`fg: Up Less than a second`**: the container went on without it. `docker attach` would follow the next run.

## docker restart is not a policy restart

```console runnable
$ sleep 1; since=$(date +%s); docker restart -t 1 hardkill > /dev/null; docker inspect -f '{{.RestartCount}}' hardkill; id=$(docker inspect -f '{{.Id}}' hardkill); sleep 1; docker events --since $since --until $(date +%s) --filter container=$id --format '{{.Action}}' | tr '\n' ' '; echo
0
start restart
```

- **`0`**: a manual `docker restart` (here of the stopped `hardkill`) resets `RestartCount`.
- **`start restart`**: its events. A policy restart only shows `die` and `start`.

## When the daemon restarts

Six containers, all `sleep 1d` but `onfail-nginx`, with different policies; two stopped by hand:

```console runnable
$ docker rm -f -v $(docker ps -aq) > /dev/null; for c in none:no always:always always-stopped:always unless:unless-stopped unless-stopped:unless-stopped onfail:on-failure; do docker run -d --name ${c%%:*} --restart ${c#*:} busybox sleep 1d > /dev/null; done; docker run -d --name onfail-nginx --restart on-failure nginx:alpine > /dev/null; sleep 2; docker stop -t 1 always-stopped unless-stopped > /dev/null; docker ps -a --format '{{.Names}} {{.Status}}' | sort
always Up 3 seconds
always-stopped Exited (137) Less than a second ago
none Up 3 seconds
onfail Up 3 seconds
onfail-nginx Up 3 seconds
unless Up 3 seconds
unless-stopped Exited (137) Less than a second ago
```

Restarting the daemon (here with the node's `sudo sandbox-dockerd restart`, a SIGTERM to dockerd, as `systemctl restart docker` would send):

```console runnable
$ since=$(date +%s); sudo sandbox-dockerd restart > /dev/null 2>&1; for i in $(seq 1 30); do docker info > /dev/null 2>&1 && break; sleep 1; done; sleep 2; docker ps -a --format '{{.Names}} {{.Status}}' | sort; for c in onfail onfail-nginx; do docker events --since $since --until $(date +%s) --filter container=$c --format '{{.Actor.Attributes.name}} {{.Action}} {{index .Actor.Attributes "exitCode"}}' | tr '\n' ' '; echo; done; docker inspect -f '{{.Name}} {{.RestartCount}}' always onfail
always Up 2 seconds
always-stopped Up 2 seconds
none Exited (137) 4 seconds ago
onfail Up 2 seconds
onfail-nginx Exited (0) 14 seconds ago
unless Up 2 seconds
unless-stopped Exited (137) 14 seconds ago
onfail start

/always 0
/onfail 0
```

- **`always`**, **`unless`**: running again.
- **`always-stopped Up`**: a manually stopped `always` container starts with the daemon, as the docs say.
- **`unless-stopped Exited (137)`**: stays down.
- **`none Exited (137) 4 seconds ago`**: no policy, so the daemon's shutdown stopped it for good. `sleep` ignores SIGTERM as PID 1, so it was killed after the stop timeout: 137.
- **`onfail Up`**: the docs say on-failure "doesn't restart the container if the daemon restarts". Here it did. It was stopped the same way as `none`, exit 137, and at startup the daemon asks the restart manager the same question as after any exit: a non-zero code means a restart (see the source below).
- **`onfail-nginx Exited (0) 14 seconds ago`**: nginx exits 0 on its stop signal, so `on-failure` left it down. What the docs describe is the case of a container that stops cleanly.
- **`onfail start`**: the only event left. The events of the shutdown went with the old daemon process.
- **`/always 0`** and **`/onfail 0`**: starting with the daemon does not count as a restart.

At startup the daemon goes through every container it loads (from the source, moby `daemon/daemon.go`):

```go

			// Do not autostart containers which
			// has endpoints in a swarm scope
			// network yet since the cluster is
			// not initialized yet. We will start
			// it after the cluster is
			// initialized.
			if cfg.AutoRestart && c.ShouldRestart() && !c.NetworkSettings.HasSwarmEndpoint && c.HasBeenStartedBefore {
				mapLock.Lock()
				restartContainers[c] = make(chan struct{})
				mapLock.Unlock()
```

`ShouldRestart` feeds the container's saved exit code and manual-stop mark into the same restart manager (from the source, `daemon/container/container.go`):

```go
// ShouldRestart decides whether the daemon should restart the container or not.
// This is based on the container's restart policy.
func (container *Container) ShouldRestart() bool {
	shouldRestart, _, _ := container.RestartManager().ShouldRestart(
		uint32(container.State.ExitCode),
		container.HasBeenManuallyStopped,
		container.State.FinishedAt.Sub(container.State.StartedAt),
	)
	return shouldRestart
}
```

`AutoRestart` is on unless dockerd runs with `--restart=false`, a flag deprecated "in favor of --restart policies on docker run" (from the source, `daemon/command/config.go`). At shutdown, the daemon passes `daemonShutdown` as if every container were stopped by hand, so nothing is restarted while it goes down:

```go
	daemonShutdown := daemon.IsShuttingDown()
	execDuration := time.Since(c.State.StartedAt)
	restart, wait, err := c.RestartManager().ShouldRestart(uint32(ctrExitStatus.ExitCode), daemonShutdown || c.HasBeenManuallyStopped, execDuration)
```

Restart policies are different from live restore: "Using --live-restore lets you keep your containers running during a Docker upgrade, though networking and user input are interrupted" (from the docs). [[engine-administration]] sets it up.

## Changing the policy later

```console runnable
$ docker run -d --name live --restart no busybox sleep 1d > /dev/null; docker update --restart unless-stopped live; docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' live; docker run -d --rm --name tmp busybox sleep 1d > /dev/null; docker update --restart always tmp; echo "exit $?"
live
unless-stopped
Error response from daemon: Cannot update container 8dd32c50bb7a6c60083b4f407c66a5256c4d6be73d380b0a76ed5433f4072ab8: Restart policy cannot be updated because AutoRemove is enabled for the container
exit 1
```

- **`live`**, **`unless-stopped`**: `docker update --restart` changes the policy of a running container in place.
- **`Restart policy cannot be updated because AutoRemove is enabled for the container`**: not for a `--rm` container.

To change it for every running container at once: `docker update --restart unless-stopped $(docker ps -q)` (from the docs).

```quiz
id: hup-unless
question: "An `unless-stopped` nginx container got `docker kill -s HUP` last week to reload its configuration. Today nginx crashes. What happens?"
options:
  - text: The daemon restarts it, since it was never stopped
    why: "`docker kill` set `HasBeenManuallyStopped` even for SIGHUP, as `/hup-unless-stopped 0 exited 137` showed."
  - text: It stays down until someone starts it
    correct: true
  - text: It restarts once, then stays down
    why: "No restart happens at all."
  - text: It depends on the exit code
    why: "That is `on-failure`'s rule, not `unless-stopped`'s."
explain: "Any `docker kill` marks the container as manually stopped, which `unless-stopped` honours. `docker exec … nginx -s reload` reloads without the mark."
```

```command
id: update-restart
question: Change the restart policy of the running container `api` to `on-failure` with at most 5 retries, without recreating it.
accept:
  - docker update --restart on-failure:5 api
  - docker update --restart=on-failure:5 api
  - docker container update --restart on-failure:5 api
  - docker container update --restart=on-failure:5 api
pattern: '^docker (container )?update --restart[ =]on-failure:5 api$'
```

```mistakes Common mistakes
- **Expecting `always` to fight `docker stop`.** A manual stop wins until the container or the daemon is started again.
- **Expecting a manually stopped `always` container to stay down.** It comes back when the daemon restarts; use `unless-stopped`.
- **Sending a reload with `docker kill -s HUP` to an `unless-stopped` container.** It marks the container as manually stopped; reload with `docker exec`.
- **Reading the 10-second rule as "no restarts for quick crashes".** It only resets the backoff delay.
- **Trusting `on-failure` to stay down across a daemon restart.** A container killed at shutdown exits non-zero and comes back.
- **Combining `--restart` with `--rm`.** The CLI refuses it, and `docker update` cannot add a policy later.
```

## Practice

```task
id: flaky
title: Retry, then give up
goal: Run `busybox` in the background as `flaky`, with a command that prints `failing` and exits with code 1, and a policy that restarts it on failure **at most 3 times**. Wait a few seconds, then check its restart count.
hints:
  - "The command is `sh -c 'echo failing; exit 1'`."
  - "The policy is `on-failure:3`."
checks:
  - name: The policy is on-failure with 3 retries, and all 3 were used
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}}:{{.HostConfig.RestartPolicy.MaximumRetryCount}} {{.RestartCount}}' flaky
    expect: on-failure:3 3
    within: 10
  - name: It ran four times and stopped with exit code 1
    run: echo "$(docker logs flaky 2>&1 | grep -c failing) $(docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' flaky)"
    expect: 4 exited 1
solution: |
  docker run -d --name flaky --restart on-failure:3 busybox sh -c 'echo failing; exit 1'
  sleep 3
  docker inspect -f '{{.RestartCount}}' flaky
```

```task
id: always-up
title: Change the policy of a running container
goal: Run `nginx:alpine` in the background as `always-up` with the `unless-stopped` policy. Then, **without recreating it**, change its policy to `always`.
hints:
  - "`docker update` changes the restart policy in place."
checks:
  - name: The policy is now always, and it is still running
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.State.Running}}' always-up
    expect: always true
  - name: It is the same container that was created with unless-stopped
    run: docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=always-up --filter event=update --format '{{.Action}}' | head -1
    expect: update
solution: |
  docker run -d --name always-up --restart unless-stopped nginx:alpine
  docker update --restart always always-up
```

```task
id: sticky
title: A manual stop wins
goal: Run `busybox` in the background as `sticky`, running `sleep 1d`, with the `always` policy. Then stop it with `docker stop` and confirm that Docker does **not** start it again.
hints:
  - "`docker stop` waits up to 10 seconds, because `sleep` ignores SIGTERM as PID 1."
checks:
  - name: sticky has the always policy but is stopped
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.State.Status}}' sticky
    expect: always exited
  - name: Docker did not restart it after the stop
    run: docker inspect -f '{{.RestartCount}}' sticky
    expect: "0"
solution: |
  docker run -d --name sticky --restart always busybox sleep 1d
  docker stop sticky
```

```task
id: crash-back
title: A crash is not a stop
goal: "Run `busybox` in the background as `phoenix`, running `sleep 1d`, with the `unless-stopped` policy. Then kill its process **from the node**, with `sudo kill -9` on the PID that `docker inspect` reports (the process is root's), and check that Docker brought it back."
hints:
  - "`docker inspect -f '{{.State.Pid}}' phoenix` prints the PID on the node."
  - "Do not use `docker kill`: that counts as a manual stop."
checks:
  - name: phoenix was restarted once and is running
    run: docker inspect -f '{{.RestartCount}} {{.State.Running}}' phoenix
    expect: 1 true
    within: 6
  - name: The policy is unless-stopped
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' phoenix
    expect: unless-stopped
solution: |
  docker run -d --name phoenix --restart unless-stopped busybox sleep 1d
  sleep 1
  sudo kill -9 "$(docker inspect -f '{{.State.Pid}}' phoenix)"
```
