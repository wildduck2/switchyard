---
id: capacity-planning
title: "Capacity planning"
summary: "Turning measurements into a date: fitting a trend to a series of readings with awk, predicting when a disk fills, deciding what to add before it does, telling a limit from a bottleneck, and what Nagios, Icinga, collectd, MRTG, Cacti and Prometheus each do."
minutes: 35
objectives:
  - Diagnose which resource limits a machine, from its measurements
  - Fit a trend to a series of readings, and predict growth
  - Say when a resource runs out, and how far ahead to act
  - Decide what to add, and when adding will not help
  - Say what Nagios, Icinga, collectd, MRTG, Cacti and Prometheus do
sources:
  - title: "Prometheus: Overview"
    url: https://prometheus.io/docs/introduction/overview/
  - title: "Nagios Core documentation"
    url: https://assets.nagios.com/downloads/nagioscore/docs/nagioscore/4/en/
  - title: "Icinga documentation"
    url: https://icinga.com/docs/icinga-2/latest/
  - title: "collectd: first steps"
    url: https://www.collectd.org/documentation.html
  - title: "MRTG: the Multi Router Traffic Grapher"
    url: https://oss.oetiker.ch/mrtg/
  - title: "Cacti documentation"
    url: https://docs.cacti.net/
resources:
  - title: "Google SRE Book: Practical Alerting"
    url: https://sre.google/sre-book/practical-alerting/
    kind: book
    note: "How to turn a measured series into an alert, with a prediction of when a disk fills as its worked example."
  - title: "predict_linear() in PromQL"
    url: https://prometheus.io/docs/prometheus/latest/querying/functions/#predict_linear
    kind: docs
    note: "The same least-squares line this lesson fits by hand, as one function."
---

## From now to when

The lessons so far answered "what's slow now?". This one answers the question that keeps you from being woken up: "when does it run out, and what do we do first?". There are three steps, and each can be done on paper:

1. **Diagnose**: find which resource actually limits the machine.
2. **Predict growth**: fit a line to its history.
3. Act before **resource exhaustion**: decide what to add, with enough time left to add it.

## Diagnose: which resource

Adding the wrong thing does nothing. A machine waiting on its disk doesn't get faster with more CPUs. So start from the USE table in the first lesson, and name the limit from what you measured:

| What you measured | The limit is | Adding this helps |
| --- | --- | --- |
| `r` well above CPUs, `%usr` high, one program across all cores | CPU | More cores, or a better algorithm |
| One CPU at 100%, others idle | One thread | A faster core, or changing the program. **More cores do nothing** |
| `si`/`so` steady, memory pressure high | Memory | More RAM, or smaller caches in the program |
| `%util` near 100, `aqu-sz` high, `await` rising | Disk | A faster disk, more disks, or caching |
| Interface near its speed in `sar -n DEV` | Network | A bigger link, or compression |
| Every resource has room, and it's still slow | Elsewhere | Look at locks, a remote service, or the database |

The last row matters. Applications wait on things the machine can't see, so a program stuck on a remote API shows no saturation here at all. Measure before you buy.

## A series of readings

To predict, you need history. That's what `sar` in the fifth lesson keeps, what the monitoring programs at the end of this lesson keep, and what a line from `cron` appending to a file will do just as well. A disk's use over two months, one reading a week, is a very ordinary thing to have:

```sh runnable
mkdir -p ~/lab/capacity && cd ~/lab/capacity
cat > disk.csv <<'EOD'
week,used_gb
1,412
2,421
3,428
4,441
5,447
6,459
7,466
8,478
EOD
```

```console runnable
$ cd ~/lab/capacity

$ column -s, -t disk.csv
week  used_gb
1     412
2     421
3     428
4     441
5     447
6     459
7     466
8     478
```

It's roughly going up at a steady rate. The first and last readings give a rough slope, using only `awk`:

