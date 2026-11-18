---
id: format-strings
title: "Format-string bugs"
summary: "printf(user) lets whoever controls the text read the stack with %x, crash the process with %s and write memory with %n; pass the text as an argument to a literal format, and turn on -Wformat-security so the compiler refuses the call."
minutes: 20
objectives:
  - "Show how printf(user) reads values the caller never passed"
  - "Fix the call with a literal format, and mark your own wrappers with the format attribute"
  - "Catch the bug at compile time with -Wformat-security and at run time with _FORTIFY_SOURCE"
sources:
  - title: "printf(3)"
    url: https://man7.org/linux/man-pages/man3/printf.3.html
  - title: "GCC: Options to request or suppress warnings (-Wformat)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
  - title: "Clang diagnostics reference"
    url: https://clang.llvm.org/docs/DiagnosticsReference.html
  - title: "Modern C, 3rd edition: Formatted output"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "SEI CERT C: FIO30-C, exclude user input from format strings"
    url: https://wiki.sei.cmu.edu/confluence/display/c/FIO30-C.+Exclude+user+input+from+format+strings
    kind: reference
    note: The rule behind this lesson, with the compliant forms.
  - title: "GCC: Function attributes (the format attribute)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Common-Function-Attributes.html
    kind: docs
    note: How to tell the compiler that your own logging function takes a printf format.
---

A server logs the `User-Agent` header of every request. The easy line is
`printf(user_agent)`, and with the usual input it works: `curl/8.5` comes out as
`curl/8.5`. It also works for `Mozilla/5.0`. The trouble is a header that contains a
percent sign, because `printf`'s first argument is not text to print. It is a program,
written in the format language, and you just let the client write it.

## The format string is a program

`printf("%d items\n", n)` reads its first argument left to right. Plain characters are
copied; each `%` conversion consumes the *next argument* and formats it. The function
has no way to know how many arguments you actually passed: in C, a variadic callee
just takes what the calling convention puts where the next argument would be. On
x86-64 Linux, that is first the registers `rsi, rdx, rcx, r8, r9`, then the caller's
stack:

```text
printf(user_agent);                 the call passes only the format
  rdi = user_agent                  the format string itself
  rsi, rdx, rcx, r8, r9             not set by the call: whatever was left in them
  then the stack, 8 bytes at a time:
    ... the caller's locals, saved registers, return addresses ...
%p  consumes rsi                    one conversion, one slot
%p  consumes rdx
...
%9$lx                               the 9th slot directly, by number
```

So each `%x` or `%p` in attacker text prints one more value from memory the attacker
never had access to. Here is a log function with a secret in a local variable, built
the usual way:

```c
#include <stdio.h>
#include <string.h>

static void log_request(const char *user_agent) {
    char api_key[] = "sk-live-4f9a";
    (void)api_key;
    printf(user_agent);
    printf("\n");
}

int main(int argc, char **argv) {
    log_request(argc > 1 ? argv[1] : "curl/8.5");
    return 0;
}
```

The compiler already objected. Ubuntu's GCC turns on `-Wformat-security` by default
(upstream GCC needs the flag or `-Wformat=2`), so the build prints a warning and then
builds the program anyway:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'log_request':
main.c:7:5: warning: format not a string literal and no format arguments [-Wformat-security]
    7 |     printf(user_agent);
      |     ^~~~~~
