---
id: stats-top-and-disk
title: Stats, processes, and disk usage
summary: "When a host is slow or full, find the container responsible. Read every column of `docker stats` and what it really measures, list processes with `docker top` and the `ps` options that break it, and account for every byte `docker system df` and `docker ps -s` report."
minutes: 45
objectives:
  - Read each `docker stats` column, know what it is a share of, and which units it uses
  - Take one snapshot or a live stream, format it for scripts, and know what a stopped, paused or missing container shows
  - List a container's processes and threads with `docker top`, and pick `ps` options it can run
  - Account for the SIZE and RECLAIMABLE of images, containers, volumes and build cache in `docker system df`
  - Read a container's writable layer and virtual size with `docker ps -s`
sources:
  - title: docker container stats
    url: https://docs.docker.com/reference/cli/docker/container/stats/
  - title: docker container top
    url: https://docs.docker.com/reference/cli/docker/container/top/
  - title: docker system df
    url: https://docs.docker.com/reference/cli/docker/system/df/
  - title: docker container ls
    url: https://docs.docker.com/reference/cli/docker/container/ls/
resources:
  - title: "Docker CLI v29.8.1: cli/command/container/stats.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/container/stats.go
    kind: reference
    note: "RunStats: which containers are followed, the events that add and remove them, and the 500 ms redraw with its escape codes."
  - title: "Docker CLI v29.8.1: cli/command/container/stats_helpers.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/container/stats_helpers.go
    kind: reference
    note: "The CPU %, memory, network and block I/O arithmetic, and the 2-second timeout that turns values into --."
  - title: "Moby docker-v29.8.1: daemon/stats.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/stats.go
    kind: reference
    note: "What the daemon sends for a stopped container, and the earlier reading behind precpu_stats."
  - title: "Moby docker-v29.8.1: daemon/top_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/top_unix.go
    kind: reference
    note: "How docker top runs ps on the host with -q and the container's PIDs, retries without them, and needs a PID column."
  - title: "Docker CLI v29.8.1: cli/command/formatter/disk_usage.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/formatter/disk_usage.go
    kind: reference
    note: "The system df tables, the raw format, and what -v does with a custom format."
  - title: "Prune unused Docker objects"
    url: https://docs.docker.com/engine/manage-resources/pruning/
    kind: docs
    note: "Once system df has shown what is big, how to reclaim it."
  - title: "ps(1) from procps-ng"
    url: https://man7.org/linux/man-pages/man1/ps.1.html
    kind: reference
    note: "Every -o column name, and the quick-pid mode docker top relies on."
---

Three commands answer "what is using this machine?": `docker stats` for CPU, memory, network, disk I/O and PIDs right now, `docker top` for the processes behind them, and `docker system df` with `docker ps -s` for disk space. All output below comes from the lab node: Docker 29.8.1 on a Linux VM with cgroup v2.

```console runnable
$ docker info --format '{{.NCPU}} CPUs, {{.MemTotal}} bytes of memory'
4 CPUs, 2068389888 bytes of memory
```

Keep those two numbers in mind: 4 CPUs, and 2068389888 bytes, which is 1.926 GiB.

## One snapshot of every container

Four containers from `busybox:1.37`: one asleep, one spinning in a busy loop with a limit of half a CPU, one with two busy loops, and one with a memory limit of 64 MiB that writes 20 MB into `/dev/shm`:

```console runnable
$ docker run -d --name idle busybox:1.37 sleep 1d
15fcb326607d478eb5e469ce964f5537d02f8fbc86242da296ba96b03c07237a
$ docker run -d --name hog --cpus 0.5 busybox:1.37 sh -c 'while true; do :; done'
1656ab95f79441d79111df0f35b8bba647c08cce8a2506db845f325643cda761
$ docker run -d --name two busybox:1.37 sh -c 'while true; do :; done & while true; do :; done'
7e00d79e6e5010e5140226c7f923a914e2a20c03f3479691bbb7c3f843ad44a6
$ docker run -d --name capped -m 64m busybox:1.37 sh -c 'dd if=/dev/zero of=/dev/shm/fill bs=1M count=20 2>/dev/null; sleep 1d'
798308a5fc50717f70f86978cae6b9bd0fdca5d59d2902e27eb7fe2c452ea7da
```

`--no-stream` prints one table and exits. Without names it covers every running container, newest first, the order `docker ps` uses:

```console runnable
$ docker stats --no-stream
CONTAINER ID   NAME      CPU %     MEM USAGE / LIMIT   MEM %     NET I/O         BLOCK I/O   PIDS
798308a5fc50   capped    0.00%     20.63MiB / 64MiB    32.24%    838B / 126B     0B / 0B     1
7e00d79e6e50   two       145.68%   752KiB / 1.926GiB   0.04%     920B / 126B     0B / 0B     2
1656ab95f794   hog       49.86%    612KiB / 1.926GiB   0.03%     962B / 126B     0B / 0B     1
15fcb326607d   idle      0.00%     596KiB / 1.926GiB   0.03%     1.11kB / 126B   0B / 0B     1
```

Each column, left to right:

| Column | What it is |
| --- | --- |
| `CONTAINER ID` | the first 12 characters of the ID |
| `NAME` | the container's name |
| `CPU %` | CPU time used since the previous reading, where 100% is one CPU |
| `MEM USAGE / LIMIT` | memory in use without the reclaimable file cache, then the limit |
| `MEM %` | usage as a share of that limit |
| `NET I/O` | bytes received, then bytes sent, over all its interfaces |
| `BLOCK I/O` | bytes read from, then written to, block devices |
| `PIDS` | processes and threads in the container's cgroup |

The reference describes `CPU %` and `MEM %` as "the percentage of the host's CPU and memory the container is using" (from the reference). Neither is: CPU is a share of **one** CPU, and memory is a share of the container's **limit**. The next sections take them apart.

### CPU %

The CLI computes it from two readings of the container's CPU time and the host's CPU time (from the source, `calculateCPUPercentUnix`):

```go
cpuDelta = float64(curCPUStats.CPUUsage.TotalUsage) - float64(previousCPU.CPUUsage.TotalUsage)
systemDelta = float64(curCPUStats.SystemUsage) - float64(previousCPU.SystemUsage)
onlineCPUs  = float64(curCPUStats.OnlineCPUs)
cpuPercent = (cpuDelta / systemDelta) * onlineCPUs * 100.0
```

`systemDelta` is the time all 4 CPUs together had, and multiplying by `onlineCPUs` turns the share back into CPUs: one CPU busy for the whole second is 100%, and all four would be 400%.

- **`hog` at 49.86%** is its `--cpus 0.5`. The limit is the cgroup file `cpu.max`: 50 ms of CPU in every 100 ms period.
- **`two` at 145.68%** runs two loops, so it can reach 200%. Each reading is one second of a VM that runs other work too, and over the snapshots on this page it moved between 145% and 199%.
- **`idle` and `capped` at 0.00%** are asleep.

The limit and its effect are in the container's cgroup:

```console runnable
$ cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' hog)/cpu.max
50000 100000
$ cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' hog)/cpu.stat
usage_usec 10264431
user_usec 10241960
system_usec 22471
nice_usec 0
nr_periods 205
nr_throttled 204
throttled_usec 5112004
nr_bursts 0
burst_usec 0
```

`nr_throttled 204` of `nr_periods 205`: the loop used its 50 ms and was stopped in almost every period, `throttled_usec` 5.1 s in all. `usage_usec` is 10.26 s of CPU so far. A container stuck at exactly its limit, with `nr_throttled` climbing, needs a higher `--cpus`, not a faster app. The next lesson, *Engine and container metrics*, reads these counters in full.

### MEM USAGE / LIMIT and MEM %

`capped` shows `20.63MiB / 64MiB` and `32.24%`. Its cgroup:

```console runnable
$ cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' capped)/memory.max
67108864
$ grep -E '^(anon|file|shmem|inactive_file|active_file) ' /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' capped)/memory.stat
anon 122880
file 20971520
shmem 20971520
inactive_file 0
active_file 0
$ cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' capped)/memory.current
21635072
```

- **The limit** is `memory.max`: 67108864 bytes, 64 MiB. A container without `-m` has no limit of its own, and the column shows the machine's memory instead: `1.926GiB` is the 2068389888 bytes `docker info` reported.
- **The usage** is `memory.current` minus `inactive_file`: 21635072 − 0 bytes, which is 20.63 MiB. "On cgroup v2 hosts, the cache usage is defined as the value of `inactive_file` field" (from the reference), and the CLI subtracts it because the kernel can drop that cache whenever it needs the memory.
- **The 20 MiB in `/dev/shm`** is `shmem`. `/dev/shm` is a tmpfs, and files there are memory: they count against the limit like the process's own data (`anon`), and they are not `inactive_file`, so nothing is subtracted.
- **`MEM %`** is usage divided by the limit: 20.63 / 64 = 32.24%. For the others it is a share of the machine's 1.926 GiB, which is why they show 0.03% and 0.04%.