```console runnable
$ awk -F, 'NR==2 { fw=$1; fu=$2 } NR>1 { lw=$1; lu=$2 } END { printf "%.2f GB a week\n", (lu-fu)/(lw-fw) }' disk.csv
9.43 GB a week
```

That's a fair guess, but it relies wholly on two readings: if the first or last happened to be unusual, the answer is off. A **least squares** fit uses all of them. It finds the straight line closest to all the points, and needs only these sums:

```sh runnable
cd ~/lab/capacity
cat > fit.awk <<'EOD'
BEGIN { FS = "," }
NR > 1 {
    n++
    sx += $1; sy += $2
    sxx += $1 * $1; sxy += $1 * $2
    last = $1
}
END {
    slope = (n * sxy - sx * sy) / (n * sxx - sx * sx)
    start = (sy - slope * sx) / n
    printf "slope %.2f per week\n", slope
    printf "start %.2f\n", start
    if (limit) {
        when = (limit - start) / slope
        printf "reaches %d at week %.1f, %.1f weeks after the last reading\n", limit, when, when - last
    }
}
EOD
```

```console runnable
$ cd ~/lab/capacity

$ awk -f fit.awk disk.csv
slope 9.36 per week
start 401.89

$ awk -v limit=500 -f fit.awk disk.csv
slope 9.36 per week
start 401.89
reaches 500 at week 10.5, 2.5 weeks after the last reading
```

The first answer is the line itself: start plus slope times week. The second solves that line for a disk of 500 GB, by asking at which week it gets there. That is how every "disk will be full on Tuesday" graph is made, and it's one function in Prometheus.

Nobody should plan to run a disk to exactly 100%, so plan to the point where things start to hurt. On most filesystems that is well below full: performance falls, and root's reserved blocks run out, so 85% is a common line:

```console runnable
$ cd ~/lab/capacity

$ awk -v limit=425 -f fit.awk disk.csv | tail -n 1
reaches 425 at week 2.5, -5.5 weeks after the last reading

$ awk -v limit=450 -f fit.awk disk.csv | tail -n 1
reaches 450 at week 5.1, -2.9 weeks after the last reading
```

This disk passed both lines weeks ago, so both answers are negative. That's the fit saying so, and it's correct: with 500 GB of disk and an 85% line, you're already late.

## Turning weeks into a date

`date -d` does the sum, so the answer can go in a ticket or an alert. Starting from a fixed day, so that your screen matches this one:

```console runnable
$ date -d '2026-03-02 + 3 weeks' +%F
2026-03-23

$ date -d '2026-03-02 + 21 days' '+%a %d %b %Y'
Mon 23 Mar 2026
```

## How far ahead to act

The date is when it runs out. The date to care about is earlier: **now, plus however long the fix takes**:

| The fix | Lead time |
| --- | --- |
| Clean up old files, or rotate harder | Hours |
| Grow a cloud volume, or add memory to a VM | Hours to days |
| Buy and fit a disk or RAM in a server you own | Weeks |
| Move to bigger hardware, with a migration | Months |

So a disk with ten weeks left and a six-week purchase has four weeks of comfort, not ten. Leave a margin for growth being wrong as well, which it will be.

A straight line is an assumption, so look at what the points are doing before trusting one:

| What you see | What to do |
| --- | --- |
| A straight climb | Fit a line |
| A climb that's getting steeper | A line under-predicts. Fit it to recent data only, and use the worst case |
| A sawtooth, as logs grow and rotate | Fit it to the peaks, as those are what hit the limit |
| A daily cycle | Plan for the busiest hour, as the average of a daily cycle tells you nothing about the peak |
| A sudden jump | Something changed. Ask what, before you draw any line through it |

And know what the growth is driven by, since it's usually a business number. If the disk grows with customer count, then "the marketing launch in June" belongs in the plan. Capacity planning is partly a conversation.

## Peaks

