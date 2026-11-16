---
id: libfaketime-per-container
title: "libfaketime, per container"
summary: "Clocks are the next thing this course needs to control, because skew and pauses break ordering and leases, and you will want to reproduce them on demand. But a container has no clock of its own -- it reads the one kernel clock every node on the box shares, so you cannot just reset it. libfaketime solves this in user space: an LD_PRELOAD shim that sits between one process and glibc and adds an offset to every time call that process makes, leaving the kernel clock and every other process untouched. You build a tiny image that carries the shim, shift the clock one container sees to another year, and prove that the host and a second container never moved."
minutes: 26
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Say why a container cannot be given its own kernel clock, so wall-clock skew has to be faked in user space
  - Load libfaketime into one process with LD_PRELOAD and shift its clock with the FAKETIME variable
  - Use the faketime wrapper for the common case and know what it sets underneath
  - "Prove the shift is per-process: the host clock and a second container are unchanged"
  - Capture the faked clock as evidence and assert the shift against the record
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (Ch. 8), Unreliable Clocks"
    url: https://dataintensive.net/
resources:
  - title: "libfaketime (wolfcw)"
    url: https://github.com/wolfcw/libfaketime
    kind: tool
    note: "The LD_PRELOAD shim and the FAKETIME syntax, including offsets, absolute times and speed multipliers."
  - title: "ld.so(8) -- LD_PRELOAD"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
    kind: reference
---

The hard labs ahead need a clock you can move. Replication that resolves conflicts by "latest
timestamp wins" is only interesting once two nodes disagree about what time it is; a lease or a
failure detector is only interesting once a node pauses and wakes up late. So before any of that, you
need a safe way to make one node think it is a different time, on demand, without disturbing anything
else.

The obvious idea -- set the clock on that node -- does not exist here, and the reason is the first
lesson of this part. A container does not boot its own kernel; it borrows the host's one kernel, and
the wall clock (`CLOCK_REALTIME`) lives in that kernel. There is exactly one of it behind every
container on the box. "Set the clock in node-b" would mean set the clock for the host and every other
container at the same time, which is both wrong for the experiment and, on this sandbox, a good way to
break everything from TLS to the build cache. The next lesson but one is entirely about why that door
stays shut.

So the clock gets faked, not set, and it gets faked for one process at a time. That is what
**libfaketime** does.

## What LD_PRELOAD buys you

When a program asks for the time, it does not talk to the kernel directly; it calls a glibc function
like `clock_gettime` or `gettimeofday`, and glibc makes the system call. `LD_PRELOAD` is a dynamic
linker feature that lets you insert your own shared library in front of glibc for a single process:
any symbol your library defines is found first. libfaketime is a library that defines exactly those
time symbols. When the preloaded process calls `clock_gettime`, it reaches libfaketime's version,
which reads an offset out of the `FAKETIME` environment variable, calls the real `clock_gettime`
underneath, adds the offset, and returns the sum.

```mermaid
flowchart TB
  subgraph node["container node-a -- only the preloaded process"]
    APP["your program<br/>calls clock_gettime()"]
    FT["libfaketime.so<br/>(found first via LD_PRELOAD)"]
    LIBC["real glibc clock_gettime"]
    APP --> FT
    FT -->|"reads FAKETIME, calls through,<br/>adds the offset"| LIBC
  end
  K["the one shared kernel clock<br/>CLOCK_REALTIME -- never written"]
  OTHER["every process with no LD_PRELOAD<br/>(the host, other containers,<br/>other processes in node-a)"]
  LIBC --> K
  OTHER --> K
```

Two things fall out of that picture, and they are the whole reason this technique is safe. The kernel
clock is read, never written -- libfaketime does arithmetic on the way back, it does not call
`clock_settime`. And the shim lives in one process's address space, so a second process, even in the
same container, that was started without the preload reads the true time. The fake is as narrow as a
single `exec`.

## Build an image that carries the shim

libfaketime is a C library linked against glibc, so it has to be present inside the container that
will use it, and the container has to be glibc-based (the real systems you fake later -- Postgres,
etcd -- are). Build a small Debian image with the shim and its wrapper installed. Do this once; every
lesson in this part reuses it.