### Units

`MEM USAGE` counts in powers of 1024 (`KiB`, `MiB`, `GiB`); `NET I/O` and `BLOCK I/O` count in powers of 1000 (`kB`, `MB`). The CLI formats the first with `units.BytesSize` and the other two with `units.HumanSizeWithPrecision` (from the source). So the 50 MiB written below shows as `52.4MB`.

## NET I/O

A web server and a client on a user-defined network. The client downloads a 5 MiB file:

```console runnable
$ docker network create statsnet
5a51004bd0ad0210584604ab95336e6f41bc4d79843deb4cdaab5f5fbb2dbd05
$ docker run -d --name srv --network statsnet busybox:1.37 sh -c 'mkdir /www && dd if=/dev/zero of=/www/big bs=1M count=5 2>/dev/null && httpd -f -p 80 -h /www'
47690732bbe90efcb14d9bfc9dbd076759fe5ca85f6f7669925dbba30fcf8b7e
$ docker run -d --name client --network statsnet busybox:1.37 sleep 1d
69ac591d06dc959710c617e92d026278f4a9f55c144937918e03f1d462c40dc8
$ docker stats --no-stream --format 'table {{.Name}}\t{{.NetIO}}' srv client
NAME      NET I/O
srv       1.22kB / 126B
client    984B / 126B
$ docker exec client wget -q -O /dev/null http://srv/big
$ docker stats --no-stream --format 'table {{.Name}}\t{{.NetIO}}' srv client
NAME      NET I/O
srv       18.6kB / 5.25MB
client    5.25MB / 17.5kB
```

The first number is **received**, the second **sent**: the client received 5.25 MB (5 MiB and the HTTP headers), and the server sent it. The small numbers before the download come from the interface itself, not the app: the containers in the first table, which ran nothing but `sleep` and loops, also showed about a kilobyte in and 126 B out.

Docker counts the interfaces it created for the container's networks. `--network none` gets none (only loopback), and `--network host` uses the host's own, so both show zeros:

```console runnable
$ docker run -d --name nonet --network none busybox:1.37 sleep 1d
b55250be0efec327a61ac61071e47ca02894cb6d204356862d724a861384cd4a
$ docker run -d --name hostnet --network host busybox:1.37 sleep 1d
bf1bbf5812328d64bba022ba945cb050256d245ca92fec1c28c81f16e015e910
$ docker stats --no-stream --format 'table {{.Name}}\t{{.NetIO}}' nonet hostnet
NAME      NET I/O
nonet     0B / 0B
hostnet   0B / 0B
```

`hostnet`'s traffic is real, but it goes through the host's own interfaces and is counted there. With two networks, the column is the sum of all interfaces. The stats API, which the next lesson covers, has them one by one:

```console runnable
$ docker network connect bridge client
$ docker exec client wget -q -O /dev/null http://srv/big
$ docker stats --no-stream --format 'table {{.Name}}\t{{.NetIO}}' client
NAME      NET I/O
client    10.5MB / 35.2kB
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/containers/client/stats?stream=false&one-shot=true' | jq -c '.networks | to_entries[] | {iface: .key, rx: .value.rx_bytes, tx: .value.tx_bytes}'
{"iface":"eth0","rx":10505672,"tx":35104}
{"iface":"eth1","rx":736,"tx":126}
```

10505672 + 736 bytes received makes the `10.5MB`. The second download went over `eth0` again, because `srv` is only on `statsnet`.

## BLOCK I/O

`dd` writes 50 MiB into the container's filesystem, and `conv=fsync` makes it wait until the data is on disk:

```console runnable
$ docker run -d --name disk busybox:1.37 sh -c 'dd if=/dev/zero of=/data.bin bs=1M count=50 conv=fsync 2>/dev/null; sleep 1d'
31648decf1038d4b1c52bdcad9ec6fd64d5273ea005460945914deabdfcbad4b
$ docker stats --no-stream --format 'table {{.Name}}\t{{.BlockIO}}' disk
NAME      BLOCK I/O
disk      0B / 52.4MB
$ docker exec disk dd if=/data.bin of=/dev/null bs=1M iflag=direct
50+0 records in
50+0 records out
52428800 bytes (50.0MB) copied, 0.011492 seconds, 4.2GB/s
$ docker stats --no-stream --format 'table {{.Name}}\t{{.BlockIO}}' disk
NAME      BLOCK I/O
disk      52.4MB / 52.4MB
$ cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' disk)/io.stat
254:0 rbytes=52428800 wbytes=52428800 rios=50 wios=53 dbytes=0 dios=0
```

The first number is **read**, the second **written**. The reference's "written to and read from" has them the other way round. `iflag=direct` reads past the page cache, so the 50 MiB came from the disk: without it the file would still be in memory from the write, and nothing would be read. The numbers are `rbytes` and `wbytes` from `io.stat`, summed over devices (`254:0` is the VM's disk).

Writes count when they reach the disk, not when the app makes them. The same `dd` without `fsync`:

```console runnable
$ docker run -d --name nosync busybox:1.37 sh -c 'dd if=/dev/zero of=/data.bin bs=1M count=50 2>/dev/null; sleep 1d'
e8fcb93e587215732cd27161668983fe26363210496505719caa3ab3906a9f62
$ docker stats --no-stream --format 'table {{.Name}}\t{{.BlockIO}}' nosync
NAME      BLOCK I/O
nosync    0B / 0B
$ docker stats --no-stream --format 'table {{.Name}}\t{{.BlockIO}}' nosync
NAME      BLOCK I/O
nosync    0B / 52.4MB
```

The second reading was taken 30 seconds after the first. `dd` had finished long before; the kernel wrote its dirty pages out later, and only then did the bytes appear. Writes to a tmpfs such as `/dev/shm` never count: they are memory, which is why `capped`, with 20 MB in `/dev/shm`, showed `0B / 0B`.

## PIDS

`PIDS` is `pids.current` of the cgroup: every process **and** every thread. A Go program such as the registry is one process with several threads:

```console runnable
$ docker run -d --name reg registry:3
073db74350cb37dcd751f780cf58b120888e5a7f38e2d4304cac87c27ed46e92
$ docker run -d --name kids busybox:1.37 sh -c 'for i in 1 2 3 4 5; do sleep 1d & done; wait'
10cca73a7b2a7b28134b38034d211c1431fc2b3b7c5c9076cead036ae54ac593
$ docker stats --no-stream --format 'table {{.Name}}\t{{.PIDs}}' reg kids
NAME      PIDS
reg       6
kids      6
$ docker top reg -o pid,nlwp,args
PID                 NLWP                COMMAND
3474                6                   registry serve /etc/distribution/config.yml
$ docker top kids -o pid,ppid,args
PID                 PPID                COMMAND
3534                3510                sh -c for i in 1 2 3 4 5; do sleep 1d & done; wait
3551                3534                sleep 1d
3552                3534                sleep 1d
3553                3534                sleep 1d
3554                3534                sleep 1d
3555                3534                sleep 1d
```

Both show 6. `reg` is one process with 6 threads (`NLWP`, the number of light-weight processes); `kids` is a shell and 5 `sleep` processes, one thread each. "A large number in the `PIDS` column combined with a small number of processes (as reported by `ps` or `top`) may indicate that something in the container is creating many threads" (from the reference).

`docker exec` processes join the same cgroup and count too:

```console runnable
$ docker exec -d kids sleep 300
$ docker exec -d kids sleep 300
$ docker stats --no-stream --format 'table {{.Name}}\t{{.PIDs}}' kids
NAME      PIDS
kids      8
$ cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' reg)/pids.current
6
```

That is also what `--pids-limit` caps.

## Choosing containers and columns

Names or IDs select containers, and the table keeps the order you gave. `--no-trunc` prints the whole ID:

```console runnable
$ docker stats --no-stream hog two
CONTAINER ID   NAME      CPU %     MEM USAGE / LIMIT   MEM %     NET I/O         BLOCK I/O   PIDS
1656ab95f794   hog       49.25%    612KiB / 1.926GiB   0.03%     1.03kB / 126B   0B / 0B     1
7e00d79e6e50   two       150.19%   752KiB / 1.926GiB   0.04%     990B / 126B     0B / 0B     2
$ docker stats --no-stream --no-trunc hog
CONTAINER ID                                                       NAME      CPU %     MEM USAGE / LIMIT   MEM %     NET I/O         BLOCK I/O   PIDS
1656ab95f79441d79111df0f35b8bba647c08cce8a2506db845f325643cda761   hog       49.85%    612KiB / 1.926GiB   0.03%     1.03kB / 126B   0B / 0B     1
```

`.Container` is the placeholder for what **you typed**, `.Name` the name and `.ID` the short ID:

```console runnable
$ docker stats --no-stream --format '{{.Container}} | {{.Name}} | {{.ID}}' hog $(docker inspect -f '{{.Id}}' two | cut -c1-12)
hog | hog | 1656ab95f794
7e00d79e6e50 | two | 7e00d79e6e50
```

