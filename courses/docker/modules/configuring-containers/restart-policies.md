---
id: restart-policies
title: Restart policies
summary: Processes crash, and hosts reboot. A restart policy tells the Docker daemon what to do when a container's main process ends. Learn the four policies, how the back-off works, why a manual stop always wins, and how to change the policy of a running container.
minutes: 13
objectives:
  - Choose between `no`, `on-failure[:N]`, `always` and `unless-stopped`
  - Read `RestartCount` and the `Restarting` status, and explain the back-off
  - Predict what a manual `docker stop` and a daemon restart do under each policy
  - Change the policy of an existing container with `docker update --restart`
sources:
  - title: Start containers automatically
    url: https://docs.docker.com/engine/containers/start-containers-automatically/
  - title: "docker container run: --restart"
    url: https://docs.docker.com/reference/cli/docker/container/run/#restart
  - title: docker container update
    url: https://docs.docker.com/reference/cli/docker/container/update/
resources:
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

When a container's main process exits, the container stops. Nothing brings it back unless you ask. A **restart policy**, set with `--restart` when the container is created, tells the Docker daemon to start it again for you.

```diagram restart-policies
```

| Policy | Restarts when |
| --- | --- |
| `no` | never. This is the default. |
| `on-failure[:N]` | the process exits with a **non-zero** code, at most N times if you give N |
| `always` | the process exits for any reason, and when the daemon starts |
| `unless-stopped` | like `always`, but not after a daemon restart if you had stopped it yourself |

A restart reuses the **same container**: same ID, same name, same writable layer, same logs. Files written before the crash are still there, and `docker logs` shows the output of every run one after the other.

```quiz
id: pick-policy
question: A batch job should be retried if it crashes, but never rerun after it finishes successfully. Which policy fits?
options:
  - "`always`"
  - "`unless-stopped`"
  - text: "`on-failure:5`"
    correct: true
  - "`no`"
explain: "`on-failure` restarts only after a non-zero exit code, and `:5` caps the retries so a job that can never succeed does not loop forever."
```

## Watching restarts happen

Start a container that always fails and give it three retries:

```sh
docker run -d --name crashy --restart on-failure:3 busybox sh -c 'echo "run at $(date +%T)"; exit 1'
sleep 3
docker inspect -f '{{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}' crashy
docker logs crashy
```

```console
$ docker inspect -f '{{.RestartCount}} {{.State.Status}} {{.State.ExitCode}}' crashy
3 exited 1
$ docker logs crashy
run at 09:14:02
run at 09:14:02
run at 09:14:02
run at 09:14:03
```

One first run plus three restarts gives four lines. Then Docker gives up and leaves it `exited`.

Docker does not restart in a tight loop. It waits **100 ms** before the first restart and doubles the wait each time: 200 ms, 400 ms, 800 ms and so on. The delay resets once a container stays up for at least 10 seconds. While it waits, `docker ps` shows the state:

```console
$ docker run -d --name loop --restart always busybox sh -c 'exit 1'
$ docker ps -a --filter name=loop --format '{{.Names}}: {{.Status}}'
loop: Restarting (1) Less than a second ago
```

The number in brackets is the last exit code. A container that keeps showing `Restarting` is crash-looping: read its logs to find out why.

```quiz
id: restart-count
question: A container with `--restart on-failure:2` exits with code 1 every time it runs. How many lines does `docker logs` show if each run prints one line?
options:
  - "1"
  - "2"
  - text: "3"
    correct: true
  - It keeps growing forever
explain: The first run, then two restarts. `RestartCount` ends at 2.
```

## A manual stop always wins

If you stop a container yourself, Docker does not fight you. Even with `always`, a stopped container stays stopped until you start it again or the daemon restarts:

```console
$ docker run -d --name sticky --restart always busybox sleep 1d
$ docker stop sticky
$ docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.State.Status}}' sticky
always exited
```

That is also the whole difference between `always` and `unless-stopped`. When the daemon starts, for example after the host reboots:

- `always` containers start again, even ones you had stopped.
- `unless-stopped` containers start again only if they were running when the daemon went down.

`unless-stopped` is the usual choice for long-running services on a single host: they come back after a reboot, and a service you deliberately stopped stays stopped.

```tip Foreground containers
With `docker run` in the foreground, your terminal is attached to the first run only. When the process exits, the CLI returns with its exit code, and the restarts carry on in the background. `docker ps` shows the container running again.
```

```quiz
id: stop-always
question: "A container runs with `--restart always`. You run `docker stop web`. What happens next?"
options:
  - Docker restarts it right away
  - Docker restarts it after 100 ms
  - text: It stays stopped until you start it, or until the daemon restarts
    correct: true
  - It is removed
explain: A manual stop suspends the policy. With `always`, a daemon restart brings it back. With `unless-stopped`, even that does not.
```

## Changing the policy later

Unlike the environment or published ports, the restart policy can change on an existing container, running or not. The change takes effect immediately:

```sh
docker update --restart unless-stopped web
docker update --restart unless-stopped $(docker ps -q)
docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' web
```

The second line applies it to every running container at once.

`--rm` and restart policies do not mix. A container that deletes itself on exit cannot also be restarted:

```console
$ docker run --rm --restart always busybox true
docker: conflicting options: cannot specify both --restart and --rm
$ docker update --restart always some-rm-container
Error response from daemon: Cannot update container ...: Restart policy cannot be updated because AutoRemove is enabled for the container
```

```command
id: update-all
question: Set the restart policy of every running container to `unless-stopped` in one command.
accept:
  - docker update --restart unless-stopped $(docker ps -q)
  - docker update --restart=unless-stopped $(docker ps -q)
  - docker container update --restart unless-stopped $(docker ps -q)
  - docker container update --restart=unless-stopped $(docker ps -q)
  - docker update --restart unless-stopped $(docker container ls -q)
pattern: '^docker (container )?update --restart[ =]unless-stopped \$\(docker (ps|container ls|container ps) -q\)$'
```

```warning One supervisor is enough
Do not also manage the same container with systemd or another process manager on the host. Two supervisors restarting the same thing get in each other's way. Pick restart policies or the process manager.
```

```mistakes
- **Expecting `on-failure` to rerun a job that exited 0.** Success is not a failure.
- **Using `always` for one-off jobs.** They run again and again after they finish.
- **Assuming a stopped `always` container will come back by itself.** Not until you start it or the daemon restarts.
- **Hiding a crash loop.** `always` keeps a broken container "up" in bursts. Watch `RestartCount` and the logs.
- **Combining `--rm` with `--restart`.** Docker refuses.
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
