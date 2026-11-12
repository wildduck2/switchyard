---
id: shared-libraries
title: "Shared libraries"
summary: "How a program finds its libraries when it starts: what it asks for and who looks, the real name, soname and link name, the order of the search, the cache that ldconfig builds, and how to read and override all of it."
minutes: 45
objectives:
  - List what a program needs with `ldd` and `readelf -d`, and fix a program that says it cannot open a shared object
  - Tell a library's real name, soname and link name apart
  - Give the order the dynamic linker searches in, and use `LD_LIBRARY_PATH`, `RUNPATH` and `LD_DEBUG`
  - Add a folder to the system's search with `/etc/ld.so.conf.d` and `ldconfig`, and read the cache with `ldconfig -p`
  - Replace a function with `LD_PRELOAD`, list a running process's libraries with `pldd`, and read a file's symbols with `nm`, `objdump` and `strings`
sources:
  - title: "ld.so(8)"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
  - title: "ldconfig(8)"
    url: https://man7.org/linux/man-pages/man8/ldconfig.8.html
  - title: "ldd(1)"
    url: https://man7.org/linux/man-pages/man1/ldd.1.html
  - title: "pldd(1)"
    url: https://man7.org/linux/man-pages/man1/pldd.1.html
  - title: "readelf(1)"
    url: https://man7.org/linux/man-pages/man1/readelf.1.html
  - title: "LPIC-1 objective 102.3: Manage shared libraries"
    url: https://www.lpi.org/our-certifications/exam-101-objectives/
resources:
  - title: "How To Write Shared Libraries, by Ulrich Drepper"
    url: https://www.akkadia.org/drepper/dsohowto.pdf
    kind: reference
    note: "The long version, by a glibc author: what the linker does when a library is loaded, and what it costs."
---

## A library in every program

Almost no program holds all its own code. The C library alone, with `printf`, `malloc` and the wrappers for every system call, would be copied into each program on the machine. So programs are **dynamically linked**: they hold their own code and a list of what they need, and the libraries are found and loaded each time the program starts. The last lesson saw the result, `libc.so.6` in every process's memory map.

**`ldd`** prints what a program needs and where each one will come from:

```console runnable
$ ldd /usr/bin/ls
	linux-vdso.so.1 (0x0000ffffab509000)
	libselinux.so.1 => /usr/lib/aarch64-linux-gnu/libselinux.so.1 (0x0000ffffab420000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffffab250000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffffab4c0000)
	libpcre2-8.so.0 => /usr/lib/aarch64-linux-gnu/libpcre2-8.so.0 (0x0000ffffab190000)
```

- **`libc.so.6 => /usr/lib/…`**: what the program asks for, and the file that will answer.
- **`(0x0000ffff…)`**: where it would load, which changes every run.
- **`linux-vdso.so.1`**: no file at all. It is the kernel's page of fast calls, the `[vdso]` from the last lesson.
- **`/lib/ld-linux-aarch64.so.1`**: the **dynamic linker**, the program that does this work. It has `x86-64` in its name on an Intel or AMD machine.
- **`libpcre2-8.so.0`**: `ls` never asked for it: `libselinux` did. `ldd` lists the whole tree.

## Make one that breaks

To see each step, build a library of your own, and a program that uses it. This runs in the node:

```sh runnable
mkdir -p ~/lab/inside/libs; cd ~/lab/inside/libs
cat > greet.c <<'C'
const char *greeting(void) { return "hello from the system's libgreet"; }
C
cat > main.c <<'C'
#include <stdio.h>
const char *greeting(void);
int main(void) { puts(greeting()); return 0; }
C
gcc -shared -fPIC -Wl,-soname,libgreet.so.1 -o libgreet.so.1.0 greet.c
ln -sf libgreet.so.1.0 libgreet.so.1; ln -sf libgreet.so.1 libgreet.so
gcc -o main main.c -L. -lgreet
```

- **`-shared -fPIC`**: builds a library that can load at any address.
- **`-Wl,-soname,libgreet.so.1`**: writes the name programs should ask for into the library.
- **`-L. -lgreet`**: when building `main`, look in this folder for `libgreet.so`. This is only for the build.

It built. It does not run:

```console runnable
$ ./main
./main: error while loading shared libraries: libgreet.so.1: cannot open shared object file: No such file or directory

$ ldd main
	linux-vdso.so.1 (0x0000ffffa13fe000)
	libgreet.so.1 => not found
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffffa11b0000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffffa13b0000)
```

That error is the commonest thing this lesson fixes. The library is right there in the folder, and that does not help, because the current folder is not searched. `not found` is `ldd`'s way of saying the same thing, and it finds a missing library faster than reading the error from a program that has many.

## Three names

The file's own headers say what it needs. **`readelf -d`** prints its dynamic section:

```console runnable
$ readelf -d main | grep -E "NEEDED|RUNPATH|RPATH"
 0x0000000000000001 (NEEDED)             Shared library: [libgreet.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]

$ readelf -d libgreet.so.1.0 | grep SONAME
 0x000000000000000e (SONAME)             Library soname: [libgreet.so.1]

$ readelf -l main | grep -i interpreter
      [Requesting program interpreter: /lib/ld-linux-aarch64.so.1]

$ ls -l libgreet*
lrwxrwxrwx 1 learner learner    13 Nov  7 04:45 libgreet.so -> libgreet.so.1
lrwxrwxrwx 1 learner learner    15 Nov  7 04:45 libgreet.so.1 -> libgreet.so.1.0
-rwxr-xr-x 1 learner learner 69504 Nov  7 04:45 libgreet.so.1.0
```

- **`NEEDED`**: only names, with no folders. Finding them is someone else's job.
- **`interpreter`**: the kernel reads this and starts that program first, which is the dynamic linker. It loads the libraries and then jumps into `main`.

So a library has three names, and each has a user:

| Name | Example | Who uses it |
|---|---|---|
| **Real name** | `libgreet.so.1.0` | the file itself, with its full version |
| **Soname** | `libgreet.so.1` | programs at run time: it is what `NEEDED` holds |
| **Link name** | `libgreet.so` | the compiler, when `-lgreet` asks for it |

The number in the soname changes only when a new version breaks programs built against the old one. `libgreet.so.1.1` can replace `libgreet.so.1.0` by moving the link, and nothing has to be rebuilt. `libgreet.so.2` can sit alongside it, for the programs that want the new one. That is why two versions of a library can live on one machine. Packages follow the same split: the `-dev` package holds the link name and the headers, and the plain one holds the rest.

```quiz
id: sl-soname
question: "`readelf -d app` says `NEEDED: libfoo.so.3`. The machine has `libfoo.so.3.2.1` and `libfoo.so`, and no other names. What happens when `app` starts?"
options:
  - text: "It fails: nothing is called `libfoo.so.3`, and the linker looks for that exact name"
    correct: true
  - "It loads `libfoo.so.3.2.1`, the closest version"
  - "It loads `libfoo.so`, the general name"
explain: "The linker looks for the soname and nothing else. Running `ldconfig` over the folder would create the `libfoo.so.3` link, from the soname inside the file."
```

## The search

The dynamic linker takes each `NEEDED` name and looks for it in this order, stopping at the first match:

```figure library-search
The order the dynamic linker searches in for a library a program needs, from top to bottom. First, RPATH, written into the program, an older form that is used only if the program has no RUNPATH. Second, LD_LIBRARY_PATH, from the environment. Third, RUNPATH, written into the program. Fourth, the cache in /etc/ld.so.cache, which ldconfig builds from the folders in /etc/ld.so.conf. Last, the default folders /lib and /usr/lib. If none has it, the program fails to start with "cannot open shared object file". A name with a slash in it skips all of this and is used as a path.
```

So there are two ways to point one program at a folder, and the difference is who decides. **`LD_LIBRARY_PATH`** is set by whoever runs it, and **`RUNPATH`** is set by whoever built it. Add a second library, with a different message:

```sh runnable
cd ~/lab/inside/libs; mkdir -p mine
cat > greet2.c <<'C'
const char *greeting(void) { return "hello from my own libgreet"; }
C
gcc -shared -fPIC -Wl,-soname,libgreet.so.1 -o mine/libgreet.so.1 greet2.c
gcc -o main2 main.c -L. -lgreet -Wl,-rpath,/home/learner/lab/inside/libs/mine
```

Now run them:

```console runnable
$ LD_LIBRARY_PATH=. ./main
hello from the system's libgreet

$ LD_LIBRARY_PATH=mine ./main
hello from my own libgreet

$ readelf -d main2 | grep -E "RUNPATH"; ./main2
 0x000000000000001d (RUNPATH)            Library runpath: [/home/learner/lab/inside/libs/mine]
hello from my own libgreet

$ LD_LIBRARY_PATH=. ./main2
hello from the system's libgreet
```

The first two have only the environment to go on, and it decides. `main2` has a `RUNPATH`, which `-Wl,-rpath` wrote in, and it needs nothing set to run. The last line shows the order: `LD_LIBRARY_PATH` beat the `RUNPATH`.

`ldd` follows the same rules, so it shows the effect:

```console runnable
$ LD_LIBRARY_PATH=. ldd main
	linux-vdso.so.1 (0x0000ffff8239c000)
	libgreet.so.1 => ./libgreet.so.1 (0x0000ffff82300000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff82130000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff82360000)
```

To watch the search itself, set **`LD_DEBUG=libs`**, which makes the dynamic linker report what it does, on standard error:

```console runnable
$ LD_DEBUG=libs LD_LIBRARY_PATH=mine ./main 2>&1 | head -n 5 | cut -c1-100
     13471:	find library=libgreet.so.1 [0]; searching
     13471:	 search path=mine		(LD_LIBRARY_PATH)
     13471:	  trying file=mine/libgreet.so.1
     13471:
     13471:	find library=libc.so.6 [0]; searching
```

The number is the PID. Each `trying` is one attempt, and when a program finds the wrong library, this is how you see why. `LD_DEBUG=help ./main` lists its other topics.

```quiz
id: sl-order
question: "A program has a `RUNPATH` of `/opt/a`. You run it with `LD_LIBRARY_PATH=/opt/b`, and both folders hold the library. Which loads?"
options:
  - text: "`/opt/b`: the environment comes before `RUNPATH`"
    correct: true
  - "`/opt/a`: what is built in beats the environment"
  - "Whichever has the newest version"
explain: "`RUNPATH` comes after `LD_LIBRARY_PATH`, so whoever runs the program can override it. The older `RPATH` is the exception: it comes before the environment, which is why it was replaced."
```

## The cache and ldconfig

Searching folders at every program start would be slow, so the linker reads a single file: **`/etc/ld.so.cache`**, a sorted index of every library in the configured folders. **`ldconfig -p`** prints it:

```console runnable
$ ldconfig -p | head -n 3
371 libs found in cache `/etc/ld.so.cache'
	libzstd.so.1 (libc6,AArch64) => /usr/lib/aarch64-linux-gnu/libzstd.so.1
	libz.so.1 (libc6,AArch64) => /usr/lib/aarch64-linux-gnu/libz.so.1

$ ldconfig -p | grep -E "libc.so|libm.so"
	libm.so.6 (libc6,AArch64) => /usr/lib/aarch64-linux-gnu/libm.so.6
	libc.so.6 (libc6,AArch64) => /usr/lib/aarch64-linux-gnu/libc.so.6