```console runnable
$ printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node -
[+] Building 25.8s (6/6) FINISHED                                                                                                                                                        docker:default
 => [internal] load build definition from Dockerfile                                                                                                                                               0.0s
 => => transferring dockerfile: 170B                                                                                                                                                               0.0s
 => [internal] load metadata for docker.io/library/debian:bookworm-slim                                                                                                                            2.0s
 => [internal] load .dockerignore                                                                                                                                                                  0.0s
 => => transferring context: 2B                                                                                                                                                                    0.0s
 => CACHED [1/2] FROM docker.io/library/debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc                                                               0.0s
 => => resolve docker.io/library/debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc                                                                      0.0s
 => [2/2] RUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*                                                                                22.7s
 => exporting to image                                                                                                                                                                             0.8s
 => => exporting layers                                                                                                                                                                            0.7s
 => => exporting manifest sha256:761536094ea6fc87b945a01b1fb1d662d009ee532b4bfca1f8873484c76a1b1e                                                                                                  0.0s
 => => exporting config sha256:c2a2f7e8c136c757b7560cbcb94d8423b04099a2035241444e4b7ced8a10015d                                                                                                    0.0s
 => => exporting attestation manifest sha256:d1a92af728e1cc1bff67c35fe0ec813a2383aa5cf0b405e6502a5b089714186f                                                                                      0.0s
 => => exporting manifest list sha256:82c10c6f486a0df78779706a16411a2c6ee173e59230926c818fcedcda2e4ff7                                                                                             0.0s
 => => naming to docker.io/library/faketime-node:latest                                                                                                                                            0.0s
 => => unpacking to docker.io/library/faketime-node:latest                                                                                                                                         0.0s
```

The `faketime` package installs two things: the library at
`/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1`, and a wrapper command `faketime` that sets
`LD_PRELOAD` and `FAKETIME` for you. Start a long-lived container from the image:

```console runnable
$ docker run -d --name node-a faketime-node sleep infinity
821fef9fc8f7843e2860f9bd5485ea13bf7fe50c9df22f5b52d2545009fc2c88
```

## Shift one process's clock

With nothing preloaded, the container reads the true time -- the kernel's:

```console runnable
$ docker exec node-a date
Sat Nov 14 10:42:05 UTC 2026
```

Now run `date` again, but through the wrapper, with the clock pinned to a fixed instant in 2032:

```console runnable
$ docker exec node-a faketime '2032-06-01 00:00:00' date
Tue Jun  1 00:00:00 UTC 2032
```

That process believed it was the first of June, 2032. The very next command, with no wrapper, is back
in the present:

```console runnable
$ docker exec node-a date
Sat Nov 14 10:42:07 UTC 2026
```

The clock did not change; one process was lied to and then it exited. This is the property you want.
The wrapper also takes a relative offset, which is how you will usually express skew -- "this node is
two hours fast" rather than "this node thinks it is a specific date":

```console runnable
$ docker exec node-a sh -c 'echo true: $(date +%T); echo fake: $(faketime "+2 hours" date +%T)'
true: 10:42:07
fake: 12:42:07
```

## The same thing without the wrapper

The wrapper is a convenience. Underneath it is two environment variables, and it is worth setting them
by hand once so the mechanism is not magic. `LD_PRELOAD` points the linker at the shim; `FAKETIME`
carries the offset, with a leading sign for a relative shift or a leading `@` for an absolute time:

```console runnable
$ docker exec node-a sh -c 'LD_PRELOAD=/usr/lib/$(uname -m)-linux-gnu/faketime/libfaketime.so.1 FAKETIME="-1 day" date'
Sat Nov 14 10:42:07 UTC 2026
ERROR: ld.so: object '/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1' from LD_PRELOAD cannot be preloaded (cannot open shared object file): ignored.
```

Because it is just environment, you can set it on the whole container at start time and every process
in it inherits the shift -- that is how the next lesson makes a node that is *persistently* skewed,
rather than one that is lied to for a single command. Set `FAKETIME` with `-e` and every `exec` into
that container reads the shifted clock.

## Prove nothing else moved

The claim is that the fake is per-process. Check both ways. First, the host clock -- run `date` on
the sandbox itself, outside any container, and it is the real present:

```console runnable
$ date
Sat Nov 14 10:42:07 UTC 2026
```

Then a second container, from the same image, started without any `FAKETIME`:

```console runnable
$ docker run --rm faketime-node date
Sat Nov 14 10:42:08 UTC 2026
```

Both read the true time, at the same moment node-a's wrapped `date` was reading 2032. There is no
global clock that libfaketime reached; there is one kernel clock, untouched, and a shim that adjusted
one process's view of it on the way out. That is exactly the isolation a real cluster of separate
machines would give you for free, reconstructed on one box with a preloaded library.

## Capture it as evidence

The faked time is a transient thing -- it exists only for the life of the process you preloaded into
-- so the way you prove it in a graded lab is the evidence contract from the previous module: record
what the process saw to `/tmp/evidence.jsonl` with `cap`, then assert the invariant against the
record. The task does precisely that: it captures the year a preloaded process reported, asserts it
was the faked year, and separately confirms the container's unfaked clock still agrees with the host's
-- the proof that the kernel clock never moved.

```console runnable
$ docker rm -f node-a
node-a
```

