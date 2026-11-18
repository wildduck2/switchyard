---
id: wall-vs-monotonic
title: "Wall vs monotonic clocks"
summary: "Every machine has two clocks, and confusing them is one of the most common bugs in time-handling code. The wall clock answers what time is it, and it is allowed to jump -- forwards or backwards -- whenever something corrects it, which means it is the wrong tool for measuring how long something took. The monotonic clock answers how much time has passed since some arbitrary origin, never jumps, and is immune to the corrections that move the wall clock, which makes it the right tool for durations and timeouts and the wrong tool for a timestamp. This lesson reads both clocks in a container, forces the wall clock to step backwards the way an NTP correction would, and shows a wall-based stopwatch report a negative duration while a monotonic one stays sane."
minutes: 28
objectives:
  - "Distinguish the two clocks: CLOCK_REALTIME tells wall time and may jump, CLOCK_MONOTONIC counts forward from an arbitrary origin and never jumps"
  - "Name the events that move the wall clock -- an NTP step, a manual set, a leap second, a suspend and resume -- and why none of them move the monotonic clock"
  - "Choose the right clock for a job: monotonic for a duration, a timeout or a benchmark; wall for a timestamp, a log line or an expiry"
  - "Reproduce a backward wall-clock step and show a duration computed from wall timestamps go negative while the monotonic duration stays correct"
  - "Capture the two measured durations as evidence and assert the invariant that only the wall measurement broke"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (Ch. 8), Unreliable Clocks"
    url: https://dataintensive.net/
resources:
  - title: "clock_gettime(2) -- CLOCK_REALTIME and CLOCK_MONOTONIC"
    url: https://man7.org/linux/man-pages/man2/clock_gettime.2.html
    kind: reference
    note: "The two clock ids this lesson is about, and the exact wording on which one is settable and which one is not."
  - title: "libfaketime (wolfcw)"
    url: https://github.com/wolfcw/libfaketime
    kind: tool
    note: "The shim used here to force a wall-clock step; it intercepts libc time calls but not a read of /proc/uptime."
---

Every machine keeps two clocks, and they answer two different questions. One of the most durable bugs
in time-handling code is reaching for the first when the question was the second.

The **wall clock** -- `CLOCK_REALTIME` on Linux, what `date` and `System.currentTimeMillis` and
`time.time()` return -- answers *what time is it right now?* It is measured as seconds since the Unix
epoch, it is what you write into a log line or a `created_at` column, and it is the clock a human
means by "the time". Its defining property, and its hazard, is that it can be **corrected**. If it has
drifted ahead of true time, something is allowed to drag it back; if it is behind, something is
allowed to push it forward. It can jump, and it can jump *backwards*.

The **monotonic clock** -- `CLOCK_MONOTONIC` -- answers a different question: *how much time has passed
since some arbitrary moment?* That moment has no meaning -- on Linux it is usually boot -- so the
absolute value is useless; `cat /proc/uptime` on this box gives you a monotonic reading and the number
is just "seconds since this kernel started". What it guarantees is the thing the wall clock does not:
it only ever moves **forward**, at a steady rate, and nothing is allowed to set it, step it, or drag
it back. A correction that yanks the wall clock around leaves the monotonic clock completely alone.

```mermaid
flowchart TB
  subgraph REAL["CLOCK_REALTIME -- the wall clock"]
    R1["answers: what time is it?"]
    R2["seconds since 1970 (epoch)"]
    R3["may be stepped forward or backward<br/>by NTP, by an operator, by a leap second"]
    R4["use for: timestamps, logs, expiry, display"]
  end
  subgraph MONO["CLOCK_MONOTONIC -- the monotonic clock"]
    M1["answers: how much time has passed?"]
    M2["seconds since an arbitrary origin (boot)"]
    M3["only ever counts forward, never stepped,<br/>immune to every correction"]
    M4["use for: durations, timeouts, benchmarks, retries"]
  end
```

## What moves the wall clock

