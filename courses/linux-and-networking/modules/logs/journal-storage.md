---
id: journal-storage
title: "Journal storage"
summary: "Find where the journal keeps its files and why it starts in memory, switch it between memory and disk with Storage=, limit its size and what it keeps in journald.conf drop-ins, rotate and vacuum it by hand, read every field of a message as JSON and add fields of your own, check its files, and read a journal copied from another machine with journalctl -D."
minutes: 45
objectives:
  - Find the journal's files in `/var/log/journal` and `/run/log/journal`, and say when each is used
  - Switch the journal between memory and disk with `Storage=`, and move it to disk with `--flush`
  - Limit the journal's size and the priorities it keeps in a drop-in in `/etc/systemd/journald.conf.d`
  - Rotate and vacuum the journal with `--rotate` and `--vacuum-size`, `--vacuum-time` and `--vacuum-files`
  - Read every field of a message with `-o json`, pick fields with `jq`, and log fields of your own
  - Check the journal's files with `--verify`, and read a copied journal with `journalctl -D`
sources:
  - title: "journald.conf(5)"
    url: https://man7.org/linux/man-pages/man5/journald.conf.5.html
  - title: "systemd-journald.service(8)"
    url: https://man7.org/linux/man-pages/man8/systemd-journald.service.8.html
  - title: "journalctl(1)"
    url: https://man7.org/linux/man-pages/man1/journalctl.1.html
  - title: "systemd.journal-fields(7)"
    url: https://man7.org/linux/man-pages/man7/systemd.journal-fields.7.html
  - title: "logger(1)"
    url: https://man7.org/linux/man-pages/man1/logger.1.html
  - title: "systemd.io: Journal File Format"
    url: https://systemd.io/JOURNAL_FILE_FORMAT/
resources:
  - title: "ArchWiki: systemd/Journal"
    url: https://wiki.archlinux.org/title/Systemd/Journal
    kind: guide
    note: "Sizes, persistence, forwarding and the journal's other settings, with the commands for each, kept current."
  - title: "systemd.io: Journal Export Formats"
    url: https://systemd.io/JOURNAL_EXPORT_FORMATS/
    kind: reference
    note: "What `-o export` and `-o json` contain, field by field, for a program that reads them."
---

## Where it is

*The journal* read the journal; this lesson is about where it lives. This lesson runs in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/logs/journal-storage; cd ~/lab/logs/journal-storage
```

Every command below runs in `lab1`, until the last `exit`. The journal is a folder of files:

```console runnable
$ ls -ld /var/log/journal /var/log/journal/*/
drwxr-sr-x 1 root systemd-journal 60 Oct 29 17:10 /var/log/journal
drwxr-sr-x 2 root systemd-journal 80 Oct 29 17:10 /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74/

$ cat /etc/machine-id
6d0bd53cc0df4dad906d173f18dc4d74

$ ls -l /var/log/journal/*/
total 16384
-rw-r----- 1 root systemd-journal 8388608 Oct 29 17:10 system.journal
-rw-r----- 1 root systemd-journal 8388608 Oct 29 17:10 user-1000.journal
```

- **`/var/log/journal`** holds a folder for each machine, named after its **machine ID**, the random ID in `/etc/machine-id` that the machine got when it was installed. A disk moved to another machine, or a journal copied for a look, keeps its messages apart from that machine's own.
- **`system.journal`** holds the system's messages: services, the kernel, everything root and the system users send.
- **`user-1000.journal`** holds the messages of UID 1000, learner, which journald keeps apart so that each user may read their own messages and no one else's.
- **`2755`**, `rwxr-sr-x`: everyone may list the folder, and files made in it get the group `systemd-journal`, which may read them.

The files are binary: compressed, with indexes for each field, so `journalctl -u cron` finds cron's messages without reading the rest. `--header` shows what one holds:

```console runnable
$ sudo journalctl --header | head -n 8
File path: /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74/user-1000.journal
File ID: 1d38e19c1451489eb7ad88ed30886f3f
Machine ID: 6d0bd53cc0df4dad906d173f18dc4d74
Boot ID: 4e22452b0d2945a69bb997512cb2f544
Sequential number ID: 07428d5330d3453daa19d334c965045f
State: ONLINE
Compatible flags: TAIL_ENTRY_BOOT_ID
Incompatible flags: COMPRESSED-ZSTD KEYED-HASH COMPACT
```

**`State: ONLINE`** is the file journald is writing now; a file it has finished with is `ARCHIVED`. **`COMPRESSED-ZSTD`** is how its larger fields are packed.

## Memory first, then the disk

When the machine starts, `/var` may not be mounted yet, and journald cannot wait for it. It writes to **`/run/log/journal`** first, in memory, and moves everything to the disk when a unit of the boot, **`systemd-journal-flush.service`**, tells it to. journald says so in its own messages:

```console runnable
$ sudo journalctl -u systemd-journald -b -o cat
Journal started
Runtime Journal (/run/log/journal/6d0bd53cc0df4dad906d173f18dc4d74) is 4.9M, max 39.4M, 34.5M free.
Time spent on flushing to /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74 is 238us for 4 entries.
System Journal (/var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74) is 8M, max 98.6M, 90.6M free.

