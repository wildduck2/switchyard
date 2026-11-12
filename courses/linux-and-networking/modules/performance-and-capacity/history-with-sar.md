---
id: history-with-sar
title: "History with sar"
summary: "Reading the past: how sysstat collects a sample every ten minutes, which files hold it, and how sar reads back CPU, memory, disk and network use for any day, a chosen window, or as data for another program with sadf."
minutes: 30
objectives:
  - Turn on collection with `sysstat`, and say what runs it and where its files live
  - Read past CPU, memory, disk and network use with `sar`
  - Pick a day with `-f`, and a time window with `-s` and `-e`
  - Export readings for another program with `sadf`
sources:
  - title: "sar(1)"
    url: https://man7.org/linux/man-pages/man1/sar.1.html
  - title: "sadf(1)"
    url: https://man7.org/linux/man-pages/man1/sadf.1.html
  - title: "sa1(8)"
    url: https://man7.org/linux/man-pages/man8/sa1.8.html
  - title: "sadc(8)"
    url: https://man7.org/linux/man-pages/man8/sadc.8.html
resources:
  - title: "SYSSTAT documentation"
    url: https://sysstat.github.io/documentation.html
    kind: docs
    note: "The project's own pages, with examples of each tool in the package."
---

## Why history matters

Every tool so far shows what's happening now. But the phone call comes at 9:30, about a slowdown at 3:00 in the morning. By then `top` has nothing to tell you. You need a record, kept while nobody was looking, and the `sysstat` package keeps one. It costs almost nothing, and if you turn on one thing on a new server, it could well be this.

This lesson runs in the lab machine, as turning a service on changes the system:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ dpkg -l sysstat | tail -n 1 | cut -c 1-40
ii  sysstat        12.7.7-0ubuntu2 arm64

$ readlink -f /usr/bin/sar
/usr/bin/sar.sysstat
```

That last line explains the name `sar.sysstat`: on Debian and Ubuntu, `sar` is a link through the alternatives system to the real program. There are three parts to know:

| Part | What it does |
| --- | --- |
| `/usr/libexec/sysstat/sadc` | The **data collector**: reads the kernel's counters and writes one binary sample |
| `/usr/libexec/sysstat/sa1` | A short script that runs `sadc` with the right file name |
| `sar` | Reads those files, and prints them as text |

## Turning it on

Being installed isn't the same as collecting. There are two switches, and both have to be on:

```console runnable
$ systemctl is-enabled sysstat
disabled

$ grep ENABLED /etc/default/sysstat
ENABLED="true"
```

On Ubuntu, the service is off out of the box, whatever the file says. Turn it on:

```console runnable
$ sudo systemctl enable --now sysstat
Created symlink '/etc/systemd/system/multi-user.target.wants/sysstat.service' → '/usr/lib/systemd/system/sysstat.service'.
Created symlink '/etc/systemd/system/sysstat.service.wants/sysstat-collect.timer' → '/usr/lib/systemd/system/sysstat-collect.timer'.
Created symlink '/etc/systemd/system/sysstat.service.wants/sysstat-summary.timer' → '/usr/lib/systemd/system/sysstat-summary.timer'.
Created symlink '/etc/systemd/system/sysstat.service.wants/sysstat-rotate.timer' → '/usr/lib/systemd/system/sysstat-rotate.timer'.

$ systemctl list-timers --all --no-pager | grep sysstat | awk '{ print $(NF-1), $NF }'
sysstat-collect.timer sysstat-collect.service
sysstat-rotate.timer sysstat-rotate.service
sysstat-summary.timer sysstat-summary.service

$ grep -E '^OnCalendar' /usr/lib/systemd/system/sysstat-collect.timer
OnCalendar=*:00/10

