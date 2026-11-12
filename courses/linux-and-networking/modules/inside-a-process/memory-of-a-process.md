---
id: memory-of-a-process
title: "The memory of a process"
summary: "What a process's memory is made of: its map in /proc and pmap, the segments a program brings and the ones it gets at run time, why allocating memory uses almost none until it is touched, and the difference between virtual, resident, shared and proportional memory."
minutes: 40
objectives:
  - Read each column of `/proc/PID/maps` and `pmap`, and find the code, data, heap, stack and libraries in them
  - Tell virtual size (`VSZ`) from resident size (`RSS`), and show that allocated memory uses none until it is touched
  - Read `pmap -x` and `/proc/PID/smaps`, and tell shared memory from private and dirty from clean
  - Say what `Pss` is, and why adding up every process's `RSS` counts too much
  - Read a program's own segments with `size`
sources:
  - title: "proc_pid_maps(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_maps.5.html
  - title: "proc_pid_smaps(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_smaps.5.html
  - title: "proc_pid_status(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_status.5.html
  - title: "pmap(1)"
    url: https://man7.org/linux/man-pages/man1/pmap.1.html
  - title: "mmap(2)"
    url: https://man7.org/linux/man-pages/man2/mmap.2.html
  - title: "size(1)"
    url: https://man7.org/linux/man-pages/man1/size.1.html
resources:
  - title: "The kernel's documentation: /proc"
    url: https://docs.kernel.org/filesystems/proc.html
    kind: docs
    note: "The kernel's own description of maps, smaps and every field of them."
---

## An address space of its own

Each process believes it has the machine's memory to itself. The addresses it uses are **virtual**: the kernel and the CPU turn each one into a place in real memory, a page of 4 KiB at a time, and two processes can use the same address for different things. This lesson reads what a process's addresses are made of.

It runs in the node. Here is a small C program whose memory you can predict. It holds a variable with a value, an array of zeros, a variable on the stack and 64 MiB from `malloc`. It prints where each one is, waits until a file called `go` exists, writes to 16 of the 64 MiB, and then sleeps:

```sh runnable
mkdir -p ~/lab/inside/memory; cd ~/lab/inside/memory
cat > hog.c <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int ready[1000];                         /* zero at start: the bss */
int counted = 41;                        /* has a value: the data segment */
int main(void) {
  size_t mb = 64;
  char *p = malloc(mb * 1024 * 1024);
  char stackvar = 0;
  printf("code  %p\ndata  %p\nbss   %p\nheap  %p\nstack %p\n", (void *)main, (void *)&counted, (void *)ready, (void *)p, (void *)&stackvar);
  fflush(stdout);
  while (access("go", F_OK) != 0) sleep(1);  /* wait until told */
  memset(p, 1, 16 * 1024 * 1024);        /* touch 16 of the 64 */
  puts("touched 16 MiB");
  fflush(stdout);
  sleep(600);
  return 0;
}
C
gcc -O0 -o hog hog.c
```

## What a program brings

The program file itself holds three parts of the memory it will use, and **`size`** reads them from it:

```console runnable
$ size hog
   text	   data	    bss	    dec	    hex	filename
   2635	    732	   4008	   7375	   1ccf	hog
```

- **`text`**: the machine code and constants. The same for every run, and it never changes.
- **`data`**: variables that start with a value, such as `counted`. They are stored in the file.
- **`bss`**: variables that start at zero, such as `ready`, which at 1000 integers is most of the 4008. The file needs only their size, not their bytes.
- **`dec`**, **`hex`**: the total, in decimal and hex.

Nothing here is the 64 MiB: `malloc` does not run until the program does.

## The map

Run it, in the background, and read what it printed:

```console runnable
$ setsid -f ./hog > hog.out 2>&1 < /dev/null

$ pid=$(pgrep -x hog); cat hog.out
code  0xaaaacaae0a68
data  0xaaaacab00010
bss   0xaaaacab00020
heap  0xffff8e4cf010
stack 0xffffd0c0ca37
```

