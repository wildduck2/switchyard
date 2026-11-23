---
id: time
title: Time
summary: "Read wall time with timespec_get, measure a duration with a monotonic clock that never jumps, and format an instant with gmtime_r and strftime."
minutes: 16
objectives:
  - Read the current wall time and break it into fields with gmtime_r
  - Measure an elapsed duration with a monotonic clock, and say why wall time is wrong for it
  - Format a time_t into text with strftime, and compute a difference with difftime
sources:
  - title: "cppreference: timespec_get"
    url: https://en.cppreference.com/w/c/chrono/timespec_get
  - title: "cppreference: strftime"
    url: https://en.cppreference.com/w/c/chrono/strftime
  - title: "N3220 (C23 working draft): 7.29 Date and time <time.h>"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "cppreference: gmtime"
    url: https://en.cppreference.com/w/c/chrono/gmtime
    kind: reference
    note: The calendar breakdown functions, including the reentrant gmtime_r and localtime_r added in C23.
  - title: "man7: clock_gettime(2)"
    url: https://man7.org/linux/man-pages/man2/clock_gettime.2.html
    kind: reference
    note: The POSIX clocks behind the C bases, with the full list of what each clock measures.
---

Two questions about time look the same and are not. "What time is it?" wants the wall
clock, the calendar time a person reads. "How long did that take?" wants a stopwatch, a count
that only ever goes up. C gives you both through `<time.h>`, and using one for the other is a
classic bug. Wall clocks are adjusted by the operating system and by network time sync, so
they can jump forward, stand still or even run backward, and a duration measured against one
can come out negative. This lesson keeps the two apart.

## Wall time, and breaking it into fields

The portable, standard way to read the current time is `timespec_get`, which fills a
`struct timespec`, a `time_t` count of seconds plus nanoseconds, from a named clock base.
`TIME_UTC` is the wall clock, counting seconds since the *epoch*, 1970-01-01 00:00:00 UTC. A
raw second count is hard to read, so `gmtime_r` breaks a `time_t` into a `struct tm` of
calendar fields such as year, month, day and hour, in UTC, and `strftime` turns that struct
into formatted text. `fmt.c` formats a fixed instant, so its output never changes:

```c
#include <stdio.h>
#include <time.h>

int main(void) {
    time_t t = 1700000000;                 /* a fixed instant, for reproducible output */
    struct tm utc;
    gmtime_r(&t, &utc);                     /* break it into fields, in UTC */

    char buf[64];
    strftime(buf, sizeof buf, "%Y-%m-%d %H:%M:%S UTC", &utc);
    printf("%s\n", buf);
    strftime(buf, sizeof buf, "%A, day %j of %Y", &utc);
    printf("%s\n", buf);

    time_t later = t + 90 * 60;             /* 90 minutes on */
    printf("difftime = %.0f s\n", difftime(later, t));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra fmt.c -o fmt
$ ./fmt
2023-11-14 22:13:20 UTC
Tuesday, day 318 of 2023
difftime = 5400 s
```

`strftime` writes into a buffer you own and returns how many characters it wrote, or 0 if
the buffer was too small, so you size the buffer and never risk an overrun. The format codes
are a small language. `%Y` is the four-digit year, `%m` and `%d` the month and day,
`%H:%M:%S` the time, `%A` the weekday name and `%j` the day of the year. The last line uses
`difftime`, which returns the number of seconds between two `time_t` values as a `double`,
and 90 minutes is 5400 seconds. Use `difftime` instead of subtracting, because the standard
leaves `time_t`'s range and encoding to the implementation, and `difftime` does the
subtraction correctly for the platform.

`gmtime_r` works in UTC. Its sibling `localtime_r` applies the machine's time zone, so its
output depends on where the program runs. `gmtime_r` is what you want for logs and anything
that must read the same everywhere.

## A monotonic clock for durations

To time how long a piece of work takes, do not touch the wall clock. Read a *monotonic*
clock, one defined never to go backward, before and after, and subtract. C23 adds
`TIME_MONOTONIC` as a base for `timespec_get`. It is optional, so `timespec_get` returns 0 if
the platform lacks it. glibc has supported it since version 2.36. `mono.c` times a busy loop
with it:

```c
#include <stdio.h>
#include <time.h>

static double elapsed(struct timespec a, struct timespec b) {
    return (b.tv_sec - a.tv_sec) + (b.tv_nsec - a.tv_nsec) / 1e9;
}

int main(void) {
    struct timespec w, m0, m1;
    timespec_get(&w, TIME_UTC);                 /* wall clock: can jump */
    if (!timespec_get(&m0, TIME_MONOTONIC))     /* monotonic base, C23 and optional */
        return puts("no monotonic clock"), 1;

    volatile long sink = 0;
    for (long i = 0; i < 200000000L; i++) sink += i;

    timespec_get(&m1, TIME_MONOTONIC);
    printf("wall seconds since the epoch: %ld\n", (long)w.tv_sec);
    printf("work took about %.2f s (monotonic)\n", elapsed(m0, m1));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra mono.c -o mono
$ ./mono
wall seconds since the epoch: 1795272090
work took about 0.50 s (monotonic)
```