For anything that isn't storage, the limit is hit at the worst moment, not on average. A network link averaging 20% can be flat at 100% for the ten minutes after each hour. Long-term tools make this worse, because they keep averages: a point on a year-long graph might be a mean of a whole day, and any spike in it has vanished.

Before you say there's room, look at the 95th or 99th percentile, not the mean. Given a file of readings:

```sh runnable
cd ~/lab/capacity
cat > cpu.txt <<'EOD'
22
25
24
21
88
23
26
91
24
25
23
22
27
95
24
26
25
23
22
24
EOD
```

```console runnable
$ cd ~/lab/capacity

$ awk '{ s += $1 } END { printf "mean %.1f\n", s / NR }' cpu.txt
mean 34.0

$ sort -n cpu.txt | awk '{ a[NR] = $1 } END { print "p50", a[int(NR*0.50)]; print "p95", a[int(NR*0.95)]; print "max", a[NR] }'
p50 24
p95 91
max 95
```

The mean looks harmless, and the 95th percentile tells a different story. If people are complaining, they're complaining about those minutes.

## What to add

When the plan says "more", there are three shapes of more:

| Choice | Means | Costs |
| --- | --- | --- |
| **Scale up** | A bigger machine | Simple to do; has a ceiling; one machine is still one failure |
| **Scale out** | More machines, sharing the work | The program must be able to; adds load balancers and networks |
| **Do less** | Caching, compression, deleting data, a fixed query | Costs thinking, not money, and it often wins by a long way |

Check the third first. One missing database index has often saved more than a new server would. Then remember Amdahl's law: if 10% of the work can only run on one core, then no number of cores makes it more than ten times as fast. That's one more reason to look at single-CPU readings before buying more of them.

## The tools that keep the history

Nobody runs `sar` and `awk` by hand across 200 machines. These are the classic programs, and you'll meet each in the wild. What separates them is whether they **check** things (is it up, right now?), **graph** them (how has it changed?), or both:

| Program | What it does | How it gets data |
| --- | --- | --- |
| **Nagios** | Checks hosts and services, and sends alerts. Its plugin format (exit 0, 1, 2 for OK, warning, critical) is copied everywhere | Runs a plugin program per check |
| **Icinga** | Began as a fork of Nagios; same plugins, a modern interface and API, and clustering | Runs the same plugins |
| **collectd** | A small daemon that collects statistics every few seconds and sends them on. It doesn't graph or alert | Plugins inside the daemon; writes to RRD files or a network |
| **MRTG** | The original traffic grapher: draws network interface graphs from SNMP counters | Polls routers over SNMP |
| **Cacti** | A web front end for RRDtool graphs, with templates; often used for network gear | Polls over SNMP or scripts |
| **Prometheus** | Collects numbered series over HTTP, stores them, queries with PromQL, and alerts. It's the common choice today | **Pulls** a `/metrics` page from each target |

Two things worth carrying from this:

An **RRD** (round-robin database), used by MRTG, Cacti and often collectd, is a file of fixed size that keeps recent data in full and old data as averages. It never grows, which is great for a disk, and it's also how you lose the peaks.

Prometheus's model is a text page of numbers that any program can publish, and `node_exporter` publishes one for a whole Linux machine. A predicted disk-full alert is one line there, the same fit as this lesson's:

```console
predict_linear(node_filesystem_avail_bytes{mountpoint="/"}[7d], 14 * 86400) < 0
```

It reads: fit a line to a week of free space, project it 14 days ahead, and fire if that's below zero. That is a prediction you can be paged on *before* anything's wrong, which is what this whole lesson has been working towards.

## The commands

| Command | What it does |
| --- | --- |
| `column -s, -t FILE` | Lines up a CSV for reading |
| `awk -f fit.awk FILE` | The least squares fit from this lesson |
| `date -d '2026-03-02 + 3 weeks' +%F` | Date arithmetic |
| `sort -n FILE \| awk '...'` | Percentiles, from a sorted list |

