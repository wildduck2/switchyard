---
id: metrics
title: Engine and container metrics
summary: "`docker stats` shows one moment. Turn on the Engine's own Prometheus endpoint, read the kernel counters `docker stats` comes from, catch the OOM kills a running container hides, and run cAdvisor and Prometheus to keep every container's numbers over time."
minutes: 28
objectives:
  - Turn on the Engine's metrics endpoint, and know what it counts and what it does not
  - Read a container's memory, CPU, I/O and network counters from its cgroup and the stats API, and match them to `docker stats`
  - Find OOM kills in a container that is still running
  - Run cAdvisor and Prometheus, and query container and Engine metrics
sources:
  - title: Collect Docker metrics with Prometheus
    url: https://docs.docker.com/engine/daemon/prometheus/
  - title: Runtime metrics
    url: https://docs.docker.com/engine/containers/runmetrics/
  - title: Docker Engine API
    url: https://docs.docker.com/reference/api/engine/
resources:
  - title: "cAdvisor"
    url: https://github.com/google/cadvisor
    kind: tool
    note: "Its runtime options, and every container_* metric it exports."
  - title: "Querying Prometheus"
    url: https://prometheus.io/docs/prometheus/latest/querying/basics/
    kind: docs
    note: "PromQL: choosing series by label, rate() and topk()."
  - title: "Control Group v2"
    url: https://docs.kernel.org/admin-guide/cgroup-v2.html
    kind: reference
    note: "memory.stat, memory.events, cpu.stat and io.stat, field by field."
---

## The Engine's own metrics

Metrics come from two places: the Engine counts its containers and what it does with them, and the kernel counts what each container uses. Prometheus can collect both.

```diagram metrics
```

`metrics-addr` in daemon.json makes dockerd serve its metrics in Prometheus's format. Until it is set nothing listens, and a reload does not pick it up; it takes a restart, which stops the containers that have no restart policy (see [[engine-administration]]):

```console runnable
$ curl -s localhost:9323/metrics; echo $?
7
$ jq '. + {"metrics-addr": "127.0.0.1:9323"}' /etc/docker/daemon.json > /tmp/daemon.json && sudo mv /tmp/daemon.json /etc/docker/daemon.json
$ sudo sandbox-dockerd restart
$ curl -s localhost:9323/metrics | grep '^engine_daemon_container_states'
engine_daemon_container_states_containers{state="paused"} 0
engine_daemon_container_states_containers{state="running"} 0
engine_daemon_container_states_containers{state="stopped"} 1
```

### What is actually on that endpoint

Eighty-two metric families, and eleven of them are about Docker:

```console runnable
$ curl -s localhost:9323/metrics | grep -c '^# TYPE'
82
$ curl -s localhost:9323/metrics | awk '/^# TYPE/ {split($3, a, "_"); print a[1]}' | sort | uniq -c
      2 builder
      2 containerd
     11 engine
      8 etcd
     29 go
      3 logger
      9 process
      2 promhttp
     16 swarm
```

The 29 `go_*` and 9 `process_*` families come free with any Go program that uses the Prometheus client: heap, goroutines, file descriptors, CPU seconds. The 16 `swarm_*` and 8 `etcd_*` families are served on a node that has never been in a swarm, every one of them 0 - they are the manager's Raft store and its write-ahead log, waiting to mean something. That leaves eleven:

```console runnable
$ curl -s localhost:9323/metrics | grep '^engine_' | grep -v engine_info | sed 's/[{ ].*//' | sed 's/_\(count\|sum\|bucket\)$//' | sort -u
engine_daemon_container_actions_seconds
engine_daemon_container_states_containers
engine_daemon_engine_cpus_cpus
engine_daemon_engine_memory_bytes
engine_daemon_events_subscribers_total
engine_daemon_events_total
engine_daemon_health_check_start_duration_seconds
engine_daemon_health_checks_failed_total
engine_daemon_health_checks_total
engine_daemon_host_info_functions_seconds
```

The eleventh is pure labels:

```console runnable
$ curl -s localhost:9323/metrics | grep '^engine_daemon_engine_info'
engine_daemon_engine_info{architecture="aarch64",commit="464cd50",daemon_id="2898e619-d566-4e28-bbca-caefe5df38ab",graphdriver="overlayfs",kernel="6.12.76-linuxkit",os="Ubuntu 26.04.1 LTS (containerized)",os_type="linux",os_version="26.04",version="29.8.1"} 1
```

