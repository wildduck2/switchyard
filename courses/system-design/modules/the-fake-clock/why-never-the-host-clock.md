---
id: why-never-the-host-clock
title: "Why never the host clock"
summary: "The previous two lessons faked clocks per process and never touched the host. This one says why that line exists and what in the sandbox could cross it. Moving the host clock writes the one kernel CLOCK_REALTIME that every container and the host itself read, so a single date -s does not skew a node -- it lurches time for the whole box, breaking TLS validity, build timestamps, cron, log ordering and, on this sandbox, the Docker VM itself. An ordinary container cannot do it: the kernel refuses because the container lacks CAP_SYS_TIME, which you confirm safely. The capability to do real harm lives only in privileged and full-capability paths the course keeps away from the clock on purpose."
minutes: 22
objectives:
  - Explain that the host clock is the one shared kernel CLOCK_REALTIME, so moving it hits every container and the host at once
  - "Name what a sudden host-clock jump breaks: TLS validity, timestamps, schedulers and log ordering, up to the sandbox VM"
  - Show safely that an ordinary container is refused when it tries to set the clock, because it lacks CAP_SYS_TIME
  - Identify what does hold full capabilities in the sandbox, and why the course never points it at the clock
  - Contrast the per-process libfaketime approach with a real clock write, and note that a time namespace does not cover CLOCK_REALTIME
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (Ch. 8), Unreliable Clocks"
    url: https://dataintensive.net/
resources:
  - title: "capabilities(7) -- CAP_SYS_TIME"
    url: https://man7.org/linux/man-pages/man7/capabilities.7.html
    kind: reference
    note: "The capability a process needs to set the system clock; an ordinary container does not have it."
  - title: "time_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/time_namespaces.7.html
    kind: reference
    note: "The kernel can offset CLOCK_MONOTONIC and CLOCK_BOOTTIME per namespace, but not CLOCK_REALTIME -- which is why wall-clock skew is faked in user space instead."
---

You have now moved a container's clock two ways -- a one-shot fake for a single command, and a
persistent skew for a whole container -- and both times the host's own clock, and every other
container's, stayed exactly where it was. That was deliberate, and this lesson is the rule behind it,
stated plainly so that no later lab is tempted to take the shortcut: **you never move the host clock.**

The reason is the same shared-kernel fact this part opened with, pointed at time. There is one kernel
on the box, and it keeps one wall clock, `CLOCK_REALTIME`. Every container reads that clock; so does
the host; so does Docker itself. Faking is per-process because a fake is arithmetic in one process's
address space. *Setting* the clock is not per-process and cannot be made so -- `clock_settime` writes
the single kernel value, and the write is felt everywhere the next time anything asks what time it is.

```mermaid
flowchart TB
  SET["date -s 2030 calls clock_settime()"] -->|"needs CAP_SYS_TIME<br/>(privileged path only)"| K["the one kernel clock<br/>CLOCK_REALTIME"]
  K --> H["host / VM:<br/>cron, TLS checks, build times, logs"]
  K --> C1["container 1"]
  K --> C2["container 2"]
  K --> C3["every other container"]
  U["ordinary container:<br/>date -s 2030"] -->|"EPERM: no CAP_SYS_TIME"| X["refused -- nothing changes"]
```

## What a clock jump actually breaks

It is easy to underrate this because a clock jump throws no obvious error; it just quietly makes
time-dependent machinery wrong all at once. A few of the things that break the instant the wall clock
lurches:

- **TLS.** Every certificate has a "not before" and "not after". Jump the clock past a cert's expiry
  and every TLS handshake on the box starts failing as expired; jump it back before the "not before"
  and they fail as not-yet-valid. Package mirrors, registries and any HTTPS call go down together.
- **Build and cache freshness.** `make`, build caches and anything that compares file mtimes decide
  what to rebuild by timestamp. Move the clock and files look older or newer than they are, so builds
  either skip work that is stale or redo work that is fine, and caches poison.
- **Schedulers and timeouts.** cron fires on wall-clock times; a jump forward can skip jobs or run a
  day's worth at once, and timers computed against the wall clock fire early or never.
- **Log ordering and correlation.** Logs across the box are stitched together by timestamp. A jump
  makes the timeline fold over itself, so an incident becomes unreadable at exactly the moment you
  need to read it.
- **The sandbox VM.** On this machine specifically, the containers share the Docker VM's kernel, and
  moving that kernel's clock has crashed Docker before now. A full-capability path once set the date
  forward by years and left the VM in a state that had to be recovered. That is the concrete reason
  the line is drawn here and not merely as good manners.

None of these are the experiment you wanted. You wanted *one node* to disagree about the time, which
is skew, and libfaketime gives you that without touching any of the above. Moving the host clock gives
you none of the experiment and all of the damage.

## The kernel already refuses an ordinary container

You do not have to take this on trust, and checking it is completely safe, because the attempt cannot
succeed. Setting the system clock needs the `CAP_SYS_TIME` capability, and a container started the
normal way does not have it. Ask a throwaway container to jump to 2030 and the kernel says no:

```console runnable
$ docker run --rm debian:bookworm-slim date -s '2030-01-01 00:00:00'
Unable to find image 'debian:bookworm-slim' locally
bookworm-slim: Pulling from library/debian
Digest: sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc
Status: Downloaded newer image for debian:bookworm-slim
date: cannot set date: Operation not permitted
Tue Jan  1 00:00:00 UTC 2030
```

That prints a permission error (`cannot set date: Operation not permitted`) and changes nothing. The
host clock is still now:

```console runnable
$ date
Sat Nov 14 10:42:35 UTC 2026
```

