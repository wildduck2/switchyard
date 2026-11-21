---
id: aof
title: "The append-only file"
summary: "Log every write command to a file as it happens, and replay the log on startup, so the server loses nothing between snapshots instead of everything since the last one."
minutes: 22
objectives:
  - "Append each write command to a log, in the same RESP a client sent"
  - "Replay the log on startup by feeding it back through the command dispatcher"
  - "Stop a replay cleanly at a torn tail left by a crash mid-write"
sources:
  - title: "Redis persistence: AOF"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/
  - title: "write(2)"
    url: https://man7.org/linux/man-pages/man2/write.2.html
  - title: "open(2)"
    url: https://man7.org/linux/man-pages/man2/open.2.html
resources:
  - title: "Redis AOF file format"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/#append-only-file
    kind: reference
    note: "The log-of-commands idea, stored as the same protocol the client speaks."
---

A snapshot captures the dataset at a moment, and everything written after it, before the next
snapshot, is lost on a crash. The *append-only file*, or AOF, closes that gap. Instead of saving
state, it logs every change. Each write command is appended to a file the instant it runs, as a
RESP array of the arguments the client sent. On startup, the server replays the log, running every
command again, and arrives at the same state. The snapshot is a photograph, and the AOF is the
diary.

## The log is the commands

You already have a parser that turns RESP bytes into commands, and a dispatcher that runs them. So
the log format is RESP, and replay is feeding the file back through the parser and dispatcher,
with no separate format and no separate loader. Appending is encoding the parsed command again
and writing it. The start of `aof_feed` in the finished `aof.c`:

```c
bool aof_feed(aof *a, command *cmd) {
    buffer b = {0};
    char hdr[32];
    int h = snprintf(hdr, sizeof hdr, "*%d\r\n", cmd->argc);
    buf_append(&b, hdr, (size_t)h);
    for (int i = 0; i < cmd->argc; i++) {
        h = snprintf(hdr, sizeof hdr, "$%zu\r\n", cmd->argl[i]);
        buf_append(&b, hdr, (size_t)h);
        buf_append(&b, cmd->argv[i], cmd->argl[i]);
        buf_append(&b, "\r\n", 2);
    }
    /* write the whole frame, handling a short write */
    ...
}
```

Only write commands go in the log. A `GET` changes nothing, so logging it would bloat the file for
no gain. The command table already marks which commands are writes, and the event loop feeds the
AOF only when a command set `is_write`. The file ends up a clean record of everything that changed
the data. With the task below finished, start the server with a log file and make some changes:

```console
$ ./prog 7709 --aof app.aof &
[1] 95007
listening on 127.0.0.1:7709
$ redis-cli -p 7709 set user:1 alice
OK
$ redis-cli -p 7709 incr counter
(integer) 1
$ redis-cli -p 7709 incr counter
(integer) 2
$ redis-cli -p 7709 get counter
"2"
$ redis-cli -p 7709 rpush log boot ready
(integer) 2
$ cat -v app.aof
*3^M
$3^M
set^M
$6^M
user:1^M
$5^M
alice^M
*2^M
$4^M
incr^M
$7^M
counter^M
…
*4^M
$5^M
rpush^M
$3^M
log^M
$4^M
boot^M
$5^M
ready^M
```

`cat -v` shows the control characters, and those `^M` are the carriage returns of CRLF. The cut
lines are the second `incr counter`, the same five lines again. The log holds every write
verbatim, as the client sent it, down to the lowercase `set`, and nothing about the `GET` in
between.

## Replay rebuilds the state

On startup, if an AOF is configured, the server reads it and runs each command against a fresh
keyspace before accepting any client. Replay reuses the dispatcher through a small shim, `apply`,
that dispatches a command with a throwaway client whose reply is discarded. The loop in
`aof_replay` parses a frame, applies it, frees the command, and advances:

```c
while (off < b.len) {
    command cmd;
    long used = resp_parse(b.data + off, b.len - off, &cmd);
    if (used <= 0) break;            /* a torn tail from a crash mid-write: stop here */
    if (cmd.argc > 0) { apply(d, &cmd); applied++; }
    command_free(&cmd);
    off += (size_t)used;
}
```