The placeholders are `.Container`, `.Name`, `.ID`, `.CPUPerc`, `.MemUsage`, `.MemPerc`, `.NetIO`, `.BlockIO` and `.PIDs`. `--format json` and `{{json .}}` print the same line per container, every value a string:

```console runnable
$ docker stats --no-stream --format json capped
{"BlockIO":"0B / 0B","CPUPerc":"0.00%","Container":"capped","ID":"798308a5fc50","MemPerc":"32.24%","MemUsage":"20.63MiB / 64MiB","Name":"capped","NetIO":"908B / 126B","PIDs":"1"}
$ docker stats --no-stream --format '{{json .}}' capped
{"BlockIO":"0B / 0B","CPUPerc":"0.00%","Container":"capped","ID":"798308a5fc50","MemPerc":"32.24%","MemUsage":"20.63MiB / 64MiB","Name":"capped","NetIO":"908B / 126B","PIDs":"1"}
```

A format starting with `table` gets a header row and aligned columns; without it, one plain line per container. `\t` and `\n` in the format become a tab and a newline:

```console runnable
$ docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.PIDs}}'
NAME      CPU %     MEM USAGE / LIMIT   MEM %     PIDS
capped    0.00%     20.63MiB / 64MiB    32.24%    1
two       148.84%   752KiB / 1.926GiB   0.04%     2
hog       50.33%    612KiB / 1.926GiB   0.03%     1
idle      0.00%     596KiB / 1.926GiB   0.03%     1
$ docker stats --no-stream --format '{{.Name}}: {{.CPUPerc}}'
capped: 0.00%
two: 150.98%
hog: 49.46%
idle: 0.00%
```

A default of your own goes in `statsFormat` in the CLI's `config.json`. `--format` still wins, and `--format table` brings back the built-in table:

```console runnable
$ mkdir -p /home/learner/cfg && printf '%s\n' '{"statsFormat": "table {{.Name}}\\t{{.MemUsage}}\\t{{.PIDs}}"}' > /home/learner/cfg/config.json && cat /home/learner/cfg/config.json
{"statsFormat": "table {{.Name}}\\t{{.MemUsage}}\\t{{.PIDs}}"}
$ DOCKER_CONFIG=/home/learner/cfg docker stats --no-stream kids reg
NAME      MEM USAGE / LIMIT    PIDS
kids      1.98MiB / 1.926GiB   8
reg       10.4MiB / 1.926GiB   6
$ DOCKER_CONFIG=/home/learner/cfg docker stats --no-stream --format '{{.Name}}' kids
kids
$ docker stats --no-stream --format table kids
CONTAINER ID   NAME      CPU %     MEM USAGE / LIMIT    MEM %     NET I/O       BLOCK I/O   PIDS
10cca73a7b2a   kids      0.00%     1.98MiB / 1.926GiB   0.10%     670B / 126B   0B / 0B     8
$ docker container stats --no-stream --format '{{.Name}} {{.PIDs}}' kids
kids 8
```

`docker container stats` is the same command under its longer name.

## Stopped, created, paused and missing containers

"You can specify a stopped container but stopped containers do not return any data" (from the reference). What it prints is zeros:

```console runnable
$ docker stop -t 1 idle
idle
$ docker stats --no-stream idle
CONTAINER ID   NAME      CPU %     MEM USAGE / LIMIT   MEM %     NET I/O   BLOCK I/O   PIDS
15fcb326607d   idle      0.00%     0B / 0B             0.00%     0B / 0B   0B / 0B     0
```

The daemon answers for a container that is not running with only its ID and name (from the source, `daemon/stats.go`), and every number defaults to 0. `--all` adds stopped and created containers to the list; `fresh` below was only created. A paused container is still running, frozen: its memory stays in use and its CPU stops.

```console runnable
$ docker create --name fresh busybox:1.37 true
499f7557b2609d3563206549f2f6a932af65a9d93d63749a2bc3a6959ecefd7e
$ docker pause hog
hog
$ docker stats --no-stream hog
CONTAINER ID   NAME      CPU %     MEM USAGE / LIMIT   MEM %     NET I/O        BLOCK I/O   PIDS
1656ab95f794   hog       0.00%     612KiB / 1.926GiB   0.03%     1.1kB / 126B   0B / 0B     1
$ docker stats --no-stream --all --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.NetIO}}\t{{.PIDs}}'
NAME      CPU %     MEM USAGE / LIMIT   NET I/O         PIDS
fresh     0.00%     0B / 0B             0B / 0B         0
capped    0.00%     20.63MiB / 64MiB    908B / 126B     1
two       198.81%   752KiB / 1.926GiB   1.06kB / 126B   2
hog       0.00%     612KiB / 1.926GiB   1.1kB / 126B    1
idle      0.00%     0B / 0B             0B / 0B         0
$ docker unpause hog
hog
```

A name that does not exist fails the whole command, and the containers that do exist are not printed either:

```console runnable
$ docker stats --no-stream nosuch; echo "exit=$?"
Error response from daemon: No such container: nosuch
exit=1
$ docker stats --no-stream hog nosuch; echo "exit=$?"
Error response from daemon: No such container: nosuch
exit=1
```

## The live stream

Without `--no-stream`, `docker stats` keeps running until Ctrl-C. `timeout -s INT` sends that Ctrl-C after a few seconds, and `cat -v` makes the terminal codes visible (`^[` is the escape character):

```console runnable
$ timeout -s INT 3 docker stats --format '{{.Name}} {{.CPUPerc}}' hog two | cat -v; echo
^[[Hhog 0.02%^[[K
two 148.00%^[[K
^[[K
^[[J^[[Hhog 0.02%^[[K
two 148.00%^[[K
^[[K
^[[J^[[Hhog 48.95%^[[K
two 145.47%^[[K
^[[K
^[[J
```

Every frame starts with `^[[H`, cursor to the top left, ends each line with `^[[K`, erase to the end of the line, and ends with `^[[J`, erase the rest of the screen. That is how the table redraws in place. Written to a file, those codes are in the file, so scripts should use `--no-stream`.

The frames come in pairs. The CLI redraws every 500 ms (`time.NewTicker(500 * time.Millisecond)`, from the source), and the daemon sends a new reading once a second. Five seconds of `hog`, counting repeats:

```console runnable
$ timeout -s INT 5 docker stats --format '{{.CPUPerc}}' hog | tr -d '\033' | grep -o '[0-9.]*%' | uniq -c
      2 0.03%
      2 49.61%
      2 50.33%
      2 49.62%
      1 49.99%
```

**The first reading is wrong.** A CPU % needs two readings. In a stream, the daemon's first reading has no earlier one, so its `precpu_stats` are zero, and the CLI divides the container's CPU time since it started by the host's CPU time since boot: 0.03% for a container using 50%. `--no-stream` does not have this problem: the CLI asks the daemon to take a reading, wait for the next one, and send both (from the source, `IncludePreviousSample: !streamStats`), which is why a `--no-stream` call takes about two seconds. The first frame is drawn only when every container has a reading, so a container can already be on its second one, as `two` was above with `148.00%`.

The default table streams the same way:

```console runnable
$ timeout -s INT 2 docker stats hog | cat -v | head -n 2
^[[HCONTAINER ID   NAME      CPU %     MEM USAGE / LIMIT   MEM %     NET I/O         BLOCK I/O   PIDS^[[K
7def0a1332fd   hog       0.05%     608KiB / 1.926GiB   0.03%     1.06kB / 126B   0B / 0B     1^[[K
```

A stopped container named on the command line streams zeros:

```console runnable
$ docker stop -t 1 idle
idle
$ timeout -s INT 4 docker stats --format '{{.Name}} {{.CPUPerc}} {{.MemUsage}} {{.PIDs}}' idle | cat -v | tail -n 3; echo
^[[J^[[Hidle 0.00% 0B / 0B 0^[[K
^[[K
^[[J
```

Without names, the stream follows the daemon's events: a container that starts is added, and one that stops (the `die` event) is dropped. With `--all`, the stream adds containers when they are created and drops them only when they are removed (`destroy`), so stopped ones stay. This run started `docker stats --format '{{.Name}}'` in the background for 7 seconds, started a container `late` after 2 seconds, and stopped `kids` 2 seconds later:

```bash runnable
(timeout -s INT 7 docker stats --format '{{.Name}}' > ~/follow.txt &) ; sleep 2; docker run -d --name late busybox:1.37 sleep 1d; sleep 2; docker stop -t 1 kids; sleep 3
```

Each distinct frame, with the escape codes removed:

```console runnable
$ sed 's/\x1b\[[HKJ]//g' ~/follow.txt | awk 'NF{frame=frame" "$0; next} {if (frame!=last) print "frame:"frame; last=frame; frame=""}'
frame: kids
frame: kids --
frame: kids late
frame: late
```

`late` first appears as `--`: it was in the list before its first reading arrived, and a missing value prints as `--`. If no reading arrives for 2 seconds, the CLI resets that container's values and prints `--` in every column (from the source, `timeout waiting for stats`).