```task
id: faketime-one-process
title: "Shift one clock, leave the rest"
goal: |
  The setup has built the `faketime-node` image and started a container `node-a` from it. The image
  carries libfaketime and the `faketime` wrapper.

  Shift the clock one process in `node-a` sees to the year 2032, and prove the shift is local.

  1. Run a command in `node-a`, under `faketime`, whose clock is pinned to `2032-06-01 00:00:00`, and
     read the year it reports (`date +%Y` gives you just the year). Capture it as the event
     `clock_faked` with field `year` set to what that process saw.
  2. Do not change anything about the container's real clock.

  The year a preloaded process sees is transient, so capture it with `cap` rather than leaving the
  check to re-run the faked command.
hints:
  - "`faketime '2032-06-01 00:00:00' date +%Y` prints 2032 for that one process; capture it with `Y=$(docker exec node-a faketime '2032-06-01 00:00:00' date +%Y)` then `cap clock_faked year=$Y`."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
  - "You do not need to touch node-a's real clock for the second check -- it was never moved, so the container and the host already agree."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f node-a >/dev/null 2>&1
  printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node - >/dev/null
  docker run -d --name node-a faketime-node sleep infinity >/dev/null
  wait-for "docker exec node-a true" --timeout 30
checks:
  - name: "a preloaded process reported the faked year 2032"
    run: assert-evidence clock_faked --where year=2032 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the container's real clock never moved -- it still matches the host"
    run: test "$(docker exec node-a date +%Y)" = "$(date +%Y)" && echo CONFIRMED
    expect: CONFIRMED
solution: |
  Y=$(docker exec node-a faketime '2032-06-01 00:00:00' date +%Y)
  cap clock_faked year=$Y
```

A clock you can move for one process, and only that process, is the instrument the rest of this part
stands on. The next lesson uses it in anger: two containers set to disagree about the time, so a
"latest wins" merge picks the wrong write, and one container frozen mid-flight so it wakes up to find
its lease long gone.

```quiz
id: ft-why-not-set
question: "Why does this course fake a container's clock with libfaketime instead of just setting the clock inside the container?"
options:
  - text: "A container has no clock of its own -- it reads the host's single kernel clock, so setting it would move time for the host and every other container at once"
    correct: true
  - text: "Setting a container's clock is slower than preloading a library, so libfaketime is a performance optimisation"
    correct: false
  - text: "libfaketime can only move time forward, and setting the clock can move it backward, which the labs need"
    correct: false
  - text: "Docker forbids reading the clock from inside a container, so an external library is required"
    correct: false
explain: "There is one kernel on the box and one CLOCK_REALTIME in it, shared by the host and every container. 'Set the clock in node-b' is really 'set the one kernel clock', which moves time everywhere -- wrong for an experiment that needs just one node skewed, and dangerous for a shared sandbox. libfaketime sidesteps this by never writing the clock: it intercepts one process's time calls and adds an offset on the way back, so the fake is confined to that process."
```

```quiz
id: ft-ld-preload
question: "What does LD_PRELOAD do that makes libfaketime work, and how wide is its effect?"
options:
  - text: "It inserts libfaketime ahead of glibc for one process, so that process's time calls reach the shim first; a process started without the preload is unaffected"
    correct: true
  - text: "It replaces glibc system-wide, so every process on the host picks up the faked time until it is unset"
    correct: false
  - text: "It patches the kernel's clock_gettime syscall, affecting every container that shares the kernel"
    correct: false
  - text: "It schedules the process on a separate CPU with its own timer, giving it an independent clock"
    correct: false
explain: "LD_PRELOAD is a per-process linker setting: the libraries it names are searched before the normal ones, but only for the process that was launched with that environment. libfaketime defines clock_gettime and gettimeofday, so a preloaded process reaches those first and gets the offset applied. Nothing in the kernel is changed, and any process -- even a sibling in the same container -- that was started without the preload reads the true time."
```

```quiz
id: ft-faketime-env
question: "The faketime wrapper is a convenience. What two things does it set under the hood?"
options:
  - text: "LD_PRELOAD, pointing at libfaketime.so, and FAKETIME, carrying the offset (a signed relative shift, or an absolute time with a leading @)"
    correct: true
  - text: "The TZ timezone variable and the system locale, which together move the displayed time"
    correct: false
  - text: "A kernel boot parameter and a cgroup limit that together virtualise the clock"
    correct: false
  - text: "CLOCK_MONOTONIC and CLOCK_BOOTTIME offsets via a time namespace"
    correct: false
explain: "faketime sets LD_PRELOAD so the shim is loaded, and FAKETIME so the shim knows how far to shift. FAKETIME takes a relative offset like '+2 hours' or '-1 day', or an absolute instant like '@2032-06-01 00:00:00'. Because both are just environment variables, you can set them with docker run -e to skew every process in a container, which is how a persistently skewed node is built. TZ only changes display, and a time namespace does not cover CLOCK_REALTIME, so neither would do this job."
```