$ sudo journalctl --disk-usage
Archived and active journals take up 16M in the file system.

$ df -h / /run
Filesystem      Size  Used Avail Use% Mounted on
lab             987M   17M  970M   2% /
tmpfs           395M  124K  395M   1% /run
```

- **`Runtime Journal`** is the journal in `/run`, and its **`max`** is the most it may use: 10% of the file system it is on, 39.4M of the 395M `/run` here.
- **`Time spent on flushing`** is the move to `/var/log/journal`, at the end of the boot.
- **`System Journal`** is the journal on the disk: 8M already, the size journald gives a new file up front, and at most 98.6M, 10% of the lab machine's 987M disk. Neither 10% grows past 4G.
- **`--disk-usage`** adds up every journal file there is.

## Storage=

journald reads its settings from **`/etc/systemd/journald.conf`**, then from every drop-in in the folders named `journald.conf.d`, in the order of their names; a later setting wins over an earlier one, so a drop-in wins over the main file. **`systemd-analyze cat-config`** prints them all, in that order, with each file's name above it:

```console runnable
$ systemd-analyze cat-config systemd/journald.conf | grep -E '^(# /[a-z/.-]+$|[A-Z[])'
# /etc/systemd/journald.conf
[Journal]
# /usr/lib/systemd/journald.conf.d/syslog.conf
[Journal]
ForwardToSyslog=yes

$ grep -E '^#(Storage|SystemMaxUse|SystemKeepFree|SystemMaxFileSize|RuntimeMaxUse|MaxRetentionSec|MaxLevelStore)=' /etc/systemd/journald.conf
#Storage=persistent
#SystemMaxUse=
#SystemKeepFree=
#SystemMaxFileSize=
#RuntimeMaxUse=
#MaxRetentionSec=0
#MaxLevelStore=debug
```

The main file sets nothing: each line in it is a comment that shows a default. The only setting is rsyslog's drop-in in `/usr/lib`, from *syslog and rsyslog*. A drop-in of your own goes in **`/etc/systemd/journald.conf.d`**, and leaves the package's file as it came.

**`Storage=`** says where the journal goes:

| Value | Where |
|---|---|
| `persistent` | on the disk, in `/var/log/journal`, which journald makes if it must; in `/run` until the flush |
| `volatile` | in memory only, in `/run/log/journal`: gone at the next boot |
| `auto` | on the disk if `/var/log/journal` exists, in memory if not |
| `none` | nowhere: journald still passes messages on to rsyslog and the console |

`persistent` is Ubuntu 26.04's default. Older systems used `auto`, and kept the journal on the disk only once someone made the folder. Switch this machine to memory:

```sh runnable
sudo mkdir -p /etc/systemd/journald.conf.d
sudo tee /etc/systemd/journald.conf.d/50-storage.conf > /dev/null <<'EOF'
[Journal]
Storage=volatile
EOF
```

```console runnable
$ sudo systemctl restart systemd-journald

$ logger -t demo "kept in memory"

$ sudo journalctl -u systemd-journald -n 2 -o cat
Journal started
Runtime Journal (/run/log/journal/6d0bd53cc0df4dad906d173f18dc4d74) is 4.9M, max 39.4M, 34.5M free.