```quiz
id: cap-diagnose
question: "A web app is slow. One CPU of 32 is at 100%, the rest are nearly idle, memory is fine, and disks are quiet. What would adding 32 more CPUs do?"
options:
  - "Halve the time"
  - text: "Nothing: the program can only use one core, so the fix is the program, or a faster core"
    correct: true
  - "Move work off the busy CPU"
  - "Make it slower"
explain: "This is the case the whole-machine view hides. Diagnose first, as it's a single thread that's limited, not the machine."
```

```quiz
id: cap-predict
question: "A disk grows 10 GB a week. It holds 400 GB of 500, and you want to act before it reaches 450. Buying a new one takes three weeks. How long do you have before you must order?"
options:
  - "10 weeks"
  - "5 weeks"
  - text: "2 weeks: 50 GB to go at 10 a week is 5 weeks, less 3 for delivery"
    correct: true
  - "No time at all"
explain: "It's the lead time subtracted from the time left, and that is the date that matters."
```

```quiz
id: cap-exhaust
question: "Why is it wrong to plan for a filesystem to reach exactly 100%?"
options:
  - "`df` can't show 100%"
  - text: "Things degrade before then: performance falls as free space fragments, and a full disk breaks logging, databases and even logins"
    correct: true
  - "Filesystems refuse to go past 90%"
  - "Disks wear out at 100%"
explain: "Resource exhaustion breaks things that have nothing to do with what filled it. Pick a lower line and plan to that."
```

```quiz
id: cap-peak
question: "A link averages 15% over the year, on a graph of daily points. Users say it's slow every day at 9:00. Who's right?"
options:
  - "The graph: 15% is plenty of room"
  - text: "The users, probably: an average over a day hides a peak, so look at short-interval readings at 9:00, or the 95th percentile"
    correct: true
  - "Neither: links don't slow down"
  - "The graph, once it's been rotated"
explain: "Long-term stores keep averages, and a peak of ten minutes vanishes in a day's mean."
```

```quiz
id: cap-tool
question: "Which program pulls a `/metrics` page over HTTP from each target?"
options:
  - "Nagios"
  - "MRTG"
  - "collectd"
  - text: "Prometheus"
    correct: true
explain: "Prometheus pulls and stores series. Nagios runs check plugins, MRTG polls SNMP, and collectd pushes from a daemon."
```

```quiz
id: cap-rrd
question: "What's the trade-off of a round-robin database, the file behind MRTG and Cacti?"
options:
  - text: "It never grows, because old data is kept as averages, so it loses the detail of old peaks"
    correct: true
  - "It's fast to write and can't be read"
  - "It can only hold one week"
  - "It needs a database server"
explain: "Fixed size is the point, and averaging is how it gets it."
```

```mistakes
- **Buying before diagnosing.** More CPUs do nothing for a program waiting on a disk, or for one that can only use one core.
- **Drawing a line through two points.** Fit all of them, as one odd reading moves a two-point slope a lot.
- **Predicting from the wrong points.** A sawtooth of logs reaches the limit at its peak, so fit the peaks.
- **Planning to 100%.** Things break well before full. Choose a line, like 85%, and plan to that.
- **Forgetting the lead time.** The date that matters is when you must start, not when it runs out.
- **Reading a year-long graph for peaks.** Those points are averages. A spike has been averaged away.
- **Treating the line as a fact.** Growth follows the business. Ask what's coming.
```

## Practice

Two tasks: a script that makes the prediction for any series, and a diagnosis from a set of readings.

