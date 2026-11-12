---
id: open-files
title: "Open files"
summary: "Everything a process holds open: read its descriptors in /proc and with lsof, find who holds a file, a port or a mount with lsof and fuser, get back a deleted file that a program still writes to, and see who holds a lock."
minutes: 40
objectives:
  - Read a process's descriptors from `/proc/PID/fd` and `/proc/PID/fdinfo`, and name the three it starts with
  - Read each column of `lsof`, and narrow it with `-p`, `-u`, `-c`, `-a`, `+D` and `+L1`
  - Find who holds a file, a TCP port or a mount with `lsof` and `fuser`, and end them with `fuser -k`
  - Explain why a deleted file still takes up space, and read its contents through `/proc`
  - List file locks with `lslocks`, and read a process's summary with `prtstat` and `pslog`
sources:
  - title: "lsof(8)"
    url: https://man7.org/linux/man-pages/man8/lsof.8.html
  - title: "fuser(1)"
    url: https://man7.org/linux/man-pages/man1/fuser.1.html
  - title: "proc_pid_fd(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html
  - title: "lslocks(8)"
    url: https://man7.org/linux/man-pages/man8/lslocks.8.html
  - title: "prtstat(1)"
    url: https://man7.org/linux/man-pages/man1/prtstat.1.html
  - title: "LPIC-1 objective 110.1: Perform security administration tasks"
    url: https://www.lpi.org/our-certifications/exam-102-objectives/
resources:
  - title: "lsof on GitHub"
    url: https://github.com/lsof-org/lsof
    kind: reference
    note: "The project's source, and the FAQ that answers most questions about its less common columns."
---

## A list per process

The last lesson saw `openat` return a number, and `read` and `write` use it. That number is a **file descriptor**, an index into a table the kernel keeps for each process. Files, terminals, pipes and sockets all go in the same table, which is what people mean when they say that everything in UNIX is a file.

This lesson reads that table from the outside. It runs in the node, until one section that needs the lab machine. Make a folder, and a program to look at:

```sh runnable
mkdir -p ~/lab/inside/open; cd ~/lab/inside/open
cat > holder.sh <<'B'
#!/bin/bash
exec 3>> notes.log
exec 4< /etc/hostname
while :; do echo "tick" >&3; sleep 1; done
B
chmod +x holder.sh; setsid -f ./holder.sh < /dev/null > /dev/null 2>&1
```

`exec 3>> notes.log` opens a file on descriptor 3 and keeps it open. `exec 4<` does the same for reading. Keep its PID in a variable for the rest of the lesson:

```console runnable
$ pid=$(pgrep -f holder.sh); echo $pid
16943
```

## /proc/PID/fd

The kernel shows the table as a folder, one symbolic link per descriptor:

```console runnable
$ ls -l /proc/$pid/fd
total 0
lr-x------ 1 learner learner 64 Nov  7 04:47 0 -> /dev/null
l-wx------ 1 learner learner 64 Nov  7 04:47 1 -> /dev/null
l-wx------ 1 learner learner 64 Nov  7 04:47 2 -> /dev/null
lr-x------ 1 learner learner 64 Nov  7 04:47 255 -> /home/learner/lab/inside/open/holder.sh
l-wx------ 1 learner learner 64 Nov  7 04:47 3 -> /home/learner/lab/inside/open/notes.log
lr-x------ 1 learner learner 64 Nov  7 04:47 4 -> /etc/hostname
```

- **`0`, `1`, `2`**: standard input, output and error, which every process starts with. You started this one with all three pointing at `/dev/null`.
- **`3`, `4`**: the two files the script opened.
- **`255`**: Bash keeps its script open here, high up, out of the way of the numbers a script might use.
- **`lr-x`, `l-wx`**: the mode on the link says how the descriptor was opened, `r` to read and `w` to write.

A neighbouring folder holds more about each one:

```console runnable
$ cat /proc/$pid/fdinfo/3
pos:	5
flags:	0402001
mnt_id:	381
ino:	72798
```