$ sudo ls /run/log/journal/*/
system.journal

$ sudo journalctl -t demo -o cat
kept in memory
```

journald started with a `Runtime Journal` only, and the new message is in `/run`, in a folder only root and `systemd-journal` may list. The messages already on the disk stay there, and `journalctl` still reads them with the new ones: it reads both folders. Now back to the disk, at most 50M of it:

```sh runnable
sudo tee /etc/systemd/journald.conf.d/50-storage.conf > /dev/null <<'EOF'
[Journal]
Storage=persistent
SystemMaxUse=50M
EOF
```

```console runnable
$ sudo systemctl restart systemd-journald

$ sudo journalctl -u systemd-journald -n 2 -o cat
Journal started
Runtime Journal (/run/log/journal/6d0bd53cc0df4dad906d173f18dc4d74) is 4.9M, max 39.4M, 34.5M free.
```

Still the `Runtime Journal`: journald keeps writing to `/run` while there is a journal there, until it is told to flush, as at boot. **`journalctl --flush`** tells it:

```console runnable
$ sudo journalctl --flush

$ sudo journalctl -u systemd-journald -n 2 -o cat
Time spent on flushing to /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74 is 444us for 27 entries.
System Journal (/var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74) is 16M, max 50M, 34M free.

$ ls /run/log/journal/
```

The messages moved to the disk, `/run/log/journal` is empty, and the limit is 50M.

## Limits

| Setting | Default | What |
|---|---|---|
| `SystemMaxUse=` | 10% of the disk, 4G at most | the most the journal on the disk may use |
| `SystemKeepFree=` | 15% of the disk, 4G at most | the free space it must leave; the smaller of the two wins |
| `SystemMaxFileSize=` | an eighth of `SystemMaxUse=`, 128M at most | the size at which a file is finished and a new one started |
| `RuntimeMaxUse=` | 10% of `/run` | the same for the journal in memory, with `RuntimeKeepFree=` and the rest |
| `MaxRetentionSec=` | none | the oldest a message may get, `MaxRetentionSec=1month` |
| `MaxFileSec=` | 1 month | the longest a file is written before a new one starts |

Sizes take `K`, `M` and `G`, and times `s`, `min`, `h`, `day`, `week`, `month` and `year`. When the journal reaches a limit, journald deletes its oldest **archived** files, those it has finished with, until it fits. The file it is writing is never deleted, so the journal can stay over a limit for a while.

## Rotating and vacuuming

**Rotating** finishes the files journald is writing, renames them with an `@` and starts new ones. **Vacuuming** deletes archived files, by size, by age or by count. journald does both itself as the limits say; these do them now:

```console runnable
$ sudo journalctl --rotate

$ ls /var/log/journal/*/
system.journal
system@07428d5330d3453daa19d334c965045f-0000000000000001-00065efdc23169ee.journal
user-1000.journal
user-1000@07428d5330d3453daa19d334c965045f-000000000000004e-00065efdc2487f9a.journal

$ sudo journalctl --vacuum-size=1M
Deleted archived journal /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74/system@07428d5330d3453daa19d334c965045f-0000000000000001-00065efdc23169ee.journal (476K).
Deleted archived journal /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74/user-1000@07428d5330d3453daa19d334c965045f-000000000000004e-00065efdc2487f9a.journal (416K).
Vacuuming done, freed 892K of archived journals from /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74.
Vacuuming done, freed 0B of archived journals from /var/log/journal.
Vacuuming done, freed 0B of archived journals from /run/log/journal.