The addresses change each run. The kernel places things at random on purpose, to make attacks harder, which is called **ASLR**. The order and the rough places stay the same. **`/proc/PID/maps`** is the kernel's list of what is at each address:

```console runnable
$ cat /proc/$pid/maps
aaaacaae0000-aaaacaae1000 r-xp 00000000 00:4d 95742                      /home/learner/lab/inside/memory/hog
aaaacaaff000-aaaacab00000 r--p 0000f000 00:4d 95742                      /home/learner/lab/inside/memory/hog
aaaacab00000-aaaacab01000 rw-p 00010000 00:4d 95742                      /home/learner/lab/inside/memory/hog
aaaad6d29000-aaaad6e00000 rw-p 00000000 00:00 0                          [heap]
ffff8e4cf000-ffff924d0000 rw-p 00000000 00:00 0
ffff924d0000-ffff92679000 r-xp 00000000 00:4d 5696                       /usr/lib/aarch64-linux-gnu/libc.so.6
ffff92679000-ffff9268d000 ---p 001a9000 00:4d 5696                       /usr/lib/aarch64-linux-gnu/libc.so.6
ffff9268d000-ffff92690000 r--p 001ad000 00:4d 5696                       /usr/lib/aarch64-linux-gnu/libc.so.6
ffff92690000-ffff92692000 rw-p 001b0000 00:4d 5696                       /usr/lib/aarch64-linux-gnu/libc.so.6
ffff92692000-ffff9269e000 rw-p 00000000 00:00 0
ffff926a1000-ffff926cb000 r-xp 00000000 00:4d 5676                       /usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1
ffff926d9000-ffff926db000 rw-p 00000000 00:00 0
ffff926db000-ffff926dd000 r--p 00000000 00:00 0                          [vvar]
ffff926dd000-ffff926df000 r-xp 00000000 00:00 0                          [vdso]
ffff926df000-ffff926e1000 r--p 0002e000 00:4d 5676                       /usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1
ffff926e1000-ffff926e2000 rw-p 00030000 00:4d 5676                       /usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1
ffff926e2000-ffff926e3000 rw-p 00000000 00:00 0
ffffd0bed000-ffffd0c0e000 rw-p 00000000 00:00 0                          [stack]
```

Each line is one **mapping**, a run of addresses that are all the same kind of thing:

- **`aaaadb4f0000-aaaadb4f1000`**: its start and end addresses. Compare `hog.out`: `code` falls in the first line, and `data` and `bss` in the third.
- **`r-xp`**: its permissions, read, write and execute, and `p` for private, meaning a write here is this process's own and never reaches the file. `s` would be shared.
- **`00000000`**: where in the file it starts.
- **`00:4d 62346`**: the device and the inode of the file.
- **the last column**: the file, or a name in brackets, or nothing for plain memory.

Read from the top:

| Line | What it is |
|---|---|
| `hog`, `r-xp` | the program's code, executable and never written |
| `hog`, `r--p` | its constants, and data the linker set up and then made read-only |
| `hog`, `rw-p` | `data` and `bss`, the variables |
| `[heap]` | small allocations from `malloc`, grown with `brk` |
| no name, 64 MiB | the large `malloc`: `heap` in `hog.out` falls here |
| `libc.so.6`, four lines | the C library: code, a guard with no access, read-only data, variables |
| `ld-linux…` | the dynamic linker, in the same pattern |
| `[vvar]`, `[vdso]` | the kernel's own page of fast calls, such as reading the clock with no system call |
| `[stack]` | the stack, where function calls keep their variables |

A `malloc` this big does not use the heap: `glibc` asks the kernel for a mapping of its own, with `mmap`, and hands that back. That is why it has no name in the list.