A constant 1 whose labels carry the version, kernel and storage driver. Graphing it is pointless; joining to it tells you which daemons in a fleet are behind on a release, and `daemon_id` distinguishes two daemons that were given the same hostname.

The gauge moves as containers do:

```console runnable
$ docker run -d --name s1 alpine:3.22 sleep 300   # and s2, paused; and s3, which exited
$ curl -s localhost:9323/metrics | grep '^engine_daemon_container_states'
engine_daemon_container_states_containers{state="paused"} 1
engine_daemon_container_states_containers{state="running"} 1
engine_daemon_container_states_containers{state="stopped"} 1
```

| Metric | Counts |
| --- | --- |
| `engine_daemon_container_states_containers` | containers by state |
| `engine_daemon_container_actions_seconds` | how long create, start, delete, commit and changes took, as a histogram; each count starts at 1, a zero recorded at startup |
| `engine_daemon_events_total` | events the daemon sent, which is how `docker events` and every `--wait` flag are fed |
| `engine_daemon_health_checks_total` | health checks run |
| `engine_daemon_health_checks_failed_total` | health checks the daemon could not start at all - not checks that reported unhealthy |
| `engine_daemon_health_check_start_duration_seconds` | how long starting a probe took, counting those that got that far |
| `engine_daemon_engine_info` | version, kernel, OS and storage driver, as labels on a constant 1 |
| `builder_builds_triggered_total`, `builder_builds_failed_total` | **classic** builder builds only; with BuildKit they stay at 0 |
| `swarm_*`, `etcd_*` | a swarm manager's Raft log, store and dispatcher; present and zero everywhere else |

### Unhealthy is not failed

The two health-check counters sound like a total and a subset of it. They are not. Run a container whose check always fails, and another whose check names a program that does not exist:

```console runnable
$ docker run -d --name h1 --health-cmd 'exit 1'  --health-interval 1s alpine:3.22 sleep 120
$ docker run -d --name h2 --health-cmd '/nope'   --health-interval 1s alpine:3.22 sleep 120
$ docker inspect -f '{{.Name}} {{.State.Health.Status}} exit={{(index .State.Health.Log 0).ExitCode}}' h1 h2
/h1 unhealthy exit=1
/h2 unhealthy exit=127
$ curl -s localhost:9323/metrics | grep '^engine_daemon_health_checks'
engine_daemon_health_checks_failed_total 0
engine_daemon_health_checks_total 17
```

Both containers are unhealthy and `failed_total` is still 0. `/nope` gives 127 because `--health-cmd` runs through `/bin/sh -c`, and the shell is what reports the missing program - the probe ran and came back, which is a result, not a failure.

What counts as failed is a probe the daemon could not start. Build an image whose `/bin/sh` is somewhere else, give it a shell-form check, and the exec cannot be created:

```console runnable
$ docker inspect -f '{{.State.Health.Status}} exit={{(index .State.Health.Log 0).ExitCode}}' h4
unhealthy exit=-1
$ docker inspect -f '{{(index .State.Health.Log 0).Output}}' h4
OCI runtime exec failed: exec failed: unable to start container process: exec: "/bin/sh": stat /bin/sh: no such file or directory
$ curl -s localhost:9323/metrics | grep '^engine_daemon_health_checks'
engine_daemon_health_checks_failed_total 6
engine_daemon_health_checks_total 21
```

Exit code **-1** is the daemon's marker for "no exit code was reported", and those are the probes `failed_total` counts. The same image with an exec-form `HEALTHCHECK CMD ["/bin/true"]`, which needs no shell, comes up healthy and adds nothing to `failed_total`. So `failed_total` rising means your health checks are broken; containers being unhealthy does not touch it.

### The build counters count the other builder

```console runnable
$ docker build -q -t bk1 .                      # BuildKit, the default
$ curl -s localhost:9323/metrics | grep '^builder_builds_triggered_total'
builder_builds_triggered_total 0
$ DOCKER_BUILDKIT=0 docker build -q -t bk2 .
sha256:6fa6698ecb9ef0c2c05945bce6107094f1c34eb66dfa4a096960969185eb3855
$ curl -s localhost:9323/metrics | grep '^builder_builds_triggered_total'
builder_builds_triggered_total 1
```