$ ls /var/log/journal/*/
system.journal  user-1000.journal
```

- **`system@...journal`** and **`user-1000@...journal`**: the archived files, each with an ID, its first message's number and its time in the name.
- **`--vacuum-size=1M`** deletes archived files, oldest first, until all of them together use 1M or less. The new files are not archived, so they stay, though they are bigger than 1M.
- **`--vacuum-time=2weeks`** deletes the archived files whose newest message is older than that, and **`--vacuum-files=5`** keeps five files at most.

The messages in the files it deleted are gone, the `demo` line among them. A full disk with a large journal is fixed with `journalctl --vacuum-size=500M`; a limit in a drop-in keeps it from coming back.

## What it keeps

**`MaxLevelStore=`** keeps only the messages of a priority and worse:

```sh runnable
sudo tee /etc/systemd/journald.conf.d/60-level.conf > /dev/null <<'EOF'
[Journal]
MaxLevelStore=warning
EOF
```

```console runnable
$ sudo systemctl restart systemd-journald

$ logger -t demo -p user.info "a routine message"

$ logger -t demo -p user.err "a real problem"

$ sudo journalctl -t demo -o cat
a real problem
```

The `info` message was dropped as it arrived. That saves space on a busy machine, and loses what a later problem would have needed; the default keeps everything, `debug`. Others in the same file:

- **`ForwardToSyslog=`**, **`MaxLevelSyslog=`**: what goes on to rsyslog.
- **`RateLimitIntervalSec=`**, **`RateLimitBurst=`**: a service that sends more than 10000 messages in 30 seconds has the rest dropped, with a line `Suppressed N messages from UNIT`.
- **`Compress=`**: packing the larger fields, on by default.

Put the machine back as it was:

```console runnable
$ sudo rm /etc/systemd/journald.conf.d/50-storage.conf /etc/systemd/journald.conf.d/60-level.conf

$ sudo systemctl restart systemd-journald
```

## Every field

*The journal* printed every field with `-o verbose`. **`-o json`** prints the same as one JSON object a line, for a program to read:

```console runnable
$ logger -t payment -p user.warning "card 4411 declined"

$ sudo journalctl -t payment -o json-pretty
{
        "_TRANSPORT" : "syslog",
        "SYSLOG_TIMESTAMP" : "Oct 29 17:10:48 ",
        "_COMM" : "logger",
        "__REALTIME_TIMESTAMP" : "1793293848157382",
        "__SEQNUM" : "172",
        "PRIORITY" : "4",
        "_UID" : "1000",
        "_BOOT_ID" : "4e22452b0d2945a69bb997512cb2f544",
        "__MONOTONIC_TIMESTAMP" : "26974560835",
        "_RUNTIME_SCOPE" : "system",
        "_PID" : "552",
        "__CURSOR" : "s=07428d5330d3453daa19d334c965045f;i=ac;b=4e22452b0d2945a69bb997512cb2f544;m=647cf2243;t=65efdc2cc1cc6;x=dc88fc4a59fd9f85",
        "MESSAGE" : "card 4411 declined",
        "_MACHINE_ID" : "6d0bd53cc0df4dad906d173f18dc4d74",
        "_HOSTNAME" : "lab1",
        "_GID" : "1000",
        "SYSLOG_IDENTIFIER" : "payment",
        "SYSLOG_FACILITY" : "1",
        "_SOURCE_REALTIME_TIMESTAMP" : "1793293848157207",
        "__SEQNUM_ID" : "07428d5330d3453daa19d334c965045f"
}
```

- Every value is a string, `"PRIORITY" : "4"`, numbers too.
- The fields that start with **`__`** are the journal's own, not the message's: **`__REALTIME_TIMESTAMP`**, the time in microseconds since 1970; **`__MONOTONIC_TIMESTAMP`**, since the boot; **`__CURSOR`**, the message's place in the journal, which `--after-cursor` starts from.
- **`_SOURCE_REALTIME_TIMESTAMP`** is when the sender sent it, a little before journald got it.

**`jq`** picks fields out of the lines, and **`--output-fields`** leaves the others out:

```console runnable
$ sudo journalctl -t payment -o json | jq -r '.PRIORITY + " " + .MESSAGE'
4 card 4411 declined

$ sudo journalctl -t payment -o json-pretty --output-fields=MESSAGE,PRIORITY
{
        "__SEQNUM_ID" : "07428d5330d3453daa19d334c965045f",
        "__CURSOR" : "s=07428d5330d3453daa19d334c965045f;i=ac;b=4e22452b0d2945a69bb997512cb2f544;m=647cf2243;t=65efdc2cc1cc6;x=dc88fc4a59fd9f85",
        "_BOOT_ID" : "4e22452b0d2945a69bb997512cb2f544",
        "__MONOTONIC_TIMESTAMP" : "26974560835",
        "__REALTIME_TIMESTAMP" : "1793293848157382",
        "__SEQNUM" : "172",
        "PRIORITY" : "4",
        "MESSAGE" : "card 4411 declined"
}
```

`--output-fields` keeps the journal's own `__` fields, and works with every format that prints fields. A line of `-o json` is wider than most terminals, and `less` stays open for it, cut at the edge, to scroll sideways; `--no-pager` or a pipe leaves the pager out. **`-o export`** is a format of its own, the fields as `NAME=value` lines, for moving messages to another journal. A program can send fields of its own, in capitals, and **`logger --journald`** sends a message the same way, a field per line:

```sh runnable
printf '%s\n' 'MESSAGE=refund 88 rejected' 'PRIORITY=3' 'SYSLOG_IDENTIFIER=checkout' 'ORDER=1042' | logger --journald
```

```console runnable
$ sudo journalctl -t checkout -o verbose | grep -E 'ORDER|_TRANSPORT'
    ORDER=1042
    _TRANSPORT=journal

$ sudo journalctl ORDER=1042 -o cat
refund 88 rejected
```

`ORDER` is a field like any other, and a match finds it. `_TRANSPORT=journal` is the journal's own way in, which programs that link systemd's library use through `sd_journal_send()`.

## Checking the files, and another machine's

**`--verify`** reads every file through and checks it:

```console runnable
$ sudo journalctl --verify
PASS: /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74/user-1000.journal
PASS: /var/log/journal/6d0bd53cc0df4dad906d173f18dc4d74/system.journal
```

`PASS` is a good file. A file from a machine that lost power is often cut off at the end: `journalctl` reads what it can, and journald starts a new file. A machine that no longer boots still has its journal on its disk. Mounted on another machine, at `/mnt` for example, it is read with **`journalctl -D /mnt/var/log/journal`**, or `--root=/mnt`. A copy works the same; make one here:

```console runnable
$ mkdir rescue

$ sudo cp -a /var/log/journal/. rescue/

$ sudo chown -R learner: rescue

$ ls rescue
6d0bd53cc0df4dad906d173f18dc4d74

$ journalctl -D rescue -t payment -o cat
card 4411 declined

$ journalctl -D rescue --list-boots
IDX BOOT ID                          FIRST ENTRY                 LAST ENTRY
  0 4e22452b0d2945a69bb997512cb2f544 Thu 2026-10-29 17:10:45 UTC Thu 2026-10-29 17:10:49 UTC
```

**`-D FOLDER`** reads the journal files in that folder and its subfolders, and nothing else: not this machine's journal, and no group or `sudo` needed for files learner owns. **`--file FILE`** reads one file, and every filter works with both.

Leave the machine:

```console runnable
$ exit
logout
```

```mistakes
- **Changing `/etc/systemd/journald.conf` while a drop-in sets the same thing.** The drop-in is read later and wins. `systemd-analyze cat-config systemd/journald.conf` shows them all.
- **A restart of journald, and the journal still in `/run`.** journald writes there until a flush. `journalctl --flush`.
- **Deleting journal files with `rm`.** journald may be writing them. `journalctl --vacuum-size=` or `--vacuum-time=`.
- **Expecting a vacuum to get under a size.** It deletes archived files only; `--rotate` first archives the ones in use.
- **`MaxLevelStore=` to save space on a machine that has problems.** The messages that would explain them go too. A size limit keeps them while there is room.
- **Reading a rescued disk with `journalctl` alone.** That is this machine's journal. `-D` or `--root=`.
```

```quiz
id: js-flush
question: "`Storage=persistent` is set, journald was restarted, and new messages still go to `/run/log/journal`. Why?"
options:
  - text: "journald keeps writing to `/run` until it is told to flush, which `journalctl --flush` does"
    correct: true
  - "`persistent` keeps the journal in memory"
  - "The main file wins over the drop-in"
  - "journald needs a reboot to read its settings"
explanation: "journald starts in `/run` because `/var` may not be ready, and moves to the disk on a flush. At boot, `systemd-journal-flush.service` asks for it; after a restart with a journal in `/run`, you ask."
```

```quiz
id: js-auto
question: "On a machine with `Storage=auto`, the journal is lost at every boot. What is the simplest fix?"
options:
  - text: "Make the folder `/var/log/journal`, or set `Storage=persistent`"
    correct: true
  - "Set `SystemMaxUse=` higher"
  - "Run `journalctl --rotate` before each shutdown"
  - "Set `ForwardToSyslog=yes`"
explanation: "`auto` keeps the journal on the disk only if `/var/log/journal` exists, and in memory otherwise. `persistent` makes the folder itself."
```

```quiz
id: js-dropin
question: "`/etc/systemd/journald.conf` has `SystemMaxUse=1G`, and `/etc/systemd/journald.conf.d/50-size.conf` has `SystemMaxUse=200M`. What limit does journald use?"
options:
  - text: "200M: drop-ins are read after the main file, and the last setting wins"
    correct: true
  - "1G: the main file wins"
  - "The smaller of the two, for safety"
  - "Neither: two settings are an error"
explanation: "The main file is read first, then the drop-ins in the order of their names. `systemd-analyze cat-config systemd/journald.conf` shows the order."
```

```quiz
id: js-vacuum
question: "After `journalctl --vacuum-size=100M`, the journal still uses 300M. Why?"
options:
  - text: "Vacuuming deletes archived files only, and the files journald is writing are bigger than that"
    correct: true
  - "The vacuum runs later, at night"
  - "`--vacuum-size` counts compressed sizes"
  - "The journal on the disk is never vacuumed, only the one in `/run`"
explanation: "The active files are never deleted. `journalctl --rotate` archives them first, and the vacuum can then delete them too."
```

```quiz
id: js-json
question: "Why does each line of `journalctl -o json` have `__CURSOR`?"
options:
  - text: "It is the message's place in the journal, so a program can carry on from it with `--after-cursor`"
    correct: true
  - "It is a hash that proves the message was not changed"
  - "It is the sender's process ID"
  - "It marks the line the terminal's cursor was on"
explanation: "A program that ships the journal elsewhere keeps the last cursor it sent, and starts from it next time, with no message lost or sent twice. `--cursor-file` keeps it in a file for you."
```

```quiz
id: js-elsewhere
question: "A server no longer boots, and its disk is mounted at `/mnt`. Which command reads its journal?"
options:
  - text: "`journalctl -D /mnt/var/log/journal`"
    correct: true
  - "`journalctl -b -1`"
  - "`cat /mnt/var/log/journal/*/system.journal`"
  - "`journalctl --machine=/mnt`"
explanation: "`-D` reads the journal files in a folder, and `--root=/mnt` does the same from the disk's root. `journalctl` alone reads the machine it runs on, and the files are binary, so `cat` shows little."
```

