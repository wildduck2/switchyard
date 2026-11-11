---
id: interprocess-communication
title: "Interprocess communication"
summary: "How separate processes pass data and coordinate: pipes and named pipes, Unix sockets, System V shared memory, semaphores and message queues, POSIX shared memory in /dev/shm, and how to list and remove what is left behind."
minutes: 35
objectives:
  - Say why processes need a kernel mechanism to share data, and pick between a pipe, a socket and shared memory
  - Make a named pipe with `mkfifo`, and explain why opening one waits
  - Find a Unix socket with `ss -x` and `lsof -U`, and talk to one with `nc -U`
  - Create, list and remove System V objects with `ipcmk`, `ipcs`, `lsipc` and `ipcrm`
  - Find POSIX shared memory in `/dev/shm`
sources:
  - title: "pipe(7)"
    url: https://man7.org/linux/man-pages/man7/pipe.7.html
  - title: "fifo(7)"
    url: https://man7.org/linux/man-pages/man7/fifo.7.html
  - title: "unix(7)"
    url: https://man7.org/linux/man-pages/man7/unix.7.html
  - title: "sysvipc(7)"
    url: https://man7.org/linux/man-pages/man7/sysvipc.7.html
  - title: "shm_overview(7)"
    url: https://man7.org/linux/man-pages/man7/shm_overview.7.html
  - title: "ipcs(1)"
    url: https://man7.org/linux/man-pages/man1/ipcs.1.html
  - title: "lsipc(1)"
    url: https://man7.org/linux/man-pages/man1/lsipc.1.html
resources:
  - title: "Beej's Guide to Interprocess Communication"
    url: https://beej.us/guide/bgipc/
    kind: guide
    note: "Each of these mechanisms in short C programs, with a sense of humour."
---

## Walls, and doors in them

Each process has its own memory: the addresses in one mean nothing in another, as the last lessons showed. So two processes cannot simply look at the same variable. To work together they need a door the kernel provides, and there are several, each with a different shape:

| Mechanism | What it is | Typical use |
|---|---|---|
| **Pipe** | one way stream, between relatives | `a \| b` in a shell |
| **Named pipe (FIFO)** | a pipe with a name in the filesystem | two unrelated programs, one way |
| **Unix socket** | two way stream with a name in the filesystem | a client and a server on one machine |
| **Shared memory** | the same pages in both processes | a lot of data, quickly |
| **Semaphore** | a counter that processes can wait on | taking turns on shared memory |
| **Message queue** | a list of messages in the kernel | short messages, in order |
| **Signal** | a number and no data | "stop", "reload" |

Signals have a lesson of their own, in *Processes*. This lesson takes the rest. Make a folder for it:

```sh runnable
mkdir -p ~/lab/inside/ipc; cd ~/lab/inside/ipc
```

## Pipes

A **pipe** is a buffer in the kernel with a write end and a read end, and every `|` in a shell makes one. It has no name, so only a process that inherits a descriptor can use it, which is why it joins relatives. You can see it from the inside. Here `ls` reads the descriptor it was given as standard input:

```console runnable
$ sleep 1 | ls -l /proc/self/fd/0 | cut -c34-
ov  7 04:45 /proc/self/fd/0 -> pipe:[10600047]
```

`pipe:[10562193]` is what a pipe's name looks like: no path, only a number the kernel uses to identify it. Two descriptors with the same number are two ends of one pipe.

## Named pipes

A **named pipe**, or **FIFO**, is a pipe with a path, so unrelated programs can find it. **`mkfifo`** makes one:

```console runnable
$ mkfifo pipe; ls -l pipe
prw-r--r-- 1 learner learner 0 Nov  7 04:45 pipe
```

The `p` at the start says what it is, and the size is 0 because nothing is kept in the filesystem. The data goes through the kernel's buffer. Reading from one waits until something writes:

```console runnable
$ (sleep 0.3; echo "over the fifo" > pipe) & cat pipe; wait
[1] 13006
over the fifo
```

The rule that catches people: **opening a FIFO waits for the other end**. `cat pipe` does not get as far as reading until a writer opens it, and a writer waits the same way for a reader. So a script that writes to a FIFO with no reader appears to hang, and it is not broken. It is waiting. Once the writer closes, the reader gets the end of the file. The data is gone once it is read: a FIFO is a line, not a file.

```quiz
id: ip-fifo
question: "A script runs `echo done > /run/app/status`, where that path is a FIFO, and hangs. Why?"
options:
  - text: "Nothing has the FIFO open for reading, and opening it to write waits until something does"
    correct: true
  - "The FIFO's buffer is full"
  - "`echo` cannot write to a FIFO"
explain: "`open` blocks on a FIFO until both ends are open. The hang is in the `> path`, before `echo` has written a byte. A reader, such as `cat /run/app/status`, lets it through."
```