BuildKit does not report to the daemon's metrics at all, so on any current Engine these two counters are flat unless something sets `DOCKER_BUILDKIT=0`. And `builder_builds_failed_total` is finer than it looks: it has eight `reason` labels, all about the Dockerfile - `dockerfile_syntax_error`, `unknown_instruction_error`, `dockerfile_empty_error`, `build_target_not_reachable_error` and so on. A classic build of `RUN exit 3` exits 3, raises `triggered_total` to 2, and leaves **every** `failed_total{reason=…}` at 0. A `RUN` that fails is not a failed build by this counter's reckoning.

### What the endpoint is not

```console runnable
$ curl -s localhost:9323/metrics | grep -c '^container_memory\|^container_cpu'
0
$ curl -s -o /dev/null -w '%{http_code}\n' localhost:9323/
404
$ ssh node3 curl -s -o /dev/null -m 3 -w '%{http_code}\n' http://node2:9323/metrics
000
```

Not one series about a particular container's CPU or memory; that comes from the kernel, below. Nothing but `/metrics` is served - no landing page, no `/debug/pprof`. And `127.0.0.1` means what it says: node3 gets no answer, not a refusal, because the daemon never bound an address node3 can route to.

The endpoint has no authentication, so that binding is the whole access control. Keep it on `127.0.0.1` and point a local Prometheus or node exporter at it; `0.0.0.0:9323` serves your daemon's version, container counts and `daemon_id` to every network the host is on.

```command
id: engine-states
question: "The Engine's metrics are on 127.0.0.1:9323. Print its container counts by state, and nothing else."
accept:
  - "curl -s localhost:9323/metrics | grep ^engine_daemon_container_states"
  - "curl -s localhost:9323/metrics | grep '^engine_daemon_container_states'"
pattern: '^curl (-s|--silent|-sS|-fsS|-fs) (http://)?(localhost|127\.0\.0\.1):9323/metrics \| grep (-E )?[''"]?\^?engine_daemon_container_states(_containers)?[''"]?$'
placeholder: curl …
```

## A container's counters

`docker stats` reads each container's cgroup, the files from [[under-the-hood]]. Beside the limits are counters you can read yourself:

```console runnable
$ docker run -d --name web -m 64m nginx:alpine
808101c706c005052a8a04bb9b34c25afbb9c8da89079d5572ad0b3ec8bb9f19
$ cd /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' web)
$ cat memory.current
5009408
$ grep -w inactive_file memory.stat
inactive_file 32768
$ docker stats --no-stream --format '{{.MemUsage}}' web
4.746MiB / 64MiB
```

MEM USAGE is `memory.current` without `inactive_file`: 5009408 − 32768 = 4976640 bytes, or 4.746 MiB. Inactive file cache is the first memory the kernel takes back when the container nears its limit, so Docker leaves it out.

| File | Holds | In `docker stats` |
| --- | --- | --- |
| `memory.current`, `memory.stat` | bytes in use, and by kind: `anon`, `file`, `inactive_file`… | MEM USAGE |
| `cpu.stat` | `usage_usec`, `user_usec`, `system_usec`; `nr_throttled` and `throttled_usec` under a CPU limit | CPU % |
| `io.stat` | `rbytes` and `wbytes` for each device | BLOCK I/O |
| `pids.current` | processes and threads | PIDS |
| `memory.events` | `oom` and `oom_kill` | nothing |

The counters only grow. CPU % is how much `usage_usec` grew between two readings, as a share of one CPU's time over the same interval, so 100% is one busy core. Network traffic is not in the cgroup but in the container's network namespace, and the host can read it through any of the container's processes:

```console runnable
$ grep eth0 /proc/$(docker inspect -f '{{.State.Pid}}' web)/net/dev
  eth0:     876      10    0    0    0     0          0         0      126       3    0    0    0     0       0          0
```

876 bytes received and 126 sent: NET I/O `876B / 126B`.

## A kill that does not stop the container

At its memory limit, the kernel kills a process in the container. When that is PID 1, the container exits with 137 and `OOMKilled: true`. When it is another process, such as a worker or a command run with `docker exec`, the container keeps running, and `docker ps` says nothing:

```console runnable
$ docker run -d --name worker -m 32m --memory-swap 32m alpine:3.22 sleep 1d
4aabe05e596b9c4dfa01f0b6a5ab495bbef1334d7370a61ab2c22db38faa97b7
$ docker exec worker tail /dev/zero; echo $?
137
$ grep oom_kill /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' worker)/memory.events
oom_kill 1
$ docker inspect -f '{{.State.Status}} {{.State.OOMKilled}}' worker
running true
$ docker events --since 3m --until 0s --filter event=oom
2026-09-28T08:08:34.423834046Z container oom 4aabe05e596b9c4dfa01f0b6a5ab495bbef1334d7370a61ab2c22db38faa97b7 (image=alpine:3.22, name=worker)
```