```quiz
id: cpu-percent
question: "On a machine with 4 CPUs, `docker stats` shows 180% CPU for a container without CPU limits. What does that mean?"
options:
  - A bug; the maximum is 100%
  - text: It used about 1.8 CPUs' worth of time over the last second
    correct: true
  - It uses 45% of the machine, over its limit
  - It is being throttled
explain: "100% is one CPU, whatever the machine has; with 4 CPUs the ceiling is 400%. The reference's \"percentage of the host's CPU\" would be 45% here."
```

```quiz
id: st-mem-percent
question: "A container started with `-m 64m` shows `20.63MiB / 64MiB` on a machine with 2 GB. What is its MEM %?"
options:
  - text: 32.24%, the usage as a share of the 64 MiB limit
    correct: true
  - About 1%, the usage as a share of the machine's memory
  - 100%, since the limit is set
  - "It shows --, because a limit hides the percentage"
explain: MEM % is usage divided by the LIMIT column. Only a container without a limit gets the machine's memory as its limit.
```

```quiz
id: st-block-order
question: "`docker stats` shows `BLOCK I/O  0B / 52.4MB` for a container. What happened?"
options:
  - text: It wrote 52.4 MB to disk and read nothing from it
    correct: true
  - It read 52.4 MB and wrote nothing
  - It downloaded 52.4 MB
  - It used 52.4 MB of memory for disk cache
explain: The first number is read, the second written. Writes count when they reach the disk, so a fresh write may show 0B for a while.
```

```quiz
id: st-pids-threads
question: "`docker stats` shows PIDS 6 for a registry container, but `docker top` lists one process. Why?"
options:
  - text: PIDS counts threads too, and the process has 6 of them
    correct: true
  - docker top only shows the first process
  - Five processes have already exited
  - PIDS counts the processes of the whole machine
explain: "`docker top reg -o pid,nlwp,args` shows NLWP 6. docker exec processes count as well."
```

```quiz
id: st-first-frame
question: "In a live `docker stats` stream, a container that has been busy at 50% for an hour shows 0.03% in the first frame and 50% after. Why?"
options:
  - text: The first reading has no earlier reading to compare with, so it is averaged over the whole host uptime
    correct: true
  - The container was paused during the first second
  - The CPU limit only applies after the first second
  - The CLI rounds the first reading down
explain: "`--no-stream` avoids it: the daemon waits for a second reading before it answers."
```

## Processes with docker top

`docker top` lists a container's processes. With no options it runs `ps -ef`:

```bash runnable
docker run -d --name web nginx:1.29-alpine
docker run -d --name kids busybox:1.37 sh -c 'for i in 1 2 3; do sleep 1d & done; wait'
docker run -d --name reg registry:3
```

```console runnable
$ docker top web
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                4241                4216                0                   15:53               ?                   00:00:00            nginx: master process nginx -g daemon off;
101                 4288                4241                0                   15:53               ?                   00:00:00            nginx: worker process
101                 4289                4241                0                   15:53               ?                   00:00:00            nginx: worker process
101                 4290                4241                0                   15:53               ?                   00:00:00            nginx: worker process
101                 4291                4241                0                   15:53               ?                   00:00:00            nginx: worker process
$ docker inspect -f '{{.State.Pid}}' web
4241
$ docker exec web ps -o pid,ppid,user,args
PID   PPID  USER     COMMAND
    1     0 root     nginx: master process nginx -g daemon off;
   30     1 nginx    nginx: worker process
   31     1 nginx    nginx: worker process
   32     1 nginx    nginx: worker process
   33     1 nginx    nginx: worker process
   34     0 root     ps -o pid,ppid,user,args
```

The two lists are the same processes seen from two places:

- **PIDs.** `docker top` shows them as the host numbers them: the master is 4241, its parent 4216 is the container's `containerd-shim` (shown below), and `.State.Pid` is the same 4241. Inside, the container has its own PID namespace, the master is 1, and the workers are 30 to 33.
- **Users.** `docker top` shows `101` where the container says `nginx`. It looks up user names in the **host's** `/etc/passwd`, which has no user 101; the container's own file maps 101 to `nginx`.
- **`ps` itself.** The `ps` behind `docker top` ran on the host, outside the container, so it is not in the list. The one `docker exec` started is inside, as PID 34 with parent 0: its real parent is outside the container's PID namespace.

Any `ps` options after the container name replace `-ef`. `-o` picks columns; `aux` is the BSD-style list with `%CPU`, `%MEM`, `VSZ` and `RSS` (memory in KiB):

```console runnable
$ docker top web -o pid,ppid,user,rss,vsz,etime,args
PID                 PPID                USER                RSS                 VSZ                 ELAPSED             COMMAND
4241                4216                root                6012                10144               00:02               nginx: master process nginx -g daemon off;
4288                4241                101                 2880                10600               00:02               nginx: worker process
4289                4241                101                 2880                10600               00:02               nginx: worker process
4290                4241                101                 2880                10600               00:02               nginx: worker process
4291                4241                101                 2880                10600               00:02               nginx: worker process
$ docker top web aux
USER                PID                 %CPU                %MEM                VSZ                 RSS                 TTY                 STAT                START               TIME                COMMAND
root                4241                0.4                 0.2                 10144               6012                ?                   Ss                  15:53               0:00                nginx: master process nginx -g daemon off;
101                 4288                0.0                 0.1                 10600               2880                ?                   S                   15:53               0:00                nginx: worker process
101                 4289                0.0                 0.1                 10600               2880                ?                   S                   15:53               0:00                nginx: worker process
101                 4290                0.0                 0.1                 10600               2880                ?                   S                   15:53               0:00                nginx: worker process
101                 4291                0.0                 0.1                 10600               2880                ?                   S                   15:53               0:00                nginx: worker process
```

### How it works

The daemon asks containerd for the PIDs of the container, then runs `ps` **on the host** with your options and `-q` followed by those PIDs, and keeps only lines whose `PID` column is one of them (from the source, `daemon/top_unix.go`). On Docker Desktop, "the host" is the Linux VM, so it is the VM's `ps`. Four things follow.

**1. It needs no `ps` in the image.** A `scratch` image holding nothing but busybox's binary, named `/sleep` (busybox acts as the tool it is named after):

```console runnable
$ cat ~/scr/Dockerfile
FROM busybox:1.37 AS b
FROM scratch
COPY --from=b /bin/busybox /sleep
ENTRYPOINT ["/sleep", "1d"]
$ docker build -q -t lab/scratch-sleep ~/scr
sha256:61e1d57410388e5ad90135521ef446a8acd8a8c1f19fa0c3f78e0bfc0a1fcb70
$ docker run --name bare lab/scratch-sleep; echo "exit=$?"
exec /sleep: no such file or directory
exit=255
```

The file is there. The binary in `busybox:1.37` is linked against glibc, though, and a `scratch` image has no dynamic loader to start it; the kernel reports the missing loader as "no such file or directory". `busybox:1.37-musl` has a static binary:

```console runnable
$ sed -i 's/busybox:1.37 AS/busybox:1.37-musl AS/' ~/scr/Dockerfile && head -n 1 ~/scr/Dockerfile
FROM busybox:1.37-musl AS b
$ docker build -q -t lab/scratch-sleep ~/scr
sha256:dea4c3f19f217df13ea0a4cb67eec021a135223a6a491624d39aa9befebb08c5
$ docker rm bare && docker run -d --name bare lab/scratch-sleep
bare
62288404e3c59d861945714e3f22558b4ba19b6d9ec22f57c0abc53f197844b6
$ docker exec bare ps
OCI runtime exec failed: exec failed: unable to start container process: exec: "ps": executable file not found in $PATH
$ docker top bare
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                5967                5943                0                   15:54               ?                   00:00:00            /sleep 1d
$ docker top bare -o pid,user,rss,args
PID                 USER                RSS                 COMMAND
5967                root                584                 /sleep 1d
```

**2. The output needs a `PID` column.** Without a column titled exactly `PID`, the daemon cannot tell which lines belong to the container. Renaming another column to `PID` is refused up front; only `pid=PID` passes:

```console runnable
$ docker top kids -o ppid,args
Error response from daemon: Couldn't find PID field in ps output
$ docker top kids -o pid=ID,args
Error response from daemon: Couldn't find PID field in ps output
$ docker top kids -o ppid=PID,args
Error response from daemon: specifying "ppid=PID,args" is not allowed
$ docker top kids -o pid=PID,args
PID                 COMMAND
4324                sh -c for i in 1 2 3; do sleep 1d & done; wait
4340                sleep 1d
4341                sleep 1d
4342                sleep 1d
```

**3. Some options cannot run with `-q`, and the retry has no PIDs.** `ps` refuses to sort or draw a tree in quick-pid mode:

```console runnable
$ ps -o pid,args --sort=-rss -q1
q/-q,--quick-pid cannot be used together with sort options.
$ ps f -o pid,ppid,args -q1
q/-q/--quick-pid cannot be used together with forest type listings.
```