$ grep ExecStart /usr/lib/systemd/system/sysstat-collect.service
ExecStart=/usr/libexec/sysstat/sa1 1 1
```

So a timer runs `sa1 1 1` every ten minutes: one sample, one second long. Older systems, and some other distributions, do this from `/etc/cron.d/sysstat` instead, and the result is the same. Another timer, `sysstat-summary`, writes a day's report as text just before midnight, and `sysstat-rotate` handles old files.

The settings are in one file:

```console runnable
$ grep -E '^(HISTORY|COMPRESSAFTER|SADC_OPTIONS|SA_DIR)' /etc/sysstat/sysstat
HISTORY=7
COMPRESSAFTER=10
SADC_OPTIONS="-S DISK"
SA_DIR=/var/log/sysstat
```

| Setting | Means |
| --- | --- |
| `HISTORY` | How many days of files to keep. Raise it to 28 or more if you have the space, as a week goes fast |
| `COMPRESSAFTER` | Compress files older than this many days |
| `SADC_OPTIONS` | What to collect. `-S DISK` adds per-disk figures; `-S XALL` adds everything |
| `SA_DIR` | Where the files go |

Each day gets one binary file, named for the day of the month, and that's why a month-old file gets overwritten if `HISTORY` allows it:

```console runnable
$ sudo /usr/libexec/sysstat/sa1 1 1
sensors_init: Kernel interface error

$ ls /var/log/sysstat
sa07
```

The `sensors_init` line is `sadc` looking for temperature sensors, and this machine has none, so it's harmless. Ten-minute samples would take a while to pile up in a lesson. `sa1` takes an interval and a count, so it can do in a minute what the timer does in an hour. This takes six samples, 5 seconds apart, while something is keeping the CPU busy:

```console runnable
$ (for i in 1 2 3; do timeout 28 sh -c 'while :; do :; done' & done)

$ sudo /usr/libexec/sysstat/sa1 5 6
sensors_init: Kernel interface error
```

## Reading it back

With no options, `sar` prints CPU time, for today, from the file:

```console runnable
$ sar | sed 1d | tail -n 8
06:11:13        CPU     %user     %nice   %system   %iowait    %steal     %idle
06:11:14        all     21.76      0.00      2.35      0.00      0.00     75.88
06:11:19        all     50.77      0.00      0.60      0.00      0.00     48.63
06:11:24        all     50.87      0.00      0.35      0.00      0.00     48.78
06:11:29        all     51.10      0.00      0.45      0.00      0.00     48.45
06:11:34        all     50.90      0.00      0.45      0.00      0.00     48.65
06:11:39        all     51.05      0.00      0.40      0.00      0.00     48.55
Average:        all     50.45      0.00      0.48      0.00      0.00     49.07
```

The columns are the ones from `mpstat`, averaged over each interval, and the first line of `sar`'s output, which names the kernel, is dropped here as usual. Each row covers the time up to its timestamp, and `Average:` covers the whole of what's shown. You can see the loops in the `%user` column, and the sample you took before them.

Each resource has a flag:

| Flag | Shows |
| --- | --- |
| `-u` | CPU, the default. `-u ALL` adds irq and soft |
| `-P ALL` | CPU, per core |
| `-q` | Run queue and load average, with `plist-sz` and `blocked` |
| `-r` | Memory |
| `-S` | Swap use |
| `-W` | Swapping activity |
| `-B` | Paging |
| `-b` | Disk I/O, overall |
| `-d` | Disk I/O, per device |
| `-n DEV` | Network, per interface |
| `-n EDEV` | Network errors, per interface |
| `-n TCP`, `-n ETCP` | TCP activity, and retransmits |
| `-A` | The lot |

Go through them in the USE method's order. First, saturation of CPUs and how the load moved:

```console runnable
$ sar -q | sed 1d | grep -E 'runq|Average' | tail -n 2
06:11:13      runq-sz  plist-sz   ldavg-1   ldavg-5  ldavg-15   blocked
Average:            3       502      1.27      1.25      0.71         0
```

`runq-sz` is the same idea as the `r` of `vmstat`, and `blocked` is the same as `b`. Then memory:

```console runnable
$ sar -r | sed 1d | grep -E 'kbmemfree|Average' | tail -n 2 | cut -c 1-80
06:11:13    kbmemfree   kbavail kbmemused  %memused kbbuffers  kbcached  kbcommi
Average:        83835    953108    811238     40.16     29693    912475   361507
```

The important one here is `%memused` read alongside `kbavail`, which the next lessons explain. Then disks, all together and one at a time:

```console runnable
$ sar -b | sed 1d | grep -E 'tps|Average' | tail -n 2
06:11:13          tps      rtps      wtps      dtps   bread/s   bwrtn/s   bdscd/s
Average:         4.44      0.59      3.78      0.08     10.70     60.40      9.44