```task
id: js-persist
title: Back to the disk
goal: |
  journald on the lab machine keeps the journal in memory only, so it is lost at every boot. Make it keep the journal on the disk again, in `/var/log/journal`, with `Storage=persistent` and at most 200M there, set in `/etc` so the setting stays after a restart, and with journald writing to the disk now.
setup: |
  lab stop
  lab run "mkdir -p /etc/systemd/journald.conf.d && printf '[Journal]\nStorage=volatile\n' > /etc/systemd/journald.conf.d/10-volatile.conf && systemctl restart systemd-journald" > /dev/null 2>&1
hints:
  - '`systemd-analyze cat-config systemd/journald.conf` shows every file journald reads, in order: which one sets `volatile`?'
  - 'A drop-in wins over the main file, and a later drop-in over an earlier one. Change or remove `10-volatile.conf`, and set `SystemMaxUse=200M`.'
  - 'Restart journald, then `journalctl --flush`: until the flush, it keeps writing to `/run`.'
checks:
  - name: the settings journald reads are persistent and 200M
    run: |
      lab run 'systemd-analyze cat-config systemd/journald.conf | awk -F= "/^Storage=/{s=\$2} /^SystemMaxUse=/{m=\$2} END{print s, m}"'
    expect: persistent 200M
  - name: journald writes to the disk, with 200M at most
    run: |
      lab run 'journalctl -u systemd-journald -b -o cat | grep -E "^(System|Runtime) Journal" | tail -n 1 | sed -E "s/ \(.*\) is [^,]*,/:/; s/, [^,]* free\.$//"'
    expect: "System Journal: max 200M"
  - name: a new message reaches the disk
    run: |
      lab run 'm="check-$(date +%s%N)"; logger -t check "$m"; for i in $(seq 1 25); do journalctl -D /var/log/journal -t check -o cat 2>/dev/null | grep -q "$m" && break; sleep 0.2; done; if journalctl -D /var/log/journal -t check -o cat 2>/dev/null | grep -q "$m"; then echo "on the disk"; else echo "not on the disk"; fi'
    expect: on the disk
solution: |
  lab run "rm /etc/systemd/journald.conf.d/10-volatile.conf && printf '[Journal]\nStorage=persistent\nSystemMaxUse=200M\n' > /etc/systemd/journald.conf.d/50-disk.conf && systemctl restart systemd-journald && journalctl --flush"
```