When the first `ps` fails, the daemon runs it again without `-q` and filters the result. Without PIDs, `ps` falls back to its default selection. In the standard syntax, that is processes of its own user on its own terminal: the daemon's `ps` runs as root with no terminal, so it gets root's processes that have none. With a BSD option such as `f`, the default is the user's processes that **do** have a terminal, and a container's processes have none:

```console runnable
$ docker top web -o pid,user,rss,args --sort=-rss
PID                 USER                RSS                 COMMAND
5548                root                6044                nginx: master process nginx -g daemon off;
$ docker top web -e -o pid,user,rss,args --sort=-rss
PID                 USER                RSS                 COMMAND
5548                root                6044                nginx: master process nginx -g daemon off;
5598                101                 2832                nginx: worker process
5599                101                 2832                nginx: worker process
5600                101                 2832                nginx: worker process
5601                101                 2832                nginx: worker process
$ docker top kids f -o pid,ppid,args
Error response from daemon: ps: exit status 1
$ ps f -o pid,ppid,args; echo "exit=$?"
  PID  PPID COMMAND
exit=1
$ docker top kids axf -o pid,ppid,args
PID                 PPID                COMMAND
5635                5610                \_ sh -c for i in 1 2 3; do sleep 1d & done; wait
5649                5635                \_ sleep 1d
5650                5635                \_ sleep 1d
5651                5635                \_ sleep 1d
```

The first sorted list lost the four workers, which run as user 101, without an error. The tree selected nothing, and `ps` exits 1 when it selects no process, which is all the daemon reports. `-e` (or `ax` in BSD style) selects every process, and the daemon's filter does the rest.

**4. Errors are `ps`'s own.** An option `ps` does not know comes back with its message:

```console runnable
$ docker top kids --bogus
Error response from daemon: ps: error: unknown gnu long option
$ docker top kids -o pid,args -- extra
Error response from daemon: ps: error: garbage option
```

### Threads

`NLWP` counts a process's threads, and `-L` (or `-eLf`) prints one line per thread, each with its thread ID in `LWP`. With the BSD option `m`, threads follow their process as lines with `-` in the `PID` column; the daemon keeps them because they come right after a line it kept:

```console runnable
$ docker top reg -o pid,nlwp,args
PID                 NLWP                COMMAND
4384                6                   registry serve /etc/distribution/config.yml
$ docker top reg -eLf
UID                 PID                 PPID                LWP                 C                   NLWP                STIME               TTY                 TIME                CMD
root                4384                4361                4384                1                   6                   15:53               ?                   00:00:00            registry serve /etc/distribution/config.yml
root                4384                4361                4400                0                   6                   15:53               ?                   00:00:00            registry serve /etc/distribution/config.yml
root                4384                4361                4401                0                   6                   15:53               ?                   00:00:00            registry serve /etc/distribution/config.yml
root                4384                4361                4402                0                   6                   15:53               ?                   00:00:00            registry serve /etc/distribution/config.yml
root                4384                4361                4403                0                   6                   15:53               ?                   00:00:00            registry serve /etc/distribution/config.yml
root                4384                4361                4404                0                   6                   15:53               ?                   00:00:00            registry serve /etc/distribution/config.yml
$ docker top reg m -o pid,tid,comm
PID                 TID                 COMMAND
4384                -                   registry
-                   4384                -
-                   4400                -
-                   4401                -
-                   4402                -
-                   4403                -
-                   4404                -
```

### Users, exec, pause and events

```console runnable
$ docker run -d --name u1 -u 405 busybox:1.37 sleep 1d
cb0f50bc508381c924f1eb7f7d825fa943b44c1748497424d9bd714ecfda0254
$ docker run -d --name u2 -u 1234 busybox:1.37 sleep 1d
1fe816f751e1d7e388b2e9d03f80c0dad8b2cc8cb133553f733645059d1323bd
$ docker top u1 -o pid,user,uid,args; docker top u2 -o pid,user,uid,args
PID                 USER                UID                 COMMAND
4701                guest               405                 sleep 1d
PID                 USER                UID                 COMMAND
4755                1234                1234                sleep 1d
$ grep -E '^(guest|nobody):' /etc/passwd
guest:x:405:100:guest:/dev/null:/sbin/nologin
nobody:x:65534:65534:nobody:/:/sbin/nologin
$ docker exec u1 id
uid=405 gid=0(root) groups=0(root)
```

UID 405 is `guest` in the **host's** `/etc/passwd` (an Alpine system user), so `docker top` prints `guest`, while inside the container the same process has no name at all. `UID` never lies; `USER` is only a lookup.

A `docker exec` process belongs to the container and is listed. Its parent is the container's shim, like the main process's, not the container's PID 1:

```console runnable
$ docker run -d --name shimcheck busybox:1.37 sleep 1d
c972afb38a611f8ad49ee31e7b4bca39883f71108ce8e3d954704c2620def3b2
$ docker exec -d shimcheck sleep 300
$ docker top shimcheck -o pid,ppid,args
PID                 PPID                COMMAND
8768                8744                sleep 1d
8807                8744                sleep 300
$ ps -o pid,args -p $(ps -o ppid= -p $(docker inspect -f '{{.State.Pid}}' shimcheck)) | cut -c1-90
  PID COMMAND
 8744 /usr/bin/containerd-shim-runc-v2 -namespace moby -id c972afb38a611f8ad49ee31e7
$ docker exec shimcheck ps -o pid,ppid,args
PID   PPID  COMMAND
    1     0 sleep 1d
    7     0 sleep 300
   13     0 ps -o pid,ppid,args
```

`ps -o ppid= -p` prints the parent of `.State.Pid` with no header, and the outer `ps` names it: `containerd-shim-runc-v2`, started for this container's ID. Inside, both processes have parent 0.

A paused container still has its processes, and `docker top` still lists them; `STAT` does not show the freeze. Each `docker top` that succeeds is recorded as a `top` event, and one that fails is not. `--until` one second ahead includes the current second, as *The events stream* showed:

```console runnable
$ docker run -d --name topper busybox:1.37 sh -c 'sleep 1d & wait'
414b4f575ea294f9398a4965e1d1f79b68ba3bf28bdc2f730d30d31d2438facf
$ docker top topper -o pid,args
PID                 COMMAND
8569                sh -c sleep 1d & wait
8584                sleep 1d
$ docker top topper -o ppid,args
Error response from daemon: Couldn't find PID field in ps output
$ docker pause topper
topper
$ docker top topper -o pid,stat,args
PID                 STAT                COMMAND
8569                Ss                  sh -c sleep 1d & wait
8584                S                   sleep 1d
$ docker unpause topper
topper
$ docker events --since 1m --until "$(( $(date +%s) + 1 ))" --filter container=topper --format '{{.Action}}'
create
start
top
pause
top
unpause
```

Two `top` events for three calls: the one without a `PID` column left no trace. A tool that polls `docker top` fills the event history with `top` events.

A container that is not running, and one that does not exist:

```console runnable
$ docker stop -t 1 bare
bare
$ docker top bare; echo "exit=$?"
Error response from daemon: container 1c26d327ba367941216455257c2d60af14c73a9a589ef54f55471a39b1d4964a is not running
exit=1
$ docker top nosuch
Error response from daemon: No such container: nosuch
```

In this run `bare` was the glibc build from point 1, which had exited at once; `docker stop` on a stopped container just prints its name.

```quiz
id: st-top-sort
question: "`docker top web -o pid,user,rss,args --sort=-rss` prints only nginx's master process, although four workers run as user 101. How do you get all of them?"
options:
  - text: "Add -e, so the retry without -q still selects every process: `docker top web -e -o pid,user,rss,args --sort=-rss`"
    correct: true
  - Run it as root
  - Use `docker exec web ps --sort=-rss`, since docker top cannot sort
  - Put `--sort` before `-o`
explain: "ps refuses --sort with -q, the daemon retries without -q, and ps without a selection lists only its own user's processes on its terminal."
```

```quiz
id: st-top-host
question: "Why does `docker top` work for a container whose image has no `ps`?"
options:
  - text: The daemon runs ps on the host and keeps the lines with the container's PIDs
    correct: true
  - Docker copies ps into the container for the call
  - It reads the container's /proc through docker exec
  - It does not; it needs a shell in the image
explain: That is also why the PIDs are the host's and the user names come from the host's /etc/passwd.
```

## Disk usage with docker system df

`docker system df` sums up the disk space of the four things Docker stores. Before the lab, the node has four images and nothing else:

```console runnable
$ docker images
IMAGE               ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22         5291449c3df7       13.4MB         4.21MB
busybox:1.37        bdf57e528e45       6.14MB          1.9MB
nginx:1.29-alpine   5616878291a2       92.7MB         26.7MB
registry:3          ddf754342cfc       82.4MB         19.4MB
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          4         0         194.7MB   194.6MB (99%)
Containers      0         0         0B        0B
Local Volumes   0         0         0B        0B
Build Cache     0         0         0B        0B
```