`--memory-swap 32m`, equal to the limit, leaves the container no swap; without it, the container may swap as much again before anything is killed. `OOMKilled` stays true until the container starts again, so it says a kill happened, not that kills continue. `oom_kill` is a counter: read it twice, a few seconds apart, to see whether they do.

```quiz
id: oom-running
question: "`docker ps` shows `queue` as Up for three days, and `docker inspect` says `OOMKilled: true`. What happened?"
options:
  - text: "A process in queue was killed at the memory limit, but not PID 1"
    correct: true
  - text: "queue is about to be killed, and Docker is warning you"
    why: "OOMKilled reports a kill that happened, not one that is coming."
  - text: "Nothing: OOMKilled is only meaningful once a container has exited"
    why: "It is set when the kernel kills any process in the container, and a running container keeps it until it starts again."
  - text: "PID 1 was killed and restarted by the restart policy"
    why: "A restart resets OOMKilled, and Up for three days rules it out."
explain: "memory.events' oom_kill counts the kills; read it twice to see whether they continue."
```

## The stats API

`docker stats` gets its numbers from `GET /containers/{id}/stats`. `stream=false` asks for a single reply, and `one-shot=true` sends it at once, instead of after the second reading it otherwise takes to fill `precpu_stats`:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock "http://localhost/containers/web/stats?stream=false&one-shot=true" | jq '{usage: .memory_stats.usage, inactive_file: .memory_stats.stats.inactive_file, limit: .memory_stats.limit, cpu_ns: .cpu_stats.cpu_usage.total_usage, pids: .pids_stats.current}'
{
  "usage": 5009408,
  "inactive_file": 32768,
  "limit": 67108864,
  "cpu_ns": 22394000,
  "pids": 5
}
```

These are the files again: `usage` is `memory.current`, and `cpu_ns` is `usage_usec` in nanoseconds. A one-shot reply has no earlier reading, so no CPU % can come from it; without `one-shot`, the reply takes about two seconds and carries both readings.

## cAdvisor

The files and the API show one container at a time, when you ask. cAdvisor reads every container's cgroup continuously, asks the runtime for their names and images, and serves the result on `/metrics`:

```console runnable
$ docker run -d --name cadvisor -p 8088:8080 --privileged --device /dev/kmsg \
    -v /:/rootfs:ro -v /var/run:/var/run:ro -v /sys:/sys:ro \
    -v /var/lib/docker:/var/lib/docker:ro -v /dev/disk:/dev/disk:ro \
    ghcr.io/google/cadvisor:v0.60.6 \
    --containerd=/var/run/docker/containerd/containerd.sock --docker_only --store_container_labels=false
$ curl -s localhost:8088/metrics | grep '^container_memory_working_set_bytes{.*name="web"'
container_memory_working_set_bytes{id="/docker/808101c706c005052a8a04bb9b34c25afbb9c8da89079d5572ad0b3ec8bb9f19",image="nginx:alpine",name="web"} 4.97664e+06 1790582939566
```

The working set is usage without inactive file cache, the same 4976640 bytes `docker stats` shows as 4.746MiB. The mounts give cAdvisor the host's cgroups, Docker's data, the runtime sockets and the root filesystem for disk usage. The flags:

- **`--containerd`**. cAdvisor 0.60 finds Docker's containers through containerd, which is at `/run/containerd/containerd.sock` on a host where containerd runs as its own service. The sandbox's dockerd starts its own containerd, under `/var/run/docker/containerd`; without the flag, cAdvisor logs `Registration of the docker container factory failed: unable to create containerd client`, and its series carry cgroup paths but no names.
- **`--docker_only`** leaves out the host's other cgroups, all but the root's totals.
- **`--store_container_labels=false`** stops every label of every container and image from becoming a label on every series.

`container_oom_events_total` comes from the kernel log, `/dev/kmsg`. In the sandbox, where Docker itself runs in a container, the log names the cgroup `/docker/<node>/docker/<id>`, which cAdvisor does not match, so the counter stays at 0 here; `memory.events` is right everywhere.

## Keeping the history

Prometheus scrapes both endpoints on a schedule and stores every series:

```yaml
global:
  scrape_interval: 5s