```task
id: js-orders
title: The failed orders
goal: |
  On the lab machine, the program `checkout` logs each order with a field of its own, `ORDER`, the order's number. Write the `ORDER` of every `checkout` message of priority `err` and worse into `/home/learner/lab/logs/failed-orders.txt`, one number a line, oldest first, and nothing else.
setup: |
  lab stop
  rm -f /home/learner/lab/logs/failed-orders.txt
  lab run 'e() { printf "%s\n" "MESSAGE=$3" "PRIORITY=$2" "SYSLOG_IDENTIFIER=checkout" "ORDER=$1" | logger --journald; }; e 1041 6 "order paid"; e 1042 3 "refund rejected"; e 1043 4 "payment slow"; e 1057 3 "card declined"; e 1058 6 "order paid"; e 1063 2 "ledger write failed"; e 1064 5 "coupon applied"; mkdir -p /home/learner/lab/logs && chown learner: /home/learner/lab /home/learner/lab/logs' > /dev/null 2>&1
hints:
  - '`journalctl -t checkout -o verbose` shows the `ORDER` field the short lines leave out.'
  - '`-F ORDER` lists every value the journal has, and ignores `-p` and the other filters on the line.'
  - '`journalctl -t checkout -p err -o json`, and `jq -r .ORDER` for the field.'
checks:
  - name: the file has the failed orders, oldest first
    run: |
      lab run 'cat /home/learner/lab/logs/failed-orders.txt'
    expect: |
      1042
      1057
      1063
solution: |
  lab run "journalctl -t checkout -p err -o json | jq -r .ORDER > /home/learner/lab/logs/failed-orders.txt"
```