```

Run it with an honest header, and then with a hostile one:

```console
$ ./prog
curl/8.5
$ ./prog "Mozilla/5.0"
Mozilla/5.0
$ ./prog "%p.%p.%p.%p.%p.%p.%p.%p.%p.%p.%p.%p"
0x7ffcea8a0318.0x7ffcea8a0330.0x5580ddd33db0.0x7fc363786680.0x7fc363787fa0.0xc000.0x7ffcea8a0f06.0x440000001a.0x696c2d6b73000000.0x613966342d6576.0xc0be02f4ec67c00.0x7ffcea8a01e0
```

Twelve `%p` conversions printed twelve 8-byte values from the stack. Several are
addresses, and addresses are exactly what an attacker needs to defeat address
randomization. Look at the ninth and tenth: `0x696c2d6b73000000` and
`0x613966342d6576`. Those are not addresses, they are ASCII. You can ask for exactly
those two with a direct selector, `%9$lx`:

```console
$ ./prog "%9\$lx.%10\$lx"
696c2d6b73000000.613966342d6576
```

x86-64 stores the low byte of a number first, so read each value from its right end.
`0x696c2d6b73000000` is the bytes `00 00 00 73 6b 2d 6c 69` and
`0x613966342d6576` is `76 65 2d 34 66 39 61`. In ASCII those are `sk-li` and `ve-4f9a`:
the first twelve characters of the local `api_key`. One request header has just read a
secret out of a caller's stack frame.

Reading is one of three powers the format language gives:

```console
$ ./prog "%s%s%s%s%s%s"
Segmentation fault (core dumped)
$ ./prog "AAAA%n"
AAAA
$ echo "exit=$?"
exit=0
```

`%s` treats each stack slot as a pointer to text and follows it; a slot that does not
hold a valid pointer crashes the process, so any client can take the logger down.
`%n` does the opposite of printing: it **writes** the number of characters output so
far into the address in the next slot. `AAAA%n` printed four characters, and then
stored `4` into whatever the next slot pointed at, with no complaint and a clean exit
code. That is a write primitive, which is why this bug class is rated a code-execution
bug and not an information leak. This lesson only prevents it; the exploitation module
later explains how writes become control.

## The fix: the text is an argument, never the format

The cure is one extra argument. Give `printf` a format that is a literal in your source
and pass the user's text as data:

```c
printf("%s", user_agent);   /* the text is printed, never interpreted */
fputs(user_agent, stdout);  /* or skip format processing entirely */
```

With `"%s"` the format has exactly one conversion, which consumes exactly the one
argument you passed, and `%p.%p.%p` in the header comes out as those characters. Do
this for every function in the `printf` family: `printf`, `fprintf`, `snprintf`,
`sprintf`, `syslog`, and the `err`/`warn` functions. The rule has no exceptions for
"internal" strings, because internal strings get copied from external ones.

## Make the compiler refuse

`-Wformat-security` warns when the format argument is not a string literal and nothing
follows it. Clang words it a little differently and offers the fix:

```console
$ clang -std=c23 -Wall -Wextra -Wformat-security main.c -o c
main.c:7:12: warning: format string is not a string literal (potentially insecure) [-Wformat-security]
    7 |     printf(user_agent);
      |            ^~~~~~~~~~
main.c:7:12: note: treat the string as an argument to avoid this
    7 |     printf(user_agent);
      |            ^
      |            "%s", 
1 warning generated.
```

A warning is easy to scroll past. `-Werror=format-security` turns just this one into an
error and leaves every other warning alone, which is the right setting for a build
that must not ship the bug:

```console
$ gcc -std=c23 -Wall -Wextra -Werror=format-security main.c -o prog
main.c: In function 'log_request':
main.c:7:5: error: format not a string literal and no format arguments [-Werror=format-security]
    7 |     printf(user_agent);
      |     ^~~~~~
cc1: some warnings being treated as errors
```

The check knows only about functions it has been told take a format. The standard
library's are known. Your own logging function is not, so a bug inside a call to it
slips through:

```c
#include <stdarg.h>
#include <stdio.h>

static void log_line(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vfprintf(stdout, fmt, ap);
    va_end(ap);
    fputc('\n', stdout);
}