```figure process-memory-map
A process's memory, from low addresses at the top to high ones at the bottom. The program file brings three parts: text, the code, read and execute; read-only data; and data and bss, the variables, read and write. Above them the heap grows upward with brk, for small allocations. Far above that are large allocations, each a mapping of its own from mmap with no name, and then the libraries, libc.so.6 and ld-linux, each with code, read-only data and variables. Then the kernel's own pages, vvar and vdso. At the top the stack grows downward. Between them are large gaps with no pages behind them. Addresses are virtual: a page in memory is what RSS counts.
```

## The same thing, added up

**`pmap`** prints that list with a size for each line:

```console runnable
$ pmap $pid
17900:   ./hog
0000aaaacaae0000      4K r-x-- hog
0000aaaacaaff000      4K r---- hog
0000aaaacab00000      4K rw--- hog
0000aaaad6d29000    860K rw---   [ anon ]
0000ffff8e4cf000  65540K rw---   [ anon ]
0000ffff924d0000   1700K r-x-- libc.so.6
0000ffff92679000     80K ----- libc.so.6
0000ffff9268d000     12K r---- libc.so.6
0000ffff92690000      8K rw--- libc.so.6
0000ffff92692000     48K rw---   [ anon ]
0000ffff926a1000    168K r-x-- ld-linux-aarch64.so.1
0000ffff926d9000      8K rw---   [ anon ]
0000ffff926db000      8K r----   [ anon ]
0000ffff926dd000      8K r-x--   [ anon ]
0000ffff926df000      8K r---- ld-linux-aarch64.so.1
0000ffff926e1000      4K rw--- ld-linux-aarch64.so.1
0000ffff926e2000      4K rw---   [ anon ]
0000ffffd0bed000    132K rw---   [ stack ]
 total            68600K
```

**`[ anon ]`** is **anonymous** memory, which no file backs. The 65540K line is the 64 MiB and 4 KiB for `malloc`'s own notes. The total, 69244K, is what `ps` calls `VSZ`:

```console runnable
$ ps -o pid,vsz,rss,comm -p $pid
    PID    VSZ   RSS COMMAND
  17900  68600  1352 hog
```

Now the point of this lesson. The program has 67 MiB of addresses. It is using 1.3 MiB.

- **`VSZ`**, virtual size: every address the process has been given. It is a promise.
- **`RSS`**, resident set size: the pages that are actually in memory.

Allocating gives you addresses. The kernel gives a real page only when you first touch one, which is called **demand paging**. The 64 MiB are not in `RSS` at all yet, since this program has not written to them.

## Touch it

Now create the file it is waiting for, so that it writes to 16 of the 64 MiB, and read again:

```console runnable
$ touch go; until grep -q touched hog.out; do sleep 1; done; ps -o pid,vsz,rss,comm -p $pid
    PID    VSZ   RSS COMMAND
  17900  68600 17736 hog
```

`VSZ` has not moved, and `RSS` has gone up by 16 MiB. The rest of the 64 MiB still use nothing, and may never. That is why a program can have a `VSZ` of gigabytes and be no problem at all, and why **`RSS` is the number to look at**. The kernel promising more than it has is called **overcommit**, which *Memory and swap* comes back to.

**`pmap -x`** splits that per line:

```console runnable
$ pmap -x $pid
17900:   ./hog
Address           Kbytes     RSS   Dirty Mode  Mapping
0000aaaacaae0000       4       4       4 r-x-- hog
0000aaaacaaff000       4       4       4 r---- hog
0000aaaacab00000       4       4       4 rw--- hog
0000aaaad6d29000     860       8       8 rw---   [ anon ]
0000ffff8e4cf000   65540   16388   16388 rw---   [ anon ]
0000ffff924d0000    1700    1084       0 r-x-- libc.so.6
0000ffff92679000      80       0       0 ----- libc.so.6
0000ffff9268d000      12      12      12 r---- libc.so.6
0000ffff92690000       8       8       8 rw--- libc.so.6
0000ffff92692000      48      16      16 rw---   [ anon ]
0000ffff926a1000     168     168       0 r-x-- ld-linux-aarch64.so.1
0000ffff926d9000       8       8       8 rw---   [ anon ]
0000ffff926db000       8       0       0 r----   [ anon ]
0000ffff926dd000       8       4       0 r-x--   [ anon ]
0000ffff926df000       8       8       8 r---- ld-linux-aarch64.so.1
0000ffff926e1000       4       4       4 rw--- ld-linux-aarch64.so.1
0000ffff926e2000       4       4       4 rw---   [ anon ]
0000ffffd0bed000     132      12      12 rw---   [ stack ]
---------------- ------- ------- -------
total kB           68600   17736   16480
```