The `used <= 0` stop is the robustness that matters. A crash can leave the last command
half-written, a torn tail of bytes that is not a whole frame. The parser returns `0` for that
incomplete frame, and replay stops, keeping every complete command before it. You lose at most the
one command that was being written when the machine died, and the rest of the log survives.
Restart, and the data is back:

```console
$ kill %1
[1]  + 95007 terminated  ./prog 7709 --aof app.aof
$ ./prog 7709 --aof app.aof &
[1] 95144
listening on 127.0.0.1:7709
$ redis-cli -p 7709 get user:1
"alice"
$ redis-cli -p 7709 get counter
"2"
$ redis-cli -p 7709 lrange log 0 -1
1) "boot"
2) "ready"
$ kill %1
[1]  + 95144 terminated  ./prog 7709 --aof app.aof
```

Nothing was snapshotted, and the state was rebuilt entirely from the log of commands.

```quiz
id: aof-format-reuse
question: "Why is the append-only file stored as the same RESP the client sends, rather than a custom binary format?"
options:
  - text: "The server already has a parser and a dispatcher for RESP, so logging is re-encoding a command and replay is feeding the file back through them, with no new format or loader."
    correct: true
    why: "Reusing the wire protocol means replay is just the normal command path, which is simpler and already tested."
  - text: "RESP is more compact than a binary format for this data."
    why: "RESP is not especially compact. It is chosen because the parser and dispatcher already handle it, not for size."
  - text: "A custom format could not represent all the commands."
    why: "A custom format could represent them. RESP is used because it reuses machinery the server already has."
  - text: "The client requires the AOF to be in RESP."
    why: "The client never reads the AOF, the server does. RESP is chosen to reuse the existing parse-and-dispatch path."
explain: "The AOF is a log of commands, and the server already turns RESP into commands and runs them. Storing the log as RESP makes replay the ordinary command path, parse and dispatch, with no second format and no second code path to keep correct."
```

```quiz
id: aof-torn-tail
question: "A crash leaves the final command in the AOF half-written. On the next startup, how should replay handle that torn tail?"
options:
  - text: "The parser returns 0 for the incomplete frame and replay stops, keeping every complete command before it."
    correct: true
    why: "A torn tail is an incomplete frame, and the parser's 0 return means stop, so only the one interrupted command is lost."
  - text: "Replay should discard the whole file, since it is corrupt."
    why: "Only the last frame is torn, and discarding the whole log would lose every change, the opposite of what the AOF is for."
  - text: "Replay should treat the partial bytes as a command with missing arguments."
    why: "Running a half-parsed command would corrupt the state, so the parser returns 0 and replay stops instead."
  - text: "Replay should pad the tail to a complete frame and run it."
    why: "Inventing the missing bytes fabricates a command the client never sent. The safe choice is to stop at the incomplete frame."
explain: "A crash mid-write leaves an incomplete final frame. resp_parse returns 0 for it, and replay stops there, so the server loses at most the one command that was being written."
```