- **`pos`**: how far into the file the next read or write goes. Five bytes, one `tick` and a newline, so far.
- **`flags`**: how it was opened, in octal. `01` is write-only, and `02000` is append.
- **`ino`**: the file's inode number.

For a long copy, `pos` against the file's size tells you how far along a program is, without stopping it. Two more links say where a process is and what it is running:

```console runnable
$ readlink /proc/$pid/cwd /proc/$pid/exe
/home/learner/lab/inside/open
/usr/bin/bash
```

## lsof

**`lsof`** reads all of that and prints a table. `-p` picks one process:

```console runnable
$ lsof -p $pid | grep -v /locale/
COMMAND     PID    USER  FD   TYPE DEVICE SIZE/OFF  NODE NAME
holder.sh 16943 learner cwd    DIR   0,77     4096 72611 /home/learner/lab/inside/open
holder.sh 16943 learner rtd    DIR   0,77     4096 61490 /
holder.sh 16943 learner txt    REG   0,77  1609176  5033 /usr/bin/bash
holder.sh 16943 learner mem    REG   0,77  1788240  5696 /usr/lib/aarch64-linux-gnu/libc.so.6
holder.sh 16943 learner mem    REG   0,77   265584  5778 /usr/lib/aarch64-linux-gnu/libtinfo.so.6.6
holder.sh 16943 learner mem    REG   0,77    27028  5667 /usr/lib/aarch64-linux-gnu/gconv/gconv-modules.cache
holder.sh 16943 learner mem    REG   0,77   201872  5676 /usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1
holder.sh 16943 learner   0r   CHR    1,3      0t0    61 /dev/null
holder.sh 16943 learner   1w   CHR    1,3      0t0    61 /dev/null
holder.sh 16943 learner   2w   CHR    1,3      0t0    61 /dev/null
holder.sh 16943 learner   3w   REG   0,77        5 72798 /home/learner/lab/inside/open/notes.log
holder.sh 16943 learner   4r   REG  254,1        6 61512 /etc/hostname
holder.sh 16943 learner 255r   REG   0,77       96 72612 /home/learner/lab/inside/open/holder.sh
```

- **`COMMAND`, `PID`, `USER`**: the process and who runs it.
- **`FD`**: a number with a letter is a descriptor, with `r` for read, `w` for write and `u` for both. The other values are things it holds without a descriptor: **`cwd`** its current directory, **`rtd`** its root directory, **`txt`** its program file and **`mem`** a file mapped into its memory, such as a library.
- **`TYPE`**: `REG` a regular file, `DIR` a directory, `CHR` a character device, then `IPv4`, `IPv6`, `unix` and `FIFO` as you will meet them.
- **`DEVICE`**: the major and minor numbers of the filesystem or device.
- **`SIZE/OFF`**: the size, or `0t…` for an offset, as for a terminal, where a size has no meaning.
- **`NODE`**: the inode number.
- **`NAME`**: the path, or a socket's addresses.

This line is why `lsof` matters to people who run servers: the first four lines tell you what a process is running from, and it would take several `ls` commands to get the same.

Name a file, and `lsof` works the other way round, listing who has it open:

```console runnable
$ lsof notes.log
COMMAND     PID    USER FD   TYPE DEVICE SIZE/OFF  NODE NAME
holder.sh 16943 learner 3w   REG   0,77        5 72798 notes.log
sleep     16945 learner 3w   REG   0,77        5 72798 notes.log
```

There are two processes. The script opened it, but `sleep` holds it too, since a child inherits its parent's descriptors. That matters when you are trying to close a file, or a port.

## Narrowing it down

With no arguments `lsof` lists every open file on the machine. A few options cut that down:

| Option | Keeps |
|---|---|
| `-p PID` | one process |
| `-u USER` | one user's processes |
| `-c NAME` | commands whose name starts with `NAME` |
| `+D DIR` | files open anywhere under a folder |
| `-a` | makes the options **and** rather than **or** |
| `-i` | network sockets |
| `+L1` | files with fewer than one link: deleted ones |