Now a running nginx, a stopped container that wrote 20 MB into its own filesystem, a registry (its image declares a `VOLUME`, so it gets an anonymous volume), a named volume with 8 MB and no container, and a small build:

```console runnable
$ docker run -d --name web nginx:1.29-alpine
9896058c79132f73cf6c6675c52a592395ed4bdc74faaa62e25f7a933b088fe8
$ docker run --name fat alpine:3.22 sh -c 'head -c 20000000 /dev/urandom > /blob'
$ docker run -d --name reg registry:3
8bd4126165ed3f165322351fdd5bcdb8283c2733b369fa98d62d86fd36cc7b9d
$ docker volume create data
data
$ docker run --rm -v data:/d busybox:1.37 sh -c 'head -c 8000000 /dev/urandom > /d/file'
$ docker build -q -t lab/cache ~/bc
sha256:23d3a813feb5594d370d09f31a07e4ca31dd711c541da91967eef331be13b5d8
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          5         3         200.7MB   12.16MB (6%)
Containers      3         2         20.11MB   20MB (99%)
Local Volumes   2         1         8MB       8MB (100%)
Build Cache     5         0         10.16MB   12.29kB
```

The Dockerfile in `~/bc`:

```dockerfile
FROM alpine:3.22
RUN head -c 3000000 /dev/urandom > /r
RUN echo second > /s
```

`TOTAL` counts objects, `ACTIVE` those in use, `SIZE` their disk space and `RECLAIMABLE` the part that is not in use, with its share of `SIZE` rounded down. `-v` lists every object behind the four rows:

```console runnable
$ docker system df -v
Images space usage:

REPOSITORY   TAG           IMAGE ID       CREATED        SIZE      SHARED SIZE   UNIQUE SIZE   CONTAINERS
lab/cache    latest        23d3a813feb5   1 second ago   19.3MB    13.33MB       6.02MB        0
registry     3             ddf754342cfc   5 days ago     82.4MB    0B            82.41MB       1
alpine       3.22          5291449c3df7   12 days ago    13.4MB    13.33MB       88.23kB       1
nginx        1.29-alpine   5616878291a2   5 months ago   92.7MB    0B            92.67MB       1
busybox      1.37          bdf57e528e45   2 years ago    6.14MB    0B            6.144MB       0

Containers space usage:

CONTAINER ID   IMAGE               COMMAND                  LOCAL VOLUMES   SIZE      CREATED         STATUS                    NAMES
8bd4126165ed   registry:3          "/entrypoint.sh /etc…"   1               20.5kB    1 second ago    Up 1 second               reg
7280c14ba443   alpine:3.22         "sh -c 'head -c 2000…"   0               20MB      2 seconds ago   Exited (0) 1 second ago   fat
9896058c7913   nginx:1.29-alpine   "/docker-entrypoint.…"   0               81.9kB    2 seconds ago   Up 1 second               web

Local Volumes space usage:

VOLUME NAME                                                        LINKS     SIZE
0ea23b14ead791045803f3dc3880870bf46ef8a793d01f88ea9f3fd089327842   1         0B
data                                                               0         8MB

Build cache usage: 10.16MB

CACHE ID       CACHE TYPE     SIZE      CREATED                  LAST USED                USAGE     SHARED
9aksa5xej4n6   source.local   8.19kB    Less than a second ago   Less than a second ago   1         false
l9gw6nxgz9z6   source.local   4.1kB     Less than a second ago   Less than a second ago   1         false
ni54wf61j16n   regular        4.12MB    Less than a second ago   Less than a second ago   1         true
s741rcfsxzz3   regular        6.01MB    Less than a second ago   Less than a second ago   1         true
73w9uzjdbewd   regular        12.4kB    Less than a second ago   Less than a second ago   1         true
```

Row by row, with the verbose tables as the working:

**Images.** `ACTIVE` counts images with at least one container, **running or stopped**: `registry`, `nginx`, and `alpine` because of the stopped `fat`. `lab/cache` and `busybox` have none (`CONTAINERS 0`).

- `SIZE` 200.7 MB counts each layer once: the unique sizes plus the 13.33 MB that `lab/cache` and `alpine` share, since `lab/cache` is built on `alpine:3.22`. For one image, "`SIZE` is the virtual size of the image, it's the sum of `SHARED SIZE` and `UNIQUE SIZE`" (from the reference): 13.33 + 6.02 = 19.3 MB for `lab/cache`.
- `RECLAIMABLE` 12.16 MB is the **unique** size of the unused images: 6.02 MB for `lab/cache` and 6.144 MB for `busybox`. The shared 13.33 MB is not in it, because `alpine` is in use.
- With the containerd image store, an image's size is its unpacked files **plus** the compressed layers it was pulled as: `docker images` shows `alpine:3.22` at 13.4 MB of disk usage and 4.21 MB of content.

**Containers.** `ACTIVE` counts running containers. `SIZE` 20.11 MB is the three writable layers, 20 MB + 81.9 kB + 20.5 kB, and `RECLAIMABLE` 20 MB is the stopped one, `fat`. The table's `SIZE` column is the writable layer only, and `LOCAL VOLUMES` counts the volumes each container mounts.

**Local Volumes.** `LINKS` is the number of containers, running or stopped, that use a volume. `ACTIVE` counts volumes with at least one. The anonymous volume belongs to `reg` and is empty so far; `data` has 8 MB and no container, so all 8 MB is reclaimable. Sizes are powers of 1000; `du` counts in 1024s and says 7.6M for the same 8000000 bytes:

```console runnable
$ docker volume inspect -f '{{.Mountpoint}}' data
/var/lib/docker/volumes/data/_data
$ sudo du -sh /var/lib/docker/volumes/data/_data
7.6M	/var/lib/docker/volumes/data/_data
```

**Build Cache.** Five records from one build: two `source.local` records for the build context and the Dockerfile, and three `regular` ones, the `alpine` layer and the two `RUN` steps. `SHARED true` means the record's data also belongs to an image, so deleting the record would free nothing; only the two `source.local` records, 8.19 kB + 4.1 kB, are reclaimable. `ACTIVE` counts records marked in use, which a build does only while it runs, so it is 0 here. This row prints no percentage.

"Network information isn't shown, because it doesn't consume disk space" (from the reference).

### docker ps -s

`docker ps -s` (`--size`) adds a `SIZE` column: "The "size" information shows the amount of data (on disk) that is used for the _writable_ layer of each container. The "virtual size" is the total amount of disk-space used for the read-only _image_ data used by the container and the writable layer." (from the reference)

```console runnable
$ docker ps -a -s
CONTAINER ID   IMAGE               COMMAND                  CREATED         STATUS                    PORTS      NAMES     SIZE
8bd4126165ed   registry:3          "/entrypoint.sh /etc…"   1 second ago    Up Less than a second     5000/tcp   reg       20.5kB (virtual 63MB)
7280c14ba443   alpine:3.22         "sh -c 'head -c 2000…"   2 seconds ago   Exited (0) 1 second ago              fat       20MB (virtual 29.2MB)
9896058c7913   nginx:1.29-alpine   "/docker-entrypoint.…"   2 seconds ago   Up 1 second               80/tcp     web       81.9kB (virtual 66MB)
$ docker ps -a --size --format 'table {{.Names}}\t{{.Size}}'
NAMES     SIZE
reg       20.5kB (virtual 63MB)
fat       20MB (virtual 29.2MB)
web       81.9kB (virtual 66MB)
$ docker ps -a --format '{{.Names}} {{.Size}}'
reg 20.5kB (virtual 63MB)
fat 20MB (virtual 29.2MB)
web 81.9kB (virtual 66MB)
$ docker inspect --size -f '{{.Name}} rw={{.SizeRw}} rootfs={{.SizeRootFs}}' fat web
/fat rw=20004864 rootfs=29229056
/web rw=81920 rootfs=66031616
```

- **`20MB (virtual 29.2MB)`**: `fat`'s writable layer holds the 20000000-byte `/blob` (20004864 bytes on disk), and the virtual size adds the unpacked `alpine` files: 29229056 − 20004864 = 9224192 bytes. The virtual size counts unpacked files only: 9.22 MB unpacked plus the 4.21 MB of compressed content is the 13.4 MB `docker images` and `docker system df` count for `alpine`.
- **`.Size` asks for the size.** The last `docker ps` has no `-s`, yet prints sizes: the CLI runs the template once, sees `.Size`, and requests sizes (from the source, "request size if the template requires it"). Computing sizes walks the files of every writable layer, which is why it is not the default.
- **`docker inspect --size`** gives the exact bytes: `SizeRw` for the writable layer, `SizeRootFs` for the virtual size.

### Formats

The summary has four placeholders per row, `.Type`, `.TotalCount`, `.Active`, `.Size` and `.Reclaimable`, and the same `table`, `json` and template forms as everywhere else. `raw` prints each row as `key: value` lines:

```console runnable
$ docker system df --format json
{"Active":"3","Reclaimable":"12.16MB (6%)","Size":"200.7MB","TotalCount":"5","Type":"Images"}
{"Active":"2","Reclaimable":"20MB (99%)","Size":"20.11MB","TotalCount":"3","Type":"Containers"}
{"Active":"1","Reclaimable":"8MB (100%)","Size":"8MB","TotalCount":"2","Type":"Local Volumes"}
{"Active":"0","Reclaimable":"12.29kB","Size":"10.16MB","TotalCount":"5","Type":"Build Cache"}
$ docker system df --format 'table {{.Type}}\t{{.Size}}\t{{.Reclaimable}}'
TYPE            SIZE      RECLAIMABLE
Images          200.7MB   12.16MB (6%)
Containers      20.11MB   20MB (99%)
Local Volumes   8MB       8MB (100%)
Build Cache     10.16MB   12.29kB
$ docker system df --format '{{.Type}}: {{.Active}} of {{.TotalCount}} in use'
Images: 3 of 5 in use
Containers: 2 of 3 in use
Local Volumes: 1 of 2 in use
Build Cache: 0 of 5 in use
$ docker system df --format raw
type: Images
total: 5
active: 3
size: 200.7MB
reclaimable: 12.16MB (6%)

type: Containers
total: 3
active: 2
size: 20.11MB
reclaimable: 20MB (99%)

type: Local Volumes
total: 2
active: 1
size: 8MB
reclaimable: 8MB (100%)

type: Build Cache
total: 5
active: 0
size: 10.16MB
reclaimable: 12.29kB
```

"The format option has no effect when the `--verbose` option is used" (from the reference). It does: with `-v`, `json` prints one document with four lists, `Images`, `Containers`, `Volumes` and `BuildCache`, whose items have the fields of `docker images`, `docker ps`, `docker volume ls` and `docker buildx du`:

```console runnable
$ docker system df -v --format json | jq -c 'keys, (.Images | length), .Volumes[0]'
["BuildCache","Containers","Images","Volumes"]
5
{"Availability":"N/A","Driver":"local","Group":"N/A","Labels":"com.docker.volume.anonymous=","Links":"1","Mountpoint":"/var/lib/docker/volumes/0ea23b14ead791045803f3dc3880870bf46ef8a793d01f88ea9f3fd089327842/_data","Name":"0ea23b14ead791045803f3dc3880870bf46ef8a793d01f88ea9f3fd089327842","Scope":"local","Size":"0B","Status":"N/A"}
```

A template runs over the same four lists. To put each item on its own line, the usual Go way, `{{"\n"}}`, breaks:

```console runnable
$ docker system df -v --format '{{range .Volumes}}{{.Name}} {{.Links}} {{.Size}}{{"\n"}}{{end}}'
template parsing error: template: :1: unterminated quoted string
```

The CLI replaces every `\t` and `\n` in a format with a real tab and newline **before** Go parses it (from the source, ``strings.NewReplacer(`\t`, "\t", `\n`, "\n")``), so the quoted string is split across two lines. That holds for every `--format` in the Docker CLI. Write the newline as `\n` outside the braces, or as `{{println}}`; the next section does both.

### The API behind it

`docker system df` is one call to `GET /system/df`. The reply carries each type twice, in the older top-level lists and in the newer `…Usage` objects with the totals, and `?type=` asks for one type only:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/system/df' | jq -c 'keys'
["BuildCache","BuildCacheUsage","ContainerUsage","Containers","ImageUsage","Images","LayersSize","VolumeUsage","Volumes"]
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/system/df?type=volume' | jq -c '.VolumeUsage // .Volumes | del(.Items)'
{"ActiveCount":1,"Reclaimable":8000000,"TotalCount":2,"TotalSize":8000000}
```

### What reclaiming really frees

Remove the stopped `fat`, and `alpine` has no container left:

```console runnable
$ docker rm fat
fat
$ docker system df --format 'table {{.Type}}\t{{.TotalCount}}\t{{.Active}}\t{{.Size}}\t{{.Reclaimable}}'
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          5         2         200.7MB   12.25MB (6%)
Containers      2         2         102.4kB   0B (0%)
Local Volumes   2         1         8MB       8MB (100%)
Build Cache     5         0         10.16MB   12.29kB
```

`Images` has 2 active now, and reclaimable grew by only 88 kB. The verbose lists show why, with a template per list, the newline written as `\n` or `{{println}}`:

```console runnable
$ docker system df -v --format '{{range .Images}}{{.Repository}}:{{.Tag}} {{.Size}} {{.SharedSize}} {{.UniqueSize}} {{.Containers}}\n{{end}}'
lab/cache:latest 19.3MB 13.33MB 6.02MB 0
registry:3 82.4MB 0B 82.41MB 1
alpine:3.22 13.4MB 13.33MB 88.23kB 0
nginx:1.29-alpine 92.7MB 0B 92.67MB 1
busybox:1.37 6.14MB 0B 6.144MB 0
$ docker system df -v --format '{{range .Volumes}}{{.Name}} {{.Links}} {{.Size}}{{println}}{{end}}'
0ea23b14ead791045803f3dc3880870bf46ef8a793d01f88ea9f3fd089327842 1 0B
data 0 8MB
$ docker system df -v --format '{{range .Containers}}{{.Names}} {{.Size}} {{.LocalVolumes}}\n{{end}}'
reg 20.5kB 1
web 81.9kB 0
$ docker system df -v --format '{{range .BuildCache}}{{.ID}} {{.CacheType}} {{.Size}} {{.Shared}} {{.Description}}\n{{end}}' | cut -c1-120
9aksa5xej4n6tuo8de1u3anfj source.local 8.19kB false local source for dockerfile
l9gw6nxgz9z6d7ml1z4752nar source.local 4.1kB false local source for context
ni54wf61j16n8dr16v5kvj1t2 regular 4.12MB true
s741rcfsxzz349q0y5hjdhmpm regular 6.01MB true mount / from exec /bin/sh -c head -c 3000000 /dev/urandom > /r
73w9uzjdbewdq4orf3rgehjiw regular 12.4kB true mount / from exec /bin/sh -c echo second > /s
```

`alpine` has 0 containers, and its unique size is 88.23 kB: that is all it added. Neither `alpine` nor `lab/cache` is used now, and removing both would free their shared 13.33 MB as well, yet it is in no image's unique size. `RECLAIMABLE` counts each unused image's unique data and never the shared layers, so it can be less than removing the images frees. In the build cache list, the three `regular` records are the ones `-v` showed: the `alpine` layer without a description, and the two `RUN` steps with theirs.

With `fat` gone, `docker ps` has two containers. `--size=false` stops the automatic size request, so `.Size` prints `0B`, and `-q` prints IDs only, ignoring `-s`:

```console runnable
$ docker ps -a --size=false --format '{{.Names}} [{{.Size}}]'
reg [0B]
web [0B]
$ docker ps -q -s
8bd4126165ed
9896058c7913
```

Removing `lab/cache` moves the shared data into `alpine`:

```console runnable
$ docker rmi lab/cache
Untagged: lab/cache:latest
Deleted: sha256:23d3a813feb5594d370d09f31a07e4ca31dd711c541da91967eef331be13b5d8
$ docker system df -v --format '{{range .Images}}{{.Repository}}:{{.Tag}} {{.Size}} {{.SharedSize}} {{.UniqueSize}} {{.Containers}}\n{{end}}'
registry:3 82.4MB 0B 82.41MB 1
alpine:3.22 13.4MB 0B 13.42MB 0
nginx:1.29-alpine 92.7MB 0B 92.67MB 1
busybox:1.37 6.14MB 0B 6.144MB 0
$ docker system df --format '{{.Type}} {{.Size}} {{.Reclaimable}}'
Images 194.7MB 19.56MB (10%)
Containers 102.4kB 0B (0%)
Local Volumes 8MB 8MB (100%)
Build Cache 10.16MB 6.036MB
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/system/df?type=image' | jq -c 'with_entries(.value |= (if type == "array" then length elif type == "object" then del(.Items) else . end))'
{"LayersSize":194674423,"Images":4,"ImageUsage":{"ActiveCount":2,"Reclaimable":19559002,"TotalCount":4,"TotalSize":194674423}}
```

`alpine` is now 13.42 MB unique, and `Images` reclaimable is 13.42 + 6.144 = 19.56 MB (`Reclaimable` 19559002 in the API, `LayersSize` the 194.7 MB total). The build cache changed too: the two `RUN` records no longer belong to any image, so 6.036 MB of it became reclaimable, and a prune takes exactly that:

```console runnable
$ docker builder prune -f
ID						RECLAIMABLE	SIZE		LAST ACCESSED
l9gw6nxgz9z6d7ml1z4752nar*              	true 		4.096kB   	56 seconds ago
9aksa5xej4n6tuo8de1u3anfj*              	true 	8.192kB   	56 seconds ago
73w9uzjdbewdq4orf3rgehjiw               	true 	12.39kB   	56 seconds ago
s741rcfsxzz349q0y5hjdhmpm               	true 	6.012MB   	56 seconds ago
Total:	6.036MB
$ docker system df --format '{{.Type}} {{.TotalCount}} {{.Size}} {{.Reclaimable}}'
Images 4 194.7MB 19.56MB (10%)
Containers 2 102.4kB 0B (0%)
Local Volumes 2 8MB 8MB (100%)
Build Cache 1 4.123MB 0B
```

The `alpine` layer's record stays, shared with the `alpine:3.22` image. Once every container and volume is gone, almost everything is reclaimable, and 99% is 194.6 MB of 194.7 MB rounded down:

```console runnable
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          4         0         194.7MB   194.6MB (99%)
Containers      0         0         0B        0B
Local Volumes   0         0         0B        0B
Build Cache     1         0         4.123MB   0B
```

"Running the `system df` command can be resource-intensive. It traverses the filesystem of every image, container, and volume in the system." (from the reference) The reference asks you to be careful with it on systems where performance is critical; `docker ps -s` walks the writable layers the same way.

```quiz
id: df-reclaimable
question: "`docker system df` shows Local Volumes: 2 total, 1 active, RECLAIMABLE 8MB (100%). What is that 8MB?"
options:
  - Space in use by running containers
  - text: Data in volumes that no container, running or stopped, uses
    correct: true
  - Compressed logs
  - Free space on the disk