- **`Kbytes`** is the mapping's size, and **`RSS`** how much of it is in memory.
- **`Dirty`** is how much has been written. Clean pages can be thrown away, since they can be read again from the file. Dirty ones cannot, and without swap they must stay in memory.

So the 16 MiB line has 16388K resident, all of it dirty. `libc.so.6`'s code has 1084K resident and none dirty: the kernel read it from the file, and it can drop it at any moment and read it again.

```quiz
id: mm-vsz
question: "`ps` shows a process with a `VSZ` of 8 GB and an `RSS` of 200 MB on a machine with 4 GB of memory. What is going on?"
options:
  - text: "Nothing wrong: it has been given 8 GB of addresses, and only 200 MB of them are in memory"
    correct: true
  - "It is using 8 GB, and the rest is in swap"
  - "`ps` is wrong: a process cannot have more `VSZ` than the machine has memory"
explain: "`VSZ` counts addresses, and costs nothing until they are touched. `RSS` is what is in memory. Swapped pages are a third figure, in `/proc/PID/smaps`."
```

```quiz
id: mm-dirty
question: "Under memory pressure, which pages can the kernel simply drop, with no swap at all?"
options:
  - text: "Clean pages backed by a file, such as a library's code: it can read them again"
    correct: true
  - "Dirty anonymous pages, such as what `malloc` handed out and the program wrote to"
  - "Every page in a process's `[stack]`"
explain: "A clean page from a file is a copy of what is on disk, so dropping it loses nothing. Dirty anonymous memory exists nowhere else, so it must stay or go to swap."
```

## Shared memory

A library's code is the same for every process, so the kernel keeps one copy and maps it into all of them. Each of those processes counts that copy in its `RSS`, so **adding up `RSS` over all processes counts shared pages many times** and can give more than the machine has. **`/proc/PID/smaps`** breaks down each mapping, with the fields that tell them apart. The block for `libc.so.6`'s code:

```console runnable
$ grep -A 20 -m1 libc.so.6 /proc/$pid/smaps
ffff924d0000-ffff92679000 r-xp 00000000 00:4d 5696                       /usr/lib/aarch64-linux-gnu/libc.so.6
Size:               1700 kB
KernelPageSize:        4 kB
MMUPageSize:           4 kB
Rss:                1084 kB
Pss:                  36 kB
Pss_Dirty:             0 kB
Shared_Clean:       1084 kB
Shared_Dirty:          0 kB
Private_Clean:         0 kB
Private_Dirty:         0 kB
Referenced:         1084 kB
Anonymous:             0 kB
KSM:                   0 kB
LazyFree:              0 kB
AnonHugePages:         0 kB
ShmemPmdMapped:        0 kB
FilePmdMapped:         0 kB
Shared_Hugetlb:        0 kB
Private_Hugetlb:       0 kB
Swap:                  0 kB
```

- **`Size`**, **`Rss`**: as in `pmap`.
- **`Shared_Clean`**: pages other processes also have mapped, unchanged. All 1084K of this one.
- **`Private_Dirty`**: pages only this process has, written to. This is the memory that would truly come back if it ended.
- **`Pss`**, **proportional set size**: each page divided by the number of processes sharing it. 1084K of `Rss` is only 45K of `Pss`, which means about 24 processes on this machine share these pages.
- **`Anonymous`**, **`Swap`**: no file behind it, and how much of it has gone to swap.