scrape_configs:
  - job_name: docker
    static_configs:
      - targets: ["127.0.0.1:9323"]
  - job_name: cadvisor
    static_configs:
      - targets: ["127.0.0.1:8088"]
```

```console runnable
$ docker run -d --name prom --network host -v ./prometheus.yml:/etc/prometheus/prometheus.yml:ro prom/prometheus:v3.15.0
$ curl -s localhost:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job) \(.health)"'
cadvisor up
docker up
$ curl -s localhost:9090/api/v1/query --data-urlencode 'query=topk(3, container_memory_working_set_bytes{name!=""})' | jq -r '.data.result[] | "\(.metric.name) \(.value[1])"'
prom 43966464
cadvisor 19009536
web 4976640
```

With `--network host`, Prometheus's `127.0.0.1` is the host's, where the Engine listens; on a bridge network it would be the container's own, with nothing on 9323. The web interface is on port 9090 too. `rate(container_cpu_usage_seconds_total[1m])` turns the CPU counter into cores in use, and `engine_daemon_container_states_containers` graphs how many containers run over time.

## Practice

```task
id: engine-endpoint
title: The Engine's endpoint
goal: |
  Turn on the Engine's metrics endpoint on port **9323**, on the loopback address only. Keep the rest of `/etc/docker/daemon.json`, and restart the daemon so it takes effect.
hints:
  - "`metrics-addr` in daemon.json; `jq '. + {...}'` adds a key and keeps the others."
  - "A reload leaves it off: `sudo sandbox-dockerd restart`."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/m09/metrics
checks:
  - name: daemon.json is valid and keeps the mirror
    run: dockerd --validate --config-file /etc/docker/daemon.json 2>&1 && jq -r '."registry-mirrors"[0]' /etc/docker/daemon.json
    expect: |-
      configuration OK
      http://mirror:5000
  - name: The Engine serves its metrics on port 9323
    run: curl -s localhost:9323/metrics | grep -c '^engine_daemon_engine_info'
    expect: "1"
  - name: Only on 127.0.0.1
    run: ss -ltnH 'sport = :9323' | awk '{print $4}'
    expect: 127.0.0.1:9323
solution: |
  jq '. + {"metrics-addr": "127.0.0.1:9323"}' /etc/docker/daemon.json > /tmp/daemon.json && sudo mv /tmp/daemon.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
```

```task
id: oom-hunt
title: The quiet OOM
goal: |
  **api**, **cache** and **queue** each have 32 MiB of memory, and all three are Up. One of them keeps losing processes to the OOM killer. Find it, and give it **128 MiB**, without restarting or recreating it. The other two keep their 32 MiB.
hints:
  - "`oom_kill` in each container's `memory.events`, or `.State.OOMKilled`."
  - "`docker update` changes a running container's memory, and asks for `--memory-swap` too when one was set."
setup: |
  docker rm -f api cache queue >/dev/null 2>&1
  mkdir -p /home/learner/lab/m09/metrics
  for c in api:16 cache:8 queue:40; do
    docker run -d --name ${c%:*} -m 32m --memory-swap 32m alpine:3.22 sh -c "while true; do dd if=/dev/zero of=/dev/null bs=${c#*:}M count=1 2>/dev/null; sleep 2; done" >/dev/null
  done
  docker inspect -f '{{.State.StartedAt}}' queue > /home/learner/lab/m09/metrics/.queue-started
checks:
  - name: queue has 128 MiB
    run: docker inspect -f '{{.HostConfig.Memory}}' queue
    expect: "134217728"
  - name: api and cache keep 32 MiB
    run: docker inspect -f '{{.HostConfig.Memory}}' api cache
    expect: |-
      33554432
      33554432
  - name: queue was neither restarted nor recreated
    run: '[ "$(docker inspect -f "{{.State.StartedAt}}" queue)" = "$(cat /home/learner/lab/m09/metrics/.queue-started)" ] && echo same'
    expect: same
  - name: No more OOM kills in queue
    run: |-
      f=/sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' queue)/memory.events
      a=$(grep oom_kill "$f"); sleep 5; b=$(grep oom_kill "$f")
      [ "$a" = "$b" ] && echo none
    expect: none
solution: |
  for c in api cache queue; do echo "$c $(grep oom_kill /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' $c)/memory.events)"; done
  docker update -m 128m --memory-swap 128m queue