## Unix sockets

A **Unix socket** has a path too, but it carries data both ways, and many clients can connect to one server. That makes it the normal door between a client and a server on one machine: Docker's `docker.sock`, a database's socket, the system's D-Bus. This Python program listens on one, and answers once in capitals:

```sh runnable
cd ~/lab/inside/ipc
cat > upper.py <<'PY'
import os, socket
try:
    os.unlink("s.sock")
except FileNotFoundError:
    pass
s = socket.socket(socket.AF_UNIX)
s.bind("s.sock")
s.listen()
c, _ = s.accept()
c.send(c.recv(100).upper())
c.close()
PY
setsid -f python3 upper.py < /dev/null > /dev/null 2>&1
```

It shows up as a file, of a type of its own, and in the lists of sockets:

```console runnable
$ sleep 1; ls -l s.sock
srwxr-xr-x 1 learner learner 0 Nov  7 04:45 s.sock

$ ss -xl | grep -E "State|s.sock" | cut -c1-110
Netid State  Recv-Q Send-Q Local Address:Port     Peer Address:Port
u_str LISTEN 0      128           s.sock 10600591            * 0

$ lsof -U 2>/dev/null | grep s.sock | cut -c1-100
python3 13021 learner 3u  unix 0x0000000000000000      0t0 10600591 s.sock type=STREAM (LISTEN)
```

- **`s`** at the start of the mode says it is a socket.
- **`ss -x`** lists Unix sockets, and `-l` only those listening. `u_str` is a stream socket, like TCP. `10517481` is its inode.
- **`lsof -U`** lists Unix sockets with their processes, so it says who is behind one.

The file's permissions decide who may connect, which is how `docker.sock` is limited to one group. To talk to it from the shell, use **`nc -U`**:

```console runnable
$ echo hello | nc -U s.sock; echo
HELLO

```

The file is only a name to connect through. No data goes into it, and the server must remove it before binding again, which is what the `os.unlink` is for. *Sockets and ports* has more about the TCP kind.

## System V IPC

The oldest shared memory, semaphores and message queues come from System V UNIX. They do not appear in the filesystem. The kernel keeps them in a table of its own, identified by a number, and they stay until they are removed or the machine restarts, even when every process that used them has gone. **`ipcs`** lists them:

```console runnable
$ ipcs

------ Message Queues --------
key        msqid      owner      perms      used-bytes   messages

------ Shared Memory Segments --------
key        shmid      owner      perms      bytes      nattch     status

------ Semaphore Arrays --------
key        semid      owner      perms      nsems

```

There are none yet. **`ipcmk`** makes one of each, which programs would do with `shmget`, `semget` and `msgget`:

```console runnable
$ ipcmk -M 1M; ipcmk -S 3; ipcmk -Q
Shared memory id: 7
Semaphore id: 1
Message queue id: 1

$ ipcs

------ Message Queues --------
key        msqid      owner      perms      used-bytes   messages
0x1d1c0cb2 1          learner    644        0            0

------ Shared Memory Segments --------
key        shmid      owner      perms      bytes      nattch     status
0x9d0fcf59 7          learner    644        1048576    0

------ Semaphore Arrays --------
key        semid      owner      perms      nsems
0x0c177b88 1          learner    644        3

```

- **`key`**: the number processes agree on in advance, to find the same object.
- **`shmid`**, **`semid`**, **`msqid`**: the kernel's number for it.
- **`perms`**: permissions, as on a file, so another user's process may be refused.
- **`bytes`**, **`nsems`**, **`used-bytes`**, **`messages`**: its size, and how full it is.
- **`nattch`**: how many processes have the shared memory mapped. **0 with a size is what a leak looks like**: nobody is using it, and it still takes up memory.

`ipcs -p` says who made it and who last used it, and `-l` prints the limits:

```console runnable
$ ipcs -m -p

------ Shared Memory Creator/Last-op PIDs --------
shmid      owner      cpid       lpid
7          learner    13091      0

$ ipcs -l | sed -n 1,8p

------ Messages Limits --------
max queues system wide = 32000
max size of message (bytes) = 8192
default max size of queue (bytes) = 16384

------ Shared Memory Limits --------
max number of segments = 4096
```

**`lsipc`** is the newer command from `util-linux`, with the columns you ask for. With no options it reports what is used against each limit:

```console runnable
$ lsipc
RESOURCE DESCRIPTION                                               LIMIT USED  USE%
MSGMNI   Number of System V message queues                         32000    1 0.00%
MSGMAX   Max size of System V message (bytes)                         8K    -     -
MSGMNB   Default max size of System V queue (bytes)                  16K    -     -
MQUMNI   Number of POSIX message queues                              256    0 0.00%
MQUMAX   Max size of POSIX message (bytes)                            8K    -     -
MQUMNB   Number of messages in POSIX message queue                    10    -     -
SHMMNI   Shared memory segments                                     4096    1 0.02%
SHMALL   Shared memory pages                        18446744073692774399  256 0.00%
SHMMAX   Max size of shared memory segment (bytes)                   16E    -     -
SHMMIN   Min size of shared memory segment (bytes)                    1B    -     -
SEMMNI   Number of semaphore identifiers                           32000    1 0.00%
SEMMNS   Total number of semaphores                           1024000000    3 0.00%
SEMMSL   Max semaphores per semaphore set.                         32000    -     -
SEMOPM   Max number of operations per semop(2)                       500    -     -
SEMVMX   Semaphore max value                                       32767    -     -

$ lsipc -m -o KEY,ID,PERMS,OWNER,SIZE,NATTCH
KEY        ID     PERMS   OWNER SIZE NATTCH
0x9d0fcf59 7  rw-r--r-- learner   1M      0
```

A database that dies without cleaning up can leave segments behind, and the next start fails because the limit is reached or the key is taken. **`ipcrm`** removes them: `ipcrm -m ID` one segment, `-s` a semaphore set, `-q` a queue, and `--all=shm` every one of a kind that you may touch:

```console runnable
$ ipcrm --all=shm; ipcrm --all=sem; ipcrm --all=msg; ipcs -a | grep -c learner
0
```

A segment still attached is only marked for removal, and goes when its last process lets go.

```quiz
id: ip-nattch
question: "`ipcs -m` shows a 2 GB segment with `nattch` 0, owned by a database that is stopped. What does that mean?"
options:
  - text: "Nothing has it mapped, and it still holds the memory until someone removes it with `ipcrm`"
    correct: true
  - "It was freed when the database stopped, and `ipcs` shows old data"
  - "It takes up no memory while `nattch` is 0"
explain: "System V objects live in the kernel, past the end of the process that made them. Nothing frees it until `ipcrm` or a restart."
```

## POSIX shared memory

The newer interface, `shm_open`, gives shared memory a name and makes it a file. On Linux these live in a tmpfs at **`/dev/shm`**, so ordinary tools work on them:

```console runnable
$ df -h /dev/shm | cut -c1-60; ls -ld /dev/shm
Filesystem      Size  Used Avail Use% Mounted on
shm              64M     0   64M   0% /dev/shm
drwxrwxrwt 2 root root 40 Nov  7 04:25 /dev/shm
```

Python's `multiprocessing` uses this. Make a segment and put five bytes in it, then read it from outside as a file:

```sh runnable
cd ~/lab/inside/ipc
cat > shmw.py <<'PY'
from multiprocessing import shared_memory
s = shared_memory.SharedMemory(name='demo', create=True, size=4096, track=False)
s.buf[:5] = b'hello'
s.close()
PY
python3 shmw.py
```

```console runnable
$ ls -l /dev/shm/demo; head -c 5 /dev/shm/demo; echo; rm /dev/shm/demo
-rw------- 1 learner learner 4096 Nov  7 04:45 /dev/shm/demo
hello
```

So cleaning up is `rm`, and `du -h /dev/shm` shows the total. In a container this folder is small, 64 MB by default here. A program that needs more, such as a browser or PostgreSQL, fails oddly until the limit is raised.

## Which one

| You need | Use |
|---|---|
| to feed one program from another | a pipe |
| the same, between unrelated programs | a FIFO |
| a client and a server on one machine | a Unix socket |
| a lot of data, with the fewest copies | shared memory, with a semaphore or lock around it |
| to reach another machine | a TCP socket: none of the others cross one |

The last row is the reason so many services use sockets everywhere: moving from a Unix socket to TCP changes one line.

## The commands in this lesson

| Command | What it does |
|---|---|
| `mkfifo PATH` | makes a named pipe |
| `ss -xl` | lists listening Unix sockets |
| `lsof -U` | lists Unix sockets, with their processes |
| `nc -U PATH` | connects to a Unix socket |
| `ipcs`, `ipcs -m -p`, `ipcs -l` | System V objects; who uses them; the limits |
| `ipcmk -M SIZE`, `-S N`, `-Q` | makes a segment, a semaphore set, a queue |
| `lsipc`, `lsipc -m -o COLS` | usage against limits; chosen columns |
| `ipcrm -m ID`, `-s`, `-q` | removes one object |
| `ipcrm --all=shm` | removes every one of a kind |
| `ls /dev/shm` | POSIX shared memory, as files |