$ sar -d | sed 1d | grep -E 'DEV|Average' | tail -n 3 | cut -c 1-100
06:11:13          DEV       tps     rkB/s     wkB/s     dkB/s   areq-sz    aqu-sz     await     %uti
Average:          vda      4.36      2.04     30.20      4.72      8.47      0.00      0.96      0.0
Average:          vdb      0.08      3.30      0.00      0.00     42.00      0.00      0.50      0.0
```

`tps` is requests per second, `bread/s` and `bwrtn/s` are blocks moved, and `-d` adds a row per device with the same `aqu-sz`, `await` and `%util` columns that `iostat` has. Then the network:

```console runnable
$ sar -n DEV | sed 1d | grep -E 'IFACE|Average: +(lo|host0)' | tail -n 3 | cut -c 1-100
06:11:13        IFACE   rxpck/s   txpck/s    rxkB/s    txkB/s   rxcmp/s   txcmp/s  rxmcst/s   %ifuti
Average:           lo      0.00      0.00      0.00      0.00      0.00      0.00      0.00      0.0
Average:        host0      0.08      0.08      0.01      0.01      0.00      0.00      0.00      0.0

$ sar -n EDEV | sed 1d | grep -E 'IFACE|Average: +(lo|host0)' | tail -n 3 | cut -c 1-90
06:11:13        IFACE   rxerr/s   txerr/s    coll/s  rxdrop/s  txdrop/s  txcarr/s  rxfram/
Average:           lo      0.00      0.00      0.00      0.00      0.00      0.00      0.0
Average:        host0      0.00      0.00      0.00      0.00      0.00      0.00      0.0
```

`rxkB/s` and `txkB/s` are the traffic, and `%ifutil` compares it with the speed of the link. `EDEV` counts errors and drops, so nonzero numbers there are worth a look.

## Any day, any window

`-f` picks a day's file. That's how you read last Tuesday:

```console runnable
$ sar -u -f /var/log/sysstat/sa$(date +%d) | sed 1d | tail -n 2
06:11:39        all     51.05      0.00      0.40      0.00      0.00     48.55
Average:        all     50.45      0.00      0.48      0.00      0.00     49.07
```

Then `-s` and `-e` cut to a window, and `-i` thins out the rows by combining them:

```console
$ sar -u -f /var/log/sysstat/sa07 -s 02:30:00 -e 04:00:00
02:30:01 AM     all      2.11      0.00      1.03      0.12      0.00     96.74
02:40:01 AM     all     84.60      0.00     11.20      3.81      0.00      0.39
02:50:01 AM     all     91.02      0.00      7.44      1.31      0.00      0.23
03:00:01 AM     all     88.17      0.00      9.09      2.44      0.00      0.30
03:10:01 AM     all      3.92      0.00      1.40      0.20      0.00     94.48
```

So something busy ran from about 2:30 to 3:00, and the phone call at 9:30 now has an answer to work from. Add `sar -d` and `sar -n DEV` for the same window and you know what kind of work it was. To learn what program it was, you need something more, because `sar` doesn't keep per-process figures. Look in the logs for what was scheduled at 2:30.

Today's time is `sar -s 09:00:00`, with no `-f`. It also has a live mode: `sar 1 5` samples right now, five times, one second apart, and doesn't touch the files.

## Data for other programs

`sar`'s columns suit a person. To load them in a spreadsheet or a graph, `sadf` reads the same files and writes them another way. It separates its own options from `sar`'s with `--`:

```console runnable
$ sadf -d -- -u | grep -v RESTART | sed -n 1,3p | cut -c 1-90
# hostname;interval;timestamp;CPU;%user;%nice;%system;%iowait;%steal;%idle
# hostname;interval;timestamp;CPU;%user;%nice;%system;%iowait;%steal;%idle
node1;0;2026-11-07 06:11:14 UTC;-1;21.76;0.00;2.35;0.00;0.00;75.88

$ sadf -j -- -q | grep '"queue"' | tail -n 1
					"queue": {"runq-sz": 3, "plist-sz": 502, "ldavg-1": 1.04, "ldavg-5": 1.20, "ldavg-15": 0.70, "blocked": 0}