Four things step the wall clock, and all of them are routine rather than exotic. The one that bites
most often is **NTP**, the protocol that keeps a machine's clock close to true time: when it decides
the local clock is too far off to fix gently, it *steps* the clock to the correct value in one jump,
which can be backwards. An operator running `date -s` or a configuration tool does the same thing by
hand. A **leap second** inserts or (in principle) removes a second from UTC, so the wall clock can
repeat or skip a second. And a laptop or VM that is **suspended and resumed** wakes up with a wall
clock that must jump forward to catch up with how long it was asleep.

None of those four touches the monotonic clock. NTP never steps it -- the most NTP will do to the rate
of the monotonic clock is nothing at all; corrections apply to `CLOCK_REALTIME`. An operator cannot
set it. A leap second does not appear in it. A suspend freezes it along with everything else and it
resumes counting from where it stopped, which, as the process-pauses module will show, is its own kind
of trouble, but it never *jumps*. This is exactly why the two exist as separate clocks: the system
needs one number it is allowed to correct so humans see the right time, and one number it is forbidden
to correct so code can measure intervals.

## The bug: measuring a duration with the wrong clock

Here is the mistake, in the shape it almost always takes. You want to know how long an operation took,
so you record the time before and after and subtract:

```text
start = wall_clock_now()
do_the_work()
elapsed = wall_clock_now() - start
```

That looks obviously correct, and it is correct right up until an NTP step lands between the two reads.
If the clock is dragged back two seconds while `do_the_work()` runs, `elapsed` comes out roughly two
seconds *smaller* than the truth -- and for a short operation it comes out **negative**. Code that
trusted `elapsed` to be a non-negative number of seconds now has a negative timeout, a negative
latency sample that poisons a percentile, or a sleep that returns instantly. The fix is never a better
wall clock; it is to measure the duration with the monotonic clock, which cannot be stepped underneath
you:

```text
start = monotonic_now()
do_the_work()
elapsed = monotonic_now() - start   # always >= 0, whatever NTP does
```

Let's make it happen. The tool is `libfaketime` from the fake-clock module in Part 0: it intercepts a
process's libc time calls and adds an offset, so you can make one `date` read a clock that has been
stepped back an hour, standing in for an NTP correction. Crucially it intercepts the *libc* calls, so
`date` is faked but a read of `/proc/uptime` -- which the kernel serves directly -- is not. That gives
you a faked wall clock and a true monotonic clock side by side in one container.

Build the image that carries the shim (the same `faketime-node` the clock module uses) and start a
node:

```console runnable
$ printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node -
[+] Building 1.0s (6/6) FINISHED                                                                                                                                                         docker:default
 => [internal] load build definition from Dockerfile                                                                                                                                               0.0s
 => => transferring dockerfile: 170B                                                                                                                                                               0.0s
 => [internal] load metadata for docker.io/library/debian:bookworm-slim                                                                                                                            0.1s
 => [internal] load .dockerignore                                                                                                                                                                  0.0s
 => => transferring context: 2B                                                                                                                                                                    0.0s
 => [1/2] FROM docker.io/library/debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc                                                                      0.1s
 => => resolve docker.io/library/debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc                                                                      0.1s
 => CACHED [2/2] RUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*                                                                          0.0s
 => exporting to image                                                                                                                                                                             0.4s
 => => exporting layers                                                                                                                                                                            0.0s
 => => exporting manifest sha256:761536094ea6fc87b945a01b1fb1d662d009ee532b4bfca1f8873484c76a1b1e                                                                                                  0.0s
 => => exporting config sha256:c2a2f7e8c136c757b7560cbcb94d8423b04099a2035241444e4b7ced8a10015d                                                                                                    0.0s
 => => exporting attestation manifest sha256:f946e8e23490dc98698ff2e289c29d728210818c65356d855c0e23b38f010072                                                                                      0.1s
 => => exporting manifest list sha256:174a69654fa0ac894c976a77c7c1968ad4be20055d144267d4d5e0389590b327                                                                                             0.1s
 => => naming to docker.io/library/faketime-node:latest                                                                                                                                            0.0s
 => => unpacking to docker.io/library/faketime-node:latest                                                                                                                                         0.0s
$ docker run -d --name node-a faketime-node sleep infinity
f89c351c2b902a31a3dec345b55f18605139835eadcdaa83f9cd629df05acc26
```