This refusal is the same wall between a container and the kernel you met with namespaces, applied to
time: a container can *read* the kernel clock freely but cannot *write* it, because writing it would
reach outside the container by definition. That is why faking had to be done in user space with a
preloaded library -- it is the only clock trick a container has the right to perform.

## What holds the capability, and why it stays away from the clock

So who *can* write the clock? The capability exists, and some paths in the sandbox carry it:
`--privileged` or `--cap-add SYS_TIME` on a container, and the full-capability execution path the
sandbox uses for a few trusted operations, which is not bounded the way an ordinary container is. The
point of this lesson is not how to find that power but that the course deliberately never points it at
the clock. A lab that genuinely needs elevated privileges for something else still does not run
`date -s`, because the blast radius is the whole shared box, not the one node under test. When you see
a lesson reach for `--cap-add`, it will be for a network capability like `NET_ADMIN` so `tc` can shape
one link -- scoped to that container's own traffic -- never for time.

There is one more thing worth knowing, because it is the question a careful reader asks next. Linux
*does* have a per-namespace clock feature -- a **time namespace** -- so could you not give a container
its own kernel clock and avoid libfaketime entirely? No, and the reason is precise: a time namespace
can offset `CLOCK_MONOTONIC` and `CLOCK_BOOTTIME`, the clocks used for measuring elapsed time and
uptime, but it deliberately does **not** virtualise `CLOCK_REALTIME`, the wall clock. Wall-clock skew
-- the thing that breaks last-write-wins -- is exactly what a time namespace refuses to fake. So even
with the kernel's own clock-isolation feature, user-space `libfaketime` remains the tool for the job
this course needs.

```command
id: prove-clock-walled-off
question: "Show that an ordinary container is walled off from the kernel clock. Run a throwaway debian:bookworm-slim container that tries to set the date to the first of January 2030, and watch the kernel refuse it -- it lacks CAP_SYS_TIME, so nothing on the host changes. Use the --rm flag so the container is removed afterwards."
accept:
  - docker run --rm debian:bookworm-slim date -s '2030-01-01 00:00:00'
  - docker run --rm debian:bookworm-slim date -s "2030-01-01 00:00:00"
  - docker run --rm debian:bookworm-slim date -s '2030-01-01'
pattern: '^docker run --rm \S+ date -s .+$'
placeholder: docker run --rm debian:bookworm-slim date -s …
```

The clock is a dial for one node at a time, built out of a preloaded library and a frozen cgroup,
never out of the kernel's real clock. That keeps the chaos aimed at the node under test and the rest
of the box -- and the shared VM it runs on -- out of the blast radius. That finishes the sandbox-tools
part: you can start nodes, shape and cut their network, wait on readiness, capture transient evidence,
and now move a clock safely. Everything after this is real systems and real mechanisms, measured with
exactly these instruments.

```quiz
id: wh-one-clock
question: "Why does setting the host clock, unlike libfaketime, affect every container on the box?"
options:
  - text: "There is one kernel keeping one CLOCK_REALTIME that all containers and the host read; setting it writes that single value, while libfaketime only adjusts one process's view on the way out"
    correct: true
  - text: "Docker replicates the host clock into every container, so a change propagates to all of them"
    correct: false
  - text: "Containers poll the host clock once a second, so they pick up a change on the next poll"
    correct: false
  - text: "Setting the clock restarts the Docker daemon, which resets every container's clock with it"
    correct: false
explain: "A container does not have its own kernel clock; it reads the host kernel's single CLOCK_REALTIME, as does the host and Docker itself. clock_settime writes that one value, so the change is visible everywhere the next time anything reads the time -- it is not propagation or polling, it is one shared number. libfaketime never writes it: it intercepts one process's time calls and adds an offset, which is why its effect is confined to that process."
```

```quiz
id: wh-refused
question: "You run `docker run --rm debian date -s '2030-01-01'` in an ordinary container. What happens?"
options:
  - text: "The kernel refuses with a permission error because the container lacks CAP_SYS_TIME; the host clock is unchanged"
    correct: true
  - text: "The container's clock jumps to 2030 but the host's stays correct, because the container has its own clock"
    correct: false
  - text: "Both the container and the host jump to 2030, corrupting time across the box"
    correct: false
  - text: "The command is silently ignored and returns success without doing anything"
    correct: false
explain: "Setting the system clock requires CAP_SYS_TIME, and a container started the normal way does not hold it, so clock_settime returns EPERM and date prints 'cannot set date: Operation not permitted'. Nothing changes -- which is exactly why the check is safe to run. A container can read the kernel clock but not write it, because writing it would reach outside the container; that wall is the reason skew has to be faked in user space."
```

```quiz
id: wh-time-namespace
question: "Linux has a time namespace that gives a container its own clock offsets. Why does this course still use libfaketime for clock skew?"
options:
  - text: "A time namespace offsets CLOCK_MONOTONIC and CLOCK_BOOTTIME but deliberately does not virtualise CLOCK_REALTIME, so it cannot fake wall-clock skew -- which is the thing that breaks timestamp ordering"
    correct: true
  - text: "Time namespaces are not available in Docker, so there is no way to use them"
    correct: false
  - text: "libfaketime is faster than a time namespace, so it is preferred for performance"
    correct: false
  - text: "A time namespace affects the host clock too, so it is just as dangerous as date -s"
    correct: false
explain: "The time namespace was added for checkpoint/restore of monotonic and boot clocks, and by design it leaves CLOCK_REALTIME alone -- the wall clock stays shared. Last-write-wins, lease expiry by wall time and cross-node timestamp ordering all turn on CLOCK_REALTIME, so the one clock a time namespace will not fake is precisely the one these labs need to skew. libfaketime, intercepting the realtime calls in user space, is the tool that reaches it without writing the kernel."
```