```mistakes
- **Treating a hung FIFO write as a bug.** It is waiting for a reader. Start one, or open it read-write if that is what you meant.
- **Expecting data to stay in a FIFO or a socket file.** The file is only a name. Nothing is stored there, and `cat s.sock` fails.
- **Deleting a socket file and thinking the server has stopped.** The server keeps running, with no way for new clients to reach it. Stop the server first.
- **Binding to a socket path that already exists.** It fails with `Address already in use`, even with no server. Remove it first, as `upper.py` does.
- **Leaving `nattch 0` segments behind.** They hold memory until they are removed. A crashed database is the usual cause.
- **Trusting `free` to tell you about `/dev/shm`.** Its contents are counted as shared memory, and count against both the tmpfs's size and the machine's memory.
```

## Practice

```task
id: ip-send
title: Send a line through a FIFO
goal: |
  A program is reading `~/lab/inside/ipc/inbox`, which should be a named pipe, and it copies whatever arrives to `received.txt` in the same folder. The pipe has not been made yet, and the program waits for it. Make the named pipe, and send it the line `ping`.
setup: |
  mkdir -p /home/learner/lab/inside/ipc
  cd /home/learner/lab/inside/ipc
  pkill -u learner -x reader
  rm -f inbox received.txt
  printf '%s\n' '#!/bin/bash' 'until [ -p inbox ]; do sleep 0.2; done' 'while :; do cat inbox >> received.txt; done' > reader
  chmod 755 reader
  setsid -f ./reader < /dev/null > /dev/null 2>&1
hints:
  - '`mkfifo inbox` makes it.'
  - '`echo ping > inbox` writes to it. It goes through as soon as the reader has opened the other end.'
checks:
  - name: inbox is a named pipe
    run: |
      if [ -p /home/learner/lab/inside/ipc/inbox ]; then echo fifo; else echo not a fifo; fi
    expect: fifo
  - name: the line arrived
    run: |
      f=/home/learner/lab/inside/ipc/received.txt
      for i in $(seq 50); do grep -qx ping "$f" 2>/dev/null && break; sleep 0.1; done
      cat "$f" 2>&1
    expect: ping
solution: |
  cd ~/lab/inside/ipc
  mkfifo inbox
  ls -l inbox
  echo ping > inbox
```

```task
id: ip-clean
title: Remove the leftover segment
goal: |
  A program has left a shared memory segment behind, with nothing attached, and a semaphore set that something still needs. Remove the shared memory segment, and leave the semaphore set.
setup: |
  ipcrm --all=shm > /dev/null 2>&1
  ipcrm --all=sem > /dev/null 2>&1
  ipcmk -M 2M > /dev/null
  ipcmk -S 1 > /dev/null
hints:
  - '`ipcs -m` lists the segments, and `shmid` is the second column.'
  - '`ipcrm -m ID` removes one.'
checks:
  - name: no shared memory segment is left
    run: |
      ipcs -m | grep -c learner
    expect: "0"
  - name: the semaphore set is still there
    run: |
      [ "$(ipcs -m | grep -c learner)" = 0 ] && ipcs -s | grep -c learner
    expect: "1"
solution: |
  ipcs -m
  ipcrm -m "$(ipcs -m | awk '/learner/ { print $2 }')"
  ipcs -m
```

```task
id: ip-socket
title: Ask a Unix socket
goal: |
  A server is listening on `~/lab/inside/ipc/time.sock`. Send it the word `version`, and save what it answers to `~/lab/inside/ipc/answer.txt`.
setup: |
  mkdir -p /home/learner/lab/inside/ipc
  cd /home/learner/lab/inside/ipc
  # the server's name goes through a variable: pkill -f reads every command line, this setup's own
  # sh -c too, and a name written out here would match it and stop the setup
  srv=sock-server
  pkill -u learner -f "python3 $srv"
  rm -f answer.txt time.sock
  printf '%s\n' 'import os, socket' 's = socket.socket(socket.AF_UNIX)' 's.bind("time.sock")' 's.listen()' 'while True:' '    c, _ = s.accept()' '    w = c.recv(100).strip()' '    c.send(b"server 4.2\n" if w == b"version" else b"unknown\n")' '    c.close()' > "$srv.py"
  setsid -f python3 "$srv.py" < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do [ -S time.sock ] && break; sleep 0.1; done
hints:
  - '`nc -U PATH` connects to a Unix socket.'
  - 'Pipe the word into it, and send its output to the file.'
checks:
  - name: answer.txt holds the server's answer
    run: |
      cat /home/learner/lab/inside/ipc/answer.txt 2>&1
    expect: server 4.2
solution: |
  cd ~/lab/inside/ipc
  ls -l time.sock
  echo version | nc -U time.sock > answer.txt
  cat answer.txt
```
