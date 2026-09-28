---
id: stats-top-and-disk
title: Stats, processes, and disk usage
summary: When a host is slow or full, you need to know which container is responsible. Learn to read live CPU, memory, network and disk I/O with `docker stats`, see processes with `docker top`, and find what fills the disk with `docker system df` and `docker ps -s`.
minutes: 13
objectives:
  - Read live resource use with `docker stats`, once or continuously, formatted for scripts
  - Relate CPU percentages to CPU limits, and memory use to memory limits
  - List a container's processes with `docker top`
  - Find disk usage by images, containers, volumes and build cache
sources:
  - title: docker container stats
    url: https://docs.docker.com/reference/cli/docker/container/stats/
  - title: docker system df
    url: https://docs.docker.com/reference/cli/docker/system/df/
  - title: Runtime metrics
    url: https://docs.docker.com/engine/containers/runmetrics/
resources:
  - title: "docker container top"
    url: https://docs.docker.com/reference/cli/docker/container/top/
    kind: reference
    note: "Processes with custom ps columns, such as pid, rss and args."
  - title: "Prune unused Docker objects"
    url: https://docs.docker.com/engine/manage-resources/pruning/
    kind: docs
    note: "Once system df has shown what is big, this shows how to reclaim it safely."
  - title: "cAdvisor"
    url: https://github.com/google/cadvisor
    kind: tool
    note: "Collects the same container metrics continuously and exports them to Prometheus."
  - title: "ctop"
    url: https://github.com/bcicen/ctop
    kind: tool
    note: "A top-like terminal view of container metrics."
---

## Live resource use

```console
$ docker stats --no-stream
CONTAINER ID   NAME   CPU %     MEM USAGE / LIMIT     MEM %     NET I/O       BLOCK I/O   PIDS
3c1f0a2b9d4e   hog    49.87%    304KiB / 7.6GiB       0.00%     1.1kB / 0B    0B / 0B     1
```

- Without `--no-stream`, the table refreshes every second until Ctrl-C.
- **CPU %** is relative to **one CPU**: 200% means two full cores. A container limited with `--cpus 0.5` tops out around 50%.
- **MEM USAGE / LIMIT** shows the memory limit if one is set, otherwise the host's memory.
- **PIDS** counts processes and threads, useful against fork bombs and thread leaks.

For scripts, pick the columns:

```sh
docker stats --no-stream --format '{{.Name}} {{.CPUPerc}} {{.MemUsage}}'
docker stats --no-stream --format json
```

The numbers come from the kernel's control groups, the same mechanism that enforces the limits from [[configuring-containers]].

```quiz
id: cpu-percent
question: "`docker stats` shows 180% CPU for a container. What does that mean?"
options:
  - A bug; the maximum is 100%
  - text: It is using about 1.8 CPU cores
    correct: true
  - It uses 80% more than its limit
  - It is being throttled
explain: 100% is one core. A container can use several.
```

## Processes

```console
$ docker top hog
UID    PID     PPID    C    STIME   TTY   TIME       CMD
root   24410   24388   49   13:50   ?     00:00:12   sh -c while true; do :; done
```

`docker top` asks the host, so it works for images without `ps`, and the PIDs are the host's. `docker top hog -o pid,rss,args` picks the columns.

## Disk usage

```console
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          9         4         241MB     160MB (66%)
Containers      5         4         20.5MB    0B (0%)
Local Volumes   3         1         119MB     118MB (99%)
Build Cache     27        0         12.4MB    12.4MB
```

`RECLAIMABLE` is what a prune would free. `docker system df -v` breaks every line down per image, container and volume. For containers, `docker ps -s` shows the size of each writable layer:

```console
$ docker ps -s --format '{{.Names}} {{.Size}}'
fat-b 21MB (virtual 30MB)
```

A container with a big writable layer is writing data that belongs in a volume, or logs that belong on stdout.