```

| Option | Output |
| --- | --- |
| `sadf -d` | Semicolon-separated, for a spreadsheet or database |
| `sadf -p` | Tab-separated, one value per line, for `awk` |
| `sadf -j` | JSON |
| `sadf -x` | XML |
| `sadf -g` | An SVG graph, ready to open in a browser |

The first column of `-d` is the hostname, which is what lets you combine several machines' files into one table. The busiest sample is one sort away:

```console runnable
$ sadf -d -- -u | grep -v '^#' | sort -t';' -k 5 -rn | head -n 1 | cut -d';' -f 3,5
2026-11-07 06:11:29 UTC;51.10
```

Field 5 is `%user`, and field 3 is the time. That's how the fit from the last lesson gets its data, too: a month of `sadf -d` is a series you can draw a line through.

```console runnable
$ exit
logout
```

## The commands

| Command | What it does |
| --- | --- |
| `sudo systemctl enable --now sysstat` | Starts collecting |
| `/usr/libexec/sysstat/sa1 5 6` | Six samples now, 5 seconds apart, in today's file |
| `sar` | CPU, today |
| `sar -q` | Run queue and load |
| `sar -r` | Memory |
| `sar -S`, `sar -W` | Swap in use, and swap activity |
| `sar -b`, `sar -d` | Disks overall, and per device |
| `sar -n DEV`, `sar -n EDEV` | Interfaces, and their errors |
| `sar -f FILE` | Read that day's file |
| `sar -s HH:MM:SS -e HH:MM:SS` | Only that window |
| `sar 1 5` | Live: five samples, one second apart |
| `sadf -d -- -u` | The same data, separated by semicolons |
| `sadf -j -- -q` | The same data, as JSON |

```quiz
id: sar-enable
question: "`sysstat` is installed on a new Ubuntu server, and `sar` says it can't open a file for today. What's wrong?"
options:
  - text: "Collection isn't on: `systemctl enable --now sysstat` starts the timer that writes the files"
    correct: true
  - "`sar` needs root"
  - "The package needs reinstalling"
  - "`sar` only works for yesterday"
explain: "Installing the package gives you the tools. The timer writes the samples, and it's off until you enable it."
```

```quiz
id: sar-per-process
question: "`sar` shows 90% CPU from 2:30 to 3:00 last night. What can it not tell you?"
options:
  - "How long it lasted"
  - "Whether disks were busy as well"
  - text: "Which program did it: `sar` keeps totals for the machine, not figures per process"
    correct: true
  - "Whether swap was in use"
explain: "Look in the logs for what was scheduled, or keep `pidstat` output if you need this answered next time."
```

```quiz
id: sar-window
question: "Which command reads CPU use from the file for the 12th, between 14:00 and 15:00?"
options:
  - "`sar --date=12 14:00-15:00`"
  - text: "`sar -u -f /var/log/sysstat/sa12 -s 14:00:00 -e 15:00:00`"
    correct: true
  - "`sadf 12 14 15`"
  - "`grep 14: /var/log/sysstat/sa12`"
explain: "`-f` chooses the file and `-s` and `-e` the window. The files are binary, so `grep` won't work."
```

```quiz
id: sar-flags
question: "Which `sar` flag shows per-disk `%util` and `await`?"
options:
  - "`-b`"
  - text: "`-d`"
    correct: true
  - "`-r`"
  - "`-q`"
explain: "`-b` is a total across all disks, `-r` is memory, and `-q` is the run queue."
```

```quiz
id: sar-sadf
question: "What's the point of `sadf -d -- -u`?"
options:
  - text: "It writes the same CPU data as semicolon-separated rows, for a spreadsheet or a script, with the hostname in the first column"
    correct: true
  - "It deletes old files"
  - "It starts a new sample"
  - "It compresses a day's file"
explain: "`sadf` reads the binary files like `sar`, and `--` separates its options from the `sar` flags it passes on."
```

```mistakes
- **Installing `sysstat` and assuming it's collecting.** Check for a file in `/var/log/sysstat/`. Without the timer running, there's nothing to read when you need it.
- **Leaving `HISTORY` at 7.** The problem you look for next month is gone by then. Disk is cheap for these files.
- **Trying to read `saDD` with `less` or `grep`.** It's binary. `sar -f` and `sadf` read it.
- **Taking a ten-minute average for a peak.** A spike of 30 seconds in a 10-minute sample barely moves the number. Sample more often if you're chasing one.
- **Expecting a process name from `sar`.** It keeps machine totals only.
- **Reading a file from another version.** A sample file carries a format version, and an older `sar` may refuse it. Read it on the machine it came from, or with the same version.
```

## Practice

The first task turns on collection in the lab machine, and the second reads a saved report for the answer to a late-night question.

```task
id: sar-on
title: Turn on collection, and keep a month
goal: |
  In the lab machine:

  1. Turn on `sysstat`, so that it collects now and after a reboot.
  2. Keep 30 days of history.
  3. Take at least three samples, so today's file has data.
