---
id: reading-big-codebases
title: "Reading large codebases"
summary: "Find your way into a project of thousands of files: locate main, read the structs before the functions, follow a call through a function-pointer table, and confirm what you read by running it."
minutes: 20
objectives:
  - "Find a program's entry point and its layout with a few commands"
  - "Read a project's central structs and headers first, and use them to predict what the code does"
  - "Follow a call through a dispatch table, with grep and with a debugger backtrace"
sources:
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "GDB: Backtrace"
    url: https://sourceware.org/gdb/current/onlinedocs/gdb.html/Backtrace.html
  - title: "Linux kernel coding style"
    url: https://www.kernel.org/doc/html/latest/process/coding-style.html
resources:
  - title: "Redis source code overview"
    url: https://github.com/redis/redis/tree/unstable/src
    kind: reference
    note: The real server this lesson's excerpt is modeled on. Start at server.c and server.h.
  - title: "SQLite: architecture of SQLite"
    url: https://www.sqlite.org/arch.html
    kind: article
    note: A one-page map of a codebase that is read in layers, from the tokenizer down to the pager.
  - title: "Linux kernel: how the development process works"
    url: https://www.kernel.org/doc/html/latest/process/howto.html
    kind: guide
    note: How a codebase of tens of millions of lines is organized to be navigable.
---

Writing C is the smaller part of working with it. Most of the time you are dropped into
somebody else's tree, Redis's `src/` or SQLite's amalgamation or a kernel subsystem, with
a bug, a question or a feature, and no map. Nobody reads a hundred thousand lines. You
read the right forty, and the skill is knowing which. This lesson is a procedure for that,
practised on a small server shaped like Redis, and then on you.

## The excerpt

The practice target is `mini-redis`, a key-value server small enough to hold in your
head and built the way Redis is: a table of commands, one function per command, and a
hash table underneath. It reads commands from standard input, one per line, and prints a
reply for each.

```text
mini-redis/
  server.h     the client and command structs, shared declarations
  server.c     main(), the command table, dispatch
  t_string.c   one function per command: set, get, del, incr
  dict.h       the hash table's structs
  dict.c       the hash table's functions
  script.txt   a sample session
```

It builds from all of its `.c` files, and a sample session shows what it does:

```console
$ gcc -std=c23 -Wall -Wextra *.c -o mr && ./mr < script.txt
+OK
$hello
:1
:2
:3
$-1
:1
$-1
-ERR unknown command 'FLY'
-ERR wrong number of arguments for 'get'
```

Replies begin with a marker: `+` for a status, `$` for a value (`$-1` is "no such key"),
`:` for an integer and `-` for an error, which is how Redis's own protocol works. You
have not read a line of source yet, and you already know what the program does. That is
step one for any codebase: run it first.

## Step 1: find the way in

Every C program starts at `main`, and a search finds it in one command:

```console
$ grep -rn "main(" .
./server.c:41:int main(void) {
```

In a large tree the same command returns many hits (every tool and test has a `main`),
so add what you know: the project's name, the directory that looks like the server.
Redis's `main` is in `src/server.c`, SQLite's in `shell.c` for the command-line tool, and
the kernel does not have one in the usual sense, and its entry is `start_kernel` in
`init/main.c`. Read `main` top to bottom, and ignore every detail inside every callee on
the first pass. You are collecting the *names of the phases*: here, create the database,
loop over input lines, split a line into words, dispatch, print the reply, release the
database.

## Step 2: read the structs before the functions

In C the data structures *are* the architecture. Functions come and go, but the layout of
the central structs tells you what the program knows. Open the headers and read only the
type definitions:

```console
$ grep -n -A5 "typedef struct dict {" dict.h
12:typedef struct dict {
13-    dictEntry **table;            /* an array of bucket heads */
14-    size_t size;                  /* how many buckets */
15-    size_t used;                  /* how many entries are stored */
16-} dict;
```

Three lines tell you the hash table is an array of bucket heads (so it is chained, since
`dictEntry` has a `next`), that it has a fixed bucket count, and that `used` is the key
count. Now the command struct in `server.h`:

```c
typedef void commandProc(client *c);

typedef struct redisCommand {
    const char *name;
    commandProc *proc;
    int arity;                    /* the exact number of words, command name included */
} redisCommand;
```

`commandProc` is a *function-pointer type*: a handler takes a `client *` and returns
nothing. A struct pairing a name with a handler and an arity is a *dispatch table*
entry. Before reading `processCommand`, you can already predict its shape: look up the
name, check the arity, call `proc`. Reading headers first lets you do this: predict, then
check the prediction against the code.