Read both clocks with nothing faked. `date +%s` is the wall clock in seconds since the epoch; the
first field of `/proc/uptime` is the monotonic clock in seconds since boot:

```console runnable
$ docker exec node-a date +%s
1794654811
$ docker exec node-a cut -d' ' -f1 /proc/uptime
48638.85
```

Now run the stopwatch both ways across a backward step. Stamp the start on the true clock, then stamp
the end on a process whose wall clock has been dragged back one hour -- the NTP correction landing
mid-operation. The monotonic readings bracket the same interval and are never faked:

```console runnable
$ SW=$(docker exec node-a date +%s)
$ SM=$(docker exec node-a cut -d' ' -f1 /proc/uptime)
$ EW=$(docker exec node-a faketime '-1 hour' date +%s)
$ EM=$(docker exec node-a cut -d' ' -f1 /proc/uptime)
$ echo "wall elapsed: $((EW - SW))s ; monotonic elapsed: $(echo "$EM $SM" | awk '{printf "%.1f", $1-$2}')s"
wall elapsed: -3593s ; monotonic elapsed: 3.9s
```

The wall figure is about minus 3600 seconds: the stopwatch says the work finished an hour before it
started, which is nonsense a duration should never be able to produce. The monotonic figure is a
fraction of a second, the real gap between the two reads. Same interval, two clocks, one answer usable.

## When you actually want the wall clock

None of this makes the monotonic clock "the good clock". It is the right clock for *intervals* and the
wrong clock for everything else, because its origin is arbitrary and local. A monotonic reading is
meaningless as a timestamp -- "event happened at monotonic 48213.7" tells a human nothing and tells
another machine less than nothing, since that machine's monotonic origin is a different boot at a
different time. You cannot store it in a row and compare it tomorrow; a reboot resets the origin. You
cannot send it to another node and expect it to mean anything.

So the rule is about the question, not about which clock is "better":

- Measuring a duration, arming a timeout, spacing out retries, timing a benchmark, deciding whether a
  lease has *locally* elapsed -- **monotonic**. You are asking "how much time has passed", and you need
  an answer no correction can corrupt.
- Writing a log timestamp, stamping `created_at`, setting an expiry a human will read, comparing "which
  happened first" in a way anyone else can interpret -- **wall**. You are asking "what time is it", and
  you accept that the answer can be nudged by NTP, because being close to true time is the whole point.

The genuinely hard cases are the ones that need both at once -- an expiry that a human reads as a
wall-clock time but that must not be defeated by a clock step -- and distributed ordering, where even a
perfectly-behaved wall clock on each node is not enough because the nodes disagree with each other. The
last lesson of this module is about exactly that failure, and it is why last-write-wins by timestamp is
so dangerous.

## Capture the two measurements

Both durations are readings taken at an instant, so they are transient: capture each with `cap` and
assert the invariant -- the wall measurement broke, the monotonic one did not -- against the record,
never against a live re-run.

```console runnable
$ docker rm -f node-a
node-a
```