```

```task
id: scrape-both
title: Prometheus for the host
goal: |
  The Engine serves its metrics on 127.0.0.1:9323, and **web** runs. Run cAdvisor `ghcr.io/google/cadvisor:v0.60.6` as **cadvisor**, published on port **8088**, and `prom/prometheus:v3.15.0` as **prom**, answering on port **9090**. Its configuration, `~/lab/m09/metrics/prometheus.yml`, scrapes the Engine as the job `docker` and cAdvisor as the job `cadvisor`, every **5 s**.
hints:
  - "The cAdvisor command is in the lesson, `--containerd` flag included."
  - "Prometheus reaches the Engine's 127.0.0.1 only on the host's network: `--network host`."
setup: |
  docker rm -f prom cadvisor web >/dev/null 2>&1
  jq '. + {"metrics-addr": "127.0.0.1:9323"}' /etc/docker/daemon.default.json > /tmp/daemon.json
  if cmp -s /tmp/daemon.json /etc/docker/daemon.json; then sudo sandbox-dockerd start >/dev/null; else sudo mv /tmp/daemon.json /etc/docker/daemon.json && sudo sandbox-dockerd restart >/dev/null; fi
  mkdir -p /home/learner/lab/m09/metrics && rm -f /home/learner/lab/m09/metrics/prometheus.yml
  docker run -d --name web nginx:alpine >/dev/null
checks:
  - name: Prometheus scrapes both jobs every 5 s, and both are up
    run: curl -s localhost:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job) \(.scrapeInterval) \(.health)"' | sort
    expect: |-
      cadvisor 5s up
      docker 5s up
    wait: 10
  - name: Prometheus has web's memory, by name
    run: curl -s localhost:9090/api/v1/query --data-urlencode 'query=container_memory_working_set_bytes{name="web"}' | jq -r '.data.result[] | "\(.metric.name) \(.metric.image)"'
    expect: web nginx:alpine
  - name: cAdvisor is published on 8088
    run: docker inspect -f '{{.Config.Image}} {{(index (index .NetworkSettings.Ports "8080/tcp") 0).HostPort}}' cadvisor
    expect: ghcr.io/google/cadvisor:v0.60.6 8088
solution: |
  cd /home/learner/lab/m09/metrics
  cat > prometheus.yml <<'EOF'
  global:
    scrape_interval: 5s
  scrape_configs:
    - job_name: docker
      static_configs:
        - targets: ["127.0.0.1:9323"]
    - job_name: cadvisor
      static_configs:
        - targets: ["127.0.0.1:8088"]
  EOF
  docker run -d --name cadvisor -p 8088:8080 --privileged --device /dev/kmsg \
    -v /:/rootfs:ro -v /var/run:/var/run:ro -v /sys:/sys:ro \
    -v /var/lib/docker:/var/lib/docker:ro -v /dev/disk:/dev/disk:ro \
    ghcr.io/google/cadvisor:v0.60.6 \
    --containerd=/var/run/docker/containerd/containerd.sock --docker_only --store_container_labels=false
  docker run -d --name prom --network host -v ./prometheus.yml:/etc/prometheus/prometheus.yml:ro prom/prometheus:v3.15.0
```

```mistakes Common mistakes
- **Reading `OOMKilled` only on exited containers.** A running container sets it too, when a process other than PID 1 is killed.
- **Comparing `memory.current` with MEM USAGE.** `docker stats` leaves out inactive file cache.
- **Reloading to turn on `metrics-addr`.** It takes a restart.
- **`metrics-addr: 0.0.0.0:9323`.** The endpoint has no authentication; keep it on loopback or a private address.
- **Reading `health_checks_failed_total` as unhealthy checks.** It counts probes the daemon could not start, logged with exit code -1. A check that exits 1, or whose command is missing and so exits 127 through the shell, raises only `health_checks_total`.
- **Alerting on `builder_builds_failed_total`.** It only sees the classic builder, so with BuildKit it stays at 0 forever; and even a classic build is only counted failed for a Dockerfile-level reason, not for a `RUN` that exited non-zero.
- **Graphing `engine_daemon_engine_info`.** It is a constant 1. Join to its labels to find which daemons are behind on a version; `daemon_id` separates two daemons that share a hostname.
- **Scraping `127.0.0.1` from a Prometheus on a bridge network.** That is the container's own loopback.
```