**`Pss`** is the fair number, since adding it up over every process does give the real total. `smaps_rollup` is the sum for the whole process, so you need not add it up yourself:

```console runnable
$ cat /proc/$pid/smaps_rollup
aaaacaae0000-ffffd0c0e000 ---p 00000000 00:00 0                          [rollup]
Rss:               17736 kB
Pss:               16522 kB
Pss_Dirty:         16480 kB
Pss_Anon:          16476 kB
Pss_File:             46 kB
Pss_Shmem:             0 kB
Shared_Clean:       1256 kB
Shared_Dirty:          0 kB
Private_Clean:         0 kB
Private_Dirty:     16480 kB
Referenced:        17736 kB
Anonymous:         16476 kB
KSM:                   0 kB
LazyFree:              0 kB
AnonHugePages:         0 kB
ShmemPmdMapped:        0 kB
FilePmdMapped:         0 kB
Shared_Hugetlb:        0 kB
Private_Hugetlb:       0 kB
Swap:                  0 kB
SwapPss:               0 kB
Locked:                0 kB
```

So this program would give back 16480 kB if it ended, its `Private_Dirty`. Its `Rss` of 17724 kB overstates that by the libraries it shares. `/proc/PID/status` carries a shorter version, which splits `RSS` by kind:

```console runnable
$ grep -E 'VmSize|VmRSS|RssAnon|RssFile|RssShmem' /proc/$pid/status
VmSize:	   68600 kB
VmRSS:	   17736 kB
RssAnon:	   16476 kB
RssFile:	    1260 kB
RssShmem:	       0 kB
```

`VmSize` is `VSZ` and `VmRSS` is `RSS`. `RssAnon` is memory only the process can give back, `RssFile` is pages of files such as the libraries, and `RssShmem` is shared memory, the kind *Interprocess communication* makes.

```quiz
id: mm-pss
question: "Ten processes each map the same 10 MB library, all of it in memory. What are each one's `Rss` and `Pss` for that library?"
options:
  - text: "`Rss` 10 MB, `Pss` 1 MB"
    correct: true
  - "`Rss` 1 MB, `Pss` 10 MB"
  - "`Rss` 1 MB, `Pss` 1 MB"
explain: "`Rss` counts every page a process has mapped and in memory, shared or not. `Pss` divides each page by the number of processes sharing it, so the ten `Pss` figures add up to the real 10 MB."
```

Finish by ending it:

```sh runnable
pkill -x hog
```

## The commands in this lesson

| Command | What it does |
|---|---|
| `size FILE` | a program's `text`, `data` and `bss` |
| `cat /proc/PID/maps` | every mapping: addresses, permissions, file |
| `pmap PID`, `pmap -x PID` | the same with sizes; with `RSS` and dirty |
| `ps -o vsz,rss` | virtual and resident size |
| `cat /proc/PID/smaps` | each mapping's shared, private and `Pss` figures |
| `cat /proc/PID/smaps_rollup` | those figures added up |
| `grep Rss /proc/PID/status` | the short version, split by kind |

```mistakes
- **Reading `VSZ` as memory use.** It counts addresses, most of them never touched. Read `RSS`, or `Pss` to be fair about sharing.
- **Adding up `RSS` for a server's workers.** Forty workers that share most of their pages can add up to more than the machine has. Add up `Pss`.
- **Expecting `malloc` to fail when memory is short.** It usually succeeds, since it hands out addresses. The trouble comes at the touch, from the OOM killer.
- **Expecting freed memory to lower `RSS` at once.** `free` gives small blocks back to the program's own allocator, not to the kernel. Large ones, from `mmap`, do go back.
- **Comparing addresses between runs.** ASLR moves everything each time. Compare the mappings' names and sizes.
```

## Practice