int main(int argc, char **argv) {
    const char *user_agent = argc > 1 ? argv[1] : "curl/8.5";
    log_line(user_agent);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -Wformat-security main.c -o prog
$ ./prog "%p %p"
0x7fffc4336da8 0x7fffc4336dc0
```

Not a word from the compiler, and the stack comes out. One line fixes that: tell the
compiler that argument 1 is a `printf` format and that the variadic arguments start at
argument 2. C23 spells the attribute `[[gnu::format(printf, 1, 2)]]`, and both GCC and
Clang accept it:

```c
[[gnu::format(printf, 1, 2)]]
static void log_line(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vfprintf(stdout, fmt, ap);
    va_end(ap);
    fputc('\n', stdout);
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:15:5: warning: format not a string literal and no format arguments [-Wformat-security]
   15 |     log_line(user_agent);
      |     ^~~~~~~~
```

```console
$ clang -std=c23 -Wall -Wextra main.c -o c
main.c:15:14: warning: format string is not a string literal (potentially insecure) [-Wformat-security]
   15 |     log_line(user_agent);
      |              ^~~~~~~~~~
main.c:15:14: note: treat the string as an argument to avoid this
   15 |     log_line(user_agent);
      |              ^
      |              "%s", 
1 warning generated.
```

Now every call to `log_line` is checked like a call to `printf`: wrong argument
counts, wrong types, and a non-literal format. Put the attribute on every logging and
error-reporting function you write that takes a format.

## A last net at run time

The compiler cannot see a format that arrives from a file or a socket through three
layers of calls. Glibc's fortified `printf` adds two run-time checks when the program
is built with `_FORTIFY_SOURCE` and optimization (the next lesson turns it on
properly). A `%n` in a format string that lives in writable memory is refused, and a
`%N$` selector that skips arguments is refused:

```console
$ gcc -std=c23 -O2 -D_FORTIFY_SOURCE=2 -Wno-format-security main.c -o fort
$ ./fort "AAAA%n"
*** %n in writable segments detected ***
Aborted (core dumped)
$ ./fort "%9\$lx"
*** invalid %N$ use detected ***
Aborted (core dumped)
$ ./fort Mozilla/5.0
Mozilla/5.0
```

A plain `%x` still reads the stack, so this is a net and not a fix: the program is
killed instead of corrupted for the two worst cases, and everything else is still
yours to prevent with the literal format.

## Check yourself

```quiz
id: which-printf-ok
question: "`user` is a `const char *` read from the network. Which call is safe?"
options:
  - text: "`printf(\"%s\", user);`"
    correct: true
    why: "The format is a literal with one conversion, and the user's text is passed as the data it consumes."
  - text: "`printf(user);`"
    why: "The user's text is the format; any % conversion in it consumes stack slots the call never passed."
  - text: "`printf(user, \"\");`"
    why: "Adding an argument does not help: the format is still attacker text and its conversions still run."
  - text: "`printf((const char *)user);`"
    why: "A cast changes nothing about what printf does with the string; it only silences some warnings."
explain: "A format must be a literal you wrote, and untrusted text must be an argument. `fputs(user, stdout)` is the other safe way."
```

```quiz
id: percent-n
question: "`int count = 0; printf(\"ABCD%n\", &count);` What is `count` afterward?"
options:
  - text: "4, the number of characters printed before the %n."
    correct: true
    why: "%n stores the count of characters output so far into the int its argument points at."
  - text: "0, because %n prints nothing."
    why: "%n does not print; it stores the running count, here 4, through the pointer."
  - text: "It is undefined behavior, since printf cannot write to its arguments."
    why: "%n is defined: the argument must be a pointer to int, which &count is."
  - text: "1, the number of conversions."
    why: "It stores the number of characters written so far, which is 4."
explain: "`%n` stores the characters output so far. With a pointer you supplied that is a legitimate feature; with a format an attacker supplies, it is a write to memory they chose."
```

```quiz
id: which-flag-fmt
question: "Your code calls `syslog(user_msg);`, a function `-Wformat-security` knows takes a format. What turns just that warning into a build failure?"
options:
  - text: "`-Werror=format-security`"
    correct: true
    why: "It makes this one diagnostic an error without changing any other warning."
  - text: "`-Wformat-security` alone"
    why: "That enables the warning; the build still succeeds, so it is easy to miss."
  - text: "`-fsanitize=format`"
    why: "There is no such sanitizer; the compile-time flag is the tool for this."
  - text: "`-Wno-format-security`"
    why: "That turns the warning off, the opposite of what you want."
explain: "`-Werror=<name>` promotes one warning to an error. For this bug class it is `-Werror=format-security`."
```

## Fix the log lines

```task
id: literal-format
title: Pass the text as an argument
goal: |
  In `~/lab/secure-coding/logfmt`, `main.c` echoes a header two ways, and both pass the
  user's text as the format. The folder's `cflags` file turns `format-security` into an
  error, so `cy-build` rejects the file as it stands. Fix both calls so the program
  prints the text exactly as given, whatever percent signs it contains.
hints:
  - "`printf(ua);` becomes `printf(\"%s\", ua);`."
  - "`log_line(ua);` has the same problem: `log_line` is marked as a printf-style function, so the first argument must be a literal."
  - "`cy-build .` says `ok` when no format-security error remains."
folder: /home/learner/lab/secure-coding/logfmt
setup: |
  mkdir -p /home/learner/lab/secure-coding/logfmt
  cd /home/learner/lab/secure-coding/logfmt
  [ -f cflags ] || printf -- '-Werror=format-security\n' > cflags
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdarg.h>
  #include <stdio.h>

  [[gnu::format(printf, 1, 2)]]
  static void log_line(const char *fmt, ...) {
      va_list ap;
      va_start(ap, fmt);
      vprintf(fmt, ap);
      va_end(ap);
      putchar('\n');
  }

  int main(int argc, char **argv) {
      const char *ua = argc > 1 ? argv[1] : "curl/8.5";
      log_line(ua);
      printf(ua);
      printf("\n");
      return 0;
  }
  M
checks:
  - name: the file builds with format-security as an error
    run: cy-build /home/learner/lab/secure-coding/logfmt
    expect: ok
  - name: a header full of percent signs is printed back unchanged, twice
    run: cy-run /home/learner/lab/secure-coding/logfmt '100%d%s%n' | sort -u
    expect: 100%d%s%n
  - name: the line is printed on both paths
    run: cy-run /home/learner/lab/secure-coding/logfmt 'x%p' | wc -l
    expect: "2"
solution: |
  cd /home/learner/lab/secure-coding/logfmt
  cat > main.c <<'C'
  #include <stdarg.h>
  #include <stdio.h>

  [[gnu::format(printf, 1, 2)]]
  static void log_line(const char *fmt, ...) {
      va_list ap;
      va_start(ap, fmt);
      vprintf(fmt, ap);
      va_end(ap);
      putchar('\n');
  }

  int main(int argc, char **argv) {
      const char *ua = argc > 1 ? argv[1] : "curl/8.5";
      log_line("%s", ua);
      printf("%s", ua);
      printf("\n");
      return 0;
  }
  C
  cy-build .
  cy-run . 'x%p'
```

````mistakes
Fixing the warning by hiding it instead of the bug. A cast to `const char *` or a
`#pragma GCC diagnostic ignored "-Wformat-security"` makes the output go away and
leaves the stack readable. A wrapper you forgot to annotate shows the other failure,
a compiler that says nothing:

```console
$ gcc -std=c23 -Wall -Wextra -Wformat-security main.c -o prog
$ ./prog "%p %p"
0x7fffc4336da8 0x7fffc4336dc0
```

No warning, and the stack printed. The silence is the signal: the wrapper has no
`[[gnu::format(printf, 1, 2)]]`, so the compiler does not know the first argument is a
format. Add the attribute, then fix every call that now warns.
````