setup: |
  lab stop
  lab run 'systemctl disable --now sysstat > /dev/null 2>&1; rm -f /var/log/sysstat/sa[0-9]*; sed -i "s/^HISTORY=.*/HISTORY=7/" /etc/sysstat/sysstat'
hints:
  - '`sudo systemctl enable --now sysstat`.'
  - '`HISTORY` is in `/etc/sysstat/sysstat`, and `sudo sed -i` can change it.'
  - '`sudo /usr/libexec/sysstat/sa1 1 3` takes three samples.'
checks:
  - name: collection is on
    run: |
      lab run 'systemctl is-enabled sysstat'
    expect: |
      enabled
    timeout: 120
  - name: thirty days
    run: |
      lab run 'grep -E "^HISTORY=" /etc/sysstat/sysstat'
    expect: |
      HISTORY=30
  - name: today has samples
    run: |
      lab run 'test "$(sar | grep -c "^[0-9].*all")" -ge 2 && echo yes'
    expect: |
      yes
solution: |
  lab run 'systemctl enable --now sysstat'
  lab run 'sed -i "s/^HISTORY=.*/HISTORY=30/" /etc/sysstat/sysstat'
  lab run '/usr/libexec/sysstat/sa1 1 3'
```

```task
id: sar-read
title: What happened at night?
goal: |
  `/home/learner/sar-night.txt` is a saved `sar -u`, then `sar -q`, then `sar -d`, for the same night on a server with four CPUs. A slowdown was reported some time in the night.

  Write `/home/learner/sar-verdict.txt`, with three lines:

  1. The timestamp of the first row with `%iowait` above 50, as the file writes it.
  2. The name of the disk with the highest `%util` in that same row of `sar -d`.
  3. The word `cpu` if the CPUs ran out of time, or `disk` if work was waiting on the disk.
setup: |
  printf '%s\n' '# sar -u' '02:00:01     CPU     %user     %nice   %system   %iowait    %steal     %idle' '02:10:01     all      3.10      0.00      1.20      0.40      0.00     95.30' '02:20:01     all      4.02      0.00      2.04     61.77      0.00     32.17' '02:30:01     all      3.87      0.00      1.91     70.12      0.00     24.10' '02:40:01     all      2.20      0.00      1.00      0.30      0.00     96.50' '' '# sar -q' '02:00:01      runq-sz  plist-sz   ldavg-1   ldavg-5  ldavg-15   blocked' '02:10:01            1       220      0.21      0.30      0.33         0' '02:20:01            1       224      9.40      4.20      1.80        11' '02:30:01            2       226     12.10      8.30      4.10        14' '02:40:01            1       221      1.20      3.90      3.60         0' '' '# sar -d' '02:10:01          DEV       tps     rkB/s     wkB/s   aqu-sz     await     %util' '02:10:01          sda      12.0      40.1     110.0     0.02      1.40      1.10' '02:10:01          sdb       4.0      10.0      22.0     0.01      1.10      0.40' '02:20:01          sda      31.0     120.3     340.0     0.40      5.20      6.20' '02:20:01          sdb     410.0   88100.0   10240.0    28.10    210.40     99.80' '02:30:01          sda      29.0     118.0     300.2     0.38      5.00      5.90' '02:30:01          sdb     398.0   90120.0   11200.0    31.70    240.10     99.90' > /home/learner/sar-night.txt
  rm -f /home/learner/sar-verdict.txt
hints:
  - 'Look along the `%iowait` column in the first block.'
  - 'Then find the same timestamp in the last block.'
  - 'The run queue stays small while `blocked` climbs.'
checks:
  - name: the answers
    run: |
      cat /home/learner/sar-verdict.txt
    expect: |
      02:20:01
      sdb
      disk
solution: |
  printf '%s\n' 02:20:01 sdb disk > /home/learner/sar-verdict.txt
```