```task
id: mm-rss
title: Virtual against resident
goal: |
  A program called `reserve` is running. It has allocated a lot of memory and touched only some of it. Write its virtual size and its resident size in KiB to `~/lab/inside/memory/sizes.txt`, on one line, virtual first, separated by a space, then write to `~/lab/inside/memory/verdict.txt` the one word `virtual` or `resident`: whichever of the two says how much memory it is really using.
setup: |
  mkdir -p /home/learner/lab/inside/memory
  cd /home/learner/lab/inside/memory
  rm -f sizes.txt verdict.txt
  pkill -u learner -x reserve
  printf '%s\n' '#include <stdlib.h>' '#include <string.h>' '#include <unistd.h>' 'int main(void) {' '  char *p = malloc(200 * 1024 * 1024);' '  memset(p, 1, 8 * 1024 * 1024);' '  pause();' '  return 0;' '}' > reserve.c
  gcc -o reserve reserve.c
  setsid -f ./reserve < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do [ "$(ps -o rss= -C reserve 2>/dev/null | tr -d ' ')" -gt 8000 ] 2>/dev/null && break; sleep 0.1; done
hints:
  - '`ps -o vsz=,rss= -C reserve` prints the two numbers, with no heading.'
  - 'Allocating gives addresses. Pages are real only once they are touched.'
checks:
  - name: sizes.txt holds the virtual and resident sizes
    run: |
      cd /home/learner/lab/inside/memory
      if [ ! -s sizes.txt ]; then echo no sizes.txt; exit; fi
      read -r v r < sizes.txt
      cv=$(ps -o vsz= -C reserve | tr -d ' ')
      if [ "$v" = "$cv" ] && [ "$r" -gt 8000 ] && [ "$r" -lt 20000 ]; then echo right; else echo "read $v $r, the process is at $cv $(ps -o rss= -C reserve)"; fi
    expect: right
  - name: verdict.txt says resident
    run: |
      cat /home/learner/lab/inside/memory/verdict.txt 2>&1
    expect: resident
solution: |
  cd ~/lab/inside/memory
  ps -o vsz=,rss= -C reserve | awk '{ print $1, $2 }' > sizes.txt
  echo resident > verdict.txt
  cat sizes.txt verdict.txt
```

```task
id: mm-private
title: What would it give back?
goal: |
  A program called `reserve` is running, with the same memory as in the last task. Write to `~/lab/inside/memory/private.txt` how many kB it would give back if it ended: its `Private_Dirty` from the rollup, as a bare number.
setup: |
  mkdir -p /home/learner/lab/inside/memory
  cd /home/learner/lab/inside/memory
  rm -f private.txt
  pkill -u learner -x reserve
  printf '%s\n' '#include <stdlib.h>' '#include <string.h>' '#include <unistd.h>' 'int main(void) {' '  char *p = malloc(200 * 1024 * 1024);' '  memset(p, 1, 8 * 1024 * 1024);' '  pause();' '  return 0;' '}' > reserve.c
  gcc -o reserve reserve.c
  setsid -f ./reserve < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do [ "$(ps -o rss= -C reserve 2>/dev/null | tr -d ' ')" -gt 8000 ] 2>/dev/null && break; sleep 0.1; done
hints:
  - '`/proc/PID/smaps_rollup` has the sum for the whole process.'
  - '`awk ''/^Private_Dirty/ { print $2 }''` prints the number from its line.'
checks:
  - name: private.txt holds the rollup's Private_Dirty
    run: |
      cd /home/learner/lab/inside/memory
      if [ ! -s private.txt ]; then echo no private.txt; exit; fi
      w=$(awk '/^Private_Dirty/ { print $2 }' /proc/"$(pgrep -x reserve)"/smaps_rollup)
      g=$(cat private.txt)
      if [ "$g" -ge "$((w - 64))" ] && [ "$g" -le "$((w + 64))" ]; then echo right; else echo "private.txt says $g, the rollup says $w"; fi
    expect: right
solution: |
  cd ~/lab/inside/memory
  awk '/^Private_Dirty/ { print $2 }' /proc/"$(pgrep -x reserve)"/smaps_rollup > private.txt
  cat private.txt
```