**`-a` is the one that catches people out.** Options are joined by *or* unless you say otherwise, so `lsof -u learner -c holder` lists everything that is either. `lsof -a -u learner -c holder` lists what is both.

`+D` answers "what is using this folder?":

```console runnable
$ lsof +D . 2>/dev/null
COMMAND     PID    USER  FD   TYPE DEVICE SIZE/OFF  NODE NAME
bash      16899 learner cwd    DIR   0,77     4096 72611 .
holder.sh 16943 learner cwd    DIR   0,77     4096 72611 .
holder.sh 16943 learner   3w   REG   0,77        5 72798 ./notes.log
holder.sh 16943 learner 255r   REG   0,77       96 72612 ./holder.sh
sleep     16945 learner cwd    DIR   0,77     4096 72611 .
sleep     16945 learner   3w   REG   0,77        5 72798 ./notes.log
lsof      17019 learner cwd    DIR   0,77     4096 72611 .
lsof      17020 learner cwd    DIR   0,77     4096 72611 .
```

Your own shell is in the list, as is `lsof`, because both are sitting in this folder.

```quiz
id: of-a
question: "You want the files that user `amira` has open in `/srv`. What is wrong with `lsof -u amira +D /srv`?"
options:
  - text: "With no `-a`, the options mean *or*: it lists everything of `amira`'s and everything in `/srv`"
    correct: true
  - "`+D` only works for root"
  - "`-u` takes a user ID, not a name"
explain: "`lsof` joins its options with *or* by default. `lsof -a -u amira +D /srv` lists only what matches both."
```

```quiz
id: of-txt
question: "In `lsof`, what does `txt` in the `FD` column mean?"
options:
  - text: "The program file the process is running from"
    correct: true
  - "A text file the program has open"
  - "A file open for reading as text"
explain: "`txt` is the process's executable, which it holds without a descriptor. `/usr/bin/bash` was `holder.sh`'s, since Bash is what runs the script. A plain text file would show a descriptor, such as `3r`."
```

## fuser

**`fuser`** asks the same question more simply. It prints the PIDs that use a file, and no more:

```console runnable
$ fuser notes.log
/home/learner/lab/inside/open/notes.log: 16943 17025

$ fuser -v notes.log
                     USER        PID ACCESS COMMAND
/home/learner/lab/inside/open/notes.log:
                     learner   16943 F.... holder.sh
                     learner   17025 F.... sleep
```

**`-v`** adds the table, and `ACCESS` says how each process uses the file: `F` it has it open for writing, `f` for reading, `c` it is its current directory, `e` it is running from it, `r` it is its root, `m` it is mapped into memory. A dot means no.

## Two small summaries

Two small commands from `psmisc` print a process's own details. **`prtstat`** prints `/proc/PID/stat` in readable form, and **`pslog`** prints the files it holds open with `log` in their path:

```console runnable
$ prtstat $pid | head -n 12
Process: holder.sh     		State: S (sleeping)
  CPU#:  0  		TTY: 0:0	Threads: 1
Process, Group and Session IDs
  Process ID: 16943		  Parent ID: 1
    Group ID: 16943		 Session ID: 16943
  T Group ID: -1

Page Faults
  This Process    (minor major):      204         0
  Child Processes (minor major):      120         0
CPU Times
  This Process    (user system guest blkio):   0.00   0.00   0.00   0.00

$ pslog $pid
Pid no 16943:
Log path: /home/learner/lab/inside/open/notes.log
```

## Deleted, but not gone

Delete the log the program is writing to:

```console runnable
$ rm notes.log; ls
holder.sh

$ ls -l /proc/$pid/fd/3
l-wx------ 1 learner learner 64 Nov  7 04:47 /proc/16943/fd/3 -> '/home/learner/lab/inside/open/notes.log (deleted)'
```

The file has no name now, but it is still there. `rm` removes a name, and the kernel frees the blocks only once a file has no names **and** no process holds it open. So the program carries on writing, and the space stays in use, on a disk where you may just have tried to free it. `lsof` finds these:

```console runnable
$ lsof -a -p $pid +L1
COMMAND     PID    USER FD   TYPE DEVICE SIZE/OFF NLINK  NODE NAME
holder.sh 16943 learner 3w   REG   0,77       10     0 72798 /home/learner/lab/inside/open/notes.log (deleted)
```

**`+L1`** means a link count below one. The `NLINK` column reads 0. And while the descriptor exists, so does a way to read it:

```console runnable
$ tail -n 2 /proc/$pid/fd/3
tick
tick
```

So you can get a deleted file back, as long as the program still holds it: `cp /proc/PID/fd/3 notes.log`. Freeing the space needs the program to close it, usually with a restart. *Disk usage* comes back to this, when a disk fills up and `du` and `df` disagree.

```quiz
id: of-deleted
question: "You delete a 40 GB log, and `df` shows the same free space as before. What is the likely reason?"
options:
  - text: "A process still has the file open, so its blocks stay in use until it closes it"
    correct: true
  - "`df` reads a cached value that updates once an hour"
  - "`rm` moves files to a hidden folder for a while"
explain: "`rm` removes a name. The blocks are freed when the last name and the last descriptor are gone. `lsof +L1` finds the process, and restarting it, or having it reopen its log, frees the space."
```

## Who has this port?

`-i` lists sockets. `-nP` skips looking up names for the addresses and ports, which is faster and leaves the numbers. Start a web server, and ask who is on its port:

```console runnable
$ python3 -m http.server --bind 127.0.0.1 8765 > /dev/null 2>&1 &
[1] 17117

$ lsof -nP -iTCP:8765 -sTCP:LISTEN
COMMAND   PID    USER FD   TYPE   DEVICE SIZE/OFF NODE NAME
python3 17117 learner 3u  IPv4 10629309      0t0  TCP 127.0.0.1:8765 (LISTEN)

$ fuser -v -n tcp 8765
                     USER        PID ACCESS COMMAND
8765/tcp:            learner   17117 F.... python3
```

- **`-iTCP:8765`**: the protocol and the port.
- **`-sTCP:LISTEN`**: only sockets in that state, so not the connections made to it.
- **`-n tcp`**: tells `fuser` the name is a port in the TCP namespace, not a file.

This is what to run when a server fails with `Address already in use`. `ss -ltnp`, from *Network troubleshooting*, tells you the same.

**`fuser -k`** sends a signal to everything it finds, `KILL` unless you name another:

```console runnable
$ fuser -k -TERM -n tcp 8765
8765/tcp:            17117
[1]+  Terminated                 python3 -m http.server --bind 127.0.0.1 8765 > /dev/null 2>&1
```

Use it carefully. `fuser -k` on a file or a mount ends every process using it, however it is using it. `-i` asks about each one first. That was the last use of the script, so end it too:

```sh runnable
pkill -f holder.sh
```

## Who holds this mount?

`umount` refuses while anything is using the filesystem. Mounts belong in the lab machine, so these commands run in `lab1`. A `sleep` starts with a tmpfs as its current folder:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo mkdir -p /mnt/data; sudo mount -t tmpfs tmpfs /mnt/data

$ sh -c 'cd /mnt/data; setsid sleep 60 < /dev/null > /dev/null 2>&1 &'

$ sudo umount /mnt/data
umount: /mnt/data: target is busy.
```

`target is busy` does not say who. **`fuser -vm`** does. `-m` takes the path as a whole mounted filesystem, not as one file:

```console runnable
$ sudo fuser -vm /mnt/data
                     USER        PID ACCESS COMMAND
/mnt/data:           root     kernel mount /mnt/data
                     learner     138 ..c.. sleep

$ sudo lsof /mnt/data
COMMAND PID    USER  FD   TYPE DEVICE SIZE/OFF NODE NAME
sleep   138 learner cwd    DIR  0,155       40    1 /mnt/data
```

The `kernel` line is the mount itself, which is always there and which `fuser -k` leaves alone. The `c` says `sleep` has the folder as its current directory: it holds no file open, and sitting in a folder is enough. `fuser -km` ends it, and `umount` works:

```console runnable
$ sudo fuser -km /mnt/data
/mnt/data:             138c