explain: "Active volumes have LINKS of 1 or more. `docker system df -v` names the volumes before you delete anything."
```

```quiz
id: st-df-shared
question: "Images `alpine` and `app` (built FROM alpine) share 13 MB, and neither has a container. Images RECLAIMABLE counts only their unique sizes. What does that mean?"
options:
  - text: Removing both would free more than RECLAIMABLE shows, the shared 13 MB too
    correct: true
  - The shared 13 MB can never be freed
  - RECLAIMABLE is wrong and should be ignored
  - Removing either one frees the 13 MB
explain: Removing one moves the shared data into the other's unique size; removing both frees it.
```

```quiz
id: st-df-active-image
question: "An image's only container is stopped. Is the image ACTIVE in `docker system df`?"
options:
  - text: Yes, any container, running or stopped, makes it active
    correct: true
  - No, only running containers count
  - Only if the container has a restart policy
  - Only with -v
explain: "Containers ACTIVE counts running containers, but Images ACTIVE counts images with any container."
```

```quiz
id: st-format-newline
question: "`docker system df -v --format '{{range .Volumes}}{{.Name}}{{\"\\n\"}}{{end}}'` fails with `unterminated quoted string`. Why?"
options:
  - text: The CLI turns \n into a real newline before Go parses the template, splitting the string
    correct: true
  - -v does not accept --format
  - Go templates have no string literals
  - .Volumes is not a list
explain: "Write the newline as `\\n` outside the braces, or use `{{println}}`."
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

```command
id: top-threads
question: Show the PID, the number of threads and the command line of every process in container `reg`.
accept:
  - docker top reg -o pid,nlwp,args
  - docker container top reg -o pid,nlwp,args
  - docker top reg -o pid,nlwp,cmd
  - docker top reg -o pid,nlwp,command
pattern: '^docker (container )?top reg -o pid,nlwp,(args|cmd|command)$'
```

```mistakes
- **Reading CPU % as a share of the machine.** 100% is one CPU; a 4-CPU machine goes to 400%.
- **Reading MEM % as a share of the machine.** With `-m` it is a share of the limit.
- **Swapping the pairs.** NET I/O is received / sent; BLOCK I/O is read / written.
- **Trusting BLOCK I/O right after a write.** Writes count when the kernel flushes them, often seconds later; tmpfs writes never count.
- **Reading PIDS as processes.** Threads count; compare with `docker top -o pid,nlwp,args`.
- **Using the first frame of a stream.** It has no earlier reading; use `--no-stream` for one number.
- **Streaming into a file or a script.** The escape codes go along and the command never ends.
- **Sorting or drawing a tree with docker top without `-e`.** The retry without `-q` lists only some processes, or fails with `exit status 1`.
- **Taking RECLAIMABLE as what a prune frees.** Shared layers of unused images are left out.
- **Adding `.Size` to a `docker ps` format in a hot loop.** It turns on size calculation, which walks every writable layer.
- **Pruning before looking.** Run `docker system df -v` first.
```

## Practice

```task
id: hog
title: A busy container with a CPU limit
goal: |
  Run `busybox:1.37` in the background as `hog`, limited to **half a CPU**, running an endless busy loop: `sh -c 'while true; do :; done'`. Save one line with its name and CPU percentage from `docker stats` into `~/lab/m09/hog.txt`.
hints:
  - "`--cpus 0.5`"
  - "`--no-stream`, so the reading is taken twice and the command ends"
  - "`docker stats --no-stream --format '{{.Name}} {{.CPUPerc}}' hog > ~/lab/m09/hog.txt`"
checks:
  - name: hog.txt has the name and a CPU percentage
    run: cat /home/learner/lab/m09/hog.txt
    match: '^hog \d+(\.\d+)?%$'
  - name: hog is limited to half a CPU
    run: docker inspect -f '{{.HostConfig.NanoCpus}}' hog
    expect: "500000000"
  - name: It is busy, and stays under its limit
    run: 'docker stats --no-stream --format ''{{.CPUPerc}}'' hog | tr -d ''%'' | awk ''{print ($1 > 15 && $1 < 65) ? "limited-busy" : "unexpected " $1}'''
    expect: limited-busy
solution: |
  mkdir -p /home/learner/lab/m09
  docker run -d --name hog --cpus 0.5 busybox:1.37 sh -c 'while true; do :; done'
  sleep 3
  docker stats --no-stream --format '{{.Name}} {{.CPUPerc}}' hog > /home/learner/lab/m09/hog.txt
```

```task
id: biggest
title: Find the fattest writable layer
goal: |
  The button below starts three containers, `fat-a`, `fat-b` and `fat-c`, that write files of different sizes into their own filesystem. Find out which one has the **biggest writable layer** and write its name into `~/lab/m09/biggest.txt`.
hints:
  - "`docker ps -s`"
  - "`--filter name=fat-` keeps the list short"
setup: |
  mkdir -p /home/learner/lab/m09
  docker rm -f -v fat-a fat-b fat-c >/dev/null 2>&1
  docker run -d --name fat-a busybox:1.37 sh -c 'head -c 5000000 /dev/urandom > /blob; sleep 1d' >/dev/null
  docker run -d --name fat-b busybox:1.37 sh -c 'head -c 21000000 /dev/urandom > /blob; sleep 1d' >/dev/null
  docker run -d --name fat-c busybox:1.37 sh -c 'head -c 1000000 /dev/urandom > /blob; sleep 1d' >/dev/null
  sleep 3
checks:
  - name: biggest.txt names the right container
    run: cat /home/learner/lab/m09/biggest.txt
    expect: fat-b
solution: |
  docker ps -s --format '{{.Names}} {{.Size}}' --filter name=fat-
  echo fat-b > /home/learner/lab/m09/biggest.txt
```

```task
id: orphan-volume
title: Remove the volume nobody uses
goal: |
  The button below creates three volumes, `v-logs`, `v-cache` and `v-empty`, and a container that uses one of them. One volume holds data that **no container** uses. Find it with `docker system df -v`, write its name into `~/lab/m09/orphan.txt`, and remove that volume, and only that one.
hints:
  - "In the Local Volumes table, `LINKS` counts the containers that use a volume, and `SIZE` shows what it holds."
  - "`docker system df -v --format '{{range .Volumes}}{{.Name}} {{.Links}} {{.Size}}\\n{{end}}'`"
  - "`docker volume rm <name>`"
setup: |
  mkdir -p /home/learner/lab/m09
  docker rm -f -v keeper >/dev/null 2>&1
  docker volume rm -f v-logs v-cache v-empty >/dev/null 2>&1
  docker volume create v-logs >/dev/null
  docker volume create v-cache >/dev/null
  docker volume create v-empty >/dev/null
  docker run --rm -v v-cache:/d busybox:1.37 sh -c 'head -c 6000000 /dev/urandom > /d/blob'
  docker run -d --name keeper -v v-logs:/logs busybox:1.37 sh -c 'head -c 3000000 /dev/urandom > /logs/app.log; sleep 1d' >/dev/null
checks:
  - name: orphan.txt names the unused volume with data
    run: cat /home/learner/lab/m09/orphan.txt
    expect: v-cache
  - name: v-cache is gone
    run: docker volume inspect v-cache >/dev/null 2>&1 && echo present || echo gone
    expect: gone
  - name: v-logs and v-empty are still there
    run: docker volume inspect v-logs v-empty >/dev/null 2>&1 && echo kept || echo missing
    expect: kept
solution: |
  docker system df -v --format '{{range .Volumes}}{{.Name}} {{.Links}} {{.Size}}\n{{end}}'
  echo v-cache > /home/learner/lab/m09/orphan.txt
  docker volume rm v-cache
```