```task
id: build-aof
title: Implement the append-only file
goal: |
  In `~/lab/project-server/server`, `aof.c` is a stub that pretends to log but keeps nothing. The
  event loop already calls `aof_feed` for write commands and `aof_replay` on startup. Implement:

  - `aof_open`, which opens the file for append, creating it if missing
  - `aof_feed`, which encodes the command as a RESP array of bulk strings and appends it, handling
    a short write
  - `aof_replay`, which reads the whole file, parses and dispatches each complete frame through
    `apply`, frees each command, stops at an incomplete tail, and returns the number of commands
    applied

  The server is started with `--aof FILE`. The checks write data, restart, and confirm the log
  replayed, then replay a log with a torn tail under the sanitizers.
hints:
  - "`open(path, O_WRONLY | O_CREAT | O_APPEND, 0644)` appends and creates, so keep the fd."
  - "`aof_replay` stops when `resp_parse` returns 0 for an incomplete frame or -1 for a bad one, keeping the parsed prefix."
  - "`command_free` each replayed command, or the replay leaks every argument it parsed."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/aof.sh
  prepare_aof
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: writes are logged and replayed on restart
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      rm -f /tmp/aof9.aof
      "$D/prog" 7709 --aof /tmp/aof9.aof >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7709 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7709 set user:1 alice >/dev/null
      redis-cli -p 7709 incr counter >/dev/null
      redis-cli -p 7709 incr counter >/dev/null
      redis-cli -p 7709 rpush log boot ready >/dev/null
      redis-cli -p 7709 get counter >/dev/null
      kill $p 2>/dev/null; wait 2>/dev/null
      "$D/prog" 7709 --aof /tmp/aof9.aof >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7709 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7709 get user:1
      redis-cli -p 7709 get counter
      redis-cli -p 7709 lrange log 0 -1
      kill $p 2>/dev/null
      rm -f /tmp/aof9.aof
    expect: |
      alice
      2
      boot
      ready
  - name: replay stops at a torn tail and frees every command
    run: |
      cy-test /home/learner/lab/project-server/server <<'T'
      #include <cy/assert.h>
      #include "server.h"
      #include <stdio.h>
      static void apply_one(db *d, command *cmd) {
          client cl = {0};
          long long dirty = 0;
          client_ctx ctx = { .cmd = cmd, .self = &cl, .d = d, .dirty = &dirty };
          command_dispatch(&ctx);
          buf_free(&cl.out);
      }
      CY_TEST(replay_stops_at_a_torn_tail_and_frees_every_command) {
          const char *path = "/tmp/cy-aof-test.aof";
          FILE *f = fopen(path, "wb");
          fputs("*3\r\n$3\r\nset\r\n$6\r\nuser:1\r\n$5\r\nalice\r\n"
                "*2\r\n$4\r\nincr\r\n$7\r\ncounter\r\n"
                "*2\r\n$4\r\nincr\r\n$7\r\ncoun", f);       /* the last frame is torn */
          fclose(f);
          db *d = db_new();
          CY_ASSERT_EQ(aof_replay(d, path, apply_one), 2L);
          robj *o = db_lookup(d, "counter", 7);
          CY_ASSERT(o && o->type == OBJ_STRING);
          CY_ASSERT_EQ(o->str.len, (size_t)1);
          CY_ASSERT(o->str.buf[0] == '1');
          db_free(d);
          remove(path);
      }
      T
    expect: ok
solution: |
  @include shared/aof.sh
  solve_aof
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
Replay parses a command for every frame in the log, and each command owns the arguments it parsed.
Apply the command but forget to `command_free` it, and every argument of every logged command
leaks. A server that replays a large AOF on each restart holds all of that memory for good. The
task's last check replays a three-frame log whose last frame is torn:

```console
$ cy-test . <<'T'
#include <cy/assert.h>
#include "server.h"
#include <stdio.h>
static void apply_one(db *d, command *cmd) {
    client cl = {0};
    long long dirty = 0;
    client_ctx ctx = { .cmd = cmd, .self = &cl, .d = d, .dirty = &dirty };
    command_dispatch(&ctx);
    buf_free(&cl.out);
}
CY_TEST(replay_stops_at_a_torn_tail_and_frees_every_command) {
    const char *path = "/tmp/cy-aof-test.aof";
    FILE *f = fopen(path, "wb");
    fputs("*3\r\n$3\r\nset\r\n$6\r\nuser:1\r\n$5\r\nalice\r\n"
          "*2\r\n$4\r\nincr\r\n$7\r\ncounter\r\n"
          "*2\r\n$4\r\nincr\r\n$7\r\ncoun", f);       /* the last frame is torn */
    fclose(f);
    db *d = db_new();
    CY_ASSERT_EQ(aof_replay(d, path, apply_one), 2L);
    robj *o = db_lookup(d, "counter", 7);
    CY_ASSERT(o && o->type == OBJ_STRING);
    CY_ASSERT_EQ(o->str.len, (size_t)1);
    CY_ASSERT(o->str.buf[0] == '1');
    db_free(d);
    remove(path);
}
T
==94178==ERROR: LeakSanitizer: detected memory leaks
SUMMARY: AddressSanitizer: 110 byte(s) leaked in 9 allocation(s).
```

The two complete commands leak five argument strings, 30 bytes with their NULs, and for each
command an `argv` array and an `argl` array of 8-byte slots, 80 bytes, which makes 110 in 9
allocations. The torn third frame leaks nothing, because the parser frees a half-built command
itself before it returns `0`.

The replayed command is yours to free, exactly like the ones the event loop parses from a live
socket: dispatch it, then `command_free`. The symmetry is the point. Replay is the ordinary command
path pointed at a file instead of a socket, so it has the ordinary command path's duty to clean up.
````