```task
id: wm-two-stopwatches
title: "Two stopwatches, one backward step"
goal: |
  The setup has built the `faketime-node` image and started a container `node-a`. The image carries
  libfaketime, so a command run under `faketime` reads a shifted wall clock, while a read of
  `/proc/uptime` always reports the true monotonic clock.

  Time one interval two ways, across a wall-clock step backwards of one hour (an NTP correction landing
  mid-operation), and show which stopwatch broke.

  1. Stamp a start reading from the wall clock with `docker exec node-a date +%s`, and a start reading
     from the monotonic clock with `docker exec node-a cut -d' ' -f1 /proc/uptime`.
  2. Take the end wall reading from a process whose clock is stepped back an hour:
     `docker exec node-a faketime '-1 hour' date +%s`. Take the end monotonic reading from
     `/proc/uptime` again (never faked).
  3. Compute each elapsed value (end minus start). Capture the event `stopwatch` with field
     `wall_negative=1` if the wall elapsed is below zero (otherwise 0), and field `mono_ok=1` if the
     monotonic elapsed is at least zero and under 60 seconds (otherwise 0).

  The readings are instants, so capture the finding rather than letting the check re-run the stopwatch.
hints:
  - "The wall elapsed is `$((EW - SW))` and will be about -3600; a shell integer comparison `[ \"$((EW - SW))\" -lt 0 ]` tests it."
  - "The monotonic readings are fractional, so compare them with awk: `awk -v a=$EM -v b=$SM 'BEGIN{d=a-b; exit !(d>=0 && d<60)}'` succeeds when the gap is sane."
  - "`cap stopwatch wall_negative=1 mono_ok=1` writes one JSON line; `assert-evidence stopwatch --where wall_negative=1` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f node-a >/dev/null 2>&1
  printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node - >/dev/null
  docker run -d --name node-a faketime-node sleep infinity >/dev/null
  wait-for "docker exec node-a true" --timeout 30
checks:
  - name: "the wall-clock stopwatch reported a negative duration"
    run: assert-evidence stopwatch --where wall_negative=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the monotonic stopwatch stayed sane across the same step"
    run: assert-evidence stopwatch --where mono_ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  SW=$(docker exec node-a date +%s)
  SM=$(docker exec node-a cut -d' ' -f1 /proc/uptime)
  EW=$(docker exec node-a faketime '-1 hour' date +%s)
  EM=$(docker exec node-a cut -d' ' -f1 /proc/uptime)
  if [ "$((EW - SW))" -lt 0 ]; then WN=1; else WN=0; fi
  if awk -v a="$EM" -v b="$SM" 'BEGIN{d=a-b; exit !(d>=0 && d<60)}'; then MO=1; else MO=0; fi
  cap stopwatch wall_negative=$WN mono_ok=$MO
  docker rm -f node-a >/dev/null 2>&1
```

Two clocks, two questions. The wall clock tells you the time and lets itself be corrected; the
monotonic clock tells you how much time has passed and refuses to be. Reach for the monotonic clock
every time the answer feeds arithmetic -- a timeout, a latency sample, a retry gap -- and reach for the
wall clock only when a human or another machine has to read the result as an actual time. The next
lesson takes the wall clock's correctability and shows the disagreement it leaves *between* machines,
which is the number that actually breaks distributed systems.

```quiz
id: wm-which-clock
question: "You are writing code that must fire a callback 30 seconds after an operation starts, and the fire must not be defeated by an NTP correction. Which clock do you read, and why?"
options:
  - text: "The monotonic clock, because it only counts forward at a steady rate and no correction can step it, so a measured elapsed of 30 seconds is always truthful"
    correct: true
  - text: "The wall clock, because 30 seconds from now is a specific wall-clock time and that is what a timeout means"
    correct: false
  - text: "Either one -- for an interval this short the difference between them is not observable"
    correct: false
  - text: "The wall clock, but read it twice and average the two readings to cancel out any NTP step"
    correct: false
explain: "A timeout is a duration -- how much time has passed since the start -- which is the monotonic clock's question. If you armed it off the wall clock and NTP stepped the clock back two seconds mid-operation, the deadline would move with it and fire late (or, on a forward step, early). The monotonic clock cannot be stepped, so elapsed = monotonic_now - monotonic_start is immune to every correction. Averaging two wall reads does nothing: the step happens between them, not within one read."
```

```quiz
id: wm-backward-step
question: "A stopwatch records the wall-clock time before and after an operation and subtracts them. During the operation, NTP steps the clock backwards by two seconds. For a 100-millisecond operation, what does the stopwatch report?"
options:
  - text: "About minus 1.9 seconds -- a negative duration, because the end timestamp is earlier than the start timestamp after the step"
    correct: true
  - text: "100 milliseconds, because the step corrects itself before the second read"
    correct: false
  - text: "2.1 seconds, because the step adds to the measured elapsed time"
    correct: false
  - text: "Exactly zero, because the stopwatch clamps negative durations to zero automatically"
    correct: false
explain: "The end timestamp is read after the clock was dragged back two seconds, so it is about 1.9 seconds earlier than the start timestamp (the real 0.1s of work minus the 2s step). Subtracting gives roughly -1.9 seconds. Nothing clamps it -- a raw subtraction of two wall-clock readings can absolutely go negative, and code that fed it into a timeout or a latency histogram is now holding a number that should have been impossible. Measuring with the monotonic clock is the only fix."
```

```quiz
id: wm-monotonic-timestamp
question: "A teammate proposes storing the monotonic clock reading in a database column so events can be ordered later, arguing it never jumps. What is wrong with this?"
options:
  - text: "The monotonic origin is arbitrary and local -- it resets on reboot and differs per machine -- so the stored number is meaningless as an absolute time and cannot be compared across reboots or between machines"
    correct: true
  - text: "Nothing is wrong; a monotonic reading is a strictly better timestamp because it never jumps backward"
    correct: false
  - text: "The monotonic clock has lower resolution than the wall clock, so the ordering would be too coarse"
    correct: false
  - text: "Databases cannot store the monotonic clock's value because it is not a Unix epoch time"
    correct: false
explain: "The monotonic clock counts from an arbitrary origin, usually boot, with no relation to calendar time and no relation to any other machine's origin. 'Monotonic 48213.7' means nothing to a human, becomes nonsense after the next reboot resets the origin, and cannot be compared to a reading from a different host at all. It is the right clock for a duration measured within one process's lifetime and the wrong clock for a timestamp. Timestamps are the wall clock's job, with all the correctability that implies."
```

```quiz
id: wm-what-moves-it
question: "Which of these moves the wall clock but leaves the monotonic clock untouched?"
options:
  - text: "An NTP step correcting a drifted clock, an operator running date -s, and a leap second -- all adjust CLOCK_REALTIME while CLOCK_MONOTONIC keeps counting forward unaffected"
    correct: true
  - text: "A reboot, because it resets both clocks to the same starting value"
    correct: false
  - text: "A CPU under heavy load, which slows the wall clock while the monotonic clock keeps true time"
    correct: false
  - text: "Nothing -- both clocks always report the same rate and the same jumps"
    correct: false
explain: "NTP steps, manual sets with date -s, and leap seconds all adjust the wall clock (CLOCK_REALTIME) because its job is to track calendar time, and none of them touch the monotonic clock, whose job is to count forward untouched. A reboot resets the monotonic origin but does not leave the wall clock alone either, so it is not the right answer. CPU load does not change either clock's rate -- both are driven from the same hardware timer. The whole reason two clocks exist is that one must be correctable and the other must not."
```

```mistakes
- mistake: "Measuring how long something took by subtracting two wall-clock timestamps"
  fix: "An NTP step or a manual clock change between the two reads makes the result wrong, and a backward step makes it negative. Measure durations, timeouts and retry gaps with the monotonic clock (CLOCK_MONOTONIC, or /proc/uptime at the shell), which cannot be stepped."
- mistake: "Storing or sending a monotonic clock reading as if it were a timestamp"
  fix: "Its origin is arbitrary and local -- it resets on reboot and differs between machines -- so the number means nothing as an absolute time and nothing to another host. Use the wall clock for anything a human or another machine must read as a time, and accept that it can be corrected."
- mistake: "Assuming the wall clock only ever moves forward"
  fix: "It is allowed to jump backward whenever it is corrected: an NTP step, an operator's date -s, a removed leap second. Any logic that assumes monotonic increase of the wall clock -- ordering by it, computing a non-negative delta from it -- can break the moment a correction lands."
- mistake: "Thinking a faster CPU or a better NTP server removes the need to pick the right clock"
  fix: "The hazard is not accuracy, it is correctability. Even a perfectly accurate wall clock is corrected sometimes, and a correction mid-measurement corrupts a duration regardless of how good the clock is. The monotonic clock is the answer because it is forbidden from being corrected, not because it is more accurate."
```