$ sudo umount /mnt/data; echo "status $?"
status 0

$ exit
logout
```

The classic case is your own shell, sitting in the folder you are trying to unmount, and `fuser -km` would end that too. `cd` out of it first.

## Locks

A program can **lock** a file to keep others out while it works, as `flock` did in *Automation*. **`lslocks`** lists them all:

```console runnable
$ cd ~/lab/inside/open; flock lockfile sleep 30 &
[1] 17718

$ lslocks -o COMMAND,PID,TYPE,MODE,PATH | grep -E 'COMMAND|lockfile'
COMMAND           PID   TYPE MODE  PATH
flock           17718  FLOCK WRITE /home/learner/lab/inside/open/lockfile

$ pkill -u learner -f 'sleep 30'
[1]+  Terminated                 flock lockfile sleep 30
```

- **`TYPE`**: `FLOCK` is the whole-file kind from `flock(2)`, and `POSIX` the byte-range kind from `fcntl(2)`.
- **`MODE`**: `WRITE` is exclusive, one holder only. `READ` may be shared.

A database that will not start and says it cannot get a lock is usually explained by this one list, with the PID of whatever holds it.

## The commands in this lesson

| Command | What it does |
|---|---|
| `ls -l /proc/PID/fd` | a process's descriptors, one link each |
| `cat /proc/PID/fdinfo/N` | a descriptor's offset and flags |
| `lsof -p PID` | everything a process holds |
| `lsof FILE`, `lsof +D DIR` | who holds a file, or anything under a folder |
| `lsof -a -u USER -c NAME` | what matches every option |
| `lsof +L1` | deleted files still open |
| `lsof -nP -iTCP:PORT -sTCP:LISTEN` | who listens on a port |
| `fuser -v FILE` | who uses a file, and how |
| `fuser -v -n tcp PORT` | who has a port |
| `fuser -vm PATH` | who uses a whole mounted filesystem |
| `fuser -k`, `-i` | signals them; asks first |
| `lslocks` | the machine's file locks |
| `prtstat PID`, `pslog PID` | a process's stats; its log file |

```mistakes
- **`lsof -u x -c y` read as *and*.** Options are *or* by default. Add `-a`.
- **Freeing space with `rm` while a program writes.** Use `truncate -s 0 FILE`, which empties the file the program still holds. `rm` leaves the blocks in use until it closes it.
- **`lsof` with no `-n` on a busy server.** It looks up a name for every address, and can take minutes.
- **Killing the parent and still seeing the port in use.** A child inherited the socket. `lsof` or `fuser` lists both.
- **`fuser -k` on a mount without looking first.** It ends everything there, a database included. Run `fuser -vm`, and read the list.
- **`umount` refused because of your own shell.** Being in a folder is enough to hold it. `cd` out first.
- **`lsof` seeing less than you expected.** Without `sudo` it can read only your own processes' tables, and leaves the others out with a warning or in silence.
```

## Practice

```task
id: of-who
title: Who is writing the log?
goal: |
  Something keeps `~/lab/inside/open/app.log` open and writes to it. Find the process's name and write it to `~/lab/inside/open/writer.txt`, with nothing else in the file.
setup: |
  mkdir -p /home/learner/lab/inside/open
  cd /home/learner/lab/inside/open
  rm -f writer.txt
  pkill -u learner -x logpump
  : > app.log
  printf '%s\n' '#!/bin/bash' 'exec 3>> app.log' 'while :; do echo line >&3; sleep 0.5 3>&-; done' > logpump
  chmod 755 logpump
  setsid -f ./logpump < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do lsof -t app.log > /dev/null 2>&1 && break; sleep 0.1; done
hints:
  - '`lsof app.log` prints a table, and `COMMAND` is its first column.'
  - '`fuser -v app.log` prints the same name.'
  - '`lsof -t app.log` gives only the PID, and `/proc/PID/comm` holds its name.'