```quiz
id: df-reclaimable
question: "`docker system df` shows Local Volumes: 3 total, 1 active, RECLAIMABLE 118MB. What is that 118MB?"
options:
  - Space in use by running containers
  - text: Data in volumes that no container uses, which a volume prune could delete
    correct: true
  - Compressed logs
  - Free space on the disk
explain: Check with `docker system df -v` before deleting anything.
```

```command
id: stats-cmd
question: Print one snapshot of the name and memory usage of every running container, without the live refresh.
accept:
  - docker stats --no-stream --format '{{.Name}} {{.MemUsage}}'
  - docker stats --no-stream --format "{{.Name}} {{.MemUsage}}"
  - docker container stats --no-stream --format '{{.Name}} {{.MemUsage}}'
  - docker stats --format '{{.Name}} {{.MemUsage}}' --no-stream
pattern: '^docker (container )?stats (--no-stream --format (''|")\{\{\.Name\}\}[ \t]+\{\{\.MemUsage\}\}(''|")|--format (''|")\{\{\.Name\}\}[ \t]+\{\{\.MemUsage\}\}(''|") --no-stream)$'
```

```mistakes
- **Reading 100% CPU as the maximum.** It is one core.
- **Forgetting `--no-stream` in scripts**, which then never finish.
- **Pruning before looking.** Run `docker system df -v` first.
- **Ignoring growing writable layers.** They slow the container and fill the disk.
```

## Practice

```task
id: hog
title: A busy container with a CPU limit
goal: |
  Run `busybox` in the background as `hog`, limited to **half a CPU**, running an endless busy loop: `sh -c 'while true; do :; done'`. Save one line with its name and CPU percentage from `docker stats` into `/root/lab/m09/hog.txt`.
hints:
  - "`--cpus 0.5`"
  - "`docker stats --no-stream --format '{{.Name}} {{.CPUPerc}}' hog > /root/lab/m09/hog.txt`"
checks:
  - name: hog.txt has the name and a CPU percentage
    run: cat /root/lab/m09/hog.txt
    match: 'hog \d+(\.\d+)?%'
  - name: hog is limited to half a CPU
    run: docker inspect -f '{{.HostConfig.NanoCpus}}' hog
    expect: "500000000"
  - name: It is busy, and stays under its limit
    run: 'docker stats --no-stream --format ''{{.CPUPerc}}'' hog | tr -d ''%'' | awk ''{print ($1 > 15 && $1 < 65) ? "limited-busy" : "unexpected " $1}'''
    expect: limited-busy
solution: |
  mkdir -p /root/lab/m09
  docker run -d --name hog --cpus 0.5 busybox sh -c 'while true; do :; done'
  sleep 3
  docker stats --no-stream --format '{{.Name}} {{.CPUPerc}}' hog > /root/lab/m09/hog.txt
```

```task
id: biggest
title: Find the fattest writable layer
goal: |
  The button below starts three containers, `fat-a`, `fat-b` and `fat-c`, that write files of different sizes into their own filesystem. Find out which one has the **biggest writable layer** and write its name into `/root/lab/m09/biggest.txt`.
hints:
  - "`docker ps -s`"
setup: |
  mkdir -p /root/lab/m09
  docker rm -f fat-a fat-b fat-c >/dev/null 2>&1
  docker run -d --name fat-a busybox sh -c 'head -c 5000000 /dev/urandom > /blob; sleep 1d' >/dev/null
  docker run -d --name fat-b busybox sh -c 'head -c 21000000 /dev/urandom > /blob; sleep 1d' >/dev/null
  docker run -d --name fat-c busybox sh -c 'head -c 1000000 /dev/urandom > /blob; sleep 1d' >/dev/null
  sleep 3
checks:
  - name: biggest.txt names the right container
    run: cat /root/lab/m09/biggest.txt
    expect: fat-b
solution: |
  docker ps -s --format '{{.Names}} {{.Size}}' --filter name=fat-
  echo fat-b > /root/lab/m09/biggest.txt
```