```task
id: cap-forecast
title: Predict when a disk fills
goal: |
  Write a script, `/home/learner/forecast.sh`, taking a CSV of `week,used_gb` with a header line, and a limit in GB:

  ```
  sh /home/learner/forecast.sh disk.csv 500
  ```

  It prints how many weeks after the last reading the least squares line reaches the limit, with one digit after the point, and nothing else. `/home/learner/disk.csv` is a series to try it on, and the answer for it, with a limit of 500, is `2.5`.
setup: |
  printf '%s\n' week,used_gb 1,412 2,421 3,428 4,441 5,447 6,459 7,466 8,478 > /home/learner/disk.csv
  rm -f /home/learner/forecast.sh
hints:
  - 'The lesson''s `fit.awk` has the sums you need.'
  - 'Pass the limit with `awk -v limit="$2"`, and the file as `"$1"`.'
  - 'Print `when - last` with `%.1f`.'
checks:
  - name: the sample series
    run: |
      sh /home/learner/forecast.sh /home/learner/disk.csv 500
    expect: |
      2.5
  - name: a steady series the script has not seen
    run: |
      printf '%s\n' w,g 1,100 2,110 3,120 4,130 > /home/learner/.d2
      sh /home/learner/forecast.sh /home/learner/.d2 200
    expect: |
      7.0
  - name: a slower one
    run: |
      printf '%s\n' w,g 10,50 11,52 12,54 > /home/learner/.d3
      sh /home/learner/forecast.sh /home/learner/.d3 64
    expect: |
      5.0
solution: |
  printf '%s\n' "awk -F, -v limit=\"\$2\" 'NR > 1 { n++; sx += \$1; sy += \$2; sxx += \$1 * \$1; sxy += \$1 * \$2; last = \$1 } END { m = (n * sxy - sx * sy) / (n * sxx - sx * sx); c = (sy - m * sx) / n; printf \"%.1f\\n\", (limit - c) / m - last }' \"\$1\"" > /home/learner/forecast.sh
```

```task
id: cap-limit
title: Name the limit
goal: |
  `/home/learner/readings/` holds a saved set of readings from each of three machines, one file each: `a.txt`, `b.txt` and `c.txt`. For each, decide what to add. Write `/home/learner/readings/verdict.txt` with three lines, in order `a`, `b`, `c`, and each line one of these words:

  - `cores`: more CPU cores would help
  - `thread`: only one thread is limited, so more cores would not help
  - `memory`: more RAM
  - `disk`: a faster disk
  - `nothing`: nothing on this machine is short
setup: |
  mkdir -p /home/learner/readings
  printf '%s\n' 'CPUs: 8' 'vmstat: r=2 b=9 si=0 so=0 us=4 sy=3 id=42 wa=51' 'iostat vda: %util=99.8 aqu-sz=38.2 r_await=88 w_await=140' 'mpstat: all CPUs within 5 points of each other' 'free: 9 GiB available of 32' > /home/learner/readings/a.txt
  printf '%s\n' 'CPUs: 24' 'vmstat: r=2 b=0 si=0 so=0 us=4 sy=1 id=95 wa=0' 'iostat vda: %util=3.1 aqu-sz=0.1 r_await=1 w_await=2' 'mpstat: CPU 7 at %usr=99.8, every other CPU below 3' 'free: 80 GiB available of 128' > /home/learner/readings/b.txt
  printf '%s\n' 'CPUs: 16' 'vmstat: r=5 b=4 si=7120 so=9344 us=14 sy=22 id=30 wa=34' 'iostat vda: %util=88.0 aqu-sz=9.4 r_await=31 w_await=44' 'mpstat: all CPUs within 8 points of each other' 'free: 180 MiB available of 16 GiB' > /home/learner/readings/c.txt
  rm -f /home/learner/readings/verdict.txt
hints:
  - 'Machine `a` has `wa` and `%util` high, and no swap.'
  - 'Machine `b` is nearly idle, apart from one CPU.'
  - 'Machine `c` has a busy disk too, so ask why: look at `si`, `so` and what `free` says.'
checks:
  - name: the answers
    run: |
      cat /home/learner/readings/verdict.txt
    expect: |
      disk
      thread
      memory
solution: |
  printf '%s\n' disk thread memory > /home/learner/readings/verdict.txt
```
