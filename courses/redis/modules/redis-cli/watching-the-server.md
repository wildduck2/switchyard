---
id: watching-the-server
title: Watching the server
summary: "redis-cli's live views of a server: --stat for a rolling line of keys, memory, clients and requests; --latency, --latency-history and percentiles for how long a PING takes; and MONITOR for every command as it arrives. Use each one bounded, so it never takes over a terminal."
minutes: 30
objectives:
  - Read `--stat`'s columns, and bound it with `-i` and a count
  - Measure round-trip latency with `--latency`, and read min, max, avg and samples
  - Track latency over time with `--latency-history`, and ask for percentiles
  - Say what `--latency-dist` shows
  - Watch commands with `MONITOR`, bounded, and say what it costs
sources:
  - title: "Redis CLI"
    url: https://redis.io/docs/latest/develop/tools/cli/
  - title: "MONITOR"
    url: https://redis.io/docs/latest/commands/monitor/
---

## --stat

`--stat` prints a line every second (or every `-i` seconds) with the server's vital signs. It runs until you stop it with Ctrl-C, so in a script it goes through `head`, or under `timeout`:

```console runnable
$ redis-cli --stat -i 0.5 | head -4
------- data ------ --------------------- load -------------------- - child -
keys       mem      clients blocked requests            connections          
3207       6.57M    1       0       10 (+0)             2           
3207       6.55M    1       0       11 (+1)             2           
```

The columns:

- **keys**: the total in all databases.
- **mem**: `used_memory`, human-readable.
- **clients**: connected clients.
- **blocked**: clients waiting in a blocking command such as `BLPOP`.
- **requests**: total commands processed, and in brackets how many since the previous line.
- **connections**: total connections received.

A steady `requests` figure with a growing bracketed number is load; `blocked` climbing means workers are waiting for jobs; `mem` climbing with `keys` flat means values are growing.

## --latency

`--latency` sends `PING` over and over and reports how long the round trip takes, in milliseconds. At a terminal it runs until Ctrl-C. Into a pipe, it samples for one second (or `-i` seconds) and prints one line:

```console runnable
$ redis-cli --latency -i 1 | cat
0.105 0.641 0.259 90
```

Into a pipe the output is raw, four numbers with no labels: `min`, `max` and `avg` in milliseconds, then `samples`, how many PINGs it sent. At a terminal the same figures print with their names, as `min: 0.160, max: 2.710, avg: 0.317 (82 samples)`. On the same machine an average well under a millisecond is normal; across a network, the round trip of the network dominates. A `max` far above the average is a spike, and the latency module traces what causes them.

`--latency-percentiles` adds the percentiles you name:

```console runnable
$ redis-cli --latency -i 1 --latency-percentiles 50,99,99.9 | cat
0.084 0.657 0.230 89 0.214 0.449 0.657
```

The three numbers after the samples are the 50th, 99th and 99.9th percentiles, in the order asked. A percentile finer than the samples allow resolves to the maximum, which the help text warns about: run longer for a meaningful 99.9th.

## --latency-history and --latency-dist

`--latency-history` does the same in windows, by default every 15 seconds: at a terminal it keeps one line per window, so a slow minute stands out from a good one. Into a pipe it prints the window's running figures after each sample, which `head` cuts short here:

```console runnable
$ redis-cli --latency-history -i 1 | head -2
0.114 0.114 0.114 1
0.114 0.193 0.153 2
```

`--latency-dist` draws the distribution as a coloured spectrum in a 256-colour terminal, which is for watching by eye rather than for scripts.

## MONITOR

`MONITOR` streams every command the server receives, from every client, as it arrives. It never ends on its own, so here it runs for two seconds in the background. `MONITOR` answers `OK` when it starts watching, and the `until` loop waits for that before another command is sent:

```console runnable
$ timeout 2 redis-cli MONITOR > ~/lab/monitor.log &

$ until grep -q OK ~/lab/monitor.log 2>/dev/null; do sleep 0.1; done

$ redis-cli HGET user:9 name > /dev/null

$ wait

$ grep -v '^OK' ~/lab/monitor.log
1794561482.821519 [0 127.0.0.1:50730] "HGET" "user:9" "name"
```

Each line holds the time, the database and the client's address in brackets, then the command and its arguments, quoted. `MONITOR` is how you find out what an application actually sends.

It is also expensive. Every command is copied to every monitoring client, which the docs measure at up to half the server's throughput with one monitor running. Use it for seconds on a production server, never leave it running, and remember that it shows every argument, passwords and personal data included, except `AUTH`'s which it hides.

```mistakes
- **Running `--stat`, `--latency` or `MONITOR` in a script without a bound.** They run for ever. Use `| head`, `timeout`, or into a pipe where `--latency` samples once.
- **Comparing latency across machines.** The network round trip is most of it; measure from where the application runs.
- **Leaving `MONITOR` on.** It can halve throughput, and it records every argument it sees.
- **Reading `--stat`'s requests column as per second.** The number in brackets is per interval, which is per second only with the default interval.
```

## Practice

```quiz
id: watch-latency-pipe
question: What does redis-cli --latency do when its output goes into a pipe?
options:
  - It runs until Ctrl-C
  - text: It samples for one second, or -i seconds, prints one line and exits
    correct: true
  - It refuses to run
  - It prints every PING
explain: That makes it usable in scripts without a timeout.
```

```quiz
id: watch-monitor-cost
question: Why should MONITOR not be left running on a production server?
options:
  - It turns off persistence
  - text: Every command is copied to every monitor, which can cut throughput sharply, and it shows every argument
    correct: true
  - It blocks all writes
  - It needs a restart to stop
explain: Use it for seconds, to see what clients send.
```

```task
id: watch-monitor-task
title: See what a command looks like
goal: |
  Capture what `MONITOR` shows for the command `ZSCORE leaderboard:global player:7` into `~/lab/mon.log`. Run `MONITOR` for no more than three seconds, in the background, send the command while it runs, and leave the file with the monitor's output.
setup: mkdir -p /home/learner/lab
hints:
  - '`timeout 3 redis-cli MONITOR > ~/lab/mon.log &` runs it in the background for three seconds.'
  - 'Then send the command, and `wait` for the monitor to end.'
checks:
  - name: mon.log shows the ZSCORE
    run: grep -o '"ZSCORE" "leaderboard:global" "player:7"' /home/learner/lab/mon.log | head -1
    expect: '"ZSCORE" "leaderboard:global" "player:7"'
solution: |
  timeout 3 redis-cli MONITOR > ~/lab/mon.log &
  until grep -q OK ~/lab/mon.log 2>/dev/null; do sleep 0.1; done
  redis-cli ZSCORE leaderboard:global player:7
  wait
```

```task
id: watch-stat-task
title: Four lines of stats
goal: |
  Save the first four lines `redis-cli --stat` prints to `~/lab/stat.txt`, with an interval of half a second, and make sure the command ends by itself.
setup: mkdir -p /home/learner/lab
hints:
  - '`| head -4` keeps four lines, and redis-cli ends when head closes the pipe.'
checks:
  - name: stat.txt has the header and three lines of figures
    run: |
      f=/home/learner/lab/stat.txt
      [ "$(wc -l < $f)" = 4 ] && sed -n 1p $f | grep -o '^------- data' && sed -n 3p $f | awk '{print (NF > 5) ? "figures" : "short"}'
    expect: |
      ------- data
      figures
solution: |
  redis-cli --stat -i 0.5 | head -4 > ~/lab/stat.txt
  cat ~/lab/stat.txt
```