checks:
  - name: writer.txt names the process
    run: |
      cat /home/learner/lab/inside/open/writer.txt 2>&1
    expect: logpump
solution: |
  cd ~/lab/inside/open
  lsof app.log
  lsof app.log | awk 'NR == 2 { print $1 }' > writer.txt
  cat writer.txt
```

```task
id: of-rescue
title: Get the deleted file back
goal: |
  A program called `keeper` is running, and someone deleted the file it writes to, which held a line beginning `secret=`. The file is gone from the folder, but `keeper` still holds it. Save its contents as `~/lab/inside/open/recovered.txt`, and leave `keeper` running.
setup: |
  mkdir -p /home/learner/lab/inside/open
  cd /home/learner/lab/inside/open
  rm -f recovered.txt .data
  pkill -u learner -x keeper
  printf '%s\n' '#!/bin/bash' 'exec 5>> .data' 'echo "secret=tangerine-4417" >&5' 'rm -f .data' 'while :; do sleep 5 5>&-; done' > keeper
  chmod 755 keeper
  setsid -f ./keeper < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do [ -n "$(lsof -a -c keeper +L1 2>/dev/null)" ] && break; sleep 0.1; done
hints:
  - '`lsof -a -c keeper +L1` finds the descriptor, in the `FD` column.'
  - 'The descriptor is a link in `/proc/PID/fd`, and you can read through it.'
  - '`cp /proc/PID/fd/N recovered.txt`.'
checks:
  - name: recovered.txt holds what keeper wrote
    run: |
      cat /home/learner/lab/inside/open/recovered.txt 2>&1
    expect: secret=tangerine-4417
  - name: keeper is still running
    run: |
      test -e /home/learner/lab/inside/open/recovered.txt && pgrep -c -u learner -x keeper
    expect: "1"
solution: |
  cd ~/lab/inside/open
  lsof -a -c keeper +L1
  cp /proc/"$(pgrep -u learner -x keeper)"/fd/5 recovered.txt
  cat recovered.txt
```

```task
id: of-port
title: Free the port
goal: |
  A web server should start on port 8123, and it fails with `Address already in use`. Something is on that port. End only that process, then start the server: `~/lab/inside/open/start-web.sh` starts it in the background, on that port.
setup: |
  mkdir -p /home/learner/lab/inside/open
  cd /home/learner/lab/inside/open
  fuser -k -n tcp 8123 > /dev/null 2>&1
  pkill -u learner -x squatter
  printf '%s\n' '#!/bin/sh' 'setsid -f python3 -m http.server --bind 127.0.0.1 8123 < /dev/null > web.log 2>&1' > start-web.sh
  chmod 755 start-web.sh
  printf '%s\n' '#!/usr/bin/python3' 'import socket, time' 's = socket.socket()' 's.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)' 's.bind(("127.0.0.1", 8123))' 's.listen()' 'time.sleep(86400)' > squatter
  chmod 755 squatter
  setsid -f ./squatter < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do lsof -nP -iTCP:8123 -sTCP:LISTEN > /dev/null 2>&1 && break; sleep 0.1; done
hints:
  - '`lsof -nP -iTCP:8123 -sTCP:LISTEN` says who has it.'
  - '`fuser -k -n tcp 8123` ends it.'
  - 'Give the port a moment to come free, then run `./start-web.sh`.'
checks:
  - name: the squatter is gone
    run: |
      if pgrep -u learner -x squatter > /dev/null; then echo still running; else echo gone; fi
    expect: gone
  - name: the web server answers on port 8123
    run: |
      for i in $(seq 50); do r=$(python3 -c 'import urllib.request; print(urllib.request.urlopen("http://127.0.0.1:8123/").status)' 2>/dev/null) && break; sleep 0.1; done
      echo "${r:-no answer}"
    expect: "200"
solution: |
  cd ~/lab/inside/open
  lsof -nP -iTCP:8123 -sTCP:LISTEN
  fuser -k -n tcp 8123
  ./start-web.sh
```