The wall value is a large epoch count, and the monotonic difference is a small, meaningful
duration. The `volatile` on `sink` forces every addition to really happen, so the compiler
cannot delete the loop. The exact `0.50 s` varies from run to run and machine to machine, and
three runs on a busy machine gave 0.50, 0.80 and 0.84, but a monotonic clock guarantees the
second sample is never less than the first. If you had timed this with `TIME_UTC` and the
system clock had been stepped back during the loop, by a time sync correcting drift, say, the
elapsed value could come out negative. For a timeout, a benchmark or an animation step, always
reach for the monotonic clock.

## Check yourself

```quiz
id: which-clock
question: You want to measure how long a request handler takes. Which clock base should you sample before and after?
options:
  - text: "TIME_MONOTONIC, a clock defined never to go backward."
    correct: true
    why: A monotonic clock is immune to system time adjustments, so the difference is always a valid duration.
  - text: "TIME_UTC, the wall clock."
    why: The wall clock can be stepped by time sync during the handler, giving a wrong or negative duration.
  - text: Either, because both measure elapsed time the same way.
    why: Only the monotonic clock is guaranteed not to jump. The wall clock is for calendar time, not durations.
  - text: Neither. Subtract two gmtime_r results.
    why: gmtime_r formats wall time, which has the same jump problem, and loses sub-second resolution.
explain: "Durations need a clock that cannot move backward. TIME_MONOTONIC is that clock, and TIME_UTC is for 'what time is it', not 'how long'."
```

```quiz
id: trace-strftime
question: "`time_t t = 1700000000;` goes through `gmtime_r`, then `strftime(buf, sizeof buf, \"%Y-%m-%d\", &utc);` runs with `char buf[64]`. What does buf hold?"
options:
  - text: "2023-11-14"
    correct: true
    why: 1700000000 seconds after the 1970 epoch is 2023-11-14 22:13:20 UTC, and %Y-%m-%d prints the date part.
  - text: "1700000000"
    why: strftime formats the broken-down calendar fields, not the raw second count.
  - text: "The local date, which depends on the machine's time zone."
    why: gmtime_r breaks the time down in UTC, so the result is the same on every machine.
  - text: "An empty string, because 64 bytes is too small."
    why: The output is 10 characters plus a NUL, and 64 bytes is ample, so strftime writes it fully.
explain: "gmtime_r gives UTC calendar fields and strftime formats them. %Y-%m-%d is the ISO date, independent of the local zone."
```

## Build it yourself

```task
id: format-instant
title: Format a fixed instant in UTC
goal: |
  In `~/lab/the-standard-library/stamp`, write `main.c` so it formats the fixed instant
  `time_t 1700000000` in UTC and prints exactly these two lines:

  ```
  2023-11-14 22:13:20
  Tuesday
  ```

  Use `gmtime_r` so the output is the same regardless of the machine's time zone, and
  `strftime` with `%Y-%m-%d %H:%M:%S` for the first line and `%A` for the second. The
  check runs your program with `cy-run`.
hints:
  - "`gmtime_r(&t, &utc)` fills a `struct tm` in UTC from a `time_t`."
  - "`strftime(buf, sizeof buf, \"%Y-%m-%d %H:%M:%S\", &utc)` builds the first line, and `%A` is the weekday name."
folder: /home/learner/lab/the-standard-library/stamp
setup: |
  mkdir -p /home/learner/lab/the-standard-library/stamp
  cd /home/learner/lab/the-standard-library/stamp
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      /* TODO: format time_t 1700000000 in UTC */
      printf("the time\n");
      printf("a weekday\n");
      return 0;
  }
  C
checks:
  - name: the instant prints as the UTC date and weekday
    run: cy-run /home/learner/lab/the-standard-library/stamp
    expect: |-
      2023-11-14 22:13:20
      Tuesday
solution: |
  cd /home/learner/lab/the-standard-library/stamp
  cat > main.c <<'C'
  #include <stdio.h>
  #include <time.h>

  int main(void) {
      time_t t = 1700000000;
      struct tm utc;
      gmtime_r(&t, &utc);
      char buf[64];
      strftime(buf, sizeof buf, "%Y-%m-%d %H:%M:%S", &utc);
      printf("%s\n", buf);
      strftime(buf, sizeof buf, "%A", &utc);
      printf("%s\n", buf);
      return 0;
  }
  C
  cy-build .
  ./prog
```

````mistakes
A tempting shortcut is `printf("%s", asctime(localtime(&t)))`. Two traps hide in it.
`localtime` applies the machine's time zone, so the same `time_t` prints differently on
different machines, which breaks any log meant to be compared. And `asctime` and
`localtime` return a pointer to a single shared static buffer, so a second call, even one
hidden inside another function, overwrites the first result:

```c
printf("%s %s\n", asctime(localtime(&a)), asctime(localtime(&b)));   /* one time, twice */
```

Both `asctime` calls return the same buffer, and the compiler may evaluate the arguments in
either order, so you see the same time twice, whichever call ran last. In the lab, GCC
printed `b`'s time both times. C23 also marks `asctime` and `ctime` as deprecated, though
glibc's headers do not warn about them yet. Use `gmtime_r` and `localtime_r`, which write into
a `struct tm` you provide, and format with `strftime` into your own buffer.
````