Pay attention to naming too. `dictFind` and `dictReplace` belong to `dict.c`, and the `Command`
suffix marks handlers, and `static` on `lookupCommand` means nothing outside `server.c` calls
it. Large C projects have no namespaces, so they use prefixes (`sqlite3_`, `dict`,
`rte_`) as a poor man's module system, and the prefix is a map of who owns what.

## Step 3: follow a call

To see how `SET` is handled, search for the name. A handler registered in a table appears
exactly where it is defined, declared and registered, and nowhere is it *called*:

```console
$ grep -n "commandTable\|lookupCommand" server.c
10:static const redisCommand commandTable[] = {
24:static const redisCommand *lookupCommand(const char *name) {
25:    for (size_t i = 0; i < sizeof commandTable / sizeof commandTable[0]; i++)
26:        if (strcasecmp(commandTable[i].name, name) == 0) return &commandTable[i];
31:    const redisCommand *cmd = lookupCommand(c->argv[0]);
```

This is the habit-breaking part of reading C. A search for callers of `setCommand` finds a
table entry, `{ "set", setCommand, 3 }`, and the call is the line `cmd->proc(c)`: the
function is invoked *through a pointer*, so no text search connects the caller to the
callee. Name-based search works for direct calls. For indirect ones, find the table, then
read it as data: the arity of `get` is the `2` in its row, and adding a command means
adding a row.

When reading cannot answer, run the program under a debugger and ask. A breakpoint on the
function you care about, and a *backtrace*, which lists the chain of calls that led
there, show the real path:

```console
$ gcc -std=c23 -g -O0 *.c -o mrg && gdb -q -batch -ex "break dictFind" -ex "run < script.txt" -ex bt ./mrg
Breakpoint 1, dictFind (d=0x555555559010, key=0x7fffffffeab4 "greeting") at dict.c:23
23	    dictEntry *e = d->table[dictHashKey(key) % d->size];
#0  dictFind (d=0x555555559010, key=0x7fffffffeab4 "greeting") at dict.c:23
#1  0x0000555555555426 in dictReplace (d=0x555555559010, key=0x7fffffffeab4 "greeting", val=0x7fffffffeabd "hello") at dict.c:32
#2  0x0000555555555a04 in setCommand (c=0x7fffffffe9e0) at t_string.c:7
#3  0x000055555555589a in processCommand (c=0x7fffffffe9e0) at server.c:37
#4  0x000055555555596e in main () at server.c:49
```

Read it from the bottom: `main` called `processCommand`, which called `setCommand`
through the table, which called `dictReplace`, which called `dictFind` to see whether the
key already existed. That is the whole call chain of the first line of `script.txt`, and
the debugger found the indirect hop that grep could not. Build with `-g` for this, and
`-O0` so inlining does not erase frames.

## Tools that scale up

Past a few thousand lines, you want an index rather than grep. A language server such as
`clangd` (driven by a `compile_commands.json` that your build system can emit) gives
go-to-definition and find-references that understand which `dictFind` you mean, while `ctags`
and `cscope` do an older, simpler version of the same. `git grep` searches only tracked
files, and the history answers *why*: `git log -S"symbol"` lists the commits that added or
removed it, and `git blame` names the commit behind a line. When a project is built with
configuration macros, as the kernel and SQLite both are, remember that code inside an
`#ifdef` that your build did not enable is not part of your program, however prominently
it appears in the file.

```quiz
id: read-entry
question: "You are new to a C project and want to know what happens when it starts. What is the most reliable first step?"
options:
  - text: "Find `main` with a search, read it top to bottom without chasing callees, and note the phases it runs through"
    correct: true
    why: "main is the one place every execution begins, so it names the project's phases in order. Details can wait."
  - text: "Read every `.c` file alphabetically"
    why: "Alphabetical order has no relation to execution. You would read for hours and still not know the order things happen in."
  - text: "Read the largest source file, since it holds the core"
    why: "Size says little. Redis's biggest file is not where a request starts."
  - text: "Read the commit history from the first commit"
    why: "History is for why, not what. It starts from a state you cannot see."
explain: "Start where execution starts, skim for structure, and drill into only the part your question needs."
```