```task
id: js-rescue
title: The rescued journal
goal: |
  `/home/learner/lab/logs/rescue` on the lab machine holds a copy of the journal of a machine that no longer boots, and the lab machine's own journal no longer has those messages. Write the messages the program `payroll` logged in it at priority `err` and worse, the text alone and oldest first, into `/home/learner/lab/logs/payroll-errors.txt`.
setup: |
  lab stop
  rm -rf /home/learner/lab/logs/rescue /home/learner/lab/logs/payroll-errors.txt
  lab run 'p() { logger -t payroll -p "user.$1" "$2"; }; p info "run 1 started"; p err "tax table missing"; p notice "run 1 finished"; p crit "bank file rejected"; p info "run 2 started"; p err "employee 17 has no account"; sleep 0.5; journalctl --rotate; mkdir -p /home/learner/lab/logs/rescue; cp -a /var/log/journal/. /home/learner/lab/logs/rescue/; chown -R learner: /home/learner/lab; sleep 1.5; journalctl --vacuum-time=1s' > /dev/null 2>&1
hints:
  - '`journalctl -t payroll` reads the lab machine''s own journal, which has nothing of it.'
  - '`-D FOLDER` reads the journal files in a folder instead.'
  - '`-p err` for err and worse, and `-o cat` for the text alone.'
checks:
  - name: the file has payroll's errors from the copy
    run: |
      lab run 'cat /home/learner/lab/logs/payroll-errors.txt'
    expect: |
      tax table missing
      bank file rejected
      employee 17 has no account
solution: |
  lab run "journalctl -D /home/learner/lab/logs/rescue -t payroll -p err -o cat > /home/learner/lab/logs/payroll-errors.txt"
```