```

The folders it scans come from **`/etc/ld.so.conf`**, which here only includes a folder of small files:

```console runnable
$ cat /etc/ld.so.conf; ls /etc/ld.so.conf.d
include /etc/ld.so.conf.d/*.conf

aarch64-linux-gnu.conf  libc.conf

$ cat /etc/ld.so.conf.d/*.conf | grep -v "^#"
/usr/local/lib/aarch64-linux-gnu
/usr/lib/aarch64-linux-gnu
/usr/local/lib
```

To install a library for the whole machine, put it in one of these folders, or add a folder of your own, and rebuild the cache. **`/etc` belongs in the lab machine**, which shares your home folder with the node, so `main` is there too:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/inside/libs; sudo mkdir -p /opt/greet/lib; sudo cp libgreet.so.1.0 /opt/greet/lib/

$ echo /opt/greet/lib | sudo tee /etc/ld.so.conf.d/greet.conf
/opt/greet/lib

$ ./main
./main: error while loading shared libraries: libgreet.so.1: cannot open shared object file: No such file or directory
```

It still fails, and this is the mistake everyone makes once. The file is in place, and the configuration names it, but the linker reads the cache, not the configuration. **`ldconfig`** rebuilds the cache. With `-v` it reports what it does:

```console runnable
$ sudo ldconfig -v 2>/dev/null | grep -A1 '^/opt/greet'
/opt/greet/lib: (from /etc/ld.so.conf.d/greet.conf:1)
	libgreet.so.1 -> libgreet.so.1.0 (changed)

$ ls -l /opt/greet/lib
total 12
lrwxrwxrwx 1 root root    15 Nov  7 04:45 libgreet.so.1 -> libgreet.so.1.0
-rwxr-xr-x 1 root root 69504 Nov  7 04:45 libgreet.so.1.0

$ ldconfig -p | grep libgreet
	libgreet.so.1 (libc6,AArch64) => /opt/greet/lib/libgreet.so.1

$ ./main
hello from the system's libgreet
```

`ldconfig` also made the soname link, reading the name from inside the file. That is how `libgreet.so.1` appeared with nobody creating it. Packages run `ldconfig` when they install. When you copy a library by hand, you run it.

Put it back, and leave the machine:

```console runnable
$ sudo rm /etc/ld.so.conf.d/greet.conf

$ sudo ldconfig

$ ./main
./main: error while loading shared libraries: libgreet.so.1: cannot open shared object file: No such file or directory

$ exit
logout
```

```quiz
id: sl-ldconfig
question: "You copy `libx.so.2.0` to `/usr/local/lib`, which is in the configured folders, and a program still says it cannot open `libx.so.2`. What do you run?"
options:
  - text: "`sudo ldconfig`, which rebuilds the cache and makes the soname link"
    correct: true
  - "Nothing: wait for the cache to expire"
  - "`ldd`, which refreshes the linker's list"
explain: "The linker reads `/etc/ld.so.cache`, not the folder, and nothing rebuilds it until `ldconfig` runs. `ldd` only reports."
```

## Replacing a function

**`LD_PRELOAD`** loads a library before everything else, so that its functions win. The program does not need to know:

```console runnable
$ LD_PRELOAD=mine/libgreet.so.1 ./main2
hello from my own libgreet
```

The real uses are bigger: wrapping `malloc` to find a leak, faking the clock for a test, or a tool like `fakeroot`, which makes a program believe it is root by replacing the calls that ask. It is also an attack, and for that reason the linker ignores `LD_PRELOAD` and `LD_LIBRARY_PATH` for a setuid program.

## The linker on its own

The dynamic linker is a program you can run. It takes a program as an argument, which is what `ldd` does underneath:

```console runnable
$ /lib/ld-linux-aarch64.so.1 --version | head -n 1
ld.so (Ubuntu GLIBC 2.43-2ubuntu2.4) stable release version 2.43.

$ /lib/ld-linux-aarch64.so.1 --library-path mine ./main
hello from my own libgreet
```

For a process that is already running, **`pldd`** prints what it has loaded. Libraries a program loads later, with `dlopen`, are in this list and not in `ldd`'s:

```console runnable
$ sleep 100 &
[1] 14132

$ pldd $!
14132:	/usr/bin/gnusleep
linux-vdso.so.1
/usr/lib/aarch64-linux-gnu/libc.so.6
/lib/ld-linux-aarch64.so.1

$ kill $!
[1]+  Terminated                 sleep 100
```

`gnusleep` is the file that the `sleep` link points at on this release.

## Reading the file

A set of tools from `binutils` read a program or a library without running it. **`nm -D`** lists the dynamic symbols, the names it offers and the names it needs:

```console runnable
$ nm -D main | grep -E "greeting|puts"
                 U greeting
                 U puts@GLIBC_2.17

$ nm -D libgreet.so.1.0 | grep greeting
0000000000000568 T greeting

$ objdump -p main | grep NEEDED
  NEEDED               libgreet.so.1
  NEEDED               libc.so.6
```

- **`U`**: undefined here, so something else must supply it. `@GLIBC_2.17` is the version of the C library that added it.
- **`T`**: in the code, the **text** section, at that address. So `libgreet.so.1.0` is what supplies it.
- **`objdump -p`**: prints the same `NEEDED` list as `readelf -d`. Unlike `ldd`, neither runs anything.

**`strings`** prints every run of readable characters in a file, here at least 12 of them, which finds a message, a path or a version in a program you have no source for:

```console runnable
$ strings -n 12 libgreet.so.1.0 | head -n 6
__gmon_start__
_ITM_deregisterTMCloneTable
_ITM_registerTMCloneTable
__cxa_finalize
libgreet.so.1
hello from the system's libgreet
```

**`strip`** removes the names a debugger uses, which shrinks a file. Packages keep them apart in a debug package, and **`objcopy --only-keep-debug`** is how: it writes only the debugging part to a file of its own. **`c++filt`** turns a C++ symbol back into the function it came from:

```console runnable
$ ls -l libgreet.so.1.0; cp libgreet.so.1.0 t.so; strip t.so; ls -l t.so
-rwxr-xr-x 1 learner learner 69504 Nov  7 04:45 libgreet.so.1.0
-rwxr-xr-x 1 learner learner 67384 Nov  7 04:45 t.so

$ objcopy --only-keep-debug libgreet.so.1.0 t.debug; ls -l t.debug; rm t.so t.debug
-rwxr-xr-x 1 learner learner 4432 Nov  7 04:45 t.debug

$ echo _Z3addii | c++filt
add(int, int)
```

C++ writes a function's argument types into its symbol, which is how two functions can share a name. `_Z3addii` is `add`, three letters long, taking two `int`s.

## The commands in this lesson

| Command | What it does |
|---|---|
| `ldd PROGRAM` | what it needs, and where each comes from |
| `readelf -d FILE` | `NEEDED`, `SONAME`, `RUNPATH` |
| `readelf -l FILE` | the program's interpreter |
| `LD_LIBRARY_PATH=DIR PROGRAM` | adds a folder for one run |
| `LD_DEBUG=libs PROGRAM` | shows the search |
| `LD_PRELOAD=FILE PROGRAM` | loads a library first, so that it wins |
| `gcc -Wl,-rpath,DIR` | builds a `RUNPATH` into a program |
| `/etc/ld.so.conf`, `/etc/ld.so.conf.d/` | the folders the cache covers |
| `ldconfig`, `ldconfig -v` | rebuilds the cache and the soname links |
| `ldconfig -p` | prints the cache |
| `ld.so --list`, `--library-path` | runs the linker by hand |
| `pldd PID` | what a running process has loaded |
| `nm -D FILE` | the symbols it offers and needs |
| `objdump -p FILE` | its headers, with `NEEDED` |
| `strings FILE` | the readable text in it |
| `strip FILE`, `objcopy --only-keep-debug` | removes the debug names; saves them apart |
| `c++filt` | decodes a C++ symbol |

```mistakes
- **Forgetting `ldconfig` after copying a library.** The linker reads the cache, so nothing changes until it is rebuilt.
- **Setting `LD_LIBRARY_PATH` in a profile for every program.** Each one then searches there first, can load the wrong version and starts slower. Set it for one program, or build in a `RUNPATH`.
- **Running `ldd` on a program you do not trust.** `ldd` may run it to find the answer, as its man page warns. Use `objdump -p` or `readelf -d`, which only read.
- **Expecting `-L` to matter at run time.** It is the compiler's search, for building. The running program knows nothing about it.
- **Linking a library by its real name.** A program should need the soname, or every minor upgrade breaks it. `-Wl,-soname` sets it when the library is built.
- **Expecting `LD_PRELOAD` to work on `sudo` or `passwd`.** It is ignored for setuid programs, and so is `LD_LIBRARY_PATH`.
```

## Practice

```task
id: sl-missing
title: Run it without moving anything
goal: |
  `~/lab/inside/libs/report` fails with an error about `libacme.so.1`. The library is in `~/lab/inside/libs/vendor`. Run the program from that folder, without copying or moving anything and without setting anything for the whole shell, and save what it prints to `~/lab/inside/libs/report.out`.
setup: |
  mkdir -p /home/learner/lab/inside/libs/vendor
  cd /home/learner/lab/inside/libs
  rm -f report.out
  printf '%s\n' 'const char *acme(void) { return "acme report ok"; }' > acme.c
  printf '%s\n' '#include <stdio.h>' 'const char *acme(void);' 'int main(void) { puts(acme()); return 0; }' > report.c
  gcc -shared -fPIC -Wl,-soname,libacme.so.1 -o vendor/libacme.so.1.0 acme.c
  ln -sf libacme.so.1.0 vendor/libacme.so.1
  ln -sf libacme.so.1.0 vendor/libacme.so
  gcc -o report report.c -Lvendor -lacme
hints:
  - '`ldd report` says what is missing.'
  - 'A variable written before a command is set for that command only.'
  - '`LD_LIBRARY_PATH=vendor ./report`, with its output sent to the file.'
checks:
  - name: report.out holds what the program prints
    run: |
      cat /home/learner/lab/inside/libs/report.out 2>&1
    expect: acme report ok
solution: |
  cd ~/lab/inside/libs
  ldd report
  LD_LIBRARY_PATH=vendor ./report > report.out
  cat report.out
```

```task
id: sl-needed
title: What does it need?
goal: |
  Without running `~/lab/inside/libs/tool`, write to `~/lab/inside/libs/needed.txt` the names of the libraries it directly needs, one per line, with nothing else, as they appear in the file itself.
setup: |
  mkdir -p /home/learner/lab/inside/libs
  cd /home/learner/lab/inside/libs
  rm -f needed.txt
  printf '%s\n' '#include <math.h>' '#include <stdio.h>' 'int main(int c, char **v) { printf("%f\n", sqrt(c)); return 0; }' > tool.c
  gcc -Wl,--no-as-needed -o tool tool.c -lm
hints:
  - '`ldd` lists the whole tree, and might run the file. `readelf -d` only reads it.'
  - 'Each name is in square brackets, on a `NEEDED` line.'
  - '`sed -n ''s/.*\[\(.*\)\]/\1/p''` keeps what is inside the brackets.'
checks:
  - name: needed.txt names the program's direct needs
    run: |
      cd /home/learner/lab/inside/libs
      if [ ! -s needed.txt ]; then echo no needed.txt
      elif [ "$(sort needed.txt)" = "$(readelf -d tool | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p' | sort)" ]; then echo right
      else echo "needed.txt says: $(tr '\n' ' ' < needed.txt)"; fi
    expect: right
solution: |
  cd ~/lab/inside/libs
  readelf -d tool | grep NEEDED
  readelf -d tool | grep NEEDED | sed -n 's/.*\[\(.*\)\]/\1/p' > needed.txt
  cat needed.txt
```

```task
id: sl-cache
title: A library for the whole machine
goal: |
  In the lab machine, `~/lab/inside/libs/report` cannot find `libacme.so.1`. Copy `~/lab/inside/libs/vendor/libacme.so.1.0` to a new folder, `/opt/acme/lib`, and make the dynamic linker find it for every program, with no environment variable. `lab` opens the machine.
setup: |
  lab stop
  mkdir -p /home/learner/lab/inside/libs/vendor
  cd /home/learner/lab/inside/libs
  printf '%s\n' 'const char *acme(void) { return "acme report ok"; }' > acme.c
  printf '%s\n' '#include <stdio.h>' 'const char *acme(void);' 'int main(void) { puts(acme()); return 0; }' > report.c
  gcc -shared -fPIC -Wl,-soname,libacme.so.1 -o vendor/libacme.so.1.0 acme.c
  ln -sf libacme.so.1.0 vendor/libacme.so.1
  ln -sf libacme.so.1.0 vendor/libacme.so
  gcc -o report report.c -Lvendor -lacme
hints:
  - 'A small file in `/etc/ld.so.conf.d` names a folder, with one path on its one line.'
  - 'The linker reads the cache: `sudo ldconfig` rebuilds it.'
  - '`ldconfig -p | grep libacme` shows whether it worked.'
checks:
  - name: the cache finds libacme.so.1 in /opt/acme/lib
    run: lab run 'ldconfig -p | grep -c "libacme.so.1 .*=> /opt/acme/lib/libacme.so.1"'
    expect: "1"
  - name: a file in /etc/ld.so.conf.d names the folder
    run: lab run 'grep -lsx "/opt/acme/lib/\{0,1\}" /etc/ld.so.conf.d/*.conf | wc -l'
    expect: "1"
  - name: the program runs with no environment variable
    run: lab run 'su learner -c "cd && env -u LD_LIBRARY_PATH lab/inside/libs/report"'
    expect: acme report ok
solution: |
  lab
  sudo mkdir -p /opt/acme/lib
  sudo cp ~/lab/inside/libs/vendor/libacme.so.1.0 /opt/acme/lib/
  echo /opt/acme/lib | sudo tee /etc/ld.so.conf.d/acme.conf
  sudo ldconfig
  ldconfig -p | grep libacme
```