```quiz
id: read-trace
question: "In `mini-redis`, `grep -n setCommand *.c` finds `server.c:11`, `t_string.c:6` and nothing that looks like a call. Where is `setCommand` actually called?"
options:
  - text: "In processCommand, as `cmd->proc(c)`, through the function pointer stored in the command table"
    correct: true
    why: "The table row holds the pointer, and the dispatcher calls whichever one it looked up. A text search for the name cannot see that call."
  - text: "In `main`, directly, on the first line of input"
    why: "main never names setCommand. It calls processCommand for every line."
  - text: "Nowhere: the function is unused and could be deleted"
    why: "Referencing a function in a table is a use, and the program's first reply, +OK, comes from it."
  - text: "In dict.c, from dictReplace"
    why: "The call goes the other way: setCommand calls dictReplace."
explain: "Indirect calls through function pointers are invisible to name search. Find the table and the dispatcher, or put a breakpoint on the callee and print a backtrace."
```

## Read mini-redis

```task
id: read-mini-redis
title: Answer six questions about the code
goal: |
  The `mini-redis` excerpt is in `~/lab/advanced-c-design/mini-redis`, with an answer sheet,
  `answers.txt`, that has six lines. Answer each from the source or by running the program,
  one answer per line with no spaces: `q1=server.c`. Build it with
  `gcc -std=c23 *.c -o mr` and run it with `./mr < script.txt`.

  1. Which file defines `main`?
  2. Which function is registered for the command `incr`?
  3. How many commands are in the command table?
  4. Which `dict` function does `delCommand` call to remove the key?
  5. What is the arity of `get`?
  6. What is the last reply the program prints for `script.txt`? (Write it exactly as printed.)
hints:
  - "For question 2 and 3, find the table with `grep -n commandTable server.c` and read its rows."
  - "For question 4, open `t_string.c` and read `delCommand`, and it is one line."
  - "For question 6, run the program and look at the last line of output."
folder: /home/learner/lab/advanced-c-design/mini-redis
setup: |
  @include shared/mr.sh
  prepare_mr
checks:
  - name: "q1: the file with main"
    run: grep -cxF 'q1=server.c' /home/learner/lab/advanced-c-design/mini-redis/answers.txt
    expect: "1"
  - name: "q2: the handler for incr"
    run: grep -cxF 'q2=incrCommand' /home/learner/lab/advanced-c-design/mini-redis/answers.txt
    expect: "1"
  - name: "q3: the number of commands"
    run: grep -cxF 'q3=4' /home/learner/lab/advanced-c-design/mini-redis/answers.txt
    expect: "1"
  - name: "q4: what delCommand calls"
    run: grep -cxF 'q4=dictDelete' /home/learner/lab/advanced-c-design/mini-redis/answers.txt
    expect: "1"
  - name: "q5: the arity of get"
    run: grep -cxF 'q5=2' /home/learner/lab/advanced-c-design/mini-redis/answers.txt
    expect: "1"
  - name: "q6: the last reply"
    run: grep -cxF 'q6=-ERR wrong number of arguments for '"'"'get'"'"'' /home/learner/lab/advanced-c-design/mini-redis/answers.txt
    expect: "1"
solution: |
  cd /home/learner/lab/advanced-c-design/mini-redis
  cat > answers.txt <<'C'
  q1=server.c
  q2=incrCommand
  q3=4
  q4=dictDelete
  q5=2
  q6=-ERR wrong number of arguments for 'get'
  C
  cy-run . < script.txt | tail -1
```

````mistakes
Trying to build one file of a project to "see if it compiles" is a good habit, and the
linker's answer is a map of the project. Compile only `server.c`:

```console
$ gcc -std=c23 server.c -o mr
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccYgPOcE.o: in function `main':
server.c:(.text+0x213): undefined reference to `dictCreate'
/usr/bin/x86_64-linux-gnu-ld.bfd: server.c:(.text+0x30a): undefined reference to `dictRelease'
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccYgPOcE.o:(.data.rel.ro+0x8): undefined reference to `setCommand'
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccYgPOcE.o:(.data.rel.ro+0x20): undefined reference to `getCommand'
collect2: error: ld returned 1 exit status
```

Clang's linker step ends with its own summary line, `clang: error: linker command failed
with exit code 1 (use -v to see invocation)`. Notice where each reference comes from:
`dictCreate` is referenced from `main`, in the code (`.text`), while `setCommand` is
referenced from `.data.rel.ro`, which is *data*: the command table. The linker is
confirming what you read in step 3, that the handlers are reached through a table of
pointers and not through calls. The fix is to build every `.c` file together.
````
